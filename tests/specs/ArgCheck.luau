--!strict
local ArgCheck = require("../../src/shared/Logic/ArgCheck")
local Protocol = require("../../src/shared/Net/Protocol")

local limits = { maxString = 32, maxId = 4294967295, maxCoord = 4095, settingKeys = Protocol.SettingKeys :: any }

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("ArgCheck", function()
		it("has a known kind for every Intent and Request", function()
			local kinds = {
				id = true,
				string = true,
				setting = true,
				spark = true,
				none = true,
				index = true,
				boolean = true,
				stashMove = true,
				point = true,
				userId = true,
				craft = true,
			}
			for _, action in Protocol.IntentAction do
				expect(kinds[Protocol.IntentArg[action]]).toBe(true)
			end
			for _, kind in Protocol.RequestKind do
				expect(kinds[Protocol.RequestArg[kind]]).toBe(true)
			end
		end)

		it("rejects NaN, inf, fractions and out-of-range numbers", function()
			expect((ArgCheck.check("id", 0 / 0, limits))).toBe(false)
			expect((ArgCheck.check("id", math.huge, limits))).toBe(false)
			expect((ArgCheck.check("id", 1.5, limits))).toBe(false)
			expect((ArgCheck.check("id", 0, limits))).toBe(false)
			expect((ArgCheck.check("id", 7, limits))).toBe(true)
			expect((ArgCheck.check("index", 0, limits))).toBe(true)
			expect((ArgCheck.check("userId", -1, limits))).toBe(true)
			expect((ArgCheck.check("userId", 8_000_000_000, limits))).toBe(true)
			expect((ArgCheck.check("userId", 0, limits))).toBe(false)
			expect((ArgCheck.check("userId", 2.5, limits))).toBe(false)
			expect((ArgCheck.check("userId", 0 / 0, limits))).toBe(false)
			expect((ArgCheck.check("index", 256, limits))).toBe(false)
			expect((ArgCheck.check("point", { x = 0 / 0, z = 1 }, limits))).toBe(false)
			expect((ArgCheck.check("point", { x = 5000, z = 1 }, limits))).toBe(false)
		end)

		it("rebuilds tables with only the expected keys", function()
			local ok, clean = ArgCheck.check("stashMove", { itemId = 3, to = "stash", evil = true }, limits)
			expect(ok).toBe(true)
			expect(clean).toEqual({ itemId = 3, to = "stash" })
			ok = ArgCheck.check("stashMove", { itemId = 3, to = "void" }, limits)
			expect(ok).toBe(false)
			local okP, point = ArgCheck.check("point", { x = 1, z = -2, y = 9 }, limits)
			expect(okP).toBe(true)
			expect(point).toEqual({ x = 1, z = -2 })
		end)

		it("checks none, strings, booleans, settings and sparks", function()
			expect((ArgCheck.check("none", nil, limits))).toBe(true)
			expect((ArgCheck.check("none", 1, limits))).toBe(false)
			expect((ArgCheck.check("string", "", limits))).toBe(false)
			expect((ArgCheck.check("string", string.rep("a", 33), limits))).toBe(false)
			expect((ArgCheck.check("boolean", "true", limits))).toBe(false)
			expect((ArgCheck.check("setting", { key = "music", value = 0.5 }, limits))).toBe(true)
			expect((ArgCheck.check("setting", { key = "music", value = "loud" }, limits))).toBe(false)
			expect((ArgCheck.check("setting", { key = "nope", value = 1 }, limits))).toBe(false)
			expect((ArgCheck.check("spark", { slot = "attack", pick = "B" }, limits))).toBe(true)
			expect((ArgCheck.check("spark", { slot = "attack", pick = "C" }, limits))).toBe(false)
			expect((ArgCheck.check(nil, 1, limits))).toBe(false)
		end)
	end)
end
