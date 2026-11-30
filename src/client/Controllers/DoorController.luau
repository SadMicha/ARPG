--!strict
-- Smooth door slides on the client. WorldBuilder snaps a door slab to its end state on the
-- server (one replicated change instead of a CFrame update per frame); here each client replays
-- the slide locally from the other end. The slab is anchored, so the local CFrame sticks until
-- the server changes it again. Collision already flipped on the server at the start.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local VFX = require(Shared.Config.VFX)
local Trove = require(Shared.Util.Trove)

local DoorController = {}

local trove = Trove.new()
local tweens: { [BasePart]: Tween } = {}
local slideInfo = TweenInfo.new(VFX.DoorSlideSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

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

local function watch(instance: Instance)
	if not instance:IsA("BasePart") then
		return
	end
	local slab = instance
	trove:Connect(slab:GetAttributeChangedSignal("Open"), function()
		slide(slab)
	end)
end

function DoorController.Init(_reg: Types.Registry) end

function DoorController.Start()
	for _, slab in CollectionService:GetTagged(Protocol.Tag.Door) do
		watch(slab)
	end
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Door), watch)
end

function DoorController.Destroy()
	for _, tween in tweens do
		tween:Cancel()
	end
	table.clear(tweens)
	trove:Clean()
end

return DoorController
