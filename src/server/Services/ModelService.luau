--!strict
-- Uploaded art (06 §3, §9). One sentence: at boot the server loads every skinned enemy model in
-- AssetIds.Models into ReplicatedStorage.EnemyModels (EntityRenderer clones them per enemy pool) and
-- every biome prop kit in AssetIds.Kits into ServerStorage.WorldKits (the builders clone props);
-- anything missing or failing to load falls back to the code-built version.
--
--   ModelService.kit(biome)   the loaded kit Model or nil; ModelService.waitKit(biome, seconds)
--
-- InsertService works for assets owned by the experience's creator, which is where the art
-- pipeline uploads them (scripts/models/export_roblox.py + Open Cloud).

local InsertService = game:GetService("InsertService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local AssetIds = require(Shared.Assets.AssetIds)

local FOLDER = "EnemyModels"
local KIT_FOLDER = "WorldKits"

local ModelService = {}

local folder: Folder
local kitFolder: Folder

local function ensureFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local made = Instance.new("Folder")
	made.Name = name
	made.Parent = parent
	return made
end

local function load(key: string, id: number, into: Folder)
	local ok, result = pcall(function()
		return InsertService:LoadAsset(id)
	end)
	if not ok or typeof(result) ~= "Instance" then
		warn(string.format("[ModelService] %s (%d) failed to load: %s", key, id, tostring(result)))
		return
	end
	local container = result :: Instance
	local model: Instance = container:FindFirstChildWhichIsA("Model") or container
	-- Package links and the importer's pose bookkeeping are not needed at runtime.
	for _, d in model:GetDescendants() do
		if d:IsA("PackageLink") or (d:IsA("Folder") and d.Name == "InitialPoses") then
			d:Destroy()
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
		end
	end
	if into == kitFolder then
		-- Kit meshes arrive named after the export copies ("PRP_GW_Rock1_exp"): keep the prop name.
		for _, d in model:GetDescendants() do
			if d:IsA("MeshPart") then
				d.Name = d.Name:match("^(PRP_[%w_]-)_exp") or d.Name
			end
		end
	end
	model.Name = key
	model.Parent = into
	if model ~= container then
		container:Destroy()
	end
end

-- The loaded prop kit for `biome` (AssetIds.Kits key), or nil while loading / when it failed.
function ModelService.kit(biome: string): Model?
	local m = kitFolder and kitFolder:FindFirstChild(biome)
	return if m and m:IsA("Model") then m else nil
end

-- Waits up to `seconds` for a kit that is still loading (builders call this once per build).
function ModelService.waitKit(biome: string, seconds: number): Model?
	local id = (AssetIds.Kits :: { [string]: number })[biome]
	if id == nil or id == 0 then
		return nil
	end
	local t0 = os.clock()
	while ModelService.kit(biome) == nil and os.clock() - t0 < seconds do
		task.wait(0.1)
	end
	return ModelService.kit(biome)
end

function ModelService.Init(_reg: Types.Registry)
	folder = ensureFolder(ReplicatedStorage, FOLDER)
	kitFolder = ensureFolder(ServerStorage, KIT_FOLDER)
	-- Start loading right away: builders may ask for a kit during their own Start.
	for key, id in AssetIds.Models :: { [string]: number } do
		if id ~= 0 and folder:FindFirstChild(key) == nil then
			task.spawn(load, key, id, folder)
		end
	end
	for key, id in AssetIds.Kits :: { [string]: number } do
		if id ~= 0 and kitFolder:FindFirstChild(key) == nil then
			task.spawn(load, key, id, kitFolder)
		end
	end
end

function ModelService.Start() end

return ModelService
