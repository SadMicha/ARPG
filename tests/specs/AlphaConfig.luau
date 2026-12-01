--!strict
-- Cross-checks the Alpha Config tables (Mox, Sparks, Legendaries, Glimmerwood, hub, Daily Goals,
-- parties, ladder, audio) against each other and the design rules, so a data typo fails CI.
local Protocol = require("../../src/shared/Net/Protocol")
local Heroes = require("../../src/shared/Config/Heroes")
local Skills = require("../../src/shared/Config/Skills")
local Sparks = require("../../src/shared/Config/Sparks")
local Summons = require("../../src/shared/Config/Summons")
local Legendaries = require("../../src/shared/Config/Legendaries")
local Enemies = require("../../src/shared/Config/Enemies")
local Combat = require("../../src/shared/Config/Combat")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")
local Hub = require("../../src/shared/Config/Hub")
local Lumi = require("../../src/shared/Config/Lumi")
local Daily = require("../../src/shared/Config/Daily")
local Social = require("../../src/shared/Config/Social")
local Forge = require("../../src/shared/Config/Forge")
local Progression = require("../../src/shared/Config/Progression")
local Items = require("../../src/shared/Config/Items")
local Loot = require("../../src/shared/Config/Loot")
local Audio = require("../../src/shared/Config/Audio")
local Lighting = require("../../src/shared/Config/Lighting")
local Palette = require("../../src/shared/Config/Palette")
local Places = require("../../src/shared/Config/Places")
local UI = require("../../src/shared/Config/UI")
local AssetIds = require("../../src/shared/Assets/AssetIds")
local Budgets = require("../../src/shared/Config/Budgets")
local SparkLogic = require("../../src/shared/Logic/Sparks")
local Legendary = require("../../src/shared/Logic/Legendary")

local function words(s: string): number
	local n = 0
	for _ in string.gmatch(s, "%S+") do
		n += 1
	end
	return n
end

local function ladderLevel(id: string): number
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return step.level
		end
	end
	return -1
end

local function inBox(x: number, z: number, cx: number, cz: number, sx: number, sz: number, margin: number): boolean
	return math.abs(x - cx) <= sx / 2 + margin and math.abs(z - cz) <= sz / 2 + margin
end

local function minHeroHealth(): number
	local m = math.huge
	for _, id in Heroes.Playable do
		m = math.min(m, (Heroes :: any)[id].startHealth)
	end
	return m
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Alpha config", function()
		it("has Mox playable with a Gizmo summon and a wrench", function()
			local mox = Heroes.mox :: any
			expect(table.find(Heroes.Playable, "mox") ~= nil).toBe(true)
			expect((Summons :: any)[mox.special.summon].isGizmo).toBe(true)
			expect(mox.special.rebuildSeconds).toBe(5)
			expect(Heroes.SecondHeroStartLevel).toBe(ladderLevel("secondHero"))
			for _, id in Heroes.Playable do
				expect(Items.WeaponTypeByHero[id]).toBe((Heroes :: any)[id].weaponType)
			end
		end)

		it("schedules 5 Sparks per hero with word-only cards that match the ladder", function()
			for _, heroId in Heroes.Playable do
				local hs = (Sparks :: any)[heroId]
				local hero = (Heroes :: any)[heroId]
				for _, slot in Protocol.SparkSlots do
					local def = hs[slot]
					expect(def ~= nil).toBe(true)
					expect(def.slot).toBe(slot)
					expect(def.level).toBe((Sparks.Schedule :: any)[slot])
					expect(ladderLevel("spark:" .. slot)).toBe(def.level)
					local base = if slot == "special" then hero.special else (Skills :: any)[hero.skills[slot]]
					for _, pick in { "A", "B" } do
						local o = def[pick]
						expect(SparkLogic.cardTextOk(o.text, Sparks.MaxWords, Sparks.BannedWords)).toBe(true)
						expect(words(o.name)).toBeLessThanOrEqual(3)
						expect((AssetIds.Images :: any)[o.icon]).toBe(0)
						for field in o.mul or {} do
							expect(type(base[field])).toBe("number")
						end
						-- A Spark changes only its own skill: it may not touch cooldown or slot (02 §8.4).
						for field in o.set or {} do
							expect(field ~= "slot" and field ~= "id" and field ~= "cooldown").toBe(true)
						end
					end
				end
			end
			expect(ladderLevel("sparks")).toBe(8)
			expect(ladderLevel("specialSpark")).toBe(16)
		end)

		it("keeps Mox's skills inside the cooldown and summon rules", function()
			for _, id in { "BoltWrench", "TurretPop", "MagnetMine", "MegaGizmo" } do
				local def = (Skills :: any)[id]
				expect(words(def.description)).toBeLessThanOrEqual(15)
				if def.summon then
					expect((Summons :: any)[def.summon] ~= nil).toBe(true)
				end
			end
			expect(Skills.BoltWrench.projectiles).toBeLessThanOrEqual(Budgets.MaxProjectilesPerCast)
			expect(Summons.turret.duration).toBe(10)
		end)

		it("defines the first 6 Legendaries correctly", function()
			-- Append-only: the Alpha six keep their lp indices (Beta appends 6 more, BetaConfig checks them).
			expect(#Legendaries.List >= 6).toBe(true)
			local alphaIds = {
				"ThundernapHammer",
				"QuakestepBoots",
				"TinkersApron",
				"PocketWorkshop",
				"TwinsparkGloves",
				"PrismcatchCharm",
			}
			for lp, id in alphaIds do
				expect(Legendaries.List[lp].id).toBe(id)
			end
			local ids = {}
			local kinds = {}
			for _, k in Legendary.Kind do
				kinds[k] = true
			end
			local universal, perHero = 0, {}
			for _, def in Legendaries.List :: { any } do
				expect(ids[def.id]).toBe(nil)
				ids[def.id] = true
				expect(table.find(Protocol.GearSlots, def.slot) ~= nil).toBe(true)
				expect(words(def.text)).toBeLessThanOrEqual(Legendaries.MaxTextWords)
				expect(string.find(def.text, "%%")).toBe(nil) -- no "+X%" powers (03 §4.1)
				expect(kinds[def.effect.kind]).toBe(true)
				if def.hero then
					expect(table.find(Heroes.Playable, def.hero) ~= nil).toBe(true)
					perHero[def.hero] = (perHero[def.hero] or 0) + 1
					if def.effect.skill then
						local hero = (Heroes :: any)[def.hero]
						local owns = false
						for _, skillId in hero.skills do
							owns = owns or skillId == def.effect.skill
						end
						expect(owns).toBe(true)
					end
				else
					universal += 1
				end
			end
			expect(universal >= 1 and perHero.brann >= 1 and perHero.mox >= 1).toBe(true)
			expect(Loot.LegendariesEnabled).toBe(true)
			expect((Enemies :: any)[Loot.FirstLegendaryBoss].firstKillLegendary).toBe(true)
		end)

		it("has all 7 archetypes on shared rigs with readable telegraphs", function()
			local seen: { [string]: boolean } = {}
			local summonIds = Summons.TypeIdToKey :: any
			local minHp = minHeroHealth()
			expect(Enemies.DamagePerLevel).toBe(Combat.HealthPerLevel) -- so damage/Health ratios hold at every level
			for typeId, key in Enemies.TypeIdToKey do
				local e = (Enemies :: any)[key]
				expect(e.typeId).toBe(typeId)
				expect(summonIds[typeId]).toBe(nil)
				expect(e.rig == "Boss" or table.find(Enemies.Rigs, e.rig) ~= nil).toBe(true)
				expect((Loot.Sources :: any)[e.drop] ~= nil).toBe(true)
				if e.biome == "Glimmerwood" and not e.boss and not e.miniBoss then
					seen[e.archetype] = true
					local a = e.attack
					if a.damage > 0.1 * minHp then
						expect(a.telegraph).toBeGreaterThanOrEqual(Enemies.AI.minTelegraph)
					end
					if a.enemy then
						expect((Enemies :: any)[a.enemy] ~= nil).toBe(true)
					end
				end
			end
			for _, rig in Enemies.Rigs do
				expect(seen[rig]).toBe(true)
			end
		end)

		it("keeps bosses and mini-bosses fair (01 §13)", function()
			local minHp = minHeroHealth()
			for _, key in { "bristleback", "puffcapMother", "thornhorn" } do
				local b = (Enemies :: any)[key]
				local n = 0
				for _, atk in b.attacks do
					n += 1
					expect(atk.telegraph).toBeGreaterThanOrEqual(Enemies.AI.minBossTelegraph)
					expect(atk.damage).toBeLessThanOrEqual(minHp * 0.6)
				end
				expect(#b.phases).toBeLessThanOrEqual(3)
				expect(Lumi.BossCards[key] ~= nil).toBe(true)
				if b.miniBoss then
					expect(n).toBe(3)
					expect(Enemies.Elite.Modifiers[b.modifier] ~= nil).toBe(true)
					expect(b.drop).toBe("miniboss")
				else
					expect(n >= 3 and n <= 5).toBe(true)
					-- each phase adds exactly one attack
					expect(#b.phaseAttacks).toBe(#b.phases)
					for k = 2, #b.phaseAttacks do
						expect(#b.phaseAttacks[k]).toBe(1)
					end
				end
			end
			expect(#Enemies.Elite.Modifiers).toBeGreaterThanOrEqual(2)
			expect(Enemies.Elite.ModifiersPerElite).toBe(1)
		end)

		it("builds Glimmerwood from valid zones and layouts", function()
			local G = Glimmerwood
			for i, zoneId in G.ZoneOrder do
				local z = (G.Zones :: any)[zoneId]
				expect(z.id).toBe(zoneId)
				expect(z.next).toBe(G.ZoneOrder[i + 1])
				expect(z.baseLevel >= G.Biome.minLevel and z.baseLevel <= G.Biome.levelCap).toBe(true)
				local boss = (Enemies :: any)[z.boss]
				expect(boss.boss == true or boss.miniBoss == true).toBe(true)
				expect(words(Lumi.Zones[zoneId])).toBeLessThanOrEqual(Lumi.MaxWords)
				expect(#z.packs).toBeGreaterThanOrEqual(5)
				for _, p in z.packs do
					expect((Enemies :: any)[p.enemy] ~= nil).toBe(true)
					if p.extra then
						expect((Enemies :: any)[p.extra.enemy] ~= nil).toBe(true)
					end
				end
				for _, key in z.elites do
					expect((Enemies :: any)[key] ~= nil).toBe(true)
				end
			end
			expect(#G.Layouts).toBe(5)
			local ids = {}
			for _, l in G.Layouts :: { any } do
				expect(ids[l.id]).toBe(nil)
				ids[l.id] = true
				local sx, sz = l.size[1], l.size[2]
				expect(sx <= 70 and sz <= 70).toBe(true)
				expect(#l.packSpots).toBeGreaterThanOrEqual(G.Run.eliteCount[2] + G.Run.eliteRoomPacks)
				expect(l.entrance[2] <= sz / 2 and l.entrance[2] >= sz / 2 - 6).toBe(true)
				expect(l.exit[2]).toBe(-sz / 2)
				expect(l.trail[1]).toEqual(l.entrance)
				expect(l.trail[#l.trail]).toEqual(l.exit)
				for _, spot in l.packSpots do
					expect(inBox(spot[1], spot[2], 0, 0, sx, sz, 0)).toBe(true)
				end
				-- Props sit on the floor and never block the trail, a pack spot or a door.
				for _, prop in l.props do
					local px, pz, psx, psz = prop.x, prop.z, prop.sizeX, prop.sizeZ
					expect(inBox(px, pz, 0, 0, sx - psx, sz - psz, 0)).toBe(true)
					local margin = 1.5
					for _, spot in l.packSpots do
						expect(inBox(spot[1], spot[2], px, pz, psx, psz, margin)).toBe(false)
					end
					for k = 1, #l.trail - 1 do
						local a, b = l.trail[k], l.trail[k + 1]
						for step = 0, 40 do
							local f = step / 40
							local x, z = a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f
							expect(inBox(x, z, px, pz, psx, psz, margin)).toBe(false)
						end
					end
				end
			end
			for _, kind in G.Bonus.Kinds do
				local found = false
				for _, v in Protocol.BonusKind do
					found = found or v == kind
				end
				expect(found).toBe(true)
				expect((G.Bonus :: any)[kind] ~= nil).toBe(true)
			end
			expect(G.Arena.size[1] >= 50 and G.Arena.size[1] <= 70).toBe(true)
			expect((Loot.Gold :: any)[G.FirstClear.gold] ~= nil).toBe(true)
			expect((Lighting.Presets :: any)[G.Biome.lighting] ~= nil).toBe(true)
			expect((Palette :: any)[G.Biome.palette] ~= nil).toBe(true)
			expect((Audio.Tracks :: any)[G.Biome.music] ~= nil).toBe(true)
		end)

		it("lays out Lumen Square with 6 stations a short walk from the spawn", function()
			local n = 0
			for _, id in Protocol.StationId do
				local st = (Hub.Stations :: any)[id]
				expect(st ~= nil).toBe(true)
				expect(st.id).toBe(id)
				expect(table.find(Hub.StationOrder, id) ~= nil).toBe(true)
				local level = ladderLevel(st.unlock)
				expect(level > 0).toBe(true)
				local dim = table.find(Hub.FirstArrivalDim, id) ~= nil
				expect(dim).toBe(level > 6)
				local walk = math.sqrt((st.pos[1] - Hub.spawn[1]) ^ 2 + (st.pos[2] - Hub.spawn[2]) ^ 2)
				expect(walk / Combat.HubMoveSpeed).toBeLessThanOrEqual(15)
				local b = Hub.bounds
				expect(inBox(st.pos[1], st.pos[2], b[1], b[2], b[3], b[4], 0)).toBe(true)
				n += 1
			end
			expect(n).toBe(6)
			expect(#Hub.FirstArrivalDim).toBe(3)
			expect(Hub.Stations.shop.placeholder).toBe(false) -- [v3] the Shop is live in the Beta
			for _, text in Lumi.Hub do
				expect(words(text)).toBeLessThanOrEqual(Lumi.MaxWords)
			end
			for _, key in { "firstArrival", "firstMap", "followPath", "partyUnlocked", "dailyUnlocked" } do
				expect(words((Lumi.Hub :: any)[key])).toBeLessThanOrEqual(Lumi.PromptMaxWords)
			end
			-- Dev run slots never overlap the hub or the prologue (which sits around X = 0).
			local slotLeft = Places.Dev.RunSlotOriginX - Places.Dev.RunSlotSpacing / 2
			expect(slotLeft > Hub.bounds[1] + Hub.bounds[3] / 2).toBe(true)
			expect(Places.RunOrigin[1]).toBe(Places.Dev.RunSlotOriginX)
		end)

		it("has consistent Daily Goals, parties, Forge and toasts", function()
			for _, id in Daily.Pool do
				local g = (Daily.Goals :: any)[id]
				expect(g.id).toBe(id)
				local known = false
				for _, k in Protocol.DailyKey do
					known = known or k == g.key
				end
				expect(known).toBe(true)
			end
			expect(Daily.GoalsPerDay).toBeLessThanOrEqual(#Daily.Pool)
			expect(Daily.MaxWaiting).toBe(Daily.GoalsPerDay * Daily.BankDays)
			expect(ladderLevel(Daily.UnlockId)).toBe(10)
			expect(Daily.Reward.itemRarity).toBe(2)
			expect(Daily.BonusChest.itemRarity).toBe(3)
			expect(Social.Party.MaxSize).toBe(4)
			expect(Social.Party.ReadyCountdownSeconds).toBe(10)
			expect(#Social.QuickChat.Lines).toBe(6)
			expect(Social.QuickChat.CooldownSeconds).toBe(2)
			expect(ladderLevel(Social.Party.UnlockId)).toBe(7)
			expect(Forge.UpgradeCostPerItemLevel).toBe(20)
			expect(ladderLevel("forge")).toBe(9)
			expect(ladderLevel("sellJunk")).toBe(9)
			expect(Items.StashSize).toBe(Items.StashBaseTabs * Items.StashTabSize)
			expect(Combat.Respawn.coopRingSeconds).toBe(15)
			for _, text in UI.Errors do
				expect(words(text)).toBeLessThanOrEqual(UI.Prompt.maxWords)
			end
		end)

		it("completes the unlock ladder from L1 to L16", function()
			local last = 0
			local seenIds: { [string]: boolean } = {}
			for _, step in Progression.UnlockLadder :: { any } do
				expect(step.level > last).toBe(true)
				last = step.level
				for _, list in { step.system, step.quiet } do
					for _, id in list do
						expect(seenIds[id]).toBe(nil)
						seenIds[id] = true
					end
				end
				-- L1 is taught by the prologue beats, not a toast.
				if #step.system > 0 and step.level > 1 and step.level <= Progression.AlphaMaxLevel then
					local live = true
					for _, id in step.system do
						live = live and not (Progression.NotYetLive :: any)[id]
					end
					if live then
						expect(step.toast ~= nil).toBe(true)
					end
				end
				if step.toast then
					expect(words(step.toast)).toBeLessThanOrEqual(UI.Prompt.maxWords)
				end
				-- One new system per level; L1 (the basics) and L6 (Super + hub + Map) are the signed-off bundles.
				if step.level ~= 1 and step.level ~= 6 then
					expect(#step.system).toBeLessThanOrEqual(1)
				end
			end
			for id in Progression.NotYetLive do
				expect(ladderLevel(id) > 0).toBe(true)
			end
		end)

		it("names every music track and new sound id", function()
			for _, track in Audio.Tracks do
				for _, key in track do
					expect((AssetIds.Music :: any)[key]).toBe(0)
				end
			end
			expect(type((AssetIds.Sounds :: any)[Lumi.ChirpSound])).toBe("number")
			expect((AssetIds.Images :: any)[Lumi.PortraitImage]).toBe(0)
			for _, line in Social.QuickChat.Lines do
				expect(type((AssetIds.Images :: any)[line.icon])).toBe("number")
			end
			expect(AssetIds.content(0)).toBe(nil)
		end)
	end)
end
