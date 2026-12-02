--!strict
-- The single client bootstrap (docs/tech/ARCHITECTURE.md §1.4). Waits for the remotes, starts the
-- profile mirror, requires every controller in a fixed order, then runs all Init before any Start.
-- A controller that fails to load or init only warns, so one broken module never takes down the
-- rest of the client.
--
-- [v2] The same tree runs in four places (Dev, Prologue, Hub, Run). Every controller is loaded in
-- every place and decides with Util/PlaceKind what to build (ARCHITECTURE §1.2 "place gating"), so
-- a public API is always there for its peers. The bootstrap only resolves the place kind once,
-- before any controller runs, and tags this script with it for debugging in the Explorer.
--
-- [v3] The Beta adds WelcomeGiftController, ShopController, LeaderboardController and
-- InspectController (§1.4 order). A controller file that has not landed yet is only a warning.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Net.Remotes)
local ClientState = require(Shared.Net.ClientState)
local PlaceKind = require(Shared.Util.PlaceKind)
local Types = require(Shared.Types)

-- Order matters only for Init/Start sequencing; peers are looked up lazily via the registry.
-- Input first (others subscribe to onAction in Start), the core visuals next, UI after them.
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
	-- [v2]
	"SparkController",
	"HeroPickerController",
	"ForgeController",
	"MapController",
	"PartyController",
	"DailyController",
	-- [v3] before HubController, which routes station prompts to them (ARCHITECTURE §1.4)
	"WelcomeGiftController",
	"ShopController",
	"LeaderboardController",
	"InspectController",
	"HubController",
	"MinimapController",
	"QuickChatController",
	"UIGalleryController", -- Studio-only kit preview (attribute UIGallery = true)
}

-- The place kind is read from ReplicatedStorage.PlaceKind, which replicates with the place file;
-- wait briefly so a slow join never boots the Dev defaults in a shipped place.
local PLACE_KIND_WAIT = 5
ReplicatedStorage:WaitForChild("PlaceKind", PLACE_KIND_WAIT)
local placeKind = PlaceKind.get()
script:SetAttribute("PlaceKind", placeKind)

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
