--!strict
-- Crafting with Orbs (10 §3). Pure: the caller passes an Rng-like object and Config/Items.
--   Craft.check(orbKey, item)              -> (ok, reason?) without changing anything
--   Craft.apply(orbKey, item, rng, items)  -> (ok, reason?) changes item.r / item.s in place
-- Rules (one line each, shown on the Craft tab):
--   swirl  Magic+ : every line except the main stat rerolls to new random stats and numbers
--   prism  any    : every line keeps its stat, the number rerolls
--   bloom  Common/Magic : rarity + 1 and one new random line
--   star   any    : the weakest line (lowest roll) gets the best possible roll
-- Legendary powers (lp) and locks are never touched. Reasons: "orb" (unknown), "rarity", "perfect".
-- Zero requires (Logic rule): the stat formula matches Logic/LootRoll.statValue.

local Craft = {}

type Item = { b: number, r: number, il: number, s: { { number } }, lp: number? }
type Rng = {
	int: (self: any, lo: number, hi: number) -> number,
	range: (self: any, lo: number, hi: number) -> number,
}
-- The subset of Config/Items this module reads.
type ItemsConfig = {
	Bases: { { slot: string } },
	Stats: { { base: number } },
	ExtraStats: { [string]: { number } },
	LinesByRarity: { number },
	StatPerItemLevel: number,
	RollMin: number,
	RollMax: number,
}

local function statValue(base: number, itemLevel: number, perLevel: number, roll: number): number
	return math.max(1, math.floor(base * (1 + perLevel * itemLevel) * roll + 0.5))
end

local function rollOf(items: ItemsConfig, statIndex: number, value: number, itemLevel: number): number
	local base = items.Stats[statIndex].base * (1 + items.StatPerItemLevel * itemLevel)
	return if base > 0 then value / base else 1
end

local function valueFor(items: ItemsConfig, statIndex: number, itemLevel: number, roll: number): number
	return statValue(items.Stats[statIndex].base, itemLevel, items.StatPerItemLevel, roll)
end

-- Extra stats the slot allows that the item does not have yet.
local function freeStats(items: ItemsConfig, item: Item): { number }
	local base = items.Bases[item.b]
	local have: { [number]: boolean } = {}
	for _, line in item.s do
		have[line[1]] = true
	end
	local out: { number } = {}
	local pool: { number } = (if base then items.ExtraStats[base.slot] else nil) or {}
	for _, statIndex in pool do
		if not have[statIndex] then
			table.insert(out, statIndex)
		end
	end
	return out
end

local function weakestLine(items: ItemsConfig, item: Item): (number?, number)
	local index, lowest = nil, math.huge
	for i, line in item.s do
		local roll = rollOf(items, line[1], line[2], item.il)
		if roll < lowest then
			index, lowest = i, roll
		end
	end
	return index, lowest
end

function Craft.check(orbKey: string, item: Item, items: ItemsConfig?): (boolean, string?)
	if orbKey == "swirl" then
		if item.r < 2 or #item.s < 2 then
			return false, "rarity"
		end
		return true, nil
	elseif orbKey == "prism" then
		return #item.s > 0, if #item.s > 0 then nil else "rarity"
	elseif orbKey == "bloom" then
		if item.r >= 3 then
			return false, "rarity"
		end
		return true, nil
	elseif orbKey == "star" then
		if items then
			local i = weakestLine(items, item)
			if i == nil then
				return false, "rarity"
			end
			local line = item.s[i]
			if line[2] >= valueFor(items, line[1], item.il, items.RollMax) then
				return false, "perfect"
			end
		end
		return true, nil
	end
	return false, "orb"
end

function Craft.apply(orbKey: string, item: Item, rng: Rng, items: ItemsConfig): (boolean, string?)
	local ok, reason = Craft.check(orbKey, item, items)
	if not ok then
		return false, reason
	end
	if orbKey == "swirl" then
		local main = item.s[1]
		local keep = #item.s
		item.s = { main }
		local pool = freeStats(items, item)
		while #item.s < keep and #pool > 0 do
			local i = rng:int(1, #pool)
			local statIndex = pool[i]
			pool[i] = pool[#pool]
			pool[#pool] = nil
			table.insert(
				item.s,
				{ statIndex, valueFor(items, statIndex, item.il, rng:range(items.RollMin, items.RollMax)) }
			)
		end
	elseif orbKey == "prism" then
		for i, line in item.s do
			item.s[i] = { line[1], valueFor(items, line[1], item.il, rng:range(items.RollMin, items.RollMax)) }
		end
	elseif orbKey == "bloom" then
		item.r += 1
		local pool = freeStats(items, item)
		if #pool > 0 and #item.s < (items.LinesByRarity[item.r] or #item.s) then
			local statIndex = pool[rng:int(1, #pool)]
			table.insert(
				item.s,
				{ statIndex, valueFor(items, statIndex, item.il, rng:range(items.RollMin, items.RollMax)) }
			)
		end
	elseif orbKey == "star" then
		local i = weakestLine(items, item)
		if i then
			local statIndex = item.s[i][1]
			item.s[i] = { statIndex, valueFor(items, statIndex, item.il, items.RollMax) }
		end
	end
	return true, nil
end

return Craft
