--!strict
-- Lumi's Lantern (GDD 3.1): after `needed` party wipes in a row on the same story boss or mini-boss,
-- the next attempt gives every party member more max Health and Damage. Resets on a win. Never in
-- Prism Climb. Counters live per player in world.lanternWipes (bossKey -> wipes). Pure.
--
--   Lantern.isStoryBoss(key, def, excluded) -> def.lantern and not excluded (never a Crack Keeper)
--   Lantern.onWipe(wipes, key)              -> new count (mutates)
--   Lantern.onWin(wipes, key)                  reset (mutates)
--   Lantern.isActive(wipes, key, needed, inClimb) -> the next attempt gets the lantern
--   Lantern.mults(active, healthMult, damageMult) -> (healthMult, damageMult) to apply (1, 1 if off)
--   Lantern.partyActive(counts, needed)     -> any member qualifies -> the whole party gets it

local Lantern = {}

function Lantern.isStoryBoss(key: string, def: any, excluded: { [string]: boolean }): boolean
	return type(def) == "table" and def.lantern == true and def.keeper ~= true and excluded[key] ~= true
end

function Lantern.onWipe(wipes: { [string]: number }, key: string): number
	local n = (wipes[key] or 0) + 1
	wipes[key] = n
	return n
end

function Lantern.onWin(wipes: { [string]: number }, key: string)
	wipes[key] = nil
end

function Lantern.isActive(wipes: { [string]: number }, key: string, needed: number, inClimb: boolean): boolean
	if inClimb then
		return false
	end
	return (wipes[key] or 0) >= needed
end

function Lantern.mults(active: boolean, healthMult: number, damageMult: number): (number, number)
	if not active then
		return 1, 1
	end
	return healthMult, damageMult
end

-- counts = each party member's wipe count on this boss. "Every party member" gets the lantern, so
-- one member who qualifies lights it for all (a friend who joined late never blocks the help).
function Lantern.partyActive(counts: { number }, needed: number): boolean
	for _, n in counts do
		if n >= needed then
			return true
		end
	end
	return false
end

return Lantern
