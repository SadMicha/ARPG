--!strict
-- Walk and idle animation for hero rigs (characters with the "HeroRig" attribute). The generated
-- StarterCharacter has no Animate script, so without this Brann would slide. When
-- AssetIds.Animations has real ids they play through the Animator; until then a cheap procedural
-- limb swing and bob runs on the R6 Motor6D.Transform slots (local only, never replicated).
-- Every client animates every hero it sees, so other players look alive too.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local RIG_ATTRIBUTE = "HeroRig" -- set by HeroRigService on characters built from our template
local SWING_RAD = math.rad(35) -- arm/leg swing at full walking speed
local STRIDES_PER_STUD = 0.35 -- swing cycles (radians / 2π) per stud walked
local BOB_STUDS = 0.12 -- idle breathing
local BOB_HZ = 1.2

type Rig = {
	humanoid: Humanoid,
	rightShoulder: Motor6D?,
	leftShoulder: Motor6D?,
	rightHip: Motor6D?,
	leftHip: Motor6D?,
	rootJoint: Motor6D?,
	phase: number,
	tracks: { idle: AnimationTrack?, walk: AnimationTrack? },
	procedural: boolean,
}

local HeroAnimator = {}

local trove = Trove.new()
local rigs: { [Model]: Rig } = {}

local function findMotor(character: Model, name: string): Motor6D?
	local m = character:FindFirstChild(name, true)
	return if m and m:IsA("Motor6D") then m else nil
end

local function loadTrack(animator: Animator, id: number): AnimationTrack?
	local content = AssetIds.content(id)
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

local function track(character: Model)
	if rigs[character] or character:GetAttribute(RIG_ATTRIBUTE) == nil then
		return
	end
	local humanoid = character:WaitForChild("Humanoid", 5)
	if humanoid == nil or not humanoid:IsA("Humanoid") or character.Parent == nil then
		return
	end
	local rig: Rig = {
		humanoid = humanoid,
		rightShoulder = findMotor(character, "Right Shoulder"),
		leftShoulder = findMotor(character, "Left Shoulder"),
		rightHip = findMotor(character, "Right Hip"),
		leftHip = findMotor(character, "Left Hip"),
		rootJoint = findMotor(character, "RootJoint"),
		phase = 0,
		tracks = {},
		-- An Animate script (Roblox default or ours later) owns the joints; do not fight it.
		procedural = character:FindFirstChild("Animate") == nil,
	}
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		rig.tracks.idle = loadTrack(animator, AssetIds.Animations.BrannIdle)
		rig.tracks.walk = loadTrack(animator, AssetIds.Animations.BrannWalk)
		if rig.tracks.idle or rig.tracks.walk then
			rig.procedural = false
		end
	end
	rigs[character] = rig
	character.AncestryChanged:Connect(function()
		if character.Parent == nil then
			rigs[character] = nil
		end
	end)
end

local function setAngle(motor: Motor6D?, angle: number)
	if motor then
		motor.Transform = CFrame.Angles(0, 0, angle)
	end
end

local function step(dt: number)
	local now = os.clock()
	for _, rig in rigs do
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
			continue
		end
		rig.phase = (rig.phase + dt * speed * STRIDES_PER_STUD * 2 * math.pi) % (2 * math.pi)
		local swing = if moving then math.sin(rig.phase) * SWING_RAD else 0
		-- Same sign convention as Roblox's R6 Animate: shoulders +a, hips -a (left joints are mirrored).
		setAngle(rig.rightShoulder, swing)
		setAngle(rig.leftShoulder, swing)
		setAngle(rig.rightHip, -swing)
		setAngle(rig.leftHip, -swing)
		if rig.rootJoint then
			local bob = if moving
				then math.abs(math.sin(rig.phase)) * BOB_STUDS * 2
				else math.sin(now * BOB_HZ * 2 * math.pi) * BOB_STUDS
			-- RootJoint's local Z is world up (R6 orientation).
			rig.rootJoint.Transform = CFrame.new(0, 0, bob)
		end
	end
end

local function watchPlayer(player: Player)
	if player.Character then
		task.spawn(track, player.Character)
	end
	trove:Connect(player.CharacterAdded, function(character: Model)
		task.spawn(track, character)
	end)
end

function HeroAnimator.Init(_reg: Types.Registry) end

function HeroAnimator.Start()
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	trove:Connect(Players.PlayerAdded, watchPlayer)
	-- After the Animator step, so procedural Transforms are what gets simulated and rendered.
	trove:Connect(RunService.PreSimulation, step)
end

function HeroAnimator.Destroy()
	trove:Clean()
	table.clear(rigs)
end

return HeroAnimator
