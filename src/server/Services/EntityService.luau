--!strict
-- Enemy records, 20 Hz movement, budgets, 10 Hz snapshots and the prologue time scale (06 §17).
-- Enemies are plain tables on the server (no Instances, no Humanoids, no physics); every client
-- draws them from pools using the Snapshots stream. AIService decides *where* an enemy wants to
-- go (record.moveX/moveZ) and what state it is in; this module moves it there, keeps it apart
-- from its pack, clamps it to its room and keeps a short position history for lag rewind.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Enemies = require(Shared.Config.Enemies)
local Budgets = require(Shared.Config.Budgets)
local Combat = require(Shared.Config.Combat)
local Zones = require(Shared.Config.Zones)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local Damage = require(Shared.Logic.Damage)
local Shapes2D = require(Shared.Logic.Shapes2D)

local SPAWN_SECONDS = Enemies.Sim.spawnSeconds
local HIT_FLASH_SECONDS = Enemies.Sim.hitFlashSeconds
local ARRIVE_EPSILON = Enemies.Sim.arriveEpsilon
local SEPARATION_STRENGTH = Enemies.Sim.separationStrength
local MAX_ID = 65535 -- u16 entity ids (wire format, not tuning)

local MOVE_STEP = 1 / Budgets.EntityMoveHz
local SNAPSHOT_STEP = 1 / Budgets.SnapshotHz
-- Enough 20 Hz samples to cover historySeconds plus one spare for interpolation.
local HISTORY_LEN = math.ceil(Combat.Lag.historySeconds * Budgets.EntityMoveHz) + 2

local State = Protocol.EntityState
local Flag = Protocol.EntityFlag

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

local EntityService = {}

local registry: Types.Registry

local living: { Record } = {} -- the live array getAll() returns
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

local timeScale = 1
local simClock = 0
local snapshotSeq = 0
local snapEntities: { SnapshotCodec.Entity } = {}

local diedListeners: { DiedFn } = {}
local spawnedListeners: { (Record, any) -> () } = {}
local despawnedListeners: { DespawnedFn } = {}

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

local function enemyDef(key: string): any
	local def = (Enemies :: any)[key]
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

local function floorBox(roomId: string): { number }?
	if roomId == Zones.HubStub.id then
		return Zones.HubStub.floor
	end
	local room = (Zones.Prologue.Rooms :: any)[geometryRoom(roomId)]
	return if room then room.floor else nil
end

local function clampToFloor(r: Record)
	local box = floorBox(r.roomId)
	if box == nil then
		return
	end
	local hx = math.max(0, box[3] / 2 - r.radius)
	local hz = math.max(0, box[4] / 2 - r.radius)
	r.x = math.clamp(r.x, box[1] - hx, box[1] + hx)
	r.z = math.clamp(r.z, box[2] - hz, box[2] + hz)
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

local function playerInRoom(roomId: string): Player?
	local Zone = registry.Services.ZoneService
	local all = Players:GetPlayers()
	if Zone and Zone.getPlayerRoom then
		local want = geometryRoom(roomId)
		for _, p in all do
			local ok, room = pcall(Zone.getPlayerRoom, p)
			if ok and type(room) == "string" and geometryRoom(room) == want then
				return p
			end
		end
	end
	return all[1]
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

local function playerByUserId(userId: number): Player?
	if userId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

local function removeFromLiving(r: Record)
	local i = table.find(living, r)
	if i then
		-- Swap-remove keeps this O(1); getAll() order is not part of the contract.
		living[i] = living[#living]
		living[#living] = nil
	end
end

local function retire(r: Record)
	invulnerable[r] = nil
	hpFloors[r] = nil
	local h = histories[r.id]
	if h then
		histories[r.id] = nil
		table.insert(historyPool, h)
	end
	byId[r.id] = nil
	table.insert(releasing, r.id)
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

	local isBoss = def.boss == true
	local elite = opts.elite == true and not isBoss
	local variant = 0
	local eliteMult = 1
	local scale = 1
	if elite then
		variant = opts.modifier or 1
		local mod = Enemies.Elite.Modifiers[variant]
		if mod == nil then
			variant = 1
			mod = Enemies.Elite.Modifiers[1]
		end
		eliteMult = Enemies.Elite.hpMult * mod.hpMult
		scale = mod.scale
	end

	local level: number
	local maxHp: number
	if def.fixedStats then
		level = def.level or 1
		maxHp = def.hp
	else
		level = opts.level or defaultLevel(opts.roomId)
		maxHp = Damage.enemyHealth(def.hp, level, Enemies.HpPerLevel, eliteMult, 1)
	end

	local now = simClock
	local record: Record = {
		id = id,
		typeId = def.typeId,
		key = key,
		variant = variant,
		elite = elite,
		boss = isBoss,
		roomId = opts.roomId,
		x = x,
		z = z,
		yaw = opts.yaw or 0,
		radius = def.radius * scale,
		hp = maxHp,
		maxHp = maxHp,
		level = level,
		state = State.Spawning,
		stateUntil = now + SPAWN_SECONDS,
		flags = 0,
		targetUserId = 0,
		moveX = x,
		moveZ = z,
		speed = def.speed,
		slowUntil = 0,
		stunUntil = 0,
		flashUntil = 0,
		damageTakenMult = 1,
		scriptedDrop = opts.scriptedDrop,
		harmless = opts.harmless == true,
		lastHitUserId = 0,
		aiData = {},
	}
	clampToFloor(record)
	record.moveX, record.moveZ = record.x, record.z

	local h = newHistory()
	pushHistory(h, os.clock(), record.x, record.z)
	histories[id] = h
	byId[id] = record
	table.insert(living, record)

	if elite then
		StateEvents.broadcast(Protocol.StateEvent.EliteSpawned, {
			id = id,
			-- Display name (the client shows it as text); the id is for code and saves.
			modifier = Enemies.Elite.Modifiers[variant].name,
			modifierId = Enemies.Elite.Modifiers[variant].id,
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

---------------------------------------------------------------------------------------------
-- Movement (20 Hz)

local function separate(r: Record, dt: number)
	local def = enemyDef(r.key)
	local sep = if def and def.separation then def.separation else r.radius * 2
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

local function moveStep(realDt: number)
	local dt = realDt * timeScale
	local now = os.clock()
	if dt > 0 then
		for _, r in living do
			local stunned = r.stunUntil > simClock
			if not stunned and MOBILE_STATES[r.state] then
				local dx, dz = r.moveX - r.x, r.moveZ - r.z
				local ux, uz, dist = Shapes2D.normalize(dx, dz)
				if dist > ARRIVE_EPSILON then
					local speed = r.speed
					if r.slowUntil > simClock then
						speed *= Combat.Status.slowMult
					end
					local step = math.min(dist, speed * dt)
					r.x += ux * step
					r.z += uz * step
					r.yaw = Shapes2D.yawFromDir(ux, uz)
				end
			end
			-- Bosses are never shoved by their adds; everyone else keeps a little personal space.
			if not r.boss then
				separate(r, dt)
			end
			clampToFloor(r)
		end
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
	if r.slowUntil > simClock then
		f += Flag.Slowed
	end
	if r.stunUntil > simClock then
		f += Flag.Stunned
	end
	if invulnerable[r] then
		f += Flag.Invulnerable
	end
	if r.flashUntil > now then
		f += Flag.HitFlash
	end
	if r.targetUserId ~= 0 and r.state >= State.Notice and r.state <= State.Roar then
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

local function sendSnapshot(remote: UnreliableRemoteEvent)
	local now = os.clock()
	local count = 0
	for _, r in living do
		count += 1
		fillEntity(count, r, now)
	end
	for _, r in dying do
		count += 1
		fillEntity(count, r, now)
	end
	snapshotSeq = (snapshotSeq + 1) % 65536
	-- An empty snapshot is still sent: it tells clients that every model can go back to its pool.
	local chunks =
		SnapshotCodec.encode(snapEntities, count, snapshotSeq, workspace:GetServerTimeNow(), Budgets.MaxUnreliableBytes)
	if #Players:GetPlayers() > 0 then
		for _, chunk in chunks do
			remote:FireAllClients(chunk)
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
-- Lifecycle

function EntityService.Init(reg: Types.Registry)
	registry = reg
end

function EntityService.Start()
	local remote = Remotes.get().Snapshots
	local moveAcc, snapAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		-- The sim clock advances every frame (not every move step) so AI timers stay precise.
		simClock += dt * timeScale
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
			sendSnapshot(remote)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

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

function EntityService.applyDamage(record: Types.EnemyRecord, amount: number, attacker: Player?): boolean
	if record.state == State.Dead or byId[record.id] ~= record then
		return false
	end
	if invulnerable[record] or not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return false
	end
	record.hp -= math.floor(amount + 0.5)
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
	removeFromLiving(record)
	table.insert(dying, record)
	retire(record)
	StateEvents.broadcast(Protocol.StateEvent.EntityDied, {
		id = record.id,
		typeId = record.typeId,
		x = record.x,
		z = record.z,
		elite = record.elite,
	})
	local killer = attacker or playerByUserId(record.lastHitUserId)
	fire(diedListeners, record, killer)
	fire(despawnedListeners, record, true)
	return true
end

function EntityService.knockback(record: Types.EnemyRecord, dirX: number, dirZ: number, studs: number)
	if record.state == State.Dead or record.boss then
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
	record.stunUntil = math.max(record.stunUntil, simClock + seconds)
	record.state = State.Stunned
	record.stateUntil = record.stunUntil
end

function EntityService.slow(record: Types.EnemyRecord, seconds: number)
	if record.state == State.Dead or not Shapes2D.isFiniteNumber(seconds) then
		return
	end
	record.slowUntil = math.max(record.slowUntil, simClock + seconds)
end

function EntityService.setInvulnerable(record: Types.EnemyRecord, on: boolean)
	if on and byId[record.id] == record then
		invulnerable[record] = true
	else
		invulnerable[record] = nil
	end
end

-- Extra (not in the contract): read the flag set above.
function EntityService.isInvulnerable(record: Types.EnemyRecord): boolean
	return invulnerable[record] == true
end

-- Extra (not in the contract): applyDamage never takes Health below `hp` (nil clears).
-- AIService uses it so a big hit cannot skip the boss's phase-2 roar.
function EntityService.setHpFloor(record: Types.EnemyRecord, hp: number?)
	if hp == nil then
		hpFloors[record] = nil
	else
		hpFloors[record] = hp
	end
end

function EntityService.despawn(record: Types.EnemyRecord)
	if byId[record.id] ~= record or record.state == State.Dead then
		return
	end
	removeFromLiving(record)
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

function EntityService.setTimeScale(scale: number)
	if not Shapes2D.isFiniteNumber(scale) then
		return
	end
	scale = math.clamp(scale, 0, 1)
	if scale == timeScale then
		return
	end
	timeScale = scale
	StateEvents.broadcast(Protocol.StateEvent.TimeScale, { scale = scale })
end

function EntityService.getTimeScale(): number
	return timeScale
end

function EntityService.simTime(): number
	return simClock
end

function EntityService.onSpawned(fn: (Types.EnemyRecord) -> ()): () -> ()
	return addListener(spawnedListeners, function(r: Record, _: any)
		fn(r)
	end)
end

function EntityService.onDied(fn: (Types.EnemyRecord, Player?) -> ()): () -> ()
	return addListener(diedListeners, fn)
end

-- Extra (not in the contract): fires for every record that leaves the world, killed or not
-- (killed = true after onDied). AIService uses it to cancel telegraphs and end boss fights.
function EntityService.onDespawned(fn: (Types.EnemyRecord, boolean) -> ()): () -> ()
	return addListener(despawnedListeners, fn)
end

return EntityService
