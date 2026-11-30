--!strict
-- Where each hero is and what the world asks of them next (docs/tech/ARCHITECTURE.md §5.11, 05 §2).
--
--   * Rooms: a 4 Hz poll maps the hero's position to a room (RoomBounds boxes from Config/Zones;
--     the current room is sticky where bounds overlap at doorways).
--   * Room flow: entering a room (or reaching the Move target) starts its waves; the door behind
--     locks while it fights; the next wave starts when the last one is gone; a cleared room opens
--     its exit door.
--   * Prologue script: one tutorial beat at a time (TutorialBeat / TutorialBeatDone StateEvents for
--     the client TutorialController), scripted levels, the dodge lesson, the boss, the portal.
--   * Hub stub: the in-place "teleport", the Map stand and its arena replay.
--
-- The MVP is one place (§8): every teleport is an in-place move. A real TeleportService path is
-- here for later but stays off while Config/Places.HubPlaceId is 0, and never runs in Studio.
--
-- Doors, portal, lighting and slow motion are world state shared by everyone in the server, so the
-- prologue place must run with Max Players = 1 (Config/Places); Start warns when it does not.
-- Multiplayer needs them per player (client-side doors and lighting) first.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Zones = require(Shared.Config.Zones)
local Enemies = require(Shared.Config.Enemies)
local CombatConfig = require(Shared.Config.Combat)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Progression = require(Shared.Config.Progression)
local LightingConfig = require(Shared.Config.Lighting)
local AntiCheatConfig = require(Shared.Config.AntiCheat)
local Places = require(Shared.Config.Places)
local UIConfig = require(Shared.Config.UI)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Trove = require(Shared.Util.Trove)

local Flow = Zones.Prologue.Flow
local GRAB_FAILSAFE_SECONDS = Items.GroundLootLifetime + Flow.grabFailsafeExtraSeconds

local Beat = Protocol.TutorialBeat
local SE = Protocol.StateEvent
local Prologue = Zones.Prologue
local Rooms = Prologue.Rooms
local Hub = Zones.HubStub
local Replay = Zones.ArenaReplay

local MODE_PROLOGUE = "prologue"
local MODE_HUB = "hub"
local MODE_REPLAY = "replay"

-- The door a room locks behind the hero while it fights. The arena has none on purpose: its
-- entrance is the respawn point and "the arena door stays open" (Config/Zones).
local ENTRY_DOOR: { [string]: string } = { room1 = "doorStart", room2 = "door1" }

type Record = Types.EnemyRecord

type RoomRun = {
	state: string, -- "idle" | "fighting" | "cleared"
	wave: number, -- index into Prologue.Waves[roomId]; 0 = none yet
	waveActive: boolean, -- spawned and not yet cleared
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
	runs: { [string]: RoomRun },
	boss: Record?,
	arenaDeaths: number,
	firstKill: boolean,
	equipFlow: boolean,
	flowToken: number, -- bumps when a scripted flow restarts, so old timers stand down
	lockedDoor: string?,
	portalOpen: boolean,
	lastDeathX: number,
	lastDeathZ: number,
	pendingMove: boolean, -- a new character arrived mid-placement: place it again when done
}

local ZoneService = {}

local registry: Types.Registry
local states: { [Player]: ZoneState } = {}
local roomListeners: { (Player, string) -> () } = {}

---------------------------------------------------------------------------------------------
-- Peers (typed any by contract; every call tolerates a missing service so Studio keeps booting)

local function svc(name: string): any
	return registry.Services[name]
end

local function profileOf(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player, reason: string)
	local Data = svc("DataService")
	if Data then
		Data.markDirty(player, reason)
	end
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

local function ensureLevel(player: Player, level: number, reason: string)
	local Progress = svc("ProgressionService")
	if Progress then
		Progress.ensureLevel(player, level, reason)
	end
end

local function heroLevel(player: Player): number
	local Progress = svc("ProgressionService")
	return if Progress then Progress.getLevel(player) else 1
end

local function setCeiling(player: Player, level: number)
	local Progress = svc("ProgressionService")
	if Progress then
		Progress.setLevelCeiling(player, level)
	end
end

local function setDoor(doorId: string, open: boolean)
	local World = svc("WorldBuilder")
	if World then
		World.setDoorOpen(doorId, open)
	end
end

local function playerState(player: Player): Types.PlayerCombatState?
	local Combat = svc("CombatService")
	return if Combat then Combat.getPlayerState(player) else nil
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

local function geometryRoom(roomId: string): string
	return if roomId == Replay.id then Replay.room else roomId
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

local function fireRoomChanged(player: Player, roomId: string)
	for _, fn in table.clone(roomListeners) do
		local ok, err = pcall(fn, player, roomId)
		if not ok then
			warn("[ZoneService] onRoomChanged listener error:", err)
		end
	end
end

local function getRun(st: ZoneState, roomId: string): RoomRun
	local run = st.runs[roomId]
	if run == nil then
		run = { state = "idle", wave = 0, waveActive = false }
		st.runs[roomId] = run
	end
	return run
end

local function sendRoom(st: ZoneState, roomId: string)
	local run = st.runs[roomId]
	local state = if run == nil or run.state == "idle" then "locked" else run.state
	StateEvents.send(st.player, SE.Room, { roomId = roomId, state = state })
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
-- Moving heroes (in-place "teleports")

local function waitForRoot(player: Player): BasePart?
	local started = os.clock()
	while player.Parent == Players and os.clock() - started < Flow.characterWaitSeconds do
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
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.allowTeleport(player)
	end
	character:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
end

-- HeroRigService may swap the character while we stream (first spawn is not the rig yet), which
-- makes a single attempt silently do nothing. Retry until the current root stands at the target.
local function moveHero(player: Player, cf: CFrame)
	local target = cf.Position
	local tolerance = Flow.placeTolerance * Flow.placeTolerance
	for _ = 1, Flow.placeRetries do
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
	local room = (Rooms :: any)[geometryRoom(roomId)]
	local p = if roomId == Hub.id then Hub.spawn elseif room then room.entrance else Rooms.start.entrance
	return CFrame.new(p[1], 3.5, p[2])
end

---------------------------------------------------------------------------------------------
-- Room changes

local onEnterRoom: (ZoneState, string) -> ()
local flushPendingMove: (ZoneState) -> ()

local function changeRoom(st: ZoneState, newRoom: string)
	local old = st.room
	if old == newRoom then
		return
	end
	st.room = newRoom
	local player = st.player

	if old ~= "" then
		local Loot = svc("LootService")
		if Loot then
			Loot.leaveRoom(player, old)
		end
	end

	-- Save at each room so a rejoin resumes here without re-rolling scripted drops (05 §2.3).
	if st.mode == MODE_PROLOGUE and (Rooms :: any)[newRoom] then
		local profile = profileOf(player)
		if profile then
			profile.tutorial.lastRoom = newRoom
			markDirty(player, "room")
		end
		local ceiling = (Prologue.LevelCeilings :: any)[newRoom] or Prologue.maxLevel
		setCeiling(player, math.max(ceiling, heroLevel(player)))
	end

	fireRoomChanged(player, newRoom)
	sendRoom(st, newRoom)
	if st.mode == MODE_PROLOGUE then
		onEnterRoom(st, newRoom)
	end
end

-- Sticky detection: keep the current room while inside its bounds (bounds overlap at doorways).
local function detectRoom(st: ZoneState, x: number, z: number): string
	if inBox(Hub.bounds, x, z) then
		return Hub.id
	end
	local current = st.room
	local currentGeo = geometryRoom(current)
	local currentCfg = (Rooms :: any)[currentGeo]
	if currentCfg and inBox(currentCfg.bounds, x, z) then
		return current
	end
	for _, roomId in Prologue.RoomOrder do
		local cfg = (Rooms :: any)[roomId]
		if inBox(cfg.bounds, x, z) then
			if st.mode == MODE_REPLAY and roomId == Replay.room then
				return Replay.id
			end
			return roomId
		end
	end
	return current
end

---------------------------------------------------------------------------------------------
-- Waves

local startWave: (ZoneState, string, number) -> ()
local roomCleared: (ZoneState, string) -> ()
local startEquipFlow: (ZoneState) -> ()
local startBossFight: (ZoneState, any) -> ()

-- Calls fn with the record now, or as soon as a queued spawn (over budget) materializes.
local function spawnThen(st: ZoneState, key: string, x: number, z: number, opts: Types.SpawnOpts, fn: (Record) -> ())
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
	st.trove:Add(function()
		if off then
			off()
		end
	end)
end

local function facingPlayerYaw(): number
	-- Enemies face +Z: the hero always comes in from the previous room.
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

function startWave(st: ZoneState, roomId: string, index: number)
	local waves = (Prologue.Waves :: any)[roomId]
	local wave = if waves then waves[index] else nil
	if wave == nil then
		roomCleared(st, roomId)
		return
	end
	local run = getRun(st, roomId)
	run.wave = index
	run.waveActive = true
	StateEvents.send(st.player, SE.Wave, { roomId = roomId, wave = index, of = #waves })

	-- The boss wave has its own script (name card, phases, portal).
	local first = wave.spawns[1]
	if first and (Enemies :: any)[first.enemy] and (Enemies :: any)[first.enemy].boss then
		startBossFight(st, wave)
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
				spawnThen(st, group.enemy, x, z, opts, function(record: Record)
					runDodgeLesson(st, record)
				end)
			else
				local Entity = svc("EntityService")
				if Entity then
					Entity.spawn(group.enemy, x, z, opts)
				end
			end
		end
	end
end

local function scheduleNextWave(st: ZoneState, roomId: string, index: number)
	local token = st.flowToken
	task.spawn(function()
		task.wait(Flow.waveGapSeconds)
		-- "New skill unlocked!" gets a quiet moment before the next fight (05 §2 3:15).
		local started = os.clock()
		while st.alive and st.beat == Beat.SecondSkill and os.clock() - started < Flow.skillBeatGateSeconds do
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
			startWave(st, roomId, index)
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
		local Loot = svc("LootService")
		if Loot then
			Loot.dropScripted(player, wave.scriptedDropOnLast, st.lastDeathX, st.lastDeathZ)
		end
	end
	if wave.levelOnClear then
		ensureLevel(player, wave.levelOnClear, "wave:" .. wave.id)
	end
	if roomId == "room1" and index >= #waves then
		startEquipFlow(st)
		return
	end
	if index < #waves then
		scheduleNextWave(st, roomId, index + 1)
	else
		roomCleared(st, roomId)
	end
end

local function checkWaveClear(st: ZoneState, roomId: string)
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

local function startRoomFight(st: ZoneState, roomId: string)
	local run = getRun(st, roomId)
	if run.state ~= "idle" then
		return
	end
	run.state = "fighting"
	sendRoom(st, roomId)
	startWave(st, roomId, firstWaveIndex(st, roomId))
end

function roomCleared(st: ZoneState, roomId: string)
	local run = getRun(st, roomId)
	if run.state == "cleared" then
		return
	end
	run.state = "cleared"
	run.waveActive = false
	sendRoom(st, roomId)
	if st.lockedDoor and ENTRY_DOOR[roomId] == st.lockedDoor then
		setDoor(st.lockedDoor, true)
		st.lockedDoor = nil
	end
	for doorId, cfg in Prologue.Doors :: any do
		if cfg.opensWhen == roomId .. "Cleared" then
			setDoor(doorId, true)
		end
	end
	if roomId == "room2" then
		local f = Rooms.room2.fountain
		setBeat(st, Beat.Fountain, f[1], f[2])
	end
	markDirty(st.player, "roomCleared")
end

---------------------------------------------------------------------------------------------
-- Room 1: Grab -> Open Bag -> Equip (guided moment #1, 05 §2 0:45-1:20)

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
	roomCleared(st, "room1")
end

function startEquipFlow(st: ZoneState)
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
	task.delay(GRAB_FAILSAFE_SECONDS, function()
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
	task.delay(Flow.equipFlowFailsafeSeconds, function()
		if st.alive and st.flowToken == token and st.equipFlow then
			finishEquipFlow(st)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Boss and portal

local function openPortal(st: ZoneState)
	local World = svc("WorldBuilder")
	if World then
		World.setPortalOpen(true)
	end
	st.portalOpen = true
	local p = Rooms.arena.portal
	StateEvents.send(st.player, SE.Portal, { open = true, x = p[1], z = p[2] })
end

local function closePortal(st: ZoneState)
	local World = svc("WorldBuilder")
	if World then
		World.setPortalOpen(false)
	end
	if st.portalOpen then
		st.portalOpen = false
		local p = Rooms.arena.portal
		StateEvents.send(st.player, SE.Portal, { open = false, x = p[1], z = p[2] })
	end
end

local function promptPortal(st: ZoneState)
	if st.alive and st.mode == MODE_PROLOGUE and st.portalOpen and not st.busy then
		local p = Rooms.arena.portal
		setBeat(st, Beat.Portal, p[1], p[2])
	end
end

-- Prologue only: the boss was already beaten in an earlier session (left before the portal).
local function resumeAfterBoss(st: ZoneState)
	local run = getRun(st, "arena")
	run.state = "cleared"
	run.waveActive = false
	sendRoom(st, "arena")
	ensureLevel(st.player, Prologue.maxLevel, "resumeAfterBoss")
	openPortal(st)
	promptPortal(st)
end

function startBossFight(st: ZoneState, wave: any)
	local roomId = if st.mode == MODE_REPLAY then Replay.id else "arena"
	local spawn = wave.spawns[1]
	local level = if st.mode == MODE_REPLAY then Replay.level else ZoneService.getZoneLevel(st.player)
	st.arenaDeaths = 0
	spawnThen(st, spawn.enemy, spawn.at[1], spawn.at[2], {
		roomId = roomId,
		level = level,
		yaw = facingPlayerYaw(),
		scriptedDrop = if st.mode == MODE_PROLOGUE then wave.scriptedDropOnLast else nil,
	}, function(record: Record)
		if not st.alive then
			return
		end
		st.boss = record
		local AI = svc("AIService")
		if AI then
			AI.startBoss(record)
		end
		if st.mode == MODE_PROLOGUE then
			funnel(st.player, Protocol.Funnel.BossStart)
			if wave.beat then
				setBeat(st, (Beat :: any)[wave.beat])
			end
		end
	end)
end

local function onBossDefeated(st: ZoneState, record: Record)
	st.boss = nil
	if st.mode == MODE_REPLAY then
		openPortal(st)
		return
	end
	local player = st.player
	local run = getRun(st, "arena")
	run.waveActive = false
	completeAnyBeat(st)

	local profile = profileOf(player)
	if profile then
		profile.world.bossesBeaten.crackshell = true
		markDirty(player, "bossBeaten")
	end
	funnel(player, Protocol.Funnel.BossKill)
	st.lastDeathX, st.lastDeathZ = record.x, record.z

	local waves = (Prologue.Waves :: any).arena
	local wave = waves and waves[#waves]
	openPortal(st)
	roomCleared(st, "arena")
	-- L6 unlocks the Super; onLevelUp turns that into the "Your Super is ready!" beat and queues
	-- the portal prompt after it. Without a level-up (already L6) prompt the portal right away.
	ensureLevel(player, if wave and wave.levelOnClear then wave.levelOnClear else Prologue.maxLevel, "bossKill")
	if st.beat ~= Beat.Super then
		promptPortal(st)
	end
end

-- Hub arrival after the move (yields until the hero stands in the hub).
local function placeInHub(st: ZoneState)
	local player = st.player
	st.mode = MODE_HUB
	st.boss = nil
	moveHero(player, spawnCFrame(Hub.id))
	if not st.alive then
		return
	end
	changeRoom(st, Hub.id)
	local Combat = svc("CombatService")
	if Combat then
		Combat.setHubMode(player, true)
	end
	local Rig = svc("HeroRigService")
	if Rig then
		Rig.setJumpEnabled(player, true)
	end
	local World = svc("WorldBuilder")
	if World then
		World.applyLightingPreset(Hub.biome)
	end
	setCeiling(player, Progression.MaxLevel)
	-- Logged on every arrival: AnalyticsService de-duplicates per profile, and a player who left
	-- during the teleport screen still gets the step on the rejoin.
	funnel(player, Protocol.Funnel.HubReached)
	-- Point at the Map until the player has used it once (funnel step is saved per profile).
	local profile = profileOf(player)
	local usedMap = profile ~= nil and profile.tutorial.funnel[tostring(Protocol.Funnel.FirstZoneStarted)] == true
	if not usedMap then
		setBeat(st, Beat.HubMap, Hub.mapStand[1], Hub.mapStand[2])
	end
end

-- Real cross-place teleport (only when the hub is its own place and we are not in Studio).
local function tryRealTeleport(player: Player): boolean
	if Places.HubPlaceId == 0 or RunService:IsStudio() then
		return false
	end
	local fails = Prologue.Failsafes
	for attempt = 1, 1 + fails.teleportRetries do
		local ok, err = pcall(function()
			TeleportService:TeleportAsync(Places.HubPlaceId, { player })
		end)
		if ok then
			return true
		end
		warn(string.format("[ZoneService] teleport attempt %d failed: %s", attempt, tostring(err)))
		task.wait(fails.teleportRetryBackoff)
	end
	StateEvents.send(player, SE.Toast, { key = "teleportFail", text = UIConfig.Toasts.teleportFail })
	return false
end

-- Callers set st.busy first (so the poll and repeat triggers stand down), this clears it.
local function doTeleportToHub(st: ZoneState)
	if not st.alive then
		return
	end
	st.busy = true
	local player = st.player
	completeAnyBeat(st)
	StateEvents.send(player, SE.Teleport, { target = "hub", text = Zones.TeleportText })
	task.wait(Flow.teleportScreenSeconds)
	if not st.alive then
		return
	end
	if tryRealTeleport(player) then
		return -- the player is leaving this server
	end
	-- In-place fallback (always in the one-place MVP and in Studio).
	local Entity = svc("EntityService")
	if Entity then
		Entity.despawnRoom(Replay.id)
		Entity.setTimeScale(1)
	end
	closePortal(st)
	placeInHub(st)
	st.busy = false
	flushPendingMove(st)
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
		markDirty(player, "prologueDone")
	end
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
		doTeleportToHub(st)
	end)
end

---------------------------------------------------------------------------------------------
-- Entering rooms (prologue)

function onEnterRoom(st: ZoneState, roomId: string)
	if roomId == "arena" and st.beat == Beat.Fountain then
		completeBeat(st, Beat.Fountain)
	end
	local run = getRun(st, roomId)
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
		startRoomFight(st, roomId)
	end
end

---------------------------------------------------------------------------------------------
-- The 4 Hz poll

local function tickPrologue(st: ZoneState, x: number, z: number)
	local player = st.player
	local room = st.room

	-- Move: reaching the golden trail's end (or walking past it) starts the first crabs.
	if room == "room1" then
		local run = getRun(st, "room1")
		local target = Rooms.room1.moveTarget
		if run.state == "idle" and (near(x, z, target, Flow.moveTargetRadius) or z <= target[2]) then
			completeBeat(st, Beat.Move)
			startRoomFight(st, "room1")
		end
	end

	-- Lock the door behind a fighting room, once the hero is well clear of the doorway.
	local entry = ENTRY_DOOR[room]
	if entry and st.lockedDoor == nil then
		local run = st.runs[room]
		local door = (Prologue.Doors :: any)[entry]
		if run and run.state == "fighting" and z < door.pos[2] - Flow.doorLockMargin then
			local World = svc("WorldBuilder")
			if World == nil or World.isDoorOpen == nil or World.isDoorOpen(entry) then
				setDoor(entry, false)
				st.lockedDoor = entry
			end
		end
	end

	-- Boss door: opens when the hero walks up, once room 2 is clear (05 §2 4:15).
	local room2 = st.runs.room2
	if room2 and room2.state == "cleared" and near(x, z, Prologue.Doors.doorBoss.pos, Flow.doorNearRadius) then
		setDoor("doorBoss", true)
	end

	-- Healing Fountain: walk in to heal fully.
	if room == "room2" and near(x, z, Rooms.room2.fountain, CombatConfig.Fountain.radius) then
		local ps = playerState(player)
		if ps and ps.alive and ps.hp < ps.maxHp then
			local Combat = svc("CombatService")
			if Combat then
				Combat.healFull(player)
			end
		end
		completeBeat(st, Beat.Fountain)
	end

	if room == "arena" and st.portalOpen and near(x, z, Rooms.arena.portal, Flow.portalRadius) then
		completePrologue(st)
	end
end

local function returnFromReplay(st: ZoneState)
	if st.busy then
		return
	end
	st.busy = true
	task.spawn(doTeleportToHub, st)
end

-- Server-side door gating: a hero may only enter rooms the script has opened to them. Doors are
-- physical slabs, so without this a noclip/fly exploit could skip the tutorial or the boss.
-- "hold" = keep the current room without a flag (standing in the overlap right at a closed door);
-- "reject" = the hero is past a closed door, which honest movement cannot do.
local function checkRoomChange(st: ZoneState, newRoom: string, z: number): string
	if st.room == "" then
		return "allow" -- first placement
	end
	if st.mode == MODE_HUB then
		return if newRoom == Hub.id then "allow" else "reject"
	end
	if st.mode == MODE_REPLAY then
		return if newRoom == Replay.id then "allow" else "reject"
	end
	if newRoom == Hub.id then
		return "reject" -- the prologue reaches the hub only through the portal (a busy move)
	end
	local from, to = roomIndex(st.room), roomIndex(newRoom)
	local World = svc("WorldBuilder")
	for i = math.max(from, 1), to - 1 do
		local roomId = Prologue.RoomOrder[i]
		local exitDoor = (Rooms :: any)[roomId].exitDoor
		local closed = World ~= nil and exitDoor ~= nil and not World.isDoorOpen(exitDoor)
		local unfinished = roomId ~= "start" and getRun(st, roomId).state ~= "cleared"
		if closed or unfinished then
			local door = if exitDoor then (Prologue.Doors :: any)[exitDoor] else nil
			-- Rooms run toward -Z, so "past the door" means a smaller z than its plane.
			if door and z < door.pos[2] - Flow.doorPastMargin then
				return "reject"
			end
			return "hold"
		end
	end
	return "allow"
end

local function rejectRoomChange(st: ZoneState, newRoom: string)
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.flag(st.player, "doorSkip:" .. newRoom, AntiCheatConfig.Score.doorSkip)
	end
	st.busy = true
	task.spawn(function()
		moveHero(st.player, spawnCFrame(st.room))
		st.busy = false
	end)
end

local function pollZones()
	for player, st in states do
		if not st.loaded or st.busy then
			continue
		end
		local root = rootOf(player)
		if root == nil then
			continue
		end
		local pos = root.Position
		local x, z = pos.X, pos.Z
		local newRoom = detectRoom(st, x, z)
		if newRoom ~= st.room then
			local verdict = checkRoomChange(st, newRoom, z)
			if verdict == "reject" then
				rejectRoomChange(st, newRoom)
				continue
			elseif verdict == "allow" then
				changeRoom(st, newRoom)
			end
		end
		if st.mode == MODE_PROLOGUE then
			tickPrologue(st, x, z)
		elseif st.mode == MODE_REPLAY then
			if st.portalOpen and st.room == Replay.id and near(x, z, Rooms.arena.portal, Flow.portalRadius) then
				returnFromReplay(st)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Event handlers

local function onEnemyDied(record: Record, killer: Player?)
	for player, st in states do
		if not st.loaded then
			continue
		end
		local mine = (st.mode == MODE_PROLOGUE and st.runs[record.roomId] ~= nil)
			or (st.mode == MODE_REPLAY and record.roomId == Replay.id)
		if not mine then
			continue
		end
		st.lastDeathX, st.lastDeathZ = record.x, record.z
		if st.mode == MODE_PROLOGUE and not st.firstKill and (killer == nil or killer == player) then
			st.firstKill = true
			funnel(player, Protocol.Funnel.FirstKill)
			completeBeat(st, Beat.Attack)
		end
		if record.boss and st.boss == record then
			onBossDefeated(st, record)
		elseif st.mode == MODE_PROLOGUE then
			-- Deferred: the record leaves EntityService's alive list after its death callbacks.
			task.defer(function()
				if st.alive then
					checkWaveClear(st, record.roomId)
				end
			end)
		end
	end
end

local function onBossPhase(record: Record, phase: number)
	if phase ~= 2 then
		return
	end
	for _, st in states do
		if st.boss == record and st.mode == MODE_PROLOGUE then
			setBeat(st, Beat.BossPhase2)
		end
	end
end

local function onLevelUp(player: Player, _level: number, unlocks: { string })
	local st = states[player]
	if st == nil or st.mode ~= MODE_PROLOGUE then
		return
	end
	if table.find(unlocks, "super") then
		setBeat(st, Beat.Super)
		afterBeat(st, Beat.Super, Flow.superBeatGateSeconds, function()
			promptPortal(st)
		end)
	elseif table.find(unlocks, "skill2") then
		setBeat(st, Beat.SecondSkill)
	end
end

local function onSkillUsed(player: Player, slotKey: string)
	local st = states[player]
	if st == nil then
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

local function onPlayerDied(player: Player)
	local st = states[player]
	if st == nil or st.mode ~= MODE_PROLOGUE or st.room ~= "arena" then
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

local function onPickedUp(player: Player, item: Types.Item)
	local st = states[player]
	if st and st.equipFlow and st.beat == Beat.Grab and isWeapon(item) then
		setBeat(st, Beat.OpenBag)
	end
end

local function onEquipped(player: Player, _slot: string, _item: Types.Item)
	local st = states[player]
	if st and st.equipFlow then
		finishEquipFlow(st)
	end
end

local function onPickHero(player: Player, arg: any)
	local st = states[player]
	if st == nil or not st.loaded or st.mode ~= MODE_PROLOGUE or type(arg) ~= "string" then
		return
	end
	local profile = profileOf(player)
	if profile == nil or profile.tutorial.heroPicked then
		return
	end
	local heroId = string.lower(arg)
	local def = (Heroes :: any)[heroId]
	local statuePos = (Rooms.start.statues :: any)[heroId]
	if type(def) ~= "table" or def.playable ~= true or statuePos == nil then
		return -- "Coming soon!" heroes are shown client-side only
	end
	local root = rootOf(player)
	if root == nil or not near(root.Position.X, root.Position.Z, statuePos, Flow.pickRange) then
		return
	end
	profile.activeHero = heroId
	profile.tutorial.heroPicked = true
	markDirty(player, "heroPicked")
	setDoor("doorStart", true)
	funnel(player, Protocol.Funnel.HeroPicked)
	completeBeat(st, Beat.PickHero)
	local target = Rooms.room1.moveTarget
	setBeat(st, Beat.Move, target[1], target[2])
end

local function onTutorialAck(player: Player, arg: any)
	local st = states[player]
	if st == nil or arg ~= Protocol.TutorialAck.BagOpened then
		return
	end
	if st.equipFlow and st.beat == Beat.OpenBag then
		setBeat(st, Beat.Equip)
	end
end

local function onStartZone(player: Player, arg: any): Types.RequestResult
	if arg ~= Replay.id then
		return { ok = false, err = "unknownZone" }
	end
	local ok, err = ZoneService.startArenaReplay(player)
	return { ok = ok, err = err }
end

local function onReturnToHub(player: Player, _arg: any): Types.RequestResult
	local st = states[player]
	if st == nil or st.mode ~= MODE_REPLAY then
		return { ok = false, err = "notInZone" }
	end
	if st.busy then
		return { ok = false, err = "busy" }
	end
	returnFromReplay(st)
	return { ok = true }
end

---------------------------------------------------------------------------------------------
-- Player lifecycle

-- Doors and run states for a hero resuming at `room` (05 §2.3: rejoin at the last room).
local function restoreProgress(st: ZoneState, profile: Types.Profile, room: string)
	local t = profile.tutorial
	local idx = roomIndex(room)
	if t.heroPicked then
		setDoor("doorStart", true)
	end
	for i, roomId in Prologue.RoomOrder do
		if i < idx and roomId ~= "start" then
			getRun(st, roomId).state = "cleared"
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
		getRun(st, "room1").state = "cleared"
		setDoor("door1", true)
	end
end

local onPlayerAdded: (Player) -> ()

-- After a placement: if the character was replaced meanwhile, put the new one where it belongs.
function flushPendingMove(st: ZoneState)
	if not st.pendingMove or not st.alive then
		return
	end
	st.pendingMove = false
	local room = if st.room ~= "" then st.room else "start"
	st.busy = true
	moveHero(st.player, spawnCFrame(room))
	st.busy = false
end

local function onProfileLoaded(player: Player, profile: Types.Profile)
	if states[player] == nil and player.Parent == Players then
		-- The save can load before our PlayerAdded handler ran (memory mode in Studio).
		onPlayerAdded(player)
	end
	local st = states[player]
	if st == nil or st.loaded then
		return
	end
	local t = profile.tutorial
	st.runs = {}
	st.beat = 0
	st.room = ""

	if t.prologueDone then
		-- Returning player: straight to the hub stub.
		st.loaded = true
		st.busy = true
		placeInHub(st)
		st.busy = false
		flushPendingMove(st)
		return
	end

	st.mode = MODE_PROLOGUE
	local room = "start"
	if t.heroPicked and roomIndex(t.lastRoom) > 0 then
		room = t.lastRoom
	end
	restoreProgress(st, profile, room)

	local Combat = svc("CombatService")
	if Combat then
		Combat.setHubMode(player, false)
	end
	local Rig = svc("HeroRigService")
	if Rig then
		Rig.setJumpEnabled(player, CombatConfig.JumpInZones)
	end
	local World = svc("WorldBuilder")
	if World then
		World.applyLightingPreset(Prologue.biome)
	end

	st.busy = true
	moveHero(player, spawnCFrame(room))
	if not st.alive then
		return
	end
	st.loaded = true
	changeRoom(st, room)
	st.busy = false
	flushPendingMove(st)

	if not t.heroPicked then
		local statue = Rooms.start.statues.brann
		setBeat(st, Beat.PickHero, statue[1], statue[2])
	elseif room == "start" or (room == "room1" and getRun(st, "room1").state == "idle") then
		local target = Rooms.room1.moveTarget
		setBeat(st, Beat.Move, target[1], target[2])
	end
end

-- Respawned characters (void deaths, reloads) land at the current area's entrance.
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
		moveHero(st.player, spawnCFrame(st.room ~= "" and st.room or "start"))
		local Rig = svc("HeroRigService")
		if Rig then
			Rig.setJumpEnabled(st.player, st.mode == MODE_HUB)
		end
		if st.mode == MODE_HUB then
			local Combat = svc("CombatService")
			if Combat then
				Combat.setHubMode(st.player, true)
			end
		end
	end)
end

function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local st: ZoneState = {
		player = player,
		trove = Trove.new(),
		alive = true,
		loaded = false,
		busy = false,
		mode = MODE_PROLOGUE,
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
	}
	states[player] = st
	st.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(st, character)
	end)
end

-- The prologue world is shared state (doors, portal, enemies). The MVP server holds one player
-- (§8); when the last one leaves, put the cove back the way a newcomer expects it.
local function resetWorld()
	local Entity = svc("EntityService")
	if Entity then
		for _, roomId in Prologue.RoomOrder do
			Entity.despawnRoom(roomId)
		end
		Entity.despawnRoom(Replay.id)
		Entity.setTimeScale(1)
	end
	for doorId in Prologue.Doors :: any do
		setDoor(doorId, false)
	end
	local World = svc("WorldBuilder")
	if World then
		World.setPortalOpen(false)
		World.applyLightingPreset(Prologue.biome)
	end
end

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st == nil then
		return
	end
	st.alive = false
	st.flowToken += 1
	st.trove:Clean()
	states[player] = nil
	if #Players:GetPlayers() <= 1 then
		resetWorld()
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ZoneService.Init(reg: Types.Registry)
	registry = reg
end

function ZoneService.Start()
	if Players.MaxPlayers > Places.PrologueMaxPlayers then
		warn(
			string.format(
				"[ZoneService] Players.MaxPlayers is %d; the prologue shares doors, portal, lighting and slow"
					.. " motion between players. Set Max Players to %d for this place.",
				Players.MaxPlayers,
				Places.PrologueMaxPlayers
			)
		)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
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
		Entity.onDied(onEnemyDied)
	end
	local AI = svc("AIService")
	if AI then
		AI.onBossPhase(onBossPhase)
	end
	local Combat = svc("CombatService")
	if Combat then
		Combat.onPlayerDied(onPlayerDied)
		Combat.onSkillUsed(onSkillUsed)
	end
	local Progress = svc("ProgressionService")
	if Progress then
		Progress.onLevelUp(onLevelUp)
	end
	local Inventory = svc("InventoryService")
	if Inventory then
		Inventory.onEquipped(onEquipped)
	end
	local Loot = svc("LootService")
	if Loot then
		Loot.onPickedUp(onPickedUp)
	end

	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onIntent(Protocol.IntentAction.PickHero, onPickHero)
		AntiCheat.onIntent(Protocol.IntentAction.TutorialAck, onTutorialAck)
		AntiCheat.onRequest(Protocol.RequestKind.StartZone, onStartZone)
		AntiCheat.onRequest(Protocol.RequestKind.ReturnToHub, onReturnToHub)
	else
		warn("[ZoneService] AntiCheatService missing: hero pick and Map requests are disabled")
	end

	-- The Map stand's prompt fires on the server; the engine already checked the distance, we
	-- check it again because prompt triggers are client-initiated.
	local World = svc("WorldBuilder")
	local stand = if World then World.getInteractable(Protocol.InteractId.MapStand) else nil
	local prompt = if stand then stand:FindFirstChildOfClass("ProximityPrompt") else nil
	if prompt then
		prompt.Triggered:Connect(function(player: Player)
			ZoneService.startArenaReplay(player)
		end)
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < Flow.tickSeconds then
			return
		end
		acc = 0
		pollZones()
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function ZoneService.getPlayerRoom(player: Player): string
	local st = states[player]
	if st == nil or st.room == "" then
		return "start"
	end
	return st.room -- also "arenaReplay" while replaying (EntityService/AntiCheat map it to the arena)
end

function ZoneService.isPrologue(player: Player): boolean
	local st = states[player]
	return st ~= nil and st.mode == MODE_PROLOGUE
end

function ZoneService.isHub(player: Player): boolean
	local st = states[player]
	return st ~= nil and st.mode == MODE_HUB
end

function ZoneService.getZoneLevel(player: Player): number
	local st = states[player]
	if st and st.mode == MODE_REPLAY then
		return Replay.level
	end
	local level = heroLevel(player)
	if st and st.mode == MODE_HUB then
		return math.clamp(level, 1, Progression.MaxLevel)
	end
	return math.clamp(level, Prologue.minLevel, Prologue.maxLevel)
end

function ZoneService.getRespawnPoint(player: Player): (number, number)
	local st = states[player]
	if st == nil then
		return Rooms.start.entrance[1], Rooms.start.entrance[2]
	end
	if st.mode == MODE_HUB then
		return Hub.spawn[1], Hub.spawn[2]
	end
	if st.mode == MODE_REPLAY then
		return Rooms.arena.entrance[1], Rooms.arena.entrance[2]
	end
	local room = (Rooms :: any)[st.room] or Rooms.start
	-- "Respawn 2 m back with full Health" (05 §2.3): the entrance of the room you are in.
	return room.entrance[1], room.entrance[2]
end

function ZoneService.teleportToHub(player: Player)
	local st = states[player]
	if st == nil or not st.loaded then
		return
	end
	if st.mode == MODE_PROLOGUE then
		completePrologue(st)
	elseif not st.busy then
		st.busy = true
		task.spawn(doTeleportToHub, st)
	end
end

function ZoneService.startArenaReplay(player: Player): (boolean, string?)
	local st = states[player]
	if st == nil or not st.loaded then
		return false, "notReady"
	end
	if st.mode ~= MODE_HUB then
		return false, "notInHub"
	end
	if st.busy then
		return false, "busy"
	end
	local root = rootOf(player)
	if root == nil then
		return false, "noCharacter"
	end
	-- Both the prompt and the Request must come from someone standing at the Map stand.
	local reach = AntiCheatConfig.StationRange + 2
	if not near(root.Position.X, root.Position.Z, Hub.mapStand, reach) then
		return false, "tooFar"
	end

	st.busy = true
	task.spawn(function()
		StateEvents.send(player, SE.Teleport, { target = Replay.id, text = Replay.name })
		task.wait(Flow.teleportScreenSeconds)
		if not st.alive then
			return
		end
		local Entity = svc("EntityService")
		if Entity then
			Entity.despawnRoom(Replay.id)
		end
		closePortal(st)
		-- The replay is the nest alone: the way back to room 2 stays shut.
		setDoor("doorBoss", false)
		st.mode = MODE_REPLAY
		st.runs = {}
		moveHero(player, spawnCFrame(Replay.id))
		if not st.alive then
			return
		end
		changeRoom(st, Replay.id)

		local Combat = svc("CombatService")
		if Combat then
			Combat.setHubMode(player, false)
		end
		local Rig = svc("HeroRigService")
		if Rig then
			Rig.setJumpEnabled(player, CombatConfig.JumpInZones)
		end
		local World = svc("WorldBuilder")
		if World then
			World.applyLightingPreset(Prologue.biome)
		end
		if st.beat == Beat.HubMap then
			completeBeat(st, Beat.HubMap)
			-- One last beat with no prompt tells the client the guided part is over.
			StateEvents.send(player, SE.TutorialBeat, { beat = Beat.Done })
		end
		funnel(player, Protocol.Funnel.FirstZoneStarted)

		local waves = (Prologue.Waves :: any)[Replay.room]
		local bossWave = waves and waves[#waves]
		if bossWave then
			startBossFight(st, bossWave)
		end
		st.busy = false
		flushPendingMove(st)
	end)
	return true, nil
end

function ZoneService.onRoomChanged(fn: (Player, string) -> ()): () -> ()
	table.insert(roomListeners, fn)
	return function()
		local i = table.find(roomListeners, fn)
		if i then
			table.remove(roomListeners, i)
		end
	end
end

return ZoneService
