--!strict
-- Anti-exploit thresholds (06 §16.3, §20). Soft response first: flags add to cheatScore and are
-- logged; only extreme repeated scores kick. Kids on bad Wi-Fi are never banned. Zero requires.

local AntiCheat = {
	SpeedCheckInterval = 0.5,
	SpeedTolerance = 1.25, -- allowed = base × (1 + items ≤ 30%) × status × tolerance
	DodgeBurstStuds = 10,
	TeleportStuds = 40, -- any jump larger than this (without an allowance) snaps back
	BurstWindow = 1.0, -- seconds a granted burst allowance stays valid
	StationRange = 10,
	-- Floors sit at Y = 0 and the hub jump peaks near Y = 11: a root far above that is flying.
	MaxRootHeight = 24,
	-- After a server move (respawn, travel, rig swap) the speed check pauses this long, and the
	-- new anchor must lie within walking reach of the server's target (+ this slack, studs).
	TeleportGraceSeconds = 1.5,
	TeleportAnchorSlack = 8,

	Score = {
		speed = 5,
		bounds = 5,
		height = 5,
		doorSkip = 10, -- walked into a room past a closed door (noclip/fly)
		badArgs = 2,
		rateLimit = 1,
		decayPerMinute = 10,
		logAt = 20,
		kickAt = 500,
	},

	-- AFK (04 §7.1, 06 §20.10): only movement and skill input count (not "any input").
	AfkWarnSeconds = 90, -- "Still there?" (StateEvent AfkWarning)
	AfkSeconds = 120, -- sent to the hub, keeping all loot
	AfkMoveStuds = 2, -- moving at least this far since the last check counts as input
	MaxStringLength = 32,
}

return AntiCheat
