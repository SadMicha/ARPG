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
--
-- [v2] Schema 2 (Alpha): load -> Logic/SaveMigration.migrate -> reconcile. Teleports can hand the
-- lock over early (releaseForTeleport) so the destination server loads at once instead of waiting
-- for our PlayerRemoving write; a failed teleport takes it back (reclaim).
--
-- [v3] Schema 3 (Beta): the v3 migration ctx (settings defaults, the free L20 Stash tab, the climb
-- unlock), reconcile covers every v3 field (settings choices/ranges, Lantern counters, Welcome
-- Gifts, Prism Climb, cosmetics, Founder), SetSetting validates against Config/UI.Settings, and
-- every Beta login is a Founder login (Config/Beta): the nameplate is owned and the userId is
-- remembered in a separate store that survives the launch wipe.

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
local Progression = require(Shared.Config.Progression)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Legendaries = require(Shared.Config.Legendaries)
local Loot = require(Shared.Config.Loot)
local UIConfig = require(Shared.Config.UI)
local Climb = require(Shared.Config.Climb)
local Beta = require(Shared.Config.Beta)
local Shop = require(Shared.Config.Shop)
local WelcomeGifts = require(Shared.Config.WelcomeGifts)
local Orbs = require(Shared.Config.Orbs)
local SaveMigration = require(Shared.Logic.SaveMigration)
local ShopGrant = require(Shared.Logic.ShopGrant)
local Xp = require(Shared.Logic.Xp)

type Profile = Types.Profile
type HeroSave = Types.HeroSave
type Item = Types.Item

local MAX_ITEM_ID = Save.MaxItemId

local KICK_LOAD_FAILED = "We couldn't load your save. Please rejoin!"
local KICK_SESSION_LOST = "Your save was opened in another server. Please rejoin!"

-- A session handed over for a teleport whose player is still here after this long takes its lock
-- back by itself (TravelService retries for ~2 × 20 s settle + backoff; then the trip has failed).
local HANDOFF_RECLAIM_SECONDS = 75
local MAX_RECEIPT_IDS = Shop.MaxReceiptIds -- purchases.receiptIds keeps the newest (07 §4.6)
local SETTINGS = UIConfig.Settings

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
	releasingFired: boolean, -- onProfileReleasing callbacks ran (once per session)
	handedOffAt: number?, -- os.clock() of releaseForTeleport; nil = we hold the lock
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
local grantFounder: (Player, Profile) -> boolean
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
		xpcall(fn, function(err: unknown)
			warn("[DataService] callback error:", err)
		end, player, profile)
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

local function isPlayableHero(heroId: any): boolean
	if type(heroId) ~= "string" or table.find(Heroes.Playable, heroId) == nil then
		return false
	end
	local def = (Heroes :: any)[heroId]
	return type(def) == "table" and def.id == heroId
end

-- Heroes.CatchUpKit for a hero that starts above level 1: one Magic piece per slot at that level.
local function catchUpGear(profile: Profile, def: any, level: number): { [string]: Item }
	local kit = (Heroes :: any).CatchUpKit
	local gear: { [string]: Item } = {}
	if type(kit) ~= "table" then
		return gear
	end
	local scale = 1 + Items.StatPerItemLevel * level
	for _, slot in Items.Slots do
		local piece = kit[slot]
		local base = if piece and piece.b == 0 then def.catchUpWeapon else piece and piece.b
		if type(base) == "number" and base > 0 then
			local lines = {}
			for _, line in piece.s do
				local stat = Items.Stats[line[1]]
				table.insert(lines, { line[1], math.max(1, math.floor(stat.base * scale * line[2] + 0.5)) })
			end
			gear[slot] = { id = takeId(profile), b = base, r = kit.rarity, il = level, s = lines }
		end
	end
	return gear
end

local function newHeroSave(profile: Profile, heroId: string, level: number?): HeroSave
	local def = (Heroes :: any)[heroId]
	local gear: { [string]: Item } = {}
	local startLevel = math.clamp(math.floor(level or 1), 1, Progression.MaxLevel)
	if startLevel > 1 and type(def) == "table" then
		return { level = startLevel, xp = 0, sparks = {}, gear = catchUpGear(profile, def, startLevel) }
	end
	if type(def) == "table" and type(def.starterGear) == "table" then
		for _, slot in Items.Slots do
			local t = def.starterGear[slot]
			if t then
				gear[slot] = { id = takeId(profile), b = t.b, r = t.r, il = t.il, s = deepCopy(t.s) }
			end
		end
	end
	return { level = startLevel, xp = 0, sparks = {}, gear = gear }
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
		firstOpens = {},
		freeUpgradeUsed = false,
		legendaryTaught = false,
		equipBestSeen = false,
	}
end

-- One source for new profiles and the v2 -> v3 migration (Config/UI.Settings.Defaults).
local function defaultSettings(): Types.Settings
	return deepCopy(SETTINGS.Defaults) :: any
end

local function defaultWorld(): Types.WorldSave
	return {
		unlockedZones = {},
		bossesBeaten = {},
		storyStep = 0,
		badLuckMeter = 0,
		zonesCleared = {},
		highestFloor = 0,
		legendariesFound = 0,
		lanternWipes = {},
		endingSeen = false,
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
		world = defaultWorld(),
		tutorial = defaultTutorial(),
		settings = defaultSettings(),
		flags = { cheatScore = 0 },
		daily = { day = 0, goals = {}, bonusClaimed = {} },
		cosmetics = { owned = {}, equipped = {} },
		purchases = { stashTabs = 0, receiptIds = {}, freeStashTab = false, supporter = false, premiumPerk = false },
		welcome = { claimed = 0, lastClaimDay = 0 },
		climb = { unlocked = false, bestFloor = 0, bestTime = 0, boardScore = 0, milestones = {} },
		founder = false,
		orbs = {},
	}
	profile.heroes[profile.activeHero] = newHeroSave(profile, profile.activeHero, 1)
	return profile
end

local MIGRATION_CTX: SaveMigration.Ctx = {
	firstZoneId = Glimmerwood.ZoneOrder[1],
	sparkSlots = table.clone(Protocol.SparkSlots),
	settingDefaults = SETTINGS.Defaults :: any,
	freeStashTabLevel = Items.FreeStashTabLevel,
	climbUnlockBoss = Climb.UnlockBoss,
}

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

-- A Legendary power index that is unknown (or on a non-Legendary) is dropped, the item stays.
local function repairItem(item: Item)
	local lp: any = item.lp
	if lp ~= nil then
		local known = type(lp) == "number" and Legendaries.List[lp] ~= nil and item.r == Protocol.Rarity.Legendary
		if not known then
			item.lp = nil
		end
	end
	if item.lk ~= nil and item.lk ~= true then
		item.lk = nil
	end
end

-- Rebuilds a list as a proper array of valid items (a corrupt entry would break every Bag loop).
local function cleanItemList(list: any): { Item }
	local out: { Item } = {}
	if type(list) == "table" then
		for _, item in list do
			if isValidItem(item) then
				repairItem(item)
				table.insert(out, item)
			else
				warn("[DataService] dropped an invalid saved item:", item)
			end
		end
	end
	return out
end

-- Same keys as `defaults`, each with the default's type; nested default tables are filled too.
local function fillSection(value: any, defaults: { [string]: any }): any
	if type(value) ~= "table" then
		return deepCopy(defaults)
	end
	for k, v in defaults do
		if type(value[k]) ~= type(v) then
			value[k] = deepCopy(v)
		end
	end
	return value
end

-- Map of string -> boolean; anything else is dropped (flags, unlocked zones, seen ids ...).
local function cleanFlagMap(map: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(map) == "table" then
		for k, v in map do
			if type(k) == "string" and v == true then
				out[k] = true
			end
		end
	end
	return out
end

local function cleanDaily(daily: any)
	local goals: { Types.DailyGoalSave } = {}
	for _, g in daily.goals do
		if
			type(g) == "table"
			and type(g.id) == "string"
			and type(g.progress) == "number"
			and g.progress == g.progress
			and type(g.claimed) == "boolean"
			and type(g.issuedDay) == "number"
		then
			table.insert(goals, g)
		end
	end
	daily.goals = goals
	daily.bonusClaimed = cleanFlagMap(daily.bonusClaimed)
end

local function cleanPurchases(purchases: any)
	purchases.stashTabs = math.clamp(math.floor(purchases.stashTabs), 0, Items.MaxBoughtStashTabs)
	local ids: { string } = {}
	for _, id in purchases.receiptIds do
		if type(id) == "string" then
			table.insert(ids, id)
		end
	end
	while #ids > MAX_RECEIPT_IDS do
		table.remove(ids, 1)
	end
	purchases.receiptIds = ids
end

local function cleanCount(n: any, lo: number, hi: number): number
	if type(n) ~= "number" or n ~= n then
		return lo
	end
	return math.clamp(math.floor(n), lo, hi)
end

-- [v3] Each setting must be one of its choices / inside its range, else it falls back to the
-- default (a bad value would otherwise reach every client UI).
local function cleanSettings(settings: any)
	for key, choices in SETTINGS.Choices :: { [string]: { string } } do
		if table.find(choices, settings[key]) == nil then
			settings[key] = (SETTINGS.Defaults :: any)[key]
		end
	end
	for key, range in SETTINGS.Ranges :: { [string]: { number } } do
		local v = settings[key]
		if type(v) == "number" and v == v then
			settings[key] = math.clamp(v, range[1], range[2])
		else
			settings[key] = (SETTINGS.Defaults :: any)[key]
		end
	end
	if settings.batterySaver ~= nil and type(settings.batterySaver) ~= "boolean" then
		settings.batterySaver = nil
	end
end

-- [v3] Lumi's Lantern wipe counters: boss key -> small non-negative integer.
local function cleanCounterMap(map: any): { [string]: number }
	local out: { [string]: number } = {}
	if type(map) == "table" then
		for k, v in map do
			if type(k) == "string" and type(v) == "number" and v == v and v > 0 then
				out[k] = math.min(math.floor(v), 99)
			end
		end
	end
	return out
end

-- [v3] Equipped looks must be owned; anything else would show a look the player never got.
local function cleanCosmetics(cosmetics: any)
	cosmetics.owned = cleanFlagMap(cosmetics.owned)
	local equipped: { [string]: string } = {}
	if type(cosmetics.equipped) == "table" then
		for category, id in cosmetics.equipped do
			if type(category) == "string" and type(id) == "string" and cosmetics.owned[id] then
				equipped[category] = id
			end
		end
	end
	cosmetics.equipped = equipped
end

-- [v3] bestFloor is the truth; world.highestFloor mirrors it for v2 readers.
local function cleanClimb(climb: any, world: any)
	climb.bestFloor = cleanCount(math.max(climb.bestFloor, world.highestFloor or 0), 0, Climb.MaxFloor)
	world.highestFloor = climb.bestFloor
	climb.bestTime = if climb.bestTime == climb.bestTime then math.max(0, climb.bestTime) else 0
	climb.boardScore = if climb.boardScore == climb.boardScore then math.max(0, climb.boardScore) else 0
	climb.milestones = cleanFlagMap(climb.milestones)
end

local function cleanSparks(sparks: any): { [string]: string }
	local out: { [string]: string } = {}
	if type(sparks) == "table" then
		for slot, pick in sparks do
			if type(slot) == "string" and table.find(Protocol.SparkSlots, slot) and (pick == "A" or pick == "B") then
				out[slot] = pick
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
	-- A type check alone lets NaN through, and `gold < cost` is false for NaN (free purchases).
	local g = data.gold
	data.gold = if g == g then math.clamp(math.floor(g), 0, Save.MaxGold) else 0
	for _, section in
		{ "world", "tutorial", "settings", "flags", "daily", "cosmetics", "purchases", "welcome", "climb" }
	do
		data[section] = fillSection(data[section], (fresh :: any)[section])
	end
	local world = data.world
	world.unlockedZones = cleanFlagMap(world.unlockedZones)
	world.bossesBeaten = cleanFlagMap(world.bossesBeaten)
	world.zonesCleared = cleanFlagMap(world.zonesCleared)
	local meter = world.badLuckMeter
	world.badLuckMeter = if meter == meter then math.clamp(math.floor(meter), 0, Loot.BadLuckPityAt) else 0
	local found = world.legendariesFound
	world.legendariesFound = if found == found then math.max(0, math.floor(found)) else 0
	local tutorial = data.tutorial
	tutorial.firstOpens = cleanFlagMap(tutorial.firstOpens)
	tutorial.unlocksSeen = cleanFlagMap(tutorial.unlocksSeen)
	world.lanternWipes = cleanCounterMap(world.lanternWipes)
	cleanDaily(data.daily)
	cleanPurchases(data.purchases)
	cleanCosmetics(data.cosmetics)
	cleanSettings(data.settings)
	cleanClimb(data.climb, world)
	data.welcome.claimed = cleanCount(data.welcome.claimed, 0, WelcomeGifts.Days)
	data.welcome.lastClaimDay = cleanCount(data.welcome.lastClaimDay, 0, math.huge)
	-- [v4] Orb purse: only known orb keys, whole counts in [0, MaxStack] (NaN or junk -> 0).
	local purse: { [string]: number } = {}
	local rawOrbs = if type(data.orbs) == "table" then data.orbs else {}
	for _, def in Orbs.List do
		local n = cleanCount(rawOrbs[def.key], 0, Orbs.MaxStack)
		if n > 0 then
			purse[def.key] = n
		end
	end
	data.orbs = purse

	data.bag = cleanItemList(data.bag)
	data.stash = cleanItemList(data.stash)

	local heroes: { [string]: any } = {}
	if type(data.heroes) == "table" then
		for heroId, hero in data.heroes do
			-- Unknown hero ids (a hero removed from Config) are dropped; their gear goes with them.
			if type(heroId) == "string" and type((Heroes :: any)[heroId]) == "table" then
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
					local item = hero.gear[slot]
					-- An item in the wrong slot would be unreachable for equip/unequip.
					if isValidItem(item) and Items.Bases[item.b].slot == slot then
						repairItem(item)
						gear[slot] = item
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
			profile.heroes[heroId] = newHeroSave(profile, heroId, 1)
			continue
		end
		if type(hero.level) ~= "number" or hero.level ~= hero.level or hero.level < 1 then
			hero.level = 1
		end
		hero.level = math.min(math.floor(hero.level), Progression.MaxLevel)
		if type(hero.xp) ~= "number" or hero.xp ~= hero.xp or hero.xp < 0 or hero.xp == math.huge then
			hero.xp = 0
		end
		-- A bar never holds a full level's worth: an absurd saved value would otherwise make the
		-- level-up / Gold Cache loops spin on the first kill.
		hero.xp = math.clamp(math.floor(hero.xp), 0, Xp.toNext(hero.level, Progression.XpCurve) - 1)
		hero.sparks = cleanSparks(hero.sparks)
	end

	-- activeHero must point at an existing save of a playable hero: the saved one, else the
	-- starting hero's save, else any playable save, else a fresh starting hero.
	if not (isPlayableHero(profile.activeHero) and profile.heroes[profile.activeHero] ~= nil) then
		local pick: string? = nil
		if profile.heroes[Heroes.Starting] ~= nil then
			pick = Heroes.Starting
		else
			for _, heroId in Heroes.Playable do
				if profile.heroes[heroId] ~= nil then
					pick = heroId
					break
				end
			end
		end
		profile.activeHero = pick or Heroes.Starting
	end
	if profile.heroes[profile.activeHero] == nil then
		profile.heroes[profile.activeHero] = newHeroSave(profile, profile.activeHero, 1)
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
		local corrupt = false
		local ok, err = pcall(function()
			ds:UpdateAsync(key, function(old: any)
				-- UpdateAsync may call this more than once; reset outputs each time.
				lockedBy, loaded, corrupt = nil, nil, false
				-- Only a missing record (or one with no data yet) is a new player. Anything else that
				-- is not a table must fail the load: treating it as new would let the next heartbeat
				-- overwrite the real save with defaults. Aborting leaves the raw value for recovery.
				if
					(old ~= nil and type(old) ~= "table")
					or (type(old) == "table" and old.data ~= nil and type(old.data) ~= "table")
				then
					corrupt = true
					return nil
				end
				local record = old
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

		if ok and corrupt then
			warn("[DataService] save record is not a profile; refusing to load:", key)
			return false, nil
		end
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
			releasedBy = if unlock then session.sessionId else nil,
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
					-- releasedBy proves to reclaim() that nobody touched the record after us.
					return {
						data = snapshot,
						lock = if unlock then nil else newLock(session),
						savedAt = os.time(),
						releasedBy = if unlock then session.sessionId else nil,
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

-- Services get one last look at the profile (salvage ground loot, ...) before the final write.
-- Runs once per session: a teleport hand-off already ran it before its write.
local function fireReleasing(session: Session)
	if session.releasingFired then
		return
	end
	session.releasingFired = true
	fire(releasingCallbacks, session.player, session.profile)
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
	fireReleasing(session)
	-- A reclaim may be mid-write: wait so the branch below sees who holds the lock.
	while session.writing do
		task.wait(0.1)
	end
	local ok: boolean
	if session.handedOffAt ~= nil then
		-- Saved and unlocked at the teleport; the destination may own the record by now, so any
		-- later write would be a dupe risk. Changes after the hand-off are dropped on purpose.
		ok = true
	else
		ok = writeAsync(session, true)
	end

	session.releaseResult = ok
	session.released = true
	if sessions[session.player] == session then
		sessions[session.player] = nil
	end
	releasingUsers[userId] = nil
	return ok
end

-- ---------------------------------------------------------------------------------------------
-- [v3] Founder (Config/Beta, DECISIONS C1)

-- The launch wipe starts a fresh PlayerData store; this small store remembers who played the Beta
-- so the launch build can give the nameplate back. Best effort: a failed write retries next login.
local function rememberFounderAsync(player: Player, profile: Profile)
	local flags = profile.flags :: any
	if memoryMode or flags.founderStored == true then
		return
	end
	local ok, err = pcall(function()
		local founders = DataStoreService:GetDataStore(Beta.FounderStoreName)
		founders:SetAsync(tostring(player.UserId), true, { player.UserId })
	end)
	if ok then
		flags.founderStored = true
		DataService.markDirty(player, "founder")
	else
		warn("[DataService] Founder store write failed (retried next login):", err)
	end
end

-- Every Beta login is a Founder login. Returns true the first time (event + toast).
grantFounder = function(player: Player, profile: Profile): boolean
	if not (Beta.IsBeta and Beta.FounderGrant) then
		return false
	end
	local first = profile.founder ~= true
	profile.founder = true
	local owned = profile.cosmetics.owned
	if owned[Beta.FounderCosmetic] ~= true then
		owned[Beta.FounderCosmetic] = true
		first = true
	end
	if first then
		DataService.markDirty(player, "founder")
	end
	task.spawn(rememberFounderAsync, player, profile)
	return first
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

	if not ok then
		loading[player] = nil
		if player.Parent == Players then
			player:Kick(KICK_LOAD_FAILED)
		end
		return
	end

	local profile: Profile
	if data ~= nil then
		-- A corrupt record must fail the load (kick + unlock), never leave the player in the server
		-- without a session.
		local fixed, result = pcall(function(): Profile
			local from = SaveMigration.migrate(data, Save.SchemaVersion, MIGRATION_CTX)
			if from < Save.SchemaVersion then
				print(string.format("[DataService] migrated %s from v%d to v%d", key, from, Save.SchemaVersion))
			end
			return reconcile(data)
		end)
		if not fixed then
			warn("[DataService] profile repair failed for", key, result)
			unlockUnchangedAsync(key, sessionId)
			loading[player] = nil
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
		releasingFired = false,
		handedOffAt = nil,
	}
	sessions[player] = session

	if player.Parent ~= Players or shuttingDown then
		-- Left while we were loading: hand the lock back without telling anyone. `loading` stays set
		-- until the lock is released so BindToClose waits for this write too.
		session.releasing = true
		releasingUsers[player.UserId] = true
		if data == nil then
			unlockUnchangedAsync(key, sessionId) -- nothing to save yet; skips the write interval
		else
			writeAsync(session, true)
		end
		session.released = true
		sessions[player] = nil
		releasingUsers[player.UserId] = nil
		loading[player] = nil
		return
	end
	loading[player] = nil

	-- Before the Profile event, so the first snapshot already holds the Founder look.
	local newFounder = grantFounder(player, profile)
	player:SetAttribute(Protocol.PlayerAttr.Founder, profile.founder == true)
	StateEvents.send(player, Protocol.StateEvent.Profile, { profile = DataService.toClientProfile(profile) })
	if newFounder then
		StateEvents.send(player, Protocol.StateEvent.Founder, { founder = true })
		StateEvents.send(player, Protocol.StateEvent.Toast, { key = "founder", text = Beta.FounderToast })
	end
	fire(loadedCallbacks, player, profile)
end

local function schedulerTick()
	local now = os.clock()
	local renewEvery = math.min(Save.LockHeartbeatSeconds, Save.AutosaveSeconds)
	for _, session in sessions do
		if session.writing or session.releasing or session.lost then
			continue
		end
		local handedOffAt = session.handedOffAt
		if handedOffAt ~= nil then
			-- Still here long after the hand-off: the teleport failed and nobody reclaimed it.
			if now - handedOffAt >= HANDOFF_RECLAIM_SECONDS and session.player.Parent == Players then
				session.handedOffAt = now -- one attempt per interval
				task.spawn(DataService.reclaim, session.player)
			end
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
			xpcall(fn, function(err: unknown)
				warn("[DataService] onProfileLoaded callback error:", err)
			end, player, session.profile)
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
	if session.handedOffAt ~= nil then
		-- The lock belongs to the destination now and post-hand-off changes are dropped: this
		-- change was NOT saved. A purchase must say NotProcessedYet so Roblox re-delivers it there.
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

-- [v2] Teleport hand-off (06 §19.1 "release before teleport"). Saves and unlocks the record while
-- the player is still here, so the destination server can load it at once. Fires the
-- onProfileReleasing callbacks first (salvage). After this nothing is written for this player
-- unless reclaim() takes the lock back. Yields. Returns false if the write failed (lock kept).
function DataService.releaseForTeleport(player: Player): boolean
	local session = sessions[player]
	if session == nil or session.releasing or session.lost then
		return false
	end
	if session.handedOffAt ~= nil then
		return true
	end
	fireReleasing(session)
	local ok = writeAsync(session, true)
	if ok then
		session.handedOffAt = os.clock()
	else
		-- The lock is still ours: carry on as if nothing happened (callbacks may run again later).
		session.releasingFired = false
	end
	return ok
end

-- [v2] The teleport failed: take the lock back if the record is exactly as we left it. Someone
-- else's lock or write means the player's save lives elsewhere now: the session is lost (kick).
-- Yields. Returns true when this server owns the profile again (or never gave it away).
function DataService.reclaim(player: Player): boolean
	local session = sessions[player]
	if session == nil or session.releasing or session.lost then
		return false
	end
	if session.handedOffAt == nil then
		return true
	end
	while session.writing do
		task.wait(0.1)
	end
	session.writing = true
	local untouched = false
	local ok = false
	if memoryMode then
		local record = memoryRecords[session.key]
		untouched = record ~= nil and record.lock == nil and record.releasedBy == session.sessionId
		if untouched then
			record.lock = newLock(session)
			record.releasedBy = nil
		end
		ok = true
	else
		local ds = store :: DataStore
		for attempt = 1, Save.WriteRetries do
			local success, err = pcall(function()
				ds:UpdateAsync(session.key, function(old: any)
					untouched = type(old) == "table" and old.lock == nil and old.releasedBy == session.sessionId
					if not untouched then
						return nil
					end
					return { data = old.data, lock = newLock(session), savedAt = os.time() }
				end)
			end)
			if success then
				ok = true
				break
			end
			warn(string.format("[DataService] reclaim %s failed (attempt %d): %s", session.key, attempt, tostring(err)))
			task.wait(backoff(attempt))
		end
	end
	session.lastWriteAt = os.clock()
	session.writing = false
	if not ok then
		return false -- store trouble: the scheduler tries again after HANDOFF_RECLAIM_SECONDS
	end
	if not untouched then
		onSessionLost(session)
		return false
	end
	session.handedOffAt = nil
	session.releasingFired = false
	-- Changes made since the hand-off are only in memory: write them soon.
	if not session.dirty then
		session.dirty = true
		session.dirtySince = os.clock()
	end
	return true
end

function DataService.isHandedOff(player: Player): boolean
	local session = sessions[player]
	return session ~= nil and session.handedOffAt ~= nil
end

-- True while this server owns a live, saving session for the player: loaded, not releasing,
-- not lost, still in the game. Services gate lazy per-player state on it so a late call for a
-- leaving player cannot recreate (and leak) an entry after PlayerRemoving cleaned it up.
function DataService.isActive(player: Player): boolean
	local session = sessions[player]
	return session ~= nil and not session.releasing and not session.lost and player.Parent == Players
end

-- [v2] A new hero save (02 §1.2): starter gear with fresh ids, no Sparks. nil if the hero is
-- unknown, not playable, or already has a save.
function DataService.createHero(player: Player, heroId: string, level: number): HeroSave?
	local profile = DataService.getProfile(player)
	if profile == nil or not isPlayableHero(heroId) or profile.heroes[heroId] ~= nil then
		return nil
	end
	if type(level) ~= "number" or level ~= level then
		level = 1
	end
	local hero = newHeroSave(profile, heroId, level)
	profile.heroes[heroId] = hero
	DataService.markDirty(player, "hero")
	return hero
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
		daily = deepCopy(profile.daily),
		cosmetics = deepCopy(profile.cosmetics),
		welcome = deepCopy(profile.welcome),
		climb = deepCopy(profile.climb),
		founder = profile.founder == true,
		supporter = profile.purchases.supporter == true,
		stashTabs = DataService.stashTabs(profile),
		orbs = table.clone(profile.orbs or {}),
	}
end

-- Extra (not in the contract): total Stash tabs (base + free L20 tab + bought), one rule for
-- InventoryService and the client snapshot.
function DataService.stashTabs(profile: Profile): number
	local purchases = profile.purchases
	local bought = math.clamp(purchases.stashTabs, 0, Items.MaxBoughtStashTabs)
	return ShopGrant.stashTabs(Items.StashBaseTabs, purchases.freeStashTab == true, bought)
end

function DataService.isNewPlayer(player: Player): boolean
	local profile = DataService.getProfile(player)
	return profile == nil or not profile.tutorial.prologueDone
end

-- Intent SetSetting. The gate already checked key/value types (Protocol.SettingKeys); here we
-- check allowed choices and clamp numbers (Config/UI.Settings).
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
	local choices = (SETTINGS.Choices :: any)[key]
	if type(value) == "string" and (choices == nil or table.find(choices, value) == nil) then
		return
	end
	if type(value) == "number" then
		local range = (SETTINGS.Ranges :: any)[key]
		if value ~= value or range == nil then
			return -- NaN, or a number setting without a range
		end
		value = math.clamp(value, range[1], range[2])
	end
	if (profile.settings :: any)[key] == value then
		return
	end
	(profile.settings :: any)[key] = value
	DataService.markDirty(player, "settings")
end

return DataService
