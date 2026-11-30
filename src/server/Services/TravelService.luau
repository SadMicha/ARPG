--!strict
-- Every move between areas (docs/tech/ARCHITECTURE.md §5.16; 06 §14, §20.8).
-- One sentence: real TeleportService hops between the Prologue, Hub and Run places, and the same
-- trip as an in-place move in Studio, the Dev place, or while a place id is still 0.
--
--   Hub -> Run   : MemoryStore PartyHandoff (key runId, TTL) + ReserveServer + one TeleportAsync
--                  for the whole party. TeleportData carries ONLY the runId lookup key.
--   Run -> Hub   : one TeleportAsync for the whole group, so friends land on the same hub server.
--   Prologue/Dev : a returning player (prologueDone) goes to the hub at once.
--   [v3] Climb   : toClimb picks the Floor's biome and Twist from the run seed (Logic/ClimbScaling,
--                  Logic/Twists) and travels like a zone; from inside a run ("Next Floor") it
--                  restarts in place like "Next Zone". The "climb" kill switch is checked first.
--                  Coralcrest zones (cc1..cc3) travel exactly like Glimmerwood ones.
--   Failure      : TeleportInitFailed or a thrown call -> retry Places.Teleport.retries times after
--                  Places.Teleport.backoff[i] s -> TravelFailed "Try again". Before the teleport
--                  each profile is saved and unlocked (DataService.releaseForTeleport) so the
--                  destination loads at once; players still here after the last retry take their
--                  lock back (DataService.reclaim).

local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Places = require(Shared.Config.Places)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local UIConfig = require(Shared.Config.UI)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local Twists = require(Shared.Logic.Twists)
local PlaceKind = require(Shared.Util.PlaceKind)

local SE = Protocol.StateEvent
local Teleport = Places.Teleport
local HandoffStore = Places.MemoryStore.PartyHandoff

-- After TeleportAsync returns, a player who is still here after this long without having left
-- (and without TeleportInitFailed) counts as a failed attempt and is retried.
local TELEPORT_SETTLE_SECONDS = 20
local MEMORY_RETRIES = 3
local MEMORY_BACKOFF = 0.5
local MAX_RUN_ID_LENGTH = 64 -- GUIDs are 36; anything longer in TeleportData is junk
local ARRIVE_POLL = 0.25
-- [v3] Travel screen title of a climb (no Config/UI string for it yet; reported).
local CLIMB_SCREEN_TEXT = "Prism Climb - Floor %d"

local TravelService = {}

type Handoff = Types.PartyHandoff
type PendingRun = {
	handoff: Handoff,
	arrived: { Player },
	started: boolean,
	deadline: number,
}

local registry: Types.Registry
local busy: { [Player]: boolean } = {}
local handoffs: { [Player]: Handoff } = {} -- Run place: what each player arrived with
local pendingRuns: { [string]: PendingRun } = {} -- Run place: runId -> gathering members
local fetching: { [string]: boolean } = {}
local initFailed: { [Player]: boolean } = {} -- set by TeleportInitFailed during an attempt
local arrivedListeners: { (Player, string) -> () } = {}
local handoffMap: MemoryStoreSortedMap? = nil

local function svc(name: string): any
	return registry and registry.Services[name]
end

-- Zone ids that start a normal run: every Glimmerwood and Coralcrest zone (never "climb").
local function zoneDef(zoneId: any): any
	if type(zoneId) ~= "string" then
		return nil
	end
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

-- [v3] LiveConfig kill switch (contract §0); no LiveConfigService = nothing killed.
local function killed(feature: string): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled ~= nil and Live.isKilled(feature) == true
end

local function isValidFloorNumber(floor: any): boolean
	return type(floor) == "number"
		and floor == math.floor(floor)
		and floor >= Climb.MinFloor
		and floor <= Climb.MaxFloor
end

local function present(player: Player): boolean
	return player.Parent == Players
end

local function fireArrived(player: Player, area: string)
	for _, fn in table.clone(arrivedListeners) do
		local ok, err = pcall(fn :: any, player, area)
		if not ok then
			warn("[TravelService] onArrived listener error:", err)
		end
	end
end

-- Players still here and not already travelling; marks them busy.
local function claim(players: { Player }): { Player }
	local out: { Player } = {}
	for _, p in players do
		if typeof(p) == "Instance" and p:IsA("Player") and present(p) and not busy[p] and not table.find(out, p) then
			busy[p] = true
			table.insert(out, p)
		end
	end
	return out
end

local function release(players: { Player })
	for _, p in players do
		busy[p] = nil
	end
end

local function stillHere(players: { Player }): { Player }
	local out: { Player } = {}
	for _, p in players do
		if present(p) then
			table.insert(out, p)
		end
	end
	return out
end

local function travelScreen(players: { Player }, target: string, zoneId: string?, floor: number?)
	local zone = zoneDef(zoneId)
	local text = if zone then zone.name else UIConfig.Toasts.travelling
	if zoneId == Climb.ZoneId and floor then
		text = string.format(CLIMB_SCREEN_TEXT, floor)
	end
	for _, p in players do
		StateEvents.send(p, SE.Teleport, { target = target, text = text, zoneId = zoneId })
		StateEvents.send(p, SE.Countdown, { seconds = Teleport.screenSeconds, reason = "travel" })
	end
	task.wait(Teleport.screenSeconds)
end

local function fail(players: { Player }, why: string)
	warn("[TravelService] travel failed:", why)
	local Analytics = svc("AnalyticsService")
	for _, p in players do
		if present(p) then
			StateEvents.send(p, SE.Countdown, { seconds = 0, reason = "travel" })
			StateEvents.send(p, SE.TravelFailed, { text = UIConfig.Toasts.teleportFail })
			if Analytics then
				Analytics.event(p, "travelFail")
			end
		end
	end
end

-- Saves and unlocks each profile before the teleport (DataService.releaseForTeleport), so the
-- destination loads at once instead of waiting for our PlayerRemoving write or the lease.
-- In parallel: a party of 4 should not wait for 4 sequential writes.
local function releaseAll(players: { Player })
	if not Teleport.forceSaveBeforeTeleport then
		return
	end
	local Data = svc("DataService")
	if Data == nil then
		return
	end
	local pending = #players
	for _, p in players do
		task.spawn(function()
			local ok, released = pcall(Data.releaseForTeleport, p)
			if not ok or not released then
				-- Lock kept: at least save, so the PlayerRemoving release has little left to do.
				pcall(Data.forceSave, p, "teleport")
			end
			pending -= 1
		end)
	end
	while pending > 0 do
		task.wait(0.05)
	end
end

-- The teleport gave up: take the locks back so these players keep saving here.
local function reclaimAll(players: { Player })
	local Data = svc("DataService")
	if Data == nil then
		return
	end
	for _, p in players do
		task.spawn(function()
			pcall(Data.reclaim, p)
		end)
	end
end

---------------------------------------------------------------------------------------------
-- MemoryStore hand-off (06 §19.3)

local function getMap(): MemoryStoreSortedMap?
	if handoffMap == nil then
		local ok, map = pcall(function()
			return MemoryStoreService:GetSortedMap(HandoffStore.name)
		end)
		if ok then
			handoffMap = map
		end
	end
	return handoffMap
end

local function withRetries<T>(what: string, fn: () -> T): (boolean, T?)
	for attempt = 1, MEMORY_RETRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(string.format("[TravelService] %s attempt %d failed: %s", what, attempt, tostring(result)))
		if attempt < MEMORY_RETRIES then
			task.wait(MEMORY_BACKOFF * attempt)
		end
	end
	return false, nil
end

local function writeHandoff(h: Handoff): boolean
	local map = getMap()
	if map == nil then
		return false
	end
	local ok = withRetries("handoff write", function()
		map:SetAsync(h.runId, h, HandoffStore.ttlSeconds)
		return true
	end)
	return ok
end

-- Never trusts the shape: MemoryStore is ours, but a bad deploy must not crash arrival.
local function sanitizeHandoff(raw: any, runId: string): Handoff?
	if type(raw) ~= "table" then
		return nil
	end
	if raw.runId ~= runId or type(raw.zoneId) ~= "string" then
		return nil
	end
	local isClimb = raw.zoneId == Climb.ZoneId
	if not isClimb and zoneDef(raw.zoneId) == nil then
		return nil
	end
	if isClimb and not isValidFloorNumber(raw.floor) then
		return nil
	end
	if type(raw.members) ~= "table" or type(raw.seed) ~= "number" or type(raw.createdAt) ~= "number" then
		return nil
	end
	local members: { number } = {}
	for _, id in raw.members do
		if type(id) == "number" then
			table.insert(members, id)
		end
	end
	if #members == 0 then
		return nil
	end
	local h: Handoff = {
		runId = runId,
		partyId = if type(raw.partyId) == "string" then raw.partyId else "",
		zoneId = raw.zoneId,
		leaderUserId = if type(raw.leaderUserId) == "number" then raw.leaderUserId else members[1],
		members = members,
		seed = raw.seed,
		createdAt = raw.createdAt,
	}
	if isClimb then
		h.floor = raw.floor
		-- Biome and Twist are re-derived from the seed when missing or unknown: same seed, same floor.
		local biome = raw.biome
		h.biome = if type(biome) == "string" and table.find(Climb.Biomes, biome)
			then biome
			else ClimbScaling.pickBiome(raw.seed, Climb.Biomes)
		local twist = raw.twist
		h.twist = if type(twist) == "string" and (Climb.Twists :: any)[twist] ~= nil
			then twist
			else Twists.pick(raw.floor, raw.seed, Climb.TwistOrder, Climb.TwistFromFloor)
	end
	return h
end

local function readHandoff(runId: string): Handoff?
	local map = getMap()
	if map == nil then
		return nil
	end
	local ok, raw = withRetries("handoff read", function()
		return map:GetAsync(runId)
	end)
	if not ok then
		return nil
	end
	local h = sanitizeHandoff(raw, runId)
	if h and os.time() - h.createdAt > HandoffStore.ttlSeconds then
		return nil -- expired (the TTL should have removed it; clocks differ a little between servers)
	end
	return h
end

local function newHandoff(players: { Player }, zoneId: string, partyId: string?): Handoff
	local members: { number } = {}
	for _, p in players do
		table.insert(members, p.UserId)
	end
	local runId = HttpService:GenerateGUID(false)
	return {
		runId = runId,
		partyId = partyId or "",
		zoneId = zoneId,
		leaderUserId = members[1],
		members = members,
		seed = Random.new():NextInteger(1, 2 ^ 31 - 1),
		createdAt = os.time(),
	}
end

-- [v3] A Prism Climb hand-off: the biome and the Twist come from the seed (contract §5.16), so
-- every server that rebuilds this floor gets the same rooms and the same rule change.
local function newClimbHandoff(players: { Player }, floor: number, partyId: string?): Handoff
	local h = newHandoff(players, Climb.ZoneId, partyId)
	h.floor = floor
	h.biome = ClimbScaling.pickBiome(h.seed, Climb.Biomes)
	h.twist = Twists.pick(floor, h.seed, Climb.TwistOrder, Climb.TwistFromFloor)
	return h
end

---------------------------------------------------------------------------------------------
-- TeleportAsync with retries (06 §14)

-- One TeleportAsync for the whole group; resolves when everyone left, someone's init failed, or
-- the settle window ran out. Returns the players that must be retried.
local function attemptTeleport(placeId: number, group: { Player }, options: TeleportOptions?): { Player }
	for _, p in group do
		initFailed[p] = nil
	end
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(placeId, group, options)
	end)
	if not ok then
		warn("[TravelService] TeleportAsync threw:", err)
		return stillHere(group)
	end
	local deadline = os.clock() + TELEPORT_SETTLE_SECONDS
	while os.clock() < deadline do
		local waiting = false
		for _, p in group do
			if present(p) then
				if initFailed[p] then
					return stillHere(group)
				end
				waiting = true
			end
		end
		if not waiting then
			return {}
		end
		task.wait(ARRIVE_POLL)
	end
	return stillHere(group)
end

-- Returns the players that are still here after every retry (empty = everyone left).
local function teleportWithRetry(placeId: number, players: { Player }, options: TeleportOptions?): { Player }
	local remaining = stillHere(players)
	for attempt = 0, Teleport.retries do
		if #remaining == 0 then
			return remaining
		end
		if attempt > 0 then
			task.wait(Teleport.backoff[attempt] or Teleport.backoff[#Teleport.backoff] or 2)
			remaining = stillHere(remaining)
			if #remaining == 0 then
				return remaining
			end
		end
		remaining = attemptTeleport(placeId, remaining, options)
	end
	for _, p in remaining do
		initFailed[p] = nil
	end
	return remaining
end

---------------------------------------------------------------------------------------------
-- In-place moves (Studio / Dev / place id 0)

local function startRunLocally(players: { Player }, handoff: Handoff): (boolean, string?)
	local Zone = svc("ZoneService")
	if Zone == nil or Zone.startRun == nil then
		return false, "unavailable"
	end
	local Hub = svc("HubService")
	if Hub and Hub.depart then
		for _, p in players do
			Hub.depart(p)
		end
	end
	for _, p in players do
		handoffs[p] = handoff
	end
	local ok, started, err = pcall(Zone.startRun, players, handoff)
	if not ok or started ~= true then
		for _, p in players do
			handoffs[p] = nil
		end
		return false, if ok then (err or "unavailable") else tostring(started)
	end
	for _, p in players do
		fireArrived(p, "run")
	end
	return true, nil
end

local function arriveInHubLocally(players: { Player })
	local Zone = svc("ZoneService")
	local Hub = svc("HubService")
	for _, p in players do
		local inRun = Zone ~= nil and Zone.getRun ~= nil and Zone.getRun(p) ~= nil
		if inRun and Zone.leaveRun then
			Zone.leaveRun(p)
		end
		handoffs[p] = nil
		if Hub then
			Hub.arrive(p, { fromRun = inRun })
		end
		fireArrived(p, "hub")
	end
end

---------------------------------------------------------------------------------------------
-- Trips

local function runTrip(players: { Player }, handoff: Handoff)
	if PlaceKind.canTeleport("Run") then
		if not writeHandoff(handoff) then
			fail(players, "handoff write")
			return
		end
		local placeId = PlaceKind.placeId("Run")
		local okReserve, code = pcall(function()
			return TeleportService:ReserveServer(placeId)
		end)
		if not okReserve or type(code) ~= "string" then
			fail(players, "ReserveServer: " .. tostring(code))
			return
		end
		travelScreen(players, "run", handoff.zoneId, handoff.floor)
		local group = stillHere(players)
		releaseAll(group)
		local options = Instance.new("TeleportOptions")
		options.ReservedServerAccessCode = code
		options:SetTeleportData({ runId = handoff.runId })
		local left = teleportWithRetry(placeId, group, options)
		options:Destroy()
		if #left > 0 then
			reclaimAll(left)
			fail(left, "teleport to run")
		end
		return
	end
	travelScreen(players, "run", handoff.zoneId, handoff.floor)
	local group = stillHere(players)
	if #group == 0 then
		return
	end
	local ok, err = startRunLocally(group, handoff)
	if not ok then
		fail(group, "startRun: " .. tostring(err))
		-- Back to the hub they never really left (depart() already switched hub mode off).
		local Hub = svc("HubService")
		if Hub and PlaceKind.hosts("hub") then
			for _, p in stillHere(group) do
				Hub.arrive(p, { fromRun = false })
			end
		end
	end
end

local function hubTrip(players: { Player })
	if PlaceKind.canTeleport("Hub") then
		travelScreen(players, "hub", nil)
		local group = stillHere(players)
		releaseAll(group)
		-- TeleportData is only a hint for the welcome line; nothing on the hub trusts it.
		local options = Instance.new("TeleportOptions")
		options:SetTeleportData({ from = PlaceKind.get() })
		local left = teleportWithRetry(PlaceKind.placeId("Hub"), group, options)
		options:Destroy()
		if #left > 0 then
			reclaimAll(left)
			fail(left, "teleport to hub")
		end
		return
	end
	if not PlaceKind.hosts("hub") then
		-- e.g. the Run project opened alone in Studio: there is no hub to walk to.
		fail(players, "no hub in this place and no hub place id")
		return
	end
	travelScreen(players, "hub", nil)
	arriveInHubLocally(stillHere(players))
end

local function spawnTrip(players: { Player }, fn: () -> ())
	task.spawn(function()
		local ok, err = xpcall(fn :: any, debug.traceback)
		if not ok then
			warn("[TravelService] trip error:", err)
			fail(stillHere(players), "error")
		end
		release(players)
	end)
end

---------------------------------------------------------------------------------------------
-- Arrival (Run place): gather the party listed in the hand-off, then start one run.

local function startPending(runId: string)
	local pending = pendingRuns[runId]
	if pending == nil or pending.started then
		return
	end
	pending.started = true
	local group = stillHere(pending.arrived)
	if #group == 0 then
		pendingRuns[runId] = nil
		return
	end
	local Party = svc("PartyService")
	if Party and Party.adoptFromHandoff then
		local ok, err = pcall(Party.adoptFromHandoff, pending.handoff)
		if not ok then
			warn("[TravelService] adoptFromHandoff failed:", err)
		end
	end
	local claimed = claim(group)
	local ok, err = startRunLocally(claimed, pending.handoff)
	release(claimed)
	if not ok then
		warn("[TravelService] run start failed:", err)
		TravelService.toHub(claimed)
	end
end

local function allMembersHere(pending: PendingRun): boolean
	for _, userId in pending.handoff.members do
		local p = Players:GetPlayerByUserId(userId)
		if p == nil or not table.find(pending.arrived, p) then
			return false
		end
	end
	return true
end

local function joinRunPlace(player: Player)
	local joinData = player:GetJoinData()
	local data = joinData and joinData.TeleportData
	local runId = if type(data) == "table" then (data :: any).runId else nil
	if type(runId) ~= "string" or #runId == 0 or #runId > MAX_RUN_ID_LENGTH then
		warn("[TravelService] run arrival without a runId; sending to the hub")
		TravelService.toHub({ player })
		return
	end
	local pending = pendingRuns[runId]
	if pending == nil then
		-- First member of this run on this server fetches the hand-off; the others wait for it.
		if fetching[runId] then
			local deadline = os.clock() + Teleport.arriveTimeoutSeconds
			while fetching[runId] and os.clock() < deadline do
				task.wait(ARRIVE_POLL)
			end
			pending = pendingRuns[runId]
		else
			fetching[runId] = true
			local h = readHandoff(runId)
			fetching[runId] = nil
			if h then
				pending = {
					handoff = h,
					arrived = {},
					started = false,
					deadline = os.clock() + Teleport.arriveTimeoutSeconds,
				}
				pendingRuns[runId] = pending
				local created = pending
				task.delay(Teleport.arriveTimeoutSeconds, function()
					if pendingRuns[runId] == created then
						startPending(runId)
					end
				end)
			end
		end
	end
	if not present(player) then
		return
	end
	if pending == nil or not table.find(pending.handoff.members, player.UserId) then
		warn("[TravelService] no valid hand-off for", player.UserId, "; sending to the hub")
		TravelService.toHub({ player })
		return
	end
	handoffs[player] = pending.handoff
	if pending.started then
		-- Late member: join the live run if ZoneService allows it, else the hub keeps their loot safe.
		local Zone = svc("ZoneService")
		if Zone and Zone.joinRun then
			local ok, joined = pcall(Zone.joinRun, player, pending.handoff)
			if ok and joined then
				fireArrived(player, "run")
				return
			end
		end
		TravelService.toHub({ player })
		return
	end
	table.insert(pending.arrived, player)
	if allMembersHere(pending) then
		startPending(runId)
	end
end

local function onProfileLoaded(player: Player, profile: Types.Profile)
	local kind = PlaceKind.get()
	if kind == "Run" then
		task.spawn(joinRunPlace, player)
	elseif kind == "Hub" then
		task.spawn(function()
			local Hub = svc("HubService")
			if Hub then
				local data = player:GetJoinData().TeleportData
				local fromRun = type(data) == "table" and (data :: any).from == "Run"
				Hub.arrive(player, { fromRun = fromRun })
			end
			fireArrived(player, "hub")
		end)
	elseif profile.tutorial.prologueDone then
		-- Prologue place or Dev place: returning players skip the prologue (06 §14).
		TravelService.toHub({ player })
	else
		fireArrived(player, "prologue")
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function TravelService.Init(reg: Types.Registry)
	registry = reg
end

function TravelService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onRequest(Protocol.RequestKind.ReturnToHub, function(player: Player, _arg: any): Types.RequestResult
			local Zone = svc("ZoneService")
			local inRun = PlaceKind.get() == "Run"
				or (Zone ~= nil and Zone.getRun ~= nil and Zone.getRun(player) ~= nil)
			if not inRun then
				return { ok = false, err = "unavailable" }
			end
			if busy[player] then
				return { ok = false, err = "busy" }
			end
			TravelService.toHub({ player })
			return { ok = true }
		end)
		if AntiCheat.onAfk then
			AntiCheat.onAfk(function(player: Player)
				TravelService.toHub({ player }) -- AFK in a run: back to the hub, loot kept (04 §7.1)
			end)
		end
	else
		warn("[TravelService] AntiCheatService missing: ReturnToHub not registered")
	end

	TeleportService.TeleportInitFailed:Connect(
		function(player: Player, result: Enum.TeleportResult, message: string, _placeId: number, _opts: any)
			warn(string.format("[TravelService] TeleportInitFailed %s: %s %s", player.Name, tostring(result), message))
			initFailed[player] = true
		end
	)

	Players.PlayerRemoving:Connect(function(player: Player)
		busy[player] = nil
		handoffs[player] = nil
		initFailed[player] = nil
	end)

	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		Data.onProfileLoaded(onProfileLoaded)
	else
		warn("[TravelService] DataService missing: arrivals are not routed")
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- Run/Prologue -> Hub. ONE TeleportAsync for the whole group (04 §2.1).
function TravelService.toHub(players: { Player })
	local group = claim(players)
	if #group == 0 then
		return
	end
	spawnTrip(group, function()
		hubTrip(group)
	end)
end

-- Hub -> Run. Returns at once; the trip (screen, hand-off, teleport or in-place start) runs async.
function TravelService.toRun(players: { Player }, zoneId: string, partyId: string?): (boolean, string?)
	if zoneDef(zoneId) == nil then
		return false, "zoneLocked"
	end
	if not PlaceKind.canTeleport("Run") and not PlaceKind.hosts("run") then
		return false, "unavailable" -- e.g. the Hub project alone in Studio
	end
	local group = claim(players)
	if #group == 0 then
		return false, "busy"
	end
	local handoff = newHandoff(group, zoneId, partyId)
	local Analytics = svc("AnalyticsService")
	if Analytics then
		for _, p in group do
			Analytics.event(p, "zoneStart:" .. zoneId)
		end
	end
	spawnTrip(group, function()
		runTrip(group, handoff)
	end)
	return true, nil
end

-- Restarts the group's run here with a new hand-off (no teleport, 04 §2.3): "Next Zone" and
-- "Next Floor". makeHandoff builds it from the players still here and the previous party id.
local function restartInPlace(
	group: { Player },
	zoneId: string,
	floor: number?,
	makeHandoff: (here: { Player }, partyId: string?) -> Handoff
)
	local previous = handoffs[group[1]]
	spawnTrip(group, function()
		travelScreen(group, "run", zoneId, floor)
		local here = stillHere(group)
		if #here == 0 then
			return
		end
		local Zone = svc("ZoneService")
		if Zone and Zone.leaveRun then
			for _, p in here do
				Zone.leaveRun(p)
			end
		end
		local handoff = makeHandoff(here, previous and previous.partyId or nil)
		if previous then
			-- Keep the party's leader through the restart.
			local leader = Players:GetPlayerByUserId(previous.leaderUserId)
			if leader and table.find(here, leader) then
				handoff.leaderUserId = previous.leaderUserId
			end
		end
		local ok, err = startRunLocally(here, handoff)
		if not ok then
			fail(here, "restart: " .. tostring(err))
			-- Deferred: spawnTrip releases the group right after this function returns.
			task.defer(TravelService.toHub, here)
		end
	end)
end

-- The "Next Zone" portal: the run restarts here with the next zone (no teleport, 04 §2.3).
function TravelService.toNextZone(players: { Player }, zoneId: string)
	if zoneDef(zoneId) == nil then
		warn("[TravelService] toNextZone: unknown zone", zoneId)
		return
	end
	local group = claim(players)
	if #group == 0 then
		return
	end
	restartInPlace(group, zoneId, nil, function(here: { Player }, partyId: string?): Handoff
		return newHandoff(here, zoneId, partyId)
	end)
end

-- [v3] Hub -> a Prism Climb Floor, or "Next Floor" from inside a climb (restarts in place). Floor
-- rules (climb.unlocked, bestFloor + 1) are PartyService's / ZoneService's; this checks the range
-- and the kill switch so no caller can start a switched-off climb.
function TravelService.toClimb(players: { Player }, floor: number, partyId: string?): (boolean, string?)
	if killed("climb") then
		return false, "featureOff"
	end
	if not isValidFloorNumber(floor) then
		return false, "floorLocked"
	end
	if not PlaceKind.canTeleport("Run") and not PlaceKind.hosts("run") then
		return false, "unavailable"
	end
	local Zone = svc("ZoneService")
	local inRun = PlaceKind.get() == "Run"
	if not inRun and Zone and Zone.getRun then
		for _, p in players do
			if typeof(p) == "Instance" and p:IsA("Player") and Zone.getRun(p) ~= nil then
				inRun = true
				break
			end
		end
	end
	local group = claim(players)
	if #group == 0 then
		return false, "busy"
	end
	local Analytics = svc("AnalyticsService")
	if Analytics then
		for _, p in group do
			Analytics.event(p, "climbStart:" .. floor)
		end
	end
	if inRun then
		restartInPlace(group, Climb.ZoneId, floor, function(here: { Player }, previousParty: string?): Handoff
			return newClimbHandoff(here, floor, partyId or previousParty)
		end)
		return true, nil
	end
	local handoff = newClimbHandoff(group, floor, partyId)
	spawnTrip(group, function()
		runTrip(group, handoff)
	end)
	return true, nil
end

function TravelService.getHandoff(player: Player): Types.PartyHandoff?
	return handoffs[player]
end

function TravelService.onArrived(fn: (Player, string) -> ()): () -> ()
	table.insert(arrivedListeners, fn)
	return function()
		local i = table.find(arrivedListeners, fn)
		if i then
			table.remove(arrivedListeners, i)
		end
	end
end

-- Extra (not in the contract): is this player mid-trip? (PartyService can refuse a second StartZone.)
function TravelService.isTravelling(player: Player): boolean
	return busy[player] == true
end

return TravelService
