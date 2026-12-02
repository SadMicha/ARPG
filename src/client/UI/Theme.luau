--!strict
-- The "Chunky Arcade" UI look in one place (06 §8, 05 §4/§7): colors from Config/Palette, fonts and
-- button metrics from Config/UI. Every client-ui file reads its colors and fonts from here, so a
-- palette or font change never needs a hunt through four controllers.

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Config.Palette)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)

local Theme = {}

-- Montserrat (UI_STYLE §3, owner review v3.1): ExtraBold for titles, buttons and numbers (the
-- references' weight, lighter than Black), Bold for body text. The
-- family ships with the Roblox client (rbxasset://fonts/families/Montserrat.json). Font.new never
-- throws for a well-formed family string, so there is no fallback here; Theme.checkFonts() preloads
-- the family once at startup and warns if it does not load.
Theme.TitleFont = Font.new(UI.Fonts.uiFamily, Enum.FontWeight.ExtraBold, Enum.FontStyle.Normal)
Theme.BodyFont = Font.new(UI.Fonts.uiFamily, Enum.FontWeight.Bold, Enum.FontStyle.Normal)
Theme.NumberFont = Theme.TitleFont
-- Client world text (nameplates, damage numbers) keeps Montserrat Black so it reads over the 3D
-- scene (the 2D UI moved to ExtraBold). Server-built signs keep UI.Fonts.title (an Enum.Font name).
Theme.WorldFont = Font.new(UI.Fonts.uiFamily, Enum.FontWeight.Heavy, Enum.FontStyle.Normal)

-- Preloads the UI font family once and warns when it fails (a misnamed family would otherwise fall
-- back to Roblox's default font silently). Call from the client bootstrap; never yields the caller.
local fontsChecked = false
function Theme.checkFonts()
	if fontsChecked then
		return
	end
	fontsChecked = true
	task.spawn(function()
		local probe = Instance.new("TextLabel")
		probe.FontFace = Theme.TitleFont
		probe.Text = "Aa"
		local failed = false
		pcall(function()
			-- A TextLabel also reports an empty content id that always "fails"; only the family counts.
			ContentProvider:PreloadAsync({ probe }, function(contentId: string, status: Enum.AssetFetchStatus)
				if contentId == UI.Fonts.uiFamily and status == Enum.AssetFetchStatus.Failure then
					failed = true
				end
			end)
		end)
		probe:Destroy()
		if failed then
			warn("[Theme] UI font family failed to load:", UI.Fonts.uiFamily)
		end
	end)
end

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
	CloseRim: Color3,
	BannerRim: Color3,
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
	CurrencyText: Color3,
	CurrencyBar: Color3,
	SlotFill: Color3,
	SlotEmpty: Color3,
	SlotLocked: Color3,
	Inset: Color3,
	InsetBlueTop: Color3,
	InsetBlueBottom: Color3,
	CoinTop: Color3,
	CoinBottom: Color3,
	CoinRim: Color3,
	HudTileTop: Color3,
	HudTileBottom: Color3,
}
Theme.Arcade = {
	Ink = Color.fromHex(A.Ink),
	CloseRim = Color.fromHex(A.CloseRim),
	BannerRim = Color.fromHex(A.BannerRim),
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
	CurrencyText = Color.fromHex(A.CurrencyText),
	CurrencyBar = Color.fromHex(A.CurrencyBar),
	SlotFill = Color.fromHex(A.SlotFill),
	SlotEmpty = Color.fromHex(A.SlotEmpty),
	SlotLocked = Color.fromHex(A.SlotLocked),
	Inset = Color.fromHex(A.Inset),
	InsetBlueTop = Color.fromHex(A.InsetBlueTop),
	InsetBlueBottom = Color.fromHex(A.InsetBlueBottom),
	CoinTop = Color.fromHex(A.CoinTop),
	CoinBottom = Color.fromHex(A.CoinBottom),
	CoinRim = Color.fromHex(A.CoinRim),
	HudTileTop = Color.fromHex(A.HudTileTop),
	HudTileBottom = Color.fromHex(A.HudTileBottom),
} :: ArcadeColors

-- Button / tab / bar variants and card variants: name -> { top, bottom } gradient colors.
export type Variant = "green" | "yellow" | "grey" | "red" | "blue"
export type CardVariant = "green" | "purple" | "red" | "slate"
export type Pair = { top: Color3, bottom: Color3 }
-- The bottom band of a button / tab / banner / X variant (UI_STYLE §1.3 v3.2): the darker band
-- and the 2 px lighter line between it and the face.
export type Band = { band: Color3, line: Color3 }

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
local variantBands: { [string]: Band } = {}
local variantBevels: { [string]: Pair } = {}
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
		variantBands[variant] = {
			band = Color.fromHex(arcadeHex(key .. "Band", preset)),
			line = Color.fromHex(arcadeHex(key .. "BandLine", preset)),
		}
		local bevelHex: string? = arcadeHex(key .. "Bevel", preset)
		local top = variantPairs[variant].top
		variantBevels[variant] = {
			top = if bevelHex then Color.fromHex(bevelHex) else top:Lerp(Color3.new(1, 1, 1), 0.35),
			bottom = (function(): Color3
				local hex: string? = arcadeHex(key .. "BevelBottom", preset)
				return if hex then Color.fromHex(hex) else variantBands[variant].line
			end)(),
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

-- The light inner frame of a button variant (reference buttons): `top` along the top edge,
-- fading to `bottom` along the bottom edge just above the band.
function Theme.bevel(name: string): Pair
	return variantBevels[name] or variantBevels.grey
end

-- The sampled window-banner / X face (Palette.Arcade.BannerStops / CloseStops).
local HEADER_STOP_AT = { 0, 0.24, 0.51, 0.53, 1 }
function Theme.headerSequence(kind: "banner" | "close"): ColorSequence
	local stops: { string } = if kind == "close" then (A :: any).CloseStops else (A :: any).BannerStops
	local points = {}
	for i, at in HEADER_STOP_AT do
		table.insert(points, ColorSequenceKeypoint.new(at, Color.fromHex(stops[i])))
	end
	return ColorSequence.new(points)
end

-- Even top-to-bottom gradient (buttons and tabs in the references are not stepped).
function Theme.linear(pair: Pair): ColorSequence
	return ColorSequence.new(pair.top, pair.bottom)
end

-- Gradient colors of a button/tab/bar variant (unknown names fall back to grey).
function Theme.variant(name: string): Pair
	return variantPairs[name] or variantPairs.grey
end

-- Bottom band colors of a button/tab/bar variant (unknown names fall back to grey). Like
-- Theme.variant, re-read it after a color-blind change.
function Theme.band(name: string): Band
	return variantBands[name] or variantBands.grey
end

-- Band colors derived from any face color (tint-mode buttons that have no variant).
function Theme.bandFor(color: Color3): Band
	return { band = Color.darken(color, 0.45), line = color:Lerp(Color3.new(1, 1, 1), 0.45) }
end

-- Gradient colors of a reward card variant (unknown names fall back to slate).
function Theme.card(name: string): Pair
	return cardPairs[name] or cardPairs.slate
end

-- Vertical gradient from `top` to `bottom` on a white surface (sets the exact colors). Like the
-- references it is stepped, not linear: a lighter upper part (about 40%), a soft step around the
-- middle, then the darker lower part (owner review v3.3).
function Theme.sequence(pair: Pair): ColorSequence
	local top, bottom = pair.top, pair.bottom
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, top),
		ColorSequenceKeypoint.new(0.42, top:Lerp(bottom, 0.1)),
		ColorSequenceKeypoint.new(0.5, top:Lerp(bottom, 0.55)),
		ColorSequenceKeypoint.new(1, bottom),
	})
end

-- Text stroke for a size (UI_STYLE §3): titles 6% of the size, at least 1.5 px; body 1.75 px.
function Theme.strokeFor(textPx: number, title: boolean): number
	if not title then
		return UI.Arcade.bodyStrokePx
	end
	return math.max(UI.Arcade.textStrokeMinPx, textPx * UI.Arcade.textStrokeRatio)
end

-- Vertical light-to-dark shading for tinted buttons and panels (the flat arcade face without
-- image assets). It multiplies the BackgroundColor3, so setColor keeps working.
Theme.ShadeTop = Color3.new(1, 1, 1)
Theme.ShadeBottom = Color3.fromRGB(176, 178, 190)

Theme.ButtonCorner = UI.ButtonCorner
Theme.StrokePx = UI.ButtonStrokePx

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

-- The measured kit (UI_STYLE §1.13, Palette.Arcade.CardFaces / Row / ...). Faces are multi-stop
-- ColorSequences; the red-green color-blind presets turn the green card face teal. Components
-- re-read these in their Widgets.onRepaint callback.
local AK = A :: any

function Theme.hex(h: string): Color3
	return Color.fromHex(h)
end

-- A ColorSequence from hex stops at positions `at` (same length; at[1] = 0, at[#at] = 1).
function Theme.stops(hexes: { string }, at: { number }): ColorSequence
	local points = table.create(#hexes)
	for i, h in hexes do
		points[i] = ColorSequenceKeypoint.new(at[i], Color.fromHex(h))
	end
	return ColorSequence.new(points)
end

local function greenSwapped(): boolean
	local swaps = (Palette.ColorBlind :: any)[currentPreset]
	return swaps ~= nil and swaps.ArcadeCardGreenTop ~= nil
end

-- The CardFaces key of a variant: "green" turns "greenCB" under protanopia / deuteranopia; an
-- unknown variant is "slate". "row" is the list row's blue face (Palette.Arcade.Row).
function Theme.faceKey(variant: string): string
	if variant == "row" then
		return "row"
	end
	if variant == "green" and greenSwapped() then
		return "greenCB"
	end
	return if AK.CardFaces.Stops[variant] then variant else "slate"
end

-- The measured face (middle column) and rim of a card variant, or of the list row ("row").
function Theme.cardFace(variant: string): (ColorSequence, Color3)
	local key = Theme.faceKey(variant)
	if key == "row" then
		return Theme.stops(AK.Row.Stops, UI.Arcade.Row.stopAt), Color.fromHex(AK.Row.Rim)
	end
	return Theme.stops(AK.CardFaces.Stops[key], UI.Arcade.CardFaces.stopAt), Color.fromHex(AK.CardFaces.Rims[key])
end

-- True while the red-green presets swap the Arcade greens (bars and chips pick their teal set).
function Theme.greenSwapped(): boolean
	return greenSwapped()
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

-- The compact form for ItemSlot captions ("▲42", "▼7", "▲1.2k"): no space or sign, so it fits a
-- 56 pt phone slot at the minimum text size.
function Theme.deltaShort(delta: number): (string, Color3)
	if delta == 0 then
		return "=", Theme.Disabled
	end
	local n = math.abs(delta)
	local num = if n >= 1000 then string.format("%.1fk", n / 1000) else string.format("%d", n)
	if delta > 0 then
		return "▲" .. num, Theme.Better
	end
	return "▼" .. num, Theme.Worse
end

return Theme
