--!strict
-- WindowBody (UI_STYLE §1.13; prestige.png): the one window body behind every Menu window, the
-- ConfirmDialog and the hub's world cards: the Ink outline, a 4 pt solid grey rim (starting under
-- the banner), a near-flat dark face and the kit's faint window stripes. Content goes at ZIndex 2+.
--
--   local body = WindowBody.apply(panel, bannerPx)
--   body.setTop(compactBannerPx) -- the banner got lower (phones)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.WindowBody
local COL = (Palette.Arcade :: any).WindowBody

local WindowBody = {}

-- Spacing of a window's content, measured on prestige.png (reference px / 2).
WindowBody.pad = CFG.pad
WindowBody.gap = CFG.gap
WindowBody.bottomPad = CFG.bottomPad
WindowBody.buttonH = CFG.buttonH

export type WindowBody = {
	rim: Frame,
	setTop: (topPx: number) -> (), -- the rim starts this far down (under the banner)
}

function WindowBody.apply(panel: GuiObject, topPx: number?): WindowBody
	Widgets.fill(panel, { top = Theme.hex(COL.Top), bottom = Theme.hex(COL.Bottom) }).Color =
		ColorSequence.new(Theme.hex(COL.Top), Theme.hex(COL.Bottom))
	if panel:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(panel)
	end
	if panel:FindFirstChild("Stripes") == nil then
		Widgets.stripes(panel, A.stripeTransparency).ZIndex = 0
	end
	local px = CFG.rimPx
	local rim = Widgets.rim(panel, px, Theme.hex(COL.Rim), 0, topPx)
	local function setTop(top: number)
		rim.Size = UDim2.new(1, -2 * px, 1, -2 * px - top)
		rim.Position = UDim2.fromOffset(px, px + top)
	end
	return { rim = rim, setTop = setTop }
end

return WindowBody
