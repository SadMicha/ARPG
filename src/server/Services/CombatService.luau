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
local Trove = require(Shared.Util.Trove)

local AIM_EPSILON = Combat.AutoAim.aimEpsilon
local RESPAWN_INVULNERABLE = Combat.Respawn.invulnerableSeconds
local ORB_RING_RADIUS = Combat.Orb.ringRadius
local ORB_TICK = Combat.Orb.tickSeconds
local REVIVE_TICK = Combat.Respawn.reviveCheckSeconds

-- Not in Config yet (reported as contract gaps).
local HEALTH_SEND_INTERVAL = 0.25 -- regen Health events at most this often (network budget)
local MAX_QUEUED_EVENTS = 255 -- per player per 50 ms window (u8 count in the codec)
local WRENCH_SPREAD_RAD = math.rad(12) -- angle between extra wrenches (Twinspark Gloves)
local WRENCH_DEFAULT_RANGE = 22
local GIZMO_CHECK_SECONDS = 0.25 -- how often a missing Gizmo is (re)built
local GIZMO_SPAWN_OFFSET = 3 -- studs beside Mox where Gizmo appears
local LINE_IMPACT_SPACING = Combat.LineImpactSpacing
local WIPE_BACKSTOP_SECONDS = 1 -- party wipe: our own respawn fires this long after ZoneService's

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
}

type ProjEnd = { at: number, id: number, hit: boolean, owner: Player, players: { Player } }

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
local orbs: { Orb } = {}
local liveProjectiles: { [Player]: number } = {}
local nextOrbId = 0

-- Reused scratch arrays (no per-cast allocations in the hot path).
local hitScratch: { Record } = {}
local braceScratch: { Record } = {}
local candidates: { AutoAim.Candidate } = {}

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
	local hp = math.ceil(ps.hp)
	StateEvents.send(player, SE.Health, { hp = hp, maxHp = ps.maxHp })
	-- Allies' party portraits read these (HUDController); same throttle as the event.
	player:SetAttribute(PlayerAttr.Health, hp)
	player:SetAttribute(PlayerAttr.MaxHealth, ps.maxHp)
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
		if other ~= player and otherPriv.ps.combatEnabled and sameRoomAsPoint(other, record.x, record.z) then
			pushEvent(otherPriv, Kind.Damage, flags + CFlag.Ally, record.id, amount)
		end
	end
	fire(hitListeners, player, record, amount, isCrit)
end

-- One skill hit on one enemy. Returns true when it died.
local function hitEnemy(
	player: Player,
	priv: Priv,
	record: Record,
	coef: number,
	skill: Def,
	fromX: number,
	fromZ: number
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
	local amount = math.max(1, math.floor(raw * record.damageTakenMult + 0.5))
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
-- Bolt Wrench (projectile path resolved at cast time, §3.6)

-- First enemy whose (rewound) circle touches the segment, nearest along it; nil = none.
local function firstAlongLine(
	ox: number,
	oz: number,
	dirX: number,
	dirZ: number,
	range: number,
	halfWidth: number,
	rewind: number,
	exclude: Record?
): (Record?, number, number)
	local Entity = entity()
	local bx, bz = ox + dirX * range, oz + dirZ * range
	local n = Entity.queryCircle((ox + bx) / 2, (oz + bz) / 2, range / 2 + halfWidth, hitScratch, rewind)
	local best: Record? = nil
	local bestT = math.huge
	local hx, hz = 0, 0
	for i = 1, n do
		local r = hitScratch[i]
		if r ~= exclude then
			local ex, ez = Entity.positionAt(r, rewind)
			if Shapes2D.lineHits(ox, oz, bx, bz, halfWidth, ex, ez, r.radius) then
				local t = (ex - ox) * dirX + (ez - oz) * dirZ
				if t < bestT then
					best, bestT, hx, hz = r, t, ex, ez
				end
			end
		end
	end
	return best, hx, hz
end

local function nearestUnhit(x: number, z: number, range: number, hit: { [Record]: boolean }): Record?
	local Entity = entity()
	local n = Entity.queryCircle(x, z, range, hitScratch, 0)
	local best: Record? = nil
	local bestD = math.huge
	for i = 1, n do
		local r = hitScratch[i]
		if not hit[r] then
			local d = Shapes2D.distSq(x, z, r.x, r.z)
			if d < bestD then
				best, bestD = r, d
			end
		end
	end
	return best
end

local function castWrench(player: Player, priv: Priv, skill: Def, dirX: number, dirZ: number, now: number)
	local ps = priv.ps
	local plan = CastPlan.plan(skill)
	local count = math.clamp(plan.projectiles, 1, Budgets.MaxProjectilesPerCast)
	-- Live player projectiles stay under the budget: extra wrenches are skipped, never the cast.
	local live = liveProjectiles[player] or 0
	count = math.max(1, math.min(count, Budgets.MaxPlayerProjectiles - live))
	local range = skill.castRange or WRENCH_DEFAULT_RANGE
	local halfWidth = skill.width or 1
	local speed = skill.projectileSpeed or 60
	local bounceRange = skill.bounceRange or 0
	local bounces = skill.bounces or 0
	local rewind = rewindFor(player)
	local viewers = audience(playerRoom(player))
	local Entity = entity()

	for w = 1, count do
		local angle = (w - (count + 1) / 2) * WRENCH_SPREAD_RAD
		local c, s = math.cos(angle), math.sin(angle)
		local dx, dz = dirX * c - dirZ * s, dirX * s + dirZ * c
		local path: { number } = { ps.x, ps.z }
		local hit: { [Record]: boolean } = {}
		local traveled = 0
		local lastX, lastZ = ps.x, ps.z
		local any = false
		local function addHop(target: Record?, x: number, z: number)
			traveled += math.sqrt(Shapes2D.distSq(lastX, lastZ, x, z))
			table.insert(path, x)
			table.insert(path, z)
			if target then
				any = true
				table.insert(projHits, {
					player = player,
					at = now + traveled / speed,
					target = target,
					skill = skill,
					fromX = lastX,
					fromZ = lastZ,
				})
			end
			lastX, lastZ = x, z
		end

		local first, fx, fz = firstAlongLine(ps.x, ps.z, dx, dz, range, halfWidth, rewind, nil)
		local last: Record? = nil
		if first then
			hit[first] = true
			addHop(first, fx, fz)
			last = first
			for _ = 1, bounces do
				local nextR = nearestUnhit(lastX, lastZ, bounceRange, hit)
				if nextR == nil then
					break
				end
				hit[nextR] = true
				addHop(nextR, nextR.x, nextR.z)
				last = nextR
			end
		else
			addHop(nil, ps.x + dx * range, ps.z + dz * range)
		end
		if skill.returns then
			-- Boomerang: flies back to the hero and hits the first enemy on the way (one more hit).
			local bx, bz, len = Shapes2D.normalize(ps.x - lastX, ps.z - lastZ)
			local back = if len > 0 then firstAlongLine(lastX, lastZ, bx, bz, len, halfWidth, 0, last) else nil
			if back then
				addHop(back, back.x, back.z)
			end
			addHop(nil, ps.x, ps.z)
		end

		local id = Entity.nextProjectileId()
		Entity.sendProjectile(viewers, {
			op = "spawn",
			id = id,
			kind = Protocol.ProjectileKind.Wrench,
			ownerUserId = player.UserId,
			path = path,
			speed = speed,
		})
		liveProjectiles[player] = (liveProjectiles[player] or 0) + 1
		table.insert(projEnds, { at = now + traveled / speed, id = id, hit = any, owner = player, players = viewers })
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
				hitEnemy(h.player, priv, h.target, h.skill.coef, h.skill, h.fromX, h.fromZ)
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
	-- Projectiles fly up to their range in the aim direction; only placed skills clamp the point.
	if skill.castRange and skill.shape ~= "projectile" then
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
	elseif shape == "circle" then
		castCircle(player, priv, skill, tx, tz, dirX, dirZ, now)
	elseif shape == "aura" then
		table.insert(storms, { player = player, endsAt = now + (skill.duration or 0), nextTick = now, skill = skill })
	elseif shape == "projectile" then
		castWrench(player, priv, skill, dirX, dirZ, now)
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

-- The direction is not needed here: the client rolls its own character (client network
-- ownership); the server only grants invulnerability and the speed-check burst.
local function onDodge(player: Player, _dirX: number, _dirZ: number)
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

	local eventAcc, orbAcc, ringAcc, gizmoAcc = 0, 0, 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		for player, priv in privs do
			updatePlayer(player, priv, now, dt)
		end
		if #pendingHits > 0 or #storms > 0 then
			updateSkills(now)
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

	ps.hp = math.max(0, ps.hp - dmg)
	ps.lastCombatAt = now
	local flags = CFlag.Mine
	if source and source.boss then
		flags += CFlag.Boss
	end
	pushEvent(priv, Kind.PlayerHit, flags, 0, dmg)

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
	local amount = math.max(1, math.floor(raw * target.damageTakenMult + 0.5))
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
