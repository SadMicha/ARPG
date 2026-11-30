--!strict
-- Walk, idle and action poses for hero rigs (characters with the "HeroRig" attribute, value = hero
-- id; ARCHITECTURE §6.6). The generated rigs have no Animate script, so without this a hero would
-- slide. When AssetIds.Animations has real ids they play through the Animator; until then a cheap
-- procedural limb swing and bob runs on the R6 Motor6D.Transform slots (local only, never
-- replicated). Every client animates every hero it sees, so other players look alive too.
--
-- [v2] Mox: shorter limbs (quicker, wider steps), a bouncy backpack bob and a throw pose for each
-- Bolt Wrench. The local hero throws on InputController.onAction("attack", "cast"); other players'
-- Mox throw when their wrench projectile spawns (EntityRenderer.onProjectile), so nobody needs an
-- extra remote. Brann gets the same treatment with an overhead hammer swing.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local RIG_ATTRIBUTE = "HeroRig" -- set by HeroRigService on characters built from our templates

-- Per-hero feel (visual tuning, not design numbers). Mox is the smallest hero: shorter legs take
-- more steps per stud, and the backpack workshop bounces on every step.
type Style = {
	swingRad: number, -- arm/leg swing at full walking speed
	stridesPerStud: number, -- swing cycles (radians / 2π) per stud walked
	bobStuds: number, -- idle breathing
	bobHz: number,
	stepBob: number, -- extra torso hop per step while walking (backpack bounce)
	leanRad: number, -- forward lean while walking
	idleAnim: string,
	walkAnim: string,
	actionAnim: string,
	-- Action pose (right shoulder angle keyframes, R6 convention: + raises the arm forward/up)
	windUpAngle: number,
	releaseAngle: number,
	windUpSeconds: number,
	releaseSeconds: number,
	recoverSeconds: number,
}

local STYLES: { [string]: Style } = {
	brann = {
		swingRad = math.rad(35),
		stridesPerStud = 0.35,
		bobStuds = 0.12,
		bobHz = 1.2,
		stepBob = 0,
		leanRad = 0,
		idleAnim = "BrannIdle",
		walkAnim = "BrannWalk",
		actionAnim = "BrannSwing",
		windUpAngle = 2.9, -- hammer raised overhead
		releaseAngle = 0.6, -- slammed down in front
		windUpSeconds = 0.12,
		releaseSeconds = 0.14,
		recoverSeconds = 0.2,
	},
	mox = {
		swingRad = math.rad(45),
		stridesPerStud = 0.5,
		bobStuds = 0.1,
		bobHz = 1.6,
		stepBob = 0.22,
		leanRad = math.rad(6),
		idleAnim = "MoxIdle",
		walkAnim = "MoxWalk",
		actionAnim = "MoxThrow",
		windUpAngle = 3.1, -- wrench cocked back over the shoulder
		releaseAngle = 1.3, -- arm follows through forward
		windUpSeconds = 0.08,
		releaseSeconds = 0.1,
		recoverSeconds = 0.18,
	},
}

type Rig = {
	character: Model,
	heroId: string,
	style: Style,
	humanoid: Humanoid,
	rightShoulder: Motor6D?,
	leftShoulder: Motor6D?,
	rightHip: Motor6D?,
	leftHip: Motor6D?,
	rootJoint: Motor6D?,
	neck: Motor6D?,
	phase: number,
	actionAt: number, -- os.clock() of the last action (throw/swing); -inf = none
	tracks: { idle: AnimationTrack?, walk: AnimationTrack?, action: AnimationTrack? },
	procedural: boolean,
	conn: RBXScriptConnection?,
}

local HeroAnimator = {}

local registry: Types.Registry
local trove = Trove.new()
local rigs: { [Model]: Rig } = {}
local localPlayer = Players.LocalPlayer

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function findMotor(character: Model, name: string): Motor6D?
	local m = character:FindFirstChild(name, true)
	return if m and m:IsA("Motor6D") then m else nil
end

local function loadTrack(animator: Animator, key: string): AnimationTrack?
	local content = AssetIds.content((AssetIds.Animations :: any)[key])
	if content == nil then
		return nil
	end
	local anim = Instance.new("Animation")
	anim.AnimationId = content
	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	return if ok then track else nil
end

local function untrack(character: Model)
	local rig = rigs[character]
	if rig == nil then
		return
	end
	rigs[character] = nil
	if rig.conn then
		rig.conn:Disconnect()
	end
end

local function track(character: Model)
	local heroId = character:GetAttribute(RIG_ATTRIBUTE)
	if rigs[character] or type(heroId) ~= "string" then
		return
	end
	local humanoid = character:WaitForChild("Humanoid", 5)
	if humanoid == nil or not humanoid:IsA("Humanoid") or character.Parent == nil then
		return
	end
	local style = STYLES[heroId] or STYLES.brann
	local rig: Rig = {
		character = character,
		heroId = heroId,
		style = style,
		humanoid = humanoid,
		rightShoulder = findMotor(character, "Right Shoulder"),
		leftShoulder = findMotor(character, "Left Shoulder"),
		rightHip = findMotor(character, "Right Hip"),
		leftHip = findMotor(character, "Left Hip"),
		rootJoint = findMotor(character, "RootJoint"),
		neck = findMotor(character, "Neck"),
		phase = 0,
		actionAt = -math.huge,
		tracks = {},
		-- An Animate script (Roblox default or ours later) owns the joints; do not fight it.
		procedural = character:FindFirstChild("Animate") == nil,
		conn = nil,
	}
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		rig.tracks.idle = loadTrack(animator, style.idleAnim)
		rig.tracks.walk = loadTrack(animator, style.walkAnim)
		rig.tracks.action = loadTrack(animator, style.actionAnim)
		if rig.tracks.idle or rig.tracks.walk then
			rig.procedural = false
		end
	end
	rigs[character] = rig
	rig.conn = character.AncestryChanged:Connect(function()
		if not character:IsDescendantOf(game) then
			untrack(character)
		end
	end)
end

local function setAngle(motor: Motor6D?, angle: number)
	if motor then
		motor.Transform = CFrame.Angles(0, 0, angle)
	end
end

-- Right shoulder angle of the action pose at `t` seconds after it started (nil = no action).
local function actionAngle(style: Style, t: number): number?
	local a, b, c = style.windUpSeconds, style.releaseSeconds, style.recoverSeconds
	if t < 0 or t >= a + b + c then
		return nil
	end
	if t < a then
		return style.windUpAngle * (t / a)
	elseif t < a + b then
		local k = (t - a) / b
		return style.windUpAngle + (style.releaseAngle - style.windUpAngle) * k * k
	end
	return style.releaseAngle * (1 - (t - a - b) / c)
end

local function stepRig(rig: Rig, dt: number, now: number)
	local style = rig.style
	local speed = rig.humanoid.MoveDirection.Magnitude * rig.humanoid.WalkSpeed
	local moving = speed > 0.5
	if not rig.procedural then
		local idle, walk = rig.tracks.idle, rig.tracks.walk
		if walk and moving ~= walk.IsPlaying then
			if moving then
				walk:Play(0.15)
			else
				walk:Stop(0.15)
			end
		end
		if idle and not idle.IsPlaying then
			idle:Play(0.2)
		end
		return
	end
	rig.phase = (rig.phase + dt * speed * style.stridesPerStud * 2 * math.pi) % (2 * math.pi)
	local swing = if moving then math.sin(rig.phase) * style.swingRad else 0
	-- Same sign convention as Roblox's R6 Animate: shoulders +a, hips -a (left joints are mirrored).
	local throw = actionAngle(style, now - rig.actionAt)
	setAngle(rig.rightShoulder, throw or swing)
	setAngle(rig.leftShoulder, swing)
	setAngle(rig.rightHip, -swing)
	setAngle(rig.leftHip, -swing)
	if rig.rootJoint then
		local bob: number
		if moving then
			-- |sin| peaks twice per stride: one hop per step, which bounces the backpack.
			bob = math.abs(math.sin(rig.phase)) * (style.bobStuds * 2 + style.stepBob)
		else
			bob = math.sin(now * style.bobHz * 2 * math.pi) * style.bobStuds
		end
		local lean = if moving then style.leanRad else 0
		-- RootJoint's local Z is world up and its X is the hero's side axis (R6 orientation).
		rig.rootJoint.Transform = CFrame.new(0, 0, bob) * CFrame.Angles(-lean, 0, 0)
	end
	if rig.neck and style.stepBob > 0 then
		-- The head lags the hop a little, which reads as a springy, toy-like walk.
		local nod = if moving then math.sin(rig.phase * 2) * 0.06 else 0
		rig.neck.Transform = CFrame.Angles(nod, 0, 0)
	end
end

local function step(dt: number)
	local now = os.clock()
	for _, rig in rigs do
		stepRig(rig, dt, now)
	end
end

local function rigOf(player: Player): Rig?
	local character = player.Character
	return if character then rigs[character] else nil
end

local function playAction(rig: Rig)
	rig.actionAt = os.clock()
	local action = rig.tracks.action
	if action and not rig.procedural then
		action:Play(0.05)
	end
end

---------------------------------------------------------------------------------------------
-- Public API (extension, contract gap): other controllers can trigger an action pose.

function HeroAnimator.playAction(player: Player)
	local rig = rigOf(player)
	if rig then
		playAction(rig)
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function watchPlayer(player: Player)
	if player.Character then
		task.spawn(track, player.Character)
	end
	trove:Connect(player.CharacterAdded, function(character: Model)
		task.spawn(track, character)
	end)
	-- HeroRigService sets HeroRig on a fresh rig; a late attribute still gets picked up.
	trove:Connect(player.CharacterAppearanceLoaded, function(character: Model)
		task.spawn(track, character)
	end)
end

function HeroAnimator.Init(reg: Types.Registry)
	registry = reg
end

function HeroAnimator.Start()
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	trove:Connect(Players.PlayerAdded, watchPlayer)
	-- After the Animator step, so procedural Transforms are what gets simulated and rendered.
	trove:Connect(RunService.PreSimulation, step)

	-- Own hero: the attack press is the throw/swing moment (no round trip).
	local Input = controller("InputController")
	if Input and Input.onAction then
		trove:Add(Input.onAction(function(slotKey: string, phase: string)
			if slotKey == "attack" and phase == "cast" then
				HeroAnimator.playAction(localPlayer)
			end
		end))
	end
	-- Other heroes: a Bolt Wrench leaving their hand is their throw.
	local Renderer = controller("EntityRenderer")
	if Renderer and Renderer.onProjectile then
		trove:Add(Renderer.onProjectile(function(kind: number, ownerUserId: number)
			if kind ~= Protocol.ProjectileKind.Wrench or ownerUserId == localPlayer.UserId then
				return
			end
			local owner = Players:GetPlayerByUserId(ownerUserId)
			if owner then
				HeroAnimator.playAction(owner)
			end
		end))
	end
end

function HeroAnimator.Destroy()
	for character in rigs do
		untrack(character)
	end
	trove:Clean()
end

return HeroAnimator
