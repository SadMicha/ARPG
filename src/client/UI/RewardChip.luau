--!strict
-- RewardChip (UI_STYLE §4, §1.13; quests.png "183ac", "x10"): a small square showing one reward,
-- built like the reference: an Ink edge, a colored frame lit top to bottom (orange for Gold, purple
-- for items), a 1 pt Ink line, a flat dark face, and a soft glow of the frame color just outside;
-- the icon in the middle and "x5" (or "1.2K") in the bottom-right corner.
--
--   local chip = RewardChip.new(row, { name = "Gold", kind = "gold", icon = "gold", amount = "x50" })
--   chip.set("gift", "x1")
--   chip.setKind("item")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.chip
local CHIP = A.Chip
local COL = (Palette.Arcade :: any).Chip

local RewardChip = {}

export type Kind = "gold" | "item"

export type Options = {
	name: string,
	kind: Kind?, -- default "gold"
	icon: string, -- Glyphs key or emoji
	amount: string?, -- "x5"; nil hides it
	size: number?, -- square side (default UI.Arcade.chip.size)
	position: UDim2?,
	layoutOrder: number?,
}

export type RewardChip = {
	root: Frame,
	icon: Widgets.IconView,
	amount: TextLabel,
	set: (icon: string, amount: string?) -> (),
	setKind: (kind: Kind) -> (),
}

local function solid(parent: Instance, px: number, color: Color3, transparency: number?): UIStroke
	local s = Widgets.stroke(parent, px, color, transparency)
	s.LineJoinMode = Enum.LineJoinMode.Miter
	return s
end

function RewardChip.new(parent: Instance?, opts: Options): RewardChip
	local side = opts.size or CFG.size
	local root = Widgets.frame(parent, opts.name, UDim2.fromOffset(side, side), opts.position, Theme.Arcade.Ink)
	root.LayoutOrder = opts.layoutOrder or 0

	-- From the outside in: Ink (`ink`), the colored frame (`framePx`), a 1 pt Ink line, the face.
	local ink = math.max(2, math.floor(side * CHIP.inkRatio + 0.5))
	local framePx = math.max(2, math.floor(side * CHIP.frameRatio + 0.5))
	local o = ink + framePx + 1
	local frame = Widgets.frame(root, "Frame", UDim2.new(1, -2 * (ink + framePx), 1, -2 * (ink + framePx)))
	frame.Position = UDim2.fromOffset(ink + framePx, ink + framePx)
	frame.Active = false
	local frameStroke = solid(frame, framePx, Color3.new(1, 1, 1))
	local frameGradient = Instance.new("UIGradient")
	frameGradient.Rotation = 90
	frameGradient.Parent = frameStroke

	local inner = Widgets.frame(root, "Inner", UDim2.new(1, -2 * o, 1, -2 * o), UDim2.fromOffset(o, o), Color3.new())
	inner.BackgroundTransparency = 0

	-- The soft glow of the frame color just outside the chip.
	local glowNear = solid(root, CHIP.glowPx[1], Color3.new(), CHIP.glowTransparency[1])
	local outer = Widgets.frame(root, "Glow", UDim2.fromScale(1, 1))
	outer.Active = false
	local glowFar = solid(outer, CHIP.glowPx[2], Color3.new(), CHIP.glowTransparency[2])

	local icon = Widgets.icon(inner, "Icon", opts.icon, math.floor(side * 0.5), UDim2.fromScale(0.78, 0.78))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.45)

	local amount = Widgets.label(
		inner,
		"Amount",
		"",
		CFG.amountPx,
		UDim2.new(1, -4, 0, CFG.amountPx + 2),
		UDim2.new(0, 0, 1, -CFG.amountPx - 2),
		true
	)
	amount.TextXAlignment = Enum.TextXAlignment.Right
	amount.TextWrapped = false
	amount.ZIndex = 3
	Widgets.fit(amount, amount.TextSize)

	local function set(newIcon: string, value: string?)
		icon.set(newIcon)
		amount.Text = value or ""
		amount.Visible = value ~= nil and value ~= ""
	end
	local function setKind(kind: Kind)
		local stops: { string } = if kind == "item" then COL.ItemFrame else COL.GoldFrame
		local at = table.create(#stops)
		for i in stops do
			at[i] = (i - 1) / math.max(1, #stops - 1)
		end
		frameGradient.Color = Theme.stops(stops, at)
		inner.BackgroundColor3 = Theme.hex(if kind == "item" then COL.ItemFace else COL.GoldFace)
		local glow = Theme.hex(stops[1])
		glowNear.Color = glow
		glowFar.Color = glow
	end
	set(opts.icon, opts.amount)
	setKind(opts.kind or "gold")

	return { root = root, icon = icon, amount = amount, set = set, setKind = setKind }
end

return RewardChip
