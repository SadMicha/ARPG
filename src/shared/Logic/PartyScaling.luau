--!strict
-- Party scaling (04 §7.3, §3.4; 02 §4.2). Pure; tuning comes from Config/Enemies and Config/Progression.
--   healthMult(n, perExtra)                       Enemy Health × (1 + perExtra × (n − 1))
--   enemyCount(base, n, perExtra)                 +perExtra per extra player, rounded up
--   splitByCap(total, alive, cap)                 -> (spawnNow, queued): extras become a later wave
--   xpMult(n, perMember, max)                     party XP bonus (+10% per extra member, max +30%)
--   zoneLevel(highestLevel, baseLevel, cap)       party's highest level clamped to [base, cap]
--   raisedLevel(heroLevel, baseLevel)             combat level of a lower member during a run

local PartyScaling = {}

local function clampSize(n: number): number
	return math.clamp(math.floor(n), 1, 4)
end

function PartyScaling.healthMult(partySize: number, perExtra: number): number
	return 1 + perExtra * (clampSize(partySize) - 1)
end

function PartyScaling.enemyCount(baseCount: number, partySize: number, perExtra: number): number
	if baseCount <= 0 then
		return 0
	end
	return math.ceil(baseCount * (1 + perExtra * (clampSize(partySize) - 1)) - 1e-9)
end

-- How many of `total` new enemies may spawn now with `alive` already active under `cap`; the rest
-- wait for a later wave (06 §17.1: extra enemies queue, never exceed the cap).
function PartyScaling.splitByCap(total: number, alive: number, cap: number): (number, number)
	local room = math.max(0, cap - alive)
	local now = math.min(total, room)
	return now, total - now
end

function PartyScaling.xpMult(partySize: number, perMember: number, maxBonus: number): number
	return 1 + math.min(perMember * (clampSize(partySize) - 1), maxBonus)
end

function PartyScaling.zoneLevel(highestLevel: number, baseLevel: number, cap: number): number
	return math.clamp(math.floor(highestLevel), baseLevel, math.max(baseLevel, cap))
end

-- Lower-level members get the zone's base Health and skill damage, but XP and loot at their own level.
function PartyScaling.raisedLevel(heroLevel: number, baseLevel: number): number
	return math.max(heroLevel, baseLevel)
end

-- Catch-up XP (02 §1.2): ×mult while this hero is more than `levels` below the highest hero.
function PartyScaling.catchUpMult(heroLevel: number, highestHeroLevel: number, levels: number, mult: number): number
	return if highestHeroLevel - heroLevel > levels then mult else 1
end

return PartyScaling
