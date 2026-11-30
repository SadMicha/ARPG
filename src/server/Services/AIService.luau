--!strict
-- Enemy and summon brains (01 §11, §13; 02 §7.3; 04 §3-§4; 05 §2). Simple server-side state
-- machines at 10 Hz, staggered so 40 enemies never think in the same frame:
--   Spawning -> Idle -> Notice -> Approach -> Telegraph -> Attack -> Recover -> Approach ...
-- The 7 archetypes (Swarmer, Brute, Shooter, Charger, Bomber, Support, Spawner) share this
-- machine; only the attack differs. Every damaging attack is announced with a red Telegraph
-- StateEvent at wind-up start (>= 0.5 s of sim time, bosses >= 1 s), then resolved with 2D shape
-- tests against hero (and summon) positions. Charges and bolts are resolved along their path
-- while they travel, so a hero who steps out of the lane is never hit.
--
-- Bosses: Old Crackshell (prologue script: 2 attacks, phase 2 at 50%, assist), the mini-bosses
-- Bristleback and Puffcap Mother (3 attacks, one phase, one modifier) and Old Thornhorn (3 phases,
-- one new attack per phase, the crystal-rock Charge -> Dizzy gimmick). Summons: Gizmo follows and
-- bites (Mega Gizmo stomps), turrets shoot the nearest enemy, Anvil Wall just taunts.
--
-- All AI timers use EntityService.simTime(roomId) (the record's own room clock), so the prologue
-- time scale slows (or pauses) that room's enemies and telegraphs together and nothing else;
-- clients in that room scale the telegraph fill with the TimeScale event.
--
-- Beta: Coralcrest skins reuse the 7 brains (per-key Config only); Sir Pinchington / Grand Puffer
-- are data-driven mini-bosses; Queen Clatterclaw's TideRise floods the arena except the sandbars
-- (ZoneService tells us the live sandbar circles, AIService.setSandbars); Crack Keepers enrage after
-- Climb.KeeperEnrageSeconds; Prism Climb records hit harder by their floor (record.damageMult) and,
-- with the Popcorn Twist, leave a telegraphed red pop where they die.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Enemies = require(Shared.Config.Enemies)
local Summons = require(Shared.Config.Summons)
local Budgets = require(Shared.Config.Budgets)
local Zones = require(Shared.Config.Zones)
local Lumi = require(Shared.Config.Lumi)
local Climb = require(Shared.Config.Climb)
local Coralcrest = require(Shared.Config.Coralcrest)
local Damage = require(Shared.Logic.Damage)
local Shapes2D = require(Shared.Logic.Shapes2D)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local ProjectilePath = require(Shared.Logic.ProjectilePath)

local AiConfig = Enemies.AI
local PLAYER_RADIUS = AiConfig.playerRadius
local NOTICE_SECONDS = AiConfig.noticeSeconds
local ATTACK_SECONDS = AiConfig.attackSeconds
local MIN_TELEGRAPH = AiConfig.minTelegraph
local MIN_BOSS_TELEGRAPH = AiConfig.minBossTelegraph
local LEASH_MULT = AiConfig.leashMult
local ADD_RING_RADIUS = AiConfig.addRingRadius
local STAND_FRACTION = AiConfig.standFraction

-- Not in Config yet (reported as contract gaps).
local MAX_BOSS_ADDS = 10 -- 01 §13.7: max 10 adds alive per boss
local VOLLEY_LENGTH = 40 -- studs a Thorn Volley bolt flies (arena is 64 across)
local LINK_SECONDS = 4 -- how long the Support's gold beam stays on after shielding
local SHIELD_COOLDOWN_JITTER = 0.5 -- seconds of random spread so Supports never pulse in sync
local GIZMO_ENGAGE_RADIUS = 12 -- Gizmo leaves its owner's side for enemies this close to it
local ZAP_RANGE = 8 -- studs a Zap Turret shot jumps between enemies
local SUMMON_ATTACK_SECONDS = 0.2 -- the short "bite"/"shot" pose in snapshots
local RESET_DEBOUNCE = 1 -- resetBossPhase called twice for one wipe only resets once
local SPAWN_RING_EXTRA = 2 -- studs beyond a nest's radius where its critters appear
local RAIN_SPREAD = 1.5 -- × radius: extra circles of a multi-circle attack land this far apart
local BOLT_ORIGIN_OFFSET = 0.5 -- × radius in front of the shooter where its bolt starts
-- Boss volleys that are not plain enemy bolts (Config names the attack; the kind is a wire enum).
-- An attack (or archetype attack) may also name its kind in Config: `projectileKind = "Bubble"`.
local VOLLEY_KINDS: { [string]: number } = {
	ThornVolley = Protocol.ProjectileKind.ThornVolley,
	BubbleBarrage = Protocol.ProjectileKind.Bubble,
	SpikeRing = Protocol.ProjectileKind.Spike,
}

local THINK_INTERVAL = 1 / Budgets.AiHz
local SUMMON_ATTACK_CAP = Budgets.SummonAttacksPerSecond

local State = Protocol.EntityState
local Shape = Protocol.TelegraphShape
local SE = Protocol.StateEvent
local Crackshell = Enemies.crackshell

type Record = Types.EnemyRecord
type CombatState = Types.PlayerCombatState

type Telegraph = {
	tid: number,
	record: Record,
	roomId: string,
	shape: number,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	radius: number, -- circle/cone reach
	length: number, -- line length
	width: number, -- line half width
	halfAngle: number,
	resolveAt: number, -- sim time
	followUntil: number, -- sim time; > 0 = tracks followUserId until then
	followUserId: number,
	damage: number,
	recover: number,
	attackName: string?, -- boss attacks remember which one ran
	harmlessOnly: boolean, -- scripted lesson: resolved by the lesson coroutine, never here
	action: string, -- "hit" | "pop" | "dash" | "bolt" | "spawn"
	primary: boolean, -- the one telegraph of an attack that moves the attacker's state on
	orphan: boolean, -- the attacker is already dead (Bomber death pop)
	silent: boolean, -- no red ground event (Spawner pulse)
	inverted: boolean, -- tide warning: the danger is everywhere EXCEPT this circle (a sandbar)
	atk: any, -- the attack's Config table (dash/bolt/spawn parameters)
}

-- Queen Clatterclaw's flood: after the warning, every tick hurts heroes off the sandbars.
type Flood = {
	record: Record,
	roomId: string,
	sandbars: { { number } },
	damage: number,
	nextTick: number, -- sim time
	endsAt: number, -- sim time
}

-- A charge in progress (Charger, Bristleback Rush, Thornhorn Charge).
type Dash = {
	record: Record,
	sx: number,
	sz: number,
	dirX: number,
	dirZ: number,
	length: number,
	speed: number,
	startAt: number,
	traveled: number,
	halfWidth: number,
	damage: number,
	hitUsers: { [number]: boolean },
	hitSummons: { [Record]: boolean },
	hitAny: boolean,
	atk: any,
}

-- An enemy bolt (Shooter, Thorn Volley): never streamed, checked along its path (§3.6).
type Bolt = {
	id: number,
	record: Record,
	roomId: string,
	sx: number,
	sz: number,
	dirX: number,
	dirZ: number,
	length: number,
	speed: number,
	startAt: number,
	traveled: number,
	halfWidth: number,
	damage: number,
	viewers: { Player },
}

-- A summon shot in flight (turrets): damage lands when the shot would arrive.
type Shot = { owner: Player, summon: Record, target: Record, at: number, coef: number }
type ShotEnd = { at: number, roomId: string, id: number, hit: boolean, viewers: { Player } }

type PhaseFn = (Record, number) -> ()
type DefeatedFn = (Record) -> ()

local AIService = {}

local registry: Types.Registry
local telegraphs: { Telegraph } = {}
local dashes: { Dash } = {}
local bolts: { Bolt } = {}
local shots: { Shot } = {}
local shotEnds: { ShotEnd } = {}
local floods: { Flood } = {}
-- Live sandbar circles per room, as ZoneService reports them (AIService.setSandbars).
local sandbarsByRoom: { [string]: { { number } } } = {}
local nextTid = 0
local phaseListeners: { PhaseFn } = {}
local defeatedListeners: { DefeatedFn } = {}
local rng = Random.new()

-- Per-frame cache of hero candidates (alive, combat enabled) with their room.
local candStates: { CombatState } = {}
local candRooms: { string } = {}
local candCount = 0
local candFrame = -1
local frame = 0

-- Reused scratch arrays.
local summonScratch: { Record } = {}
local enemyScratch: { Record } = {}
local pickScratch: { string } = {}
local roomPlayers: { CombatState } = {}

---------------------------------------------------------------------------------------------
-- Peers

local function entity(): any
	return registry.Services.EntityService
end

local function combat(): any
	return registry.Services.CombatService
end

-- Sim seconds in a room's own clock (time scale is per room, EntityService.setTimeScale).
local function sim(roomId: string?): number
	return entity().simTime(roomId)
end

local function geometryRoom(roomId: string): string
	if roomId == Zones.ArenaReplay.id then
		return Zones.ArenaReplay.room
	end
	return roomId
end

local function enemyDef(key: string): any
	local def = (Enemies :: any)[key]
	return if type(def) == "table" and def.typeId then def else nil
end

local function summonDef(kind: string?): any
	if kind == nil then
		return nil
	end
	local def = (Summons :: any)[kind]
	return if type(def) == "table" and def.typeId then def else nil
end

-- Run-scoped events go to the run's players only (Dev place, §3.4).
local function sendRoom(roomId: string, kind: number, payload: { [string]: any })
	local Entity = entity()
	if Entity and Entity.sendToRoom then
		Entity.sendToRoom(roomId, kind, payload)
	else
		StateEvents.broadcast(kind, payload)
	end
end

local function viewersOf(roomId: string): { Player }
	local Entity = entity()
	if Entity and Entity.audience then
		return Entity.audience(roomId)
	end
	return Players:GetPlayers()
end

local function playerRoom(player: Player): string
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getPlayerRoom then
		local ok, r = pcall(Zone.getPlayerRoom, player)
		if ok and type(r) == "string" then
			return r
		end
	end
	return ""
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
	for _, ps in Combat.getPlayerStates() do
		if ps.alive and ps.combatEnabled and ps.player.Parent == Players then
			candCount += 1
			candStates[candCount] = ps
			candRooms[candCount] = geometryRoom(playerRoom(ps.player))
		end
	end
end

-- Same room, or the room is unknown (ZoneService missing): then distance alone decides.
local function sameRoomIdx(i: number, roomId: string): boolean
	local room = candRooms[i]
	return room == "" or room == geometryRoom(roomId)
end

local function sameRoom(i: number, r: Record): boolean
	return sameRoomIdx(i, r.roomId)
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

-- Boss target-based attacks pick a random living player in the room (01 §13.10).
local function randomTarget(r: Record): CombatState?
	refreshCandidates()
	local n = 0
	for i = 1, candCount do
		if sameRoom(i, r) then
			n += 1
			roomPlayers[n] = candStates[i]
		end
	end
	if n == 0 then
		return nil
	end
	return roomPlayers[rng:NextInteger(1, n)]
end

-- A taunting summon (Anvil Wall, Gizmo with Bodyguard) within its taunt radius of the enemy.
local function tauntTarget(r: Record): Record?
	local Entity = entity()
	if Entity.getAllSummons == nil then
		return nil
	end
	local best: Record? = nil
	local bestD = math.huge
	for _, s in Entity.getAllSummons() do
		if s.roomId == r.roomId and not Entity.isInvulnerable(s) then
			local def = summonDef(s.summonKind)
			local taunts = s.aiData.taunt == true or (def ~= nil and def.taunt == true)
			if taunts then
				local radius = s.aiData.tauntRadius or (if def then def.tauntRadius else nil) or 0
				local d = Shapes2D.distSq(r.x, r.z, s.x, s.z)
				if d <= radius * radius and d < bestD then
					best, bestD = s, d
				end
			end
		end
	end
	return best
end

-- The point a regular enemy fights: a taunting summon first, else its player target.
-- Returns found, x, z, userId (0 = a summon), centre distance.
local function pickTarget(r: Record, noticeRange: number): (boolean, number, number, number, number)
	local s = tauntTarget(r)
	if s then
		return true, s.x, s.z, 0, math.sqrt(Shapes2D.distSq(r.x, r.z, s.x, s.z))
	end
	local ps, d = currentTarget(r, noticeRange)
	if ps then
		return true, ps.x, ps.z, ps.userId, d
	end
	return false, 0, 0, 0, 0
end

---------------------------------------------------------------------------------------------
-- Telegraphs

local function newTid(): number
	nextTid = nextTid % 4294967295 + 1
	return nextTid
end

local function broadcastTelegraph(t: Telegraph, duration: number, followFor: number?)
	if t.silent then
		return
	end
	sendRoom(t.roomId, SE.Telegraph, {
		tid = t.tid,
		entityId = t.record.id,
		shape = t.shape,
		x = t.x,
		z = t.z,
		dirX = t.dirX,
		dirZ = t.dirZ,
		radius = t.radius,
		halfAngle = t.halfAngle, -- radians (Shapes2D convention)
		length = t.length,
		width = t.width, -- line half width in studs (0 for circles and cones)
		duration = duration, -- sim seconds; clients divide by the TimeScale
		followUserId = if t.followUserId ~= 0 then t.followUserId else nil,
		followFor = followFor, -- sim seconds the circle tracks followUserId, then locks
		-- Extra (Beta): the Queen's tide. Clients draw the red fill everywhere except these circles.
		inverted = if t.inverted then true else nil,
		tide = if t.inverted then true else nil,
	})
end

local function endTelegraph(t: Telegraph, hit: boolean)
	if not t.silent then
		sendRoom(t.roomId, SE.TelegraphEnd, { tid = t.tid, hit = hit })
	end
	if t.record.aiData.tid == t.tid then
		t.record.aiData.tid = nil
	end
end

local function cancelTelegraphsFor(r: Record)
	for i = #telegraphs, 1, -1 do
		local t = telegraphs[i]
		if t.record == r and not t.orphan then
			table.remove(telegraphs, i)
			endTelegraph(t, false)
		end
	end
end

local function cancelDashesFor(r: Record)
	for i = #dashes, 1, -1 do
		if dashes[i].record == r then
			table.remove(dashes, i)
		end
	end
	r.aiData.dashing = nil
end

-- Does the telegraph's shape touch a circle at (px, pz) of radius pr?
local function covers(t: Telegraph, px: number, pz: number, pr: number): boolean
	if t.shape == Shape.Cone then
		return Shapes2D.arcHits(t.x, t.z, t.dirX, t.dirZ, t.radius, t.halfAngle, px, pz, pr)
	elseif t.shape == Shape.Line then
		local bx, bz = t.x + t.dirX * t.length, t.z + t.dirZ * t.length
		return Shapes2D.lineHits(t.x, t.z, bx, bz, t.width, px, pz, pr)
	end
	return Shapes2D.circleHits(t.x, t.z, t.radius, px, pz, pr)
end

local function enterState(r: Record, state: number, seconds: number)
	r.state = state
	r.stateUntil = sim(r.roomId) + seconds
end

-- Damages every hero and hittable summon the telegraph covers. Returns whether anything was hit.
local function strike(t: Telegraph): boolean
	local r = t.record
	local hit = false
	refreshCandidates()
	local Combat = combat()
	for i = 1, candCount do
		local ps = candStates[i]
		if sameRoomIdx(i, t.roomId) and covers(t, ps.x, ps.z, PLAYER_RADIUS) then
			-- Harmless sources show as a hit but never deal damage (damagePlayer is not called).
			if r.harmless or (Combat and Combat.damagePlayer(ps.player, t.damage, r)) then
				hit = true
			end
		end
	end
	local Entity = entity()
	if not r.harmless and Entity.querySummons and t.damage > 0 then
		-- Superset query, then the exact shape test (summons enemies can hit or that taunt).
		local reach = math.max(t.radius, t.length) + 4
		local n = Entity.querySummons(t.x, t.z, reach, summonScratch)
		for i = 1, n do
			local s = summonScratch[i]
			if s.roomId == t.roomId and covers(t, s.x, s.z, s.radius) then
				Entity.damageSummon(s, t.damage)
				hit = true
			end
		end
	end
	return hit
end

local function afterAttack(t: Telegraph)
	local r = t.record
	if not t.primary or t.orphan then
		return
	end
	if r.state == State.Telegraph then
		enterState(r, State.Attack, ATTACK_SECONDS)
		r.aiData.recover = t.recover
	end
	if r.boss then
		local def = enemyDef(r.key)
		local gap = (if def then def.attackGap else nil) or Crackshell.attackGap
		r.aiData.nextAttackAt = sim(r.roomId) + ATTACK_SECONDS + t.recover + gap * (r.aiData.gapMult or 1)
		r.aiData.lastAttack = t.attackName
	end
end

-- Forward declarations: resolving a telegraph can start a charge, fire a bolt or spawn critters.
local startDash: (r: Record, t: Telegraph) -> ()
local fireBolt: (
	r: Record,
	roomId: string,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	atk: any,
	length: number,
	damage: number,
	kind: number
) -> ()
local spawnAround: (r: Record, enemy: string, count: number, maxChildren: number) -> number
local startFlood: (r: Record, t: Telegraph) -> number
local boltKind: (atk: any, attackName: string?) -> number

local function resolveTelegraph(t: Telegraph)
	local r = t.record
	local action = t.action
	if action == "dash" then
		endTelegraph(t, false)
		if t.primary and entity().get(r.id) == r then
			startDash(r, t)
		end
		return
	elseif action == "bolt" then
		endTelegraph(t, false)
		if entity().get(r.id) == r then
			fireBolt(r, t.roomId, t.x, t.z, t.dirX, t.dirZ, t.atk, t.length, t.damage, boltKind(t.atk, t.attackName))
		end
		afterAttack(t)
		return
	elseif action == "tide" then
		endTelegraph(t, false)
		if t.primary and entity().get(r.id) == r then
			local ends = startFlood(r, t)
			afterAttack(t)
			-- No new attack while the water is up: the fight is "find a sandbar" for a moment.
			r.aiData.nextAttackAt = math.max(r.aiData.nextAttackAt or 0, ends)
		end
		return
	elseif action == "spawn" then
		endTelegraph(t, false)
		local atk = t.atk
		if entity().get(r.id) == r and atk then
			local maxChildren = atk.maxAlive or (if r.boss then MAX_BOSS_ADDS else atk.count or 1)
			spawnAround(r, atk.enemy, atk.count or 1, maxChildren)
		end
		afterAttack(t)
		return
	end
	local hit = strike(t)
	endTelegraph(t, hit)
	if action == "pop" and not t.orphan then
		-- The Bomber dies in its own blast (no killer credit beyond who hit it last).
		local Entity = entity()
		if Entity.get(r.id) == r then
			r.aiData.popped = true
			Entity.setHpFloor(r, nil)
			Entity.applyDamage(r, r.hp + Entity.getShield(r) + 1, nil)
		end
		return
	end
	afterAttack(t)
end

local function updateTelegraphs()
	local i = 1
	while i <= #telegraphs do
		local t = telegraphs[i]
		local now = sim(t.roomId)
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

local function newTelegraph(
	r: Record,
	shape: number,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	duration: number,
	damage: number,
	recover: number
): Telegraph
	local t: Telegraph = {
		tid = newTid(),
		record = r,
		roomId = r.roomId,
		shape = shape,
		x = x,
		z = z,
		dirX = dirX,
		dirZ = dirZ,
		radius = 0,
		length = 0,
		width = 0,
		halfAngle = 0,
		resolveAt = sim(r.roomId) + duration,
		followUntil = 0,
		followUserId = 0,
		damage = damage,
		recover = recover,
		attackName = nil,
		harmlessOnly = false,
		action = "hit",
		primary = true,
		orphan = false,
		silent = false,
		inverted = false,
		atk = nil,
	}
	table.insert(telegraphs, t)
	return t
end

-- The primary telegraph of an attack also puts the attacker into its wind-up.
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
	local t = newTelegraph(r, shape, x, z, dirX, dirZ, duration, damage, recover)
	t.radius = radius
	t.halfAngle = halfAngle
	r.aiData.tid = t.tid
	enterState(r, State.Telegraph, duration)
	return t
end

---------------------------------------------------------------------------------------------
-- Charges and bolts

local function rocksFor(r: Record): { { number } }
	local cached = r.aiData.rocks
	if type(cached) == "table" and #cached > 0 then
		return cached
	end
	local rocks: { { number } } = {}
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getCrystalRocks then
		local ok, list = pcall(Zone.getCrystalRocks, r.roomId)
		if ok and type(list) == "table" then
			rocks = list
		end
	end
	if #rocks == 0 then
		-- Fallback while ZoneService.getCrystalRocks is missing: the builder knows the run slot.
		local slot = tonumber(string.match(r.roomId, "^(%d+):") or "")
		local Builder = registry.Services.GlimmerwoodBuilder
		if slot and Builder and Builder.getCrystalRocks then
			local ok, list = pcall(Builder.getCrystalRocks, slot)
			if ok and type(list) == "table" then
				rocks = list
			end
		end
	end
	r.aiData.rocks = rocks
	return rocks
end

local function nearRock(r: Record, x: number, z: number, rockRadius: number): boolean
	for _, rock in rocksFor(r) do
		local reach = rockRadius + r.radius
		if Shapes2D.distSq(x, z, rock[1], rock[2]) <= reach * reach then
			return true
		end
	end
	return false
end

startDash = function(r: Record, t: Telegraph)
	local atk = t.atk
	local d: Dash = {
		record = r,
		sx = r.x,
		sz = r.z,
		dirX = t.dirX,
		dirZ = t.dirZ,
		length = t.length,
		speed = atk.rushSpeed or 40,
		startAt = sim(r.roomId),
		traveled = 0,
		halfWidth = math.max(t.width, r.radius),
		damage = t.damage,
		hitUsers = {},
		hitSummons = {},
		hitAny = false,
		atk = atk,
	}
	r.aiData.dashing = true
	r.aiData.dashAttack = t.attackName
	enterState(r, State.Attack, t.length / d.speed + 1) -- held until the dash ends
	r.yaw = Shapes2D.yawFromDir(t.dirX, t.dirZ)
	table.insert(dashes, d)
end

local function endDash(d: Dash)
	local r = d.record
	r.aiData.dashing = nil
	local Entity = entity()
	if Entity.get(r.id) ~= r then
		return
	end
	local atk = d.atk
	local recover = atk.recover or 0.5
	local crashed = atk.dizzySeconds ~= nil and nearRock(r, r.x, r.z, atk.rockRadius or 4)
	if crashed then
		-- Old Thornhorn's gimmick: he crashed into a crystal rock and is dizzy (04 §4).
		enterState(r, State.Recover, atk.dizzySeconds)
		sendRoom(r.roomId, SE.Dizzy, { id = r.id, seconds = atk.dizzySeconds })
		recover = atk.dizzySeconds
	elseif not d.hitAny and atk.missStun then
		-- A missed rush leaves it stuck (01 §11). Bosses are immune to Stun: same opening as Recover.
		if r.boss then
			enterState(r, State.Recover, atk.missStun)
		else
			Entity.stun(r, atk.missStun)
		end
		recover = atk.missStun
	else
		enterState(r, State.Recover, recover)
	end
	if r.boss then
		local def = enemyDef(r.key)
		local gap = if def and def.attackGap then def.attackGap else 1.5
		r.aiData.nextAttackAt = sim(r.roomId) + recover + gap * (r.aiData.gapMult or 1)
		r.aiData.lastAttack = r.aiData.dashAttack
	else
		local def = enemyDef(r.key)
		local cd = if def and def.attack then def.attack.cooldown or 0 else 0
		r.aiData.nextAttackAt = sim(r.roomId) + recover + cd * (r.aiData.cooldownMult or 1)
	end
end

local function updateDashes()
	local Entity = entity()
	local Combat = combat()
	local i = 1
	while i <= #dashes do
		local d = dashes[i]
		local r = d.record
		local now = sim(r.roomId)
		if Entity.get(r.id) ~= r then
			table.remove(dashes, i)
		else
			local want = math.min(d.length, (now - d.startAt) * d.speed)
			local fromX, fromZ = r.x, r.z
			local wx, wz = d.sx + d.dirX * want, d.sz + d.dirZ * want
			local ax, az = Entity.place(r, wx, wz)
			-- The body sweeps the segment it just covered: heroes in the lane are hit once.
			refreshCandidates()
			for c = 1, candCount do
				local ps = candStates[c]
				if not d.hitUsers[ps.userId] and sameRoom(c, r) then
					if Shapes2D.lineHits(fromX, fromZ, ax, az, d.halfWidth, ps.x, ps.z, PLAYER_RADIUS) then
						d.hitUsers[ps.userId] = true
						if r.harmless or (Combat and Combat.damagePlayer(ps.player, d.damage, r)) then
							d.hitAny = true
						end
					end
				end
			end
			if Entity.querySummons then
				local n = Entity.querySummons(ax, az, d.halfWidth + 2, summonScratch)
				for k = 1, n do
					local s = summonScratch[k]
					if not d.hitSummons[s] and s.roomId == r.roomId then
						d.hitSummons[s] = true
						Entity.damageSummon(s, d.damage)
						d.hitAny = true
					end
				end
			end
			local blocked = Shapes2D.distSq(ax, az, wx, wz) > 0.25 -- the room floor stopped it
			local rockHit = d.atk.dizzySeconds ~= nil and nearRock(r, ax, az, d.atk.rockRadius or 4)
			if want >= d.length or blocked or rockHit then
				table.remove(dashes, i)
				endDash(d)
			else
				i += 1
			end
		end
	end
end

fireBolt = function(
	r: Record,
	roomId: string,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	atk: any,
	length: number,
	damage: number,
	kind: number
)
	if #bolts >= Budgets.MaxEnemyProjectiles then
		return -- budget full: the shot fizzles rather than the server falling behind
	end
	local Entity = entity()
	local id = Entity.nextProjectileId()
	local speed = atk.projectileSpeed or 18
	local viewers = viewersOf(roomId)
	table.insert(bolts, {
		id = id,
		record = r,
		roomId = roomId,
		sx = x,
		sz = z,
		dirX = dirX,
		dirZ = dirZ,
		length = length,
		speed = speed,
		startAt = sim(roomId),
		traveled = 0,
		halfWidth = atk.width or 1,
		damage = damage,
		viewers = viewers,
	})
	Entity.sendProjectile(viewers, {
		op = "spawn",
		id = id,
		kind = kind,
		ownerUserId = 0,
		path = { x, z, x + dirX * length, z + dirZ * length },
		speed = speed,
	})
end

local function updateBolts()
	local Entity = entity()
	local Combat = combat()
	local i = 1
	while i <= #bolts do
		local b = bolts[i]
		local now = sim(b.roomId)
		local nextT = math.min(b.length, (now - b.startAt) * b.speed)
		local ax, az = b.sx + b.dirX * b.traveled, b.sz + b.dirZ * b.traveled
		local bx, bz = b.sx + b.dirX * nextT, b.sz + b.dirZ * nextT
		b.traveled = nextT
		local hit = false
		refreshCandidates()
		for c = 1, candCount do
			local ps = candStates[c]
			if
				sameRoomIdx(c, b.roomId) and Shapes2D.lineHits(ax, az, bx, bz, b.halfWidth, ps.x, ps.z, PLAYER_RADIUS)
			then
				if b.record.harmless or (Combat and Combat.damagePlayer(ps.player, b.damage, b.record)) then
					hit = true
					break
				end
			end
		end
		if hit or nextT >= b.length then
			bolts[i] = bolts[#bolts]
			bolts[#bolts] = nil
			Entity.sendProjectile(b.viewers, { op = "end", id = b.id, hit = hit })
		else
			i += 1
		end
	end
end

-- Spawns up to `count` critters around `r`, keeping at most `maxChildren` of its own alive and the
-- server under Budgets.MaxActiveEnemies (children never queue: a nest just waits).
spawnAround = function(r: Record, enemy: string, count: number, maxChildren: number): number
	local Entity = entity()
	local children = r.aiData.children
	if type(children) ~= "table" then
		children = {}
		r.aiData.children = children
	end
	for k = #children, 1, -1 do
		local c = children[k]
		if Entity.get(c.id) ~= c then
			table.remove(children, k)
		end
	end
	local made = 0
	for _ = 1, count do
		if #children >= maxChildren or Entity.countAlive(nil) >= Budgets.MaxActiveEnemies then
			break
		end
		local a = rng:NextNumber() * 2 * math.pi
		local d = r.radius + SPAWN_RING_EXTRA
		-- Children inherit the parent's room, level and Prism Climb floor/Twist multipliers.
		local opts: Types.SpawnOpts = if Entity.childOpts
			then Entity.childOpts(r)
			else { roomId = r.roomId, level = r.level, partyMult = r.partyMult }
		local child = Entity.spawn(enemy, r.x + math.cos(a) * d, r.z + math.sin(a) * d, opts)
		if child then
			table.insert(children, child)
			made += 1
		end
	end
	return made
end

---------------------------------------------------------------------------------------------
-- Regular enemies (the 7 archetypes and their Elites)

local function modifierOf(r: Record): any
	if (r.elite or r.miniBoss) and r.variant > 0 then
		return Enemies.Elite.Modifiers[r.variant]
	end
	return nil
end

local function eliteScale(r: Record): number
	local mod = modifierOf(r)
	return if mod then mod.scale or 1 else 1
end

local function cooldownMult(r: Record): number
	local mod = modifierOf(r)
	return if mod then mod.attackCooldownMult or 1 else 1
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
local function approachPoint(r: Record, tx: number, tz: number, dist: number, standOff: number)
	if dist <= standOff then
		holdPosition(r)
		face(r, tx, tz)
		return
	end
	local ux, uz = Shapes2D.normalize(r.x - tx, r.z - tz)
	r.moveX = tx + ux * standOff
	r.moveZ = tz + uz * standOff
end

-- Shooter/Support: stay between keepAway[1] and keepAway[2] studs from the target.
local function keepAway(r: Record, def: any, tx: number, tz: number, dist: number)
	local band = def.keepAway
	local lo, hi = band[1], band[2]
	if dist < lo then
		local ux, uz = Shapes2D.normalize(r.x - tx, r.z - tz)
		r.moveX = tx + ux * (lo + hi) / 2
		r.moveZ = tz + uz * (lo + hi) / 2
	elseif dist > hi then
		approachPoint(r, tx, tz, dist, (lo + hi) / 2)
	else
		holdPosition(r)
		face(r, tx, tz)
	end
end

-- Prism Climb floors hit harder (record.damageMult = ClimbScaling.mult, set at spawn).
local function attackDamage(r: Record, base: number): number
	local def = enemyDef(r.key)
	if def and def.fixedStats then
		return base
	end
	return Damage.enemyDamage(base, r.level, Enemies.DamagePerLevel) * (r.damageMult or 1)
end

boltKind = function(atk: any, attackName: string?): number
	local named = if atk and type(atk.projectileKind) == "string"
		then (Protocol.ProjectileKind :: any)[atk.projectileKind]
		else nil
	if type(named) == "number" then
		return named
	end
	return (if attackName then VOLLEY_KINDS[attackName] else nil) or Protocol.ProjectileKind.EnemyBolt
end

local function setNextAttack(r: Record, wait: number)
	r.aiData.nextAttackAt = sim(r.roomId) + wait
end

local function startMeleeAttack(r: Record, def: any, tx: number, tz: number)
	local atk = def.attack
	local scale = eliteScale(r)
	local dirX, dirZ, len = Shapes2D.normalize(tx - r.x, tz - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local radius = atk.radius * scale
	local cx, cz
	if def.archetype == "Brute" then
		-- Overhead smash: the red circle grows under the target and stays there.
		cx, cz = tx, tz
	else
		-- Bite: a small circle just in front of the mouth.
		local reach = r.radius + radius * 0.5
		cx, cz = r.x + dirX * reach, r.z + dirZ * reach
	end
	local duration = math.max(atk.telegraph, MIN_TELEGRAPH)
	local t = startTelegraph(
		r,
		Shape.Circle,
		cx,
		cz,
		dirX,
		dirZ,
		radius,
		0,
		duration,
		attackDamage(r, atk.damage),
		atk.recover
	)
	broadcastTelegraph(t, duration, nil)
	setNextAttack(r, duration + atk.cooldown * cooldownMult(r))
end

-- Shooter: red aim line, then a slow bolt along it.
local function startShot(r: Record, def: any, tx: number, tz: number)
	local atk = def.attack
	local dirX, dirZ, len = Shapes2D.normalize(tx - r.x, tz - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local duration = math.max(atk.telegraph, MIN_TELEGRAPH)
	local ox, oz = r.x + dirX * r.radius * BOLT_ORIGIN_OFFSET, r.z + dirZ * r.radius * BOLT_ORIGIN_OFFSET
	local t =
		startTelegraph(r, Shape.Line, ox, oz, dirX, dirZ, 0, 0, duration, attackDamage(r, atk.damage), atk.recover)
	t.length = atk.range
	t.width = atk.width or 1
	t.action = "bolt"
	t.atk = atk
	broadcastTelegraph(t, duration, nil)
	setNextAttack(r, duration + atk.cooldown * cooldownMult(r))
end

-- Charger: red lane, then a straight rush (resolved while it runs).
local function startLane(r: Record, atk: any, tx: number, tz: number, minTelegraph: number, name: string?)
	local dirX, dirZ, len = Shapes2D.normalize(tx - r.x, tz - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local duration = math.max(atk.telegraph, minTelegraph)
	local t = startTelegraph(
		r,
		Shape.Line,
		r.x,
		r.z,
		dirX,
		dirZ,
		0,
		0,
		duration,
		attackDamage(r, atk.damage),
		atk.recover or 0
	)
	t.length = atk.length or atk.range
	t.width = atk.width or 2
	t.action = "dash"
	t.atk = atk
	t.attackName = name
	broadcastTelegraph(t, duration, nil)
	-- The rush end sets the real next attack time (endDash); this only blocks re-entry meanwhile.
	setNextAttack(r, duration + t.length / (atk.rushSpeed or 40) + (atk.cooldown or 0))
end

-- Bomber: body blinks + red circle around itself, then it pops (and dies).
local function startPop(r: Record, def: any)
	local atk = def.attack
	holdPosition(r)
	local duration = math.max(atk.telegraph, MIN_TELEGRAPH)
	local dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	local t = startTelegraph(
		r,
		Shape.Circle,
		r.x,
		r.z,
		dirX,
		dirZ,
		atk.radius * eliteScale(r),
		0,
		duration,
		attackDamage(r, atk.damage),
		0
	)
	t.action = "pop"
	broadcastTelegraph(t, duration, nil)
	setNextAttack(r, math.huge)
end

-- Support: gold link beam to the ally with the most Health, which gets a shield.
local function linkOff(r: Record)
	local to = r.aiData.linkTo
	if to then
		r.aiData.linkTo = nil
		sendRoom(r.roomId, SE.LinkBeam, { fromId = r.id, toId = to, on = false })
	end
end

local function tryShield(r: Record, def: any): boolean
	local atk = def.attack
	local Entity = entity()
	local best: Record? = nil
	local n = Entity.queryCircle(r.x, r.z, atk.range, enemyScratch, 0)
	for i = 1, n do
		local o = enemyScratch[i]
		if o ~= r and o.roomId == r.roomId and (best == nil or o.hp > best.hp) then
			best = o
		end
	end
	if best == nil then
		return false
	end
	linkOff(r)
	Entity.addShield(best, best.maxHp * (atk.shieldOfMaxHp or 0.3))
	r.aiData.linkTo = best.id
	r.aiData.linkUntil = sim(r.roomId) + LINK_SECONDS
	sendRoom(r.roomId, SE.LinkBeam, { fromId = r.id, toId = best.id, on = true })
	face(r, best.x, best.z)
	enterState(r, State.Attack, ATTACK_SECONDS)
	r.aiData.recover = atk.recover
	setNextAttack(r, atk.cooldown * cooldownMult(r) + rng:NextNumber() * SHIELD_COOLDOWN_JITTER)
	return true
end

-- Spawner: pulses (state Telegraph, no red circle: it deals no damage), then one critter pops out.
local function startPulse(r: Record, def: any)
	local atk = def.attack
	local mod = modifierOf(r)
	local interval = (atk.interval or atk.cooldown or 4) * (if mod then mod.spawnIntervalMult or 1 else 1)
	local duration = math.max(atk.telegraph or 0.5, MIN_TELEGRAPH)
	local t = startTelegraph(r, Shape.Circle, r.x, r.z, 0, 0, r.radius + SPAWN_RING_EXTRA, 0, duration, 0, 0)
	t.action = "spawn"
	t.silent = true
	t.atk = { enemy = atk.enemy, count = 1, maxAlive = atk.maxAlive }
	setNextAttack(r, math.max(interval, duration))
end

local function childCount(r: Record): number
	local children = r.aiData.children
	if type(children) ~= "table" then
		return 0
	end
	local Entity = entity()
	local n = 0
	for _, c in children do
		if Entity.get(c.id) == c then
			n += 1
		end
	end
	return n
end

-- Archetype attack step once the enemy has a target (Approach state).
local function attackStep(r: Record, def: any, now: number, tx: number, tz: number, dist: number)
	local atk = def.attack
	local archetype = def.archetype
	local ready = now >= (r.aiData.nextAttackAt or 0)
	if archetype == "Shooter" then
		keepAway(r, def, tx, tz, dist)
		if ready and dist - r.radius <= atk.range then
			startShot(r, def, tx, tz)
		end
	elseif archetype == "Charger" then
		local reach = r.radius + PLAYER_RADIUS + atk.range
		if ready and dist <= reach then
			startLane(r, atk, tx, tz, MIN_TELEGRAPH, nil)
		else
			approachPoint(r, tx, tz, dist, reach * STAND_FRACTION)
		end
	elseif archetype == "Bomber" then
		local reach = r.radius + PLAYER_RADIUS + atk.range
		if dist <= reach then
			startPop(r, def)
		else
			approachPoint(r, tx, tz, dist, 0)
		end
	elseif archetype == "Support" then
		keepAway(r, def, tx, tz, dist)
		if ready then
			tryShield(r, def)
		end
	elseif archetype == "Spawner" then
		holdPosition(r)
		if ready and childCount(r) < (atk.maxAlive or 6) then
			startPulse(r, def)
		end
	else
		-- Swarmer and Brute: melee circle.
		local reach = r.radius + PLAYER_RADIUS + atk.range * eliteScale(r)
		if ready and dist <= reach then
			startMeleeAttack(r, def, tx, tz)
		else
			approachPoint(r, tx, tz, dist, r.radius + PLAYER_RADIUS + atk.range * STAND_FRACTION)
		end
	end
end

local function thinkRegular(r: Record, def: any, now: number)
	local ai = r.aiData
	if ai.linkTo and now >= (ai.linkUntil or 0) then
		linkOff(r)
	end
	local state = r.state
	if state == State.Telegraph or ai.dashing then
		return -- resolved by updateTelegraphs / updateDashes
	elseif state == State.Attack then
		if now >= r.stateUntil then
			enterState(r, State.Recover, ai.recover or def.attack.recover or 0)
		end
		return
	elseif state == State.Recover or state == State.Notice then
		if now < r.stateUntil then
			return
		end
		r.state = State.Approach
	end

	if r.state == State.Idle then
		local found, tx, tz, userId = pickTarget(r, def.noticeRange)
		if not found then
			r.targetUserId = 0
			holdPosition(r)
			return
		end
		r.targetUserId = userId
		face(r, tx, tz)
		holdPosition(r)
		enterState(r, State.Notice, NOTICE_SECONDS)
		return
	end

	-- Approach
	local found, tx, tz, userId, dist = pickTarget(r, def.noticeRange)
	if not found then
		r.targetUserId = 0
		r.state = State.Idle
		holdPosition(r)
		return
	end
	r.targetUserId = userId
	attackStep(r, def, now, tx, tz, dist)
end

---------------------------------------------------------------------------------------------
-- Boss helpers (shared by Crackshell, mini-bosses and Old Thornhorn)

local function fireBossPhase(r: Record, phase: number)
	for _, fn in table.clone(phaseListeners) do
		xpcall(fn, function(err: unknown)
			warn("[AIService] onBossPhase listener error:", err)
		end, r, phase)
	end
end

local function phaseFloor(r: Record, phases: { number }, phase: number)
	local nextAt = phases[phase + 1]
	-- A single huge hit must not skip the next roar.
	entity().setHpFloor(r, if nextAt then math.ceil(r.maxHp * nextAt) else nil)
end

---------------------------------------------------------------------------------------------
-- Old Crackshell (prologue boss, v1 script)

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
	sendRoom(r.roomId, SE.BossPhase, { entityId = r.id, phase = 2 })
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
	broadcastTelegraph(t, duration, nil)
end

local function startShellDrop(r: Record, ps: CombatState)
	local atk = Crackshell.attacks.ShellDrop
	face(r, ps.x, ps.z)
	holdPosition(r)
	local duration = math.max(atk.follow + atk.lock, MIN_BOSS_TELEGRAPH)
	local t = startTelegraph(r, Shape.Circle, ps.x, ps.z, 0, 0, atk.radius, 0, duration, atk.damage, atk.recover)
	t.attackName = "ShellDrop"
	t.followUserId = ps.userId
	t.followUntil = sim(r.roomId) + atk.follow
	broadcastTelegraph(t, duration, atk.follow)
end

-- Shared boss state stepping. Returns true when the boss may pick an attack this think.
local function bossStateStep(r: Record, now: number): boolean
	local ai = r.aiData
	local state = r.state
	if ai.dashing then
		return false
	elseif state == State.Roar then
		if now < r.stateUntil then
			return false
		end
		entity().setInvulnerable(r, false)
		r.state = State.Approach
	elseif state == State.Telegraph then
		return false
	elseif state == State.Attack then
		if now >= r.stateUntil then
			enterState(r, State.Recover, ai.recover or 0)
		end
		return false
	elseif state == State.Recover then
		if now < r.stateUntil then
			return false -- the "tired" / dizzy opening
		end
		r.state = State.Approach
	elseif state == State.Idle or state == State.Notice then
		r.state = State.Approach
	end
	return true
end

local function thinkCrackshell(r: Record, now: number)
	local ai = r.aiData
	-- Compare with the same rounding as the HP floor, or a floored boss would never roar.
	if ai.phase == 1 and r.hp <= math.ceil(r.maxHp * Crackshell.phases[2]) and r.state ~= State.Telegraph then
		startRoar(r)
		return
	end
	if not bossStateStep(r, now) then
		return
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
	approachPoint(r, ps.x, ps.z, dist, clawReach * STAND_FRACTION)
end

---------------------------------------------------------------------------------------------
-- Mini-bosses and Old Thornhorn (data-driven from Config/Enemies attacks + phaseAttacks)

local function attackNames(def: any, phase: number): { string }
	local out: { string } = {}
	if def.phaseAttacks then
		for p = 1, math.min(phase, #def.phaseAttacks) do
			for _, name in def.phaseAttacks[p] do
				table.insert(out, name)
			end
		end
	else
		for name in def.attacks do
			table.insert(out, name)
		end
		table.sort(out) -- deterministic order; the pick is random anyway
	end
	return out
end

local function bossAddsAlive(r: Record): number
	return childCount(r)
end

local function startBigRoar(r: Record, def: any, phase: number)
	local Entity = entity()
	local cfg = def.Phase or {}
	cancelTelegraphsFor(r)
	cancelDashesFor(r)
	r.aiData.phase = phase
	r.aiData.available = attackNames(def, phase)
	holdPosition(r)
	enterState(r, State.Roar, cfg.roar or 2)
	Entity.setInvulnerable(r, true)
	phaseFloor(r, def.phases, phase)
	local Combat = combat()
	if Combat and Combat.dropOrbs then
		Combat.dropOrbs(r.x, r.z, cfg.orbs or 0, nil)
	end
	local adds = cfg.adds
	if adds then
		spawnAround(r, adds.enemy, adds.count, MAX_BOSS_ADDS)
	end
	sendRoom(r.roomId, SE.BossPhase, { entityId = r.id, phase = phase })
	fireBossPhase(r, phase)
end

-- Several circles: the first on the target, the rest on other heroes or scattered around it.
local function startCircles(r: Record, atk: any, name: string, target: CombatState, count: number)
	local duration = math.max(atk.telegraph, MIN_BOSS_TELEGRAPH)
	local damage = attackDamage(r, atk.damage)
	face(r, target.x, target.z)
	holdPosition(r)
	for k = 1, count do
		local x, z = target.x, target.z
		if atk.centered then
			x, z = r.x, r.z
		elseif k > 1 then
			local other = randomTarget(r)
			if other and other ~= target and rng:NextNumber() < 0.5 then
				x, z = other.x, other.z
			else
				local a = rng:NextNumber() * 2 * math.pi
				x += math.cos(a) * atk.radius * RAIN_SPREAD
				z += math.sin(a) * atk.radius * RAIN_SPREAD
			end
		end
		local t: Telegraph
		if k == 1 then
			t = startTelegraph(r, Shape.Circle, x, z, 0, 0, atk.radius, 0, duration, damage, atk.recover)
		else
			t = newTelegraph(r, Shape.Circle, x, z, 0, 0, duration, damage, atk.recover)
			t.radius = atk.radius
			t.primary = false
		end
		t.attackName = name
		broadcastTelegraph(t, duration, nil)
	end
end

local function startBossCone(r: Record, atk: any, name: string, tx: number, tz: number)
	local dirX, dirZ, len = Shapes2D.normalize(tx - r.x, tz - r.z)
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
		atk.range + r.radius,
		math.rad(atk.halfAngleDeg),
		duration,
		attackDamage(r, atk.damage),
		atk.recover
	)
	t.attackName = name
	broadcastTelegraph(t, duration, nil)
end

-- Thorn Volley: a fan of red lines, then one bolt down each.
local function startVolley(r: Record, atk: any, name: string, target: CombatState)
	local dirX, dirZ, len = Shapes2D.normalize(target.x - r.x, target.z - r.z)
	if len == 0 then
		dirX, dirZ = Shapes2D.dirFromYaw(r.yaw)
	end
	r.yaw = Shapes2D.yawFromDir(dirX, dirZ)
	holdPosition(r)
	local count = math.max(1, atk.count or 1)
	local duration = math.max(atk.telegraph, MIN_BOSS_TELEGRAPH)
	local damage = attackDamage(r, atk.damage)
	-- ProjectilePath.fan also handles full rings (Spike Ring, 360°) without doubling a line.
	local dirs = ProjectilePath.fan(dirX, dirZ, count, atk.spreadDeg or 0)
	for k = 1, #dirs do
		local dx, dz = dirs[k][1], dirs[k][2]
		local ox, oz = r.x + dx * r.radius, r.z + dz * r.radius
		local t: Telegraph
		if k == 1 then
			t = startTelegraph(r, Shape.Line, ox, oz, dx, dz, 0, 0, duration, damage, atk.recover)
		else
			t = newTelegraph(r, Shape.Line, ox, oz, dx, dz, duration, damage, atk.recover)
			t.primary = false
		end
		t.length = VOLLEY_LENGTH
		t.width = atk.width or 1
		t.action = "bolt"
		t.atk = atk
		t.attackName = name
		broadcastTelegraph(t, duration, nil)
	end
end

local function startBossSpawn(r: Record, atk: any, name: string)
	holdPosition(r)
	local duration = math.max(atk.telegraph, MIN_BOSS_TELEGRAPH)
	local t =
		startTelegraph(r, Shape.Circle, r.x, r.z, 0, 0, r.radius + SPAWN_RING_EXTRA, 0, duration, 0, atk.recover or 0)
	t.action = "spawn"
	t.silent = true
	t.atk = { enemy = atk.enemy, count = atk.count or 1, maxAlive = MAX_BOSS_ADDS }
	t.attackName = name
end

---------------------------------------------------------------------------------------------
-- Queen Clatterclaw's TideRise (04 §4): "When the tide rises, stand on the sandbars."

local function runSlot(roomId: string): number?
	return tonumber(string.match(roomId, "^(%d+):") or "")
end

-- Sandbars of the record's room: what ZoneService registered, else what it or the builder knows.
local function sandbarsFor(r: Record): { { number } }
	local live = sandbarsByRoom[r.roomId]
	if live and #live > 0 then
		return live
	end
	local cached = r.aiData.sandbars
	if type(cached) == "table" and #cached > 0 then
		return cached
	end
	local list: { { number } } = {}
	local Zone = registry.Services.ZoneService
	if Zone and Zone.getSandbars then
		local ok, got = pcall(Zone.getSandbars, r.roomId)
		if ok and type(got) == "table" then
			list = got
		end
	end
	local slot = runSlot(r.roomId)
	local Builder = registry.Services.CoralcrestBuilder
	if #list == 0 and slot and Builder and Builder.getSandbars then
		local ok, got = pcall(Builder.getSandbars, slot)
		if ok and type(got) == "table" then
			list = got
		end
	end
	r.aiData.sandbars = list
	return list
end

local function setFlooded(roomId: string, on: boolean)
	local slot = runSlot(roomId)
	local Builder = registry.Services.CoralcrestBuilder
	if slot and Builder and Builder.setFlooded then
		local ok, err = pcall(Builder.setFlooded, slot, on)
		if not ok then
			warn("[AIService] setFlooded failed:", err)
		end
	end
end

local function onSandbar(sandbars: { { number } }, x: number, z: number): boolean
	local margin = Coralcrest.Tide.sandbarMargin
	for _, bar in sandbars do
		local reach = (bar[3] or 0) + margin
		if Shapes2D.distSq(x, z, bar[1], bar[2]) <= reach * reach then
			return true
		end
	end
	return false
end

-- Warning: one inverted red circle per sandbar (the flood is everywhere else), then the flood.
local function startTide(r: Record, atk: any, name: string)
	local sandbars = sandbarsFor(r)
	holdPosition(r)
	local duration = math.max(atk.telegraph, Coralcrest.Tide.warnSeconds, MIN_BOSS_TELEGRAPH)
	local damage = attackDamage(r, atk.damage)
	for k, bar in sandbars do
		local t: Telegraph
		if k == 1 then
			t = startTelegraph(r, Shape.Circle, bar[1], bar[2], 0, 0, bar[3], 0, duration, damage, atk.recover)
		else
			t = newTelegraph(r, Shape.Circle, bar[1], bar[2], 0, 0, duration, damage, atk.recover)
			t.radius = bar[3]
			t.primary = false
		end
		t.inverted = true
		t.action = "tide"
		t.atk = atk
		t.attackName = name
		broadcastTelegraph(t, duration, nil)
	end
end

local function floodTick(f: Flood)
	local Combat = combat()
	refreshCandidates()
	for i = 1, candCount do
		local ps = candStates[i]
		if sameRoomIdx(i, f.roomId) and not onSandbar(f.sandbars, ps.x, ps.z) then
			if not f.record.harmless and Combat then
				Combat.damagePlayer(ps.player, f.damage, f.record)
			end
		end
	end
end

startFlood = function(r: Record, t: Telegraph): number
	local tide = Coralcrest.Tide
	local now = sim(r.roomId)
	local f: Flood = {
		record = r,
		roomId = r.roomId,
		sandbars = sandbarsFor(r),
		damage = t.damage,
		nextTick = now,
		endsAt = now + tide.floodSeconds,
	}
	table.insert(floods, f)
	setFlooded(r.roomId, true)
	return f.endsAt + tide.recedeSeconds
end

local function endFloodAt(i: number)
	local f = floods[i]
	table.remove(floods, i)
	-- Another flood in the same room (never at once today) keeps the water up.
	for _, other in floods do
		if other.roomId == f.roomId then
			return
		end
	end
	setFlooded(f.roomId, false)
end

local function cancelFloodsFor(r: Record)
	for i = #floods, 1, -1 do
		if floods[i].record == r then
			endFloodAt(i)
		end
	end
end

local function updateFloods()
	local Entity = entity()
	local tick = Coralcrest.Tide.tickSeconds
	local i = 1
	while i <= #floods do
		local f = floods[i]
		local now = sim(f.roomId)
		if Entity.get(f.record.id) ~= f.record then
			endFloodAt(i)
		else
			while now >= f.nextTick and f.nextTick < f.endsAt do
				f.nextTick += tick
				floodTick(f)
			end
			if now >= f.endsAt then
				endFloodAt(i)
			else
				i += 1
			end
		end
	end
end

local function startBossAttack(r: Record, def: any, name: string, target: CombatState)
	local atk = def.attacks[name]
	local shape = atk.shape
	if shape == "cone" then
		startBossCone(r, atk, name, target.x, target.z)
	elseif shape == "line" then
		startLane(r, atk, target.x, target.z, MIN_BOSS_TELEGRAPH, name)
	elseif shape == "projectile" then
		startVolley(r, atk, name, target)
	elseif shape == "spawn" then
		startBossSpawn(r, atk, name)
	elseif shape == "tide" then
		startTide(r, atk, name)
	else
		startCircles(r, atk, name, target, math.max(1, atk.count or 1))
	end
end

-- Picks a usable attack: cones need a hero in reach; never the same one twice when there is a
-- choice (so every fight shows the whole kit).
local function chooseBossAttack(r: Record, def: any, nearestDist: number): string?
	local names = r.aiData.available
	if type(names) ~= "table" then
		names = attackNames(def, r.aiData.phase or 1)
		r.aiData.available = names
	end
	local n = 0
	for _, name in names do
		local atk = def.attacks[name]
		local ok = atk ~= nil
		if ok and atk.shape == "cone" then
			ok = nearestDist - r.radius - PLAYER_RADIUS <= atk.range
		elseif ok and atk.shape == "spawn" then
			ok = bossAddsAlive(r) < MAX_BOSS_ADDS
		elseif ok and atk.shape == "tide" then
			ok = #sandbarsFor(r) > 0 -- a flood with nowhere safe would be unfair: skip it
		end
		if ok and name ~= r.aiData.lastAttack then
			n += 1
			pickScratch[n] = name
		end
	end
	if n == 0 then
		-- Only the last attack fits: allow the repeat rather than standing idle.
		local last = r.aiData.lastAttack
		return if type(last) == "string" and def.attacks[last] then last else nil
	end
	return pickScratch[rng:NextInteger(1, n)]
end

-- Crack Keepers "get faster after 3 minutes" (04 §8.2), counted from their spawn.
local function checkEnrage(r: Record, def: any, now: number)
	local ai = r.aiData
	local enrage = def.enrage
	if ai.enraged or not r.keeper or enrage == nil then
		return
	end
	if ClimbScaling.isEnraged(now - (r.spawnedAt or now), Climb.KeeperEnrageSeconds) then
		ai.enraged = true
		r.speed *= enrage.speedMult or 1
		ai.gapMult = (ai.gapMult or 1) * (enrage.attackGapMult or 1)
	end
end

local function thinkBigBoss(r: Record, def: any, now: number)
	local ai = r.aiData
	checkEnrage(r, def, now)
	local phases = def.phases or { 1 }
	local phase = ai.phase or 1
	local nextAt = phases[phase + 1]
	if nextAt and r.hp <= math.ceil(r.maxHp * nextAt) and r.state ~= State.Telegraph and not ai.dashing then
		startBigRoar(r, def, phase + 1)
		return
	end

	-- Puffcap Mother: a steady trickle of critters (× its Fast spawns modifier).
	local spawn = def.spawn
	if spawn and r.state ~= State.Roar and now >= (ai.nextSpawnAt or 0) then
		local mod = modifierOf(r)
		local interval = spawn.interval * (if mod then mod.spawnIntervalMult or 1 else 1)
		ai.nextSpawnAt = now + interval
		local alive = 0
		local children = ai.children
		if type(children) == "table" then
			for _, c in children do
				if entity().get(c.id) == c and c.key == spawn.enemy then
					alive += 1
				end
			end
		end
		if alive < spawn.maxAlive then
			spawnAround(r, spawn.enemy, 1, MAX_BOSS_ADDS)
		end
	end

	if not bossStateStep(r, now) then
		return
	end
	local ps, dist = nearestTarget(r, def.noticeRange)
	if ps == nil then
		r.targetUserId = 0
		holdPosition(r)
		return
	end
	r.targetUserId = ps.userId
	if now >= (ai.nextAttackAt or 0) then
		local name = chooseBossAttack(r, def, dist)
		if name then
			local atk = def.attacks[name]
			-- Cones hit whoever stands close; everything else picks a random living hero.
			local target = if atk.shape == "cone" then ps else (randomTarget(r) or ps)
			startBossAttack(r, def, name, target)
			return
		end
	end
	if r.speed > 0 then
		local standOff = r.radius + PLAYER_RADIUS + 6 * STAND_FRACTION
		for _, name in ai.available or {} do
			local atk = def.attacks[name]
			if atk and atk.shape == "cone" then
				standOff = r.radius + PLAYER_RADIUS + atk.range * STAND_FRACTION
				break
			end
		end
		approachPoint(r, ps.x, ps.z, dist, standOff)
	else
		holdPosition(r)
		face(r, ps.x, ps.z)
	end
end

---------------------------------------------------------------------------------------------
-- Summon brains

local function nearestEnemy(x: number, z: number, range: number, roomId: string): Record?
	local Entity = entity()
	local n = Entity.queryCircle(x, z, range, enemyScratch, 0)
	local best: Record? = nil
	local bestD = math.huge
	for i = 1, n do
		local e = enemyScratch[i]
		if e.roomId == roomId and not Entity.isInvulnerable(e) then
			local d = Shapes2D.distSq(x, z, e.x, e.z)
			if d < bestD then
				best, bestD = e, d
			end
		end
	end
	return best
end

local function attackInterval(def: any): number
	-- Summon attacks <= 2 per second each (02 §2.1), whatever the Config says.
	local aps = math.min(def.attacksPerSecond or 0, SUMMON_ATTACK_CAP)
	return if aps > 0 then 1 / aps else math.huge
end

local function stomp(s: Record, owner: Player, mega: any)
	local Entity = entity()
	local Combat = combat()
	local n = Entity.queryCircle(s.x, s.z, (mega.radius or 7) + s.radius * 0.5, enemyScratch, 0)
	for i = 1, n do
		local e = enemyScratch[i]
		if e.roomId == s.roomId then
			local killed = Combat.summonHit(owner, s, e, mega.coef or 1)
			if not killed then
				if (mega.stun or 0) > 0 then
					Entity.stun(e, mega.stun) -- Stun Stomp
				end
				if (mega.knockback or 0) > 0 then
					Entity.knockback(e, e.x - s.x, e.z - s.z, mega.knockback)
				end
			end
		end
	end
end

local function thinkGizmo(s: Record, def: any, owner: Player, now: number)
	local Entity = entity()
	local Combat = combat()
	local ai = s.aiData
	local ps = Combat.getPlayerState(owner)
	if ps == nil then
		return
	end
	-- Mega Gizmo ends: back to normal size and toughness.
	if ai.megaUntil and now >= ai.megaUntil then
		ai.megaUntil = nil
		ai.megaDef = nil
		s.damageTakenMult = 1
		Entity.setScale(s, 1)
	end
	-- Follow the owner across rooms; past the leash it pops back beside them (never pathfinds).
	local ownerRoom = playerRoom(owner)
	local d2 = Shapes2D.distSq(s.x, s.z, ps.x, ps.z)
	if (ownerRoom ~= "" and ownerRoom ~= s.roomId) or d2 > def.leash * def.leash then
		s.roomId = if ownerRoom ~= "" then ownerRoom else s.roomId
		Entity.place(s, ps.x - ps.facingX * def.followDistance, ps.z - ps.facingZ * def.followDistance)
		holdPosition(s)
		return
	end

	local mega = ai.megaDef
	if mega and now >= (ai.nextStompAt or 0) then
		ai.nextStompAt = now + math.max(mega.tickInterval or 1, 1 / SUMMON_ATTACK_CAP)
		stomp(s, owner, mega)
		enterState(s, State.Attack, SUMMON_ATTACK_SECONDS)
	end

	local target = nearestEnemy(s.x, s.z, GIZMO_ENGAGE_RADIUS, s.roomId)
	if target then
		local dist = math.sqrt(Shapes2D.distSq(s.x, s.z, target.x, target.z))
		local reach = def.range + s.radius + target.radius
		face(s, target.x, target.z)
		if dist <= reach then
			holdPosition(s)
			-- Mega Gizmo stomps instead of biting (keeps it at <= 2 attacks per second).
			if mega == nil and now >= (ai.nextAttackAt or 0) then
				ai.nextAttackAt = now + attackInterval(def)
				Combat.summonHit(owner, s, target, def.coef)
				enterState(s, State.Attack, SUMMON_ATTACK_SECONDS)
			end
		else
			approachPoint(s, target.x, target.z, dist, reach * 0.8)
		end
		return
	end
	-- Nothing to fight: trot behind the owner.
	if d2 > def.followDistance * def.followDistance then
		local bx, bz = ps.x - ps.facingX * def.followDistance, ps.z - ps.facingZ * def.followDistance
		s.moveX, s.moveZ = bx, bz
	else
		holdPosition(s)
	end
end

local function fireTurret(s: Record, def: any, owner: Player, target: Record, now: number)
	local Entity = entity()
	local speed = def.projectileSpeed or 60
	local path: { number } = { s.x, s.z, target.x, target.z }
	local traveled = math.sqrt(Shapes2D.distSq(s.x, s.z, target.x, target.z))
	table.insert(shots, { owner = owner, summon = s, target = target, at = now + traveled / speed, coef = def.coef })
	-- Zap Turret: the shot jumps to `chain` more enemies nearby.
	local chain = s.aiData.chain or 0
	if chain > 0 then
		local hit: { [Record]: boolean } = { [target] = true }
		local lx, lz = target.x, target.z
		for _ = 1, chain do
			local n = Entity.queryCircle(lx, lz, ZAP_RANGE, enemyScratch, 0)
			local best: Record? = nil
			local bestD = math.huge
			for i = 1, n do
				local e = enemyScratch[i]
				if not hit[e] and e.roomId == s.roomId then
					local d = Shapes2D.distSq(lx, lz, e.x, e.z)
					if d < bestD then
						best, bestD = e, d
					end
				end
			end
			if best == nil then
				break
			end
			hit[best] = true
			traveled += math.sqrt(bestD)
			table.insert(path, best.x)
			table.insert(path, best.z)
			table.insert(
				shots,
				{ owner = owner, summon = s, target = best, at = now + traveled / speed, coef = def.coef }
			)
			lx, lz = best.x, best.z
		end
	end
	local viewers = viewersOf(s.roomId)
	local id = Entity.nextProjectileId()
	Entity.sendProjectile(viewers, {
		op = "spawn",
		id = id,
		kind = Protocol.ProjectileKind.TurretShot,
		ownerUserId = owner.UserId,
		path = path,
		speed = speed,
	})
	table.insert(shotEnds, { at = now + traveled / speed, roomId = s.roomId, id = id, hit = true, viewers = viewers })
end

local function thinkTurret(s: Record, def: any, owner: Player, now: number)
	local ai = s.aiData
	local target = nearestEnemy(s.x, s.z, def.range, s.roomId)
	if target == nil then
		return
	end
	face(s, target.x, target.z)
	if now >= (ai.nextAttackAt or 0) then
		ai.nextAttackAt = now + attackInterval(def)
		fireTurret(s, def, owner, target, now)
		enterState(s, State.Attack, SUMMON_ATTACK_SECONDS)
	end
end

local function thinkSummon(s: Record, now: number)
	local def = summonDef(s.summonKind)
	local owner = Players:GetPlayerByUserId(s.ownerUserId or 0)
	if def == nil or owner == nil then
		return
	end
	if s.state == State.Spawning then
		if now < s.stateUntil then
			return
		end
		s.state = State.Idle
	elseif s.state == State.Attack and now >= s.stateUntil then
		s.state = State.Idle
	end
	if s.state == State.Idle then
		s.state = State.Approach -- mobile summons follow their steering target from here
	end
	if def.isGizmo then
		thinkGizmo(s, def, owner, now)
	elseif (def.attacksPerSecond or 0) > 0 then
		thinkTurret(s, def, owner, now)
	end
end

local function updateShots()
	local Combat = combat()
	local Entity = entity()
	local i = 1
	while i <= #shots do
		local sh = shots[i]
		if sim(sh.summon.roomId) >= sh.at then
			shots[i] = shots[#shots]
			shots[#shots] = nil
			if sh.owner.Parent == Players and Entity.get(sh.target.id) == sh.target then
				Combat.summonHit(sh.owner, sh.summon, sh.target, sh.coef)
			end
		else
			i += 1
		end
	end
	i = 1
	while i <= #shotEnds do
		local e = shotEnds[i]
		if sim(e.roomId) >= e.at then
			shotEnds[i] = shotEnds[#shotEnds]
			shotEnds[#shotEnds] = nil
			Entity.sendProjectile(e.viewers, { op = "end", id = e.id, hit = e.hit })
		else
			i += 1
		end
	end
end

---------------------------------------------------------------------------------------------
-- Tick

local function think(r: Record, now: number)
	local ai = r.aiData
	if ai.scripted then
		return
	end
	if r.stunUntil > now then
		-- A stun interrupts the wind-up or the rush: that is the reward for stunning.
		if ai.tid then
			cancelTelegraphsFor(r)
		end
		if ai.dashing then
			cancelDashesFor(r)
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
		if not ai.started then
			holdPosition(r)
			return
		end
		if r.key == Crackshell.key then
			thinkCrackshell(r, now)
		else
			local def = enemyDef(r.key)
			if def and def.attacks then
				thinkBigBoss(r, def, now)
			end
		end
		return
	end
	local def = enemyDef(r.key)
	if def and def.attack then
		thinkRegular(r, def, now)
	end
end

local function schedule(r: Record, clock: number): boolean
	local ai = r.aiData
	local due = ai.nextThink
	if due == nil then
		-- Random phase spreads thinks across frames.
		ai.nextThink = clock + rng:NextNumber() * THINK_INTERVAL
		return false
	elseif clock >= due then
		ai.nextThink = due + THINK_INTERVAL
		if ai.nextThink < clock then
			ai.nextThink = clock + THINK_INTERVAL
		end
		return true
	end
	return false
end

local function onHeartbeat()
	frame += 1
	local Entity = entity()
	if Entity == nil then
		return
	end
	if #telegraphs > 0 then
		updateTelegraphs()
	end
	if #dashes > 0 then
		updateDashes()
	end
	if #bolts > 0 then
		updateBolts()
	end
	if #shots > 0 or #shotEnds > 0 then
		updateShots()
	end
	if #floods > 0 then
		updateFloods()
	end
	local clock = os.clock()
	for _, r in Entity.getAll() do
		-- A paused room (dodge lesson with slow motion off) does not think at all; its clock is
		-- frozen, so its telegraphs, dashes and bolts above stand still too.
		if Entity.getTimeScale(r.roomId) > 0 and schedule(r, clock) then
			think(r, sim(r.roomId))
		end
	end
	if Entity.getAllSummons then
		for _, s in Entity.getAllSummons() do
			if Entity.getTimeScale(s.roomId) > 0 and schedule(s, clock) then
				thinkSummon(s, sim(s.roomId))
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Deaths and despawns (the prologue boss assist lives in ZoneService, which knows the mode)

local function deathPop(r: Record, radius: number, telegraph: number, damage: number)
	local duration = math.max(telegraph, MIN_TELEGRAPH)
	local t = newTelegraph(r, Shape.Circle, r.x, r.z, 0, 0, duration, damage, 0)
	t.radius = radius
	t.orphan = true
	t.primary = false
	broadcastTelegraph(t, duration, nil)
end

local function onDied(r: Record, _killer: Player?)
	local def = enemyDef(r.key)
	-- Bomber killed early: the same telegraphed pop where it died (01 §11).
	if def and def.popsOnDeath and def.attack and not r.aiData.popped then
		r.aiData.popped = true
		local atk = def.attack
		deathPop(r, atk.radius * eliteScale(r), atk.telegraph, attackDamage(r, atk.damage))
		return
	end
	-- Popcorn Twist (04 §8.4): every regular enemy leaves a small red circle where it died. Bosses
	-- (the Keeper) never do: their death ends the floor.
	if r.popOnDeath and not r.boss and not r.aiData.popped then
		r.aiData.popped = true
		local pop = Climb.Popcorn
		deathPop(r, pop.radius, pop.telegraph, attackDamage(r, pop.damage))
	end
end

local function onDespawned(r: Record, killed: boolean)
	cancelTelegraphsFor(r)
	cancelDashesFor(r)
	cancelFloodsFor(r)
	linkOff(r)
	-- A Support's target died: its beam goes out with it.
	for _, o in entity().getAll() do
		if o.aiData.linkTo == r.id then
			linkOff(o)
		end
	end
	if r.boss and r.aiData.started and not r.aiData.ended then
		r.aiData.ended = true
		entity().setHpFloor(r, nil)
		sendRoom(r.roomId, SE.BossEnd, { entityId = r.id, defeated = killed })
		if killed then
			for _, fn in table.clone(defeatedListeners) do
				task.spawn(fn, r)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Dodge lesson (prologue, 05 §2)

local function lessonValid(r: Record, player: Player): boolean
	if entity().get(r.id) ~= r or player.Parent ~= Players then
		return false
	end
	local ps = combat().getPlayerState(player)
	return ps ~= nil and ps.alive
end

local function waitSim(r: Record, player: Player, untilSim: number)
	while sim(r.roomId) < untilSim and lessonValid(r, player) do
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
			broadcastTelegraph(t, duration, nil)

			dodgedNow = false
			Entity.setTimeScale(slowMotionScale(player), r.roomId)
			local started = os.clock()
			while not dodgedNow and os.clock() - started < lesson.maxSlowSeconds and lessonValid(r, player) do
				task.wait()
			end
			Entity.setTimeScale(1, r.roomId)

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
			endTelegraph(t, now ~= nil and covers(t, now.x, now.z, PLAYER_RADIUS))
			enterState(r, State.Recover, atk.recover)
			waitSim(r, player, r.stateUntil)
		end
	end, function(e: unknown)
		err = e
	end)
	off()
	Entity.setTimeScale(1, r.roomId)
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
	Entity.onDied(onDied)
	Entity.onDespawned(onDespawned)
	RunService.Heartbeat:Connect(onHeartbeat)
end

---------------------------------------------------------------------------------------------
-- Public API

-- Crackshell, Bristleback, Puffcap Mother, Old Thornhorn: name card, boss bar, first attack after it.
function AIService.startBoss(record: Types.EnemyRecord)
	local ai = record.aiData
	if ai.started or not record.boss then
		return
	end
	local def = enemyDef(record.key)
	if def == nil then
		return
	end
	ai.started = true
	ai.phase = 1
	ai.gapMult = 1
	local phases: { number } = def.phases or { 1 }
	if record.key == Crackshell.key then
		ai.nextAttackAt = sim(record.roomId) + Zones.Prologue.BossNameCardSeconds
	else
		ai.available = attackNames(def, 1)
		ai.nextAttackAt = sim(record.roomId) + Lumi.NameCardSeconds
		ai.nextSpawnAt = sim(record.roomId) + Lumi.NameCardSeconds
	end
	phaseFloor(record, phases, 1)
	sendRoom(record.roomId, SE.BossStart, {
		entityId = record.id,
		name = def.name,
		maxHp = record.maxHp,
		phases = table.clone(phases),
		subtitle = (Lumi.BossCards :: any)[record.key], -- extra: the funny name-card line
		miniBoss = record.miniBoss == true, -- extra: mini-boss bar style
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

-- After BossEnd{defeated = true}, for bosses and mini-bosses.
function AIService.onBossDefeated(fn: (Types.EnemyRecord) -> ()): () -> ()
	table.insert(defeatedListeners, fn)
	return function()
		local i = table.find(defeatedListeners, fn)
		if i then
			table.remove(defeatedListeners, i)
		end
	end
end

-- Whole party down: back to the start of the current phase, never to full Health (01 §9).
function AIService.resetBossPhase(record: Types.EnemyRecord)
	local ai = record.aiData
	local Entity = entity()
	if not ai.started or ai.ended or Entity.get(record.id) ~= record then
		return
	end
	local now = sim(record.roomId)
	if ai.lastResetAt and now - ai.lastResetAt < RESET_DEBOUNCE then
		return
	end
	ai.lastResetAt = now
	local def = enemyDef(record.key)
	local phases: { number } = if def and def.phases then def.phases else { 1 }
	local phase = ai.phase or 1
	cancelTelegraphsFor(record)
	cancelDashesFor(record)
	cancelFloodsFor(record)
	Entity.setInvulnerable(record, false)
	record.hp = math.max(record.hp, math.floor(record.maxHp * (phases[phase] or 1) + 0.5))
	phaseFloor(record, phases, phase)
	record.targetUserId = 0
	record.state = State.Approach
	holdPosition(record)
	-- The returning party gets the same breather as the name card before the first attack.
	ai.nextAttackAt = now + Lumi.NameCardSeconds
end

-- [v3] ZoneService reports the live sandbar circles of an arena room (world { x, z, r }); nil or
-- an empty list clears them (run torn down). Without a report we ask ZoneService.getSandbars.
function AIService.setSandbars(roomId: string, circles: { { number } }?)
	if type(roomId) ~= "string" then
		return
	end
	if circles == nil then
		sandbarsByRoom[roomId] = nil
		return
	end
	local clean: { { number } } = {}
	for _, c in circles do
		if
			type(c) == "table"
			and Shapes2D.isFiniteNumber(c[1])
			and Shapes2D.isFiniteNumber(c[2])
			and Shapes2D.isFiniteNumber(c[3])
		then
			table.insert(clean, { c[1], c[2], c[3] })
		end
	end
	if #clean > 0 then
		sandbarsByRoom[roomId] = clean
	else
		sandbarsByRoom[roomId] = nil
	end
end

-- [v3] Is the Queen's flood up in this room right now (sim time)? HUD/zone hooks may ask.
function AIService.isFlooded(roomId: string): boolean
	for _, f in floods do
		if f.roomId == roomId then
			return true
		end
	end
	return false
end

-- Real seconds until the soonest pending enemy hit that would land on this hero (math.huge if
-- none). CombatService uses it for the cosmetic perfect dodge.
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
	local best = math.huge
	for _, t in telegraphs do
		local scale = Entity.getTimeScale(t.roomId)
		if
			scale > 0
			and not t.harmlessOnly
			and not t.inverted
			and t.damage > 0
			and (t.followUserId == ps.userId or covers(t, ps.x, ps.z, PLAYER_RADIUS))
		then
			best = math.min(best, (t.resolveAt - sim(t.roomId)) / scale)
		end
	end
	return math.max(0, best)
end

return AIService
