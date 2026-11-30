--!strict
-- Prism Climb numbers per Floor (04 §8.3) and the RoomPlan view of a floor. Pure: Config/Climb and the
-- biome Config (Glimmerwood or Coralcrest) come in as plain tables.
--
--   ClimbScaling.mult(floor, perFloor)                    -> 1 + perFloor × (floor − 1)
--   ClimbScaling.highestStartable(bestFloor, min, max)    -> the Floor the Map pre-selects
--   ClimbScaling.isValidFloor(floor, bestFloor, min, max) -> integer, unlocked (clear a Floor to open the next)
--   ClimbScaling.recommendedPower(floor, base, perFloor)  -> ⚡ recommended for the Map's ✓ / !
--   ClimbScaling.lootItems(floor, base, floorsPerExtra)   -> Crack Keeper items: base + 1 per N floors
--   ClimbScaling.legendaryChance(floor, base, perFloor)   -> 10% + 1% per Floor (03 §5)
--   ClimbScaling.milestoneFor(floor, milestones, granted) -> cosmetic id still to grant, or nil
--   ClimbScaling.isEnraged(elapsed, enrageSeconds)        -> Crack Keeper "gets faster after 3 min"
--   ClimbScaling.pickBiome(seed, biomes)                  -> Climb.Biomes entry for this climb
--   ClimbScaling.planSource(biome, climb, keeperKey)      -> a biome-shaped table for RoomPlan.plan

local ClimbScaling = {}

local function clampFloor(floor: number): number
	return math.max(1, math.floor(floor))
end

function ClimbScaling.mult(floor: number, perFloor: number): number
	return 1 + perFloor * (clampFloor(floor) - 1)
end

function ClimbScaling.highestStartable(bestFloor: number, minFloor: number, maxFloor: number): number
	return math.clamp(math.floor(bestFloor) + 1, minFloor, maxFloor)
end

function ClimbScaling.isValidFloor(floor: any, bestFloor: number, minFloor: number, maxFloor: number): boolean
	if type(floor) ~= "number" or floor ~= floor or floor ~= math.floor(floor) then
		return false
	end
	return floor >= minFloor and floor <= ClimbScaling.highestStartable(bestFloor, minFloor, maxFloor)
end

function ClimbScaling.recommendedPower(floor: number, base: number, perFloor: number): number
	return base + perFloor * (clampFloor(floor) - 1)
end

function ClimbScaling.lootItems(floor: number, baseItems: number, floorsPerExtra: number): number
	return baseItems + math.floor(clampFloor(floor) / floorsPerExtra)
end

function ClimbScaling.legendaryChance(floor: number, base: number, perFloor: number): number
	return math.min(1, base + perFloor * clampFloor(floor))
end

-- milestones = Climb.Milestones ({ [floor] = cosmeticId }); granted = climb.milestones (tostring keys).
function ClimbScaling.milestoneFor(
	floor: number,
	milestones: { [number]: string },
	granted: { [string]: boolean }
): string?
	local id = milestones[floor]
	if id == nil or granted[tostring(floor)] == true then
		return nil
	end
	return id
end

function ClimbScaling.isEnraged(elapsed: number, enrageSeconds: number): boolean
	return elapsed >= enrageSeconds
end

-- Deterministic from the run seed, so the Run place rebuilds the same climb from the hand-off.
function ClimbScaling.pickBiome(seed: number, biomes: { string }): string
	local n = #biomes
	return biomes[(math.floor(math.abs(seed)) % n) + 1]
end

-- A table shaped like Config/Glimmerwood with ONE zone (climb.ZoneId) so Logic/RoomPlan plans a
-- floor unchanged: every pack of the biome (denser), the union of its Elites, the Crack Keeper as
-- the boss, the biome's layouts and arena, and the climb's Run overrides (4 dense rooms, no bonus).
function ClimbScaling.planSource(biome: any, climb: any, keeperKey: string): { [string]: any }
	local packs: { any } = {}
	local elites: { string } = {}
	for _, zoneId in biome.ZoneOrder do
		local zone = biome.Zones[zoneId]
		for _, p in zone.packs do
			local copy = table.clone(p)
			copy.count = math.ceil(p.count * climb.DensityMult - 1e-9)
			if p.extra then
				copy.extra = { enemy = p.extra.enemy, count = math.ceil(p.extra.count * climb.DensityMult - 1e-9) }
			end
			table.insert(packs, copy)
		end
		for _, key in zone.elites do
			if not table.find(elites, key) then
				table.insert(elites, key)
			end
		end
	end

	local run = table.clone(biome.Run)
	for k, v in climb.Run do
		run[k] = v
	end

	return {
		Biome = biome.Biome,
		ZoneOrder = { climb.ZoneId },
		Zones = {
			[climb.ZoneId] = {
				id = climb.ZoneId,
				name = "Prism Climb",
				baseLevel = climb.BaseLevel,
				boss = keeperKey,
				packs = packs,
				elites = elites,
			},
		},
		Run = run,
		Layouts = biome.Layouts,
		Bonus = biome.Bonus,
		Arena = biome.Arena,
	}
end

return ClimbScaling
