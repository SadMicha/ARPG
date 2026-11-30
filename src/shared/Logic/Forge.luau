--!strict
-- Forge Upgrade and Sell junk (03 §6, §7). Pure.
--   Forge.upgradeCost(itemLevel, perLevel, free)       -> Gold (0 when free)
--   Forge.canUpgrade(itemLevel, heroLevel)             -> item level may rise to the hero's level
--   Forge.scaleValue(value, itemLevel, perLevel)       -> stat value at itemLevel + 1 (never smaller,
--                                                         always at least +1 so an Upgrade is visible)
--   Forge.upgradedLines(lines, itemLevel, perLevel)    -> NEW lines table, same stats, values grown
--   Forge.isJunk(rarity, locked, isUpgrade, maxRarity) -> Sell junk picks it
--   Forge.junkTotal(items, isUpgradeFn, prices, maxRarity) -> (ids, gold)

local Forge = {}

export type ItemLike = { id: number, r: number, il: number, lk: boolean? }

function Forge.upgradeCost(itemLevel: number, perLevel: number, free: boolean): number
	if free then
		return 0
	end
	return perLevel * math.max(1, itemLevel)
end

function Forge.canUpgrade(itemLevel: number, heroLevel: number): boolean
	return itemLevel < heroLevel
end

-- Values follow base × (1 + perLevel × il) × roll (Logic/LootRoll.statValue), so growing by the
-- ratio of the two level factors keeps the original roll.
function Forge.scaleValue(value: number, itemLevel: number, perLevel: number): number
	local ratio = (1 + perLevel * (itemLevel + 1)) / (1 + perLevel * itemLevel)
	return math.max(value + 1, math.floor(value * ratio + 0.5))
end

function Forge.upgradedLines(lines: { { number } }, itemLevel: number, perLevel: number): { { number } }
	local out: { { number } } = {}
	for i, line in lines do
		out[i] = { line[1], Forge.scaleValue(line[2], itemLevel, perLevel) }
	end
	return out
end

function Forge.isJunk(rarity: number, locked: boolean, isUpgrade: boolean, maxRarity: number): boolean
	return not locked and not isUpgrade and rarity <= maxRarity
end

-- prices = Config/Items.SellPrice (Common 1 / Magic 3 / Rare 10 / Legendary 40 × item level).
function Forge.junkTotal(
	items: { ItemLike },
	isUpgrade: (ItemLike) -> boolean,
	prices: { number },
	maxRarity: number
): ({ number }, number)
	local ids: { number } = {}
	local gold = 0
	for _, item in items do
		if Forge.isJunk(item.r, item.lk == true, isUpgrade(item), maxRarity) then
			table.insert(ids, item.id)
			gold += (prices[item.r] or 1) * math.max(1, item.il)
		end
	end
	return ids, gold
end

return Forge
