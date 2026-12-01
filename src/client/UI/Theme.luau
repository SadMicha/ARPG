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

Theme.Ink = Color.fromHex(Palette.Ink)
Theme.Panel = Color.fromHex(Palette.UIPanel)
Theme.PanelDark = Color.fromHex(Palette.UIPanelDark)
Theme.Light = Color.fromHex(Palette.UILight)
Theme.Accent = Color.fromHex(Palette.UIAccent)
Theme.PanelTransparency = 0.04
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
Theme.Header = Theme.Accent
Theme.HeaderShop = Color.fromHex(Palette.UIHeaderShop)
Theme.HeaderGift = Color.fromHex(Palette.UIHeaderGift)
Theme.Pill = Color.fromHex(Palette.Pill)

-- Vertical light-to-dark shading for buttons and panels: the glossy, "toy plastic" look of popular
-- Roblox games without image assets. It multiplies the BackgroundColor3, so setColor keeps working.
Theme.ShadeTop = Color3.new(1, 1, 1)
Theme.ShadeBottom = Color3.fromRGB(178, 182, 206) -- strong, so every face reads as a glossy tile

-- Light fills (white buttons, parchment cards) get dark text without an outline; dark and
-- saturated fills get white text with a thick Ink outline.
function Theme.isLight(c: Color3): boolean
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B > 0.72
end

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

function Theme.lighten(c: Color3, amount: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), amount)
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
