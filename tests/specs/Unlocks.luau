--!strict
local Unlocks = require("../../src/shared/Logic/Unlocks")
local Progression = require("../../src/shared/Config/Progression")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Unlocks", function()
		it("scopes hero ids to the active hero", function()
			expect(Unlocks.isHeroId("skill1")).toBe(true)
			expect(Unlocks.isHeroId("slot:Charm")).toBe(true)
			expect(Unlocks.isHeroId("spark:skill1")).toBe(true)
			expect(Unlocks.isHeroId("forge")).toBe(false)
		end)

		it("opens account-wide systems by the highest hero level", function()
			local ladder = Progression.UnlockLadder :: any
			local need = Unlocks.levelFor(ladder, "forge")
			expect(need ~= nil).toBe(true)
			local n = need :: number
			-- A fresh second hero at L6 while the first is past the Forge level.
			expect(Unlocks.isUnlocked(n, "forge", 6, n)).toBe(true)
			expect(Unlocks.isUnlocked(n, "forge", 6, n - 1)).toBe(false)
			local superNeed = Unlocks.levelFor(ladder, "super") :: number
			expect(Unlocks.isUnlocked(superNeed, "super", superNeed - 1, 16)).toBe(false)
		end)

		it("counts the highest hero level", function()
			expect(Unlocks.highestLevel({ brann = { level = 10 }, mox = { level = 6 } })).toBe(10)
			expect(Unlocks.highestLevel(nil)).toBe(1)
			expect(Unlocks.isUnlocked(nil, "nothing", 99, 99)).toBe(false)
		end)
	end)
end
