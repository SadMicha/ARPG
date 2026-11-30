--!strict
-- Every remote in the game (06 §16.2). The server creates them once in
-- ReplicatedStorage.Remotes; clients wait for them. Payload shapes are in Net/Protocol.
--
--   local remotes = Remotes.get()  -- server: creates (idempotent); client: waits
--   remotes.UseSkill:FireServer(Protocol.Slot.Attack, Vector2.new(x, z))
--
-- Only AntiCheatService connects to the client->server remotes (it is the validation gate);
-- other services register handlers with it. There is no revive remote by design (01 §9).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type RemoteSet = {
	UseSkill: RemoteEvent, -- C->S (slot: number, aim: Vector2)            10/s
	Dodge: RemoteEvent, -- C->S (dir: Vector2)                             3/s
	Intent: RemoteEvent, -- C->S (action: number, arg: any)                15/s
	Request: RemoteFunction, -- C->S (kind: number, arg: any) -> result     2/s; server never invokes clients
	Snapshots: UnreliableRemoteEvent, -- S->C buffer chunks <= 800 B, 10 Hz
	CombatEvents: UnreliableRemoteEvent, -- S->C buffer <= 800 B, 20 Hz
	Projectiles: RemoteEvent, -- S->C reliable spawn/end batches
	StateEvents: RemoteEvent, -- S->C reliable { StateEvent } batches
}

local FOLDER_NAME = "Remotes"
local DEFAULT_WAIT = 30

-- Order and classes. Names must match RemoteSet keys.
local DEFINITIONS: { { name: string, class: string } } = {
	{ name = "UseSkill", class = "RemoteEvent" },
	{ name = "Dodge", class = "RemoteEvent" },
	{ name = "Intent", class = "RemoteEvent" },
	{ name = "Request", class = "RemoteFunction" },
	{ name = "Snapshots", class = "UnreliableRemoteEvent" },
	{ name = "CombatEvents", class = "UnreliableRemoteEvent" },
	{ name = "Projectiles", class = "RemoteEvent" },
	{ name = "StateEvents", class = "RemoteEvent" },
}

local Remotes = {}
Remotes.FolderName = FOLDER_NAME

local cached: RemoteSet? = nil

-- Server only. Safe to call many times.
function Remotes.create(): RemoteSet
	assert(RunService:IsServer(), "Remotes.create is server-only")
	if cached then
		return cached
	end
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder ~= nil, "unreachable")
	local set: { [string]: Instance } = {}
	for _, def in DEFINITIONS do
		local remote = folder:FindFirstChild(def.name)
		if remote == nil then
			remote = Instance.new(def.class)
			assert(remote ~= nil, "unreachable")
			remote.Name = def.name
			remote.Parent = folder
		end
		set[def.name] = remote
	end
	-- Built by name from DEFINITIONS, whose names and classes match the RemoteSet keys.
	local result = (set :: any) :: RemoteSet
	cached = result
	return result
end

-- Client only. Errors with a clear message if the server never created the remotes.
function Remotes.wait(timeout: number?): RemoteSet
	if cached then
		return cached
	end
	local limit = timeout or DEFAULT_WAIT
	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME, limit)
	assert(folder ~= nil, "Remotes folder missing: did the server bootstrap fail?")
	local set: { [string]: Instance } = {}
	for _, def in DEFINITIONS do
		local remote = folder:WaitForChild(def.name, limit)
		assert(remote ~= nil, "Remote missing: " .. def.name)
		set[def.name] = remote
	end
	-- Built by name from DEFINITIONS, whose names and classes match the RemoteSet keys.
	local result = (set :: any) :: RemoteSet
	cached = result
	return result
end

function Remotes.get(): RemoteSet
	if RunService:IsServer() then
		return Remotes.create()
	end
	return Remotes.wait()
end

return Remotes
