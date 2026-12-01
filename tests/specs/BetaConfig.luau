--!strict
-- Pins the Beta Config (ROADMAP §3, GDD §3 and §3.1) so a data typo fails CI: cap 25, 3 heroes,
-- 12 Legendaries, 2 islands × 3 zones × 5 layouts, Floors 1-10 with 3 Twists, a Shop that never sells
-- strength, Lumi's Lantern never in Prism Climb, readable telegraphs on every new enemy.
local Protocol = require("../../src/shared/Net/Protocol")
local Heroes = require("../../src/shared/Config/Heroes")
local Skills = require("../../src/shared/Config/Skills")
local Sparks = require("../../src/shared/Config/Sparks")
local Summons = require("../../src/shared/Config/Summons")
local Legendaries = require("../../src/shared/Config/Legendaries")
local Enemies = require("../../src/shared/Config/Enemies")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")
local Coralcrest = require("../../src/shared/Config/Coralcrest")
local Climb = require("../../src/shared/Config/Climb")
local Shop = require("../../src/shared/Config/Shop")
local WelcomeGifts = require("../../src/shared/Config/WelcomeGifts")
local LiveConfig = require("../../src/shared/Config/LiveConfig")
local Beta = require("../../src/shared/Config/Beta")
local LanternCfg = require("../../src/shared/Config/Lantern")
local Progression = require("../../src/shared/Config/Progression")
local Items = require("../../src/shared/Config/Items")
local Loot = require("../../src/shared/Config/Loot")
local Lumi = require("../../src/shared/Config/Lumi")
local UI = require("../../src/shared/Config/UI")
local Audio = require("../../src/shared/Config/Audio")
local Lighting = require("../../src/shared/Config/Lighting")
local Palette = require("../../src/shared/Config/Palette")
local Save = require("../../src/shared/Config/Save")
local Budgets = require("../../src/shared/Config/Budgets")
local AssetIds = require("../../src/shared/Assets/AssetIds")
local Legendary = require("../../src/shared/Logic/Legendary")
local ShopGrant = require("../../src/shared/Logic/ShopGrant")
local CastPlan = require("../../src/shared/Logic/CastPlan")
local SparkLogic = require("../../src/shared/Logic/Sparks")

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

local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function hasValue(t: { [any]: any }, v: any): boolean
	for _, x in t do
		if x == v then
			return true
		end
	end
	return false
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local E = Enemies :: any
	local cosmetics = Shop.Cosmetics :: any

	describe("Beta config", function()
		it("ships level cap 25 with the full ladder and the story unlock", function()
			expect(Progression.MaxLevel).toBe(25)
			expect(Progression.BetaMaxLevel).toBe(25)
			expect(Save.SchemaVersion >= 3).toBe(true) -- v4 adds the Orb purse (10 §3)
			expect(ladderLevel("orbs")).toBe(13)
			expect(ladderLevel("welcomeGifts")).toBe(11)
			expect(ladderLevel(WelcomeGifts.UnlockId)).toBe(11)
			expect(ladderLevel("shop")).toBe(15)
			expect(ladderLevel(Shop.UnlockId)).toBe(15)
			expect(ladderLevel("stashTab3")).toBe(Items.FreeStashTabLevel)
			expect(Items.FreeStashTabLevel).toBe(20)
			expect(ladderLevel("heroBadge")).toBe(25)
			expect(cosmetics[(Progression.LevelCosmetics :: any)[25]] ~= nil).toBe(true)
			expect((Progression.NotYetLive :: any).welcomeGifts).toBe(nil)
			expect((Progression.NotYetLive :: any).seasonBar).toBe(true)
			local climb = (Progression.StoryUnlocks :: any)[Climb.UnlockId]
			expect(climb.boss).toBe(Climb.UnlockBoss)
			expect(E[Climb.UnlockBoss].storyEnd).toBe(true)
			expect(words(climb.toast)).toBeLessThanOrEqual(UI.Prompt.maxWords)
		end)

		it("has 3 playable heroes; Vela has 4 skills, Star Count and projectile budgets", function()
			expect(Heroes.Playable).toEqual({ "brann", "mox", "vela" })
			local vela = Heroes.vela :: any
			expect(vela.playable).toBe(true)
			expect(vela.startHealth).toBe(160)
			expect(vela.weaponType).toBe(Items.WeaponTypeByHero.vela)
			expect(vela.special.id).toBe("StarCount")
			expect(vela.special.every).toBe(5)
			expect(vela.special.coefMult).toBe(3)
			expect((Protocol.ProjectileKind :: any)[vela.special.projectileKind] ~= nil).toBe(true)
			for _, slot in Protocol.SlotKey do
				local def = (Skills :: any)[vela.skills[slot]]
				expect(def.slot).toBe(slot)
				local plan = CastPlan.plan(def)
				expect(plan.projectiles).toBeLessThanOrEqual(Budgets.MaxProjectilesPerCast)
				if plan.projectiles > 0 then
					expect(def.projectileSpeed > 0).toBe(true)
				end
			end
			expect(Skills.HopBack.projectiles).toBe(5)
			expect(Skills.Constellation.marks).toBe(6)
			expect(Skills.Constellation.beamsPerMark).toBe(4)
			-- every Spark pick still casts <= 5 projectiles (the full matrix is in Budget)
			for _, slot in Protocol.SlotKey do
				for _, pick in { "A", "B" } do
					local def =
						SparkLogic.applyPick((Skills :: any)[vela.skills[slot]], (Sparks :: any).vela[slot], pick)
					expect(CastPlan.plan(def).projectiles).toBeLessThanOrEqual(Budgets.MaxProjectilesPerCast)
				end
			end
			expect(Summons.TypeIdToKey[Summons.decoy.typeId]).toBe("decoy")
			expect(Summons.decoy.taunt).toBe(true)
		end)

		it("has all 12 Legendaries: 2 per slot, 1 universal + 1 hero-specific, budget fields set", function()
			expect(#Legendaries.List).toBe(12)
			expect(Legendaries.LaunchCount).toBe(12)
			local kinds: { [string]: boolean } = {}
			for _, k in Legendary.Kind do
				kinds[k] = true
			end
			local perSlot: { [string]: { universal: number, hero: number } } = {}
			local perHero: { [string]: number } = {}
			local ids: { [string]: boolean } = {}
			for _, def in Legendaries.List :: { any } do
				expect(ids[def.id]).toBe(nil)
				ids[def.id] = true
				expect(words(def.text)).toBeLessThanOrEqual(Legendaries.MaxTextWords)
				expect(string.find(def.text, "%%")).toBe(nil)
				expect(kinds[def.effect.kind]).toBe(true)
				local s = perSlot[def.slot] or { universal = 0, hero = 0 }
				perSlot[def.slot] = s
				if def.hero then
					s.hero += 1
					perHero[def.hero] = (perHero[def.hero] or 0) + 1
					expect(table.find(Heroes.Playable, def.hero) ~= nil).toBe(true)
				else
					s.universal += 1
				end
				if def.effect.skill then
					local owners = 0
					for _, heroId in Heroes.Playable do
						for _, skillId in (Heroes :: any)[heroId].skills do
							if skillId == def.effect.skill then
								owners += 1
								expect(def.hero == nil or def.hero == heroId).toBe(true)
							end
						end
					end
					expect(owners).toBeGreaterThan(0)
				end
				-- budget fields per kind
				local e = def.effect
				if e.kind == "extraProjectiles" then
					expect(e.max).toBeLessThanOrEqual(Budgets.MaxProjectilesPerCast)
				elseif e.kind == "cooldownResetOnEliteKill" then
					expect(e.internalCooldown).toBeGreaterThanOrEqual(Budgets.CooldownResetLockout)
				elseif e.kind == "chainEveryNth" then
					expect(e.targets).toBeLessThanOrEqual(Budgets.MaxChainTargets)
					expect(e.every >= 2).toBe(true)
				elseif e.kind == "shieldOnHit" then
					expect(e.internalCooldown > 0 and e.ofMaxHp > 0 and e.ofMaxHp < 1).toBe(true)
				elseif e.kind == "slowOnHit" then
					expect(e.seconds > 0).toBe(true)
				end
			end
			for _, slot in Protocol.GearSlots do
				expect(perSlot[slot].universal).toBe(1)
				expect(perSlot[slot].hero).toBe(1)
			end
			for _, heroId in Heroes.Playable do
				expect(perHero[heroId]).toBe(2)
			end
		end)

		it("builds 2 islands × 3 zones × 5 layouts, Coralcrest chained after Glimmerwood", function()
			for _, biome in { Glimmerwood :: any, Coralcrest :: any } do
				expect(#biome.ZoneOrder).toBe(3)
				expect(#biome.Layouts).toBe(5)
				expect((Audio.Tracks :: any)[biome.Biome.music] ~= nil).toBe(true)
				expect((Lighting.Presets :: any)[biome.Biome.lighting] ~= nil).toBe(true)
				expect((Palette :: any)[biome.Biome.palette] ~= nil).toBe(true)
			end
			expect(Coralcrest.UnlockedBy).toBe(Glimmerwood.ZoneOrder[3])
			local C = Coralcrest :: any
			for i, zoneId in C.ZoneOrder do
				local z = C.Zones[zoneId]
				expect(z.id).toBe(zoneId)
				expect(z.next).toBe(C.ZoneOrder[i + 1])
				expect(z.baseLevel >= C.Biome.minLevel and z.baseLevel <= C.Biome.levelCap).toBe(true)
				expect(#z.packs).toBeGreaterThanOrEqual(5)
				for _, p in z.packs do
					expect(E[p.enemy].biome).toBe("Coralcrest")
					if p.extra then
						expect(E[p.extra.enemy].biome).toBe("Coralcrest")
					end
				end
				for _, key in z.elites do
					expect(E[key].biome).toBe("Coralcrest")
				end
				local boss = E[z.boss]
				expect(boss.boss == true or boss.miniBoss == true).toBe(true)
				expect(words(Lumi.Zones[zoneId])).toBeLessThanOrEqual(Lumi.MaxWords)
			end
			expect(C.Zones.cc3.boss).toBe("queenClatterclaw")
			expect(C.Biome.levelCap).toBe(Progression.MaxLevel)
		end)

		it("lays out Coralcrest rooms with props and tide pools off every path", function()
			local C = Coralcrest :: any
			local margin = 1.5
			for _, l in C.Layouts do
				local sx, sz = l.size[1], l.size[2]
				expect(sx <= 70 and sz <= 70).toBe(true)
				expect(#l.packSpots).toBeGreaterThanOrEqual(C.Run.eliteCount[2] + C.Run.eliteRoomPacks)
				expect(l.exit[2]).toBe(-sz / 2)
				expect(l.trail[1]).toEqual(l.entrance)
				expect(l.trail[#l.trail]).toEqual(l.exit)
				local trailPoints: { { number } } = {}
				for k = 1, #l.trail - 1 do
					local a, b = l.trail[k], l.trail[k + 1]
					for step = 0, 40 do
						local f = step / 40
						table.insert(trailPoints, { a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f })
					end
				end
				for _, prop in l.props do
					expect(inBox(prop.x, prop.z, 0, 0, sx - prop.sizeX, sz - prop.sizeZ, 0)).toBe(true)
					for _, spot in l.packSpots do
						expect(inBox(spot[1], spot[2], prop.x, prop.z, prop.sizeX, prop.sizeZ, margin)).toBe(false)
					end
					for _, p in trailPoints do
						expect(inBox(p[1], p[2], prop.x, prop.z, prop.sizeX, prop.sizeZ, margin)).toBe(false)
					end
				end
				expect(#l.pools).toBeGreaterThanOrEqual(1)
				for _, pool in l.pools do
					local px, pz, r = pool[1], pool[2], pool[3]
					expect(math.abs(px) + r <= sx / 2 and math.abs(pz) + r <= sz / 2).toBe(true)
					local function clear(x: number, z: number)
						expect(math.sqrt((x - px) ^ 2 + (z - pz) ^ 2) > r + margin).toBe(true)
					end
					for _, spot in l.packSpots do
						clear(spot[1], spot[2])
					end
					for _, p in trailPoints do
						clear(p[1], p[2])
					end
					for _, prop in l.props do
						local nx = math.clamp(px, prop.x - prop.sizeX / 2, prop.x + prop.sizeX / 2)
						local nz = math.clamp(pz, prop.z - prop.sizeZ / 2, prop.z + prop.sizeZ / 2)
						clear(nx, nz)
					end
				end
			end
			-- sandbars sit inside the arena and away from the boss spawn and the door
			local A = C.Arena
			for _, bar in A.sandbars do
				expect(math.abs(bar[1]) + bar[3] <= A.size[1] / 2 and math.abs(bar[2]) + bar[3] <= A.size[2] / 2).toBe(
					true
				)
			end
			expect(#A.sandbars).toBeGreaterThanOrEqual(2)
			expect(C.Tide.warnSeconds).toBe(E.queenClatterclaw.attacks.TideRise.telegraph)
			expect(C.TidePools.checkSeconds > 0 and C.TidePools.lingerSeconds >= 0).toBe(true)
			expect(C.Bonus.lanternGuard.wavePack.enemy).toBe("hermitCrab")
		end)

		it("plays a 15-second wordless ending with every beat", function()
			local ending = Coralcrest.Ending
			expect(ending.seconds).toBe(15)
			expect(#ending.beats).toBe(count(Protocol.EndingBeat))
			local last = -1
			for i, b in ending.beats do
				expect(b.beat).toBe(i)
				expect(b.at > last).toBe(true)
				expect(b.at <= ending.seconds).toBe(true)
				last = b.at
			end
			expect(ending.beats[#ending.beats].beat).toBe(Protocol.EndingBeat.Done)
		end)

		it("gives every new enemy a rig, a drop and readable telegraphs", function()
			local minHp = minHeroHealth()
			local rigs: { [string]: boolean } = {}
			local ids: { [number]: boolean } = {}
			for typeId, key in Enemies.TypeIdToKey do
				expect(ids[typeId]).toBe(nil)
				ids[typeId] = true
				expect(Summons.TypeIdToKey[typeId]).toBe(nil)
				expect(typeId < 20 or typeId >= 30).toBe(true) -- 20-29 belong to summons
				local e = E[key]
				expect(e.typeId).toBe(typeId)
				expect((Loot.Sources :: any)[e.drop] ~= nil).toBe(true)
				if e.biome == "Coralcrest" and not e.boss and not e.miniBoss then
					rigs[e.rig] = true
					expect(e.skin ~= nil).toBe(true)
					local a = e.attack
					if a.damage > 0.1 * minHp then
						expect(a.telegraph).toBeGreaterThanOrEqual(Enemies.AI.minTelegraph)
					end
					if a.enemy then
						expect(E[a.enemy] ~= nil).toBe(true)
					end
				end
			end
			for _, rig in Enemies.Rigs do
				expect(rigs[rig]).toBe(true) -- 7 Coralcrest skins on the 7 shared rigs
			end
			local bosses =
				{ "sirPinchington", "grandPuffer", "queenClatterclaw", "keeperThornhorn", "keeperClatterclaw" }
			for _, key in bosses do
				local b = E[key]
				local n = 0
				for _, atk in b.attacks do
					n += 1
					expect(atk.telegraph).toBeGreaterThanOrEqual(Enemies.AI.minBossTelegraph)
					expect(atk.damage).toBeLessThanOrEqual(minHp * 0.6)
				end
				expect(Lumi.BossCards[key] ~= nil).toBe(true)
				if b.miniBoss then
					expect(n).toBe(3)
					local mod = Enemies.Elite.Modifiers[b.modifier] :: any
					expect(mod.miniBossOnly).toBe(true)
					expect(b.drop).toBe("miniboss")
				else
					expect(#b.phaseAttacks).toBe(#b.phases)
					for k = 2, #b.phaseAttacks do
						expect(#b.phaseAttacks[k]).toBe(1)
					end
				end
			end
			-- Shielded / Splits name their records and never roll on a normal Elite
			for _, index in Enemies.Elite.RandomPool do
				expect((Enemies.Elite.Modifiers[index] :: any).miniBossOnly).toBe(nil)
			end
			expect(E[(Enemies.Elite.Modifiers[5] :: any).splitInto.enemy].archetype).toBe("Bomber")
		end)

		it("remixes 2 launch bosses into Crack Keepers with +1 attack", function()
			for biome, key in Climb.Keepers :: any do
				local k = E[key]
				expect(hasValue(Climb.Biomes, biome)).toBe(true)
				expect(k.keeper).toBe(true)
				expect(k.boss).toBe(true)
				expect(k.lantern).toBe(nil)
				expect(k.drop).toBe(Climb.Loot.source)
				expect(k.enrage.speedMult > 1).toBe(true)
				local base = if key == "keeperThornhorn" then E.thornhorn else E.queenClatterclaw
				expect(count(k.attacks)).toBe(count(base.attacks) + 1)
				expect(#k.phaseAttacks[1]).toBe(#base.phaseAttacks[1] + 1)
				expect(base.attacks.CrackBurst).toBe(nil) -- the story boss is untouched
			end
			expect(count(Climb.Keepers)).toBe(2)
		end)

		it("climbs Floors 1-10 with 3 Twists, milestones and minimum clear times", function()
			expect(Climb.MinFloor).toBe(1)
			expect(Climb.MaxFloor).toBe(10)
			expect(Climb.PerFloor).toBe(0.15)
			expect(Climb.BaseLevel).toBe(Progression.MaxLevel)
			expect(Climb.TwistFromFloor).toBe(4)
			expect(#Climb.TwistOrder).toBe(3)
			expect(count(Climb.Twists)).toBe(3)
			for _, id in Climb.TwistOrder do
				local tw = (Climb.Twists :: any)[id]
				expect(tw.id).toBe(id)
				expect(words(tw.name)).toBeLessThanOrEqual(4)
				expect(type((AssetIds.Images :: any)[tw.icon])).toBe("number")
				expect(tw.lootBonus > 0).toBe(true)
			end
			expect(Climb.Twists.bigOnes.lootBonus).toBe(0.15)
			expect(Climb.Twists.zoomies.speedMult).toBe(1.25)
			expect(Climb.Twists.popcorn.popOnDeath).toBe(true)
			expect(Climb.Popcorn.telegraph).toBeGreaterThanOrEqual(Enemies.AI.minTelegraph)
			local last = 0
			for floor = Climb.MinFloor, Climb.MaxFloor do
				local m = (Climb.MinClearSeconds :: any)[floor]
				expect(m ~= nil and m >= last).toBe(true)
				last = m
			end
			for floor, id in Climb.Milestones :: any do
				expect(floor >= Climb.MinFloor and floor <= Climb.MaxFloor).toBe(true)
				expect(cosmetics[id].source).toBe("climb")
			end
			expect(Climb.Leaderboard.top).toBe(100)
			expect(Climb.Leaderboard.friendsMax).toBe(20)
			expect(Climb.Run.bonusChance).toBe(0)
			expect(#Climb.Run.sequence).toBe(5) -- 4 dense rooms + the Keeper arena
			expect(Climb.Run.sequence[5]).toBe("arena")
			expect(words(Climb.LumiLine)).toBeLessThanOrEqual(Lumi.PromptMaxWords)
		end)

		it("sells only looks, storage and the thank-you pass", function()
			local cosmeticItems = 0
			for id, item in Shop.Items :: any do
				expect(item.id).toBe(id)
				expect(ShopGrant.isSafe(item, Shop.AllowedKeys, Shop.Kinds)).toBe(true)
				for _, bad in Shop.Forbidden do
					expect(item[bad]).toBe(nil)
				end
				expect(item.robux ~= nil or item.priceGold ~= nil).toBe(true)
				if item.robux then
					expect(item.robux).toBeLessThanOrEqual(Shop.MaxRobux)
					expect(type(item.passId or item.productId)).toBe("number")
				end
				for _, cid in item.cosmetics or {} do
					expect(cosmetics[cid] ~= nil).toBe(true)
				end
				if item.kind == "cosmetic" then
					cosmeticItems += 1
					expect(cosmetics[item.cosmetics[1]].source).toBe("shop")
				end
			end
			expect(cosmeticItems >= 6 and cosmeticItems <= 9).toBe(true)
			expect(Shop.Items.supporter.kind).toBe("pass")
			expect(Shop.Items.supporter.robux).toBe(199)
			expect(Shop.Items.stashTab.robux).toBe(99)
			expect(Shop.Items.stashTab.max).toBe(Items.MaxBoughtStashTabs)
			for id, c in cosmetics do
				expect(c.id).toBe(id)
				expect((AssetIds.Images :: any)[c.icon]).toBe(0)
				-- forbidden words never sneak into a cosmetic either
				for _, bad in Shop.Forbidden do
					expect(c[bad]).toBe(nil)
				end
			end
			expect(cosmetics[Shop.PremiumPerk].source).toBe("premium")
			expect(cosmetics[Beta.FounderCosmetic].source).toBe("beta")
		end)

		it("gives 7 previewable Welcome Gifts", function()
			expect(WelcomeGifts.Days).toBe(7)
			expect(#WelcomeGifts.Gifts).toBe(7)
			expect(WelcomeGifts.Gifts[1].amount).toBe(500)
			expect(WelcomeGifts.Gifts[4].amount).toBe(1500)
			for _, g in WelcomeGifts.Gifts :: { any } do
				expect((AssetIds.Images :: any)[g.icon]).toBe(0)
				if g.kind == "gold" then
					expect(g.amount > 0).toBe(true)
				elseif g.kind == "item" then
					expect(g.rarity).toBe(3)
				else
					expect(g.kind).toBe("cosmetic")
					for _, id in g.ids do
						expect(cosmetics[id].source).toBe("gift")
					end
				end
			end
			expect(words(WelcomeGifts.TomorrowText)).toBeLessThanOrEqual(UI.Prompt.maxWords)
		end)

		it("has a kill switch per Beta feature and the art-free toggles", function()
			local d = LiveConfig.Defaults :: any
			for _, feature in
				{
					"shop",
					"leaderboard",
					"climb",
					"welcomeGifts",
					"showoff",
					"inspect",
					"lootSweep",
					"equipBest",
					"lantern",
				}
			do
				expect(d.kill[feature]).toBe(false)
			end
			expect(d.goldRush.on).toBe(false)
			expect(d.doubleGoals.on).toBe(false)
			for path in LiveConfig.Limits :: any do
				local v: any = d
				for part in string.gmatch(path, "[^%.]+") do
					v = v[part]
				end
				expect(type(v)).toBe("number")
			end
			for _, key in LiveConfig.ClientKeys do
				expect(d[key] ~= nil).toBe(true)
			end
		end)

		it("keeps Lumi's Lantern for story bosses only, never in Prism Climb", function()
			expect(LanternCfg.WipesNeeded).toBe(2)
			expect(LanternCfg.HealthMult).toBe(1.25)
			expect(LanternCfg.DamageMult).toBe(1.15)
			expect(LanternCfg.NeverInClimb).toBe(true)
			expect(words(LanternCfg.LumiLine)).toBeLessThanOrEqual(Lumi.MaxWords)
			expect(type((AssetIds.Images :: any)[LanternCfg.Icon])).toBe("number")
			local story = 0
			for _, key in Enemies.TypeIdToKey do
				local e = E[key]
				if e.lantern then
					story += 1
					expect(e.boss == true or e.miniBoss == true).toBe(true)
					expect(e.keeper).toBe(nil)
				end
			end
			expect(story).toBe(6) -- 4 mini-bosses + 2 island bosses
		end)

		it("pins Beta flags, Loot Sweep, Equip Best and the complete Settings", function()
			expect(Beta.IsBeta).toBe(true)
			expect(Beta.FounderGrant).toBe(true)
			expect(words(Beta.FounderToast)).toBeLessThanOrEqual(UI.Prompt.maxWords)
			expect(Loot.Sweep.enabled).toBe(true)
			expect(Loot.Sweep.needsTutorialFlag).toBe("equipTaught")
			expect(Items.EquipBest.keepLegendary).toBe(true)
			expect(Items.EquipBest.showAfter).toBe("equipTaught")
			local S = UI.Settings :: any
			expect(#S.Tabs).toBeLessThanOrEqual(4)
			for key, value in S.Defaults do
				local kind = (Protocol.SettingKeys :: any)[key]
				expect(kind).toBe(type(value))
				local choices = S.Choices[key]
				if choices then
					expect(table.find(choices, value) ~= nil).toBe(true)
				end
				local range = S.Ranges[key]
				if range then
					expect(value >= range[1] and value <= range[2]).toBe(true)
				end
			end
			for key in Protocol.SettingKeys do
				expect(S.Defaults[key] ~= nil or key == "batterySaver").toBe(true)
			end
			expect(S.Defaults.autoAttack).toBe(false) -- DECISIONS B4
			expect(#UI.Glossary).toBeGreaterThanOrEqual(20)
			for _, g in UI.Glossary do
				expect(words(g.text)).toBeLessThanOrEqual(15)
			end
			for _, text in UI.Errors do
				expect(words(text)).toBeLessThanOrEqual(UI.Prompt.maxWords)
			end
		end)

		it("declares every Beta request and event on the wire", function()
			local R = Protocol.RequestKind :: any
			for _, name in
				{
					"EquipBest",
					"ClaimWelcomeGift",
					"BuyCosmetic",
					"EquipCosmetic",
					"Inspect",
					"LeaderboardFetch",
					"StartClimb",
					"ShowoffStage",
				}
			do
				expect(R[name] ~= nil).toBe(true)
				expect(Protocol.RequestArg[R[name]] ~= nil).toBe(true)
			end
			local S = Protocol.StateEvent :: any
			for _, name in
				{
					"Lantern",
					"LootSweep",
					"Twist",
					"FloorClear",
					"EndingScene",
					"WelcomeGift",
					"ShopGranted",
					"LiveConfig",
				}
			do
				expect(S[name] ~= nil).toBe(true)
			end
			local seen: { [number]: boolean } = {}
			for _, v in Protocol.StateEvent do
				expect(seen[v]).toBe(nil)
				seen[v] = true
			end
			for _, kind in { "StarBolt", "BigStarBolt", "HopBolt" } do
				expect((Protocol.ProjectileKind :: any)[kind] ~= nil).toBe(true)
			end
			expect(#Protocol.FunnelName).toBe(count(Protocol.Funnel))
			expect((AssetIds.Music :: any).CoralcrestExplore).toBe(0)
		end)

		it("gives a late-start hero a full catch-up kit in the right slots", function()
			local kit = (Heroes :: any).CatchUpKit
			expect(kit.rarity).toBe(2)
			for _, slot in Items.Slots do
				local piece = kit[slot]
				expect(piece ~= nil).toBe(true)
				expect(#piece.s).toBe(Items.Rarities[kit.rarity].lines)
				expect(piece.s[1][1] == Items.MainStat[slot] or Items.MainStat[slot] == 0).toBe(true)
				if slot ~= "Weapon" then
					expect((Items :: any).Bases[piece.b].slot).toBe(slot)
				end
			end
			for _, heroId in Heroes.Playable do
				local def = (Heroes :: any)[heroId]
				local weapon = (Items :: any).Bases[def.catchUpWeapon]
				local starter = (Items :: any).Bases[def.starterGear.Weapon.b]
				expect(weapon.slot).toBe("Weapon")
				expect(weapon.weaponType).toBe(starter.weaponType)
			end
		end)
	end)
end
