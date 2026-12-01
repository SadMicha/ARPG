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
--   player:SetAttribute("StudioTest", "orbs 5")        add 5 of every crafting Orb (10 §3)
--   player:SetAttribute("StudioTest", "newhero vela")  drop that hero's save so it is created again
--   player:SetAttribute("StudioTest", "clear")         kill every enemy in the player's current room
--   player:SetAttribute("StudioTest", "next")          clear the room, then move into the next room
--   player:SetAttribute("StudioTest", "boss")          "next" until the player stands in the last room
--   player:SetAttribute("StudioTest", "replayending") the story ending plays again on the next Queen win
--   player:SetAttribute("StudioTest", "die")           drop the hero to 0 Health (party wipe when solo)
--   player:SetAttribute("StudioTest", "floor 5")       best Prism Climb floor = 4, so Floor 5 can start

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

-- Kills every enemy (not summons) in the player's current room through the normal damage path, so
-- room clears, waves, drops and boss deaths run as in play. Returns how many died.
local function clearRoom(player: Player): number
	local room = svc("ZoneService").getPlayerRoom(player)
	local Entity = svc("EntityService")
	local n = 0
	local all: { Types.EnemyRecord } = table.clone(Entity.getAll())
	for _, record in all do
		if record.roomId == room and record.hp > 0 then
			Entity.setHpFloor(record, nil)
			Entity.setInvulnerable(record, false)
			Entity.applyDamage(record, record.hp + record.maxHp, player)
			n += 1
		end
	end
	return n
end

local function roomMap(player: Player): (any, number)
	local map = svc("ZoneService").getRoomMap(player)
	if map == nil then
		return nil, 0
	end
	for i, room in map.rooms do
		if room.current then
			return map, i
		end
	end
	return map, 1
end

-- Clears the current room (every wave), then puts the hero in the middle of the next room.
local function nextRoom(player: Player): string
	local map, index = roomMap(player)
	if map == nil then
		return "not in a run"
	end
	for _ = 1, 12 do
		clearRoom(player)
		task.wait(0.6)
		local fresh = svc("ZoneService").getRoomMap(player)
		if fresh and fresh.rooms[index].cleared then
			break
		end
	end
	local target = map.rooms[index + 1]
	if target == nil then
		return "last room (" .. tostring(map.rooms[index].kind) .. ")"
	end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root == nil then
		return "no character"
	end
	local cf = CFrame.new(target.cx, root.Position.Y, target.cz)
	svc("AntiCheatService").allowTeleport(player, cf)
	root.CFrame = cf
	return "moved to room " .. tostring(index + 1) .. " (" .. tostring(target.kind) .. ")"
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
	elseif verb == "orbs" then
		local n = tonumber(arg)
		if n == nil or n <= 0 then
			return "usage: orbs <n>"
		end
		local Inventory = svc("InventoryService")
		for _, key in { "swirl", "prism", "bloom", "star" } do
			Inventory.addOrbs(player, key, math.floor(n), "studioTest", nil, nil)
		end
		return "orbs " .. tostring(Inventory.orbCount(player, "swirl"))
	elseif verb == "newhero" then
		if (Heroes :: any)[arg] == nil or arg == profile.activeHero then
			return "usage: newhero <heroId> (not the active hero)"
		end
		profile.heroes[arg] = nil
		resync(player, profile)
		return "dropped " .. arg
	elseif verb == "clear" then
		return "killed " .. tostring(clearRoom(player))
	elseif verb == "next" then
		return nextRoom(player)
	elseif verb == "boss" then
		local result = ""
		for _ = 1, 12 do
			result = nextRoom(player)
			task.wait(1)
			local map, index = roomMap(player)
			if map == nil or index >= #map.rooms then
				break
			end
		end
		return result
	elseif verb == "replayending" then
		profile.world.endingSeen = false
		return "the ending plays again after the next Queen Clatterclaw win"
	elseif verb == "die" then
		svc("CombatService").damagePlayer(player, 1e7, nil)
		return "down"
	elseif verb == "floor" then
		local n = tonumber(arg)
		local climb = profile.climb
		if n == nil or climb == nil then
			return "usage: floor <n> (after story)"
		end
		climb.bestFloor = math.max(0, math.floor(n) - 1)
		StateEvents.send(player, Protocol.StateEvent.ClimbState, {
			unlocked = climb.unlocked,
			bestFloor = climb.bestFloor,
			bestTime = climb.bestTime,
		})
		resync(player, profile)
		return "best floor " .. tostring(climb.bestFloor)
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
