--!strict
-- Ordered save migrations (06 §19.1). Pure, so tests run them on plain tables. DataService calls
-- SaveMigration.migrate(data, Save.SchemaVersion, ctx) on every load, before its reconcile pass.
-- Rules: Steps[v] turns a v save into v + 1; steps add or rename fields, never delete items; a save
-- written by a newer server keeps its higher version.

local SaveMigration = {}

export type Ctx = {
	firstZoneId: string, -- Config/Glimmerwood.ZoneOrder[1]: unlocked for players past the prologue
	sparkSlots: { string }, -- Protocol.SparkSlots
	-- v3 (all optional so a v2-era caller still migrates; missing = the safe default below)
	settingDefaults: { [string]: any }?, -- Config/UI.Settings.Defaults: fills only MISSING settings
	freeStashTabLevel: number?, -- Config/Items.FreeStashTabLevel: heroes already there get the tab
	climbUnlockBoss: string?, -- Config/Climb.UnlockBoss
}

local function ensureTable(parent: any, key: string): any
	if type(parent[key]) ~= "table" then
		parent[key] = {}
	end
	return parent[key]
end

local function countLegendaries(data: any): number
	local n = 0
	local function scan(list: any)
		if type(list) == "table" then
			for _, item in list do
				if type(item) == "table" and item.r == 4 and item.lp ~= nil then
					n += 1
				end
			end
		end
	end
	scan(data.bag)
	scan(data.stash)
	if type(data.heroes) == "table" then
		for _, hero in data.heroes do
			if type(hero) == "table" then
				scan(hero.gear)
			end
		end
	end
	return n
end

SaveMigration.Steps = {
	-- v1 (MVP) -> v2 (Alpha): Daily Goals, cosmetics stub, purchases, world progress, Spark tables,
	-- Simple Mode flags. Glimmerwood 1-1 opens for everyone who finished the prologue.
	[1] = function(data: any, ctx: Ctx)
		local world = ensureTable(data, "world")
		ensureTable(world, "unlockedZones")
		ensureTable(world, "bossesBeaten")
		ensureTable(world, "zonesCleared")
		if type(world.badLuckMeter) ~= "number" then
			world.badLuckMeter = 0
		end
		if type(world.storyStep) ~= "number" then
			world.storyStep = 0
		end
		world.highestFloor = if type(world.highestFloor) == "number" then world.highestFloor else 0
		world.legendariesFound = countLegendaries(data)

		local tutorial = ensureTable(data, "tutorial")
		ensureTable(tutorial, "firstOpens")
		if type(tutorial.freeUpgradeUsed) ~= "boolean" then
			tutorial.freeUpgradeUsed = false
		end
		if type(tutorial.legendaryTaught) ~= "boolean" then
			tutorial.legendaryTaught = world.legendariesFound > 0
		end
		if tutorial.prologueDone == true then
			world.unlockedZones[ctx.firstZoneId] = true
		end

		if type(data.heroes) == "table" then
			for _, hero in data.heroes do
				if type(hero) == "table" then
					local sparks = ensureTable(hero, "sparks")
					-- Keep only real picks; the MVP never wrote any, so this only drops garbage.
					for slot, pick in sparks do
						if not table.find(ctx.sparkSlots, slot) or (pick ~= "A" and pick ~= "B") then
							sparks[slot] = nil
						end
					end
				end
			end
		end

		local daily = ensureTable(data, "daily")
		if type(daily.day) ~= "number" then
			daily.day = 0
		end
		ensureTable(daily, "goals")
		ensureTable(daily, "bonusClaimed")

		local cosmetics = ensureTable(data, "cosmetics")
		ensureTable(cosmetics, "owned")
		ensureTable(cosmetics, "equipped")

		local purchases = ensureTable(data, "purchases")
		if type(purchases.stashTabs) ~= "number" then
			purchases.stashTabs = 0
		end
		ensureTable(purchases, "receiptIds")
	end,

	-- v2 (Alpha) -> v3 (Beta): Welcome Gifts, Prism Climb, Lumi's Lantern counters, the new settings,
	-- Equip Best flag, free L20 Stash tab, Supporter/Premium flags, Founder. Nothing is removed.
	[2] = function(data: any, ctx: Ctx)
		local world = ensureTable(data, "world")
		ensureTable(world, "bossesBeaten")
		ensureTable(world, "lanternWipes")
		if type(world.endingSeen) ~= "boolean" then
			world.endingSeen = false
		end
		if type(world.highestFloor) ~= "number" then
			world.highestFloor = 0
		end

		local tutorial = ensureTable(data, "tutorial")
		if type(tutorial.equipBestSeen) ~= "boolean" then
			tutorial.equipBestSeen = false
		end

		-- Only missing keys get a default: a player's own choices always survive.
		local settings = ensureTable(data, "settings")
		local defaults: { [string]: any } = ctx.settingDefaults or {}
		for key, value in defaults do
			if settings[key] == nil then
				settings[key] = if type(value) == "table" then table.clone(value) else value
			end
		end

		local purchases = ensureTable(data, "purchases")
		if type(purchases.stashTabs) ~= "number" then
			purchases.stashTabs = 0
		end
		ensureTable(purchases, "receiptIds")
		if type(purchases.supporter) ~= "boolean" then
			purchases.supporter = false
		end
		if type(purchases.premiumPerk) ~= "boolean" then
			purchases.premiumPerk = false
		end
		if type(purchases.freeStashTab) ~= "boolean" then
			-- v2 had no free tab yet; anyone already at the level gets it now (03 §6).
			local need = ctx.freeStashTabLevel or math.huge
			local highest = 0
			if type(data.heroes) == "table" then
				for _, hero in data.heroes do
					if type(hero) == "table" and type(hero.level) == "number" then
						highest = math.max(highest, hero.level)
					end
				end
			end
			purchases.freeStashTab = highest >= need
		end

		local cosmetics = ensureTable(data, "cosmetics")
		ensureTable(cosmetics, "owned")
		ensureTable(cosmetics, "equipped")

		local welcome = ensureTable(data, "welcome")
		if type(welcome.claimed) ~= "number" then
			welcome.claimed = 0
		end
		if type(welcome.lastClaimDay) ~= "number" then
			welcome.lastClaimDay = 0
		end

		local climb = ensureTable(data, "climb")
		if type(climb.unlocked) ~= "boolean" then
			climb.unlocked = ctx.climbUnlockBoss ~= nil and world.bossesBeaten[ctx.climbUnlockBoss] == true
		end
		if type(climb.bestFloor) ~= "number" then
			climb.bestFloor = world.highestFloor
		end
		if type(climb.bestTime) ~= "number" then
			climb.bestTime = 0
		end
		if type(climb.boardScore) ~= "number" then
			climb.boardScore = 0
		end
		ensureTable(climb, "milestones")

		-- Granted on the next Beta login by DataService (Config/Beta), not by the migration.
		if type(data.founder) ~= "boolean" then
			data.founder = false
		end
	end,

	-- v3 -> v4 (10 §3): the Orb purse { [orbKey]: count }. Empty for everyone; orbs only drop.
	[3] = function(data: any, _ctx: Ctx)
		ensureTable(data, "orbs")
	end,
}

-- Returns the version the save had before migrating.
function SaveMigration.migrate(data: any, targetVersion: number, ctx: Ctx): number
	local original = tonumber(data.schemaVersion) or 1
	local version = original
	while version < targetVersion do
		local step = SaveMigration.Steps[version]
		if step then
			step(data, ctx)
		end
		version += 1
	end
	data.schemaVersion = math.max(version, original)
	return original
end

return SaveMigration
