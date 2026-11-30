--!strict
-- XP curve (02 §4.2) and the master unlock ladder (05 §3 is the master copy; this is the code
-- copy, checked by tests/specs/ConfigIntegrity). Zero requires.

local Progression = {
	-- XP(L) = round_to_10(coef × L^exponent + add) to go from L to L+1.
	XpCurve = { coef = 60, exponent = 2.2, add = 100 },
	MaxLevel = 25, -- launch cap
	MvpMaxLevel = 6, -- the MVP content ends at L6 (prologue boss)
	PowerPerLevel = 10, -- Hero Power = 10 × level + item Power

	-- Expected XP to reach each level (02 §4.2 table), used by tests to pin the curve.
	ExpectedXpForLevel = { [2] = 160, [4] = 770, [6] = 2170, [8] = 4440, [10] = 7640, [25] = 65360 },

	-- XP modifiers (02 §4.2); party is post-MVP.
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
			quiet = { "heroStation", "stash" },
			toast = "Your Super is ready!",
		},
		{ level = 7, system = { "party" }, quiet = {}, toast = "Play with friends here!" },
		{ level = 8, system = { "sparks" }, quiet = {}, toast = "Pick one upgrade!" },
		{ level = 9, system = { "forge" }, quiet = { "sellJunk" }, toast = "Forge unlocked! Make gear stronger." },
		{ level = 10, system = { "dailyGoals" }, quiet = {}, toast = "Daily Goals unlocked!" },
		{ level = 11, system = { "welcomeGifts" }, quiet = {}, toast = "A gift for you!" },
		{ level = 12, system = { "seasonBar" }, quiet = {} },
		{ level = 15, system = { "shop" }, quiet = {}, toast = "Shop unlocked!" },
		{ level = 16, system = {}, quiet = { "specialSpark" }, toast = "Make your Special stronger!" },
		{ level = 20, system = {}, quiet = { "stashTab3" } },
	},

	-- Auto-sell notice text (shown once at L5).
	AutoSellNotice = "Weak items turn into Gold by themselves.",
}

return Progression
