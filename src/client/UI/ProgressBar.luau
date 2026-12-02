--!strict
-- ProgressBar (UI_STYLE §4): a dark trough with a green striped glossy fill and a centered stroked
-- "1,768/2,500". The fill eases to its new width (instant with Reduced Motion).
--
--   local bar = ProgressBar.new(row, { name = "Progress", size = UDim2.new(1, 0, 0, 30) })
--   bar.set(1768, 2500)               -- text "1,768/2,500"
--   bar.setFraction(0.4, "40%")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.progress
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

function ProgressBar.new(parent: Instance?, opts: Options): ProgressBar
	local variant = opts.variant or "green"
	local root = Widgets.frame(
		parent,
		opts.name,
		opts.size or UDim2.new(1, 0, 0, CFG.height),
		opts.position,
		Theme.Arcade.Trough
	)
	Widgets.cornerPx(root, A.corner.chip)
	Widgets.outline(root, true)

	local fill = Widgets.frame(root, "Fill", UDim2.fromScale(0, 1), nil, Color3.new(1, 1, 1))
	Widgets.cornerPx(fill, A.corner.chip)
	local gradient = Widgets.fill(fill, Theme.variant(variant))
	Widgets.stripes(fill, A.stripeTransparencyBright)
	local shine = Widgets.frame(fill, "Shine", UDim2.new(1, -6, 0.35, 0), UDim2.fromOffset(3, 2), Color3.new(1, 1, 1))
	shine.BackgroundTransparency = 0.72
	Widgets.cornerPx(shine, 3)

	local text = Widgets.label(root, "Text", "", opts.textPx or CFG.textPx, UDim2.fromScale(1, 1), nil, true)
	text.ZIndex = 3
	text.TextWrapped = false
	Widgets.fit(text, text.TextSize)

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

	Widgets.onRepaint(root, function()
		gradient.Color = Theme.sequence(Theme.variant(variant))
	end)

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
			gradient.Color = Theme.sequence(Theme.variant(v))
		end,
	}
end

return ProgressBar
