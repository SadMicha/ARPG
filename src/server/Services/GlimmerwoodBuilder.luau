--!strict
-- Glimmerwood biome kit (docs/tech/ARCHITECTURE.md §5.12; 04 §3; 06 §2.3, §3, §5.2).
-- Builds ONE zone run from a Types.ZoneRunPlan (Logic/RoomPlan) out of Parts and WedgeParts: a
-- glowing mushroom forest at golden hour. Emerald canopies, Lantern Gold mushroom lanterns, bark
-- trunks, lilac caps; never cyan, never full green, so heals, your skills and Rare loot stay the
-- loudest things on screen.
--
-- Workspace.World.Run_<slot>
--   <liveRoomId>  Model (Atomic)       floor, entry corridor, soft walls, props, RoomBounds,
--                                      SpawnPoint, bonus objects, arena rocks, Healing Fountains
--   Persistent    Folder               exit doors and the two end portals (Persistent models), so
--                                      they exist on the client before the hero walks up
--   Underlay      Part                 dark forest floor under the whole run
--
-- The run is cloned per run: build() makes a fresh copy from the plan, destroy() removes it.
-- Building is synchronous and cheap (≤ 5 rooms × a few dozen Parts); everything is assembled
-- detached and parented once, so it replicates as one burst.
--
-- Run doors use the v1 slab attributes (ClosedCFrame / OpenCFrame / Open), so DoorController
-- animates them unchanged. Room layout numbers come from Config/Glimmerwood; the numbers at the
-- top of this file are art direction (sizes of props and fixtures), not tuning.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Palette = require(Shared.Config.Palette)
local Enemies = require(Shared.Config.Enemies)
local RoomPlan = require(Shared.Logic.RoomPlan)
local Color = require(Shared.Util.Color)

local GW = Palette.Glimmerwood
local Run = Glimmerwood.Run
local Bonus = Glimmerwood.Bonus
local Arena = Glimmerwood.Arena

-- Colors the Palette does not list (reported as a contract gap). Low saturation on purpose.
local HEX_STONE = "#8FA3A8" -- blue-grey forest stone
local HEX_STONE_DARK = "#6A7F86"
local HEX_STEM = "#E9DFC8" -- mushroom stems: pale cream
local HEX_WATER = "#4F8C9A" -- pond water: deep teal-grey, never cyan
local HEX_LILY = "#3E8A63"
local HEX_CRYSTAL = Palette.PrismCrystal -- smash crystals and Thornhorn's rocks: ice-white
local HEX_CHEST = "#8A6440"

-- Geometry (art direction).
local FLOOR_THICKNESS = 4
local WALL_HEIGHT = 14 -- invisible soft walls
local WALL_THICKNESS = 2
local BOUNDS_HEIGHT = 200
local DOOR_HEIGHT = 10
local SPAWN_ROOT_Y = 3.5
local UNDERLAY_TOP_Y = -0.3 -- forest floor outside the rooms, just under the floors (no z-fighting)
local UNDERLAY_MARGIN = 60
local SHADOW_MIN_SIZE = 2
local MAX_LIGHTS_PER_ROOM = 8 -- 06 §5.2: ≤ 8 mushroom lanterns per room
local RIM_TREE_STEP = 9 -- background trees around each room, outside the walls
local TRAIL_STONE_EVERY = 2 -- one flat stepping stone per N golden-trail points
-- The start clearing in front of room 1: the party lands here next to the Healing Fountain.
local START_PAD_DEPTH = 20
local START_PAD_WIDTH = 30 -- at most; narrowed so the clearing never pokes past room 1's side walls
local START_FOUNTAIN_INSET = 6 -- fountain centre this far in from the clearing's side edge
local START_FOUNTAIN_Z = 11 -- from the run origin Z (room 1's north edge)
local START_SPAWN_SIDE = 4 -- the party lands this far on the other side of the entrance line
local START_SPAWN_Z = 7
local FOUNTAIN_BASIN = 11 -- diameter; the heal itself uses Combat.Fountain.radius (ZoneService)
local CRYSTAL_ROCK_SIZE = 5
local PORTAL_WIDTH = 7

local GlimmerwoodBuilder = {}

type DoorRec = { model: Model, slab: BasePart, closedCF: CFrame, openCF: CFrame, open: boolean }

type PortalRec = {
	model: Model,
	gate: BasePart,
	light: PointLight,
	parts: { [BasePart]: number }, -- part -> visible transparency
	open: boolean,
}

type SlotRec = {
	slot: number,
	model: Model,
	persistent: Folder,
	doors: { [string]: DoorRec }, -- liveRoomId -> its exit door
	portals: { [string]: PortalRec }, -- "hub" | "next"
	hasNext: boolean,
	rocks: { { number } },
	bonus: { BasePart },
	fountains: { { x: number, z: number, roomId: string } },
	startX: number,
	startZ: number,
}

local registry: Types.Registry
local slots: { [number]: SlotRec } = {}

local function hex(h: string): Color3
	return Color.fromHex(h)
end

---------------------------------------------------------------------------------------------
-- Part helpers. Default = decor: anchored, no collision/query/touch, so props never snag a hero or
-- eat clicks; floors, walls and blockers opt in with solid().

local function configure(p: BasePart, parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3)
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = math.max(size.X, size.Y, size.Z) >= SHADOW_MIN_SIZE
	p.Parent = parent
end

local function block(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	configure(p, parent, name, size, cf, color)
	return p
end

local function wedge(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): WedgePart
	local p = Instance.new("WedgePart")
	configure(p, parent, name, size, cf, color)
	return p
end

-- Upright cylinder (Roblox cylinders run along X, so roll them onto Y).
local function cylinder(parent: Instance, name: string, d: number, h: number, pos: Vector3, color: Color3): Part
	local p = block(parent, name, Vector3.new(h, d, d), CFrame.new(pos) * CFrame.Angles(0, 0, math.pi / 2), color)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function ball(parent: Instance, name: string, size: Vector3, pos: Vector3, color: Color3): Part
	local p = block(parent, name, size, CFrame.new(pos), color)
	p.Shape = Enum.PartType.Ball
	return p
end

local function solid(p: BasePart): BasePart
	p.CanCollide = true
	p.CanQuery = true
	return p
end

local function neon(p: BasePart): BasePart
	p.Material = Enum.Material.Neon
	p.CastShadow = false
	return p
end

local function tag(inst: Instance, tagName: string)
	CollectionService:AddTag(inst, tagName)
end

local function newModel(parent: Instance, name: string, mode: Enum.ModelStreamingMode): Model
	local m = Instance.new("Model")
	m.Name = name
	m.ModelStreamingMode = mode
	m.Parent = parent
	return m
end

local function pointLight(parent: BasePart, colorHex: string, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = hex(colorHex)
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false -- only the sun casts shadows (06 §5.2)
	light.Parent = parent
	return light
end

---------------------------------------------------------------------------------------------
-- Per-room build context: a seeded Random (same seed = same diorama on every server) and the
-- room's light budget.

type Ctx = {
	rng: Random,
	lights: number,
	slot: SlotRec,
}

local function tilt(ctx: Ctx): CFrame
	-- Environment pieces lean 3-5° so the diorama reads hand-made (06 §3.1).
	local function deg(): number
		return math.rad(ctx.rng:NextNumber(3, 5)) * (if ctx.rng:NextNumber() < 0.5 then -1 else 1)
	end
	return CFrame.Angles(deg(), ctx.rng:NextNumber(0, math.pi * 2), deg())
end

local function takeLight(ctx: Ctx): boolean
	if ctx.lights >= MAX_LIGHTS_PER_ROOM then
		return false
	end
	ctx.lights += 1
	return true
end

---------------------------------------------------------------------------------------------
-- Biome kit: props. Every prop sits on the Y = 0 floor; blockers collide with their footprint only.

-- Round emerald tree: bark trunk + 2-3 stacked canopy blobs. `solidBody` = blocks heroes.
local function tree(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	footprint: number,
	height: number,
	solidBody: boolean
)
	local trunkH = height * 0.55
	local trunk = cylinder(parent, "Trunk", footprint, trunkH, Vector3.new(x, trunkH / 2, z), hex(GW.Bark))
	if solidBody then
		solid(trunk)
	end
	-- Roots: three little wedges flare the base out.
	for i = 1, 3 do
		local a = i / 3 * math.pi * 2 + ctx.rng:NextNumber(0, 1)
		wedge(
			parent,
			"Root",
			Vector3.new(footprint * 0.4, footprint * 0.5, footprint * 0.6),
			CFrame.new(x + math.cos(a) * footprint * 0.55, footprint * 0.25, z + math.sin(a) * footprint * 0.55)
				* CFrame.Angles(0, -a - math.pi / 2, 0),
			Color.darken(hex(GW.Bark), 0.1)
		)
	end
	local canopy = footprint * 2.6
	for i = 0, 2 do
		local s = canopy * (1 - i * 0.22)
		local blob = ball(
			parent,
			"Canopy",
			Vector3.new(s, s * 0.7, s),
			Vector3.new(
				x + ctx.rng:NextNumber(-0.6, 0.6),
				trunkH + s * 0.25 + i * canopy * 0.28,
				z + ctx.rng:NextNumber(-0.6, 0.6)
			),
			if i == 1 then Color.darken(hex(GW.Dominant), 0.12) else hex(GW.Dominant)
		)
		tag(blob, Protocol.Tag.Occluder)
	end
	tag(trunk, Protocol.Tag.Occluder)
end

-- Glowing mushroom: cream stem, lilac cap, a Lantern Gold glow under the cap (≤ 8 lights/room).
local function mushroom(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	footprint: number,
	height: number,
	solidBody: boolean
)
	local stemH = height * 0.7
	local stem = cylinder(parent, "Stem", footprint * 0.45, stemH, Vector3.new(x, stemH / 2, z), hex(HEX_STEM))
	if solidBody then
		-- The cap overhangs; the blocker is the stem footprint widened to the authored size.
		local blocker = block(
			parent,
			"Blocker",
			Vector3.new(footprint, height, footprint),
			CFrame.new(x, height / 2, z),
			hex(HEX_STEM)
		)
		blocker.Transparency = 1
		blocker.CastShadow = false
		solid(blocker)
	end
	local capSize = footprint * 1.5
	local cap = ball(
		parent,
		"Cap",
		Vector3.new(capSize, capSize * 0.55, capSize),
		Vector3.new(x, stemH + capSize * 0.12, z),
		hex(GW.MushroomCap)
	)
	for i = 1, 3 do
		local a = i * 2.1
		local dot = ball(
			parent,
			"CapSpot",
			Vector3.new(capSize * 0.18, capSize * 0.1, capSize * 0.18),
			Vector3.new(x + math.cos(a) * capSize * 0.28, stemH + capSize * 0.34, z + math.sin(a) * capSize * 0.28),
			hex(HEX_STEM)
		)
		dot.CastShadow = false
	end
	local gills = cylinder(parent, "Glow", capSize * 0.8, 0.2, Vector3.new(x, stemH - 0.05, z), hex(GW.Accent))
	gills.CastShadow = false
	if takeLight(ctx) then
		pointLight(gills, GW.Accent, 12, 0.9)
	end
	if height >= 4 then
		tag(cap, Protocol.Tag.Occluder)
	end
	local _ = stem
end

-- Mossy boulder: a stack of tilted blue-grey blocks with a moss cap.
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
		CFrame.new(x, h / 2, z) * CFrame.Angles(0, ctx.rng:NextNumber(-0.2, 0.2), 0),
		hex(HEX_STONE)
	)
	if solidBody then
		solid(core)
	end
	wedge(
		parent,
		"RockChip",
		Vector3.new(sx * 0.6, h * 0.7, sz * 0.5),
		CFrame.new(x + sx * 0.25, h * 0.35, z - sz * 0.3) * tilt(ctx),
		hex(HEX_STONE_DARK)
	)
	local moss =
		block(parent, "Moss", Vector3.new(sx * 0.85, 0.4, sz * 0.85), CFrame.new(x, h + 0.15, z), hex(GW.Ground))
	moss.CastShadow = false
end

-- Fallen log along its longer axis, with a lilac mushroom tuft.
local function log(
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
		"Log",
		Vector3.new(length, d, d),
		CFrame.new(x, d / 2, z) * CFrame.Angles(0, yaw, 0),
		hex(GW.Bark)
	)
	body.Shape = Enum.PartType.Cylinder
	if solidBody then
		-- A box blocker matches the authored footprint exactly (the cylinder rolls at the ends).
		local blocker = block(parent, "Blocker", Vector3.new(sx, h, sz), CFrame.new(x, h / 2, z), hex(GW.Bark))
		blocker.Transparency = 1
		blocker.CastShadow = false
		solid(blocker)
	end
	for _, s in { -1, 1 } do
		local ring = cylinder(parent, "LogEnd", d * 0.8, 0.2, Vector3.zero, hex(HEX_STEM))
		ring.CFrame = CFrame.new(x, d / 2, z) * CFrame.Angles(0, yaw, 0) * CFrame.new(s * (length / 2 + 0.05), 0, 0)
		ring.CastShadow = false
	end
	local tuftOffset = ctx.rng:NextNumber(-length * 0.3, length * 0.3)
	local tuftPos = (CFrame.new(x, d, z) * CFrame.Angles(0, yaw, 0) * CFrame.new(tuftOffset, 0.3, 0)).Position
	ball(parent, "Tuft", Vector3.new(1.4, 0.7, 1.4), tuftPos, hex(GW.MushroomCap)).CastShadow = false
end

-- Flat pond: walkable (no blocker), lily pads on top.
local function pond(ctx: Ctx, parent: Instance, x: number, z: number, sx: number, sz: number)
	local d = math.min(sx, sz)
	local rim = cylinder(parent, "PondRim", d + 1.2, 0.3, Vector3.new(x, 0.1, z), Color.darken(hex(GW.Ground), 0.15))
	rim.CastShadow = false
	local water = cylinder(parent, "Pond", d, 0.34, Vector3.new(x, 0.13, z), hex(HEX_WATER))
	water.Transparency = 0.1
	water.CastShadow = false
	for i = 1, 4 do
		local a = i * 1.6 + ctx.rng:NextNumber(0, 0.5)
		local r = d * 0.3
		local pad = cylinder(
			parent,
			"LilyPad",
			1.6,
			0.12,
			Vector3.new(x + math.cos(a) * r, 0.33, z + math.sin(a) * r),
			hex(HEX_LILY)
		)
		pad.CastShadow = false
	end
end

local function stump(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	sx: number,
	sz: number,
	h: number,
	solidBody: boolean
)
	local d = math.min(sx, sz)
	local body = cylinder(parent, "Stump", d, h, Vector3.new(x, h / 2, z), hex(GW.Bark))
	if solidBody then
		solid(body)
	end
	local top = cylinder(parent, "StumpTop", d * 0.85, 0.15, Vector3.new(x, h + 0.05, z), hex(HEX_STEM))
	top.CastShadow = false
	ball(parent, "StumpShroom", Vector3.new(1, 0.5, 1), Vector3.new(x + d * 0.3, h + 0.3, z), hex(GW.MushroomCap)).CastShadow =
		false
	local _ = ctx
end

-- One authored prop (Config/Glimmerwood.Layouts[*].props) in world space.
local function buildProp(ctx: Ctx, parent: Instance, prop: any, x: number, z: number)
	local kind = prop.kind
	if kind == "tree" then
		tree(ctx, parent, x, z, math.min(prop.sizeX, prop.sizeZ), prop.height, true)
	elseif kind == "mushroom" then
		mushroom(ctx, parent, x, z, math.min(prop.sizeX, prop.sizeZ), prop.height, true)
	elseif kind == "rock" then
		rock(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	elseif kind == "log" then
		log(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	elseif kind == "pond" then
		pond(ctx, parent, x, z, prop.sizeX, prop.sizeZ)
	elseif kind == "stump" then
		stump(ctx, parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	else
		warn("[GlimmerwoodBuilder] unknown prop kind:", kind)
	end
end

---------------------------------------------------------------------------------------------
-- Room shell

local function softWall(parent: Instance, size: Vector3, pos: Vector3)
	local w = block(parent, "SoftWall", size, CFrame.new(pos), hex(HEX_STONE))
	w.Transparency = 1
	w.CanCollide = true
	w.CastShadow = false
end

-- Walls around a box with optional openings on the north (+Z) and south (-Z) edges at world X.
type Opening = { x: number, width: number }

local function edgeWalls(
	parent: Instance,
	cx: number,
	cz: number,
	sx: number,
	sz: number,
	north: Opening?,
	south: Opening?
)
	local y = WALL_HEIGHT / 2
	local t = WALL_THICKNESS
	softWall(parent, Vector3.new(t, WALL_HEIGHT, sz + 2 * t), Vector3.new(cx + sx / 2 + t / 2, y, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, sz + 2 * t), Vector3.new(cx - sx / 2 - t / 2, y, cz))
	local left, right = cx - sx / 2 - t, cx + sx / 2 + t
	for _, side in { "north", "south" } do
		local z = if side == "north" then cz + sz / 2 + t / 2 else cz - sz / 2 - t / 2
		local opening = if side == "north" then north else south
		if opening == nil then
			softWall(parent, Vector3.new(right - left, WALL_HEIGHT, t), Vector3.new(cx, y, z))
		else
			local a, b = opening.x - opening.width / 2, opening.x + opening.width / 2
			if a - left > 0.05 then
				softWall(parent, Vector3.new(a - left, WALL_HEIGHT, t), Vector3.new((left + a) / 2, y, z))
			end
			if right - b > 0.05 then
				softWall(parent, Vector3.new(right - b, WALL_HEIGHT, t), Vector3.new((b + right) / 2, y, z))
			end
		end
	end
end

local function floorSlab(parent: Instance, name: string, cx: number, cz: number, sx: number, sz: number, color: Color3)
	solid(block(parent, name, Vector3.new(sx, FLOOR_THICKNESS, sz), CFrame.new(cx, -FLOOR_THICKNESS / 2, cz), color))
	-- A darker lip below the floor edge gives the bevelled-toy look without extra geometry.
	local lip = block(
		parent,
		name .. "Lip",
		Vector3.new(sx + 1.5, FLOOR_THICKNESS, sz + 1.5),
		CFrame.new(cx, -FLOOR_THICKNESS / 2 - 0.9, cz),
		Color.darken(color, 0.18)
	)
	lip.CastShadow = false
end

-- Flat moss patches: variety on the floor without changing how it walks.
local function mossPatches(ctx: Ctx, parent: Instance, cx: number, cz: number, sx: number, sz: number, count: number)
	for _ = 1, count do
		local w = ctx.rng:NextNumber(4, 9)
		local d = ctx.rng:NextNumber(4, 9)
		local x = cx + ctx.rng:NextNumber(-sx / 2 + w / 2, sx / 2 - w / 2)
		local z = cz + ctx.rng:NextNumber(-sz / 2 + d / 2, sz / 2 - d / 2)
		local patch = block(
			parent,
			"MossPatch",
			Vector3.new(w, 0.1, d),
			CFrame.new(x, 0.02, z) * CFrame.Angles(0, ctx.rng:NextNumber(0, math.pi), 0),
			if ctx.rng:NextNumber() < 0.5
				then Color.darken(hex(GW.Ground), 0.08)
				else hex(GW.Ground):Lerp(hex(GW.Dominant), 0.2)
		)
		patch.CastShadow = false
	end
end

-- Background forest outside the walls (non-colliding; the soft walls keep heroes in).
local function rimForest(
	ctx: Ctx,
	parent: Instance,
	cx: number,
	cz: number,
	sx: number,
	sz: number,
	north: Opening?,
	south: Opening?
)
	local function skip(x: number, opening: Opening?): boolean
		return opening ~= nil and math.abs(x - opening.x) < opening.width / 2 + 5
	end
	local function plant(x: number, z: number)
		local roll = ctx.rng:NextNumber()
		if roll < 0.65 then
			tree(ctx, parent, x, z, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(10, 16), false)
		elseif roll < 0.85 then
			mushroom(ctx, parent, x, z, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(4, 7), false)
		else
			rock(ctx, parent, x, z, ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(2, 4), false)
		end
	end
	local offset = 6
	local x = cx - sx / 2
	while x <= cx + sx / 2 do
		if not skip(x, north) then
			plant(x + ctx.rng:NextNumber(-2, 2), cz + sz / 2 + offset + ctx.rng:NextNumber(0, 3))
		end
		if not skip(x, south) then
			plant(x + ctx.rng:NextNumber(-2, 2), cz - sz / 2 - offset - ctx.rng:NextNumber(0, 3))
		end
		x += RIM_TREE_STEP
	end
	local z = cz - sz / 2 + RIM_TREE_STEP / 2
	while z <= cz + sz / 2 do
		plant(cx + sx / 2 + offset + ctx.rng:NextNumber(0, 3), z)
		plant(cx - sx / 2 - offset - ctx.rng:NextNumber(0, 3), z)
		z += RIM_TREE_STEP
	end
end

local function roomBounds(parent: Instance, roomId: string, cx: number, cz: number, sx: number, sz: number)
	local b = block(
		parent,
		"RoomBounds",
		Vector3.new(sx, BOUNDS_HEIGHT, sz),
		CFrame.new(cx, BOUNDS_HEIGHT / 2 - 10, cz),
		hex(HEX_STONE)
	)
	b.Transparency = 1
	b.CastShadow = false
	b:SetAttribute(Protocol.Attr.RoomId, roomId)
	tag(b, Protocol.Tag.RoomBounds)
end

local function spawnPoint(parent: Instance, roomId: string, spawnId: string, x: number, z: number)
	local p = block(parent, "SpawnPoint_" .. spawnId, Vector3.new(2, 0.2, 2), CFrame.new(x, 0.1, z), hex(HEX_STONE))
	p.Transparency = 1
	p.CastShadow = false
	p:SetAttribute(Protocol.Attr.RoomId, roomId)
	p:SetAttribute(Protocol.Attr.SpawnId, spawnId)
	tag(p, Protocol.Tag.SpawnPoint)
end

-- Straight path along -Z between two rooms, with walls and a lantern post on each side.
local function corridor(ctx: Ctx, parent: Instance, x: number, zTop: number, zBottom: number)
	local len = zTop - zBottom
	if len <= 0 then
		return
	end
	local cz = (zTop + zBottom) / 2
	local width = Run.corridorWidth
	floorSlab(parent, "Path", x, cz, width, len, Color.darken(hex(GW.Ground), 0.06))
	local t = WALL_THICKNESS
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x + width / 2 + t / 2, WALL_HEIGHT / 2, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x - width / 2 - t / 2, WALL_HEIGHT / 2, cz))
	-- Bushes line the path so it reads as a forest trail, not a bridge.
	for _, s in { -1, 1 } do
		for k = 0, 1 do
			local bz = zTop - len * (0.25 + k * 0.5)
			ball(
				parent,
				"Bush",
				Vector3.new(3.2, 2.2, 3.6),
				Vector3.new(x + s * (width / 2 + 1.8), 0.9, bz),
				if k == 0 then hex(GW.Dominant) else Color.darken(hex(GW.Dominant), 0.1)
			)
		end
	end
	mushroom(ctx, parent, x + width / 2 + 3.5, cz, 2.4, 3.2, false)
end

-- Flat stepping stones along the golden trail: a quiet world-space hint under the client's
-- bright trail dots (VFXController.showTrail).
local function trailStones(parent: Instance, trail: { number })
	local n = #trail // 2
	for i = 2, n - 1, TRAIL_STONE_EVERY do
		local x, z = trail[i * 2 - 1], trail[i * 2]
		local stone = cylinder(
			parent,
			"TrailStone",
			1.6,
			0.12,
			Vector3.new(x, 0.06, z),
			hex(GW.Ground):Lerp(hex(Palette.GoldenTrail), 0.35)
		)
		stone.CastShadow = false
	end
end

---------------------------------------------------------------------------------------------
-- Fixtures: Healing Fountain, doors, portals, bonus objects, crystal rocks

local function buildFountain(ctx: Ctx, parent: Instance, roomId: string, x: number, z: number)
	local m = Instance.new("Model")
	m.Name = "HealingFountain"
	m.Parent = parent
	-- Walk-in basin: the heal triggers inside Combat.Fountain.radius, so only the column collides.
	local basin = cylinder(m, "Basin", FOUNTAIN_BASIN, 0.8, Vector3.new(x, 0.4, z), hex(HEX_STONE))
	local water = cylinder(m, "Water", FOUNTAIN_BASIN - 1.6, 0.85, Vector3.new(x, 0.45, z), hex(HEX_WATER))
	water.Transparency = 0.15
	neon(cylinder(m, "HealRing", FOUNTAIN_BASIN + 0.4, 0.2, Vector3.new(x, 0.85, z), hex(Palette.MintGreen))).Transparency =
		0.35
	solid(cylinder(m, "Column", 1.6, 4, Vector3.new(x, 2, z), hex(HEX_STONE_DARK)))
	-- A mushroom cap crowns the column: the biome's fountain, same gameplay read as the prologue's.
	ball(m, "Crown", Vector3.new(4.4, 1.8, 4.4), Vector3.new(x, 4.6, z), hex(GW.MushroomCap))
	local top = cylinder(m, "BowlWater", 3, 0.4, Vector3.new(x, 4.05, z), hex(HEX_WATER))
	top.Transparency = 0.15
	if takeLight(ctx) then
		pointLight(top, Palette.MintGreen, 12, 0.8)
	end
	local id = Protocol.InteractId.Fountain .. "_" .. roomId
	basin:SetAttribute(Protocol.Attr.InteractId, id)
	basin:SetAttribute(Protocol.Attr.RoomId, roomId)
	tag(basin, Protocol.Tag.Interactable)
	table.insert(ctx.slot.fountains, { x = x, z = z, roomId = roomId })
end

-- Details on a door slab are welded to it, so moving the slab carries them along.
local function rideOnSlab(slab: BasePart, part: BasePart)
	part.Anchored = false
	part.Massless = true
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = slab
	weld.Part1 = part
	weld.Parent = part
end

local function buildDoor(slot: SlotRec, liveRoomId: string, x: number, z: number)
	local doorId = liveRoomId .. ":exit"
	local w = Run.doorWidth
	local m = newModel(slot.persistent, "Door_" .. doorId, Enum.ModelStreamingMode.Persistent)
	m:SetAttribute(Protocol.Attr.DoorId, doorId)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute("Open", false)

	-- Two living tree-trunk posts and a bark lintel with a mushroom lantern on top.
	for _, s in { -1, 1 } do
		solid(
			cylinder(
				m,
				"Post",
				2.6,
				DOOR_HEIGHT + 2,
				Vector3.new(x + s * (w / 2 + 1.3), (DOOR_HEIGHT + 2) / 2, z),
				hex(GW.Bark)
			)
		)
		ball(
			m,
			"PostLeaves",
			Vector3.new(4.4, 3, 4.4),
			Vector3.new(x + s * (w / 2 + 1.3), DOOR_HEIGHT + 2.6, z),
			hex(GW.Dominant)
		)
	end
	block(
		m,
		"Lintel",
		Vector3.new(w + 5, 1.6, 2.4),
		CFrame.new(x, DOOR_HEIGHT + 2.6, z),
		Color.darken(hex(GW.Bark), 0.1)
	)
	local lamp = ball(m, "Lantern", Vector3.new(1.6, 1.8, 1.6), Vector3.new(x, DOOR_HEIGHT + 4.1, z), hex(GW.Accent))
	lamp.CastShadow = false
	pointLight(lamp, GW.Accent, 14, 0.8)

	local closedCF = CFrame.new(x, DOOR_HEIGHT / 2, z)
	local openCF = closedCF * CFrame.new(0, -DOOR_HEIGHT - 0.5, 0) -- sinks into the moss: no swing arc
	local slab = solid(block(m, "Slab", Vector3.new(w, DOOR_HEIGHT, 1.2), closedCF, Color.darken(hex(GW.Bark), 0.05)))
	slab:SetAttribute(Protocol.Attr.DoorId, doorId)
	slab:SetAttribute("ClosedCFrame", closedCF)
	slab:SetAttribute("OpenCFrame", openCF)
	slab:SetAttribute("Open", false)
	tag(slab, Protocol.Tag.Door)
	-- Vines and a lilac mushroom emblem facing the hero who walks up from +Z.
	for i = -1, 1 do
		rideOnSlab(
			slab,
			block(
				m,
				"Vine",
				Vector3.new(0.5, DOOR_HEIGHT - 1, 0.3),
				closedCF * CFrame.new(i * w * 0.3, 0, 0.7),
				hex(GW.Dominant)
			)
		)
	end
	local emblem = ball(m, "Emblem", Vector3.new(2.6, 1.4, 0.6), Vector3.zero, hex(GW.MushroomCap))
	emblem.CFrame = closedCF * CFrame.new(0, 1.2, 0.8)
	rideOnSlab(slab, emblem)

	slot.doors[liveRoomId] = { model = m, slab = slab, closedCF = closedCF, openCF = openCF, open = false }
end

local function buildPortal(slot: SlotRec, portalId: string, x: number, z: number, colorHex: string)
	local m = newModel(slot.persistent, "Portal_" .. portalId, Enum.ModelStreamingMode.Persistent)
	m:SetAttribute(Protocol.Attr.PortalId, portalId)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute("Open", false)
	-- The stone ring is always there: it foreshadows "something opens here".
	local base = cylinder(m, "Base", PORTAL_WIDTH + 3, 0.4, Vector3.new(x, 0.2, z), hex(HEX_STONE))
	base.CastShadow = false
	local parts: { [BasePart]: number } = {}
	for _, s in { -1, 1 } do
		parts[cylinder(m, "Pillar", 1.6, 9, Vector3.new(x + s * (PORTAL_WIDTH / 2 + 1), 4.5, z), hex(GW.Bark))] = 0
		parts[ball(
			m,
			"PillarCap",
			Vector3.new(2.8, 1.4, 2.8),
			Vector3.new(x + s * (PORTAL_WIDTH / 2 + 1), 9.4, z),
			hex(GW.MushroomCap)
		)] =
			0
	end
	parts[block(
		m,
		"Arch",
		Vector3.new(PORTAL_WIDTH + 3.5, 1.4, 1.6),
		CFrame.new(x, 9.6, z),
		Color.darken(hex(GW.Bark), 0.1)
	)] =
		0
	local gate = neon(block(m, "Gate", Vector3.new(PORTAL_WIDTH, 8.2, 0.4), CFrame.new(x, 4.9, z), hex(colorHex)))
	parts[gate] = 0.2
	local core = neon(
		block(m, "GateCore", Vector3.new(PORTAL_WIDTH * 0.55, 5, 0.5), CFrame.new(x, 4.9, z), hex(Palette.SkillWhite))
	)
	parts[core] = 0.35
	gate:SetAttribute(Protocol.Attr.PortalId, portalId)
	gate:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	tag(gate, Protocol.Tag.Portal)
	local light = pointLight(gate, colorHex, 18, 2)
	light.Enabled = false
	for p in parts do
		p.Transparency = 1
	end
	slot.portals[portalId] = { model = m, gate = gate, light = light, parts = parts, open = false }
end

local function bonusObject(part: BasePart, kind: string, slot: SlotRec)
	part:SetAttribute(Protocol.Attr.BonusKind, kind)
	part:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	tag(part, Protocol.Tag.BonusObject)
	table.insert(slot.bonus, part)
end

local function buildChest(ctx: Ctx, parent: Instance, x: number, z: number)
	local body = solid(block(parent, "Chest", Vector3.new(4, 2.4, 2.8), CFrame.new(x, 1.2, z), hex(HEX_CHEST)))
	-- Lid and bands welded to the body so removeBonusObject takes the whole chest.
	local lid =
		wedge(parent, "ChestLid", Vector3.new(4.2, 1, 2.9), CFrame.new(x, 2.9, z), Color.darken(hex(HEX_CHEST), 0.1))
	lid.Parent = body
	for _, s in { -1, 1 } do
		local band = block(body, "ChestBand", Vector3.new(0.4, 3.4, 3), CFrame.new(x + s * 1.3, 1.7, z), hex(GW.Accent))
		band.CastShadow = false
	end
	local lock = block(body, "ChestLock", Vector3.new(0.8, 0.8, 0.3), CFrame.new(x, 1.9, z - 1.5), hex(GW.Accent))
	lock.CastShadow = false
	if takeLight(ctx) then
		pointLight(lock, GW.Accent, 10, 0.7)
	end
	bonusObject(body, Protocol.BonusKind.Treasure, ctx.slot)
end

local function buildSmashCrystal(ctx: Ctx, parent: Instance, index: number, x: number, z: number)
	local core = solid(
		wedge(
			parent,
			"SmashCrystal",
			Vector3.new(2.4, 5, 2.4),
			CFrame.new(x, 2.5, z) * CFrame.Angles(0, index * 1.3, 0),
			hex(HEX_CRYSTAL)
		)
	)
	for i = 1, 2 do
		local shard = wedge(
			core,
			"Shard",
			Vector3.new(1.2, 3 - i * 0.6, 1.2),
			CFrame.new(x + (i * 2 - 3) * 1.4, (3 - i * 0.6) / 2, z + 0.6)
				* CFrame.Angles(0, i * 2, math.rad((i * 2 - 3) * 14)),
			Color.darken(hex(HEX_CRYSTAL), 0.12)
		)
		shard.CastShadow = false
	end
	core:SetAttribute("CrystalIndex", index)
	if takeLight(ctx) then
		pointLight(core, HEX_CRYSTAL, 10, 0.6)
	end
	bonusObject(core, Protocol.BonusKind.CrystalSmash, ctx.slot)
end

local function buildLanternCircle(ctx: Ctx, parent: Instance, x: number, z: number, radius: number)
	-- Gold ground ring = "stand here" (ground circles are never loot; red is never used here).
	local ring = cylinder(parent, "GuardCircle", radius * 2, 0.15, Vector3.new(x, 0.08, z), hex(GW.Accent))
	ring.Transparency = 0.45
	ring.CastShadow = false
	local inner = cylinder(ring, "GuardInner", radius * 2 - 1.2, 0.17, Vector3.new(x, 0.09, z), hex(GW.Ground))
	inner.CastShadow = false
	-- The lantern on a short post: non-colliding so a hero can stand right on the centre.
	block(ring, "LanternPost", Vector3.new(0.6, 4, 0.6), CFrame.new(x, 2, z), hex(GW.Bark))
	local lamp = ball(ring, "Lantern", Vector3.new(1.6, 1.9, 1.6), Vector3.new(x, 4.6, z), hex(GW.Accent))
	lamp.CastShadow = false
	if takeLight(ctx) then
		pointLight(lamp, GW.Accent, 16, 1)
	end
	bonusObject(ring, Protocol.BonusKind.LanternGuard, ctx.slot)
end

local function buildCrystalRock(ctx: Ctx, parent: Instance, index: number, x: number, z: number)
	-- Low (never hides a telegraph) and solid: Old Thornhorn crashes into it.
	local s = CRYSTAL_ROCK_SIZE
	local base = solid(
		block(
			parent,
			"CrystalRock",
			Vector3.new(s, 2, s),
			CFrame.new(x, 1, z) * CFrame.Angles(0, index, 0),
			hex(HEX_STONE_DARK)
		)
	)
	base:SetAttribute(Protocol.Attr.RockIndex, index)
	tag(base, Protocol.Tag.CrystalRock)
	for i = 1, 3 do
		local h = 2.2 + i * 0.5
		local shard = wedge(
			parent,
			"RockCrystal",
			Vector3.new(1.3, h, 1.5),
			CFrame.new(x + (i - 2) * 1.2, 2 + h / 2 - 0.3, z + ((i % 2) - 0.5) * 1.2)
				* CFrame.Angles(0, i * 1.9, math.rad((i - 2) * 12)),
			if i == 2 then Color.darken(hex(HEX_CRYSTAL), 0.1) else hex(HEX_CRYSTAL)
		)
		shard.CastShadow = false
	end
	table.insert(ctx.slot.rocks, { x, z })
end

---------------------------------------------------------------------------------------------
-- Rooms

local function layoutById(id: string): any
	for _, layout in Glimmerwood.Layouts do
		if layout.id == id then
			return layout
		end
	end
	return nil
end

-- RoomBounds covers the floor plus its entry corridor (and the start clearing for room 1), so a
-- hero walking in from the previous door is already "in" the room (§4, AntiCheat room bounds).
local function boundsFor(room: Types.RoomPlan, extraTop: number): (number, number, number, number)
	local top = room.cz + room.sizeZ / 2 + extraTop
	local bottom = room.cz - room.sizeZ / 2
	return room.cx, (top + bottom) / 2, room.sizeX, top - bottom
end

local function buildRoom(slot: SlotRec, plan: Types.ZoneRunPlan, index: number, liveRoomId: string, parent: Instance)
	local room = plan.rooms[index]
	local prev = plan.rooms[index - 1]
	local ctx: Ctx = { rng = Random.new(plan.seed * 31 + index * 977 + slot.slot), lights = 0, slot = slot }
	local m = newModel(parent, liveRoomId, Enum.ModelStreamingMode.Atomic)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute(Protocol.Attr.RoomId, liveRoomId)

	local cx, cz, sx, sz = room.cx, room.cz, room.sizeX, room.sizeZ
	local isArena = room.kind == "arena"
	local ground = hex(GW.Ground)
	if isArena then
		-- The arena's floor shifts toward the shadow tint: the mood changes before the big fight.
		ground = hex(GW.Ground):Lerp(hex(GW.Shadow), 0.18)
	elseif room.kind == "bonus" then
		ground = hex(GW.Ground):Lerp(hex(GW.Accent), 0.08)
	end

	floorSlab(m, "Floor", cx, cz, sx, sz, ground)
	mossPatches(ctx, m, cx, cz, sx, sz, if isArena then 4 else 6)

	local padWidth = START_PAD_WIDTH
	if index == 1 then
		local room1Half = math.min(room.entranceX - (cx - sx / 2), (cx + sx / 2) - room.entranceX)
		padWidth = math.max(Run.corridorWidth, math.min(START_PAD_WIDTH, room1Half * 2))
	end
	local north: Opening = { x = room.entranceX, width = if index == 1 then padWidth else Run.corridorWidth }
	local south: Opening? = if isArena then nil else { x = room.exitX, width = Run.doorWidth }
	edgeWalls(m, cx, cz, sx, sz, north, south)
	rimForest(ctx, m, cx, cz, sx, sz, north, south)

	local extraTop: number
	if index == 1 then
		-- The start clearing: the party lands here, next to the first Healing Fountain.
		local padCz = plan.originZ + START_PAD_DEPTH / 2
		floorSlab(m, "StartClearing", room.entranceX, padCz, padWidth, START_PAD_DEPTH, ground)
		edgeWalls(m, room.entranceX, padCz, padWidth, START_PAD_DEPTH, nil, { x = room.entranceX, width = padWidth })
		rimForest(
			ctx,
			m,
			room.entranceX,
			padCz,
			padWidth,
			START_PAD_DEPTH,
			nil,
			{ x = room.entranceX, width = padWidth + 40 }
		)
		-- Fountain on the side that faces the room centre, the landing spot on the other side.
		local side = if cx >= room.entranceX then 1 else -1
		local fx = room.entranceX + side * math.max(0, padWidth / 2 - START_FOUNTAIN_INSET)
		buildFountain(ctx, m, liveRoomId, fx, plan.originZ + START_FOUNTAIN_Z)
		slot.startX = room.entranceX - side * START_SPAWN_SIDE
		slot.startZ = plan.originZ + START_SPAWN_Z
		spawnPoint(m, liveRoomId, "start", slot.startX, slot.startZ)
		extraTop = START_PAD_DEPTH
	else
		local zTop = prev.exitZ
		local zBottom = cz + sz / 2
		corridor(ctx, m, room.entranceX, zTop, zBottom)
		extraTop = zTop - zBottom
	end

	local bx, bz, bsx, bsz = boundsFor(room, extraTop)
	roomBounds(m, liveRoomId, bx, bz, bsx, bsz)
	spawnPoint(m, liveRoomId, "entrance", room.entranceX, room.entranceZ - 2)
	trailStones(m, room.trail)

	if room.kind == "fight" or room.kind == "elite" then
		local layout = layoutById(room.layoutId)
		if layout then
			for _, prop in layout.props do
				buildProp(ctx, m, prop, cx + RoomPlan.mirrorX(prop.x, room.mirror), cz + prop.z)
			end
		end
		if room.kind == "elite" then
			-- Purple is UI-only (Elite nameplates); the elite room says "danger ahead" with a darker
			-- canopy ring and two extra lanterns at the door instead.
			for _, s in { -1, 1 } do
				mushroom(ctx, m, room.exitX + s * (Run.doorWidth / 2 + 4), room.exitZ + 3, 2.6, 3.6, false)
			end
		end
	elseif room.kind == "bonus" then
		local kind = room.bonusKind
		if kind == Protocol.BonusKind.Treasure then
			local c = Bonus.treasure.chest
			buildChest(ctx, m, cx + c[1], cz + c[2])
		elseif kind == Protocol.BonusKind.CrystalSmash then
			for i, c in Bonus.crystalSmash.crystals do
				buildSmashCrystal(ctx, m, i, cx + c[1], cz + c[2])
			end
		elseif kind == Protocol.BonusKind.LanternGuard then
			local cfg = Bonus.lanternGuard
			buildLanternCircle(ctx, m, cx + cfg.circle[1], cz + cfg.circle[2], cfg.radius)
			for _, p in cfg.spawnPoints do
				-- Little burrow mounds show where the beetles come from.
				ball(
					m,
					"Burrow",
					Vector3.new(4, 1.2, 4),
					Vector3.new(cx + p[1], 0.2, cz + p[2]),
					Color.darken(hex(GW.Bark), 0.2)
				).CastShadow =
					false
			end
		end
		-- Corner mushrooms make the bonus room glow warmer than a fight room.
		for _, corner in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
			mushroom(ctx, m, cx + corner[1] * (sx / 2 - 4), cz + corner[2] * (sz / 2 - 4), 3, 4.5, false)
		end
	elseif isArena then
		local zone = (Glimmerwood.Zones :: any)[plan.zoneId]
		local bossKey = if zone then zone.boss else ""
		local bossDef = (Enemies :: any)[bossKey]
		buildFountain(ctx, m, liveRoomId, cx + Arena.fountain[1], cz + Arena.fountain[2])
		spawnPoint(m, liveRoomId, "boss", cx + Arena.bossSpawn[1], cz + Arena.bossSpawn[2])
		-- Loot fountain spot: a flat mossy dais (no blocker; the loot sprays from here).
		local lf = Arena.lootFountain
		local dais = cylinder(m, "LootDais", 7, 0.25, Vector3.new(cx + lf[1], 0.12, cz + lf[2]), hex(HEX_STONE))
		dais.CastShadow = false
		if bossDef and bossDef.boss then
			for i, r in Arena.crystalRocks do
				buildCrystalRock(ctx, m, i, cx + r[1], cz + r[2])
			end
		end
		-- The re-dress: a ring of giant mushrooms (mini-bosses) or antler-like dead trees (Thornhorn)
		-- outside the flat, pillar-free floor (01 §13).
		local ringR = math.min(sx, sz) / 2 + 7
		for i = 1, 12 do
			local a = i / 12 * math.pi * 2
			local x, z = cx + math.cos(a) * ringR, cz + math.sin(a) * ringR
			if math.abs(x - room.entranceX) < Run.corridorWidth and z > cz then
				continue -- keep the way in clear
			end
			if bossDef and bossDef.boss then
				tree(ctx, m, x, z, 3.5, 18, false)
			else
				mushroom(ctx, m, x, z, 5, 8, false)
			end
		end
	end
	return m
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function worldFolder(): Instance
	local folder = Workspace:FindFirstChild("World")
	if folder == nil then
		local f = Instance.new("Folder")
		f.Name = "World"
		f.Parent = Workspace
		folder = f
	end
	return folder :: Instance
end

function GlimmerwoodBuilder.Init(reg: Types.Registry)
	registry = reg
	-- Nothing to build up front: every run is built from its plan when ZoneService starts it, so the
	-- place-kind check lives in ZoneService.startRun (PlaceKind.hosts("run")).
end

function GlimmerwoodBuilder.Start()
	-- Nothing to connect: runs are static once built; ZoneService drives doors and portals. In places
	-- that do not host runs (Prologue, Hub) the API stays callable and simply has no slots.
	local _ = registry
end

---------------------------------------------------------------------------------------------
-- Public API

function GlimmerwoodBuilder.build(plan: Types.ZoneRunPlan, slot: number, liveRoomId: (planId: string) -> string): Model
	GlimmerwoodBuilder.destroy(slot)

	local model = Instance.new("Model")
	model.Name = "Run_" .. slot
	model:SetAttribute(Protocol.Attr.RunSlot, slot)
	model:SetAttribute("ZoneId", plan.zoneId)
	local persistent = Instance.new("Folder")
	persistent.Name = "Persistent"
	persistent.Parent = model

	local zone = (Glimmerwood.Zones :: any)[plan.zoneId]
	local rec: SlotRec = {
		slot = slot,
		model = model,
		persistent = persistent,
		doors = {},
		portals = {},
		hasNext = zone ~= nil and zone.next ~= nil,
		rocks = {},
		bonus = {},
		fountains = {},
		startX = plan.originX,
		startZ = plan.originZ + START_PAD_DEPTH / 2,
	}
	slots[slot] = rec

	-- Forest floor under everything: dark moss, so the gaps between rooms read as deep woods.
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, plan.originZ + START_PAD_DEPTH
	for _, room in plan.rooms do
		minX = math.min(minX, room.cx - room.sizeX / 2)
		maxX = math.max(maxX, room.cx + room.sizeX / 2)
		minZ = math.min(minZ, room.cz - room.sizeZ / 2)
	end
	if minX < maxX then
		local sizeX = maxX - minX + UNDERLAY_MARGIN * 2
		local sizeZ = maxZ - minZ + UNDERLAY_MARGIN * 2
		local under = solid(
			block(
				model,
				"Underlay",
				Vector3.new(sizeX, 2, sizeZ),
				CFrame.new((minX + maxX) / 2, UNDERLAY_TOP_Y - 1, (minZ + maxZ) / 2),
				hex(GW.Dominant):Lerp(hex(GW.Shadow), 0.55)
			)
		)
		under.CastShadow = false
		under.CanQuery = false
	end

	for index, room in plan.rooms do
		local live = liveRoomId(room.id)
		buildRoom(rec, plan, index, live, model)
		if room.kind ~= "arena" then
			buildDoor(rec, live, room.exitX, room.exitZ)
		else
			local p = Arena.portals
			buildPortal(rec, "hub", room.cx + p.hub[1], room.cz + p.hub[2], Palette.PlayerCyan)
			buildPortal(rec, "next", room.cx + p.next[1], room.cz + p.next[2], GW.Accent)
		end
	end

	model.Parent = worldFolder()
	return model
end

function GlimmerwoodBuilder.destroy(slot: number)
	local rec = slots[slot]
	slots[slot] = nil
	if rec then
		rec.model:Destroy()
	end
	-- A stale copy from an earlier server state (should not happen, but never stack two runs).
	local folder = Workspace:FindFirstChild("World")
	local stale = if folder then folder:FindFirstChild("Run_" .. slot) else nil
	if stale then
		stale:Destroy()
	end
end

function GlimmerwoodBuilder.setDoorOpen(slot: number, liveRoomId: string, open: boolean)
	local rec = slots[slot]
	local d = if rec then rec.doors[liveRoomId] else nil
	if d == nil or d.open == open then
		return
	end
	d.open = open
	-- The server jumps to the end state (one replicated change); DoorController slides it locally.
	d.slab.CanCollide = not open
	d.slab.CanQuery = not open
	d.slab.CFrame = if open then d.openCF else d.closedCF
	d.slab:SetAttribute("Open", open)
	d.model:SetAttribute("Open", open)
end

-- Extra (not in the contract): ZoneService's door gating reads it.
function GlimmerwoodBuilder.isDoorOpen(slot: number, liveRoomId: string): boolean
	local rec = slots[slot]
	local d = if rec then rec.doors[liveRoomId] else nil
	return d ~= nil and d.open
end

function GlimmerwoodBuilder.setPortalsOpen(slot: number, open: boolean)
	local rec = slots[slot]
	if rec == nil then
		return
	end
	for portalId, p in rec.portals do
		-- The Next Zone portal only appears when there is a next zone (1-3 ends the island).
		local want = open and (portalId ~= "next" or rec.hasNext)
		if p.open ~= want then
			p.open = want
			p.model:SetAttribute("Open", want)
			for part, visible in p.parts do
				part.Transparency = if want then visible else 1
			end
			p.light.Enabled = want
		end
	end
end

function GlimmerwoodBuilder.getPortal(slot: number, portalId: string): BasePart?
	local rec = slots[slot]
	local p = if rec then rec.portals[portalId] else nil
	return if p then p.gate else nil
end

function GlimmerwoodBuilder.getCrystalRocks(slot: number): { { number } }
	local rec = slots[slot]
	if rec == nil then
		return {}
	end
	local out = {}
	for i, r in rec.rocks do
		out[i] = { r[1], r[2] }
	end
	return out
end

function GlimmerwoodBuilder.getBonusObjects(slot: number): { BasePart }
	local rec = slots[slot]
	if rec == nil then
		return {}
	end
	local out = {}
	for _, part in rec.bonus do
		if part.Parent ~= nil then
			table.insert(out, part)
		end
	end
	return out
end

function GlimmerwoodBuilder.removeBonusObject(part: BasePart)
	for _, rec in slots do
		local i = table.find(rec.bonus, part)
		if i then
			table.remove(rec.bonus, i)
			break
		end
	end
	part:Destroy()
end

-- Extras (not in the contract): where the Healing Fountains and the start clearing are, so
-- ZoneService heals and places heroes on exactly what was built.
function GlimmerwoodBuilder.getFountains(slot: number): { { x: number, z: number, roomId: string } }
	local rec = slots[slot]
	return if rec then table.clone(rec.fountains) else {}
end

function GlimmerwoodBuilder.getStartPoint(slot: number): (number, number)
	local rec = slots[slot]
	if rec == nil then
		return 0, 0
	end
	return rec.startX, rec.startZ
end

function GlimmerwoodBuilder.getSpawnCFrame(x: number, z: number): CFrame
	local pos = Vector3.new(x, SPAWN_ROOT_Y, z)
	return CFrame.lookAt(pos, pos + Vector3.new(0, 0, -1)) -- runs advance toward -Z
end

-- Static layout facts ZoneService needs before a build exists (start clearing size).
GlimmerwoodBuilder.StartPadDepth = START_PAD_DEPTH

return GlimmerwoodBuilder
