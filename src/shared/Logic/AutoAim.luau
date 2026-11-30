--!strict
-- Auto-aim target choice (01 §4), shared by the client (instant aim) and the server (fallback
-- when the client sends no aim). Pure: candidates are plain records, no requires.
--
-- Order: a boss in the cone and in range > the sticky target if still in range >
-- the closest enemy in the cone (ties: lower hp) > the closest enemy within fallbackRadius > 0.

local AutoAim = {}

export type Candidate = {
	id: number,
	x: number,
	z: number,
	r: number, -- body radius
	hp: number, -- any comparable health value (fraction is fine)
	isBoss: boolean,
}

local function inCone(ox: number, oz: number, fx: number, fz: number, cosHalf: number, x: number, z: number): boolean
	local dx, dz = x - ox, z - oz
	local d = math.sqrt(dx * dx + dz * dz)
	if d < 1e-6 then
		return true
	end
	return (dx * fx + dz * fz) / d >= cosHalf
end

-- (faceX, faceZ) must be a unit vector (move or facing direction). halfCone in radians.
-- Returns the chosen id, or 0 when the attack should just fire in the facing direction.
function AutoAim.pick(
	ox: number,
	oz: number,
	faceX: number,
	faceZ: number,
	range: number,
	halfCone: number,
	fallbackRadius: number,
	candidates: { Candidate },
	count: number,
	stickyId: number
): number
	local cosHalf = math.cos(halfCone)
	local bestBoss, bestBossD = 0, math.huge
	local bestCone, bestConeD, bestConeHp = 0, math.huge, math.huge
	local bestNear, bestNearD = 0, math.huge
	local stickyOk = false

	for i = 1, count do
		local c = candidates[i]
		local dx, dz = c.x - ox, c.z - oz
		-- Distance to the body edge, so big enemies count as "in range" at their rim.
		local d = math.max(0, math.sqrt(dx * dx + dz * dz) - c.r)
		local inRange = d <= range
		if c.id == stickyId and inRange then
			stickyOk = true
		end
		if inRange and inCone(ox, oz, faceX, faceZ, cosHalf, c.x, c.z) then
			if c.isBoss and d < bestBossD then
				bestBoss, bestBossD = c.id, d
			end
			if d < bestConeD or (d == bestConeD and c.hp < bestConeHp) then
				bestCone, bestConeD, bestConeHp = c.id, d, c.hp
			end
		end
		if d <= fallbackRadius and d < bestNearD then
			bestNear, bestNearD = c.id, d
		end
	end

	if bestBoss ~= 0 then
		return bestBoss
	end
	if stickyOk and stickyId ~= 0 then
		return stickyId
	end
	if bestCone ~= 0 then
		return bestCone
	end
	return bestNear
end

return AutoAim
