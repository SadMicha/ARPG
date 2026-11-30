--!strict
-- Prism Climb leaderboard (04 §8.5, 06 §19.3; docs/tech/ARCHITECTURE.md §5.22).
-- One sentence: a Floor clear always counts for your own progress, and if the server agrees it was
-- a fair clear (minimum time, no AFK, a legal party) it is also written to the season's
-- OrderedDataStore, which every server reads at most once a minute for the Top 100.
--
--   LeaderboardService.submitClear(player, floor, seconds, afk) -> (ranked, reason?)
--   LeaderboardService.fetch(player, tab)                       -> { rows, me }
--
-- Scores are one integer (Logic/Leaderboard.encode: best Floor, then the faster time), so the
-- store sorts them. Writes go through UpdateAsync(keepBest) so two servers never lower a score.
-- Every DataStore call checks the request budget first and retries with backoff; reads never
-- block a player for long: a stale cache is better than a throttled store. In Studio without API
-- access the board lives in memory (ARCHITECTURE §8).

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserService = game:GetService("UserService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Climb = require(Shared.Config.Climb)
local Social = require(Shared.Config.Social)
local Leaderboard = require(Shared.Logic.Leaderboard)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Trove = require(Shared.Util.Trove)

type Row = Types.LeaderboardRow
type Board = { rows: { Row }, me: Row? }

local Board = Climb.Leaderboard
local KILL_KEY = "leaderboard"

-- Not in Config: retry pacing, how long a caller waits on another caller's refresh, and how long
-- a budget wait may last before we give up and serve the cache.
local RETRY_BASE_SECONDS = 1
local WAIT_FOR_REFRESH_SECONDS = 8
local BUDGET_WAIT_SECONDS = 6
local NAME_CACHE_MAX = 500

local LeaderboardService = {}

local registry: Types.Registry
local trove = Trove.new()

local storeName = Leaderboard.storeName(Board.storeFormat, Board.season)
local store: OrderedDataStore? = nil
local useMemory = false -- decided by the probe at Start (Studio without API access)
local memoryBoard: { [number]: number } = {} -- userId -> score

local topCache: { rows: { Row }, at: number }? = nil
local topRefreshing = false
local friendsCache: { [Player]: { board: Board, at: number } } = {}
local names: { [number]: string } = {}
local nameCount = 0
local friendship: { [Player]: { [number]: boolean } } = {}

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function getProfile(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player)
	local Data = svc("DataService")
	if Data then
		Data.markDirty(player, "climb")
	end
end

local function isKilled(): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled(KILL_KEY) == true
end

---------------------------------------------------------------------------------------------
-- DataStore plumbing

-- Waits (briefly) until the budget allows one more request of this type.
local function waitBudget(requestType: Enum.DataStoreRequestType): boolean
	local deadline = os.clock() + BUDGET_WAIT_SECONDS
	while true do
		local ok, budget = pcall(DataStoreService.GetRequestBudgetForRequestType, DataStoreService, requestType)
		if not ok or budget > 0 then
			return true
		end
		if os.clock() >= deadline then
			return false
		end
		task.wait(0.5)
	end
end

local function withRetries<T>(requestType: Enum.DataStoreRequestType, fn: () -> T): (boolean, T?)
	local attempts = math.max(1, Board.writeRetries)
	for attempt = 1, attempts do
		if not waitBudget(requestType) then
			return false, nil
		end
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn("[LeaderboardService]", requestType.Name, "failed:", result)
		if attempt < attempts then
			task.wait(RETRY_BASE_SECONDS * 2 ^ (attempt - 1) + math.random())
		end
	end
	return false, nil
end

local function writeScore(userId: number, score: number)
	if useMemory then
		memoryBoard[userId] = Leaderboard.keepBest(memoryBoard[userId], score)
		topCache = nil
		return
	end
	local s = store
	if s == nil then
		return
	end
	withRetries(Enum.DataStoreRequestType.SetIncrementSortedAsync, function()
		local transform = function(old: number?): number?
			local best = Leaderboard.keepBest(old, score)
			return if best == old then nil else best -- nil cancels a no-op write
		end
		return s:UpdateAsync(tostring(userId), transform :: any)
	end)
end

local function readScore(userId: number): number?
	if useMemory then
		return memoryBoard[userId]
	end
	local s = store
	if s == nil then
		return nil
	end
	local ok, value = withRetries(Enum.DataStoreRequestType.GetAsync, function(): any
		return s:GetAsync(tostring(userId))
	end)
	return if ok and type(value) == "number" then value else nil
end

-- { { userId, score } } best first.
local function readTop(): { { number } }?
	local out: { { number } } = {}
	if useMemory then
		for userId, score in memoryBoard do
			table.insert(out, { userId, score })
		end
		table.sort(out, function(a, b)
			return a[2] > b[2]
		end)
		while #out > Board.top do
			table.remove(out)
		end
		return out
	end
	local s = store
	if s == nil then
		return nil
	end
	local ok, page = withRetries(Enum.DataStoreRequestType.GetSortedAsync, function(): any
		return s:GetSortedAsync(false, Board.top):GetCurrentPage()
	end)
	if not ok or type(page) ~= "table" then
		return nil
	end
	for _, entry in page :: { any } do
		local userId = tonumber(entry.key)
		if userId and type(entry.value) == "number" then
			table.insert(out, { userId, entry.value })
		end
	end
	return out
end

---------------------------------------------------------------------------------------------
-- Names (DisplayName, resolved server-side and cached)

local function rememberName(userId: number, name: string)
	if names[userId] == nil then
		nameCount += 1
		if nameCount > NAME_CACHE_MAX then
			table.clear(names)
			nameCount = 1
		end
	end
	names[userId] = name
end

local function resolveNames(userIds: { number })
	local missing: { number } = {}
	for _, userId in userIds do
		local online = Players:GetPlayerByUserId(userId)
		if online then
			rememberName(userId, online.DisplayName)
		elseif names[userId] == nil then
			table.insert(missing, userId)
		end
	end
	if #missing == 0 then
		return
	end
	local ok, infos = pcall(UserService.GetUserInfosByUserIdsAsync, UserService, missing)
	if ok and type(infos) == "table" then
		for _, info in infos :: { any } do
			if type(info.Id) == "number" and type(info.DisplayName) == "string" then
				rememberName(info.Id, info.DisplayName)
			end
		end
	end
	for _, userId in missing do
		if names[userId] == nil then
			local okName, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
			rememberName(userId, if okName and type(name) == "string" then name else "Hero")
		end
	end
end

local function makeRow(rank: number, userId: number, score: number): Row
	local floor, seconds = Leaderboard.decode(score, Board.maxSeconds)
	return { rank = rank, userId = userId, name = names[userId] or "Hero", floor = floor, seconds = seconds }
end

---------------------------------------------------------------------------------------------
-- Top tab (one shared cache per server)

local function refreshTop()
	topRefreshing = true
	local top = readTop()
	if top then
		local ids = table.create(#top)
		for i, pair in top do
			ids[i] = pair[1]
		end
		resolveNames(ids)
		local rows: { Row } = table.create(#top)
		for i, pair in top do
			rows[i] = makeRow(i, pair[1], pair[2])
		end
		topCache = { rows = rows, at = os.clock() }
	elseif topCache then
		-- Keep serving the old rows; try again after another full cache period.
		topCache.at = os.clock()
	end
	topRefreshing = false
end

local function getTopRows(): { Row }
	local cache = topCache
	if cache and os.clock() - cache.at < Board.topCacheSeconds then
		return cache.rows
	end
	if not topRefreshing then
		if cache then
			task.spawn(refreshTop) -- stale rows now, fresh ones for the next caller
			return cache.rows
		end
		refreshTop()
	else
		local deadline = os.clock() + WAIT_FOR_REFRESH_SECONDS
		while topRefreshing and topCache == nil and os.clock() < deadline do
			task.wait(0.1)
		end
	end
	return if topCache then topCache.rows else {}
end

local function myRow(player: Player, rows: { Row }): Row?
	for _, row in rows do
		if row.userId == player.UserId then
			return row
		end
	end
	local profile = getProfile(player)
	local climb = profile and profile.climb
	if climb == nil or climb.boardScore <= 0 then
		return nil
	end
	rememberName(player.UserId, player.DisplayName)
	-- rank 0 = on the board but outside the cached Top N
	return makeRow(0, player.UserId, climb.boardScore)
end

---------------------------------------------------------------------------------------------
-- Friends tab (online friends on this server + party members, <= friendsMax reads)

local function isFriend(player: Player, other: Player): boolean
	local known = friendship[player]
	if known == nil then
		known = {}
		friendship[player] = known
	end
	local cached = known[other.UserId]
	if cached ~= nil then
		return cached
	end
	local ok, result = pcall(player.IsFriendsWithAsync, player, other.UserId)
	local friend = ok and result == true
	if ok then
		known[other.UserId] = friend
	end
	return friend
end

local function friendCandidates(player: Player): { Player }
	local list: { Player } = { player }
	local Party = svc("PartyService")
	if Party and Party.getMembers then
		local ok, members = pcall(Party.getMembers, player)
		if ok and type(members) == "table" then
			for _, p in members :: { Player } do
				if #list >= Board.friendsMax then
					break
				end
				if not table.find(list, p) then
					table.insert(list, p)
				end
			end
		end
	end
	for _, other in Players:GetPlayers() do
		if #list >= Board.friendsMax then
			break
		end
		if not table.find(list, other) and isFriend(player, other) then
			table.insert(list, other)
		end
	end
	return list
end

local function buildFriends(player: Player): Board
	local scored: { { any } } = {}
	for _, p in friendCandidates(player) do
		-- The profile knows the last score this player wrote; the store may know a better one
		-- from another server. One GetAsync each, capped at friendsMax by the candidate list.
		local profile = getProfile(p)
		local local_ = if profile and profile.climb then profile.climb.boardScore else 0
		local remote = readScore(p.UserId) or 0
		local score = math.max(local_, remote)
		if score > 0 then
			rememberName(p.UserId, p.DisplayName)
			table.insert(scored, { p.UserId, score })
		end
	end
	table.sort(scored, function(a, b)
		return a[2] > b[2]
	end)
	local rows: { Row } = table.create(#scored)
	local me: Row? = nil
	for i, pair in scored do
		local row = makeRow(i, pair[1], pair[2])
		rows[i] = row
		if pair[1] == player.UserId then
			me = row
		end
	end
	return { rows = rows, me = me }
end

---------------------------------------------------------------------------------------------
-- Submitting a clear

local function partySize(player: Player): number
	local Zone = svc("ZoneService")
	if Zone and Zone.getPartySize then
		local ok, n = pcall(Zone.getPartySize, player)
		if ok and type(n) == "number" then
			return n
		end
	end
	return 1
end

function LeaderboardService.submitClear(
	player: Player,
	floor: number,
	seconds: number,
	afk: boolean
): (boolean, string?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false, "player"
	end
	if not Shapes2D.isFiniteNumber(floor) or floor ~= math.floor(floor) or floor < 1 or floor > Climb.MaxFloor then
		return false, "floor"
	end
	if not Shapes2D.isFiniteNumber(seconds) then
		return false, "time"
	end
	local profile = getProfile(player)
	local climb = profile and profile.climb
	if profile == nil or climb == nil then
		return false, "noProfile"
	end

	local ranked, reason = Leaderboard.isValidClear(floor, seconds, Climb.MinClearSeconds, afk == true, Climb.MaxFloor)
	local size = partySize(player)
	if ranked and (size < 1 or size > Social.Party.MaxSize) then
		ranked, reason = false, "party"
	end

	-- Progress: any clear unlocks the next Floor (only the board needs a fair time). bestTime only
	-- ever holds a ranked time, so a suspicious clear can never show as a personal best.
	local changed = false
	if floor > climb.bestFloor then
		climb.bestFloor = floor
		climb.bestTime = if ranked then math.floor(seconds + 0.5) else 0
		changed = true
	elseif ranked and floor == climb.bestFloor then
		local best = if climb.bestTime > 0 then climb.bestTime else math.huge
		if Leaderboard.isBetter(floor, seconds, climb.bestFloor, best) then
			climb.bestTime = math.floor(seconds + 0.5)
			changed = true
		end
	end
	if profile.world.highestFloor ~= climb.bestFloor then
		profile.world.highestFloor = climb.bestFloor
		changed = true
	end

	if ranked then
		local score = Leaderboard.encode(floor, seconds, Board.maxSeconds)
		if score > climb.boardScore then
			climb.boardScore = score
			changed = true
			if not isKilled() then
				task.spawn(writeScore, player.UserId, score)
			end
			-- This player's friends tab is now stale.
			friendsCache[player] = nil
		end
	end
	if changed then
		markDirty(player)
	end
	return ranked, reason
end

function LeaderboardService.fetch(player: Player, tab: string): Board
	if tab == Protocol.LeaderboardTab.Friends then
		local cached = friendsCache[player]
		if cached and os.clock() - cached.at < Board.friendsCacheSeconds then
			return cached.board
		end
		local board = buildFriends(player)
		if player.Parent == Players then
			friendsCache[player] = { board = board, at = os.clock() }
		end
		return board
	end
	local rows = getTopRows()
	return { rows = rows, me = myRow(player, rows) }
end

local function onFetchRequest(player: Player, arg: any): Types.RequestResult
	if isKilled() then
		return { ok = false, err = "featureOff" }
	end
	if arg ~= Protocol.LeaderboardTab.Top and arg ~= Protocol.LeaderboardTab.Friends then
		return { ok = false, err = "badArgs" }
	end
	return { ok = true, data = LeaderboardService.fetch(player, arg) }
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function LeaderboardService.Init(reg: Types.Registry)
	registry = reg
end

-- One cheap read decides whether this server can reach the store. Live servers always use the
-- store (a failure there is a hiccup, not "no API access"); Studio may fall back to memory.
local function probeStore()
	local ok, result = pcall(function()
		return DataStoreService:GetOrderedDataStore(storeName)
	end)
	if ok then
		store = result
	end
	if not RunService:IsStudio() then
		return
	end
	local s = store
	local reachable = s ~= nil and pcall(function()
		(s :: OrderedDataStore):GetSortedAsync(false, 1)
	end)
	if not reachable then
		useMemory = true
		warn("[LeaderboardService] no DataStore access in Studio: using an in-memory board")
	end
end

function LeaderboardService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onRequest(Protocol.RequestKind.LeaderboardFetch, onFetchRequest)
	else
		warn("[LeaderboardService] AntiCheatService missing: LeaderboardFetch not registered")
	end

	trove:Connect(Players.PlayerRemoving, function(player: Player)
		friendsCache[player] = nil
		friendship[player] = nil
	end)

	task.spawn(probeStore)
end

return LeaderboardService
