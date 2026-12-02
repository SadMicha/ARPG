--!strict
-- XP curve (02 §4.2) and the master unlock ladder (05 §3 is the master copy; this is the code
-- copy, checked by tests/specs/ConfigIntegrity). Zero requires.

local Progression = {
	-- XP(L) = round_to_10(coef × L^exponent + add) to go from L to L+1.
	XpCurve = { coef = 60, exponent = 2.2, add = 100 },
	MaxLevel = 25, -- launch cap
	MvpMaxLevel = 6, -- the MVP content ends at L6 (prologue boss)
	AlphaMaxLevel = 16, -- Alpha content: Glimmerwood (biome cap 16); XP still works up to MaxLevel
	BetaMaxLevel = 25, -- [v3] Beta = launch content: Coralcrest Shores (biome cap 25), the full ladder
	-- After the cap (02 §4.1): XP keeps filling the bar; each full bar (XP(MaxLevel)) gives a Gold
	-- Cache (Config/Loot.Gold key). No extra power.
	CapGoldCache = "big",
	PowerPerLevel = 10, -- Hero Power = 10 × level + item Power

	-- Expected XP to reach each level (02 §4.2 table), used by tests to pin the curve.
	ExpectedXpForLevel = { [2] = 160, [4] = 770, [6] = 2170, [8] = 4440, [10] = 7640, [25] = 65360 },

	-- XP modifiers (02 §4.2), shown as icons on the XP bar: party (two heads) and catch-up (×2).
	PartyXpPerMember = 0.1,
	PartyXpMax = 0.3,
	PartyXpRadius = 60,
	CatchUpLevels = 5,
	CatchUpMult = 2,

	-- Unlock ids are plain strings used by ProgressionService.isUnlocked and the client.
	-- `system` = the one new thing (toast + glow); `quiet` = no prompt. `toast` <= 8 words.
	UnlockLadder = {
		{
			level = 1,
			system = { "attack", "dodge", "pickup", "equip", "bag" },
			quiet = { "slot:Weapon", "slot:Armor", "gold" },
		},
		{ level = 2, system = { "skill1" }, quiet = { "slot:Helmet" }, toast = "New skill! Tap the glowing button." },
		{ level = 3, system = {}, quiet = { "slot:Boots", "damageNumbers", "healthOrbs" } },
		{ level = 4, system = { "skill2" }, quiet = { "slot:Gloves" }, toast = "New skill unlocked!" },
		{ level = 5, system = {}, quiet = { "slot:Charm", "autoSellNotice", "elites" } },
		{
			level = 6,
			system = { "super", "hub", "map" },
			quiet = { "heroStation", "stash", "secondHero" },
			toast = "Your Super is ready!",
		},
		{
			level = 7,
			system = { "party" },
			quiet = { "playWithFriends", "partyTile" },
			toast = "Play with friends here!",
		},
		{ level = 8, system = { "sparks" }, quiet = { "spark:attack" }, toast = "Pick one upgrade!" },
		{
			level = 9,
			system = { "forge" },
			quiet = { "sellJunk", "sell" },
			toast = "Forge unlocked! Make gear stronger.",
		},
		{ level = 10, system = { "dailyGoals" }, quiet = {}, toast = "Daily Goals unlocked!" },
		{ level = 11, system = { "welcomeGifts" }, quiet = {}, toast = "A gift for you!" },
		{ level = 12, system = { "seasonBar" }, quiet = {} },
		-- L13+ Spark cards reuse the L8 card: not new systems (05 §3).
		{ level = 13, system = { "orbs" }, quiet = { "spark:skill1" }, toast = "Orbs! Craft gear at the Forge." },
		{ level = 15, system = { "shop" }, quiet = { "shopTile" }, toast = "Shop unlocked!" },
		{
			level = 16,
			system = {},
			quiet = { "specialSpark", "spark:special" },
			toast = "Make your Special stronger!",
		},
		{ level = 19, system = {}, quiet = { "spark:skill2" } },
		{ level = 20, system = {}, quiet = { "stashTab3" } },
		{ level = 22, system = {}, quiet = { "spark:super" } },
		{ level = 25, system = {}, quiet = { "heroBadge" } }, -- [v3] cap: Hero Badge cosmetic (no power)
	},

	-- [v3] Unlocks that come from the story, not a level (05 §3 "Story complete"). The server sets
	-- them when the boss falls (ClientState mirrors them from StateEvent Unlock { id }).
	StoryUnlocks = {
		climb = { boss = "queenClatterclaw", toast = "The crack is open. Climb!" }, -- Prism Climb on the Map
	},
	-- [v3] Ladder cosmetics: level -> Config/Shop.Cosmetics id granted once (ProgressionService).
	LevelCosmetics = { [25] = "badgeHero" },

	-- Ladder systems that exist only as a reserved slot right now: no toast, no glow (ProgressionService
	-- still records the level). Welcome Gifts arrive in Beta, the Season bar with Season 1.
	-- [v3] Beta: Welcome Gifts are live; the Season bar waits for Season 1.
	NotYetLive = { seasonBar = true },
	-- Unlocked but still a dim placeholder. [v3] Beta: none (the Shop is built).
	Placeholder = {},

	-- Auto-sell notice text (shown once at L5).
	AutoSellNotice = "Weak items turn into Gold by themselves.",
}

return Progression
