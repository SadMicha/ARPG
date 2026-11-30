--!strict
local LiveConfigMerge = require("../../src/shared/Logic/LiveConfigMerge")
local LiveConfig = require("../../src/shared/Config/LiveConfig")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local defaults = LiveConfig.Defaults :: any
	local limits = LiveConfig.Limits :: any

	describe("LiveConfigMerge", function()
		it("returns the defaults for no or broken remote data", function()
			local merged, rejected = LiveConfigMerge.merge(defaults, nil, limits)
			expect(merged).toEqual(defaults)
			expect(#rejected).toBe(0)
			local m2 = LiveConfigMerge.merge(defaults, "garbage", limits)
			expect(m2).toEqual(defaults)
			expect(merged ~= defaults).toBe(true) -- a copy, never the Config table itself
		end)

		it("merges good values and rejects bad types and unknown keys", function()
			local remote = {
				kill = { shop = true, leaderboard = "yes", nope = true },
				goldRush = { on = true, goldMult = 99 },
				doubleGoals = 5,
				version = 0 / 0,
				extra = 1,
			}
			local merged, rejected = LiveConfigMerge.merge(defaults, remote, limits)
			expect(merged.kill.shop).toBe(true)
			expect(merged.kill.leaderboard).toBe(false)
			expect(merged.goldRush.on).toBe(true)
			expect(merged.goldRush.goldMult).toBe(3) -- clamped to Limits
			expect(merged.doubleGoals).toEqual(defaults.doubleGoals)
			expect(merged.version).toBe(0)
			expect(merged.extra).toBe(nil)
			expect(rejected).toEqual({ "doubleGoals", "extra", "kill.leaderboard", "kill.nope", "version" })
		end)

		it("answers kill switches and builds the client view", function()
			local merged = LiveConfigMerge.merge(defaults, { kill = { climb = true } }, limits)
			expect(LiveConfigMerge.isKilled(merged, "climb")).toBe(true)
			expect(LiveConfigMerge.isKilled(merged, "shop")).toBe(false)
			expect(LiveConfigMerge.isKilled(merged, "unknown")).toBe(false)
			local view = LiveConfigMerge.clientView(merged, LiveConfig.ClientKeys)
			expect(view.kill.climb).toBe(true)
			-- The version reaches clients (the Settings footer shows it).
			expect(view.version).toBe(0)
			for key in view do
				expect(table.find(LiveConfig.ClientKeys, key) ~= nil).toBe(true)
			end
		end)
	end)
end
