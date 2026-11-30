--!strict
-- Legendary powers (03 §4). Pure: the Config/Legendaries list is passed in.
-- A power changes exactly one thing. Skill powers are folded into the skill definition (after Sparks),
-- hero-wide powers come back as Hooks that CombatService/EntityService read.
--
--   Legendary.effectsFor(heroId, lps, list)  -> { Effect } of the worn Legendaries that apply to the hero
--   Legendary.resolveSkill(def, effects)     -> NEW def with skill powers applied
--   Legendary.resolveHooks(effects)          -> Hooks (summon rebuild, cooldown reset)
--   Legendary.canReset(lastAt, now, icd)     -> the cooldown-reset internal cooldown has passed
--   Legendary.pickDrop(rng, heroId, slot?, list) -> lp index (0 = none fits)

local Legendary = {}

Legendary.Kind = table.freeze({
	PullOnCast = "pullOnCast", -- { skill, pullRadius, pullStuds }: the skill pulls enemies in
	SummonRebuild = "summonRebuild", -- { summon, seconds }: rebuild time of the hero's Special summon
	SummonDuration = "summonDuration", -- { skill, mult }: that skill's summons last longer
	ExtraProjectiles = "extraProjectiles", -- { tag, add, max }: +add projectiles, never above max
	CooldownResetOnEliteKill = "cooldownResetOnEliteKill", -- { internalCooldown }
	-- Beta
	ChainEveryNth = "chainEveryNth", -- { slot, every, targets, range }: every Nth hit of that slot jumps
	SlowOnHit = "slowOnHit", -- { slots, seconds }: those slots' hits Slow enemies
	ExtraMarks = "extraMarks", -- { skill, add }: that skill marks more enemies
	FollowCaster = "followCaster", -- { skill }: that skill's area follows the hero
	ShieldOnHit = "shieldOnHit", -- { ofMaxHp, seconds, internalCooldown }: hero hook
	DodgeTrail = "dodgeTrail", -- { coef, seconds, width, tickInterval }: hero hook
})

export type Effect = { [string]: any }

export type ShieldHook = { ofMaxHp: number, seconds: number, internalCooldown: number }
export type TrailHook = { coef: number, seconds: number, width: number, tickInterval: number }

export type Hooks = {
	summonRebuildSeconds: number?, -- nil = Heroes[hero].special.rebuildSeconds
	cooldownResetIcd: number?, -- nil = no reset power worn
	shieldOnHit: ShieldHook?, -- Shellheart Plate (CombatService.damagePlayer)
	dodgeTrail: TrailHook?, -- Comet Boots (CombatService dodge)
}

export type LegendaryLike = { hero: string?, slot: string, effect: Effect }

export type RngLike = { int: (self: any, lo: number, hi: number) -> number }

local function hasTag(def: { [string]: any }, tag: string): boolean
	local tags = def.tags
	return type(tags) == "table" and table.find(tags, tag) ~= nil
end

function Legendary.applies(def: LegendaryLike, heroId: string): boolean
	return def.hero == nil or def.hero == heroId
end

-- lps = the lp of every worn item (nil/0 entries are skipped).
function Legendary.effectsFor(heroId: string, lps: { number }, list: { LegendaryLike }): { Effect }
	local out: { Effect } = {}
	for _, lp in lps do
		local def = list[lp]
		if def and Legendary.applies(def, heroId) then
			table.insert(out, def.effect)
		end
	end
	return out
end

function Legendary.resolveSkill(def: { [string]: any }, effects: { Effect }): { [string]: any }
	local out = table.clone(def)
	local K = Legendary.Kind
	for _, e in effects do
		local kind = e.kind
		if kind == K.PullOnCast and e.skill == out.id then
			out.pullRadius = math.max(out.pullRadius or 0, e.pullRadius)
			out.pullStuds = math.max(out.pullStuds or 0, e.pullStuds)
		elseif kind == K.SummonDuration and e.skill == out.id then
			out.summonDurationMult = (out.summonDurationMult or 1) * e.mult
		elseif kind == K.ExtraProjectiles and hasTag(out, e.tag) then
			local current = out.projectiles or 1
			-- The power's own cap: it can raise a cast up to `max`, never past it (03 §4.1).
			out.projectiles = math.max(current, math.min(current + e.add, e.max))
		elseif kind == K.ChainEveryNth and out.slot == e.slot then
			out.chainEveryNth = e.every
			out.chainTargets = math.max(out.chainTargets or 0, e.targets)
			out.chainRange = math.max(out.chainRange or 0, e.range)
		elseif kind == K.SlowOnHit and type(e.slots) == "table" and table.find(e.slots, out.slot) then
			out.slowOnHit = math.max(out.slowOnHit or 0, e.seconds)
		elseif kind == K.ExtraMarks and e.skill == out.id then
			out.marks = (out.marks or 0) + e.add
		elseif kind == K.FollowCaster and e.skill == out.id then
			out.followCaster = true
		end
	end
	return out
end

function Legendary.resolveHooks(effects: { Effect }): Hooks
	local hooks: Hooks = {}
	local K = Legendary.Kind
	for _, e in effects do
		if e.kind == K.SummonRebuild then
			local cur = hooks.summonRebuildSeconds
			hooks.summonRebuildSeconds = if cur then math.min(cur, e.seconds) else e.seconds
		elseif e.kind == K.CooldownResetOnEliteKill then
			local cur = hooks.cooldownResetIcd
			-- Two of them never make resets more frequent: keep the longest internal cooldown.
			hooks.cooldownResetIcd = if cur then math.max(cur, e.internalCooldown) else e.internalCooldown
		elseif e.kind == K.ShieldOnHit then
			local cur = hooks.shieldOnHit
			if cur == nil or e.internalCooldown > cur.internalCooldown then
				hooks.shieldOnHit = { ofMaxHp = e.ofMaxHp, seconds = e.seconds, internalCooldown = e.internalCooldown }
			end
		elseif e.kind == K.DodgeTrail then
			hooks.dodgeTrail = { coef = e.coef, seconds = e.seconds, width = e.width, tickInterval = e.tickInterval }
		end
	end
	return hooks
end

-- lastAt = os.clock() of the last reset (nil = never).
function Legendary.canReset(lastAt: number?, now: number, icd: number): boolean
	return lastAt == nil or now - lastAt >= icd
end

-- Uniform pick among Legendaries that may drop for this hero (universal + hero-specific, 03 §4.2),
-- optionally limited to one gear slot. Returns 0 when none fits.
function Legendary.pickDrop(rng: RngLike, heroId: string, slot: string?, list: { LegendaryLike }): number
	local n = 0
	for _, def in list do
		if Legendary.applies(def, heroId) and (slot == nil or def.slot == slot) then
			n += 1
		end
	end
	if n == 0 then
		return 0
	end
	local pick = rng:int(1, n)
	for i, def in list do
		if Legendary.applies(def, heroId) and (slot == nil or def.slot == slot) then
			pick -= 1
			if pick == 0 then
				return i
			end
		end
	end
	return 0
end

return Legendary
