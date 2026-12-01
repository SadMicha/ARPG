--!strict
-- Enemy meshes (06 §3, §9). One sentence: at boot the server loads every skinned enemy model listed
-- in AssetIds.Models into ReplicatedStorage.EnemyModels, so EntityRenderer can clone it for that
-- enemy's pool; enemies without one (or whose load fails) keep their code-built rig.
--
-- InsertService works for assets owned by the experience's creator, which is where the art
-- pipeline uploads them (scripts/models/export_roblox.py + Open Cloud).

local InsertService = game:GetService("InsertService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local AssetIds = require(Shared.Assets.AssetIds)

local FOLDER = "EnemyModels"

local ModelService = {}

local folder: Folder

local function load(key: string, id: number)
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
	model.Name = key
	model.Parent = folder
	if model ~= container then
		container:Destroy()
	end
end

function ModelService.Init(_reg: Types.Registry)
	local existing = ReplicatedStorage:FindFirstChild(FOLDER)
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = FOLDER
		folder.Parent = ReplicatedStorage
	end
end

function ModelService.Start()
	for key, id in AssetIds.Models :: { [string]: number } do
		if id ~= 0 and folder:FindFirstChild(key) == nil then
			task.spawn(load, key, id)
		end
	end
end

return ModelService
