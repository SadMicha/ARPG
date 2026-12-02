--!strict
-- CurrencyBar (UI_STYLE §4 v2, was CurrencyPill): a big coin (about 1.3x the bar height) over the
-- left end of a dark bar with no outline that fades from ~35% transparent at the coin to fully
-- transparent at its right end. The number is large Montserrat ExtraBold in pale gold with a thick
-- Ink stroke, in the short format ("40.7K"). No rounded ends, no border. countTo animates the
-- number (instant with Reduced Motion).
--
--   local gold = CurrencyBar.new(canvas, { name = "Gold", position = UDim2.new(0, 16, 1, -16),
--       anchor = Vector2.new(0, 1) })
--   gold.countTo(profile.gold)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.pill

local CurrencyBar = {}

export type Options = {
	name: string,
	position: UDim2?,
	anchor: Vector2?,
	icon: string?, -- Glyphs key or emoji for the coin (default "gold": the code-drawn coin)
	value: number?,
	width: number?, -- the bar's width without the coin (default UI.Arcade.pill.minWidth)
}

export type CurrencyBar = {
	root: Frame, -- includes the overhanging coin
	body: Frame, -- the fading bar
	coin: Widgets.IconView,
	label: TextLabel,
	set: (value: number) -> (),
	countTo: (value: number) -> (),
	value: () -> number,
}

function CurrencyBar.new(parent: Instance?, opts: Options): CurrencyBar
	local width = opts.width or CFG.minWidth
	local coinPx = CFG.coinPx
	local overhang = math.floor(coinPx * 0.5)
	local root = Widgets.frame(parent, opts.name, UDim2.fromOffset(width + overhang, coinPx), opts.position)
	root.AnchorPoint = opts.anchor or Vector2.new(0, 0)

	local body = Widgets.frame(
		root,
		"Body",
		UDim2.new(1, -overhang, 0, CFG.height),
		UDim2.new(0, overhang, 0.5, -CFG.height / 2),
		Theme.Arcade.CurrencyBar
	)
	body.BackgroundTransparency = 0
	local fade = Instance.new("UIGradient")
	fade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, CFG.fadeFrom),
		NumberSequenceKeypoint.new(0.55, math.min(1, CFG.fadeFrom + 0.25)),
		NumberSequenceKeypoint.new(1, 1),
	})
	fade.Parent = body

	local textLeft = coinPx - overhang + 8
	local label = Widgets.label(
		root,
		"Amount",
		"",
		CFG.textPx,
		UDim2.new(1, -overhang - textLeft - 4, 0, coinPx),
		UDim2.fromOffset(overhang + textLeft, 0),
		true
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = false
	label.TextColor3 = Theme.Arcade.CurrencyText
	label.ZIndex = 2
	local stroke = label:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Thickness = math.max(3, Theme.strokeFor(CFG.textPx, true))
	end
	Widgets.fit(label, label.TextSize)

	local coin =
		Widgets.icon(root, "Coin", opts.icon or "gold", math.floor(coinPx * 0.8), UDim2.fromOffset(coinPx, coinPx))
	coin.root.ZIndex = 3
	coin.text.ZIndex = 3
	coin.image.ZIndex = 3
	coin.set(opts.icon or "gold") -- re-run so the drawn coin picks up ZIndex 3

	local current = 0
	local cancel: (() -> ())? = nil
	local function set(value: number)
		if cancel then
			cancel()
			cancel = nil
		end
		current = value
		label.Text = Widgets.formatShort(value)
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

return CurrencyBar
