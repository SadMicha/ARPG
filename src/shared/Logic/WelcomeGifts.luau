--!strict
-- Welcome Gifts (07 §2.3, GDD 3.1): one gift per UTC day you play, for your first `days` play days.
-- Skipping a day just pauses it (no streaks, nothing lost). Tomorrow's gift is always previewed.
-- Pure: the save is { claimed, lastClaimDay } (Types.WelcomeSave).
--
--   WelcomeGifts.dayNumber(t, secondsPerDay)  -> UTC day number
--   WelcomeGifts.state(save, today, days)     -> View (what the gift box shows)
--   WelcomeGifts.claim(save, today, days)     -> gift index claimed now, or nil (mutates save)

local WelcomeGifts = {}

export type Save = { claimed: number, lastClaimDay: number }

export type View = {
	claimed: number,
	done: boolean, -- all gifts claimed: the box goes away
	canClaim: boolean, -- a gift is waiting today
	today: number?, -- index of the gift you can open now
	tomorrow: number?, -- index of the next gift (the silhouette with "Tomorrow!")
}

function WelcomeGifts.dayNumber(t: number, secondsPerDay: number): number
	return math.floor(t / secondsPerDay)
end

function WelcomeGifts.state(save: Save, today: number, days: number): View
	local claimed = math.clamp(math.floor(save.claimed), 0, days)
	local done = claimed >= days
	local canClaim = not done and today > save.lastClaimDay
	local nextIndex = claimed + 1
	local todayIndex: number? = if canClaim then nextIndex else nil
	-- Tomorrow = the gift after the one you can open now, or the next one if today's is opened.
	local tomorrowIndex = if canClaim then nextIndex + 1 else nextIndex
	return {
		claimed = claimed,
		done = done,
		canClaim = canClaim,
		today = todayIndex,
		tomorrow = if tomorrowIndex <= days then tomorrowIndex else nil,
	}
end

function WelcomeGifts.claim(save: Save, today: number, days: number): number?
	local view = WelcomeGifts.state(save, today, days)
	if not view.canClaim then
		return nil
	end
	save.claimed = view.claimed + 1
	save.lastClaimDay = today
	return save.claimed
end

return WelcomeGifts
