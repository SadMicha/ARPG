--!strict
-- FTUE + Alpha funnel and custom events (05 §9, docs/tech/ARCHITECTURE.md §5.5).
-- Each funnel step is logged once per player for life: the profile remembers it in
-- tutorial.funnel, so a rejoin (or a teleport to another server) does not count a step twice.
-- Roblox analytics calls do nothing useful in Studio, so there we also print and echo the step
-- to the client (StateEvent Funnel) for debugging.
--
-- [v2] The Alpha funnel continues the onboarding funnel after Protocol.Funnel's 8 steps:
--   9 First Party, 10 First Spark, 11 First Forge, 12 First Legendary
-- (hub arrival is step 7 "Hub Reached"). Services report them by key with milestone(); party
-- size and party formation are watched here so PartyService needs no analytics code.
-- Every call is wrapped in pcall: analytics must never break gameplay.
--
-- [v3] Beta: funnel steps 13-15 (Coralcrest reached, story complete, first climb); the economy
-- dashboard gets every Gold source and sink (sources are summed per reason and flushed every
-- ECONOMY_FLUSH_SECONDS so a coin shower is one row, sinks are logged at once); Prism Climb floors
-- are progression events (start / complete with the clear time); Shop grants are custom events.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local RobloxAnalytics = game:GetService("AnalyticsService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)

local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)

local MAX_EVENT_NAME = 50 -- keeps custom event names short and readable on the dashboard
local CURRENCY = "Gold" -- the only money in the game
local ECONOMY_FLUSH_SECONDS = 30
local CLIMB_PATH = "PrismClimb" -- progression path name on the dashboard
-- Gold reasons -> dashboard transaction types (anything else is Gameplay). Low cardinality on purpose.
local TRANSACTION: { [string]: string } = {
	daily = "TimedReward",
	gift = "TimedReward",
	welcome = "TimedReward",
	shop = "Shop",
	forge = "Gameplay",
}

-- Alpha funnel keys -> Protocol.Funnel steps (append only, like the shared enum).
local function step(n: number): { step: number, name: string }
	return { step = n, name = Protocol.FunnelName[n] }
end
local ALPHA_STEPS: { [string]: { step: number, name: string } } = {
	hubArrival = step(Protocol.Funnel.HubReached),
	firstParty = step(Protocol.Funnel.FirstParty),
	firstSpark = step(Protocol.Funnel.FirstSpark),
	firstForge = step(Protocol.Funnel.FirstForge),
	firstLegendary = step(Protocol.Funnel.FirstLegendary),
	-- [v3]
	coralcrestReached = step(Protocol.Funnel.CoralcrestReached),
	storyComplete = step(Protocol.Funnel.StoryComplete),
	firstClimb = step(Protocol.Funnel.FirstClimb),
}

local AnalyticsService = {}
local registry: Types.Registry
local isStudio = RunService:IsStudio()

-- step number -> display name for every step this module may log (onboarding + Alpha).
local stepNames: { [number]: string } = table.clone(Protocol.FunnelName)
for _, def in ALPHA_STEPS do
	stepNames[def.step] = def.name
end

-- Steps logged before the profile loaded (should not happen, but never double-log).
local sessionSteps: { [Player]: { [string]: boolean } } = {}

-- Economy sources waiting for the next flush: player -> reason -> Gold; plus the last balance.
local pendingSources: { [Player]: { [string]: number } } = {}
local lastBalance: { [Player]: number } = {}
-- Climb floor in progress: player -> { floor, startedAt (os.clock) }.
local climbRuns: { [Player]: { floor: number, startedAt: number } } = {}
local lastClimbClear: { [Player]: number } = {} -- floor last logged as cleared (dedupe)

local function services(): { [string]: any }
	return registry.Services
end

-- Returns true the first time this player reaches `key`, and remembers it.
local function claimStep(player: Player, key: string): boolean
	local Data = services().DataService
	local profile = if Data then Data.getProfile(player) else nil
	if profile then
		local funnel = profile.tutorial.funnel
		if funnel[key] then
			return false
		end
		funnel[key] = true
		Data.markDirty(player, "funnel")
		return true
	end
	local seen = sessionSteps[player]
	if seen == nil then
		seen = {}
		sessionSteps[player] = seen
	end
	if seen[key] then
		return false
	end
	seen[key] = true
	return true
end

local function onPartyChanged(party: any)
	if type(party) ~= "table" or type(party.members) ~= "table" or #party.members < 2 then
		return
	end
	for _, userId in party.members do
		local member = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
		if member then
			AnalyticsService.milestone(member, "firstParty")
		end
	end
end

local function climbFloorOf(player: Player): number?
	local Zone = services().ZoneService
	local floor = if Zone and Zone.getClimbFloor then Zone.getClimbFloor(player) else nil
	return if type(floor) == "number" and floor == floor then math.floor(floor) else nil
end

local function onRunStarted(players: { Player }, zoneId: string)
	local n = #players
	local isClimb = zoneId == Climb.ZoneId
	for _, p in players do
		AnalyticsService.event(p, "partySize", n)
		if n >= 2 then
			-- A Run place rebuilds the party from the hand-off: count it there too (idempotent).
			AnalyticsService.milestone(p, "firstParty")
		end
		if (Coralcrest.Zones :: any)[zoneId] ~= nil then
			AnalyticsService.milestone(p, "coralcrestReached")
		elseif isClimb then
			local floor = climbFloorOf(p)
			if floor then
				AnalyticsService.climbStart(p, floor)
			end
		end
	end
end

local function onZoneCleared(players: { Player }, zoneId: string)
	for _, p in players do
		if zoneId == Climb.ZoneId then
			local run = climbRuns[p]
			local floor = climbFloorOf(p) or (if run then run.floor else nil)
			if floor then
				AnalyticsService.climbClear(p, floor, 0)
			end
		end
	end
end

local function economyCall(
	player: Player,
	flow: Enum.AnalyticsEconomyFlowType,
	amount: number,
	balance: number,
	reason: string
)
	local ok, err = pcall(function()
		RobloxAnalytics:LogEconomyEvent(
			player,
			flow,
			CURRENCY,
			amount,
			balance,
			TRANSACTION[reason] or "Gameplay",
			reason
		)
	end)
	if isStudio then
		print(string.format("[Analytics] economy %s %d %s -> %d (%s)", flow.Name, amount, reason, balance, player.Name))
	elseif not ok then
		warn("[Analytics] economy log failed:", err)
	end
end

local function flushEconomy(player: Player)
	local pending = pendingSources[player]
	if pending == nil or next(pending) == nil then
		return
	end
	pendingSources[player] = {}
	local balance = lastBalance[player] or 0
	for reason, amount in pending do
		economyCall(player, Enum.AnalyticsEconomyFlowType.Source, amount, balance, reason)
	end
end

function AnalyticsService.Init(reg: Types.Registry)
	registry = reg
end

function AnalyticsService.Start()
	Players.PlayerRemoving:Connect(function(player)
		flushEconomy(player)
		sessionSteps[player] = nil
		pendingSources[player] = nil
		lastBalance[player] = nil
		climbRuns[player] = nil
		lastClimbClear[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(ECONOMY_FLUSH_SECONDS)
			for player in pendingSources do
				flushEconomy(player)
			end
		end
	end)
	-- Services that load later in the boot order are already Init'ed here; their callbacks exist.
	local s = services()
	if s.PartyService and s.PartyService.onPartyChanged then
		s.PartyService.onPartyChanged(onPartyChanged)
	end
	if s.ZoneService and s.ZoneService.onRunStarted then
		s.ZoneService.onRunStarted(onRunStarted)
	end
	if s.ZoneService and s.ZoneService.onZoneCleared then
		s.ZoneService.onZoneCleared(onZoneCleared)
	end
	if s.ShopService and s.ShopService.onGranted then
		s.ShopService.onGranted(function(player: Player, itemId: string)
			AnalyticsService.shop(player, itemId)
		end)
	end
	if s.TravelService and s.TravelService.onArrived then
		-- Backup for HubService.arrive: every route into the hub counts as the hub arrival.
		s.TravelService.onArrived(function(player: Player, area: string)
			if area == "hub" then
				AnalyticsService.milestone(player, "hubArrival")
			end
		end)
	end
end

function AnalyticsService.funnel(player: Player, step: number)
	local name = if type(step) == "number" then stepNames[step] else nil
	if name == nil then
		warn("[Analytics] unknown funnel step", step)
		return
	end
	if not claimStep(player, tostring(step)) then
		return
	end
	local ok, err = pcall(function()
		RobloxAnalytics:LogOnboardingFunnelStepEvent(player, step, name)
	end)
	if isStudio then
		print(string.format("[Analytics] funnel %d %s (%s)", step, name, player.Name))
		StateEvents.send(player, Protocol.StateEvent.Funnel, { step = step })
	elseif not ok then
		warn("[Analytics] funnel log failed:", err)
	end
end

-- [v2] Extra (not in the contract): an Alpha funnel milestone by key ("hubArrival",
-- "firstParty", "firstSpark", "firstForge", "firstLegendary"). Logged once per player.
function AnalyticsService.milestone(player: Player, key: string)
	local def = ALPHA_STEPS[key]
	if def == nil then
		warn("[Analytics] unknown milestone", key)
		return
	end
	AnalyticsService.funnel(player, def.step)
end

function AnalyticsService.event(player: Player, name: string, value: number?)
	if type(name) ~= "string" or #name == 0 or #name > MAX_EVENT_NAME then
		return
	end
	local v = value or 1
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		v = 1
	end
	local ok, err = pcall(function()
		RobloxAnalytics:LogCustomEvent(player, name, v)
	end)
	if isStudio then
		print(string.format("[Analytics] event %s = %s (%s)", name, tostring(v), player.Name))
	elseif not ok then
		warn("[Analytics] event log failed:", err)
	end
end

-- [v3] Extra (not in the contract): one Gold change. delta > 0 = source (summed per reason and
-- flushed every ECONOMY_FLUSH_SECONDS), delta < 0 = sink (logged now). balance = Gold after it.
-- Called by InventoryService for every Gold change, so the dashboard never misses a flow.
function AnalyticsService.gold(player: Player, delta: number, balance: number, reason: string)
	if type(delta) ~= "number" or delta ~= delta or delta == 0 or math.abs(delta) == math.huge then
		return
	end
	local key = if type(reason) == "string" and #reason > 0 then string.sub(reason, 1, MAX_EVENT_NAME) else "other"
	lastBalance[player] = balance
	if delta < 0 then
		economyCall(player, Enum.AnalyticsEconomyFlowType.Sink, -delta, balance, key)
		return
	end
	local pending = pendingSources[player]
	if pending == nil then
		pending = {}
		pendingSources[player] = pending
	end
	assert(pending ~= nil, "unreachable")
	pending[key] = (pending[key] or 0) + delta
end

-- [v3] Extra: a Prism Climb floor started (progression start + the first-climb funnel step).
function AnalyticsService.climbStart(player: Player, floor: number)
	climbRuns[player] = { floor = floor, startedAt = os.clock() }
	AnalyticsService.milestone(player, "firstClimb")
	local ok, err = pcall(function()
		RobloxAnalytics:LogProgressionStartEvent(player, CLIMB_PATH, floor, "Floor " .. tostring(floor))
	end)
	if not ok and not isStudio then
		warn("[Analytics] progression start failed:", err)
	end
end

-- [v3] Extra: a Prism Climb floor cleared (progression complete + climbClear:<floor> = seconds).
-- `seconds` <= 0 = use the time since climbStart. Logged once per floor run: ZoneService may report
-- it too (with the exact run timer) and the second call is ignored.
function AnalyticsService.climbClear(player: Player, floor: number, seconds: number)
	local run: { floor: number, startedAt: number }? = climbRuns[player]
	if run and run.floor ~= floor then
		run = nil
	end
	if run == nil and lastClimbClear[player] == floor then
		return
	end
	climbRuns[player] = nil
	lastClimbClear[player] = floor
	local elapsed = if seconds > 0 then seconds elseif run then os.clock() - run.startedAt else 0
	AnalyticsService.event(player, "climbClear:" .. tostring(floor), math.floor(elapsed))
	local ok, err = pcall(function()
		RobloxAnalytics:LogProgressionCompleteEvent(player, CLIMB_PATH, floor, "Floor " .. tostring(floor))
	end)
	if not ok and not isStudio then
		warn("[Analytics] progression complete failed:", err)
	end
end

-- [v3] Extra: a Shop grant landed (ShopService.onGranted). Gold spent shows up as an economy sink
-- through InventoryService.spendGold(…, "shop"); this counts the item.
function AnalyticsService.shop(player: Player, itemId: string)
	if type(itemId) == "string" then
		AnalyticsService.event(player, "shopBuy:" .. itemId)
	end
end

return AnalyticsService
