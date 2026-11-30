--!strict
-- Hero combat (01 §2-§9, §14; 06 §16): Brann's four skills and Dodge, cooldowns, auto-aim
-- fallback, 2D hit tests with lag rewind, damage and crits, the hero's Health (server-owned,
-- never the Humanoid's), health orbs, the Healing Fountain heal, death and respawn, player
-- statuses, movement speed, and the per-player CombatEvents stream.
--
-- Everything that reaches this module from a client already passed AntiCheatService (types,
-- NaN/inf, rate). Here we check game rules: unlocked, alive, not stunned, cooldown, range.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Skills = require(Shared.Config.Skills)
local Heroes = require(Shared.Config.Heroes)
local Combat = require(Shared.Config.Combat)
local Budgets = require(Shared.Config.Budgets)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Damage = require(Shared.Logic.Damage)
local AutoAim = require(Shared.Logic.AutoAim)
local CombatEventCodec = require(Shared.Logic.CombatEventCodec)
local Rng = require(Shared.Logic.Rng)
local Trove = require(Shared.Util.Trove)

local AIM_EPSILON = Combat.AutoAim.aimEpsilon
local RESPAWN_INVULNERABLE = Combat.Respawn.invulnerableSeconds
local HEALTH_SEND_INTERVAL = 0.25 -- regen Health events at most this often (network budget)
local ORB_RING_RADIUS = Combat.Orb.ringRadius
local ORB_TICK = Combat.Orb.tickSeconds
local MAX_QUEUED_EVENTS = 255 -- per player per 50 ms window (u8 count in the codec)

local Stat = Protocol.Stat
local Kind = Protocol.CombatEventKind
local CFlag = Protocol.CombatFlag
local SE = Protocol.StateEvent

local COMBAT_EVENT_STEP = 1 / Budgets.CombatEventsHz
local HALF_CONE = math.rad(Combat.AutoAim.coneDeg / 2)
local ZERO_TOTALS = table.freeze({ 0, 0, 0, 0, 0 })

type PlayerState = Types.PlayerCombatState
type Record = Types.EnemyRecord
type SkillDef = Types.SkillDef

type Priv = {
	ps: PlayerState,
	trove: Trove.Trove,
	readyAt: { [string]: number }, -- slotKey -> os.clock() when ready
	attackHoldUntil: number,
	stunnedUntil: number,
	slowedUntil: number,
	dodgeCharges: number,
	dodgeRechargeAt: number,
	stickyId: number,
	rng: Rng.Rng,
	events: { CombatEventCodec.Event },
	eventCount: number,
	hub: boolean,
	level: number,
	totals: { number },
	lastHealthSentAt: number,
	healthDirty: boolean,
	orbOwed: boolean, -- prologue: the next kill drops an orb (first time under 60%)
	firstOrbDone: boolean,
	appliedWalkSpeed: number,
	appliedAllowance: number,
	charTrove: Trove.Trove, -- per-character connections, cleaned on each new character
	respawnThread: thread?,
	moveOnCharacter: boolean, -- the Humanoid died (void): place the new character at the door
}

type PendingHit = {
	player: Player,
	at: number,
	skill: SkillDef,
	x: number,
	z: number,
}

type Storm = {
	player: Player,
	endsAt: number,
	nextTick: number,
	skill: SkillDef,
}

type Orb = {
	id: number,
	player: Player,
	x: number,
	z: number,
	expiresAt: number,
}

local CombatService = {}

local registry: Types.Registry
local privs: { [Player]: Priv } = {}
local stateList: { PlayerState } = {}
local pendingHits: { PendingHit } = {}
local storms: { Storm } = {}
local orbs: { Orb } = {}
local nextOrbId = 0

-- Reused scratch arrays (no per-cast allocations in the hot path).
local hitScratch: { Record } = {}
local braceScratch: { Record } = {}
local candidates: { AutoAim.Candidate } = {}

local dodgeListeners: { (Player, boolean) -> () } = {}
local skillListeners: { (Player, string) -> () } = {}
local diedListeners: { (Player) -> () } = {}
local hitListeners: { (Player, Record, number, boolean) -> () } = {}

---------------------------------------------------------------------------------------------
-- Small helpers

local function services(): { [string]: any }
	return registry.Services
end

local function addListener<T>(list: { T }, fn: T): () -> ()
	table.insert(list, fn)
	return function()
		local i = table.find(list, fn)
		if i then
			table.remove(list, i)
		end
	end
end

local function fire(list: { any }, ...: any)
	for _, fn in table.clone(list) do
		local ok, err = pcall(fn, ...)
		if not ok then
			warn("[CombatService] listener error:", err)
		end
	end
end

local function call(serviceName: string, fnName: string, ...: any): (boolean, any)
	local svc = services()[serviceName]
	if svc == nil or type(svc[fnName]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(svc[fnName], ...)
	if not ok then
		warn("[CombatService]", serviceName .. "." .. fnName, "failed:", result)
		return false, nil
	end
	return true, result
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function heroDef(player: Player): any
	local ok, profile = call("DataService", "getProfile", player)
	local id = if ok and profile then profile.activeHero else Heroes.Starting
	local def = (Heroes :: any)[id]
	if type(def) ~= "table" or not def.playable then
		def = (Heroes :: any)[Heroes.Starting]
	end
	return def
end

local function skillFor(player: Player, slotKey: string): SkillDef?
	local hero = heroDef(player)
	local skillId = hero.skills and hero.skills[slotKey]
	return if skillId then (Skills :: any)[skillId] else nil
end

local function isUnlocked(player: Player, id: string): boolean
	local Progression = services().ProgressionService
	if Progression == nil then
		return id == "attack" or id == "dodge"
	end
	local ok, result = call("ProgressionService", "isUnlocked", player, id)
	return ok and result == true
end

local function isPrologue(player: Player): boolean
	local ok, result = call("ZoneService", "isPrologue", player)
	return ok and result == true
end

local function rewindFor(player: Player): number
	return Damage.rewindSeconds(Combat.Lag.interpDelay, player:GetNetworkPing(), Combat.Lag.maxRewind)
end

local function sameRoomAsPoint(player: Player, x: number, z: number): boolean
	local AntiCheat = services().AntiCheatService
	return AntiCheat == nil or AntiCheat.inRoomBounds(player, x, z)
end

---------------------------------------------------------------------------------------------
-- CombatEvents (per player, 20 Hz)

local function pushEvent(priv: Priv, kind: number, flags: number, id: number, amount: number)
	if priv.eventCount >= MAX_QUEUED_EVENTS then
		return
	end
	local n = priv.eventCount + 1
	local e = priv.events[n]
	if e == nil then
		e = { kind = 0, flags = 0, id = 0, amount = 0 }
		priv.events[n] = e
	end
	e.kind = kind
	e.flags = flags
	e.id = id
	e.amount = amount
	priv.eventCount = n
end

local function flushEvents(remote: UnreliableRemoteEvent)
	for player, priv in privs do
		if priv.eventCount > 0 then
			local buf = CombatEventCodec.encode(priv.events, priv.eventCount, Budgets.MaxUnreliableBytes)
			priv.eventCount = 0
			if buf and player.Parent == Players then
				remote:FireClient(player, buf)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Health

local function sendHealth(player: Player, priv: Priv)
	local ps = priv.ps
	priv.lastHealthSentAt = os.clock()
	priv.healthDirty = false
	-- Round up so a living hero never shows 0.
	StateEvents.send(player, SE.Health, { hp = math.ceil(ps.hp), maxHp = ps.maxHp })
end

local function computeSpeed(priv: Priv, now: number): (number, number)
	local ps = priv.ps
	if priv.hub then
		return Combat.HubMoveSpeed, Combat.HubMoveSpeed
	end
	local base = Combat.MoveSpeed * Damage.moveSpeedMult(priv.totals[Stat.MoveSpeed] or 0, Combat.MoveSpeedCapPct)
	local allowance = base
	if now < priv.slowedUntil then
		allowance *= Combat.Status.slowMult
	end
	local speed = allowance
	if not ps.alive or now < priv.stunnedUntil then
		speed = 0
	elseif now < priv.attackHoldUntil then
		speed *= Combat.AttackMoveMult
	end
	-- The speed check uses the allowance (no attack-hold or stun reduction): those last under
	-- a second and replicate late, so counting them would only flag laggy kids.
	return speed, if ps.alive then allowance else base
end

local function applySpeed(player: Player, priv: Priv, now: number)
	local speed, allowance = computeSpeed(priv, now)
	priv.ps.moveSpeed = speed
	if speed ~= priv.appliedWalkSpeed then
		local hum = humanoidOf(player)
		if hum then
			hum.WalkSpeed = speed
			priv.appliedWalkSpeed = speed
		end
	end
	if allowance ~= priv.appliedAllowance then
		priv.appliedAllowance = allowance
		local AntiCheat = services().AntiCheatService
		if AntiCheat then
			AntiCheat.setMoveAllowance(player, allowance)
		end
	end
end

local function clearPlayerActions(player: Player)
	for i = #pendingHits, 1, -1 do
		if pendingHits[i].player == player then
			table.remove(pendingHits, i)
		end
	end
	for i = #storms, 1, -1 do
		if storms[i].player == player then
			table.remove(storms, i)
		end
	end
end

local function rootHeight(player: Player): number
	local root = rootOf(player)
	local hum = humanoidOf(player)
	if root == nil or hum == nil then
		return 3
	end
	if hum.RigType == Enum.HumanoidRigType.R6 then
		return root.Size.Y / 2 + 2 -- R6 legs are 2 studs
	end
	return hum.HipHeight + root.Size.Y / 2
end

local function moveCharacter(player: Player, x: number, z: number)
	local character = player.Character
	local root = rootOf(player)
	if character == nil or root == nil then
		return
	end
	local AntiCheat = services().AntiCheatService
	if AntiCheat then
		AntiCheat.allowTeleport(player)
	end
	local look = root.CFrame.LookVector
	local pos = Vector3.new(x, rootHeight(player) + 0.05, z)
	local flat = Vector3.new(look.X, 0, look.Z)
	local cf = if flat.Magnitude > 1e-3 then CFrame.lookAt(pos, pos + flat.Unit) else CFrame.new(pos)
	character:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
end

local function respawnPoint(player: Player): (number, number)
	local Zone = services().ZoneService
	if Zone and Zone.getRespawnPoint then
		local ok, x, z = pcall(Zone.getRespawnPoint, player)
		if ok and Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z) then
			return x, z
		end
	end
	local ps = privs[player]
	return if ps then ps.ps.x else 0, if ps then ps.ps.z else 0
end

local function die(player: Player, priv: Priv)
	local ps = priv.ps
	if not ps.alive then
		return
	end
	ps.alive = false
	ps.hp = 0
	ps.deathsInRoom += 1
	clearPlayerActions(player)
	local delay = if isPrologue(player) then Combat.Respawn.prologueDelay else Combat.Respawn.delay
	StateEvents.send(player, SE.Died, { respawnIn = delay })
	sendHealth(player, priv)
	applySpeed(player, priv, os.clock())
	fire(diedListeners, player)
	if priv.respawnThread then
		pcall(task.cancel, priv.respawnThread)
		priv.respawnThread = nil
	end
	if priv.moveOnCharacter then
		return -- the Humanoid died: Roblox loads a new character and onCharacterAdded respawns
	end
	priv.respawnThread = task.delay(delay, function()
		priv.respawnThread = nil
		if player.Parent == Players and not priv.ps.alive and privs[player] == priv then
			local x, z = respawnPoint(player)
			CombatService.respawnAt(player, x, z)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Orbs

local function spawnOrbsFor(player: Player, x: number, z: number, count: number)
	if count <= 0 then
		return
	end
	local now = os.clock()
	for i = 1, count do
		nextOrbId = nextOrbId % 4294967295 + 1
		local ox, oz = x, z
		if count > 1 then
			local a = (i - 1) / count * 2 * math.pi
			ox += math.cos(a) * ORB_RING_RADIUS
			oz += math.sin(a) * ORB_RING_RADIUS
		end
		table.insert(orbs, { id = nextOrbId, player = player, x = ox, z = oz, expiresAt = now + Combat.Orb.lifetime })
		StateEvents.send(player, SE.OrbDropped, { orbId = nextOrbId, x = ox, z = oz })
	end
end

local function updateOrbs(now: number)
	local i = 1
	while i <= #orbs do
		local orb = orbs[i]
		local priv = privs[orb.player]
		local remove = false
		local heal = 0
		local expired = false
		if priv == nil then
			remove = true
		elseif now >= orb.expiresAt then
			remove = true
			expired = true
		else
			local ps = priv.ps
			local r = Combat.Orb.pickupRadius
			-- Orbs wait for a hurt hero instead of being wasted at full Health.
			if ps.alive and ps.hp < ps.maxHp and Shapes2D.distSq(ps.x, ps.z, orb.x, orb.z) <= r * r then
				remove = true
				heal = math.floor(ps.maxHp * Combat.Orb.heal + 0.5)
			end
		end
		if remove then
			orbs[i] = orbs[#orbs]
			orbs[#orbs] = nil
			if priv and expired then
				-- Its own event: the client fades it out in place (no pickup sound, no fly-in).
				StateEvents.send(orb.player, SE.OrbExpired, { orbId = orb.id })
			elseif priv then
				StateEvents.send(orb.player, SE.OrbTaken, { orbId = orb.id, heal = heal })
				CombatService.healPlayer(orb.player, heal)
			end
		else
			i += 1
		end
	end
end

local function onEnemyDied(record: Record, _killer: Player?)
	if record.boss then
		return -- boss orbs come from the phase change (AIService)
	end
	for player, priv in privs do
		local ps = priv.ps
		if ps.combatEnabled and sameRoomAsPoint(player, record.x, record.z) then
			if record.elite then
				spawnOrbsFor(player, record.x, record.z, Combat.Orb.eliteCount)
			elseif isUnlocked(player, "healthOrbs") then
				if priv.orbOwed then
					priv.orbOwed = false
					priv.firstOrbDone = true
					spawnOrbsFor(player, record.x, record.z, 1)
				elseif priv.rng:chance(Combat.Orb.normalKillChance) then
					spawnOrbsFor(player, record.x, record.z, 1)
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Hitting enemies

local function hitEnemy(player: Player, priv: Priv, record: Record, skill: SkillDef, fromX: number, fromZ: number)
	local Entity = services().EntityService
	if record.state == Protocol.EntityState.Dead or Entity.isInvulnerable(record) then
		return
	end
	local hero = heroDef(player)
	local levelMult = Damage.levelSkillMult(priv.level, Combat.SkillDamagePerLevel)
	local crit = Damage.critChance(priv.totals[Stat.Crit] or 0, Combat.CritCapPct)
	local raw, isCrit = Damage.rollHit(
		hero.baseDamage,
		priv.totals[Stat.Damage] or 0,
		skill.coef,
		levelMult,
		crit,
		priv.rng:next(),
		Combat.CritMult
	)
	local amount = math.max(1, math.floor(raw * record.damageTakenMult + 0.5))
	local killed = Entity.applyDamage(record, amount, player)
	priv.ps.lastCombatAt = os.clock()

	local flags = 0
	if isCrit then
		flags += CFlag.Crit
	end
	if record.boss then
		flags += CFlag.Boss
	end
	if killed then
		flags += CFlag.Kill
	end
	pushEvent(priv, Kind.Damage, flags + CFlag.Mine, record.id, amount)
	-- Allies see it too (hidden by default; first to go when a packet is full).
	for other, otherPriv in privs do
		if other ~= player and otherPriv.ps.combatEnabled and sameRoomAsPoint(other, record.x, record.z) then
			pushEvent(otherPriv, Kind.Damage, flags + CFlag.Ally, record.id, amount)
		end
	end
	fire(hitListeners, player, record, amount, isCrit)

	if not killed then
		if skill.stun and skill.stun > 0 then
			Entity.stun(record, skill.stun)
		end
		if skill.knockback and skill.knockback > 0 then
			Entity.knockback(record, record.x - fromX, record.z - fromZ, skill.knockback)
		end
	end
end

-- Everything overlapping a ground circle (also the Spinning Storm aura), on rewound positions.
local function hitCircle(player: Player, priv: Priv, skill: SkillDef, cx: number, cz: number, radius: number)
	local Entity = services().EntityService
	local n = Entity.queryCircle(cx, cz, radius, hitScratch, rewindFor(player))
	for i = 1, n do
		hitEnemy(player, priv, hitScratch[i], skill, cx, cz)
	end
end

local function hitArc(player: Player, priv: Priv, skill: SkillDef, dirX: number, dirZ: number)
	local Entity = services().EntityService
	local ps = priv.ps
	local range = skill.range or 0
	local half = math.rad(skill.halfAngleDeg or 180)
	local rewind = rewindFor(player)
	-- The circle query is a cheap superset; the arc test then uses the same rewound positions.
	local n = Entity.queryCircle(ps.x, ps.z, range, hitScratch, rewind)
	for i = 1, n do
		local r = hitScratch[i]
		local ex, ez = Entity.positionAt(r, rewind)
		if Shapes2D.arcHits(ps.x, ps.z, dirX, dirZ, range, half, ex, ez, r.radius) then
			hitEnemy(player, priv, r, skill, ps.x, ps.z)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Auto-aim

local function autoAimTarget(priv: Priv, range: number): Record?
	local Entity = services().EntityService
	local ps = priv.ps
	local n = 0
	for _, r in Entity.getAll() do
		n += 1
		local c = candidates[n]
		if c == nil then
			c = { id = 0, x = 0, z = 0, r = 0, hp = 0, isBoss = false }
			candidates[n] = c
		end
		c.id = r.id
		c.x = r.x
		c.z = r.z
		c.r = r.radius
		c.hp = if r.maxHp > 0 then r.hp / r.maxHp else 0
		c.isBoss = r.boss
	end
	local fx, fz = ps.facingX, ps.facingZ
	if fx == 0 and fz == 0 then
		fz = -1 -- rooms run along -Z
	end
	local id =
		AutoAim.pick(ps.x, ps.z, fx, fz, range, HALF_CONE, Combat.AutoAim.fallbackRadius, candidates, n, priv.stickyId)
	return if id ~= 0 then Entity.get(id) else nil
end

---------------------------------------------------------------------------------------------
-- Skills

local function reject(player: Player, slot: number, reason: string, readyIn: number)
	StateEvents.send(player, SE.SkillRejected, { slot = slot, reason = reason, readyIn = math.max(0, readyIn) })
end

local function effectiveCooldown(priv: Priv, slotKey: string, skill: SkillDef): number
	local pct = priv.totals[Stat.Cooldown] or 0
	if slotKey == "attack" then
		return (skill.interval or 0.5) * Damage.attackIntervalMult(pct, Combat.CooldownCapPct)
	end
	return skill.cooldown * Damage.cooldownMult(pct, Combat.CooldownCapPct)
end

local function onUseSkill(player: Player, slot: number, aimX: number, aimZ: number)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local ps = priv.ps
	local now = os.clock()
	local slotKey = Protocol.SlotKey[slot]
	if not ps.alive then
		return reject(player, slot, "dead", 0)
	elseif not ps.combatEnabled then
		return reject(player, slot, "hub", 0)
	elseif now < priv.stunnedUntil then
		return reject(player, slot, "stunned", priv.stunnedUntil - now)
	elseif not isUnlocked(player, slotKey) then
		return reject(player, slot, "locked", 0)
	end
	local skill = skillFor(player, slotKey)
	if skill == nil then
		return reject(player, slot, "locked", 0)
	end
	local ready = priv.readyAt[slotKey] or 0
	if now < ready - Combat.CooldownGrace then
		return reject(player, slot, "cooldown", ready - now)
	end

	-- Aim: a real point from the client, or auto-aim when it sent the hero's own position.
	local ox, oz = ps.x, ps.z
	local tx, tz = aimX, aimZ
	local dirX, dirZ, dist = Shapes2D.normalize(tx - ox, tz - oz)
	local reach = skill.castRange or skill.range or skill.radius or Combat.AutoAim.fallbackRadius
	local autoAimed = false
	if dist < AIM_EPSILON then
		local target = autoAimTarget(priv, reach)
		if target then
			tx, tz = target.x, target.z
			priv.stickyId = target.id
		else
			local fx, fz = ps.facingX, ps.facingZ
			if fx == 0 and fz == 0 then
				fz = -1
			end
			local d = if skill.castRange then skill.castRange * Combat.AutoAim.defaultReach else 1
			tx, tz = ox + fx * d, oz + fz * d
		end
		dirX, dirZ, dist = Shapes2D.normalize(tx - ox, tz - oz)
		autoAimed = true
	end
	if dist == 0 then
		dirX, dirZ = ps.facingX, ps.facingZ
	end
	if skill.castRange then
		if not autoAimed and dist > skill.castRange + Combat.AimRangeTolerance then
			return reject(player, slot, "range", 0)
		end
		tx, tz = Shapes2D.clampToRange(ox, oz, tx, tz, skill.castRange)
	end

	-- Base the next ready time on the scheduled one, so "early by the grace" never adds up.
	priv.readyAt[slotKey] = math.max(now, ready) + effectiveCooldown(priv, slotKey, skill)
	if slotKey == "attack" then
		priv.attackHoldUntil = now + Combat.AttackHoldWindow
	end

	if skill.shape == "arc" then
		hitArc(player, priv, skill, dirX, dirZ)
	elseif skill.shape == "circle" then
		if skill.travel and skill.travel > 0 then
			-- Leap Slam: the client flies the hero to the aim point; let the speed check allow it.
			local AntiCheat = services().AntiCheatService
			if AntiCheat then
				AntiCheat.grantBurst(player, skill.travel + Combat.AimRangeTolerance)
			end
		end
		table.insert(pendingHits, { player = player, at = now + (skill.delay or 0), skill = skill, x = tx, z = tz })
	elseif skill.shape == "aura" then
		table.insert(storms, { player = player, endsAt = now + (skill.duration or 0), nextTick = now, skill = skill })
	end
	applySpeed(player, priv, now)
	fire(skillListeners, player, slotKey)
end

local function updateSkills(now: number)
	local i = 1
	while i <= #pendingHits do
		local h = pendingHits[i]
		if now >= h.at then
			table.remove(pendingHits, i)
			local priv = privs[h.player]
			if priv and priv.ps.alive and priv.ps.combatEnabled then
				hitCircle(h.player, priv, h.skill, h.x, h.z, h.skill.radius or 0)
			end
		else
			i += 1
		end
	end
	i = 1
	while i <= #storms do
		local s = storms[i]
		local priv = privs[s.player]
		if priv == nil or not priv.ps.alive or now > s.endsAt then
			table.remove(storms, i)
		else
			if now >= s.nextTick then
				s.nextTick += s.skill.tickInterval or 0.3
				hitCircle(s.player, priv, s.skill, priv.ps.x, priv.ps.z, s.skill.radius or 0)
			end
			i += 1
		end
	end
end

---------------------------------------------------------------------------------------------
-- Dodge

local function sendDodged(player: Player, priv: Priv, now: number)
	local rechargeIn = if priv.dodgeCharges < Skills.Dodge.charges then priv.dodgeRechargeAt - now else 0
	StateEvents.send(player, SE.Dodged, { chargesLeft = priv.dodgeCharges, rechargeIn = math.max(0, rechargeIn) })
end

local function updateDodge(player: Player, priv: Priv, now: number)
	if priv.dodgeCharges < Skills.Dodge.charges and now >= priv.dodgeRechargeAt then
		priv.dodgeCharges += 1
		priv.dodgeRechargeAt = now + Skills.Dodge.recharge
		sendDodged(player, priv, now)
	end
end

-- The direction is not needed here: the client rolls its own character (client network
-- ownership); the server only grants invulnerability and the speed-check burst.
local function onDodge(player: Player, _dirX: number, _dirZ: number)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local ps = priv.ps
	local now = os.clock()
	updateDodge(player, priv, now)
	if not ps.alive or not ps.combatEnabled or now < priv.stunnedUntil or priv.dodgeCharges < 1 then
		sendDodged(player, priv, now) -- resync the client's pips
		return
	end
	if priv.dodgeCharges >= Skills.Dodge.charges then
		priv.dodgeRechargeAt = now + Skills.Dodge.recharge
	end
	priv.dodgeCharges -= 1
	local rewind = rewindFor(player)
	ps.invulnerableUntil = math.max(ps.invulnerableUntil, now + Skills.Dodge.invulnerable + rewind)
	local AntiCheat = services().AntiCheatService
	if AntiCheat then
		AntiCheat.grantBurst(player, Skills.Dodge.burstStuds)
	end
	local perfect = false
	local AI = services().AIService
	if AI and AI.secondsUntilHit then
		local ok, t = pcall(AI.secondsUntilHit, player)
		perfect = ok and type(t) == "number" and t <= Skills.Dodge.perfectWindow + rewind
	end
	if perfect then
		pushEvent(priv, Kind.PerfectDodge, CFlag.Mine, 0, 0)
	end
	sendDodged(player, priv, now)
	fire(dodgeListeners, player, perfect)
end

---------------------------------------------------------------------------------------------
-- Per-player lifecycle

local function newPriv(player: Player): Priv
	local hero = (Heroes :: any)[Heroes.Starting]
	local ps: PlayerState = {
		player = player,
		userId = player.UserId,
		alive = true,
		hp = hero.startHealth,
		maxHp = hero.startHealth,
		x = 0,
		z = 0,
		facingX = 0,
		facingZ = -1,
		invulnerableUntil = 0,
		lastCombatAt = 0,
		deathsInRoom = 0,
		moveSpeed = Combat.MoveSpeed,
		combatEnabled = true,
	}
	return {
		ps = ps,
		trove = Trove.new(),
		readyAt = {},
		attackHoldUntil = 0,
		stunnedUntil = 0,
		slowedUntil = 0,
		dodgeCharges = Skills.Dodge.charges,
		dodgeRechargeAt = 0,
		stickyId = 0,
		rng = Rng.new(Random.new():NextInteger(1, 2 ^ 31 - 1)),
		events = {},
		eventCount = 0,
		hub = false,
		level = 1,
		totals = ZERO_TOTALS :: { number },
		lastHealthSentAt = 0,
		healthDirty = false,
		orbOwed = false,
		firstOrbDone = false,
		appliedWalkSpeed = -1,
		appliedAllowance = -1,
		charTrove = Trove.new(),
		respawnThread = nil,
		moveOnCharacter = false,
	}
end

local function onCharacterAdded(player: Player, priv: Priv, character: Model)
	local ps = priv.ps
	priv.appliedWalkSpeed = -1
	priv.charTrove:Clean()
	local hum = character:WaitForChild("Humanoid", 10)
	if hum == nil or not hum:IsA("Humanoid") or player.Character ~= character then
		return
	end
	-- Health lives on the server state; the Humanoid only dies to the void (fell off the map).
	priv.charTrove:Connect(hum.Died, function()
		if player.Character == character and priv.ps.alive then
			priv.moveOnCharacter = true
			die(player, priv)
		end
	end)
	if not ps.alive or priv.moveOnCharacter then
		if priv.respawnThread then
			pcall(task.cancel, priv.respawnThread)
			priv.respawnThread = nil
		end
		task.defer(function()
			if player.Character == character then
				priv.moveOnCharacter = false
				local x, z = respawnPoint(player)
				CombatService.respawnAt(player, x, z)
			end
		end)
	end
	applySpeed(player, priv, os.clock())
end

local function onPlayerAdded(player: Player)
	if privs[player] then
		return
	end
	local priv = newPriv(player)
	priv.charTrove = priv.trove:Extend()
	privs[player] = priv
	table.insert(stateList, priv.ps)
	priv.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(player, priv, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, priv, player.Character)
	end
end

local function onPlayerRemoving(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	if priv.respawnThread then
		pcall(task.cancel, priv.respawnThread)
	end
	priv.trove:Clean()
	clearPlayerActions(player)
	for i = #orbs, 1, -1 do
		if orbs[i].player == player then
			table.remove(orbs, i)
		end
	end
	local idx = table.find(stateList, priv.ps)
	if idx then
		table.remove(stateList, idx)
	end
	privs[player] = nil
end

---------------------------------------------------------------------------------------------
-- Heartbeat

local function updatePlayer(player: Player, priv: Priv, now: number, dt: number)
	local ps = priv.ps
	local root = rootOf(player)
	if root then
		local cf = root.CFrame
		local p, look = cf.Position, cf.LookVector
		ps.x, ps.z = p.X, p.Z
		local fx, fz, len = Shapes2D.normalize(look.X, look.Z)
		if len > 0 then
			ps.facingX, ps.facingZ = fx, fz
		end
	end
	updateDodge(player, priv, now)

	-- Out-of-combat regen (01 §6).
	if ps.alive and ps.hp < ps.maxHp and now - ps.lastCombatAt >= Combat.Regen.delay then
		ps.hp = math.min(ps.maxHp, ps.hp + ps.maxHp * Combat.Regen.perSecond * dt)
		priv.healthDirty = true
	end
	if priv.healthDirty and (ps.hp >= ps.maxHp or now - priv.lastHealthSentAt >= HEALTH_SEND_INTERVAL) then
		sendHealth(player, priv)
	end
	applySpeed(player, priv, now)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function CombatService.Init(reg: Types.Registry)
	registry = reg
end

function CombatService.Start()
	local s = services()
	local remote = Remotes.get().CombatEvents

	local AntiCheat = s.AntiCheatService
	if AntiCheat then
		AntiCheat.onUseSkill(onUseSkill)
		AntiCheat.onDodge(onDodge)
	else
		warn("[CombatService] AntiCheatService missing: skills and dodge are not wired")
	end
	if s.EntityService then
		s.EntityService.onDied(onEnemyDied)
	end
	if s.DataService then
		s.DataService.onProfileLoaded(function(player: Player, _profile: any)
			CombatService.refreshStats(player)
			CombatService.healFull(player)
		end)
	end
	-- ProgressionService already refreshes us on gear changes and level-ups; only listen
	-- ourselves when it is missing, so stats are never refreshed twice per change.
	if s.ProgressionService == nil and s.InventoryService then
		s.InventoryService.onStatsChanged(CombatService.refreshStats)
	end
	if s.ZoneService and s.ZoneService.onRoomChanged then
		s.ZoneService.onRoomChanged(function(player: Player, _roomId: string)
			local priv = privs[player]
			if priv then
				priv.ps.deathsInRoom = 0
			end
		end)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local eventAcc, orbAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		for player, priv in privs do
			updatePlayer(player, priv, now, dt)
		end
		if #pendingHits > 0 or #storms > 0 then
			updateSkills(now)
		end
		orbAcc += dt
		if orbAcc >= ORB_TICK then
			orbAcc = 0
			if #orbs > 0 then
				updateOrbs(now)
			end
		end
		eventAcc += dt
		if eventAcc >= COMBAT_EVENT_STEP then
			eventAcc = 0
			flushEvents(remote)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function CombatService.getPlayerState(player: Player): Types.PlayerCombatState?
	local priv = privs[player]
	return if priv then priv.ps else nil
end

function CombatService.getPlayerStates(): { Types.PlayerCombatState }
	return stateList
end

function CombatService.damagePlayer(player: Player, amount: number, source: Types.EnemyRecord?): boolean
	local priv = privs[player]
	if priv == nil or not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return false
	end
	local ps = priv.ps
	local now = os.clock()
	if not ps.alive or not ps.combatEnabled or now < ps.invulnerableUntil then
		return false
	end
	if source and source.harmless then
		return false
	end

	-- Crowd Brace (Brann's Special): less damage with enough enemies close by.
	local hero = heroDef(player)
	local special = hero.special
	local nearby = 0
	local Entity = services().EntityService
	if special and Entity then
		nearby = Entity.queryCircle(ps.x, ps.z, special.radius, braceScratch, 0)
	end
	local dmg = if special
		then Damage.incoming(amount, nearby, special.minEnemies, special.damageTakenMult, 1)
		else math.max(1, math.floor(amount + 0.5))

	ps.hp = math.max(0, ps.hp - dmg)
	ps.lastCombatAt = now
	local flags = CFlag.Mine
	if source and source.boss then
		flags += CFlag.Boss
	end
	pushEvent(priv, Kind.PlayerHit, flags, 0, dmg)
	sendHealth(player, priv)

	-- Prologue: the first time under 60% Health, the next kill drops an orb (05 §2 2:30).
	if
		not priv.firstOrbDone
		and not priv.orbOwed
		and ps.hp < ps.maxHp * Combat.Orb.firstOrbBelow
		and isPrologue(player)
		and isUnlocked(player, "healthOrbs")
	then
		priv.orbOwed = true
	end
	if ps.hp <= 0 then
		die(player, priv)
	end
	return true
end

function CombatService.healPlayer(player: Player, amount: number)
	local priv = privs[player]
	if priv == nil or not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local ps = priv.ps
	if not ps.alive or ps.hp >= ps.maxHp then
		return
	end
	local before = ps.hp
	ps.hp = math.min(ps.maxHp, ps.hp + amount)
	local healed = math.floor(ps.hp - before + 0.5)
	if healed > 0 then
		pushEvent(priv, Kind.Heal, CFlag.Mine, 0, healed)
	end
	sendHealth(player, priv)
end

function CombatService.healFull(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	CombatService.healPlayer(player, priv.ps.maxHp - priv.ps.hp)
end

function CombatService.dropOrbs(x: number, z: number, count: number, player: Player?)
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return
	end
	if player then
		if privs[player] then
			spawnOrbsFor(player, x, z, count)
		end
		return
	end
	for p, priv in privs do
		if priv.ps.combatEnabled and sameRoomAsPoint(p, x, z) then
			spawnOrbsFor(p, x, z, count)
		end
	end
end

function CombatService.applyStatus(player: Player, status: number, duration: number)
	local priv = privs[player]
	if priv == nil or not Shapes2D.isFiniteNumber(duration) or duration <= 0 then
		return
	end
	local now = os.clock()
	if status == Protocol.Status.Slow then
		priv.slowedUntil = math.max(priv.slowedUntil, now + duration)
		StateEvents.send(player, SE.Status, { status = status, duration = duration, mult = Combat.Status.slowMult })
	elseif status == Protocol.Status.Stun then
		local d = math.min(duration, Combat.Status.playerStunMax)
		priv.stunnedUntil = math.max(priv.stunnedUntil, now + d)
		StateEvents.send(player, SE.Status, { status = status, duration = d })
	else
		return
	end
	applySpeed(player, priv, now)
end

function CombatService.refreshStats(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local ok, level = call("ProgressionService", "getLevel", player)
	if not ok or type(level) ~= "number" then
		local okHero, heroSave = call("DataService", "getActiveHero", player)
		level = if okHero and heroSave then heroSave.level else 1
	end
	priv.level = level
	local okTotals, totals = call("InventoryService", "getStatTotals", player)
	priv.totals = if okTotals and type(totals) == "table" then totals else ZERO_TOTALS :: { number }

	local hero = heroDef(player)
	local ps = priv.ps
	local newMax = Damage.maxHealth(hero.startHealth, level, Combat.HealthPerLevel, priv.totals[Stat.Health] or 0)
	if ps.alive then
		-- More max Health arrives filled (level-up, better gear); less never kills.
		local gained = math.max(0, newMax - ps.maxHp)
		ps.hp = math.clamp(ps.hp + gained, 1, newMax)
	end
	ps.maxHp = newMax
	applySpeed(player, priv, os.clock())
	sendHealth(player, priv)
end

function CombatService.setHubMode(player: Player, on: boolean)
	local priv = privs[player]
	if priv == nil then
		return
	end
	priv.hub = on
	priv.ps.combatEnabled = not on
	if on then
		clearPlayerActions(player)
		priv.slowedUntil = 0
		priv.stunnedUntil = 0
		priv.attackHoldUntil = 0
	end
	applySpeed(player, priv, os.clock())
end

function CombatService.respawnAt(player: Player, x: number, z: number)
	local priv = privs[player]
	if priv == nil or not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return
	end
	if priv.respawnThread and priv.respawnThread ~= coroutine.running() then
		pcall(task.cancel, priv.respawnThread)
	end
	priv.respawnThread = nil
	local ps = priv.ps
	local now = os.clock()
	ps.alive = true
	ps.hp = ps.maxHp
	ps.invulnerableUntil = now + RESPAWN_INVULNERABLE
	table.clear(priv.readyAt)
	priv.dodgeCharges = Skills.Dodge.charges
	priv.slowedUntil = 0
	priv.stunnedUntil = 0
	priv.attackHoldUntil = 0
	moveCharacter(player, x, z)
	ps.x, ps.z = x, z
	StateEvents.send(player, SE.Respawned, { x = x, z = z, hp = ps.hp })
	sendHealth(player, priv)
	sendDodged(player, priv, now)
	applySpeed(player, priv, now)
end

function CombatService.onDodge(fn: (Player, boolean) -> ()): () -> ()
	return addListener(dodgeListeners, fn)
end

function CombatService.onSkillUsed(fn: (Player, string) -> ()): () -> ()
	return addListener(skillListeners, fn)
end

function CombatService.onPlayerDied(fn: (Player) -> ()): () -> ()
	return addListener(diedListeners, fn)
end

function CombatService.onEnemyHit(fn: (Player, Types.EnemyRecord, number, boolean) -> ()): () -> ()
	return addListener(hitListeners, fn)
end

return CombatService
