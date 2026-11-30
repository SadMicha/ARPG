--!strict
-- XP curve and level-ups (02 §4.2): XP(L) = round_to_10(60 × L^2.2 + 100) to go from L to L+1.
-- The curve table comes from Config/Progression.XpCurve.

local Xp = {}

export type Curve = { coef: number, exponent: number, add: number }

function Xp.roundTo10(x: number): number
	return math.floor(x / 10 + 0.5) * 10
end

-- XP needed to go from `level` to `level + 1`.
function Xp.toNext(level: number, curve: Curve): number
	return Xp.roundTo10(curve.coef * level ^ curve.exponent + curve.add)
end

-- Total XP from level 1 / 0 XP to reaching `level`.
function Xp.totalToReach(level: number, curve: Curve): number
	local total = 0
	for l = 1, level - 1 do
		total += Xp.toNext(l, curve)
	end
	return total
end

-- XP still missing from (level, xp) to reach `target` (0 if already there).
function Xp.neededToReach(level: number, xp: number, target: number, curve: Curve): number
	if level >= target then
		return 0
	end
	return math.max(0, Xp.totalToReach(target, curve) - Xp.totalToReach(level, curve) - xp)
end

-- Adds XP. `ceiling` is the highest level allowed right now (the max level, or a lower scripted
-- prologue ceiling); at the ceiling the bar fills up to one point below full and stops.
-- Returns (newLevel, newXp, levelsGained).
function Xp.add(level: number, xp: number, amount: number, ceiling: number, curve: Curve): (number, number, number)
	local l, x = level, xp + math.max(0, amount)
	local gained = 0
	while l < ceiling do
		local need = Xp.toNext(l, curve)
		if x < need then
			break
		end
		x -= need
		l += 1
		gained += 1
	end
	if l >= ceiling then
		x = math.min(x, Xp.toNext(l, curve) - 1)
	end
	return l, x, gained
end

return Xp
