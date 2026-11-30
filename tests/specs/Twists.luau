--!strict
local Twists = require("../../src/shared/Logic/Twists")
local Climb = require("../../src/shared/Config/Climb")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local tw = Climb.Twists :: any

	describe("Twists", function()
		it("has no Twist below Floor 4 and exactly one from Floor 4", function()
			for floor = 1, Climb.TwistFromFloor - 1 do
				expect(Twists.pick(floor, 123, Climb.TwistOrder, Climb.TwistFromFloor)).toBe(nil)
			end
			for floor = Climb.TwistFromFloor, Climb.MaxFloor do
				local id = Twists.pick(floor, 123, Climb.TwistOrder, Climb.TwistFromFloor)
				expect(tw[id] ~= nil).toBe(true)
				expect(Twists.pick(floor, 123, Climb.TwistOrder, Climb.TwistFromFloor)).toBe(id)
			end
		end)

		it("uses all 3 Twists across seeds", function()
			local seen: { [string]: boolean } = {}
			for seed = 1, 12 do
				local id = Twists.pick(5, seed, Climb.TwistOrder, Climb.TwistFromFloor)
				if id then
					seen[id] = true
				end
			end
			expect(seen.bigOnes and seen.zoomies and seen.popcorn).toBe(true)
		end)

		it("applies Big Ones, Zoomies and Popcorn", function()
			expect(Twists.enemyCount(5, tw.bigOnes)).toBe(3)
			expect(Twists.enemyCount(1, tw.bigOnes)).toBe(1)
			expect(Twists.enemyHp(100, tw.bigOnes)).toBeCloseTo(180)
			expect(Twists.enemyScale(tw.bigOnes)).toBeCloseTo(1.3)
			expect(Twists.speedMult(tw.zoomies)).toBeCloseTo(1.25)
			expect(Twists.lootMult(tw.zoomies)).toBeCloseTo(1.1)
			expect(Twists.popsOnDeath(tw.popcorn)).toBe(true)
			expect(Twists.popsOnDeath(tw.bigOnes)).toBe(false)
			-- no Twist = no change
			expect(Twists.enemyCount(5, nil)).toBe(5)
			expect(Twists.speedMult(nil)).toBe(1)
			expect(Twists.lootMult(nil)).toBe(1)
		end)
	end)
end
