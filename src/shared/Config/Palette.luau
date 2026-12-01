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
	-- Chunky simulator-style UI (owner references, 2026-12-01): deep navy windows, a bright
	-- glossy header bar, darker inner slots. The accent is NOT red: red means danger in this game
	-- (06 §1 color rules), so menus must not teach "red = press me". Change UIAccent to recolor
	-- every window header.
	UIAccent = "#5A4BFF", -- Prism Indigo: window header bars, primary actions
	UIPanel = "#232A52", -- window body (deep navy)
	UIPanelDark = "#161B3A", -- slots, strips, bar backs inside a window
	UILight = "#F3F5F9", -- the close X and secondary (white) buttons
	Pill = "#161B3A", -- HUD currency pill body
	-- Header bars for screens that should feel special at a glance (never red: see UIAccent).
	UIHeaderShop = "#E8459B", -- Bubblegum Pink
	UIHeaderGift = "#1FB5A4", -- Gift Teal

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

	-- [v3] Coralcrest Shores (06 §2.3)
	Coralcrest = {
		Dominant = "#F28AA0", -- Coral Pink
		Accent = "#F6DDA5", -- Sunny Sand (<= 60% saturation)
		Ground = "#EBCB96", -- Wet sand
		Shadow = "#6E6A9E",
		Fog = "#FFE0E6",
		EnemyBody = "#3D3A5C",
		Shell = "#F7E8D8", -- shells, sandbar rims
		Rock = "#8C7F8F",
		Palm = "#4E8C6E", -- palm leaves (blue-leaning, never Mint Green)
		Trunk = "#7A5A44",
		Water = "#7FC8D9", -- tide pools / tide (the Frost Blue ring marks the Slow)
	},
	-- [v3] Prism Climb: the crack tint on keepers and the climb sky (Prism Heart violet)
	PrismClimb = {
		Dominant = "#5B3FA8",
		Accent = "#C86BD9",
		Ground = "#8A78C4",
		Shadow = "#2E2266",
		Fog = "#B9A6F0",
	},
	-- [v3] Nameplate frames (cosmetics; never a gameplay color)
	Nameplate = {
		founder = "#C9A9E8",
		supporter = "#F6D77A",
		premium = "#DDEBFF",
		beta = "#8A8FB0",
	},
	-- [v3] Color-blind presets (05 §7): swaps for the reserved colors that collide. Shapes (▲/▼,
	-- hatch on telegraphs, rarity markers, the crown) carry the meaning everywhere anyway.
	-- Red stays red (danger also has its hatch); "better/heal" green moves away from red for red-green
	-- presets, and Slow moves off blue-green for tritanopia.
	ColorBlind = {
		protanopia = { MintGreen = "#3DA5FF" },
		deuteranopia = { MintGreen = "#3DA5FF" },
		tritanopia = { FrostBlue = "#C9A9E8" },
	},

	-- Hub-only accents
	PrismCrystal = "#DDEBFF",
	GoldenTrail = "#F6D77A", -- soft gold floor dots: "follow me" (pale, never Rare Gold)

	-- 5.1 / 5.2 post-processing tints
	ColorCorrectionTint = "#FFF4E6",
	SunfallCoveTint = "#FFF1DD",
	LumenSquareTint = "#FFF0DA",
	GlimmerwoodTint = "#F2FFF0",
	CoralcrestTint = "#FFF0F3",
	PrismClimbTint = "#F3ECFF",
}

return Palette
