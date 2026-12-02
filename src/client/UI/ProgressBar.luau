--!strict
-- ProgressBar (UI_STYLE §4, §1.13; quests.png): a 4 pt Ink outline round a trough that lightens
-- downward, and a fill with no stripes: a light line along its top, an even gradient, a darker band
-- along its bottom; a centered stroked "1,768/2,500". The fill eases to its new width (instant with
-- Reduced Motion). "green" is the measured fill (teal under the red-green color-blind presets);
-- other variants build the same anatomy from their button colors.
--
--   local bar = ProgressBar.new(row, { name = "Progress", size = UDim2.new(1, 0, 0, 30) })
--   bar.set(1768, 2500)               -- text "1,768/2,500"
--   bar.setFraction(0.4, "40%")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.progress
local BAR = A.Bar
local COL = (Palette.Arcade :: any).Bar
local EASE_SECONDS = 0.25

local ProgressBar = {}

export type Options = {
	name: string,
	size: UDim2?, -- default full width, UI.Arcade.progress.height tall
	position: UDim2?,
	variant: string?, -- fill variant (default "green")
	textPx: number?,
}

export type ProgressBar = {
	root: Frame,
	fill: Frame,
	text: TextLabel,
	set: (current: number, max: number, text: string?) -> (), -- text default "1,768/2,500"
	setFraction: (fraction: number, text: string?) -> (),
	setVariant: (variant: string) -> (),
}

-- Evenly spaced stops between `from` and `to` (fractions of the fill's height).
local function spread(hexes: { string }, from: number, to: number): { ColorSequenceKeypoint }
	local points = table.create(#hexes)
	for i, h in hexes do
		points[i] = ColorSequenceKeypoint.new(from + (to - from) * (i - 1) / math.max(1, #hexes - 1), Theme.hex(h))
	end
	return points
end

function ProgressBar.new(parent: Instance?, opts: Options): ProgressBar
	local variant = opts.variant or "green"
	local root = Widgets.frame(
		parent,
		opts.name,
		opts.size or UDim2.new(1, 0, 0, CFG.height),
		opts.position,
		Color3.new(1, 1, 1)
	)
	Widgets.stroke(root, BAR.outlinePx, Theme.Arcade.Ink)
	local trough = Instance.new("UIGradient")
	trough.Rotation = 90
	trough.Color = ColorSequence.new(Theme.hex(COL.TroughTop), Theme.hex(COL.TroughBottom))
	trough.Parent = root

	local fill = Widgets.frame(root, "Fill", UDim2.fromScale(0, 1), nil, Color3.new(1, 1, 1))
	local face = Widgets.fill(fill, Theme.variant(variant))
	local line = Widgets.frame(fill, "Line", UDim2.new(1, 0, 0, BAR.linePx), nil, Color3.new(1, 1, 1))
	line.Active = false
	local band = Widgets.frame(fill, "Band", UDim2.fromScale(1, BAR.bandRatio), nil, Color3.new(1, 1, 1))
	band.AnchorPoint = Vector2.new(0, 1)
	band.Position = UDim2.fromScale(0, 1)
	band.Active = false
	local bandGradient = Instance.new("UIGradient")
	bandGradient.Rotation = 90
	bandGradient.Parent = band

	local text = Widgets.label(root, "Text", "", opts.textPx or CFG.textPx, UDim2.fromScale(1, 1), nil, true)
	text.ZIndex = 3
	text.TextWrapped = false
	Widgets.fit(text, text.TextSize)

	local function paint()
		-- The line sits over the face's top; the face's stops run between it and the band.
		local h = math.max(1, root.AbsoluteSize.Y)
		local inside = math.clamp(BAR.linePx / h, 0, 0.3)
		local stops: { string }, lineHex: string, bandHexes: { string }
		if variant == "green" then
			local cb = Theme.greenSwapped()
			stops = if cb then COL.StopsCB else COL.Stops
			lineHex = if cb then COL.LineCB else COL.Line
			bandHexes = if cb then COL.BandCB else COL.Band
		else
			local pair, b = Theme.variant(variant), Theme.band(variant)
			stops = { pair.top:ToHex(), pair.bottom:ToHex() }
			lineHex = Theme.bevel(variant).top:ToHex()
			bandHexes = { b.band:ToHex(), b.band:ToHex() }
		end
		local points = spread(stops, inside, 1 - BAR.bandRatio)
		table.insert(points, 1, ColorSequenceKeypoint.new(0, Theme.hex(stops[1])))
		table.insert(points, ColorSequenceKeypoint.new(1, Theme.hex(stops[#stops])))
		face.Color = ColorSequence.new(points)
		line.BackgroundColor3 = Theme.hex(lineHex)
		bandGradient.Color = ColorSequence.new(spread(bandHexes, 0, 1))
	end
	paint()
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(paint)
	Widgets.onRepaint(root, paint)

	local shown = -1
	local function setFraction(fraction: number, t: string?)
		local f = math.clamp(if fraction == fraction then fraction else 0, 0, 1)
		if f ~= shown then
			local size = UDim2.fromScale(f, 1)
			if shown < 0 or Widgets.isReducedMotion() then
				fill.Size = size
			else
				Widgets.tween(fill, EASE_SECONDS, { Size = size })
			end
			shown = f
		end
		fill.Visible = f > 0.001
		if t then
			text.Text = t
		end
	end

	return {
		root = root,
		fill = fill,
		text = text,
		set = function(current: number, max: number, t: string?)
			local fraction = if max > 0 then current / max else 1
			setFraction(fraction, t or (Widgets.formatGrouped(current) .. "/" .. Widgets.formatGrouped(max)))
		end,
		setFraction = setFraction,
		setVariant = function(v: string)
			variant = v
			paint()
		end,
	}
end

return ProgressBar
