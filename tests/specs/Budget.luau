--!strict
-- CI BUDGET TEST (06 §22, 03 §4.1, 02 §8.7): equips every Legendary on every hero skill with every
-- Spark choice and simulates one cast through the same Logic CombatService uses
-- (Sparks.applyPick -> Legendary.resolveSkill -> CastPlan.plan). Fails the build when a cast goes
-- above 5 projectiles, a hero can own more summons than the caps, a summon attacks faster than the
-- budget, or a cooldown reset can fire twice inside 10 s.
local Protocol = require("../../src/shared/Net/Protocol")
local Heroes = require("../../src/shared/Config/Heroes")
local Skills = require("../../src/shared/Config/Skills")
local Sparks = require("../../src/shared/Config/Sparks")
local Summons = require("../../src/shared/Config/Summons")
local Legendaries = require("../../src/shared/Config/Legendaries")
local Budgets = require("../../src/shared/Config/Budgets")
local SparkLogic = require("../../src/shared/Logic/Sparks")
local Legendary = require("../../src/shared/Logic/Legendary")
local CastPlan = require("../../src/shared/Logic/CastPlan")

local SKILL_SLOTS = Protocol.SlotKey -- attack, skill1, skill2, super
local PICKS = { "none", "A", "B" }

-- Every combination of Legendaries the hero could wear at once: one per gear slot. Testing each
-- single Legendary plus the whole "everything that fits" set covers stacking too.
local function legendarySets(heroId: string): { { number } }
	local sets: { { number } } = { {} }
	local bySlot: { [string]: number } = {}
	for lp, def in Legendaries.List do
		if Legendary.applies(def :: any, heroId) then
			table.insert(sets, { lp })
			bySlot[def.slot] = lp -- last one per slot wins for the stacked set
		end
	end
	local stacked: { number } = {}
	for _, lp in bySlot do
		table.insert(stacked, lp)
	end
	table.insert(sets, stacked)
	return sets
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Budget (every Legendary × skill × Spark)", function()
		it("never exceeds projectile, summon or cooldown-reset budgets", function()
			local casts = 0
			for _, heroId in Heroes.Playable do
				local hero = (Heroes :: any)[heroId]
				local heroSparks = (Sparks :: any)[heroId]
				expect(heroSparks ~= nil).toBe(true)
				for _, lps in legendarySets(heroId) do
					local effects = Legendary.effectsFor(heroId, lps, Legendaries.List :: any)
					local hooks = Legendary.resolveHooks(effects)
					-- Every Spark combination across the 4 skills (3^4 = 81 per Legendary set).
					local function walk(i: number, defs: { { [string]: any } })
						if i > #SKILL_SLOTS then
							local peak = CastPlan.summonPeak(defs, hero.special.summon)
							expect(peak).toBeLessThanOrEqual(Budgets.MaxSummonsPerPlayer)
							return
						end
						local slot = SKILL_SLOTS[i]
						local base = (Skills :: any)[hero.skills[slot]]
						expect(base ~= nil).toBe(true)
						for _, pick in PICKS do
							local def =
								SparkLogic.applyPick(base, heroSparks[slot], if pick == "none" then nil else pick)
							def = Legendary.resolveSkill(def, effects)
							local plan = CastPlan.plan(def)
							casts += 1
							expect(plan.projectiles).toBeLessThanOrEqual(Budgets.MaxProjectilesPerCast)
							expect(plan.marks).toBeLessThanOrEqual(Budgets.MaxMarksPerCast)
							expect(plan.chainTargets).toBeLessThanOrEqual(Budgets.MaxChainTargets)
							expect(plan.summonsPerCast).toBeLessThanOrEqual(Budgets.MaxSummonsPerPlayer)
							expect(plan.maxActive).toBeLessThanOrEqual(Budgets.MaxSummonsPerPlayer)
							if plan.summonKind then
								local s = (Summons :: any)[plan.summonKind]
								expect(s ~= nil).toBe(true)
								expect(s.attacksPerSecond).toBeLessThanOrEqual(Budgets.SummonAttacksPerSecond)
							end
							local nextDefs = table.clone(defs)
							table.insert(nextDefs, def)
							walk(i + 1, nextDefs)
						end
					end
					walk(1, {})

					-- Cooldown resets: simulate Elite kills 1 s apart for 20 s; resets must be >= 10 s apart.
					local icd = hooks.cooldownResetIcd
					if icd then
						expect(icd).toBeGreaterThanOrEqual(Budgets.CooldownResetLockout)
						local last: number? = nil
						local resets: { number } = {}
						for now = 0, 20 do
							if Legendary.canReset(last, now, icd) then
								last = now
								table.insert(resets, now)
							end
						end
						for k = 2, #resets do
							expect(resets[k] - resets[k - 1]).toBeGreaterThanOrEqual(Budgets.CooldownResetLockout)
						end
					end
				end
			end
			expect(casts).toBeGreaterThan(0)
		end)

		it("covers 3 heroes and all 12 launch Legendaries", function()
			expect(#Heroes.Playable).toBe(3)
			expect(#Legendaries.List).toBe(Legendaries.LaunchCount)
			local seen: { [number]: boolean } = {}
			for _, heroId in Heroes.Playable do
				for _, lps in legendarySets(heroId) do
					for _, lp in lps do
						seen[lp] = true
					end
				end
			end
			for lp = 1, #Legendaries.List do
				expect(seen[lp]).toBe(true) -- every Legendary is cast by at least one hero
			end
			-- The worst case really is reachable and still inside the budgets.
			local vela = Heroes.vela :: any
			local fx = Legendary.effectsFor("vela", { 9, 5 }, Legendaries.List :: any) -- Skywatch + Twinspark
			local sky = Legendary.resolveSkill(
				SparkLogic.applyPick((Skills :: any)[vela.skills.super], (Sparks :: any).vela.super, "A"),
				fx
			)
			expect(CastPlan.plan(sky).marks).toBe(Budgets.MaxMarksPerCast)
			local hop = Legendary.resolveSkill((Skills :: any)[vela.skills.skill2], fx)
			expect(CastPlan.plan(hop).projectiles).toBe(Budgets.MaxProjectilesPerCast)
		end)

		it("keeps every summon type within its attack budget and the server cap reachable", function()
			for key, s in Summons :: any do
				if type(s) == "table" and s.typeId then
					expect(s.key).toBe(key)
					expect(s.attacksPerSecond).toBeLessThanOrEqual(Budgets.SummonAttacksPerSecond)
					expect(Summons.TypeIdToKey[s.typeId]).toBe(key)
				end
			end
			expect(Budgets.MaxSummonsPerServer).toBeGreaterThanOrEqual(Budgets.MaxSummonsPerPlayer)
		end)

		it("really catches a bad Legendary (the test is not vacuous)", function()
			local bad =
				{ { slot = "Gloves", effect = { kind = "extraProjectiles", tag = "projectile", add = 9, max = 12 } } }
			local effects = Legendary.effectsFor("mox", { 1 }, bad :: any)
			local def = Legendary.resolveSkill((Skills :: any).BoltWrench, effects)
			expect(CastPlan.plan(def).projectiles > Budgets.MaxProjectilesPerCast).toBe(true)
		end)
	end)
end
