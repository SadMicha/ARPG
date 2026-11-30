--!strict
-- Reliable StateEvents with per-frame batching (06 §16.2). One RemoteEvent, one FireClient per
-- player per frame, carrying an array of { k = Protocol.StateEvent.X, ...payload }.
--
-- Server:
--   StateEvents.send(player, Protocol.StateEvent.Gold, { gold = 120, delta = 12 })
--   StateEvents.broadcast(Protocol.StateEvent.EntityDied, { id = 7, typeId = 1, x = 0, z = 0, elite = false })
-- Client:
--   local off = StateEvents.on(Protocol.StateEvent.Gold, function(ev) ... end)  -- returns a disconnect fn
--
-- Payloads are plain tables (numbers, strings, booleans, arrays). Never send Instances in them.
-- Flushing happens on Heartbeat, so several services can add events in the same frame cheaply.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Remotes = require(script.Parent.Remotes)

export type Event = { [string]: any }
export type Handler = (Event) -> ()

local StateEvents = {}

-- Server state
local queues: { [Player]: { Event } } = {}
local broadcastQueue: { Event } = {}
local flushConnection: RBXScriptConnection? = nil

local function ensureFlushing()
	if flushConnection ~= nil then
		return
	end
	local remote = Remotes.create().StateEvents
	flushConnection = RunService.Heartbeat:Connect(function()
		if #broadcastQueue > 0 then
			-- Within one frame, broadcasts arrive before per-player events (order is cosmetic).
			for _, player in Players:GetPlayers() do
				local merged = table.clone(broadcastQueue)
				local q = queues[player]
				if q then
					table.move(q, 1, #q, #merged + 1, merged)
				end
				queues[player] = merged
			end
			table.clear(broadcastQueue)
		end
		for player, q in queues do
			if player.Parent ~= Players then
				-- Departed (or never-joined) player: drop the queue so the Player object can be collected.
				queues[player] = nil
			elseif #q > 0 then
				remote:FireClient(player, q)
				-- FireClient serialises the table synchronously, so reusing it allocates nothing per frame.
				table.clear(q)
			end
		end
	end)
end

-- Connected at load (not lazily) so the cleanup always runs, whatever order services hook
-- PlayerRemoving in. send() ignores departed players, so the entry cannot come back.
if RunService:IsServer() then
	Players.PlayerRemoving:Connect(function(player)
		queues[player] = nil
	end)
end

-- Server: queue one event for one player.
function StateEvents.send(player: Player, kind: number, payload: Event)
	if player.Parent ~= Players then
		return
	end
	ensureFlushing()
	payload.k = kind
	local q = queues[player]
	if q == nil then
		q = {}
		queues[player] = q
	end
	table.insert(q, payload)
end

-- Server: queue one event for every player in the server.
function StateEvents.broadcast(kind: number, payload: Event)
	ensureFlushing()
	payload.k = kind
	table.insert(broadcastQueue, payload)
end

-- Client state
local handlers: { [number]: { Handler } } = {}
local listening = false

local function ensureListening()
	if listening then
		return
	end
	listening = true
	Remotes.wait().StateEvents.OnClientEvent:Connect(function(batch: any)
		if type(batch) ~= "table" then
			return
		end
		for _, ev in batch do
			local list = handlers[ev.k]
			if list then
				-- A copy: a handler that unsubscribes itself would shift the live list and skip the next.
				for _, fn in table.clone(list) do
					-- One broken handler must not swallow the rest of the batch.
					xpcall(fn, function(err: unknown)
						warn("[StateEvents] handler error for kind", ev.k, err)
					end, ev)
				end
			end
		end
	end)
end

-- Client: subscribe to one kind. Returns a function that unsubscribes (put it in a Trove).
function StateEvents.on(kind: number, fn: Handler): () -> ()
	ensureListening()
	local list = handlers[kind]
	if list == nil then
		list = {}
		handlers[kind] = list
	end
	table.insert(list, fn)
	return function()
		local l = handlers[kind]
		if l then
			local i = table.find(l, fn)
			if i then
				table.remove(l, i)
			end
		end
	end
end

return StateEvents
