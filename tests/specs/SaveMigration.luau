--!strict
local SaveMigration = require("../../src/shared/Logic/SaveMigration")
local Save = require("../../src/shared/Config/Save")
local Protocol = require("../../src/shared/Net/Protocol")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")
local UI = require("../../src/shared/Config/UI")
local Items = require("../../src/shared/Config/Items")
local Climb = require("../../src/shared/Config/Climb")

local ctx = { firstZoneId = Glimmerwood.ZoneOrder[1], sparkSlots = Protocol.SparkSlots }
-- What DataService passes from the Beta on (v3 needs the extra fields).
local ctx3 = {
	firstZoneId = Glimmerwood.ZoneOrder[1],
	sparkSlots = Protocol.SparkSlots,
	settingDefaults = UI.Settings.Defaults,
	freeStashTabLevel = Items.FreeStashTabLevel,
	climbUnlockBoss = Climb.UnlockBoss,
}

-- A real v2 (Alpha) save as the Alpha DataService wrote it: a level-21 Brann with gear and a
-- Legendary, a level-8 Mox, Stash items, Daily Goals, the cosmetics/purchases stubs.
local function v2Save(): any
	return {
		schemaVersion = 2,
		createdAt = 1764400000,
		lastLogin = 1764480000,
		gold = 12345,
		nextItemId = 58,
		activeHero = "brann",
		heroes = {
			brann = {
				level = 21,
				xp = 900,
				sparks = { attack = "B", skill1 = "A", special = "A", skill2 = "B" },
				gear = {
					Weapon = { id = 40, b = 18, r = 4, il = 16, s = { { 1, 210 }, { 3, 6 }, { 4, 5 } }, lp = 1 },
					Armor = { id = 41, b = 20, r = 3, il = 15, s = { { 2, 300 }, { 1, 40 }, { 5, 4 } } },
				},
			},
			mox = {
				level = 8,
				xp = 10,
				sparks = {},
				gear = { Weapon = { id = 50, b = 16, r = 2, il = 8, s = { { 1, 90 }, { 4, 3 } } } },
			},
		},
		bag = { { id = 55, b = 21, r = 2, il = 14, s = { { 1, 70 }, { 3, 4 } }, lk = true } },
		stash = { { id = 56, b = 23, r = 4, il = 12, s = { { 1, 60 }, { 2, 90 }, { 3, 5 } }, lp = 6 } },
		world = {
			unlockedZones = { gw1 = true, gw2 = true, gw3 = true },
			bossesBeaten = { crackshell = true, bristleback = true, puffcapMother = true, thornhorn = true },
			storyStep = 3,
			badLuckMeter = 2,
			zonesCleared = { gw1 = true, gw2 = true, gw3 = true },
			highestFloor = 0,
			legendariesFound = 2,
		},
		tutorial = {
			prologueDone = true,
			heroPicked = true,
			equipTaught = true,
			dodgeTaught = true,
			sparkTaught = true,
			lastRoom = "arena",
			scriptedLootGranted = { firstWeapon = true, eliteRare = true, bossRare = true, bossShower = true },
			unlocksSeen = { forge = true },
			funnel = { ["1"] = true },
			firstOpens = { map = true, forge = true },
			freeUpgradeUsed = true,
			legendaryTaught = true,
		},
		settings = {
			shake = "low",
			numbers = "all",
			autoSell = false,
			slowMotion = true,
			music = 0.25,
			sfx = 0.8,
			ui = 0.6,
			uiScale = 1.15,
		},
		flags = { cheatScore = 3 },
		daily = {
			day = 20400,
			goals = { { id = "bosses", progress = 1, claimed = false, issuedDay = 20400 } },
			bonusClaimed = {},
		},
		cosmetics = { owned = {}, equipped = {} },
		purchases = { stashTabs = 0, receiptIds = {} },
	}
end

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
		it("targets schema v4", function()
			expect(Save.SchemaVersion).toBe(4)
		end)

		it("v3 -> v4 adds an empty orb purse and keeps a real one", function()
			local data = v1Save()
			SaveMigration.migrate(data, 3, ctx3)
			expect(SaveMigration.migrate(data, 4, ctx3)).toBe(3)
			expect(data.orbs).toEqual({})
			data.orbs.swirl = 4
			data.schemaVersion = 3
			SaveMigration.migrate(data, 4, ctx3)
			expect(data.orbs.swirl).toBe(4)
		end)

		it("migrates v1 -> v2 without losing anything", function()
			local data = v1Save()
			local from = SaveMigration.migrate(data, 2, ctx)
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

		it("migrates a real v2 save -> v3 without losing anything", function()
			local data = v2Save()
			local from = SaveMigration.migrate(data, 3, ctx3)
			expect(from).toBe(2)
			expect(data.schemaVersion).toBe(3)
			-- everything the Alpha wrote is untouched
			expect(data.gold).toBe(12345)
			expect(data.nextItemId).toBe(58)
			expect(data.heroes.brann.gear.Weapon.lp).toBe(1)
			expect(data.heroes.brann.sparks).toEqual({ attack = "B", skill1 = "A", special = "A", skill2 = "B" })
			expect(data.heroes.mox.level).toBe(8)
			expect(#data.bag).toBe(1)
			expect(data.bag[1].lk).toBe(true)
			expect(data.stash[1].lp).toBe(6)
			expect(data.world.legendariesFound).toBe(2)
			expect(data.world.badLuckMeter).toBe(2)
			expect(data.daily.goals[1].id).toBe("bosses")
			expect(data.tutorial.firstOpens.forge).toBe(true)
			expect(data.flags.cheatScore).toBe(3)
			-- the player's own settings survive; only the new keys get defaults
			expect(data.settings.shake).toBe("low")
			expect(data.settings.autoSell).toBe(false)
			expect(data.settings.uiScale).toBe(1.15)
			expect(data.settings.colorBlind).toBe("off")
			expect(data.settings.buttonSize).toBe("M")
			expect(data.settings.lootSweep).toBe(true)
			expect(data.settings.autoAttack).toBe(false)
			-- new v3 sections
			expect(data.welcome).toEqual({ claimed = 0, lastClaimDay = 0 })
			expect(data.climb).toEqual({
				unlocked = false,
				bestFloor = 0,
				bestTime = 0,
				boardScore = 0,
				milestones = {},
			})
			expect(data.world.lanternWipes).toEqual({})
			expect(data.world.endingSeen).toBe(false)
			expect(data.tutorial.equipBestSeen).toBe(false)
			expect(data.founder).toBe(false) -- DataService grants it on the Beta login
			-- a level-21 hero already earned the free L20 Stash tab
			expect(data.purchases.freeStashTab).toBe(true)
			expect(data.purchases.supporter).toBe(false)
			expect(data.purchases.premiumPerk).toBe(false)
			expect(data.purchases.stashTabs).toBe(0)
		end)

		it("v2 -> v3 gives the free tab only at its level and unlocks the climb after the Queen", function()
			local data = v2Save()
			data.heroes.brann.level = 19
			data.world.bossesBeaten.queenClatterclaw = true
			SaveMigration.migrate(data, 3, ctx3)
			expect(data.purchases.freeStashTab).toBe(false)
			expect(data.climb.unlocked).toBe(true)
		end)

		it("migrates v1 straight to v3 and stays idempotent", function()
			local data = v1Save()
			expect(SaveMigration.migrate(data, 3, ctx3)).toBe(1)
			expect(data.schemaVersion).toBe(3)
			expect(data.daily).toEqual({ day = 0, goals = {}, bonusClaimed = {} })
			expect(data.welcome.claimed).toBe(0)
			local welcome = data.welcome
			expect(SaveMigration.migrate(data, 3, ctx3)).toBe(3)
			expect(data.welcome).toBe(welcome)
			-- a v2-era ctx (no v3 fields) still migrates safely
			local old = v2Save()
			SaveMigration.migrate(old, 3, ctx)
			expect(old.purchases.freeStashTab).toBe(false)
			expect(old.settings.colorBlind).toBe(nil)
			expect(old.climb.unlocked).toBe(false)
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
