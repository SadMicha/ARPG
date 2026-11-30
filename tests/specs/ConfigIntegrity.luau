--!strict
-- Cross-checks the Config tables against each other, the design docs and the wire protocol,
-- so a typo in data fails CI instead of a playtest.
local Protocol = require("../../src/shared/Net/Protocol")
local Heroes = require("../../src/shared/Config/Heroes")
local Skills = require("../../src/shared/Config/Skills")
local Combat = require("../../src/shared/Config/Combat")
local Enemies = require("../../src/shared/Config/Enemies")
local Items = require("../../src/shared/Config/Items")
local Loot = require("../../src/shared/Config/Loot")
local Progression = require("../../src/shared/Config/Progression")
local Budgets = require("../../src/shared/Config/Budgets")
local Palette = require("../../src/shared/Config/Palette")
local Zones = require("../../src/shared/Config/Zones")
local Lighting = require("../../src/shared/Config/Lighting")
local UI = require("../../src/shared/Config/UI")
local Save = require("../../src/shared/Config/Save")
local Places = require("../../src/shared/Config/Places")
local CombatEventCodec = require("../../src/shared/Logic/CombatEventCodec")
local SnapshotCodec = require("../../src/shared/Logic/SnapshotCodec")
local Power = require("../../src/shared/Logic/Power")
local Damage = require("../../src/shared/Logic/Damage")

local function wordCount(s: string): number
	local n = 0
	for _ in string.gmatch(s, "%S+") do
		n += 1
	end
	return n
end

local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Config integrity", function()
		it("keeps codec flag constants equal to Protocol", function()
			expect(CombatEventCodec.KIND_DAMAGE).toBe(Protocol.CombatEventKind.Damage)
			expect(CombatEventCodec.FLAG_CRIT).toBe(Protocol.CombatFlag.Crit)
			expect(CombatEventCodec.FLAG_MINE).toBe(Protocol.CombatFlag.Mine)
			expect(CombatEventCodec.FLAG_ALLY).toBe(Protocol.CombatFlag.Ally)
			expect(CombatEventCodec.FLAG_BOSS).toBe(Protocol.CombatFlag.Boss)
			local all = 0
			for _, bit in Protocol.EntityFlag do
				all += bit
			end
			expect(all).toBeLessThanOrEqual(255)
			for _, s in Protocol.EntityState do
				expect(s).toBeLessThanOrEqual(255)
			end
		end)

		it("keeps the unreliable budget at 800 B", function()
			expect(Budgets.MaxUnreliableBytes).toBeLessThanOrEqual(800)
			expect(SnapshotCodec.maxPerChunk(Budgets.MaxUnreliableBytes)).toBeGreaterThanOrEqual(
				Budgets.MaxActiveEnemies + Budgets.MaxSummonsPerServer
			)
		end)

		it("gives every playable hero four valid skills on the right slots", function()
			for _, heroId in Heroes.Playable do
				local brann = (Heroes :: any)[heroId]
				expect(brann.playable).toBe(true)
				for _, slotKey in Protocol.SlotKey do
					local id = (brann.skills :: any)[slotKey]
					local def = (Skills :: any)[id]
					expect(def ~= nil).toBe(true)
					expect(def.slot).toBe(slotKey)
					expect(wordCount(def.description)).toBeLessThanOrEqual(15)
					if slotKey ~= "attack" then
						expect(def.cooldown >= 5 and def.cooldown <= 30).toBe(true)
					else
						expect(def.interval ~= nil).toBe(true)
					end
				end
			end
		end)

		it("has valid item bases and stats", function()
			local slotSet = {}
			for _, s in Items.Slots do
				slotSet[s] = true
			end
			expect(Items.Slots).toEqual(Protocol.GearSlots)
			for _, base in Items.Bases do
				expect(slotSet[base.slot]).toBe(true)
				expect((base.weaponType ~= nil) == (base.slot == "Weapon")).toBe(true)
			end
			expect(#Items.Stats).toBe(count(Protocol.Stat))
			expect(#Items.PowerWeights).toBe(#Items.Stats)
			expect(Items.Stats[Protocol.Stat.Damage].key).toBe("Damage")
			expect(Items.Stats[Protocol.Stat.MoveSpeed].key).toBe("MoveSpeed")
			for slot, list in Items.ExtraStats do
				for _, idx in list do
					if idx == Protocol.Stat.MoveSpeed then
						expect(slot == "Boots" or slot == "Charm").toBe(true)
					end
				end
			end
			for slot, level in Items.SlotUnlockLevel do
				expect(slotSet[slot]).toBe(true)
				local found = false
				for _, step in Progression.UnlockLadder do
					if table.find(step.quiet, "slot:" .. slot) then
						expect(step.level).toBe(level)
						found = true
					end
				end
				expect(found).toBe(true)
			end
		end)

		it("makes the first drop show ▲ +40 against every hero's starter weapon", function()
			local first = Loot.Scripted.firstWeapon
			for _, heroId in Heroes.Playable do
				local hero = (Heroes :: any)[heroId]
				local starter = hero.starterGear.Weapon
				local base = (first.baseByHero :: any)[heroId]
				expect(Items.Bases[starter.b].weaponType).toBe(hero.weaponType)
				expect(Items.Bases[base].weaponType).toBe(hero.weaponType)
				expect(Items.WeaponTypeByHero[heroId]).toBe(hero.weaponType)
				local worn = Power.itemPower(starter, Items.PowerWeights, Items.LegendaryPowerBonus)
				local new = Power.itemPower(
					{ r = first.rarity, s = first.stats } :: any,
					Items.PowerWeights,
					Items.LegendaryPowerBonus
				)
				expect(new - worn).toBe(40)
			end
			expect(first.base).toBe(first.baseByHero.brann)
			expect(#first.stats).toBe(Items.LinesByRarity[first.rarity])
		end)

		it("has consistent loot tables", function()
			local sum = 0
			for _, w in Loot.RarityWeights do
				sum += w
			end
			expect(sum).toBeCloseTo(100)
			for _, source in Loot.Sources do
				if source.gold then
					expect((Loot.Gold :: any)[source.gold] ~= nil).toBe(true)
				end
			end
			for _, key in { "crab", "brute", "crackshell" } do
				local e = (Enemies :: any)[key]
				expect((Loot.Sources :: any)[e.drop] ~= nil).toBe(true)
			end
			expect((Loot.Sources :: any)[Enemies.Elite.drop] ~= nil).toBe(true)
			for key, s in Loot.Scripted do
				expect(s.key).toBe(key)
			end
		end)

		it("has unique enemy type ids and readable telegraphs", function()
			for typeId, key in Enemies.TypeIdToKey do
				local e = (Enemies :: any)[key]
				expect(e.typeId).toBe(typeId)
				expect(typeId >= 1 and typeId <= 255).toBe(true)
			end
			for _, key in { "crab", "brute" } do
				local e = (Enemies :: any)[key]
				expect(e.attack.telegraph).toBeGreaterThanOrEqual(0.5)
			end
			-- Boss telegraphs >= 1 s and no hit above 60% of Brann's Health at the boss level.
			local boss = Enemies.crackshell
			local brannHp = Damage.maxHealth(Heroes.brann.startHealth, boss.level, Combat.HealthPerLevel, 0)
			for _, atk in boss.attacks do
				local windup = (atk :: any).telegraph or ((atk :: any).follow + (atk :: any).lock)
				expect(windup).toBeGreaterThanOrEqual(1)
				expect(atk.damage).toBeLessThanOrEqual(brannHp * 0.6)
			end
			expect(#Enemies.Elite.Modifiers).toBeGreaterThanOrEqual(1)
		end)

		it("has a prompt row for every tutorial beat, each <= 8 words", function()
			expect(#Zones.Beats).toBe(count(Protocol.TutorialBeat))
			for key, id in Protocol.TutorialBeat do
				local beat = Zones.Beats[id]
				expect(beat.key).toBe(key)
				local prompt = (beat :: any).prompt
				if prompt then
					expect(wordCount(prompt)).toBeLessThanOrEqual(8)
				end
			end
		end)

		it("builds a consistent prologue", function()
			local P = Zones.Prologue
			for _, roomId in P.RoomOrder do
				local room = (P.Rooms :: any)[roomId]
				expect(room ~= nil).toBe(true)
				expect(room.id).toBe(roomId)
				-- the floor sits inside the bounds, and the entrance on the floor or path
				local f, b = room.floor, room.bounds
				expect(math.abs(f[1] - b[1]) + f[3] / 2 <= b[3] / 2 + 1e-6).toBe(true)
				expect(math.abs(f[2] - b[2]) + f[4] / 2 <= b[4] / 2 + 1e-6).toBe(true)
				expect(math.abs(room.entrance[1] - b[1]) <= b[3] / 2).toBe(true)
				expect(math.abs(room.entrance[2] - b[2]) <= b[4] / 2).toBe(true)
				expect(math.abs(b[1]) + b[3] / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
				expect(math.abs(b[2]) + b[4] / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
				expect((P.LevelCeilings :: any)[roomId] ~= nil).toBe(true)
			end
			for roomId, waves in P.Waves do
				local room = (P.Rooms :: any)[roomId]
				expect(room ~= nil).toBe(true)
				for _, wave in waves :: { any } do
					local total = 0
					for _, spawn in wave.spawns do
						expect((Enemies :: any)[spawn.enemy] ~= nil).toBe(true)
						local fl = room.floor
						expect(math.abs(spawn.at[1] - fl[1]) <= fl[3] / 2).toBe(true)
						expect(math.abs(spawn.at[2] - fl[2]) <= fl[4] / 2).toBe(true)
						total += spawn.count
					end
					expect(total).toBeLessThanOrEqual(Budgets.MaxActiveEnemies)
					if wave.scriptedDropOnLast then
						expect((Loot.Scripted :: any)[wave.scriptedDropOnLast] ~= nil).toBe(true)
					end
					if wave.beat then
						expect((Protocol.TutorialBeat :: any)[wave.beat] ~= nil).toBe(true)
					end
				end
			end
			expect(math.abs(Zones.HubStub.floor[1]) + Zones.HubStub.floor[3] / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
		end)

		it("follows the unlock ladder from 05 §3", function()
			local last = 0
			for _, step in Progression.UnlockLadder do
				expect(step.level).toBeGreaterThan(last)
				last = step.level
				if (step :: any).toast then
					expect(wordCount((step :: any).toast)).toBeLessThanOrEqual(8)
				end
			end
			local function levelOf(id: string): number
				for _, step in Progression.UnlockLadder do
					if table.find(step.system, id) or table.find(step.quiet, id) then
						return step.level
					end
				end
				return -1
			end
			expect(levelOf("attack")).toBe(1)
			expect(levelOf("dodge")).toBe(1)
			expect(levelOf("skill1")).toBe(2)
			expect(levelOf("skill2")).toBe(4)
			expect(levelOf("super")).toBe(6)
			expect(levelOf("party")).toBe(7)
			expect(levelOf("sparks")).toBe(8)
			expect(levelOf("forge")).toBe(9)
			expect(levelOf("shop")).toBe(15)
		end)

		it("uses valid hex colors", function()
			local function check(v: any)
				if type(v) == "string" and string.sub(v, 1, 1) == "#" then
					expect(string.match(v, "^#%x%x%x%x%x%x$") ~= nil).toBe(true)
				elseif type(v) == "table" then
					for _, inner in v do
						check(inner)
					end
				end
			end
			check(Palette)
			check(Lighting)
			expect(#Palette.Rarity).toBe(count(Protocol.Rarity))
		end)

		it("keeps toast copy short and settings in range", function()
			for _, text in UI.Toasts do
				expect(wordCount(text)).toBeLessThanOrEqual(UI.Prompt.maxWords)
			end
			local range = UI.Settings.uiScaleRange
			for _, step in UI.Settings.uiScaleSteps do
				expect(step >= range[1] and step <= range[2]).toBe(true)
			end
			for _, step in UI.Settings.volumeSteps do
				expect(step >= 0 and step <= 1).toBe(true)
			end
			expect(Protocol.SettingKeys.uiScale).toBe("number")
		end)

		it("shares one auto-aim reach and keeps the place rules", function()
			expect(Combat.AutoAim.defaultReach > 0 and Combat.AutoAim.defaultReach <= 1).toBe(true)
			expect(Places.HubPlaceId).toBe(Places.PlaceIds.Hub)
			expect(Places.PrologueMaxPlayers).toBe(1)
			expect(Places.MaxPlayers.Prologue).toBe(1)
			expect(Places.MaxPlayers.Hub).toBe(24)
			expect(Places.MaxPlayers.Run).toBe(4)
			expect(Places.Teleport.retries).toBe(2)
			expect(#Places.Teleport.backoff).toBe(Places.Teleport.retries)
			for _, kind in Places.Kinds do
				expect((Places.Hosts :: any)[kind] ~= nil).toBe(true)
			end
			-- A release write may retry for a whole lease; a load must give up before the lease does.
			expect(Save.StoreWaitSeconds).toBeLessThan(Save.LockLeaseSeconds)
			expect(Save.ShutdownBudgetSeconds).toBeLessThan(30)
		end)
	end)
end
