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

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local RobloxAnalytics = game:GetService("AnalyticsService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)

local MAX_EVENT_NAME = 50 -- keeps custom event names short and readable on the dashboard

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

local function onRunStarted(players: { Player }, _zoneId: string)
	local n = #players
	for _, p in players do
		AnalyticsService.event(p, "partySize", n)
		if n >= 2 then
			-- A Run place rebuilds the party from the hand-off: count it there too (idempotent).
			AnalyticsService.milestone(p, "firstParty")
		end
	end
end

function AnalyticsService.Init(reg: Types.Registry)
	registry = reg
end

function AnalyticsService.Start()
	Players.PlayerRemoving:Connect(function(player)
		sessionSteps[player] = nil
	end)
	-- Services that load later in the boot order are already Init'ed here; their callbacks exist.
	local s = services()
	if s.PartyService and s.PartyService.onPartyChanged then
		s.PartyService.onPartyChanged(onPartyChanged)
	end
	if s.ZoneService and s.ZoneService.onRunStarted then
		s.ZoneService.onRunStarted(onRunStarted)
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

return AnalyticsService
