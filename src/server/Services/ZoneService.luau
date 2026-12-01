--!strict
-- Where each hero is and what the world asks of them next (docs/tech/ARCHITECTURE.md §5.14, 04 §3.5,
-- 05 §2).
--
--   * Rooms: a 4 Hz poll maps the hero's position to a room id (prologue ids, "hub", or live run
--     ids such as "1:r3"); the current room is sticky where bounds overlap at doorways. A forward
--     change needs the doors in between open (server-side door gating against noclip).
--   * Prologue (v1): one tutorial beat at a time, scripted levels, the dodge lesson, Old
--     Crackshell, the portal home. Hosted by the Prologue and Dev places.
--   * [v2] Glimmerwood runs: startRun turns a PartyHandoff into a seeded RoomPlan, has
--     GlimmerwoodBuilder build it in a slot, places the party and runs the rooms in order: fight and
--     elite waves (inside the 40-enemy budget), bonus rooms (Treasure / Crystal Smash / Lantern
--     Guard), the mini-boss or Old Thornhorn, the loot fountain and the Hub / Next Zone portals.
--     Hosted by the Run place (slot 1) and the Dev place (slots 1..Places.Dev.RunSlots).
--   * [v3] Coralcrest Shores runs use the same flow with CoralcrestBuilder, plus the tide-pool hazard
--     (heroes standing in a pool are Slowed) and Queen Clatterclaw, whose defeat plays the wordless
--     launch ending once per player and opens Prism Climb.
--   * [v3] Prism Climb floors: a run of a launch biome built by ClimbBuilder at Climb.BaseLevel, with
--     the floor multiplier and the climb's one Twist on every spawn, a server-side clear timer from
--     room 1, the Crack Keeper on top, and the clear sent to LeaderboardService (it validates).
--   * [v3] Loot Sweep on every room clear (LootService.sweepRoom) and Lumi's Lantern (party wipes on a
--     story boss are counted per player; the next attempt is lit; never in a climb).
--   * The hub belongs to HubService; ZoneService only notices a hero standing in it (room "hub").
--
-- Travel between areas goes through TravelService (real teleports or in-place moves). ZoneService
-- only falls back to moving characters itself when TravelService is missing, so Studio keeps
-- booting while services land.
--
-- The prologue's doors, portal, lighting and slow motion are shared world state, so the Prologue
-- place runs one player (Config/Places). In the Dev place several players can share the cove.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Zones = require(Shared.Config.Zones)
local Enemies = require(Shared.Config.Enemies)
local CombatConfig = require(Shared.Config.Combat)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Skills = require(Shared.Config.Skills)
local Progression = require(Shared.Config.Progression)
local AntiCheatConfig = require(Shared.Config.AntiCheat)
local Places = require(Shared.Config.Places)
local UIConfig = require(Shared.Config.UI)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local HubConfig = require(Shared.Config.Hub)
local Lumi = require(Shared.Config.Lumi)
local Loot = require(Shared.Config.Loot)
local Budgets = require(Shared.Config.Budgets)
local LightingConfig = require(Shared.Config.Lighting)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local LanternConfig = require(Shared.Config.Lantern)
local Shapes2D = require(Shared.Logic.Shapes2D)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local Twists = require(Shared.Logic.Twists)
local Lantern = require(Shared.Logic.Lantern)
local RoomPlan = require(Shared.Logic.RoomPlan)
local Rng = require(Shared.Logic.Rng)
local PartyScaling = require(Shared.Logic.PartyScaling)
local Damage = require(Shared.Logic.Damage)
local LootRoll = require(Shared.Logic.LootRoll)
local PlaceKind = require(Shared.Util.PlaceKind)
local Trove = require(Shared.Util.Trove)

local Beat = Protocol.TutorialBeat
local SE = Protocol.StateEvent
local Prologue = Zones.Prologue

-- Module constants, grouped in one table to keep the chunk under Luau's 200-local register limit.
local K = {
	GRAB_FAILSAFE_SECONDS = Items.GroundLootLifetime + Prologue.Flow.grabFailsafeExtraSeconds,

	-- Run biomes: Config module -> the builder that builds it (Prism Climb floors use ClimbBuilder).
	BIOMES = {
		Glimmerwood = { cfg = Glimmerwood, builder = "GlimmerwoodBuilder" },
		Coralcrest = { cfg = Coralcrest, builder = "CoralcrestBuilder" },
	} :: { [string]: { cfg: any, builder: string } },
	CLIMB_BUILDER = "ClimbBuilder",
	CLIMB_LIGHTING = "PrismClimb", -- Config/Lighting.Presets key

	-- Run tuning Config does not hold yet (reported as contract gaps).
	FIRST_WAVE_DELAY = 2.5, -- seconds after the party lands before room 1's first wave
	RUN_PLACE_TIMEOUT = 12, -- seconds startRun waits for every hero to be placed
	PARTY_SPREAD = 3, -- studs between heroes landing together
	TREASURE_OPEN_RADIUS = 6, -- a living hero this close opens the Treasure chest
	CRYSTAL_HIT_REACH = 10, -- a skill cast this close to a smash crystal hits it
	CRYSTAL_MIN_COEF = 0.6, -- summon-only skills (coef 0) still chip a crystal when cast next to it
	BONUS_PUSH_SECONDS = 1, -- BonusRoom progress updates at most this often
	RETURNING_GRACE = 3, -- Dev place: seconds a returning player waits for TravelService before we route them
	PORTAL_RETRY_SECONDS = 5, -- a failed portal trip re-arms the portals after this long
	GEOMETRY_LINGER = 6, -- an emptied run's rooms stay this long, so nobody falls during the travel screen
	SPAWN_EDGE_MARGIN = 3, -- enemies never spawn closer than this to a room wall
	ENTRANCE_INSET = 2, -- respawn/entrance point this far inside a run room's entrance
	TWIST_BANNER_SECONDS = 2.5, -- [v3] extra calm before room 1 while the Twist banner shows

	MODE_NONE = "none", -- just joined, or travelling between areas
	MODE_PROLOGUE = "prologue",
	MODE_HUB = "hub",
	MODE_RUN = "run",

	-- The door a prologue room locks behind the hero while it fights. The arena has none on purpose:
	-- its entrance is the respawn point and "the arena door stays open" (Config/Zones).
	ENTRY_DOOR = { room1 = "doorStart", room2 = "door1" } :: { [string]: string },
}

type Record = Types.EnemyRecord

type RoomRun = {
	state: string, -- "idle" | "fighting" | "cleared"
	wave: number, -- index into Prologue.Waves[roomId]; 0 = none yet
	waveActive: boolean, -- spawned and not yet cleared
}

-- One enemy waiting for room under Budgets.MaxActiveEnemies.
type SpawnReq = { enemy: string, x: number, z: number, elite: boolean, modifier: number? }

type Crystal = { part: BasePart?, x: number, z: number, hp: number, broken: boolean }

type BonusState = {
	kind: string,
	progress: number,
	goal: number,
	endsAt: number?, -- os.clock() deadline (Crystal Smash)
	crystals: { Crystal },
	chest: BasePart?,
	circleX: number,
	circleZ: number,
	elapsed: number, -- Lantern Guard: seconds since the room started (drives the waves)
	nextWaveAt: number,
	spawnIndex: number,
	lastPushAt: number,
	finished: boolean,
}

type RunRoom = {
	plan: Types.RoomPlan,
	liveId: string,
	state: string, -- "idle" | "fighting" | "cleared"
	wave: number,
	waveActive: boolean,
	queue: { SpawnReq },
	bonus: BonusState?,
}

type Fountain = { x: number, z: number, roomId: string }

-- [v3] What a Prism Climb floor adds to a run.
type ClimbRun = {
	floor: number,
	twistId: string?,
	twist: any?, -- Config/Climb.Twists entry (Logic/Twists.Twist)
	mult: number, -- ClimbScaling.mult: enemy Health and damage
	timerStart: number?, -- os.clock() when room 1 started (the clear time starts here)
}

type Run = {
	slot: number,
	zoneId: string,
	zone: any, -- the biome Config's Zones[zoneId] (a climb: ClimbScaling.planSource's zone)
	biome: string, -- [v3] "Glimmerwood" | "Coralcrest" (a climb: the biome its rooms come from)
	cfg: any, -- [v3] the biome-shaped Config the plan came from (Run, Bonus, Arena)
	builder: string, -- [v3] registry name of the builder that built it
	climb: ClimbRun?, -- [v3] nil outside Prism Climb
	spawnMods: Types.SpawnOpts?, -- [v3] climb multipliers copied onto every spawn (roomId unused)
	pools: { { number } }, -- [v3] tide pools { x, z, r } (Coralcrest rooms; CombatService Slows)
	lanternOn: boolean, -- [v3] Lumi's Lantern lit for this attempt
	ending: boolean, -- [v3] the launch ending is playing: portals wait for it
	plan: Types.ZoneRunPlan,
	handoff: Types.PartyHandoff,
	players: { Player },
	rooms: { RunRoom },
	byLive: { [string]: number }, -- live room id -> index
	leaderUserId: number,
	alive: boolean,
	trove: Trove.Trove,
	startedAt: number,
	rng: any, -- Logic/Rng instance (LootRoll.RngLike) for bonus-room Gold jitter
	boss: Record?,
	bossKey: string,
	cleared: boolean,
	portalsOpen: boolean,
	leaving: boolean, -- a portal was taken; stop reacting to portals
	hpMult: number,
	bossHpMult: number,
	fountains: { Fountain },
	startX: number,
	startZ: number,
}

type ZoneState = {
	player: Player,
	trove: Trove.Trove,
	alive: boolean, -- false once the player left (threads check it)
	loaded: boolean, -- profile loaded and the hero placed
	busy: boolean, -- moving between areas: the poll must not read stale positions
	mode: string,
	room: string, -- "" until placed
	beat: number, -- active Protocol.TutorialBeat, 0 = none
	runs: { [string]: RoomRun }, -- prologue room states
	boss: Record?, -- prologue boss
	arenaDeaths: number,
	firstKill: boolean,
	equipFlow: boolean,
	flowToken: number, -- bumps when a scripted flow restarts, so old timers stand down
	lockedDoor: string?,
	portalOpen: boolean,
	lastDeathX: number,
	lastDeathZ: number,
	pendingMove: boolean, -- a new character arrived mid-placement: place it again when done
	run: Run?, -- [v2] the Glimmerwood run this hero is in
}

local ZoneService = {}

-- Mutable module state (one table: see K above).
local State = {
	registry = (nil :: any) :: Types.Registry,
	states = {} :: { [Player]: ZoneState },
	runsBySlot = {} :: { [number]: Run },
	runByLive = {} :: { [string]: Run },

	roomListeners = {} :: { (Player, string) -> () },
	roomClearedListeners = {} :: { ({ Player }, string, string) -> () },
	zoneClearedListeners = {} :: { ({ Player }, string) -> () },
	runStartedListeners = {} :: { ({ Player }, string) -> () },
}

---------------------------------------------------------------------------------------------
-- Peers (typed any by contract; every call tolerates a missing service or a missing v2 function
-- so Studio keeps booting while services land)

local function svc(name: string): any
	return State.registry.Services[name]
end

-- Calls Service.fn(...) if both exist; returns its results (or nil).
local function call(name: string, fn: string, ...: any): ...any
	local s = svc(name)
	local f = if s then s[fn] else nil
	if type(f) ~= "function" then
		return nil
	end
	return f(...)
end

local function profileOf(player: Player): Types.Profile?
	return call("DataService", "getProfile", player)
end

local function markDirty(player: Player, reason: string)
	call("DataService", "markDirty", player, reason)
end

local function funnel(player: Player, step: number)
	local Analytics = svc("AnalyticsService")
	if Analytics then
		local ok, err = pcall(Analytics.funnel, player, step)
		if not ok then
			warn("[ZoneService] funnel failed:", err)
		end
	end
end

local function analytics(player: Player, name: string, value: number?)
	local Analytics = svc("AnalyticsService")
	if Analytics and Analytics.event then
		pcall(Analytics.event, player, name, value)
	end
end

local function ensureLevel(player: Player, level: number, reason: string)
	call("ProgressionService", "ensureLevel", player, level, reason)
end

local function heroLevel(player: Player): number
	local level = call("ProgressionService", "getLevel", player)
	return if type(level) == "number" then level else 1
end

local function setCeiling(player: Player, level: number)
	call("ProgressionService", "setLevelCeiling", player, level)
end

local function setDoor(doorId: string, open: boolean)
	call("WorldBuilder", "setDoorOpen", doorId, open)
end

local function playerState(player: Player): Types.PlayerCombatState?
	return call("CombatService", "getPlayerState", player)
end

local function lighting(player: Player, preset: string)
	local World = svc("WorldBuilder")
	if World == nil then
		return
	end
	if World.applyLightingFor then
		World.applyLightingFor(player, preset)
	else
		World.applyLightingPreset(preset)
	end
end

local function dailyReport(player: Player, key: string, amount: number)
	call("DailyService", "report", player, key, amount)
end

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, SE.Toast, { key = key, text = text })
end

-- [v3] LiveConfig kill switch (§0): a missing LiveConfigService means nothing is killed.
local function isKilled(feature: string): boolean
	local killed = call("LiveConfigService", "isKilled", feature)
	return killed == true
end

-- [v3] Fills the v3 save sections a pre-migration profile might lack (DataService reconciles them;
-- this only keeps a half-landed DataService from crashing the run flow).
local function climbSave(profile: Types.Profile): Types.ClimbSave
	local c = profile.climb
	if c == nil then
		c = { unlocked = false, bestFloor = 0, bestTime = 0, boardScore = 0, milestones = {} }
		profile.climb = c
	end
	return c :: Types.ClimbSave
end

local LanternRun = {}

function LanternRun.wipes(profile: Types.Profile): { [string]: number }
	local w = profile.world.lanternWipes
	if w == nil then
		w = {}
		profile.world.lanternWipes = w
	end
	return w :: { [string]: number }
end

---------------------------------------------------------------------------------------------
-- Small helpers

local function inBox(box: { number }, x: number, z: number): boolean
	return Shapes2D.pointInBox(x, z, box[1], box[2], box[3] / 2, box[4] / 2)
end

local function near(ax: number, az: number, point: { number }, radius: number): boolean
	return Shapes2D.distSq(ax, az, point[1], point[2]) <= radius * radius
end

local function roomIndex(roomId: string): number
	return table.find(Prologue.RoomOrder, roomId) or 0
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function isWeapon(item: Types.Item): boolean
	local base = Items.Bases[item.b]
	return base ~= nil and base.slot == "Weapon"
end

local function bagHasWeapon(profile: Types.Profile): boolean
	for _, item in profile.bag do
		if isWeapon(item) then
			return true
		end
	end
	return false
end

local function fire<T...>(listeners: { (T...) -> () }, label: string, ...: T...)
	for _, fn in table.clone(listeners) do
		local ok, err = pcall(fn :: any, ...)
		if not ok then
			warn("[ZoneService] " .. label .. " listener error:", err)
		end
	end
end

local function subscribe<F>(list: { F }, fn: F): () -> ()
	table.insert(list, fn)
	return function()
		local i = table.find(list, fn)
		if i then
			table.remove(list, i)
		end
	end
end

local function fireRoomChanged(player: Player, roomId: string)
	fire(State.roomListeners, "onRoomChanged", player, roomId)
end

local function getRoomRun(st: ZoneState, roomId: string): RoomRun
	local run = st.runs[roomId]
	if run == nil then
		run = { state = "idle", wave = 0, waveActive = false }
		st.runs[roomId] = run
	end
	return run
end

local function liveId(slot: number, planId: string): string
	return string.format(Glimmerwood.Run.liveRoomIdFormat, slot, planId)
end

local function isLivingHero(player: Player): boolean
	local ps = playerState(player)
	if ps == nil or not ps.alive then
		return false
	end
	local down = call("CombatService", "isDown", player)
	return down ~= true
end

local function prologueCount(): number
	local n = 0
	for _, st in State.states do
		if st.mode == K.MODE_PROLOGUE then
			n += 1
		end
	end
	return n
end

---------------------------------------------------------------------------------------------
-- Tutorial beats: exactly one active at a time; starting a new one closes the old one.

local function setBeat(st: ZoneState, beat: number, targetX: number?, targetZ: number?)
	if st.beat ~= 0 and st.beat ~= beat then
		StateEvents.send(st.player, SE.TutorialBeatDone, { beat = st.beat })
	end
	st.beat = beat
	local def = (Zones.Beats :: any)[beat] -- entries differ in shape (some have no prompt)
	StateEvents.send(st.player, SE.TutorialBeat, {
		beat = beat,
		prompt = if def then def.prompt else nil,
		ghost = if def then def.ghost else nil,
		targetX = targetX,
		targetZ = targetZ,
	})
end

local function completeBeat(st: ZoneState, beat: number)
	if st.beat == beat then
		st.beat = 0
		StateEvents.send(st.player, SE.TutorialBeatDone, { beat = beat })
	end
end

local function completeAnyBeat(st: ZoneState)
	if st.beat ~= 0 then
		completeBeat(st, st.beat)
	end
end

-- Runs fn once `beat` is no longer active, or after `timeout` seconds, whichever comes first.
local function afterBeat(st: ZoneState, beat: number, timeout: number, fn: () -> ())
	local token = st.flowToken
	task.spawn(function()
		local started = os.clock()
		while st.alive and st.flowToken == token and st.beat == beat and os.clock() - started < timeout do
			task.wait(0.25)
		end
		if st.alive and st.flowToken == token then
			fn()
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Moving heroes (in-place moves; TravelService owns real teleports)

local function waitForRoot(player: Player): BasePart?
	local started = os.clock()
	while player.Parent == Players and os.clock() - started < Prologue.Flow.characterWaitSeconds do
		local root = rootOf(player)
		if root then
			return root
		end
		task.wait(0.1)
	end
	return nil
end

-- Yields. Streams the destination in first so the hero never lands on an empty map (06 §18).
local function moveHeroOnce(player: Player, cf: CFrame)
	local root = waitForRoot(player)
	local character = player.Character
	if root == nil or character == nil then
		return
	end
	local ok, err = pcall(function()
		player:RequestStreamAroundAsync(cf.Position, LightingConfig.Streaming.PrefetchSeconds + 1)
	end)
	if not ok then
		warn("[ZoneService] RequestStreamAroundAsync failed:", err)
	end
	if player.Character ~= character then
		return
	end
	call("AntiCheatService", "allowTeleport", player, cf)
	character:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
end

-- HeroRigService may swap the character while we stream (the first spawn is the StarterCharacter,
-- then the active hero's rig), which makes a single attempt silently do nothing. Retry until the
-- current root stands at the target.
local function moveHero(player: Player, cf: CFrame)
	local target = cf.Position
	local tolerance = Prologue.Flow.placeTolerance * Prologue.Flow.placeTolerance
	for _ = 1, Prologue.Flow.placeRetries do
		moveHeroOnce(player, cf)
		if player.Parent ~= Players then
			return
		end
		local root = rootOf(player)
		if root and Shapes2D.distSq(root.Position.X, root.Position.Z, target.X, target.Z) <= tolerance then
			return
		end
	end
	warn("[ZoneService] could not place", player.Name)
end

local function spawnCFrame(roomId: string): CFrame
	local World = svc("WorldBuilder")
	if World then
		return World.getSpawnCFrame(roomId)
	end
	local p = if roomId == HubConfig.id
		then HubConfig.spawn
		else ((Prologue.Rooms :: any)[roomId] or Prologue.Rooms.start).entrance
	return CFrame.new(p[1], 3.5, p[2])
end

local function runCFrame(x: number, z: number): CFrame
	local Builder = svc("GlimmerwoodBuilder")
	if Builder and Builder.getSpawnCFrame then
		return Builder.getSpawnCFrame(x, z)
	end
	local pos = Vector3.new(x, 3.5, z)
	return CFrame.lookAt(pos, pos + Vector3.new(0, 0, -1))
end

---------------------------------------------------------------------------------------------
-- Prologue: room changes

local function sendPrologueRoom(st: ZoneState, roomId: string)
	local run = st.runs[roomId]
	local state = if run == nil or run.state == "idle" then "locked" else run.state
	StateEvents.send(st.player, SE.Room, { roomId = roomId, state = state })
end

-- Functions defined further down, called before their definition.
local Fwd = {} :: {
	onEnterPrologueRoom: (ZoneState, string) -> (),
	onEnterRunRoom: (ZoneState, Run, number) -> (),
	flushPendingMove: (ZoneState) -> (),
	startWave: (ZoneState, string, number) -> (),
	prologueRoomCleared: (ZoneState, string) -> (),
	startEquipFlow: (ZoneState) -> (),
	startBossFight: (ZoneState, any) -> (),
	runRoomCleared: (Run, number) -> (),
	enterRun: (ZoneState, Run) -> (),
	createPrologueHero: (Player, Types.Profile, string) -> boolean,
	onPlayerAdded: (Player) -> (),
}

local function changeRoom(st: ZoneState, newRoom: string)
	local old = st.room
	if old == newRoom then
		return
	end
	st.room = newRoom
	local player = st.player

	if old ~= "" then
		call("LootService", "leaveRoom", player, old)
	end

	if st.mode == K.MODE_PROLOGUE and (Prologue.Rooms :: any)[newRoom] then
		-- Save at each room so a rejoin resumes here without re-rolling scripted drops (05 §2.3).
		local profile = profileOf(player)
		if profile then
			profile.tutorial.lastRoom = newRoom
			markDirty(player, "room")
		end
		local ceiling = (Prologue.LevelCeilings :: any)[newRoom] or Prologue.maxLevel
		setCeiling(player, math.max(ceiling, heroLevel(player)))
	end

	fireRoomChanged(player, newRoom)
	if st.mode == K.MODE_PROLOGUE then
		sendPrologueRoom(st, newRoom)
		Fwd.onEnterPrologueRoom(st, newRoom)
	elseif st.mode == K.MODE_RUN and st.run then
		local run = st.run :: Run
		local index = run.byLive[newRoom]
		if index then
			local room = run.rooms[index]
			StateEvents.send(player, SE.Room, {
				roomId = newRoom,
				state = if room.state == "idle" then "locked" else room.state,
			})
			Fwd.onEnterRunRoom(st, run, index)
		end
	else
		-- The hub: combat off. HubService sends its own arrival events too; this keeps the client's
		-- current room right even when a hero walks back in after a respawn.
		StateEvents.send(player, SE.Room, { roomId = newRoom, state = "cleared" })
	end
end

-- Sticky detection: keep the current room while inside its bounds (bounds overlap at doorways).
local function detectPrologueRoom(st: ZoneState, x: number, z: number): string
	local current = (Prologue.Rooms :: any)[st.room]
	if current and inBox(current.bounds, x, z) then
		return st.room
	end
	for _, roomId in Prologue.RoomOrder do
		if inBox((Prologue.Rooms :: any)[roomId].bounds, x, z) then
			return roomId
		end
	end
	return st.room
end

---------------------------------------------------------------------------------------------
-- Prologue: waves

-- Calls fn with the record now, or as soon as a queued spawn (over budget) materializes.
local function spawnThen(
	trove: Trove.Trove,
	key: string,
	x: number,
	z: number,
	opts: Types.SpawnOpts,
	fn: (Record) -> ()
)
	local Entity = svc("EntityService")
	if Entity == nil then
		return
	end
	local record = Entity.spawn(key, x, z, opts)
	if record then
		fn(record)
		return
	end
	local off: (() -> ())? = nil
	off = Entity.onSpawned(function(r: Record)
		if r.key == key and r.roomId == opts.roomId and off then
			local disconnect = off
			off = nil
			disconnect()
			fn(r)
		end
	end)
	trove:Add(function()
		if off then
			off()
		end
	end)
end

local function facingPlayerYaw(): number
	-- Enemies face +Z: heroes always come in from the previous room.
	return Shapes2D.yawFromDir(0, 1)
end

local function isLessonSkipped(st: ZoneState, wave: any): boolean
	if wave.lesson ~= "dodge" then
		return false
	end
	local profile = profileOf(st.player)
	return profile ~= nil and profile.tutorial.dodgeTaught
end

local function firstWaveIndex(st: ZoneState, roomId: string): number
	local waves = (Prologue.Waves :: any)[roomId]
	if waves == nil then
		return 1
	end
	local i = 1
	while waves[i] and isLessonSkipped(st, waves[i]) do
		i += 1
	end
	return i
end

local function runDodgeLesson(st: ZoneState, record: Record)
	local AI = svc("AIService")
	if AI == nil then
		return
	end
	local token = st.flowToken
	setBeat(st, Beat.Dodge)
	AI.scriptDodgeLesson(record, st.player, function(dodged: boolean)
		if not st.alive or st.flowToken ~= token then
			return
		end
		if dodged then
			local profile = profileOf(st.player)
			if profile then
				profile.tutorial.dodgeTaught = true
				markDirty(st.player, "dodgeTaught")
			end
			funnel(st.player, Protocol.Funnel.FirstDodge)
		end
		-- Missed twice: the lesson already faded harmlessly; move on rather than nag (05 §2.3).
		completeBeat(st, Beat.Dodge)
	end)
end

function Fwd.startWave(st: ZoneState, roomId: string, index: number)
	local waves = (Prologue.Waves :: any)[roomId]
	local wave = if waves then waves[index] else nil
	if wave == nil then
		Fwd.prologueRoomCleared(st, roomId)
		return
	end
	local run = getRoomRun(st, roomId)
	run.wave = index
	run.waveActive = true
	StateEvents.send(st.player, SE.Wave, { roomId = roomId, wave = index, of = #waves })

	-- The boss wave has its own script (name card, phases, portal).
	local first = wave.spawns[1]
	if first and (Enemies :: any)[first.enemy] and (Enemies :: any)[first.enemy].boss then
		Fwd.startBossFight(st, wave)
		return
	end

	if wave.beat and wave.lesson == nil then
		local beat = (Beat :: any)[wave.beat]
		if beat and not (beat == Beat.Attack and st.firstKill) then
			setBeat(st, beat)
		end
	end

	local total = 0
	for _, group in wave.spawns do
		total += group.count
	end
	local level = ZoneService.getZoneLevel(st.player)
	for _, group in wave.spawns do
		for i = 1, group.count do
			-- Golden-angle spiral: even spread inside the circle without overlapping spawns.
			local r = if group.count > 1 then group.spread * math.sqrt(i / group.count) else 0
			local a = i * 2.39996
			local opts: Types.SpawnOpts = {
				roomId = roomId,
				elite = group.elite,
				modifier = group.modifier,
				level = level,
				harmless = wave.lesson == "dodge",
				yaw = facingPlayerYaw(),
				-- A single-enemy wave carries its scripted drop itself; bigger waves get it on clear.
				scriptedDrop = if total == 1 then wave.scriptedDropOnLast else nil,
			}
			local x, z = group.at[1] + math.cos(a) * r, group.at[2] + math.sin(a) * r
			if wave.lesson == "dodge" then
				spawnThen(st.trove, group.enemy, x, z, opts, function(record: Record)
					runDodgeLesson(st, record)
				end)
			else
				call("EntityService", "spawn", group.enemy, x, z, opts)
			end
		end
	end
end

local function scheduleNextWave(st: ZoneState, roomId: string, index: number)
	local token = st.flowToken
	task.spawn(function()
		task.wait(Prologue.Flow.waveGapSeconds)
		-- "New skill unlocked!" gets a quiet moment before the next fight (05 §2 3:15).
		local started = os.clock()
		while st.alive and st.beat == Beat.SecondSkill and os.clock() - started < Prologue.Flow.skillBeatGateSeconds do
			task.wait(0.25)
		end
		if not st.alive or st.flowToken ~= token then
			return
		end
		local run = st.runs[roomId]
		if run and run.state == "fighting" and not run.waveActive then
			if st.beat == Beat.SecondSkill then
				completeBeat(st, Beat.SecondSkill)
			end
			Fwd.startWave(st, roomId, index)
		end
	end)
end

local function onWaveCleared(st: ZoneState, roomId: string, index: number)
	local waves = (Prologue.Waves :: any)[roomId]
	local wave = waves[index]
	local player = st.player
	if wave.beat then
		local beat = (Beat :: any)[wave.beat]
		if beat and beat ~= Beat.Attack then
			completeBeat(st, beat)
		end
	end
	if wave.scriptedDropOnLast then
		-- Idempotent per profile: a no-op if the last enemy already dropped it.
		call("LootService", "dropScripted", player, wave.scriptedDropOnLast, st.lastDeathX, st.lastDeathZ)
	end
	if wave.levelOnClear then
		ensureLevel(player, wave.levelOnClear, "wave:" .. wave.id)
	end
	if roomId == "room1" and index >= #waves then
		Fwd.startEquipFlow(st)
		return
	end
	if index < #waves then
		scheduleNextWave(st, roomId, index + 1)
	else
		Fwd.prologueRoomCleared(st, roomId)
	end
end

local function checkPrologueWaveClear(st: ZoneState, roomId: string)
	local run = st.runs[roomId]
	if run == nil or run.state ~= "fighting" or not run.waveActive then
		return
	end
	if st.boss and st.boss.roomId == roomId then
		return -- the boss wave clears on the boss's death, not on its adds
	end
	local Entity = svc("EntityService")
	if Entity == nil or Entity.countAlive(roomId) + Entity.pendingCount(roomId) > 0 then
		return
	end
	run.waveActive = false
	onWaveCleared(st, roomId, run.wave)
end

local function startPrologueFight(st: ZoneState, roomId: string)
	local run = getRoomRun(st, roomId)
	if run.state ~= "idle" then
		return
	end
	run.state = "fighting"
	sendPrologueRoom(st, roomId)
	Fwd.startWave(st, roomId, firstWaveIndex(st, roomId))
end

function Fwd.prologueRoomCleared(st: ZoneState, roomId: string)
	local run = getRoomRun(st, roomId)
	if run.state == "cleared" then
		return
	end
	run.state = "cleared"
	run.waveActive = false
	sendPrologueRoom(st, roomId)
	if st.lockedDoor and K.ENTRY_DOOR[roomId] == st.lockedDoor then
		setDoor(st.lockedDoor, true)
		st.lockedDoor = nil
	end
	for doorId, cfg in Prologue.Doors :: any do
		if cfg.opensWhen == roomId .. "Cleared" then
			setDoor(doorId, true)
		end
	end
	if roomId == "room2" then
		local f = Prologue.Rooms.room2.fountain
		setBeat(st, Beat.Fountain, f[1], f[2])
	end
	markDirty(st.player, "roomCleared")
end

---------------------------------------------------------------------------------------------
-- Prologue room 1: Grab -> Open Bag -> Equip (guided moment #1, 05 §2 0:45-1:20)

local function finishEquipFlow(st: ZoneState)
	if not st.equipFlow then
		return
	end
	st.equipFlow = false
	st.flowToken += 1
	if st.beat == Beat.Grab or st.beat == Beat.OpenBag or st.beat == Beat.Equip then
		completeBeat(st, st.beat)
	end
	ensureLevel(st.player, Prologue.LevelOnEquip, "firstEquip")
	Fwd.prologueRoomCleared(st, "room1")
end

function Fwd.startEquipFlow(st: ZoneState)
	local profile = profileOf(st.player)
	st.equipFlow = true
	st.flowToken += 1
	if profile == nil or profile.tutorial.equipTaught then
		finishEquipFlow(st)
		return
	end
	if bagHasWeapon(profile) then
		setBeat(st, Beat.OpenBag)
	else
		setBeat(st, Beat.Grab, st.lastDeathX, st.lastDeathZ)
	end
	local token = st.flowToken
	task.delay(K.GRAB_FAILSAFE_SECONDS, function()
		if not st.alive or st.flowToken ~= token or st.beat ~= Beat.Grab then
			return
		end
		-- The weapon expired on the ground: teach the Bag if anything is in it, else move on.
		local p = profileOf(st.player)
		if p and bagHasWeapon(p) then
			setBeat(st, Beat.OpenBag)
		else
			finishEquipFlow(st)
		end
	end)
	task.delay(Prologue.Flow.equipFlowFailsafeSeconds, function()
		if st.alive and st.flowToken == token and st.equipFlow then
			finishEquipFlow(st)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Prologue boss, portal and the trip to the hub

local Portal = {}

function Portal.open(st: ZoneState)
	call("WorldBuilder", "setPortalOpen", true)
	st.portalOpen = true
	local p = Prologue.Rooms.arena.portal
	StateEvents.send(st.player, SE.Portal, { open = true, x = p[1], z = p[2] })
end

function Portal.close(st: ZoneState)
	if st.portalOpen then
		st.portalOpen = false
		local p = Prologue.Rooms.arena.portal
		StateEvents.send(st.player, SE.Portal, { open = false, x = p[1], z = p[2] })
	end
end

function Portal.prompt(st: ZoneState)
	if st.alive and st.mode == K.MODE_PROLOGUE and st.portalOpen and not st.busy then
		local p = Prologue.Rooms.arena.portal
		setBeat(st, Beat.Portal, p[1], p[2])
	end
end

-- The boss was already beaten in an earlier session (left before the portal).
local function resumeAfterBoss(st: ZoneState)
	local run = getRoomRun(st, "arena")
	run.state = "cleared"
	run.waveActive = false
	sendPrologueRoom(st, "arena")
	ensureLevel(st.player, Prologue.maxLevel, "resumeAfterBoss")
	Portal.open(st)
	Portal.prompt(st)
end

function Fwd.startBossFight(st: ZoneState, wave: any)
	local spawn = wave.spawns[1]
	st.arenaDeaths = 0
	spawnThen(st.trove, spawn.enemy, spawn.at[1], spawn.at[2], {
		roomId = "arena",
		level = ZoneService.getZoneLevel(st.player),
		yaw = facingPlayerYaw(),
		scriptedDrop = wave.scriptedDropOnLast,
	}, function(record: Record)
		if not st.alive then
			return
		end
		st.boss = record
		call("AIService", "startBoss", record)
		funnel(st.player, Protocol.Funnel.BossStart)
		if wave.beat then
			setBeat(st, (Beat :: any)[wave.beat])
		end
	end)
end

local function onPrologueBossDefeated(st: ZoneState, record: Record)
	st.boss = nil
	local player = st.player
	local run = getRoomRun(st, "arena")
	run.waveActive = false
	completeAnyBeat(st)

	local profile = profileOf(player)
	if profile then
		profile.world.bossesBeaten.crackshell = true
		markDirty(player, "bossKill")
	end
	funnel(player, Protocol.Funnel.BossKill)
	st.lastDeathX, st.lastDeathZ = record.x, record.z

	local waves = (Prologue.Waves :: any).arena
	local wave = waves and waves[#waves]
	Portal.open(st)
	Fwd.prologueRoomCleared(st, "arena")
	-- L6 unlocks the Super; onLevelUp turns that into the "Your Super is ready!" beat and queues
	-- the portal prompt after it. Without a level-up (already L6) prompt the portal right away.
	ensureLevel(player, if wave and wave.levelOnClear then wave.levelOnClear else Prologue.maxLevel, "bossKill")
	if st.beat ~= Beat.Super then
		Portal.prompt(st)
	end
end

-- Puts the cove back the way a newcomer expects it once nobody is playing the prologue: doors,
-- portal, its enemies and the slow motion are shared world state.
local function resetPrologueWorld()
	if not PlaceKind.hosts("prologue") then
		return
	end
	local Entity = svc("EntityService")
	if Entity then
		for _, roomId in Prologue.RoomOrder do
			Entity.despawnRoom(roomId)
			Entity.setTimeScale(1, roomId) -- only the prologue's own rooms; runs next door keep theirs
		end
	end
	for doorId in Prologue.Doors :: any do
		setDoor(doorId, false)
	end
	call("WorldBuilder", "setPortalOpen", false)
end

-- Leaves prologue mode (the hero is going to the hub). Called through leaveRun.
local function exitPrologue(st: ZoneState)
	st.flowToken += 1
	completeAnyBeat(st)
	Portal.close(st)
	st.mode = K.MODE_NONE
	st.room = ""
	st.boss = nil
	st.runs = {}
	if prologueCount() == 0 then
		resetPrologueWorld()
	end
end

-- Fallback when TravelService is missing: leave the current area and stand in the hub.
local function fallbackToHub(player: Player)
	ZoneService.leaveRun(player)
	local Hub = svc("HubService")
	if Hub and Hub.arrive then
		Hub.arrive(player, { fromRun = true })
		return
	end
	if PlaceKind.hosts("hub") then
		moveHero(player, spawnCFrame(HubConfig.id))
		call("CombatService", "setHubMode", player, true)
	end
end

local function travelToHub(players: { Player })
	local Travel = svc("TravelService")
	if Travel and Travel.toHub then
		local ok, err = pcall(Travel.toHub, players)
		if not ok then
			warn("[ZoneService] TravelService.toHub failed:", err)
		end
		return
	end
	for _, p in players do
		fallbackToHub(p)
	end
end

-- Yields. The prologue portal: travel screen, then TravelService takes the hero to the hub.
local function prologueToHub(st: ZoneState)
	if not st.alive then
		return
	end
	st.busy = true
	local player = st.player
	completeAnyBeat(st)
	StateEvents.send(player, SE.Teleport, { target = "hub", text = Zones.TeleportText })
	task.wait(Prologue.Flow.teleportScreenSeconds)
	if not st.alive then
		return
	end
	travelToHub({ player })
	if st.alive then
		st.busy = false
		Fwd.flushPendingMove(st)
	end
end

local function completePrologue(st: ZoneState)
	if st.busy then
		return
	end
	st.busy = true
	local player = st.player
	local profile = profileOf(player)
	if profile then
		profile.tutorial.prologueDone = true
		-- 05 §2 / ARCHITECTURE §7 flow 2: the first Glimmerwood zone opens with the prologue's end.
		local first = Glimmerwood.ZoneOrder[1]
		if not profile.world.unlockedZones[first] then
			profile.world.unlockedZones[first] = true
			StateEvents.send(player, SE.Unlock, { id = "zone:" .. first })
		end
		markDirty(player, "prologueDone")
	end
	setCeiling(player, Progression.MaxLevel)
	completeAnyBeat(st)
	task.spawn(function()
		-- Save before leaving the prologue: "Saved" spins, and it never shows again (05 §2 6:30).
		local Data = svc("DataService")
		if Data then
			local ok, err = pcall(Data.forceSave, player, "prologueDone")
			if not ok then
				warn("[ZoneService] forceSave failed:", err)
			end
		end
		prologueToHub(st)
	end)
end

---------------------------------------------------------------------------------------------
-- Prologue: entering rooms and the 4 Hz tick

function Fwd.onEnterPrologueRoom(st: ZoneState, roomId: string)
	if roomId == "arena" and st.beat == Beat.Fountain then
		completeBeat(st, Beat.Fountain)
	end
	local run = getRoomRun(st, roomId)
	if run.state ~= "idle" then
		return
	end
	if roomId == "arena" then
		local profile = profileOf(st.player)
		if profile and profile.world.bossesBeaten.crackshell then
			resumeAfterBoss(st)
			return
		end
	end
	local waves = (Prologue.Waves :: any)[roomId]
	if waves and waves[1] and waves[1].trigger == "roomEntered" then
		startPrologueFight(st, roomId)
	end
end

local function tickPrologue(st: ZoneState, x: number, z: number)
	local player = st.player
	local room = st.room

	-- Move: reaching the golden trail's end (or walking past it) starts the first crabs.
	if room == "room1" then
		local run = getRoomRun(st, "room1")
		local target = Prologue.Rooms.room1.moveTarget
		if run.state == "idle" and (near(x, z, target, Prologue.Flow.moveTargetRadius) or z <= target[2]) then
			completeBeat(st, Beat.Move)
			startPrologueFight(st, "room1")
		end
	end

	-- Lock the door behind a fighting room, once the hero is well clear of the doorway.
	local entry = K.ENTRY_DOOR[room]
	if entry and st.lockedDoor == nil then
		local run = st.runs[room]
		local door = (Prologue.Doors :: any)[entry]
		if run and run.state == "fighting" and z < door.pos[2] - Prologue.Flow.doorLockMargin then
			local World = svc("WorldBuilder")
			if World == nil or World.isDoorOpen == nil or World.isDoorOpen(entry) then
				setDoor(entry, false)
				st.lockedDoor = entry
			end
		end
	end

	-- Boss door: opens when the hero walks up, once room 2 is clear (05 §2 4:15).
	local room2 = st.runs.room2
	if room2 and room2.state == "cleared" and near(x, z, Prologue.Doors.doorBoss.pos, Prologue.Flow.doorNearRadius) then
		setDoor("doorBoss", true)
	end

	-- Healing Fountain: walk in to heal fully.
	if room == "room2" and near(x, z, Prologue.Rooms.room2.fountain, CombatConfig.Fountain.radius) then
		local ps = playerState(player)
		if ps and ps.alive and ps.hp < ps.maxHp then
			call("CombatService", "healFull", player)
		end
		completeBeat(st, Beat.Fountain)
	end

	if room == "arena" and st.portalOpen and near(x, z, Prologue.Rooms.arena.portal, Prologue.Flow.portalRadius) then
		completePrologue(st)
	end
end

-- Server-side door gating: a hero may only enter rooms the script has opened to them. Doors are
-- physical slabs, so without this a noclip/fly exploit could skip the tutorial or the boss.
-- "hold" = keep the current room without a flag (standing in the overlap right at a closed door);
-- "reject" = the hero is past a closed door, which honest movement cannot do.
local function checkPrologueChange(st: ZoneState, newRoom: string, z: number): string
	if st.room == "" then
		return "allow" -- first placement
	end
	local from, to = roomIndex(st.room), roomIndex(newRoom)
	local World = svc("WorldBuilder")
	for i = math.max(from, 1), to - 1 do
		local roomId = Prologue.RoomOrder[i]
		local exitDoor = (Prologue.Rooms :: any)[roomId].exitDoor
		local closed = World ~= nil and exitDoor ~= nil and World.isDoorOpen ~= nil and not World.isDoorOpen(exitDoor)
		local unfinished = roomId ~= "start" and getRoomRun(st, roomId).state ~= "cleared"
		if closed or unfinished then
			local door = if exitDoor then (Prologue.Doors :: any)[exitDoor] else nil
			-- Rooms run toward -Z, so "past the door" means a smaller z than its plane.
			if door and z < door.pos[2] - Prologue.Flow.doorPastMargin then
				return "reject"
			end
			return "hold"
		end
	end
	return "allow"
end

---------------------------------------------------------------------------------------------
-- Runs: helpers

local function sendRun(run: Run, kind: number, payload: { [string]: any })
	for _, p in run.players do
		StateEvents.send(p, kind, payload)
	end
end

-- Heroes of the run whose current room is `liveRoomId` (alive or not; callers check).
local function heroesInRoom(run: Run, liveRoomId: string): { Player }
	local out = {}
	for _, p in run.players do
		local st = State.states[p]
		if st and st.room == liveRoomId then
			table.insert(out, p)
		end
	end
	return out
end

local function entrancePoint(run: Run, index: number): (number, number)
	if index <= 1 then
		return run.startX, run.startZ
	end
	local room = run.rooms[index].plan
	return room.entranceX, room.entranceZ - K.ENTRANCE_INSET
end

local function lootLevelFor(run: Run, player: Player): number
	return math.clamp(heroLevel(player), 1, math.max(run.plan.level, 1))
end

local function goldFor(run: Run, key: string): number
	local pile = (Loot.Gold :: any)[key] or Loot.Gold.medium
	return LootRoll.goldAmount(run.rng, pile, run.plan.level, Loot.GoldJitter)
end

local function chestFor(player: Player, source: string, level: number, x: number, z: number)
	local LootSvc = svc("LootService")
	if LootSvc == nil then
		return
	end
	if LootSvc.dropChest then
		LootSvc.dropChest(player, source, level, x, z)
	else
		LootSvc.dropFromSource(player, source, level, x, z)
	end
end

local function runLeader(run: Run): Player?
	for _, p in run.players do
		if p.UserId == run.leaderUserId then
			return p
		end
	end
	return run.players[1]
end

local function sendTrail(run: Run, roomId: string, points: { number })
	sendRun(run, SE.GoldenTrail, { roomId = roomId, points = points })
end

local function roomOutline(room: RunRoom): { [string]: any }
	local p = room.plan
	return {
		index = p.index,
		kind = p.kind,
		id = room.liveId,
		bonusKind = p.bonusKind,
		cx = p.cx,
		cz = p.cz,
		sizeX = p.sizeX,
		sizeZ = p.sizeZ,
	}
end

local Bonus = {}

function Bonus.send(run: Run, index: number, state: string)
	local room = run.rooms[index]
	local b = room.bonus
	if b == nil then
		return
	end
	b.lastPushAt = os.clock()
	local secondsLeft: number? = nil
	if b.endsAt then
		secondsLeft = math.max(0, math.ceil((b.endsAt :: number) - os.clock()))
	elseif b.kind == Protocol.BonusKind.LanternGuard then
		secondsLeft = math.max(0, math.ceil(b.goal - b.progress))
	end
	sendRun(run, SE.BonusRoom, {
		roomId = room.liveId,
		kind = b.kind,
		state = state,
		progress = math.floor(b.progress * 10 + 0.5) / 10,
		goal = b.goal,
		secondsLeft = secondsLeft,
	})
end

---------------------------------------------------------------------------------------------
-- Runs: waves inside the enemy budget

-- [v3] Prism Climb: the floor multiplier and the Twist ride on every spawn (Keeper included).
local function applySpawnMods(run: Run, opts: Types.SpawnOpts)
	local mods = run.spawnMods
	if mods == nil then
		return
	end
	opts.hpMult = mods.hpMult
	opts.damageMult = mods.damageMult
	opts.speedMult = mods.speedMult
	opts.scale = mods.scale
	opts.popOnDeath = mods.popOnDeath
end

-- Spawns as many queued enemies as Budgets.MaxActiveEnemies allows right now; the rest wait for
-- room (06 §17.1: extra enemies queue, never exceed the cap). The cap is per server, so parallel
-- Dev-place runs share it.
local function drainQueue(run: Run, room: RunRoom)
	local queue = room.queue
	if #queue == 0 then
		return
	end
	local Entity = svc("EntityService")
	if Entity == nil then
		table.clear(queue)
		return
	end
	local alive = Entity.countAlive(nil) + Entity.pendingCount(nil)
	local now = PartyScaling.splitByCap(#queue, alive, Budgets.MaxActiveEnemies)
	for _ = 1, now do
		local req = table.remove(queue, 1) :: SpawnReq
		local opts: Types.SpawnOpts = {
			roomId = room.liveId,
			elite = req.elite,
			modifier = req.modifier,
			level = run.plan.level,
			yaw = facingPlayerYaw(),
			partyMult = run.hpMult,
		}
		applySpawnMods(run, opts)
		Entity.spawn(req.enemy, req.x, req.z, opts)
	end
end

-- Spread `count` enemies around (x, z) with a golden-angle spiral, kept off the walls.
local function queuePack(
	room: RunRoom,
	enemy: string,
	count: number,
	x: number,
	z: number,
	spread: number,
	elite: boolean,
	modifier: number?
)
	local p = room.plan
	local minX, maxX = p.cx - p.sizeX / 2 + K.SPAWN_EDGE_MARGIN, p.cx + p.sizeX / 2 - K.SPAWN_EDGE_MARGIN
	local minZ, maxZ = p.cz - p.sizeZ / 2 + K.SPAWN_EDGE_MARGIN, p.cz + p.sizeZ / 2 - K.SPAWN_EDGE_MARGIN
	for i = 1, count do
		local r = if count > 1 then spread * math.sqrt(i / count) else 0
		local a = i * 2.39996
		table.insert(room.queue, {
			enemy = enemy,
			x = math.clamp(x + math.cos(a) * r, minX, maxX),
			z = math.clamp(z + math.sin(a) * r, minZ, maxZ),
			elite = elite,
			modifier = modifier,
		})
	end
end

local function startRunWave(run: Run, index: number, wave: number)
	local room = run.rooms[index]
	room.wave = wave
	room.waveActive = true
	local climb = run.climb
	for _, pack in room.plan.packs do
		if pack.wave == wave then
			-- Big Ones: fewer (but bigger) enemies; Elites always stay (enemyCount never goes below 1).
			local count = if climb then Twists.enemyCount(pack.count, climb.twist) else pack.count
			queuePack(room, pack.enemy, count, pack.x, pack.z, pack.spread, pack.elite, pack.modifier)
		end
	end
	sendRun(run, SE.Wave, { roomId = room.liveId, wave = wave, of = room.plan.waves })
	drainQueue(run, room)
end

local function checkRunWaveClear(run: Run, index: number)
	local room = run.rooms[index]
	if room.state ~= "fighting" or not room.waveActive or #room.queue > 0 then
		return
	end
	local Entity = svc("EntityService")
	if Entity == nil or Entity.countAlive(room.liveId) + Entity.pendingCount(room.liveId) > 0 then
		return
	end
	room.waveActive = false
	if room.wave < room.plan.waves then
		local nextWave = room.wave + 1
		task.delay(Prologue.Flow.waveGapSeconds, function()
			if run.alive and room.state == "fighting" and not room.waveActive then
				startRunWave(run, index, nextWave)
			end
		end)
	else
		Fwd.runRoomCleared(run, index)
	end
end

---------------------------------------------------------------------------------------------
-- Runs: bonus rooms (04 §3.5)

function Bonus.finish(run: Run, index: number, success: boolean)
	local room = run.rooms[index]
	local b = room.bonus
	if b == nil or b.finished then
		return
	end
	b.finished = true
	Bonus.send(run, index, if success then "done" else "failed")
	for _, p in run.players do
		dailyReport(p, Protocol.DailyKey.BonusCleared, 1)
	end
	Fwd.runRoomCleared(run, index)
end

function Bonus.start(run: Run, index: number)
	local room = run.rooms[index]
	local kind = room.plan.bonusKind or Protocol.BonusKind.Treasure
	local p = room.plan
	local b: BonusState = {
		kind = kind,
		progress = 0,
		goal = 1,
		endsAt = nil,
		crystals = {},
		chest = nil,
		circleX = p.cx,
		circleZ = p.cz,
		elapsed = 0,
		nextWaveAt = 0,
		spawnIndex = 0,
		lastPushAt = 0,
		finished = false,
	}
	local objects: { BasePart } = call(run.builder, "getBonusObjects", run.slot) or {}
	if kind == Protocol.BonusKind.Treasure then
		for _, part in objects do
			if part:GetAttribute(Protocol.Attr.BonusKind) == kind then
				b.chest = part
			end
		end
	elseif kind == Protocol.BonusKind.CrystalSmash then
		local cfg = run.cfg.Bonus.crystalSmash
		local hp = cfg.crystalHp * (1 + Enemies.HpPerLevel * (run.plan.level - 1))
		for i, c in cfg.crystals do
			local part: BasePart? = nil
			for _, obj in objects do
				if obj:GetAttribute(Protocol.Attr.BonusKind) == kind and obj:GetAttribute("CrystalIndex") == i then
					part = obj
				end
			end
			table.insert(b.crystals, { part = part, x = p.cx + c[1], z = p.cz + c[2], hp = hp, broken = false })
		end
		b.goal = #b.crystals
		b.endsAt = os.clock() + cfg.seconds
	elseif kind == Protocol.BonusKind.LanternGuard then
		local cfg = run.cfg.Bonus.lanternGuard
		b.circleX, b.circleZ = p.cx + cfg.circle[1], p.cz + cfg.circle[2]
		b.goal = cfg.seconds
		b.nextWaveAt = 0 -- the first beetles come at once
	end
	room.bonus = b
	Bonus.send(run, index, "start")
end

function Bonus.breakCrystal(run: Run, index: number, crystal: Crystal)
	local room = run.rooms[index]
	local b = room.bonus :: BonusState
	crystal.broken = true
	crystal.hp = 0
	if crystal.part then
		call(run.builder, "removeBonusObject", crystal.part)
		crystal.part = nil
	end
	b.progress += 1
	-- Per-player Gold, like every other loot (04 §7.2: everyone gets their own).
	local cfg = run.cfg.Bonus.crystalSmash
	for _, p in run.players do
		local Inventory = svc("InventoryService")
		if Inventory then
			Inventory.addGold(p, goldFor(run, cfg.goldPerCrystal), "crystalSmash", crystal.x, crystal.z)
		end
	end
	if b.progress >= b.goal then
		for _, p in run.players do
			local Inventory = svc("InventoryService")
			if Inventory then
				Inventory.addGold(p, goldFor(run, cfg.goldAllBonus), "crystalSmashAll", crystal.x, crystal.z)
			end
		end
		Bonus.finish(run, index, true)
	else
		Bonus.send(run, index, "progress")
	end
end

-- Crystal Smash hits: any skill cast within reach of a crystal chips it with that cast's damage
-- (hero base + item Damage) × skill coefficient × level multiplier. Crystals are not enemy records,
-- so skills cannot target them directly; casting next to one is the readable rule for kids.
function Bonus.hitCrystals(player: Player, slotKey: string)
	local st = State.states[player]
	local run = if st then st.run else nil
	if st == nil or run == nil or st.mode ~= K.MODE_RUN then
		return
	end
	local index = run.byLive[st.room]
	local room = if index then run.rooms[index] else nil
	local b = if room then room.bonus else nil
	if index == nil or b == nil or b.finished or b.kind ~= Protocol.BonusKind.CrystalSmash then
		return
	end
	local ps = playerState(player)
	if ps == nil or not ps.alive then
		return
	end
	local profile = profileOf(player)
	local heroId = if profile then profile.activeHero else Heroes.Starting
	local hero = (Heroes :: any)[heroId] or Heroes.brann
	local skillId = hero.skills and hero.skills[slotKey]
	local skill = if skillId then (Skills :: any)[skillId] else nil
	local coef = math.max(if skill and type(skill.coef) == "number" then skill.coef else 1, K.CRYSTAL_MIN_COEF)
	local itemDamage = 0
	local Inventory = svc("InventoryService")
	if Inventory and Inventory.getStatTotals then
		local totals = Inventory.getStatTotals(player)
		itemDamage = (totals and totals[Protocol.Stat.Damage]) or 0
	end
	local level = math.max(heroLevel(player), run.zone.baseLevel)
	local amount = ((hero.baseDamage or 10) + itemDamage)
		* coef
		* Damage.levelSkillMult(level, CombatConfig.SkillDamagePerLevel)
	for _, crystal in b.crystals do
		if
			not crystal.broken
			and Shapes2D.distSq(ps.x, ps.z, crystal.x, crystal.z) <= K.CRYSTAL_HIT_REACH * K.CRYSTAL_HIT_REACH
		then
			crystal.hp -= amount
			if crystal.hp <= 0 then
				Bonus.breakCrystal(run, index, crystal)
				if b.finished then
					return
				end
			end
		end
	end
end

function Bonus.tick(run: Run, index: number, dt: number)
	local room = run.rooms[index]
	local b = room.bonus
	if b == nil or b.finished then
		return
	end
	local now = os.clock()
	if b.kind == Protocol.BonusKind.Treasure then
		local chest = b.chest
		local cx, cz = b.circleX, b.circleZ
		if chest then
			cx, cz = chest.Position.X, chest.Position.Z
		end
		for _, p in heroesInRoom(run, room.liveId) do
			local ps = playerState(p)
			if
				ps
				and isLivingHero(p)
				and Shapes2D.distSq(ps.x, ps.z, cx, cz) <= K.TREASURE_OPEN_RADIUS * K.TREASURE_OPEN_RADIUS
			then
				for _, member in run.players do
					chestFor(member, run.cfg.Bonus.treasure.drop, lootLevelFor(run, member), cx, cz)
				end
				if chest then
					call(run.builder, "removeBonusObject", chest)
					b.chest = nil
				end
				b.progress = 1
				Bonus.finish(run, index, true)
				return
			end
		end
	elseif b.kind == Protocol.BonusKind.CrystalSmash then
		if b.endsAt and now >= (b.endsAt :: number) then
			Bonus.finish(run, index, false)
			return
		end
		if now - b.lastPushAt >= K.BONUS_PUSH_SECONDS then
			Bonus.send(run, index, "progress")
		end
	elseif b.kind == Protocol.BonusKind.LanternGuard then
		local cfg = run.cfg.Bonus.lanternGuard
		b.elapsed += dt
		if b.elapsed >= b.nextWaveAt then
			b.nextWaveAt = b.elapsed + cfg.waveEverySeconds
			b.spawnIndex = b.spawnIndex % #cfg.spawnPoints + 1
			local sp = cfg.spawnPoints[b.spawnIndex]
			local count = PartyScaling.enemyCount(cfg.wavePack.count, #run.players, Enemies.PartyEnemiesPerExtra)
			queuePack(room, cfg.wavePack.enemy, count, room.plan.cx + sp[1], room.plan.cz + sp[2], 3, false, nil)
			drainQueue(run, room)
		end
		-- The timer only runs while somebody stands in the circle (it pauses, never fails).
		local standing = false
		for _, p in heroesInRoom(run, room.liveId) do
			local ps = playerState(p)
			if
				ps
				and isLivingHero(p)
				and Shapes2D.distSq(ps.x, ps.z, b.circleX, b.circleZ) <= cfg.radius * cfg.radius
			then
				standing = true
				break
			end
		end
		if standing then
			b.progress = math.min(b.goal, b.progress + dt)
		end
		if b.progress >= b.goal then
			-- The lantern is lit: the beetles calm down and wander off (enemies despawn, no loot).
			table.clear(room.queue)
			call("EntityService", "despawnRoom", room.liveId)
			for _, member in run.players do
				chestFor(member, cfg.drop, lootLevelFor(run, member), b.circleX, b.circleZ)
			end
			Bonus.finish(run, index, true)
			return
		end
		drainQueue(run, room)
		if now - b.lastPushAt >= K.BONUS_PUSH_SECONDS then
			Bonus.send(run, index, "progress")
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Lumi's Lantern (GDD 3.1): party wipes on a story boss count per player (world.lanternWipes);
-- once any member reached Lantern.WipesNeeded, the whole party's next attempt is lit. Never in a
-- climb, never on a Crack Keeper, never while the "lantern" kill switch is on.

-- The boss key this run counts wipes for, or nil (no story boss here, or a climb).
function LanternRun.bossKey(run: Run): string?
	if run.climb ~= nil then
		return nil
	end
	local key = run.bossKey
	if not Lantern.isStoryBoss(key, (Enemies :: any)[key], LanternConfig.Excluded) then
		return nil
	end
	return key
end

function LanternRun.set(run: Run, player: Player, on: boolean)
	local h, d = Lantern.mults(on, LanternConfig.HealthMult, LanternConfig.DamageMult)
	call("CombatService", "setLantern", player, h, d)
	StateEvents.send(player, SE.Lantern, { bossKey = run.bossKey, on = on, healthMult = h, damageMult = d })
end

function LanternRun.maybeLight(run: Run)
	local key = LanternRun.bossKey(run)
	if key == nil or run.lanternOn or run.cleared or isKilled("lantern") then
		return
	end
	local counts: { number } = {}
	for _, p in run.players do
		local profile = profileOf(p)
		table.insert(counts, if profile then LanternRun.wipes(profile)[key] or 0 else 0)
	end
	if not Lantern.partyActive(counts, LanternConfig.WipesNeeded) then
		return
	end
	run.lanternOn = true
	for _, p in run.players do
		LanternRun.set(run, p, true)
		StateEvents.send(p, SE.LumiLine, { key = "lantern", text = LanternConfig.LumiLine })
		analytics(p, "lantern:" .. key)
	end
end

function LanternRun.countWipe(run: Run)
	local key = LanternRun.bossKey(run)
	if key == nil then
		return
	end
	for _, p in run.players do
		local profile = profileOf(p)
		if profile then
			Lantern.onWipe(LanternRun.wipes(profile), key)
			markDirty(p, "lantern")
		end
	end
end

function LanternRun.win(run: Run)
	local key = LanternRun.bossKey(run)
	if key == nil then
		return
	end
	for _, p in run.players do
		local profile = profileOf(p)
		if profile then
			Lantern.onWin(LanternRun.wipes(profile), key)
			markDirty(p, "lantern")
		end
		if run.lanternOn then
			LanternRun.set(run, p, false)
		end
	end
	run.lanternOn = false
end

---------------------------------------------------------------------------------------------
-- Runs: the arena and the end of a zone

local function startArena(run: Run, index: number)
	local room = run.rooms[index]
	local pack = room.plan.packs[1]
	if pack == nil then
		Fwd.runRoomCleared(run, index)
		return
	end
	room.wave = 1
	room.waveActive = true
	LanternRun.maybeLight(run)
	local opts: Types.SpawnOpts = {
		roomId = room.liveId,
		level = run.plan.level,
		yaw = facingPlayerYaw(),
		partyMult = run.bossHpMult,
	}
	applySpawnMods(run, opts)
	spawnThen(run.trove, pack.enemy, pack.x, pack.z, opts, function(record: Record)
		if not run.alive then
			return
		end
		run.boss = record
		-- AIService sends BossStart (name card, camera far preset, boss bar) for bosses, mini-bosses
		-- and Crack Keepers.
		call("AIService", "startBoss", record)
	end)
end

-- Whether the arena's second portal leads anywhere: the next zone, or the next Floor up to MaxFloor.
local function hasNextPortal(run: Run): boolean
	local climb = run.climb
	if climb then
		return climb.floor < Climb.MaxFloor
	end
	return run.zone.next ~= nil
end

local function openPortals(run: Run)
	if run.portalsOpen or not run.alive then
		return
	end
	run.portalsOpen = true
	call(run.builder, "setPortalsOpen", run.slot, true)
	local arena = run.rooms[#run.rooms].plan
	local p = run.cfg.Arena.portals
	local hasNext = hasNextPortal(run)
	local climb = run.climb
	sendRun(run, SE.PortalsOpen, {
		hubX = arena.cx + p.hub[1],
		hubZ = arena.cz + p.hub[2],
		nextX = if hasNext then arena.cx + p.next[1] else nil,
		nextZ = if hasNext then arena.cz + p.next[2] else nil,
		nextZoneId = if climb then nil else run.zone.next,
		nextFloor = if climb and hasNext then climb.floor + 1 else nil, -- [v3] Next Floor portal
	})
end

local function unlockZone(player: Player, profile: Types.Profile, zoneId: string, toastKey: string, text: string)
	if profile.world.unlockedZones[zoneId] then
		return
	end
	profile.world.unlockedZones[zoneId] = true
	StateEvents.send(player, SE.Unlock, { id = "zone:" .. zoneId })
	toast(player, toastKey, text)
end

-- A zone's mini-boss or boss is down: loot fountain, first clear, unlocks, ZoneEnd (04 §3.5).
local function zoneBossCleared(run: Run, record: Record, players: { Player }, lootX: number, lootZ: number)
	local zoneId = run.zoneId
	local nextZoneId: string? = run.zone.next
	local source = if (Enemies :: any)[record.key] and (Enemies :: any)[record.key].boss then "boss" else "miniboss"
	local seconds = os.clock() - run.startedAt
	for _, p in players do
		local profile = profileOf(p)
		local firstClear = false
		local level = lootLevelFor(run, p)
		-- The loot fountain: everyone gets their own spray (04 §3.5, §7.2).
		chestFor(p, source, level, lootX, lootZ)
		if profile then
			local world = profile.world
			firstClear = world.zonesCleared[zoneId] ~= true
			if firstClear then
				-- Before marking the zone: dropFirstClear is "once per zone" on LootService's side.
				call("LootService", "dropFirstClear", p, zoneId, level, lootX, lootZ)
			end
			world.zonesCleared[zoneId] = true
			world.bossesBeaten[record.key] = true
			if nextZoneId then
				unlockZone(p, profile, nextZoneId, "zoneUnlocked", UIConfig.Toasts.zoneUnlocked)
			end
			-- [v3] Glimmerwood's last zone opens the next island (Coralcrest 2-1).
			if zoneId == Coralcrest.UnlockedBy then
				unlockZone(
					p,
					profile,
					Coralcrest.ZoneOrder[1],
					"coralcrestUnlocked",
					UIConfig.Toasts.coralcrestUnlocked
				)
			end
			markDirty(p, "bossKill")
		end
		StateEvents.send(
			p,
			SE.ZoneEnd,
			{ zoneId = zoneId, cleared = true, firstClear = firstClear, nextZoneId = nextZoneId }
		)
		dailyReport(p, Protocol.DailyKey.BossKill, 1)
		analytics(p, "zoneClear:" .. zoneId, math.floor(seconds))
	end
end

---------------------------------------------------------------------------------------------
-- [v3] The launch ending (04 §5) and the Prism Climb unlock

local function isStoryEnd(key: string): boolean
	local def = (Enemies :: any)[key]
	return key == Climb.UnlockBoss or (type(def) == "table" and def.storyEnd == true and def.keeper ~= true)
end

-- Opens the crack once (ProgressionService sends Unlock "climb" + ClimbState + the toast).
local function grantClimb(player: Player)
	local profile = profileOf(player)
	if profile == nil or climbSave(profile).unlocked then
		return
	end
	local Progress = svc("ProgressionService")
	if Progress and Progress.grantStoryUnlock then
		Progress.grantStoryUnlock(player, Climb.UnlockId)
		return
	end
	-- Fallback while ProgressionService.grantStoryUnlock lands: the same save change and events.
	local c = climbSave(profile)
	c.unlocked = true
	StateEvents.send(player, SE.Unlock, { id = Climb.UnlockId })
	StateEvents.send(player, SE.ClimbState, { unlocked = true, bestFloor = c.bestFloor, bestTime = c.bestTime })
	toast(player, "climbUnlocked", UIConfig.Toasts.climbUnlocked)
	markDirty(player, "climb")
end

local function finishEnding(player: Player)
	local profile = profileOf(player)
	if profile and profile.world.endingSeen ~= true then
		profile.world.endingSeen = true
		markDirty(player, "ending")
		funnel(player, Protocol.Funnel.StoryComplete)
	end
	grantClimb(player)
end

-- Beats go to every player who has not seen the ending (once per player); combat is off for them
-- meanwhile. The crack opens on the Map at the MapCrack beat; the portals wait for the last beat.
local function playEnding(run: Run)
	local viewers: { Player } = {}
	for _, p in run.players do
		local profile = profileOf(p)
		if profile and profile.world.endingSeen ~= true then
			table.insert(viewers, p)
		else
			grantClimb(p) -- seen it before: just make sure the crack is open
		end
	end
	if #viewers == 0 then
		openPortals(run)
		return
	end
	run.ending = true
	local cfg = Coralcrest.Ending
	local function watching(p: Player): boolean
		local st = State.states[p]
		return st ~= nil and st.run == run
	end
	for _, p in viewers do
		call("CombatService", "setHubMode", p, true)
	end
	for _, b in cfg.beats do
		task.delay(b.at, function()
			for _, p in viewers do
				if watching(p) then
					StateEvents.send(p, SE.EndingScene, { beat = b.beat, at = b.at, seconds = cfg.seconds })
					if b.beat == Protocol.EndingBeat.MapCrack then
						finishEnding(p)
					end
				end
			end
		end)
	end
	task.delay(cfg.seconds, function()
		for _, p in viewers do
			if watching(p) then
				finishEnding(p) -- also covers a config without a MapCrack beat
				call("CombatService", "setHubMode", p, false)
				StateEvents.send(p, SE.LumiLine, { key = "climbOpen", text = Climb.LumiLine })
			end
		end
		run.ending = false
		openPortals(run)
	end)
end

---------------------------------------------------------------------------------------------
-- [v3] Prism Climb: the Crack Keeper is down

-- Yields (the leaderboard write). The clear time is measured here, on the server; the
-- LeaderboardService validates it (minimum time per Floor, AFK) before it is ranked.
-- Returns ranked, newBest.
local function submitClimbClear(player: Player, floor: number, seconds: number, since: number): (boolean, boolean)
	local profile = profileOf(player)
	if profile == nil then
		return false, false
	end
	local c = climbSave(profile)
	local beforeFloor, beforeTime = c.bestFloor, c.bestTime
	local afk = call("AntiCheatService", "wasAfkSince", player, since) == true
	local ranked = false
	local Board = svc("LeaderboardService")
	if Board and Board.submitClear then
		local ok, result = pcall(Board.submitClear, player, floor, seconds, afk)
		if ok then
			ranked = result == true
		else
			warn("[ZoneService] LeaderboardService.submitClear failed:", result)
		end
	elseif floor > c.bestFloor or (floor == c.bestFloor and (c.bestTime == 0 or seconds < c.bestTime)) then
		-- Fallback while LeaderboardService lands: a clear still opens the next Floor (unranked).
		c.bestFloor = floor
		c.bestTime = seconds
		profile.world.highestFloor = math.max(profile.world.highestFloor, floor)
		markDirty(player, "climb")
	end
	return ranked, c.bestFloor ~= beforeFloor or c.bestTime ~= beforeTime
end

-- Floors 5 and 10: a one-time look (04 §8.3).
local function grantMilestone(player: Player, c: Types.ClimbSave, floor: number)
	local id = ClimbScaling.milestoneFor(floor, Climb.Milestones, c.milestones)
	local Shop = svc("ShopService")
	if id == nil or Shop == nil or Shop.grantCosmetic == nil then
		return -- without ShopService the milestone waits for the next clear of this Floor
	end
	local ok, granted = pcall(Shop.grantCosmetic, player, id, "milestone")
	if not ok then
		warn("[ZoneService] ShopService.grantCosmetic failed:", granted)
		return
	end
	c.milestones[tostring(floor)] = true
	markDirty(player, "climb")
	if granted ~= false then
		toast(player, "milestone", UIConfig.Toasts.milestone)
	end
end

local function climbCleared(run: Run, players: { Player }, lootX: number, lootZ: number)
	local climb = run.climb :: ClimbRun
	local floor = climb.floor
	local since = climb.timerStart or run.startedAt
	local seconds = math.ceil(os.clock() - since)
	local nextFloor = if floor < Climb.MaxFloor then floor + 1 else nil
	local LootSvc = svc("LootService")
	for _, p in players do
		if LootSvc and LootSvc.dropKeeper then
			LootSvc.dropKeeper(p, floor, climb.twistId, lootX, lootZ)
		else
			chestFor(p, "boss", lootLevelFor(run, p), lootX, lootZ)
		end
		dailyReport(p, Protocol.DailyKey.BossKill, 1)
		-- The server-timed value; AnalyticsService ignores its own onZoneCleared report as the repeat.
		call("AnalyticsService", "climbClear", p, floor, seconds)
		-- Callbacks must not yield (§1.2): the board write runs in its own thread.
		task.spawn(function()
			local ranked, newBest = submitClimbClear(p, floor, seconds, since)
			local profile = profileOf(p)
			if p.Parent ~= Players or profile == nil then
				return
			end
			local c = climbSave(profile)
			grantMilestone(p, c, floor)
			StateEvents.send(p, SE.FloorClear, {
				floor = floor,
				seconds = seconds,
				bestFloor = c.bestFloor,
				newBest = newBest,
				ranked = ranked,
				nextFloor = nextFloor,
			})
			StateEvents.send(
				p,
				SE.ClimbState,
				{ unlocked = c.unlocked, bestFloor = c.bestFloor, bestTime = c.bestTime }
			)
			toast(p, "floorCleared", string.format(UIConfig.Toasts.floorCleared, floor))
		end)
	end
end

local function onRunBossDefeated(run: Run, record: Record)
	if run.cleared then
		return
	end
	LanternRun.win(run) -- before `cleared`: it still knows the attempt was lit
	run.cleared = true
	run.boss = nil
	local index = #run.rooms
	local arena = run.rooms[index]
	arena.waveActive = false
	local players = table.clone(run.players)
	local lf = run.cfg.Arena.lootFountain
	local lootX, lootZ = arena.plan.cx + lf[1], arena.plan.cz + lf[2]

	if run.climb then
		climbCleared(run, players, lootX, lootZ)
	else
		zoneBossCleared(run, record, players, lootX, lootZ)
	end

	Fwd.runRoomCleared(run, index)
	sendTrail(run, arena.liveId, {})
	if run.climb == nil and isStoryEnd(record.key) then
		playEnding(run)
	else
		openPortals(run)
	end
	fire(State.zoneClearedListeners, "onZoneCleared", players, run.zoneId)
end

local function travelNext(run: Run)
	if not hasNextPortal(run) then
		return
	end
	local climb = run.climb
	run.leaving = true
	local function rearm()
		task.delay(K.PORTAL_RETRY_SECONDS, function()
			run.leaving = false
		end)
	end
	if climb and isKilled("climb") then
		-- Kill switch flipped mid-climb: this Floor still counts, the next one waits (§0).
		for _, p in run.players do
			toast(p, "featureOff", UIConfig.Toasts.featureOff)
		end
		rearm()
		return
	end
	local players = table.clone(run.players)
	task.spawn(function()
		local Travel = svc("TravelService")
		local fn: any = if climb then (Travel and Travel.toClimb) else (Travel and Travel.toNextZone)
		if fn then
			local ok, err
			if climb then
				ok, err = pcall(fn, players, climb.floor + 1, run.handoff.partyId)
			else
				ok, err = pcall(fn, players, run.zone.next)
			end
			if not ok then
				warn("[ZoneService] TravelService next trip failed:", err)
			end
			-- Still here (TravelFailed): re-arm the portals after a short pause, never in a loop.
			rearm()
			return
		end
		-- No TravelService: restart in place with a fresh seed (what the Run place does anyway).
		local seed = Random.new():NextInteger(1, 2 ^ 31 - 1)
		local handoff: Types.PartyHandoff = {
			runId = run.handoff.runId .. ":next",
			partyId = run.handoff.partyId,
			zoneId = if climb then Climb.ZoneId else run.zone.next,
			leaderUserId = run.leaderUserId,
			members = run.handoff.members,
			seed = seed,
			createdAt = os.time(),
		}
		if climb then
			local floor = climb.floor + 1
			handoff.floor = floor
			handoff.biome = ClimbScaling.pickBiome(seed, Climb.Biomes)
			handoff.twist = Twists.pick(floor, seed, Climb.TwistOrder, Climb.TwistFromFloor)
		end
		ZoneService.startRun(players, handoff)
	end)
end

local function travelHub(run: Run)
	run.leaving = true
	local players = table.clone(run.players)
	task.spawn(function()
		travelToHub(players)
		task.delay(K.PORTAL_RETRY_SECONDS, function()
			run.leaving = false
		end)
	end)
end

---------------------------------------------------------------------------------------------
-- Runs: room flow

function Fwd.runRoomCleared(run: Run, index: number)
	local room = run.rooms[index]
	if room.state == "cleared" then
		return
	end
	room.state = "cleared"
	room.waveActive = false
	table.clear(room.queue)
	local p = room.plan
	if p.kind ~= "arena" then
		call(run.builder, "setDoorOpen", run.slot, room.liveId, true)
	end
	for _, hero in heroesInRoom(run, room.liveId) do
		StateEvents.send(hero, SE.Room, { roomId = room.liveId, state = "cleared" })
	end
	-- Golden trail: from here to this room's door, then on to the next door (04 §3.5).
	local nextRoom = run.rooms[index + 1]
	if nextRoom then
		local points = table.clone(p.trail)
		table.move(nextRoom.plan.trail, 1, #nextRoom.plan.trail, #points + 1, points)
		sendTrail(run, nextRoom.liveId, points)
	end
	-- Room chest for the fights (fight and Elite rooms; bonus rooms pay out on their own).
	if p.kind == "fight" or p.kind == "elite" then
		local chestX, chestZ = p.exitX, p.exitZ + run.cfg.Run.doorWidth
		for _, hero in run.players do
			chestFor(hero, "chest", lootLevelFor(run, hero), chestX, chestZ)
		end
	end
	for _, hero in run.players do
		markDirty(hero, "roomClear")
	end
	-- [v3] Loot Sweep (GDD 3.1): a moment later, so the last kill's loot (and the room chest or the
	-- loot fountain) has landed. LootService decides per player (tutorial flag, setting, kill switch).
	local liveRoomId = room.liveId
	task.delay(Loot.Sweep.delayAfterClear, function()
		for _, hero in run.players do
			call("LootService", "sweepRoom", hero, liveRoomId)
		end
	end)
	fire(State.roomClearedListeners, "onRoomCleared", table.clone(run.players), room.liveId, p.kind)
end

local function activateRunRoom(run: Run, index: number)
	local room = run.rooms[index]
	if room.state ~= "idle" or not run.alive then
		return
	end
	room.state = "fighting"
	local climb = run.climb
	if climb and climb.timerStart == nil then
		climb.timerStart = os.clock() -- the clear time runs from room 1 (04 §8.5)
	end
	for _, hero in heroesInRoom(run, room.liveId) do
		StateEvents.send(hero, SE.Room, { roomId = room.liveId, state = "fighting" })
	end
	local kind = room.plan.kind
	if kind == "fight" or kind == "elite" then
		startRunWave(run, index, 1)
	elseif kind == "bonus" then
		Bonus.start(run, index)
	elseif kind == "arena" then
		startArena(run, index)
	end
end

-- A room may start once every room before it is cleared (rooms are linear, 04 §3.5).
local function roomReachable(run: Run, index: number): boolean
	for i = 1, index - 1 do
		if run.rooms[i].state ~= "cleared" then
			return false
		end
	end
	return true
end

function Fwd.onEnterRunRoom(_st: ZoneState, run: Run, index: number)
	if index > 1 and roomReachable(run, index) then
		activateRunRoom(run, index)
	end
end

-- Same box GlimmerwoodBuilder gives the room's RoomBounds part: floor + entry corridor (+ the
-- start clearing for room 1).
local function inRunBounds(run: Run, index: number, x: number, z: number): boolean
	local p = run.rooms[index].plan
	local top: number
	if index == 1 then
		local Builder = svc("GlimmerwoodBuilder")
		local depth = if Builder and Builder.StartPadDepth then Builder.StartPadDepth else 0
		top = run.plan.originZ + depth
	else
		top = run.rooms[index - 1].plan.exitZ
	end
	local bottom = p.cz - p.sizeZ / 2
	return x >= p.cx - p.sizeX / 2 and x <= p.cx + p.sizeX / 2 and z >= bottom and z <= top
end

-- Sticky detection inside a run: the bounds of the run's own rooms only.
local function detectRunRoom(st: ZoneState, run: Run, x: number, z: number): string
	local current = run.byLive[st.room]
	if current and inRunBounds(run, current, x, z) then
		return st.room
	end
	for i, room in run.rooms do
		if inRunBounds(run, i, x, z) then
			return room.liveId
		end
	end
	return st.room
end

local function checkRunChange(st: ZoneState, run: Run, newRoom: string, z: number): string
	local from = run.byLive[st.room]
	local to = run.byLive[newRoom]
	if from == nil or to == nil or to <= from then
		return "allow" -- first placement, or walking back through open doors
	end
	for i = from, to - 1 do
		local room = run.rooms[i]
		if room.state ~= "cleared" then
			if z < room.plan.exitZ - Prologue.Flow.doorPastMargin then
				return "reject"
			end
			return "hold"
		end
	end
	return "allow"
end

local function tickRun(run: Run, dt: number)
	if not run.alive then
		return
	end
	for index, room in run.rooms do
		if room.state ~= "fighting" then
			continue
		end
		local kind = room.plan.kind
		if kind == "fight" or kind == "elite" then
			drainQueue(run, room)
			checkRunWaveClear(run, index)
		elseif kind == "bonus" then
			Bonus.tick(run, index, dt)
		elseif kind == "arena" then
			drainQueue(run, room)
		end
	end

	-- Healing Fountains: walk in to heal fully (4 Hz, Combat.Fountain.radius, own room only).
	local radiusSq = CombatConfig.Fountain.radius * CombatConfig.Fountain.radius
	for _, p in run.players do
		local st = State.states[p]
		local ps = playerState(p)
		if st == nil or ps == nil or not ps.alive or ps.hp >= ps.maxHp then
			continue
		end
		for _, f in run.fountains do
			if st.room == f.roomId and Shapes2D.distSq(ps.x, ps.z, f.x, f.z) <= radiusSq then
				call("CombatService", "healFull", p)
				break
			end
		end
	end

	-- End portals: Hub for anyone; Next Zone / Next Floor is the leader's step (04 §7.1).
	if run.portalsOpen and not run.leaving then
		local arena = run.rooms[#run.rooms]
		local portals = run.cfg.Arena.portals
		local r = run.cfg.Arena.portalRadius
		for _, p in heroesInRoom(run, arena.liveId) do
			local ps = playerState(p)
			if ps == nil then
				continue
			end
			local hx, hz = arena.plan.cx + portals.hub[1], arena.plan.cz + portals.hub[2]
			local nx, nz = arena.plan.cx + portals.next[1], arena.plan.cz + portals.next[2]
			if Shapes2D.distSq(ps.x, ps.z, hx, hz) <= r * r then
				travelHub(run)
				return
			elseif hasNextPortal(run) and p == runLeader(run) and Shapes2D.distSq(ps.x, ps.z, nx, nz) <= r * r then
				travelNext(run)
				return
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Runs: start and end

local function freeSlot(): number?
	if not PlaceKind.isDev() then
		return 1 -- Run place: one run per server
	end
	for slot = 1, Places.Dev.RunSlots do
		if State.runsBySlot[slot] == nil then
			return slot
		end
	end
	return nil
end

local function slotOrigin(slot: number): (number, number)
	if not PlaceKind.isDev() then
		return Places.RunOrigin[1], Places.RunOrigin[2]
	end
	return Places.Dev.RunSlotOriginX + (slot - 1) * Places.Dev.RunSlotSpacing, Places.Dev.RunSlotOriginZ
end

local function endRun(run: Run)
	if not run.alive then
		return
	end
	run.alive = false
	run.trove:Clean()
	local Entity = svc("EntityService")
	for _, room in run.rooms do
		table.clear(room.queue)
		if Entity then
			Entity.despawnRoom(room.liveId)
		end
		State.runByLive[room.liveId] = nil
		if #run.pools > 0 then
			call("CombatService", "setTidePools", room.liveId, nil)
		end
	end
	if State.runsBySlot[run.slot] == run then
		State.runsBySlot[run.slot] = nil
	end
	-- Heroes may still stand on it behind the travel screen; a new run in this slot rebuilds it
	-- at once anyway (GlimmerwoodBuilder.build destroys the old copy first).
	local slot = run.slot
	local builder = run.builder
	task.delay(K.GEOMETRY_LINGER, function()
		if State.runsBySlot[slot] == nil then
			call(builder, "destroy", slot)
		end
	end)
end

-- Takes a hero out of their run (or the prologue) without moving them; the caller moves them.
local function detach(st: ZoneState)
	local player = st.player
	if st.mode == K.MODE_PROLOGUE then
		exitPrologue(st)
		return
	end
	local run = st.run
	if run == nil then
		return
	end
	st.run = nil
	st.mode = K.MODE_NONE
	st.room = ""
	local i = table.find(run.players, player)
	if i then
		table.remove(run.players, i)
	end
	call("CombatService", "setCombatLevel", player, nil)
	call("EntityService", "despawnSummons", player)
	-- [v3] Run-only buffs end with the run: the Lantern, Zoomies, and a half-watched ending.
	if run.lanternOn then
		LanternRun.set(run, player, false)
	end
	if run.climb then
		call("CombatService", "setSpeedMult", player, 1)
	end
	if run.ending then
		call("CombatService", "setHubMode", player, false)
	end
	if #run.players == 0 then
		endRun(run)
	elseif run.leaderUserId == player.UserId then
		run.leaderUserId = run.players[1].UserId
	end
end

-- Yields: places one hero at the start clearing.
local function placeAtStart(st: ZoneState, run: Run, k: number)
	local player = st.player
	local offsets = { { 0, 0 }, { K.PARTY_SPREAD, 0 }, { -K.PARTY_SPREAD, 0 }, { 0, K.PARTY_SPREAD } }
	local o = offsets[(k - 1) % #offsets + 1]
	moveHero(player, runCFrame(run.startX + o[1], run.startZ + o[2]))
end

-- ZoneStart (v2 fields) plus [v3] biome, floor and twistId for the HUD and the Map.
local function zoneStartPayload(run: Run, outlines: { any }): { [string]: any }
	local climb = run.climb
	return {
		zoneId = run.zoneId,
		name = run.zone.name,
		level = run.plan.level,
		rooms = outlines,
		lumiLine = if climb then Lumi.ClimbFloor else (Lumi.Zones :: any)[run.zoneId],
		biome = run.biome,
		floor = if climb then climb.floor else nil,
		twistId = if climb then climb.twistId else nil,
	}
end

local function beginRun(run: Run)
	local first = run.rooms[1]
	local outlines = {}
	for i, room in run.rooms do
		outlines[i] = roomOutline(room)
	end
	-- Tide pools (04 §3.1): CombatService owns the hazard (Slow only, throttled Status events).
	-- Pools are world circles, so every room gets the run's list; only the hero's room counts.
	if #run.pools > 0 then
		for _, room in run.rooms do
			call("CombatService", "setTidePools", room.liveId, run.pools)
		end
	end
	local climb = run.climb
	-- A climb has its own per-floor bark; the zone's unlock line is for the story zones.
	local lumiText = if climb then Lumi.ClimbFloor else (Lumi.Zones :: any)[run.zoneId]
	for _, p in run.players do
		local st = State.states[p]
		if st then
			changeRoom(st, first.liveId)
		end
		StateEvents.send(p, SE.ZoneStart, zoneStartPayload(run, outlines))
		if lumiText then
			StateEvents.send(p, SE.LumiLine, { key = "zone:" .. run.zoneId, text = lumiText })
		end
		if climb then
			-- The one Twist of this climb, before the first room (no Twist below TwistFromFloor).
			local twist = climb.twist
			StateEvents.send(p, SE.Twist, {
				twistId = climb.twistId,
				name = if twist then twist.name else nil,
				icon = if twist then twist.icon else nil,
				floor = climb.floor,
			})
		end
	end
	sendTrail(run, first.liveId, first.plan.trail)
	fire(State.runStartedListeners, "onRunStarted", table.clone(run.players), run.zoneId)
	local delay = K.FIRST_WAVE_DELAY + (if climb and climb.twistId then K.TWIST_BANNER_SECONDS else 0)
	task.delay(delay, function()
		activateRunRoom(run, 1)
	end)
end

---------------------------------------------------------------------------------------------
-- Poll (4 Hz)

local function rejectMove(st: ZoneState, reason: string, cf: CFrame)
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.flag(st.player, "doorSkip:" .. reason, AntiCheatConfig.Score.doorSkip)
	end
	st.busy = true
	task.spawn(function()
		moveHero(st.player, cf)
		st.busy = false
	end)
end

local function pollPlayer(st: ZoneState)
	local player = st.player
	local root = rootOf(player)
	if root == nil then
		return
	end
	local pos = root.Position
	local x, z = pos.X, pos.Z

	if st.mode ~= K.MODE_HUB and PlaceKind.hosts("hub") and inBox(HubConfig.bounds, x, z) then
		-- Arrived in Lumen Square (HubService placed them). Whatever they were doing is over; a
		-- travel path that skipped leaveRun (e.g. the prologue portal) must not leave stale state.
		ZoneService.leaveRun(player)
		st.mode = K.MODE_HUB
		call("HeroRigService", "setJumpEnabled", player, true)
		setCeiling(player, Progression.MaxLevel)
		changeRoom(st, HubConfig.id)
		return
	end

	if st.mode == K.MODE_PROLOGUE then
		local newRoom = detectPrologueRoom(st, x, z)
		if newRoom ~= st.room then
			local verdict = checkPrologueChange(st, newRoom, z)
			if verdict == "reject" then
				rejectMove(st, newRoom, spawnCFrame(st.room))
				return
			elseif verdict == "allow" then
				changeRoom(st, newRoom)
			end
		end
		tickPrologue(st, x, z)
	elseif st.mode == K.MODE_RUN and st.run then
		local run = st.run :: Run
		local newRoom = detectRunRoom(st, run, x, z)
		if newRoom ~= st.room then
			local verdict = checkRunChange(st, run, newRoom, z)
			if verdict == "reject" then
				local index = run.byLive[st.room] or 1
				rejectMove(st, newRoom, runCFrame(entrancePoint(run, index)))
				return
			elseif verdict == "allow" then
				changeRoom(st, newRoom)
			end
		end
	end
end

local function pollZones(dt: number)
	for _, run in State.runsBySlot do
		tickRun(run, dt)
	end
	for _, st in State.states do
		if st.loaded and not st.busy then
			pollPlayer(st)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Event handlers

-- Event and intent handlers, wired up in ZoneService.Start.
local Handlers = {}

function Handlers.onEnemyDied(record: Record, killer: Player?)
	-- Runs: the boss/mini-boss ends the zone; waves are checked by the 4 Hz tick.
	local run = State.runByLive[record.roomId]
	if run then
		if
			run.alive
			and not run.cleared
			and (record == run.boss or (record.key == run.bossKey and (record.boss or record.miniBoss == true)))
		then
			onRunBossDefeated(run, record)
		end
		return
	end
	for player, st in State.states do
		if not st.loaded or st.mode ~= K.MODE_PROLOGUE or st.runs[record.roomId] == nil then
			continue
		end
		st.lastDeathX, st.lastDeathZ = record.x, record.z
		if not st.firstKill and (killer == nil or killer == player) then
			st.firstKill = true
			funnel(player, Protocol.Funnel.FirstKill)
			completeBeat(st, Beat.Attack)
		end
		if record.boss and st.boss == record then
			onPrologueBossDefeated(st, record)
		else
			-- Deferred: the record leaves EntityService's alive list after its death callbacks.
			task.defer(function()
				if st.alive then
					checkPrologueWaveClear(st, record.roomId)
				end
			end)
		end
	end
end

function Handlers.onBossPhase(record: Record, phase: number)
	if phase ~= 2 then
		return
	end
	for _, st in State.states do
		if st.boss == record and st.mode == K.MODE_PROLOGUE then
			setBeat(st, Beat.BossPhase2)
		end
	end
end

function Handlers.onLevelUp(player: Player, _level: number, unlocks: { string })
	local st = State.states[player]
	if st == nil or st.mode ~= K.MODE_PROLOGUE then
		return
	end
	if table.find(unlocks, "super") then
		setBeat(st, Beat.Super)
		afterBeat(st, Beat.Super, Prologue.Flow.superBeatGateSeconds, function()
			Portal.prompt(st)
		end)
	elseif table.find(unlocks, "skill2") then
		setBeat(st, Beat.SecondSkill)
	end
end

function Handlers.onSkillUsed(player: Player, slotKey: string)
	local st = State.states[player]
	if st == nil then
		return
	end
	if st.mode == K.MODE_RUN then
		Bonus.hitCrystals(player, slotKey)
		return
	end
	if slotKey == "skill1" then
		completeBeat(st, Beat.FirstSkill)
	elseif slotKey == "skill2" then
		completeBeat(st, Beat.SecondSkill)
	elseif slotKey == "super" then
		completeBeat(st, Beat.Super)
	end
end

function Handlers.onPlayerDied(player: Player)
	local st = State.states[player]
	if st == nil or st.mode ~= K.MODE_PROLOGUE or st.room ~= "arena" then
		return
	end
	-- Invisible prologue assist: after N deaths the boss takes more damage (05 §2.3).
	st.arenaDeaths += 1
	local assist = Enemies.crackshell.Assist
	local boss = st.boss
	if boss and st.arenaDeaths >= assist.deathsBeforeAssist then
		boss.damageTakenMult = assist.damageTakenMult
	end
end

-- Whole party down (01 §9): everyone respawns at the room entrance; a boss goes back to the start
-- of its current phase.
function Handlers.onPartyWiped(roomId: string)
	local run = State.runByLive[roomId]
	if run == nil or not run.alive then
		return
	end
	local index = run.byLive[roomId] or 1
	local inBossFight = run.rooms[index].plan.kind == "arena"
		and run.rooms[index].state == "fighting"
		and not run.cleared
	if run.boss and inBossFight then
		call("AIService", "resetBossPhase", run.boss)
	end
	if inBossFight then
		LanternRun.countWipe(run) -- [v3] Lumi's Lantern counts wipes in a row on this story boss
	end
	task.delay(CombatConfig.Respawn.wipeRespawnDelay, function()
		if not run.alive then
			return
		end
		local x, z = entrancePoint(run, index)
		for k, p in run.players do
			local o = (k - 1) * 2 - (#run.players - 1)
			call("CombatService", "respawnAt", p, x + o, z)
		end
		if inBossFight then
			LanternRun.maybeLight(run) -- the next attempt starts now: light it if the party earned it
		end
	end)
end

function Handlers.onPickedUp(player: Player, item: Types.Item)
	local st = State.states[player]
	if st and st.equipFlow and st.beat == Beat.Grab and isWeapon(item) then
		setBeat(st, Beat.OpenBag)
	end
end

function Handlers.onEquipped(player: Player, _slot: string, _item: Types.Item)
	local st = State.states[player]
	if st and st.equipFlow then
		finishEquipFlow(st)
	end
end

function Handlers.onPickHero(player: Player, arg: any)
	local st = State.states[player]
	if st == nil or not st.loaded or st.mode ~= K.MODE_PROLOGUE or type(arg) ~= "string" then
		return
	end
	local profile = profileOf(player)
	if profile == nil or profile.tutorial.heroPicked then
		return
	end
	local heroId = string.lower(arg)
	local def = (Heroes :: any)[heroId]
	local statuePos = (Prologue.Rooms.start.statues :: any)[heroId]
	if type(def) ~= "table" or def.playable ~= true or not table.find(Heroes.Playable, heroId) or statuePos == nil then
		return -- "Coming soon!" heroes are shown client-side only
	end
	local root = rootOf(player)
	if root == nil or not near(root.Position.X, root.Position.Z, statuePos, Prologue.Flow.pickRange) then
		return
	end
	local switched = profile.activeHero ~= heroId
	local heroesChanged = profile.heroes[heroId] == nil
	if heroesChanged and not Fwd.createPrologueHero(player, profile, heroId) then
		return
	end
	profile.activeHero = heroId
	profile.tutorial.heroPicked = true
	markDirty(player, "heroPicked")
	if switched then
		-- The client mirror learns about the new hero save the same way a hub switch tells it.
		StateEvents.send(player, SE.HeroSwitched, { heroId = heroId, hero = profile.heroes[heroId] })
		call("HeroRigService", "applyHero", player, heroId)
		call("CombatService", "refreshStats", player)
		call("CombatService", "refreshLoadout", player)
		call("ProgressionService", "pushStats", player)
	end
	local Data = svc("DataService")
	if heroesChanged and Data and Data.toClientProfile then
		-- The default hero's save may have been dropped: HeroSwitched cannot say that, a full copy can.
		StateEvents.send(player, SE.Profile, { profile = Data.toClientProfile(profile) })
	end
	setDoor("doorStart", true)
	funnel(player, Protocol.Funnel.HeroPicked)
	completeBeat(st, Beat.PickHero)
	local target = Prologue.Rooms.room1.moveTarget
	setBeat(st, Beat.Move, target[1], target[2])
end

-- Picking a hero other than the default at the statue: that hero is THE first hero (level 1, its
-- starter weapon). The untouched default save made with the new profile is dropped, so the other
-- hero later starts at Heroes.SecondHeroStartLevel in the hub like any second hero (02 §1.2).
function Fwd.createPrologueHero(player: Player, profile: Types.Profile, heroId: string): boolean
	local Data = svc("DataService")
	if Data == nil then
		return false
	end
	local created: Types.HeroSave? = if Data.createHero then Data.createHero(player, heroId, 1) else nil
	if created == nil and profile.heroes[heroId] == nil then
		-- DataService without createHero (MVP): build the save the same way here.
		local def = (Heroes :: any)[heroId]
		local gear: { [string]: Types.Item } = {}
		for slot, tpl in (if def and def.starterGear then def.starterGear else {}) :: any do
			gear[slot] = { id = Data.nextItemId(player), b = tpl.b, r = tpl.r, il = tpl.il, s = table.clone(tpl.s) }
		end
		profile.heroes[heroId] = { level = 1, xp = 0, sparks = {}, gear = gear }
	end
	local hero = profile.heroes[heroId]
	if hero == nil then
		return false
	end
	hero.level = math.max(hero.level, 1)
	local default = profile.heroes[Heroes.Starting]
	if Heroes.Starting ~= heroId and default and default.level <= 1 and default.xp == 0 then
		profile.heroes[Heroes.Starting] = nil
	end
	return true
end

local function isFirstOpenId(id: string): boolean
	for _, v in Protocol.FirstOpen do
		if v == id then
			return true
		end
	end
	return false
end

function Handlers.onTutorialAck(player: Player, arg: any)
	local st = State.states[player]
	if st == nil or type(arg) ~= "string" then
		return
	end
	if arg == Protocol.TutorialAck.BagOpened then
		if st.equipFlow and st.beat == Beat.OpenBag then
			setBeat(st, Beat.Equip)
		end
		return
	end
	local profile = profileOf(player)
	if profile == nil then
		return
	end
	local t = profile.tutorial
	if arg == Protocol.TutorialAck.EquipBestSeen then
		if not t.equipBestSeen then
			t.equipBestSeen = true
			markDirty(player, "tutorial")
			StateEvents.send(player, SE.TutorialFlag, { key = "equipBestSeen", value = true })
		end
		return
	end
	if arg == Protocol.TutorialAck.SparkCardSeen then
		if not t.sparkTaught then
			t.sparkTaught = true
			markDirty(player, "tutorial")
			StateEvents.send(player, SE.TutorialFlag, { key = "sparkTaught", value = true })
		end
		return
	end
	local prefix = Protocol.TutorialAck.FirstOpenPrefix
	if string.sub(arg, 1, #prefix) == prefix then
		local id = string.sub(arg, #prefix + 1)
		if isFirstOpenId(id) then
			t.firstOpens = t.firstOpens or {}
			if not t.firstOpens[id] then
				t.firstOpens[id] = true
				markDirty(player, "tutorial")
				StateEvents.send(player, SE.TutorialFlag, { key = "firstOpens", value = true, sub = id })
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Player lifecycle

-- Doors and room states for a hero resuming at `room` (05 §2.3: rejoin at the last room).
local function restoreProgress(st: ZoneState, profile: Types.Profile, room: string)
	local t = profile.tutorial
	local idx = roomIndex(room)
	if t.heroPicked then
		setDoor("doorStart", true)
	end
	for i, roomId in Prologue.RoomOrder do
		if i < idx and roomId ~= "start" then
			getRoomRun(st, roomId).state = "cleared"
		end
	end
	if idx >= roomIndex("room2") then
		setDoor("door1", true)
	end
	if idx >= roomIndex("arena") then
		setDoor("doorBoss", true)
	end
	-- Room 1 is done once the first equip was taught; skip straight to the open door.
	if room == "room1" and t.equipTaught then
		getRoomRun(st, "room1").state = "cleared"
		setDoor("door1", true)
	end
end

-- Where this hero belongs right now, or nil while travelling.
local function homeCFrame(st: ZoneState): CFrame?
	if st.mode == K.MODE_PROLOGUE then
		return spawnCFrame(if st.room ~= "" then st.room else "start")
	elseif st.mode == K.MODE_RUN and st.run then
		local run = st.run :: Run
		return runCFrame(entrancePoint(run, run.byLive[st.room] or 1))
	elseif st.mode == K.MODE_HUB then
		return spawnCFrame(HubConfig.id)
	end
	return nil
end

-- After a placement: if the character was replaced meanwhile, put the new one where it belongs.
function Fwd.flushPendingMove(st: ZoneState)
	if not st.pendingMove or not st.alive then
		return
	end
	st.pendingMove = false
	local cf = homeCFrame(st)
	if cf then
		st.busy = true
		moveHero(st.player, cf)
		st.busy = false
	end
end

local function startPrologue(st: ZoneState, profile: Types.Profile)
	local player = st.player
	local t = profile.tutorial
	st.mode = K.MODE_PROLOGUE
	local room = "start"
	if t.heroPicked and roomIndex(t.lastRoom) > 0 then
		room = t.lastRoom
	end
	restoreProgress(st, profile, room)

	call("CombatService", "setHubMode", player, false)
	call("HeroRigService", "setJumpEnabled", player, CombatConfig.JumpInZones)
	lighting(player, Prologue.biome)

	st.busy = true
	moveHero(player, spawnCFrame(room))
	if not st.alive then
		return
	end
	st.loaded = true
	changeRoom(st, room)
	st.busy = false
	Fwd.flushPendingMove(st)

	if not t.heroPicked then
		local statue = Prologue.Rooms.start.statues.brann
		setBeat(st, Beat.PickHero, statue[1], statue[2])
	elseif room == "start" or (room == "room1" and getRoomRun(st, "room1").state == "idle") then
		local target = Prologue.Rooms.room1.moveTarget
		setBeat(st, Beat.Move, target[1], target[2])
	end
end

-- A returning hero in the Dev place (it starts at the prologue's SpawnLocation): TravelService
-- normally sends them to the hub on arrival; if nobody did within a moment, we ask it ourselves.
local function routeReturning(st: ZoneState)
	task.delay(K.RETURNING_GRACE, function()
		if not st.alive or st.mode ~= K.MODE_NONE or st.busy then
			return
		end
		travelToHub({ st.player })
	end)
end

local function onProfileLoaded(player: Player, profile: Types.Profile)
	if State.states[player] == nil and player.Parent == Players then
		-- The save can load before our PlayerAdded handler ran (memory mode in Studio).
		Fwd.onPlayerAdded(player)
	end
	local st = State.states[player]
	if st == nil or st.loaded then
		return
	end
	st.runs = {}
	st.beat = 0
	if st.mode ~= K.MODE_RUN then
		st.room = ""
	end

	local t = profile.tutorial
	if not t.prologueDone and PlaceKind.hosts("prologue") then
		startPrologue(st, profile)
		return
	end
	st.loaded = true
	if st.mode == K.MODE_NONE and PlaceKind.isDev() then
		-- The Prologue place leaves this to TravelService's arrival (a second teleport call would race).
		routeReturning(st)
	end
	-- Hub place: HubService/TravelService place the hero; Run place: startRun does.
end

-- Respawned characters (void falls, reloads) land at the current area's entrance. A rig swap at the
-- same spot (HeroRigService, RigSwap attribute) is not a respawn and stays where it is.
local function onCharacterAdded(st: ZoneState, character: Model)
	if st.busy then
		-- A placement is running and may have missed this character; redo it when it finishes.
		st.pendingMove = true
		return
	end
	if not st.loaded then
		return
	end
	task.defer(function()
		if not st.alive or st.player.Character ~= character or st.busy then
			return
		end
		local Rig = svc("HeroRigService")
		local swapAttr = if Rig and Rig.RigSwapAttribute then Rig.RigSwapAttribute else "RigSwap"
		local root = rootOf(st.player)
		if character:GetAttribute(swapAttr) and root and st.room ~= "" then
			-- Still inside the room it belongs to: nothing to fix.
			local x, z = root.Position.X, root.Position.Z
			local inside = false
			if st.mode == K.MODE_PROLOGUE then
				inside = detectPrologueRoom(st, x, z) == st.room
			elseif st.mode == K.MODE_RUN and st.run then
				inside = detectRunRoom(st, st.run :: Run, x, z) == st.room
			elseif st.mode == K.MODE_HUB then
				inside = inBox(HubConfig.bounds, x, z)
			end
			if inside then
				return
			end
		end
		local cf = homeCFrame(st)
		if cf then
			moveHero(st.player, cf)
		end
		if Rig then
			Rig.setJumpEnabled(st.player, st.mode == K.MODE_HUB)
		end
		if st.mode == K.MODE_HUB then
			call("CombatService", "setHubMode", st.player, true)
		end
	end)
end

function Fwd.onPlayerAdded(player: Player)
	if State.states[player] then
		return
	end
	local st: ZoneState = {
		player = player,
		trove = Trove.new(),
		alive = true,
		loaded = false,
		busy = false,
		mode = K.MODE_NONE,
		room = "",
		beat = 0,
		runs = {},
		boss = nil,
		arenaDeaths = 0,
		firstKill = false,
		equipFlow = false,
		flowToken = 0,
		lockedDoor = nil,
		portalOpen = false,
		lastDeathX = 0,
		lastDeathZ = 0,
		pendingMove = false,
		run = nil,
	}
	State.states[player] = st
	st.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(st, character)
	end)
end

local function onPlayerRemoving(player: Player)
	local st = State.states[player]
	if st == nil then
		return
	end
	st.alive = false
	st.flowToken += 1
	detach(st)
	st.trove:Clean()
	State.states[player] = nil
	if prologueCount() == 0 then
		resetPrologueWorld()
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ZoneService.Init(reg: Types.Registry)
	State.registry = reg
end

function ZoneService.Start()
	if PlaceKind.get() == "Prologue" and Players.MaxPlayers > Places.PrologueMaxPlayers then
		warn(
			string.format(
				"[ZoneService] Players.MaxPlayers is %d; the prologue shares doors, portal, lighting and slow"
					.. " motion between players. Set Max Players to %d for this place.",
				Players.MaxPlayers,
				Places.PrologueMaxPlayers
			)
		)
	end
	Players.PlayerAdded:Connect(Fwd.onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		Fwd.onPlayerAdded(player)
	end

	local Data = svc("DataService")
	if Data then
		-- Callbacks must not yield (§1.2): placement moves the hero, so it runs in its own thread.
		Data.onProfileLoaded(function(player: Player, profile: Types.Profile)
			task.spawn(onProfileLoaded, player, profile)
		end)
	else
		warn("[ZoneService] DataService missing: heroes will not be placed")
	end

	local Entity = svc("EntityService")
	if Entity then
		Entity.onDied(Handlers.onEnemyDied)
	end
	local AI = svc("AIService")
	if AI then
		AI.onBossPhase(Handlers.onBossPhase)
	end
	local Combat = svc("CombatService")
	if Combat then
		Combat.onPlayerDied(Handlers.onPlayerDied)
		Combat.onSkillUsed(Handlers.onSkillUsed)
		if Combat.onPartyWiped then
			Combat.onPartyWiped(Handlers.onPartyWiped)
		end
	end
	local Progress = svc("ProgressionService")
	if Progress then
		Progress.onLevelUp(Handlers.onLevelUp)
	end
	local Inventory = svc("InventoryService")
	if Inventory then
		Inventory.onEquipped(Handlers.onEquipped)
	end
	local LootSvc = svc("LootService")
	if LootSvc then
		LootSvc.onPickedUp(Handlers.onPickedUp)
	end

	-- StartZone / ReturnToHub are PartyService's and TravelService's now (§3.3); the MVP Map stand
	-- and its arena replay are retired.
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onIntent(Protocol.IntentAction.PickHero, Handlers.onPickHero)
		AntiCheat.onIntent(Protocol.IntentAction.TutorialAck, Handlers.onTutorialAck)
	else
		warn("[ZoneService] AntiCheatService missing: hero pick and tutorial acks are disabled")
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < Prologue.Flow.tickSeconds then
			return
		end
		local step = acc
		acc = 0
		pollZones(step)
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function ZoneService.getPlayerRoom(player: Player): string
	local st = State.states[player]
	if st == nil then
		return if PlaceKind.hosts("prologue") then "start" else HubConfig.id
	end
	if st.room ~= "" then
		return st.room
	end
	if st.mode == K.MODE_PROLOGUE or (st.mode == K.MODE_NONE and not PlaceKind.hosts("hub")) then
		return if PlaceKind.hosts("prologue") then "start" else ""
	end
	return HubConfig.id -- travelling to the hub: check positions against where they are going
end

function ZoneService.isPrologue(player: Player): boolean
	local st = State.states[player]
	return st ~= nil and st.mode == K.MODE_PROLOGUE
end

function ZoneService.isHub(player: Player): boolean
	local st = State.states[player]
	return st ~= nil and st.mode == K.MODE_HUB
end

function ZoneService.getZoneLevel(player: Player): number
	local st = State.states[player]
	if st and st.run then
		return (st.run :: Run).plan.level
	end
	local level = heroLevel(player)
	if st and st.mode == K.MODE_PROLOGUE then
		return math.clamp(level, Prologue.minLevel, Prologue.maxLevel)
	end
	return math.clamp(level, 1, Progression.MaxLevel)
end

-- Run loot and XP use the hero's own level, clamped to the zone (04 §3.4).
function ZoneService.getLootLevel(player: Player): number
	local st = State.states[player]
	if st and st.run then
		return lootLevelFor(st.run :: Run, player)
	end
	return ZoneService.getZoneLevel(player)
end

-- Where this hero belongs right now (hub spawn, run room entrance, prologue room); nil while
-- travelling. AntiCheatService moves a hero with no trusted anchor here.
function ZoneService.getHomeCFrame(player: Player): CFrame?
	local st = State.states[player]
	return if st then homeCFrame(st) else nil
end

function ZoneService.getRespawnPoint(player: Player): (number, number)
	local st = State.states[player]
	if st == nil then
		return Prologue.Rooms.start.entrance[1], Prologue.Rooms.start.entrance[2]
	end
	if st.run then
		local run = st.run :: Run
		return entrancePoint(run, run.byLive[st.room] or 1)
	end
	if st.mode == K.MODE_HUB or (st.mode == K.MODE_NONE and PlaceKind.hosts("hub")) then
		return HubConfig.spawn[1], HubConfig.spawn[2]
	end
	local room = (Prologue.Rooms :: any)[st.room] or Prologue.Rooms.start
	-- "Respawn 2 m back with full Health" (05 §2.3): the entrance of the room you are in.
	return room.entrance[1], room.entrance[2]
end

function ZoneService.teleportToHub(player: Player)
	local st = State.states[player]
	if st == nil or not st.loaded then
		return
	end
	if st.mode == K.MODE_PROLOGUE then
		completePrologue(st)
	elseif not st.busy then
		travelToHub({ player })
	end
end

-- Puts one hero into `run` (state, combat mode, lighting); the caller places the character.
function Fwd.enterRun(st: ZoneState, run: Run)
	local p = st.player
	st.run = run
	st.mode = K.MODE_RUN
	st.room = ""
	st.busy = true
	st.loaded = true
	call("CombatService", "setHubMode", p, false)
	if CombatConfig.RaiseToZoneBase then
		call("CombatService", "setCombatLevel", p, run.zone.baseLevel)
	end
	call("HeroRigService", "setJumpEnabled", p, CombatConfig.JumpInZones)
	setCeiling(p, Progression.MaxLevel)
	local climb = run.climb
	if climb then
		lighting(p, K.CLIMB_LIGHTING)
		-- Zoomies speeds up heroes too (and tells AntiCheat); 1 = no Twist.
		call("CombatService", "setSpeedMult", p, Twists.speedMult(climb.twist))
		funnel(p, Protocol.Funnel.FirstClimb)
		if climb.twistId then
			analytics(p, "twist:" .. (climb.twistId :: string))
		end
	else
		lighting(p, run.cfg.Biome.lighting)
		if run.biome == Coralcrest.Biome.id then
			funnel(p, Protocol.Funnel.CoralcrestReached)
		end
	end
	if run.lanternOn then
		LanternRun.set(run, p, true) -- a late joiner shares the party's Lantern
	end
	analytics(p, "zoneStart:" .. run.zoneId)
	-- The first zone ever: the guided part of the game is over.
	local profile = profileOf(p)
	local key = tostring(Protocol.Funnel.FirstZoneStarted)
	if profile and not profile.tutorial.funnel[key] then
		StateEvents.send(p, SE.TutorialBeat, { beat = Beat.Done })
	end
	funnel(p, Protocol.Funnel.FirstZoneStarted)
end

-- What a hand-off asks for: the biome-shaped Config to plan from, the zone, the builder and (for a
-- Prism Climb floor) the climb facts. nil = not a run this server knows.
type RunSource = {
	biome: string,
	cfg: any,
	zone: any,
	builder: string,
	climb: ClimbRun?,
	levelCap: number,
}

local function resolveSource(handoff: Types.PartyHandoff): RunSource?
	if handoff.zoneId == Climb.ZoneId then
		-- The biome and Twist were picked from the seed when the climb was booked (TravelService);
		-- a missing or unknown value is picked again the same way, so a floor always builds.
		local biome = handoff.biome
		if biome == nil or K.BIOMES[biome] == nil then
			biome = ClimbScaling.pickBiome(handoff.seed, Climb.Biomes)
		end
		local b = K.BIOMES[biome :: string]
		local keeper = (Climb.Keepers :: any)[biome]
		if b == nil or keeper == nil then
			return nil
		end
		local floor = math.clamp(math.floor(tonumber(handoff.floor) or Climb.MinFloor), Climb.MinFloor, Climb.MaxFloor)
		local twistId = handoff.twist
		local twist = if twistId then (Climb.Twists :: any)[twistId] else nil
		if twist == nil then
			twistId = nil
		end
		local source = ClimbScaling.planSource(b.cfg, Climb, keeper)
		return {
			biome = biome :: string,
			cfg = source,
			zone = source.Zones[Climb.ZoneId],
			builder = K.CLIMB_BUILDER,
			climb = {
				floor = floor,
				twistId = twistId,
				twist = twist,
				mult = ClimbScaling.mult(floor, Climb.PerFloor),
				timerStart = nil,
			},
			levelCap = Climb.BaseLevel,
		}
	end
	for id, b in K.BIOMES do
		local zone = (b.cfg.Zones :: any)[handoff.zoneId]
		if zone then
			return {
				biome = id,
				cfg = b.cfg,
				zone = zone,
				builder = b.builder,
				climb = nil,
				levelCap = b.cfg.Biome.levelCap,
			}
		end
	end
	return nil
end

-- Builds the run's rooms with its builder (yield-free). false = the builder is missing or failed.
local function buildRun(run: Run): boolean
	local Builder = svc(run.builder)
	if Builder == nil or Builder.build == nil then
		warn("[ZoneService] missing builder:", run.builder)
		return false
	end
	local slot = run.slot
	local function live(planId: string): string
		return liveId(slot, planId)
	end
	local ok, err
	local climb = run.climb
	if climb then
		ok, err = pcall(Builder.build, run.plan, slot, live, run.biome, {
			hasNext = climb.floor < Climb.MaxFloor,
			floor = climb.floor,
		})
	else
		ok, err = pcall(Builder.build, run.plan, slot, live)
	end
	if not ok then
		warn("[ZoneService] " .. run.builder .. ".build failed:", err)
		pcall(Builder.destroy, slot)
		return false
	end
	if Builder.getStartPoint then
		run.startX, run.startZ = Builder.getStartPoint(slot)
	end
	if Builder.getFountains then
		run.fountains = Builder.getFountains(slot)
	end
	if Builder.getTidePools then
		run.pools = Builder.getTidePools(slot)
	end
	return true
end

function ZoneService.startRun(players: { Player }, handoff: Types.PartyHandoff): (boolean, string?)
	if not PlaceKind.hosts("run") then
		return false, "unavailable"
	end
	local source = resolveSource(handoff)
	if source == nil then
		return false, "badArgs"
	end
	-- Only heroes still on this server and known to us.
	local party: { Player } = {}
	for _, p in players do
		if p.Parent == Players and State.states[p] and not table.find(party, p) then
			table.insert(party, p)
		end
	end
	if #party == 0 then
		return false, "unavailable"
	end
	if source.climb and isKilled("climb") then
		-- Kill switch (§0): refuse politely. On a Run server nothing else can happen: go home.
		for _, p in party do
			toast(p, "featureOff", UIConfig.Toasts.featureOff)
		end
		if PlaceKind.get() == "Run" then
			task.spawn(travelToHub, party)
		end
		return false, "featureOff"
	end
	-- Anyone still in a run or the prologue leaves it first (Run place "Next Zone" restarts here).
	for _, p in party do
		detach(State.states[p])
	end
	local slot = freeSlot()
	if slot == nil then
		return false, "busy"
	end
	local stale = State.runsBySlot[slot]
	if stale then
		endRun(stale)
	end

	local zone = source.zone
	local climb = source.climb
	local level: number
	if climb then
		level = Climb.BaseLevel -- every climb room is the launch cap (04 §8.3)
	else
		local highest = 1
		for _, p in party do
			highest = math.max(highest, heroLevel(p))
		end
		level = PartyScaling.zoneLevel(highest, zone.baseLevel, source.levelCap)
	end
	local originX, originZ = slotOrigin(slot)
	local plan = RoomPlan.plan(Rng.new(handoff.seed) :: any, source.cfg, Enemies, handoff.zoneId, {
		seed = handoff.seed,
		level = level,
		partySize = #party,
		originX = originX,
		originZ = originZ,
		enemiesPerExtra = Enemies.PartyEnemiesPerExtra,
	}) :: any

	local rooms: { RunRoom } = {}
	local byLive: { [string]: number } = {}
	for i, roomPlan in plan.rooms do
		local id = liveId(slot, roomPlan.id)
		rooms[i] = { plan = roomPlan, liveId = id, state = "idle", wave = 0, waveActive = false, queue = {} }
		byLive[id] = i
	end
	local spawnMods: Types.SpawnOpts? = nil
	if climb then
		local twist = climb.twist
		spawnMods = {
			roomId = "",
			hpMult = climb.mult * Twists.enemyHp(1, twist),
			damageMult = climb.mult,
			speedMult = Twists.speedMult(twist),
			scale = Twists.enemyScale(twist),
			popOnDeath = Twists.popsOnDeath(twist),
		}
	end
	local run: Run = {
		slot = slot,
		zoneId = handoff.zoneId,
		zone = zone,
		biome = source.biome,
		cfg = source.cfg,
		builder = source.builder,
		climb = climb,
		spawnMods = spawnMods,
		pools = {},
		lanternOn = false,
		ending = false,
		plan = plan,
		handoff = handoff,
		players = party,
		rooms = rooms,
		byLive = byLive,
		leaderUserId = handoff.leaderUserId,
		alive = true,
		trove = Trove.new(),
		startedAt = os.clock(),
		rng = Rng.new(handoff.seed + 7919),
		boss = nil,
		bossKey = zone.boss,
		cleared = false,
		portalsOpen = false,
		leaving = false,
		hpMult = PartyScaling.healthMult(#party, Enemies.PartyHpPerExtra),
		bossHpMult = PartyScaling.healthMult(#party, Enemies.BossPartyHpPerExtra),
		fountains = {},
		startX = originX,
		startZ = originZ,
	}

	if not buildRun(run) then
		return false, "unavailable"
	end
	State.runsBySlot[slot] = run
	for id in byLive do
		State.runByLive[id] = run
	end

	for _, p in party do
		Fwd.enterRun(State.states[p], run)
	end

	-- Placement streams the start clearing in first (RequestStreamAroundAsync), so it yields:
	-- the run starts once every hero landed (or the timeout passed).
	task.spawn(function()
		local pending = #party
		for k, p in party do
			task.spawn(function()
				local st = State.states[p]
				if st then
					placeAtStart(st, run, k)
				end
				pending -= 1
			end)
		end
		local started = os.clock()
		while pending > 0 and os.clock() - started < K.RUN_PLACE_TIMEOUT do
			task.wait(0.1)
		end
		if not run.alive then
			return
		end
		for _, p in run.players do
			local st = State.states[p]
			if st then
				st.busy = false
			end
		end
		beginRun(run)
		for _, p in run.players do
			local st = State.states[p]
			if st then
				Fwd.flushPendingMove(st)
			end
		end
	end)
	return true, nil
end

-- Extra (not in the contract; TravelService calls it for a party member who reaches the Run place
-- after the run started): joins the live run with that hand-off at the first room not yet cleared.
-- The run keeps the party scaling it started with.
function ZoneService.joinRun(player: Player, handoff: Types.PartyHandoff): boolean
	local st = State.states[player]
	if st == nil or player.Parent ~= Players then
		return false
	end
	local run: Run? = nil
	for _, r in State.runsBySlot do
		if r.alive and not r.cleared and not r.leaving and r.handoff.runId == handoff.runId then
			run = r
		end
	end
	if run == nil or #run.players >= Places.MaxPlayers.Run or not table.find(handoff.members, player.UserId) then
		return false
	end
	ZoneService.leaveRun(player)
	table.insert(run.players, player)
	Fwd.enterRun(st, run)
	local index = 1
	while index < #run.rooms and run.rooms[index].state == "cleared" do
		index += 1
	end
	local target = run.rooms[index]
	task.spawn(function()
		moveHero(player, runCFrame(entrancePoint(run, index)))
		if not st.alive or st.run ~= run then
			return
		end
		st.busy = false
		local outlines = {}
		for i, room in run.rooms do
			outlines[i] = roomOutline(room)
		end
		StateEvents.send(player, SE.ZoneStart, zoneStartPayload(run, outlines))
		changeRoom(st, target.liveId)
		StateEvents.send(player, SE.GoldenTrail, { roomId = target.liveId, points = target.plan.trail })
		Fwd.flushPendingMove(st)
	end)
	return true
end

-- Leave the current run (or the prologue) keeping every item and all XP (04 §3.5 "Quitting").
-- Does not move the hero: TravelService (or HubService.arrive) does that next.
function ZoneService.leaveRun(player: Player)
	local st = State.states[player]
	if st == nil then
		return
	end
	local old = st.room
	if old ~= "" then
		call("LootService", "leaveRoom", player, old)
	end
	if st.mode == K.MODE_RUN or st.mode == K.MODE_PROLOGUE then
		detach(st)
	end
end

function ZoneService.getRun(
	player: Player
): { slot: number, plan: Types.ZoneRunPlan, roomIndex: number, players: { Player } }?
	local st = State.states[player]
	local run = if st then st.run else nil
	if st == nil or run == nil then
		return nil
	end
	return {
		slot = run.slot,
		plan = run.plan,
		roomIndex = run.byLive[st.room] or 1,
		players = table.clone(run.players),
	}
end

function ZoneService.getRunPlayers(player: Player): { Player }
	local st = State.states[player]
	if st and st.run then
		return table.clone((st.run :: Run).players)
	end
	return { player }
end

function ZoneService.getPartySize(player: Player): number
	local st = State.states[player]
	if st and st.run then
		return math.max(1, #(st.run :: Run).players)
	end
	return 1
end

-- (Luau cannot mark a whole tuple optional: "unknown" is four nils; callers check the first.)
function ZoneService.getRoomFloor(roomId: string): (number?, number?, number?, number?)
	local run = State.runByLive[roomId]
	if run then
		local p = run.rooms[run.byLive[roomId]].plan
		return p.cx, p.cz, p.sizeX, p.sizeZ
	end
	if roomId == HubConfig.id then
		local b = HubConfig.bounds
		return b[1], b[2], b[3], b[4]
	end
	local room = (Prologue.Rooms :: any)[roomId]
	if room then
		local f = room.floor
		return f[1], f[2], f[3], f[4]
	end
	return nil, nil, nil, nil
end

-- GetMapData "run" shape (Protocol comment), plus each room's outline for the map/minimap.
function ZoneService.getRoomMap(player: Player): { [string]: any }?
	local st = State.states[player]
	local run = if st then st.run else nil
	if st == nil or run == nil then
		return nil
	end
	local current = run.byLive[st.room] or 1
	local rooms = {}
	for i, room in run.rooms do
		local entry = roomOutline(room)
		entry.cleared = room.state == "cleared"
		entry.current = i == current
		rooms[i] = entry
	end
	local climb = run.climb
	return {
		zoneId = run.zoneId,
		name = run.zone.name,
		level = run.plan.level,
		rooms = rooms,
		biome = run.biome, -- [v3]
		floor = if climb then climb.floor else nil,
		twistId = if climb then climb.twistId else nil,
	}
end

-- Rocks live in the shared run kit, so the Glimmerwood builder answers for any biome's slot.
function ZoneService.getCrystalRocks(roomId: string): { { number } }
	local run = State.runByLive[roomId]
	if run == nil or run.rooms[run.byLive[roomId]].plan.kind ~= "arena" then
		return {}
	end
	local rocks = call("GlimmerwoodBuilder", "getCrystalRocks", run.slot)
	return if type(rocks) == "table" then rocks else {}
end

-- [v3] The Queen's (or her Crack Keeper's) sandbars, world { x, z, r }; empty anywhere else.
function ZoneService.getSandbars(roomId: string): { { number } }
	local run = State.runByLive[roomId]
	if run == nil or run.rooms[run.byLive[roomId]].plan.kind ~= "arena" then
		return {}
	end
	local bars = call("CoralcrestBuilder", "getSandbars", run.slot)
	return if type(bars) == "table" then bars else {}
end

local function runOf(player: Player): Run?
	local st = State.states[player]
	return if st then st.run else nil
end

function ZoneService.isClimb(player: Player): boolean
	local run = runOf(player)
	return run ~= nil and run.climb ~= nil
end

function ZoneService.getClimbFloor(player: Player): number?
	local run = runOf(player)
	local climb = if run then run.climb else nil
	return if climb then climb.floor else nil
end

function ZoneService.getTwist(player: Player): string?
	local run = runOf(player)
	local climb = if run then run.climb else nil
	return if climb then climb.twistId else nil
end

-- "Glimmerwood" | "Coralcrest" in a run (a climb: the biome its rooms come from); nil elsewhere.
function ZoneService.getBiome(player: Player): string?
	local run = runOf(player)
	return if run then run.biome else nil
end

function ZoneService.onRoomChanged(fn: (Player, string) -> ()): () -> ()
	return subscribe(State.roomListeners, fn)
end

function ZoneService.onRoomCleared(fn: ({ Player }, string, string) -> ()): () -> ()
	return subscribe(State.roomClearedListeners, fn)
end

function ZoneService.onZoneCleared(fn: ({ Player }, string) -> ()): () -> ()
	return subscribe(State.zoneClearedListeners, fn)
end

function ZoneService.onRunStarted(fn: ({ Player }, string) -> ()): () -> ()
	return subscribe(State.runStartedListeners, fn)
end

return ZoneService
