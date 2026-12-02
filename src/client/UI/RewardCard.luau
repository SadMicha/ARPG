--!strict
-- RewardCard (UI_STYLE §4, §1.13): a colored card (green / purple / red / slate) in the measured
-- reference look (CardFace: the light rim, a face brightest in the middle with darker sides, soft
-- wide stripes, the dark bottom band), with a top label, a centered icon, an optional gold
-- subtitle and one footer: a day/step label, a green CLAIM button, or the claimed dim with
-- "✓ CLAIMED!". Optional "today" / "best" frame (#FFF27A, just outside the outline) and a "?"
-- corner chip built like a grey mini button. Screens with many cards pool them (Util/Pool) and
-- re-set them; every setter is cheap and allocation-free after build.
--
--   local card = RewardCard.new(grid, { name = "Day1", size = UDim2.fromOffset(150, 190),
--       variant = "green", label = "100 Gold", icon = "gold" })
--   card.setFooter("claim", Text.get("claim")); trove:Connect(card.claim.button.Activated, onClaim)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local CardFace = require(script.Parent.CardFace)
local Badge = require(script.Parent.Badge)
local ArcadeButton = require(script.Parent.ArcadeButton)
local Scale = require(script.Parent.Scale)

local A = UI.Arcade
local CFG = A.card
local FACE = A.CardFaces
local CHECK = "✓ "

local RewardCard = {}

export type Footer = "none" | "label" | "gold" | "claim" | "claimed"

export type Options = {
	name: string,
	size: UDim2,
	position: UDim2?,
	variant: string?, -- "green" | "purple" | "red" | "slate" (default "slate")
	label: string?, -- top label ("100 Gold")
	icon: string?, -- Glyphs key or emoji in the middle
	iconScale: number?, -- icon size as a fraction of the card width (default 0.55)
	subtitle: string?, -- small gold line under the icon
	highlight: boolean?,
	cornerChip: string?, -- "?" chip in the top-right corner
}

export type RewardCard = {
	root: Frame,
	hit: TextButton, -- whole-card tap target (under the claim button); Selectable for gamepads
	label: TextLabel,
	icon: Widgets.IconView,
	subtitle: TextLabel,
	footer: TextLabel, -- day / gold / claimed text
	claim: ArcadeButton.ArcadeButton, -- shown by setFooter("claim", text)
	badge: Badge.Badge,
	face: CardFace.CardFace,
	setVariant: (variant: string) -> (),
	setLabel: (text: string) -> (),
	setIcon: (icon: string) -> (),
	setSubtitle: (text: string?) -> (),
	setFooter: (kind: string, text: string?) -> (), -- a Footer value; "gold" text (an amount) is drawn in GoldText
	setHighlight: (on: boolean) -> (),
	setCornerChip: (text: string?) -> (),
}

function RewardCard.new(parent: Instance?, opts: Options): RewardCard
	local root = Widgets.frame(parent, opts.name, opts.size, opts.position, Color3.new(1, 1, 1))
	local face = CardFace.apply(root, opts.variant or "slate", "card")

	local hit = Instance.new("TextButton")
	hit.Name = "Hit"
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.AutoButtonColor = false
	hit.Selectable = true
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = 1
	hit.Parent = root

	-- The "today" / "best" frame, just outside the outline (CardFace.highlight).
	local highlight = CardFace.highlight(root, 12)

	local label = Widgets.label(
		root,
		"Label",
		opts.label or "",
		CFG.labelPx,
		UDim2.new(1, -12, 0, CFG.labelPx + 12),
		UDim2.fromOffset(6, 4),
		true
	)
	label.ZIndex = 3
	label.TextWrapped = false
	Widgets.fit(label, label.TextSize)

	local iconScale = opts.iconScale or 0.55
	local icon = Widgets.icon(root, "Icon", opts.icon or "", 96, UDim2.fromScale(iconScale, iconScale))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.47)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = icon.root
	icon.root.ZIndex = 3
	icon.text.ZIndex = 3
	icon.image.ZIndex = 3

	local subtitle = Widgets.label(
		root,
		"Subtitle",
		"",
		CFG.labelPx - 2,
		UDim2.new(1, -12, 0, CFG.labelPx + 4),
		UDim2.new(0, 6, 1, -CFG.footerH - CFG.labelPx - 8),
		true
	)
	subtitle.TextColor3 = Theme.Arcade.GoldText
	subtitle.ZIndex = 4
	Widgets.fit(subtitle, subtitle.TextSize)

	-- The icon fills the band between the top label and the subtitle / footer, so short cards
	-- (full-screen phone windows) never stack the icon over the text. When even that band is too
	-- small, the subtitle tucks into the icon's bottom-right corner like a RewardChip amount.
	local SUB_H = CFG.labelPx + 4
	local LABEL_BOTTOM = CFG.labelPx + 16
	local function place()
		local scale = math.max(Scale.get(), 0.01)
		local w, h = root.AbsoluteSize.X / scale, root.AbsoluteSize.Y / scale
		if w <= 0 or h <= 0 then
			return
		end
		local bottom = h - CFG.footerH - 10
		local tight = subtitle.Visible and (bottom - LABEL_BOTTOM - SUB_H) < 48
		if subtitle.Visible and not tight then
			bottom -= SUB_H
			subtitle.Position = UDim2.fromOffset(6, bottom)
			subtitle.TextXAlignment = Enum.TextXAlignment.Center
		elseif tight then
			subtitle.Position = UDim2.fromOffset(6, bottom - SUB_H)
			subtitle.TextXAlignment = Enum.TextXAlignment.Right
		end
		local band = math.max(16, bottom - LABEL_BOTTOM)
		local side = math.floor(math.min(w * iconScale, band))
		icon.root.Size = UDim2.fromOffset(side, side)
		icon.root.Position = UDim2.fromOffset(w / 2, LABEL_BOTTOM + band / 2)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)

	local footer = Widgets.label(
		root,
		"Footer",
		"",
		CFG.footerPx,
		UDim2.new(1, -12, 0, CFG.footerH),
		UDim2.new(0, 6, 1, -CFG.footerH - 2),
		true
	)
	footer.ZIndex = 11
	footer.TextWrapped = false
	Widgets.fit(footer, footer.TextSize)

	local claim = ArcadeButton.new(root, {
		name = "Claim",
		size = UDim2.new(1, -12, 0, CFG.footerH),
		position = UDim2.new(0, 6, 1, -CFG.footerH - 6),
		variant = "green",
		text = "",
		textPx = CFG.footerPx,
	})
	claim.button.ZIndex = 11

	-- The "?" chip (daily-rewards.png "Mythic Hero"): a grey mini button (Ink, a light inner frame
	-- fading down, the even grey face, a dark band), cornerChipRatio of the card wide, under the
	-- top label at the right.
	local chip = Widgets.frame(
		root,
		"Corner",
		UDim2.fromScale(FACE.cornerChipRatio, FACE.cornerChipRatio),
		UDim2.new(1, -FACE.rimPx - FACE.cornerChipInsetPx, 0, CFG.labelPx + 20),
		Color3.new(1, 1, 1)
	)
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.ZIndex = 12
	local chipAspect = Instance.new("UIAspectRatioConstraint")
	chipAspect.DominantAxis = Enum.DominantAxis.Width
	chipAspect.Parent = chip
	Widgets.outline(chip)
	local chipFace = Widgets.fill(chip, Theme.variant("grey"))
	local chipBand = Widgets.frame(chip, "Band", UDim2.fromScale(1, FACE.cornerChipBandRatio), nil, Color3.new(1, 1, 1))
	chipBand.AnchorPoint = Vector2.new(0, 1)
	chipBand.Position = UDim2.fromScale(0, 1)
	chipBand.ZIndex = 12
	local t = FACE.cornerChipBevelPx
	local bevel =
		Widgets.frame(chip, "Bevel", UDim2.new(1, -2 * t, 1 - FACE.cornerChipBandRatio, -2 * t), UDim2.fromOffset(t, t))
	bevel.ZIndex = 12
	local bevelStroke = Widgets.stroke(bevel, t, Color3.new(1, 1, 1))
	bevelStroke.LineJoinMode = Enum.LineJoinMode.Miter
	local bevelGradient = Instance.new("UIGradient")
	bevelGradient.Rotation = 90
	bevelGradient.Parent = bevelStroke
	local chipLabel = Widgets.label(chip, "Mark", "", 20, UDim2.fromScale(1, 1), nil, true)
	chipLabel.ZIndex = 13
	local markPad = Instance.new("UIPadding")
	markPad.PaddingBottom = UDim.new(FACE.cornerChipBandRatio, 0)
	markPad.Parent = chipLabel
	local function fitMark()
		local side = chip.AbsoluteSize.Y / math.max(Scale.get(), 0.01)
		if side > 0 then
			chipLabel.TextSize = math.max(Theme.textSize(0), math.floor(side * FACE.cornerChipTextRatio))
		end
	end
	chip:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitMark)
	fitMark()
	local function paintChip()
		chipFace.Color = Theme.linear(Theme.variant("grey"))
		chipBand.BackgroundColor3 = Theme.band("grey").band
		local b = Theme.bevel("grey")
		bevelGradient.Color = ColorSequence.new(b.top, b.bottom)
	end
	paintChip()
	Widgets.onRepaint(chip, paintChip)

	local badge = Badge.new(root)

	local function setFooter(kind: string, text: string?)
		local t = text or ""
		face.setDim(kind == "claimed")
		claim.button.Visible = kind == "claim"
		footer.Visible = kind == "label" or kind == "gold" or kind == "claimed"
		footer.TextColor3 = if kind == "gold" then Theme.Arcade.GoldText else Theme.Text
		if kind == "claim" then
			claim.setText(t)
		elseif kind == "claimed" then
			footer.Text = CHECK .. t
		else
			footer.Text = t
		end
	end
	local function setSubtitle(text: string?)
		subtitle.Text = text or ""
		local shown = text ~= nil and text ~= ""
		if shown ~= subtitle.Visible then
			subtitle.Visible = shown
			place()
		end
	end
	local function setCornerChip(text: string?)
		chipLabel.Text = text or ""
		chip.Visible = text ~= nil and text ~= ""
	end

	setFooter("none")
	setSubtitle(opts.subtitle)
	setCornerChip(opts.cornerChip)
	highlight.Visible = opts.highlight == true

	return {
		root = root,
		hit = hit,
		label = label,
		icon = icon,
		subtitle = subtitle,
		footer = footer,
		claim = claim,
		badge = badge,
		face = face,
		setVariant = face.setVariant,
		setLabel = function(text: string)
			label.Text = text
		end,
		setIcon = icon.set,
		setSubtitle = setSubtitle,
		setFooter = setFooter,
		setHighlight = function(on: boolean)
			highlight.Visible = on == true
		end,
		setCornerChip = setCornerChip,
	}
end

return RewardCard
