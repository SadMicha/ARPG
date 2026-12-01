--!strict
-- Hero combat (01 §2-§9, §14; 02 §2, §7; 06 §16-§17): both heroes' four skills (Brann's and
-- Mox's) and Dodge, the Special (Crowd Brace, Buddy Bot + Gizmo rebuild), Sparks and Legendaries
-- via the per-player loadout (Logic/Sparks -> Logic/Legendary -> Logic/CastPlan), "uses",
-- cooldowns, auto-aim, 2D hit tests with lag rewind, damage and crits, the hero's Health
-- (server-owned, never the Humanoid's), health orbs, death, co-op revive rings and party wipes,
-- the party combat level, player statuses, movement speed, and the per-player CombatEvents stream.
--
-- Everything that reaches this module from a client already passed AntiCheatService (types,
-- NaN/inf, rate). Here we check game rules: unlocked, alive, not stunned, cooldown, range.
-- Enemy Health party scaling lives in EntityService (SpawnOpts.partyMult); enemy damage is not
-- party-scaled (04 §7.3). Loot and XP are per player in LootService/ProgressionService, fed by
-- EntityService.onDied with the killer we pass in (summon kills credit the owner).
--
-- Beta: Vela (Quick Shot / Split Shot / Through Shot, Arrow Rain, Hop Back + Decoy, Constellation +
-- Hunter's Mark, the Star Count Special). Every player projectile is resolved at cast time with
-- Logic/ProjectilePath: one spawn event carries the whole path, each hit lands when the bolt would
-- arrive, and nothing is streamed. The 6 new Legendary powers (Gleamfork chains, Frostlace slows,
-- Skywatch marks, Shellheart shield, Stargazer rain, Comet trail), Lumi's Lantern (more Health and
-- damage for one boss attempt), the Zoomies speed multiplier, and the Coralcrest tide pools (the
-- zone tells us which circles are live: setTidePools).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Skills = require(Shared.Config.Skills)
local Heroes = require(Shared.Config.Heroes)
local SparksConfig = require(Shared.Config.Sparks)
local Summons = require(Shared.Config.Summons)
local Legendaries = require(Shared.Config.Legendaries)
local Combat = require(Shared.Config.Combat)
local Budgets = require(Shared.Config.Budgets)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Damage = require(Shared.Logic.Damage)
local AutoAim = require(Shared.Logic.AutoAim)
local CombatEventCodec = require(Shared.Logic.CombatEventCodec)
local Rng = require(Shared.Logic.Rng)
local Sparks = require(Shared.Logic.Sparks)
local Legendary = require(Shared.Logic.Legendary)
local CastPlan = require(Shared.Logic.CastPlan)
local ProjectilePath = require(Shared.Logic.ProjectilePath)
local Coralcrest = require(Shared.Config.Coralcrest)
local Trove = require(Shared.Util.Trove)

local AIM_EPSILON = Combat.AutoAim.aimEpsilon
local RESPAWN_INVULNERABLE = Combat.Respawn.invulnerableSeconds
local ORB_RING_RADIUS = Combat.Orb.ringRadius
local ORB_TICK = Combat.Orb.tickSeconds
local REVIVE_TICK = Combat.Respawn.reviveCheckSeconds

-- Not in Config yet (reported as contract gaps).
local HEALTH_SEND_INTERVAL = 0.25 -- regen Health events at most this often (network budget)
local MAX_QUEUED_EVENTS = 255 -- per player per 50 ms window (u8 count in the codec)
local WRENCH_SPREAD_DEG = 12 -- angle between extra wrenches (Twinspark Gloves)
local WRENCH_DEFAULT_RANGE = 22
local GIZMO_CHECK_SECONDS = 0.25 -- how often a missing Gizmo is (re)built
local GIZMO_SPAWN_OFFSET = 3 -- studs beside Mox where Gizmo appears
local LINE_IMPACT_SPACING = Combat.LineImpactSpacing
local WIPE_BACKSTOP_SECONDS = 1 -- party wipe: our own respawn fires this long after ZoneService's
local MARK_LINGER_SECONDS = 1 -- Hunter's Mark stays this long after the last beam
local POOL_STATUS_EVERY = 1 -- seconds between two Slow Status events while standing in a tide pool
local MIN_SPEED_MULT, MAX_SPEED_MULT = 0.25, 2 -- sane range for setSpeedMult (Zoomies = 1.25)
local MIN_LANTERN_MULT, MAX_LANTERN_MULT = 1, 3 -- the Lantern only ever helps

-- Projectile kinds per skill (wire enum); unknown projectile skills fly as wrenches.
local PROJECTILE_KIND: { [string]: number } = {
	BoltWrench = Protocol.ProjectileKind.Wrench,
	QuickShot = Protocol.ProjectileKind.StarBolt,
	HopBack = Protocol.ProjectileKind.HopBolt,
}
-- The Comet Boots trail hits like a skill with no extras (no stun, knockback, slow or chain).
local COMET_TRAIL: { [string]: any } = table.freeze({ id = "CometTrail", slot = "dodge" })

local Stat = Protocol.Stat
local Kind = Protocol.CombatEventKind
local CFlag = Protocol.CombatFlag
local SE = Protocol.StateEvent
local PlayerAttr = Protocol.PlayerAttr

local COMBAT_EVENT_STEP = 1 / Budgets.CombatEventsHz
local HALF_CONE = math.rad(Combat.AutoAim.coneDeg / 2)
local ZERO_TOTALS = table.freeze({ 0, 0, 0, 0, 0 })

type PlayerState = Types.PlayerCombatState
type Record = Types.EnemyRecord
type Def = { [string]: any } -- a resolved skill def (Sparks + Legendary applied)

-- Lying in a co-op revive ring (01 §9).
type Down = {
	x: number,
	z: number,
	roomId: string,
	endsAt: number,
	progress: number, -- seconds an ally has stood in the ring
	byUserId: number,
}

type Priv = {
	ps: PlayerState,
	trove: Trove.Trove,
	readyAt: { [string]: number }, -- slotKey -> os.clock() when ready
	uses: { [string]: number }, -- slotKey -> uses left (skills with `charges`)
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
	combatLevel: number?, -- party raise to the zone base level (nil = own level)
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
	keepCooldowns: boolean, -- the Humanoid died (void fall or Reset): the next respawn refunds nothing
	-- Loadout (Alpha)
	heroId: string,
	hero: any, -- Config/Heroes entry of the active hero
	loadout: { [string]: Def }, -- slotKey -> resolved def
	special: { [string]: any }, -- the hero's Special with its Spark applied
	hooks: Legendary.Hooks,
	attackCount: number, -- Heavy Third
	lastResetAt: number?, -- Prismcatch Charm
	secondWindReadyAt: number,
	gizmoRebuildAt: number, -- os.clock(); 0 = as soon as possible
	down: Down?,
	-- Beta
	starCount: number, -- Vela's Star Count: Attack shots since the last Star Bolt
	chainCount: number, -- Gleamfork: Attack hits since the last chain
	lanternHp: number, -- Lumi's Lantern max Health mult (1 = off)
	lanternDmg: number, -- Lumi's Lantern damage mult (1 = off)
	speedMult: number, -- Zoomies Twist (1 = off)
	shield: number, -- Shellheart Plate shield left
	shieldUntil: number, -- os.clock()
	shieldReadyAt: number, -- os.clock(): the internal cooldown
	poolStatusAt: number, -- os.clock() of the last tide-pool Slow event
}

type PendingHit = {
	player: Player,
	at: number,
	skill: Def,
	x: number,
	z: number,
	radius: number,
	coef: number,
	pull: boolean,
	summonKind: string?,
	maxActive: number,
	durationMult: number,
}

type ProjHit = {
	player: Player,
	at: number,
	target: Record,
	skill: Def,
	fromX: number,
	fromZ: number,
	coef: number,
}

-- Star Burst: the Star Bolt explodes where it stops (burstRadius 0 = no burst).
type ProjEnd = {
	at: number,
	id: number,
	hit: boolean,
	owner: Player,
	players: { Player },
	skill: Def?,
	burstX: number,
	burstZ: number,
	burstRadius: number,
	burstCoef: number,
}

-- Arrow Rain: ticks on a ground circle (Stargazer Grips: the circle follows the hero).
type Rain = {
	player: Player,
	skill: Def,
	x: number,
	z: number,
	radius: number,
	nextTick: number,
	endsAt: number,
	follow: boolean,
}

-- Constellation: star beams on the marked enemies.
type Beams = {
	player: Player,
	skill: Def,
	marks: { Record },
	nextAt: number,
	left: number,
}

-- Comet Boots: a cyan line along the dodge that hurts enemies standing on it.
type Trail = {
	player: Player,
	ax: number,
	az: number,
	bx: number,
	bz: number,
	halfWidth: number,
	coef: number,
	tick: number,
	nextTick: number,
	endsAt: number,
}

-- A live tide-pool set in one room (Coralcrest): circles that Slow (and optionally hurt).
type Hazard = { circles: { { number } }, slowSeconds: number, damage: number }

type Storm = {
	player: Player,
	endsAt: number,
	nextTick: number,
	skill: Def,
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
local projHits: { ProjHit } = {}
local projEnds: { ProjEnd } = {}
local storms: { Storm } = {}
local rains: { Rain } = {}
local beams: { Beams } = {}
local trails: { Trail } = {}
local orbs: { Orb } = {}
local liveProjectiles: { [Player]: number } = {}
local nextOrbId = 0
local hazards: { [string]: Hazard } = {} -- roomId -> live tide pools

-- Hunter's Mark: marked enemies take more damage from everyone (weak keys: dead records vanish).
local markMult: { [Record]: number } = setmetatable({} :: any, { __mode = "k" })
local markUntil: { [Record]: number } = setmetatable({} :: any, { __mode = "k" })

-- Per-frame player room cache (ally damage numbers; tide pools).
local frameNo = 0
local roomFrame: { [Player]: number } = {}
local roomCached: { [Player]: string } = {}

-- Reused scratch arrays (no per-cast allocations in the hot path).
local hitScratch: { Record } = {}
local braceScratch: { Record } = {}
local chainScratch: { Record } = {}
local trailScratch: { Record } = {}
local candidates: { AutoAim.Candidate } = {}
-- ProjectilePath targets for one cast: the list is cleared and refilled, the tables are pooled.
local targetList: { ProjectilePath.Target } = {}
local targetPool: { ProjectilePath.Target } = {}
local targetRecs: { [number]: Record } = {}
local probeEvent: CombatEventCodec.Event = { kind = 0, flags = 0, id = 0, amount = 0 }

local dodgeListeners: { (Player, boolean) -> () } = {}
local skillListeners: { (Player, string) -> () } = {}
local diedListeners: { (Player) -> () } = {}
local hitListeners: { (Player, Record, number, boolean) -> () } = {}
local revivedListeners: { (Player, Player) -> () } = {}
local wipedListeners: { (string) -> () } = {}

---------------------------------------------------------------------------------------------
-- Small helpers

local function services(): { [string]: any }
	return registry.Services
end

local function entity(): any
	return registry.Services.EntityService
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

local function playerRoom(player: Player): string
	local ok, room = call("ZoneService", "getPlayerRoom", player)
	return if ok and type(room) == "string" then room else ""
end

-- playerRoom, asked at most once per frame per player (hot: every hit reports to allies).
local function roomOf(player: Player): string
	if roomFrame[player] ~= frameNo then
		roomFrame[player] = frameNo
		roomCached[player] = playerRoom(player)
	end
	return roomCached[player] or ""
end

-- Everyone in the same run (solo: { player }). Used for revive rings and wipes.
local function runPlayers(player: Player): { Player }
	local ok, list = call("ZoneService", "getRunPlayers", player)
	if ok and type(list) == "table" then
		return list
	end
	return { player }
end

-- Who sees events about a room (Dev place: only that run's players; EntityService decides).
local function audience(roomId: string): { Player }
	local Entity = entity()
	if Entity and Entity.audience then
		return Entity.audience(roomId)
	end
	return Players:GetPlayers()
end

local function sendToRoom(roomId: string, kind: number, payload: { [string]: any })
	for _, p in audience(roomId) do
		StateEvents.send(p, kind, payload)
	end
end

-- Health and skill damage use the zone base level for lower party members (04 §3.4).
local function effectiveLevel(priv: Priv): number
	local raise = priv.combatLevel
	if Combat.RaiseToZoneBase and raise then
		return math.max(priv.level, raise)
	end
	return priv.level
end

---------------------------------------------------------------------------------------------
-- Loadout (Sparks -> Legendary -> CastPlan)

local function activeHeroId(player: Player): string
	local ok, profile = call("DataService", "getProfile", player)
	local id = if ok and profile then profile.activeHero else Heroes.Starting
	local def = (Heroes :: any)[id]
	if type(def) ~= "table" or not def.playable then
		return Heroes.Starting
	end
	return id
end

local function sparkPicks(player: Player): { [string]: string }
	local ok, picks = call("ProgressionService", "getSparks", player)
	if ok and type(picks) == "table" then
		return picks
	end
	local okHero, heroSave = call("DataService", "getActiveHero", player)
	if okHero and heroSave and type(heroSave.sparks) == "table" then
		return heroSave.sparks
	end
	return {}
end

local function wornLegendaries(player: Player): { number }
	local ok, lps = call("InventoryService", "wornLegendaries", player)
	if ok and type(lps) == "table" then
		return lps
	end
	-- Fallback until InventoryService.wornLegendaries lands: read the active hero's gear.
	local out: { number } = {}
	local okHero, heroSave = call("DataService", "getActiveHero", player)
	if okHero and heroSave and type(heroSave.gear) == "table" then
		for _, item in heroSave.gear do
			if type(item) == "table" and type(item.lp) == "number" and item.lp > 0 then
				table.insert(out, item.lp)
			end
		end
	end
	return out
end

local function buildLoadout(player: Player, priv: Priv)
	local heroId = activeHeroId(player)
	local hero = (Heroes :: any)[heroId]
	local heroSparks = (SparksConfig :: any)[heroId]
	local picks = sparkPicks(player)
	local effects = Legendary.effectsFor(heroId, wornLegendaries(player), Legendaries.List :: any)
	local loadout: { [string]: Def } = {}
	for _, slotKey in Protocol.SlotKey do
		local base = (Skills :: any)[hero.skills[slotKey]]
		if base then
			local def = Sparks.applyPick(base, if heroSparks then heroSparks[slotKey] else nil, picks[slotKey])
			def = Legendary.resolveSkill(def, effects)
			-- The CI budget test proves this never triggers; the clamp is the runtime backstop.
			if def.projectiles then
				def.projectiles = math.min(def.projectiles, Budgets.MaxProjectilesPerCast)
			end
			loadout[slotKey] = table.freeze(def)
		end
	end
	priv.heroId = heroId
	priv.hero = hero
	priv.loadout = loadout
	priv.special = Sparks.applyPick(hero.special or {}, if heroSparks then heroSparks.special else nil, picks.special)
	local hooks = Legendary.resolveHooks(effects)
	local icd = hooks.cooldownResetIcd
	if icd then
		-- 06 §22: a cooldown reset can never fire twice inside the lockout.
		hooks.cooldownResetIcd = math.max(icd, Budgets.CooldownResetLockout)
	end
	priv.hooks = hooks
end

-- Gizmo's taunt (Bodyguard Spark) lives on its record so AIService can read it without us.
local function applySpecialToGizmo(priv: Priv, gizmo: Record)
	local special = priv.special
	gizmo.aiData.taunt = special.taunt == true
	gizmo.aiData.tauntRadius = special.tauntRadius
end

---------------------------------------------------------------------------------------------
-- CombatEvents (per player, 20 Hz)

-- A full window (Vela volleys, Constellation beams, a 4-player fight) keeps what matters: a new
-- event replaces a queued one of lower priority (ally numbers first, then plain own numbers), the
-- same order the codec drops in. Crits, hits on the hero and boss numbers always get through.
local function pushEvent(priv: Priv, kind: number, flags: number, id: number, amount: number)
	local e: CombatEventCodec.Event
	if priv.eventCount >= MAX_QUEUED_EVENTS then
		probeEvent.kind, probeEvent.flags = kind, flags
		local p = CombatEventCodec.priority(probeEvent)
		local victim: CombatEventCodec.Event? = nil
		local victimP = p
		for i = 1, priv.eventCount do
			local q = CombatEventCodec.priority(priv.events[i])
			if q < victimP then
				victim, victimP = priv.events[i], q
				if q == 0 then
					break
				end
			end
		end
		if victim == nil then
			return
		end
		e = victim
	else
		local n = priv.eventCount + 1
		local slot = priv.events[n]
		if slot == nil then
			slot = { kind = 0, flags = 0, id = 0, amount = 0 }
			priv.events[n] = slot
		end
		e = slot
		priv.eventCount = n
	end
	e.kind = kind
	e.flags = flags
	e.id = id
	e.amount = amount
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

-- Vela's Star Count pips: the HUD shows the server's count, not a guess from local presses.
local function sendStarCount(player: Player, priv: Priv)
	StateEvents.send(player, SE.CombatMarks, { starCount = priv.starCount })
end

local function sendHealth(player: Player, priv: Priv)
	local ps = priv.ps
	priv.lastHealthSentAt = os.clock()
	priv.healthDirty = false
	-- Round up so a living hero never shows 0.
	local hp = math.ceil(ps.hp)
	local shield = if priv.shield > 0 then math.ceil(priv.shield) else nil
	StateEvents.send(player, SE.Health, { hp = hp, maxHp = ps.maxHp, shield = shield })
	-- Allies' party portraits read these (HUDController); same throttle as the event.
	player:SetAttribute(PlayerAttr.Health, hp)
	player:SetAttribute(PlayerAttr.MaxHealth, ps.maxHp)
end

local function computeSpeed(priv: Priv, now: number): (number, number)
	local ps = priv.ps
	if priv.hub then
		return Combat.HubMoveSpeed, Combat.HubMoveSpeed
	end
	local base = Combat.MoveSpeed
		* Damage.moveSpeedMult(priv.totals[Stat.MoveSpeed] or 0, Combat.MoveSpeedCapPct)
		* priv.speedMult -- Zoomies: the speed check (AntiCheat allowance) follows it too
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
	for i = #projHits, 1, -1 do
		if projHits[i].player == player then
			table.remove(projHits, i)
		end
	end
	for i = #storms, 1, -1 do
		if storms[i].player == player then
			table.remove(storms, i)
		end
	end
	for i = #rains, 1, -1 do
		if rains[i].player == player then
			table.remove(rains, i)
		end
	end
	for i = #beams, 1, -1 do
		if beams[i].player == player then
			table.remove(beams, i)
		end
	end
	for i = #trails, 1, -1 do
		if trails[i].player == player then
			table.remove(trails, i)
		end
	end
end

local function despawnSummons(player: Player)
	local Entity = entity()
	if Entity and Entity.despawnSummons then
		Entity.despawnSummons(player, nil)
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
	local look = root.CFrame.LookVector
	local pos = Vector3.new(x, rootHeight(player) + 0.05, z)
	local flat = Vector3.new(look.X, 0, look.Z)
	local cf = if flat.Magnitude > 1e-3 then CFrame.lookAt(pos, pos + flat.Unit) else CFrame.new(pos)
	local AntiCheat = services().AntiCheatService
	if AntiCheat then
		AntiCheat.allowTeleport(player, cf)
	end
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

local function cancelRespawn(priv: Priv)
	if priv.respawnThread and priv.respawnThread ~= coroutine.running() then
		pcall(task.cancel, priv.respawnThread)
	end
	priv.respawnThread = nil
end

local function scheduleRespawn(player: Player, priv: Priv, delay: number)
	cancelRespawn(priv)
	priv.respawnThread = task.delay(delay, function()
		priv.respawnThread = nil
		if player.Parent == Players and not priv.ps.alive and privs[player] == priv then
			local x, z = respawnPoint(player)
			CombatService.respawnAt(player, x, z)
		end
	end)
end

local function sendRing(player: Player, d: Down, now: number)
	sendToRoom(d.roomId, SE.ReviveRing, {
		userId = player.UserId,
		x = d.x,
		z = d.z,
		secondsLeft = math.max(0, d.endsAt - now),
		progress = math.clamp(d.progress / Combat.Respawn.reviveStandSeconds, 0, 1),
	})
end

local function clearRing(player: Player, d: Down)
	sendToRoom(d.roomId, SE.ReviveRing, { userId = player.UserId, x = d.x, z = d.z, secondsLeft = 0, progress = 0 })
end

-- Whole party down (01 §9): everyone respawns at the room entrance; AIService resets the boss
-- phase (it listens to onPartyWiped), ZoneService may respawn everyone earlier itself.
local function checkWipe(player: Player)
	local list = runPlayers(player)
	if #list < 2 then
		return
	end
	for _, p in list do
		local pv = privs[p]
		if pv and pv.ps.alive then
			return
		end
	end
	local roomId = playerRoom(player)
	for _, p in list do
		local pv = privs[p]
		if pv then
			local d = pv.down
			if d then
				pv.down = nil
				clearRing(p, d)
			end
			-- ZoneService respawns the party at the entrance after wipeRespawnDelay; this is only the
			-- backstop (respawnAt cancels it), so it waits a little longer.
			scheduleRespawn(p, pv, Combat.Respawn.wipeRespawnDelay + WIPE_BACKSTOP_SECONDS)
			StateEvents.send(p, SE.Died, { respawnIn = Combat.Respawn.wipeRespawnDelay })
		end
	end
	fire(wipedListeners, roomId)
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
	despawnSummons(player)
	local now = os.clock()
	local coop = not priv.moveOnCharacter and #runPlayers(player) >= 2
	if coop then
		-- Co-op: lie in a revive ring instead of respawning (no button, no remote).
		local d: Down = {
			x = ps.x,
			z = ps.z,
			roomId = playerRoom(player),
			endsAt = now + Combat.Respawn.coopRingSeconds,
			progress = 0,
			byUserId = 0,
		}
		priv.down = d
		StateEvents.send(player, SE.Died, { respawnIn = Combat.Respawn.coopRingSeconds + Combat.Respawn.delay })
		sendRing(player, d, now)
	else
		local delay = if isPrologue(player) then Combat.Respawn.prologueDelay else Combat.Respawn.delay
		StateEvents.send(player, SE.Died, { respawnIn = delay })
		if not priv.moveOnCharacter then
			scheduleRespawn(player, priv, delay)
		else
			cancelRespawn(priv) -- the Humanoid died: Roblox loads a new character and we respawn there
		end
	end
	sendHealth(player, priv)
	applySpeed(player, priv, now)
	fire(diedListeners, player)
	if coop then
		checkWipe(player)
	elseif not isPrologue(player) and #runPlayers(player) == 1 then
		-- A solo hero going down IS a whole-party wipe (01 §9 "Boss fights"): ZoneService resets the
		-- boss phase and counts it for Lumi's Lantern. Without this the Lantern never lit for solo
		-- players, most of the audience (playtest 2026-12-01). The prologue keeps its own assist.
		fire(wipedListeners, playerRoom(player))
	end
end

local function revive(player: Player, priv: Priv, by: Player)
	local d = priv.down
	if d == nil then
		return
	end
	priv.down = nil
	priv.keepCooldowns = false -- a revive never refunds cooldowns anyway
	cancelRespawn(priv)
	local ps = priv.ps
	local now = os.clock()
	ps.alive = true
	ps.hp = math.max(1, math.floor(ps.maxHp * Combat.Respawn.reviveHealth + 0.5))
	ps.invulnerableUntil = now + RESPAWN_INVULNERABLE
	priv.stunnedUntil = 0
	priv.slowedUntil = 0
	clearRing(player, d)
	sendToRoom(d.roomId, SE.Revived, { userId = player.UserId, byUserId = by.UserId })
	StateEvents.send(player, SE.Respawned, { x = ps.x, z = ps.z, hp = ps.hp })
	sendHealth(player, priv)
	applySpeed(player, priv, now)
	fire(revivedListeners, player, by)
end

local function updateRings(now: number)
	for player, priv in privs do
		local d = priv.down
		if d then
			if now >= d.endsAt then
				-- Nobody came: respawn at the room entrance after the normal delay (01 §9.3).
				priv.down = nil
				clearRing(player, d)
				scheduleRespawn(player, priv, Combat.Respawn.delay)
			else
				local rescuer: Player? = nil
				local r2 = Combat.Respawn.reviveRadius * Combat.Respawn.reviveRadius
				for _, p in runPlayers(player) do
					local pv = privs[p]
					if
						p ~= player
						and pv
						and pv.ps.alive
						and pv.ps.combatEnabled
						and Shapes2D.distSq(pv.ps.x, pv.ps.z, d.x, d.z) <= r2
						and sameRoomAsPoint(p, d.x, d.z)
					then
						rescuer = p
						break
					end
				end
				-- Progress pauses (never resets) when the ally steps out: kinder for kids.
				if rescuer then
					d.progress += REVIVE_TICK
					d.byUserId = rescuer.UserId
				end
				if rescuer and d.progress >= Combat.Respawn.reviveStandSeconds then
					revive(player, priv, rescuer)
				else
					sendRing(player, d, now)
				end
			end
		end
	end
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

local function onEnemyDied(record: Record, killer: Player?)
	-- Prismcatch Charm (03 §4): an Elite kill resets the killer's cooldowns, ICD >= the lockout.
	if killer and record.elite then
		local kp = privs[killer]
		local icd = if kp then kp.hooks.cooldownResetIcd else nil
		if kp and icd then
			local now = os.clock()
			if Legendary.canReset(kp.lastResetAt, now, icd) then
				kp.lastResetAt = now
				CombatService.resetCooldowns(killer)
			end
		end
	end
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

-- Queues the damage numbers for the attacker (Mine) and the allies who can see it (Ally).
local function reportHit(player: Player, priv: Priv, record: Record, amount: number, isCrit: boolean, killed: boolean)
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
		if other ~= player and otherPriv.ps.combatEnabled then
			local room = roomOf(other)
			if room == record.roomId or (room == "" and sameRoomAsPoint(other, record.x, record.z)) then
				pushEvent(otherPriv, Kind.Damage, flags + CFlag.Ally, record.id, amount)
			end
		end
	end
	fire(hitListeners, player, record, amount, isCrit)
end

-- Damage taken multiplier from everyone: the prologue assist (damageTakenMult) × Hunter's Mark.
local function takenMult(record: Record): number
	local mult = record.damageTakenMult
	local m = markMult[record]
	if m then
		local untilAt = markUntil[record]
		if untilAt and os.clock() < untilAt then
			mult *= m
		else
			markMult[record] = nil
			markUntil[record] = nil
		end
	end
	return mult
end

local hitEnemy: (
	player: Player,
	priv: Priv,
	record: Record,
	coef: number,
	skill: Def,
	fromX: number,
	fromZ: number,
	noChain: boolean?
) -> boolean

-- Gleamfork: the hit jumps to the nearest other enemies around the one just hit (plain hits).
local function chainFrom(player: Player, priv: Priv, record: Record, skill: Def, coef: number)
	local Entity = entity()
	local targets = math.min(skill.chainTargets or 0, Budgets.MaxChainTargets)
	local range = skill.chainRange or 0
	if targets <= 0 or range <= 0 then
		return
	end
	local n = Entity.queryCircle(record.x, record.z, range, chainScratch, 0)
	for _ = 1, targets do
		local best, bestI, bestD = nil :: Record?, 0, math.huge
		for i = 1, n do
			local r = chainScratch[i]
			if r ~= record and r.roomId == record.roomId and r.state ~= Protocol.EntityState.Dead then
				local d = Shapes2D.distSq(record.x, record.z, r.x, r.z)
				if d < bestD then
					best, bestI, bestD = r, i, d
				end
			end
		end
		if best == nil then
			break
		end
		-- Swap the pick out of the candidate range so the next pass skips it.
		chainScratch[bestI] = chainScratch[n]
		n -= 1
		hitEnemy(player, priv, best, coef, skill, record.x, record.z, true)
	end
end

-- One skill hit on one enemy. Returns true when it died.
hitEnemy = function(
	player: Player,
	priv: Priv,
	record: Record,
	coef: number,
	skill: Def,
	fromX: number,
	fromZ: number,
	noChain: boolean?
): boolean
	local Entity = entity()
	if
		record.state == Protocol.EntityState.Dead
		or Entity.get(record.id) ~= record
		or Entity.isInvulnerable(record)
	then
		return false
	end
	local levelMult = Damage.levelSkillMult(effectiveLevel(priv), Combat.SkillDamagePerLevel)
	local crit = Damage.critChance(priv.totals[Stat.Crit] or 0, Combat.CritCapPct)
	local raw, isCrit = Damage.rollHit(
		priv.hero.baseDamage,
		priv.totals[Stat.Damage] or 0,
		coef,
		levelMult,
		crit,
		priv.rng:next(),
		Combat.CritMult
	)
	local amount = math.max(1, math.floor(raw * takenMult(record) * priv.lanternDmg + 0.5))
	local killed = Entity.applyDamage(record, amount, player)
	priv.ps.lastCombatAt = os.clock()
	reportHit(player, priv, record, amount, isCrit, killed)

	if not killed then
		local stun = skill.stun
		if type(stun) == "number" and stun > 0 then
			Entity.stun(record, stun)
		end
		local kb = skill.knockback
		if type(kb) == "number" and kb > 0 then
			Entity.knockback(record, record.x - fromX, record.z - fromZ, kb)
		end
		-- Sticky Rain / Frostlace Hood.
		local slow = skill.slowOnHit
		if type(slow) == "number" and slow > 0 then
			Entity.slow(record, slow)
		end
	end
	local every = skill.chainEveryNth
	if not noChain and type(every) == "number" and every > 0 then
		priv.chainCount += 1
		if priv.chainCount >= every then
			priv.chainCount = 0
			chainFrom(player, priv, record, skill, coef)
		end
	end
	return killed
end

-- Everything overlapping a ground circle (also auras and stomps), on rewound positions.
local function hitCircle(player: Player, priv: Priv, skill: Def, coef: number, cx: number, cz: number, radius: number)
	local Entity = entity()
	local n = Entity.queryCircle(cx, cz, radius, hitScratch, rewindFor(player))
	for i = 1, n do
		hitEnemy(player, priv, hitScratch[i], coef, skill, cx, cz)
	end
end

local function pullAround(cx: number, cz: number, radius: number, studs: number)
	local Entity = entity()
	local n = Entity.queryCircle(cx, cz, radius, hitScratch, 0)
	for i = 1, n do
		Entity.pull(hitScratch[i], cx, cz, studs)
	end
end

local function hitArc(player: Player, priv: Priv, skill: Def, coef: number, dirX: number, dirZ: number)
	local Entity = entity()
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
			hitEnemy(player, priv, r, coef, skill, ps.x, ps.z)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Auto-aim

local function autoAimTarget(priv: Priv, range: number): Record?
	local Entity = entity()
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
-- Player projectiles (Logic/ProjectilePath, §3.6): paths and hits are resolved now, every hit is
-- applied when the projectile would arrive, and clients fly the same path. Never streamed.

-- Fills targetList with every enemy whose (rewound) circle overlaps the reach circle.
local function gatherTargets(cx: number, cz: number, reach: number, rewind: number)
	local Entity = entity()
	table.clear(targetList)
	table.clear(targetRecs)
	local n = Entity.queryCircle(cx, cz, reach, hitScratch, rewind)
	for i = 1, n do
		local r = hitScratch[i]
		local t = targetPool[i]
		if t == nil then
			t = { id = 0, x = 0, z = 0, r = 0 }
			targetPool[i] = t
		end
		t.id = r.id
		t.x, t.z = Entity.positionAt(r, rewind)
		t.r = r.radius
		targetList[i] = t
		targetRecs[r.id] = r
	end
end

local function targetById(id: number): ProjectilePath.Target?
	for _, t in targetList do
		if t.id == id then
			return t
		end
	end
	return nil
end

type Launch = {
	skill: Def,
	coef: number,
	speed: number,
	kind: number,
	burstRadius: number,
	burstCoef: number,
}

-- Sends one projectile along `path` and queues its hits (distance along the path / speed).
local function launch(player: Player, path: { number }, hits: { ProjectilePath.Hit }, l: Launch, now: number)
	local Entity = entity()
	local ox, oz = path[1], path[2]
	for _, h in hits do
		local rec = targetRecs[h.id]
		if rec then
			table.insert(projHits, {
				player = player,
				at = now + h.at / l.speed,
				target = rec,
				skill = l.skill,
				fromX = ox,
				fromZ = oz,
				coef = l.coef,
			})
		end
	end
	local viewers = audience(roomOf(player))
	local id = Entity.nextProjectileId()
	Entity.sendProjectile(viewers, {
		op = "spawn",
		id = id,
		kind = l.kind,
		ownerUserId = player.UserId,
		path = path,
		speed = l.speed,
	})
	liveProjectiles[player] = (liveProjectiles[player] or 0) + 1
	local n = #path
	table.insert(projEnds, {
		at = now + ProjectilePath.length(path) / l.speed,
		id = id,
		hit = #hits > 0,
		owner = player,
		players = viewers,
		skill = l.skill,
		burstX = path[n - 1],
		burstZ = path[n],
		burstRadius = l.burstRadius,
		burstCoef = l.burstCoef,
	})
end

-- Live player projectiles stay under the budget: extra bolts are skipped, never the cast.
local function projectileCount(player: Player, skill: Def): number
	local plan = CastPlan.plan(skill)
	local count = math.clamp(plan.projectiles, 1, Budgets.MaxProjectilesPerCast)
	local live = liveProjectiles[player] or 0
	return math.max(1, math.min(count, Budgets.MaxPlayerProjectiles - live))
end

-- Bolt Wrench: first enemy on the line, then ProjectilePath.bounce; Boomerang flies the hops
-- back (withReturn) and hits the enemy before the last one again on the way.
local function castWrench(player: Player, priv: Priv, skill: Def, dirX: number, dirZ: number, now: number)
	local ps = priv.ps
	local count = projectileCount(player, skill)
	local range = skill.castRange or WRENCH_DEFAULT_RANGE
	local halfWidth = skill.width or 1
	local bounces = skill.bounces or 0
	local bounceRange = skill.bounceRange or 0
	gatherTargets(ps.x, ps.z, range + bounceRange * (bounces + 1) + halfWidth, rewindFor(player))
	local l: Launch = {
		skill = skill,
		coef = skill.coef,
		speed = skill.projectileSpeed or 60,
		kind = PROJECTILE_KIND[skill.id] or Protocol.ProjectileKind.Wrench,
		burstRadius = 0,
		burstCoef = 0,
	}
	local dirs = ProjectilePath.fan(dirX, dirZ, count, WRENCH_SPREAD_DEG * (count - 1))
	for _, d in dirs do
		local straight = ProjectilePath.straight(ps.x, ps.z, d[1], d[2], range)
		local firstHits, flown = ProjectilePath.hitsAlong(straight, halfWidth, targetList, false)
		local path, hits = flown, firstHits
		local first = if #firstHits > 0 then targetById(firstHits[1].id) else nil
		if first then
			path, hits =
				ProjectilePath.bounce(ps.x, ps.z, first, targetList, bounces, bounceRange, Budgets.ProjectileHopsMax)
		end
		if skill.returns then
			local walked = ProjectilePath.length(path)
			local n = #hits
			if n >= 2 then
				local last, prev = hits[n], hits[n - 1]
				local back = math.sqrt(Shapes2D.distSq(last.x, last.z, prev.x, prev.z))
				table.insert(hits, { id = prev.id, at = walked + back, x = prev.x, z = prev.z })
			end
			path = ProjectilePath.withReturn(path)
		end
		launch(player, path, hits, l, now)
	end
end

-- Vela's bolts (Quick Shot / Split Shot / Through Shot, Hop Back): a fan of straight bolts. Every
-- Star Count shot turns the middle bolt into a fat Star Bolt that goes through (Star Burst: it
-- explodes where it stops).
local function castBolts(
	player: Player,
	priv: Priv,
	skill: Def,
	slotKey: string,
	dirX: number,
	dirZ: number,
	now: number
)
	local ps = priv.ps
	local count = projectileCount(player, skill)
	local range = skill.castRange or WRENCH_DEFAULT_RANGE
	local halfWidth = skill.width or 1
	local special = priv.special
	local star = false
	local every = special.every
	if slotKey == "attack" and type(every) == "number" and every > 0 and special.coefMult then
		priv.starCount += 1
		if priv.starCount >= every then
			priv.starCount = 0
			star = true
		end
		sendStarCount(player, priv)
	end
	gatherTargets(ps.x, ps.z, range + math.max(halfWidth, special.width or 0), rewindFor(player))
	local normal: Launch = {
		skill = skill,
		coef = skill.coef,
		speed = skill.projectileSpeed or 60,
		kind = PROJECTILE_KIND[skill.id] or Protocol.ProjectileKind.StarBolt,
		burstRadius = 0,
		burstCoef = 0,
	}
	local pierce = skill.pierce == true
	local dirs = ProjectilePath.fan(dirX, dirZ, count, skill.spreadDeg or 0)
	local middle = (#dirs + 1) // 2
	for i, d in dirs do
		local path = ProjectilePath.straight(ps.x, ps.z, d[1], d[2], range)
		if star and i == middle then
			local hits, flown =
				ProjectilePath.hitsAlong(path, special.width or halfWidth, targetList, special.pierce ~= false)
			launch(player, flown, hits, {
				skill = skill,
				coef = skill.coef * (special.coefMult or 1),
				speed = special.projectileSpeed or normal.speed,
				kind = Protocol.ProjectileKind.BigStarBolt,
				burstRadius = special.burstRadius or 0,
				burstCoef = special.burstCoef or 0,
			}, now)
		else
			local hits, flown = ProjectilePath.hitsAlong(path, halfWidth, targetList, pierce)
			launch(player, flown, hits, normal, now)
		end
	end
end

local function updateProjectiles(now: number)
	local i = 1
	while i <= #projHits do
		local h = projHits[i]
		if now >= h.at then
			projHits[i] = projHits[#projHits]
			projHits[#projHits] = nil
			local priv = privs[h.player]
			if priv and priv.ps.combatEnabled then
				hitEnemy(h.player, priv, h.target, h.coef, h.skill, h.fromX, h.fromZ)
			end
		else
			i += 1
		end
	end
	local Entity = entity()
	i = 1
	while i <= #projEnds do
		local e = projEnds[i]
		if now >= e.at then
			projEnds[i] = projEnds[#projEnds]
			projEnds[#projEnds] = nil
			local live = liveProjectiles[e.owner]
			if live then
				if live > 1 then
					liveProjectiles[e.owner] = live - 1
				else
					liveProjectiles[e.owner] = nil
				end
			end
			Entity.sendProjectile(e.players, { op = "end", id = e.id, hit = e.hit })
			local priv = privs[e.owner]
			local skill = e.skill
			if e.burstRadius > 0 and skill and priv and priv.ps.combatEnabled then
				hitCircle(e.owner, priv, skill, e.burstCoef, e.burstX, e.burstZ, e.burstRadius) -- Star Burst
			end
		else
			i += 1
		end
	end
end

---------------------------------------------------------------------------------------------
-- Skills

local function reject(player: Player, slot: number, reason: string, readyIn: number)
	StateEvents.send(player, SE.SkillRejected, { slot = slot, reason = reason, readyIn = math.max(0, readyIn) })
end

local function effectiveCooldown(priv: Priv, slotKey: string, skill: Def): number
	local pct = priv.totals[Stat.Cooldown] or 0
	if slotKey == "attack" then
		return (skill.interval or 0.5) * Damage.attackIntervalMult(pct, Combat.CooldownCapPct)
	end
	return (skill.cooldown or 0) * Damage.cooldownMult(pct, Combat.CooldownCapPct)
end

-- Ground circle skills: Leap Slam, Anvil Drop (+ Triple Drop / Anvil Wall), Magnet Mine.
local function castCircle(
	player: Player,
	_priv: Priv,
	skill: Def,
	tx: number,
	tz: number,
	dirX: number,
	dirZ: number,
	now: number
)
	local plan = CastPlan.plan(skill)
	if skill.travel and skill.travel > 0 then
		-- Leap Slam: the client flies the hero to the aim point; let the speed check allow it.
		local AntiCheat = services().AntiCheatService
		if AntiCheat then
			AntiCheat.grantBurst(player, skill.travel + Combat.AimRangeTolerance)
		end
	end
	if plan.pulls then
		-- Magnet Mine / Thundernap Hammer: drag enemies in now, and once more right before the hit.
		pullAround(tx, tz, skill.pullRadius, skill.pullStuds)
	end
	local radius = skill.radius or 0
	local impacts = math.max(1, plan.impacts)
	local spacing = radius * LINE_IMPACT_SPACING
	for i = 1, impacts do
		local offset = if skill.pattern == "line" then (i - (impacts + 1) / 2) * spacing else 0
		table.insert(pendingHits, {
			player = player,
			at = now + (skill.delay or 0),
			skill = skill,
			x = tx + dirX * offset,
			z = tz + dirZ * offset,
			radius = radius,
			coef = skill.coef,
			pull = plan.pulls,
			-- Anvil Wall: the (single) anvil stays as a taunting summon.
			summonKind = if i == 1 then plan.summonKind else nil,
			maxActive = plan.maxActive,
			durationMult = plan.summonDurationMult,
		})
	end
end

local function spawnFromPlan(
	player: Player,
	kind: string,
	x: number,
	z: number,
	maxActive: number,
	durationMult: number,
	skill: Def
): Record?
	local Entity = entity()
	if Entity == nil or Entity.spawnSummon == nil then
		return nil
	end
	local r = Entity.spawnSummon(player, kind, x, z, { maxActive = maxActive, durationMult = durationMult })
	if r then
		-- Zap Turret: turret shots jump to `chain` nearby enemies (AIService reads it).
		r.aiData.chain = skill.chain or 0
	end
	return r
end

local function castBuff(player: Player, _priv: Priv, skill: Def): boolean
	local Entity = entity()
	local gizmo = if Entity and Entity.getGizmo then Entity.getGizmo(player) else nil
	if gizmo == nil then
		return false
	end
	local mega = Summons.gizmo.mega
	gizmo.aiData.megaUntil = Entity.simTime(gizmo.roomId) + (skill.duration or 0)
	gizmo.aiData.megaDef = skill
	gizmo.aiData.nextStompAt = Entity.simTime(gizmo.roomId)
	gizmo.damageTakenMult = mega.takenMult
	Entity.setScale(gizmo, mega.scale)
	-- A giant Gizmo would be refused by its own Health later: top it up when it grows.
	gizmo.hp = gizmo.maxHp
	return true
end

-- Arrow Rain: ticks of `coef` on a circle for `duration` (Long Rain: longer; Sticky Rain and
-- Frostlace: slowOnHit; Stargazer Grips: the circle stays on the hero).
local function castRain(player: Player, priv: Priv, skill: Def, tx: number, tz: number, now: number)
	local follow = skill.followCaster == true
	local start = now + (skill.delay or 0)
	table.insert(rains, {
		player = player,
		skill = skill,
		x = if follow then priv.ps.x else tx,
		z = if follow then priv.ps.z else tz,
		radius = skill.radius or 0,
		nextTick = start,
		endsAt = start + (skill.duration or 0),
		follow = follow,
	})
end

-- Constellation: marks the nearest enemies (Big Sky / Skywatch: more), then beams hit each of
-- them `beamsPerMark` times. Hunter's Mark: marked enemies take more damage from everyone.
-- Returns false when nothing is in reach (the cast is refunded).
local function castMarks(player: Player, priv: Priv, skill: Def, now: number): boolean
	local Entity = entity()
	local ps = priv.ps
	local want = math.min(math.floor(skill.marks or 0), Budgets.MaxMarksPerCast)
	if want <= 0 then
		return false
	end
	local room = roomOf(player)
	local n = Entity.queryCircle(ps.x, ps.z, skill.castRange or 0, hitScratch, 0)
	local marks: { Record } = {}
	for _ = 1, want do
		local best, bestI, bestD = nil :: Record?, 0, math.huge
		for i = 1, n do
			local r = hitScratch[i]
			if room == "" or r.roomId == room then
				local d = Shapes2D.distSq(ps.x, ps.z, r.x, r.z)
				if d < bestD then
					best, bestI, bestD = r, i, d
				end
			end
		end
		if best == nil then
			break
		end
		table.insert(marks, best)
		hitScratch[bestI] = hitScratch[n]
		n -= 1
	end
	if #marks == 0 then
		return false
	end
	local interval = skill.beamInterval or 0.3
	local count = math.max(1, math.floor(skill.beamsPerMark or 1))
	local taken = skill.markTakenMult
	if type(taken) == "number" and taken > 1 then
		local untilAt = now + interval * count + MARK_LINGER_SECONDS
		for _, r in marks do
			markMult[r] = math.max(markMult[r] or 1, taken)
			markUntil[r] = math.max(markUntil[r] or 0, untilAt)
		end
	end
	table.insert(beams, { player = player, skill = skill, marks = marks, nextAt = now + interval, left = count })
	return true
end

-- Comet Boots: a damaging line along the roll.
local function startTrail(player: Player, priv: Priv, dirX: number, dirZ: number, now: number)
	local hook = priv.hooks.dodgeTrail
	if hook == nil then
		return
	end
	local ps = priv.ps
	local dx, dz = dirX, dirZ
	if dx == 0 and dz == 0 then
		dx, dz = ps.facingX, ps.facingZ
	end
	local len = Skills.Dodge.distance
	table.insert(trails, {
		player = player,
		ax = ps.x,
		az = ps.z,
		bx = ps.x + dx * len,
		bz = ps.z + dz * len,
		halfWidth = hook.width,
		coef = hook.coef,
		tick = math.max(hook.tickInterval, 0.05),
		nextTick = now,
		endsAt = now + hook.seconds,
	})
end

local function onUseSkill(player: Player, slot: number, aimX: number, aimZ: number)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local AntiCheat = services().AntiCheatService
	if AntiCheat and AntiCheat.noteInput then
		AntiCheat.noteInput(player) -- skill input counts against the AFK timer (04 §7.1)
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
	local skill = priv.loadout[slotKey]
	if skill == nil then
		return reject(player, slot, "locked", 0)
	end

	-- Cooldown and "uses" (Double Leap / Two Mines): the cooldown starts at the first use of a
	-- full set; when it ends, every use comes back.
	local ready = priv.readyAt[slotKey] or 0
	local maxUses = math.max(1, math.floor(skill.charges or 1))
	local prevReady, prevUses = priv.readyAt[slotKey], priv.uses[slotKey]
	if maxUses == 1 then
		if now < ready - Combat.CooldownGrace then
			return reject(player, slot, "cooldown", ready - now)
		end
		-- Base the next ready time on the scheduled one, so "early by the grace" never adds up.
		priv.readyAt[slotKey] = math.max(now, ready) + effectiveCooldown(priv, slotKey, skill)
	else
		local uses = priv.uses[slotKey] or maxUses
		if uses < maxUses and now >= ready - Combat.CooldownGrace then
			uses = maxUses
		end
		if uses <= 0 then
			return reject(player, slot, "cooldown", ready - now)
		end
		if uses == maxUses then
			priv.readyAt[slotKey] = now + effectiveCooldown(priv, slotKey, skill)
		end
		priv.uses[slotKey] = uses - 1
	end
	local function refund()
		priv.readyAt[slotKey] = prevReady
		priv.uses[slotKey] = prevUses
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
	-- Projectiles fly up to their range in the aim direction and marks pick their own targets;
	-- only placed skills clamp the point.
	if skill.castRange and skill.shape ~= "projectile" and skill.shape ~= "mark" then
		if not autoAimed and dist > skill.castRange + Combat.AimRangeTolerance then
			refund()
			return reject(player, slot, "range", 0)
		end
		tx, tz = Shapes2D.clampToRange(ox, oz, tx, tz, skill.castRange)
	end

	if slotKey == "attack" then
		priv.attackHoldUntil = now + Combat.AttackHoldWindow
	end

	local shape = skill.shape
	if shape == "arc" then
		priv.attackCount += 1
		local coef = skill.coef
		local nth = skill.everyNth
		if type(nth) == "number" and nth > 0 and priv.attackCount % nth == 0 then
			coef *= skill.nthMult or 1 -- Heavy Third
		end
		hitArc(player, priv, skill, coef, dirX, dirZ)
	elseif shape == "circle" and (skill.duration or 0) > 0 and (skill.tickInterval or 0) > 0 then
		castRain(player, priv, skill, tx, tz, now)
	elseif shape == "circle" then
		castCircle(player, priv, skill, tx, tz, dirX, dirZ, now)
	elseif shape == "aura" then
		table.insert(storms, { player = player, endsAt = now + (skill.duration or 0), nextTick = now, skill = skill })
	elseif shape == "mark" then
		if not castMarks(player, priv, skill, now) then
			refund()
			return reject(player, slot, "range", 0)
		end
	elseif shape == "projectile" then
		local plan = CastPlan.plan(skill)
		if plan.summonKind then
			-- Decoy: left where Vela hopped from, before she lands somewhere else.
			spawnFromPlan(player, plan.summonKind, ps.x, ps.z, plan.maxActive, plan.summonDurationMult, skill)
		end
		if (skill.bounces or 0) > 0 or skill.returns then
			castWrench(player, priv, skill, dirX, dirZ, now)
		else
			castBolts(player, priv, skill, slotKey, dirX, dirZ, now)
		end
		local hop = skill.travel or skill.hopStuds
		if type(hop) == "number" and hop > 0 and AntiCheat then
			-- Hop Back: the client flips the hero backwards; the speed check must allow it.
			AntiCheat.grantBurst(player, hop + Combat.AimRangeTolerance)
		end
	elseif shape == "summon" then
		local plan = CastPlan.plan(skill)
		local kind = plan.summonKind
		if
			kind == nil
			or spawnFromPlan(player, kind, tx, tz, plan.maxActive, plan.summonDurationMult, skill) == nil
		then
			refund()
			return reject(player, slot, "summonLimit", 0)
		end
	elseif shape == "buff" then
		if not castBuff(player, priv, skill) then
			refund()
			return reject(player, slot, "noGizmo", 0)
		end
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
				local skill = h.skill
				if h.pull then
					pullAround(h.x, h.z, skill.pullRadius, skill.pullStuds)
				end
				hitCircle(h.player, priv, skill, h.coef, h.x, h.z, h.radius)
				local kind = h.summonKind
				if kind then
					spawnFromPlan(h.player, kind, h.x, h.z, h.maxActive, h.durationMult, skill)
				end
			end
		else
			i += 1
		end
	end
	i = 1
	while i <= #storms do
		local s = storms[i]
		local priv = privs[s.player]
		if priv == nil or not priv.ps.alive or not priv.ps.combatEnabled then
			table.remove(storms, i)
		elseif now > s.endsAt then
			table.remove(storms, i)
			local skill = s.skill
			local fin = skill.finisherCoef
			if type(fin) == "number" and fin > 0 then
				-- Big Finish: one shockwave when the spin ends.
				hitCircle(s.player, priv, skill, fin, priv.ps.x, priv.ps.z, skill.finisherRadius or skill.radius or 0)
			end
		else
			if now >= s.nextTick then
				local skill = s.skill
				s.nextTick += skill.tickInterval or 0.3
				local ps = priv.ps
				if (skill.pullRadius or 0) > 0 and (skill.pullStuds or 0) > 0 then
					pullAround(ps.x, ps.z, skill.pullRadius, skill.pullStuds) -- Quakestep Boots, per tick
				end
				hitCircle(s.player, priv, skill, skill.coef, ps.x, ps.z, skill.radius or 0)
			end
			i += 1
		end
	end
end

local function updateRains(now: number)
	local i = 1
	while i <= #rains do
		local rain = rains[i]
		local priv = privs[rain.player]
		if priv == nil or not priv.ps.alive or not priv.ps.combatEnabled or now > rain.endsAt then
			table.remove(rains, i)
		else
			if now >= rain.nextTick then
				rain.nextTick += rain.skill.tickInterval or 0.25
				if rain.follow then
					rain.x, rain.z = priv.ps.x, priv.ps.z
				end
				hitCircle(rain.player, priv, rain.skill, rain.skill.coef, rain.x, rain.z, rain.radius)
			end
			i += 1
		end
	end
end

local function updateBeams(now: number)
	local Entity = entity()
	local i = 1
	while i <= #beams do
		local b = beams[i]
		local priv = privs[b.player]
		if priv == nil or not priv.ps.alive or not priv.ps.combatEnabled or b.left <= 0 then
			table.remove(beams, i)
		else
			if now >= b.nextAt then
				b.nextAt += b.skill.beamInterval or 0.3
				b.left -= 1
				local ps = priv.ps
				for _, r in b.marks do
					-- A mark that died or left the world is simply skipped.
					if Entity.get(r.id) == r then
						hitEnemy(b.player, priv, r, b.skill.coef, b.skill, ps.x, ps.z)
					end
				end
			end
			i += 1
		end
	end
end

local function updateTrails(now: number)
	local Entity = entity()
	local i = 1
	while i <= #trails do
		local t = trails[i]
		local priv = privs[t.player]
		if priv == nil or not priv.ps.combatEnabled or now > t.endsAt then
			table.remove(trails, i)
		else
			if now >= t.nextTick then
				t.nextTick += t.tick
				local mx, mz = (t.ax + t.bx) / 2, (t.az + t.bz) / 2
				local half = math.sqrt(Shapes2D.distSq(t.ax, t.az, t.bx, t.bz)) / 2
				local n = Entity.queryCircle(mx, mz, half + t.halfWidth, trailScratch, 0)
				for k = 1, n do
					local r = trailScratch[k]
					if Shapes2D.lineHits(t.ax, t.az, t.bx, t.bz, t.halfWidth, r.x, r.z, r.radius) then
						hitEnemy(t.player, priv, r, t.coef, COMET_TRAIL, t.ax, t.az)
					end
				end
			end
			i += 1
		end
	end
end

---------------------------------------------------------------------------------------------
-- Buddy Bot (Mox's Special): Gizmo always fights beside him and rebuilds after breaking.

local function maintainGizmo(player: Player, priv: Priv, now: number)
	local summonKind = priv.special.summon
	if type(summonKind) ~= "string" then
		return
	end
	local ps = priv.ps
	if not ps.alive or not ps.combatEnabled or priv.hub or now < priv.gizmoRebuildAt then
		return
	end
	local Entity = entity()
	if Entity == nil or Entity.getGizmo == nil or Entity.getGizmo(player) ~= nil then
		return
	end
	-- Beside and slightly behind Mox, so it never appears inside an enemy pack.
	local x = ps.x - ps.facingX * GIZMO_SPAWN_OFFSET + ps.facingZ * GIZMO_SPAWN_OFFSET * 0.5
	local z = ps.z - ps.facingZ * GIZMO_SPAWN_OFFSET - ps.facingX * GIZMO_SPAWN_OFFSET * 0.5
	local gizmo = Entity.spawnSummon(player, summonKind, x, z, { maxActive = 1 })
	if gizmo then
		applySpecialToGizmo(priv, gizmo)
	else
		priv.gizmoRebuildAt = now + GIZMO_CHECK_SECONDS * 4 -- budget full: try again a bit later
	end
end

local function onSummonRemoved(record: Record, broken: boolean)
	local owner = Players:GetPlayerByUserId(record.ownerUserId or 0)
	local priv = if owner then privs[owner] else nil
	if priv == nil then
		return
	end
	local def = (Summons :: any)[record.summonKind or ""]
	if def and def.isGizmo then
		-- Broken: rebuild after the Special's time (Tinker's Apron: 1 s). Otherwise at once.
		local seconds = priv.hooks.summonRebuildSeconds or priv.special.rebuildSeconds or 0
		priv.gizmoRebuildAt = if broken then os.clock() + seconds else 0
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

-- The client rolls its own character (client network ownership); the server grants invulnerability
-- and the speed-check burst. The direction only places the Comet Boots trail.
local function onDodge(player: Player, dirX: number, dirZ: number)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local AntiCheat = services().AntiCheatService
	if AntiCheat and AntiCheat.noteInput then
		AntiCheat.noteInput(player) -- a roll is movement input (04 §7.1)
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
	if AntiCheat then
		AntiCheat.grantBurst(player, Skills.Dodge.burstStuds)
	end
	startTrail(player, priv, dirX, dirZ, now)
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
		uses = {},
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
		combatLevel = nil,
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
		keepCooldowns = false,
		heroId = Heroes.Starting,
		hero = hero,
		loadout = {},
		special = {},
		hooks = {},
		attackCount = 0,
		lastResetAt = nil,
		secondWindReadyAt = 0,
		gizmoRebuildAt = 0,
		down = nil,
		starCount = 0,
		chainCount = 0,
		lanternHp = 1,
		lanternDmg = 1,
		speedMult = 1,
		shield = 0,
		shieldUntil = 0,
		shieldReadyAt = 0,
		poolStatusAt = 0,
	}
end

-- A real fall: the root is gone (FallenPartsDestroyHeight removed it) or is about to be.
local function fellOut(character: Model): boolean
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") or not root:IsDescendantOf(Workspace) then
		return true
	end
	return (root :: BasePart).Position.Y < Workspace.FallenPartsDestroyHeight + Combat.Respawn.fallMarginY
end

local function onCharacterAdded(player: Player, priv: Priv, character: Model)
	local ps = priv.ps
	priv.appliedWalkSpeed = -1
	priv.charTrove:Clean()
	local hum = character:WaitForChild("Humanoid", 10)
	if hum == nil or not hum:IsA("Humanoid") or player.Character ~= character then
		return
	end
	-- Health lives on the server state; the Humanoid should only die to the void (fell off the map).
	-- Any other Humanoid death (Reset Character, a client killing its own Humanoid) takes the normal
	-- death path, so it cannot skip the co-op ring or the wipe rule, and refunds no cooldowns.
	priv.charTrove:Connect(hum.Died, function()
		if player.Character == character and priv.ps.alive then
			priv.moveOnCharacter = fellOut(character)
			priv.keepCooldowns = true
			die(player, priv)
		end
	end)
	if not ps.alive or priv.moveOnCharacter then
		local d = priv.down
		if d and not priv.moveOnCharacter then
			-- A rig swap while lying in a ring keeps the ring (hero switch never happens in a run).
			applySpeed(player, priv, os.clock())
			return
		end
		priv.down = nil
		cancelRespawn(priv)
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
	buildLoadout(player, priv)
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
	cancelRespawn(priv)
	priv.trove:Clean()
	clearPlayerActions(player)
	despawnSummons(player)
	for i = #orbs, 1, -1 do
		if orbs[i].player == player then
			table.remove(orbs, i)
		end
	end
	local idx = table.find(stateList, priv.ps)
	if idx then
		table.remove(stateList, idx)
	end
	liveProjectiles[player] = nil
	roomFrame[player] = nil
	roomCached[player] = nil
	privs[player] = nil
	local d = priv.down
	if d then
		clearRing(player, d)
	end
	-- A leaver can leave the rest of the party all down: that is a wipe too.
	for p, pv in privs do
		if pv.down then
			checkWipe(p)
			break
		end
	end
end

---------------------------------------------------------------------------------------------
-- Heartbeat

local function updatePlayer(player: Player, priv: Priv, now: number, dt: number)
	local ps = priv.ps
	local root = rootOf(player)
	if root and priv.down == nil then
		local cf = root.CFrame
		local p, look = cf.Position, cf.LookVector
		ps.x, ps.z = p.X, p.Z
		local fx, fz, len = Shapes2D.normalize(look.X, look.Z)
		if len > 0 then
			ps.facingX, ps.facingZ = fx, fz
		end
	end
	updateDodge(player, priv, now)
	if priv.shield > 0 and now >= priv.shieldUntil then
		priv.shield = 0 -- Shellheart shield wore off
		priv.healthDirty = true
	end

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

-- Coralcrest tide pools (04 §3.1): standing in a live pool Slows the hero (and lingers a moment
-- so the edge never flickers). Only the circles the zone reported for the hero's room count.
local function updatePools(now: number)
	if next(hazards) == nil then
		return
	end
	for player, priv in privs do
		local ps = priv.ps
		local hz = if ps.alive and ps.combatEnabled then hazards[roomOf(player)] else nil
		if hz then
			for _, c in hz.circles do
				local reach = c[3]
				if Shapes2D.distSq(ps.x, ps.z, c[1], c[2]) <= reach * reach then
					if now >= priv.poolStatusAt or priv.slowedUntil < now then
						priv.poolStatusAt = now + POOL_STATUS_EVERY
						CombatService.applyStatus(player, Protocol.Status.Slow, hz.slowSeconds)
					else
						priv.slowedUntil = math.max(priv.slowedUntil, now + hz.slowSeconds)
					end
					if hz.damage > 0 then
						CombatService.damagePlayer(player, hz.damage, nil)
					end
					break
				end
			end
		end
	end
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
	local Entity = s.EntityService
	if Entity then
		Entity.onDied(onEnemyDied)
		if Entity.onSummonRemoved then
			Entity.onSummonRemoved(onSummonRemoved)
		end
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
	local Progression = s.ProgressionService
	if Progression then
		if Progression.onSparksChanged then
			Progression.onSparksChanged(CombatService.refreshLoadout)
		end
		if Progression.onHeroSwitched then
			Progression.onHeroSwitched(function(player: Player, _heroId: string)
				CombatService.refreshStats(player)
			end)
		end
	end
	if s.InventoryService and s.InventoryService.onLegendaryEquipped then
		s.InventoryService.onLegendaryEquipped(CombatService.refreshLoadout)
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

	local eventAcc, orbAcc, ringAcc, gizmoAcc, poolAcc = 0, 0, 0, 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		frameNo += 1
		local now = os.clock()
		for player, priv in privs do
			updatePlayer(player, priv, now, dt)
		end
		if #pendingHits > 0 or #storms > 0 then
			updateSkills(now)
		end
		if #rains > 0 then
			updateRains(now)
		end
		if #beams > 0 then
			updateBeams(now)
		end
		if #trails > 0 then
			updateTrails(now)
		end
		poolAcc += dt
		if poolAcc >= Coralcrest.TidePools.checkSeconds then
			poolAcc = 0
			updatePools(now)
		end
		if #projHits > 0 or #projEnds > 0 then
			updateProjectiles(now)
		end
		orbAcc += dt
		if orbAcc >= ORB_TICK then
			orbAcc = 0
			if #orbs > 0 then
				updateOrbs(now)
			end
		end
		ringAcc += dt
		if ringAcc >= REVIVE_TICK then
			ringAcc -= REVIVE_TICK
			updateRings(now)
		end
		gizmoAcc += dt
		if gizmoAcc >= GIZMO_CHECK_SECONDS then
			gizmoAcc = 0
			for player, priv in privs do
				-- The prologue statue pick changes the hero without a HeroSwitched callback.
				if activeHeroId(player) ~= priv.heroId then
					CombatService.refreshStats(player)
				end
				maintainGizmo(player, priv, now)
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

	local special = priv.special
	-- Thorny (Brann Special Spark): the attacker takes part of the hit back, before Crowd Brace.
	local thorns = special.thornsMult
	local Entity = entity()
	if type(thorns) == "number" and thorns > 0 and source and source.ownerUserId == nil and Entity then
		local back = math.max(1, math.floor(amount * thorns + 0.5))
		if Entity.get(source.id) == source and not Entity.isInvulnerable(source) then
			local killed = Entity.applyDamage(source, back, player)
			reportHit(player, priv, source, back, false, killed)
		end
	end

	-- Crowd Brace (Brann's Special): less damage with enough enemies close by.
	local dmg: number
	if special.minEnemies and special.radius and Entity then
		local nearby = Entity.queryCircle(ps.x, ps.z, special.radius, braceScratch, 0)
		dmg = Damage.incoming(amount, nearby, special.minEnemies, special.damageTakenMult or 1, 1)
	else
		dmg = math.max(1, math.floor(amount + 0.5))
	end

	-- Shellheart shield soaks the hit first.
	if priv.shield > 0 and now < priv.shieldUntil then
		local absorbed = math.min(priv.shield, dmg)
		priv.shield -= absorbed
		dmg -= absorbed
		pushEvent(priv, Kind.Shield, CFlag.Mine, 0, absorbed)
	end

	ps.hp = math.max(0, ps.hp - dmg)
	ps.lastCombatAt = now
	local flags = CFlag.Mine
	if source and source.boss then
		flags += CFlag.Boss
	end
	if dmg > 0 then
		pushEvent(priv, Kind.PlayerHit, flags, 0, dmg)
	end

	-- Shellheart Plate: getting hit gives a shield, once per internal cooldown.
	local shieldHook = priv.hooks.shieldOnHit
	if shieldHook and ps.hp > 0 and now >= priv.shieldReadyAt then
		priv.shieldReadyAt = now + shieldHook.internalCooldown
		priv.shield = math.floor(ps.maxHp * shieldHook.ofMaxHp + 0.5)
		priv.shieldUntil = now + shieldHook.seconds
	end

	-- Second Wind (Brann Special Spark): once a minute, low Health heals a lot.
	local below = special.secondWindBelow
	if type(below) == "number" and ps.hp > 0 and ps.hp < ps.maxHp * below and now >= priv.secondWindReadyAt then
		priv.secondWindReadyAt = now + (special.secondWindCooldown or 60)
		local heal = math.floor(ps.maxHp * (special.secondWindHeal or 0) + 0.5)
		ps.hp = math.min(ps.maxHp, ps.hp + heal)
		pushEvent(priv, Kind.Heal, CFlag.Mine, 0, heal)
	end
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

-- Rebuilds the resolved skill defs: Sparks.applyPick -> Legendary.resolveSkill (+ hooks).
function CombatService.refreshLoadout(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	local oldHero = priv.heroId
	buildLoadout(player, priv)
	if priv.heroId ~= oldHero then
		-- Another hero: old cooldowns, uses and summons do not carry over.
		table.clear(priv.readyAt)
		table.clear(priv.uses)
		priv.attackCount = 0
		clearPlayerActions(player)
		despawnSummons(player)
		priv.gizmoRebuildAt = 0
	else
		local Entity = entity()
		local gizmo = if Entity and Entity.getGizmo then Entity.getGizmo(player) else nil
		if gizmo then
			applySpecialToGizmo(priv, gizmo)
		end
	end
end

function CombatService.getLoadout(player: Player): { [string]: { [string]: any } }
	local priv = privs[player]
	return if priv then priv.loadout else {}
end

function CombatService.refreshStats(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	CombatService.refreshLoadout(player) -- gear (Legendaries), level (Sparks) and hero may have changed
	local ok, level = call("ProgressionService", "getLevel", player)
	if not ok or type(level) ~= "number" then
		local okHero, heroSave = call("DataService", "getActiveHero", player)
		level = if okHero and heroSave then heroSave.level else 1
	end
	priv.level = level
	local okTotals, totals = call("InventoryService", "getStatTotals", player)
	priv.totals = if okTotals and type(totals) == "table" then totals else ZERO_TOTALS :: { number }

	local hero = priv.hero
	local ps = priv.ps
	local newMax =
		Damage.maxHealth(hero.startHealth, effectiveLevel(priv), Combat.HealthPerLevel, priv.totals[Stat.Health] or 0)
	newMax = math.floor(newMax * priv.lanternHp + 0.5) -- Lumi's Lantern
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
		despawnSummons(player)
		-- Run-only boosts never follow the hero into the hub.
		priv.speedMult = 1
		priv.shield = 0
		if priv.starCount ~= 0 then
			priv.starCount = 0
			sendStarCount(player, priv)
		end
		if priv.lanternHp ~= 1 or priv.lanternDmg ~= 1 then
			CombatService.setLantern(player, 1, 1)
		end
		priv.slowedUntil = 0
		priv.stunnedUntil = 0
		priv.attackHoldUntil = 0
		local d = priv.down
		if d then
			-- Leaving a run while lying in a ring: get up in the hub.
			priv.down = nil
			clearRing(player, d)
			priv.ps.alive = true
			priv.ps.hp = priv.ps.maxHp
			cancelRespawn(priv)
			sendHealth(player, priv)
		end
	end
	priv.gizmoRebuildAt = 0
	applySpeed(player, priv, os.clock())
end

-- Party raise to the zone's base level for Health and skill damage (nil = own level).
function CombatService.setCombatLevel(player: Player, level: number?)
	local priv = privs[player]
	if priv == nil then
		return
	end
	if level ~= nil and not Shapes2D.isFiniteNumber(level) then
		return
	end
	priv.combatLevel = level
	CombatService.refreshStats(player)
end

function CombatService.respawnAt(player: Player, x: number, z: number)
	local priv = privs[player]
	if priv == nil or not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return
	end
	cancelRespawn(priv)
	local d = priv.down
	if d then
		priv.down = nil
		clearRing(player, d)
	end
	local ps = priv.ps
	local now = os.clock()
	ps.alive = true
	ps.hp = ps.maxHp
	ps.invulnerableUntil = now + RESPAWN_INVULNERABLE
	if priv.keepCooldowns then
		-- A Humanoid death (fall or Reset) must not work as a free cooldown refresh.
		priv.keepCooldowns = false
	else
		table.clear(priv.readyAt)
		table.clear(priv.uses)
		priv.dodgeCharges = Skills.Dodge.charges
	end
	priv.slowedUntil = 0
	priv.stunnedUntil = 0
	priv.attackHoldUntil = 0
	priv.gizmoRebuildAt = 0
	priv.shield = 0
	moveCharacter(player, x, z)
	ps.x, ps.z = x, z
	StateEvents.send(player, SE.Respawned, { x = x, z = z, hp = ps.hp })
	sendHealth(player, priv)
	sendDodged(player, priv, now)
	applySpeed(player, priv, now)
end

-- A summon's hit (Gizmo, turrets, Mega stomps), with the owner's stats. Returns true on a kill.
function CombatService.summonHit(
	owner: Player,
	summon: Types.EnemyRecord,
	target: Types.EnemyRecord,
	coef: number
): boolean
	local priv = privs[owner]
	local Entity = entity()
	if priv == nil or Entity == nil or not priv.ps.combatEnabled or not Shapes2D.isFiniteNumber(coef) then
		return false
	end
	if target.ownerUserId ~= nil or Entity.get(target.id) ~= target or Entity.isInvulnerable(target) then
		return false
	end
	local def = (Summons :: any)[summon.summonKind or ""]
	local mult = 1
	local megaUntil = summon.aiData.megaUntil
	if def and def.isGizmo and type(megaUntil) == "number" and megaUntil > Entity.simTime(summon.roomId) then
		mult = Summons.gizmo.mega.coefMult
	end
	local levelMult = Damage.levelSkillMult(effectiveLevel(priv), Combat.SkillDamagePerLevel)
	local crit = Damage.critChance(priv.totals[Stat.Crit] or 0, Combat.CritCapPct)
	local raw, isCrit = Damage.rollHit(
		priv.hero.baseDamage,
		priv.totals[Stat.Damage] or 0,
		coef * mult,
		levelMult,
		crit,
		priv.rng:next(),
		Combat.CritMult
	)
	local amount = math.max(1, math.floor(raw * takenMult(target) * priv.lanternDmg + 0.5))
	-- The owner is the attacker: kills give them XP, loot and Daily progress.
	local killed = Entity.applyDamage(target, amount, owner)
	priv.ps.lastCombatAt = os.clock()
	reportHit(owner, priv, target, amount, isCrit, killed)
	-- Fix-It Beam: Gizmo's hits heal Mox a little.
	local heal = priv.special.healOnHitOfMax
	if def and def.isGizmo and type(heal) == "number" and heal > 0 then
		CombatService.healPlayer(owner, priv.ps.maxHp * heal)
	end
	return killed
end

function CombatService.resetCooldowns(player: Player)
	local priv = privs[player]
	if priv == nil then
		return
	end
	table.clear(priv.readyAt)
	table.clear(priv.uses)
	-- The client only corrects its cooldown UI from SkillRejected, so tell it each slot is ready.
	for slot, slotKey in Protocol.SlotKey do
		if slotKey ~= "attack" then
			StateEvents.send(player, SE.SkillRejected, { slot = slot, reason = "reset", readyIn = 0 })
		end
	end
end

function CombatService.isDown(player: Player): boolean
	local priv = privs[player]
	return priv ~= nil and priv.down ~= nil
end

-- [v3] Lumi's Lantern for this boss attempt: (1, 1) = off. Max Health changes keep the Health
-- fraction; every hit this hero (and their summons) lands is multiplied by damageMult.
function CombatService.setLantern(player: Player, healthMult: number, damageMult: number)
	local priv = privs[player]
	if priv == nil or not (Shapes2D.isFiniteNumber(healthMult) and Shapes2D.isFiniteNumber(damageMult)) then
		return
	end
	healthMult = math.clamp(healthMult, MIN_LANTERN_MULT, MAX_LANTERN_MULT)
	damageMult = math.clamp(damageMult, MIN_LANTERN_MULT, MAX_LANTERN_MULT)
	local ps = priv.ps
	local frac = if ps.maxHp > 0 then ps.hp / ps.maxHp else 1
	local oldMult = priv.lanternHp
	priv.lanternHp = healthMult
	priv.lanternDmg = damageMult
	local base = ps.maxHp / oldMult
	ps.maxHp = math.max(1, math.floor(base * healthMult + 0.5))
	if ps.alive then
		ps.hp = math.clamp(frac * ps.maxHp, 1, ps.maxHp)
	end
	player:SetAttribute(PlayerAttr.Lantern, healthMult ~= 1 or damageMult ~= 1)
	sendHealth(player, priv)
end

-- [v3] Zoomies (Prism Climb Twist): the hero's move speed and the AntiCheat allowance × mult.
function CombatService.setSpeedMult(player: Player, mult: number)
	local priv = privs[player]
	if priv == nil or not Shapes2D.isFiniteNumber(mult) then
		return
	end
	priv.speedMult = math.clamp(mult, MIN_SPEED_MULT, MAX_SPEED_MULT)
	applySpeed(player, priv, os.clock())
end

-- [v3] The zone reports which tide pools are live in a room (world { x, z, r } circles); nil or an
-- empty list turns them off. Standing in one Slows the hero for `slowSeconds` (default
-- Coralcrest.TidePools.lingerSeconds); `damage` > 0 also hurts every check (unused by design today).
function CombatService.setTidePools(
	roomId: string,
	circles: { { number } }?,
	opts: { slowSeconds: number?, damage: number? }?
)
	if type(roomId) ~= "string" then
		return
	end
	local clean: { { number } } = {}
	if circles then
		for _, c in circles do
			if
				type(c) == "table"
				and Shapes2D.isFiniteNumber(c[1])
				and Shapes2D.isFiniteNumber(c[2])
				and Shapes2D.isFiniteNumber(c[3])
				and c[3] > 0
			then
				table.insert(clean, { c[1], c[2], c[3] })
			end
		end
	end
	if #clean == 0 then
		hazards[roomId] = nil
		return
	end
	local slow = if opts and Shapes2D.isFiniteNumber(opts.slowSeconds) then opts.slowSeconds :: number else nil
	local damage = if opts and Shapes2D.isFiniteNumber(opts.damage) then opts.damage :: number else 0
	hazards[roomId] = {
		circles = clean,
		slowSeconds = math.max(0.05, slow or Coralcrest.TidePools.lingerSeconds),
		damage = math.max(0, damage),
	}
end

-- [v3] Extra: the Star Count pips (0..every-1) so a HUD can resync after a respawn or join.
function CombatService.getStarCount(player: Player): number
	local priv = privs[player]
	return if priv then priv.starCount else 0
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

function CombatService.onRevived(fn: (Player, Player) -> ()): () -> ()
	return addListener(revivedListeners, fn)
end

function CombatService.onPartyWiped(fn: (string) -> ()): () -> ()
	return addListener(wipedListeners, fn)
end

return CombatService
