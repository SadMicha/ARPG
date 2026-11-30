--!strict
-- The one server bootstrap (docs/tech/ARCHITECTURE.md §1.3). Creates the remotes first so clients
-- can WaitForChild, requires every service into the registry, then runs Init on all of them and
-- Start on all of them, in a fixed order. A service that fails is reported and skipped: in Studio
-- one broken module must not take the whole server down with it.
--
-- Places (§1.2, §8): the same tree boots in the Dev, Prologue, Hub and Run places. Every service is
-- loaded in every place so peers can always call its API; each one asks Shared.Util.PlaceKind
-- whether its area is hosted here and builds/starts nothing when it is not. That keeps the place
-- decision in one helper instead of a second list here that could drift.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Remotes = require(Shared.Net.Remotes)
local PlaceKind = require(Shared.Util.PlaceKind)

-- Boot order from the contract (§1.3, v3): data before combat before world, so every Start can
-- rely on the peers it calls having finished Init (and usually Start) already. LiveConfigService
-- sits right after the gate so every later module can already read kill switches (it serves the
-- defaults until its first fetch). Builders come before the services that drive them;
-- TravelService is last because it routes arrivals to all the others.
local ORDER = {
	"AntiCheatService",
	"LiveConfigService",
	"DataService",
	"AnalyticsService",
	"ProgressionService",
	"InventoryService",
	"LootService",
	"EntityService",
	"AIService",
	"CombatService",
	"WorldBuilder",
	"HubBuilder",
	"GlimmerwoodBuilder",
	"CoralcrestBuilder",
	"ClimbBuilder",
	"HeroRigService",
	"PartyService",
	"DailyService",
	"ShopService",
	"LeaderboardService",
	"ChatService",
	"ZoneService",
	"HubService",
	"TravelService",
}

Remotes.create()

local registry: Types.Registry = { Services = {}, Controllers = {} }
local servicesFolder = script.Parent:WaitForChild("Services")

local function report(stage: string, name: string, err: any)
	warn(string.format("[Boot] %s.%s failed: %s", name, stage, tostring(err)))
end

-- Contract services first, in order; any other ModuleScript in Services/ boots after them
-- (alphabetically), so adding a service never needs a bootstrap edit to be picked up.
local names: { string } = table.clone(ORDER)
local extras: { string } = {}
for _, child in servicesFolder:GetChildren() do
	if child:IsA("ModuleScript") and not table.find(ORDER, child.Name) then
		table.insert(extras, child.Name)
	end
end
table.sort(extras)
for _, name in extras do
	table.insert(names, name)
end

local booted: { string } = {}
for _, name in names do
	local module = servicesFolder:FindFirstChild(name)
	if module == nil or not module:IsA("ModuleScript") then
		warn(string.format("[Boot] %s missing from ServerScriptService.Server.Services; skipped", name))
		continue
	end
	local ok, result = xpcall(require, debug.traceback, module)
	if not ok then
		report("require", name, result)
	elseif type(result) ~= "table" then
		report("require", name, "module did not return a table")
	else
		registry.Services[name] = result
		table.insert(booted, name)
	end
end

local function runPhase(stage: string)
	for _, name in booted do
		local service = registry.Services[name]
		if service == nil then
			continue -- dropped by an earlier phase
		end
		local fn = service[stage]
		if type(fn) ~= "function" then
			report(stage, name, "no " .. stage .. " function")
			continue
		end
		local ok, err = xpcall(fn, debug.traceback, if stage == "Init" then registry else nil)
		if not ok then
			report(stage, name, err)
			if stage == "Init" then
				-- A half-initialised service is worse than a missing one: peers nil-check services.
				registry.Services[name] = nil
			end
		end
	end
end

local started = os.clock()
runPhase("Init")
runPhase("Start")

local count = 0
for _ in registry.Services do
	count += 1
end
print(
	string.format(
		"[Boot] %s server ready: %d/%d services in %.2f s",
		PlaceKind.get(),
		count,
		#names,
		os.clock() - started
	)
)
