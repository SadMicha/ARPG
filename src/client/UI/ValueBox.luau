--!strict
-- ValueBox (UI_STYLE §1.13; prestige.png "146 Souls"): a small box for one value (a balance, a
-- Power, a rank): the Ink outline, a flat dark face, and a 3 pt rim lit from the top (light top
-- edge after a 1 pt gap of face, darker sides, a medium bottom edge). Content goes at ZIndex 3+.
--
--   local box = ValueBox.new(card, "PowerBox", UDim2.new(1, 0, 0, 54))
--   label.TextSize = math.floor(54 * ValueBox.textRatio)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local CFG = UI.Arcade.ValueBox
local COL = (Palette.Arcade :: any).ValueBox

local ValueBox = {}

ValueBox.textRatio = CFG.textRatio -- text size / box height

-- Paints the value-box look on an existing frame. `small` picks the small Ink outline.
function ValueBox.apply(f: GuiObject, small: boolean?): GuiObject
	f.BackgroundColor3 = Theme.hex(COL.Face)
	f.BackgroundTransparency = 0
	local stroke = f:FindFirstChildOfClass("UIStroke")
	if stroke == nil then
		Widgets.outline(f, small)
	end
	local g, r = CFG.gapPx, CFG.rimPx
	local function bar(name: string, size: UDim2, position: UDim2, hex: string)
		local b = Widgets.frame(f, name, size, position, Theme.hex(hex))
		b.ZIndex = 2
		b.Active = false
	end
	bar("RimTop", UDim2.new(1, 0, 0, r), UDim2.fromOffset(0, g), COL.RimTop)
	bar("RimBottom", UDim2.new(1, 0, 0, r), UDim2.new(0, 0, 1, -r), COL.RimBottom)
	bar("RimLeft", UDim2.new(0, r, 1, -(g + 2 * r)), UDim2.fromOffset(0, g + r), COL.RimSide)
	bar("RimRight", UDim2.new(0, r, 1, -(g + 2 * r)), UDim2.new(1, -r, 0, g + r), COL.RimSide)
	return f
end

function ValueBox.new(parent: Instance?, name: string, size: UDim2, position: UDim2?, small: boolean?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Arcade.Trough)
	ValueBox.apply(f, small)
	return f
end

return ValueBox
