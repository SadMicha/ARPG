--!strict
-- The single client bootstrap (docs/tech/ARCHITECTURE.md §1.4). Waits for the remotes, requires
-- every controller in a fixed order, then runs all Init before any Start. A controller that fails
-- to load or init only warns, so one broken module never takes down the rest of the client.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Net.Remotes)
local ClientState = require(Shared.Net.ClientState)
local Types = require(Shared.Types)

-- Order matters only for Init/Start sequencing; peers are looked up lazily via the registry.
local CONTROLLER_ORDER = {
	"InputController",
	"CameraController",
	"EntityRenderer",
	"VFXController",
	"AudioController",
	"LootLabelController",
	"HUDController",
	"BagController",
	"TutorialController",
	"SettingsController",
	"HeroAnimator",
	"DoorController",
}

Remotes.wait()
-- Start the profile mirror before any controller subscribes, so its StateEvent handlers run
-- first in every batch and controllers always read updated flags.
ClientState.get()

local registry: Types.Registry = { Services = {}, Controllers = {} }
local controllersFolder = script.Parent:WaitForChild("Controllers")

local loaded: { { name: string, module: any } } = {}

for _, name in CONTROLLER_ORDER do
	local moduleScript = controllersFolder:FindFirstChild(name)
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		warn("[Boot] controller missing: " .. name)
		continue
	end
	local ok, result = xpcall(require, debug.traceback, moduleScript)
	if ok then
		registry.Controllers[name] = result
		table.insert(loaded, { name = name, module = result })
	else
		warn("[Boot] " .. name .. " require failed: " .. tostring(result))
	end
end

local function runPhase(phase: string)
	for _, entry in loaded do
		local fn = entry.module[phase]
		if type(fn) ~= "function" then
			continue
		end
		local ok, err = xpcall(function()
			if phase == "Init" then
				fn(registry)
			else
				fn()
			end
		end, debug.traceback)
		if not ok then
			warn("[Boot] " .. entry.name .. "." .. phase .. " failed: " .. tostring(err))
		end
	end
end

runPhase("Init")
runPhase("Start")
