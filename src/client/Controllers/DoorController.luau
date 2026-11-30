--!strict
-- Smooth door slides and end-portal glow on the client (ARCHITECTURE §6.7).
--
-- Doors: WorldBuilder / GlimmerwoodBuilder snap a door slab to its end state on the server (one
-- replicated change instead of a CFrame update per frame); here each client replays the slide
-- locally from the other end. The slab is anchored, so the local CFrame sticks until the server
-- changes it again. Collision already flipped on the server at the start. Prologue doors and
-- [v2] run doors use the same slab attributes (ClosedCFrame / OpenCFrame / Open).
--
-- [v2] Portals: the server shows the two end portals of a run by making their parts visible and
-- setting the model's "Open" attribute. The client adds the life: the gate grows open from a thin
-- line, then breathes softly (LocalTransparencyModifier, local only) while it stays open.
--
-- [v3] Coralcrest runs and Prism Climb floors reuse the same door slabs and end portals ("Next
-- Floor" is the "next" portal). Runs rebuild their rooms often (every zone, every floor), so each
-- door's connection now lives with the door and is dropped when it streams out or is destroyed,
-- instead of piling up for the whole session.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local VFX = require(Shared.Config.VFX)
local Trove = require(Shared.Util.Trove)

-- Local constants (visual tuning, not design numbers).
local PORTAL_OPEN_SECONDS = 0.5 -- the gate grows from a sliver to full height
local PORTAL_PULSE_HZ = 0.8
local PORTAL_PULSE_DEPTH = 0.35 -- LocalTransparencyModifier swing while open
local PORTAL_OPEN_ATTRIBUTE = "Open"

local DoorController = {}

local registry: Types.Registry
local trove = Trove.new()
local tweens: { [BasePart]: Tween } = {}
local doorConns: { [BasePart]: RBXScriptConnection } = {}
local slideInfo = TweenInfo.new(VFX.DoorSlideSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local growInfo = TweenInfo.new(PORTAL_OPEN_SECONDS, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type PortalView = {
	gate: BasePart,
	model: Instance,
	glow: { BasePart }, -- gate + core: the parts that breathe
	fullSize: Vector3,
	open: boolean,
	phase: number,
	conns: { RBXScriptConnection },
}
local portals: { [BasePart]: PortalView } = {}
local openCount = 0

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

---------------------------------------------------------------------------------------------
-- Doors

local function slide(slab: BasePart)
	local closedCF = slab:GetAttribute("ClosedCFrame")
	local openCF = slab:GetAttribute("OpenCFrame")
	if typeof(closedCF) ~= "CFrame" or typeof(openCF) ~= "CFrame" then
		return
	end
	local open = slab:GetAttribute("Open") == true
	local old = tweens[slab]
	if old then
		old:Cancel()
	end
	slab.CFrame = if open then closedCF else openCF
	local tween = TweenService:Create(slab, slideInfo, { CFrame = if open then openCF else closedCF })
	tweens[slab] = tween
	tween.Completed:Connect(function()
		if tweens[slab] == tween then
			tweens[slab] = nil
		end
	end)
	tween:Play()
end

local function watchDoor(instance: Instance)
	if not instance:IsA("BasePart") or doorConns[instance] then
		return
	end
	local slab = instance
	doorConns[slab] = slab:GetAttributeChangedSignal("Open"):Connect(function()
		slide(slab)
	end)
end

local function unwatchDoor(instance: Instance)
	local slab = instance :: BasePart
	local conn = doorConns[slab]
	if conn then
		conn:Disconnect()
		doorConns[slab] = nil
	end
	local tween = tweens[slab]
	if tween then
		tween:Cancel()
		tweens[slab] = nil
	end
end

---------------------------------------------------------------------------------------------
-- Portals

local function setGlow(view: PortalView, modifier: number)
	for _, part in view.glow do
		part.LocalTransparencyModifier = modifier
	end
end

local function applyPortal(view: PortalView, animate: boolean)
	local open = view.model:GetAttribute(PORTAL_OPEN_ATTRIBUTE) == true
	if open == view.open then
		return
	end
	view.open = open
	openCount += if open then 1 else -1
	if not open then
		setGlow(view, 0)
		view.gate.Size = view.fullSize
		return
	end
	view.phase = 0
	if animate then
		-- Grows from a thin vertical line: "something just opened here".
		local gate = view.gate
		gate.Size = Vector3.new(0.05, view.fullSize.Y, view.fullSize.Z)
		TweenService:Create(gate, growInfo, { Size = view.fullSize }):Play()
		local Audio = controller("AudioController")
		if Audio and Audio.play then
			Audio.play("Portal", gate.Position)
		end
	end
end

local function watchPortal(instance: Instance)
	if not instance:IsA("BasePart") or portals[instance] then
		return
	end
	local gate = instance
	local model = gate.Parent
	if model == nil then
		return
	end
	local glow: { BasePart } = { gate }
	local core = model:FindFirstChild("GateCore")
	if core and core:IsA("BasePart") then
		table.insert(glow, core)
	end
	local view: PortalView = {
		gate = gate,
		model = model,
		glow = glow,
		fullSize = gate.Size,
		open = false,
		phase = 0,
		conns = {},
	}
	portals[gate] = view
	table.insert(
		view.conns,
		model:GetAttributeChangedSignal(PORTAL_OPEN_ATTRIBUTE):Connect(function()
			applyPortal(view, true)
		end)
	)
	-- A portal that streams in already open needs no "just opened" pop.
	applyPortal(view, false)
end

local function unwatchPortal(instance: Instance)
	local view = portals[instance :: BasePart]
	if view == nil then
		return
	end
	portals[instance :: BasePart] = nil
	if view.open then
		openCount -= 1
	end
	for _, conn in view.conns do
		conn:Disconnect()
	end
end

local function onHeartbeat(dt: number)
	if openCount <= 0 then
		return
	end
	for _, view in portals do
		if view.open then
			view.phase = (view.phase + dt * PORTAL_PULSE_HZ * 2 * math.pi) % (2 * math.pi)
			setGlow(view, (0.5 + 0.5 * math.sin(view.phase)) * PORTAL_PULSE_DEPTH)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function DoorController.Init(reg: Types.Registry)
	registry = reg
end

function DoorController.Start()
	for _, slab in CollectionService:GetTagged(Protocol.Tag.Door) do
		watchDoor(slab)
	end
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Door), watchDoor)
	trove:Connect(CollectionService:GetInstanceRemovedSignal(Protocol.Tag.Door), unwatchDoor)

	for _, gate in CollectionService:GetTagged(Protocol.Tag.Portal) do
		watchPortal(gate)
	end
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Portal), watchPortal)
	trove:Connect(CollectionService:GetInstanceRemovedSignal(Protocol.Tag.Portal), unwatchPortal)
	trove:Connect(RunService.Heartbeat, onHeartbeat)
end

function DoorController.Destroy()
	for _, tween in tweens do
		tween:Cancel()
	end
	table.clear(tweens)
	for _, conn in doorConns do
		conn:Disconnect()
	end
	table.clear(doorConns)
	for gate in portals do
		unwatchPortal(gate)
	end
	trove:Clean()
end

return DoorController
