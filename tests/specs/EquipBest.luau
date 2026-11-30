--!strict
local EquipBest = require("../../src/shared/Logic/EquipBest")
local Protocol = require("../../src/shared/Net/Protocol")

local ALL = { Weapon = true, Helmet = true, Armor = true, Gloves = true, Boots = true, Charm = true }

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local slots = Protocol.GearSlots :: any

	describe("EquipBest", function()
		it("wears the highest-Power upgrade per slot", function()
			local worn = { Weapon = { id = 1, power = 100, legendary = false } }
			local bag = {
				{ id = 10, slot = "Weapon", power = 140, fits = true },
				{ id = 11, slot = "Weapon", power = 180, fits = true },
				{ id = 12, slot = "Helmet", power = 30, fits = true },
				{ id = 13, slot = "Weapon", power = 999, fits = false }, -- another hero's weapon type
			}
			local picks = EquipBest.pick(worn, bag, ALL, slots, 1, true)
			expect(#picks).toBe(2)
			expect(picks[1].slot).toBe("Weapon")
			expect(picks[1].id).toBe(11)
			expect(picks[1].delta).toBe(80)
			expect(picks[2].slot).toBe("Helmet")
			expect(picks[2].id).toBe(12)
		end)

		it("never swaps out a worn Legendary", function()
			local worn = { Charm = { id = 2, power = 50, legendary = true } }
			local bag = { { id = 20, slot = "Charm", power = 500, fits = true } }
			expect(#EquipBest.pick(worn, bag, ALL, slots, 1, true)).toBe(0)
		end)

		it("skips worse items, locked slots and ties", function()
			local worn = { Boots = { id = 3, power = 60, legendary = false } }
			local bag = {
				{ id = 30, slot = "Boots", power = 60, fits = true },
				{ id = 31, slot = "Boots", power = 40, fits = true },
				{ id = 32, slot = "Gloves", power = 70, fits = true },
			}
			local picks = EquipBest.pick(worn, bag, { Boots = true }, slots, 1, true)
			expect(#picks).toBe(0)
			-- equal Power: the older (lower id) item wins, so repeated taps never flicker
			local pick = EquipBest.pick({}, {
				{ id = 41, slot = "Armor", power = 70, fits = true },
				{ id = 40, slot = "Armor", power = 70, fits = true },
			}, ALL, slots, 1, true)
			expect(pick[1].id).toBe(40)
		end)
	end)
end
