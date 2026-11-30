--!strict
-- Which place this server/client runs in (Config/Places). The Rojo project sets
-- ReplicatedStorage.PlaceKind; a missing or unknown value means "Dev" (everything in one place).
--
--   PlaceKind.get()              -> "Dev" | "Prologue" | "Hub" | "Run"
--   PlaceKind.hosts("hub")       -> boolean: this place builds/runs that area
--   PlaceKind.canTeleport(kind)  -> boolean: false in Studio, in Dev, or while the place id is 0;
--                                   callers then move the character inside this place instead.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Places = require(script.Parent.Parent.Config.Places)

local PlaceKind = {}

local cached: string? = nil

function PlaceKind.get(): string
	if cached then
		return cached
	end
	local kind = Places.DefaultKind
	local value = ReplicatedStorage:FindFirstChild(Places.PlaceKindValueName)
	if value and value:IsA("StringValue") and table.find(Places.Kinds, value.Value) then
		kind = value.Value
	end
	cached = kind
	return kind
end

function PlaceKind.isDev(): boolean
	return PlaceKind.get() == "Dev"
end

-- area: "prologue" | "hub" | "run"
function PlaceKind.hosts(area: string): boolean
	local hosts = (Places.Hosts :: any)[PlaceKind.get()]
	return hosts ~= nil and hosts[area] == true
end

-- True when a real TeleportService call to `targetKind` ("Prologue" | "Hub" | "Run") can work.
function PlaceKind.canTeleport(targetKind: string): boolean
	if RunService:IsStudio() or PlaceKind.isDev() then
		return false
	end
	local id = (Places.PlaceIds :: any)[targetKind]
	return type(id) == "number" and id ~= 0
end

function PlaceKind.placeId(targetKind: string): number
	local id = (Places.PlaceIds :: any)[targetKind]
	return if type(id) == "number" then id else 0
end

return PlaceKind
