--!strict
local WelcomeGifts = require("../../src/shared/Logic/WelcomeGifts")
local Config = require("../../src/shared/Config/WelcomeGifts")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local days = Config.Days

	describe("WelcomeGifts", function()
		it("advances by UTC day", function()
			expect(WelcomeGifts.dayNumber(0, 86400)).toBe(0)
			expect(WelcomeGifts.dayNumber(86399, 86400)).toBe(0)
			expect(WelcomeGifts.dayNumber(86400, 86400)).toBe(1)
		end)

		it("gives one gift per play day and previews tomorrow's", function()
			local save = { claimed = 0, lastClaimDay = 0 }
			local v = WelcomeGifts.state(save, 100, days)
			expect(v.canClaim).toBe(true)
			expect(v.today).toBe(1)
			expect(v.tomorrow).toBe(2)
			expect(WelcomeGifts.claim(save, 100, days)).toBe(1)
			-- same day: nothing more, but tomorrow's gift still shows
			expect(WelcomeGifts.claim(save, 100, days)).toBe(nil)
			v = WelcomeGifts.state(save, 100, days)
			expect(v.canClaim).toBe(false)
			expect(v.today).toBe(nil)
			expect(v.tomorrow).toBe(2)
		end)

		it("pauses on skipped days (play days, not calendar days)", function()
			local save = { claimed = 1, lastClaimDay = 100 }
			expect(WelcomeGifts.claim(save, 105, days)).toBe(2) -- 5 days later: just the next gift
			expect(save.lastClaimDay).toBe(105)
		end)

		it("finishes after the 7th gift", function()
			local save = { claimed = 0, lastClaimDay = 0 }
			for day = 1, days do
				expect(WelcomeGifts.claim(save, day, days)).toBe(day)
			end
			local v = WelcomeGifts.state(save, days + 1, days)
			expect(v.done).toBe(true)
			expect(v.canClaim).toBe(false)
			expect(v.tomorrow).toBe(nil)
			expect(WelcomeGifts.claim(save, days + 1, days)).toBe(nil)
			-- the last day previews nothing after it
			local sixth = { claimed = 6, lastClaimDay = 1 }
			local view = WelcomeGifts.state(sixth, 2, days)
			expect(view.today).toBe(7)
			expect(view.tomorrow).toBe(nil)
		end)

		it("never trusts a broken counter", function()
			local save = { claimed = 99, lastClaimDay = 0 }
			expect(WelcomeGifts.state(save, 5, days).done).toBe(true)
			expect(WelcomeGifts.claim(save, 5, days)).toBe(nil)
		end)
	end)
end
