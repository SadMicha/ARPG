--!strict
local SummonBudget = require("../../src/shared/Logic/SummonBudget")
local Budgets = require("../../src/shared/Config/Budgets")

local function s(id: number, owner: number, kind: string, at: number): SummonBudget.SummonInfo
	return { id = id, ownerUserId = owner, kind = kind, isGizmo = kind == "gizmo", spawnedAt = at }
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local P, S = Budgets.MaxSummonsPerPlayer, Budgets.MaxSummonsPerServer

	describe("SummonBudget", function()
		it("allows a spawn under every cap", function()
			local ok, evict = SummonBudget.evictFor({ s(1, 10, "gizmo", 0) }, 10, "turret", 2, P, S)
			expect(ok).toBe(true)
			expect(#evict).toBe(0)
		end)

		it("replaces the oldest turret at the skill cap, never Gizmo", function()
			local list = { s(1, 10, "gizmo", 0), s(2, 10, "turret", 1), s(3, 10, "turret", 2) }
			local ok, evict = SummonBudget.evictFor(list, 10, "turret", 2, P, S)
			expect(ok).toBe(true)
			expect(evict).toEqual({ 2 })
		end)

		it("evicts the oldest non-Gizmo at the player cap", function()
			local list = { s(1, 10, "gizmo", 0), s(2, 10, "turret", 5), s(3, 10, "turret", 3), s(4, 10, "turret", 4) }
			local ok, evict = SummonBudget.evictFor(list, 10, "turret", 4, P, S)
			expect(ok).toBe(true)
			expect(evict).toEqual({ 3 })
		end)

		it("at the server cap, takes from the player with the most summons", function()
			local list = {}
			local id = 0
			-- Players 1 and 2: Gizmo + 3 turrets, player 3: Gizmo + 2, player 4: Gizmo = 12 summons.
			-- Players 1 and 2 tie for the most: the lower userId gives up its oldest turret.
			for _, spec in { { 1, 3 }, { 2, 3 }, { 3, 2 } } do
				id += 1
				table.insert(list, s(id, spec[1], "gizmo", 0))
				for k = 1, spec[2] do
					id += 1
					table.insert(list, s(id, spec[1], "turret", k))
				end
			end
			id += 1
			table.insert(list, s(id, 4, "gizmo", 0))
			expect(#list).toBe(S)
			local ok, evict = SummonBudget.evictFor(list, 4, "turret", 3, P, S)
			expect(ok).toBe(true)
			expect(#evict).toBe(1)
			local victim
			for _, e in list do
				if e.id == evict[1] then
					victim = e
				end
			end
			expect(victim.ownerUserId).toBe(1)
			expect(victim.spawnedAt).toBe(1)
		end)

		it("refuses when only Gizmos could go", function()
			local ok = SummonBudget.evictFor({ s(1, 10, "gizmo", 0) }, 10, "gizmo", 1, P, S)
			expect(ok).toBe(false)
		end)
	end)
end
