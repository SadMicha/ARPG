--!strict
-- Boss Legendary roll with bad-luck protection (03 §4.2, §5). Pure.
-- Each boss kill without a Legendary fills one segment of the orange meter; after `pityAt` empty
-- kills the next boss guarantees one. Any Legendary (from any source) empties the meter. The first
-- kill of the biome boss guarantees the player's first Legendary.
--
--   BadLuck.rollBoss(rng, chance, meter, pityAt, guaranteed) -> (dropsLegendary, newMeter)
--   BadLuck.firstGuaranteed(bossKey, firstBossKey, legendariesFound) -> boolean
--   BadLuck.onLegendaryFound(meter) -> 0
--   BadLuck.segments(meter, pityAt) -> filled segments for the HUD (0..pityAt)

local BadLuck = {}

export type RngLike = { chance: (self: any, p: number) -> boolean }

function BadLuck.rollBoss(
	rng: RngLike,
	chance: number,
	meter: number,
	pityAt: number,
	guaranteed: boolean
): (boolean, number)
	-- Roll first so the RNG sequence does not depend on the meter (reproducible tests).
	local lucky = rng:chance(chance)
	if guaranteed or lucky or meter >= pityAt then
		return true, 0
	end
	return false, math.min(meter + 1, pityAt)
end

function BadLuck.firstGuaranteed(bossKey: string, firstBossKey: string, legendariesFound: number): boolean
	return bossKey == firstBossKey and legendariesFound <= 0
end

function BadLuck.onLegendaryFound(_meter: number): number
	return 0
end

function BadLuck.segments(meter: number, pityAt: number): number
	return math.clamp(math.floor(meter), 0, pityAt)
end

return BadLuck
