--!strict
-- Tiny self-contained test runner for the Roblox-free code in src/shared/Logic and
-- src/shared/Config. Runs under the plain Luau CLI:  luau tests/run.luau
-- Each spec file returns function(t) using t.describe / t.it / t.expect.
-- Exits non-zero (by raising an error at the end) when any test fails.

-- Literal requires (one per spec) so static tools can follow them.
local SPECS: { { any } } = {
	{
		"Shapes2D",
		function()
			return require("./specs/Shapes2D")
		end,
	},
	{
		"TouchLayout",
		function()
			return require("./specs/TouchLayout")
		end,
	},
	{
		"AutoAim",
		function()
			return require("./specs/AutoAim")
		end,
	},
	{
		"Damage",
		function()
			return require("./specs/Damage")
		end,
	},
	{
		"Power",
		function()
			return require("./specs/Power")
		end,
	},
	{
		"Rng",
		function()
			return require("./specs/Rng")
		end,
	},
	{
		"LootRoll",
		function()
			return require("./specs/LootRoll")
		end,
	},
	{
		"SnapshotCodec",
		function()
			return require("./specs/SnapshotCodec")
		end,
	},
	{
		"CombatEventCodec",
		function()
			return require("./specs/CombatEventCodec")
		end,
	},
	{
		"TokenBucket",
		function()
			return require("./specs/TokenBucket")
		end,
	},
	{
		"Xp",
		function()
			return require("./specs/Xp")
		end,
	},
	{
		"Craft",
		function()
			return require("./specs/Craft")
		end,
	},
	{
		"Sparks",
		function()
			return require("./specs/Sparks")
		end,
	},
	{
		"Legendary",
		function()
			return require("./specs/Legendary")
		end,
	},
	{
		"PartyScaling",
		function()
			return require("./specs/PartyScaling")
		end,
	},
	{
		"Forge",
		function()
			return require("./specs/Forge")
		end,
	},
	{
		"BadLuck",
		function()
			return require("./specs/BadLuck")
		end,
	},
	{
		"SummonBudget",
		function()
			return require("./specs/SummonBudget")
		end,
	},
	{
		"RoomPlan",
		function()
			return require("./specs/RoomPlan")
		end,
	},
	{
		"DailyGoals",
		function()
			return require("./specs/DailyGoals")
		end,
	},
	{
		"SaveMigration",
		function()
			return require("./specs/SaveMigration")
		end,
	},
	{
		"ArgCheck",
		function()
			return require("./specs/ArgCheck")
		end,
	},
	{
		"Unlocks",
		function()
			return require("./specs/Unlocks")
		end,
	},
	{
		"AlphaConfig",
		function()
			return require("./specs/AlphaConfig")
		end,
	},
	{
		"Budget",
		function()
			return require("./specs/Budget")
		end,
	},
	{
		"ConfigIntegrity",
		function()
			return require("./specs/ConfigIntegrity")
		end,
	},
	-- [v3] Beta
	{
		"ClimbScaling",
		function()
			return require("./specs/ClimbScaling")
		end,
	},
	{
		"Twists",
		function()
			return require("./specs/Twists")
		end,
	},
	{
		"ProjectilePath",
		function()
			return require("./specs/ProjectilePath")
		end,
	},
	{
		"Leaderboard",
		function()
			return require("./specs/Leaderboard")
		end,
	},
	{
		"WelcomeGifts",
		function()
			return require("./specs/WelcomeGifts")
		end,
	},
	{
		"ShopGrant",
		function()
			return require("./specs/ShopGrant")
		end,
	},
	{
		"LiveConfigMerge",
		function()
			return require("./specs/LiveConfigMerge")
		end,
	},
	{
		"EquipBest",
		function()
			return require("./specs/EquipBest")
		end,
	},
	{
		"Lantern",
		function()
			return require("./specs/Lantern")
		end,
	},
	{
		"LootSweep",
		function()
			return require("./specs/LootSweep")
		end,
	},
	{
		"BetaConfig",
		function()
			return require("./specs/BetaConfig")
		end,
	},
}

local passed, failed = 0, 0
local failures: { string } = {}
local prefix: { string } = {}

local function fmt(v: any): string
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return tostring(v)
end

local function deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function expect(actual: any)
	local e = {}
	function e.toBe(expected: any)
		if actual ~= expected then
			error(string.format("expected %s to be %s", fmt(actual), fmt(expected)), 2)
		end
	end
	function e.toEqual(expected: any)
		if not deepEqual(actual, expected) then
			error(string.format("expected %s to deep-equal %s", fmt(actual), fmt(expected)), 2)
		end
	end
	function e.toBeCloseTo(expected: number, eps: number?)
		local tol = eps or 1e-6
		if type(actual) ~= "number" or math.abs(actual - expected) > tol then
			error(string.format("expected %s to be within %s of %s", fmt(actual), fmt(tol), fmt(expected)), 2)
		end
	end
	function e.toBeTruthy()
		if not actual then
			error(string.format("expected %s to be truthy", fmt(actual)), 2)
		end
	end
	function e.toBeFalsy()
		if actual then
			error(string.format("expected %s to be falsy", fmt(actual)), 2)
		end
	end
	function e.toBeGreaterThan(n: number)
		if not (actual > n) then
			error(string.format("expected %s > %s", fmt(actual), fmt(n)), 2)
		end
	end
	function e.toBeGreaterThanOrEqual(n: number)
		if not (actual >= n) then
			error(string.format("expected %s >= %s", fmt(actual), fmt(n)), 2)
		end
	end
	function e.toBeLessThan(n: number)
		if not (actual < n) then
			error(string.format("expected %s < %s", fmt(actual), fmt(n)), 2)
		end
	end
	function e.toBeLessThanOrEqual(n: number)
		if not (actual <= n) then
			error(string.format("expected %s <= %s", fmt(actual), fmt(n)), 2)
		end
	end
	function e.toThrow()
		if type(actual) ~= "function" then
			error("toThrow expects a function", 2)
		end
		local ok = pcall(actual)
		if ok then
			error("expected function to throw", 2)
		end
	end
	return e
end

local function describe(name: string, fn: () -> ())
	table.insert(prefix, name)
	fn()
	table.remove(prefix)
end

local function it(name: string, fn: () -> ())
	local full = table.concat(prefix, " > ") .. " > " .. name
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		table.insert(failures, full .. "\n    " .. tostring(err))
	end
end

local t = { describe = describe, it = it, expect = expect }

for _, entry in SPECS do
	local name, load = entry[1], entry[2]
	local ok, err = pcall(function()
		local spec = load()
		spec(t)
	end)
	if not ok then
		failed += 1
		table.insert(failures, name .. " (load error)\n    " .. tostring(err))
	end
end

for _, f in failures do
	print("FAIL " .. f)
end
print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed), 0)
end
