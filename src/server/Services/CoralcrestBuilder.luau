--!strict
-- Coralcrest Shores biome kit (docs/tech/ARCHITECTURE.md §5.23; 04 §3; 06 §2.3, §3).
-- A sunny reef beach at late afternoon: wet-sand floors, coral pink reefs, leaning palms, giant
-- shells and bleached driftwood, rooms floating as islands on a calm sea. Enemy-free colors only
-- (no red, no Ember), so telegraphs and Shellfolk stay the loudest things on screen.
--
-- Rooms, doors, corridors, the start clearing, fountains, portals and the 3 bonus rooms come from
-- the shared run kit (GlimmerwoodBuilder.Kit): this file only gives the kit a Theme (colors + the
-- beach props) and adds the biome's two gameplay pieces:
--   * Tide pools (04 §3.1 hazard): walkable `TidePool` discs with a Frost Blue ring (the Slow color
--     plus a ring shape), mirrored with their room. ZoneService Slows heroes standing in them.
--   * Queen Clatterclaw's arena: raised `Sandbar` discs (the safe ground when the tide rises) and a
--     hidden flood slab that setFlooded shows while the tide is in (visual only; AIService deals
--     the damage).
-- Door, portal and bonus functions delegate to the kit, which owns every built run slot.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Coralcrest = require(Shared.Config.Coralcrest)
local Palette = require(Shared.Config.Palette)
local RoomPlan = require(Shared.Logic.RoomPlan)
local Color = require(Shared.Util.Color)

local Glimmerwood = require(script.Parent.GlimmerwoodBuilder)
local Kit = Glimmerwood.Kit

type Ctx = Glimmerwood.Ctx
type Theme = Glimmerwood.Theme

local CC = Palette.Coralcrest

-- Colors the Palette does not list (reported as a contract gap). Low saturation on purpose.
local HEX_ROCK_DARK = "#6F6473"
local HEX_CORAL_TIP = "#F7B8C6" -- lighter coral tips catch the sun
local HEX_DRIFTWOOD = "#B8A48E" -- sun-bleached wood
local HEX_COCONUT = "#5C4433"

-- Art direction.
local POOL_HEIGHT = 0.12 -- the pool surface: a hair above the floor top (no z-fighting)
local POOL_RING = 0.6 -- the Frost Blue ring's width around a pool
local SANDBAR_HEIGHT = 0.6 -- raised enough to read as "high ground", low enough to step onto
local FLOOD_TOP_Y = 0.35 -- the tide's surface: under a sandbar's top, over everything else
local PEBBLES_PER_PATCH = 2

local CoralcrestBuilder = {}

local registry: Types.Registry

local hex = Kit.hex
local pure = Kit.pure
local block = Kit.block
local wedge = Kit.wedge
local cylinder = Kit.cylinder
local ball = Kit.ball
local solid = Kit.solid
local tag = Kit.tag
local pointLight = Kit.pointLight
local takeLight = Kit.takeLight

---------------------------------------------------------------------------------------------
-- Props. Every prop sits on the Y = 0 floor; blockers collide with their authored footprint only.

local function blocker(parent: Instance, x: number, z: number, sx: number, sz: number, h: number)
	local b = block(parent, "Blocker", Vector3.new(sx, h, sz), CFrame.new(x, h / 2, z), hex(CC.Rock))
	b.Transparency = 1
	b.CastShadow = false
	solid(b)
end

-- Leaning palm: a curved trunk of banded segments and a crown of leaf wedges with coconuts.
local function palm(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	footprint: number,
	height: number,
	solidBody: boolean
)
	local lean = ctx.rng:NextNumber(0, math.pi * 2)
	local dx, dz = math.cos(lean), math.sin(lean)
	local segments = 4
	local segH = height * 0.7 / segments
	local topX, topZ, topY = x, z, 0
	for i = 1, segments do
		-- Each segment leans a little more: the classic beach curve.
		local off = (i / segments) ^ 2 * footprint * 0.9
		local sx, sz = x + dx * off, z + dz * off
		local seg = cylinder(
			parent,
			"PalmTrunk",
			footprint * (0.55 - i * 0.05),
			segH,
			Vector3.new(sx, segH * (i - 0.5), sz),
			if i % 2 == 0 then hex(CC.Trunk) else Color.darken(hex(CC.Trunk), 0.1)
		)
		tag(seg, Protocol.Tag.Occluder)
		topX, topZ, topY = sx, sz, segH * i
	end
	if solidBody then
		blocker(parent, x, z, footprint, footprint, height)
	end
	local leafLen = footprint * 1.9
	for i = 1, 6 do
		local a = i / 6 * math.pi * 2 + ctx.rng:NextNumber(-0.2, 0.2)
		local leaf = wedge(
			parent,
			"PalmLeaf",
			Vector3.new(footprint * 0.55, 0.5, leafLen),
			CFrame.new(topX, topY + 0.3, topZ)
				* CFrame.Angles(0, -a, 0)
				* CFrame.new(0, 0, -leafLen / 2)
				* CFrame.Angles(math.rad(-18), 0, 0),
			if i % 2 == 0 then hex(CC.Palm) else Color.darken(hex(CC.Palm), 0.12)
		)
		tag(leaf, Protocol.Tag.Occluder)
	end
	for i = 1, 3 do
		local a = i * 2.1
		ball(
			parent,
			"Coconut",
			Vector3.new(0.8, 0.8, 0.8),
			Vector3.new(topX + math.cos(a) * 0.5, topY - 0.3, topZ + math.sin(a) * 0.5),
			hex(HEX_COCONUT)
		).CastShadow =
			false
	end
end

-- Giant scallop shell: a flat dome with ridges fanning out from the hinge.
local function shell(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	sx: number,
	sz: number,
	h: number,
	solidBody: boolean
)
	local d = math.max(sx, sz)
	local yaw = ctx.rng:NextNumber(0, math.pi * 2)
	local dome = ball(parent, "Shell", Vector3.new(d, h, d), Vector3.new(x, h * 0.35, z), hex(CC.Shell))
	dome.CFrame = dome.CFrame * CFrame.Angles(0, yaw, 0)
	for i = -2, 2 do
		local ridge = wedge(
			parent,
			"ShellRidge",
			Vector3.new(0.3, h * 0.5, d * 0.5),
			CFrame.new(x, h * 0.55, z) * CFrame.Angles(0, yaw + i * 0.35, 0) * CFrame.new(0, 0, -d * 0.2),
			hex(CC.Shell):Lerp(hex(CC.Dominant), 0.35)
		)
		ridge.CastShadow = false
	end
	if solidBody then
		blocker(parent, x, z, sx, sz, h)
	end
end

-- Beach rock: tilted lilac-grey blocks with a sunny-sand cap and barnacle dots.
local function rock(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	sx: number,
	sz: number,
	h: number,
	solidBody: boolean
)
	local core = block(
		parent,
		"Rock",
		Vector3.new(sx, h, sz),
		CFrame.new(x, h / 2, z) * CFrame.Angles(0, ctx.rng:NextNumber(-0.25, 0.25), 0),
		hex(CC.Rock)
	)
	if solidBody then
		solid(core)
	end
	wedge(
		parent,
		"RockChip",
		Vector3.new(sx * 0.6, h * 0.7, sz * 0.5),
		CFrame.new(x - sx * 0.25, h * 0.35, z + sz * 0.3) * Kit.tilt(ctx),
		hex(HEX_ROCK_DARK)
	)
	local cap =
		block(parent, "SandCap", Vector3.new(sx * 0.8, 0.3, sz * 0.8), CFrame.new(x, h + 0.1, z), hex(CC.Accent))
	cap.CastShadow = false
	for i = 1, 3 do
		local a = i * 2.3
		ball(
			parent,
			"Barnacle",
			Vector3.new(0.5, 0.4, 0.5),
			Vector3.new(x + math.cos(a) * sx * 0.3, h * 0.6, z + math.sin(a) * sz * 0.3 - sz / 2),
			hex(CC.Shell)
		).CastShadow =
			false
	end
end

-- Bleached driftwood log along its longer axis, with two broken branch stubs.
local function driftwood(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	sx: number,
	sz: number,
	h: number,
	solidBody: boolean
)
	local alongX = sx >= sz
	local length = if alongX then sx else sz
	local d = math.min(h, if alongX then sz else sx)
	local yaw = if alongX then 0 else math.pi / 2
	local body = block(
		parent,
		"Driftwood",
		Vector3.new(length, d, d),
		CFrame.new(x, d / 2, z) * CFrame.Angles(0, yaw, 0),
		hex(HEX_DRIFTWOOD)
	)
	body.Shape = Enum.PartType.Cylinder
	for i = 1, 2 do
		local along = ctx.rng:NextNumber(-length * 0.35, length * 0.35)
		local stub = block(
			parent,
			"Branch",
			Vector3.new(0.5, d * 0.9, 0.5),
			CFrame.new(x, d / 2, z)
				* CFrame.Angles(0, yaw, 0)
				* CFrame.new(along, d * 0.5, 0)
				* CFrame.Angles(0, 0, math.rad(if i == 1 then 30 else -25)),
			Color.darken(hex(HEX_DRIFTWOOD), 0.08)
		)
		stub.CastShadow = false
	end
	if solidBody then
		blocker(parent, x, z, sx, sz, h)
	end
end

-- Branching coral: a stubby base and 3-4 tilted arms with lighter tips.
local function coral(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	footprint: number,
	height: number,
	solidBody: boolean
)
	local base =
		cylinder(parent, "CoralBase", footprint * 0.6, height * 0.3, Vector3.new(x, height * 0.15, z), hex(CC.Dominant))
	tag(base, Protocol.Tag.Occluder)
	local arms = if footprint >= 3.5 then 4 else 3
	for i = 1, arms do
		local a = i / arms * math.pi * 2 + ctx.rng:NextNumber(0, 0.6)
		local armH = height * ctx.rng:NextNumber(0.55, 0.8)
		local cf = CFrame.new(x, height * 0.25, z)
			* CFrame.Angles(0, a, 0)
			* CFrame.Angles(0, 0, math.rad(ctx.rng:NextNumber(15, 30)))
			* CFrame.new(0, armH / 2, 0)
		-- Cylinders run along X: roll the arm so its length points up its own Y.
		local arm = block(
			parent,
			"CoralArm",
			Vector3.new(armH, footprint * 0.28, footprint * 0.28),
			cf * CFrame.Angles(0, 0, math.pi / 2),
			hex(CC.Dominant)
		)
		arm.Shape = Enum.PartType.Cylinder
		local tipPos = (cf * CFrame.new(0, armH / 2, 0)).Position
		ball(
			parent,
			"CoralTip",
			Vector3.new(footprint * 0.38, footprint * 0.38, footprint * 0.38),
			tipPos,
			hex(HEX_CORAL_TIP)
		).CastShadow =
			false
	end
	if solidBody then
		blocker(parent, x, z, footprint, footprint, height)
	end
end

-- One authored prop (Config/Coralcrest.Layouts[*].props) in world space.
local function ccProp(ctx: Ctx, parent: Instance, prop: any, x: number, z: number)
	local kind = prop.kind
	if kind == "palm" then
		palm(ctx, parent, x, z, math.min(prop.sizeX, prop.sizeZ), prop.height, true)
	elseif kind == "shell" then
		shell(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	elseif kind == "rock" then
		rock(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	elseif kind == "driftwood" then
		driftwood(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	elseif kind == "coral" then
		coral(ctx, parent, x, z, math.min(prop.sizeX, prop.sizeZ), prop.height, true)
	else
		warn("[CoralcrestBuilder] unknown prop kind:", kind)
	end
end

local function ccRimPlant(ctx: Ctx, parent: Instance, x: number, z: number)
	local roll = ctx.rng:NextNumber()
	if roll < 0.45 then
		palm(ctx, parent, x, z, ctx.rng:NextNumber(3, 4.5), ctx.rng:NextNumber(10, 15), false)
	elseif roll < 0.7 then
		coral(ctx, parent, x, z, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(3, 6), false)
	elseif roll < 0.9 then
		rock(ctx, parent, x, z, ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(2, 4), false)
	else
		shell(ctx, parent, x, z, 3, 3, 2.5, false)
	end
end

-- Shell lantern: a driftwood post with a glowing sunny bulb in a shell cup (≤ 8 lights/room).
local function ccLamp(ctx: Ctx, parent: Instance, x: number, z: number, footprint: number, height: number)
	local postH = height * 0.75
	cylinder(parent, "LampPost", footprint * 0.25, postH, Vector3.new(x, postH / 2, z), hex(HEX_DRIFTWOOD))
	local cup = ball(
		parent,
		"LampShell",
		Vector3.new(footprint * 0.8, footprint * 0.35, footprint * 0.8),
		Vector3.new(x, postH, z),
		hex(CC.Shell)
	)
	cup.CastShadow = false
	local bulb = ball(
		parent,
		"LampGlow",
		Vector3.new(footprint * 0.45, footprint * 0.45, footprint * 0.45),
		Vector3.new(x, postH + footprint * 0.25, z),
		hex(CC.Accent)
	)
	bulb.Material = Enum.Material.Neon
	bulb.CastShadow = false
	if takeLight(ctx) then
		pointLight(bulb, hex(CC.Accent), 12, 0.8)
	end
end

-- Dry and wet sand patches, plus a few tiny pebbles: variety without changing how it walks.
local function ccFloorPatches(ctx: Ctx, parent: Instance, cx: number, cz: number, sx: number, sz: number, count: number)
	for _ = 1, count do
		local w = ctx.rng:NextNumber(5, 10)
		local d = ctx.rng:NextNumber(4, 8)
		local x = cx + ctx.rng:NextNumber(-sx / 2 + w / 2, sx / 2 - w / 2)
		local z = cz + ctx.rng:NextNumber(-sz / 2 + d / 2, sz / 2 - d / 2)
		local dry = ctx.rng:NextNumber() < 0.5
		local patch = block(
			parent,
			"SandPatch",
			Vector3.new(w, 0.1, d),
			CFrame.new(x, 0.02, z) * CFrame.Angles(0, ctx.rng:NextNumber(0, math.pi), 0),
			if dry then hex(CC.Ground):Lerp(hex(CC.Accent), 0.5) else Color.darken(hex(CC.Ground), 0.08)
		)
		patch.CastShadow = false
		for _ = 1, PEBBLES_PER_PATCH do
			local pebble = ball(
				parent,
				"Pebble",
				Vector3.new(0.6, 0.3, 0.5),
				Vector3.new(x + ctx.rng:NextNumber(-w / 2, w / 2), 0.1, z + ctx.rng:NextNumber(-d / 2, d / 2)),
				if ctx.rng:NextNumber() < 0.5 then hex(CC.Shell) else hex(CC.Rock)
			)
			pebble.CastShadow = false
		end
	end
end

-- Rope-and-stake fences line the path so it reads as a beach boardwalk, not a bridge.
local function ccCorridorDecor(ctx: Ctx, parent: Instance, x: number, cz: number, width: number, len: number)
	local zTop = cz + len / 2
	for _, s in { -1, 1 } do
		local px = x + s * (width / 2 + 1.2)
		for k = 0, 2 do
			local pz = zTop - len * (0.15 + k * 0.35)
			cylinder(parent, "Stake", 0.6, 2.4, Vector3.new(px, 1.2, pz), hex(HEX_DRIFTWOOD))
		end
		local rope = block(
			parent,
			"Rope",
			Vector3.new(0.2, 0.2, len * 0.7),
			CFrame.new(px, 2, cz),
			Color.darken(hex(CC.Accent), 0.25)
		)
		rope.CastShadow = false
	end
	coral(ctx, parent, x - width / 2 - 4, cz, 2.6, 3.4, false)
	ccLamp(ctx, parent, x + width / 2 + 3.5, cz, 2.4, 3.2)
end

-- The re-dress outside the flat, pillar-free arena floor (01 §13): tall coral spires around the
-- Queen's lagoon, palms for the mini-bosses' beaches.
local function ccArenaRing(ctx: Ctx, parent: Instance, x: number, z: number, isBoss: boolean)
	if isBoss then
		coral(ctx, parent, x, z, 5, 14, false)
	else
		palm(ctx, parent, x, z, 4, 13, false)
	end
end

-- A walkable tide pool: water disc + Frost Blue ring outline (the Slow color AND a shape cue).
local function tidePool(parent: Instance, liveRoomId: string, x: number, z: number, r: number)
	local cfg = Coralcrest.TidePools
	local ring = Kit.neon(
		cylinder(
			parent,
			"TidePoolRing",
			r * 2 + POOL_RING,
			POOL_HEIGHT - 0.02,
			Vector3.new(x, 0.04, z),
			pure(cfg.colorHex)
		)
	)
	ring.Transparency = 0.25
	local water = cylinder(parent, "TidePool", r * 2, POOL_HEIGHT, Vector3.new(x, POOL_HEIGHT / 2, z), hex(CC.Water))
	water.Transparency = 0.1
	water.CastShadow = false
	water:SetAttribute(Protocol.Attr.PoolRadius, r)
	water:SetAttribute(Protocol.Attr.RoomId, liveRoomId)
	tag(water, Protocol.Tag.TidePool)
	-- A darker centre suggests depth (Coralcrest.TidePools.depth) without cutting the floor.
	local deep = cylinder(
		water,
		"TidePoolDeep",
		r * 1.1,
		POOL_HEIGHT + 0.01,
		Vector3.new(x, POOL_HEIGHT / 2 + 0.005, z),
		Color.darken(hex(CC.Water), 0.18)
	)
	deep.CastShadow = false
end

local function ccRoomExtras(ctx: Ctx, parent: Instance, room: Types.RoomPlan, layout: any, liveRoomId: string)
	local pools = ctx.slot.extras.pools or {}
	ctx.slot.extras.pools = pools
	for _, p in layout.pools or {} do
		local x = room.cx + RoomPlan.mirrorX(p[1], room.mirror)
		local z = room.cz + p[2]
		tidePool(parent, liveRoomId, x, z, p[3])
		table.insert(pools, { x, z, p[3] })
	end
end

-- Sandbars and the hidden flood slab: only a boss with the tide (Queen Clatterclaw and her Crack
-- Keeper remix) needs them; mini-bosses fight on a clean beach.
local function ccArenaExtras(ctx: Ctx, parent: Instance, room: Types.RoomPlan, bossDef: any, liveRoomId: string)
	if not (bossDef and bossDef.boss) then
		return
	end
	local sandbars = ctx.slot.extras.sandbars or {}
	ctx.slot.extras.sandbars = sandbars
	for i, s in Coralcrest.Arena.sandbars do
		local x, z, r = room.cx + s[1], room.cz + s[2], s[3]
		local rim = cylinder(
			parent,
			"SandbarRim",
			r * 2 + 1,
			SANDBAR_HEIGHT - 0.1,
			Vector3.new(x, (SANDBAR_HEIGHT - 0.1) / 2, z),
			hex(CC.Shell)
		)
		rim.CastShadow = false
		local bar = solid(
			cylinder(parent, "Sandbar", r * 2, SANDBAR_HEIGHT, Vector3.new(x, SANDBAR_HEIGHT / 2, z), hex(CC.Accent))
		)
		bar.CastShadow = false
		bar:SetAttribute(Protocol.Attr.PoolRadius, r)
		bar:SetAttribute(Protocol.Attr.RoomId, liveRoomId)
		bar:SetAttribute("SandbarIndex", i)
		tag(bar, Protocol.Tag.Sandbar)
		-- A little flag on each sandbar: a shape you can find in a hurry, even color-blind.
		cylinder(parent, "SandbarPole", 0.3, 4, Vector3.new(x, 2 + SANDBAR_HEIGHT, z - r + 1), hex(HEX_DRIFTWOOD))
		local flag = wedge(
			parent,
			"SandbarFlag",
			Vector3.new(0.2, 1.4, 1.8),
			CFrame.new(x, 3.4 + SANDBAR_HEIGHT, z - r + 1.9),
			hex(CC.Shell)
		)
		flag.CastShadow = false
		table.insert(sandbars, { x, z, r })
	end
	local flood = block(
		parent,
		"TideFlood",
		Vector3.new(room.sizeX, FLOOD_TOP_Y, room.sizeZ),
		CFrame.new(room.cx, FLOOD_TOP_Y / 2, room.cz),
		pure(Coralcrest.Tide.waterHex)
	)
	flood.Transparency = 1
	flood.CastShadow = false
	ctx.slot.extras.flood = flood
end

local CORALCREST: Theme = {
	id = Coralcrest.Biome.id,
	config = Coralcrest,
	ground = CC.Ground,
	dominant = CC.Dominant,
	accent = CC.Accent,
	shadow = CC.Shadow,
	structure = HEX_DRIFTWOOD,
	emblem = CC.Shell,
	stone = CC.Rock,
	stoneDark = HEX_ROCK_DARK,
	water = CC.Water,
	underlay = function(): Color3
		-- The calm sea the islands float on.
		return hex(CC.Water):Lerp(hex(CC.Shadow), 0.3)
	end,
	prop = ccProp,
	rimPlant = ccRimPlant,
	lamp = ccLamp,
	floorPatches = ccFloorPatches,
	corridorDecor = ccCorridorDecor,
	arenaRing = ccArenaRing,
	roomExtras = ccRoomExtras,
	arenaExtras = ccArenaExtras,
}

---------------------------------------------------------------------------------------------
-- Lifecycle

function CoralcrestBuilder.Init(reg: Types.Registry)
	registry = reg
	-- Nothing up front: ZoneService.startRun builds each run from its plan.
end

function CoralcrestBuilder.Start()
	local _ = registry
end

---------------------------------------------------------------------------------------------
-- Public API

function CoralcrestBuilder.build(
	plan: Types.ZoneRunPlan,
	slot: number,
	liveRoomId: (planId: string) -> string,
	opts: Glimmerwood.BuildOpts?
): Model
	return Kit.buildRun(plan, slot, liveRoomId, CORALCREST, opts)
end

function CoralcrestBuilder.destroy(slot: number)
	Glimmerwood.destroy(slot)
end

function CoralcrestBuilder.setDoorOpen(slot: number, liveRoomId: string, open: boolean)
	Glimmerwood.setDoorOpen(slot, liveRoomId, open)
end

function CoralcrestBuilder.isDoorOpen(slot: number, liveRoomId: string): boolean
	return Glimmerwood.isDoorOpen(slot, liveRoomId)
end

function CoralcrestBuilder.setPortalsOpen(slot: number, open: boolean)
	Glimmerwood.setPortalsOpen(slot, open)
end

function CoralcrestBuilder.getPortal(slot: number, portalId: string): BasePart?
	return Glimmerwood.getPortal(slot, portalId)
end

function CoralcrestBuilder.getBonusObjects(slot: number): { BasePart }
	return Glimmerwood.getBonusObjects(slot)
end

function CoralcrestBuilder.removeBonusObject(part: BasePart)
	Glimmerwood.removeBonusObject(part)
end

function CoralcrestBuilder.getFountains(slot: number): { { x: number, z: number, roomId: string } }
	return Glimmerwood.getFountains(slot)
end

function CoralcrestBuilder.getStartPoint(slot: number): (number, number)
	return Glimmerwood.getStartPoint(slot)
end

function CoralcrestBuilder.getSpawnCFrame(x: number, z: number): CFrame
	return Glimmerwood.getSpawnCFrame(x, z)
end

local function copyCircles(slot: number, key: string): { { number } }
	local rec = Kit.slotRecord(slot)
	local list = if rec then rec.extras[key] else nil
	if type(list) ~= "table" then
		return {}
	end
	local out = {}
	for i, c in list do
		out[i] = { c[1], c[2], c[3] }
	end
	return out
end

function CoralcrestBuilder.getTidePools(slot: number): { { number } }
	return copyCircles(slot, "pools")
end

function CoralcrestBuilder.getSandbars(slot: number): { { number } }
	return copyCircles(slot, "sandbars")
end

-- The Queen's tide (visual only): the water slab shows while the tide is in.
function CoralcrestBuilder.setFlooded(slot: number, flooded: boolean)
	local rec = Kit.slotRecord(slot)
	local flood = if rec then rec.extras.flood else nil
	if typeof(flood) == "Instance" and flood:IsA("BasePart") then
		flood.Transparency = if flooded then 0.35 else 1
	end
end

CoralcrestBuilder.StartPadDepth = Glimmerwood.StartPadDepth

return CoralcrestBuilder
