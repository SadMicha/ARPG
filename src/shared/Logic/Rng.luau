--!strict
-- Seeded random numbers with explicit state, so loot rolls are reproducible in tests and no
-- global math.random state leaks between players. A 32-bit LCG (Numerical Recipes constants);
-- all products stay below 2^53, so plain Luau doubles compute it exactly.
--
-- Usage: local rng = Rng.new(seed); rng:next() -> [0, 1).
-- Logic modules never require Rng; callers pass an Rng object in (see LootRoll).

local MOD = 4294967296 -- 2^32
local MUL = 1664525
local INC = 1013904223

local Rng = {}
Rng.__index = Rng

export type Rng = typeof(setmetatable({} :: { s: number }, Rng))

function Rng.new(seed: number): Rng
	local s = math.floor(math.abs(seed)) % MOD
	local self = setmetatable({ s = s }, Rng)
	-- Warm up: the first outputs of an LCG are strongly correlated with small seeds.
	for _ = 1, 4 do
		self:next()
	end
	return self
end

-- Uniform in [0, 1).
function Rng.next(self: Rng): number
	self.s = (self.s * MUL + INC) % MOD
	return self.s / MOD
end

-- Integer in [lo, hi] inclusive.
function Rng.int(self: Rng, lo: number, hi: number): number
	if hi <= lo then
		return lo
	end
	return lo + math.floor(self:next() * (hi - lo + 1))
end

-- Float in [lo, hi).
function Rng.range(self: Rng, lo: number, hi: number): number
	return lo + (hi - lo) * self:next()
end

function Rng.chance(self: Rng, p: number): boolean
	return self:next() < p
end

-- Index into `weights` chosen proportionally, limited to indices [from, to]. 0 if all weights are 0.
function Rng.weighted(self: Rng, weights: { number }, from: number?, to: number?): number
	local first = from or 1
	local last = to or #weights
	local total = 0
	for i = first, last do
		total += weights[i]
	end
	if total <= 0 then
		return 0
	end
	local pick = self:next() * total
	for i = first, last do
		pick -= weights[i]
		if pick < 0 then
			return i
		end
	end
	return last
end

-- Current state, so a sequence can be saved and resumed.
function Rng.state(self: Rng): number
	return self.s
end

return Rng
