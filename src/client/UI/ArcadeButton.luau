--!strict
-- ArcadeButton (UI_STYLE §1.3, §4): the fat button in four meanings. green = claim / active,
-- yellow = the one big main action, grey = locked or disabled, red = close or danger (blue for a
-- neutral secondary). Built on Widgets.toyButton (one gradient face in one Ink outline, square,
-- with the painted bottom band and no outer shadow; press darkens and scales to 96%, hover
-- brightens), plus an optional price row (coin + number) under the label, an optional icon left
-- of the label and an optional "!" badge.
--
--   local claim = ArcadeButton.new(row, { name = "Claim", size = UDim2.fromOffset(200, 64),
--       variant = "green", text = Text.get("claim") })
--   trove:Connect(claim.button.Activated, onClaim)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Badge = require(script.Parent.Badge)

local CFG = UI.Arcade.button

local ArcadeButton = {}

export type Options = {
	name: string,
	size: UDim2,
	position: UDim2?,
	variant: string?, -- "green" | "yellow" | "grey" | "red" | "blue" (default "green")
	text: string,
	textPx: number?, -- default UI.Arcade.button.textPx
	icon: string?, -- Glyphs key or emoji drawn left of the label
	price: string?, -- shown under the label with a coin ("179"); nil = no price row
	priceIcon: string?, -- Glyphs key for the price row (default "gold"; "" = no coin, e.g. "R$ 99")
	round: boolean?, -- legacy flag, ignored: every button is square (use ActionButton for the HUD's tiles)
	badge: boolean?, -- start with the "!" badge visible
}

export type ArcadeButton = {
	toy: Widgets.ToyButton, -- the underlying toy button (face, base, stroke, setPressed...)
	button: TextButton, -- connect Activated here
	label: TextLabel,
	badge: Badge.Badge,
	setVariant: (variant: string) -> (),
	setText: (text: string) -> (),
	setPrice: (price: string?) -> (), -- nil hides the price row
	setEnabled: (enabled: boolean) -> (), -- grey + inactive while disabled; restores the variant
	isEnabled: () -> boolean,
	setIcon: (icon: string?) -> (),
}

function ArcadeButton.new(parent: Instance?, opts: Options): ArcadeButton
	local textPx = opts.textPx or CFG.textPx
	local variant = opts.variant or "green"
	local toy = Widgets.toyButton(
		parent,
		opts.name,
		opts.size,
		opts.position,
		Theme.variant(variant).top,
		opts.text,
		textPx,
		opts.round
	)
	toy.setVariant(variant)
	local face = toy.face
	local label = toy.label

	-- Optional icon left of the label.
	-- The icon box covers the face above the bottom band, so icon and label centre together
	-- (reference tabs: Daily / Weekly).
	local icon =
		Widgets.icon(face, "Icon", opts.icon or "", textPx + 6, UDim2.new(0, textPx + 10, 1 - UI.Arcade.bandRatio, -8))
	icon.root.Position = UDim2.fromOffset(8, 4)
	icon.root.ZIndex = 3
	icon.text.ZIndex = 3
	icon.image.ZIndex = 3

	-- Price row: coin + number under the label (the label moves up to the top 58%).
	local priceRow =
		Widgets.frame(face, "Price", UDim2.new(1, -12, 0, CFG.priceRowPx), UDim2.new(0, 6, 1, -CFG.priceRowPx - 4))
	priceRow.ZIndex = 3
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 4)
	list.Parent = priceRow
	local coin = Widgets.icon(
		priceRow,
		"Coin",
		opts.priceIcon or "gold",
		CFG.pricePx,
		UDim2.fromOffset(CFG.priceRowPx, CFG.priceRowPx)
	)
	coin.text.ZIndex = 3
	coin.image.ZIndex = 3
	coin.root.LayoutOrder = 1
	coin.root.Visible = opts.priceIcon ~= ""
	local priceLabel = Widgets.label(priceRow, "Amount", "", CFG.pricePx, UDim2.fromScale(0, 1), nil, true)
	priceLabel.AutomaticSize = Enum.AutomaticSize.X
	priceLabel.TextWrapped = false
	priceLabel.ZIndex = 3
	priceLabel.LayoutOrder = 2

	local badge = Badge.new(toy.button, { visible = opts.badge == true })

	-- Icon and label are centred together as one group (reference tabs: Daily, Weekly): the label
	-- is centred in the space right of the icon slot, and the icon then sits just left of the
	-- label's drawn text, measured from TextBounds (a ratio, so UI scale does not matter).
	local function placeIcon()
		if not icon.root.Visible then
			return
		end
		local faceW = face.AbsoluteSize.X
		if faceW <= 0 then
			return
		end
		local d = textPx + 18
		local half = (label.TextBounds.X / 2) / faceW
		icon.root.Position = UDim2.new(0.5 - half, -d / 2 - 2, 0, 4)
	end
	label:GetPropertyChangedSignal("TextBounds"):Connect(placeIcon)
	face:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeIcon)

	local function layoutLabel()
		local hasIcon = icon.root.Visible
		local hasPrice = priceRow.Visible
		local left = if hasIcon then textPx + 18 else 0
		label.Position = UDim2.fromOffset(left, 0)
		placeIcon()
		label.Size = if hasPrice then UDim2.new(1, -left, 1, -CFG.priceRowPx - 2) else UDim2.new(1, -left, 1, 0)
		-- Without a price row the label centers above the bottom band; with one, the price row
		-- already sits over the band.
		local inset = label:FindFirstChild("Inset")
		if inset and inset:IsA("UIPadding") then
			inset.PaddingBottom = UDim.new(if hasPrice then 0 else UI.Arcade.bandRatio, 0)
		end
	end

	local function setPrice(price: string?)
		priceRow.Visible = price ~= nil
		priceLabel.Text = price or ""
		layoutLabel()
	end
	local function setIcon(newIcon: string?)
		local shown = newIcon ~= nil and newIcon ~= ""
		if newIcon and shown then
			icon.set(newIcon)
		end
		icon.root.Visible = shown
		layoutLabel()
	end
	setIcon(opts.icon)
	setPrice(opts.price)

	local enabled = true
	local function setEnabled(on: boolean)
		enabled = on == true
		toy.button.Interactable = enabled -- no Activated while disabled
		toy.setVariant(if enabled then variant else "grey")
		label.TextTransparency = 0
		-- The reference's disabled grey CLAIM has a light grey label (inactive tabs stay white).
		label.TextColor3 = if enabled then Theme.Text else Color3.fromRGB(205, 209, 212)
	end

	return {
		toy = toy,
		button = toy.button,
		label = label,
		badge = badge,
		setVariant = function(v: string)
			variant = v
			if enabled then
				toy.setVariant(v)
			end
		end,
		setText = toy.setText,
		setPrice = setPrice,
		setEnabled = setEnabled,
		isEnabled = function(): boolean
			return enabled
		end,
		setIcon = setIcon,
	}
end

return ArcadeButton
