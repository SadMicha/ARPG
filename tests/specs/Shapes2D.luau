--!strict
local Shapes2D = require("../../src/shared/Logic/Shapes2D")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Shapes2D", function()
		it("rejects NaN and infinity", function()
			expect(Shapes2D.isFiniteNumber(1.5)).toBe(true)
			expect(Shapes2D.isFiniteNumber(0 / 0)).toBe(false)
			expect(Shapes2D.isFiniteNumber(math.huge)).toBe(false)
			expect(Shapes2D.isFiniteNumber(-math.huge)).toBe(false)
			expect(Shapes2D.isFiniteNumber("1")).toBe(false)
			expect(Shapes2D.isFiniteNumber(nil)).toBe(false)
		end)

		it("normalizes vectors and keeps zero at zero", function()
			local x, z, len = Shapes2D.normalize(3, 4)
			expect(x).toBeCloseTo(0.6)
			expect(z).toBeCloseTo(0.8)
			expect(len).toBeCloseTo(5)
			local zx, zz, zl = Shapes2D.normalize(0, 0)
			expect(zx).toBe(0)
			expect(zz).toBe(0)
			expect(zl).toBe(0)
		end)

		it("round-trips yaw and direction", function()
			for _, d in { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 0.6, -0.8 } } do
				local yaw = Shapes2D.yawFromDir(d[1], d[2])
				local x, z = Shapes2D.dirFromYaw(yaw)
				expect(x).toBeCloseTo(d[1])
				expect(z).toBeCloseTo(d[2])
			end
		end)

		it("clamps aim points to a range", function()
			local x, z = Shapes2D.clampToRange(0, 0, 30, 40, 10)
			expect(x).toBeCloseTo(6)
			expect(z).toBeCloseTo(8)
			local ix, iz = Shapes2D.clampToRange(0, 0, 3, 4, 10)
			expect(ix).toBe(3)
			expect(iz).toBe(4)
		end)

		it("hits circles including the enemy radius", function()
			expect(Shapes2D.circleHits(0, 0, 5, 6, 0, 1)).toBe(true)
			expect(Shapes2D.circleHits(0, 0, 5, 6.1, 0, 1)).toBe(false)
		end)

		it("hits enemies inside a melee arc only", function()
			-- facing +X, 8 studs, ±60°
			local half = math.rad(60)
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, 5, 0, 1)).toBe(true)
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, -5, 0, 1)).toBe(false) -- behind
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, 9.5, 0, 1)).toBe(false) -- too far
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, 8.9, 0, 1)).toBe(true) -- rim counts
			-- at 70° off-axis a big enemy still overlaps the arc edge
			local a = math.rad(70)
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, 5 * math.cos(a), 5 * math.sin(a), 2)).toBe(true)
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, 5 * math.cos(a), 5 * math.sin(a), 0.1)).toBe(false)
			-- full spin
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, math.pi, -5, 0, 1)).toBe(true)
			-- attacker standing inside the enemy
			expect(Shapes2D.arcHits(0, 0, 1, 0, 8, half, -0.5, 0, 2)).toBe(true)
		end)

		it("hits along a line capsule", function()
			expect(Shapes2D.lineHits(0, 0, 10, 0, 1, 5, 1.5, 1)).toBe(true)
			expect(Shapes2D.lineHits(0, 0, 10, 0, 1, 5, 2.5, 1)).toBe(false)
			expect(Shapes2D.lineHits(0, 0, 10, 0, 1, 11.5, 0, 1)).toBe(true) -- end cap
			expect(Shapes2D.lineHits(0, 0, 0, 0, 1, 1.5, 0, 1)).toBe(true) -- zero-length segment
		end)

		it("tests boxes with half sizes", function()
			expect(Shapes2D.pointInBox(4, -4, 0, 0, 5, 5)).toBe(true)
			expect(Shapes2D.pointInBox(6, 0, 0, 0, 5, 5)).toBe(false)
		end)
	end)
end
