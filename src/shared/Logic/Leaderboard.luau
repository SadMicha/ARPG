--!strict
-- Prism Climb leaderboard (04 §8.5, 06 §19.3, §20.10). One OrderedDataStore keyed by player: best
-- Floor cleared, tie-break by the faster clear. Both go into ONE integer so the store sorts it:
--   score = floor × (maxSeconds + 1) + (maxSeconds − seconds)    (higher is better)
-- A clear counts only if it took at least the Floor's minimum clear time and the AFK rule never
-- fired. Pure: plain numbers.
--
--   Leaderboard.encode(floor, seconds, maxSeconds) -> integer score
--   Leaderboard.decode(score, maxSeconds)          -> (floor, seconds)
--   Leaderboard.isValidClear(floor, seconds, minClearSeconds, afk, maxFloor) -> (ok, reason?)
--   Leaderboard.keepBest(oldScore?, newScore)      -> the score to store (UpdateAsync transform)
--   Leaderboard.isBetter(floorA, secondsA, floorB, secondsB) -> A beats B
--   Leaderboard.storeName(format, season)          -> "ClimbBoard_S0"

local Leaderboard = {}

local function clampSeconds(seconds: number, maxSeconds: number): number
	if seconds ~= seconds then
		return maxSeconds
	end
	return math.clamp(math.floor(seconds + 0.5), 0, maxSeconds)
end

function Leaderboard.encode(floor: number, seconds: number, maxSeconds: number): number
	local f = math.max(0, math.floor(floor))
	return f * (maxSeconds + 1) + (maxSeconds - clampSeconds(seconds, maxSeconds))
end

function Leaderboard.decode(score: number, maxSeconds: number): (number, number)
	local s = math.max(0, math.floor(score))
	local base = maxSeconds + 1
	local floor = s // base
	local seconds = maxSeconds - (s % base)
	return floor, seconds
end

-- reason: "floor" | "tooFast" | "afk" | "time"
function Leaderboard.isValidClear(
	floor: number,
	seconds: number,
	minClearSeconds: { [number]: number },
	afk: boolean,
	maxFloor: number
): (boolean, string?)
	if floor ~= floor or floor ~= math.floor(floor) or floor < 1 or floor > maxFloor then
		return false, "floor"
	end
	if seconds ~= seconds or seconds == math.huge or seconds <= 0 then
		return false, "time"
	end
	if afk then
		return false, "afk"
	end
	local minimum = minClearSeconds[floor]
	if minimum == nil or seconds < minimum then
		return false, "tooFast"
	end
	return true, nil
end

function Leaderboard.keepBest(oldScore: number?, newScore: number): number
	if type(oldScore) ~= "number" or oldScore ~= oldScore then
		return newScore
	end
	return math.max(oldScore, newScore)
end

function Leaderboard.isBetter(floorA: number, secondsA: number, floorB: number, secondsB: number): boolean
	if floorA ~= floorB then
		return floorA > floorB
	end
	return secondsA < secondsB
end

function Leaderboard.storeName(format: string, season: number): string
	return string.format(format, season)
end

return Leaderboard
