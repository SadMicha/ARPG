--!strict
-- Damage, Health and derived hero stats (02 §4.3, 03 §3, 01 §6/§14). Pure math; every tuning
-- number is passed in from Config so designers never edit this file.

local Damage = {}

-- +3% skill damage per level above 1 (perLevel = 0.03).
function Damage.levelSkillMult(level: number, perLevel: number): number
	return 1 + perLevel * (level - 1)
end

-- Health = start × (1 + 0.15 × (L − 1)) + Health from items.
function Damage.maxHealth(startHealth: number, level: number, perLevel: number, itemHealth: number): number
	return math.floor(startHealth * (1 + perLevel * (level - 1)) + itemHealth + 0.5)
end

-- Item stats are stored as whole percents (6 = 6%). Returns a 0..1 fraction, capped.
function Damage.critChance(critPct: number, capPct: number): number
	return math.clamp(critPct, 0, capPct) / 100
end

-- Cooldown stat shortens skill cooldowns, capped (−40%).
function Damage.cooldownMult(cooldownPct: number, capPct: number): number
	return 1 - math.clamp(cooldownPct, 0, capPct) / 100
end

-- "Also speeds up Attack by half as much" (03 §3).
function Damage.attackIntervalMult(cooldownPct: number, capPct: number): number
	return 1 - math.clamp(cooldownPct, 0, capPct) / 200
end

-- Move Speed from items, capped at +30% so camera and telegraphs stay readable (01 §3).
function Damage.moveSpeedMult(moveSpeedPct: number, capPct: number): number
	return 1 + math.clamp(moveSpeedPct, 0, capPct) / 100
end

-- One hit from a hero skill. roll01 is a uniform 0..1 from the caller's RNG.
-- damage = (hero base + item Damage) × skill coefficient × level multiplier (× crit).
function Damage.rollHit(
	heroBaseDamage: number,
	itemDamage: number,
	coef: number,
	levelMult: number,
	critFraction: number,
	roll01: number,
	critMult: number
): (number, boolean)
	local raw = (heroBaseDamage + itemDamage) * coef * levelMult
	local isCrit = roll01 < critFraction
	if isCrit then
		raw *= critMult
	end
	return math.max(1, math.floor(raw + 0.5)), isCrit
end

-- Damage a hero takes. Crowd Brace (Brann's Special) applies when enough enemies are near.
-- extraMult covers anything else (e.g. 1.0 normally).
function Damage.incoming(
	amount: number,
	nearbyEnemies: number,
	braceMinEnemies: number,
	braceMult: number,
	extraMult: number
): number
	local m = extraMult
	if braceMinEnemies > 0 and nearbyEnemies >= braceMinEnemies then
		m *= braceMult
	end
	return math.max(1, math.floor(amount * m + 0.5))
end

-- Enemy Health for a zone level, Elite multiplier and party-size multiplier.
function Damage.enemyHealth(
	baseHp: number,
	level: number,
	perLevel: number,
	eliteMult: number,
	partyMult: number
): number
	return math.max(1, math.floor(baseHp * (1 + perLevel * (level - 1)) * eliteMult * partyMult + 0.5))
end

function Damage.enemyDamage(baseDamage: number, level: number, perLevel: number): number
	return math.max(1, math.floor(baseDamage * (1 + perLevel * (level - 1)) + 0.5))
end

-- Enemy Health × (1 + 0.7 × (n − 1)); bosses use 0.8 (04 §7.3).
function Damage.partyHealthMult(partySize: number, perExtra: number): number
	return 1 + perExtra * (math.max(1, partySize) - 1)
end

-- Lag fairness: rewind = min(interpolation delay + RTT/2, cap) with server-measured RTT (06 §16.1).
function Damage.rewindSeconds(interpDelay: number, rttSeconds: number, maxRewind: number): number
	return math.min(interpDelay + math.max(0, rttSeconds) / 2, maxRewind)
end

-- Short numbers for damage and Gold: 950 -> "950", 1250 -> "1.2K", 12000 -> "12K", 3.4e6 -> "3.4M".
function Damage.formatShort(n: number): string
	local a = math.abs(n)
	local sign = if n < 0 then "-" else ""
	local value, suffix
	if a >= 1e9 then
		value, suffix = a / 1e9, "B"
	elseif a >= 1e6 then
		value, suffix = a / 1e6, "M"
	elseif a >= 1e3 then
		value, suffix = a / 1e3, "K"
	else
		return sign .. tostring(math.floor(a))
	end
	-- Truncate (never round up) so "1,999" never shows as "2K".
	local tenths = math.floor(value * 10)
	if tenths % 10 == 0 or tenths >= 1000 then
		return sign .. tostring(math.floor(value)) .. suffix
	end
	return sign .. string.format("%d.%d", tenths // 10, tenths % 10) .. suffix
end

return Damage
