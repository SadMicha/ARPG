--!strict
-- Loot Sweep (GDD 3.1): "When a room is clear, your loot flies to you." Every item that dropped for
-- you in that room and still lies there goes to your Bag (junk still auto-sells); Bag full: the item
-- stays on the ground with the "Bag full" bubble. Never another player's loot, never in the prologue
-- before the first equip beat. Pure: LootService passes its ground records as plain rows.
--
--   LootSweep.allowed(isPrologue, equipTaught, settingOn, killed) -> sweep this player now?
--   LootSweep.sweep(drops, ownerUserId, roomId, bagFree)          -> Plan

local LootSweep = {}

export type Drop = {
	itemId: number,
	ownerUserId: number,
	roomId: string,
	rarity: number, -- Protocol.Rarity
	junk: boolean, -- auto-sell would sell it on pickup (non-upgrade Common with Auto-sell On)
}

export type Plan = {
	toBag: { number }, -- item ids, best rarity first
	sold: { number }, -- junk turned into Gold (no Bag slot needed)
	left: { number }, -- Bag full: stays on the ground with the bubble
}

function LootSweep.allowed(isPrologue: boolean, equipTaught: boolean, settingOn: boolean, killed: boolean): boolean
	if killed or not settingOn then
		return false
	end
	-- The prologue's first drop must be walked to (the guided equip moment), then sweeping is fine.
	return not isPrologue or equipTaught
end

function LootSweep.sweep(drops: { Drop }, ownerUserId: number, roomId: string, bagFree: number): Plan
	local mine: { Drop } = {}
	for _, d in drops do
		if d.ownerUserId == ownerUserId and d.roomId == roomId then
			table.insert(mine, d)
		end
	end
	-- Scarce Bag space goes to the best items first.
	table.sort(mine, function(a, b)
		if a.rarity ~= b.rarity then
			return a.rarity > b.rarity
		end
		return a.itemId < b.itemId
	end)
	local plan: Plan = { toBag = {}, sold = {}, left = {} }
	local free = math.max(0, math.floor(bagFree))
	for _, d in mine do
		if d.junk then
			table.insert(plan.sold, d.itemId)
		elseif free > 0 then
			free -= 1
			table.insert(plan.toBag, d.itemId)
		else
			table.insert(plan.left, d.itemId)
		end
	end
	return plan
end

return LootSweep
