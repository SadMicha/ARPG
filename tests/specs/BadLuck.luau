--!strict
local BadLuck = require("../../src/shared/Logic/BadLuck")
local Loot = require("../../src/shared/Config/Loot")

local never = {
	chance = function(_self: any, _p: number): boolean
		return false
	end,
}
local always = {
	chance = function(_self: any, _p: number): boolean
		return true
	end,
}

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("BadLuck", function()
		it("fills one segment per empty boss kill and pays out after 8", function()
			local meter = 0
			for _ = 1, Loot.BadLuckPityAt do
				local got
				got, meter = BadLuck.rollBoss(never, Loot.BossLegendaryChance, meter, Loot.BadLuckPityAt, false)
				expect(got).toBe(false)
			end
			expect(meter).toBe(8)
			local got
			got, meter = BadLuck.rollBoss(never, Loot.BossLegendaryChance, meter, Loot.BadLuckPityAt, false)
			expect(got).toBe(true)
			expect(meter).toBe(0)
		end)

		it("resets on a lucky roll and on any Legendary", function()
			local got, meter = BadLuck.rollBoss(always, 0.1, 5, 8, false)
			expect(got).toBe(true)
			expect(meter).toBe(0)
			expect(BadLuck.onLegendaryFound(6)).toBe(0)
		end)

		it("guarantees the first Legendary from Old Thornhorn only", function()
			expect(BadLuck.firstGuaranteed("thornhorn", Loot.FirstLegendaryBoss, 0)).toBe(true)
			expect(BadLuck.firstGuaranteed("thornhorn", Loot.FirstLegendaryBoss, 1)).toBe(false)
			expect(BadLuck.firstGuaranteed("bristleback", Loot.FirstLegendaryBoss, 0)).toBe(false)
			local got = BadLuck.rollBoss(never, 0.1, 0, 8, true)
			expect(got).toBe(true)
			expect(BadLuck.segments(12, 8)).toBe(8)
		end)
	end)
end
