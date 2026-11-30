--!strict
-- Palette hex codes (06 §2). Hex strings, not Color3, so this file stays Roblox-free;
-- convert with Util/Color.fromHex (cached). Reserved gameplay colors must stay the most
-- saturated thing on screen: environments only use the biome palettes below. Zero requires.

local Palette = {
	-- 2.1 Reserved gameplay colors
	DangerRed = "#FF2E43", -- telegraphs, enemy projectiles, damage taken, ▼ worse
	Ember = "#FF6A1F", -- hot core of enemy projectiles/explosions
	PlayerCyan = "#3DF2FF", -- your skills, ground ring, dodge trail
	SkillWhite = "#F2FDFF", -- skill cores, hit sparks, crit numbers, Stun stars
	MintGreen = "#3BE37A", -- health orbs, heals, ▲ better
	ElitePurple = "#9B5CFF", -- Elite nameplate + crown (UI only)
	FrostBlue = "#8FD3FF", -- Slow tint
	WeakSpotMagenta = "#E04CFF", -- enemy weak spots, death-burst shards

	-- Rarity (index = Protocol.Rarity) and the Gold coin (same as Rare)
	Rarity = {
		"#EEF1F5", -- Common: Bone White
		"#3D8BFF", -- Magic: Magic Blue
		"#FFD23F", -- Rare: Rare Gold
		"#FF9A1F", -- Legendary: Legend Amber
	},
	LegendarySkyBeam = "#FFF4D6",
	Gold = "#FFD23F",

	-- Party ring/nameplate dots (allies at 60% opacity)
	Party = { "#FF8AD8", "#B69CFF", "#DDEBFF" },

	-- 2.2 UI neutrals
	Ink = "#1B1F3B", -- outlines, text stroke, borders
	NightPanel = "#262B55", -- panels at 90% opacity
	NightPanelTransparency = 0.1,
	Parchment = "#FFF6E3",
	Text = "#FFFFFF",
	TextOnParchment = "#1B1F3B",
	Disabled = "#8A8FB0",

	-- 7.1 Hero accents
	HeroAccent = {
		brann = "#FFF3E0",
		vela = "#FFF0B3",
		mox = "#2EE6D6",
	},

	-- 2.3 Biome palettes used by the MVP
	SunfallCove = {
		Dominant = "#2EC4B6", -- Sea Turquoise
		Accent = "#F2A28A", -- Soft Coral
		Ground = "#F4D58D", -- Sand
		Shadow = "#7A6A9E", -- Ambient / shadow tint
		Fog = "#FFE7C2",
		EnemyBody = "#4A3F5E",
	},
	LumenSquare = {
		Dominant = "#F1E3C6", -- Cream Stone
		Accent = "#2A9D8F", -- Roof Teal
		Ground = "#E7D3AE", -- Plaza tile
		Shadow = "#6B6292",
		Fog = "#FFE9C9",
	},

	Glimmerwood = {
		Dominant = "#1E8C5A", -- Emerald (blue-leaning, darker than Mint Green)
		Accent = "#E8B84A", -- Lantern Gold (<= 60% saturation so Rare beams still win)
		Ground = "#7DB88A", -- Moss
		Shadow = "#3E5C6E",
		Fog = "#CFEBD2",
		EnemyBody = "#2E3B3A",
		Bark = "#5A4632", -- trunks, logs, stumps (dark, low saturation)
		MushroomCap = "#C9A9E8", -- soft lilac caps; never cyan, never full green
	},

	-- Hub-only accents
	PrismCrystal = "#DDEBFF",
	GoldenTrail = "#F6D77A", -- soft gold floor dots: "follow me" (pale, never Rare Gold)

	-- 5.1 / 5.2 post-processing tints
	ColorCorrectionTint = "#FFF4E6",
	SunfallCoveTint = "#FFF1DD",
	LumenSquareTint = "#FFF0DA",
	GlimmerwoodTint = "#F2FFF0",
}

return Palette
