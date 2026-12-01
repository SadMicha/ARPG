--!strict
-- One UIScale value for every client-ui ScreenGui (05 §4.1, §7). Sizes in our code are
-- "phone points" (Config/UI: Attack 90, skills 64, ...); bigger screens scale them up, phones keep
-- them as designed so touch targets never shrink below the 48 px minimum.
--
-- Each ScreenGui gets a full-screen "Canvas" Frame holding the UIScale. The canvas is sized
-- 1/scale so that corner anchors still land on the real screen corners after scaling.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

-- Local tuning (not in Config/UI yet; reported as a contract gap).
local REFERENCE_HEIGHT = 720 -- viewport height (px) where scale = 1 on PC/console
local TEN_FOOT_BOOST = 1.15 -- TVs are read from the couch

local Scale = {}

local current = 1
local userScale = 1 -- Settings uiScale (05 §7), a multiplier on the automatic value
local listeners: { (number) -> () } = {}
local cameraConn: RBXScriptConnection? = nil
local viewportConn: RBXScriptConnection? = nil

local function compute(): number
	local camera = Workspace.CurrentCamera
	local height = if camera then camera.ViewportSize.Y else REFERENCE_HEIGHT
	local s = height / REFERENCE_HEIGHT
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		-- Phones: Roblox GUI pixels are already device points, keep the designed sizes.
		s = math.max(1, s)
	end
	if GuiService:IsTenFootInterface() then
		s *= TEN_FOOT_BOOST
	end
	local lo, hi = UI.ScaleRange[1], UI.ScaleRange[2]
	s *= userScale
	-- Large monitors may go above the user range; never below the readable minimum.
	return math.clamp(s, lo, hi * 1.25)
end

local function refresh()
	local s = compute()
	if math.abs(s - current) < 0.001 then
		return
	end
	current = s
	for _, fn in table.clone(listeners) do
		task.spawn(fn, s)
	end
end

local function watchCamera()
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	local camera = Workspace.CurrentCamera
	if camera then
		viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(refresh)
	end
	refresh()
end

local function ensureWatching()
	if cameraConn then
		return
	end
	current = compute()
	cameraConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()
end

function Scale.get(): number
	ensureWatching()
	return current
end

-- The player's UI size choice (Settings). Re-scales every attached canvas.
function Scale.setUserScale(mult: number)
	if type(mult) ~= "number" or mult ~= mult then
		return
	end
	local range = UI.Settings.uiScaleRange
	userScale = math.clamp(mult, range[1], range[2])
	ensureWatching()
	refresh()
end

function Scale.onChanged(fn: (number) -> ()): () -> ()
	ensureWatching()
	table.insert(listeners, fn)
	return function()
		local i = table.find(listeners, fn)
		if i then
			table.remove(listeners, i)
		end
	end
end

-- Puts a UIScale on `canvas` and keeps it (and the canvas size) in sync. Returns a cleanup fn.
function Scale.attach(canvas: Frame): () -> ()
	local uiScale = Instance.new("UIScale")
	uiScale.Parent = canvas
	local function apply(s: number)
		uiScale.Scale = s
		canvas.Size = UDim2.fromScale(1 / s, 1 / s)
	end
	apply(Scale.get())
	return Scale.onChanged(apply)
end

-- The total UIScale applied to `obj` (its own UIScales and every ancestor's, the canvas included).
-- Divide AbsoluteSize / TextBounds by this to get the object's own offset units, also inside a
-- panel that is scaled down to fit a small phone (Bag) or popping in (Widgets.pop).
function Scale.of(obj: Instance): number
	local s = 1
	local node: Instance? = obj
	while node and not node:IsA("LayerCollector") do
		for _, child in node:GetChildren() do
			if child:IsA("UIScale") then
				s *= child.Scale
			end
		end
		node = node.Parent
	end
	return if s > 0 then s else 1
end

-- Converts a point in screen (AbsolutePosition) space to canvas offset space.
function Scale.toCanvas(canvas: GuiObject, screen: Vector2): Vector2
	return (screen - canvas.AbsolutePosition) / current
end

return Scale
