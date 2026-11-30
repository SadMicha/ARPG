--!strict
-- Welcome Gifts (07 §2.3, GDD 3.1) [v3]: "Come back each day of your first week for a free gift; you
-- can already see tomorrow's." A gift box on the hub HUD from L11; one tap opens it. 7 gifts counted
-- by days PLAYED (UTC days with a claim), never calendar days: skipping a day just pauses it. No
-- timers, no push, no streaks. Logic/WelcomeGifts does the day math. Zero requires.

-- Same shape as Types.WelcomeGiftDef (Config stays require-free).
type Gift = { kind: string, amount: number?, rarity: number?, ids: { string }?, icon: string }

local Gifts: { Gift } = {
	{ kind = "gold", amount = 500, icon = "GiftGold" },
	{ kind = "cosmetic", ids = { "nameplateFreshHero" }, icon = "CosNameplate" },
	{ kind = "item", rarity = 3, icon = "GiftItem" },
	{ kind = "gold", amount = 1500, icon = "GiftGold" },
	{ kind = "cosmetic", ids = { "glowSunbeam" }, icon = "CosGlowSunbeam" },
	{ kind = "item", rarity = 3, icon = "GiftItem" },
	{ kind = "cosmetic", ids = { "backLumenKite", "titleLightbringer" }, icon = "CosKite" },
}

local WelcomeGifts = {
	UnlockId = "welcomeGifts", -- Progression ladder (L11)
	Days = 7, -- after the 7th gift the box goes away for good
	SecondsPerDay = 86400, -- UTC days: day number = floor(os.time() / SecondsPerDay)
	TomorrowText = "Tomorrow!", -- under the silhouette of the next gift
	DoneText = "See you tomorrow!",

	-- Index = play day. kind: "gold" (amount) | "item" (guaranteed rarity for the weakest slot, at the
	-- hero's level) | "cosmetic" (Config/Shop.Cosmetics ids).
	Gifts = Gifts,
}

return WelcomeGifts
