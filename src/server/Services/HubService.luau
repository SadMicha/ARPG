--!strict
-- Lumen Square's rules (docs/tech/ARCHITECTURE.md §5.15; 04 §2; 05 §3.1, §4.5).
-- One sentence: who is in the hub, who stands at which station, which stations they have unlocked,
-- and what Lumi says when they arrive.
--
-- Station prompts only INFORM: the server re-checks range (StationRange), hub membership and the
-- unlock ladder, then tells the client which UI to open; every state-changing station action
-- (Forge Upgrade, StashMove, ClaimDaily, SwitchHero, Respec) re-checks isAtStation / isInHub in its
-- owner service. Lit/dim/padlock markers are drawn on the client; the server publishes the "glow"
-- station (newest unlocked, never opened) as a player attribute so every client agrees.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Hub = require(Shared.Config.Hub)
local Lumi = require(Shared.Config.Lumi)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Enemies = require(Shared.Config.Enemies)
local Progression = require(Shared.Config.Progression)
local Heroes = require(Shared.Config.Heroes)
local AntiCheatConfig = require(Shared.Config.AntiCheat)
local Trove = require(Shared.Util.Trove)
local PlaceKind = require(Shared.Util.PlaceKind)

local SE = Protocol.StateEvent

-- Player attributes the client reads (replicated, cheap, no new remote).
local ATTR_GLOW_STATION = Protocol.PlayerAttr.HubGlowStation
local ATTR_PRISM_GLOW = Protocol.PlayerAttr.PrismGlow
local ATTR_IN_HUB = Protocol.PlayerAttr.InHub
-- A prompt spammer gets one answer per this many seconds (the remote gate does not see prompts).
local PROMPT_COOLDOWN = 0.3
-- Prompt range is measured by the client from the anchor's surface; allow a little slack.
local RANGE_SLACK = 2
-- Coralcrest Shores is the second island (Beta): shown on the Map as a locked pin.
local NEXT_ISLAND = { id = "Coralcrest", name = "Coralcrest Shores" }
-- A repeat arrive() inside this window (Travel + Zone both reacting to one event) is ignored.
local ARRIVE_DEBOUNCE = 2
local STREAM_TIMEOUT = 2

local HubService = {}

type PlayerState = {
	trove: Trove.Trove,
	inHub: boolean,
	arrivedAt: number,
	arrivals: number, -- this session
	lastPromptAt: number,
	opened: { [string]: boolean }, -- stations triggered this session (glow off before the ack lands)
	lastLumiKey: string?,
	bossesAtDepart: { [string]: boolean }?, -- for the "island healed" line after an in-place return
}

local registry: Types.Registry
local states: { [Player]: PlayerState } = {}
local stationListeners: { (Player, string) -> () } = {}
local unlockLevel: { [string]: number } = {} -- unlock id -> ladder level
local biomeBossKey: string? = nil

-- Which Simple Mode first open retires a station's glow (05 §3.1 step 3).
local FIRST_OPEN: { [string]: string } = {
	map = Protocol.FirstOpen.Map,
	hero = Protocol.FirstOpen.Hero,
	stash = Protocol.FirstOpen.Stash,
	board = Protocol.FirstOpen.Board,
	forge = Protocol.FirstOpen.Forge,
}

-- Level-up unlocks that are hub moments: Lumi says one line (05 §3.1 step 1-2).
local UNLOCK_LINE: { [string]: string } = {
	party = "partyUnlocked",
	forge = "forgeUnlocked",
	dailyGoals = "dailyUnlocked",
	secondHero = "secondHero",
}

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function inHubBounds(x: number, z: number): boolean
	local b = Hub.bounds
	return math.abs(x - b[1]) <= b[3] / 2 and math.abs(z - b[2]) <= b[4] / 2
end

local function getState(player: Player): PlayerState?
	return states[player]
end

local function ensureState(player: Player): PlayerState
	local st = states[player]
	if st == nil then
		local created: PlayerState = {
			trove = Trove.new(),
			inHub = false,
			arrivedAt = -math.huge,
			arrivals = 0,
			lastPromptAt = -math.huge,
			opened = {},
			lastLumiKey = nil,
			bossesAtDepart = nil,
		}
		states[player] = created
		st = created
	end
	assert(st ~= nil, "unreachable")
	return st
end

local function profileOf(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function isUnlocked(player: Player, unlockId: string): boolean
	local Prog = svc("ProgressionService")
	if Prog == nil then
		return false
	end
	return Prog.isUnlocked(player, unlockId) == true
end

local function stationDef(stationId: string): any
	return (Hub.Stations :: any)[stationId]
end

local function firstOpenDone(profile: Types.Profile?, stationId: string): boolean
	local key = FIRST_OPEN[stationId]
	if key == nil or profile == nil then
		return true -- the Shop has no Simple Mode; it never glows in Alpha
	end
	local opens = profile.tutorial.firstOpens
	return opens ~= nil and opens[key] == true
end

---------------------------------------------------------------------------------------------
-- Glow + Prism attributes

local function biomeBossesBeaten(profile: Types.Profile?): number
	if profile == nil or biomeBossKey == nil then
		return 0
	end
	return if profile.world.bossesBeaten[biomeBossKey] then 1 else 0
end

local function refreshAttributes(player: Player)
	local st = getState(player)
	if st == nil or player.Parent ~= Players then
		return
	end
	local profile = profileOf(player)
	local best: string? = nil
	local bestLevel = -1
	for _, id in Hub.StationOrder do
		local def = stationDef(id)
		if def.placeholder ~= true and isUnlocked(player, def.unlock) then
			local level = unlockLevel[def.unlock] or 0
			if not firstOpenDone(profile, id) and not st.opened[id] and level > bestLevel then
				best, bestLevel = id, level
			end
		end
	end
	player:SetAttribute(ATTR_GLOW_STATION, best or "")
	player:SetAttribute(ATTR_PRISM_GLOW, math.clamp(biomeBossesBeaten(profile) * Hub.Prism.glowPerBiome, 0, 1))
	player:SetAttribute(ATTR_IN_HUB, st.inHub)
end

---------------------------------------------------------------------------------------------
-- Lumi

local function sendLumi(player: Player, key: string)
	local text = (Lumi.Hub :: any)[key]
	if type(text) ~= "string" then
		return
	end
	local st = getState(player)
	if st then
		st.lastLumiKey = key
	end
	StateEvents.send(player, SE.LumiLine, { key = key, text = text })
end

-- The one line for this arrival: the newest thing to do, else a hello (04 §10, 05 §3).
local function arrivalLine(player: Player, st: PlayerState, fromRun: boolean): string?
	local profile = profileOf(player)
	if profile == nil then
		return nil
	end
	if not firstOpenDone(profile, "map") then
		return "firstArrival"
	end
	-- Biome boss beaten during the run we just came back from (in-place travel only: a teleport
	-- starts a fresh server and has no "before" picture, so the line is skipped there).
	local before = st.bossesAtDepart
	st.bossesAtDepart = nil
	if
		fromRun
		and before
		and biomeBossKey
		and not before[biomeBossKey]
		and profile.world.bossesBeaten[biomeBossKey]
	then
		return "islandHealed"
	end
	if isUnlocked(player, "forge") and not firstOpenDone(profile, "forge") then
		return "forgeUnlocked"
	end
	if isUnlocked(player, "dailyGoals") and not firstOpenDone(profile, "board") then
		return "dailyUnlocked"
	end
	if isUnlocked(player, "party") and not firstOpenDone(profile, "board") then
		return "partyUnlocked"
	end
	if isUnlocked(player, "secondHero") and not firstOpenDone(profile, "hero") then
		local count = 0
		for _ in profile.heroes do
			count += 1
		end
		if count < #Heroes.Playable then
			return "secondHero"
		end
	end
	if st.arrivals == 1 and not fromRun then
		return "welcomeBack"
	end
	return nil
end

---------------------------------------------------------------------------------------------
-- Moving heroes

local function placeAtSpawn(player: Player)
	local root = rootOf(player)
	local character = player.Character
	if root == nil or character == nil then
		return -- CharacterAdded places them
	end
	local Builder = svc("HubBuilder")
	local cf: CFrame = if Builder then Builder.getSpawnCFrame() else CFrame.new(Hub.spawn[1], 3.5, Hub.spawn[2])
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.allowTeleport(player)
	end
	-- Stream the plaza in first (06 §18) so the hero never lands on a missing floor.
	pcall(function()
		player:RequestStreamAroundAsync(cf.Position, STREAM_TIMEOUT)
	end)
	if player.Character ~= character then
		return
	end
	root.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(cf)
end

local function applyHubMode(player: Player)
	local Combat = svc("CombatService")
	if Combat then
		Combat.setHubMode(player, true)
	end
	local Rig = svc("HeroRigService")
	if Rig and Rig.setJumpEnabled then
		Rig.setJumpEnabled(player, true) -- the hub is the one place with jumping (05 §4.5)
	end
end

local function applyLighting(player: Player)
	local World = svc("WorldBuilder")
	if World == nil then
		return
	end
	if World.applyLightingFor then
		World.applyLightingFor(player, Hub.lighting)
	elseif World.applyLightingPreset then
		World.applyLightingPreset(Hub.lighting)
	end
end

local function onCharacterAdded(player: Player, character: Model)
	local st = getState(player)
	if st == nil or not st.inHub then
		return
	end
	-- A rebuilt rig (hero switch) keeps its spot; only a character outside the plaza is moved.
	task.defer(function()
		if player.Character ~= character then
			return
		end
		local root = character:FindFirstChild("HumanoidRootPart")
		if root == nil then
			root = character:WaitForChild("HumanoidRootPart", 5)
		end
		if root == nil or not root:IsA("BasePart") or player.Character ~= character then
			return
		end
		if not inHubBounds(root.Position.X, root.Position.Z) then
			placeAtSpawn(player)
		end
		applyHubMode(player)
	end)
end

---------------------------------------------------------------------------------------------
-- Stations

local function fireStation(player: Player, stationId: string)
	for _, fn in table.clone(stationListeners) do
		local ok, err = pcall(fn :: any, player, stationId)
		if not ok then
			warn("[HubService] onStationTriggered listener error:", err)
		end
	end
end

local function onPromptTriggered(prompt: ProximityPrompt, player: Player)
	local anchor = prompt.Parent
	if anchor == nil or not anchor:IsA("BasePart") then
		return
	end
	local interactId = anchor:GetAttribute(Protocol.Attr.InteractId)
	if interactId == Protocol.InteractId.Lumi then
		if HubService.isInHub(player) then
			local st = getState(player)
			local key = (st and arrivalLine(player, st, false)) or "followPath"
			sendLumi(player, key)
		end
		return
	end
	local stationId = anchor:GetAttribute(Protocol.Attr.StationId)
	if type(stationId) ~= "string" or stationDef(stationId) == nil then
		return
	end
	local st = getState(player)
	if st == nil then
		return
	end
	local now = os.clock()
	if now - st.lastPromptAt < PROMPT_COOLDOWN then
		return
	end
	st.lastPromptAt = now
	if not HubService.isAtStation(player, stationId) then
		return -- out of range or not in the hub: the prompt was spoofed or stale
	end
	local def = stationDef(stationId)
	local unlocked = HubService.isStationUnlocked(player, stationId)
	-- The client opens the station UI from its own prompt hook (HubController, contract §5.15);
	-- this side only records the visit and re-checks range and unlock for the Board refresh.
	if not unlocked or def.placeholder == true then
		return
	end
	st.opened[stationId] = true
	refreshAttributes(player)
	if stationId == Protocol.StationId.Board then
		local Daily = svc("DailyService")
		if Daily and Daily.refresh then
			task.spawn(Daily.refresh, player)
		end
	end
	fireStation(player, stationId)
end

---------------------------------------------------------------------------------------------
-- Map data (Protocol GetMapData "hub" shape)

local function zoneEntry(zoneId: string, profile: Types.Profile, power: number): { [string]: any }
	local z = (Glimmerwood.Zones :: any)[zoneId]
	local unlocked = profile.world.unlockedZones[zoneId] == true
	local cleared = profile.world.zonesCleared ~= nil and profile.world.zonesCleared[zoneId] == true
	if not cleared and z.boss and profile.world.bossesBeaten[z.boss] then
		cleared = true
	end
	local status = "ok"
	if not unlocked then
		status = "locked"
	elseif power < z.recommendedPower then
		status = "hard"
	end
	local boss = (Enemies :: any)[z.boss]
	return {
		id = zoneId,
		name = z.name,
		unlocked = unlocked,
		cleared = cleared,
		recommendedPower = z.recommendedPower,
		status = status,
		boss = z.boss,
		bossName = if boss then boss.name else nil,
		baseLevel = z.baseLevel,
	}
end

local function onGetMapData(player: Player, _arg: any): Types.RequestResult
	local Zone = svc("ZoneService")
	if Zone and Zone.getRun and Zone.getRun(player) ~= nil then
		local data = if Zone.getRoomMap then Zone.getRoomMap(player) else nil
		if data == nil then
			return { ok = false, err = "unavailable" }
		end
		return { ok = true, data = data }
	end
	if not HubService.isInHub(player) then
		return { ok = false, err = "notInHub" }
	end
	return { ok = true, data = HubService.getMapData(player) }
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st then
		st.trove:Clean()
		states[player] = nil
	end
end

local function onPlayerAdded(player: Player)
	local st = ensureState(player)
	-- In the Hub place everyone is in the hub from the first frame (TravelService.arrive follows
	-- once the profile loads); in the Dev place only after arrive().
	if PlaceKind.get() == "Hub" then
		st.inHub = true
	end
	st.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(player, character)
	end)
end

local function buildUnlockLevels()
	for _, step in Progression.UnlockLadder do
		for _, id in step.system do
			unlockLevel[id] = unlockLevel[id] or step.level
		end
		for _, id in step.quiet do
			unlockLevel[id] = unlockLevel[id] or step.level
		end
	end
	-- The biome boss = the boss of the zone with no "next" (Old Thornhorn for Glimmerwood).
	for _, zoneId in Glimmerwood.ZoneOrder do
		local z = (Glimmerwood.Zones :: any)[zoneId]
		if z.next == nil then
			biomeBossKey = z.boss
		end
	end
end

function HubService.Init(reg: Types.Registry)
	registry = reg
	buildUnlockLevels()
end

function HubService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		-- Registered everywhere: in a run the same request returns the room map (§3.3).
		AntiCheat.onRequest(Protocol.RequestKind.GetMapData, onGetMapData)
	else
		warn("[HubService] AntiCheatService missing: GetMapData not registered")
	end
	if not PlaceKind.hosts("hub") then
		return
	end

	ProximityPromptService.PromptTriggered:Connect(onPromptTriggered)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local Prog = svc("ProgressionService")
	if Prog and Prog.onLevelUp then
		Prog.onLevelUp(function(player: Player, _level: number, unlocks: { string })
			if not HubService.isInHub(player) then
				return -- the line waits for the next hub arrival (arrivalLine)
			end
			for _, id in unlocks do
				local key = UNLOCK_LINE[id]
				if key and not (Progression.NotYetLive :: any)[id] then
					sendLumi(player, key)
					break -- one new thing per level (04 §2.2)
				end
			end
			refreshAttributes(player)
		end)
	end
	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			ensureState(player)
			refreshAttributes(player)
		end)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- Place the player in Lumen Square and switch everything to hub mode. Yields briefly (streaming).
function HubService.arrive(player: Player, opts: { fromRun: boolean? }?)
	if not PlaceKind.hosts("hub") then
		warn("[HubService] arrive called in a place without the hub")
		return
	end
	if player.Parent ~= Players then
		return
	end
	local st = ensureState(player)
	local now = os.clock()
	if st.inHub and now - st.arrivedAt < ARRIVE_DEBOUNCE then
		return
	end
	local fromRun = opts ~= nil and opts.fromRun == true
	st.inHub = true
	st.arrivedAt = now
	st.arrivals += 1

	applyHubMode(player)
	placeAtSpawn(player)
	if player.Parent ~= Players then
		return
	end
	StateEvents.send(player, SE.Room, { roomId = Hub.id, state = "cleared" })
	applyLighting(player)
	refreshAttributes(player)

	local key = arrivalLine(player, st, fromRun)
	if key then
		sendLumi(player, key)
	end
	local Prog = svc("ProgressionService")
	if Prog and Prog.offerSparks then
		Prog.offerSparks(player)
	end
	local Daily = svc("DailyService")
	if Daily and Daily.refresh then
		task.spawn(Daily.refresh, player)
	end
	local Analytics = svc("AnalyticsService")
	if Analytics then
		Analytics.funnel(player, Protocol.Funnel.HubReached)
	end
end

-- Extra (not in the contract; used by TravelService): the player leaves the hub for a run in the
-- same place. Remembers the bosses beaten so far for the "island healed" line on the way back.
function HubService.depart(player: Player)
	local st = getState(player)
	if st == nil then
		return
	end
	st.inHub = false
	local profile = profileOf(player)
	st.bossesAtDepart = if profile then table.clone(profile.world.bossesBeaten) else nil
	player:SetAttribute(ATTR_IN_HUB, false)
end

function HubService.isInHub(player: Player): boolean
	if not PlaceKind.hosts("hub") then
		return false
	end
	local st = getState(player)
	return st ~= nil and st.inHub
end

function HubService.isAtStation(player: Player, stationId: string): boolean
	if not HubService.isInHub(player) then
		return false
	end
	local def = stationDef(stationId)
	if def == nil then
		return false
	end
	local x, z = def.pos[1], def.pos[2]
	local Builder = svc("HubBuilder")
	local anchor = Builder and Builder.getStationAnchor(stationId)
	if anchor then
		x, z = anchor.Position.X, anchor.Position.Z
	end
	local range = AntiCheatConfig.StationRange + RANGE_SLACK
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat and AntiCheat.nearPoint then
		return AntiCheat.nearPoint(player, x, z, range) == true
	end
	-- Fallback until AntiCheatService.nearPoint lands: same rule (06 §20.2-3), done here.
	local root = rootOf(player)
	if root == nil then
		return false
	end
	local p = root.Position
	if not inHubBounds(p.X, p.Z) then
		return false
	end
	local dx, dz = p.X - x, p.Z - z
	return dx * dx + dz * dz <= range * range
end

function HubService.isStationUnlocked(player: Player, stationId: string): boolean
	local def = stationDef(stationId)
	return def ~= nil and isUnlocked(player, def.unlock)
end

-- Extras (not in the contract; for ProgressionService's SwitchHero / Respec gates, 02 §1.2 / §5).
function HubService.canSwitchHero(player: Player): (boolean, string?)
	if not HubService.isInHub(player) then
		return false, "notInHub"
	end
	if not HubService.isStationUnlocked(player, Protocol.StationId.Hero) then
		return false, "locked"
	end
	if not HubService.isAtStation(player, Protocol.StationId.Hero) then
		return false, "notInHub"
	end
	return true, nil
end

function HubService.canRespec(player: Player): (boolean, string?)
	if not HubService.isInHub(player) then
		return false, "notInHub"
	end
	return true, nil
end

function HubService.getMapData(player: Player): { [string]: any }
	local profile = profileOf(player)
	local islands = {}
	if profile then
		local Inventory = svc("InventoryService")
		local power = if Inventory then Inventory.getPower(player) else 0
		local zones = {}
		local anyUnlocked = false
		for _, zoneId in Glimmerwood.ZoneOrder do
			local entry = zoneEntry(zoneId, profile, power)
			anyUnlocked = anyUnlocked or entry.unlocked
			table.insert(zones, entry)
		end
		table.insert(islands, {
			id = Glimmerwood.Biome.id,
			name = Glimmerwood.Biome.name,
			unlocked = anyUnlocked,
			zones = zones,
		})
	end
	table.insert(islands, { id = NEXT_ISLAND.id, name = NEXT_ISLAND.name, unlocked = false, zones = {} })
	return { islands = islands }
end

function HubService.lumi(player: Player, key: string)
	sendLumi(player, key)
end

function HubService.onStationTriggered(fn: (Player, string) -> ()): () -> ()
	table.insert(stationListeners, fn)
	return function()
		local i = table.find(stationListeners, fn)
		if i then
			table.remove(stationListeners, i)
		end
	end
end

return HubService
