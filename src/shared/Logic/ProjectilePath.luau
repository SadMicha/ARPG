--!strict
-- Player projectiles are never streamed (06 §17): the server resolves each one at cast time into a
-- path of straight segments plus an ordered hit list, sends one spawn event with the path, and
-- applies every hit when the projectile would arrive (distance along the path / speed). Clients fly
-- the same path. Pure: plain numbers, targets are plain records.
--
--   ProjectilePath.fan(dirX, dirZ, count, spreadDeg)        -> { { dx, dz } } evenly spread, centred
--   ProjectilePath.straight(ox, oz, dirX, dirZ, range)      -> flat path { ox, oz, ex, ez }
--   ProjectilePath.hitsAlong(path, halfWidth, targets, pierce) -> (hits, path) straight / pierce:
--       no pierce = the first hit ends the flight (path is cut there); pierce = every target on it
--   ProjectilePath.bounce(ox, oz, first, targets, bounces, bounceRange, maxHops) -> (path, hits)
--       Bolt Wrench: first target, then the nearest unhit target within bounceRange, repeated
--   ProjectilePath.withReturn(path)                         -> NEW path that flies back to the start
--   ProjectilePath.length(path) ; arrivalTimes(path, speed) ; pointAt(path, distance) -> (x, z)

local ProjectilePath = {}

export type Target = { id: number, x: number, z: number, r: number }
export type Hit = { id: number, at: number, x: number, z: number } -- at = distance along the path

local function norm(x: number, z: number): (number, number)
	local len = math.sqrt(x * x + z * z)
	if len < 1e-9 then
		return 0, -1 -- no direction: fire "forward" (-Z, the way runs advance)
	end
	return x / len, z / len
end

function ProjectilePath.fan(dirX: number, dirZ: number, count: number, spreadDeg: number): { { number } }
	local dx, dz = norm(dirX, dirZ)
	local n = math.max(1, math.floor(count))
	local out: { { number } } = {}
	if n == 1 then
		out[1] = { dx, dz }
		return out
	end
	local full = math.rad(spreadDeg)
	-- A 360° ring must not put the first and last bolt on the same line.
	local step = if spreadDeg >= 360 then full / n else full / (n - 1)
	local start = if spreadDeg >= 360 then 0 else -full / 2
	for i = 0, n - 1 do
		local a = start + step * i
		local c, s = math.cos(a), math.sin(a)
		out[i + 1] = { dx * c - dz * s, dx * s + dz * c }
	end
	return out
end

function ProjectilePath.straight(ox: number, oz: number, dirX: number, dirZ: number, range: number): { number }
	local dx, dz = norm(dirX, dirZ)
	return { ox, oz, ox + dx * range, oz + dz * range }
end

function ProjectilePath.length(path: { number }): number
	local total = 0
	for i = 1, #path - 3, 2 do
		local ax, az, bx, bz = path[i], path[i + 1], path[i + 2], path[i + 3]
		total += math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
	end
	return total
end

-- Time (seconds after the cast) the projectile reaches each path point: { 0, t2, t3, ... }.
function ProjectilePath.arrivalTimes(path: { number }, speed: number): { number }
	local out: { number } = { 0 }
	local walked = 0
	for i = 1, #path - 3, 2 do
		local ax, az, bx, bz = path[i], path[i + 1], path[i + 2], path[i + 3]
		walked += math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		table.insert(out, walked / speed)
	end
	return out
end

-- Allocation-free: clients call it every frame while flying a pooled bolt.
function ProjectilePath.pointAt(path: { number }, distance: number): (number, number)
	local left = math.max(0, distance)
	for i = 1, #path - 3, 2 do
		local ax, az, bx, bz = path[i], path[i + 1], path[i + 2], path[i + 3]
		local seg = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		if left <= seg and seg > 0 then
			local t = left / seg
			return ax + (bx - ax) * t, az + (bz - az) * t
		end
		left -= seg
	end
	local n = #path
	return path[n - 1], path[n]
end

-- Straight (one segment) paths only. Targets are hit when their circle (r) touches the bolt's
-- half width. Returns the hits in flight order and the path actually flown.
function ProjectilePath.hitsAlong(
	path: { number },
	halfWidth: number,
	targets: { Target },
	pierce: boolean
): ({ Hit }, { number })
	local ax, az, bx, bz = path[1], path[2], path[3], path[4]
	local vx, vz = bx - ax, bz - az
	local len = math.sqrt(vx * vx + vz * vz)
	local hits: { Hit } = {}
	if len < 1e-9 then
		return hits, path
	end
	local ux, uz = vx / len, vz / len
	for _, t in targets do
		local px, pz = t.x - ax, t.z - az
		local along = px * ux + pz * uz
		if along >= -t.r and along <= len + t.r then
			local side = math.abs(px * uz - pz * ux)
			if side <= halfWidth + t.r then
				local at = math.clamp(along, 0, len)
				table.insert(hits, { id = t.id, at = at, x = ax + ux * at, z = az + uz * at })
			end
		end
	end
	table.sort(hits, function(a, b)
		if a.at == b.at then
			return a.id < b.id
		end
		return a.at < b.at
	end)
	if pierce or #hits == 0 then
		return hits, path
	end
	local first = hits[1]
	return { first }, { ax, az, first.x, first.z }
end

-- Bolt Wrench: flies to `first`, then hops to the nearest target not hit yet within bounceRange,
-- `bounces` times at most (and never more than maxHops points). Each hop ends on the target.
function ProjectilePath.bounce(
	ox: number,
	oz: number,
	first: Target,
	targets: { Target },
	bounces: number,
	bounceRange: number,
	maxHops: number
): ({ number }, { Hit })
	local path: { number } = { ox, oz, first.x, first.z }
	local walked = math.sqrt((first.x - ox) ^ 2 + (first.z - oz) ^ 2)
	local hits: { Hit } = { { id = first.id, at = walked, x = first.x, z = first.z } }
	local used: { [number]: boolean } = { [first.id] = true }
	local cx, cz = first.x, first.z
	local hops = math.min(math.max(0, math.floor(bounces)), math.max(0, maxHops - 1))
	for _ = 1, hops do
		local best: Target? = nil
		local bestD = bounceRange * bounceRange
		for _, t in targets do
			if not used[t.id] then
				local d = (t.x - cx) ^ 2 + (t.z - cz) ^ 2
				if d <= bestD then
					best, bestD = t, d
				end
			end
		end
		if best == nil then
			break
		end
		used[best.id] = true
		walked += math.sqrt(bestD)
		table.insert(path, best.x)
		table.insert(path, best.z)
		table.insert(hits, { id = best.id, at = walked, x = best.x, z = best.z })
		cx, cz = best.x, best.z
	end
	return path, hits
end

-- Boomerang: the same points again in reverse, ending where it started.
function ProjectilePath.withReturn(path: { number }): { number }
	local out = table.clone(path)
	for i = #path - 3, 1, -2 do
		table.insert(out, path[i])
		table.insert(out, path[i + 1])
	end
	return out
end

return ProjectilePath
