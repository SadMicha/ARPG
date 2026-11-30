--!strict
-- What one cast of a (Spark- and Legendary-resolved) skill puts into the world, as numbers.
-- CombatService casts from this plan, and the CI budget test (tests/specs/Budget, 06 §22) checks
-- every hero × skill × Spark × Legendary against Config/Budgets with the very same function.
--
--   CastPlan.plan(def)                        -> Plan
--   CastPlan.summonPeak(defs, specialSummon)  -> most summons one hero can own at once

local CastPlan = {}

export type Plan = {
	projectiles: number, -- projectiles launched by this cast (Budgets.MaxProjectilesPerCast)
	hitsPerProjectile: number, -- first hit + bounces (+ the return flight)
	impacts: number, -- ground impacts (Triple Drop = 3)
	summonKind: string?, -- Config/Summons key placed by this cast
	summonsPerCast: number,
	maxActive: number, -- this skill's summons alive at once
	summonDurationMult: number,
	pulls: boolean,
	-- Beta
	marks: number, -- enemies marked (Constellation; Budgets.MaxMarksPerCast)
	beamHits: number, -- marks × beamsPerMark
	pierces: boolean, -- projectiles go through enemies
	chainTargets: number, -- Gleamfork: extra enemies hit on every Nth Attack
}

local function hasTag(def: { [string]: any }, tag: string): boolean
	local tags = def.tags
	return type(tags) == "table" and table.find(tags, tag) ~= nil
end

function CastPlan.plan(def: { [string]: any }): Plan
	local isProjectile = def.shape == "projectile" or hasTag(def, "projectile")
	local projectiles = if isProjectile then (def.projectiles or 1) else 0
	local hits = 1 + (def.bounces or 0)
	if def.returns then
		hits += 1
	end
	local summon: string? = def.summon
	local summons = 0
	local maxActive = 0
	if summon then
		summons = 1
		maxActive = def.maxActive or 1
	end
	return {
		projectiles = projectiles,
		hitsPerProjectile = if isProjectile then hits else 0,
		impacts = if def.shape == "circle" then (def.count or 1) else 0,
		summonKind = summon,
		summonsPerCast = summons,
		maxActive = maxActive,
		summonDurationMult = def.summonDurationMult or 1,
		pulls = (def.pullRadius or 0) > 0 and (def.pullStuds or 0) > 0,
		marks = if def.shape == "mark" then (def.marks or 0) else 0,
		beamHits = if def.shape == "mark" then (def.marks or 0) * (def.beamsPerMark or 1) else 0,
		pierces = isProjectile and def.pierce == true,
		chainTargets = def.chainTargets or 0,
	}
end

-- defs = the hero's 4 resolved skill defs; specialSummon = Heroes[hero].special.summon (Gizmo).
function CastPlan.summonPeak(defs: { { [string]: any } }, specialSummon: string?): number
	local total = if specialSummon then 1 else 0
	for _, def in defs do
		if def.summon then
			total += def.maxActive or 1
		end
	end
	return total
end

return CastPlan
