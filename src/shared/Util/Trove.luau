--!strict
-- Small cleanup helper (Trove/Maid-style, 06 §21). Every controller and per-player service
-- state owns one and calls :Clean() when it is done, so connections and instances never leak.
--
--   local trove = Trove.new()
--   trove:Connect(signal, fn)        -- RBXScriptConnection, disconnected on Clean
--   trove:Add(instanceOrFnOrConn)    -- Instance:Destroy(), function(), :Disconnect(), or :Clean()/:Destroy()
--   trove:Extend()                   -- child trove cleaned with the parent
--   trove:Clean()                    -- cleans in reverse order; the trove stays reusable

local Trove = {}
Trove.__index = Trove

export type Trove = typeof(setmetatable({} :: { _items: { any } }, Trove))

function Trove.new(): Trove
	return setmetatable({ _items = {} }, Trove)
end

-- Adds anything cleanable and returns it, so `local part = trove:Add(Instance.new("Part"))` works.
function Trove.Add<T>(self: Trove, item: T): T
	table.insert(self._items, item)
	return item
end

function Trove.Connect(self: Trove, signal: RBXScriptSignal, fn: (...any) -> ()): RBXScriptConnection
	local conn = signal:Connect(fn)
	table.insert(self._items, conn)
	return conn
end

function Trove.Extend(self: Trove): Trove
	local child = Trove.new()
	table.insert(self._items, child)
	return child
end

local function cleanItem(item: any)
	local t = typeof(item)
	if t == "RBXScriptConnection" then
		item:Disconnect()
	elseif t == "Instance" then
		item:Destroy()
	elseif t == "function" then
		item()
	elseif t == "thread" then
		pcall(task.cancel, item)
	elseif t == "table" then
		if type(item.Clean) == "function" then
			item:Clean()
		elseif type(item.Destroy) == "function" then
			item:Destroy()
		elseif type(item.Disconnect) == "function" then
			item:Disconnect()
		end
	end
end

-- Removes one item without cleaning the rest (cleans that item). Returns true if found.
function Trove.Remove(self: Trove, item: any): boolean
	local idx = table.find(self._items, item)
	if idx == nil then
		return false
	end
	table.remove(self._items, idx)
	cleanItem(item)
	return true
end

function Trove.Clean(self: Trove)
	local items = self._items
	-- Swap first so anything added during cleanup lands in a fresh list.
	self._items = {}
	for i = #items, 1, -1 do
		cleanItem(items[i])
	end
end

Trove.Destroy = Trove.Clean

return Trove
