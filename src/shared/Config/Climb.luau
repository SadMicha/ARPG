--!strict
-- Prism Climb (04 §8) [v3]: "After the story, climb numbered floors that get harder and drop better
-- loot." Floors 1-10, one Twist per climb from Floor 4, a Crack Keeper on top, a leaderboard.
-- Logic/ClimbScaling (numbers per floor, the RoomPlan view), Logic/Twists (the one rule change) and
-- Logic/Leaderboard (score + minimum clear times) read this. Zero requires, plain numbers.

local Climb = {
	ZoneId = "climb", -- PartyHandoff.zoneId of a climb run (the floor rides in handoff.floor)
	UnlockId = "climb", -- Progression.StoryUnlocks key, Unlock event id, Map crack pin
	UnlockBoss = "queenClatterclaw", -- beating her opens the crack (04 §8.1)
	LumiLine = "The crack is open. Climb!",

	MinFloor = 1,
	MaxFloor = 10, -- +5 per season after launch
	-- Enemy Health and damage × (1 + PerFloor × (Floor − 1)) on top of BaseLevel (Floor 10 ≈ ×2.35).
	PerFloor = 0.15,
	BaseLevel = 25, -- zone level of every climb room (the launch cap)
	RecommendedPowerFloor1 = 1150,
	RecommendedPowerPerFloor = 60, -- ⚡ recommended rises per floor (Map ✓ / !)

	-- A climb (04 §8.2): crack entrance -> 4 dense rooms -> Crack Keeper -> loot fountain -> Hub /
	-- Next Floor. Rooms reuse a launch biome's layouts (picked per climb), more Elites.
	Biomes = { "Glimmerwood", "Coralcrest" }, -- Config module names (same shape)
	Keepers = { Glimmerwood = "keeperThornhorn", Coralcrest = "keeperClatterclaw" },
	KeeperEnrageSeconds = 180, -- "gets faster after 3 min" (Enemies[*].enrage)
	-- Overrides on top of the chosen biome's Run (Logic/ClimbScaling.planSource). No bonus room.
	Run = {
		sequence = { "fight", "elite", "fight", "elite", "arena" },
		bonusChance = 0,
		wavesPerFightRoom = { 3, 3 },
		eliteCount = { 2, 2 },
	},
	DensityMult = 1.3, -- fight-room packs × this ("dense rooms"), still capped by Budgets.MaxActiveEnemies

	-- Twists (04 §8.4): exactly one per climb from TwistFromFloor, a big icon + <= 4 words before
	-- entering. No stacking. The pick is deterministic from the run seed (Logic/Twists.pick).
	TwistFromFloor = 4,
	TwistOrder = { "bigOnes", "zoomies", "popcorn" },
	Twists = {
		bigOnes = {
			id = "bigOnes",
			name = "Big Ones",
			icon = "TwistBigOnes",
			enemyCountMult = 0.6, -- fewer enemies ...
			enemyHpMult = 1.8, -- ... but all big and tough
			enemyScale = 1.3,
			speedMult = 1,
			popOnDeath = false,
			lootBonus = 0.15,
		},
		zoomies = {
			id = "zoomies",
			name = "Zoomies",
			icon = "TwistZoomies",
			enemyCountMult = 1,
			enemyHpMult = 1,
			enemyScale = 1,
			speedMult = 1.25, -- everything, you too
			popOnDeath = false,
			lootBonus = 0.10,
		},
		popcorn = {
			id = "popcorn",
			name = "Popcorn",
			icon = "TwistPopcorn",
			enemyCountMult = 1,
			enemyHpMult = 1,
			enemyScale = 1,
			speedMult = 1,
			popOnDeath = true,
			lootBonus = 0.15,
		},
	},
	-- Popcorn's death pop: a small red circle where an enemy died, a normal telegraph (01 §11).
	Popcorn = { radius = 3.5, telegraph = 0.6, damage = 20 }, -- damage scales like enemy damage

	-- Loot (03 §5): item level 25; 4 items + 1 per 2 Floors; Legendary 10% + 1% per Floor.
	Loot = {
		itemLevel = 25,
		baseItems = 4,
		floorsPerExtraItem = 2,
		legendaryBase = 0.10,
		legendaryPerFloor = 0.01,
		source = "keeper", -- Config/Loot.Sources key (guarantees a Rare)
	},

	-- One-time cosmetics on the first clear of these Floors (04 §8.3). Config/Shop.Cosmetics ids.
	Milestones = { [5] = "frameClimber", [10] = "titleClimber" },

	-- Leaderboard (04 §8.5, 06 §19.3): one OrderedDataStore keyed by player; best Floor cleared,
	-- tie-break by clear time. A clear counts only above MinClearSeconds[floor] with no AFK trigger.
	MinClearSeconds = {
		[1] = 150,
		[2] = 155,
		[3] = 160,
		[4] = 165,
		[5] = 170,
		[6] = 175,
		[7] = 180,
		[8] = 185,
		[9] = 190,
		[10] = 195,
	},
	Leaderboard = {
		storeFormat = "ClimbBoard_S%d", -- string.format(storeFormat, Season)
		season = 0, -- before Season 1: never resets
		top = 100,
		topCacheSeconds = 60,
		friendsMax = 20, -- online friends on this server or party members only
		friendsCacheSeconds = 300,
		maxSeconds = 99999, -- clear times are clamped to this before encoding (Logic/Leaderboard)
		writeRetries = 3,
	},
}

return Climb
