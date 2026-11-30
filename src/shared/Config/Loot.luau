--!strict
-- Drop tables (03 §2, §5), Legendary rules and the scripted prologue drops (05 §2, 06 §20.11).
-- Zero requires.

local Loot = {
	-- Gear rarity shares in normal zones: Common / Magic / Rare / Legendary.
	RarityWeights = { 70, 22, 7.5, 0.5 },

	-- Sources keyed by Config/Enemies[*].drop (plus "chest").
	Sources = {
		normal = { itemChance = 0.08, minItems = 1, maxItems = 1, minRarity = 1, goldChance = 0.6, gold = "small" },
		elite = { itemChance = 1, minItems = 1, maxItems = 2, minRarity = 2, goldChance = 1, gold = "medium" },
		chest = {
			itemChance = 1,
			minItems = 2,
			maxItems = 2,
			minRarity = 1,
			guaranteeRarity = 2,
			goldChance = 1,
			gold = "medium",
		},
		miniboss = {
			itemChance = 1,
			minItems = 3,
			maxItems = 3,
			minRarity = 1,
			guaranteeRarity = 2,
			goldChance = 1,
			gold = "big",
		},
		boss = {
			itemChance = 1,
			minItems = 4,
			maxItems = 4,
			minRarity = 1,
			guaranteeRarity = 3,
			goldChance = 1,
			gold = "big",
		},
		-- [v3] Prism Climb Crack Keeper: 4 items + 1 per 2 Floors (Config/Climb.Loot, Logic/ClimbScaling)
		keeper = {
			itemChance = 1,
			minItems = 4,
			maxItems = 4,
			minRarity = 1,
			guaranteeRarity = 3,
			goldChance = 1,
			gold = "big",
		},
	},

	-- Prologue: a little more loot so the first minutes feel like a piñata.
	PrologueNormalItemChance = 0.12,

	BossLegendaryChance = 0.10,
	BadLuckPityAt = 8, -- empty boss kills before a guaranteed Legendary (world.badLuckMeter)
	LegendariesEnabled = true, -- Alpha: Config/Legendaries powers are live
	-- Which kills count as "boss kills" for the meter and the 10% roll. Mini-bosses do not.
	BossSources = { boss = true, keeper = true }, -- [v3] Crack Keepers count too
	-- The first Old Thornhorn kill guarantees a Legendary while world.legendariesFound == 0.
	FirstLegendaryBoss = "thornhorn",
	-- A normal-roll Legendary (0.5% weight) outside a boss: still gets a power from the pool.
	LegendaryFromAnySource = true,
	LegendarySaveSoon = true, -- DataService.markDirty("legendary") on every Legendary

	-- Gold piles: base + perLevel × zone level, ± Jitter.
	Gold = {
		small = { base = 3, perLevel = 2 },
		medium = { base = 10, perLevel = 6 },
		big = { base = 40, perLevel = 20 },
	},
	GoldJitter = 0.25,

	-- Pop arc (03 §5): items land within this many studs of the kill.
	ScatterRadius = 6,
	PopSeconds = 0.4, -- walk-over pickup waits for the item to land

	-- Ground loot on the server (LootService).
	WalkOverHz = 5, -- walk-over pickup + expiry loop
	MaxGroundPerPlayer = 60, -- safety cap; the oldest normal drop expires first

	-- [v3] Loot Sweep (GDD 3.1, Logic/LootSweep): when a room is clear, every item that dropped for
	-- you in that room and still lies there flies into your Bag (junk still auto-sells). Bag full:
	-- the item stays on the ground with the "Bag full" bubble. Never in the prologue before the
	-- first equip beat (tutorial.equipTaught), never another player's loot.
	Sweep = {
		enabled = true, -- LiveConfig kill switch "lootSweep" and the player setting can turn it off
		delayAfterClear = 0.6, -- seconds after the room-clear moment, so the last kill's loot lands
		flySeconds = 0.5, -- client flight to the Bag icon
		needsTutorialFlag = "equipTaught",
		bagFullBubble = "Bag full",
	},

	-- Scripted prologue drops. Each sets tutorial.scriptedLootGranted[key] so a rejoin never
	-- re-rolls it. `stats` fixed = exact lines; otherwise rolled at `rarity`/`itemLevel`.
	Scripted = {
		-- The 3rd crab of room 1: blue weapon whose label shows ▲ +40 against the starter.
		firstWeapon = {
			key = "firstWeapon",
			base = 2, -- Sunsteel Hammer (Brann); other heroes use baseByHero
			baseByHero = { brann = 2, mox = 16, vela = 25 }, -- Glowbolt Wrench, Starglass Crossbow
			rarity = 2,
			itemLevel = 1,
			stats = { { 1, 36 }, { 4, 6 } }, -- 36 Damage + 6% Cooldown = 60 Power (starter = 20)
		},
		-- The Elite Brute at the end of room 2: a guaranteed Rare in a random unlocked slot.
		eliteRare = { key = "eliteRare", rarity = 3, itemLevel = 4 },
		-- Old Crackshell: one guaranteed Rare for the weakest equipped slot ...
		bossRare = { key = "bossRare", rarity = 3, itemLevel = 5, weakestSlot = true },
		-- ... plus a shower of 4-6 rolled items.
		bossShower = { key = "bossShower", minItems = 4, maxItems = 6, itemLevel = 5, minRarity = 1 },
	},
}

return Loot
