--!strict
-- Zone run planning (04 §3.5): which rooms, which hand-made layouts, mirrored or not, and which
-- enemy packs stand where, all from one seed. Pure and deterministic: the same seed and inputs give
-- the same plan on every server (the Run place rebuilds it from the PartyHandoff seed).
--
--   RoomPlan.plan(rng, biome, enemies, zoneId, opts) -> Plan   (shape = Types.ZoneRunPlan)
--   RoomPlan.mirrorX(x, mirror)                     -> x or −x
--   RoomPlan.shuffle(rng, list)                      Fisher-Yates in place, returns list
--   RoomPlan.trail(points, spacing, out?)            -> flat { x1, z1, ... } every `spacing` studs
--
-- `biome` is Config/Glimmerwood or Config/Coralcrest (same shape), or a Prism Climb floor view from
-- Logic/ClimbScaling.planSource; `enemies` is Config/Enemies (for archetypes and Elite modifiers).
-- Rooms run toward −Z: room 1's +Z edge sits at (originX + its entrance X, originZ).

local RoomPlan = {}

export type RngLike = {
	next: (self: any) -> number,
	int: (self: any, lo: number, hi: number) -> number,
	chance: (self: any, p: number) -> boolean,
}

export type Pack = {
	wave: number,
	enemy: string,
	count: number,
	x: number,
	z: number,
	spread: number,
	elite: boolean,
	modifier: number?,
}

export type Room = {
	index: number,
	id: string,
	kind: string, -- "fight" | "bonus" | "elite" | "arena"
	layoutId: string,
	mirror: boolean,
	bonusKind: string?,
	cx: number,
	cz: number,
	sizeX: number,
	sizeZ: number,
	entranceX: number,
	entranceZ: number,
	exitX: number,
	exitZ: number,
	waves: number,
	packs: { Pack },
	trail: { number },
}

export type Plan = {
	zoneId: string,
	seed: number,
	level: number,
	partySize: number,
	originX: number,
	originZ: number,
	rooms: { Room },
}

export type Opts = {
	seed: number, -- stored in the plan only (the caller made `rng` from it)
	level: number, -- zone level (fixed per zone, Config baseLevel; 10 §1.1)
	partySize: number,
	originX: number,
	originZ: number,
	enemiesPerExtra: number, -- Config/Enemies.PartyEnemiesPerExtra
}

function RoomPlan.mirrorX(x: number, mirror: boolean): number
	return if mirror then -x else x
end

function RoomPlan.shuffle<T>(rng: RngLike, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = rng:int(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

-- points = { { x, z }, ... } (already in world space). Emits the first point, then one every
-- `spacing` studs along the polyline, then the last point.
function RoomPlan.trail(points: { { number } }, spacing: number, out: { number }?): { number }
	local result: { number } = out or {}
	table.clear(result)
	if #points == 0 then
		return result
	end
	table.insert(result, points[1][1])
	table.insert(result, points[1][2])
	local carry = 0 -- distance walked since the last emitted dot
	for i = 1, #points - 1 do
		local ax, az = points[i][1], points[i][2]
		local bx, bz = points[i + 1][1], points[i + 1][2]
		local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		local d = spacing - carry
		while d <= len and len > 0 do
			local t = d / len
			table.insert(result, ax + (bx - ax) * t)
			table.insert(result, az + (bz - az) * t)
			d += spacing
		end
		carry = len - (d - spacing)
	end
	local last = points[#points]
	local n = #result
	if result[n - 1] ~= last[1] or result[n] ~= last[2] then
		table.insert(result, last[1])
		table.insert(result, last[2])
	end
	return result
end

local function scaled(count: number, partySize: number, perExtra: number): number
	local n = math.clamp(math.floor(partySize), 1, 4)
	return math.ceil(count * (1 + perExtra * (n - 1)) - 1e-9)
end

local function spreadFor(count: number): number
	return math.min(6, 1.5 + count * 0.6)
end

-- Modifier indices an Elite of `archetype` may roll: the random pool plus archetype-only ones.
-- Mini-boss-only modifiers (Shielded, Splits) are named by a mini-boss record, never rolled here.
local function modifierChoices(enemies: any, archetype: string): { number }
	local out: { number } = {}
	local mods = enemies.Elite.Modifiers
	for _, index in enemies.Elite.RandomPool do
		local m = mods[index]
		if m.archetypes == nil or table.find(m.archetypes, archetype) then
			table.insert(out, index)
		end
	end
	for index, m in mods do
		if m.miniBossOnly then
			continue
		end
		if m.archetypes and table.find(m.archetypes, archetype) and not table.find(out, index) then
			table.insert(out, index)
		end
	end
	return out
end

local function addPack(packs: { Pack }, tpl: any, wave: number, x: number, z: number, opts: Opts)
	local count = scaled(tpl.count, opts.partySize, opts.enemiesPerExtra)
	table.insert(packs, {
		wave = wave,
		enemy = tpl.enemy,
		count = count,
		x = x,
		z = z,
		spread = spreadFor(count),
		elite = false,
	})
	local extra = tpl.extra
	if extra then
		local n = scaled(extra.count, opts.partySize, opts.enemiesPerExtra)
		table.insert(packs, {
			wave = wave,
			enemy = extra.enemy,
			count = n,
			x = x,
			z = z,
			spread = spreadFor(count + n),
			elite = false,
		})
	end
end

function RoomPlan.plan(rng: RngLike, biome: any, enemies: any, zoneId: string, opts: Opts): Plan
	local zone = biome.Zones[zoneId]
	assert(zone ~= nil, "unknown zone " .. zoneId)
	local run = biome.Run

	local kinds: { string } = {}
	for _, kind in run.sequence do
		if kind ~= "bonus" or rng:chance(run.bonusChance) then
			table.insert(kinds, kind)
		end
	end

	-- Distinct layouts for the fight/elite rooms ("each run picks 3-4", 04 §3.5).
	local order: { number } = {}
	for i = 1, #biome.Layouts do
		order[i] = i
	end
	RoomPlan.shuffle(rng, order)
	local nextLayout = 0

	local rooms: { Room } = {}
	local cursorX, cursorTopZ = opts.originX, opts.originZ
	for index, kind in kinds do
		local layout: any
		local mirror = false
		local bonusKind: string? = nil
		local layoutId: string
		if kind == "fight" or kind == "elite" then
			nextLayout += 1
			layout = biome.Layouts[order[(nextLayout - 1) % #order + 1]]
			mirror = rng:chance(run.mirrorChance)
			layoutId = layout.id
		elseif kind == "bonus" then
			layout = biome.Bonus
			bonusKind = biome.Bonus.Kinds[rng:int(1, #biome.Bonus.Kinds)]
			layoutId = bonusKind :: string
		else
			layout = biome.Arena
			layoutId = "arena"
		end

		local sizeX, sizeZ = layout.size[1], layout.size[2]
		local entLocalX = RoomPlan.mirrorX(layout.entrance[1], mirror)
		local cx = cursorX - entLocalX
		local cz = cursorTopZ - sizeZ / 2
		local exitLocal = layout.exit or { 0, -sizeZ / 2 } -- the arena has portals, not an exit
		local exitX = cx + RoomPlan.mirrorX(exitLocal[1], mirror)
		local exitZ = cz + exitLocal[2]

		local trailPoints: { { number } } = {}
		for _, p in layout.trail or { layout.entrance, layout.bossSpawn } do
			table.insert(trailPoints, { cx + RoomPlan.mirrorX(p[1], mirror), cz + p[2] })
		end

		local packs: { Pack } = {}
		local waves = 0
		if kind == "fight" then
			waves = rng:int(run.wavesPerFightRoom[1], run.wavesPerFightRoom[2])
			local spots = RoomPlan.shuffle(rng, table.clone(layout.packSpots))
			local templates = RoomPlan.shuffle(rng, table.clone(zone.packs))
			for i, spot in spots do
				local tpl = templates[(i - 1) % #templates + 1]
				addPack(packs, tpl, (i - 1) % waves + 1, cx + RoomPlan.mirrorX(spot[1], mirror), cz + spot[2], opts)
			end
		elseif kind == "elite" then
			waves = 1
			local spots = RoomPlan.shuffle(rng, table.clone(layout.packSpots))
			local eliteCount = rng:int(run.eliteCount[1], run.eliteCount[2])
			for i = 1, eliteCount do
				local key = zone.elites[rng:int(1, #zone.elites)]
				local choices = modifierChoices(enemies, enemies[key].archetype)
				local spot = spots[i]
				table.insert(packs, {
					wave = 1,
					enemy = key,
					count = 1,
					x = cx + RoomPlan.mirrorX(spot[1], mirror),
					z = cz + spot[2],
					spread = 0,
					elite = true,
					modifier = if #choices > 0 then choices[rng:int(1, #choices)] else nil,
				})
			end
			local templates = RoomPlan.shuffle(rng, table.clone(zone.packs))
			for i = 1, run.eliteRoomPacks do
				local spot = spots[eliteCount + i]
				addPack(packs, templates[i], 1, cx + RoomPlan.mirrorX(spot[1], mirror), cz + spot[2], opts)
			end
		elseif kind == "arena" then
			waves = 1
			local boss = layout.bossSpawn
			table.insert(packs, {
				wave = 1,
				enemy = zone.boss,
				count = 1,
				x = cx + boss[1],
				z = cz + boss[2],
				spread = 0,
				elite = false,
			})
		end

		table.insert(rooms, {
			index = index,
			id = run.roomIds[index],
			kind = kind,
			layoutId = layoutId,
			mirror = mirror,
			bonusKind = bonusKind,
			cx = cx,
			cz = cz,
			sizeX = sizeX,
			sizeZ = sizeZ,
			entranceX = cx + entLocalX,
			entranceZ = cz + layout.entrance[2],
			exitX = exitX,
			exitZ = exitZ,
			waves = waves,
			packs = packs,
			trail = RoomPlan.trail(trailPoints, run.trailSpacing),
		})

		cursorX = exitX
		cursorTopZ = cz - sizeZ / 2 - run.corridorLength
	end

	return {
		zoneId = zoneId,
		seed = opts.seed,
		level = opts.level,
		partySize = opts.partySize,
		originX = opts.originX,
		originZ = opts.originZ,
		rooms = rooms,
	}
end

return RoomPlan
