--!strict
local LootRoll = require("../../src/shared/Logic/LootRoll")
local Rng = require("../../src/shared/Logic/Rng")
local Items = require("../../src/shared/Config/Items")
local Loot = require("../../src/shared/Config/Loot")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local allSlots = { Weapon = true, Helmet = true, Armor = true, Gloves = true, Boots = true, Charm = true }

	describe("LootRoll", function()
		it("computes stat values from item level and roll", function()
			expect(LootRoll.statValue(30, 1, 0.12, 1)).toBe(34)
			expect(LootRoll.statValue(30, 10, 0.12, 0.8)).toBe(53)
			expect(LootRoll.statValue(0.1, 1, 0.12, 0.8)).toBe(1)
		end)

		it("never rolls below the minimum rarity", function()
			local r = Rng.new(11)
			for _ = 1, 500 do
				expect(LootRoll.rollRarity(r, Loot.RarityWeights, 2)).toBeGreaterThanOrEqual(2)
			end
		end)

		it("only rolls unlocked slots", function()
			local r = Rng.new(3)
			for _ = 1, 200 do
				local slot = LootRoll.rollSlot(r, Items.Slots, { Weapon = true, Armor = true })
				expect(slot == "Weapon" or slot == "Armor").toBe(true)
			end
			expect(LootRoll.rollSlot(r, Items.Slots, {})).toBe(nil)
		end)

		it("picks weapon bases of the hero's type", function()
			local r = Rng.new(8)
			for _ = 1, 100 do
				local b = LootRoll.pickBase(r, Items, "Weapon", "hammer")
				expect(Items.Bases[b].weaponType).toBe("hammer")
			end
			-- [v3] Vela's crossbows exist now; an unknown weapon type still finds nothing.
			local c = LootRoll.pickBase(r, Items, "Weapon", "crossbow")
			expect(Items.Bases[c].weaponType).toBe("crossbow")
			expect(LootRoll.pickBase(r, Items, "Weapon", "slingshot")).toBe(0)
			local h = LootRoll.pickBase(r, Items, "Helmet", "hammer")
			expect(Items.Bases[h].slot).toBe("Helmet")
		end)

		it("rolls items with the right number of distinct lines", function()
			local r = Rng.new(1234)
			for _ = 1, 300 do
				local slot = LootRoll.rollSlot(r, Items.Slots, allSlots) :: string
				local b = LootRoll.pickBase(r, Items, slot, "hammer")
				local rarity = r:int(1, 4)
				local item = LootRoll.rollItem(r, Items, b, rarity, 5)
				expect(#item.s).toBe(Items.LinesByRarity[rarity])
				expect(item.b).toBe(b)
				expect(item.il).toBe(5)
				local seen = {}
				for i, line in item.s do
					expect(seen[line[1]]).toBe(nil)
					seen[line[1]] = true
					expect(line[2]).toBeGreaterThanOrEqual(1)
					if i == 1 and Items.MainStat[slot] ~= 0 then
						expect(line[1]).toBe(Items.MainStat[slot])
					end
					if line[1] == 5 then
						expect(slot == "Boots" or slot == "Charm").toBe(true)
					end
				end
			end
		end)

		it("is reproducible with a fixed seed", function()
			local a = LootRoll.rollItem(Rng.new(77), Items, 3, 3, 4)
			local b = LootRoll.rollItem(Rng.new(77), Items, 3, 3, 4)
			expect(a).toEqual(b)
		end)

		it("rolls drop sources with guarantees", function()
			local r = Rng.new(5)
			local out = {}
			for _ = 1, 100 do
				local n = LootRoll.rollSource(r, Loot.Sources.boss, Loot.RarityWeights, out)
				expect(n).toBe(4)
				expect(out[1]).toBeGreaterThanOrEqual(3)
			end
			local hits = 0
			for _ = 1, 5000 do
				if LootRoll.rollSource(r, Loot.Sources.normal, Loot.RarityWeights, out) > 0 then
					hits += 1
				end
			end
			expect(hits / 5000).toBeCloseTo(0.08, 0.015)
		end)

		it("guarantees a boss Legendary after 8 empty kills", function()
			local r = Rng.new(1)
			local drop, meter = LootRoll.bossLegendary(r, 0, 8, 8)
			expect(drop).toBe(true)
			expect(meter).toBe(0)
			local drop2, meter2 = LootRoll.bossLegendary(r, 0, 3, 8)
			expect(drop2).toBe(false)
			expect(meter2).toBe(4)
		end)

		it("sizes gold piles around base + perLevel x level", function()
			local r = Rng.new(9)
			for _ = 1, 200 do
				local g = LootRoll.goldAmount(r, Loot.Gold.small, 5, Loot.GoldJitter)
				expect(g >= 9 and g <= 17).toBe(true)
			end
		end)

		it("prices sales by rarity and item level", function()
			expect(LootRoll.sellPrice(1, 5, Items.SellPrice)).toBe(5)
			expect(LootRoll.sellPrice(4, 10, Items.SellPrice)).toBe(400)
		end)

		it("places picked-up items per the Bag rules", function()
			expect(LootRoll.placement(1, false, true, false, false)).toBe("sell")
			expect(LootRoll.placement(1, true, true, false, false)).toBe("bag")
			expect(LootRoll.placement(1, false, false, false, false)).toBe("bag")
			expect(LootRoll.placement(2, false, true, true, false)).toBe("sell")
			expect(LootRoll.placement(3, false, true, true, false)).toBe("stash")
			expect(LootRoll.placement(3, false, true, true, true)).toBe("sell")
			expect(LootRoll.placement(2, true, true, true, false)).toBe("stash")
		end)
	end)
end
