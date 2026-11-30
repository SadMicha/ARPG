--!strict
-- One intent API across touch, PC and gamepad (01 §4, §5, §10; ARCHITECTURE §6.1). Movement stays
-- with the default PlayerModule controls (camera-relative WASD / sticks / floating joystick); this
-- controller only turns presses into UseSkill/Dodge intents with an aim point, predicts cooldowns
-- and dodge charges for the HUD, and plays the local half of movement skills (the hero's character
-- is client-owned, so the client rolls/leaps it and the server grants the AntiCheat burst).

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
local Power = require(Shared.Logic.Power)
local Shapes2D = require(Shared.Logic.Shapes2D)
local TokenBucket = require(Shared.Logic.TokenBucket)
local Skills = require(Shared.Config.Skills)
local Combat = require(Shared.Config.Combat)
local Heroes = require(Shared.Config.Heroes)
local Budgets = require(Shared.Config.Budgets)
local Trove = require(Shared.Util.Trove)

-- Local constants (input feel, not design numbers; listed as gaps).
local STICK_DEADZONE = 0.3
local MOVE_DEADZONE = 0.1
local LEAP_HEIGHT = 4 -- studs at the top of the Leap Slam arc
local BODY_RADIUS = 1.5 -- keep this far from walls when rolling/leaping into them
local TARGET_REFRESH = 0.1 -- seconds between auto-aim chevron updates
local LOCAL_COOLDOWN_SLACK = 0.05 -- fire this early; the server allows Combat.CooldownGrace
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value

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

local enabled = true
local combatEnabled = true
local alive = true

-- Cooldown prediction (server is the truth; SkillRejected corrects us).
local readyAt: { [string]: number } = {}
local totalCooldown: { [string]: number } = {}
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

local function skillFor(slotKey: string): any
	local hero = heroDef()
	local id = hero and hero.skills and hero.skills[slotKey]
	return if id then (Skills :: any)[id] else nil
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
	if now < (readyAt[slotKey] or 0) - LOCAL_COOLDOWN_SLACK then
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
	local tx, tz, target = aimFor(skill, ox, oz, explicitX, explicitZ)
	local dirX, dirZ = Shapes2D.normalize(tx - ox, tz - oz)
	if dirX == 0 and dirZ == 0 then
		dirX, dirZ = facingX, facingZ
	end
	facingX, facingZ = dirX, dirZ

	remotes.UseSkill:FireServer(slot, Vector2.new(tx, tz))

	readyAt[slotKey] = math.max(now, readyAt[slotKey] or 0) + (totalCooldown[slotKey] or skill.cooldown or 0)
	if slotKey == "attack" and target ~= 0 then
		stickyId = target
	end
	local Renderer = controller("EntityRenderer")
	if Renderer and Renderer.setTarget and target ~= 0 then
		Renderer.setTarget(target)
	end

	faceToward(root, dirX, dirZ)
	if skill.travel and skill.travel > 0 then
		startMotion(tx, tz, skill.delay or 0.4, LEAP_HEIGHT)
		moveLockUntil = math.max(moveLockUntil, now + (skill.delay or 0) + (skill.rootTime or 0))
	elseif (skill.rootTime or 0) > 0 then
		moveLockUntil = math.max(moveLockUntil, now + skill.rootTime)
	end

	local VFXController = controller("VFXController")
	if VFXController and VFXController.playSkill then
		if skill.shape == "circle" then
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
				local reach = if skill
					then skill.range or Combat.AutoAim.fallbackRadius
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

local function bind(name: string, fn: (string, Enum.UserInputState, InputObject) -> Enum.ContextActionResult, ...: any)
	ContextActionService:BindActionAtPriority(name, fn, false, ACTION_PRIORITY, ...)
	trove:Add(function()
		ContextActionService:UnbindAction(name)
	end)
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
		local readyIn = tonumber(ev.readyIn) or 0
		readyAt[slotKey] = os.clock() + math.max(0, readyIn)
		emit(slotKey, "rejected")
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
		dodgeCharges = Skills.Dodge.charges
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
	refreshStatMults()
end

function InputController.Start()
	remotes = Remotes.wait()
	loadControls()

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

	bind("ShardfallAttack", onAttackAction, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
	bind("ShardfallSkill1", skillAction("skill1"), Enum.KeyCode.Q, Enum.KeyCode.ButtonX)
	bind("ShardfallSkill2", skillAction("skill2"), Enum.KeyCode.E, Enum.KeyCode.ButtonY)
	bind("ShardfallSuper", skillAction("super"), Enum.KeyCode.R, Enum.KeyCode.ButtonB)
	bind("ShardfallDodge", onDodgeAction, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	bind("ShardfallBag", onBagAction, Enum.KeyCode.B, Enum.KeyCode.DPadUp)
	bind("ShardfallPickup", onPickupAction, Enum.KeyCode.ButtonL1)

	trove:Connect(RunService.Heartbeat, onHeartbeat)
	-- Scripted roll/leap runs before physics so the humanoid never fights the CFrame we set.
	trove:Connect(RunService.PreSimulation, function()
		stepMotion()
	end)

	applyServerEvents()

	-- StateEvent Room is the one signal for combat on/off: the hub (roomId "hub") has none.
	local function applyRoom()
		if ClientState.room() ~= "" then
			InputController.setCombatEnabled(not ClientState.inHub())
		end
	end
	trove:Add(ClientState.onChanged(function(what)
		if what == "gear" or what == "profile" or what == "level" or what == "stats" then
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
