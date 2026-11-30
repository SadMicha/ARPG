--!strict
-- Daily Goals day math and banking (04 §6). Pure; works on Types.DailySave-shaped tables.
-- Days are UTC day numbers: floor(unixTime / secondsPerDay), so the reset is 00:00 UTC everywhere.
-- Goals of the last `bankDays` days wait (missed days are issued too), never more than `maxWaiting`
-- unclaimed. Finishing all goals of one day makes that day's bonus chest ready.
--
--   DailyGoals.dayNumber(t, spd)                    DailyGoals.secondsUntilReset(t, spd)
--   DailyGoals.pickForDay(rng, pool, count)         -> goal ids (no repeats within a day)
--   DailyGoals.refresh(daily, today, rules, picker) -> changed: boolean
--   DailyGoals.report(daily, key, amount, goalsCfg) -> { index } goals whose progress moved
--   DailyGoals.claim(daily, index, goalsCfg)        -> ok: boolean (complete and not yet claimed)
--   DailyGoals.bonusReadyDays(daily, perDay)        -> { day } bonus chests ready, oldest first
--   DailyGoals.claimBonus(daily, perDay)            -> day claimed or nil

local DailyGoals = {}

export type Goal = { id: string, progress: number, claimed: boolean, issuedDay: number }
export type Daily = { day: number, goals: { Goal }, bonusClaimed: { [string]: boolean } }
export type GoalCfg = { key: string, target: number }
export type Rules = { perDay: number, bankDays: number, maxWaiting: number }
export type RngLike = { int: (self: any, lo: number, hi: number) -> number }

function DailyGoals.dayNumber(unixTime: number, secondsPerDay: number): number
	return math.floor(unixTime / secondsPerDay)
end

function DailyGoals.secondsUntilReset(unixTime: number, secondsPerDay: number): number
	return secondsPerDay - (math.floor(unixTime) % secondsPerDay)
end

function DailyGoals.pickForDay(rng: RngLike, pool: { string }, count: number): { string }
	local copy = table.clone(pool)
	local out: { string } = {}
	for _ = 1, math.min(count, #copy) do
		local i = rng:int(1, #copy)
		table.insert(out, copy[i])
		copy[i] = copy[#copy]
		copy[#copy] = nil
	end
	return out
end

-- picker(day) returns that day's goal ids; seed it with (userId, day) so a rejoin gets the same goals.
function DailyGoals.refresh(daily: Daily, today: number, rules: Rules, picker: (number) -> { string }): boolean
	if daily.day == today then
		return false
	end
	local oldest = today - rules.bankDays + 1
	-- Drop goals whose bank window ran out.
	local kept: { Goal } = {}
	for _, g in daily.goals do
		if g.issuedDay >= oldest then
			table.insert(kept, g)
		end
	end
	-- Issue every day in the window that has no goals yet (missed days bank too). A first refresh
	-- (day 0, e.g. the L10 unlock) starts with today only.
	local first = if daily.day <= 0 then today else math.max(daily.day + 1, oldest)
	for day = first, today do
		for _, id in picker(day) do
			table.insert(kept, { id = id, progress = 0, claimed = false, issuedDay = day })
		end
	end
	-- Never more than maxWaiting unclaimed: the oldest unclaimed go first.
	local waiting = 0
	for _, g in kept do
		if not g.claimed then
			waiting += 1
		end
	end
	local i = 1
	while waiting > rules.maxWaiting and i <= #kept do
		if not kept[i].claimed then
			table.remove(kept, i)
			waiting -= 1
		else
			i += 1
		end
	end
	daily.goals = kept
	for key in daily.bonusClaimed do
		local d = tonumber(key)
		if d == nil or d < oldest then
			daily.bonusClaimed[key] = nil
		end
	end
	daily.day = today
	return true
end

function DailyGoals.report(daily: Daily, key: string, amount: number, goalsCfg: { [string]: GoalCfg }): { number }
	local moved: { number } = {}
	if amount <= 0 then
		return moved
	end
	for index, g in daily.goals do
		local cfg = goalsCfg[g.id]
		if cfg and cfg.key == key and not g.claimed and g.progress < cfg.target then
			g.progress = math.min(cfg.target, g.progress + amount)
			table.insert(moved, index)
		end
	end
	return moved
end

function DailyGoals.isComplete(g: Goal, goalsCfg: { [string]: GoalCfg }): boolean
	local cfg = goalsCfg[g.id]
	return cfg ~= nil and g.progress >= cfg.target
end

function DailyGoals.claim(daily: Daily, index: number, goalsCfg: { [string]: GoalCfg }): boolean
	local g = daily.goals[index]
	if g == nil or g.claimed or not DailyGoals.isComplete(g, goalsCfg) then
		return false
	end
	g.claimed = true
	return true
end

function DailyGoals.bonusReadyDays(daily: Daily, perDay: number): { number }
	local issued: { [number]: number } = {}
	local claimed: { [number]: number } = {}
	for _, g in daily.goals do
		issued[g.issuedDay] = (issued[g.issuedDay] or 0) + 1
		if g.claimed then
			claimed[g.issuedDay] = (claimed[g.issuedDay] or 0) + 1
		end
	end
	local out: { number } = {}
	for day, n in issued do
		if n >= perDay and (claimed[day] or 0) >= perDay and not daily.bonusClaimed[tostring(day)] then
			table.insert(out, day)
		end
	end
	table.sort(out)
	return out
end

function DailyGoals.claimBonus(daily: Daily, perDay: number): number?
	local ready = DailyGoals.bonusReadyDays(daily, perDay)
	local day = ready[1]
	if day == nil then
		return nil
	end
	daily.bonusClaimed[tostring(day)] = true
	return day
end

return DailyGoals
