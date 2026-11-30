--!strict
local Lantern = require("../../src/shared/Logic/Lantern")
local LanternCfg = require("../../src/shared/Config/Lantern")
local Enemies = require("../../src/shared/Config/Enemies")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local E = Enemies :: any

	describe("Lantern", function()
		it("lights after 2 wipes in a row on the same boss and resets on a win", function()
			local wipes: { [string]: number } = {}
			expect(Lantern.isActive(wipes, "thornhorn", LanternCfg.WipesNeeded, false)).toBe(false)
			Lantern.onWipe(wipes, "thornhorn")
			expect(Lantern.isActive(wipes, "thornhorn", LanternCfg.WipesNeeded, false)).toBe(false)
			expect(Lantern.onWipe(wipes, "thornhorn")).toBe(2)
			expect(Lantern.isActive(wipes, "thornhorn", LanternCfg.WipesNeeded, false)).toBe(true)
			expect(Lantern.isActive(wipes, "bristleback", LanternCfg.WipesNeeded, false)).toBe(false)
			Lantern.onWin(wipes, "thornhorn")
			expect(Lantern.isActive(wipes, "thornhorn", LanternCfg.WipesNeeded, false)).toBe(false)
		end)

		it("is never on in Prism Climb and never for Crack Keepers or the prologue boss", function()
			local wipes = { thornhorn = 5 }
			expect(Lantern.isActive(wipes, "thornhorn", LanternCfg.WipesNeeded, true)).toBe(false)
			expect(Lantern.isStoryBoss("thornhorn", E.thornhorn, LanternCfg.Excluded)).toBe(true)
			expect(Lantern.isStoryBoss("queenClatterclaw", E.queenClatterclaw, LanternCfg.Excluded)).toBe(true)
			expect(Lantern.isStoryBoss("keeperThornhorn", E.keeperThornhorn, LanternCfg.Excluded)).toBe(false)
			expect(Lantern.isStoryBoss("crackshell", E.crackshell, LanternCfg.Excluded)).toBe(false)
			expect(Lantern.isStoryBoss("crab", E.crab, LanternCfg.Excluded)).toBe(false)
		end)

		it("gives +25% Health and +15% Damage to the whole party", function()
			local h, d = Lantern.mults(true, LanternCfg.HealthMult, LanternCfg.DamageMult)
			expect(h).toBeCloseTo(1.25)
			expect(d).toBeCloseTo(1.15)
			local h0, d0 = Lantern.mults(false, LanternCfg.HealthMult, LanternCfg.DamageMult)
			expect(h0).toBe(1)
			expect(d0).toBe(1)
			expect(Lantern.partyActive({ 0, 2, 1 }, 2)).toBe(true)
			expect(Lantern.partyActive({ 1, 1 }, 2)).toBe(false)
		end)
	end)
end
