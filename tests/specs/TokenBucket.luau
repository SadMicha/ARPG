--!strict
local TokenBucket = require("../../src/shared/Logic/TokenBucket")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("TokenBucket", function()
		it("allows a burst up to capacity, then refuses", function()
			local b = TokenBucket.new(3, 3, 0)
			expect(TokenBucket.take(b, 0)).toBe(true)
			expect(TokenBucket.take(b, 0)).toBe(true)
			expect(TokenBucket.take(b, 0)).toBe(true)
			expect(TokenBucket.take(b, 0)).toBe(false)
		end)

		it("refills over time, never above capacity", function()
			local b = TokenBucket.new(10, 10, 0)
			for _ = 1, 10 do
				TokenBucket.take(b, 0)
			end
			expect(TokenBucket.take(b, 0.05)).toBe(false)
			expect(TokenBucket.take(b, 0.1)).toBe(true)
			expect(TokenBucket.peek(b, 100)).toBe(10)
		end)

		it("supports costs and ignores a clock going backwards", function()
			local b = TokenBucket.new(5, 1, 10)
			expect(TokenBucket.take(b, 10, 5)).toBe(true)
			expect(TokenBucket.take(b, 5)).toBe(false)
			expect(TokenBucket.peek(b, 9)).toBe(0)
			expect(TokenBucket.take(b, 11)).toBe(true)
		end)

		it("limits a flood to about the configured rate", function()
			local b = TokenBucket.new(10, 10, 0)
			local ok = 0
			for i = 0, 999 do
				if TokenBucket.take(b, i / 100) then -- 100 requests/s for 10 s
					ok += 1
				end
			end
			expect(ok <= 111 and ok >= 100).toBe(true)
		end)
	end)
end
