--!strict
-- Gear (03 §1-§3, §6, §7). Item.b is an index into Bases, saved in profiles:
-- APPEND ONLY, never reorder or delete a base. Zero requires.
--
-- Stat values are stored as whole numbers; Crit/Cooldown/MoveSpeed are percents (6 = 6%).
-- value = base × (1 + StatPerItemLevel × itemLevel) × roll(RollMin..RollMax).

type Base = { name: string, slot: string, weaponType: string?, look: string }

-- APPEND ONLY (see Items.Bases below).
local Bases: { Base } = {
	{ name = "Driftwood Mallet", slot = "Weapon", weaponType = "hammer", look = "mallet" }, -- 1 starter
	{ name = "Sunsteel Hammer", slot = "Weapon", weaponType = "hammer", look = "hammer" }, -- 2 first drop
	{ name = "Coral Crusher", slot = "Weapon", weaponType = "hammer", look = "hammer" }, -- 3
	{ name = "Tidestone Maul", slot = "Weapon", weaponType = "hammer", look = "maul" }, -- 4
	{ name = "Shell Cap", slot = "Helmet", look = "cap" }, -- 5
	{ name = "Brass Helm", slot = "Helmet", look = "helm" }, -- 6
	{ name = "Sailcloth Vest", slot = "Armor", look = "vest" }, -- 7
	{ name = "Barnacle Plate", slot = "Armor", look = "plate" }, -- 8
	{ name = "Rope Wraps", slot = "Gloves", look = "wraps" }, -- 9
	{ name = "Crabclaw Gauntlets", slot = "Gloves", look = "gauntlets" }, -- 10
	{ name = "Sandy Sandals", slot = "Boots", look = "sandals" }, -- 11
	{ name = "Tidewalker Boots", slot = "Boots", look = "boots" }, -- 12
	{ name = "Seaglass Charm", slot = "Charm", look = "gem" }, -- 13
	{ name = "Sunshard Charm", slot = "Charm", look = "gem" }, -- 14
	-- Alpha: Mox wrenches and Glimmerwood gear
	{ name = "Tin Wrench", slot = "Weapon", weaponType = "wrench", look = "wrench" }, -- 15 Mox starter
	{ name = "Glowbolt Wrench", slot = "Weapon", weaponType = "wrench", look = "wrench" }, -- 16 Mox first drop
	{ name = "Copperlight Spanner", slot = "Weapon", weaponType = "wrench", look = "spanner" }, -- 17
	{ name = "Mossbark Hammer", slot = "Weapon", weaponType = "hammer", look = "hammer" }, -- 18
	{ name = "Acorn Cap", slot = "Helmet", look = "cap" }, -- 19
	{ name = "Barkweave Vest", slot = "Armor", look = "vest" }, -- 20
	{ name = "Vine Wraps", slot = "Gloves", look = "wraps" }, -- 21
	{ name = "Mossy Treads", slot = "Boots", look = "boots" }, -- 22
	{ name = "Lantern Charm", slot = "Charm", look = "gem" }, -- 23
	-- Beta: Vela crossbows and Coralcrest Shores gear
	{ name = "Twig Crossbow", slot = "Weapon", weaponType = "crossbow", look = "crossbow" }, -- 24 Vela starter
	{ name = "Starglass Crossbow", slot = "Weapon", weaponType = "crossbow", look = "crossbow" }, -- 25 Vela first drop
	{ name = "Tidecaller Crossbow", slot = "Weapon", weaponType = "crossbow", look = "crossbow" }, -- 26
	{ name = "Pearlshell Hammer", slot = "Weapon", weaponType = "hammer", look = "hammer" }, -- 27
	{ name = "Coralspark Wrench", slot = "Weapon", weaponType = "wrench", look = "wrench" }, -- 28
	{ name = "Conch Helm", slot = "Helmet", look = "helm" }, -- 29
	{ name = "Scallop Plate", slot = "Armor", look = "plate" }, -- 30
	{ name = "Kelp Grips", slot = "Gloves", look = "wraps" }, -- 31
	{ name = "Surfstep Sandals", slot = "Boots", look = "sandals" }, -- 32
	{ name = "Pearl Charm", slot = "Charm", look = "gem" }, -- 33
}

local Items = {
	-- Slot order is also the Bag sort order and the paper-doll order.
	Slots = { "Weapon", "Helmet", "Armor", "Gloves", "Boots", "Charm" },

	-- Slots unlock quietly while levelling (03 §1, 05 §3). Drops only roll unlocked slots.
	SlotUnlockLevel = { Weapon = 1, Armor = 1, Helmet = 2, Boots = 3, Gloves = 4, Charm = 5 },

	Rarities = {
		{ key = "Common", name = "Common", colorKey = "Common", marker = "plain", lines = 1 },
		{ key = "Magic", name = "Magic", colorKey = "Magic", marker = "dot", lines = 2 },
		{ key = "Rare", name = "Rare", colorKey = "Rare", marker = "dots", lines = 3 },
		{ key = "Legendary", name = "Legendary", colorKey = "Legendary", marker = "star", lines = 3 },
	},
	LinesByRarity = { 1, 2, 3, 3 },

	-- Index = Protocol.Stat.
	Stats = {
		{ key = "Damage", name = "Damage", base = 30, percent = false, format = "+%d Damage" },
		{ key = "Health", name = "Health", base = 80, percent = false, format = "+%d Health" },
		{ key = "Crit", name = "Crit Chance", base = 3, percent = true, capPct = 50, format = "+%d%% Crit Chance" },
		{ key = "Cooldown", name = "Cooldown", base = 4, percent = true, capPct = 40, format = "-%d%% Cooldown" },
		{ key = "MoveSpeed", name = "Move Speed", base = 4, percent = true, capPct = 30, format = "+%d%% Move Speed" },
	},
	StatPerItemLevel = 0.12,
	RollMin = 0.8,
	RollMax = 1.2,

	-- Main stat per slot (always the first line). 0 = Charm: any of CharmMainStats.
	MainStat = { Weapon = 1, Gloves = 1, Helmet = 2, Armor = 2, Boots = 2, Charm = 0 },
	CharmMainStats = { 1, 2, 3, 4 },
	-- Extra lines allowed per slot. Move Speed only on Boots and Charm.
	ExtraStats = {
		Weapon = { 1, 2, 3, 4 },
		Helmet = { 1, 2, 3, 4 },
		Armor = { 1, 2, 3, 4 },
		Gloves = { 1, 2, 3, 4 },
		Boots = { 1, 2, 3, 4, 5 },
		Charm = { 1, 2, 3, 4, 5 },
	},

	-- Power (03 §3): Power per stat point, index = Protocol.Stat.
	PowerWeights = { 1, 0.35, 6, 4, 3 },
	LegendaryPowerBonus = 0.15,
	HeroPowerPerLevel = 10,

	-- Containers (03 §6)
	BagSize = 30,
	StashSize = 60, -- = StashBaseTabs × StashTabSize; bought/free tabs add StashTabSize each (Beta)
	StashTabSize = 30,
	StashBaseTabs = 2,
	FreeStashTabLevel = 20, -- ladder "stashTab3"
	MaxBoughtStashTabs = 4, -- = Config/Shop.Items.stashTab.max
	-- [v3] Stash size = (StashBaseTabs + free tab + bought tabs) × StashTabSize (Logic/ShopGrant.stashTabs)

	-- [v3] Equip Best (GDD 3.1): one Bag button wears the highest-Power item per slot for the active
	-- hero (Logic/EquipBest). Shown only after the first manual equip; never swaps out a worn Legendary.
	EquipBest = {
		showAfter = "equipTaught", -- tutorial flag that reveals the button
		keepLegendary = true,
		minDelta = 1, -- an item must be at least this much more Power than the worn one
	},
	StashHubOnly = true, -- StashMove only in the hub, within AntiCheat.StationRange of the Stash
	GroundLootLifetime = 90,
	PickupRange = 12, -- tap a label: server distance check
	WalkOverPickupRadius = 3, -- walking over loot picks it up (server proximity check)

	-- Selling (03 §7): price = SellPrice[rarity] × item level.
	SellPrice = { 1, 3, 10, 40 },

	-- Weapon type per hero for smart loot (03 §1).
	WeaponTypeByHero = { brann = "hammer", vela = "crossbow", mox = "wrench" },

	-- APPEND ONLY. weaponType only on weapons.
	Bases = Bases,
}

return Items
