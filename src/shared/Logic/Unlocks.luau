--!strict
-- Unlock ladder rules shared by ProgressionService (authoritative) and ClientState (UI only), so
-- the two can never disagree about what is open. Pure: the ladder comes in as plain data
-- (Config/Progression.UnlockLadder).
--
-- Hero-scoped ids (skills, Sparks, gear slots) follow the ACTIVE hero's level; everything else
-- (Forge, Daily Goals, party, ...) is account-wide and follows the highest hero level (02 §1.2).

local Unlocks = {}

export type Step = { level: number, system: { string }, quiet: { string } }

local HERO_IDS: { [string]: boolean } = {
	attack = true,
	dodge = true,
	skill1 = true,
	skill2 = true,
	super = true,
	sparks = true,
	specialSpark = true,
}
local SLOT_PREFIX = "slot:"
local SPARK_PREFIX = "spark:"

function Unlocks.isHeroId(id: string): boolean
	return HERO_IDS[id] == true
		or string.sub(id, 1, #SLOT_PREFIX) == SLOT_PREFIX
		or string.sub(id, 1, #SPARK_PREFIX) == SPARK_PREFIX
end

-- The first ladder level that lists `id` (system or quiet), or nil if the ladder never does.
function Unlocks.levelFor(ladder: { Step }, id: string): number?
	for _, step in ladder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return step.level
		end
	end
	return nil
end

-- Highest level among a profile's heroes ({ [heroId]: { level: number } }); 1 with none.
function Unlocks.highestLevel(heroes: { [string]: any }?): number
	local best = 1
	if heroes then
		for _, hero in heroes do
			if type(hero) == "table" and type(hero.level) == "number" and hero.level > best then
				best = hero.level
			end
		end
	end
	return best
end

function Unlocks.isUnlocked(need: number?, id: string, heroLevel: number, highestLevel: number): boolean
	if need == nil then
		return false
	end
	local level = if Unlocks.isHeroId(id) then heroLevel else math.max(heroLevel, highestLevel)
	return level >= need
end

return Unlocks
