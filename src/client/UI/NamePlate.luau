--!strict
-- NamePlate (UI_STYLE §1.13; backpack.png "LEADER / Necromancer"): a dark plate for a name under a
-- hero: the small Ink outline, a 4 pt light rim on its top edge only and a dark vertical gradient,
-- with an optional small grey caption (no stroke) over a big stroked name. Content goes at
-- ZIndex 3+.
--
--   local plate = NamePlate.new(stage, { name = "Plate", size = UDim2.new(1, -20, 0, 64),
--       position = UDim2.new(0, 10, 1, -74), caption = true })
--   plate.setText("LEADER", "Brann")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local CFG = UI.Arcade.Plate
local COL = (Palette.Arcade :: any).Plate

local NamePlate = {}

NamePlate.Caption = Theme.hex(COL.Caption) -- the caption's grey
NamePlate.nameRatio = CFG.nameRatio
NamePlate.captionRatio = CFG.captionRatio

export type Options = {
	name: string,
	size: UDim2,
	position: UDim2?,
	heightPx: number?, -- the plate's height in pt (text sizes follow it); default from `size`
	caption: boolean?, -- show the small caption line over the name
}

export type NamePlate = {
	root: Frame,
	caption: TextLabel,
	name: TextLabel,
	setText: (caption: string?, name: string) -> (),
}

-- Paints the plate look on an existing frame (no labels).
function NamePlate.apply(f: GuiObject): GuiObject
	Widgets.fill(f, { top = Theme.hex(COL.Top), bottom = Theme.hex(COL.Bottom) }).Color =
		ColorSequence.new(Theme.hex(COL.Top), Theme.hex(COL.Bottom))
	if f:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(f, true)
	end
	local rim = Widgets.frame(f, "RimTop", UDim2.new(1, 0, 0, CFG.rimPx), nil, Theme.hex(COL.Rim))
	rim.ZIndex = 2
	rim.Active = false
	return f
end

function NamePlate.new(parent: Instance?, opts: Options): NamePlate
	local root = Widgets.frame(parent, opts.name, opts.size, opts.position, Color3.new(1, 1, 1))
	NamePlate.apply(root)
	local h = opts.heightPx or opts.size.Y.Offset
	local withCaption = opts.caption == true
	local caption = Widgets.label(
		root,
		"Caption",
		"",
		math.floor(h * CFG.captionRatio + 0.5),
		UDim2.new(1, -12, 0.36, 0),
		UDim2.new(0, 6, 0.1, 0),
		false
	)
	caption.TextColor3 = NamePlate.Caption
	Widgets.noStroke(caption)
	caption.Visible = withCaption
	local name = Widgets.label(
		root,
		"Name",
		"",
		math.floor(h * CFG.nameRatio + 0.5),
		if withCaption then UDim2.new(1, -12, 0.5, 0) else UDim2.new(1, -12, 1, -CFG.rimPx),
		if withCaption then UDim2.new(0, 6, 0.42, 0) else UDim2.fromOffset(6, CFG.rimPx),
		true
	)
	for _, l in { caption, name } do
		l.ZIndex = 3
		l.TextWrapped = false
		Widgets.fit(l, l.TextSize)
	end
	return {
		root = root,
		caption = caption,
		name = name,
		setText = function(captionText: string?, nameText: string)
			caption.Text = captionText or ""
			name.Text = nameText
		end,
	}
end

return NamePlate
