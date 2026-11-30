--!strict
local DailyGoals = require("../../src/shared/Logic/DailyGoals")
local Daily = require("../../src/shared/Config/Daily")
local Rng = require("../../src/shared/Logic/Rng")

local rules = { perDay = Daily.GoalsPerDay, bankDays = Daily.BankDays, maxWaiting = Daily.MaxWaiting }

local function picker(userId: number): (number) -> { string }
	return function(day: number): { string }
		return DailyGoals.pickForDay(Rng.new(userId * 7919 + day), Daily.Pool, Daily.GoalsPerDay)
	end
end

local function fresh(): DailyGoals.Daily
	return { day = 0, goals = {}, bonusClaimed = {} }
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local spd = Daily.SecondsPerDay
	local cfg = Daily.Goals :: any

	describe("DailyGoals", function()
		it("uses UTC days", function()
			expect(DailyGoals.dayNumber(0, spd)).toBe(0)
			expect(DailyGoals.dayNumber(spd - 1, spd)).toBe(0)
			expect(DailyGoals.dayNumber(spd, spd)).toBe(1)
			expect(DailyGoals.secondsUntilReset(spd * 20 + 100, spd)).toBe(spd - 100)
		end)

		it("picks 3 different goals, the same ones on a rejoin", function()
			local a = picker(42)(20000)
			local b = picker(42)(20000)
			expect(#a).toBe(3)
			expect(a).toEqual(b)
			expect(a[1] ~= a[2] and a[2] ~= a[3] and a[1] ~= a[3]).toBe(true)
		end)

		it("refreshes once per day and banks up to 3 days", function()
			local d = fresh()
			expect(DailyGoals.refresh(d, 100, rules, picker(1))).toBe(true)
			expect(#d.goals).toBe(3)
			expect(DailyGoals.refresh(d, 100, rules, picker(1))).toBe(false)
			expect(DailyGoals.refresh(d, 101, rules, picker(1))).toBe(true)
			expect(#d.goals).toBe(6)
			-- Away for a week: only the last 3 days are kept (9 waiting max).
			DailyGoals.refresh(d, 108, rules, picker(1))
			expect(#d.goals).toBe(9)
			for _, g in d.goals do
				expect(g.issuedDay >= 106).toBe(true)
			end
		end)

		it("reports progress, claims complete goals and opens the bonus chest", function()
			local d = fresh()
			d.day = 50
			d.goals = {
				{ id = "bosses", progress = 0, claimed = false, issuedDay = 50 },
				{ id = "chests", progress = 0, claimed = false, issuedDay = 50 },
				{ id = "bonus", progress = 0, claimed = false, issuedDay = 50 },
			}
			expect(DailyGoals.report(d, "bossKill", 1, cfg)).toEqual({ 1 })
			expect(DailyGoals.claim(d, 1, cfg)).toBe(false)
			DailyGoals.report(d, "bossKill", 5, cfg)
			expect(d.goals[1].progress).toBe(2)
			expect(DailyGoals.claim(d, 1, cfg)).toBe(true)
			expect(DailyGoals.claim(d, 1, cfg)).toBe(false)
			DailyGoals.report(d, "chestOpened", 3, cfg)
			DailyGoals.report(d, "bonusCleared", 1, cfg)
			expect(#DailyGoals.bonusReadyDays(d, 3)).toBe(0)
			DailyGoals.claim(d, 2, cfg)
			DailyGoals.claim(d, 3, cfg)
			expect(DailyGoals.bonusReadyDays(d, 3)).toEqual({ 50 })
			expect(DailyGoals.claimBonus(d, 3)).toBe(50)
			expect(DailyGoals.claimBonus(d, 3)).toBe(nil)
		end)
	end)
end
