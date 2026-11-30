--!strict
-- Token-bucket rate limiter for remotes (06 §20.4). The caller passes `now` (os.clock() on the
-- server), so the bucket is pure and testable. Excess requests are dropped silently.

local TokenBucket = {}

export type Bucket = {
	tokens: number,
	capacity: number,
	rate: number, -- tokens per second
	last: number,
}

function TokenBucket.new(capacity: number, ratePerSecond: number, now: number): Bucket
	return { tokens = capacity, capacity = capacity, rate = ratePerSecond, last = now }
end

local function refill(b: Bucket, now: number)
	local dt = now - b.last
	if dt > 0 then
		b.tokens = math.min(b.capacity, b.tokens + dt * b.rate)
	end
	-- A clock that goes backwards never grants tokens.
	b.last = math.max(b.last, now)
end

-- Spends `cost` tokens (default 1). Returns false (and spends nothing) when there are too few.
function TokenBucket.take(b: Bucket, now: number, cost: number?): boolean
	refill(b, now)
	local c = cost or 1
	if b.tokens >= c then
		b.tokens -= c
		return true
	end
	return false
end

function TokenBucket.peek(b: Bucket, now: number): number
	refill(b, now)
	return b.tokens
end

return TokenBucket
