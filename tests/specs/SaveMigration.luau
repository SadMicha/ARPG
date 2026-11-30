--!strict
local SaveMigration = require("../../src/shared/Logic/SaveMigration")
local Save = require("../../src/shared/Config/Save")
local Protocol = require("../../src/shared/Net/Protocol")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")

local ctx = { firstZoneId = Glimmerwood.ZoneOrder[1], sparkSlots = Protocol.SparkSlots }

-- A v1 (MVP) save as DataService wrote it.
local function v1Save(): any
	return {
		schemaVersion = 1,
		createdAt = 1,
		lastLogin = 2,
		gold = 77,
		nextItemId = 9,
		activeHero = "brann",
		heroes = {
			brann = {
				level = 6,
				xp = 10,
				sparks = { attack = "A", junk = "Z" },
				gear = { Weapon = { id = 1, b = 2, r = 2, il = 1, s = { { 1, 36 } } } },
			},
		},
		bag = { { id = 2, b = 5, r = 1, il = 2, s = { { 2, 90 } } } },
		stash = { { id = 3, b = 7, r = 3, il = 4, s = { { 2, 100 } }, lk = true } },
		world = {
			unlockedZones = { arenaReplay = true },
			bossesBeaten = { crackshell = true },
			storyStep = 0,
			badLuckMeter = 0,
		},
		tutorial = {
			prologueDone = true,
			heroPicked = true,
			equipTaught = true,
			dodgeTaught = true,
			sparkTaught = false,
		},
		settings = { shake = "full" },
		flags = { cheatScore = 0 },
	}
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("SaveMigration", function()
		it("targets schema v2", function()
			expect(Save.SchemaVersion).toBe(2)
		end)

		it("migrates v1 -> v2 without losing anything", function()
			local data = v1Save()
			local from = SaveMigration.migrate(data, Save.SchemaVersion, ctx)
			expect(from).toBe(1)
			expect(data.schemaVersion).toBe(2)
			-- items, gold and progress untouched
			expect(data.gold).toBe(77)
			expect(#data.bag).toBe(1)
			expect(#data.stash).toBe(1)
			expect(data.stash[1].lk).toBe(true)
			expect(data.heroes.brann.gear.Weapon.id).toBe(1)
			expect(data.world.bossesBeaten.crackshell).toBe(true)
			expect(data.world.unlockedZones.arenaReplay).toBe(true)
			-- new v2 fields
			expect(data.world.unlockedZones.gw1).toBe(true)
			expect(data.world.zonesCleared).toEqual({})
			expect(data.world.highestFloor).toBe(0)
			expect(data.world.legendariesFound).toBe(0)
			expect(data.daily).toEqual({ day = 0, goals = {}, bonusClaimed = {} })
			expect(data.cosmetics).toEqual({ owned = {}, equipped = {} })
			expect(data.purchases).toEqual({ stashTabs = 0, receiptIds = {} })
			expect(data.tutorial.firstOpens).toEqual({})
			expect(data.tutorial.freeUpgradeUsed).toBe(false)
			-- Spark picks: real ones kept, garbage dropped
			expect(data.heroes.brann.sparks).toEqual({ attack = "A" })
		end)

		it("does not unlock Glimmerwood before the prologue is done", function()
			local data = v1Save()
			data.tutorial.prologueDone = false
			SaveMigration.migrate(data, 2, ctx)
			expect(data.world.unlockedZones.gw1).toBe(nil)
		end)

		it("is idempotent and keeps a newer version", function()
			local data = v1Save()
			SaveMigration.migrate(data, 2, ctx)
			local snapshot = data.daily
			expect(SaveMigration.migrate(data, 2, ctx)).toBe(2)
			expect(data.daily).toBe(snapshot)
			local newer = v1Save()
			newer.schemaVersion = 5
			SaveMigration.migrate(newer, 2, ctx)
			expect(newer.schemaVersion).toBe(5)
			expect(newer.daily).toBe(nil)
		end)

		it("repairs a v1 save with missing sections", function()
			local data: any = { schemaVersion = 1, heroes = { brann = "broken" } }
			SaveMigration.migrate(data, 2, ctx)
			expect(type(data.world)).toBe("table")
			expect(data.world.badLuckMeter).toBe(0)
			expect(type(data.tutorial.firstOpens)).toBe("table")
			expect(data.heroes.brann).toBe("broken") -- DataService.reconcile replaces it, not the migration
		end)

		it("counts Legendaries already owned", function()
			local data = v1Save()
			data.bag[2] = { id = 4, b = 1, r = 4, il = 9, s = { { 1, 50 } }, lp = 1 }
			SaveMigration.migrate(data, 2, ctx)
			expect(data.world.legendariesFound).toBe(1)
			expect(data.tutorial.legendaryTaught).toBe(true)
		end)
	end)
end
