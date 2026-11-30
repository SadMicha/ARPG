--!strict
-- Shop and cosmetics (07 §4) [v3]: "Robux buys looks, storage and a thank-you. It never buys
-- strength or chance." Opens at L15 at the Shop station; never prompts on its own, never inside a
-- zone, Prism Climb or a boss. Every purchase shows exactly what you get (preview on your hero).
-- ShopService grants through Logic/ShopGrant (idempotent receipts; refuses anything that is not a
-- look, a Stash tab or the Supporter pass). Zero requires.
--
-- Ids: passId / productId 0 = "not created yet". ShopService then hides the Robux button (the item
-- still lists, greyed, so the catalog can be checked in Studio) and never calls MarketplaceService.

local Shop = {
	UnlockId = "shop", -- Progression ladder (L15)
	MaxReceiptIds = 50, -- purchases.receiptIds keeps this many PurchaseIds (oldest dropped first)
	PremiumPerk = "nameplatePremium", -- free for Roblox Premium members (07 §4.3), no gameplay perk
	HubOnly = true, -- buying and equipping happen at the Shop station / Hero station, never in a run
	-- Never sold (07 §4.4). Logic/ShopGrant.isSafe and tests/specs/BetaConfig refuse any Shop item that
	-- carries one of these as a key, so a data typo can never sell strength.
	Forbidden = {
		"power",
		"gold",
		"xp",
		"items",
		"item",
		"dropRate",
		"legendary",
		"sparks",
		"revive",
		"floor",
		"goals",
		"steps",
		"hero",
		"heroes",
		"random",
		"stats",
	},
	-- The only keys a Shop item may have (ShopGrant.isSafe). Gold prices live in `priceGold`.
	AllowedKeys = {
		"id",
		"kind",
		"name",
		"robux",
		"priceGold",
		"passId",
		"productId",
		"cosmetics",
		"max",
		"order",
	},
	Kinds = { "pass", "stashTab", "cosmetic" },

	-- Everything a player can wear. category = cosmetics.equipped key (one per category).
	-- source: where it comes from (only "shop" ones are for sale).
	Cosmetics = {
		-- Shop (6-9 fixed cosmetics at launch: 3 skins, 2 glows, 2 emotes)
		skinBrannSunforged = {
			id = "skinBrannSunforged",
			name = "Sunforged Brann",
			category = "skin:brann",
			source = "shop",
			icon = "CosSkinBrann",
			colorHex = "#E8B84A",
		},
		skinMoxClockwork = {
			id = "skinMoxClockwork",
			name = "Clockwork Mox",
			category = "skin:mox",
			source = "shop",
			icon = "CosSkinMox",
			colorHex = "#B08A5A",
		},
		skinVelaNightsky = {
			id = "skinVelaNightsky",
			name = "Nightsky Vela",
			category = "skin:vela",
			source = "shop",
			icon = "CosSkinVela",
			colorHex = "#3A3F66",
		},
		glowStarlight = {
			id = "glowStarlight",
			name = "Starlight Glow",
			category = "glow",
			source = "shop",
			icon = "CosGlowStarlight",
			colorHex = "#F2FDFF",
		},
		glowSeafoam = {
			id = "glowSeafoam",
			name = "Seafoam Glow",
			category = "glow",
			source = "shop",
			icon = "CosGlowSeafoam",
			colorHex = "#9FE8DA",
		},
		emoteWave = { id = "emoteWave", name = "Big Wave", category = "emote", source = "shop", icon = "CosEmoteWave" },
		emoteSpin = {
			id = "emoteSpin",
			name = "Happy Spin",
			category = "emote",
			source = "shop",
			icon = "CosEmoteSpin",
		},
		-- Welcome Gifts (07 §2.3)
		nameplateFreshHero = {
			id = "nameplateFreshHero",
			name = "Fresh Hero",
			category = "nameplate",
			source = "gift",
			icon = "CosNameplate",
			colorHex = "#DDEBFF",
		},
		glowSunbeam = {
			id = "glowSunbeam",
			name = "Sunbeam Glow",
			category = "glow",
			source = "gift",
			icon = "CosGlowSunbeam",
			colorHex = "#FFF4D6",
		},
		backLumenKite = {
			id = "backLumenKite",
			name = "Lumen Kite",
			category = "back",
			source = "gift",
			icon = "CosKite",
		},
		titleLightbringer = {
			id = "titleLightbringer",
			name = "Lightbringer",
			category = "title",
			source = "gift",
			icon = "CosTitle",
		},
		-- Prism Climb milestones (04 §8.3)
		frameClimber = {
			id = "frameClimber",
			name = "Climber Frame",
			category = "frame",
			source = "climb",
			icon = "CosFrame",
			colorHex = "#5B3FA8",
		},
		titleClimber = {
			id = "titleClimber",
			name = "Climber",
			category = "title",
			source = "climb",
			icon = "CosTitle",
		},
		-- Supporter of the Light pass
		nameplateSupporter = {
			id = "nameplateSupporter",
			name = "Supporter Frame",
			category = "nameplate",
			source = "pass",
			icon = "CosNameplate",
			colorHex = "#F6D77A",
		},
		titleSupporter = {
			id = "titleSupporter",
			name = "Supporter",
			category = "title",
			source = "pass",
			icon = "CosTitle",
		},
		followerLumenSprite = {
			id = "followerLumenSprite",
			name = "Lumen Sprite",
			category = "follower",
			source = "pass",
			icon = "CosSprite",
			colorHex = "#DDEBFF",
		},
		spotlightGold = {
			id = "spotlightGold",
			name = "Gold Spotlight",
			category = "spotlight",
			source = "pass",
			icon = "CosSpotlight",
			colorHex = "#F6D77A",
		},
		-- Beta and Premium nameplates, the level-cap badge
		nameplateFounder = {
			id = "nameplateFounder",
			name = "Founder",
			category = "nameplate",
			source = "beta",
			icon = "CosNameplate",
			colorHex = "#C9A9E8",
		},
		nameplatePremium = {
			id = "nameplatePremium",
			name = "Premium Frame",
			category = "nameplate",
			source = "premium",
			icon = "CosNameplate",
			colorHex = "#DDEBFF",
		},
		badgeHero = { id = "badgeHero", name = "Hero Badge", category = "badge", source = "level", icon = "CosBadge" },
	},

	-- The catalog (07 §4.3). order = listing order: earnable (Gold) looks first (07 §4.5).
	Items = {
		glowSeafoam = {
			id = "glowSeafoam",
			kind = "cosmetic",
			name = "Seafoam Glow",
			priceGold = 4000,
			order = 1,
			cosmetics = { "glowSeafoam" },
		},
		emoteSpin = {
			id = "emoteSpin",
			kind = "cosmetic",
			name = "Happy Spin",
			priceGold = 2500,
			order = 2,
			cosmetics = { "emoteSpin" },
		},
		supporter = {
			id = "supporter",
			kind = "pass", -- Game Pass: UserOwnsGamePassAsync on join + PromptGamePassPurchaseFinished
			name = "Supporter of the Light",
			robux = 199,
			passId = 0,
			order = 3,
			cosmetics = { "nameplateSupporter", "titleSupporter", "followerLumenSprite", "spotlightGold" },
		},
		stashTab = {
			id = "stashTab",
			kind = "stashTab", -- Developer Product: +1 Stash tab (Items.StashTabSize slots), stacks to max
			name = "Extra Stash Tab",
			robux = 99,
			productId = 0,
			max = 4, -- = Items.MaxBoughtStashTabs
			order = 4,
		},
		skinBrannSunforged = {
			id = "skinBrannSunforged",
			kind = "cosmetic",
			name = "Sunforged Brann",
			robux = 299,
			productId = 0,
			order = 5,
			cosmetics = { "skinBrannSunforged" },
		},
		skinMoxClockwork = {
			id = "skinMoxClockwork",
			kind = "cosmetic",
			name = "Clockwork Mox",
			robux = 249,
			productId = 0,
			order = 6,
			cosmetics = { "skinMoxClockwork" },
		},
		skinVelaNightsky = {
			id = "skinVelaNightsky",
			kind = "cosmetic",
			name = "Nightsky Vela",
			robux = 349,
			productId = 0,
			order = 7,
			cosmetics = { "skinVelaNightsky" },
		},
		glowStarlight = {
			id = "glowStarlight",
			kind = "cosmetic",
			name = "Starlight Glow",
			robux = 79,
			productId = 0,
			order = 8,
			cosmetics = { "glowStarlight" },
		},
		emoteWave = {
			id = "emoteWave",
			kind = "cosmetic",
			name = "Big Wave",
			robux = 49,
			productId = 0,
			order = 9,
			cosmetics = { "emoteWave" },
		},
	},
	MaxRobux = 399, -- no single item above this (07 §4.3)
}

return Shop
