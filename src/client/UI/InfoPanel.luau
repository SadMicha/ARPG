--!strict
-- InfoPanel (UI_STYLE §1.13; prestige.png "+2 Trinkets", "Prestige resets ..."): an inner panel
-- inside a window: the Ink outline, a solid grey rim and a dark face that falls fast over its top
-- quarter. No stripes. The rim is 3 pt on a slim panel and 6 pt on a tall one (from
-- UI.Arcade.InfoPanel.tallFromPx), like the references. Content goes at ZIndex 3+.
--
--   local box = InfoPanel.new(card, "Detail", UDim2.new(1, -28, 0, 76), UDim2.fromOffset(14, 84))
--   label.TextColor3 = InfoPanel.TextGold

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Scale = require(script.Parent.Scale)

local CFG = UI.Arcade.InfoPanel
local COL = (Palette.Arcade :: any).InfoPanel

local InfoPanel = {}

-- Highlighted words inside panels ("Stage 250", "Uncommon"), and the face's bottom color (a speech
-- bubble's tail matches it).
InfoPanel.TextGold = Theme.hex(COL.TextGold)
InfoPanel.TextGreen = Theme.hex(COL.TextGreen)
InfoPanel.TextGreenHex = COL.TextGreen :: string -- for RichText <font color>
InfoPanel.Bottom = Theme.hex(COL.Stops[#COL.Stops])

-- The rim width a panel of this height (pt) gets.
function InfoPanel.rimFor(heightPx: number): number
	return if heightPx >= CFG.tallFromPx then CFG.tallRimPx else CFG.rimPx
end

-- Paints the panel look on an existing frame. `topPx` starts the rim lower (a bubble with a name
-- banner over its top).
function InfoPanel.apply(f: GuiObject, topPx: number?): GuiObject
	Widgets.fill(f, { top = Theme.Arcade.Inset, bottom = Theme.Arcade.Inset }).Color =
		Theme.stops(COL.Stops, CFG.stopAt)
	if f:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(f)
	end
	local top = topPx or 0
	local rimFrame, rim = Widgets.rim(f, CFG.rimPx, Theme.hex(COL.Rim), 0, top)
	rimFrame.ZIndex = 2
	local shown = CFG.rimPx
	local function fit()
		local h = f.AbsoluteSize.Y / math.max(Scale.get(), 0.01)
		if h <= 0 then
			return
		end
		local px = InfoPanel.rimFor(h)
		if px == shown then
			return
		end
		shown = px
		rim.Thickness = px
		rimFrame.Size = UDim2.new(1, -2 * px, 1, -2 * px - top)
		rimFrame.Position = UDim2.fromOffset(px, px + top)
	end
	f:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return f
end

function InfoPanel.new(parent: Instance?, name: string, size: UDim2, position: UDim2?, topPx: number?): Frame
	local f = Widgets.frame(parent, name, size, position, Color3.new(1, 1, 1))
	InfoPanel.apply(f, topPx)
	return f
end

return InfoPanel
