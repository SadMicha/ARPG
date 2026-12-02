--!strict
-- CurrencyPill (UI_STYLE §4, §5): a dark pill with a big coin overlapping its left end and a gold
-- stroked short number ("1.2K"). Hub and runs show it bottom-left. countTo animates the number
-- (instant with Reduced Motion).
--
--   local gold = CurrencyPill.new(canvas, { name = "Gold", position = UDim2.new(0, 16, 1, -70) })
--   gold.set(profile.gold)
--   gold.countTo(profile.gold + 50)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.pill

local CurrencyPill = {}

export type Options = {
	name: string,
	position: UDim2?,
	anchor: Vector2?,
	icon: string?, -- Glyphs key or emoji for the coin (default "gold")
	value: number?,
	width: number?, -- default UI.Arcade.pill.minWidth (long numbers shrink to fit)
}

export type CurrencyPill = {
	root: Frame, -- includes the overhanging coin
	body: Frame,
	coin: Widgets.IconView,
	label: TextLabel,
	set: (value: number) -> (),
	countTo: (value: number) -> (),
	value: () -> number,
}

function CurrencyPill.new(parent: Instance?, opts: Options): CurrencyPill
	local width = opts.width or CFG.minWidth
	local overhang = math.floor(CFG.coinPx * 0.45)
	local root = Widgets.frame(parent, opts.name, UDim2.fromOffset(width + overhang, CFG.coinPx), opts.position)
	root.AnchorPoint = opts.anchor or Vector2.new(0, 0)

	local body = Widgets.frame(
		root,
		"Body",
		UDim2.new(1, -overhang, 0, CFG.height),
		UDim2.new(0, overhang, 0.5, -CFG.height / 2),
		Theme.Arcade.Trough
	)
	body.BackgroundTransparency = 0.1
	Widgets.corner(body, 0.5)
	Widgets.outline(body, true)

	local label = Widgets.label(
		body,
		"Amount",
		"",
		CFG.textPx,
		UDim2.new(1, -(CFG.coinPx - overhang) - 12, 1, 0),
		UDim2.fromOffset(CFG.coinPx - overhang + 6, 0),
		true
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = false
	label.TextColor3 = Theme.Arcade.GoldText
	label.ZIndex = 2
	Widgets.fit(label, label.TextSize)

	local coin = Widgets.icon(
		root,
		"Coin",
		opts.icon or "gold",
		math.floor(CFG.coinPx * 0.8),
		UDim2.fromOffset(CFG.coinPx, CFG.coinPx)
	)
	coin.root.ZIndex = 3
	coin.text.ZIndex = 3
	coin.image.ZIndex = 3

	local current = 0
	local cancel: (() -> ())? = nil
	local function show(n: number)
		label.Text = Widgets.formatShort(n)
	end
	local function set(value: number)
		if cancel then
			cancel()
			cancel = nil
		end
		current = value
		show(value)
	end
	set(opts.value or 0)

	return {
		root = root,
		body = body,
		coin = coin,
		label = label,
		set = set,
		countTo = function(value: number)
			if Widgets.isReducedMotion() or value == current then
				set(value)
				return
			end
			if cancel then
				cancel()
			end
			local from = current
			current = value
			cancel = Widgets.countUp(label, from, value, UI.CountUpSeconds, Widgets.formatShort)
			Widgets.pop(coin.root, 0.15)
		end,
		value = function(): number
			return current
		end,
	}
end

return CurrencyPill
