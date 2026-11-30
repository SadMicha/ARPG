--!strict
local ProjectilePath = require("../../src/shared/Logic/ProjectilePath")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local targets = {
		{ id = 1, x = 0, z = -10, r = 1 },
		{ id = 2, x = 0, z = -20, r = 1 },
		{ id = 3, x = 6, z = -15, r = 1 }, -- off the line
		{ id = 4, x = 0, z = 5, r = 1 }, -- behind the shooter
	}

	describe("ProjectilePath", function()
		it("fans projectiles evenly around the aim", function()
			local one = ProjectilePath.fan(0, -2, 1, 30)
			expect(#one).toBe(1)
			expect(one[1][2]).toBeCloseTo(-1)
			local five = ProjectilePath.fan(0, -1, 5, 60)
			expect(#five).toBe(5)
			expect(five[3][1]).toBeCloseTo(0) -- the middle bolt flies straight
			expect(five[1][1]).toBeCloseTo(-five[5][1])
			for _, d in five do
				expect(math.sqrt(d[1] ^ 2 + d[2] ^ 2)).toBeCloseTo(1)
			end
			local ring = ProjectilePath.fan(1, 0, 4, 360)
			expect(ring[1][1]).toBeCloseTo(1)
			expect(ring[3][1]).toBeCloseTo(-1) -- 4 bolts at 90°, no two on one line
		end)

		it("stops a straight bolt at the first hit", function()
			local path = ProjectilePath.straight(0, 0, 0, -1, 26)
			local hits, flown = ProjectilePath.hitsAlong(path, 1, targets, false)
			expect(#hits).toBe(1)
			expect(hits[1].id).toBe(1)
			expect(hits[1].at).toBeCloseTo(10)
			expect(ProjectilePath.length(flown)).toBeCloseTo(10)
		end)

		it("goes through every enemy on the line with pierce, in order", function()
			local path = ProjectilePath.straight(0, 0, 0, -1, 26)
			local hits, flown = ProjectilePath.hitsAlong(path, 1, targets, true)
			expect(#hits).toBe(2)
			expect(hits[1].id).toBe(1)
			expect(hits[2].id).toBe(2)
			expect(ProjectilePath.length(flown)).toBeCloseTo(26)
			-- a wide Star Bolt also clips the target 6 studs off the line
			local wide = ProjectilePath.hitsAlong(path, 5.5, targets, true)
			expect(#wide).toBe(3)
		end)

		it("bounces to the nearest unhit enemy in range, never twice", function()
			local path, hits = ProjectilePath.bounce(0, 0, targets[1], targets, 5, 12, 8)
			expect(hits[1].id).toBe(1)
			expect(hits[2].id).toBe(3) -- (6, -15) is nearer to (0, -10) than (0, -20)
			local ids: { [number]: boolean } = {}
			for _, h in hits do
				expect(ids[h.id]).toBe(nil)
				ids[h.id] = true
			end
			expect(#path).toBe(2 + 2 * #hits)
			-- arrival distances grow along the path
			for i = 2, #hits do
				expect(hits[i].at > hits[i - 1].at).toBe(true)
			end
			local capped = ProjectilePath.bounce(0, 0, targets[1], targets, 5, 100, 2)
			expect(#capped).toBe(6) -- maxHops 2: the first target + one hop
		end)

		it("times arrivals and finds points along the path", function()
			local path = { 0, 0, 0, -30, 40, -30 }
			local times = ProjectilePath.arrivalTimes(path, 10)
			expect(times[1]).toBe(0)
			expect(times[2]).toBeCloseTo(3)
			expect(times[3]).toBeCloseTo(7)
			local x, z = ProjectilePath.pointAt(path, 50)
			expect(x).toBeCloseTo(20)
			expect(z).toBeCloseTo(-30)
			local ex, ez = ProjectilePath.pointAt(path, 999)
			expect(ex).toBe(40)
			expect(ez).toBe(-30)
			local back = ProjectilePath.withReturn(path)
			expect(#back).toBe(10)
			expect(back[9]).toBe(0)
			expect(back[10]).toBe(0)
			expect(ProjectilePath.length(back)).toBeCloseTo(140)
		end)
	end)
end
