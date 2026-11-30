--!strict
-- Pure 2D hit tests on the XZ plane (06 §16.1). Enemies are circles; every skill is one of
-- 5 shapes (01 §4): melee arc, projectile, ground circle, dash line, self aura.
-- Plain numbers only (no Vector2) so the same code runs on the server, the client and in tests.
--
-- Yaw convention (shared with SnapshotCodec and the renderer): CFrame.Angles(0, yaw, 0) faces
-- the direction (dirX, dirZ) = (-sin(yaw), -cos(yaw)).

local Shapes2D = {}

function Shapes2D.isFiniteNumber(n: any): boolean
	-- NaN fails n == n; inf fails the bounds. Remote arguments must pass this before use.
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

function Shapes2D.distSq(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	return dx * dx + dz * dz
end

-- Returns the unit vector and the original length. A zero vector stays (0, 0, 0).
function Shapes2D.normalize(x: number, z: number): (number, number, number)
	local len = math.sqrt(x * x + z * z)
	if len < 1e-6 then
		return 0, 0, 0
	end
	return x / len, z / len, len
end

function Shapes2D.yawFromDir(dirX: number, dirZ: number): number
	return math.atan2(-dirX, -dirZ)
end

function Shapes2D.dirFromYaw(yaw: number): (number, number)
	return -math.sin(yaw), -math.cos(yaw)
end

-- Moves (tx, tz) toward (ox, oz) so it is at most maxRange away. Used to clamp aim points.
function Shapes2D.clampToRange(ox: number, oz: number, tx: number, tz: number, maxRange: number): (number, number)
	local dx, dz = tx - ox, tz - oz
	local d2 = dx * dx + dz * dz
	if d2 <= maxRange * maxRange then
		return tx, tz
	end
	local s = maxRange / math.sqrt(d2)
	return ox + dx * s, oz + dz * s
end

-- Ground circle and self aura: does a circle of `radius` at (cx, cz) touch the enemy circle?
function Shapes2D.circleHits(cx: number, cz: number, radius: number, ex: number, ez: number, er: number): boolean
	local reach = radius + er
	return Shapes2D.distSq(cx, cz, ex, ez) <= reach * reach
end

-- Melee arc / cone. (dirX, dirZ) must be a unit vector; halfAngle is in radians.
function Shapes2D.arcHits(
	ox: number,
	oz: number,
	dirX: number,
	dirZ: number,
	range: number,
	halfAngle: number,
	ex: number,
	ez: number,
	er: number
): boolean
	local dx, dz = ex - ox, ez - oz
	local d2 = dx * dx + dz * dz
	local reach = range + er
	if d2 > reach * reach then
		return false
	end
	if d2 <= er * er or halfAngle >= math.pi then
		return true -- the attacker stands inside the enemy, or the arc is a full spin
	end
	local d = math.sqrt(d2)
	local cosA = math.clamp((dx * dirX + dz * dirZ) / d, -1, 1)
	-- Widen the cone by the angle the enemy's radius covers, so big enemies are hit at the edge.
	local slack = math.asin(math.min(er / d, 1))
	return math.acos(cosA) <= halfAngle + slack
end

-- Closest point on segment A-B to point P.
function Shapes2D.closestOnSegment(
	ax: number,
	az: number,
	bx: number,
	bz: number,
	px: number,
	pz: number
): (number, number)
	local abx, abz = bx - ax, bz - az
	local len2 = abx * abx + abz * abz
	if len2 < 1e-9 then
		return ax, az
	end
	local t = math.clamp(((px - ax) * abx + (pz - az) * abz) / len2, 0, 1)
	return ax + abx * t, az + abz * t
end

-- Dash line and projectile sweep: a capsule of `halfWidth` around segment A-B.
function Shapes2D.lineHits(
	ax: number,
	az: number,
	bx: number,
	bz: number,
	halfWidth: number,
	ex: number,
	ez: number,
	er: number
): boolean
	local cx, cz = Shapes2D.closestOnSegment(ax, az, bx, bz, ex, ez)
	local reach = halfWidth + er
	return Shapes2D.distSq(cx, cz, ex, ez) <= reach * reach
end

-- Axis-aligned box test (room bounds, fountains, portals). half sizes, not full sizes.
function Shapes2D.pointInBox(x: number, z: number, cx: number, cz: number, halfX: number, halfZ: number): boolean
	return math.abs(x - cx) <= halfX and math.abs(z - cz) <= halfZ
end

return Shapes2D
