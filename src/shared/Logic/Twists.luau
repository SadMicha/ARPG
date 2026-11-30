--!strict
-- Prism Climb Twists (04 §8.4): "From Floor 4, each climb shows one big icon that changes the rules a
-- little." Exactly one per climb, no stacking. Pure: Config/Climb.Twists entries come in.
--
--   Twists.pick(floor, seed, order, fromFloor) -> Twist id or nil (deterministic from the run seed)
--   Twists.enemyCount(base, twist?)            -> pack size after the Twist (>= 1)
--   Twists.enemyHp(hp, twist?) ; enemyScale(twist?) ; speedMult(twist?) ; lootMult(twist?)
--   Twists.popsOnDeath(twist?)                 -> Popcorn: every enemy pops a telegraphed circle

local Twists = {}

export type Twist = {
	enemyCountMult: number,
	enemyHpMult: number,
	enemyScale: number,
	speedMult: number,
	popOnDeath: boolean,
	lootBonus: number,
}

-- order = Climb.TwistOrder. The floor is mixed in so the same party sees different Twists per floor.
function Twists.pick(floor: number, seed: number, order: { string }, fromFloor: number): string?
	if floor < fromFloor or #order == 0 then
		return nil
	end
	local n = #order
	return order[((math.floor(math.abs(seed)) + math.floor(floor)) % n) + 1]
end

function Twists.enemyCount(base: number, twist: Twist?): number
	if twist == nil then
		return base
	end
	return math.max(1, math.floor(base * twist.enemyCountMult + 0.5))
end

function Twists.enemyHp(hp: number, twist: Twist?): number
	return if twist then hp * twist.enemyHpMult else hp
end

function Twists.enemyScale(twist: Twist?): number
	return if twist then twist.enemyScale else 1
end

-- Zoomies speeds up heroes AND enemies (the move speed check must use it too).
function Twists.speedMult(twist: Twist?): number
	return if twist then twist.speedMult else 1
end

function Twists.lootMult(twist: Twist?): number
	return if twist then 1 + twist.lootBonus else 1
end

function Twists.popsOnDeath(twist: Twist?): boolean
	return twist ~= nil and twist.popOnDeath
end

return Twists
