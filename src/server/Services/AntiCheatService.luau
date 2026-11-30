--!strict
-- The validation gate (ARCHITECTURE §3.2) plus movement checks, room/station bounds, the AFK rule
-- and soft flags (06 §16.3, §20). This is the ONLY module that listens to client->server remotes.
-- Everything that reaches a handler has passed the rate limit and the type/range/NaN checks
-- (Logic/ArgCheck), so handlers only check game rules. Responses are soft: flags add to
-- cheatScore and are logged; only absurd scores kick, because kids on bad Wi-Fi must never be
-- punished for lag.
--
-- Beta: every Beta Request kind (12-19) also has its own small token bucket on top of the shared
-- Request bucket, so one chatty screen (leaderboard tabs, shop taps) can never starve the others or
-- hammer a DataStore-backed handler. The AFK rule also feeds leaderboard eligibility
-- (wasAfkSince): a climb clear only ranks if no AFK warning or trigger happened during it.
--
-- Room bounds come from the RoomBounds parts every builder tags (prologue, hub, run rooms with
-- live ids "1:r3"), indexed here as plain boxes; Config boxes are only the fallback while a
-- builder has not built yet.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local AntiCheat = require(Shared.Config.AntiCheat)
local Budgets = require(Shared.Config.Budgets)
local Combat = require(Shared.Config.Combat)
local Zones = require(Shared.Config.Zones)
local Hub = require(Shared.Config.Hub)
local Save = require(Shared.Config.Save)
local TokenBucket = require(Shared.Logic.TokenBucket)
local Shapes2D = require(Shared.Logic.Shapes2D)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local ArgCheck = require(Shared.Logic.ArgCheck)
local Trove = require(Shared.Util.Trove)

-- Not in Config yet (reported as contract gaps).
local FLAG_LOG_COOLDOWN = 10 -- seconds between two warn() lines for the same player
local PERSIST_SCORE_EVERY = 30 -- seconds between cheatScore writes to the profile
local NEAR_POINT_SLACK = 2 -- studs added to station/NPC ranges (the client prompt fires at the edge)
local NEAR_POINT_PING_MULT = 1 -- × allowance × RTT/2: a walking hero is a little ahead of the server
local KICK_MESSAGE = "Something went wrong with your connection. Please rejoin!"
-- Per-kind buckets for the Beta Requests (capacity = burst, rate = per second). Keys are
-- Protocol.RequestKind names; a kind without an entry only uses the shared Request bucket.
local REQUEST_KIND_RATES: { [string]: { capacity: number, rate: number } } = {
	EquipBest = { capacity = 2, rate = 1 },
	ClaimWelcomeGift = { capacity = 2, rate = 0.5 },
	BuyCosmetic = { capacity = 2, rate = 0.5 }, -- a purchase prompt per 2 s is plenty
	EquipCosmetic = { capacity = 4, rate = 2 },
	Inspect = { capacity = 3, rate = 1 },
	LeaderboardFetch = { capacity = 2, rate = 0.5 }, -- cached server side; tab spam is pointless
	StartClimb = { capacity = 2, rate = 0.5 },
	ShowoffStage = { capacity = 2, rate = 0.5 },
}

local SE = Protocol.StateEvent

type Bucket = TokenBucket.Bucket

type Burst = { studs: number, expiresAt: number }

type PlayerState = {
	buckets: { [string]: Bucket },
	allowance: number, -- studs per second the server currently expects
	bursts: { Burst },
	lastGood: CFrame?, -- last accepted root CFrame
	lastCheckAt: number,
	teleportUntil: number,
	teleportAt: number, -- os.clock() the last server move began
	teleportTarget: CFrame?, -- where the server put the hero (nil = unknown, e.g. a plain respawn)
	teleportSeq: number, -- bumped by every allowTeleport, so a late spawn read never overrides it
	score: number,
	scoreAt: number, -- os.clock() of the last decay
	lastLogAt: number,
	lastPersistAt: number,
	-- AFK (04 §7.1): only movement and skill input count.
	lastInputAt: number,
	afkX: number, -- position the AFK movement threshold is measured from
	afkZ: number,
	afkHasAnchor: boolean,
	afkWarned: boolean,
	afkFired: boolean,
	lastAfkAt: number, -- os.clock() of the last AFK warning or trigger (-inf = never)
	kindBuckets: { [number]: Bucket }, -- per Request kind (Beta kinds)
	trove: Trove.Trove,
}

-- A RoomBounds part as a plain axis-aligned box (builders never rotate them).
type Box = { roomId: string, cx: number, cz: number, hx: number, hz: number }

local AntiCheatService = {}

local registry: Types.Registry
local states: { [Player]: PlayerState } = {}

local skillHandler: ((Player, number, number, number) -> ())? = nil
local dodgeHandler: ((Player, number, number) -> ())? = nil
local intentHandlers: { [number]: (Player, any) -> () } = {}
local requestHandlers: { [number]: (Player, any) -> Types.RequestResult } = {}
local afkListeners: { (Player) -> () } = {}

local boxesByPart: { [BasePart]: Box } = {}
local boxesByRoom: { [string]: { Box } } = {}
local boxCount = 0

local LIMITS: ArgCheck.Limits = {
	maxString = AntiCheat.MaxStringLength,
	maxId = Save.MaxItemId,
	maxCoord = SnapshotCodec.MAX_COORD,
	settingKeys = Protocol.SettingKeys :: any,
}

-- Every valid enum value, for O(1) checks.
local knownIntent: { [number]: boolean } = {}
for _, v in Protocol.IntentAction do
	if type(v) == "number" then
		knownIntent[v] = true
	end
end
local knownRequest: { [number]: boolean } = {}
for _, v in Protocol.RequestKind do
	if type(v) == "number" then
		knownRequest[v] = true
	end
end
-- RequestKind number -> its bucket rate (only kinds listed in REQUEST_KIND_RATES).
local kindRates: { [number]: { capacity: number, rate: number } } = {}
for name, rate in REQUEST_KIND_RATES do
	local kind = (Protocol.RequestKind :: any)[name]
	if type(kind) == "number" then
		kindRates[kind] = rate
	end
end

---------------------------------------------------------------------------------------------
-- Helpers

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isFiniteVector2(v: any): boolean
	return typeof(v) == "Vector2" and Shapes2D.isFiniteNumber(v.X) and Shapes2D.isFiniteNumber(v.Y)
end

-- Config boxes are { cx, cz, sizeX, sizeZ }.
local function inConfigBox(box: { number }, x: number, z: number): boolean
	return Shapes2D.pointInBox(x, z, box[1], box[2], box[3] / 2, box[4] / 2)
end

local function inBox(b: Box, x: number, z: number): boolean
	return Shapes2D.pointInBox(x, z, b.cx, b.cz, b.hx, b.hz)
end

local function configBoundsFor(roomId: string): { number }?
	if roomId == Hub.id then
		return Hub.bounds
	end
	if roomId == Zones.ArenaReplay.id then
		roomId = Zones.ArenaReplay.room
	end
	local room = (Zones.Prologue.Rooms :: any)[roomId]
	return if room then room.bounds else nil
end

local function currentRoom(player: Player): string?
	local Zone = registry.Services.ZoneService
	if Zone == nil or Zone.getPlayerRoom == nil then
		return nil
	end
	local ok, roomId = pcall(Zone.getPlayerRoom, player)
	return if ok and type(roomId) == "string" then roomId else nil
end

-- Movement uses the union of all rooms: room-change detection in ZoneService can lag a frame
-- behind the character, and the bounds overlap at every doorway and corridor, so the union
-- never false-flags. Before any RoomBounds part exists, the Config boxes stand in.
local function inAnyBounds(x: number, z: number): boolean
	if boxCount > 0 then
		for _, list in boxesByRoom do
			for _, b in list do
				if inBox(b, x, z) then
					return true
				end
			end
		end
		return false
	end
	if inConfigBox(Hub.bounds, x, z) then
		return true
	end
	for _, room in Zones.Prologue.Rooms :: any do
		if inConfigBox(room.bounds, x, z) then
			return true
		end
	end
	return false
end

-- A run room id is "<slot>:<planId>" (Config/Glimmerwood.Run.liveRoomIdFormat).
local function isRunRoom(roomId: string?): boolean
	return roomId ~= nil and string.find(roomId, "^%d+:") ~= nil
end

local function inRun(player: Player): boolean
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getRun then
		local ok, run = pcall(Zone.getRun, player)
		if ok then
			return run ~= nil
		end
	end
	return isRunRoom(currentRoom(player))
end

---------------------------------------------------------------------------------------------
-- RoomBounds index

local function indexPart(inst: Instance)
	if not inst:IsA("BasePart") or boxesByPart[inst] then
		return
	end
	local roomId = inst:GetAttribute(Protocol.Attr.RoomId)
	if type(roomId) ~= "string" then
		return
	end
	local pos, size = inst.Position, inst.Size
	local box: Box = { roomId = roomId, cx = pos.X, cz = pos.Z, hx = size.X / 2, hz = size.Z / 2 }
	boxesByPart[inst] = box
	local list = boxesByRoom[roomId]
	if list == nil then
		list = {}
		boxesByRoom[roomId] = list
	end
	table.insert(list, box)
	boxCount += 1
end

local function unindexPart(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local box = boxesByPart[inst]
	if box == nil then
		return
	end
	boxesByPart[inst] = nil
	boxCount -= 1
	local list = boxesByRoom[box.roomId]
	if list then
		local i = table.find(list, box)
		if i then
			table.remove(list, i)
		end
		if #list == 0 then
			boxesByRoom[box.roomId] = nil
		end
	end
end

---------------------------------------------------------------------------------------------
-- Scores

local function decayScore(st: PlayerState, now: number)
	local dt = now - st.scoreAt
	if dt > 0 then
		st.score = math.max(0, st.score - AntiCheat.Score.decayPerMinute * dt / 60)
		st.scoreAt = now
	end
end

local function persistScore(player: Player, st: PlayerState, now: number, force: boolean)
	if not force and now - st.lastPersistAt < PERSIST_SCORE_EVERY then
		return
	end
	st.lastPersistAt = now
	local Data = registry.Services.DataService
	if Data == nil then
		return
	end
	local profile = Data.getProfile(player)
	if profile == nil then
		return
	end
	-- Keep the worst score seen this session so repeat offenders stand out across sessions.
	profile.flags.cheatScore = math.max(profile.flags.cheatScore or 0, math.floor(st.score))
	profile.flags.lastFlagAt = os.time()
	Data.markDirty(player, "cheatScore")
end

local function addScore(player: Player, reason: string, amount: number)
	local st = states[player]
	if st == nil then
		return
	end
	local now = os.clock()
	decayScore(st, now)
	st.score += amount
	if st.score >= AntiCheat.Score.logAt and now - st.lastLogAt >= FLAG_LOG_COOLDOWN then
		st.lastLogAt = now
		warn(
			string.format(
				"[AntiCheat] %s (%d) score %.0f, last reason: %s",
				player.Name,
				player.UserId,
				st.score,
				reason
			)
		)
		persistScore(player, st, now, false)
	end
	if st.score >= AntiCheat.Score.kickAt then
		persistScore(player, st, now, true)
		player:Kick(KICK_MESSAGE)
	end
end

---------------------------------------------------------------------------------------------
-- Rate limit

local function takeToken(player: Player, remoteName: string): boolean
	local st = states[player]
	if st == nil then
		return false
	end
	local bucket = st.buckets[remoteName]
	if bucket == nil or not TokenBucket.take(bucket, os.clock()) then
		addScore(player, "rateLimit:" .. remoteName, AntiCheat.Score.rateLimit)
		return false
	end
	return true
end

-- The per-kind bucket of a Beta Request (kinds without a rate always pass).
local function takeKindToken(player: Player, kind: number): boolean
	local rate = kindRates[kind]
	local st = states[player]
	if rate == nil or st == nil then
		return true
	end
	local now = os.clock()
	local bucket = st.kindBuckets[kind]
	if bucket == nil then
		bucket = TokenBucket.new(rate.capacity, rate.rate, now)
		st.kindBuckets[kind] = bucket
	end
	if not TokenBucket.take(bucket, now) then
		addScore(player, "rateLimit:Request" .. kind, AntiCheat.Score.rateLimit)
		return false
	end
	return true
end

---------------------------------------------------------------------------------------------
-- AFK (04 §7.1, 06 §20.10)

local function clearAfk(player: Player, st: PlayerState, now: number)
	st.lastInputAt = now
	st.afkFired = false
	if st.afkWarned then
		st.afkWarned = false
		StateEvents.send(player, SE.AfkWarning, { secondsLeft = 0 })
	end
end

local function checkAfk(player: Player, st: PlayerState, now: number, x: number?, z: number?)
	if not inRun(player) then
		-- The clock only runs inside a run; hub and prologue idling is fine.
		st.afkHasAnchor = false
		clearAfk(player, st, now)
		return
	end
	if x and z then
		if not st.afkHasAnchor then
			st.afkX, st.afkZ, st.afkHasAnchor = x, z, true
		elseif Shapes2D.distSq(st.afkX, st.afkZ, x, z) >= AntiCheat.AfkMoveStuds * AntiCheat.AfkMoveStuds then
			st.afkX, st.afkZ = x, z
			clearAfk(player, st, now)
			return
		end
	end
	local idle = now - st.lastInputAt
	if idle >= AntiCheat.AfkSeconds then
		if not st.afkFired then
			st.afkFired = true
			st.lastAfkAt = now
			for _, fn in table.clone(afkListeners) do
				task.spawn(fn, player)
			end
		end
	elseif idle >= AntiCheat.AfkWarnSeconds and not st.afkWarned then
		st.afkWarned = true
		st.lastAfkAt = now
		StateEvents.send(player, SE.AfkWarning, { secondsLeft = math.ceil(AntiCheat.AfkSeconds - idle) })
	end
end

---------------------------------------------------------------------------------------------
-- Remote listeners

local function onUseSkill(player: Player, slot: any, aim: any)
	if not takeToken(player, "UseSkill") then
		return
	end
	if not ArgCheck.isInteger(slot, 1, #Protocol.SlotKey) or not isFiniteVector2(aim) then
		addScore(player, "badArgs:UseSkill", AntiCheat.Score.badArgs)
		return
	end
	local aimX, aimZ = (aim :: Vector2).X, (aim :: Vector2).Y
	if math.abs(aimX) > SnapshotCodec.MAX_COORD or math.abs(aimZ) > SnapshotCodec.MAX_COORD then
		addScore(player, "badArgs:UseSkill", AntiCheat.Score.badArgs)
		return
	end
	local fn = skillHandler
	if fn then
		fn(player, slot, aimX, aimZ)
	end
end

local function onDodge(player: Player, dir: any)
	if not takeToken(player, "Dodge") then
		return
	end
	if not isFiniteVector2(dir) then
		addScore(player, "badArgs:Dodge", AntiCheat.Score.badArgs)
		return
	end
	local dx, dz = (dir :: Vector2).X, (dir :: Vector2).Y
	if math.abs(dx) > SnapshotCodec.MAX_COORD or math.abs(dz) > SnapshotCodec.MAX_COORD then
		addScore(player, "badArgs:Dodge", AntiCheat.Score.badArgs)
		return
	end
	-- normalize returns (0, 0) for a zero vector, which means "use the hero's facing".
	local x, z = Shapes2D.normalize(dx, dz)
	local fn = dodgeHandler
	if fn then
		fn(player, x, z)
	end
end

local function onIntent(player: Player, action: any, arg: any)
	if not takeToken(player, "Intent") then
		return
	end
	if not ArgCheck.isInteger(action, 1, 255) or not knownIntent[action] then
		addScore(player, "badArgs:Intent", AntiCheat.Score.badArgs)
		return
	end
	local ok, clean = ArgCheck.check(Protocol.IntentArg[action], arg, LIMITS)
	if not ok then
		addScore(player, "badArgs:Intent", AntiCheat.Score.badArgs)
		return
	end
	local fn = intentHandlers[action]
	if fn then
		-- A handler error must not kill the remote connection for everyone.
		xpcall(fn, function(err: unknown)
			warn("[AntiCheat] Intent handler", action, "failed:", err)
		end, player, clean)
	end
end

local function onRequest(player: Player, kind: any, arg: any): Types.RequestResult
	if not takeToken(player, "Request") then
		return { ok = false, err = "rateLimited" }
	end
	if not ArgCheck.isInteger(kind, 1, 255) or not knownRequest[kind] then
		addScore(player, "badArgs:Request", AntiCheat.Score.badArgs)
		return { ok = false, err = "badArgs" }
	end
	if not takeKindToken(player, kind) then
		return { ok = false, err = "rateLimited" }
	end
	local okArg, clean = ArgCheck.check(Protocol.RequestArg[kind], arg, LIMITS)
	if not okArg then
		addScore(player, "badArgs:Request", AntiCheat.Score.badArgs)
		return { ok = false, err = "badArgs" }
	end
	local fn = requestHandlers[kind]
	if fn == nil then
		return { ok = false, err = "unavailable" }
	end
	-- A handler error must not surface as a client-side error; answer politely instead.
	local ok, result = pcall(fn, player, clean)
	if not ok then
		warn("[AntiCheat] Request handler", kind, "failed:", result)
		return { ok = false, err = "unavailable" }
	end
	if type(result) ~= "table" then
		return { ok = false, err = "unavailable" }
	end
	return result
end

---------------------------------------------------------------------------------------------
-- Movement checks

local moveTo: (BasePart, CFrame) -> ()

local function snapBack(root: BasePart, st: PlayerState)
	local good = st.lastGood
	if good == nil then
		return
	end
	moveTo(root, good)
end

local function sumBursts(st: PlayerState, now: number): number
	local total = 0
	local list = st.bursts
	for i = #list, 1, -1 do
		local b = list[i]
		if b.expiresAt < now then
			-- Swap-remove: order does not matter.
			list[i] = list[#list]
			list[#list] = nil
		else
			total += b.studs
		end
	end
	return total
end

-- Where a hero with no trusted anchor belongs: the last server move target, else ZoneService's
-- home spot for their mode (hub spawn, run room entrance, prologue room).
local function safeCFrame(player: Player, st: PlayerState): CFrame?
	if st.teleportTarget then
		return st.teleportTarget
	end
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getHomeCFrame then
		local ok, cf = pcall(Zone.getHomeCFrame, player)
		if ok and typeof(cf) == "CFrame" then
			return cf
		end
	end
	return nil
end

function moveTo(root: BasePart, cf: CFrame)
	local character = root.Parent
	if character and character:IsA("Model") then
		character:PivotTo(cf)
	else
		root.CFrame = cf
	end
	root.AssemblyLinearVelocity = Vector3.zero
end

-- Inside the grace window, a position may become the anchor only if it is a legal spot AND (when
-- the server knows where it put the hero) within walking reach of that spot. Otherwise a grace
-- window would let an exploiter pick any in-bounds point as the trusted anchor.
local function acceptableAnchor(st: PlayerState, pos: Vector3, now: number): boolean
	if not inAnyBounds(pos.X, pos.Z) or pos.Y > AntiCheat.MaxRootHeight then
		return false
	end
	local target = st.teleportTarget
	if target == nil then
		return true
	end
	local tp = target.Position
	local reach = st.allowance * math.max(0, now - st.teleportAt) * AntiCheat.SpeedTolerance
		+ AntiCheat.TeleportAnchorSlack
		+ sumBursts(st, now)
	return Shapes2D.distSq(tp.X, tp.Z, pos.X, pos.Z) <= reach * reach
end

local function checkPlayer(player: Player, st: PlayerState, now: number)
	local root = rootOf(player)
	if root == nil then
		st.lastGood = nil
		checkAfk(player, st, now, nil, nil)
		return
	end
	local cf = root.CFrame
	local pos = cf.Position
	local good = st.lastGood
	local elapsed = now - st.lastCheckAt
	st.lastCheckAt = now

	if now < st.teleportUntil then
		-- Grace: skip the speed check, but only a legal spot near the server's target may anchor.
		st.lastGood = if acceptableAnchor(st, pos, now) then cf else nil
		-- A teleport (travel, respawn) is not the player moving: re-anchor the AFK check.
		st.afkHasAnchor = false
		checkAfk(player, st, now, nil, nil)
		return
	end

	if good == nil then
		local target = st.teleportTarget
		if target ~= nil then
			-- Grace is over without an anchor: judge this position as a move from the server's
			-- target since the teleport (normal speed/bounds/height checks below).
			good = target
			st.lastGood = target
			elapsed = now - st.teleportAt
		elseif inAnyBounds(pos.X, pos.Z) and pos.Y <= AntiCheat.MaxRootHeight then
			st.lastGood = cf
			st.afkHasAnchor = false
			checkAfk(player, st, now, nil, nil)
			return
		else
			-- No anchor and an illegal spot after the grace: a violation, not something to wait out.
			addScore(player, if pos.Y > AntiCheat.MaxRootHeight then "height" else "bounds", AntiCheat.Score.bounds)
			local home = safeCFrame(player, st)
			if home then
				moveTo(root, home)
				st.lastGood = home
			end
			return
		end
	end
	local anchor = good :: CFrame

	local gp = anchor.Position
	local dist = math.sqrt(Shapes2D.distSq(gp.X, gp.Z, pos.X, pos.Z))
	-- Bursts stay valid for BurstWindow, so a dodge right before a check still counts.
	local allowed = st.allowance * elapsed * AntiCheat.SpeedTolerance + sumBursts(st, now)
	if dist > allowed then
		snapBack(root, st)
		addScore(player, "speed", AntiCheat.Score.speed)
		return
	end
	if not inAnyBounds(pos.X, pos.Z) then
		snapBack(root, st)
		addScore(player, "bounds", AntiCheat.Score.bounds)
		return
	end
	-- XZ checks alone let a flyer cross over a closed door (ZoneService also gates room changes).
	if pos.Y > AntiCheat.MaxRootHeight then
		snapBack(root, st)
		addScore(player, "height", AntiCheat.Score.height)
		return
	end
	st.lastGood = cf
	st.teleportTarget = nil -- the move is settled; a later anchor loss falls back to ZoneService's home
	checkAfk(player, st, now, pos.X, pos.Z)
end

---------------------------------------------------------------------------------------------
-- Player lifecycle

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local now = os.clock()
	local buckets: { [string]: Bucket } = {}
	for name, rate in Budgets.RemoteRates :: any do
		buckets[name] = TokenBucket.new(rate.capacity, rate.rate, now)
	end
	local st: PlayerState = {
		buckets = buckets,
		allowance = Combat.MoveSpeed,
		bursts = {},
		lastGood = nil,
		lastCheckAt = now,
		teleportUntil = 0,
		teleportAt = 0,
		teleportTarget = nil,
		teleportSeq = 0,
		score = 0,
		scoreAt = now,
		lastLogAt = -math.huge,
		lastPersistAt = -math.huge,
		lastInputAt = now,
		afkX = 0,
		afkZ = 0,
		afkHasAnchor = false,
		afkWarned = false,
		afkFired = false,
		lastAfkAt = -math.huge,
		kindBuckets = {},
		trove = Trove.new(),
	}
	states[player] = st
	-- A fresh character spawns where the server puts it: that first server-side position is the
	-- target, unless a server move (allowTeleport) names a newer one meanwhile.
	st.trove:Connect(player.CharacterAdded, function(character: Model)
		local now = os.clock()
		st.lastGood = nil
		st.teleportUntil = now + AntiCheat.TeleportGraceSeconds
		st.teleportAt = now
		st.teleportTarget = nil
		st.teleportSeq += 1
		local seq = st.teleportSeq
		task.spawn(function()
			local root = character:WaitForChild("HumanoidRootPart", AntiCheat.TeleportGraceSeconds)
			if root and root:IsA("BasePart") and st.teleportSeq == seq and player.Character == character then
				st.teleportTarget = root.CFrame
			end
		end)
	end)
end

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st == nil then
		return
	end
	if st.score >= AntiCheat.Score.logAt then
		persistScore(player, st, os.clock(), true)
	end
	st.trove:Clean()
	states[player] = nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function AntiCheatService.Init(reg: Types.Registry)
	registry = reg
end

function AntiCheatService.Start()
	local remotes = Remotes.get()
	remotes.UseSkill.OnServerEvent:Connect(onUseSkill)
	remotes.Dodge.OnServerEvent:Connect(onDodge)
	remotes.Intent.OnServerEvent:Connect(onIntent)
	remotes.Request.OnServerInvoke = onRequest

	local tag = Protocol.Tag.RoomBounds
	CollectionService:GetInstanceAddedSignal(tag):Connect(indexPart)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(unindexPart)
	for _, inst in CollectionService:GetTagged(tag) do
		indexPart(inst)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < AntiCheat.SpeedCheckInterval then
			return
		end
		acc = 0
		local now = os.clock()
		for player, st in states do
			checkPlayer(player, st, now)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function AntiCheatService.onUseSkill(fn: (Player, number, number, number) -> ())
	skillHandler = fn
end

function AntiCheatService.onDodge(fn: (Player, number, number) -> ())
	dodgeHandler = fn
end

function AntiCheatService.onIntent(action: number, fn: (Player, any) -> ())
	if intentHandlers[action] then
		warn("[AntiCheat] Intent handler replaced for action", action)
	end
	intentHandlers[action] = fn
end

function AntiCheatService.onRequest(kind: number, fn: (Player, any) -> Types.RequestResult)
	if requestHandlers[kind] then
		warn("[AntiCheat] Request handler replaced for kind", kind)
	end
	requestHandlers[kind] = fn
end

-- Inside the RoomBounds of the player's current room (ZoneService live ids), for positional
-- checks such as pickups, fountains, pings and revive rings. Without ZoneService, any room counts.
function AntiCheatService.inRoomBounds(player: Player, x: number, z: number): boolean
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return false
	end
	local roomId = currentRoom(player)
	if roomId == nil then
		return inAnyBounds(x, z)
	end
	local list = boxesByRoom[roomId]
	if list then
		for _, b in list do
			if inBox(b, x, z) then
				return true
			end
		end
		return false
	end
	local box = configBoundsFor(roomId)
	if box == nil then
		-- An unknown room (builder not done yet) must not block play: fall back to the union.
		return inAnyBounds(x, z)
	end
	return inConfigBox(box, x, z)
end

-- Station/NPC distance check (06 §20.2-3): the server's view of the hero's root within `range`
-- of (x, z), with a small slack for the prompt edge and the hero's lead over the server.
function AntiCheatService.nearPoint(player: Player, x: number, z: number, range: number): boolean
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z) and Shapes2D.isFiniteNumber(range)) then
		return false
	end
	local root = rootOf(player)
	if root == nil then
		return false
	end
	local st = states[player]
	local lead = 0
	if st then
		lead = st.allowance * math.min(player:GetNetworkPing(), Combat.Lag.maxRewind) * NEAR_POINT_PING_MULT
	end
	local reach = math.max(0, range) + NEAR_POINT_SLACK + lead
	local p = root.Position
	return Shapes2D.distSq(p.X, p.Z, x, z) <= reach * reach
end

-- Skill input resets the AFK timer (movement is measured here).
function AntiCheatService.noteInput(player: Player)
	local st = states[player]
	if st then
		clearAfk(player, st, os.clock())
	end
end

-- Fires once per AFK stretch (AfkSeconds without movement/skill input, in a run only).
function AntiCheatService.onAfk(fn: (Player) -> ()): () -> ()
	table.insert(afkListeners, fn)
	return function()
		local i = table.find(afkListeners, fn)
		if i then
			table.remove(afkListeners, i)
		end
	end
end

-- [v3] Leaderboard eligibility: an AFK warning or trigger happened at or after os.clock() `since`
-- (a climb's start). Unknown players count as AFK so a clear is never ranked by mistake.
function AntiCheatService.wasAfkSince(player: Player, since: number): boolean
	local st = states[player]
	if st == nil then
		return true
	end
	if not Shapes2D.isFiniteNumber(since) then
		return st.lastAfkAt > -math.huge
	end
	return st.lastAfkAt >= since
end

function AntiCheatService.grantBurst(player: Player, studs: number)
	local st = states[player]
	if st == nil or not Shapes2D.isFiniteNumber(studs) or studs <= 0 then
		return
	end
	table.insert(st.bursts, { studs = studs, expiresAt = os.clock() + AntiCheat.BurstWindow })
end

function AntiCheatService.setMoveAllowance(player: Player, studsPerSecond: number)
	local st = states[player]
	if st == nil or not Shapes2D.isFiniteNumber(studsPerSecond) then
		return
	end
	st.allowance = math.max(0, studsPerSecond)
end

-- A server move is about to happen. `target` = where the server puts the hero: only a spot near
-- it may become the new anchor, and after the grace a hero who never got there is judged from it.
function AntiCheatService.allowTeleport(player: Player, target: CFrame?)
	local st = states[player]
	if st == nil then
		return
	end
	local now = os.clock()
	st.teleportUntil = now + AntiCheat.TeleportGraceSeconds
	st.teleportAt = now
	st.teleportTarget = if typeof(target) == "CFrame" then target else nil
	st.teleportSeq += 1
	st.lastGood = nil
	st.afkHasAnchor = false
end

function AntiCheatService.flag(player: Player, reason: string, score: number)
	if not Shapes2D.isFiniteNumber(score) or score <= 0 then
		return
	end
	addScore(player, reason, score)
end

-- Current decayed score, for QA in Studio.
function AntiCheatService.getScore(player: Player): number
	local st = states[player]
	if st == nil then
		return 0
	end
	decayScore(st, os.clock())
	return st.score
end

return AntiCheatService
