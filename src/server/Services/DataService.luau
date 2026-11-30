--!strict
-- Session-locked player saves (06 §19.1, Config/Save, docs/tech/ARCHITECTURE.md §5.1).
--
-- One DataStore key per player holds { data = Profile, lock = { jobId, sessionId, leaseUntil }, savedAt }.
-- Every write goes through UpdateAsync and first checks that the lock is still ours, so two servers
-- can never both write the same profile (dupe protection). The lock is a lease: we renew it with each
-- write, and another server may take it over only after the lease ran out.
--
-- Game code never decides *when* to write: it calls markDirty ("save soon") and this module writes
-- at most once per Save.MinWriteInterval (the per-key write limit) and within Save.SaveSoonDelay.
-- Forced writes are only for teleport/shutdown/purchases.
--
-- Studio without API access: profiles live in a memory table for the session
-- (Save.StudioMemoryFallback), so play-testing works on an unpublished place. The mode is decided
-- once at boot (a probe read) and never changes while sessions exist. A live server never falls back
-- to memory: without a store, loads fail and kick, so nobody plays a session that cannot be saved.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Save = require(Shared.Config.Save)
local Heroes = require(Shared.Config.Heroes)
local Items = require(Shared.Config.Items)
local UIConfig = require(Shared.Config.UI)

type Profile = Types.Profile
type HeroSave = Types.HeroSave
type Item = Types.Item

local MAX_ITEM_ID = Save.MaxItemId

local KICK_LOAD_FAILED = "We couldn't load your save. Please rejoin!"
local KICK_SESSION_LOST = "Your save was opened in another server. Please rejoin!"

type Lock = { jobId: string, sessionId: string, leaseUntil: number }

type Session = {
	player: Player,
	key: string,
	sessionId: string,
	profile: Profile,
	dirty: boolean,
	dirtySince: number, -- os.clock() of the first markDirty since the last write
	lastWriteAt: number, -- os.clock() of the last write attempt (the per-key limit counts attempts)
	writing: boolean,
	releasing: boolean,
	released: boolean,
	releaseResult: boolean,
	lost: boolean, -- another server owns the lock now: never write again
}

local DataService = {}
local registry: Types.Registry

local store: DataStore? = nil
local memoryMode = false
-- True once `store` is set or memoryMode was chosen. Loads wait for it (Save.StoreWaitSeconds).
local storeReady = false
local memoryRecords: { [string]: any } = {}

local sessions: { [Player]: Session } = {}
local loading: { [Player]: boolean } = {}
-- userId -> true while a release of that user is still writing, so a quick rejoin into the same
-- server waits for the unlock instead of fighting its own old session.
local releasingUsers: { [number]: boolean } = {}
local shuttingDown = false

local loadedCallbacks: { (Player, Profile) -> () } = {}
local releasingCallbacks: { (Player, Profile) -> () } = {}

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function deepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value :: any do
		out[k] = deepCopy(v)
	end
	return (out :: any) :: T
end

local function fire(list: { (Player, Profile) -> () }, player: Player, profile: Profile)
	for _, fn in table.clone(list) do
		local ok, err = pcall(fn, player, profile)
		if not ok then
			warn("[DataService] callback error:", err)
		end
	end
end

local function subscribe(list: { (Player, Profile) -> () }, fn: (Player, Profile) -> ()): () -> ()
	table.insert(list, fn)
	return function()
		local i = table.find(list, fn)
		if i then
			table.remove(list, i)
		end
	end
end

local function backoff(attempt: number): number
	local steps = Save.RetryBackoff
	return steps[math.min(attempt, #steps)] or 1
end

-- Only the "this Studio session may not use DataStores" family; only consulted by the boot probe.
local function isApiAccessError(err: any): boolean
	local msg = string.lower(tostring(err))
	return string.find(msg, "studio access to api", 1, true) ~= nil
		or string.find(msg, "publish this place", 1, true) ~= nil
		or string.find(msg, "403 (forbidden)", 1, true) ~= nil
end

local function enterMemoryMode(reason: any)
	if memoryMode then
		return
	end
	memoryMode = true
	warn("[DataService] Studio without DataStore access, saves stay in memory this session:", reason)
end

local function makeLock(sessionId: string): Lock
	return { jobId = game.JobId, sessionId = sessionId, leaseUntil = os.time() + Save.LockLeaseSeconds }
end

local function newLock(session: Session): Lock
	return makeLock(session.sessionId)
end

-- A lock blocks us only if someone else holds a live lease. A lock with our own JobId is stale:
-- in a live server it is a session of this very server that already ended (we wait for local
-- releases first); in Studio the JobId is "" and the last play session is gone.
local function isLockedByOther(lock: any, sessionId: string): boolean
	if type(lock) ~= "table" then
		return false
	end
	if lock.sessionId == sessionId or lock.jobId == game.JobId then
		return false
	end
	return (tonumber(lock.leaseUntil) or 0) > os.time()
end

-- ---------------------------------------------------------------------------------------------
-- Profile creation, migration, repair

local function takeId(profile: Profile): number
	local id = profile.nextItemId
	profile.nextItemId = math.min(id + 1, MAX_ITEM_ID)
	return id
end

local function newHeroSave(profile: Profile, heroId: string): HeroSave
	local def = (Heroes :: any)[heroId]
	local gear: { [string]: Item } = {}
	if type(def) == "table" and type(def.starterGear) == "table" then
		for _, slot in Items.Slots do
			local t = def.starterGear[slot]
			if t then
				gear[slot] = { id = takeId(profile), b = t.b, r = t.r, il = t.il, s = deepCopy(t.s) }
			end
		end
	end
	return { level = 1, xp = 0, sparks = {}, gear = gear }
end

local function defaultTutorial(): Types.TutorialSave
	return {
		prologueDone = false,
		heroPicked = false,
		equipTaught = false,
		dodgeTaught = false,
		sparkTaught = false,
		lastRoom = "start",
		scriptedLootGranted = {},
		unlocksSeen = {},
		funnel = {},
	}
end

local function defaultSettings(): Types.Settings
	return {
		shake = "full",
		numbers = "mine",
		autoSell = true,
		slowMotion = true,
		music = 0.5,
		sfx = 0.8,
		ui = 0.6,
		uiScale = 1,
	}
end

local function newProfile(): Profile
	local now = os.time()
	local profile: Profile = {
		schemaVersion = Save.SchemaVersion,
		createdAt = now,
		lastLogin = now,
		gold = 0,
		nextItemId = 1,
		activeHero = Heroes.Starting,
		heroes = {},
		bag = {},
		stash = {},
		world = { unlockedZones = {}, bossesBeaten = {}, storyStep = 0, badLuckMeter = 0 },
		tutorial = defaultTutorial(),
		settings = defaultSettings(),
		flags = { cheatScore = 0 },
	}
	profile.heroes[profile.activeHero] = newHeroSave(profile, profile.activeHero)
	return profile
end

-- MIGRATIONS[v] turns a v profile into v + 1. Migrations add or rename fields; they never delete
-- items (06 §19.1). Append a function here and bump Config/Save.SchemaVersion together.
local MIGRATIONS: { [number]: (any) -> () } = {}

local function migrate(data: any)
	local version = tonumber(data.schemaVersion) or 1
	while version < Save.SchemaVersion do
		local step = MIGRATIONS[version]
		if step then
			step(data)
		end
		version += 1
	end
	-- A newer server may have written a higher version; keep it so we never claim to be newer.
	data.schemaVersion = math.max(version, tonumber(data.schemaVersion) or 0)
end

local function isValidItem(item: any): boolean
	if type(item) ~= "table" then
		return false
	end
	if type(item.id) ~= "number" or item.id < 1 or item.id ~= math.floor(item.id) then
		return false
	end
	if type(item.b) ~= "number" or Items.Bases[item.b] == nil then
		return false
	end
	if type(item.r) ~= "number" or item.r < 1 or item.r > #Items.Rarities then
		return false
	end
	if type(item.il) ~= "number" or type(item.s) ~= "table" then
		return false
	end
	for _, line in item.s do
		if type(line) ~= "table" or type(line[1]) ~= "number" or type(line[2]) ~= "number" then
			return false
		end
	end
	return true
end

-- Rebuilds a list as a proper array of valid items (a corrupt entry would break every Bag loop).
local function cleanItemList(list: any): { Item }
	local out: { Item } = {}
	if type(list) == "table" then
		for _, item in list do
			if isValidItem(item) then
				table.insert(out, item)
			else
				warn("[DataService] dropped an invalid saved item:", item)
			end
		end
	end
	return out
end

-- Fills missing fields from defaults (added fields need no migration), resets fields whose type is
-- wrong, drops invalid items and fixes nextItemId so a corrupted counter can never hand out a
-- duplicate id. Runs inside a pcall in loadPlayer; anything it misses fails the load cleanly.
local function reconcile(data: any): Profile
	local fresh = newProfile()
	for k, v in fresh :: any do
		if k ~= "heroes" and k ~= "nextItemId" and type(data[k]) ~= type(v) then
			data[k] = v
		end
	end
	for _, section in { "world", "tutorial", "settings", "flags" } do
		local defaults = (fresh :: any)[section]
		if type(data[section]) ~= "table" then
			data[section] = defaults
		else
			for k, v in defaults do
				if type(data[section][k]) ~= type(v) then
					data[section][k] = v
				end
			end
		end
	end
	local heroDef = if type(data.activeHero) == "string" then (Heroes :: any)[data.activeHero] else nil
	if type(heroDef) ~= "table" or heroDef.id ~= data.activeHero then
		data.activeHero = Heroes.Starting
	end
	data.bag = cleanItemList(data.bag)
	data.stash = cleanItemList(data.stash)

	local heroes: { [string]: any } = {}
	if type(data.heroes) == "table" then
		for heroId, hero in data.heroes do
			if type(heroId) == "string" then
				heroes[heroId] = hero
			end
		end
	end
	data.heroes = heroes
	for _, hero in heroes do
		if type(hero) == "table" then
			local gear: { [string]: Item } = {}
			if type(hero.gear) == "table" then
				for _, slot in Items.Slots do
					if isValidItem(hero.gear[slot]) then
						gear[slot] = hero.gear[slot]
					end
				end
			end
			hero.gear = gear
		end
	end

	-- Ids must be unique per profile; a duplicate (old dupe bug, manual edit) gets a fresh id below.
	local maxId = 0
	local seen: { [number]: boolean } = {}
	local duplicates: { Item } = {}
	local function scan(list: { [any]: Item })
		for _, item in list do
			if seen[item.id] then
				table.insert(duplicates, item)
			else
				seen[item.id] = true
				maxId = math.max(maxId, item.id)
			end
		end
	end
	scan(data.bag)
	scan(data.stash)
	for _, hero in heroes do
		if type(hero) == "table" then
			scan(hero.gear)
		end
	end
	if type(data.nextItemId) ~= "number" or data.nextItemId <= maxId then
		data.nextItemId = maxId + 1
	end

	local profile = data :: Profile
	for _, item in duplicates do
		item.id = takeId(profile)
	end
	for heroId, hero in heroes do
		if type(hero) ~= "table" then
			warn("[DataService] replaced a corrupt hero save:", heroId)
			profile.heroes[heroId] = newHeroSave(profile, heroId)
			continue
		end
		if type(hero.level) ~= "number" or hero.level < 1 then
			hero.level = 1
		end
		if type(hero.xp) ~= "number" or hero.xp < 0 then
			hero.xp = 0
		end
		if type(hero.sparks) ~= "table" then
			hero.sparks = {}
		end
	end
	if profile.heroes[profile.activeHero] == nil then
		profile.heroes[profile.activeHero] = newHeroSave(profile, profile.activeHero)
	end
	return profile
end

-- ---------------------------------------------------------------------------------------------
-- Store access

-- Loads and locks the record. Returns (ok, data) where data is nil for a brand-new player.
-- Locked by another server: waits for its lease instead of counting it as an error.
local function loadAndLockAsync(player: Player, key: string, sessionId: string): (boolean, any)
	local storeDeadline = os.clock() + Save.StoreWaitSeconds
	while not storeReady do
		if player.Parent ~= Players then
			return false, nil
		end
		if os.clock() >= storeDeadline then
			warn("[DataService] no DataStore yet; refusing to hand out a fresh profile:", key)
			return false, nil
		end
		task.wait(0.5)
	end

	local startedAt = os.clock()
	local errors = 0
	local attempt = 0
	while true do
		attempt += 1
		if player.Parent ~= Players then
			return false, nil
		end

		if memoryMode then
			-- The live profile must never share tables with the stored copy.
			local record = memoryRecords[key]
			local stored = if record then record.data else nil
			memoryRecords[key] = {
				data = stored,
				lock = makeLock(sessionId),
				savedAt = os.time(),
			}
			return true, deepCopy(stored)
		end

		local ds = store :: DataStore
		local lockedBy: any = nil
		local loaded: any = nil
		local ok, err = pcall(function()
			ds:UpdateAsync(key, function(old: any)
				-- UpdateAsync may call this more than once; reset outputs each time.
				lockedBy, loaded = nil, nil
				local record = if type(old) == "table" then old else nil
				if record and isLockedByOther(record.lock, sessionId) then
					lockedBy = record.lock
					return nil -- abort: do not touch someone else's live session
				end
				loaded = if record then record.data else nil
				return {
					data = loaded,
					lock = makeLock(sessionId),
					savedAt = os.time(),
				}
			end)
		end)

		if ok and lockedBy == nil then
			return true, loaded
		end
		if not ok then
			errors += 1
			warn(
				string.format("[DataService] load %s failed (%d/%d): %s", key, errors, Save.LoadRetries, tostring(err))
			)
			if errors >= Save.LoadRetries then
				return false, nil
			end
		elseif os.clock() - startedAt > Save.LockLeaseSeconds + Save.LockHeartbeatSeconds then
			-- The other server kept renewing past a full lease: the player really is active there.
			warn("[DataService] profile still locked by another server:", key)
			return false, nil
		end
		task.wait(backoff(attempt))
	end
end

local function onSessionLost(session: Session)
	if session.lost then
		return
	end
	session.lost = true
	warn("[DataService] session lock lost for", session.key)
	if session.player.Parent == Players then
		session.player:Kick(KICK_SESSION_LOST)
	end
end

-- Hands our lock back without touching the saved data (the load could not be used). Best effort:
-- if it fails, the lease simply runs out.
local function unlockUnchangedAsync(key: string, sessionId: string)
	if memoryMode then
		local record = memoryRecords[key]
		if record and record.lock and record.lock.sessionId == sessionId then
			record.lock = nil
		end
		return
	end
	local ds = store :: DataStore
	for attempt = 1, Save.WriteRetries do
		local ok, err = pcall(function()
			ds:UpdateAsync(key, function(old: any)
				if type(old) ~= "table" or type(old.lock) ~= "table" or old.lock.sessionId ~= sessionId then
					return nil
				end
				return { data = old.data, lock = nil, savedAt = old.savedAt }
			end)
		end)
		if ok then
			return
		end
		warn("[DataService] unlock after a failed load failed:", key, err)
		task.wait(backoff(attempt))
	end
end

-- One UpdateAsync write. `unlock` clears the lock (release). Respects the per-key write limit by
-- waiting out MinWriteInterval since the last attempt. Never runs two writes for one session.
local function writeAsync(session: Session, unlock: boolean): boolean
	while session.writing do
		task.wait(0.1)
	end
	if session.lost then
		return false
	end
	session.writing = true

	-- The memory fallback has no per-key limit, so Studio shutdowns stay instant.
	local wait = Save.MinWriteInterval - (os.clock() - session.lastWriteAt)
	if wait > 0 and not memoryMode then
		task.wait(wait)
	end

	-- Snapshot first: the profile keeps changing while UpdateAsync yields.
	local snapshot = deepCopy(session.profile)
	local wasDirtySince = session.dirtySince
	session.dirty = false

	local ok = false
	local stolen = false
	if memoryMode then
		memoryRecords[session.key] = {
			data = snapshot,
			lock = if unlock then nil else newLock(session),
			savedAt = os.time(),
		}
		ok = true
	else
		local ds = store :: DataStore
		-- A release while the server keeps running retries for up to a lease: the player is gone,
		-- so this is the last chance to keep their progress. Shutdown stays bounded (BindToClose).
		local releaseDeadline = if unlock then os.clock() + Save.LockLeaseSeconds else 0
		local attempt = 0
		while true do
			attempt += 1
			session.lastWriteAt = os.clock()
			local success, err = pcall(function()
				ds:UpdateAsync(session.key, function(old: any)
					stolen = false
					local lock = if type(old) == "table" then old.lock else nil
					if type(lock) ~= "table" or lock.sessionId ~= session.sessionId then
						stolen = true
						return nil
					end
					return {
						data = snapshot,
						lock = if unlock then nil else newLock(session),
						savedAt = os.time(),
					}
				end)
			end)
			if success then
				ok = not stolen
				break
			end
			warn(string.format("[DataService] write %s failed (attempt %d): %s", session.key, attempt, tostring(err)))
			local keepTrying = attempt < Save.WriteRetries
				or (unlock and not shuttingDown and os.clock() < releaseDeadline)
			if not keepTrying then
				break
			end
			task.wait(backoff(attempt))
		end
	end

	session.lastWriteAt = os.clock()
	if not ok and not stolen and not session.dirty then
		-- Keep the change pending; the scheduler retries after the write interval.
		session.dirty = true
		session.dirtySince = wasDirtySince
	end
	session.writing = false

	if stolen then
		onSessionLost(session)
	elseif ok and not memoryMode then
		local size = #HttpService:JSONEncode(snapshot)
		if size > Save.MaxProfileBytes then
			local budget = Save.MaxProfileBytes
			warn(string.format("[DataService] profile %s is %d bytes (budget %d)", session.key, size, budget))
		end
	end
	return ok
end

local function releaseAsync(session: Session): boolean
	if session.releasing then
		while not session.released do
			task.wait(0.1)
		end
		return session.releaseResult
	end
	session.releasing = true
	local userId = session.player.UserId
	releasingUsers[userId] = true

	-- Callbacks run before the first yield so services still see a full profile.
	fire(releasingCallbacks, session.player, session.profile)
	local ok = writeAsync(session, true)

	session.releaseResult = ok
	session.released = true
	if sessions[session.player] == session then
		sessions[session.player] = nil
	end
	releasingUsers[userId] = nil
	return ok
end

-- ---------------------------------------------------------------------------------------------
-- Player lifecycle

local function loadPlayer(player: Player)
	if sessions[player] or loading[player] then
		return
	end
	loading[player] = true
	while releasingUsers[player.UserId] do
		task.wait(0.1)
	end

	local key = Save.KeyPrefix .. tostring(player.UserId)
	local sessionId = HttpService:GenerateGUID(false)
	local ok, data = loadAndLockAsync(player, key, sessionId)
	loading[player] = nil

	if not ok then
		if player.Parent == Players then
			player:Kick(KICK_LOAD_FAILED)
		end
		return
	end

	local profile: Profile
	if type(data) == "table" then
		-- A corrupt record must fail the load (kick + unlock), never leave the player in the server
		-- without a session.
		local fixed, result = pcall(function(): Profile
			migrate(data)
			return reconcile(data)
		end)
		if not fixed then
			warn("[DataService] profile repair failed for", key, result)
			unlockUnchangedAsync(key, sessionId)
			if player.Parent == Players then
				player:Kick(KICK_LOAD_FAILED)
			end
			return
		end
		profile = result
	else
		profile = newProfile()
	end
	profile.lastLogin = os.time()

	local session: Session = {
		player = player,
		key = key,
		sessionId = sessionId,
		profile = profile,
		dirty = data == nil, -- a new profile was locked with no data yet: write it soon
		dirtySince = os.clock(),
		lastWriteAt = os.clock(), -- the locking UpdateAsync counts against the write limit
		writing = false,
		releasing = false,
		released = false,
		releaseResult = false,
		lost = false,
	}
	sessions[player] = session

	if player.Parent ~= Players or shuttingDown then
		-- Left while we were loading: hand the lock back without telling anyone.
		session.releasing = true
		releasingUsers[player.UserId] = true
		writeAsync(session, true)
		session.released = true
		sessions[player] = nil
		releasingUsers[player.UserId] = nil
		return
	end

	StateEvents.send(player, Protocol.StateEvent.Profile, { profile = DataService.toClientProfile(profile) })
	fire(loadedCallbacks, player, profile)
end

local function schedulerTick()
	local now = os.clock()
	local renewEvery = math.min(Save.LockHeartbeatSeconds, Save.AutosaveSeconds)
	for _, session in sessions do
		if session.writing or session.releasing or session.lost then
			continue
		end
		local due = false
		if session.dirty then
			local dueAt = math.max(session.dirtySince + Save.SaveSoonDelay, session.lastWriteAt + Save.MinWriteInterval)
			due = now >= dueAt
		end
		-- The heartbeat is a normal write: it renews the lease and doubles as the autosave.
		if not due and now - session.lastWriteAt >= renewEvery then
			due = true
		end
		if due then
			task.spawn(writeAsync, session, false)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Public API

-- Decides store vs memory once. Live servers retry GetDataStore forever (loads wait for it and
-- kick after Save.StoreWaitSeconds); only Studio with Save.StudioMemoryFallback may use memory.
local function resolveStoreAsync()
	local studioFallback = RunService:IsStudio() and Save.StudioMemoryFallback
	local attempt = 0
	while true do
		attempt += 1
		local ok, result = pcall(function(): DataStore
			return DataStoreService:GetDataStore(Save.StoreName)
		end)
		if ok then
			if studioFallback then
				-- Without API access every call fails; find out now rather than mid-session.
				local probeOk, probeErr = pcall(function()
					return result:GetAsync(Save.KeyPrefix .. "probe")
				end)
				if not probeOk and isApiAccessError(probeErr) then
					enterMemoryMode(probeErr)
				elseif not probeOk then
					warn("[DataService] DataStore probe failed (using the store anyway):", probeErr)
				end
			end
			if not memoryMode then
				store = result
			end
			storeReady = true
			return
		end
		if studioFallback then
			enterMemoryMode(result)
			storeReady = true
			return
		end
		warn(string.format("[DataService] GetDataStore failed (attempt %d): %s", attempt, tostring(result)))
		task.wait(backoff(attempt))
	end
end

function DataService.Init(reg: Types.Registry)
	registry = reg
	task.spawn(resolveStoreAsync)
end

function DataService.Start()
	local AntiCheat = registry.Services.AntiCheatService
	if AntiCheat then
		AntiCheat.onRequest(Protocol.RequestKind.GetProfile, function(player: Player, _arg: any): Types.RequestResult
			local profile = DataService.waitForProfile(player, Save.GetProfileWaitSeconds)
			if profile == nil then
				return { ok = false, err = "notLoaded" }
			end
			return { ok = true, data = DataService.toClientProfile(profile) }
		end)
		AntiCheat.onIntent(Protocol.IntentAction.SetSetting, function(player: Player, arg: any)
			DataService._setSetting(player, arg)
		end)
	else
		warn("[DataService] AntiCheatService missing: GetProfile/SetSetting not registered")
	end

	Players.PlayerAdded:Connect(function(player)
		task.spawn(loadPlayer, player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(loadPlayer, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local session = sessions[player]
		if session then
			task.spawn(releaseAsync, session)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(Save.SchedulerTickSeconds)
			schedulerTick()
		end
	end)

	game:BindToClose(function()
		shuttingDown = true
		local pending = 0
		for _, session in sessions do
			pending += 1
			task.spawn(function()
				releaseAsync(session)
				pending -= 1
			end)
		end
		local deadline = os.clock() + Save.ShutdownBudgetSeconds
		while (pending > 0 or next(loading) ~= nil) and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

function DataService.getProfile(player: Player): Profile?
	local session = sessions[player]
	if session == nil or session.lost then
		return nil
	end
	return session.profile
end

function DataService.waitForProfile(player: Player, timeout: number?): Profile?
	local deadline = os.clock() + (timeout or Save.GetProfileWaitSeconds)
	while true do
		local profile = DataService.getProfile(player)
		if profile or player.Parent ~= Players or os.clock() >= deadline then
			return profile
		end
		task.wait(0.1)
	end
end

function DataService.getActiveHero(player: Player): HeroSave?
	local profile = DataService.getProfile(player)
	if profile == nil then
		return nil
	end
	return profile.heroes[profile.activeHero]
end

function DataService.onProfileLoaded(fn: (Player, Profile) -> ()): () -> ()
	local disconnect = subscribe(loadedCallbacks, fn)
	for player, session in sessions do
		if not session.releasing and not session.lost then
			local ok, err = pcall(fn, player, session.profile)
			if not ok then
				warn("[DataService] onProfileLoaded callback error:", err)
			end
		end
	end
	return disconnect
end

function DataService.onProfileReleasing(fn: (Player, Profile) -> ()): () -> ()
	return subscribe(releasingCallbacks, fn)
end

function DataService.markDirty(player: Player, _reason: string)
	local session = sessions[player]
	if session == nil or session.releasing or session.lost then
		return
	end
	if not session.dirty then
		session.dirty = true
		session.dirtySince = os.clock()
	end
end

function DataService.forceSave(player: Player, reason: string): boolean
	local session = sessions[player]
	if session == nil or session.releasing or session.lost then
		return false
	end
	local ok = writeAsync(session, false)
	if not ok then
		warn("[DataService] forceSave failed:", reason)
	end
	return ok
end

function DataService.release(player: Player): boolean
	local session = sessions[player]
	if session == nil then
		return false
	end
	return releaseAsync(session)
end

function DataService.nextItemId(player: Player): number
	local profile = DataService.getProfile(player)
	if profile == nil then
		return 0
	end
	if profile.nextItemId >= MAX_ITEM_ID then
		warn("[DataService] item ids exhausted for", player.UserId)
		return 0
	end
	return takeId(profile)
end

function DataService.toClientProfile(profile: Profile): Types.ClientProfile
	return {
		schemaVersion = profile.schemaVersion,
		gold = profile.gold,
		activeHero = profile.activeHero,
		heroes = deepCopy(profile.heroes),
		bag = deepCopy(profile.bag),
		stash = deepCopy(profile.stash),
		world = deepCopy(profile.world),
		tutorial = deepCopy(profile.tutorial),
		settings = deepCopy(profile.settings),
	}
end

function DataService.isNewPlayer(player: Player): boolean
	local profile = DataService.getProfile(player)
	return profile == nil or not profile.tutorial.prologueDone
end

-- Intent SetSetting. The gate already checked key/value types; here we check allowed values.
local SETTING_CHOICES: { [string]: { string } } = {
	shake = { "off", "low", "full" },
	numbers = { "all", "mine", "off" },
}
local VOLUME_KEYS: { [string]: boolean } = { music = true, sfx = true, ui = true }

function DataService._setSetting(player: Player, arg: any)
	local profile = DataService.getProfile(player)
	if profile == nil or type(arg) ~= "table" then
		return
	end
	local key, value = arg.key, arg.value
	local expected = (Protocol.SettingKeys :: any)[key]
	if expected == nil or type(value) ~= expected then
		return
	end
	local choices = SETTING_CHOICES[key]
	if choices and table.find(choices, value) == nil then
		return
	end
	if type(value) == "number" and value ~= value then
		return -- NaN
	end
	if VOLUME_KEYS[key] then
		value = math.clamp(value, 0, 1)
	elseif key == "uiScale" then
		local range = UIConfig.Settings.uiScaleRange
		value = math.clamp(value, range[1], range[2])
	end
	(profile.settings :: any)[key] = value
	DataService.markDirty(player, "settings")
end

return DataService
