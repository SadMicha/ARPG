--!strict
local PartyScaling = require("../../src/shared/Logic/PartyScaling")
local Enemies = require("../../src/shared/Config/Enemies")
local Progression = require("../../src/shared/Config/Progression")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("PartyScaling", function()
		it("matches the 04 §7.3 table for 4 players", function()
			expect(PartyScaling.healthMult(1, Enemies.PartyHpPerExtra)).toBeCloseTo(1)
			expect(PartyScaling.healthMult(4, Enemies.PartyHpPerExtra)).toBeCloseTo(3.1)
			expect(PartyScaling.healthMult(4, Enemies.BossPartyHpPerExtra)).toBeCloseTo(3.4)
			expect(PartyScaling.healthMult(9, Enemies.PartyHpPerExtra)).toBeCloseTo(3.1) -- clamped to 4
			expect(PartyScaling.enemyCount(20, 4, Enemies.PartyEnemiesPerExtra)).toBe(29) -- ~+45%
			expect(PartyScaling.enemyCount(20, 1, Enemies.PartyEnemiesPerExtra)).toBe(20)
		end)

		it("queues extras above the active cap", function()
			local now, later = PartyScaling.splitByCap(12, 35, 40)
			expect(now).toBe(5)
			expect(later).toBe(7)
			now, later = PartyScaling.splitByCap(3, 45, 40)
			expect(now).toBe(0)
			expect(later).toBe(3)
		end)

		it("gives +10% XP per extra member up to +30%", function()
			local per, max = Progression.PartyXpPerMember, Progression.PartyXpMax
			expect(PartyScaling.xpMult(1, per, max)).toBeCloseTo(1)
			expect(PartyScaling.xpMult(2, per, max)).toBeCloseTo(1.1)
			expect(PartyScaling.xpMult(4, per, max)).toBeCloseTo(1.3)
		end)

		it("clamps the zone level and raises low members", function()
			expect(PartyScaling.zoneLevel(3, 6, 16)).toBe(6)
			expect(PartyScaling.zoneLevel(11, 6, 16)).toBe(11)
			expect(PartyScaling.zoneLevel(25, 6, 16)).toBe(16)
			expect(PartyScaling.raisedLevel(7, 12)).toBe(12)
			expect(PartyScaling.raisedLevel(14, 12)).toBe(14)
			expect(PartyScaling.catchUpMult(6, 12, Progression.CatchUpLevels, Progression.CatchUpMult)).toBe(2)
			expect(PartyScaling.catchUpMult(7, 12, Progression.CatchUpLevels, Progression.CatchUpMult)).toBe(1)
		end)
	end)
end
