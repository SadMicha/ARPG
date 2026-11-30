--!strict
-- Summon budgets (02 §2.1, 06 §17.1). Pure.
-- Caps: <= perPlayer per player (Gizmo counts), <= perServer per run server.
-- Over a cap, the oldest non-Gizmo summon goes: the player's own when the player cap is hit, the
-- one of the player with the most summons when the server cap is hit. Gizmo is never evicted; if
-- nothing can be evicted the new summon is refused.
--
--   SummonBudget.evictFor(summons, ownerUserId, skillKind, skillMaxActive, perPlayer, perServer)
--     -> (allowed: boolean, evictIds: { number })

local SummonBudget = {}

export type SummonInfo = {
	id: number,
	ownerUserId: number,
	kind: string, -- Config/Summons key
	isGizmo: boolean,
	spawnedAt: number,
}

local function oldestWhere(
	summons: { SummonInfo },
	skip: { [number]: boolean },
	pred: (SummonInfo) -> boolean
): SummonInfo?
	local best: SummonInfo? = nil
	for _, s in summons do
		if not skip[s.id] and not s.isGizmo and pred(s) then
			if best == nil or s.spawnedAt < best.spawnedAt or (s.spawnedAt == best.spawnedAt and s.id < best.id) then
				best = s
			end
		end
	end
	return best
end

-- summons = every live summon on the server. skillKind/skillMaxActive = the per-skill cap
-- (Turret Pop: "turret", 2 or 3), checked first. Returns the ids to despawn before spawning.
function SummonBudget.evictFor(
	summons: { SummonInfo },
	ownerUserId: number,
	skillKind: string,
	skillMaxActive: number,
	perPlayer: number,
	perServer: number
): (boolean, { number })
	local evict: { number } = {}
	local gone: { [number]: boolean } = {}

	local function countOwner(owner: number, kind: string?): number
		local n = 0
		for _, s in summons do
			if not gone[s.id] and s.ownerUserId == owner and (kind == nil or s.kind == kind) then
				n += 1
			end
		end
		return n
	end
	local function countAll(): number
		local n = 0
		for _, s in summons do
			if not gone[s.id] then
				n += 1
			end
		end
		return n
	end
	local function take(s: SummonInfo?): boolean
		if s == nil then
			return false
		end
		gone[s.id] = true
		table.insert(evict, s.id)
		return true
	end

	-- 1. The skill's own cap (e.g. a third turret replaces the oldest turret).
	while countOwner(ownerUserId, skillKind) >= skillMaxActive do
		if
			not take(oldestWhere(summons, gone, function(s)
				return s.ownerUserId == ownerUserId and s.kind == skillKind
			end))
		then
			return false, {}
		end
	end
	-- 2. The player cap.
	while countOwner(ownerUserId, nil) >= perPlayer do
		if not take(oldestWhere(summons, gone, function(s)
			return s.ownerUserId == ownerUserId
		end)) then
			return false, {}
		end
	end
	-- 3. The server cap: evict from whoever owns the most (ties: the lower userId, so it is stable).
	while countAll() >= perServer do
		local counts: { [number]: number } = {}
		for _, s in summons do
			if not gone[s.id] and not s.isGizmo then
				counts[s.ownerUserId] = (counts[s.ownerUserId] or 0) + 1
			end
		end
		local victim, most = 0, 0
		for owner, n in counts do
			if n > most or (n == most and owner < victim) then
				victim, most = owner, n
			end
		end
		if most == 0 or not take(oldestWhere(summons, gone, function(s)
			return s.ownerUserId == victim
		end)) then
			return false, {}
		end
	end
	return true, evict
end

return SummonBudget
