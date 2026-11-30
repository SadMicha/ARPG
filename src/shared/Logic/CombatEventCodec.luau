--!strict
-- Batched combat feedback for the `CombatEvents` UnreliableRemoteEvent (06 §16.2): damage
-- numbers, hit flashes, heals. One packet per player per 20 Hz flush, always <= maxBytes.
-- Losing a packet only loses a visual, so this is never used for game state.
--
-- Layout (little endian): u8 count | count × (u8 kind | u8 flags | u16 id | u32 amount)
--
-- Priority dropping when a packet would overflow (06 §16.2): ally numbers go first, then the
-- recipient's own non-crit damage numbers; crits, hits on the recipient and boss events stay.
-- The flag values below are duplicated from Net/Protocol (Logic has zero requires);
-- tests/specs/ConfigIntegrity checks they match.

local CombatEventCodec = {}

CombatEventCodec.HEADER_BYTES = 1
CombatEventCodec.RECORD_BYTES = 8

local KIND_DAMAGE = 1 -- Protocol.CombatEventKind.Damage
local FLAG_CRIT = 1 -- Protocol.CombatFlag.Crit
local FLAG_MINE = 2 -- Protocol.CombatFlag.Mine
local FLAG_ALLY = 4 -- Protocol.CombatFlag.Ally
local FLAG_BOSS = 8 -- Protocol.CombatFlag.Boss

CombatEventCodec.KIND_DAMAGE = KIND_DAMAGE
CombatEventCodec.FLAG_CRIT = FLAG_CRIT
CombatEventCodec.FLAG_MINE = FLAG_MINE
CombatEventCodec.FLAG_ALLY = FLAG_ALLY
CombatEventCodec.FLAG_BOSS = FLAG_BOSS

export type Event = {
	kind: number, -- Protocol.CombatEventKind
	flags: number, -- Protocol.CombatFlag bits
	id: number, -- entity id (u16); 0 when the target is the recipient's own hero
	amount: number, -- whole number, clamped to u32
}

local function hasFlag(flags: number, bit: number): boolean
	return (flags // bit) % 2 == 1
end

-- 0 = drop first, 2 = keep.
function CombatEventCodec.priority(e: Event): number
	if hasFlag(e.flags, FLAG_ALLY) then
		return 0
	end
	if
		e.kind == KIND_DAMAGE
		and hasFlag(e.flags, FLAG_MINE)
		and not hasFlag(e.flags, FLAG_CRIT)
		and not hasFlag(e.flags, FLAG_BOSS)
	then
		return 1
	end
	return 2
end

function CombatEventCodec.capacity(maxBytes: number): number
	return math.min(255, (maxBytes - CombatEventCodec.HEADER_BYTES) // CombatEventCodec.RECORD_BYTES)
end

-- Encodes up to `count` events into one buffer <= maxBytes, dropping by priority but keeping
-- the original order of what survives. Returns (buffer or nil when there is nothing, kept, dropped).
function CombatEventCodec.encode(events: { Event }, count: number, maxBytes: number): (buffer?, number, number)
	if count <= 0 then
		return nil, 0, 0
	end
	local cap = CombatEventCodec.capacity(maxBytes)
	-- Quotas per priority level: fill from the highest priority down.
	local quota0, quota1, quota2 = count, count, count
	if count > cap then
		local n0, n1, n2 = 0, 0, 0
		for i = 1, count do
			local p = CombatEventCodec.priority(events[i])
			if p == 0 then
				n0 += 1
			elseif p == 1 then
				n1 += 1
			else
				n2 += 1
			end
		end
		local left = cap
		quota2 = math.min(n2, left)
		left -= quota2
		quota1 = math.min(n1, left)
		left -= quota1
		quota0 = math.min(n0, left)
	end

	local kept = math.min(count, cap)
	local buf = buffer.create(CombatEventCodec.HEADER_BYTES + kept * CombatEventCodec.RECORD_BYTES)
	local o = CombatEventCodec.HEADER_BYTES
	local written = 0
	for i = 1, count do
		local e = events[i]
		local p = CombatEventCodec.priority(e)
		local take = false
		if p == 2 and quota2 > 0 then
			quota2 -= 1
			take = true
		elseif p == 1 and quota1 > 0 then
			quota1 -= 1
			take = true
		elseif p == 0 and quota0 > 0 then
			quota0 -= 1
			take = true
		end
		if take then
			buffer.writeu8(buf, o, e.kind % 256)
			buffer.writeu8(buf, o + 1, e.flags % 256)
			buffer.writeu16(buf, o + 2, e.id % 65536)
			buffer.writeu32(buf, o + 4, math.clamp(math.floor(e.amount), 0, 4294967295))
			o += CombatEventCodec.RECORD_BYTES
			written += 1
		end
	end
	buffer.writeu8(buf, 0, written)
	return buf, written, count - written
end

-- Decodes into `out`, reusing tables. Returns the record count (0 for a malformed buffer).
function CombatEventCodec.decodeInto(buf: buffer, out: { Event }): number
	local len = buffer.len(buf)
	if len < CombatEventCodec.HEADER_BYTES then
		return 0
	end
	local n = buffer.readu8(buf, 0)
	if len ~= CombatEventCodec.HEADER_BYTES + n * CombatEventCodec.RECORD_BYTES then
		return 0
	end
	local o = CombatEventCodec.HEADER_BYTES
	for i = 1, n do
		local e = out[i]
		if e == nil then
			e = { kind = 0, flags = 0, id = 0, amount = 0 }
			out[i] = e
		end
		e.kind = buffer.readu8(buf, o)
		e.flags = buffer.readu8(buf, o + 1)
		e.id = buffer.readu16(buf, o + 2)
		e.amount = buffer.readu32(buf, o + 4)
		o += CombatEventCodec.RECORD_BYTES
	end
	return n
end

function CombatEventCodec.hasFlag(flags: number, bit: number): boolean
	return hasFlag(flags, bit)
end

return CombatEventCodec
