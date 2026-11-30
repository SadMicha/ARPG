--!strict
-- Entity snapshots for the `Snapshots` UnreliableRemoteEvent (06 §16.2, §17).
-- Roblox silently drops unreliable payloads above ~900-1000 B, so every chunk is capped
-- (Config/Budgets.MaxUnreliableBytes = 800). Pure buffer code, no requires.
--
-- Chunk layout (little endian):
--   header (13 B): u16 seq | u8 chunkIndex (0-based) | u8 chunkCount | u8 entryCount | f64 serverTime
--   entry  (12 B): u16 id | u8 typeId | u8 variant | i16 x | i16 z | u8 yaw | u8 state | u8 hp | u8 flags
-- x/z are studs × POS_SCALE (1/8 stud precision, ±4096 studs). yaw is 0..255 over a full turn
-- (yaw convention in Shapes2D). hp is the Health fraction × 255 (0 only when dead).
-- serverTime is workspace:GetServerTimeNow(), so clients interpolate against the same clock.

local SnapshotCodec = {}

SnapshotCodec.HEADER_BYTES = 13
SnapshotCodec.ENTRY_BYTES = 12
SnapshotCodec.POS_SCALE = 8
SnapshotCodec.MAX_COORD = 32767 / 8 -- studs; the world must fit inside ±4095 studs

local TWO_PI = 2 * math.pi

export type Entity = {
	id: number, -- 1..65535
	typeId: number, -- Config/Enemies typeId
	variant: number, -- Elite modifier index (0 = none)
	x: number,
	z: number,
	yaw: number, -- radians
	state: number, -- Protocol.EntityState
	hpFrac: number, -- 0..1
	flags: number, -- Protocol.EntityFlag bits
}

export type Header = {
	seq: number,
	chunkIndex: number,
	chunkCount: number,
	count: number,
	time: number,
}

function SnapshotCodec.maxPerChunk(maxBytes: number): number
	return math.min(255, (maxBytes - SnapshotCodec.HEADER_BYTES) // SnapshotCodec.ENTRY_BYTES)
end

local function quantizePos(v: number): number
	local q = math.floor(v * SnapshotCodec.POS_SCALE + 0.5)
	return math.clamp(q, -32768, 32767)
end

local function quantizeYaw(yaw: number): number
	local turns = (yaw % TWO_PI) / TWO_PI
	return math.floor(turns * 256 + 0.5) % 256
end

local function quantizeHp(frac: number): number
	if frac <= 0 then
		return 0
	end
	-- Living entities never encode as 0 so "0" can mean dead on the client.
	return math.clamp(math.floor(frac * 255 + 0.5), 1, 255)
end

-- Packs `count` entities into as many chunks as needed, each <= maxBytes.
-- Returns a new array of buffers (one Snapshots:FireClient/FireAllClients call per buffer).
function SnapshotCodec.encode(
	entities: { Entity },
	count: number,
	seq: number,
	serverTime: number,
	maxBytes: number
): { buffer }
	local per = SnapshotCodec.maxPerChunk(maxBytes)
	assert(per >= 1, "maxBytes too small for one snapshot entry")
	local chunkCount = math.max(1, math.ceil(count / per))
	assert(chunkCount <= 255, "too many entities for one snapshot")
	local chunks: { buffer } = table.create(chunkCount)

	for c = 0, chunkCount - 1 do
		local first = c * per + 1
		local last = math.min(count, first + per - 1)
		local n = math.max(0, last - first + 1)
		local buf = buffer.create(SnapshotCodec.HEADER_BYTES + n * SnapshotCodec.ENTRY_BYTES)
		buffer.writeu16(buf, 0, seq % 65536)
		buffer.writeu8(buf, 2, c)
		buffer.writeu8(buf, 3, chunkCount)
		buffer.writeu8(buf, 4, n)
		buffer.writef64(buf, 5, serverTime)
		local o = SnapshotCodec.HEADER_BYTES
		for i = first, last do
			local e = entities[i]
			buffer.writeu16(buf, o, e.id % 65536)
			buffer.writeu8(buf, o + 2, e.typeId % 256)
			buffer.writeu8(buf, o + 3, e.variant % 256)
			buffer.writei16(buf, o + 4, quantizePos(e.x))
			buffer.writei16(buf, o + 6, quantizePos(e.z))
			buffer.writeu8(buf, o + 8, quantizeYaw(e.yaw))
			buffer.writeu8(buf, o + 9, e.state % 256)
			buffer.writeu8(buf, o + 10, quantizeHp(e.hpFrac))
			buffer.writeu8(buf, o + 11, e.flags % 256)
			o += SnapshotCodec.ENTRY_BYTES
		end
		chunks[c + 1] = buf
	end
	return chunks
end

-- Reads the header into `out` (reused). Returns false if the buffer is malformed.
function SnapshotCodec.decodeHeader(buf: buffer, out: Header): boolean
	local len = buffer.len(buf)
	if len < SnapshotCodec.HEADER_BYTES then
		return false
	end
	out.seq = buffer.readu16(buf, 0)
	out.chunkIndex = buffer.readu8(buf, 2)
	out.chunkCount = buffer.readu8(buf, 3)
	out.count = buffer.readu8(buf, 4)
	out.time = buffer.readf64(buf, 5)
	return len == SnapshotCodec.HEADER_BYTES + out.count * SnapshotCodec.ENTRY_BYTES
end

-- Decodes entries into `out`, reusing existing tables so a 10 Hz stream allocates nothing
-- after warm-up. Returns the entry count (0 for a malformed buffer); header fills `header`.
function SnapshotCodec.decodeInto(buf: buffer, header: Header, out: { Entity }): number
	if not SnapshotCodec.decodeHeader(buf, header) then
		return 0
	end
	local o = SnapshotCodec.HEADER_BYTES
	for i = 1, header.count do
		local e = out[i]
		if e == nil then
			e = { id = 0, typeId = 0, variant = 0, x = 0, z = 0, yaw = 0, state = 0, hpFrac = 0, flags = 0 }
			out[i] = e
		end
		e.id = buffer.readu16(buf, o)
		e.typeId = buffer.readu8(buf, o + 2)
		e.variant = buffer.readu8(buf, o + 3)
		e.x = buffer.readi16(buf, o + 4) / SnapshotCodec.POS_SCALE
		e.z = buffer.readi16(buf, o + 6) / SnapshotCodec.POS_SCALE
		e.yaw = buffer.readu8(buf, o + 8) / 256 * TWO_PI
		e.state = buffer.readu8(buf, o + 9)
		e.hpFrac = buffer.readu8(buf, o + 10) / 255
		e.flags = buffer.readu8(buf, o + 11)
		o += SnapshotCodec.ENTRY_BYTES
	end
	return header.count
end

return SnapshotCodec
