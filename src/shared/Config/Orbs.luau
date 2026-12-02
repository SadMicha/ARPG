--!strict
-- Orbs (10 §3): crafting currency that drops in zones and is used at the Forge (Craft tab, from
-- L13, unlock id "orbs"). Not the green Health orb (Protocol OrbDropped/OrbTaken): that one heals.
-- Logic/Craft applies an orb to an item; LootService drops them; InventoryService.craft spends them.
-- Zero requires.

export type OrbDef = {
	key: string,
	name: string,
	does: string, -- one line for the Craft tab (≤ 6 words)
	colorHex: string,
	icon: string, -- AssetIds.Icons key (falls back to a tinted circle)
}

local Orbs = {
	UnlockId = "orbs",

	-- Display and craft order. Keys are save keys (profile.orbs[key]); append-only.
	List = {
		{
			key = "swirl",
			name = "Swirl Orb",
			does = "New random extra stats",
			colorHex = "#B57BFF",
			icon = "OrbSwirl",
		},
		{
			key = "prism",
			name = "Prism Orb",
			does = "New random numbers",
			colorHex = "#7FE7FF",
			icon = "OrbPrism",
		},
		{
			key = "bloom",
			name = "Bloom Orb",
			does = "One rarity up, one more stat",
			colorHex = "#6EE08A",
			icon = "OrbBloom",
		},
		{
			key = "star",
			name = "Star Orb",
			does = "Weakest stat becomes perfect",
			colorHex = "#FFD34D",
			icon = "OrbStar",
		},
	} :: { OrbDef },

	-- Drop weights per orb key (same order as List): Swirl common, Star rare.
	Weights = { 55, 25, 15, 5 },

	-- Per loot source (Config/Loot.Sources keys): chance of a drop, then how many orbs.
	Drops = {
		normal = { chance = 0.03, min = 1, max = 1 },
		elite = { chance = 0.4, min = 1, max = 1 },
		chest = { chance = 1, min = 1, max = 2 },
		miniboss = { chance = 1, min = 2, max = 3 },
		boss = { chance = 1, min = 3, max = 4 },
		keeper = { chance = 1, min = 3, max = 4 },
	} :: { [string]: { chance: number, min: number, max: number } },

	MaxStack = 9999, -- per orb key; drops past it are lost (never reached by honest play)
	HubOnly = true, -- Intent Craft only in the hub, near the Forge (like Upgrade)
}

return Orbs
