--!strict
local SnapshotCodec = require("../../src/shared/Logic/SnapshotCodec")
local Budgets = require("../../src/shared/Config/Budgets")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local MAX = Budgets.MaxUnreliableBytes

	local function makeEntities(n: number): { any }
		local list = {}
		for i = 1, n do
			list[i] = {
				id = 65535 - i, -- large ids
				typeId = 255,
				variant = 255,
				x = if i % 2 == 0 then 4095 else -4095, -- extreme positions
				z = -4095.875,
				yaw = 6.2,
				state = 255,
				hpFrac = 1,
				flags = 255, -- max flags
			}
		end
		return list
	end

	describe("SnapshotCodec", function()
		it("keeps the worst case (40 enemies + 12 summons, max flags) within 800 B per chunk", function()
			local list = makeEntities(40 + 12)
			local chunks = SnapshotCodec.encode(list, #list, 65535, 1.7e9, MAX)
			local total = 0
			for _, buf in chunks do
				expect(buffer.len(buf)).toBeLessThanOrEqual(MAX)
				local header = {} :: any
				total += SnapshotCodec.decodeInto(buf, header, {})
			end
			expect(total).toBe(52)
		end)

		it("splits large sets into several chunks under the limit", function()
			local list = makeEntities(200)
			local chunks = SnapshotCodec.encode(list, #list, 1, 10, MAX)
			expect(#chunks).toBe(math.ceil(200 / SnapshotCodec.maxPerChunk(MAX)))
			local header = {} :: any
			local seen = 0
			for i, buf in chunks do
				expect(buffer.len(buf)).toBeLessThanOrEqual(MAX)
				seen += SnapshotCodec.decodeInto(buf, header, {})
				expect(header.chunkIndex).toBe(i - 1)
				expect(header.chunkCount).toBe(#chunks)
			end
			expect(seen).toBe(200)
		end)

		it("round-trips values within quantization", function()
			local list = {
				{
					id = 7,
					typeId = 2,
					variant = 1,
					x = 12.3,
					z = -45.6,
					yaw = 1.0,
					state = 4,
					hpFrac = 0.5,
					flags = 1 + 8,
				},
				{ id = 8, typeId = 1, variant = 0, x = -0.06, z = 0, yaw = -1.0, state = 9, hpFrac = 0, flags = 0 },
			}
			local chunks = SnapshotCodec.encode(list, 2, 300, 123.25, MAX)
			expect(#chunks).toBe(1)
			local header = {} :: any
			local out = {}
			local n = SnapshotCodec.decodeInto(chunks[1], header, out)
			expect(n).toBe(2)
			expect(header.seq).toBe(300)
			expect(header.time).toBe(123.25)
			local a = out[1]
			expect(a.id).toBe(7)
			expect(a.typeId).toBe(2)
			expect(a.variant).toBe(1)
			expect(a.x).toBeCloseTo(12.3, 1 / 16)
			expect(a.z).toBeCloseTo(-45.6, 1 / 16)
			expect(a.yaw).toBeCloseTo(1.0, math.pi / 128)
			expect(a.state).toBe(4)
			expect(a.hpFrac).toBeCloseTo(0.5, 1 / 255)
			expect(a.flags).toBe(9)
			local b = out[2]
			expect(b.hpFrac).toBe(0)
			expect(b.yaw).toBeCloseTo(2 * math.pi - 1.0, math.pi / 128)
		end)

		it("never encodes a living entity as 0 hp", function()
			local list =
				{ { id = 1, typeId = 1, variant = 0, x = 0, z = 0, yaw = 0, state = 1, hpFrac = 0.0001, flags = 0 } }
			local out = {}
			SnapshotCodec.decodeInto(SnapshotCodec.encode(list, 1, 0, 0, MAX)[1], {} :: any, out)
			expect(out[1].hpFrac).toBeGreaterThan(0)
		end)

		it("sends one empty chunk when there are no entities", function()
			local chunks = SnapshotCodec.encode({}, 0, 0, 0, MAX)
			expect(#chunks).toBe(1)
			expect(SnapshotCodec.decodeInto(chunks[1], {} :: any, {})).toBe(0)
		end)

		it("reuses output tables", function()
			local list = makeEntities(3)
			local buf = SnapshotCodec.encode(list, 3, 0, 0, MAX)[1]
			local out = {}
			SnapshotCodec.decodeInto(buf, {} :: any, out)
			local first = out[1]
			SnapshotCodec.decodeInto(buf, {} :: any, out)
			expect(out[1]).toBe(first)
		end)

		it("rejects malformed buffers", function()
			expect(SnapshotCodec.decodeInto(buffer.create(3), {} :: any, {})).toBe(0)
			local bad = buffer.create(SnapshotCodec.HEADER_BYTES + 5)
			buffer.writeu8(bad, 4, 1)
			expect(SnapshotCodec.decodeInto(bad, {} :: any, {})).toBe(0)
		end)
	end)
end
