--!strict
-- FTUE funnel and custom events (05 §9, docs/tech/ARCHITECTURE.md §5.5).
-- Each funnel step is logged once per player for life: the profile remembers it in
-- tutorial.funnel, so a rejoin mid-prologue does not count the same step twice.
-- Roblox analytics calls do nothing useful in Studio, so there we also print and echo the step
-- to the client (StateEvent Funnel) for debugging.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local RobloxAnalytics = game:GetService("AnalyticsService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)

local MAX_EVENT_NAME = 50 -- keeps custom event names short and readable on the dashboard

local AnalyticsService = {}
local registry: Types.Registry
local isStudio = RunService:IsStudio()

-- Steps logged before the profile loaded (should not happen, but never double-log).
local sessionSteps: { [Player]: { [string]: boolean } } = {}

function AnalyticsService.Init(reg: Types.Registry)
	registry = reg
end

function AnalyticsService.Start()
	Players.PlayerRemoving:Connect(function(player)
		sessionSteps[player] = nil
	end)
end

-- Returns true the first time this player reaches `key`, and remembers it.
local function claimStep(player: Player, key: string): boolean
	local Data = registry.Services.DataService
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

function AnalyticsService.funnel(player: Player, step: number)
	local name = (Protocol.FunnelName :: any)[step]
	if type(step) ~= "number" or name == nil then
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
