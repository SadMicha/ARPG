--!strict
-- Live config and kill switches (ROADMAP Beta 6; docs/tech/ARCHITECTURE.md §5.21).
-- One sentence: every server keeps one merged copy of the remote live values (Roblox experience
-- configs, else the LiveConfig DataStore key) over Config/LiveConfig.Defaults, refreshes it every
-- RefreshSeconds or at once on a MessagingService ping, and tells clients what changed.
--
--   LiveConfigService.get(key?)            merged values (read-only); key = top-level key or dot path
--   LiveConfigService.isKilled(feature)    the feature's kill switch is on
--   LiveConfigService.goldMult()           Gold Rush multiplier (1 when off)
--   LiveConfigService.dailyRewardMult()    Double Goals multiplier (1 when off)
--   LiveConfigService.onChanged(fn)        fn(cfg) after every change; returns a disconnect fn
--   LiveConfigService.refresh()            fetch now (yields); used by the loop and the ping
--
-- Named LiveConfigService so it never clashes with the engine's ConfigService (DECISIONS F).
-- A remote value can never break a server: Logic/LiveConfigMerge drops unknown keys and wrong
-- types and clamps numbers. A failed fetch keeps the last good values (never snaps back to
-- defaults because a DataStore call timed out).

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local LiveConfig = require(Shared.Config.LiveConfig)
local LiveConfigMerge = require(Shared.Logic.LiveConfigMerge)
local Trove = require(Shared.Util.Trove)

type Cfg = { [string]: any }

-- Not in Config: a burst of pings (several dashboard saves in a row) causes one fetch, not many.
local PING_DEBOUNCE_SECONDS = 5

local LiveConfigService = {}

local registry: Types.Registry
local trove = Trove.new()

local current: Cfg
local currentSig = ""
local lastRejectedSig = ""
local listeners: { [number]: (Cfg) -> () } = {}
local nextListenerId = 0
local fetching = false
local lastPingFetch = -math.huge

-- Experience configs: nil = not tried yet, false = unavailable on this server.
local configSnapshot: any = nil
local configTried = false
local warnedStore = false

local function deepFreeze(t: any): any
	if type(t) == "table" and not table.isfrozen(t) then
		for _, v in t do
			deepFreeze(v)
		end
		table.freeze(t)
	end
	return t
end

-- Stable text form (sorted keys) so "did anything change?" is a plain string compare.
local function signature(v: any): string
	if type(v) ~= "table" then
		return tostring(v)
	end
	local keys: { string } = {}
	for k in v do
		table.insert(keys, tostring(k))
	end
	table.sort(keys)
	local parts = table.create(#keys)
	for i, k in keys do
		parts[i] = k .. "=" .. signature(v[k])
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- Dashboard values may arrive as JSON text; anything else passes through for the merge to judge.
local function decodeMaybeJson(v: any): any
	if type(v) ~= "string" then
		return v
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, v)
	return if ok then decoded else v
end

local function sendTo(player: Player)
	StateEvents.send(player, Protocol.StateEvent.LiveConfig, LiveConfigMerge.clientView(current, LiveConfig.ClientKeys))
end

local function apply(remote: any)
	local merged, rejected = LiveConfigMerge.merge(LiveConfig.Defaults :: any, remote, LiveConfig.Limits :: any)
	local rejectedSig = table.concat(rejected, ",")
	if #rejected > 0 and rejectedSig ~= lastRejectedSig then
		warn("[LiveConfigService] ignored remote values:", rejectedSig)
	end
	lastRejectedSig = rejectedSig

	local sig = signature(merged)
	if sig == currentSig then
		return
	end
	current = deepFreeze(merged)
	currentSig = sig
	for _, fn in listeners do
		xpcall(fn, function(err: unknown)
			warn("[LiveConfigService] onChanged callback error:", err, debug.traceback())
		end, current)
	end
	-- Only the client keys travel; the payload is small, so one event per player is fine.
	for _, player in Players:GetPlayers() do
		sendTo(player)
	end
end

---------------------------------------------------------------------------------------------
-- Fetching

-- Roblox experience configs (engine ConfigService). Returns nil when unavailable or when none of
-- our keys is set there (then the DataStore key is the source).
-- Keys the published config does not have. The engine warns on every GetValue of a missing key, so
-- they are skipped until the next publish (UpdateAvailable) instead of being asked for every refresh.
local missingKeys: { [string]: boolean } = {}

local function fetchExperienceConfigs(): Cfg?
	if not LiveConfig.UseExperienceConfigs then
		return nil
	end
	if not configTried then
		configTried = true
		local ok, snapshot = pcall(function()
			local engineConfig = (game :: any):GetService("ConfigService")
			return engineConfig:GetConfigAsync()
		end)
		if ok and snapshot ~= nil then
			configSnapshot = snapshot
			pcall(function()
				-- A published edit: apply it and refetch (the snapshot keeps the old values until Refresh).
				trove:Connect(snapshot.UpdateAvailable, function()
					table.clear(missingKeys)
					task.spawn(LiveConfigService.refresh)
				end)
			end)
		else
			configSnapshot = false
		end
	end
	if not configSnapshot then
		return nil
	end
	pcall(function()
		configSnapshot:Refresh()
	end)
	local out: Cfg = {}
	local found = false
	for key in LiveConfig.Defaults :: Cfg do
		if missingKeys[key] then
			continue
		end
		local ok, value = pcall(function()
			return configSnapshot:GetValue(key)
		end)
		if ok and value ~= nil then
			out[key] = decodeMaybeJson(value)
			found = true
		elseif ok then
			missingKeys[key] = true
		end
	end
	return if found then out else nil
end

-- The LiveConfig DataStore key. ok = false means "could not read" (keep the last good values);
-- ok = true with nil means "nothing stored" (defaults).
local function fetchDataStore(): (boolean, any)
	local ok, value = pcall(function()
		local store = DataStoreService:GetDataStore(LiveConfig.StoreName)
		return store:GetAsync(LiveConfig.Key)
	end)
	if not ok then
		if not warnedStore then
			warnedStore = true
			-- Studio without API access lands here every time: one quiet line, then defaults.
			warn("[LiveConfigService] LiveConfig store unavailable, using defaults/last values:", value)
		end
		return false, nil
	end
	return true, decodeMaybeJson(value)
end

local function doRefresh()
	local remote = fetchExperienceConfigs()
	if remote ~= nil then
		apply(remote)
	else
		local ok, stored = fetchDataStore()
		if ok then
			apply(stored)
		end
	end
end

-- Never throws: a malformed dashboard value must not leave `fetching` stuck (that would freeze
-- every kill switch on this server until restart).
function LiveConfigService.refresh()
	if fetching then
		return
	end
	fetching = true
	local ok, err: any = pcall(doRefresh)
	fetching = false
	if not ok then
		warn("[LiveConfigService] refresh failed; keeping the last values:", err)
	end
end

local function onPing()
	local now = os.clock()
	if now - lastPingFetch < PING_DEBOUNCE_SECONDS then
		return
	end
	lastPingFetch = now
	task.spawn(LiveConfigService.refresh)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function LiveConfigService.Init(reg: Types.Registry)
	registry = reg
	-- Defaults from the first line of code on: every later Init/Start may already read flags.
	local defaults = LiveConfigMerge.merge(LiveConfig.Defaults :: any, nil, LiveConfig.Limits :: any)
	current = deepFreeze(defaults)
	currentSig = signature(defaults)
end

function LiveConfigService.Start()
	local _ = registry

	trove:Connect(Players.PlayerAdded, function(player: Player)
		sendTo(player)
	end)
	for _, player in Players:GetPlayers() do
		sendTo(player)
	end
	-- Again once the profile is in: the client's mirror is certainly listening by then.
	local Data = registry.Services.DataService
	if Data and Data.onProfileLoaded then
		trove:Add(Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			sendTo(player)
		end))
	end

	task.spawn(function()
		local ok, conn = pcall(function()
			return MessagingService:SubscribeAsync(LiveConfig.MessagingTopic, function(_message: any)
				onPing()
			end)
		end)
		if ok and conn then
			trove:Add(conn)
		else
			warn("[LiveConfigService] MessagingService unavailable; refreshing on the timer only")
		end
	end)

	task.spawn(function()
		while true do
			LiveConfigService.refresh()
			task.wait(LiveConfig.RefreshSeconds)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

-- No key: the whole merged table. A key may be a dot path ("goldRush.goldMult").
function LiveConfigService.get(key: string?): any
	if key == nil then
		return current
	end
	local node: any = current
	for part in string.gmatch(key, "[^%.]+") do
		if type(node) ~= "table" then
			return nil
		end
		node = node[part]
	end
	return node
end

function LiveConfigService.isKilled(feature: string): boolean
	return LiveConfigMerge.isKilled(current, feature)
end

function LiveConfigService.goldMult(): number
	local rush = current.goldRush
	if type(rush) == "table" and rush.on == true and type(rush.goldMult) == "number" then
		return rush.goldMult
	end
	return 1
end

function LiveConfigService.dailyRewardMult(): number
	local dg = current.doubleGoals
	if type(dg) == "table" and dg.on == true and type(dg.rewardMult) == "number" then
		return dg.rewardMult
	end
	return 1
end

function LiveConfigService.onChanged(fn: (cfg: Cfg) -> ()): () -> ()
	nextListenerId += 1
	local id = nextListenerId
	listeners[id] = fn
	return function()
		listeners[id] = nil
	end
end

return LiveConfigService
