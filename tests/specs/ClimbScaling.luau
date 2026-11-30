--!strict
local ClimbScaling = require("../../src/shared/Logic/ClimbScaling")
local RoomPlan = require("../../src/shared/Logic/RoomPlan")
local Rng = require("../../src/shared/Logic/Rng")
local Climb = require("../../src/shared/Config/Climb")
local Coralcrest = require("../../src/shared/Config/Coralcrest")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")
local Enemies = require("../../src/shared/Config/Enemies")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("ClimbScaling", function()
		it("scales Health and damage by 1 + 0.15 × (Floor − 1)", function()
			expect(ClimbScaling.mult(1, Climb.PerFloor)).toBe(1)
			expect(ClimbScaling.mult(10, Climb.PerFloor)).toBeCloseTo(2.35)
			expect(ClimbScaling.mult(0, Climb.PerFloor)).toBe(1) -- clamped, never below Floor 1
		end)

		it("opens one Floor at a time", function()
			expect(ClimbScaling.highestStartable(0, 1, 10)).toBe(1)
			expect(ClimbScaling.highestStartable(4, 1, 10)).toBe(5)
			expect(ClimbScaling.highestStartable(10, 1, 10)).toBe(10)
			expect(ClimbScaling.isValidFloor(1, 0, 1, 10)).toBe(true)
			expect(ClimbScaling.isValidFloor(2, 0, 1, 10)).toBe(false)
			expect(ClimbScaling.isValidFloor(5, 4, 1, 10)).toBe(true)
			expect(ClimbScaling.isValidFloor(11, 10, 1, 10)).toBe(false)
			expect(ClimbScaling.isValidFloor(0 / 0, 10, 1, 10)).toBe(false)
			expect(ClimbScaling.isValidFloor(2.5, 10, 1, 10)).toBe(false)
			expect(ClimbScaling.isValidFloor("3", 10, 1, 10)).toBe(false)
		end)

		it("gives more loot higher up", function()
			local L = Climb.Loot
			expect(ClimbScaling.lootItems(1, L.baseItems, L.floorsPerExtraItem)).toBe(4)
			expect(ClimbScaling.lootItems(2, L.baseItems, L.floorsPerExtraItem)).toBe(5)
			expect(ClimbScaling.lootItems(10, L.baseItems, L.floorsPerExtraItem)).toBe(9)
			expect(ClimbScaling.legendaryChance(1, L.legendaryBase, L.legendaryPerFloor)).toBeCloseTo(0.11)
			expect(ClimbScaling.legendaryChance(10, L.legendaryBase, L.legendaryPerFloor)).toBeCloseTo(0.2)
			expect(ClimbScaling.recommendedPower(3, 1000, 50)).toBe(1100)
		end)

		it("grants each milestone once and enrages keepers after 3 minutes", function()
			expect(ClimbScaling.milestoneFor(5, Climb.Milestones, {})).toBe("frameClimber")
			expect(ClimbScaling.milestoneFor(5, Climb.Milestones, { ["5"] = true })).toBe(nil)
			expect(ClimbScaling.milestoneFor(4, Climb.Milestones, {})).toBe(nil)
			expect(ClimbScaling.isEnraged(179, Climb.KeeperEnrageSeconds)).toBe(false)
			expect(ClimbScaling.isEnraged(180, Climb.KeeperEnrageSeconds)).toBe(true)
		end)

		it("picks a launch biome deterministically", function()
			expect(ClimbScaling.pickBiome(4, Climb.Biomes)).toBe(ClimbScaling.pickBiome(4, Climb.Biomes))
			local seen: { [string]: boolean } = {}
			for seed = 1, 10 do
				seen[ClimbScaling.pickBiome(seed, Climb.Biomes)] = true
			end
			expect(seen.Glimmerwood and seen.Coralcrest).toBe(true)
		end)

		it("plans a floor with RoomPlan: 4 dense rooms, no bonus, the Keeper on top", function()
			for _, pair in { { Glimmerwood, "keeperThornhorn" }, { Coralcrest, "keeperClatterclaw" } } do
				local biome, keeper = pair[1] :: any, pair[2] :: string
				local source = ClimbScaling.planSource(biome, Climb, keeper)
				local plan = RoomPlan.plan(Rng.new(77), source, Enemies, Climb.ZoneId, {
					seed = 77,
					level = Climb.BaseLevel,
					partySize = 1,
					originX = 1200,
					originZ = 0,
					enemiesPerExtra = Enemies.PartyEnemiesPerExtra,
				})
				expect(#plan.rooms).toBe(5)
				local arena = plan.rooms[5]
				expect(arena.kind).toBe("arena")
				expect(arena.packs[1].enemy).toBe(keeper)
				local elites = 0
				for _, room in plan.rooms do
					expect(room.kind ~= "bonus").toBe(true)
					for _, p in room.packs do
						if p.elite then
							elites += 1
						end
					end
				end
				expect(elites).toBe(4) -- 2 Elite rooms × 2 Elites
				-- the biome config itself is never changed
				expect(biome.Run.bonusChance).toBe(0.5)
			end
		end)
	end)
end
