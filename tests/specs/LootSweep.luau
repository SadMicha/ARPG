--!strict
local LootSweep = require("../../src/shared/Logic/LootSweep")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local drops = {
		{ itemId = 1, ownerUserId = 7, roomId = "1:r2", rarity = 1, junk = true },
		{ itemId = 2, ownerUserId = 7, roomId = "1:r2", rarity = 2, junk = false },
		{ itemId = 3, ownerUserId = 7, roomId = "1:r2", rarity = 4, junk = false },
		{ itemId = 4, ownerUserId = 7, roomId = "1:r2", rarity = 3, junk = false },
		{ itemId = 5, ownerUserId = 8, roomId = "1:r2", rarity = 4, junk = false }, -- a friend's
		{ itemId = 6, ownerUserId = 7, roomId = "1:r1", rarity = 3, junk = false }, -- another room
	}

	describe("LootSweep", function()
		it("sends only your loot from that room, junk sold, best first", function()
			local plan = LootSweep.sweep(drops, 7, "1:r2", 30)
			expect(plan.toBag).toEqual({ 3, 4, 2 })
			expect(plan.sold).toEqual({ 1 })
			expect(plan.left).toEqual({})
		end)

		it("leaves items on the ground when the Bag is full", function()
			local plan = LootSweep.sweep(drops, 7, "1:r2", 1)
			expect(plan.toBag).toEqual({ 3 })
			expect(plan.left).toEqual({ 4, 2 })
			expect(plan.sold).toEqual({ 1 }) -- junk needs no Bag slot
			local none = LootSweep.sweep(drops, 7, "1:r2", -3)
			expect(#none.toBag).toBe(0)
		end)

		it("waits for the first equip in the prologue and respects the switches", function()
			expect(LootSweep.allowed(true, false, true, false)).toBe(false)
			expect(LootSweep.allowed(true, true, true, false)).toBe(true)
			expect(LootSweep.allowed(false, false, true, false)).toBe(true)
			expect(LootSweep.allowed(false, true, false, false)).toBe(false) -- setting off
			expect(LootSweep.allowed(false, true, true, true)).toBe(false) -- kill switch
		end)
	end)
end
