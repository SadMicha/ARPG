--!strict
local Leaderboard = require("../../src/shared/Logic/Leaderboard")
local Climb = require("../../src/shared/Config/Climb")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local maxS = Climb.Leaderboard.maxSeconds

	describe("Leaderboard", function()
		it("encodes floor and time into one sortable integer and back", function()
			local s = Leaderboard.encode(7, 212, maxS)
			expect(s == math.floor(s)).toBe(true)
			local f, sec = Leaderboard.decode(s, maxS)
			expect(f).toBe(7)
			expect(sec).toBe(212)
			-- a higher floor always wins; on the same floor the faster clear wins
			expect(Leaderboard.encode(8, 9000, maxS) > Leaderboard.encode(7, 151, maxS)).toBe(true)
			expect(Leaderboard.encode(7, 180, maxS) > Leaderboard.encode(7, 181, maxS)).toBe(true)
			-- the top score fits an OrderedDataStore integer exactly
			expect(Leaderboard.encode(Climb.MaxFloor + 100, 0, maxS) < 2 ^ 53).toBe(true)
			-- NaN and huge times clamp instead of breaking the encoding
			local _, slow = Leaderboard.decode(Leaderboard.encode(3, 0 / 0, maxS), maxS)
			expect(slow).toBe(maxS)
		end)

		it("only counts clears above the minimum clear time with no AFK", function()
			local min = Climb.MinClearSeconds :: any
			expect((Leaderboard.isValidClear(1, min[1], min, false, Climb.MaxFloor))).toBe(true)
			local ok, why = Leaderboard.isValidClear(1, min[1] - 1, min, false, Climb.MaxFloor)
			expect(ok).toBe(false)
			expect(why).toBe("tooFast")
			expect(select(2, Leaderboard.isValidClear(5, 900, min, true, Climb.MaxFloor))).toBe("afk")
			expect(select(2, Leaderboard.isValidClear(11, 900, min, false, Climb.MaxFloor))).toBe("floor")
			expect(select(2, Leaderboard.isValidClear(0, 900, min, false, Climb.MaxFloor))).toBe("floor")
			expect(select(2, Leaderboard.isValidClear(2, 0 / 0, min, false, Climb.MaxFloor))).toBe("time")
		end)

		it("keeps the best score and compares clears", function()
			expect(Leaderboard.keepBest(nil, 50)).toBe(50)
			expect(Leaderboard.keepBest(80, 50)).toBe(80)
			expect(Leaderboard.keepBest(20, 50)).toBe(50)
			expect(Leaderboard.isBetter(5, 300, 4, 100)).toBe(true)
			expect(Leaderboard.isBetter(5, 300, 5, 200)).toBe(false)
			expect(Leaderboard.storeName(Climb.Leaderboard.storeFormat, 0)).toBe("ClimbBoard_S0")
		end)
	end)
end
