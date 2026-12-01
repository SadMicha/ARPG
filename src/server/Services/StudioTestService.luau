--!strict
-- Studio-only test shortcuts for playtesting late content (Coralcrest Shores, Prism Climb, Shop).
-- Off everywhere except Studio: Start returns at once unless RunService:IsStudio().
--
-- There is no remote. A tester (or the Studio MCP) runs server-side code that sets a string attribute
-- on a Player; clients cannot set attributes that replicate to the server, so players can never
-- trigger these. The attribute is cleared after it runs and the result is written to
-- "StudioTestResult".
--
--   player:SetAttribute("StudioTest", "level 20")      hero level (never lowers it)
--   player:SetAttribute("StudioTest", "glimmerwood")   Glimmerwood done: Coralcrest zones open
--   player:SetAttribute("StudioTest", "story")         story done: all zones + Prism Climb open
--   player:SetAttribute("StudioTest", "gold 5000")     add Gold
--   player:SetAttribute("StudioTest", "newhero vela")  drop that hero's save so it is created again

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Heroes = require(Shared.Config.Heroes)
local Trove = require(Shared.Util.Trove)

local ATTR = "StudioTest"
local RESULT_ATTR = "StudioTestResult"

local StudioTestService = {}

local registry: Types.Registry
local trove = Trove.new()

local function svc(name: string): any
	return registry.Services[name]
end

-- Marks every zone of a biome config as unlocked, cleared and its boss beaten.
local function finishBiome(profile: Types.Profile, biome: any)
	for _, zone in biome.Zones do
		profile.world.unlockedZones[zone.id] = true
		profile.world.zonesCleared[zone.id] = true
		if zone.boss then
			profile.world.bossesBeaten[zone.boss] = true
		end
	end
end

local function resync(player: Player, profile: Types.Profile)
	local Data = svc("DataService")
	Data.markDirty(player, "studioTest")
	StateEvents.send(player, Protocol.StateEvent.Profile, { profile = Data.toClientProfile(profile) })
	local Progression = svc("ProgressionService")
	if Progression and Progression.pushStats then
		Progression.pushStats(player)
	end
end

local function run(player: Player, command: string): string
	local Data = svc("DataService")
	local profile: Types.Profile? = Data and Data.getProfile(player)
	if profile == nil then
		return "no profile yet"
	end
	local verb, rest = string.match(command, "^(%a+)%s*(.*)$")
	local arg: string = rest or ""
	if verb == "level" then
		local n = tonumber(arg)
		if n == nil then
			return "usage: level <n>"
		end
		svc("ProgressionService").ensureLevel(player, n, "studioTest")
		resync(player, profile)
		return "level " .. tostring(svc("ProgressionService").getLevel(player))
	elseif verb == "glimmerwood" then
		finishBiome(profile, Glimmerwood)
		profile.world.unlockedZones[Coralcrest.Zones[1].id] = true
		resync(player, profile)
		return "glimmerwood done"
	elseif verb == "story" then
		finishBiome(profile, Glimmerwood)
		finishBiome(profile, Coralcrest)
		profile.world.endingSeen = true
		resync(player, profile)
		svc("ProgressionService").grantStoryUnlock(player, "climb")
		return "story done, climb unlocked"
	elseif verb == "gold" then
		local n = tonumber(arg)
		if n == nil or n <= 0 then
			return "usage: gold <n>"
		end
		svc("InventoryService").addGold(player, math.floor(n), "studioTest")
		return "gold " .. tostring(profile.gold)
	elseif verb == "newhero" then
		if (Heroes :: any)[arg] == nil or arg == profile.activeHero then
			return "usage: newhero <heroId> (not the active hero)"
		end
		profile.heroes[arg] = nil
		resync(player, profile)
		return "dropped " .. arg
	end
	return "unknown command: " .. command
end

local function watch(player: Player)
	trove:Connect(player:GetAttributeChangedSignal(ATTR), function()
		local command = player:GetAttribute(ATTR)
		if type(command) ~= "string" or command == "" then
			return
		end
		player:SetAttribute(ATTR, nil)
		local ok, result = pcall(run, player, command)
		local text = if ok then result else "error: " .. tostring(result)
		player:SetAttribute(RESULT_ATTR, text)
		print("[StudioTest]", player.Name, command, "->", text)
	end)
end

function StudioTestService.Init(reg: Types.Registry)
	registry = reg
end

function StudioTestService.Start()
	if not RunService:IsStudio() then
		return
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	trove:Connect(Players.PlayerAdded, watch)
end

return StudioTestService
