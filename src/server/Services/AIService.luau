--!strict
-- Enemy brains (01 §11, §13; 05 §2). Simple server-side state machines at 10 Hz, staggered so
-- 40 enemies never think in the same frame:
--   Spawning -> Idle -> Notice -> Approach -> Telegraph -> Attack -> Recover -> Approach ...
-- Every damaging attack is announced with a red Telegraph StateEvent at wind-up start (>= 0.5 s
-- of sim time, boss >= 1 s), then resolved with 2D shape tests against hero positions.
-- Also runs the Old Crackshell script (2 attacks, phase 2 at 50%, prologue assist) and the
-- guided dodge lesson (slow motion until the player rolls).
--
-- All AI timers use EntityService.simTime(), so the prologue time scale slows (or pauses)
-- enemies and telegraphs together; clients scale the telegraph fill with the TimeScale event.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Enemies = require(Shared.Config.Enemies)
local Budgets = require(Shared.Config.Budgets)
local Zones = require(Shared.Config.Zones)
local Damage = require(Shared.Logic.Damage)
local Shapes2D = require(Shared.Logic.Shapes2D)

local AiConfig = Enemies.AI
local PLAYER_RADIUS = AiConfig.playerRadius
local NOTICE_SECONDS = AiConfig.noticeSeconds
local ATTACK_SECONDS = AiConfig.attackSeconds
local MIN_TELEGRAPH = AiConfig.minTelegraph
local MIN_BOSS_TELEGRAPH = AiConfig.minBossTelegraph
local LEASH_MULT = AiConfig.leashMult
local ADD_RING_RADIUS = AiConfig.addRingRadius
local STAND_FRACTION = AiConfig.standFraction

local THINK_INTERVAL = 1 / Budgets.AiHz

local State = Protocol.EntityState
local Shape = Protocol.TelegraphShape
local Crackshell = Enemies.crackshell

type Record = Types.EnemyRecord
type CombatState = Types.PlayerCombatState

type Telegraph = {
	tid: number,
	record: Record,
	shape: number,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	radius: number,
	halfAngle: number,
	resolveAt: number, -- sim time
	followUntil: number, -- sim time; > 0 = tracks followUserId until then
	followUserId: number,
	damage: number,
	recover: number,
	attackName: string?, -- boss attacks remember which one ran
	harmlessOnly: boolean, -- scripted lesson: resolved by the lesson coroutine, never here
}

type PhaseFn = (Record, number) -> ()

local AIService = {}

local registry: Types.Registry
local telegraphs: { Telegraph } = {}
local nextTid = 0
local phaseListeners: { PhaseFn } = {}
local rng = Random.new()

-- Per-frame cache of hero candidates (alive, combat enabled) with their room.
local candStates: { CombatState } = {}
local candRooms: { string } = {}
local candCount = 0
local candFrame = -1
local frame = 0

---------------------------------------------------------------------------------------------
-- Peers

local function entity(): any
	return registry.Services.EntityService
end

local function combat(): any
	return registry.Services.CombatService
end

local function sim(): number
	return entity().simTime()
end

local function geometryRoom(roomId: string): string
	if roomId == Zones.ArenaReplay.id then
		return Zones.ArenaReplay.room
	end
	return roomId
end

local function refreshCandidates()
	if candFrame == frame then
		return
	end
	candFrame = frame
	candCount = 0
	local Combat = combat()
	if Combat == nil or Combat.getPlayerStates == nil then
		return
	end
	local Zone = registry.Services.ZoneService
	for _, ps in Combat.getPlayerStates() do
		if ps.alive and ps.combatEnabled and ps.player.Parent == Players then
			local room = ""
			if Zone and Zone.getPlayerRoom then
				local ok, r = pcall(Zone.getPlayerRoom, ps.player)
				if ok and type(r) == "string" then
					room = geometryRoom(r)
				end
			end
			candCount += 1
			candStates[candCount] = ps
			candRooms[candCount] = room
		end
	end
end

-- Same room, or the room is unknown (ZoneService missing): then distance alone decides.
local function sameRoom(i: number, r: Record): boolean
	local room = candRooms[i]
	return room == "" or room == geometryRoom(r.roomId)
end

-- Index into the candidate cache (0 = not a valid target right now).
local function candidateIndex(userId: number): number
	refreshCandidates()
	for i = 1, candCount do
		if candStates[i].userId == userId then
			return i
		end
	end
	return 0
end

local function findCandidate(userId: number): CombatState?
	local i = candidateIndex(userId)
	return if i > 0 then candStates[i] else nil
end

-- Nearest hero in the same room within `range` (edge to edge). Returns state and center distance.
local function nearestTarget(r: Record, range: number): (CombatState?, number)
	refreshCandidates()
	local best: CombatState? = nil
	local bestD = math.huge
	for i = 1, candCount do
		if sameRoom(i, r) then
			local ps = candStates[i]
			local d = math.sqrt(Shapes2D.distSq(r.x, r.z, ps.x, ps.z))
			if d - r.radius - PLAYER_RADIUS <= range and d < bestD then
				best, bestD = ps, d
			end
		end
	end
	return best, bestD
end

-- Keeps the current target while it is valid and within the leash; otherwise picks the nearest.
local function currentTarget(r: Record, noticeRange: number): (CombatState?, number)
	if r.targetUserId ~= 0 then
		local i = candidateIndex(r.targetUserId)
		if i > 0 and sameRoom(i, r) then
			local ps = candStates[i]
			local d = math.sqrt(Shapes2D.distSq(r.x, r.z, ps.x, ps.z))
			if d - r.radius <= noticeRange * LEASH_MULT then
				return ps, d
			end
		end
	end
	return nearestTarget(r, noticeRange)
end

---------------------------------------------------------------------------------------------
-- Telegraphs

local function newTid(): number
	nextTid = nextTid % 4294967295 + 1
	return nextTid
end

local function broadcastTelegraph(t: Telegraph, duration: number, length: number, followFor: number?)
	StateEvents.broadcast(Protocol.StateEvent.Telegraph, {
		tid = t.tid,
		entityId = t.record.id,
		shape = t.shape,
		x = t.x,
		z = t.z,
		dirX = t.dirX,
		dirZ = t.dirZ,
		radius = t.radius,
		halfAngle = t.halfAngle, -- radians (Shapes2D convention)
		length = length,
		width = 0,
		duration = duration, -- sim seconds; clients divide by the TimeScale
		followUserId = if t.followUserId ~= 0 then t.followUserId else nil,
		followFor = followFor, -- extra: sim seconds the circle tracks followUserId, then locks
	})
end

local function endTelegraph(t: Telegraph, hit: boolean)
	StateEvents.broadcast(Protocol.StateEvent.TelegraphEnd, { tid = t.tid, hit = hit })
	if t.record.aiData.tid == t.tid then
		t.record.aiData.tid = nil
	end
end

local function cancelTelegraphsFor(r: Record)
	for i = #telegraphs, 1, -1 do
		local t = telegraphs[i]
		if t.record == r then
			table.remove(telegraphs, i)
			endTelegraph(t, false)
		end
	end
end

local function covers(t: Telegraph, px: number, pz: number): boolean
	if t.shape == Shape.Cone then
		return Shapes2D.arcHits(t.x, t.z, t.dirX, t.dirZ, t.radius, t.halfAngle, px, pz, PLAYER_RADIUS)
	end
	return Shapes2D.circleHits(t.x, t.z, t.radius, px, pz, PLAYER_RADIUS)
end

local function enterState(r: Record, state: number, seconds: number)
	r.state = state
	r.stateUntil = sim() + seconds
end

local function resolveTelegraph(t: Telegraph)
	local r = t.record
	local hit = false
	refreshCandidates()
	local Combat = combat()
	for i = 1, candCount do
		local ps = candStates[i]
		if sameRoom(i, r) and covers(t, ps.x, ps.z) then
			-- Harmless sources show as a hit but never deal damage (damagePlayer is not called).
			if r.harmless or (Combat and Combat.damagePlayer(ps.player, t.damage, r)) then
				hit = true
			end
		end
	end
	endTelegraph(t, hit)
	if r.state == State.Telegraph then
		enterState(r, State.Attack, ATTACK_SECONDS)
		r.aiData.recover = t.recover
	end
	if r.boss then
		local gap = Crackshell.attackGap * (r.aiData.gapMult or 1)
		r.aiData.nextAttackAt = sim() + ATTACK_SECONDS + t.recover + gap
		r.aiData.lastAttack = t.attackName
	end
end

local function updateTelegraphs(now: number)
	local i = 1
	while i <= #telegraphs do
		local t = telegraphs[i]
		if t.followUntil > 0 and now < t.followUntil then
			local ps = findCandidate(t.followUserId)
			if ps then
				t.x, t.z = ps.x, ps.z
			end
			i += 1
		elseif not t.harmlessOnly and now >= t.resolveAt then
			table.remove(telegraphs, i)
			resolveTelegraph(t)
		else
			if t.followUntil > 0 then
				t.followUntil = 0 -- locked in place from now on
			end
			i += 1
		end
	end
end

local function startTelegraph(
	r: Record,
	shape: number,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	radius: number,
	halfAngle: number,
	duration: number,
	damage: number,
	recover: number
): Telegraph
	local now = sim()
	local t: Telegraph = {
		tid = newTid(),
		record = r,
		shape = shape,
		x = x,
		z = z,
		dirX = dirX,
		dirZ = dirZ,
		radius = radius,
		halfAngle = halfAngle,
		resolveAt = now + duration,
		followUntil = 0,
		followUserId = 0,
		damage = damage,
		recover = recover,
		attackName = nil,
		harmlessOnly = false,
	}
	table.insert(telegraphs, t)
	r.aiData.tid = t.tid
	enterState(r, State.Telegraph, duration)
	return t
end

---------------------------------------------------------------------------------------------
-- Regular enemies (Swarmer, Brute, Elites of both)

local function eliteScale(r: Record): number
	if not r.elite then
		return 1
	end
	local mod = Enemies.Elite.Modifiers[r.variant]
	return if mod then mod.scale else 1
end

local function face(r: Record, x: number, z: number)
	local dx, dz, len = Shapes2D.normalize(x - r.x, z - r.z)
	if len > 0 then
		r.yaw = Shapes2D.yawFromDir(dx, dz)
	end
end

local function holdPosition(r: Record)
	r.moveX, r.moveZ = r.x, r.z
end

-- Steers to a point `standOff` studs from the target on the enemy's side of it.
local function approach(r: Record, ps: CombatState, dist: number, standOff: number)
	if dist <= standOff then
		holdPosition(r)
		face(r, ps.x, ps.z)
		return
	end
	local ux, uz = Shapes2D.normalize(r.x - ps.x, r.z - ps.z)
	r.moveX = ps.x + ux * standOff
	r.moveZ = ps.z + uz * standOff
end

local function startMeleeAttack(r: Record, def: any, ps: CombatState)
	local atk = def.attack
	local scale = eliteScale(r)
	local dirX, dirZ, len = Shapes2D.normalize(ps.x - r.x, ps.z - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local radius = atk.radius * scale
	local cx, cz
	if def.archetype == "Brute" then
		-- Overhead smash: the red circle grows under the target and stays there.
		cx, cz = ps.x, ps.z
	else
		-- Bite: a small circle just in front of the mouth.
		local reach = r.radius + radius * 0.5
		cx, cz = r.x + dirX * reach, r.z + dirZ * reach
	end
	local duration = math.max(atk.telegraph, MIN_TELEGRAPH)
	local damage = Damage.enemyDamage(atk.damage, r.level, Enemies.DamagePerLevel)
	local t = startTelegraph(r, Shape.Circle, cx, cz, dirX, dirZ, radius, 0, duration, damage, atk.recover)
	broadcastTelegraph(t, duration, 0, nil)
	r.aiData.nextAttackAt = sim() + duration + atk.cooldown
end

local function thinkRegular(r: Record, def: any, now: number)
	local state = r.state
	if state == State.Telegraph then
		return -- resolved by updateTelegraphs
	elseif state == State.Attack then
		if now >= r.stateUntil then
			enterState(r, State.Recover, r.aiData.recover or def.attack.recover)
		end
		return
	elseif state == State.Recover or state == State.Notice then
		if now < r.stateUntil then
			return
		end
		r.state = State.Approach
	end

	if r.state == State.Idle then
		local ps = nearestTarget(r, def.noticeRange)
		if ps == nil then
			r.targetUserId = 0
			holdPosition(r)
			return
		end
		r.targetUserId = ps.userId
		face(r, ps.x, ps.z)
		holdPosition(r)
		enterState(r, State.Notice, NOTICE_SECONDS)
		return
	end

	-- Approach
	local ps, dist = currentTarget(r, def.noticeRange)
	if ps == nil then
		r.targetUserId = 0
		r.state = State.Idle
		holdPosition(r)
		return
	end
	r.targetUserId = ps.userId
	local atk = def.attack
	local reach = r.radius + PLAYER_RADIUS + atk.range * eliteScale(r)
	if dist <= reach and now >= (r.aiData.nextAttackAt or 0) then
		startMeleeAttack(r, def, ps)
		return
	end
	approach(r, ps, dist, r.radius + PLAYER_RADIUS + atk.range * STAND_FRACTION)
end

---------------------------------------------------------------------------------------------
-- Old Crackshell

local function fireBossPhase(r: Record, phase: number)
	for _, fn in table.clone(phaseListeners) do
		xpcall(fn, function(err: unknown)
			warn("[AIService] onBossPhase listener error:", err)
		end, r, phase)
	end
end

local function startRoar(r: Record)
	local Entity = entity()
	local p2 = Crackshell.Phase2
	cancelTelegraphsFor(r)
	r.aiData.phase = 2
	r.aiData.gapMult = p2.attackGapMult
	r.speed = Crackshell.speed * p2.speedMult
	holdPosition(r)
	enterState(r, State.Roar, p2.roar)
	Entity.setHpFloor(r, nil) -- the roar's invulnerability protects it from here
	Entity.setInvulnerable(r, true)

	local Combat = combat()
	if Combat and Combat.dropOrbs then
		Combat.dropOrbs(r.x, r.z, p2.orbs, nil)
	end
	local count = p2.adds.count
	for i = 1, count do
		local a = (i - 1) / count * 2 * math.pi
		Entity.spawn(p2.adds.enemy, r.x + math.cos(a) * ADD_RING_RADIUS, r.z + math.sin(a) * ADD_RING_RADIUS, {
			roomId = r.roomId,
		})
	end
	StateEvents.broadcast(Protocol.StateEvent.BossPhase, { entityId = r.id, phase = 2 })
	fireBossPhase(r, 2)
end

local function startClawSweep(r: Record, ps: CombatState)
	local atk = Crackshell.attacks.ClawSweep
	local dirX, dirZ, len = Shapes2D.normalize(ps.x - r.x, ps.z - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local duration = math.max(atk.telegraph, MIN_BOSS_TELEGRAPH)
	local t = startTelegraph(
		r,
		Shape.Cone,
		r.x,
		r.z,
		dirX,
		dirZ,
		atk.range,
		math.rad(atk.halfAngleDeg),
		duration,
		atk.damage, -- fixedStats boss: no level scaling
		atk.recover
	)
	t.attackName = "ClawSweep"
	broadcastTelegraph(t, duration, atk.range, nil)
end

local function startShellDrop(r: Record, ps: CombatState)
	local atk = Crackshell.attacks.ShellDrop
	face(r, ps.x, ps.z)
	holdPosition(r)
	local duration = math.max(atk.follow + atk.lock, MIN_BOSS_TELEGRAPH)
	local t = startTelegraph(r, Shape.Circle, ps.x, ps.z, 0, 0, atk.radius, 0, duration, atk.damage, atk.recover)
	t.attackName = "ShellDrop"
	t.followUserId = ps.userId
	t.followUntil = sim() + atk.follow
	broadcastTelegraph(t, duration, 0, atk.follow)
end

local function thinkBoss(r: Record, now: number)
	local ai = r.aiData
	if not ai.started then
		holdPosition(r)
		return
	end
	if ai.phase == 1 and r.hp <= r.maxHp * Crackshell.phases[2] and r.state ~= State.Telegraph then
		startRoar(r)
		return
	end

	local state = r.state
	if state == State.Roar then
		if now < r.stateUntil then
			return
		end
		entity().setInvulnerable(r, false)
		r.state = State.Approach
	elseif state == State.Telegraph then
		return
	elseif state == State.Attack then
		if now >= r.stateUntil then
			enterState(r, State.Recover, ai.recover or 0)
		end
		return
	elseif state == State.Recover then
		if now < r.stateUntil then
			return -- the "tired" opening after Shell Drop
		end
		r.state = State.Approach
	elseif state == State.Idle or state == State.Notice then
		r.state = State.Approach
	end

	local ps, dist = currentTarget(r, Crackshell.noticeRange)
	if ps == nil then
		r.targetUserId = 0
		holdPosition(r)
		return
	end
	r.targetUserId = ps.userId
	local claw = Crackshell.attacks.ClawSweep
	local clawReach = claw.range + PLAYER_RADIUS
	if now >= (ai.nextAttackAt or 0) then
		-- Alternate so the fight always shows both lessons; Shell Drop also covers long range.
		if dist <= clawReach and (ai.lastAttack ~= "ClawSweep" or rng:NextNumber() < 0.35) then
			startClawSweep(r, ps)
		else
			startShellDrop(r, ps)
		end
		return
	end
	approach(r, ps, dist, clawReach * STAND_FRACTION)
end

---------------------------------------------------------------------------------------------
-- Tick

local function think(r: Record, now: number)
	local ai = r.aiData
	if ai.scripted then
		return
	end
	if r.stunUntil > now then
		-- A stun interrupts the wind-up: that is the reward for stunning.
		if ai.tid then
			cancelTelegraphsFor(r)
		end
		r.state = State.Stunned
		holdPosition(r)
		return
	end
	if r.state == State.Stunned then
		r.state = if r.boss then State.Approach else State.Idle
	elseif r.state == State.Spawning then
		if now < r.stateUntil then
			return
		end
		r.state = State.Idle
	end
	if r.boss then
		thinkBoss(r, now)
		return
	end
	local def = (Enemies :: any)[r.key]
	if def and def.attack then
		thinkRegular(r, def, now)
	end
end

local function onHeartbeat()
	frame += 1
	local Entity = entity()
	if Entity == nil then
		return
	end
	local now = Entity.simTime()
	if #telegraphs > 0 then
		updateTelegraphs(now)
	end
	-- A paused world (dodge lesson with slow motion off) does not think at all.
	if Entity.getTimeScale() <= 0 then
		return
	end
	local clock = os.clock()
	for _, r in Entity.getAll() do
		local ai = r.aiData
		local due = ai.nextThink
		if due == nil then
			-- Random phase spreads thinks across frames.
			ai.nextThink = clock + rng:NextNumber() * THINK_INTERVAL
		elseif clock >= due then
			ai.nextThink = due + THINK_INTERVAL
			if ai.nextThink < clock then
				ai.nextThink = clock + THINK_INTERVAL
			end
			think(r, now)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Despawns (the prologue boss assist lives in ZoneService, which knows the mode)

local function onDespawned(r: Record, killed: boolean)
	cancelTelegraphsFor(r)
	if r.boss and r.aiData.started and not r.aiData.ended then
		r.aiData.ended = true
		StateEvents.broadcast(Protocol.StateEvent.BossEnd, { entityId = r.id, defeated = killed })
	end
end

---------------------------------------------------------------------------------------------
-- Dodge lesson

local function lessonValid(r: Record, player: Player): boolean
	if entity().get(r.id) ~= r or player.Parent ~= Players then
		return false
	end
	local ps = combat().getPlayerState(player)
	return ps ~= nil and ps.alive
end

local function waitSim(r: Record, player: Player, untilSim: number)
	while sim() < untilSim and lessonValid(r, player) do
		task.wait()
	end
end

local function slowMotionScale(player: Player): number
	local lesson = Zones.Prologue.DodgeLesson
	local Data = registry.Services.DataService
	local profile = if Data and Data.getProfile then Data.getProfile(player) else nil
	if profile and profile.settings and profile.settings.slowMotion == false then
		return 0 -- "slow motion off": the lesson pauses instead
	end
	return lesson.timeScale
end

local function runDodgeLesson(r: Record, player: Player): boolean
	local Entity = entity()
	local lesson = Zones.Prologue.DodgeLesson
	local atk = Enemies.brute.attack
	local dodgedNow = false
	local off = combat().onDodge(function(p: Player, _perfect: boolean)
		if p == player then
			dodgedNow = true
		end
	end)

	local success = false
	local err: unknown = nil
	local ok = xpcall(function()
		-- Let the Brute finish rising out of the sand first.
		if r.state == State.Spawning then
			waitSim(r, player, r.stateUntil)
		end
		for _ = 1, 1 + lesson.repeatOnFail do
			if not lessonValid(r, player) then
				return
			end
			local ps = combat().getPlayerState(player)
			face(r, ps.x, ps.z)
			holdPosition(r)
			-- Long enough that the fill only completes when the slow-motion window runs out.
			local duration = math.max(atk.telegraph, lesson.maxSlowSeconds * lesson.timeScale)
			local dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
			local t = startTelegraph(r, Shape.Circle, ps.x, ps.z, dirX, dirZ, atk.radius, 0, duration, 0, atk.recover)
			t.harmlessOnly = true
			broadcastTelegraph(t, duration, 0, nil)

			dodgedNow = false
			Entity.setTimeScale(slowMotionScale(player))
			local started = os.clock()
			while not dodgedNow and os.clock() - started < lesson.maxSlowSeconds and lessonValid(r, player) do
				task.wait()
			end
			Entity.setTimeScale(1)

			if dodgedNow then
				-- Time snaps back; the slam lands on empty sand at normal speed.
				waitSim(r, player, t.resolveAt)
				local i = table.find(telegraphs, t)
				if i == nil then
					return -- cancelled (Brute gone or player left)
				end
				table.remove(telegraphs, i)
				endTelegraph(t, false)
				enterState(r, State.Attack, ATTACK_SECONDS)
				Entity.stun(r, lesson.stunAfter)
				success = true
				return
			end

			-- Not dodged in time: the circle fades without damage and repeats once.
			local i = table.find(telegraphs, t)
			if i == nil then
				return
			end
			table.remove(telegraphs, i)
			local now = combat().getPlayerState(player)
			endTelegraph(t, now ~= nil and covers(t, now.x, now.z))
			enterState(r, State.Recover, atk.recover)
			waitSim(r, player, r.stateUntil)
		end
	end, function(e: unknown)
		err = e
	end)
	off()
	Entity.setTimeScale(1)
	if not ok then
		warn("[AIService] dodge lesson failed:", err)
	end
	return success
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function AIService.Init(reg: Types.Registry)
	registry = reg
end

function AIService.Start()
	local Entity = entity()
	if Entity == nil then
		warn("[AIService] EntityService missing; enemies will not think")
		return
	end
	Entity.onDespawned(onDespawned)
	RunService.Heartbeat:Connect(onHeartbeat)
end

---------------------------------------------------------------------------------------------
-- Public API

function AIService.startBoss(record: Types.EnemyRecord)
	local ai = record.aiData
	if ai.started or not record.boss then
		return
	end
	ai.started = true
	ai.phase = 1
	ai.gapMult = 1
	-- The name card plays first; the first attack waits for it.
	ai.nextAttackAt = sim() + Zones.Prologue.BossNameCardSeconds
	-- A single huge hit must not skip the phase-2 roar.
	entity().setHpFloor(record, math.ceil(record.maxHp * Crackshell.phases[2]))
	StateEvents.broadcast(Protocol.StateEvent.BossStart, {
		entityId = record.id,
		name = Crackshell.name,
		maxHp = record.maxHp,
		phases = table.clone(Crackshell.phases),
	})
end

function AIService.scriptDodgeLesson(record: Types.EnemyRecord, player: Player, onDone: (boolean) -> ())
	local ai = record.aiData
	if ai.scripted then
		return
	end
	ai.scripted = true
	cancelTelegraphsFor(record)
	task.spawn(function()
		local dodged = runDodgeLesson(record, player)
		ai.scripted = false
		xpcall(onDone, function(err: unknown)
			warn("[AIService] dodge lesson onDone error:", err)
		end, dodged)
	end)
end

function AIService.onBossPhase(fn: (Types.EnemyRecord, number) -> ()): () -> ()
	table.insert(phaseListeners, fn)
	return function()
		local i = table.find(phaseListeners, fn)
		if i then
			table.remove(phaseListeners, i)
		end
	end
end

-- Extra (not in the contract): real seconds until the soonest pending enemy hit that would
-- land on this hero (math.huge if none). CombatService uses it for the cosmetic perfect dodge.
function AIService.secondsUntilHit(player: Player): number
	local Entity = entity()
	local Combat = combat()
	if Entity == nil or Combat == nil then
		return math.huge
	end
	local ps = Combat.getPlayerState(player)
	if ps == nil then
		return math.huge
	end
	local scale = Entity.getTimeScale()
	if scale <= 0 then
		return math.huge
	end
	local now = Entity.simTime()
	local best = math.huge
	for _, t in telegraphs do
		if not t.harmlessOnly and (t.followUserId == ps.userId or covers(t, ps.x, ps.z)) then
			best = math.min(best, (t.resolveAt - now) / scale)
		end
	end
	return math.max(0, best)
end

return AIService
