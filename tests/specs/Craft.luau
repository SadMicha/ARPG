--!strict
local Craft = require("../../src/shared/Logic/Craft")
local Items = require("../../src/shared/Config/Items")
local Orbs = require("../../src/shared/Config/Orbs")
local LootRoll = require("../../src/shared/Logic/LootRoll")
local Rng = require("../../src/shared/Logic/Rng")

local function armorBase(): number
	for i, b in Items.Bases do
		if b.slot == "Armor" then
			return i
		end
	end
	error("no armor base")
end

local function roll(rarity: number, seed: number): any
	return LootRoll.rollItem(Rng.new(seed) :: any, Items :: any, armorBase(), rarity, 10)
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Craft", function()
		it("has one weight per orb", function()
			expect(#Orbs.Weights).toBe(#Orbs.List)
		end)

		it("swirl keeps the main stat and line count, only on Magic+", function()
			local item = roll(3, 7)
			local main = item.s[1][1]
			local ok = Craft.apply("swirl", item, Rng.new(99) :: any, Items :: any)
			expect(ok).toBe(true)
			expect(item.s[1][1]).toBe(main)
			expect(#item.s).toBe(3)
			local seen = {}
			for _, line in item.s do
				expect(seen[line[1]]).toBe(nil)
				seen[line[1]] = true
			end
			local common = roll(1, 3)
			local ok2, why = Craft.apply("swirl", common, Rng.new(1) :: any, Items :: any)
			expect(ok2).toBe(false)
			expect(why).toBe("rarity")
		end)

		it("prism keeps every stat and changes only numbers", function()
			local item = roll(3, 11)
			local stats = { item.s[1][1], item.s[2][1], item.s[3][1] }
			Craft.apply("prism", item, Rng.new(5) :: any, Items :: any)
			for i, line in item.s do
				expect(line[1]).toBe(stats[i])
				expect(line[2] >= 1).toBe(true)
			end
		end)

		it("bloom raises Common and Magic by one with one more line, never Rare", function()
			local item = roll(1, 2)
			expect(Craft.apply("bloom", item, Rng.new(4) :: any, Items :: any)).toBe(true)
			expect(item.r).toBe(2)
			expect(#item.s).toBe(2)
			expect(Craft.apply("bloom", item, Rng.new(4) :: any, Items :: any)).toBe(true)
			expect(item.r).toBe(3)
			expect(#item.s).toBe(3)
			local ok, why = Craft.apply("bloom", item, Rng.new(4) :: any, Items :: any)
			expect(ok).toBe(false)
			expect(why).toBe("rarity")
		end)

		it("star makes the weakest line perfect, then refuses", function()
			local item = roll(2, 21)
			item.s[2] = { item.s[2][1], 1 }
			expect(Craft.apply("star", item, Rng.new(1) :: any, Items :: any)).toBe(true)
			local best =
				LootRoll.statValue(Items.Stats[item.s[2][1]].base, item.il, Items.StatPerItemLevel, Items.RollMax)
			expect(item.s[2][2]).toBe(best)
			item.s[1] = {
				item.s[1][1],
				LootRoll.statValue(Items.Stats[item.s[1][1]].base, item.il, Items.StatPerItemLevel, Items.RollMax),
			}
			local ok, why = Craft.apply("star", item, Rng.new(1) :: any, Items :: any)
			expect(ok).toBe(false)
			expect(why).toBe("perfect")
		end)

		it("rejects unknown orbs", function()
			local ok, why = Craft.check("nope", roll(2, 1))
			expect(ok).toBe(false)
			expect(why).toBe("orb")
		end)
	end)
end
