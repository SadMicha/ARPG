--!strict
-- Loot rolls (03 §2, §3, §5, §6). Pure: the caller passes an Rng object (Logic/Rng) and the
-- Config tables, so rolls are reproducible with a fixed seed and nothing touches math.random.
-- Items are produced in the compact save shape { b, r, il, s } (06 §19.2); the caller (LootService)
-- assigns the u32 id from the profile's nextItemId.

local LootRoll = {}

-- Structural type of Logic/Rng, so this module needs no require.
export type RngLike = {
	next: (self: any) -> number,
	int: (self: any, lo: number, hi: number) -> number,
	chance: (self: any, p: number) -> boolean,
	weighted: (self: any, weights: { number }, from: number?, to: number?) -> number,
	range: (self: any, lo: number, hi: number) -> number,
}

export type RolledItem = {
	b: number,
	r: number,
	il: number,
	s: { { number } },
}

-- The subset of Config/Items this module reads.
export type ItemsConfig = {
	Bases: { { slot: string, weaponType: string? } },
	Stats: { { base: number } },
	MainStat: { [string]: number }, -- 0 = "any of CharmMainStats"
	CharmMainStats: { number },
	ExtraStats: { [string]: { number } },
	LinesByRarity: { number },
	StatPerItemLevel: number,
	RollMin: number,
	RollMax: number,
}

export type DropSource = {
	itemChance: number,
	minItems: number,
	maxItems: number,
	minRarity: number,
	guaranteeRarity: number?, -- the first item is at least this rarity
	goldChance: number,
	gold: string?, -- key into Loot.Gold
}

export type GoldPile = { base: number, perLevel: number }

-- Rarity 1..4 from weights (70/22/7.5/0.5), never below minRarity.
function LootRoll.rollRarity(rng: RngLike, weights: { number }, minRarity: number): number
	local r = rng:weighted(weights, minRarity, #weights)
	return if r == 0 then minRarity else r
end

-- value = base × (1 + 0.12 × itemLevel) × roll, rounded, at least 1 (03 §3).
function LootRoll.statValue(base: number, itemLevel: number, perLevel: number, roll: number): number
	return math.max(1, math.floor(base * (1 + perLevel * itemLevel) * roll + 0.5))
end

-- Uniform choice among unlocked slots, in the order given. nil if none is unlocked.
function LootRoll.rollSlot(rng: RngLike, slots: { string }, unlocked: { [string]: boolean }): string?
	local n = 0
	for _, slot in slots do
		if unlocked[slot] then
			n += 1
		end
	end
	if n == 0 then
		return nil
	end
	local pick = rng:int(1, n)
	for _, slot in slots do
		if unlocked[slot] then
			pick -= 1
			if pick == 0 then
				return slot
			end
		end
	end
	return nil
end

-- Base index for a slot. Weapons are filtered by the hero's weapon type ("smart loot").
-- Returns 0 when no base fits.
function LootRoll.pickBase(rng: RngLike, items: ItemsConfig, slot: string, weaponType: string?): number
	local n = 0
	for _, base in items.Bases do
		if base.slot == slot and (weaponType == nil or base.weaponType == nil or base.weaponType == weaponType) then
			n += 1
		end
	end
	if n == 0 then
		return 0
	end
	local pick = rng:int(1, n)
	for i, base in items.Bases do
		if base.slot == slot and (weaponType == nil or base.weaponType == nil or base.weaponType == weaponType) then
			pick -= 1
			if pick == 0 then
				return i
			end
		end
	end
	return 0
end

-- Rolls the stat lines for a base: the slot's main stat first, then distinct extra lines.
-- Rarity adds lines, not bigger numbers.
function LootRoll.rollItem(
	rng: RngLike,
	items: ItemsConfig,
	baseIndex: number,
	rarity: number,
	itemLevel: number
): RolledItem
	local base = items.Bases[baseIndex]
	assert(base ~= nil, "unknown item base")
	local main = items.MainStat[base.slot]
	if main == 0 then
		main = items.CharmMainStats[rng:int(1, #items.CharmMainStats)]
	end

	local lines = items.LinesByRarity[rarity] or 1
	local chosen: { number } = { main }
	local pool: { number } = items.ExtraStats[base.slot] or {}
	-- Candidates = pool minus the main stat; pick without replacement.
	local candidates: { number } = {}
	for _, statIndex in pool do
		if statIndex ~= main then
			table.insert(candidates, statIndex)
		end
	end
	while #chosen < lines and #candidates > 0 do
		local i = rng:int(1, #candidates)
		table.insert(chosen, candidates[i])
		candidates[i] = candidates[#candidates]
		candidates[#candidates] = nil
	end

	local s: { { number } } = {}
	for _, statIndex in chosen do
		local roll = rng:range(items.RollMin, items.RollMax)
		local value = LootRoll.statValue(items.Stats[statIndex].base, itemLevel, items.StatPerItemLevel, roll)
		table.insert(s, { statIndex, value })
	end
	return { b = baseIndex, r = rarity, il = itemLevel, s = s }
end

-- Rolls how many items a source drops and their rarities, written into `out`. Returns the count.
function LootRoll.rollSource(rng: RngLike, source: DropSource, weights: { number }, out: { number }): number
	table.clear(out)
	if not rng:chance(source.itemChance) then
		return 0
	end
	local count = rng:int(source.minItems, source.maxItems)
	for i = 1, count do
		local r = LootRoll.rollRarity(rng, weights, source.minRarity)
		if i == 1 and source.guaranteeRarity and r < source.guaranteeRarity then
			r = source.guaranteeRarity
		end
		out[i] = r
	end
	return count
end

-- Boss Legendary chance with bad-luck protection (03 §5): after `pityAt` empty boss kills the
-- next one is guaranteed. Returns (dropsLegendary, newMeter).
function LootRoll.bossLegendary(rng: RngLike, chance: number, meter: number, pityAt: number): (boolean, number)
	if meter >= pityAt or rng:chance(chance) then
		return true, 0
	end
	return false, meter + 1
end

-- Gold pile size for a zone level, ±jitter.
function LootRoll.goldAmount(rng: RngLike, pile: GoldPile, level: number, jitter: number): number
	local mean = pile.base + pile.perLevel * level
	return math.max(1, math.floor(mean * rng:range(1 - jitter, 1 + jitter) + 0.5))
end

-- Sell price: Common 1 / Magic 3 / Rare 10 / Legendary 40 × item level (03 §7).
function LootRoll.sellPrice(rarity: number, itemLevel: number, prices: { number }): number
	return (prices[rarity] or 1) * math.max(1, itemLevel)
end

-- Where a picked-up item goes (03 §5 auto-sell, §6 bag full). Returns "bag" | "stash" | "sell".
function LootRoll.placement(
	rarity: number,
	isUpgrade: boolean,
	autoSellOn: boolean,
	bagFull: boolean,
	stashFull: boolean
): string
	if autoSellOn and rarity == 1 and not isUpgrade then
		return "sell"
	end
	if not bagFull then
		return "bag"
	end
	if rarity <= 2 and not isUpgrade then
		return "sell"
	end
	return if stashFull then "sell" else "stash"
end

return LootRoll
