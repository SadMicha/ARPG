--!strict
-- RewardChip (UI_STYLE §4): a small square showing one reward: a Gold icon in an orange frame or
-- an item icon in a purple frame, with "x5" (or "1.2K") in the bottom-right corner.
--
--   local chip = RewardChip.new(row, { name = "Gold", kind = "gold", icon = "gold", amount = "x50" })
--   chip.set("gift", "x1")
--   chip.setKind("item")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.chip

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

function RewardChip.new(parent: Instance?, opts: Options): RewardChip
	local side = opts.size or CFG.size
	local root = Widgets.frame(parent, opts.name, UDim2.fromOffset(side, side), opts.position, Theme.Arcade.Ink)
	root.LayoutOrder = opts.layoutOrder or 0
	Widgets.cornerPx(root, A.corner.chip)

	local inner = Widgets.frame(root, "Inner", UDim2.new(1, -6, 1, -6), UDim2.fromOffset(3, 3), Color3.new(1, 1, 1))
	Widgets.cornerPx(inner, A.corner.chip - 2)
	Widgets.fill(inner, { top = Theme.Arcade.SlateTop, bottom = Theme.Arcade.SlateBottom })
	local frameStroke = Widgets.stroke(inner, A.outlineSmallPx, Theme.Arcade.ChipGold)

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
		frameStroke.Color = if kind == "item" then Theme.Arcade.ChipItem else Theme.Arcade.ChipGold
	end
	set(opts.icon, opts.amount)
	setKind(opts.kind or "gold")

	return { root = root, icon = icon, amount = amount, set = set, setKind = setKind }
end

return RewardChip
