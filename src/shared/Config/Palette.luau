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

	-- "Chunky Arcade" 2D UI (docs/tech/UI_STYLE.md §2). Client UI reads these through Theme.Arcade;
	-- the 3D world keeps the Ink / Parchment neutrals above. Top/Bottom pairs are vertical gradients.
	Arcade = {
		Ink = "#14161C", -- every outline and text stroke
		SlateTop = "#3A3F4D", -- window body
		SlateBottom = "#262A34",
		Stripe = "#FFFFFF", -- stripe overlay (UI.Arcade.stripeTransparency)
		BannerTop = "#7EBBF4", -- title banner
		BannerBottom = "#1F55B9",
		CloseTop = "#F28274", -- red square X, danger buttons
		CloseBottom = "#C5362E",
		GreenTop = "#89F039", -- claimable, active tab, progress fill (sampled from the references)
		GreenBottom = "#5DE023",
		YellowTop = "#FFDE47", -- the one big main action
		YellowBottom = "#FFC52B",
		GreyTop = "#5F6569", -- inactive tab, locked, disabled
		GreyBottom = "#505559",
		-- Bottom band of every button, tab, window banner and the X (UI_STYLE §1.3 v3.2,
		-- banner-closeup.jpg): <Variant>Band is a darker shade of the variant's bottom color,
		-- <Variant>BandLine the 2 px lighter line between the face and the band.
		BannerBand = "#112D76",
		BannerBandLine = "#64A5F7",
		CloseBand = "#771514",
		CloseBandLine = "#EC6755",
		GreenBand = "#0B7D04",
		GreenBandLine = "#79F53B",
		-- <Variant>Bevel: the light inner frame of a button at its top edge (it fades to BandLine
		-- at the bottom edge). Sampled from the reference buttons; other variants derive it.
		GreenBevel = "#BEFF70",
		YellowBevel = "#FFF08F",
		GreyBevel = "#81898C",
		-- Window banner and X faces, sampled pixel by pixel from banner-closeup.jpg: stops at 0,
		-- 0.24, 0.51, 0.53 and 1 of the face height above the band (a slight step at a quarter, a
		-- clear one at the middle).
		BannerStops = { "#7EBBF4", "#64A7F7", "#508FF0", "#4785EA", "#1F55B9" },
		CloseStops = { "#F28274", "#EF6B5E", "#E5443C", "#E0392F", "#C5362E" },
		-- Solid rims (banner-closeup.jpg): the X has a constant light-coral rim on its top, left and
		-- right sides; the banner a light-blue strip along its top edge.
		CloseRim = "#EE7463",
		BannerRim = "#9FCEF8",
		-- The X: a soft light-red frame all round (banner-closeup.jpg), not the pink band line.
		CloseBevel = "#F7958C",
		CloseBevelBottom = "#EE7A70",
		YellowBand = "#B36F00",
		YellowBandLine = "#F2C23C",
		GreyBand = "#2A2E31",
		GreyBandLine = "#64696D",
		CardGreenTop = "#4CC23A", -- Gold and currency rewards
		CardGreenBottom = "#2A8A1E",
		CardPurpleTop = "#8E4DFF", -- items, Sparks
		CardPurpleBottom = "#5A23C4",
		CardRedTop = "#F0414B", -- hero, boss and "big" rewards
		CardRedBottom = "#A3101F",
		CardSlateTop = "#4A5060", -- plain or locked rewards
		CardSlateBottom = "#30343F",
		Highlight = "#FFF27A", -- frame on the "today" / "next" / "best" card (daily-rewards.png Day 2), selection rings
		Badge = "#F2283A", -- the ! badge
		GoldText = "#FFD23F", -- currency numbers, times
		Trough = "#15171D", -- empty part of bars, pill bodies
		ChipGold = "#FF9A1F", -- RewardChip frame for Gold
		ChipItem = "#B04DFF", -- RewardChip frame for items
		BossFill = "#F0414B", -- BossBar fill
		BossText = "#FF4A55", -- "BOSS FIGHT!"
		Dim = "#0B0C10", -- locked / cooldown overlays on action buttons
		-- v2 (owner review 2026-12-02): coin bar, Bag item slots, inset panels, coin drawing.
		CurrencyText = "#F4D68A", -- pale gold number on the CurrencyBar
		CurrencyBar = "#0E1015", -- the bar behind the coin (fades to transparent)
		SlotFill = "#2C313B", -- ItemSlot face (top; a vertical shade darkens it to near black)
		SlotEmpty = "#5A606E", -- empty gear slot frame
		SlotLocked = "#2B2F38", -- locked slot face
		Inset = "#191C23", -- dark inset panel (the Bag grid)
		InsetBlueTop = "#3A5277", -- blue-slate gear panel (Bag left panel)
		InsetBlueBottom = "#1F2B42",
		CoinTop = "#FFE15A", -- the code-drawn coin
		CoinBottom = "#E99A0B",
		CoinRim = "#B86A00",
		HudTileTop = "#2E3139", -- HUD tiles (hub grid, top-right row, run column): dark, translucent
		HudTileBottom = "#1A1C22",
		-- The measured kit (UI_STYLE §1.13), sampled pixel by pixel from daily-rewards.png,
		-- playtime-rewards.png, quests.png, prestige.png and backpack.png. One block per concept; the
		-- metrics live in UI.Arcade under the same names.
		--
		-- Reward cards (RewardCard, CardFace): the face is the card's MIDDLE column (stops at
		-- UI.Arcade.CardFaces.stopAt); CardFace darkens the sides to about 0.62 of it (the middle is
		-- about 1.6x brighter), then adds the light rim, the dark bottom band and soft wide stripes.
		-- "greenCB" is the protanopia / deuteranopia teal (the green turned to the Arcade green
		-- swap's hue, same saturation and value).
		CardFaces = {
			Stops = {
				green = { "#54AE38", "#58C13A", "#45AC2C", "#2E841E", "#1B5310", "#103309", "#0B2505" },
				greenCB = { "#38A0AE", "#3AB1C1", "#2C9DAC", "#1E7884", "#104B53", "#092E33", "#052125" },
				purple = { "#884AD2", "#954CF3", "#813CE5", "#6023BE", "#3B1677", "#240D4B", "#190937" },
				red = { "#D8423B", "#F1413C", "#DE3130", "#AA151A", "#680D0F", "#400709", "#2D0405" },
				slate = { "#505F70", "#59697E", "#4B5A6E", "#364151", "#202831", "#151920", "#0E1217" },
			},
			-- The solid light rim inside the Ink outline.
			Rims = {
				green = "#9CF07A",
				greenCB = "#7AE1F0",
				purple = "#C49BFF",
				red = "#FF8A80",
				slate = "#8A9BB3",
			},
		},
		-- List rows (ListRow; quests.png): an even blue face across (darker only at the very ends),
		-- stops at UI.Arcade.Row.stopAt, and the light-blue rim. Card-colored rows (Leaderboard: you,
		-- the top three) reuse CardFaces.
		Row = {
			Stops = { "#2E3E6A", "#314170", "#2A3964", "#1E2A4E", "#151E39", "#090D1A" },
			Rim = "#5F78BF",
		},
		-- Info panel (InfoPanel; prestige.png "+2 Trinkets", "Prestige resets ..."): a grey rim and a
		-- dark face that falls fast over its top quarter (stops at UI.Arcade.InfoPanel.stopAt). No
		-- stripes. TextGold / TextGreen: the highlighted words inside panels ("Stage 250", "Uncommon").
		InfoPanel = {
			Rim = "#747A7E",
			Stops = { "#33383A", "#232A2A", "#202627", "#1C2124" },
			TextGold = "#FFD84A",
			TextGreen = "#8FF53B",
		},
		-- Value box (ValueBox; prestige.png "146 Souls"): a flat face and a 3 px rim lit from the top.
		ValueBox = {
			Face = "#1D2022",
			RimTop = "#5A6064",
			RimSide = "#3E4447",
			RimBottom = "#50565A",
		},
		-- Name plate (NamePlate; backpack.png "LEADER / Necromancer"): a light rim on its top edge
		-- only, a dark vertical gradient, and a grey caption with no stroke ("LEADER").
		Plate = {
			Rim = "#50565A",
			Top = "#2B2E31",
			Bottom = "#1D2124",
			Caption = "#AAB2B6",
		},
		-- Reward chips (RewardChip; quests.png "183ac", "x10"): Ink, a colored frame lit top to
		-- bottom, a 1 px Ink line, a flat dark face; a soft glow of the frame's top color outside.
		Chip = {
			GoldFrame = { "#FF6D00", "#FFA700" },
			ItemFrame = { "#9D35F6", "#B735F3", "#CF0FA0" },
			GoldFace = "#2A2D2F",
			ItemFace = "#181D1D",
		},
		-- Progress bar (ProgressBar; quests.png): a light top line, an even green fill, a darker
		-- bottom band, no stripes; the trough lightens downward. *CB: the red-green color-blind teal.
		Bar = {
			Line = "#D2FEA4",
			Stops = { "#ABF961", "#8BEB46", "#6BDC28", "#5DCE23", "#50C11D" },
			Band = { "#379614", "#2D8D10" },
			LineCB = "#A4F3FE",
			StopsCB = { "#61E6F9", "#46D7EB", "#28C6DC", "#23B9CE", "#1DADC1" },
			BandCB = { "#148696", "#107E8D" },
			TroughTop = "#111111",
			TroughBottom = "#1C2024",
		},
		-- Window body (WindowBody: Menu windows, ConfirmDialog, the hub's world cards; prestige.png):
		-- Ink outline, a 4 px solid grey rim (not under the banner), a near-flat dark face.
		WindowBody = {
			Rim = "#585D61",
			Top = "#232628",
			Bottom = "#1D2020",
		},
		-- Gear panel (Widgets.inset "blue": the Bag's gear panel and the Hero screen's stage;
		-- backpack.png): a blue-grey rim, a light strip under its top edge, a face lighter in the
		-- middle behind the hero (stops at UI.Arcade.GearPanel.stopAt). No stripes.
		GearPanel = {
			Rim = "#5A7088",
			Strip = "#7C96B0",
			Stops = { "#233448", "#243548", "#2C3F52", "#233340", "#17232C", "#111D25" },
		},
	},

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
		-- The Arcade greens ("claimable", active tab, progress) move to a light teal-white: away from
		-- the red X and ! badges, and clearly apart from the Banner / "blue" variant in hue and
		-- lightness (UI_STYLE §1.5). The green buttons' bottom band follows the same teal.
		protanopia = {
			MintGreen = "#3DA5FF",
			ArcadeGreenTop = "#BFF7FF",
			ArcadeGreenBottom = "#3FC6D9",
			ArcadeGreenBand = "#2A97A8",
			ArcadeGreenBandLine = "#E2FCFF",
			ArcadeCardGreenTop = "#5FD6E0",
			ArcadeCardGreenBottom = "#1E8C99",
		},
		deuteranopia = {
			MintGreen = "#3DA5FF",
			ArcadeGreenTop = "#BFF7FF",
			ArcadeGreenBottom = "#3FC6D9",
			ArcadeGreenBand = "#2A97A8",
			ArcadeGreenBandLine = "#E2FCFF",
			ArcadeCardGreenTop = "#5FD6E0",
			ArcadeCardGreenBottom = "#1E8C99",
		},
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
