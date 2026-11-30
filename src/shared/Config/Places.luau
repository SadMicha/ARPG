--!strict
-- Places, servers and travel rules (06 §14, §19.3). Zero requires.
--
-- Four Rojo projects share one src/ tree; each sets ReplicatedStorage.PlaceKind (StringValue):
--   default.project.json  -> "Dev"       Studio: prologue + hub + Glimmerwood runs in ONE place;
--                                         travel moves the character instead of teleporting.
--   prologue.project.json -> "Prologue"  start place, 1 player, Sunfall Cove
--   hub.project.json      -> "Hub"       Lumen Square, 24 players
--   run.project.json      -> "Run"       reserved server per party (1-4), Glimmerwood zones
-- Read the kind with Shared.Util.PlaceKind (Roblox side); this file stays plain data.
--
-- Place ids are filled in after publishing. 0 = unknown: travel to that place falls back to an
-- in-place move (same as Studio), so an unpublished build still plays the whole loop.

local PlaceIds = {
	Prologue = 0,
	Hub = 0,
	Run = 0,
}

local Places = {
	Kinds = { "Dev", "Prologue", "Hub", "Run" },
	DefaultKind = "Dev", -- a missing/unknown PlaceKind value means "everything in one place"
	PlaceKindValueName = "PlaceKind", -- ReplicatedStorage.<this> StringValue

	PlaceIds = PlaceIds,
	-- MVP name kept: ZoneService reads it. Same value as PlaceIds.Hub.
	HubPlaceId = PlaceIds.Hub,

	MaxPlayers = { Dev = 4, Prologue = 1, Hub = 24, Run = 4 },
	PrologueMaxPlayers = 1, -- MVP name kept (ZoneService boot warning)

	-- Which areas each place kind hosts. Dev hosts all of them side by side.
	Hosts = {
		Dev = { prologue = true, hub = true, run = true },
		Prologue = { prologue = true },
		Hub = { hub = true },
		Run = { run = true },
	},

	-- MemoryStore hand-offs (never trust TeleportData, 06 §20.8).
	MemoryStore = {
		PartyHandoff = { name = "PartyHandoff", ttlSeconds = 300 }, -- SortedMap: key = runId
		FriendJoin = { name = "FriendJoin", ttlSeconds = 1800 }, -- SortedMap: key = userId
	},

	-- Teleport rules (06 §14): TeleportInitFailed -> retry twice with backoff, then stay with the
	-- profile loaded and show UI.Toasts.teleportFail ("Try again"). Run -> Hub sends the whole party
	-- in ONE TeleportAsync call, so friends land on the same hub server.
	Teleport = {
		retries = 2,
		backoff = { 2, 4 }, -- seconds before retry 1, 2
		-- DataService.forceSave right before TeleportAsync. The session lock is released by the normal
		-- PlayerRemoving path once the player has left, so a failed teleport never leaves a player
		-- without a profile; the destination's load retries until the lock is free.
		forceSaveBeforeTeleport = true,
		arriveTimeoutSeconds = 30, -- a hand-off record is honoured this long after the teleport started
		screenSeconds = 1.2, -- the client's travel screen fades in before the move/teleport
	},

	-- Dev place: the hub and the prologue keep their MVP coordinates (Config/Zones, Config/Hub);
	-- each Glimmerwood run is built in its own slot so several Studio testers can run at once.
	Dev = {
		RunSlots = 4,
		RunSlotOriginX = 1200, -- slot 1 origin X; slot i = RunSlotOriginX + (i - 1) * RunSlotSpacing
		RunSlotOriginZ = 0,
		RunSlotSpacing = 700,
	},
	-- Run place: one run per server, built at slot 1's origin.
	RunOrigin = { 1200, 0 },
}

return Places
