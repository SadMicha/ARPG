--!strict
-- Live config (ROADMAP Beta 6, 06 §19.3) [v3]. LiveConfigService reads Roblox experience configs
-- (the engine's ConfigService) when available, else the LiveConfig DataStore key; it refreshes every
-- RefreshSeconds and at once on a MessagingService ping. Remote values are merged over Defaults by
-- Logic/LiveConfigMerge: unknown keys and wrong types are dropped, numbers clamped to Limits, so a
-- typo in the dashboard can never break a server. Our module is LiveConfigService, never
-- "ConfigService" (DECISIONS F). Zero requires.

local LiveConfig = {
	StoreName = "LiveConfig",
	Key = "current",
	RefreshSeconds = 60,
	MessagingTopic = "LiveConfig", -- payload ignored: any message means "refresh now"
	UseExperienceConfigs = true, -- try the engine ConfigService first (pcall; falls back silently)

	-- The schema IS the defaults: every remote key must exist here with the same type.
	Defaults = {
		-- Kill switches: true = the feature is OFF everywhere (its button hides, its requests return
		-- err "featureOff"). Flip one when a feature misbehaves in public; no new build needed.
		kill = {
			shop = false,
			leaderboard = false,
			climb = false,
			welcomeGifts = false,
			showoff = false,
			inspect = false,
			party = false,
			quickChat = false,
			lootSweep = false,
			equipBest = false,
			lantern = false,
			daily = false,
			forge = false,
		},
		-- Art-free toggles (GDD §3, 07 §5): no new art, just numbers.
		goldRush = { on = false, goldMult = 1.5 }, -- all Gold drops × goldMult
		doubleGoals = { on = false, rewardMult = 2 }, -- Daily Goal rewards × rewardMult
		version = 0, -- bumped by whoever edits the remote value; shown in the Settings footer
	},
	-- Numeric limits for merged values (path = dot-joined keys).
	Limits = {
		["goldRush.goldMult"] = { 1, 3 },
		["doubleGoals.rewardMult"] = { 1, 3 },
		["version"] = { 0, 1e9 },
	},
	-- What clients receive (StateEvent LiveConfig): kill switches, the toggles and the version (the
	-- Settings footer), nothing else.
	ClientKeys = { "kill", "goldRush", "doubleGoals", "version" },
}

return LiveConfig
