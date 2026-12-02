--!strict
-- Glimmerwood biome kit and the shared run-room kit (docs/tech/ARCHITECTURE.md §5.12, §5.23, §5.24;
-- 04 §3; 06 §2.3, §3, §5.2).
-- Builds ONE zone run from a Types.ZoneRunPlan (Logic/RoomPlan) out of Parts and WedgeParts.
--
-- Two layers live in this file:
--   * The run kit (`GlimmerwoodBuilder.Kit`): room shells, corridors, RoomBounds, spawn points, the
--     start clearing, Healing Fountains, doors, end portals and the three bonus rooms. It is the same
--     for every biome, so it takes a Theme (colors + a few prop hooks) and keeps ONE table of built
--     run slots. CoralcrestBuilder and ClimbBuilder build through it, which is why their door/portal/
--     bonus functions simply delegate here.
--   * The Glimmerwood theme: a glowing mushroom forest at golden hour. Emerald canopies, Lantern Gold
--     mushroom lanterns, bark trunks, lilac caps; never cyan, never full green, so heals, your skills
--     and Rare loot stay the loudest things on screen.
--
-- Workspace.World.Run_<slot>
--   <liveRoomId>  Model (Atomic)       floor, entry corridor, soft walls, props, RoomBounds,
--                                      SpawnPoint, bonus objects, arena extras, Healing Fountains
--   Persistent    Folder               exit doors and the two end portals (Persistent models), so
--                                      they exist on the client before the hero walks up
--   Underlay      Part                 the ground between rooms (deep forest, or the sea)
--
-- Building is synchronous and cheap (≤ 5 rooms × a few dozen Parts); everything is assembled
-- detached and parented once, so it replicates as one burst. Run doors use the v1 slab attributes
-- (ClosedCFrame / OpenCFrame / Open), so DoorController animates them unchanged. Room layout numbers
-- come from the biome Config; the numbers at the top of this file are art direction, not tuning.
--
-- [v3] build(..., opts) takes `tintHex` (Prism Climb's crack tint: every biome color leans toward it,
-- gameplay colors such as the heal ring and the portals do not) and `hasNext` (the Next portal).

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
local AssetIds = require(Shared.Assets.AssetIds)

local GW = Palette.Glimmerwood

-- Colors the Palette does not list (reported as a contract gap). Low saturation on purpose.
local HEX_STONE = "#8FA3A8" -- blue-grey forest stone
local HEX_STONE_DARK = "#6A7F86"
local HEX_STEM = "#E9DFC8" -- mushroom stems: pale cream
local HEX_WATER = "#4F8C9A" -- pond water: deep teal-grey, never cyan
local HEX_LILY = "#3E8A63"
local HEX_CRYSTAL = Palette.PrismCrystal -- smash crystals and Thornhorn's rocks: ice-white
local HEX_CHEST = "#8A6440"

-- Geometry (art direction, shared by every biome).
local FLOOR_THICKNESS = 4
local WALL_HEIGHT = 14 -- invisible soft walls
local WALL_THICKNESS = 2
local BOUNDS_HEIGHT = 200
local DOOR_HEIGHT = 10
local SPAWN_ROOT_Y = 3.5
local UNDERLAY_TOP_Y = -0.3 -- ground outside the rooms, just under the floors (no z-fighting)
local UNDERLAY_MARGIN = 60
local SHADOW_MIN_SIZE = 2
local MAX_LIGHTS_PER_ROOM = 8 -- 06 §5.2: ≤ 8 lights per room
local RIM_STEP = 9 -- background props around each room, outside the walls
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
local TINT_AMOUNT = 0.35 -- [v3] how far biome colors lean toward a climb's crack tint

local GlimmerwoodBuilder = {}

type DoorRec = { model: Model, slab: BasePart, closedCF: CFrame, openCF: CFrame, open: boolean }

type PortalRec = {
	model: Model,
	gate: BasePart,
	light: PointLight,
	parts: { [BasePart]: number }, -- part -> visible transparency
	open: boolean,
}

export type SlotRec = {
	slot: number,
	model: Model,
	persistent: Folder,
	doors: { [string]: DoorRec }, -- liveRoomId -> its exit door
	portals: { [string]: PortalRec }, -- "hub" | "next"
	hasNext: boolean,
	bonus: { BasePart },
	fountains: { { x: number, z: number, roomId: string } },
	startX: number,
	startZ: number,
	-- Biome-specific facts the theme hooks record (Glimmerwood: rocks; Coralcrest: pools, sandbars,
	-- the flood slab). Living on the slot means a rebuild of the slot can never leave stale ones.
	extras: { [string]: any },
}

-- Per-room build context: a seeded Random (same seed = same diorama on every server) and the
-- room's light budget.
export type Ctx = {
	rng: Random,
	lights: number,
	slot: SlotRec,
}

-- What a biome gives the kit. Colors are hex strings (the kit applies a climb tint to them);
-- hooks build the biome's own pieces. Every hook places Parts on the Y = 0 floor.
export type Theme = {
	id: string, -- Config/<Biome>.Biome.id
	config: any, -- the biome Config (Run, Layouts, Bonus, Arena, Zones)
	ground: string,
	dominant: string, -- foliage / coral: door caps, vines
	accent: string, -- lamps, chest bands, the Lantern Guard ring
	shadow: string,
	structure: string, -- door posts, portal pillars, lintels (bark / driftwood)
	emblem: string, -- door emblem, fountain crown, portal caps (mushroom cap / shell)
	stone: string,
	stoneDark: string,
	water: string,
	underlay: () -> Color3,
	prop: (ctx: Ctx, parent: Instance, prop: any, x: number, z: number) -> (),
	rimPlant: (ctx: Ctx, parent: Instance, x: number, z: number) -> (),
	lamp: (ctx: Ctx, parent: Instance, x: number, z: number, footprint: number, height: number) -> (),
	floorPatches: (ctx: Ctx, parent: Instance, cx: number, cz: number, sx: number, sz: number, count: number) -> (),
	corridorDecor: (ctx: Ctx, parent: Instance, x: number, cz: number, width: number, len: number) -> (),
	arenaRing: (ctx: Ctx, parent: Instance, x: number, z: number, isBoss: boolean) -> (),
	-- Optional: fight/elite room extras (Coralcrest tide pools) and arena extras (rocks, sandbars).
	roomExtras: ((ctx: Ctx, parent: Instance, room: Types.RoomPlan, layout: any, liveRoomId: string) -> ())?,
	arenaExtras: ((ctx: Ctx, parent: Instance, room: Types.RoomPlan, bossDef: any, liveRoomId: string) -> ())?,
}

export type BuildOpts = {
	tintHex: string?, -- [v3] Prism Climb: lean every biome color toward this
	hasNext: boolean?, -- [v3] show the Next portal (default: the zone has a `next`)
}

local registry: Types.Registry
local slots: { [number]: SlotRec } = {}
local activeTint: Color3? = nil -- set only while build() runs (it never yields)

-- Biome colors: follow the climb tint while a tinted run is being built.
local function hex(h: string): Color3
	local c = Color.fromHex(h)
	if activeTint then
		return c:Lerp(activeTint, TINT_AMOUNT)
	end
	return c
end

-- Gameplay colors (heal ring, portals, golden trail, hazard rings): never tinted, they must read
-- the same in every biome (06 §2.1 reserved colors).
local function pure(h: string): Color3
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

local function pointLight(parent: BasePart, color: Color3, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false -- only the sun casts shadows (06 §5.2)
	light.Parent = parent
	return light
end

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
-- Glimmerwood theme: props. Every prop sits on the Y = 0 floor; blockers collide with their
-- footprint only.

-- Round emerald tree: bark trunk + 2-3 stacked canopy blobs. `solidBody` = blocks heroes.
---------------------------------------------------------------------------------------------
-- [art] Prop kit (06 §3.3): ModelService loads KIT_Glimmerwood (AssetIds.Kits) into ServerStorage.
-- Each prop function below places the kit mesh when it is loaded and keeps its code-built version as
-- the fallback. Meshes are decoration only; collision stays on invisible boxes with the authored
-- footprint, so pathing, AI and dodging are unchanged.

type ScatterEntry = { name: string, weight: number, lo: number, hi: number }
local SCATTER: { ScatterEntry } = { -- floor scatter (no collision, no shadow), weight, scale range
	{ name = "PRP_GW_Grass", weight = 34, lo = 0.9, hi = 1.5 },
	{ name = "PRP_GW_Fern", weight = 18, lo = 0.9, hi = 1.4 },
	{ name = "PRP_GW_Flowers", weight = 20, lo = 0.9, hi = 1.3 },
	{ name = "PRP_GW_Pebbles", weight = 14, lo = 0.8, hi = 1.5 },
	{ name = "PRP_GW_MiniMushrooms", weight = 14, lo = 0.8, hi = 1.3 },
}
local SCATTER_PER_AREA = 1 / 55 -- items per square stud of floor
local SCATTER_MAX = 45
local FRINGE_STEP = 2.6 -- studs between edge-fringe tufts

local kitModel: Model? = nil

local function kitProp(name: string): MeshPart?
	if kitModel == nil or kitModel.Parent == nil then
		local MS = registry and (registry.Services :: any).ModelService
		kitModel = if MS and MS.kit then MS.kit("Glimmerwood") else nil
	end
	local model = kitModel
	local found = if model then model:FindFirstChild(name, true) else nil
	return if found and found:IsA("MeshPart") then found else nil
end

-- A kit prop sized to `size` (studs), standing on the floor at (x, z), turned by `yaw`. Nil when the
-- kit is not loaded (the caller builds its fallback).
local function placeProp(
	parent: Instance,
	name: string,
	x: number,
	z: number,
	size: Vector3,
	yaw: number,
	shadow: boolean
): MeshPart?
	local template = kitProp(name)
	if template == nil then
		return nil
	end
	local p = template:Clone()
	p.Size = size
	p.CFrame = CFrame.new(x, size.Y / 2, z) * CFrame.Angles(0, yaw, 0)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = shadow
	p.Parent = parent
	return p
end

local function kitSize(name: string): Vector3?
	local t = kitProp(name)
	return if t then t.Size else nil
end

-- An invisible collision box with the authored footprint (the kit meshes never collide).
local function blockerBox(parent: Instance, size: Vector3, x: number, z: number)
	local b = block(parent, "Blocker", size, CFrame.new(x, size.Y / 2, z), hex(GW.Bark))
	b.Transparency = 1
	b.CastShadow = false
	solid(b)
end

local function tree(
	ctx: Ctx,
	parent: Instance,
	x: number,
	z: number,
	footprint: number,
	height: number,
	solidBody: boolean
)
	-- [art] kit tree: round (most), lantern (glowing pods) or tall conifer
	local roll = ctx.rng:NextNumber()
	local kind = if roll < 0.5
		then "PRP_GW_TreeRound"
		elseif roll < 0.75 then "PRP_GW_TreeLantern"
		else "PRP_GW_TreeTall"
	local base = kitSize(kind)
	if base then
		local k = height / base.Y
		local mesh = placeProp(parent, kind, x, z, base * k, ctx.rng:NextNumber(0, math.pi * 2), true)
		if mesh then
			tag(mesh, Protocol.Tag.Occluder)
			if kind == "PRP_GW_TreeLantern" and takeLight(ctx) then
				local glow = block(
					parent,
					"LanternGlow",
					Vector3.new(0.2, 0.2, 0.2),
					CFrame.new(x, height * 0.42, z),
					hex(GW.Accent)
				)
				glow.Transparency = 1
				glow.CastShadow = false
				pointLight(glow, hex(GW.Accent), 14, 0.8)
			end
			if solidBody then
				blockerBox(parent, Vector3.new(footprint, height * 0.55, footprint), x, z)
			end
			return
		end
	end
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
	local capSize = footprint * 1.5
	local kitBase = kitSize("PRP_GW_Mushroom")
	local kitMesh: MeshPart? = nil
	if kitBase then
		-- authored at height 5 with a 4-stud cap: stretch to this footprint and height
		local k = Vector3.new(capSize / kitBase.X, height / 5, capSize / kitBase.Z)
		kitMesh = placeProp(parent, "PRP_GW_Mushroom", x, z, kitBase * k, ctx.rng:NextNumber(0, math.pi * 2), true)
	end
	if kitMesh == nil then
		cylinder(parent, "Stem", footprint * 0.45, stemH, Vector3.new(x, stemH / 2, z), hex(HEX_STEM))
	end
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
	if kitMesh then
		-- the kit cap carries the spots and the gold gill ring; keep the neon glow + light under it
		local gills = cylinder(parent, "Glow", capSize * 0.6, 0.2, Vector3.new(x, stemH - 0.05, z), hex(GW.Accent))
		gills.CastShadow = false
		neon(gills)
		if takeLight(ctx) then
			pointLight(gills, hex(GW.Accent), 12, 0.9)
		end
		if height >= 4 then
			tag(kitMesh, Protocol.Tag.Occluder)
		end
		return
	end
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
		pointLight(gills, hex(GW.Accent), 12, 0.9)
	end
	if height >= 4 then
		tag(cap, Protocol.Tag.Occluder)
	end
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
	local aspect = h / math.max(sx, sz)
	local kind = if aspect > 0.9 then "PRP_GW_Rock3" elseif aspect < 0.45 then "PRP_GW_Rock2" else "PRP_GW_Rock1"
	if
		placeProp(parent, kind, x, z, Vector3.new(sx * 1.05, h * 1.1, sz * 1.05), ctx.rng:NextNumber(-0.3, 0.3), true)
	then
		if solidBody then
			blockerBox(parent, Vector3.new(sx, h, sz), x, z)
		end
		return
	end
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
	local logMesh = placeProp(
		parent,
		"PRP_GW_Log",
		x,
		z,
		Vector3.new(length, d * 1.27, d),
		yaw + (if ctx.rng:NextNumber() < 0.5 then math.pi else 0),
		true
	)
	if logMesh then
		if solidBody then
			blockerBox(parent, Vector3.new(sx, h, sz), x, z)
		end
		return
	end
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

local function stump(parent: Instance, x: number, z: number, sx: number, sz: number, h: number, solidBody: boolean)
	local d = math.min(sx, sz)
	local base = kitSize("PRP_GW_Stump")
	if base then
		-- authored 3 studs across (roots reach further) and 1.8 tall (+ the little mushroom)
		local k = d / 3
		if
			placeProp(
				parent,
				"PRP_GW_Stump",
				x,
				z,
				Vector3.new(base.X * k, base.Y * h / 1.8, base.Z * k),
				(x * 7 + z * 3) % 6.28,
				true
			)
		then
			if solidBody then
				blockerBox(parent, Vector3.new(d, h, d), x, z)
			end
			return
		end
	end
	local body = cylinder(parent, "Stump", d, h, Vector3.new(x, h / 2, z), hex(GW.Bark))
	if solidBody then
		solid(body)
	end
	local top = cylinder(parent, "StumpTop", d * 0.85, 0.15, Vector3.new(x, h + 0.05, z), hex(HEX_STEM))
	top.CastShadow = false
	ball(parent, "StumpShroom", Vector3.new(1, 0.5, 1), Vector3.new(x + d * 0.3, h + 0.3, z), hex(GW.MushroomCap)).CastShadow =
		false
end

-- One authored prop (Config/Glimmerwood.Layouts[*].props) in world space.
local function gwProp(ctx: Ctx, parent: Instance, prop: any, x: number, z: number)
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
		stump(parent, x, z, prop.sizeX, prop.sizeZ, prop.height, true)
	else
		warn("[GlimmerwoodBuilder] unknown prop kind:", kind)
	end
end

local function gwRimPlant(ctx: Ctx, parent: Instance, x: number, z: number)
	local roll = ctx.rng:NextNumber()
	if roll < 0.65 then
		tree(ctx, parent, x, z, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(10, 16), false)
	elseif roll < 0.85 then
		mushroom(ctx, parent, x, z, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(4, 7), false)
	else
		rock(ctx, parent, x, z, ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(3, 5), ctx.rng:NextNumber(2, 4), false)
	end
end

local function gwLamp(ctx: Ctx, parent: Instance, x: number, z: number, footprint: number, height: number)
	mushroom(ctx, parent, x, z, footprint, height, false)
end

-- Flat moss patches: variety on the floor without changing how it walks.
local function gwFloorPatches(ctx: Ctx, parent: Instance, cx: number, cz: number, sx: number, sz: number, count: number)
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
	-- [art] scatter: grass, ferns, flowers, pebbles and mini mushrooms so the floor never reads
	-- empty. Tiny, flat to the eye, no collision or shadows (06 §3.3), so fights read the same.
	if kitProp("PRP_GW_Grass") == nil then
		return
	end
	local total = 0
	for _, e in SCATTER do
		total += e.weight
	end
	local n = math.min(SCATTER_MAX, math.floor(sx * sz * SCATTER_PER_AREA))
	for _ = 1, n do
		local pick = ctx.rng:NextNumber(0, total)
		local entry = SCATTER[1]
		for _, e in SCATTER do
			pick -= e.weight
			if pick <= 0 then
				entry = e
				break
			end
		end
		local size = kitSize(entry.name)
		if size then
			local k = ctx.rng:NextNumber(entry.lo, entry.hi)
			placeProp(
				parent,
				entry.name,
				cx + ctx.rng:NextNumber(-sx / 2 + 1, sx / 2 - 1),
				cz + ctx.rng:NextNumber(-sz / 2 + 1, sz / 2 - 1),
				size * k,
				ctx.rng:NextNumber(0, math.pi * 2),
				false
			)
		end
	end
	-- Edge fringe: grass and ferns along the inside of the floor edge hide the slab's hard border.
	-- Low (≤ 1.6 studs) and non-colliding, so doorways stay readable and walkable.
	local step = FRINGE_STEP
	local function fringeAt(fx: number, fz: number)
		local name = if ctx.rng:NextNumber() < 0.65 then "PRP_GW_Grass" else "PRP_GW_Fern"
		local size = kitSize(name)
		if size then
			placeProp(parent, name, fx, fz, size * ctx.rng:NextNumber(1.1, 1.6), ctx.rng:NextNumber(0, 6.28), false)
		end
	end
	local x0, x1, z0, z1 = cx - sx / 2 + 0.6, cx + sx / 2 - 0.6, cz - sz / 2 + 0.6, cz + sz / 2 - 0.6
	local fx = x0
	while fx <= x1 do
		fringeAt(fx + ctx.rng:NextNumber(-0.6, 0.6), z0 + ctx.rng:NextNumber(0, 0.8))
		fringeAt(fx + ctx.rng:NextNumber(-0.6, 0.6), z1 - ctx.rng:NextNumber(0, 0.8))
		fx += step
	end
	local fz = z0 + step
	while fz <= z1 - step do
		fringeAt(x0 + ctx.rng:NextNumber(0, 0.8), fz + ctx.rng:NextNumber(-0.6, 0.6))
		fringeAt(x1 - ctx.rng:NextNumber(0, 0.8), fz + ctx.rng:NextNumber(-0.6, 0.6))
		fz += step
	end
end

-- Bushes line the path so it reads as a forest trail, not a bridge.
local function gwCorridorDecor(ctx: Ctx, parent: Instance, x: number, cz: number, width: number, len: number)
	local zTop = cz + len / 2
	for _, s in { -1, 1 } do
		for k = 0, 1 do
			local bz = zTop - len * (0.25 + k * 0.5)
			local bx = x + s * (width / 2 + 1.8)
			if
				placeProp(parent, "PRP_GW_Bush", bx, bz, Vector3.new(3.8, 2.4, 3.4), ctx.rng:NextNumber(0, 6.28), true)
			then
				continue
			end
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

-- The re-dress: giant mushrooms (mini-bosses) or antler-like dead trees (Thornhorn) outside the
-- flat, pillar-free floor (01 §13).
local function gwArenaRing(ctx: Ctx, parent: Instance, x: number, z: number, isBoss: boolean)
	if isBoss then
		tree(ctx, parent, x, z, 3.5, 18, false)
	else
		mushroom(ctx, parent, x, z, 5, 8, false)
	end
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
	if placeProp(parent, "PRP_GW_CrystalRock", x, z, Vector3.new(s * 1.05, 4.6, s), index, true) then
		base.Transparency = 1 -- still the solid, tagged crash target; the mesh is its look
		table.insert(ctx.slot.extras.rocks, { x, z })
		return
	end
	for i = 1, 3 do
		local h = 2.2 + i * 0.5
		local shard = wedge(
			parent,
			"RockCrystal",
			Vector3.new(1.3, h, 1.5),
			CFrame.new(x + (i - 2) * 1.2, 2 + h / 2 - 0.3, z + ((i % 2) - 0.5) * 1.2)
				* CFrame.Angles(0, i * 1.9, math.rad((i - 2) * 12)),
			if i == 2 then Color.darken(pure(HEX_CRYSTAL), 0.1) else pure(HEX_CRYSTAL)
		)
		shard.CastShadow = false
	end
	local rocks = ctx.slot.extras.rocks
	table.insert(rocks, { x, z })
end

-- Old Thornhorn (and its Crack Keeper) crash into crystal rocks; mini-bosses get a clean floor.
local function gwArenaExtras(ctx: Ctx, parent: Instance, room: Types.RoomPlan, bossDef: any, _liveRoomId: string)
	if bossDef and bossDef.boss then
		for i, r in Glimmerwood.Arena.crystalRocks do
			buildCrystalRock(ctx, parent, i, room.cx + r[1], room.cz + r[2])
		end
	end
end

local GLIMMERWOOD: Theme = {
	id = Glimmerwood.Biome.id,
	config = Glimmerwood,
	ground = GW.Ground,
	dominant = GW.Dominant,
	accent = GW.Accent,
	shadow = GW.Shadow,
	structure = GW.Bark,
	emblem = GW.MushroomCap,
	stone = HEX_STONE,
	stoneDark = HEX_STONE_DARK,
	water = HEX_WATER,
	underlay = function(): Color3
		-- Dark moss, so the gaps between rooms read as deep woods.
		return hex(GW.Dominant):Lerp(hex(GW.Shadow), 0.55)
	end,
	prop = gwProp,
	rimPlant = gwRimPlant,
	lamp = gwLamp,
	floorPatches = gwFloorPatches,
	corridorDecor = gwCorridorDecor,
	arenaRing = gwArenaRing,
	roomExtras = nil,
	arenaExtras = gwArenaExtras,
}

---------------------------------------------------------------------------------------------
-- Kit: room shell

local function softWall(parent: Instance, size: Vector3, pos: Vector3)
	local w = block(parent, "SoftWall", size, CFrame.new(pos), pure(HEX_STONE))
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

-- [art] Grass overlay (scripts/ui/tex_grass.html): the same tile twice on the floor's top face, a
-- dark and a light layer offset from each other, so the floor reads as grass, not plastic.
local GRASS_TILE = 17 -- studs per tile
local function grassOverlay(floor: BasePart, color: Color3)
	local content = AssetIds.content(AssetIds.Images.TexGrass)
	if content == nil then
		return
	end
	local layers = {
		{ tint = Color.darken(color, 0.2), transparency = 0.45, offset = 0 },
		{ tint = color:Lerp(Color3.new(1, 1, 0.85), 0.4), transparency = 0.4, offset = GRASS_TILE * 0.47 },
	}
	for _, l in layers do
		local t = Instance.new("Texture")
		t.Texture = content
		t.Face = Enum.NormalId.Top
		t.StudsPerTileU = GRASS_TILE
		t.StudsPerTileV = GRASS_TILE
		t.OffsetStudsU = l.offset
		t.OffsetStudsV = l.offset * 0.6
		t.Color3 = l.tint
		t.Transparency = l.transparency
		t.Parent = floor
	end
end

local function floorSlab(parent: Instance, name: string, cx: number, cz: number, sx: number, sz: number, color: Color3)
	local floor = solid(
		block(parent, name, Vector3.new(sx, FLOOR_THICKNESS, sz), CFrame.new(cx, -FLOOR_THICKNESS / 2, cz), color)
	)
	grassOverlay(floor, color)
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

-- Background props outside the walls (non-colliding; the soft walls keep heroes in).
local function rimDecor(
	theme: Theme,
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
	local offset = 6
	local x = cx - sx / 2
	while x <= cx + sx / 2 do
		if not skip(x, north) then
			theme.rimPlant(ctx, parent, x + ctx.rng:NextNumber(-2, 2), cz + sz / 2 + offset + ctx.rng:NextNumber(0, 3))
		end
		if not skip(x, south) then
			theme.rimPlant(ctx, parent, x + ctx.rng:NextNumber(-2, 2), cz - sz / 2 - offset - ctx.rng:NextNumber(0, 3))
		end
		x += RIM_STEP
	end
	local z = cz - sz / 2 + RIM_STEP / 2
	while z <= cz + sz / 2 do
		theme.rimPlant(ctx, parent, cx + sx / 2 + offset + ctx.rng:NextNumber(0, 3), z)
		theme.rimPlant(ctx, parent, cx - sx / 2 - offset - ctx.rng:NextNumber(0, 3), z)
		z += RIM_STEP
	end
end

local function roomBounds(parent: Instance, roomId: string, cx: number, cz: number, sx: number, sz: number)
	local b = block(
		parent,
		"RoomBounds",
		Vector3.new(sx, BOUNDS_HEIGHT, sz),
		CFrame.new(cx, BOUNDS_HEIGHT / 2 - 10, cz),
		pure(HEX_STONE)
	)
	b.Transparency = 1
	b.CastShadow = false
	b:SetAttribute(Protocol.Attr.RoomId, roomId)
	tag(b, Protocol.Tag.RoomBounds)
end

local function spawnPoint(parent: Instance, roomId: string, spawnId: string, x: number, z: number)
	local p = block(parent, "SpawnPoint_" .. spawnId, Vector3.new(2, 0.2, 2), CFrame.new(x, 0.1, z), pure(HEX_STONE))
	p.Transparency = 1
	p.CastShadow = false
	p:SetAttribute(Protocol.Attr.RoomId, roomId)
	p:SetAttribute(Protocol.Attr.SpawnId, spawnId)
	tag(p, Protocol.Tag.SpawnPoint)
end

-- Straight path along -Z between two rooms, with walls and the biome's dressing on each side.
local function corridor(theme: Theme, ctx: Ctx, parent: Instance, x: number, zTop: number, zBottom: number)
	local len = zTop - zBottom
	if len <= 0 then
		return
	end
	local cz = (zTop + zBottom) / 2
	local width = theme.config.Run.corridorWidth
	floorSlab(parent, "Path", x, cz, width, len, Color.darken(hex(theme.ground), 0.06))
	local t = WALL_THICKNESS
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x + width / 2 + t / 2, WALL_HEIGHT / 2, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x - width / 2 - t / 2, WALL_HEIGHT / 2, cz))
	theme.corridorDecor(ctx, parent, x, cz, width, len)
end

-- Flat stepping stones along the golden trail: a quiet world-space hint under the client's
-- bright trail dots (VFXController.showTrail).
local function trailStones(theme: Theme, parent: Instance, trail: { number })
	local n = #trail // 2
	for i = 2, n - 1, TRAIL_STONE_EVERY do
		local x, z = trail[i * 2 - 1], trail[i * 2]
		local stone = cylinder(
			parent,
			"TrailStone",
			1.6,
			0.12,
			Vector3.new(x, 0.06, z),
			hex(theme.ground):Lerp(pure(Palette.GoldenTrail), 0.35)
		)
		stone.CastShadow = false
	end
end

---------------------------------------------------------------------------------------------
-- Kit: fixtures (Healing Fountain, doors, portals, bonus objects)

local function buildFountain(theme: Theme, ctx: Ctx, parent: Instance, roomId: string, x: number, z: number)
	local m = Instance.new("Model")
	m.Name = "HealingFountain"
	m.Parent = parent
	-- Walk-in basin: the heal triggers inside Combat.Fountain.radius, so only the column collides.
	local basin = cylinder(m, "Basin", FOUNTAIN_BASIN, 0.8, Vector3.new(x, 0.4, z), hex(theme.stone))
	local water = cylinder(m, "Water", FOUNTAIN_BASIN - 1.6, 0.85, Vector3.new(x, 0.45, z), hex(theme.water))
	water.Transparency = 0.15
	neon(cylinder(m, "HealRing", FOUNTAIN_BASIN + 0.4, 0.2, Vector3.new(x, 0.85, z), pure(Palette.MintGreen))).Transparency =
		0.35
	solid(cylinder(m, "Column", 1.6, 4, Vector3.new(x, 2, z), hex(theme.stoneDark)))
	-- The biome's crown tops the column: same gameplay read as the prologue's fountain.
	ball(m, "Crown", Vector3.new(4.4, 1.8, 4.4), Vector3.new(x, 4.6, z), hex(theme.emblem))
	local top = cylinder(m, "BowlWater", 3, 0.4, Vector3.new(x, 4.05, z), hex(theme.water))
	top.Transparency = 0.15
	if takeLight(ctx) then
		pointLight(top, pure(Palette.MintGreen), 12, 0.8)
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

local function buildDoor(theme: Theme, slot: SlotRec, liveRoomId: string, x: number, z: number)
	local doorId = liveRoomId .. ":exit"
	local w = theme.config.Run.doorWidth
	local m = newModel(slot.persistent, "Door_" .. doorId, Enum.ModelStreamingMode.Persistent)
	m:SetAttribute(Protocol.Attr.DoorId, doorId)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute("Open", false)

	-- Two posts topped with the biome's foliage and a lintel with a lamp on top.
	for _, s in { -1, 1 } do
		solid(
			cylinder(
				m,
				"Post",
				2.6,
				DOOR_HEIGHT + 2,
				Vector3.new(x + s * (w / 2 + 1.3), (DOOR_HEIGHT + 2) / 2, z),
				hex(theme.structure)
			)
		)
		ball(
			m,
			"PostCap",
			Vector3.new(4.4, 3, 4.4),
			Vector3.new(x + s * (w / 2 + 1.3), DOOR_HEIGHT + 2.6, z),
			hex(theme.dominant)
		)
	end
	block(
		m,
		"Lintel",
		Vector3.new(w + 5, 1.6, 2.4),
		CFrame.new(x, DOOR_HEIGHT + 2.6, z),
		Color.darken(hex(theme.structure), 0.1)
	)
	local lamp = ball(m, "Lantern", Vector3.new(1.6, 1.8, 1.6), Vector3.new(x, DOOR_HEIGHT + 4.1, z), hex(theme.accent))
	lamp.CastShadow = false
	pointLight(lamp, hex(theme.accent), 14, 0.8)

	local closedCF = CFrame.new(x, DOOR_HEIGHT / 2, z)
	local openCF = closedCF * CFrame.new(0, -DOOR_HEIGHT - 0.5, 0) -- sinks into the floor: no swing arc
	local slab =
		solid(block(m, "Slab", Vector3.new(w, DOOR_HEIGHT, 1.2), closedCF, Color.darken(hex(theme.structure), 0.05)))
	slab:SetAttribute(Protocol.Attr.DoorId, doorId)
	slab:SetAttribute("ClosedCFrame", closedCF)
	slab:SetAttribute("OpenCFrame", openCF)
	slab:SetAttribute("Open", false)
	tag(slab, Protocol.Tag.Door)
	-- Vines and an emblem facing the hero who walks up from +Z.
	for i = -1, 1 do
		rideOnSlab(
			slab,
			block(
				m,
				"Vine",
				Vector3.new(0.5, DOOR_HEIGHT - 1, 0.3),
				closedCF * CFrame.new(i * w * 0.3, 0, 0.7),
				hex(theme.dominant)
			)
		)
	end
	local emblem = ball(m, "Emblem", Vector3.new(2.6, 1.4, 0.6), Vector3.zero, hex(theme.emblem))
	emblem.CFrame = closedCF * CFrame.new(0, 1.2, 0.8)
	rideOnSlab(slab, emblem)

	slot.doors[liveRoomId] = { model = m, slab = slab, closedCF = closedCF, openCF = openCF, open = false }
end

local function buildPortal(theme: Theme, slot: SlotRec, portalId: string, x: number, z: number, gateColor: Color3)
	local m = newModel(slot.persistent, "Portal_" .. portalId, Enum.ModelStreamingMode.Persistent)
	m:SetAttribute(Protocol.Attr.PortalId, portalId)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute("Open", false)
	-- The stone ring is always there: it foreshadows "something opens here".
	local base = cylinder(m, "Base", PORTAL_WIDTH + 3, 0.4, Vector3.new(x, 0.2, z), hex(theme.stone))
	base.CastShadow = false
	local parts: { [BasePart]: number } = {}
	for _, s in { -1, 1 } do
		parts[cylinder(m, "Pillar", 1.6, 9, Vector3.new(x + s * (PORTAL_WIDTH / 2 + 1), 4.5, z), hex(theme.structure))] =
			0
		parts[ball(
			m,
			"PillarCap",
			Vector3.new(2.8, 1.4, 2.8),
			Vector3.new(x + s * (PORTAL_WIDTH / 2 + 1), 9.4, z),
			hex(theme.emblem)
		)] =
			0
	end
	parts[block(
		m,
		"Arch",
		Vector3.new(PORTAL_WIDTH + 3.5, 1.4, 1.6),
		CFrame.new(x, 9.6, z),
		Color.darken(hex(theme.structure), 0.1)
	)] =
		0
	local gate = neon(block(m, "Gate", Vector3.new(PORTAL_WIDTH, 8.2, 0.4), CFrame.new(x, 4.9, z), gateColor))
	parts[gate] = 0.2
	local core = neon(
		block(m, "GateCore", Vector3.new(PORTAL_WIDTH * 0.55, 5, 0.5), CFrame.new(x, 4.9, z), pure(Palette.SkillWhite))
	)
	parts[core] = 0.35
	gate:SetAttribute(Protocol.Attr.PortalId, portalId)
	gate:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	tag(gate, Protocol.Tag.Portal)
	local light = pointLight(gate, gateColor, 18, 2)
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

local function buildChest(theme: Theme, ctx: Ctx, parent: Instance, x: number, z: number)
	local body = solid(block(parent, "Chest", Vector3.new(4, 2.4, 2.8), CFrame.new(x, 1.2, z), hex(HEX_CHEST)))
	-- Lid and bands parented to the body so removeBonusObject takes the whole chest.
	local lid =
		wedge(parent, "ChestLid", Vector3.new(4.2, 1, 2.9), CFrame.new(x, 2.9, z), Color.darken(hex(HEX_CHEST), 0.1))
	lid.Parent = body
	for _, s in { -1, 1 } do
		local band =
			block(body, "ChestBand", Vector3.new(0.4, 3.4, 3), CFrame.new(x + s * 1.3, 1.7, z), hex(theme.accent))
		band.CastShadow = false
	end
	local lock = block(body, "ChestLock", Vector3.new(0.8, 0.8, 0.3), CFrame.new(x, 1.9, z - 1.5), hex(theme.accent))
	lock.CastShadow = false
	if takeLight(ctx) then
		pointLight(lock, hex(theme.accent), 10, 0.7)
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
			pure(HEX_CRYSTAL)
		)
	)
	for i = 1, 2 do
		local shard = wedge(
			core,
			"Shard",
			Vector3.new(1.2, 3 - i * 0.6, 1.2),
			CFrame.new(x + (i * 2 - 3) * 1.4, (3 - i * 0.6) / 2, z + 0.6)
				* CFrame.Angles(0, i * 2, math.rad((i * 2 - 3) * 14)),
			Color.darken(pure(HEX_CRYSTAL), 0.12)
		)
		shard.CastShadow = false
	end
	core:SetAttribute("CrystalIndex", index)
	if takeLight(ctx) then
		pointLight(core, pure(HEX_CRYSTAL), 10, 0.6)
	end
	bonusObject(core, Protocol.BonusKind.CrystalSmash, ctx.slot)
end

local function buildLanternCircle(theme: Theme, ctx: Ctx, parent: Instance, x: number, z: number, radius: number)
	-- Gold ground ring = "stand here" (ground circles are never loot; red is never used here).
	local ring = cylinder(parent, "GuardCircle", radius * 2, 0.15, Vector3.new(x, 0.08, z), hex(theme.accent))
	ring.Transparency = 0.45
	ring.CastShadow = false
	local inner = cylinder(ring, "GuardInner", radius * 2 - 1.2, 0.17, Vector3.new(x, 0.09, z), hex(theme.ground))
	inner.CastShadow = false
	-- The lantern on a short post: non-colliding so a hero can stand right on the centre.
	block(ring, "LanternPost", Vector3.new(0.6, 4, 0.6), CFrame.new(x, 2, z), hex(theme.structure))
	local lamp = ball(ring, "Lantern", Vector3.new(1.6, 1.9, 1.6), Vector3.new(x, 4.6, z), hex(theme.accent))
	lamp.CastShadow = false
	if takeLight(ctx) then
		pointLight(lamp, hex(theme.accent), 16, 1)
	end
	bonusObject(ring, Protocol.BonusKind.LanternGuard, ctx.slot)
end

---------------------------------------------------------------------------------------------
-- Kit: rooms

local function layoutById(theme: Theme, id: string): any
	for _, layout in theme.config.Layouts do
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

local function bonusRoom(theme: Theme, ctx: Ctx, m: Model, room: Types.RoomPlan)
	local Bonus = theme.config.Bonus
	local cx, cz, sx, sz = room.cx, room.cz, room.sizeX, room.sizeZ
	local kind = room.bonusKind
	if kind == Protocol.BonusKind.Treasure then
		local c = Bonus.treasure.chest
		buildChest(theme, ctx, m, cx + c[1], cz + c[2])
	elseif kind == Protocol.BonusKind.CrystalSmash then
		for i, c in Bonus.crystalSmash.crystals do
			buildSmashCrystal(ctx, m, i, cx + c[1], cz + c[2])
		end
	elseif kind == Protocol.BonusKind.LanternGuard then
		local cfg = Bonus.lanternGuard
		buildLanternCircle(theme, ctx, m, cx + cfg.circle[1], cz + cfg.circle[2], cfg.radius)
		for _, p in cfg.spawnPoints do
			-- Little burrow mounds show where the enemies come from.
			ball(
				m,
				"Burrow",
				Vector3.new(4, 1.2, 4),
				Vector3.new(cx + p[1], 0.2, cz + p[2]),
				Color.darken(hex(theme.structure), 0.2)
			).CastShadow =
				false
		end
	end
	-- Corner lamps make the bonus room glow warmer than a fight room.
	for _, corner in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		theme.lamp(ctx, m, cx + corner[1] * (sx / 2 - 4), cz + corner[2] * (sz / 2 - 4), 3, 4.5)
	end
end

local function arenaRoom(theme: Theme, ctx: Ctx, m: Model, room: Types.RoomPlan, liveRoomId: string)
	local Arena = theme.config.Arena
	local Run = theme.config.Run
	local cx, cz, sx, sz = room.cx, room.cz, room.sizeX, room.sizeZ
	-- The boss comes from the plan itself, so a Prism Climb floor (zone "climb") finds its Keeper.
	local pack = room.packs[1]
	local bossDef = if pack then (Enemies :: any)[pack.enemy] else nil
	buildFountain(theme, ctx, m, liveRoomId, cx + Arena.fountain[1], cz + Arena.fountain[2])
	spawnPoint(m, liveRoomId, "boss", cx + Arena.bossSpawn[1], cz + Arena.bossSpawn[2])
	-- Loot fountain spot: a flat dais (no blocker; the loot sprays from here).
	local lf = Arena.lootFountain
	local dais = cylinder(m, "LootDais", 7, 0.25, Vector3.new(cx + lf[1], 0.12, cz + lf[2]), hex(theme.stone))
	dais.CastShadow = false
	if theme.arenaExtras then
		theme.arenaExtras(ctx, m, room, bossDef, liveRoomId)
	end
	local isBoss = bossDef ~= nil and bossDef.boss == true
	local ringR = math.min(sx, sz) / 2 + 7
	for i = 1, 12 do
		local a = i / 12 * math.pi * 2
		local x, z = cx + math.cos(a) * ringR, cz + math.sin(a) * ringR
		if math.abs(x - room.entranceX) < Run.corridorWidth and z > cz then
			continue -- keep the way in clear
		end
		theme.arenaRing(ctx, m, x, z, isBoss)
	end
end

local function buildRoom(
	theme: Theme,
	slot: SlotRec,
	plan: Types.ZoneRunPlan,
	index: number,
	liveRoomId: string,
	parent: Instance
)
	local Run = theme.config.Run
	local room = plan.rooms[index]
	local prev = plan.rooms[index - 1]
	local ctx: Ctx = { rng = Random.new(plan.seed * 31 + index * 977 + slot.slot), lights = 0, slot = slot }
	local m = newModel(parent, liveRoomId, Enum.ModelStreamingMode.Atomic)
	m:SetAttribute(Protocol.Attr.RunSlot, slot.slot)
	m:SetAttribute(Protocol.Attr.RoomId, liveRoomId)

	local cx, cz, sx, sz = room.cx, room.cz, room.sizeX, room.sizeZ
	local isArena = room.kind == "arena"
	local ground = hex(theme.ground)
	if isArena then
		-- The arena's floor shifts toward the shadow tint: the mood changes before the big fight.
		ground = hex(theme.ground):Lerp(hex(theme.shadow), 0.18)
	elseif room.kind == "bonus" then
		ground = hex(theme.ground):Lerp(hex(theme.accent), 0.08)
	end

	floorSlab(m, "Floor", cx, cz, sx, sz, ground)
	theme.floorPatches(ctx, m, cx, cz, sx, sz, if isArena then 4 else 6)

	local padWidth = START_PAD_WIDTH
	if index == 1 then
		local room1Half = math.min(room.entranceX - (cx - sx / 2), (cx + sx / 2) - room.entranceX)
		padWidth = math.max(Run.corridorWidth, math.min(START_PAD_WIDTH, room1Half * 2))
	end
	local north: Opening = { x = room.entranceX, width = if index == 1 then padWidth else Run.corridorWidth }
	local south: Opening? = if isArena then nil else { x = room.exitX, width = Run.doorWidth }
	edgeWalls(m, cx, cz, sx, sz, north, south)
	rimDecor(theme, ctx, m, cx, cz, sx, sz, north, south)

	local extraTop: number
	if index == 1 then
		-- The start clearing: the party lands here, next to the first Healing Fountain.
		local padCz = plan.originZ + START_PAD_DEPTH / 2
		floorSlab(m, "StartClearing", room.entranceX, padCz, padWidth, START_PAD_DEPTH, ground)
		edgeWalls(m, room.entranceX, padCz, padWidth, START_PAD_DEPTH, nil, { x = room.entranceX, width = padWidth })
		rimDecor(
			theme,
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
		buildFountain(theme, ctx, m, liveRoomId, fx, plan.originZ + START_FOUNTAIN_Z)
		slot.startX = room.entranceX - side * START_SPAWN_SIDE
		slot.startZ = plan.originZ + START_SPAWN_Z
		spawnPoint(m, liveRoomId, "start", slot.startX, slot.startZ)
		extraTop = START_PAD_DEPTH
	else
		local zTop = prev.exitZ
		local zBottom = cz + sz / 2
		corridor(theme, ctx, m, room.entranceX, zTop, zBottom)
		extraTop = zTop - zBottom
	end

	local bx, bz, bsx, bsz = boundsFor(room, extraTop)
	roomBounds(m, liveRoomId, bx, bz, bsx, bsz)
	spawnPoint(m, liveRoomId, "entrance", room.entranceX, room.entranceZ - 2)
	trailStones(theme, m, room.trail)

	if room.kind == "fight" or room.kind == "elite" then
		local layout = layoutById(theme, room.layoutId)
		if layout then
			for _, prop in layout.props do
				theme.prop(ctx, m, prop, cx + RoomPlan.mirrorX(prop.x, room.mirror), cz + prop.z)
			end
			if theme.roomExtras then
				theme.roomExtras(ctx, m, room, layout, liveRoomId)
			end
		end
		if room.kind == "elite" then
			-- Purple is UI-only (Elite nameplates); the elite room says "danger ahead" with two
			-- extra lamps at the door instead.
			for _, s in { -1, 1 } do
				theme.lamp(ctx, m, room.exitX + s * (Run.doorWidth / 2 + 4), room.exitZ + 3, 2.6, 3.6)
			end
		end
	elseif room.kind == "bonus" then
		bonusRoom(theme, ctx, m, room)
	elseif isArena then
		arenaRoom(theme, ctx, m, room, liveRoomId)
	end
	return m
end

---------------------------------------------------------------------------------------------
-- Kit: lifecycle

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

local function destroySlot(slot: number)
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

-- Builds a whole run with `theme` into `slot` (replacing whatever stood there).
local function buildRun(
	plan: Types.ZoneRunPlan,
	slot: number,
	liveRoomId: (planId: string) -> string,
	theme: Theme,
	opts: BuildOpts?
): Model
	destroySlot(slot)

	local model = Instance.new("Model")
	model.Name = "Run_" .. slot
	model:SetAttribute(Protocol.Attr.RunSlot, slot)
	model:SetAttribute("ZoneId", plan.zoneId)
	model:SetAttribute("Biome", theme.id)
	local persistent = Instance.new("Folder")
	persistent.Name = "Persistent"
	persistent.Parent = model

	local zone = (theme.config.Zones :: any)[plan.zoneId]
	local hasNext = zone ~= nil and zone.next ~= nil
	if opts and opts.hasNext ~= nil then
		hasNext = opts.hasNext :: boolean
	end
	local rec: SlotRec = {
		slot = slot,
		model = model,
		persistent = persistent,
		doors = {},
		portals = {},
		hasNext = hasNext,
		bonus = {},
		fountains = {},
		startX = plan.originX,
		startZ = plan.originZ + START_PAD_DEPTH / 2,
		extras = { rocks = {} },
	}
	slots[slot] = rec

	activeTint = if opts and opts.tintHex then Color.fromHex(opts.tintHex) else nil
	local ok, err = pcall(function()
		-- The ground between rooms (deep woods, open sea).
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
					theme.underlay()
				)
			)
			under.CastShadow = false
			under.CanQuery = false
		end

		local Arena = theme.config.Arena
		for index, room in plan.rooms do
			local live = liveRoomId(room.id)
			buildRoom(theme, rec, plan, index, live, model)
			if room.kind ~= "arena" then
				buildDoor(theme, rec, live, room.exitX, room.exitZ)
			else
				local p = Arena.portals
				buildPortal(theme, rec, "hub", room.cx + p.hub[1], room.cz + p.hub[2], pure(Palette.PlayerCyan))
				buildPortal(theme, rec, "next", room.cx + p.next[1], room.cz + p.next[2], hex(theme.accent))
			end
		end
	end)
	activeTint = nil
	if not ok then
		destroySlot(slot)
		error(err, 0)
	end

	model.Parent = worldFolder()
	return model
end

---------------------------------------------------------------------------------------------
-- Lifecycle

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
-- Public API (slot functions work for any biome built through the kit)

function GlimmerwoodBuilder.build(
	plan: Types.ZoneRunPlan,
	slot: number,
	liveRoomId: (planId: string) -> string,
	opts: BuildOpts?
): Model
	return buildRun(plan, slot, liveRoomId, GLIMMERWOOD, opts)
end

function GlimmerwoodBuilder.destroy(slot: number)
	destroySlot(slot)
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
		-- The Next portal only appears when there is somewhere to go (1-3 ends an island, Floor 10
		-- ends the climb).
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
	for i, r in rec.extras.rocks do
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

-- [v3] The run kit other biome builders build through (CoralcrestBuilder, ClimbBuilder).
GlimmerwoodBuilder.Kit = {
	buildRun = buildRun,
	-- The built run's per-slot record (model, start point, theme extras); nil when the slot is empty.
	slotRecord = function(slot: number): SlotRec?
		return slots[slot]
	end,
	hex = hex,
	pure = pure,
	block = block,
	wedge = wedge,
	cylinder = cylinder,
	ball = ball,
	solid = solid,
	neon = neon,
	tag = tag,
	pointLight = pointLight,
	tilt = tilt,
	takeLight = takeLight,
	Theme = GLIMMERWOOD,
}

return GlimmerwoodBuilder
