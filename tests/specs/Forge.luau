--!strict
local Forge = require("../../src/shared/Logic/Forge")
local ForgeCfg = require("../../src/shared/Config/Forge")
local Items = require("../../src/shared/Config/Items")
local LootRoll = require("../../src/shared/Logic/LootRoll")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Forge", function()
		it("costs 20 × item level, the first one free", function()
			expect(Forge.upgradeCost(1, ForgeCfg.UpgradeCostPerItemLevel, false)).toBe(20)
			expect(Forge.upgradeCost(7, ForgeCfg.UpgradeCostPerItemLevel, false)).toBe(140)
			expect(Forge.upgradeCost(7, ForgeCfg.UpgradeCostPerItemLevel, true)).toBe(0)
		end)

		it("stops at the hero's level", function()
			expect(Forge.canUpgrade(5, 9)).toBe(true)
			expect(Forge.canUpgrade(9, 9)).toBe(false)
		end)

		it("grows every stat like a freshly rolled item one level higher", function()
			local base = Items.Stats[1].base
			local v5 = LootRoll.statValue(base, 5, Items.StatPerItemLevel, 1.1)
			local v6 = LootRoll.statValue(base, 6, Items.StatPerItemLevel, 1.1)
			expect(math.abs(Forge.scaleValue(v5, 5, Items.StatPerItemLevel) - v6) <= 1).toBe(true)
			expect(Forge.scaleValue(1, 1, Items.StatPerItemLevel)).toBe(2) -- always visible
			local lines = { { 1, 40 }, { 3, 4 } }
			local up = Forge.upgradedLines(lines, 3, Items.StatPerItemLevel)
			expect(up[1][1]).toBe(1)
			expect(up[1][2] > 40).toBe(true)
			expect(up[2][2] >= 5).toBe(true)
			expect(lines[1][2]).toBe(40) -- input untouched
		end)

		it("sells only junk: not upgrades, not locked, not Rare+", function()
			local bag = {
				{ id = 1, r = 1, il = 3 },
				{ id = 2, r = 2, il = 4 },
				{ id = 3, r = 3, il = 5 },
				{ id = 4, r = 1, il = 2, lk = true },
				{ id = 5, r = 2, il = 2 },
			}
			local ids, gold = Forge.junkTotal(bag, function(item)
				return item.id == 5
			end, Items.SellPrice, ForgeCfg.JunkMaxRarity)
			expect(ids).toEqual({ 1, 2 })
			expect(gold).toBe(1 * 3 + 3 * 4)
		end)
	end)
end
