--!strict
-- Save layer rules (06 §19.1; DECISIONS: an in-repo session-locked DataStore wrapper with the
-- ProfileStore rules). Zero requires.

local Save = {
	StoreName = "PlayerData_v1",
	KeyPrefix = "P_", -- key = "P_" .. userId
	SchemaVersion = 4, -- Logic/SaveMigration has one step per version (v1 -> v2 Alpha, v2 -> v3 Beta, v3 -> v4 Orbs)

	-- Session lock: the profile records { jobId, leaseUntil }; another server may steal it only
	-- after the lease expires. The owner renews it while the player is in the server.
	LockLeaseSeconds = 120,
	LockHeartbeatSeconds = 45,
	LoadRetries = 5,
	RetryBackoff = { 1, 2, 4, 8, 8 }, -- seconds between attempts

	-- "Save soon": at most one write per key per MinWriteInterval (Roblox limit ~1 per 6 s),
	-- and a dirty profile is written within SaveSoonDelay.
	SaveSoonDelay = 8,
	MinWriteInterval = 7,
	AutosaveSeconds = 120,

	MaxProfileBytes = 60000,

	-- Loads, writes and shutdown.
	GetProfileWaitSeconds = 10, -- Request GetProfile waits this long for the load
	WriteRetries = 3, -- normal writes retry less than loads: a stuck write must not stall the scheduler
	-- A release write (player left) keeps retrying up to LockLeaseSeconds: after that the lease is
	-- gone anyway and another server may load the older copy.
	ShutdownBudgetSeconds = 25, -- BindToClose gets 30 s from Roblox; keep a margin
	SchedulerTickSeconds = 1, -- seconds between "save soon" checks
	StoreWaitSeconds = 30, -- a load waits this long for GetDataStore to succeed before kicking
	MaxItemId = 4294967295, -- u32 (Types.Item.id)
	MaxGold = 1e12, -- far above any honest total; stops a bug from producing inf/NaN Gold
	-- Saves the game asks for "soon" (06 §19.1): room clear, boss kill, Legendary, Upgrade.
	SaveSoonReasons = { "roomClear", "bossKill", "legendary", "upgrade", "spark", "stash", "daily", "hero" },
	-- [v3] Beta reasons. Purchases never use "save soon": ProcessReceipt force-saves (07 §4.6).
	BetaSaveSoonReasons = { "welcome", "climb", "cosmetic", "equipBest", "lantern", "settings", "founder" },
	-- [v4] Orbs (10 §3): a craft spends an orb and changes an item.
	V4SaveSoonReasons = { "craft" },
	-- Forced saves (06 §19.1): teleport release, shutdown and purchases only.
	ForceSaveReasons = { "teleport", "shutdown", "purchase" },

	-- Studio without API access: keep profiles in memory so play-testing still works.
	StudioMemoryFallback = true,
}

return Save
