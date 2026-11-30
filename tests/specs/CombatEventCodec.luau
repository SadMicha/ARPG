--!strict
local CombatEventCodec = require("../../src/shared/Logic/CombatEventCodec")
local Budgets = require("../../src/shared/Config/Budgets")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local MAX = Budgets.MaxUnreliableBytes
	local CRIT, MINE, ALLY, BOSS = 1, 2, 4, 8

	local function ev(kind, flags, id, amount)
		return { kind = kind, flags = flags, id = id, amount = amount }
	end

	describe("CombatEventCodec", function()
		it("round-trips events", function()
			local list = { ev(1, CRIT + MINE, 5, 1234), ev(2, 0, 0, 42), ev(3, 0, 0, 7) }
			local buf, kept, dropped = CombatEventCodec.encode(list, 3, MAX)
			expect(kept).toBe(3)
			expect(dropped).toBe(0)
			local out = {}
			local n = CombatEventCodec.decodeInto(buf :: buffer, out)
			expect(n).toBe(3)
			expect(out[1]).toEqual(list[1])
			expect(out[2]).toEqual(list[2])
			expect(out[3]).toEqual(list[3])
		end)

		it("returns nil for an empty batch", function()
			local buf, kept = CombatEventCodec.encode({}, 0, MAX)
			expect(buf).toBe(nil)
			expect(kept).toBe(0)
		end)

		it("clamps amounts to u32", function()
			local out = {}
			local buf = CombatEventCodec.encode({ ev(1, MINE, 1, 1e12), ev(1, MINE, 1, -5) }, 2, MAX)
			CombatEventCodec.decodeInto(buf :: buffer, out)
			expect(out[1].amount).toBe(4294967295)
			expect(out[2].amount).toBe(0)
		end)

		it("stays under 800 B and drops ally numbers first, then own non-crits", function()
			local list = {}
			for i = 1, 60 do
				table.insert(list, ev(1, ALLY, i, 10)) -- drop first
			end
			for i = 1, 80 do
				table.insert(list, ev(1, MINE, i, 20)) -- drop second
			end
			for i = 1, 30 do
				table.insert(list, ev(1, MINE + CRIT, i, 40)) -- keep
			end
			table.insert(list, ev(2, 0, 0, 99)) -- hit on me: keep
			table.insert(list, ev(1, MINE + BOSS, 900, 50)) -- boss: keep
			local buf, kept, dropped = CombatEventCodec.encode(list, #list, MAX)
			expect(buffer.len(buf :: buffer)).toBeLessThanOrEqual(MAX)
			expect(kept).toBe(CombatEventCodec.capacity(MAX))
			expect(kept + dropped).toBe(#list)
			local out = {}
			local n = CombatEventCodec.decodeInto(buf :: buffer, out)
			local allies, crits, plain, hitsOnMe, boss = 0, 0, 0, 0, 0
			for i = 1, n do
				local e = out[i]
				if CombatEventCodec.hasFlag(e.flags, ALLY) then
					allies += 1
				elseif e.kind == 2 then
					hitsOnMe += 1
				elseif CombatEventCodec.hasFlag(e.flags, BOSS) then
					boss += 1
				elseif CombatEventCodec.hasFlag(e.flags, CRIT) then
					crits += 1
				else
					plain += 1
				end
			end
			expect(allies).toBe(0)
			expect(crits).toBe(30)
			expect(hitsOnMe).toBe(1)
			expect(boss).toBe(1)
			expect(plain).toBe(CombatEventCodec.capacity(MAX) - 32)
		end)

		it("keeps the original order of survivors", function()
			local list = {}
			for i = 1, 150 do
				table.insert(list, ev(1, MINE + CRIT, i, i))
			end
			local out = {}
			local buf = CombatEventCodec.encode(list, #list, MAX)
			local n = CombatEventCodec.decodeInto(buf :: buffer, out)
			for i = 2, n do
				expect(out[i].id).toBeGreaterThan(out[i - 1].id)
			end
		end)

		it("rejects malformed buffers", function()
			local bad = buffer.create(4)
			buffer.writeu8(bad, 0, 2)
			expect(CombatEventCodec.decodeInto(bad, {})).toBe(0)
		end)
	end)
end
