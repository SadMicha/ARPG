--!strict
-- Fixed isometric follow camera (06 §6, ARCHITECTURE §6.2). Scriptable camera driven every render
-- step: pitch 55°, yaw 45°, FOV 38, two zoom presets, follow smoothing with a small lead toward
-- movement, capped screen shake and fading of Occluder-tagged walls. There is no rotation anywhere,
-- so WASD stays predictable for kids (camera-relative movement keeps working off this CFrame).
--
-- [v2] Two modes, same angles (ARCHITECTURE §6.2, 06 §6 "no rotation anywhere"):
--   "hub" - Lumen Square: a calmer follow (no lead, slower smoothing) a little farther out, so the
--           stations around the plaza stay in view; boss presets never apply.
--   "run" - zones (prologue and Glimmerwood): the combat camera. BossStart (bosses and mini-bosses)
--           switches to Far, BossEnd back to Near; Dizzy and phase roars add a thump.
-- The mode follows StateEvent Room ("hub" = hub) and resets on every area change.
--
-- [v3] The launch ending (StateEvent EndingScene, Coralcrest.Ending): the "ending" preset holds the
-- spot where the Queen fell, pulls out to the far distance and slowly tilts up to the sky crack
-- (VFXController draws it straight ahead of this view). Beat Done eases back to the normal camera.
-- Prism Climb uses the normal presets.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local CameraConfig = require(Shared.Config.Camera)
local Coralcrest = require(Shared.Config.Coralcrest)
local Trove = require(Shared.Util.Trove)

-- Local constants that are not design numbers in Config/Camera (reported as gaps).
local RENDER_STEP_NAME = "ShardfallCamera"
local ZOOM_SMOOTHING = 0.35 -- seconds to settle on a new zoom preset
local FOCUS_HEIGHT = 2 -- studs above the root: look at the hero's chest, not the feet
local OCCLUSION_INTERVAL = 0.1 -- 10 Hz is plenty for fading walls
local OCCLUSION_RADIUS = 1.5 -- spherecast radius so thin gaps do not flicker
local MAX_OCCLUDER_HITS = 4
local PINCH_THRESHOLD = 0.15 -- relative pinch scale change that flips the preset
local SNAP_DISTANCE = 60 -- a jump this large (respawn/teleport) snaps instead of gliding
local HUB_DISTANCE = 48 -- hub "near" preset: a few studs farther so two stations fit on screen
local HUB_SMOOTHING = 0.2 -- seconds; the hub is for strolling, not dodging
-- [v3] Ending camera (visual tuning).
local ENDING_LIFT = 46 -- studs the look target rises: tilts the view up to the sky crack
local ENDING_TILT_SECONDS = 9 -- PrismGlow -> CrackOpens: the slow pan up
local ENDING_RETURN_SECONDS = 1.5
local ENDING_SAFETY_SECONDS = 25 -- no Done beat at all (lost event): give the camera back anyway

local CameraController = {}

local registry: Types.Registry
local trove = Trove.new()

local localPlayer = Players.LocalPlayer

local mode = "run" -- "hub" | "run"
local zoomPreset = "near"
local currentDistance = CameraConfig.Zoom.near
local focusOverride: Vector3? = nil
local smoothedFocus: Vector3? = nil
-- [v3] Ending scene state: started (os.clock), ended (0 = still running), the held focus.
local endingStartedAt = 0
local endingDoneAt = 0
local endingFocus: Vector3? = nil
local endingLift = 0 -- current look-up studs (eased)

-- Shake state: one decaying impulse; a new stronger one replaces a weaker one.
local shakeAmplitude = 0
local shakeStartedAt = 0
local shakeSeed = 0

-- Occluders currently faded: part -> true. Reused between scans.
local fadedParts: { [BasePart]: boolean } = {}
local hitThisScan: { [BasePart]: boolean } = {}
local occlusionAccumulator = 0
local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Include
local occluderList: { Instance } = {}

-- The view direction never changes, so precompute the unit offset from focus to camera.
local pitch = math.rad(CameraConfig.PitchDeg)
local yaw = math.rad(CameraConfig.YawDeg)
local OFFSET_DIR = Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))

local function currentRoot(): BasePart?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function currentHumanoid(): Humanoid?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

local function shakeSetting(): string
	local profile = ClientState.get()
	if profile and profile.settings and type(profile.settings.shake) == "string" then
		return profile.settings.shake
	end
	return "full"
end

-- Studs from the focus for a preset in the current mode.
local function distanceFor(preset: string): number
	if mode == "hub" and preset == "near" then
		return HUB_DISTANCE
	end
	return CameraConfig.Zoom[preset] or CameraConfig.Zoom.near
end

local function rebuildOccluderFilter()
	table.clear(occluderList)
	for _, inst in CollectionService:GetTagged(Protocol.Tag.Occluder) do
		if inst:IsDescendantOf(Workspace) then
			table.insert(occluderList, inst)
		end
	end
	raycastParams.FilterDescendantsInstances = occluderList
end

local function setFaded(part: BasePart, on: boolean)
	part.LocalTransparencyModifier = if on then CameraConfig.OccluderTransparency else 0
end

-- Occluders may be tagged as parts or as whole models; fade every part of the tagged thing.
local function taggedRoot(inst: Instance): Instance?
	local node: Instance? = inst
	while node and node ~= Workspace do
		if CollectionService:HasTag(node, Protocol.Tag.Occluder) then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function markHit(root: Instance)
	if root:IsA("BasePart") then
		hitThisScan[root] = true
	end
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			hitThisScan[d] = true
		end
	end
end

local function updateOcclusion(cameraPos: Vector3, focus: Vector3)
	table.clear(hitThisScan)
	if #occluderList > 0 then
		local origin = cameraPos
		local toFocus = focus - origin
		-- Peel through stacked walls: each cast continues from just past the last hit.
		for _ = 1, MAX_OCCLUDER_HITS do
			local dist = toFocus.Magnitude
			if dist < 0.5 then
				break
			end
			local result = Workspace:Spherecast(origin, OCCLUSION_RADIUS, toFocus, raycastParams)
			if result == nil then
				break
			end
			local inst = result.Instance
			local root = taggedRoot(inst)
			if root == nil then
				break
			end
			markHit(root)
			local unit = toFocus.Unit
			origin = result.Position + unit * 0.5
			toFocus = focus - origin
			if toFocus:Dot(unit) <= 0 then
				break
			end
		end
	end
	for part in fadedParts do
		if not hitThisScan[part] then
			fadedParts[part] = nil
			if part.Parent then
				setFaded(part, false)
			end
		end
	end
	for part in hitThisScan do
		if not fadedParts[part] then
			fadedParts[part] = true
			setFaded(part, true)
		end
	end
end

local function shakeOffset(now: number): Vector3
	if shakeAmplitude <= 0 then
		return Vector3.zero
	end
	local t = now - shakeStartedAt
	local duration = CameraConfig.Shake.duration
	if t >= duration then
		shakeAmplitude = 0
		return Vector3.zero
	end
	local decay = 1 - t / duration
	local a = shakeAmplitude * decay
	-- Smooth noise instead of random jumps so the shake reads as a thump, not jitter.
	local f = 30
	return Vector3.new(
		math.noise(shakeSeed, t * f) * a * 2,
		math.noise(shakeSeed + 11.3, t * f) * a * 2,
		math.noise(shakeSeed + 23.7, t * f) * a * 2
	)
end

local function onRenderStep(dt: number)
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	if camera.FieldOfView ~= CameraConfig.FieldOfView then
		camera.FieldOfView = CameraConfig.FieldOfView
	end

	local now = os.clock()
	local ending = endingStartedAt > 0
	local target: Vector3? = focusOverride or (if ending then endingFocus else nil)
	if target == nil then
		local root = currentRoot()
		if root then
			local lead = Vector3.zero
			local humanoid = currentHumanoid()
			if humanoid and mode == "run" and not ending then
				local move = humanoid.MoveDirection
				if move.Magnitude > 0.05 then
					lead = Vector3.new(move.X, 0, move.Z) * CameraConfig.LeadStuds
				end
			end
			target = root.Position + Vector3.new(0, FOCUS_HEIGHT, 0) + lead
		end
	end
	if target == nil then
		return
	end

	-- Frame-rate independent exponential smoothing.
	local smoothing = if mode == "hub" then HUB_SMOOTHING else CameraConfig.FollowSmoothing
	local alpha = 1 - math.exp(-dt / math.max(smoothing, 1e-3))
	local focus = smoothedFocus
	if focus == nil or (focus - target).Magnitude > SNAP_DISTANCE then
		focus = target
	else
		focus = focus:Lerp(target, alpha)
	end
	smoothedFocus = focus
	assert(focus ~= nil, "unreachable")

	local wanted = distanceFor(zoomPreset)
	local zoomAlpha = 1 - math.exp(-dt / ZOOM_SMOOTHING)
	currentDistance += (wanted - currentDistance) * zoomAlpha

	-- [v3] Ending tilt: ease the look target up toward the sky, then back down after Done.
	local wantLift = 0
	if ending then
		if endingDoneAt == 0 and now - endingStartedAt > ENDING_SAFETY_SECONDS then
			endingDoneAt = now
		end
		if endingDoneAt == 0 then
			local k = math.clamp((now - endingStartedAt) / ENDING_TILT_SECONDS, 0, 1)
			wantLift = ENDING_LIFT * k * k * (3 - 2 * k) -- smoothstep: a slow start and a soft stop
		elseif now - endingDoneAt >= ENDING_RETURN_SECONDS then
			endingStartedAt, endingDoneAt, endingFocus = 0, 0, nil
			CameraController.setZoom("near")
		end
	end
	local liftAlpha = 1 - math.exp(-dt / (if wantLift > endingLift then 0.6 else ENDING_RETURN_SECONDS / 3))
	endingLift += (wantLift - endingLift) * liftAlpha
	if endingLift < 0.01 and wantLift == 0 then
		endingLift = 0
	end

	local cameraPos = focus + OFFSET_DIR * currentDistance
	local lookAt = focus + Vector3.new(0, endingLift, 0)
	local shake = shakeOffset(now)
	camera.CFrame = CFrame.lookAt(cameraPos + shake, lookAt + shake)
	camera.Focus = CFrame.new(focus)

	occlusionAccumulator += dt
	if occlusionAccumulator >= OCCLUSION_INTERVAL then
		occlusionAccumulator = 0
		updateOcclusion(cameraPos, focus)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function CameraController.setZoom(preset: string)
	if CameraConfig.Zoom[preset] == nil then
		return
	end
	zoomPreset = preset
end

function CameraController.getZoom(): string
	return zoomPreset
end

function CameraController.shake(kind: string)
	local base = (CameraConfig.Shake :: any)[kind]
	if type(base) ~= "number" then
		return
	end
	local setting = shakeSetting()
	if setting == "off" then
		return
	end
	local amp = base
	if setting == "low" then
		amp *= CameraConfig.Shake.low
	end
	amp = math.min(amp, CameraConfig.Shake.maxStuds)
	local now = os.clock()
	-- Keep a stronger shake that is still running instead of resetting it with a weaker one.
	local remaining = 0
	if shakeAmplitude > 0 then
		remaining = shakeAmplitude * math.max(0, 1 - (now - shakeStartedAt) / CameraConfig.Shake.duration)
	end
	if amp >= remaining then
		shakeAmplitude = amp
		shakeStartedAt = now
		shakeSeed = (shakeSeed + 7.31) % 1000
	end
end

function CameraController.setFocusOverride(position: Vector3?)
	focusOverride = position
end

-- Extension (contract gap): "hub" | "run", for controllers that frame things differently.
function CameraController.getMode(): string
	return mode
end

local function setMode(newMode: string)
	if newMode == mode then
		return
	end
	mode = newMode
	-- A new area always starts on the default preset; a boss fight sets Far again itself.
	zoomPreset = "near"
	smoothedFocus = nil
	currentDistance = distanceFor("near")
end

local function modeFromRoom(): string
	return if ClientState.inHub() then "hub" else "run"
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function CameraController.Init(reg: Types.Registry)
	registry = reg
end

function CameraController.Start()
	local _ = registry
	local camera = Workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfView = CameraConfig.FieldOfView
	end

	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Camera.Value + 1, onRenderStep)
	trove:Add(function()
		RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
	end)

	rebuildOccluderFilter()
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Occluder), rebuildOccluderFilter)
	trove:Connect(CollectionService:GetInstanceRemovedSignal(Protocol.Tag.Occluder), function(inst: Instance)
		for part in fadedParts do
			if part == inst or part:IsDescendantOf(inst) then
				fadedParts[part] = nil
				setFaded(part, false)
			end
		end
		rebuildOccluderFilter()
	end)
	trove:Add(function()
		for part in fadedParts do
			setFaded(part, false)
		end
		table.clear(fadedParts)
	end)

	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.BossStart, function()
		if mode == "run" then
			CameraController.setZoom("far")
		end
	end))
	trove:Add(StateEvents.on(E.BossEnd, function()
		if endingStartedAt == 0 then
			CameraController.setZoom("near")
		end
	end))
	-- [v3] The wordless ending: hold here, pull out, tilt up to the crack; Done gives control back.
	trove:Add(StateEvents.on(E.EndingScene, function(ev)
		local beat = tonumber(ev.beat)
		if beat == nil then
			return
		end
		if beat == Protocol.EndingBeat.Done then
			if endingStartedAt > 0 and endingDoneAt == 0 then
				endingDoneAt = os.clock()
			end
			return
		end
		if endingStartedAt == 0 then
			endingStartedAt = os.clock()
			endingDoneAt = 0
			local root = currentRoot()
			endingFocus = smoothedFocus or (if root then root.Position + Vector3.new(0, FOCUS_HEIGHT, 0) else nil)
			local preset = Coralcrest.Ending.cameraPreset
			CameraController.setZoom(if type(preset) == "string" then preset else "far")
		end
	end))
	trove:Add(StateEvents.on(E.BossPhase, function()
		CameraController.shake("medium")
	end))
	trove:Add(StateEvents.on(E.Dizzy, function()
		CameraController.shake("medium") -- the boss just crashed into a crystal rock
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		smoothedFocus = nil -- snap after an in-place teleport instead of gliding across the map
		endingStartedAt, endingDoneAt, endingFocus, endingLift = 0, 0, nil, 0
		CameraController.setZoom("near")
	end))
	trove:Add(StateEvents.on(E.ZoneStart, function()
		setMode("run")
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "room" then
			setMode(modeFromRoom())
		end
	end))
	if ClientState.room() ~= "" then
		setMode(modeFromRoom())
	elseif ClientState.placeKind() == "Hub" then
		setMode("hub")
	end

	-- PC: mouse wheel flips between the two presets (01 §10.2).
	trove:Connect(UserInputService.InputChanged, function(input: InputObject, processed: boolean)
		if processed or input.UserInputType ~= Enum.UserInputType.MouseWheel or endingStartedAt > 0 then
			return
		end
		if input.Position.Z > 0 then
			CameraController.setZoom("near")
		elseif input.Position.Z < 0 then
			CameraController.setZoom("far")
		end
	end)

	-- Touch: pinch flips between the two presets (01 §10.1).
	trove:Connect(
		UserInputService.TouchPinch,
		function(_positions: { any }, scale: number, _velocity: number, state: Enum.UserInputState, processed: boolean)
			if processed or state ~= Enum.UserInputState.End or endingStartedAt > 0 then
				return
			end
			if scale > 1 + PINCH_THRESHOLD then
				CameraController.setZoom("near")
			elseif scale < 1 - PINCH_THRESHOLD then
				CameraController.setZoom("far")
			end
		end
	)

	trove:Connect(localPlayer.CharacterAdded, function()
		smoothedFocus = nil
	end)
end

function CameraController.Destroy()
	trove:Clean()
end

return CameraController
