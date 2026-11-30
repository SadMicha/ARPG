--!strict
local Rng = require("../../src/shared/Logic/Rng")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Rng", function()
		it("is deterministic per seed", function()
			local a, b = Rng.new(42), Rng.new(42)
			for _ = 1, 50 do
				expect(a:next()).toBe(b:next())
			end
			local c = Rng.new(43)
			local same = 0
			local d = Rng.new(42)
			for _ = 1, 50 do
				if c:next() == d:next() then
					same += 1
				end
			end
			expect(same).toBeLessThan(5)
		end)

		it("stays in range", function()
			local r = Rng.new(7)
			for _ = 1, 2000 do
				local v = r:next()
				expect(v >= 0 and v < 1).toBe(true)
				local i = r:int(3, 5)
				expect(i >= 3 and i <= 5 and i == math.floor(i)).toBe(true)
				local f = r:range(-2, 2)
				expect(f >= -2 and f < 2).toBe(true)
			end
			expect(r:int(4, 4)).toBe(4)
		end)

		it("covers every integer in a small range", function()
			local r = Rng.new(99)
			local seen = {}
			for _ = 1, 500 do
				seen[r:int(1, 6)] = true
			end
			for i = 1, 6 do
				expect(seen[i]).toBe(true)
			end
		end)

		it("picks weighted indices proportionally", function()
			local r = Rng.new(2024)
			local counts = { 0, 0, 0, 0 }
			local n = 20000
			for _ = 1, n do
				local i = r:weighted({ 70, 22, 7.5, 0.5 })
				counts[i] += 1
			end
			expect(counts[1] / n).toBeCloseTo(0.70, 0.02)
			expect(counts[2] / n).toBeCloseTo(0.22, 0.02)
			expect(counts[3] / n).toBeCloseTo(0.075, 0.01)
			expect(counts[4] / n).toBeCloseTo(0.005, 0.004)
		end)

		it("respects weighted sub-ranges and zero totals", function()
			local r = Rng.new(5)
			for _ = 1, 200 do
				local i = r:weighted({ 70, 22, 7.5, 0.5 }, 2, 4)
				expect(i >= 2 and i <= 4).toBe(true)
			end
			expect(r:weighted({ 0, 0 })).toBe(0)
		end)

		it("does not touch math.random", function()
			math.randomseed(1)
			local before = math.random()
			math.randomseed(1)
			local r = Rng.new(1)
			for _ = 1, 10 do
				r:next()
			end
			expect(math.random()).toBe(before)
		end)
	end)
end
