--!strict
-- Equip Best (GDD 3.1): "One tap wears your best gear." For every unlocked slot of the active hero,
-- the Bag item with the most Power is worn if it beats what is worn now. A worn Legendary is never
-- swapped out. Pure: the caller (InventoryService) computes Power with Logic/Power and whether a
-- weapon fits the hero, then equips the picks through the normal Equip path (same validation).
--
--   EquipBest.pick(worn, bag, unlockedSlots, slotOrder, minDelta, keepLegendary) -> { Pick }

local EquipBest = {}

export type Worn = { id: number, power: number, legendary: boolean }

export type Candidate = {
	id: number,
	slot: string, -- Protocol.GearSlots name
	power: number,
	fits: boolean, -- weapon type matches the active hero (always true for non-weapons)
}

export type Pick = { slot: string, id: number, delta: number }

-- worn = { [slot] = Worn } of the active hero; slotOrder = Protocol.GearSlots (result order).
function EquipBest.pick(
	worn: { [string]: Worn },
	bag: { Candidate },
	unlockedSlots: { [string]: boolean },
	slotOrder: { string },
	minDelta: number,
	keepLegendary: boolean
): { Pick }
	local best: { [string]: Candidate } = {}
	for _, c in bag do
		if c.fits and unlockedSlots[c.slot] then
			local cur = best[c.slot]
			-- Ties keep the lower id (the older item), so the result never flickers between equals.
			if cur == nil or c.power > cur.power or (c.power == cur.power and c.id < cur.id) then
				best[c.slot] = c
			end
		end
	end
	local picks: { Pick } = {}
	for _, slot in slotOrder do
		local c = best[slot]
		local w = worn[slot]
		if c and not (w and keepLegendary and w.legendary) then
			local delta = c.power - (if w then w.power else 0)
			if w == nil or delta >= minDelta then
				table.insert(picks, { slot = slot, id = c.id, delta = delta })
			end
		end
	end
	return picks
end

return EquipBest
