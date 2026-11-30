--!strict
-- Enemy and summon records, 20 Hz movement, budgets, 10 Hz snapshots, the prologue time scale and
-- projectile batching (06 §17). Records are plain tables on the server (no Instances, no Humanoids,
-- no physics); every client draws them from pools using the Snapshots stream. AIService decides
-- *where* a record wants to go (record.moveX/moveZ) and what state it is in; this module moves it
-- there, keeps it apart from its pack, clamps it to its room floor and keeps a short position
-- history for lag rewind.
--
-- Summons (Gizmo, turrets, Anvil Wall, Vela's Decoy) are EnemyRecords with ownerUserId set ("team =
-- players"). They live in their own list so every enemy-only API (getAll, countAlive, queryCircle,
-- onDied) keeps its v1 meaning; snapshots carry both, summons with the Summon flag (owner via
-- SummonSpawned).
--
-- Beta: SpawnOpts carries the Prism Climb floor and Twist multipliers (hpMult, damageMult, speedMult,
-- scale, popOnDeath); the mini-boss-only modifiers Shielded (a shell shield renewed on a timer) and
-- Splits (smaller enemies pop out on death) live here because they are about the record itself.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Enemies = require(Shared.Config.Enemies)
local Summons = require(Shared.Config.Summons)
local Budgets = require(Shared.Config.Budgets)
local Combat = require(Shared.Config.Combat)
local Zones = require(Shared.Config.Zones)
local Hub = require(Shared.Config.Hub)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local Damage = require(Shared.Logic.Damage)
local Shapes2D = require(Shared.Logic.Shapes2D)
local SummonBudget = require(Shared.Logic.SummonBudget)
local PartyScaling = require(Shared.Logic.PartyScaling)
local PlaceKind = require(Shared.Util.PlaceKind)

local SPAWN_SECONDS = Enemies.Sim.spawnSeconds
local HIT_FLASH_SECONDS = Enemies.Sim.hitFlashSeconds
local ARRIVE_EPSILON = Enemies.Sim.arriveEpsilon
local SEPARATION_STRENGTH = Enemies.Sim.separationStrength
local MAX_ID = 65535 -- u16 entity ids (wire format, not tuning)
local PULL_KEEP_GAP = 0.5 -- a pull never drags an enemy closer than this to the pull centre
local MEGA_VARIANT = 1 -- summon snapshot variant while scaled up (Mega Gizmo)
local SPLIT_RING = 2.5 -- studs beyond the parent's radius where Splits children appear

local MOVE_STEP = 1 / Budgets.EntityMoveHz
local SNAPSHOT_STEP = 1 / Budgets.SnapshotHz
-- Enough 20 Hz samples to cover historySeconds plus one spare for interpolation.
local HISTORY_LEN = math.ceil(Combat.Lag.historySeconds * Budgets.EntityMoveHz) + 2

local State = Protocol.EntityState
local Flag = Protocol.EntityFlag
local SE = Protocol.StateEvent

-- States in which the record follows its steering target. Everything else stands still
-- (wind-ups, attacks, recovery, roar, stun) so telegraphs stay where they were drawn.
local MOBILE_STATES: { [number]: boolean } = {
	[State.Idle] = true,
	[State.Notice] = true,
	[State.Approach] = true,
}

type Record = Types.EnemyRecord

-- Ring buffer of recent positions (real os.clock() time, because rewind is in real seconds).
type History = { t: { number }, x: { number }, z: { number }, head: number, n: number }

type Pending = { key: string, x: number, z: number, opts: Types.SpawnOpts }

type DiedFn = (Record, Player?) -> ()
type DespawnedFn = (Record, boolean) -> ()
type SummonGoneFn = (Record, boolean) -> ()

-- Cached room floor for one move step (ZoneService.getRoomFloor is called once per room per step).
type FloorCache = { stamp: number, ok: boolean, cx: number, cz: number, sx: number, sz: number }

local EntityService = {}

local registry: Types.Registry

local living: { Record } = {} -- enemies only: the live array getAll() returns
local summonList: { Record } = {} -- summons only
local byId: { [number]: Record } = {}
local dying: { Record } = {} -- killed this snapshot window: sent once with state Dead
local releasing: { number } = {} -- ids freed after the next snapshot (despawned or dead)
local usedIds: { [number]: boolean } = {}
local nextId = 1
local pending: { Pending } = {}
local histories: { [number]: History } = {}
local historyPool: { History } = {}
local invulnerable: { [Record]: boolean } = {}
local hpFloors: { [Record]: number } = {}
local shields: { [Record]: number } = {}
local baseRadii: { [Record]: number } = {}
-- Shielded modifier: sim time (record's room clock) when its shell shield renews.
local shieldRenewAt: { [Record]: number } = {}
-- Prism Climb multipliers a record was spawned with, so its adds/children/splits inherit them.
type Scaling = { hpMult: number?, speedMult: number?, scale: number? }
local scalings: { [Record]: Scaling } = {}

-- Time scale is per room (the prologue dodge lesson slows only its own room; the Dev place runs
-- Glimmerwood next door). `simClock` runs at real speed; a slowed room's clock lags behind it by
-- roomLag[roomId], which only grows while that room is slowed, so each room's clock stays smooth.
local simClock = 0
local roomScale: { [string]: number } = {} -- rooms not at 1
local roomLag: { [string]: number } = {}
local snapshotSeq = 0
local moveStamp = 0
local frame = 0
local snapEntities: { SnapshotCodec.Entity } = {}
local floorCache: { [string]: FloorCache } = {}
local nextProjectileId = 0

-- Player -> current room id, refreshed at most once per frame (audience/snapshot grouping).
local roomCache: { [Player]: string } = {}
local roomCacheFrame = -1

-- Projectile batches flushed once per frame (§3.6): nil-targeted ones go to everyone.
local projAll: { any } = {}
local projPer: { [Player]: { any } } = {}

local diedListeners: { DiedFn } = {}
local spawnedListeners: { (Record, any) -> () } = {}
local despawnedListeners: { DespawnedFn } = {}
local summonGoneListeners: { SummonGoneFn } = {}

-- Everything a snapshot carries (the three tables are never reassigned).
local SNAPSHOT_LISTS = { living, summonList, dying }

-- Reused by spawnSummon so the budget check allocates nothing per entry after warm-up.
local budgetInfos: { SummonBudget.SummonInfo } = {}

---------------------------------------------------------------------------------------------
-- Helpers

local function addListener<T>(list: { T }, fn: T): () -> ()
	table.insert(list, fn)
	return function()
		local i = table.find(list, fn)
		if i then
			table.remove(list, i)
		end
	end
end

local function fire(list: { any }, a: any, b: any)
	-- Iterate a copy so a listener that disconnects itself (or another) mid-dispatch is safe;
	-- forward order keeps the boot order of subscribers (LootService before ZoneService, ...).
	for _, fn in table.clone(list) do
		local ok, err = pcall(fn, a, b)
		if not ok then
			warn("[EntityService] listener error:", err)
		end
	end
end

local function positive(n: number?): boolean
	return n ~= nil and Shapes2D.isFiniteNumber(n) and n > 0
end

local function enemyDef(key: string): any
	local def = (Enemies :: any)[key]
	if type(def) == "table" and def.typeId then
		return def
	end
	return nil
end

local function summonDef(kind: string): any
	local def = (Summons :: any)[kind]
	if type(def) == "table" and def.typeId then
		return def
	end
	return nil
end

-- "arenaReplay" reuses the prologue arena geometry.
local function geometryRoom(roomId: string): string
	if roomId == Zones.ArenaReplay.id then
		return Zones.ArenaReplay.room
	end
	return roomId
end

-- Run rooms are "<slot>:<planId>"; the slot keeps parallel Dev-place runs apart.
local function runSlotOf(roomId: string): string?
	return string.match(roomId, "^(%d+):")
end

local function configFloor(roomId: string): { number }?
	if roomId == Hub.id or roomId == Zones.HubStub.id then
		return Hub.bounds
	end
	local room = (Zones.Prologue.Rooms :: any)[geometryRoom(roomId)]
	return if room then room.floor else nil
end

local function newFloorCache(roomId: string): FloorCache
	local c: FloorCache = { stamp = 0, ok = false, cx = 0, cz = 0, sx = 0, sz = 0 }
	floorCache[roomId] = c
	return c
end

-- Floor box of any room (prologue, hub, live run ids). Cached per move step.
local function floorOf(roomId: string): FloorCache?
	local c: FloorCache = floorCache[roomId] or newFloorCache(roomId)
	if c.stamp == moveStamp then
		return if c.ok then c else nil
	end
	c.stamp = moveStamp
	c.ok = false
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getRoomFloor then
		local ok, cx, cz, sx, sz = pcall(Zone.getRoomFloor, roomId)
		if ok and Shapes2D.isFiniteNumber(cx) and Shapes2D.isFiniteNumber(sz) then
			c.cx, c.cz, c.sx, c.sz, c.ok = cx, cz, sx, sz, true
			return c
		end
	end
	local box = configFloor(roomId)
	if box then
		c.cx, c.cz, c.sx, c.sz, c.ok = box[1], box[2], box[3], box[4], true
		return c
	end
	return nil
end

local function clampToFloor(r: Record)
	local f = floorOf(r.roomId)
	if f == nil then
		return
	end
	local hx = math.max(0, f.sx / 2 - r.radius)
	local hz = math.max(0, f.sz / 2 - r.radius)
	r.x = math.clamp(r.x, f.cx - hx, f.cx + hx)
	r.z = math.clamp(r.z, f.cz - hz, f.cz + hz)
end

local function allocId(): number?
	for _ = 1, MAX_ID do
		local id = nextId
		nextId = if nextId >= MAX_ID then 1 else nextId + 1
		-- Walking forward (instead of reusing the lowest free id) keeps a freed id unused for
		-- as long as possible, so clients never confuse a new enemy with an old one.
		if not usedIds[id] then
			usedIds[id] = true
			return id
		end
	end
	return nil
end

local function newHistory(): History
	local h = table.remove(historyPool)
	if h then
		h.head = 0
		h.n = 0
		return h
	end
	return {
		t = table.create(HISTORY_LEN, 0),
		x = table.create(HISTORY_LEN, 0),
		z = table.create(HISTORY_LEN, 0),
		head = 0,
		n = 0,
	}
end

local function pushHistory(h: History, t: number, x: number, z: number)
	local i = h.head % HISTORY_LEN + 1
	h.head = i
	h.t[i] = t
	h.x[i] = x
	h.z[i] = z
	if h.n < HISTORY_LEN then
		h.n += 1
	end
end

local function refreshRoomCache()
	if roomCacheFrame == frame then
		return
	end
	roomCacheFrame = frame
	table.clear(roomCache)
	local Zone = registry.Services.ZoneService
	for _, p in Players:GetPlayers() do
		local room = ""
		if Zone and Zone.getPlayerRoom then
			local ok, r = pcall(Zone.getPlayerRoom, p)
			if ok and type(r) == "string" then
				room = r
			end
		end
		roomCache[p] = room
	end
end

local function playerInRoom(roomId: string): Player?
	refreshRoomCache()
	local want = geometryRoom(roomId)
	for p, room in roomCache do
		if geometryRoom(room) == want then
			return p
		end
	end
	return Players:GetPlayers()[1]
end

local function defaultLevel(roomId: string): number
	local Zone = registry.Services.ZoneService
	local p = playerInRoom(roomId)
	if p and Zone and Zone.getZoneLevel then
		local ok, level = pcall(Zone.getZoneLevel, p)
		if ok and type(level) == "number" then
			return level
		end
	end
	return 1
end

-- Party Health scaling when the caller did not pass SpawnOpts.partyMult (04 §7.3). Only run rooms
-- scale: the prologue is always solo.
local function defaultPartyMult(roomId: string, def: any): number
	if runSlotOf(roomId) == nil then
		return 1
	end
	local Zone = registry.Services.ZoneService
	local p = playerInRoom(roomId)
	if p == nil or Zone == nil or Zone.getPartySize == nil then
		return 1
	end
	local ok, n = pcall(Zone.getPartySize, p)
	if not ok or type(n) ~= "number" then
		return 1
	end
	local perExtra = if def.boss or def.miniBoss then Enemies.BossPartyHpPerExtra else Enemies.PartyHpPerExtra
	return PartyScaling.healthMult(n, perExtra)
end

local function playerByUserId(userId: number): Player?
	if userId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

local function removeFrom(list: { Record }, r: Record)
	local i = table.find(list, r)
	if i then
		-- Swap-remove keeps this O(1); list order is not part of the contract.
		list[i] = list[#list]
		list[#list] = nil
	end
end

local function retire(r: Record)
	invulnerable[r] = nil
	hpFloors[r] = nil
	shields[r] = nil
	r.shield = nil
	baseRadii[r] = nil
	shieldRenewAt[r] = nil
	scalings[r] = nil
	local h = histories[r.id]
	if h then
		histories[r.id] = nil
		table.insert(historyPool, h)
	end
	byId[r.id] = nil
	table.insert(releasing, r.id)
end

local function clockFor(roomId: string?): number
	if roomId == nil then
		return simClock
	end
	return simClock - (roomLag[roomId] or 0)
end

local function scaleOf(roomId: string): number
	return roomScale[roomId] or 1
end

local function baseRecord(id: number, x: number, z: number, roomId: string): Record
	return {
		id = id,
		typeId = 0,
		key = "",
		variant = 0,
		elite = false,
		boss = false,
		roomId = roomId,
		x = x,
		z = z,
		yaw = 0,
		radius = 1,
		hp = 1,
		maxHp = 1,
		level = 1,
		state = State.Spawning,
		stateUntil = clockFor(roomId) + SPAWN_SECONDS,
		flags = 0,
		targetUserId = 0,
		moveX = x,
		moveZ = z,
		speed = 0,
		slowUntil = 0,
		stunUntil = 0,
		flashUntil = 0,
		damageTakenMult = 1,
		scriptedDrop = nil,
		harmless = false,
		lastHitUserId = 0,
		aiData = {},
	}
end

---------------------------------------------------------------------------------------------
-- Audience (Dev place: several runs share one server, 06 §14)

-- Players who should see things happening in `roomId`: the run's players for run rooms,
-- everyone outside runs for prologue/hub rooms. Outside the Dev place there is only one area.
local function audienceInto(roomId: string, out: { Player }): number
	local n = 0
	if not PlaceKind.isDev() then
		for _, p in Players:GetPlayers() do
			n += 1
			out[n] = p
		end
		return n
	end
	refreshRoomCache()
	local slot = runSlotOf(roomId)
	for p, room in roomCache do
		if runSlotOf(room) == slot then
			n += 1
			out[n] = p
		end
	end
	return n
end

local function sendToRoom(roomId: string, kind: number, payload: { [string]: any })
	if not PlaceKind.isDev() then
		StateEvents.broadcast(kind, payload)
		return
	end
	local list: { Player } = {}
	local n = audienceInto(roomId, list)
	for i = 1, n do
		StateEvents.send(list[i], kind, payload)
	end
end

---------------------------------------------------------------------------------------------
-- Spawning

local function createRecord(key: string, x: number, z: number, opts: Types.SpawnOpts): Record?
	local def = enemyDef(key)
	if def == nil then
		warn("[EntityService] unknown enemy key", key)
		return nil
	end
	local id = allocId()
	if id == nil then
		return nil
	end

	local miniBoss = def.miniBoss == true
	local isBoss = def.boss == true or miniBoss
	local elite = opts.elite == true and not isBoss
	local variant = 0
	local eliteMult = 1
	local scale = 1
	local speedMult = 1
	local mod: any = nil
	if elite then
		variant = opts.modifier or Enemies.Elite.RandomPool[1]
		mod = Enemies.Elite.Modifiers[variant]
		if mod == nil then
			variant = 1
			mod = Enemies.Elite.Modifiers[1]
		end
		eliteMult = Enemies.Elite.hpMult * mod.hpMult
	elseif miniBoss and def.modifier then
		-- Mini-bosses wear one named modifier (04 §3.2) without the Elite Health multiplier.
		mod = Enemies.Elite.Modifiers[def.modifier]
		if mod then
			variant = def.modifier
			eliteMult = mod.hpMult
		end
	end
	if mod then
		scale = mod.scale or 1
		speedMult = mod.speedMult or 1
	end
	-- Prism Climb floor and Twist (Big Ones, Zoomies) stack on top of any modifier.
	local optScale = if positive(opts.scale) then opts.scale :: number else 1
	scale *= optScale
	if positive(opts.speedMult) then
		speedMult *= opts.speedMult :: number
	end

	local level: number
	local maxHp: number
	local partyMult = 1
	if def.fixedStats then
		level = def.level or 1
		maxHp = def.hp
	else
		level = opts.level or defaultLevel(opts.roomId)
		partyMult = opts.partyMult or defaultPartyMult(opts.roomId, def)
		maxHp = Damage.enemyHealth(def.hp, level, Enemies.HpPerLevel, eliteMult, partyMult)
		if positive(opts.hpMult) then
			maxHp = math.max(1, math.floor(maxHp * (opts.hpMult :: number) + 0.5))
		end
	end

	local record = baseRecord(id, x, z, opts.roomId)
	record.typeId = def.typeId
	record.key = key
	record.variant = variant
	record.elite = elite
	record.boss = isBoss
	record.miniBoss = if miniBoss then true else nil
	record.partyMult = partyMult
	record.spawnedAt = clockFor(record.roomId)
	record.yaw = opts.yaw or 0
	record.radius = def.radius * scale
	record.hp = maxHp
	record.maxHp = maxHp
	record.level = level
	record.speed = def.speed * speedMult
	record.scriptedDrop = opts.scriptedDrop
	record.harmless = opts.harmless == true
	if positive(opts.damageMult) and opts.damageMult ~= 1 then
		record.damageMult = opts.damageMult
	end
	record.popOnDeath = if opts.popOnDeath then true else nil
	record.keeper = if def.keeper then true else nil
	baseRadii[record] = def.radius * optScale
	if opts.hpMult or opts.speedMult or opts.scale then
		scalings[record] = { hpMult = opts.hpMult, speedMult = opts.speedMult, scale = opts.scale }
	end
	clampToFloor(record)
	record.moveX, record.moveZ = record.x, record.z

	local h = newHistory()
	pushHistory(h, os.clock(), record.x, record.z)
	histories[id] = h
	byId[id] = record
	table.insert(living, record)
	if mod and type(mod.shieldOfMaxHp) == "number" and mod.shieldOfMaxHp > 0 then
		-- Shielded (Sir Pinchington): starts behind its shell, renewed every shieldEverySeconds.
		EntityService.addShield(record, maxHp * mod.shieldOfMaxHp)
		shieldRenewAt[record] = record.spawnedAt + (mod.shieldEverySeconds or math.huge)
	end

	if elite and mod then
		sendToRoom(opts.roomId, SE.EliteSpawned, {
			id = id,
			-- Display name (the client shows it as text); the id is for code and saves.
			modifier = mod.name,
			modifierId = mod.id,
		})
	end
	fire(spawnedListeners, record, nil)
	return record
end

-- Spawns queued enemies while there is room under the budget.
local function drainPending()
	while #pending > 0 and #living < Budgets.MaxActiveEnemies do
		local p = table.remove(pending, 1) :: Pending
		createRecord(p.key, p.x, p.z, p.opts)
	end
end

local function removeSummon(r: Record, broken: boolean)
	if byId[r.id] ~= r then
		return
	end
	removeFrom(summonList, r)
	r.state = State.Dead
	r.targetUserId = 0
	if broken then
		r.hp = 0
		table.insert(dying, r) -- shown once as Dead so clients play the break burst
	end
	retire(r)
	fire(summonGoneListeners, r, broken)
end

---------------------------------------------------------------------------------------------
-- Movement (20 Hz)

local function separate(r: Record, dt: number)
	local def = enemyDef(r.key)
	local sep = if def and def.separation then def.separation else r.radius * 2
	if sep <= 0 then
		return -- static enemies (nests) neither push nor get pushed
	end
	local pushX, pushZ = 0, 0
	for _, o in living do
		if o ~= r and o.roomId == r.roomId then
			local dx, dz = r.x - o.x, r.z - o.z
			local want = math.max(sep, r.radius + o.radius)
			local d2 = dx * dx + dz * dz
			if d2 < want * want then
				local d = math.sqrt(d2)
				if d < 1e-3 then
					-- Exactly stacked (same spawn point): split them by id so it is deterministic.
					dx, dz, d = if r.id > o.id then 1 else -1, 0, 1
				end
				local overlap = (want - d) / want
				pushX += dx / d * overlap
				pushZ += dz / d * overlap
			end
		end
	end
	if pushX ~= 0 or pushZ ~= 0 then
		local s = SEPARATION_STRENGTH * dt
		r.x += pushX * s
		r.z += pushZ * s
	end
end

local function steer(r: Record, dt: number)
	local dx, dz = r.moveX - r.x, r.moveZ - r.z
	local ux, uz, dist = Shapes2D.normalize(dx, dz)
	if dist > ARRIVE_EPSILON and r.speed > 0 then
		local speed = r.speed
		if r.slowUntil > clockFor(r.roomId) then
			speed *= Combat.Status.slowMult
		end
		local step = math.min(dist, speed * dt)
		r.x += ux * step
		r.z += uz * step
		r.yaw = Shapes2D.yawFromDir(ux, uz)
	end
end

local function updateSummons(dt: number)
	for i = #summonList, 1, -1 do
		local r = summonList[i]
		if r then
			local owner = playerByUserId(r.ownerUserId or 0)
			if owner == nil or (r.expiresAt ~= nil and clockFor(r.roomId) >= r.expiresAt) then
				removeSummon(r, false)
			else
				local rdt = dt * scaleOf(r.roomId)
				if rdt > 0 and MOBILE_STATES[r.state] then
					steer(r, rdt)
				end
				clampToFloor(r)
			end
		end
	end
end

local function renewShields()
	for r, at in shieldRenewAt do
		if clockFor(r.roomId) >= at then
			local mod = Enemies.Elite.Modifiers[r.variant]
			if mod and mod.shieldOfMaxHp then
				EntityService.addShield(r, r.maxHp * mod.shieldOfMaxHp)
				shieldRenewAt[r] = at + (mod.shieldEverySeconds or math.huge)
			else
				shieldRenewAt[r] = nil
			end
		end
	end
end

local function moveStep(realDt: number)
	moveStamp += 1
	local dt = realDt
	local now = os.clock()
	for _, r in living do
		local rdt = dt * scaleOf(r.roomId)
		if rdt > 0 then
			if r.stunUntil <= clockFor(r.roomId) and MOBILE_STATES[r.state] then
				steer(r, rdt)
			end
			-- Bosses are never shoved by their adds; everyone else keeps a little personal space.
			if not r.boss then
				separate(r, rdt)
			end
			clampToFloor(r)
		end
	end
	updateSummons(dt)
	if next(shieldRenewAt) ~= nil then
		renewShields()
	end
	for _, r in living do
		local h = histories[r.id]
		if h then
			pushHistory(h, now, r.x, r.z)
		end
	end
	drainPending()
end

---------------------------------------------------------------------------------------------
-- Snapshots (10 Hz)

local function deriveFlags(r: Record, now: number): number
	local f = 0
	if r.elite then
		f += Flag.Elite
	end
	if r.boss then
		f += Flag.Boss
	end
	if r.ownerUserId ~= nil then
		f += Flag.Summon
	end
	if r.slowUntil > clockFor(r.roomId) then
		f += Flag.Slowed
	end
	if r.stunUntil > clockFor(r.roomId) then
		f += Flag.Stunned
	end
	if invulnerable[r] then
		f += Flag.Invulnerable
	end
	if r.flashUntil > now then
		f += Flag.HitFlash
	end
	if r.ownerUserId == nil and r.targetUserId ~= 0 and r.state >= State.Notice and r.state <= State.Roar then
		f += Flag.Aggro
	end
	return f
end

local function fillEntity(i: number, r: Record, now: number)
	local e = snapEntities[i]
	if e == nil then
		e = { id = 0, typeId = 0, variant = 0, x = 0, z = 0, yaw = 0, state = 0, hpFrac = 0, flags = 0 }
		snapEntities[i] = e
	end
	r.flags = deriveFlags(r, now)
	e.id = r.id
	e.typeId = r.typeId
	e.variant = r.variant
	e.x = r.x
	e.z = r.z
	e.yaw = r.yaw
	e.state = r.state
	e.hpFrac = if r.maxHp > 0 then math.max(0, r.hp) / r.maxHp else 0
	e.flags = r.flags
end

-- Fills snapEntities with every record of one area (slot string, "" = outside runs; nil = all).
local function fillArea(slot: string?, all: boolean, now: number): number
	local count = 0
	for _, list in SNAPSHOT_LISTS do
		for _, r in list do
			if all or runSlotOf(r.roomId) == slot then
				count += 1
				fillEntity(count, r, now)
			end
		end
	end
	return count
end

local function sendSnapshot(remote: UnreliableRemoteEvent)
	local now = os.clock()
	snapshotSeq = (snapshotSeq + 1) % 65536
	local serverTime = workspace:GetServerTimeNow()
	if #Players:GetPlayers() > 0 then
		if not PlaceKind.isDev() then
			local count = fillArea(nil, true, now)
			-- An empty snapshot is still sent: it tells clients every model can go back to its pool.
			local chunks =
				SnapshotCodec.encode(snapEntities, count, snapshotSeq, serverTime, Budgets.MaxUnreliableBytes)
			for _, chunk in chunks do
				remote:FireAllClients(chunk)
			end
		else
			-- Dev place: each run (and the non-run area) only sees its own records.
			refreshRoomCache()
			local done: { [string]: boolean } = {}
			for _, room in roomCache do
				local key = runSlotOf(room) or ""
				if not done[key] then
					done[key] = true
					local slot = runSlotOf(room)
					local count = fillArea(slot, false, now)
					local chunks =
						SnapshotCodec.encode(snapEntities, count, snapshotSeq, serverTime, Budgets.MaxUnreliableBytes)
					for p, pr in roomCache do
						if runSlotOf(pr) == slot then
							for _, chunk in chunks do
								remote:FireClient(p, chunk)
							end
						end
					end
				end
			end
		end
	end
	-- Dead records were shown once (state Dead, hp 0); now their ids can be recycled.
	table.clear(dying)
	for _, id in releasing do
		usedIds[id] = nil
	end
	table.clear(releasing)
end

---------------------------------------------------------------------------------------------
-- Projectiles (reliable, batched per frame)

local function flushProjectiles(remote: RemoteEvent)
	if #projAll > 0 then
		local batch = projAll
		projAll = {}
		remote:FireAllClients(batch)
	end
	if next(projPer) ~= nil then
		local per = projPer
		projPer = {}
		for p, batch in per do
			if p.Parent == Players then
				remote:FireClient(p, batch)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function EntityService.Init(reg: Types.Registry)
	registry = reg
end

function EntityService.Start()
	local remotes = Remotes.get()
	local snapRemote = remotes.Snapshots
	local projRemote = remotes.Projectiles
	local moveAcc, snapAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		frame += 1
		-- The sim clock advances every frame (not every move step) so AI timers stay precise.
		simClock += dt
		for roomId, scale in roomScale do
			roomLag[roomId] = (roomLag[roomId] or 0) + dt * (1 - scale)
		end
		moveAcc += dt
		-- At most 2 catch-up steps per frame: a long hitch should not make enemies teleport.
		local steps = 0
		while moveAcc >= MOVE_STEP and steps < 2 do
			moveAcc -= MOVE_STEP
			steps += 1
			moveStep(MOVE_STEP)
		end
		if moveAcc > MOVE_STEP then
			moveAcc = 0
		end
		snapAcc += dt
		if snapAcc >= SNAPSHOT_STEP then
			snapAcc = math.min(snapAcc - SNAPSHOT_STEP, SNAPSHOT_STEP)
			sendSnapshot(snapRemote)
		end
		flushProjectiles(projRemote)
	end)
	-- A leaving player's summons go at once (also checked every move step as a backstop).
	Players.PlayerRemoving:Connect(function(player: Player)
		EntityService.despawnSummons(player, nil)
		projPer[player] = nil
	end)
end

---------------------------------------------------------------------------------------------
-- Public API: enemies

function EntityService.spawn(key: string, x: number, z: number, opts: Types.SpawnOpts): Types.EnemyRecord?
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return nil
	end
	if #living >= Budgets.MaxActiveEnemies then
		table.insert(pending, { key = key, x = x, z = z, opts = opts })
		return nil
	end
	return createRecord(key, x, z, opts)
end

function EntityService.get(id: number): Types.EnemyRecord?
	return byId[id]
end

-- Enemies only (summons: getAllSummons).
function EntityService.getAll(): { Types.EnemyRecord }
	return living
end

function EntityService.countAlive(roomId: string?): number
	if roomId == nil then
		return #living
	end
	local n = 0
	for _, r in living do
		if r.roomId == roomId then
			n += 1
		end
	end
	return n
end

function EntityService.pendingCount(roomId: string?): number
	if roomId == nil then
		return #pending
	end
	local n = 0
	for _, p in pending do
		if p.opts.roomId == roomId then
			n += 1
		end
	end
	return n
end

-- Real-time rewind: positions as the client saw them `secondsAgo` ago (clamped to history).
function EntityService.positionAt(record: Types.EnemyRecord, secondsAgo: number): (number, number)
	local h = histories[record.id]
	if h == nil or h.n == 0 or secondsAgo <= 0 then
		return record.x, record.z
	end
	local target = os.clock() - secondsAgo
	-- Walk back from the newest sample until we bracket the target time.
	local newer = h.head
	if target >= h.t[newer] then
		return record.x, record.z
	end
	for _ = 1, h.n - 1 do
		local older = if newer == 1 then HISTORY_LEN else newer - 1
		local t0, t1 = h.t[older], h.t[newer]
		if target >= t0 then
			local a = if t1 > t0 then (target - t0) / (t1 - t0) else 1
			return h.x[older] + (h.x[newer] - h.x[older]) * a, h.z[older] + (h.z[newer] - h.z[older]) * a
		end
		newer = older
	end
	-- Older than the whole history: the oldest sample is the best we have.
	return h.x[newer], h.z[newer]
end

function EntityService.queryCircle(
	x: number,
	z: number,
	radius: number,
	out: { Types.EnemyRecord },
	rewindSeconds: number?
): number
	local rewind = rewindSeconds or 0
	local n = 0
	for _, r in living do
		local rx, rz = r.x, r.z
		if rewind > 0 then
			rx, rz = EntityService.positionAt(r, rewind)
		end
		if Shapes2D.circleHits(x, z, radius, rx, rz, r.radius) then
			n += 1
			out[n] = r
		end
	end
	return n
end

-- Splits modifier (Grand Puffer): small enemies pop out where it died, in the same room, at its
-- level and party scaling. They queue like any spawn when the server is at its enemy budget.
local function splitOnDeath(record: Record)
	if record.variant <= 0 or not (record.elite or record.miniBoss) then
		return
	end
	local mod = Enemies.Elite.Modifiers[record.variant]
	local split: any = if mod then mod.splitInto else nil
	if split == nil or type(split.enemy) ~= "string" then
		return
	end
	local count = split.count or 0
	for i = 1, count do
		local a = (i - 1) / math.max(1, count) * 2 * math.pi
		local d = record.radius + SPLIT_RING
		EntityService.spawn(
			split.enemy,
			record.x + math.cos(a) * d,
			record.z + math.sin(a) * d,
			EntityService.childOpts(record)
		)
	end
end

function EntityService.applyDamage(record: Types.EnemyRecord, amount: number, attacker: Player?): boolean
	if record.ownerUserId ~= nil then
		return EntityService.damageSummon(record, amount)
	end
	if record.state == State.Dead or byId[record.id] ~= record then
		return false
	end
	if invulnerable[record] or not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return false
	end
	local dmg = math.floor(amount + 0.5)
	-- Support shields soak the hit first (01 §11: kill the Lantern Keeper first).
	local shield = shields[record]
	if shield then
		local absorbed = math.min(shield, dmg)
		dmg -= absorbed
		shield -= absorbed
		if shield > 0 then
			shields[record] = shield
			record.shield = shield
		else
			shields[record] = nil
			record.shield = nil
		end
	end
	record.hp -= dmg
	record.flashUntil = os.clock() + HIT_FLASH_SECONDS
	if attacker then
		record.lastHitUserId = attacker.UserId
	end
	-- Scripted fights (boss phase change) can hold Health at a floor until they react.
	local floorHp = hpFloors[record]
	if floorHp and record.hp < floorHp then
		record.hp = floorHp
	end
	if record.hp > 0 then
		return false
	end

	record.hp = 0
	record.state = State.Dead
	record.targetUserId = 0
	removeFrom(living, record)
	table.insert(dying, record)
	retire(record)
	sendToRoom(record.roomId, SE.EntityDied, {
		id = record.id,
		typeId = record.typeId,
		x = record.x,
		z = record.z,
		elite = record.elite,
	})
	local killer = attacker or playerByUserId(record.lastHitUserId)
	fire(diedListeners, record, killer)
	fire(despawnedListeners, record, true)
	splitOnDeath(record)
	return true
end

function EntityService.knockback(record: Types.EnemyRecord, dirX: number, dirZ: number, studs: number)
	if record.state == State.Dead or record.boss or record.ownerUserId ~= nil then
		return
	end
	local ux, uz, len = Shapes2D.normalize(dirX, dirZ)
	if len == 0 or not Shapes2D.isFiniteNumber(studs) then
		return
	end
	local d = studs
	if record.elite then
		d *= Enemies.Elite.knockbackMult
	end
	record.x += ux * d
	record.z += uz * d
	clampToFloor(record)
end

function EntityService.stun(record: Types.EnemyRecord, seconds: number)
	if record.boss or record.state == State.Dead or not Shapes2D.isFiniteNumber(seconds) then
		return
	end
	if record.ownerUserId ~= nil then
		return
	end
	record.stunUntil = math.max(record.stunUntil, clockFor(record.roomId) + seconds)
	record.state = State.Stunned
	record.stateUntil = record.stunUntil
end

function EntityService.slow(record: Types.EnemyRecord, seconds: number)
	if record.state == State.Dead or not Shapes2D.isFiniteNumber(seconds) or record.ownerUserId ~= nil then
		return
	end
	record.slowUntil = math.max(record.slowUntil, clockFor(record.roomId) + seconds)
end

function EntityService.setInvulnerable(record: Types.EnemyRecord, on: boolean)
	if on and byId[record.id] == record then
		invulnerable[record] = true
	else
		invulnerable[record] = nil
	end
end

function EntityService.isInvulnerable(record: Types.EnemyRecord): boolean
	return invulnerable[record] == true
end

-- applyDamage never takes Health below `hp` (nil clears). AIService uses it so a big hit cannot
-- skip a boss phase roar.
function EntityService.setHpFloor(record: Types.EnemyRecord, hp: number?)
	if hp == nil then
		hpFloors[record] = nil
	else
		hpFloors[record] = hp
	end
end

function EntityService.despawn(record: Types.EnemyRecord)
	if record.ownerUserId ~= nil then
		removeSummon(record, false)
		return
	end
	if byId[record.id] ~= record or record.state == State.Dead then
		return
	end
	removeFrom(living, record)
	record.state = State.Dead
	record.targetUserId = 0
	retire(record)
	fire(despawnedListeners, record, false)
end

function EntityService.despawnRoom(roomId: string)
	for i = #pending, 1, -1 do
		if pending[i].opts.roomId == roomId then
			table.remove(pending, i)
		end
	end
	for i = #living, 1, -1 do
		local r = living[i]
		if r and r.roomId == roomId then
			EntityService.despawn(r)
		end
	end
end

-- Slows (0..1; 0 pauses) one room's enemies, AI timers and telegraphs, and tells only the players
-- who can see that room. roomId nil with scale 1 puts every slowed room back to normal speed.
function EntityService.setTimeScale(scale: number, roomId: string?)
	if not Shapes2D.isFiniteNumber(scale) then
		return
	end
	scale = math.clamp(scale, 0, 1)
	if roomId == nil then
		if scale == 1 then
			for id in table.clone(roomScale) do
				EntityService.setTimeScale(1, id)
			end
		else
			warn("[EntityService] setTimeScale needs a roomId to slow time")
		end
		return
	end
	if scale == scaleOf(roomId) then
		return
	end
	-- The lag is kept at scale 1: timers already set in this room's clock must stay valid.
	if scale == 1 then
		roomScale[roomId] = nil
	else
		roomScale[roomId] = scale
	end
	sendToRoom(roomId, SE.TimeScale, { scale = scale, roomId = roomId })
end

function EntityService.getTimeScale(roomId: string?): number
	return if roomId then scaleOf(roomId) else 1
end

-- Sim seconds in `roomId`'s clock (nil = the unscaled clock). Compare a record's timers only with
-- its own room's clock.
function EntityService.simTime(roomId: string?): number
	return clockFor(roomId)
end

function EntityService.onSpawned(fn: (Types.EnemyRecord) -> ()): () -> ()
	return addListener(spawnedListeners, function(r: Record, _: any)
		fn(r)
	end)
end

function EntityService.onDied(fn: (Types.EnemyRecord, Player?) -> ()): () -> ()
	return addListener(diedListeners, fn)
end

-- Fires for every enemy that leaves the world, killed or not (killed = true after onDied).
-- AIService uses it to cancel telegraphs and end boss fights. Summons never fire it.
function EntityService.onDespawned(fn: (Types.EnemyRecord, boolean) -> ()): () -> ()
	return addListener(despawnedListeners, fn)
end

-- Enemies only; bosses and mini-bosses are immune (01 §11). Never moves players.
function EntityService.pull(record: Types.EnemyRecord, towardX: number, towardZ: number, studs: number)
	if record.boss or record.ownerUserId ~= nil or record.state == State.Dead or byId[record.id] ~= record then
		return
	end
	if
		not (Shapes2D.isFiniteNumber(towardX) and Shapes2D.isFiniteNumber(towardZ) and Shapes2D.isFiniteNumber(studs))
	then
		return
	end
	local ux, uz, dist = Shapes2D.normalize(towardX - record.x, towardZ - record.z)
	local d = math.min(studs, math.max(0, dist - PULL_KEEP_GAP))
	if d <= 0 then
		return
	end
	if record.elite then
		d *= Enemies.Elite.knockbackMult
	end
	record.x += ux * d
	record.z += uz * d
	clampToFloor(record)
end

-- Support archetype: a shield absorbed before Health. Re-shielding refreshes, never stacks.
function EntityService.addShield(record: Types.EnemyRecord, amount: number)
	if byId[record.id] ~= record or not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local s = math.max(shields[record] or 0, math.floor(amount + 0.5))
	shields[record] = s
	record.shield = s
end

-- Extra (not in the contract): shield left on a record (0 = none).
function EntityService.getShield(record: Types.EnemyRecord): number
	return shields[record] or 0
end

-- Mega Gizmo, Big modifier: scales the hit radius. Summons show it as snapshot variant 1.
function EntityService.setScale(record: Types.EnemyRecord, scale: number)
	if byId[record.id] ~= record or not Shapes2D.isFiniteNumber(scale) or scale <= 0 then
		return
	end
	local base = baseRadii[record] or record.radius
	baseRadii[record] = base
	record.radius = base * scale
	if record.ownerUserId ~= nil then
		record.variant = if scale > 1 then MEGA_VARIANT else 0
	end
end

-- Extra (not in the contract): moves a record to (x, z) clamped to its room floor (charges,
-- summon leash teleports). Returns where it ended up.
function EntityService.place(record: Types.EnemyRecord, x: number, z: number): (number, number)
	if byId[record.id] == record and Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z) then
		record.x, record.z = x, z
		clampToFloor(record)
	end
	return record.x, record.z
end

-- Extra (not in the contract): players who should receive run-scoped events for `roomId`.
function EntityService.audience(roomId: string): { Player }
	local out: { Player } = {}
	audienceInto(roomId, out)
	return out
end

-- Extra (not in the contract): SpawnOpts for a record's adds, critters and splits: same room, level,
-- party scaling and Prism Climb floor/Twist multipliers (a Floor 10 nest never spawns Floor 1 crabs).
function EntityService.childOpts(parent: Types.EnemyRecord): Types.SpawnOpts
	local sc = scalings[parent]
	return {
		roomId = parent.roomId,
		level = parent.level,
		partyMult = parent.partyMult,
		damageMult = parent.damageMult,
		popOnDeath = parent.popOnDeath,
		hpMult = if sc then sc.hpMult else nil,
		speedMult = if sc then sc.speedMult else nil,
		scale = if sc then sc.scale else nil,
	}
end

-- Extra (not in the contract): StateEvent to everyone who can see `roomId` (Dev-place safe).
function EntityService.sendToRoom(roomId: string, kind: number, payload: { [string]: any })
	sendToRoom(roomId, kind, payload)
end

---------------------------------------------------------------------------------------------
-- Public API: summons

-- SummonBudget first (oldest non-Gizmo goes); nil = refused. Broadcasts SummonSpawned to the run.
function EntityService.spawnSummon(
	owner: Player,
	kind: string,
	x: number,
	z: number,
	opts: { maxActive: number, durationMult: number?, hp: number? }
): Types.EnemyRecord?
	local def = summonDef(kind)
	if def == nil or owner.Parent ~= Players then
		return nil
	end
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return nil
	end
	-- Budget (02 §2.1, 06 §17.1): <= 4 per player (Gizmo counts), <= 12 per server.
	local n = 0
	for _, s in summonList do
		n += 1
		local info = budgetInfos[n]
		if info == nil then
			info = { id = 0, ownerUserId = 0, kind = "", isGizmo = false, spawnedAt = 0 }
			budgetInfos[n] = info
		end
		info.id = s.id
		info.ownerUserId = s.ownerUserId or 0
		info.kind = s.summonKind or ""
		info.isGizmo = (summonDef(s.summonKind or "") or {}).isGizmo == true
		info.spawnedAt = s.spawnedAt or 0
	end
	for i = #budgetInfos, n + 1, -1 do
		budgetInfos[i] = nil
	end
	local maxActive = math.max(1, math.floor(opts.maxActive or 1))
	local allowed, evict = SummonBudget.evictFor(
		budgetInfos,
		owner.UserId,
		kind,
		maxActive,
		Budgets.MaxSummonsPerPlayer,
		Budgets.MaxSummonsPerServer
	)
	if not allowed then
		return nil
	end
	for _, id in evict do
		local victim = byId[id]
		if victim then
			removeSummon(victim, false)
		end
	end

	local id = allocId()
	if id == nil then
		return nil
	end
	refreshRoomCache()
	local roomId = roomCache[owner] or ""
	local r = baseRecord(id, x, z, roomId)
	r.typeId = def.typeId
	r.key = kind
	r.radius = def.radius
	r.speed = def.speed
	r.ownerUserId = owner.UserId
	r.summonKind = kind
	r.spawnedAt = clockFor(roomId)
	if def.duration then
		r.expiresAt = clockFor(roomId) + def.duration * (opts.durationMult or 1)
	end
	-- Health from the owner (02 §7.3: Gizmo = 60% of Mox's). No hpOfOwner = cannot be hurt.
	local hp = opts.hp
	if hp == nil and def.hpOfOwner then
		local Combat = registry.Services.CombatService
		local ps = if Combat and Combat.getPlayerState then Combat.getPlayerState(owner) else nil
		local ownerMax = if ps then ps.maxHp else 100
		hp = math.max(1, math.floor(ownerMax * def.hpOfOwner + 0.5))
	end
	if hp then
		r.hp, r.maxHp = hp, hp
	else
		invulnerable[r] = true
	end
	baseRadii[r] = def.radius
	byId[id] = r
	table.insert(summonList, r)
	clampToFloor(r)
	r.moveX, r.moveZ = r.x, r.z

	local expiresIn = if r.expiresAt then r.expiresAt - clockFor(roomId) else nil
	sendToRoom(roomId, SE.SummonSpawned, {
		id = id,
		ownerUserId = owner.UserId,
		kind = kind,
		expiresIn = expiresIn,
	})
	return r
end

function EntityService.getSummons(owner: Player): { Types.EnemyRecord }
	local out: { Record } = {}
	local uid = owner.UserId
	for _, s in summonList do
		if s.ownerUserId == uid then
			table.insert(out, s)
		end
	end
	return out
end

-- Extra (not in the contract): the live summon array (read-only; AIService brains).
function EntityService.getAllSummons(): { Types.EnemyRecord }
	return summonList
end

function EntityService.getGizmo(owner: Player): Types.EnemyRecord?
	local uid = owner.UserId
	for _, s in summonList do
		if s.ownerUserId == uid then
			local def = summonDef(s.summonKind or "")
			if def and def.isGizmo then
				return s
			end
		end
	end
	return nil
end

function EntityService.despawnSummons(owner: Player, kind: string?)
	local uid = owner.UserId
	for i = #summonList, 1, -1 do
		local s = summonList[i]
		if s and s.ownerUserId == uid and (kind == nil or s.summonKind == kind) then
			removeSummon(s, false)
		end
	end
end

-- Summons enemies can hit (they have Health) or that taunt, around a point.
function EntityService.querySummons(x: number, z: number, radius: number, out: { Types.EnemyRecord }): number
	local n = 0
	for _, s in summonList do
		if not invulnerable[s] and Shapes2D.circleHits(x, z, radius, s.x, s.z, s.radius) then
			n += 1
			out[n] = s
		end
	end
	return n
end

-- Extra (not in the contract): damage to a summon (enemy attacks). True = it broke.
function EntityService.damageSummon(record: Types.EnemyRecord, amount: number): boolean
	if record.ownerUserId == nil or byId[record.id] ~= record or invulnerable[record] then
		return false
	end
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return false
	end
	record.hp -= math.max(1, math.floor(amount * record.damageTakenMult + 0.5))
	record.flashUntil = os.clock() + HIT_FLASH_SECONDS
	if record.hp > 0 then
		return false
	end
	removeSummon(record, true)
	return true
end

-- Extra (not in the contract): a summon left the world (broken = destroyed by damage; false =
-- expired, evicted, owner left or despawned). CombatService rebuilds Gizmo from this.
function EntityService.onSummonRemoved(fn: (Types.EnemyRecord, boolean) -> ()): () -> ()
	return addListener(summonGoneListeners, fn)
end

---------------------------------------------------------------------------------------------
-- Public API: projectiles

function EntityService.nextProjectileId(): number
	nextProjectileId = nextProjectileId % 4294967295 + 1
	return nextProjectileId
end

-- players = nil sends to everyone. Payload shapes: Protocol "Projectiles" comment (§3.6).
function EntityService.sendProjectile(players: { Player }?, payload: { [string]: any })
	if players == nil then
		table.insert(projAll, payload)
		return
	end
	for _, p in players do
		local q = projPer[p]
		if q == nil then
			q = {}
			projPer[p] = q
		end
		table.insert(q, payload)
	end
end

return EntityService
