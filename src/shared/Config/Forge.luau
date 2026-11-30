--!strict
-- The Forge (03 §7): one Upgrade button + Sell. Spend Gold to make an item stronger.
-- Upgrade: item level + 1 (every stat value grows by the item-level formula, lines and Legendary
-- power stay), up to the active hero's level, for UpgradeCostPerItemLevel × current item level Gold.
-- The first Upgrade on an account is free. Logic/Forge does the math. Zero requires.

local Forge = {
	UpgradeCostPerItemLevel = 20,
	FirstUpgradeFree = true, -- tutorial.freeUpgradeUsed
	HubOnly = true, -- Intent Upgrade only in the hub, within AntiCheat.StationRange of the Forge
	ConfirmSellRarity = 4, -- selling a Legendary asks to confirm (client)

	-- Sell junk (03 §6, from L9 "sellJunk"): every Bag item that is NOT an upgrade, NOT locked and
	-- at most this rarity (Magic). Rare+ are never junk.
	JunkMaxRarity = 2,

	-- Simple Mode first open (05 §3.1): the weakest equipped item is selected, Upgrade glows.
	SimpleModeSelect = "weakestEquipped",
}

return Forge
