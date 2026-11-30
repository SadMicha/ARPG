--!strict
local AutoAim = require("../../src/shared/Logic/AutoAim")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local HALF = math.rad(45)

	local function c(id, x, z, hp, boss)
		return { id = id, x = x, z = z, r = 1, hp = hp or 1, isBoss = boss or false }
	end

	describe("AutoAim", function()
		it("picks the closest enemy in the cone", function()
			local list = { c(1, 6, 0), c(2, 3, 0.5), c(3, -2, 0) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 0)).toBe(2)
		end)

		it("breaks distance ties by lower health", function()
			local list = { c(1, 5, 1, 0.9), c(2, 5, -1, 0.3) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 0)).toBe(2)
		end)

		it("falls back to the closest enemy in any direction", function()
			local list = { c(1, -4, 0), c(2, 0, -7) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 0)).toBe(1)
		end)

		it("returns 0 when nothing is near", function()
			local list = { c(1, -20, 0) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 0)).toBe(0)
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, {}, 0, 0)).toBe(0)
		end)

		it("keeps a sticky target while it stays in range", function()
			local list = { c(1, 3, 0), c(2, 6, 0) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 2)).toBe(2)
			local far = { c(1, 3, 0), c(2, 20, 0) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, far, #far, 2)).toBe(1)
		end)

		it("prefers a boss in range over adds and sticky targets", function()
			local list = { c(1, 2, 0), c(9, 7, 0, 1, true) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, #list, 1)).toBe(9)
		end)

		it("only reads the first `count` candidates", function()
			local list = { c(1, 6, 0), c(2, 2, 0) }
			expect(AutoAim.pick(0, 0, 1, 0, 8, HALF, 8, list, 1, 0)).toBe(1)
		end)
	end)
end
