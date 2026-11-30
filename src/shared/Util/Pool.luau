--!strict
-- Generic object pool (06 §7.3, §21): models, damage numbers, labels, sounds. Pooled instances
-- are parked (not destroyed) so hot paths never allocate after warm-up.
--
--   local pool = Pool.new(function() return template:Clone() end, function(m) m.Parent = nil end, 20)
--   local m = pool:Get()   -- reuses a parked object or creates one
--   pool:Release(m)        -- runs `reset` and parks it
--   pool:Destroy()         -- destroys every parked object and forgets the rest
--
-- Objects that are plain tables (a label holding a BillboardGui, ...) need the optional `destroy`
-- callback: without it, an object released while the pool is full is only dropped, and the
-- Instances it holds would leak. Instances are destroyed by default.

local Pool = {}
Pool.__index = Pool

export type Pool<T> = {
	_free: { T },
	_create: () -> T,
	_reset: (T) -> (),
	_max: number,
	_destroy: (T) -> (),
	Get: (self: Pool<T>) -> T,
	Release: (self: Pool<T>, obj: T) -> (),
	Prewarm: (self: Pool<T>, n: number) -> (),
	Destroy: (self: Pool<T>) -> (),
}

local function destroyInstance(obj: any)
	if typeof(obj) == "Instance" then
		obj:Destroy()
	end
end

-- maxParked limits how many idle objects are kept; extras are destroyed on Release.
function Pool.new<T>(create: () -> T, reset: (T) -> (), maxParked: number, destroy: ((T) -> ())?): Pool<T>
	local self = setmetatable({
		_free = {},
		_create = create,
		_reset = reset,
		_max = maxParked,
		_destroy = destroy or destroyInstance,
	}, Pool)
	return (self :: any) :: Pool<T>
end

function Pool.Get<T>(self: Pool<T>): T
	local n = #self._free
	if n > 0 then
		local obj = self._free[n]
		self._free[n] = nil
		return obj
	end
	return self._create()
end

function Pool.Release<T>(self: Pool<T>, obj: T)
	self._reset(obj)
	if #self._free < self._max then
		table.insert(self._free, obj)
	else
		self._destroy(obj)
	end
end

function Pool.Prewarm<T>(self: Pool<T>, n: number)
	for _ = #self._free + 1, math.min(n, self._max) do
		local obj = self._create()
		self._reset(obj)
		table.insert(self._free, obj)
	end
end

function Pool.Destroy<T>(self: Pool<T>)
	for _, obj in self._free do
		self._destroy(obj)
	end
	table.clear(self._free)
end

return Pool
