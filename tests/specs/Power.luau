--!strict
local Power = require("../../src/shared/Logic/Power")
local Items = require("../../src/shared/Config/Items")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local W = Items.PowerWeights

	describe("Power", function()
		it("sums weighted stats", function()
			expect(Power.itemPower({ r = 1, s = { { 1, 20 } } }, W, 0.15)).toBe(20)
			expect(Power.itemPower({ r = 2, s = { { 1, 36 }, { 4, 6 } } }, W, 0.15)).toBe(60)
			expect(Power.itemPower({ r = 1, s = { { 2, 100 } } }, W, 0.15)).toBe(35)
		end)

		it("adds 15% for a Legendary power", function()
			expect(Power.itemPower({ r = 4, s = { { 1, 100 } }, lp = 1 }, W, 0.15)).toBe(115)
		end)

		it("computes Hero Power = 10 x level + gear", function()
			local gear = { Weapon = { r = 1, s = { { 1, 20 } } }, Armor = { r = 1, s = { { 2, 100 } } } }
			expect(Power.heroPower(3, 10, gear, W, 0.15)).toBe(30 + 20 + 35)
			expect(Power.heroPower(1, 10, {}, W, 0.15)).toBe(10)
		end)

		it("sums stats into a reused table", function()
			local out = { 99, 99, 99, 99, 99 }
			local gear = { Weapon = { r = 2, s = { { 1, 36 }, { 4, 6 } } }, Gloves = { r = 1, s = { { 1, 10 } } } }
			Power.sumStats(gear, 5, out)
			expect(out).toEqual({ 46, 0, 0, 6, 0 })
		end)

		it("compares for the green and red arrows", function()
			local d, s = Power.compare(60, 20)
			expect(d).toBe(40)
			expect(s).toBe(1)
			local d2, s2 = Power.compare(10, 20)
			expect(d2).toBe(-10)
			expect(s2).toBe(-1)
			local _, s3 = Power.compare(5, 5)
			expect(s3).toBe(0)
		end)

		it("sorts the Bag by slot, rarity, Power, id", function()
			local slotOf = function(item: any)
				return item.slotOrder
			end
			local powerOf = function(item: any)
				return Power.itemPower(item, W, 0.15)
			end
			local items: { any } = {
				{ id = 1, slotOrder = 2, r = 1, s = { { 2, 10 } } },
				{ id = 2, slotOrder = 1, r = 1, s = { { 1, 5 } } },
				{ id = 3, slotOrder = 1, r = 3, s = { { 1, 5 } } },
				{ id = 4, slotOrder = 1, r = 1, s = { { 1, 9 } } },
				{ id = 5, slotOrder = 1, r = 1, s = { { 1, 9 } } },
			}
			table.sort(items, function(a, b)
				return Power.bagLess(a, b, slotOf, powerOf)
			end)
			local ids = {}
			for i, item in items do
				ids[i] = item.id
			end
			expect(ids).toEqual({ 3, 4, 5, 2, 1 })
		end)
	end)
end
