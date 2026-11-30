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
--
-- [v3]
-- - Vela: thin, light steps, the crossbow raised on every Attack (shoot pose) and a backflip on Hop
--   Back (own: onAction("skill2", "cast"); others: their first Hop Bolt / Star Bolt spawning).
--   A cape sways when the rig gives it a "CapeJoint" Motor6D (the placeholder cape is welded).
-- - Emotes: a hero standing on the Show-off Stage (PlayerAttr.OnStage) replays its equipped emote
--   (PlayerAttr.Emote) every Social.Showoff.emoteEverySeconds; AssetIds.Animations.Emote* when set.
-- - Cosmetics (06 §7.5): HeroRigService dresses the rigs (skin tint, weapon glow light, back item,
--   follower orb, all marked with the "Cosmetic" attribute). Here every client decides what it
--   draws: other players' cosmetics only within 60 studs on mobile and at most 8 at once (closest
--   first), none of them at VFXController's Minimal tier, and no cosmetic lights on mobile with the
--   Battery Saver. A soft glow ring in the Glow cosmetic's color sits under each visible hero.
--   Skin tints cost nothing to draw, so they always show.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local AssetIds = require(Shared.Assets.AssetIds)
local Social = require(Shared.Config.Social)
local Shop = require(Shared.Config.Shop)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local RIG_ATTRIBUTE = "HeroRig" -- set by HeroRigService on characters built from our templates
local COSMETIC_ATTRIBUTE = "Cosmetic" -- HeroRigService marks every look part/light with it
-- [v3] Visual tuning (not design numbers).
local FLIP_SECONDS = 0.35 -- Vela's backflip
local FLIP_HOP = 1.2 -- studs of extra hop at the top of the flip (on the RootJoint)
local CAPE_SWAY = math.rad(12)
local EMOTE_SECONDS = 1.6
local EMOTE_WAVE_ANGLE = 2.6 -- arm raised high
local COSMETIC_REFRESH = 0.5 -- seconds between cosmetic visibility checks
local MOBILE_COSMETIC_RANGE = 60 -- 06 §7.5
local MOBILE_COSMETIC_MAX = 8
local GLOW_RING_DIAMETER = 4.4
local GLOW_RING_BASE = 0.55 -- transparency; breathes a little around it
local FEET_BELOW_ROOT = 2.95 -- same floor offset VFXController uses for hero rings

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
	twoHanded: boolean, -- [v3] the left arm joins the action pose (crossbow)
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
		twoHanded = false,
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
		twoHanded = false,
	},
	-- [v3] Vela: light, long strides; the crossbow snaps up level for every shot and lingers there
	-- (her Attack is the fastest, so the arm mostly stays raised while she fires).
	vela = {
		swingRad = math.rad(30),
		stridesPerStud = 0.4,
		bobStuds = 0.08,
		bobHz = 1.4,
		stepBob = 0.06,
		leanRad = math.rad(4),
		idleAnim = "VelaIdle",
		walkAnim = "VelaWalk",
		actionAnim = "VelaShoot",
		windUpAngle = 1.62, -- crossbow level with the eye
		releaseAngle = 1.75, -- a small kick up as the bolt leaves
		windUpSeconds = 0.05,
		releaseSeconds = 0.08,
		recoverSeconds = 0.3,
		twoHanded = true,
	},
}

type Rig = {
	character: Model,
	player: Player?,
	heroId: string,
	style: Style,
	humanoid: Humanoid,
	rightShoulder: Motor6D?,
	leftShoulder: Motor6D?,
	rightHip: Motor6D?,
	leftHip: Motor6D?,
	rootJoint: Motor6D?,
	neck: Motor6D?,
	capeJoint: Motor6D?,
	phase: number,
	actionAt: number, -- os.clock() of the last action (throw/swing/shot); -inf = none
	flipAt: number, -- [v3] Vela's backflip start; -inf = none
	emoteAt: number, -- [v3] current emote start; -inf = none
	emoteId: string, -- [v3] Config/Shop.Cosmetics id of the emote playing
	tracks: { idle: AnimationTrack?, walk: AnimationTrack?, action: AnimationTrack?, flip: AnimationTrack? },
	emoteTracks: { [string]: AnimationTrack },
	animator: Animator?,
	procedural: boolean,
	conns: { RBXScriptConnection },
	-- [v3] cosmetics
	cosVisible: boolean,
	cosDirty: boolean,
	glowRing: BasePart?,
	glowColor: Color3?,
	distance: number,
}

local HeroAnimator = {}

local registry: Types.Registry
local trove = Trove.new()
local rigs: { [Model]: Rig } = {}
local localPlayer = Players.LocalPlayer
local isMobile = false
local cosmeticFolder: Folder? = nil
local cosmeticAccumulator = 0
local sortBuffer: { Rig } = {} -- reused for the closest-first cosmetic pick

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

local function qualityTier(): number
	local VFXController = controller("VFXController")
	return if VFXController and VFXController.getQualityTier then VFXController.getQualityTier() else 0
end

---------------------------------------------------------------------------------------------
-- [v3] Cosmetics: what this client draws of other heroes' looks.

local function glowHex(player: Player?): string?
	if player == nil then
		return nil
	end
	local id = player:GetAttribute(Protocol.PlayerAttr.Glow)
	local def = if type(id) == "string" and id ~= "" then (Shop.Cosmetics :: any)[id] else nil
	return if def and type(def.colorHex) == "string" then def.colorHex else nil
end

local function setCosmeticInstance(inst: Instance, visible: boolean, lightsOk: boolean)
	if inst:IsA("BasePart") then
		inst.LocalTransparencyModifier = if visible then 0 else 1
	elseif inst:IsA("Light") then
		inst.Enabled = visible and lightsOk
	end
end

local function lightsAllowed(rig: Rig): boolean
	-- 06 §5.2: skills never spawn lights on mobile; a cosmetic light only on desktop or for your own
	-- hero without the Battery Saver.
	if not isMobile then
		return true
	end
	return rig.player == localPlayer and qualityTier() == 0
end

local function applyCosmeticVisibility(rig: Rig)
	rig.cosDirty = false
	local lightsOk = lightsAllowed(rig)
	for _, d in rig.character:GetDescendants() do
		if d:GetAttribute(COSMETIC_ATTRIBUTE) then
			setCosmeticInstance(d, rig.cosVisible, lightsOk)
		end
	end
	local ring = rig.glowRing
	if ring then
		ring.Transparency = if rig.cosVisible and rig.glowColor then GLOW_RING_BASE else 1
	end
end

local function refreshGlow(rig: Rig)
	local hex = glowHex(rig.player)
	rig.glowColor = if hex then Color.fromHex(hex) else nil
	local ring = rig.glowRing
	if hex and ring == nil and cosmeticFolder then
		local part = Instance.new("Part")
		part.Name = "GlowRing"
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(0.06, GLOW_RING_DIAMETER, GLOW_RING_DIAMETER)
		part.Material = Enum.Material.Neon
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Parent = cosmeticFolder
		rig.glowRing = part
		ring = part
	end
	if ring then
		ring.Color = rig.glowColor or ring.Color
	end
	rig.cosDirty = true
end

-- 2 Hz: own hero always; others closest first, within the mobile range and count, never at the
-- Minimal tier. Desktop draws every other hero's looks unless the tier says otherwise.
local function refreshCosmetics()
	local me = localPlayer.Character
	local meRoot = me and me:FindFirstChild("HumanoidRootPart")
	local origin = if meRoot and meRoot:IsA("BasePart") then meRoot.Position else nil
	local minimal = qualityTier() >= 2
	table.clear(sortBuffer)
	for _, rig in rigs do
		if rig.player == localPlayer then
			if not rig.cosVisible then
				rig.cosVisible, rig.cosDirty = true, true
			end
			continue
		end
		local root = rig.character:FindFirstChild("HumanoidRootPart")
		rig.distance = if origin
				and root
				and root:IsA("BasePart")
			then (root.Position - origin).Magnitude
			else math.huge
		table.insert(sortBuffer, rig)
	end
	table.sort(sortBuffer, function(a, b)
		return a.distance < b.distance
	end)
	for rank, rig in sortBuffer do
		local visible = not minimal
		if isMobile then
			visible = visible and rig.distance <= MOBILE_COSMETIC_RANGE and rank <= MOBILE_COSMETIC_MAX
		end
		if visible ~= rig.cosVisible then
			rig.cosVisible = visible
			rig.cosDirty = true
		end
	end
	for _, rig in rigs do
		if rig.cosDirty then
			applyCosmeticVisibility(rig)
		end
	end
end

local function updateGlowRings(now: number)
	for _, rig in rigs do
		local ring = rig.glowRing
		if ring and rig.cosVisible and rig.glowColor then
			local root = rig.character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				local p = root.Position
				local feet = p.Y - FEET_BELOW_ROOT -- R6 rigs: legs keep 2 studs, root is the torso centre
				ring.CFrame = CFrame.new(p.X, feet, p.Z) * CFrame.Angles(0, 0, math.pi / 2)
				ring.Transparency = GLOW_RING_BASE + 0.15 * math.sin(now * 2.2)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Rig tracking

local function untrack(character: Model)
	local rig = rigs[character]
	if rig == nil then
		return
	end
	rigs[character] = nil
	for _, conn in rig.conns do
		conn:Disconnect()
	end
	local ring = rig.glowRing
	if ring then
		ring:Destroy()
	end
end

local function track(character: Model)
	local heroId = character:GetAttribute(RIG_ATTRIBUTE)
	if rigs[character] or type(heroId) ~= "string" then
		return
	end
	local humanoid = character:WaitForChild("Humanoid", 5)
	if humanoid == nil or not humanoid:IsA("Humanoid") or character.Parent == nil or rigs[character] then
		return
	end
	local style = STYLES[heroId] or STYLES.brann
	local rig: Rig = {
		character = character,
		player = Players:GetPlayerFromCharacter(character),
		heroId = heroId,
		style = style,
		humanoid = humanoid,
		rightShoulder = findMotor(character, "Right Shoulder"),
		leftShoulder = findMotor(character, "Left Shoulder"),
		rightHip = findMotor(character, "Right Hip"),
		leftHip = findMotor(character, "Left Hip"),
		rootJoint = findMotor(character, "RootJoint"),
		neck = findMotor(character, "Neck"),
		capeJoint = findMotor(character, "CapeJoint"),
		phase = 0,
		actionAt = -math.huge,
		flipAt = -math.huge,
		emoteAt = -math.huge,
		emoteId = "",
		tracks = {},
		emoteTracks = {},
		animator = nil,
		-- An Animate script (Roblox default or ours later) owns the joints; do not fight it.
		procedural = character:FindFirstChild("Animate") == nil,
		conns = {},
		cosVisible = true,
		cosDirty = true,
		glowRing = nil,
		glowColor = nil,
		distance = 0,
	}
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		rig.animator = animator
		rig.tracks.idle = loadTrack(animator, style.idleAnim)
		rig.tracks.walk = loadTrack(animator, style.walkAnim)
		rig.tracks.action = loadTrack(animator, style.actionAnim)
		if heroId == "vela" then
			rig.tracks.flip = loadTrack(animator, "VelaHop")
		end
		if rig.tracks.idle or rig.tracks.walk then
			rig.procedural = false
		end
	end
	rigs[character] = rig
	table.insert(
		rig.conns,
		character.AncestryChanged:Connect(function()
			if not character:IsDescendantOf(game) then
				untrack(character)
			end
		end)
	)
	-- HeroRigService re-dresses the rig on every look change: new cosmetic parts must follow the
	-- current visibility. The marker attribute is set right after parenting, so look a frame later.
	table.insert(
		rig.conns,
		character.DescendantAdded:Connect(function(d: Instance)
			task.defer(function()
				if rigs[character] == rig and d.Parent and d:GetAttribute(COSMETIC_ATTRIBUTE) then
					setCosmeticInstance(d, rig.cosVisible, lightsAllowed(rig))
				end
			end)
		end)
	)
	local player = rig.player
	if player then
		table.insert(
			rig.conns,
			player:GetAttributeChangedSignal(Protocol.PlayerAttr.Glow):Connect(function()
				refreshGlow(rig)
			end)
		)
	end
	refreshGlow(rig)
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

-- [v3] Emote poses (procedural fallback when AssetIds.Animations.Emote* is 0).
-- Returns (right shoulder angle?, root yaw?) for the emote `t` seconds in.
local function emotePose(emoteId: string, t: number): (number?, number?)
	if t < 0 or t >= EMOTE_SECONDS then
		return nil, nil
	end
	local k = t / EMOTE_SECONDS
	if emoteId == "emoteSpin" then
		local s = k * k * (3 - 2 * k)
		return nil, s * 2 * math.pi
	end
	-- Wave (and any emote without its own pose): arm up, hand waving side to side.
	local up = math.min(1, t / 0.2) * math.min(1, (EMOTE_SECONDS - t) / 0.25)
	return EMOTE_WAVE_ANGLE * up + math.sin(t * 14) * 0.25 * up, nil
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
	local waveArm, spinYaw = emotePose(rig.emoteId, now - rig.emoteAt)
	setAngle(rig.rightShoulder, waveArm or throw or swing)
	-- A crossbow is held with both hands: the left arm mirrors the shot (left joints are mirrored).
	setAngle(rig.leftShoulder, if throw and style.twoHanded then -throw * 0.85 else swing)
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
		local cf = CFrame.new(0, 0, bob) * CFrame.Angles(-lean, 0, 0)
		local ft = (now - rig.flipAt) / FLIP_SECONDS
		if ft >= 0 and ft < 1 then
			-- [v3] Backflip: one turn backwards around the side axis with a small hop.
			local s = ft * ft * (3 - 2 * ft)
			cf = CFrame.new(0, 0, bob + math.sin(ft * math.pi) * FLIP_HOP) * CFrame.Angles(s * 2 * math.pi, 0, 0)
		elseif spinYaw then
			cf *= CFrame.Angles(0, 0, spinYaw) -- [v3] Happy Spin: a turn around the up axis
		end
		rig.rootJoint.Transform = cf
	end
	if rig.neck and style.stepBob > 0 then
		-- The head lags the hop a little, which reads as a springy, toy-like walk.
		local nod = if moving then math.sin(rig.phase * 2) * 0.06 else 0
		rig.neck.Transform = CFrame.Angles(nod, 0, 0)
	end
	if rig.capeJoint then
		-- The cape trails behind the walk and flutters a little in place.
		local flutter = math.sin(now * 3 + rig.phase) * 0.25
		local sway = if moving then CAPE_SWAY * (0.6 + 0.4 * math.abs(math.sin(rig.phase))) else CAPE_SWAY * 0.2
		rig.capeJoint.Transform = CFrame.Angles(sway + flutter * CAPE_SWAY, 0, 0)
	end
end

-- [v3] Show-off Stage: replay the equipped emote while standing on the stage.
local function updateEmote(rig: Rig, now: number)
	local player = rig.player
	if player == nil or player:GetAttribute(Protocol.PlayerAttr.OnStage) ~= true then
		return
	end
	local emote = player:GetAttribute(Protocol.PlayerAttr.Emote)
	if type(emote) ~= "string" or emote == "" then
		return
	end
	if now - rig.emoteAt < math.max(Social.Showoff.emoteEverySeconds, EMOTE_SECONDS) then
		return
	end
	rig.emoteAt = now
	rig.emoteId = emote
	-- "emoteWave" -> AssetIds.Animations.EmoteWave
	local key = "Emote" .. string.sub(emote, 6)
	local animator = rig.animator
	local emoteTrack: AnimationTrack? = rig.emoteTracks[key]
	if not emoteTrack and animator then
		local loaded = loadTrack(animator, key)
		if loaded then
			rig.emoteTracks[key] = loaded
			emoteTrack = loaded
		end
	end
	if emoteTrack then
		emoteTrack:Play(0.1)
	end
end

local function step(dt: number)
	local now = os.clock()
	for _, rig in rigs do
		updateEmote(rig, now)
		stepRig(rig, dt, now)
	end
	cosmeticAccumulator += dt
	if cosmeticAccumulator >= COSMETIC_REFRESH then
		cosmeticAccumulator = 0
		refreshCosmetics()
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

local function playFlip(rig: Rig)
	local now = os.clock()
	if now - rig.flipAt < FLIP_SECONDS then
		return -- a 5-bolt fan spawns 5 projectiles: one flip
	end
	rig.flipAt = now
	local flip = rig.tracks.flip
	if flip and not rig.procedural then
		flip:Play(0.05)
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

-- [v3] Extension (contract gap): Vela's Hop Back backflip.
function HeroAnimator.playFlip(player: Player)
	local rig = rigOf(player)
	if rig then
		playFlip(rig)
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
	isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local fx = Workspace:FindFirstChild("ClientFx")
	if fx == nil then
		local f = Instance.new("Folder")
		f.Name = "ClientFx"
		f.Parent = Workspace
		fx = f
	end
	local folder = Instance.new("Folder")
	folder.Name = "Cosmetics"
	folder.Parent = fx
	cosmeticFolder = folder
	trove:Add(folder)
end

function HeroAnimator.Start()
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	trove:Connect(Players.PlayerAdded, watchPlayer)
	-- After the Animator step, so procedural Transforms are what gets simulated and rendered.
	trove:Connect(RunService.PreSimulation, step)
	-- Anchored glow rings follow the heroes after physics moved them.
	trove:Connect(RunService.RenderStepped, function()
		updateGlowRings(os.clock())
	end)

	-- Own hero: the attack press is the throw/swing/shot moment (no round trip); Hop Back flips.
	local Input = controller("InputController")
	if Input and Input.onAction then
		trove:Add(Input.onAction(function(slotKey: string, phase: string)
			if phase ~= "cast" then
				return
			end
			if slotKey == "attack" then
				HeroAnimator.playAction(localPlayer)
			elseif slotKey == "skill2" then
				local rig = rigOf(localPlayer)
				local skillId = if Input.getSkillId then Input.getSkillId("skill2") else nil
				if rig and skillId == "HopBack" then
					playFlip(rig)
				end
			end
		end))
	end
	-- Other heroes: their projectiles leaving the hand are their throws, shots and flips.
	local Renderer = controller("EntityRenderer")
	if Renderer and Renderer.onProjectile then
		local PK = Protocol.ProjectileKind
		trove:Add(Renderer.onProjectile(function(kind: number, ownerUserId: number)
			if ownerUserId == localPlayer.UserId then
				return
			end
			local owner = Players:GetPlayerByUserId(ownerUserId)
			local rig = if owner then rigOf(owner) else nil
			if rig == nil then
				return
			end
			if kind == PK.HopBolt then
				playFlip(rig)
			elseif kind == PK.Wrench or kind == PK.StarBolt or kind == PK.BigStarBolt then
				playAction(rig)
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
