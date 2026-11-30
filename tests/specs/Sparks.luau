--!strict
local SparkLogic = require("../../src/shared/Logic/Sparks")
local Sparks = require("../../src/shared/Config/Sparks")
local Skills = require("../../src/shared/Config/Skills")
local Protocol = require("../../src/shared/Net/Protocol")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Sparks", function()
		it("applies set, mul and add without touching Config", function()
			local base = { id = "X", coef = 1, radius = 6, tags = { "a" } }
			local out =
				SparkLogic.apply(base, { set = { halfAngleDeg = 180 }, mul = { coef = 0.8 }, add = { charges = 2 } })
			expect(out.halfAngleDeg).toBe(180)
			expect(out.coef).toBeCloseTo(0.8)
			expect(out.charges).toBe(2)
			expect(base.coef).toBe(1)
			expect(base.halfAngleDeg).toBe(nil)
			out.tags[1] = "changed"
			expect(base.tags[1]).toBe("a")
		end)

		it("turns Full Spin into a 360° weaker swing and Double Leap into 2 uses", function()
			local spin = SparkLogic.applyPick(Skills.HammerSwing, (Sparks.brann :: any).attack, "A")
			expect(spin.halfAngleDeg).toBe(180)
			expect(spin.coef).toBeCloseTo(0.8)
			local leap = SparkLogic.applyPick(Skills.LeapSlam, (Sparks.brann :: any).skill1, "A")
			expect(leap.charges).toBe(2)
			local same = SparkLogic.applyPick(Skills.LeapSlam, (Sparks.brann :: any).skill1, nil)
			expect(same.charges).toBe(nil)
		end)

		it("lists pending cards by level and validates picks", function()
			local hs = Sparks.brann :: any
			expect(#SparkLogic.pending(7, {}, hs, Protocol.SparkSlots)).toBe(0)
			expect(SparkLogic.pending(8, {}, hs, Protocol.SparkSlots)).toEqual({ "attack" })
			expect(SparkLogic.pending(16, { attack = "A" }, hs, Protocol.SparkSlots)).toEqual({ "skill1", "special" })
			expect(SparkLogic.validPick(8, hs, "attack", "B")).toBe(true)
			expect(SparkLogic.validPick(8, hs, "skill1", "A")).toBe(false)
			expect(SparkLogic.validPick(25, hs, "attack", "C")).toBe(false)
			expect(SparkLogic.validPick(25, hs, "nope", "A")).toBe(false)
		end)

		it("checks card words", function()
			local banned = Sparks.BannedWords
			expect(SparkLogic.cardTextOk("Two uses before it recharges.", 12, banned)).toBe(true)
			expect(SparkLogic.cardTextOk("2 uses before it recharges.", 12, banned)).toBe(false)
			expect(SparkLogic.cardTextOk("Bolts pierce enemies.", 12, banned)).toBe(false)
			expect(SparkLogic.cardTextOk("+20% damage", 12, banned)).toBe(false)
		end)
	end)
end
