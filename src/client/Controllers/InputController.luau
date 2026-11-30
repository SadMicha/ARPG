--!strict
-- One intent API across touch, PC and gamepad (01 §4, §5, §10; ARCHITECTURE §6.1). Movement stays
-- with the default PlayerModule controls (camera-relative WASD / sticks / floating joystick); this
-- controller only turns presses into UseSkill/Dodge intents with an aim point, predicts cooldowns
-- and dodge charges for the HUD, and plays the local half of movement skills (the hero's character
-- is client-owned, so the client rolls/leaps it and the server grants the AntiCheat burst).
--
-- [v2]
-- - Skills come from the ACTIVE hero, resolved exactly like the server's loadout (Sparks.applyPick
--   -> Legendary.resolveSkill), rebuilt on HeroSwitched, SparksChanged and gear changes. This copy
--   is only for prediction (aim, cooldown, uses); the server re-checks every cast.
-- - "Uses" (Double Leap, Two Mines): the cooldown starts at the first use of a full set and gives
--   every use back when it ends, the same rule CombatService applies.
-- - Mox: Bolt Wrench auto-aims the first target like Attack; Turret Pop and Magnet Mine aim like
--   circle skills (a ground point); Mega Gizmo has no aim (sends the hero's own position).
-- - Input modes: "run" (zones: combat bindings) and "hub" (Lumen Square: no combat; E / ButtonX
--   are left to the station ProximityPrompts, M opens the Map, H the Hero screen). The mode
--   follows StateEvent Room; "hub" = combat off.
--
-- [v3]
-- - Vela: Quick Shot auto-aims the first target like Bolt Wrench; Arrow Rain aims like circle
--   skills; Hop Back aims its fan and the hero hops the OTHER way (hopStuds, a small arc);
--   Constellation has no aim (shape "mark": the server marks the nearest enemies). Double Hop
--   is a `charges` skill, so getUses("skill2") already covers it.
-- - Auto-Attack (settings.autoAttack, off by default): holds Attack while an enemy is inside the
--   Attack's castRange, the hero is in a fight (not the hub) and input is enabled (menus disable it).

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local AutoAim = require(Shared.Logic.AutoAim)
local Damage = require(Shared.Logic.Damage)
local Legendary = require(Shared.Logic.Legendary)
local Sparks = require(Shared.Logic.Sparks)
local Power = require(Shared.Logic.Power)
local Shapes2D = require(Shared.Logic.Shapes2D)
local TokenBucket = require(Shared.Logic.TokenBucket)
local Skills = require(Shared.Config.Skills)
local Combat = require(Shared.Config.Combat)
local Heroes = require(Shared.Config.Heroes)
local Budgets = require(Shared.Config.Budgets)
local SparksConfig = require(Shared.Config.Sparks)
local Legendaries = require(Shared.Config.Legendaries)
local Trove = require(Shared.Util.Trove)

-- Local constants (input feel, not design numbers; listed as gaps).
local STICK_DEADZONE = 0.3
local MOVE_DEADZONE = 0.1
local LEAP_HEIGHT = 4 -- studs at the top of the Leap Slam arc
local BODY_RADIUS = 1.5 -- keep this far from walls when rolling/leaping into them
local TARGET_REFRESH = 0.1 -- seconds between auto-aim chevron updates
local LOCAL_COOLDOWN_SLACK = 0.05 -- fire this early; the server allows Combat.CooldownGrace
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value
local PROMPT_REACH_SLACK = 1 -- studs beyond MaxActivationDistance still counted as "at" a prompt
-- [v3]
local HOP_HEIGHT = 2.5 -- studs at the top of Vela's backflip
local HOP_SECONDS = 0.3 -- the hop's local motion (the server grants skill.travel as a burst)
local AUTO_ATTACK_REFRESH = 0.15 -- seconds between Auto-Attack target checks

-- Actions bound only in runs/prologue; the hub leaves these keys to ProximityPrompts.
local COMBAT_ACTIONS = { "ShardfallAttack", "ShardfallSkill1", "ShardfallSkill2", "ShardfallSuper", "ShardfallDodge" }
local HUB_ACTIONS = { "ShardfallMap", "ShardfallHero" }

local SLOT_KEYS = { "attack", "skill1", "skill2", "super" }
local STAT_COUNT = Protocol.Stat.MoveSpeed -- Protocol.Stat indices run 1..5

local InputController = {}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer
local remotes: Remotes.RemoteSet

local inputKind = "KeyboardMouse"
local kindListeners: { (string) -> () } = {}
local actionListeners: { (string, string) -> () } = {}
local modeListeners: { (string) -> () } = {}
local mode = "run" -- "run" | "hub"
local boundActions: { [string]: boolean } = {}
local actionHandlers: { [string]: { fn: (string, Enum.UserInputState, InputObject) -> Enum.ContextActionResult, keys: { any } } } =
	{}

local enabled = true
local combatEnabled = true
local alive = true

-- Cooldown prediction (server is the truth; SkillRejected corrects us).
local readyAt: { [string]: number } = {}
local totalCooldown: { [string]: number } = {}
local usesLeft: { [string]: number } = {} -- skills with `charges` > 1 (nil = full)
local loadout: { [string]: { [string]: any } } = {} -- slotKey -> resolved skill def (read-only)
local cooldownMult = 1
local intervalMult = 1
local statTotals: { number } = {}

local dodgeCharges = Skills.Dodge.charges
local dodgeRechargeAt = 0

-- Attack hold: several sources may hold it (mouse, trigger, touch button).
local attackHeldBy: { [string]: boolean } = {}
local touchPending: { [string]: boolean } = {}

local facingX, facingZ = 0, -1 -- rooms run along -Z
local stickyId = 0
local rightStick = Vector2.zero
local targetAccumulator = 0

local candidates: { AutoAim.Candidate } = {}

local skillBucket =
	TokenBucket.new(Budgets.RemoteRates.UseSkill.capacity, Budgets.RemoteRates.UseSkill.rate, os.clock())
local dodgeBucket = TokenBucket.new(Budgets.RemoteRates.Dodge.capacity, Budgets.RemoteRates.Dodge.rate, os.clock())

-- Scripted local motion (dodge roll, Leap Slam).
type Motion = {
	active: boolean,
	sx: number,
	sz: number,
	ex: number,
	ez: number,
	baseY: number,
	t0: number,
	duration: number,
	height: number,
}
local motion: Motion = { active = false, sx = 0, sz = 0, ex = 0, ez = 0, baseY = 0, t0 = 0, duration = 0, height = 0 }
local moveLockUntil = 0
local controls: any = nil
local controlsDisabled = false
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function emit(slotKey: string, phase: string)
	for _, fn in table.clone(actionListeners) do
		xpcall(fn, function(err: unknown)
			warn("[InputController] onAction listener error:", err)
		end, slotKey, phase)
	end
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function heroHumanoid(): Humanoid?
	local character = localPlayer.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function heroDef(): any
	local profile = ClientState.get()
	local id = if profile then profile.activeHero else Heroes.Starting
	return (Heroes :: any)[id] or (Heroes :: any)[Heroes.Starting]
end

local function baseSkillFor(slotKey: string): any
	local hero = heroDef()
	local id = hero and hero.skills and hero.skills[slotKey]
	return if id then (Skills :: any)[id] else nil
end

-- The resolved def (Sparks + Legendaries); falls back to the Config def before the profile loads.
local function skillFor(slotKey: string): any
	return loadout[slotKey] or baseSkillFor(slotKey)
end

local function maxUses(skill: any): number
	return math.max(1, math.floor(tonumber(skill and skill.charges) or 1))
end

-- Same pipeline as CombatService.buildLoadout, for prediction only.
local function rebuildLoadout()
	local profile = ClientState.get()
	local heroId = if profile then profile.activeHero else Heroes.Starting
	local hero = (Heroes :: any)[heroId] or (Heroes :: any)[Heroes.Starting]
	local save = ClientState.hero()
	local picks: { [string]: string } = if save and save.sparks then save.sparks else {}
	local lps: { number } = {}
	if save and save.gear then
		for _, item in save.gear do
			if type(item.lp) == "number" and item.lp > 0 then
				table.insert(lps, item.lp)
			end
		end
	end
	local heroSparks = (SparksConfig :: any)[hero.id]
	local effects = Legendary.effectsFor(hero.id, lps, Legendaries.List :: any)
	table.clear(loadout)
	for _, slotKey in SLOT_KEYS do
		local base = (Skills :: any)[hero.skills and hero.skills[slotKey] or ""]
		if base then
			local def = Sparks.applyPick(base, if heroSparks then heroSparks[slotKey] else nil, picks[slotKey])
			def = Legendary.resolveSkill(def, effects)
			if def.projectiles then
				def.projectiles = math.min(def.projectiles, Budgets.MaxProjectilesPerCast)
			end
			loadout[slotKey] = def
			local cap = maxUses(def)
			if usesLeft[slotKey] and usesLeft[slotKey] > cap then
				usesLeft[slotKey] = cap
			end
		end
	end
end

-- Gives every use back once the set's cooldown has ended (CombatService rule).
local function refillUses(slotKey: string, now: number)
	local left = usesLeft[slotKey]
	if left and now >= (readyAt[slotKey] or 0) - LOCAL_COOLDOWN_SLACK then
		usesLeft[slotKey] = nil
	end
end

local function kindFromInputType(t: Enum.UserInputType): string?
	if t == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.sub(t.Name, 1, 7) == "Gamepad" then
		return "Gamepad"
	elseif
		t == Enum.UserInputType.Keyboard
		or t == Enum.UserInputType.MouseButton1
		or t == Enum.UserInputType.MouseButton2
		or t == Enum.UserInputType.MouseButton3
		or t == Enum.UserInputType.MouseMovement
		or t == Enum.UserInputType.MouseWheel
	then
		return "KeyboardMouse"
	end
	return nil
end

local function setInputKind(kind: string)
	if kind == inputKind then
		return
	end
	inputKind = kind
	for _, fn in table.clone(kindListeners) do
		xpcall(fn, function(err: unknown)
			warn("[InputController] onInputKindChanged listener error:", err)
		end, kind)
	end
end

local function refreshStatMults()
	rebuildLoadout()
	local hero = ClientState.hero()
	local cdPct = 0
	if hero then
		Power.sumStats(hero.gear, STAT_COUNT, statTotals)
		cdPct = statTotals[Protocol.Stat.Cooldown] or 0
	end
	cooldownMult = Damage.cooldownMult(cdPct, Combat.CooldownCapPct)
	intervalMult = Damage.attackIntervalMult(cdPct, Combat.CooldownCapPct)
	for _, slotKey in SLOT_KEYS do
		local skill = skillFor(slotKey)
		if skill then
			totalCooldown[slotKey] = if slotKey == "attack"
				then (skill.interval or 0.5) * intervalMult
				else skill.cooldown * cooldownMult
		end
	end
end

-- Ground point under the mouse on the floor plane (floor top is Y = 0, ARCHITECTURE §4).
local function mouseGroundPoint(): (number?, number?)
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil, nil
	end
	local m = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(m.X, m.Y)
	if ray.Direction.Y > -1e-3 then
		return nil, nil
	end
	local t = -ray.Origin.Y / ray.Direction.Y
	local p = ray.Origin + ray.Direction * t
	return p.X, p.Z
end

-- Right stick in world XZ, relative to the fixed camera.
local function stickWorldDir(): (number, number)
	if rightStick.Magnitude < STICK_DEADZONE then
		return 0, 0
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return 0, 0
	end
	local look, right = camera.CFrame.LookVector, camera.CFrame.RightVector
	local fx, fz = Shapes2D.normalize(look.X, look.Z)
	local rx, rz = Shapes2D.normalize(right.X, right.Z)
	local x = rx * rightStick.X + fx * rightStick.Y
	local z = rz * rightStick.X + fz * rightStick.Y
	local nx, nz = Shapes2D.normalize(x, z)
	return nx, nz
end

local function autoAimTarget(ox: number, oz: number, reach: number): (number, number, number)
	local Renderer = controller("EntityRenderer")
	if Renderer == nil or Renderer.getTargets == nil then
		return 0, 0, 0
	end
	local n = Renderer.getTargets(candidates)
	local coneDeg = if inputKind == "Gamepad" then Combat.AutoAim.gamepadConeDeg else Combat.AutoAim.coneDeg
	local id = AutoAim.pick(
		ox,
		oz,
		facingX,
		facingZ,
		reach,
		math.rad(coneDeg / 2),
		Combat.AutoAim.fallbackRadius,
		candidates,
		n,
		stickyId
	)
	if id == 0 then
		return 0, 0, 0
	end
	for i = 1, n do
		local c = candidates[i]
		if c.id == id then
			return id, c.x, c.z
		end
	end
	return 0, 0, 0
end

-- Returns the world aim point for a skill and the auto-aim target id (0 = manual / none).
local function aimFor(
	skill: any,
	ox: number,
	oz: number,
	explicitX: number?,
	explicitZ: number?
): (number, number, number)
	local reach = skill.castRange or skill.range or skill.radius or Combat.AutoAim.fallbackRadius
	local tx, tz, target = 0, 0, 0
	local manual = false
	if explicitX and explicitZ then
		tx, tz, manual = explicitX, explicitZ, true
	elseif inputKind == "KeyboardMouse" then
		local mx, mz = mouseGroundPoint()
		if mx and mz then
			tx, tz, manual = mx, mz, true
		end
	elseif inputKind == "Gamepad" then
		local sx, sz = stickWorldDir()
		if sx ~= 0 or sz ~= 0 then
			tx, tz, manual = ox + sx * reach, oz + sz * reach, true
		end
	end
	if not manual then
		local id, x, z = autoAimTarget(ox, oz, reach)
		if id ~= 0 then
			tx, tz, target = x, z, id
		else
			local d = if skill.castRange then skill.castRange * Combat.AutoAim.defaultReach else 1
			tx, tz = ox + facingX * d, oz + facingZ * d
		end
	end
	if skill.castRange then
		tx, tz = Shapes2D.clampToRange(ox, oz, tx, tz, skill.castRange)
	end
	return tx, tz, target
end

local function faceToward(root: BasePart, dirX: number, dirZ: number)
	if dirX == 0 and dirZ == 0 then
		return
	end
	local p = root.Position
	root.CFrame = CFrame.lookAt(p, p + Vector3.new(dirX, 0, dirZ))
end

-- Stops a roll/leap at walls so the client never pushes the hero through geometry.
local function clampToWalls(root: BasePart, sx: number, sz: number, ex: number, ez: number): (number, number)
	local character = localPlayer.Character
	local fx = Workspace:FindFirstChild("ClientFx")
	local filter: { Instance } = {}
	if character then
		table.insert(filter, character)
	end
	if fx then
		table.insert(filter, fx)
	end
	rayParams.FilterDescendantsInstances = filter
	local dx, dz = ex - sx, ez - sz
	local ux, uz, len = Shapes2D.normalize(dx, dz)
	if len < 1e-3 then
		return ex, ez
	end
	local origin = Vector3.new(sx, root.Position.Y, sz)
	local result = Workspace:Raycast(origin, Vector3.new(ux, 0, uz) * (len + BODY_RADIUS), rayParams)
	if result and result.Instance.CanCollide then
		local stop = math.max(0, (result.Position - origin).Magnitude - BODY_RADIUS)
		return sx + ux * stop, sz + uz * stop
	end
	return ex, ez
end

local function startMotion(ex: number, ez: number, duration: number, height: number)
	local root = heroRoot()
	if root == nil then
		return
	end
	local p = root.Position
	ex, ez = clampToWalls(root, p.X, p.Z, ex, ez)
	motion.active = true
	motion.sx, motion.sz = p.X, p.Z
	motion.ex, motion.ez = ex, ez
	motion.baseY = p.Y
	motion.t0 = os.clock()
	motion.duration = math.max(duration, 0.05)
	motion.height = height
end

local function stepMotion()
	if not motion.active then
		return
	end
	local root = heroRoot()
	if root == nil then
		motion.active = false
		return
	end
	local t = math.min(1, (os.clock() - motion.t0) / motion.duration)
	local x = motion.sx + (motion.ex - motion.sx) * t
	local z = motion.sz + (motion.ez - motion.sz) * t
	local y = motion.baseY + motion.height * 4 * t * (1 - t)
	root.CFrame = CFrame.new(x, y, z) * root.CFrame.Rotation
	root.AssemblyLinearVelocity = Vector3.zero
	if t >= 1 then
		motion.active = false
	end
end

local function canAct(): boolean
	return enabled and combatEnabled and alive and heroRoot() ~= nil
end

---------------------------------------------------------------------------------------------
-- Casting

-- Returns true when an intent was sent.
local function cast(slotKey: string, explicitX: number?, explicitZ: number?, quiet: boolean?): boolean
	if not canAct() or not ClientState.isUnlocked(slotKey) then
		return false
	end
	local skill = skillFor(slotKey)
	local slot = table.find(Protocol.SlotKey, slotKey)
	local root = heroRoot()
	if skill == nil or slot == nil or root == nil then
		return false
	end
	local now = os.clock()
	local uses = maxUses(skill)
	if uses > 1 then
		refillUses(slotKey, now)
		if (usesLeft[slotKey] or uses) <= 0 then
			if not quiet then
				emit(slotKey, "rejected")
			end
			return false
		end
	elseif now < (readyAt[slotKey] or 0) - LOCAL_COOLDOWN_SLACK then
		if not quiet then
			emit(slotKey, "rejected")
		end
		return false
	end
	if not TokenBucket.take(skillBucket, now) then
		return false
	end

	local p = root.Position
	local ox, oz = p.X, p.Z
	local tx, tz, target = ox, oz, 0
	-- Buffs (Mega Gizmo) and marks (Constellation) need no aim: they send the hero's own spot.
	if skill.shape ~= "buff" and skill.shape ~= "mark" then
		tx, tz, target = aimFor(skill, ox, oz, explicitX, explicitZ)
	end
	local dirX, dirZ = Shapes2D.normalize(tx - ox, tz - oz)
	if dirX == 0 and dirZ == 0 then
		dirX, dirZ = facingX, facingZ
	end
	facingX, facingZ = dirX, dirZ

	remotes.UseSkill:FireServer(slot, Vector2.new(tx, tz))

	local total = totalCooldown[slotKey] or skill.cooldown or 0
	if uses > 1 then
		local left = usesLeft[slotKey] or uses
		if left >= uses then
			readyAt[slotKey] = now + total -- the first use of a full set starts the cooldown
		end
		usesLeft[slotKey] = left - 1
	else
		readyAt[slotKey] = math.max(now, readyAt[slotKey] or 0) + total
	end
	if slotKey == "attack" and target ~= 0 then
		stickyId = target
	end
	local Renderer = controller("EntityRenderer")
	if Renderer and Renderer.setTarget and target ~= 0 then
		Renderer.setTarget(target)
	end

	faceToward(root, dirX, dirZ)
	if skill.hopStuds and skill.hopStuds > 0 then
		-- Hop Back: shoot toward the aim while flipping away from it.
		local hop = skill.hopStuds
		startMotion(ox - dirX * hop, oz - dirZ * hop, HOP_SECONDS, HOP_HEIGHT)
		moveLockUntil = math.max(moveLockUntil, now + HOP_SECONDS)
	elseif skill.travel and skill.travel > 0 then
		startMotion(tx, tz, skill.delay or 0.4, LEAP_HEIGHT)
		moveLockUntil = math.max(moveLockUntil, now + (skill.delay or 0) + (skill.rootTime or 0))
	elseif (skill.rootTime or 0) > 0 then
		moveLockUntil = math.max(moveLockUntil, now + skill.rootTime)
	end

	local VFXController = controller("VFXController")
	if VFXController and VFXController.playSkill then
		-- Placed skills draw at the aim point; everything else starts at the hero.
		if skill.shape == "circle" or skill.shape == "summon" then
			VFXController.playSkill(slotKey, tx, tz, dirX, dirZ)
		else
			VFXController.playSkill(slotKey, ox, oz, dirX, dirZ)
		end
	end
	emit(slotKey, "cast")
	return true
end

local function dodge(): boolean
	if not canAct() or not ClientState.isUnlocked("dodge") then
		return false
	end
	local root = heroRoot()
	if root == nil then
		return false
	end
	local now = os.clock()
	if dodgeCharges < 1 then
		emit("dodge", "rejected")
		return false
	end
	if not TokenBucket.take(dodgeBucket, now) then
		return false
	end
	-- Direction: movement input, else the cursor on PC, else the facing (01 §5).
	local dx, dz = 0, 0
	local humanoid = heroHumanoid()
	if humanoid and humanoid.MoveDirection.Magnitude > MOVE_DEADZONE then
		dx, dz = Shapes2D.normalize(humanoid.MoveDirection.X, humanoid.MoveDirection.Z)
	elseif inputKind == "KeyboardMouse" then
		local mx, mz = mouseGroundPoint()
		if mx and mz then
			dx, dz = Shapes2D.normalize(mx - root.Position.X, mz - root.Position.Z)
		end
	end
	if dx == 0 and dz == 0 then
		dx, dz = facingX, facingZ
	end
	facingX, facingZ = dx, dz

	remotes.Dodge:FireServer(Vector2.new(dx, dz))

	if dodgeCharges >= Skills.Dodge.charges then
		dodgeRechargeAt = now + Skills.Dodge.recharge
	end
	dodgeCharges -= 1
	local p = root.Position
	faceToward(root, dx, dz)
	startMotion(p.X + dx * Skills.Dodge.distance, p.Z + dz * Skills.Dodge.distance, Skills.Dodge.duration, 0)
	moveLockUntil = math.max(moveLockUntil, now + Skills.Dodge.duration)

	local VFXController = controller("VFXController")
	if VFXController and VFXController.playSkill then
		VFXController.playSkill("dodge", p.X, p.Z, dx, dz)
	end
	emit("dodge", "cast")
	return true
end

local function anyAttackHeld(): boolean
	return next(attackHeldBy) ~= nil
end

local function setAttackHeld(source: string, held: boolean)
	local was = anyAttackHeld()
	if held then
		attackHeldBy[source] = true
	else
		attackHeldBy[source] = nil
	end
	local now = anyAttackHeld()
	if now and not was then
		emit("attack", "began")
		cast("attack", nil, nil, true)
	elseif was and not now then
		stickyId = 0 -- sticky targeting only lasts while Attack is held (01 §4)
		emit("attack", "ended")
	end
end

local function releaseAll()
	table.clear(attackHeldBy)
	table.clear(touchPending)
	stickyId = 0
end

-- [v3] Auto-Attack (05 §7 accessibility): is there an enemy the Attack could reach right now?
local autoAttackAccumulator = 0

local function autoAttackWanted(): boolean
	local profile = ClientState.get()
	local s = profile and profile.settings
	if s == nil or s.autoAttack ~= true then
		return false
	end
	if mode ~= "run" or not canAct() or not ClientState.isUnlocked("attack") then
		return false
	end
	local root = heroRoot()
	local Renderer = controller("EntityRenderer")
	if root == nil or Renderer == nil or Renderer.getTargets == nil then
		return false
	end
	local skill = skillFor("attack")
	local reach = if skill then skill.castRange or skill.range or Combat.AutoAim.fallbackRadius else 0
	local p = root.Position
	local n = Renderer.getTargets(candidates)
	for i = 1, n do
		local c = candidates[i]
		local d = reach + c.r
		if (c.x - p.X) ^ 2 + (c.z - p.Z) ^ 2 <= d * d then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------------------------
-- Per-frame upkeep

local function setControlsDisabled(disabled: boolean)
	if disabled == controlsDisabled or controls == nil then
		return
	end
	controlsDisabled = disabled
	pcall(function()
		if disabled then
			controls:Disable()
		else
			controls:Enable()
		end
	end)
end

local function onHeartbeat(dt: number)
	local now = os.clock()

	if dodgeCharges < Skills.Dodge.charges and now >= dodgeRechargeAt then
		dodgeCharges += 1
		dodgeRechargeAt = now + Skills.Dodge.recharge
	end

	local humanoid = heroHumanoid()
	if humanoid then
		local move = humanoid.MoveDirection
		if move.Magnitude > MOVE_DEADZONE and not motion.active then
			facingX, facingZ = Shapes2D.normalize(move.X, move.Z)
		end
	end

	autoAttackAccumulator += dt
	if autoAttackAccumulator >= AUTO_ATTACK_REFRESH then
		autoAttackAccumulator = 0
		local want = autoAttackWanted()
		if want ~= (attackHeldBy.auto == true) then
			setAttackHeld("auto", want)
		end
	end

	if anyAttackHeld() then
		if canAct() then
			if now >= (readyAt.attack or 0) - LOCAL_COOLDOWN_SLACK then
				cast("attack", nil, nil, true)
			end
		else
			releaseAll()
		end
	end

	setControlsDisabled(not enabled or now < moveLockUntil or motion.active)

	-- Keep the white chevron on what a tap would hit (touch/gamepad aim relies on it).
	targetAccumulator += dt
	if targetAccumulator >= TARGET_REFRESH then
		targetAccumulator = 0
		local Renderer = controller("EntityRenderer")
		if Renderer and Renderer.setTarget then
			local root = heroRoot()
			local id = 0
			if root and canAct() and inputKind ~= "KeyboardMouse" then
				local skill = skillFor("attack")
				-- Ranged Attacks (Quick Shot, Bolt Wrench) reach castRange; melee ones their range.
				local reach = if skill
					then skill.castRange or skill.range or Combat.AutoAim.fallbackRadius
					else Combat.AutoAim.fallbackRadius
				id = autoAimTarget(root.Position.X, root.Position.Z, reach)
			end
			Renderer.setTarget(id)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Bindings (ContextActionService; Pass when nothing happened so prompts still get the key)

local SINK = Enum.ContextActionResult.Sink
local PASS = Enum.ContextActionResult.Pass

local function onAttackAction(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local source = if input.UserInputType == Enum.UserInputType.MouseButton1 then "mouse" else "gamepad"
	if state == Enum.UserInputState.Begin then
		if not canAct() or not ClientState.isUnlocked("attack") then
			return PASS
		end
		setAttackHeld(source, true)
		return SINK
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		if attackHeldBy[source] then
			setAttackHeld(source, false)
		end
	end
	return PASS
end

local function skillAction(slotKey: string)
	return function(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
		if state ~= Enum.UserInputState.Begin then
			return PASS
		end
		if not canAct() or not ClientState.isUnlocked(slotKey) then
			return PASS -- e.g. E/X still reach a ProximityPrompt while the slot is locked
		end
		emit(slotKey, "began")
		cast(slotKey)
		return SINK
	end
end

local function onDodgeAction(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return PASS
	end
	if not canAct() or not ClientState.isUnlocked("dodge") then
		return PASS
	end
	emit("dodge", "began")
	dodge()
	return SINK
end

local function onBagAction(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return PASS
	end
	local Bag = controller("BagController")
	if Bag and Bag.toggle and ClientState.isUnlocked("bag") then
		Bag.toggle()
		return SINK
	end
	return PASS
end

local function onPickupAction(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return PASS
	end
	local Labels = controller("LootLabelController")
	if Labels and Labels.pickupNearest and Labels.pickupNearest() then
		return SINK
	end
	return PASS
end

local function onMapAction(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin or not enabled then
		return PASS
	end
	local Map = controller("MapController")
	if Map == nil or not ClientState.isUnlocked("map") then
		return PASS
	end
	if Map.isOpen and Map.isOpen() then
		if Map.close then
			Map.close()
		end
	elseif Map.open then
		Map.open()
	end
	return SINK
end

local nearestPrompt: () -> ProximityPrompt? -- defined with the prompt helpers below

local function onHeroAction(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin or not enabled or mode ~= "hub" then
		return PASS
	end
	local Picker = controller("HeroPickerController")
	if Picker == nil or not ClientState.isUnlocked("heroStation") then
		return PASS
	end
	if Picker.isOpen and Picker.isOpen() then
		if Picker.close then
			Picker.close()
		end
		return SINK
	end
	-- The server only switches heroes at the Hero station (HubService.canSwitchHero), so the
	-- hotkey opens the picker there too instead of failing later with "notInHub".
	local prompt = nearestPrompt()
	local anchor = if prompt then prompt.Parent else nil
	if anchor == nil or anchor:GetAttribute(Protocol.Attr.StationId) ~= Protocol.StationId.Hero then
		return PASS
	end
	if Picker.open then
		Picker.open()
	end
	return SINK
end

-- Actions are registered once and (un)bound per input mode, so a mode switch never leaks.
local function register(
	name: string,
	fn: (string, Enum.UserInputState, InputObject) -> Enum.ContextActionResult,
	...: any
)
	actionHandlers[name] = { fn = fn, keys = { ... } }
end

local function setBound(name: string, on: boolean)
	local entry = actionHandlers[name]
	if entry == nil or (boundActions[name] == true) == on then
		return
	end
	if on then
		ContextActionService:BindActionAtPriority(name, entry.fn, false, ACTION_PRIORITY, table.unpack(entry.keys))
		boundActions[name] = true
	else
		ContextActionService:UnbindAction(name)
		boundActions[name] = nil
	end
end

local function applyBindings()
	local hub = mode == "hub"
	for _, name in COMBAT_ACTIONS do
		setBound(name, not hub)
	end
	for _, name in HUB_ACTIONS do
		setBound(name, hub)
	end
	setBound("ShardfallBag", true)
	setBound("ShardfallPickup", not hub)
	setBound("ShardfallMapAnywhere", not hub)
end

---------------------------------------------------------------------------------------------
-- Station interaction (hub ProximityPrompts; also Lumi and other Interactables)

local shownPrompts: { [ProximityPrompt]: boolean } = {}

local function promptPosition(prompt: ProximityPrompt): Vector3?
	local parent = prompt.Parent
	if parent == nil then
		return nil
	elseif parent:IsA("BasePart") then
		return parent.Position
	elseif parent:IsA("Attachment") then
		return parent.WorldPosition
	elseif parent:IsA("Model") then
		return parent:GetPivot().Position
	end
	return nil
end

function nearestPrompt(): ProximityPrompt?
	local root = heroRoot()
	if root == nil then
		return nil
	end
	local best: ProximityPrompt? = nil
	local bestD = math.huge
	for prompt in shownPrompts do
		local pos = if prompt.Enabled then promptPosition(prompt) else nil
		if pos then
			local d = (pos - root.Position).Magnitude
			if d <= prompt.MaxActivationDistance + PROMPT_REACH_SLACK and d < bestD then
				best, bestD = prompt, d
			end
		end
	end
	return best
end

local function setMode(newMode: string)
	if newMode == mode then
		return
	end
	mode = newMode
	releaseAll()
	if next(actionHandlers) ~= nil then
		applyBindings()
	end
	for _, fn in table.clone(modeListeners) do
		xpcall(fn, function(err: unknown)
			warn("[InputController] onModeChanged listener error:", err)
		end, newMode)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function InputController.getInputKind(): string
	return inputKind
end

function InputController.onInputKindChanged(fn: (string) -> ()): () -> ()
	table.insert(kindListeners, fn)
	return function()
		local i = table.find(kindListeners, fn)
		if i then
			table.remove(kindListeners, i)
		end
	end
end

-- HUD touch buttons (and HUD clicks on PC). On touch, skills cast on release so a drag can aim.
function InputController.press(slotKey: string)
	if slotKey == "attack" then
		setAttackHeld("touch", true)
	elseif slotKey == "dodge" then
		emit("dodge", "began")
		dodge()
	elseif table.find(SLOT_KEYS, slotKey) then
		emit(slotKey, "began")
		if inputKind == "Touch" then
			touchPending[slotKey] = true
		else
			cast(slotKey)
		end
	end
end

function InputController.release(slotKey: string)
	if slotKey == "attack" then
		if attackHeldBy.touch then
			setAttackHeld("touch", false)
		end
		return
	end
	if touchPending[slotKey] then
		touchPending[slotKey] = nil
		cast(slotKey)
	end
	if slotKey ~= "dodge" then
		emit(slotKey, "ended")
	end
end

-- Touch drag-to-aim release: cast at a world point instead of auto-aiming.
function InputController.pressAt(slotKey: string, worldX: number, worldZ: number)
	if not (Shapes2D.isFiniteNumber(worldX) and Shapes2D.isFiniteNumber(worldZ)) then
		return
	end
	touchPending[slotKey] = nil
	if table.find(SLOT_KEYS, slotKey) then
		cast(slotKey, worldX, worldZ)
	end
end

-- Extension (contract gap): drag back onto the button cancels a pending touch cast (01 §4).
function InputController.cancel(slotKey: string)
	if touchPending[slotKey] then
		touchPending[slotKey] = nil
		emit(slotKey, "ended")
	end
end

function InputController.onAction(fn: (string, string) -> ()): () -> ()
	table.insert(actionListeners, fn)
	return function()
		local i = table.find(actionListeners, fn)
		if i then
			table.remove(actionListeners, i)
		end
	end
end

-- (remaining, total) seconds, client prediction.
function InputController.getCooldown(slotKey: string): (number, number)
	if slotKey == "dodge" then
		local left = if dodgeCharges > 0 then 0 else math.max(0, dodgeRechargeAt - os.clock())
		return left, Skills.Dodge.recharge
	end
	local total = totalCooldown[slotKey] or 0
	local skill = skillFor(slotKey)
	if maxUses(skill) > 1 then
		refillUses(slotKey, os.clock())
		-- A use in hand means the button works now; the sweep shows only when all are spent.
		if (usesLeft[slotKey] or maxUses(skill)) > 0 then
			return 0, total
		end
	end
	return math.max(0, (readyAt[slotKey] or 0) - os.clock()), total
end

function InputController.getDodgeCharges(): (number, number)
	local toNext = if dodgeCharges < Skills.Dodge.charges then math.max(0, dodgeRechargeAt - os.clock()) else 0
	return dodgeCharges, toNext
end

function InputController.setEnabled(on: boolean)
	enabled = on
	if not on then
		releaseAll()
	end
end

function InputController.setCombatEnabled(on: boolean)
	combatEnabled = on
	if not on then
		releaseAll()
	end
end

function InputController.isCombatEnabled(): boolean
	return combatEnabled
end

function InputController.getFacing(): (number, number)
	return facingX, facingZ
end

-- Extension (contract gap): Config/Skills id for a slot ("HammerSwing"), used for cast sounds.
function InputController.getSkillId(slotKey: string): string?
	local skill = skillFor(slotKey)
	return if skill then skill.id else nil
end

-- [v2] (uses left, max uses) for skills with `charges` (Double Leap, Two Mines); (1, 1) otherwise.
function InputController.getUses(slotKey: string): (number, number)
	local skill = skillFor(slotKey)
	local max = maxUses(skill)
	if max <= 1 then
		return 1, 1
	end
	refillUses(slotKey, os.clock())
	return usesLeft[slotKey] or max, max
end

-- [v2] The client copy of the resolved skill (Sparks + Legendaries). Read-only.
function InputController.getResolvedSkill(slotKey: string): { [string]: any }?
	return loadout[slotKey]
end

-- Extension (contract gap): "run" | "hub" input mode, and a listener for changes.
function InputController.getMode(): string
	return mode
end

function InputController.onModeChanged(fn: (string) -> ()): () -> ()
	table.insert(modeListeners, fn)
	return function()
		local i = table.find(modeListeners, fn)
		if i then
			table.remove(modeListeners, i)
		end
	end
end

-- Extension (contract gap): triggers the nearest shown ProximityPrompt (station, Lumi, statue).
-- For HUD "Talk/Open" buttons and touch players who tap a big button instead of the prompt.
function InputController.interactNearest(): boolean
	local prompt = nearestPrompt()
	if prompt == nil then
		return false
	end
	prompt:InputHoldBegin()
	prompt:InputHoldEnd()
	return true
end

-- Extension (contract gap): the prompt interactNearest would trigger (HUD can show its name).
function InputController.getNearestPrompt(): ProximityPrompt?
	return nearestPrompt()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function loadControls()
	task.spawn(function()
		local scripts = localPlayer:WaitForChild("PlayerScripts", 10)
		local module = scripts and scripts:WaitForChild("PlayerModule", 10)
		if module and module:IsA("ModuleScript") then
			local ok, playerModule = pcall(require, module)
			if ok and playerModule and playerModule.GetControls then
				controls = playerModule:GetControls()
				controlsDisabled = false
			end
		end
	end)
end

local function applyServerEvents()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.SkillRejected, function(ev)
		local slotKey = Protocol.SlotKey[tonumber(ev.slot) or 0]
		if slotKey == nil then
			return
		end
		local readyIn = math.max(0, tonumber(ev.readyIn) or 0)
		readyAt[slotKey] = os.clock() + readyIn
		if readyIn <= 0 then
			usesLeft[slotKey] = nil -- "reset" (Prismcatch) or a stale cooldown: all uses back
		elseif ev.reason == "cooldown" and maxUses(skillFor(slotKey)) > 1 then
			usesLeft[slotKey] = 0
		end
		if ev.reason ~= "reset" then
			emit(slotKey, "rejected")
		end
	end))
	trove:Add(StateEvents.on(E.Dodged, function(ev)
		local now = os.clock()
		dodgeCharges = math.clamp(tonumber(ev.chargesLeft) or dodgeCharges, 0, Skills.Dodge.charges)
		local rechargeIn = tonumber(ev.rechargeIn) or 0
		if dodgeCharges < Skills.Dodge.charges then
			dodgeRechargeAt = now + rechargeIn
		end
	end))
	trove:Add(StateEvents.on(E.LevelUp, function()
		refreshStatMults()
	end))
	trove:Add(StateEvents.on(E.Died, function()
		alive = false
		releaseAll()
		motion.active = false
	end))
	trove:Add(StateEvents.on(E.Respawned, function()
		alive = true
		table.clear(readyAt) -- the server respawns with cooldowns ready
		table.clear(usesLeft)
		dodgeCharges = Skills.Dodge.charges
	end))
	trove:Add(StateEvents.on(E.HeroSwitched, function()
		-- A different hero: none of the old cooldowns mean anything any more.
		table.clear(readyAt)
		table.clear(usesLeft)
		stickyId = 0
		refreshStatMults()
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		motion.active = false
	end))
end

function InputController.Init(reg: Types.Registry)
	registry = reg
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		inputKind = "Touch"
	elseif UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		inputKind = "Gamepad"
	end
	local last = kindFromInputType(UserInputService:GetLastInputType())
	if last then
		inputKind = last
	end
	-- The Hub place never fights: start in hub mode before the first Room event arrives.
	if ClientState.placeKind() == "Hub" then
		mode = "hub"
		combatEnabled = false
	end
	refreshStatMults()
end

function InputController.Start()
	remotes = Remotes.wait()
	loadControls()

	-- Reset Character would skip the co-op revive ring (the server also treats it as a normal
	-- death). SetCore throws until the CoreScripts registered it, so retry for a while.
	task.spawn(function()
		for _ = 1, 30 do
			if pcall(StarterGui.SetCore, StarterGui, "ResetButtonCallback", false) then
				return
			end
			task.wait(1)
		end
	end)

	trove:Connect(UserInputService.LastInputTypeChanged, function(t: Enum.UserInputType)
		local kind = kindFromInputType(t)
		if kind then
			setInputKind(kind)
		end
	end)
	trove:Connect(UserInputService.InputChanged, function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			rightStick = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	trove:Connect(UserInputService.InputEnded, function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			rightStick = Vector2.zero
		end
	end)

	register("ShardfallAttack", onAttackAction, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
	register("ShardfallSkill1", skillAction("skill1"), Enum.KeyCode.Q, Enum.KeyCode.ButtonX)
	register("ShardfallSkill2", skillAction("skill2"), Enum.KeyCode.E, Enum.KeyCode.ButtonY)
	register("ShardfallSuper", skillAction("super"), Enum.KeyCode.R, Enum.KeyCode.ButtonB)
	register("ShardfallDodge", onDodgeAction, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	register("ShardfallBag", onBagAction, Enum.KeyCode.B, Enum.KeyCode.DPadUp)
	register("ShardfallPickup", onPickupAction, Enum.KeyCode.ButtonL1)
	-- Hub: M = Map, H = Hero screen (gamepad: D-pad right / left). Runs: M shows the room map.
	register("ShardfallMap", onMapAction, Enum.KeyCode.M, Enum.KeyCode.DPadRight)
	register("ShardfallMapAnywhere", onMapAction, Enum.KeyCode.M)
	register("ShardfallHero", onHeroAction, Enum.KeyCode.H, Enum.KeyCode.DPadLeft)
	applyBindings()
	trove:Add(function()
		for name in boundActions do
			ContextActionService:UnbindAction(name)
		end
		table.clear(boundActions)
	end)

	trove:Connect(ProximityPromptService.PromptShown, function(prompt: ProximityPrompt)
		shownPrompts[prompt] = true
	end)
	trove:Connect(ProximityPromptService.PromptHidden, function(prompt: ProximityPrompt)
		shownPrompts[prompt] = nil
	end)

	trove:Connect(RunService.Heartbeat, onHeartbeat)
	-- Scripted roll/leap runs before physics so the humanoid never fights the CFrame we set.
	trove:Connect(RunService.PreSimulation, function()
		stepMotion()
	end)

	applyServerEvents()

	-- StateEvent Room is the one signal for combat on/off: the hub (roomId "hub") has none.
	local function applyRoom()
		if ClientState.room() ~= "" then
			local hub = ClientState.inHub()
			InputController.setCombatEnabled(not hub)
			setMode(if hub then "hub" else "run")
		end
	end
	trove:Add(ClientState.onChanged(function(what)
		if
			what == "gear"
			or what == "profile"
			or what == "level"
			or what == "stats"
			or what == "hero"
			or what == "sparks"
		then
			refreshStatMults()
		end
		if what == "room" then
			applyRoom()
		end
	end))
	applyRoom()

	trove:Connect(localPlayer.CharacterAdded, function()
		motion.active = false
		moveLockUntil = 0
		alive = true
		releaseAll()
		setControlsDisabled(false)
	end)
	trove:Add(function()
		setControlsDisabled(false)
		releaseAll()
	end)
end

function InputController.Destroy()
	trove:Clean()
end

return InputController
