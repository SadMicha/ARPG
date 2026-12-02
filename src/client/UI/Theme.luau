--!strict
-- The toy-like UI look in one place (06 §8, 05 §4/§7): colors from Config/Palette, fonts and
-- button metrics from Config/UI. Every client-ui file reads its colors and fonts from here, so a
-- palette or font change never needs a hunt through four controllers.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Config.Palette)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)

local Theme = {}

local function fontFace(name: string, fallback: Enum.Font, weight: Enum.FontWeight?): Font
	local ok, enumFont = pcall(function()
		return (Enum.Font :: any)[name]
	end)
	local base = if ok and typeof(enumFont) == "EnumItem" then enumFont else fallback
	local face = Font.fromEnum(base :: Enum.Font)
	if weight then
		face.Weight = weight
	end
	return face
end

-- FredokaOne for titles, numbers and buttons; BuilderSans (bold for readability) for body text.
Theme.TitleFont = fontFace(UI.Fonts.title, Enum.Font.FredokaOne)
Theme.BodyFont = fontFace(UI.Fonts.body, Enum.Font.GothamMedium, Enum.FontWeight.Bold)

-- "Chunky Arcade" (docs/tech/UI_STYLE.md): every outline is the near-black Arcade Ink, windows are
-- slate, banners blue. The world keeps Palette.Ink; only the 2D UI moves.
local A = Palette.Arcade
Theme.Ink = Color.fromHex(A.Ink)
Theme.Panel = Color.fromHex(A.SlateTop)
Theme.PanelTransparency = 0
Theme.Parchment = Color.fromHex(Palette.Parchment)
Theme.Text = Color.fromHex(Palette.Text)
Theme.TextOnParchment = Color.fromHex(Palette.TextOnParchment)
Theme.Disabled = Color.fromHex(Palette.Disabled)
Theme.Cyan = Color.fromHex(Palette.PlayerCyan)
Theme.White = Color.fromHex(Palette.SkillWhite)
Theme.Better = Color.fromHex(Palette.MintGreen)
Theme.Worse = Color.fromHex(Palette.DangerRed)
Theme.Danger = Color.fromHex(Palette.DangerRed)
Theme.Gold = Color.fromHex(Palette.Gold)
Theme.Elite = Color.fromHex(Palette.ElitePurple)
Theme.Health = Color.fromHex(Palette.MintGreen)
Theme.Xp = Color.fromHex(Palette.PlayerCyan)
Theme.Boss = Color.fromHex(Palette.WeakSpotMagenta)
Theme.Header = Color.fromHex(A.BannerBottom)
Theme.Pill = Color.fromHex(A.Trough)

-- Arcade kit colors (Color3). Theme.variant / Theme.card return fresh pairs after setColorBlind,
-- so components re-read them in their Widgets.onRepaint callback.
export type ArcadeColors = {
	Ink: Color3,
	SlateTop: Color3,
	SlateBottom: Color3,
	Stripe: Color3,
	BannerTop: Color3,
	BannerBottom: Color3,
	Highlight: Color3,
	Badge: Color3,
	GoldText: Color3,
	Trough: Color3,
	ChipGold: Color3,
	ChipItem: Color3,
	BossFill: Color3,
	BossText: Color3,
	Dim: Color3,
}
Theme.Arcade = {
	Ink = Color.fromHex(A.Ink),
	SlateTop = Color.fromHex(A.SlateTop),
	SlateBottom = Color.fromHex(A.SlateBottom),
	Stripe = Color.fromHex(A.Stripe),
	BannerTop = Color.fromHex(A.BannerTop),
	BannerBottom = Color.fromHex(A.BannerBottom),
	Highlight = Color.fromHex(A.Highlight),
	Badge = Color.fromHex(A.Badge),
	GoldText = Color.fromHex(A.GoldText),
	Trough = Color.fromHex(A.Trough),
	ChipGold = Color.fromHex(A.ChipGold),
	ChipItem = Color.fromHex(A.ChipItem),
	BossFill = Color.fromHex(A.BossFill),
	BossText = Color.fromHex(A.BossText),
	Dim = Color.fromHex(A.Dim),
} :: ArcadeColors

-- Button / tab / bar variants and card variants: name -> { top, bottom } gradient colors.
export type Variant = "green" | "yellow" | "grey" | "red" | "blue"
export type CardVariant = "green" | "purple" | "red" | "slate"
export type Pair = { top: Color3, bottom: Color3 }

local VARIANT_KEYS: { [string]: string } = {
	green = "Green",
	yellow = "Yellow",
	grey = "Grey",
	red = "Close",
	blue = "Banner",
}
local CARD_KEYS: { [string]: string } = {
	green = "CardGreen",
	purple = "CardPurple",
	red = "CardRed",
	slate = "CardSlate",
}
local variantPairs: { [string]: Pair } = {}
local cardPairs: { [string]: Pair } = {}

-- Arcade colors with the color-blind swaps (Palette.ColorBlind keys are "Arcade" .. name).
local function arcadeHex(name: string, preset: string): string
	local swaps = (Palette.ColorBlind :: any)[preset]
	local swapped = swaps and swaps["Arcade" .. name]
	return swapped or (A :: any)[name]
end

local function refreshArcade(preset: string)
	for variant, key in VARIANT_KEYS do
		variantPairs[variant] = {
			top = Color.fromHex(arcadeHex(key .. "Top", preset)),
			bottom = Color.fromHex(arcadeHex(key .. "Bottom", preset)),
		}
	end
	for variant, key in CARD_KEYS do
		cardPairs[variant] = {
			top = Color.fromHex(arcadeHex(key .. "Top", preset)),
			bottom = Color.fromHex(arcadeHex(key .. "Bottom", preset)),
		}
	end
end
refreshArcade("off")

-- Gradient colors of a button/tab/bar variant (unknown names fall back to grey).
function Theme.variant(name: string): Pair
	return variantPairs[name] or variantPairs.grey
end

-- Gradient colors of a reward card variant (unknown names fall back to slate).
function Theme.card(name: string): Pair
	return cardPairs[name] or cardPairs.slate
end

-- Vertical gradient from `top` to `bottom` on a white surface (sets the exact colors).
function Theme.sequence(pair: Pair): ColorSequence
	return ColorSequence.new(pair.top, pair.bottom)
end

-- Text stroke for a size (UI_STYLE §3): titles 8% of the size, at least 2 px; body 1.5 px.
function Theme.strokeFor(textPx: number, title: boolean): number
	if not title then
		return UI.Arcade.bodyStrokePx
	end
	return math.max(UI.Arcade.textStrokeMinPx, textPx * UI.Arcade.textStrokeRatio)
end

-- Vertical light-to-dark shading for tinted buttons and panels (the glossy arcade look without
-- image assets). It multiplies the BackgroundColor3, so setColor keeps working.
Theme.ShadeTop = Color3.new(1, 1, 1)
Theme.ShadeBottom = Color3.fromRGB(176, 178, 190)

Theme.ButtonCorner = UI.ButtonCorner
Theme.StrokePx = UI.ButtonStrokePx
Theme.BasePx = UI.ButtonBasePx
Theme.PressDropPx = UI.PressDropPx
Theme.PressBounce = UI.PressBounce

-- Color-blind presets (05 §7, Palette.ColorBlind): only the reserved colors that collide move;
-- shapes (▲/▼, rarity markers, crowns) already carry every meaning. Mutates the Theme fields above
-- so new UI picks them up; open screens repaint on Theme.onColorsChanged.
local colorListeners: { () -> () } = {}
local currentPreset = "off"

local function paletteColor(name: string, preset: string): Color3
	local swaps = (Palette.ColorBlind :: any)[preset]
	local hex = swaps and swaps[name] or (Palette :: any)[name]
	return Color.fromHex(hex)
end

function Theme.setColorBlind(preset: string)
	if preset == currentPreset then
		return
	end
	currentPreset = if (Palette.ColorBlind :: any)[preset] then preset else "off"
	Theme.Better = paletteColor("MintGreen", currentPreset)
	Theme.Health = Theme.Better
	refreshArcade(currentPreset)
	for _, fn in table.clone(colorListeners) do
		task.spawn(fn)
	end
end

function Theme.colorBlind(): string
	return currentPreset
end

function Theme.onColorsChanged(fn: () -> ()): () -> ()
	table.insert(colorListeners, fn)
	return function()
		local i = table.find(colorListeners, fn)
		if i then
			table.remove(colorListeners, i)
		end
	end
end

-- 06 §8 shape markers per rarity: color is never the only signal (05 §7).
Theme.RarityMarkerText = { "", "●", "●●", "★" }

function Theme.rarityColor(rarity: number): Color3
	return Color.fromHex(Palette.Rarity[rarity] or Palette.Rarity[1])
end

function Theme.darken(c: Color3, amount: number): Color3
	return Color.darken(c, amount)
end

-- TVs need bigger minimum text (05 §7: 18 px phone, 24 px TV). Sizes below the floor are raised.
function Theme.textSize(px: number): number
	local floor = if GuiService:IsTenFootInterface() then UI.MinTextPx.tv else UI.MinTextPx.phone
	return math.max(px, floor)
end

-- ▲/▼ label for a Power delta: shape + sign + color, so it reads without color too.
function Theme.deltaText(delta: number): (string, Color3)
	if delta > 0 then
		return string.format("▲ +%d", delta), Theme.Better
	elseif delta < 0 then
		return string.format("▼ %d", delta), Theme.Worse
	end
	return "=", Theme.Disabled
end

return Theme
