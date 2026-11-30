--!strict
local Legendary = require("../../src/shared/Logic/Legendary")
local CastPlan = require("../../src/shared/Logic/CastPlan")
local Legendaries = require("../../src/shared/Config/Legendaries")
local Skills = require("../../src/shared/Config/Skills")
local Rng = require("../../src/shared/Logic/Rng")

local function lpOf(id: string): number
	for i, def in Legendaries.List do
		if def.id == id then
			return i
		end
	end
	error("no Legendary " .. id)
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local list = Legendaries.List :: any

	describe("Legendary", function()
		it("only applies hero Legendaries to their hero", function()
			local apron = lpOf("TinkersApron")
			expect(#Legendary.effectsFor("mox", { apron }, list)).toBe(1)
			expect(#Legendary.effectsFor("brann", { apron }, list)).toBe(0)
			expect(#Legendary.effectsFor("brann", { lpOf("TwinsparkGloves") }, list)).toBe(1)
		end)

		it("Twinspark adds 2 projectiles to projectile skills, never above its max", function()
			local effects = Legendary.effectsFor("mox", { lpOf("TwinsparkGloves") }, list)
			local wrench = Legendary.resolveSkill(Skills.BoltWrench, effects)
			expect(CastPlan.plan(wrench).projectiles).toBe(3)
			local many = Legendary.resolveSkill(
				{ id = "X", shape = "projectile", projectiles = 4, tags = { "projectile" } },
				effects
			)
			expect(many.projectiles).toBe(5)
			local melee = Legendary.resolveSkill(Skills.HammerSwing, effects)
			expect(CastPlan.plan(melee).projectiles).toBe(0)
		end)

		it("folds skill powers into the right skill only", function()
			local effects = Legendary.effectsFor("brann", { lpOf("ThundernapHammer") }, list)
			local leap = Legendary.resolveSkill(Skills.LeapSlam, effects)
			expect(leap.pullRadius > 0).toBe(true)
			expect(CastPlan.plan(leap).pulls).toBe(true)
			local anvil = Legendary.resolveSkill(Skills.AnvilDrop, effects)
			expect(anvil.pullRadius).toBe(nil)
			local moxFx = Legendary.effectsFor("mox", { lpOf("PocketWorkshop") }, list)
			expect(CastPlan.plan(Legendary.resolveSkill(Skills.TurretPop, moxFx)).summonDurationMult).toBe(2)
		end)

		it("returns hero hooks and enforces the reset internal cooldown", function()
			local hooks = Legendary.resolveHooks(
				Legendary.effectsFor("mox", { lpOf("TinkersApron"), lpOf("PrismcatchCharm") }, list)
			)
			expect(hooks.summonRebuildSeconds).toBe(1)
			expect(hooks.cooldownResetIcd).toBe(10)
			expect(Legendary.canReset(nil, 0, 10)).toBe(true)
			expect(Legendary.canReset(0, 9.9, 10)).toBe(false)
			expect(Legendary.canReset(0, 10, 10)).toBe(true)
		end)

		it("picks drops only from the hero's pool and the slot asked for", function()
			local rng = Rng.new(5)
			for _ = 1, 200 do
				local lp = Legendary.pickDrop(rng, "brann", nil, list)
				expect(Legendary.applies(list[lp], "brann")).toBe(true)
			end
			local charm = Legendary.pickDrop(rng, "brann", "Charm", list)
			expect(list[charm].id).toBe("PrismcatchCharm")
			-- Helmet: only the universal Frostlace Hood fits Brann (Skywatch Visor is Vela's).
			expect(list[Legendary.pickDrop(rng, "brann", "Helmet", list)].id).toBe("FrostlaceHood")
			expect(Legendary.pickDrop(rng, "brann", "Nope", list)).toBe(0)
		end)

		it("counts summons per hero including Gizmo", function()
			local defs =
				{ Skills.BoltWrench, { summon = "turret", maxActive = 3 }, Skills.MagnetMine, Skills.MegaGizmo }
			expect(CastPlan.summonPeak(defs :: any, "gizmo")).toBe(4)
			expect(CastPlan.summonPeak({ Skills.HammerSwing } :: any, nil)).toBe(0)
		end)
	end)
end
