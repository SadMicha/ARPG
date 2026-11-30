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

-- Spelled out instead of typeof(setmetatable(...)). Add is deliberately not generic: the old
-- solver instantiates a generic method stored in a table type, after which a Trove no longer
-- matches its own type across modules. Items are any cleanable value (see cleanItem).
export type Trove = {
	_items: { any },
	Add: (self: Trove, item: any) -> any,
	Connect: (self: Trove, signal: RBXScriptSignal, fn: (...any) -> ()) -> RBXScriptConnection,
	Extend: (self: Trove) -> Trove,
	Remove: (self: Trove, item: any) -> boolean,
	Clean: (self: Trove) -> (),
	Destroy: (self: Trove) -> (),
}

function Trove.new(): Trove
	-- The methods live on the metatable, which the checker cannot see through; the shape above
	-- is exactly what __index provides.
	return (setmetatable({ _items = {} }, Trove) :: any) :: Trove
end

-- Adds anything cleanable and returns it, so `local part = trove:Add(Instance.new("Part"))` works.
function Trove.Add(self: Trove, item: any): any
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
