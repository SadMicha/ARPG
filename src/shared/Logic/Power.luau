--!strict
-- The one strength number, ⚡ Power (02 §4.4, 03 §3).
-- Item Power = weighted sum of its stats (+15% if it has a Legendary power).
-- Hero Power = 10 × level + the Power of every equipped item.
-- Items use the compact save shape: s = { {statIndex, value}, ... }, lp = Legendary power.

local Power = {}

-- Same shape as Types.Item (Logic has zero requires). It must match exactly: callers pass
-- HeroSave.gear maps, and table indexers only accept the identical value type.
export type ItemLike = {
	id: number,
	b: number,
	r: number,
	il: number,
	s: { { number } },
	lp: number?,
	lk: boolean?,
}

-- weights[statIndex] = Power per point (Config/Items.PowerWeights).
function Power.itemPower(item: ItemLike, weights: { number }, legendaryBonus: number): number
	local sum = 0
	for _, line in item.s do
		sum += line[2] * (weights[line[1]] or 0)
	end
	if item.lp ~= nil then
		sum *= 1 + legendaryBonus
	end
	return math.floor(sum + 0.5)
end

-- gear is the HeroSave.gear map (slot name -> Item). Absent slots count as 0.
function Power.heroPower(
	level: number,
	perLevel: number,
	gear: { [string]: ItemLike },
	weights: { number },
	legendaryBonus: number
): number
	local total = perLevel * level
	for _, item in gear do
		total += Power.itemPower(item, weights, legendaryBonus)
	end
	return total
end

-- Totals per stat index across the given gear, written into `out` (reused to avoid allocs).
function Power.sumStats(gear: { [string]: ItemLike }, statCount: number, out: { number }): { number }
	for i = 1, statCount do
		out[i] = 0
	end
	for _, item in gear do
		for _, line in item.s do
			local idx = line[1]
			if idx >= 1 and idx <= statCount then
				out[idx] += line[2]
			end
		end
	end
	return out
end

-- ▲/▼ comparison: returns the delta and its sign (1 better, -1 worse, 0 equal).
function Power.compare(newPower: number, wornPower: number): (number, number)
	local delta = newPower - wornPower
	if delta > 0 then
		return delta, 1
	elseif delta < 0 then
		return delta, -1
	end
	return 0, 0
end

-- Bag order is fixed (03 §6): by slot, then rarity (high first), then Power (high first), then id.
-- slotOrder maps an item to its slot position (1..6); powerOf returns its Power.
function Power.bagLess(
	a: ItemLike & { id: number },
	b: ItemLike & { id: number },
	slotOrder: (ItemLike) -> number,
	powerOf: (ItemLike) -> number
): boolean
	local sa, sb = slotOrder(a), slotOrder(b)
	if sa ~= sb then
		return sa < sb
	end
	if a.r ~= b.r then
		return a.r > b.r
	end
	local pa, pb = powerOf(a), powerOf(b)
	if pa ~= pb then
		return pa > pb
	end
	return a.id < b.id
end

return Power
