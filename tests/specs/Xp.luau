--!strict
local Xp = require("../../src/shared/Logic/Xp")
local Progression = require("../../src/shared/Config/Progression")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local curve = Progression.XpCurve

	describe("Xp", function()
		it("matches the 02 §4.2 table", function()
			for reach, xp in Progression.ExpectedXpForLevel do
				expect(Xp.toNext(reach - 1, curve)).toBe(xp)
			end
		end)

		it("rounds to 10", function()
			expect(Xp.roundTo10(772.6)).toBe(770)
			expect(Xp.roundTo10(775)).toBe(780)
		end)

		it("levels up across several levels at once", function()
			local l, x, gained = Xp.add(1, 0, 160 + 380 + 5, 25, curve)
			expect(l).toBe(3)
			expect(x).toBe(5)
			expect(gained).toBe(2)
		end)

		it("stops at a scripted ceiling with the bar one point below full", function()
			local l, x, gained = Xp.add(1, 0, 10000, 2, curve)
			expect(l).toBe(2)
			expect(gained).toBe(1)
			expect(x).toBe(Xp.toNext(2, curve) - 1)
			local l2, x2, g2 = Xp.add(2, x, 50, 2, curve)
			expect(l2).toBe(2)
			expect(x2).toBe(x)
			expect(g2).toBe(0)
		end)

		it("computes XP needed to reach a level", function()
			expect(Xp.totalToReach(1, curve)).toBe(0)
			expect(Xp.totalToReach(3, curve)).toBe(160 + 380)
			expect(Xp.neededToReach(1, 100, 2, curve)).toBe(60)
			expect(Xp.neededToReach(4, 0, 2, curve)).toBe(0)
			local l = Xp.add(2, 20, Xp.neededToReach(2, 20, 6, curve), 6, curve)
			expect(l).toBe(6)
		end)

		it("ignores negative XP", function()
			local l, x = Xp.add(3, 10, -100, 25, curve)
			expect(l).toBe(3)
			expect(x).toBe(10)
		end)
	end)
end
