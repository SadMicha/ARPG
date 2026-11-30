--!strict
-- Builds Lumen Square, the hub (docs/tech/ARCHITECTURE.md §5.11; 04 §2; 06 §1-§5, §18).
-- "Toy box at golden hour": one round cream-stone plaza with teal roofs around it, 6 stations on the
-- edge like a clock face, the broken Prism floating over the Show-off Stage in the middle, and Lumi
-- next to the Map. Parts/WedgeParts only, colors from Config/Palette.
--
-- Stations are built NEUTRAL: lit / dim / padlock / glow is per player and drawn on the client
-- (HubController). The one exception is the Shop, which is a dim placeholder for everyone in Alpha
-- (Hub.Stations.shop.placeholder). Builds in Init, only where PlaceKind.hosts("hub").

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Hub = require(Shared.Config.Hub)
local Palette = require(Shared.Config.Palette)
local AntiCheatConfig = require(Shared.Config.AntiCheat)
local CameraConfig = require(Shared.Config.Camera)
local Color = require(Shared.Util.Color)
local PlaceKind = require(Shared.Util.PlaceKind)

-- Prop colors the Palette does not list (same values WorldBuilder uses, so the two areas match).
-- All <= 60% saturation so reserved gameplay colors stay the loudest thing on screen (06 §1).
local HEX_WOOD = "#B9825A"
local HEX_WOOD_DARK = "#8A5A3C"
local HEX_STONE_DARK = "#9C92B2"
local HEX_LEAF = "#3C9E7E"
local HEX_BRASS = "#C8A46E"
local HEX_LANTERN = "#FFD9A0"

-- Geometry that is art direction, not tuning.
local FLOOR_THICKNESS = 4
local WALL_SEGMENTS = 24
local WALL_HEIGHT = 14
local WALL_THICKNESS = 2
local BOUNDS_HEIGHT = 200
local SPAWN_ROOT_Y = 3.5 -- HumanoidRootPart height for a 2-stud-leg R6 hero, plus a small drop
local SHADOW_MIN_SIZE = 2
local LANTERN_RADIUS_PAD = 3 -- lanterns stand just inside the soft wall
local HOUSE_RADIUS_PAD = 14 -- houses stand outside the plaza (decor only, behind the walls)
local INNER_RING_RADIUS = 20
local SPOKE_FROM = 20 -- paths start at the inner ring
local SPOKE_WIDTH = 5
local STATION_BACK = 2.5 -- props sit this far behind the anchor (away from the plaza centre)
local LUMI_FLOAT_Y = 3.4
local DIM_TOWARD_DISABLED = 0.55 -- how grey a placeholder station looks
local PRISM_BASE_BRIGHTNESS = 0.6
local PRISM_GLOW_BRIGHTNESS = 2.4
local ADVENTURE_SPOT_OFFSET = 6 -- studs from the Map anchor toward the spawn

local HubBuilder = {}

local registry: Types.Registry
local hubModel: Model? = nil
local stationAnchors: { [string]: BasePart } = {}
local stationModels: { [string]: Model } = {}
local lumiModel: Model? = nil
local cameraAnchor: BasePart? = nil
local adventureSpot: BasePart? = nil
local prism: { model: Model, core: BasePart, light: PointLight }? = nil
local glowFraction = 0

local Lumen = Palette.LumenSquare
local CX, CZ = Hub.center[1], Hub.center[2]

local function hex(h: string): Color3
	return Color.fromHex(h)
end

---------------------------------------------------------------------------------------------
-- Part helpers. Defaults are "decor": anchored, no collision/query/touch, so props never snag
-- the hero or eat taps; floors and the station counters opt in with solid().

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

-- Upright cylinder whose base centre is `cf` (Roblox cylinders run along X, so roll them onto Y).
local function cylinder(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	cf: CFrame,
	color: Color3
): Part
	local p = block(
		parent,
		name,
		Vector3.new(height, diameter, diameter),
		cf * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, 0, math.pi / 2),
		color
	)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function ball(parent: Instance, name: string, diameter: number, cf: CFrame, color: Color3): Part
	local p = block(parent, name, Vector3.new(diameter, diameter, diameter), cf, color)
	p.Shape = Enum.PartType.Ball
	return p
end

local function solid(p: BasePart): BasePart
	p.CanCollide = true
	p.CanQuery = true
	return p
end

local function invisible(p: BasePart): BasePart
	p.Transparency = 1
	p.CastShadow = false
	return p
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
	light.Shadows = false
	light.Parent = parent
	return light
end

local function prompt(parent: BasePart, action: string, object: string, distance: number): ProximityPrompt
	-- Contract §4: no line of sight (round NPCs and low counters block rays), instant, server range.
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "Prompt"
	pp.ActionText = action
	pp.ObjectText = object
	pp.HoldDuration = 0
	pp.RequiresLineOfSight = false
	pp.MaxActivationDistance = distance
	pp.Parent = parent
	return pp
end

-- Flat frame at a plaza point whose -Z looks at the plaza centre ("front" = toward the players).
local function facingCentre(x: number, z: number): CFrame
	local pos = Vector3.new(x, 0, z)
	local centre = Vector3.new(CX, 0, CZ)
	if (centre - pos).Magnitude < 0.01 then
		return CFrame.new(pos)
	end
	return CFrame.lookAt(pos, centre)
end

-- A point on the plaza circle; angle 0 = +X, measured toward +Z.
local function polar(radius: number, angle: number): (number, number)
	return CX + math.cos(angle) * radius, CZ + math.sin(angle) * radius
end

local function angleOf(x: number, z: number): number
	return math.atan2(z - CZ, x - CX)
end

---------------------------------------------------------------------------------------------
-- Plaza shell: round floor with an inner ring and paths to each station, soft walls.

local function buildGround(m: Model)
	local r = Hub.plazaRadius
	-- The sea under the plaza and the Hub place's first SpawnLocation are WorldBuilder's (§5.10).
	local ground = hex(Lumen.Ground)
	solid(cylinder(m, "Floor", r * 2, FLOOR_THICKNESS, CFrame.new(CX, -FLOOR_THICKNESS, CZ), ground))
	-- Darker, wider lip under the floor = the bevelled "toy" edge without extra geometry.
	local skirt = cylinder(m, "FloorSkirt", r * 2 + 4, 3, CFrame.new(CX, -4.6, CZ), Color.darken(ground, 0.14))
	skirt.CastShadow = false
	-- Grass-and-garden ring the houses stand on (outside the walls, decor only).
	cylinder(
		m,
		"OuterRing",
		(r + HOUSE_RADIUS_PAD + 10) * 2,
		1,
		CFrame.new(CX, -1.6, CZ),
		Color.darken(hex(HEX_LEAF), 0.05)
	)

	local stone = hex(Lumen.Dominant)
	local ring = cylinder(m, "InnerRing", INNER_RING_RADIUS * 2, 0.1, CFrame.new(CX, 0, CZ), stone)
	ring.CastShadow = false
	local ringInset = cylinder(
		m,
		"InnerRingInset",
		INNER_RING_RADIUS * 2 - 3,
		0.12,
		CFrame.new(CX, 0, CZ),
		Color.darken(ground, 0.05)
	)
	ringInset.CastShadow = false

	-- One cream path from the ring to every station: the plaza reads "go to the edge".
	for _, id in Hub.StationOrder do
		local st = (Hub.Stations :: any)[id]
		local dist = math.sqrt((st.pos[1] - CX) ^ 2 + (st.pos[2] - CZ) ^ 2)
		local length = dist - SPOKE_FROM - 3
		if length > 0 then
			local a = angleOf(st.pos[1], st.pos[2])
			local mx, mz = polar(SPOKE_FROM + length / 2, a)
			local path = block(
				m,
				"Path_" .. id,
				Vector3.new(SPOKE_WIDTH, 0.08, length),
				facingCentre(mx, mz) * CFrame.new(0, 0.04, 0),
				stone
			)
			path.CastShadow = false
		end
	end
end

local function buildWalls(m: Model)
	-- A ring of invisible soft walls just outside the floor (05 §2.3 "invisible soft walls").
	local r = Hub.plazaRadius + WALL_THICKNESS / 2
	local chord = 2 * r * math.tan(math.pi / WALL_SEGMENTS) + 0.5
	for i = 0, WALL_SEGMENTS - 1 do
		local a = (i + 0.5) / WALL_SEGMENTS * math.pi * 2
		local x, z = polar(r, a)
		local w = block(
			m,
			"SoftWall",
			Vector3.new(chord, WALL_HEIGHT, WALL_THICKNESS),
			facingCentre(x, z) * CFrame.new(0, WALL_HEIGHT / 2, 0),
			hex(Lumen.Dominant)
		)
		invisible(w)
		w.CanCollide = true
	end
end

local function buildMarkers(m: Model)
	local bx, bz, sx, sz = Hub.bounds[1], Hub.bounds[2], Hub.bounds[3], Hub.bounds[4]
	local bounds = invisible(
		block(
			m,
			"RoomBounds",
			Vector3.new(sx, BOUNDS_HEIGHT, sz),
			CFrame.new(bx, BOUNDS_HEIGHT / 2 - 10, bz),
			hex(Lumen.Dominant)
		)
	)
	bounds:SetAttribute(Protocol.Attr.RoomId, Hub.id)
	CollectionService:AddTag(bounds, Protocol.Tag.RoomBounds)

	local sp = invisible(
		block(
			m,
			"SpawnPoint_hub",
			Vector3.new(2, 0.2, 2),
			CFrame.new(Hub.spawn[1], 0.1, Hub.spawn[2]),
			hex(Lumen.Dominant)
		)
	)
	sp:SetAttribute(Protocol.Attr.RoomId, Hub.id)
	sp:SetAttribute(Protocol.Attr.SpawnId, "hub")
	CollectionService:AddTag(sp, Protocol.Tag.SpawnPoint)

	-- The camera is fixed in the hub too (06 §6); this anchor tells the client where the plaza is
	-- and which pitch/yaw to hold, so a hub-specific framing never needs a code change.
	local cam = invisible(block(m, "CameraAnchor", Vector3.new(1, 1, 1), CFrame.new(CX, 0, CZ), hex(Lumen.Dominant)))
	cam:SetAttribute("PitchDeg", CameraConfig.PitchDeg)
	cam:SetAttribute("YawDeg", CameraConfig.YawDeg)
	cam:SetAttribute("Radius", Hub.plazaRadius)
	cameraAnchor = cam

	-- "Adventure!" spot (05 §4.5): the HUD button walks here; arriving opens the Map.
	local map = Hub.Stations.map
	local dx, dz = Hub.spawn[1] - map.pos[1], Hub.spawn[2] - map.pos[2]
	local len = math.max(math.sqrt(dx * dx + dz * dz), 0.001)
	local ax = map.pos[1] + dx / len * ADVENTURE_SPOT_OFFSET
	local az = map.pos[2] + dz / len * ADVENTURE_SPOT_OFFSET
	local spot = cylinder(m, "AdventureSpot", 5, 0.08, CFrame.new(ax, 0.02, az), hex(Palette.GoldenTrail))
	spot.Transparency = 0.35
	spot.CastShadow = false
	spot:SetAttribute("ArriveRadius", Hub.Adventure.arriveRadius)
	spot:SetAttribute(Protocol.Attr.StationId, map.id)
	adventureSpot = spot
end

---------------------------------------------------------------------------------------------
-- Town dressing: houses with teal roofs outside the plaza, 12 lanterns (06 §5.2), a few trees.

local function house(parent: Instance, x: number, z: number, w: number, d: number, h: number)
	local cf = facingCentre(x, z)
	local wall = block(parent, "House", Vector3.new(w, h, d), cf * CFrame.new(0, h / 2, 0), hex(Lumen.Dominant))
	CollectionService:AddTag(wall, Protocol.Tag.Occluder)
	local roofH = 4.5
	-- Two wedges back to back = a gable roof in Roof Teal.
	local front = wedge(
		parent,
		"Roof",
		Vector3.new(w + 1.2, roofH, d / 2 + 0.6),
		cf * CFrame.new(0, h + roofH / 2, -d / 4 - 0.3) * CFrame.Angles(0, math.pi, 0),
		hex(Lumen.Accent)
	)
	local back = wedge(
		parent,
		"Roof",
		Vector3.new(w + 1.2, roofH, d / 2 + 0.6),
		cf * CFrame.new(0, h + roofH / 2, d / 4 + 0.3),
		hex(Lumen.Accent)
	)
	CollectionService:AddTag(front, Protocol.Tag.Occluder)
	CollectionService:AddTag(back, Protocol.Tag.Occluder)
	block(parent, "Door", Vector3.new(2.4, 4, 0.4), cf * CFrame.new(0, 2, -d / 2 - 0.1), hex(HEX_WOOD_DARK))
	for _, s in { -1, 1 } do
		local win = block(
			parent,
			"Window",
			Vector3.new(1.8, 1.8, 0.3),
			cf * CFrame.new(s * w / 4 + s * 0.5, h * 0.62, -d / 2 - 0.1),
			hex(HEX_LANTERN)
		)
		win.CastShadow = false
	end
	block(parent, "Chimney", Vector3.new(1.4, 3, 1.4), cf * CFrame.new(w / 3, h + roofH, d / 6), hex(HEX_STONE_DARK))
end

local function lantern(parent: Instance, x: number, z: number)
	local base = CFrame.new(x, 0, z)
	block(parent, "LanternPost", Vector3.new(0.8, 6, 0.8), base * CFrame.new(0, 3, 0), hex(HEX_WOOD_DARK))
	local lamp = block(parent, "Lantern", Vector3.new(1.4, 1.6, 1.4), base * CFrame.new(0, 6.6, 0), hex(HEX_LANTERN))
	lamp.CastShadow = false
	local cap = wedge(parent, "LanternCap", Vector3.new(1.8, 0.8, 1.8), base * CFrame.new(0, 7.8, 0), hex(Lumen.Accent))
	cap.CastShadow = false
	pointLight(lamp, HEX_LANTERN, 14, 1)
end

local function tree(parent: Instance, x: number, z: number, scale: number)
	local base = CFrame.new(x, 0, z)
	block(parent, "Trunk", Vector3.new(1.2, 5, 1.2) * scale, base * CFrame.new(0, 2.5 * scale, 0), hex(HEX_WOOD_DARK))
	ball(parent, "Canopy", 6 * scale, base * CFrame.new(0, 6.5 * scale, 0), hex(HEX_LEAF))
	ball(parent, "CanopyTop", 3.6 * scale, base * CFrame.new(0.8, 9 * scale, -0.6), Color.darken(hex(HEX_LEAF), -0.08))
end

local function buildTown(m: Model)
	local decor = newModel(m, "Town", Enum.ModelStreamingMode.Default)
	local r = Hub.plazaRadius
	-- Stations sit on the clock hours; houses, lanterns and trees go between them so nothing ever
	-- stands on a station's path or in front of its counter.
	local angles: { number } = {}
	for _, id in Hub.StationOrder do
		local st = (Hub.Stations :: any)[id]
		table.insert(angles, angleOf(st.pos[1], st.pos[2]))
	end
	for i, a in angles do
		local nextA = angles[i % #angles + 1]
		local delta = (nextA - a) % (math.pi * 2)
		local mid = a + delta / 2
		local hx, hz = polar(r + HOUSE_RADIUS_PAD, mid)
		house(decor, hx, hz, 12, 10, 9)
		local t1x, t1z = polar(r + HOUSE_RADIUS_PAD - 3, mid + delta * 0.32)
		tree(decor, t1x, t1z, 1)
		local t2x, t2z = polar(r + HOUSE_RADIUS_PAD + 4, mid - delta * 0.3)
		tree(decor, t2x, t2z, 1.25)
		-- Two lanterns per gap = 12 lights in total (06 §5.2: no shadows).
		for _, f in { 0.28, 0.72 } do
			local lx, lz = polar(r - LANTERN_RADIUS_PAD, a + delta * f)
			lantern(decor, lx, lz)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Centre: the Show-off Stage and the broken Prism floating over it (07 §3.3).

local function buildCentre(m: Model)
	local landmarks = newModel(m, "Landmarks", Enum.ModelStreamingMode.Persistent)
	local sx, sz = Hub.Stage.pos[1], Hub.Stage.pos[2]
	local stageR, stageH = Hub.Stage.radius, Hub.Stage.height
	local stone = hex(Lumen.Dominant)
	-- Two shallow tiers so a hero walks up without jumping.
	solid(
		cylinder(landmarks, "StageStep", stageR * 2 + 3, stageH / 2, CFrame.new(sx, 0, sz), Color.darken(stone, 0.06))
	)
	local top = solid(cylinder(landmarks, "Stage", stageR * 2, stageH, CFrame.new(sx, 0, sz), stone))
	local trim = cylinder(landmarks, "StageTrim", stageR * 2 - 2, 0.08, CFrame.new(sx, stageH, sz), hex(Lumen.Accent))
	trim.CastShadow = false
	top:SetAttribute(Protocol.Attr.InteractId, Protocol.InteractId.Stage)
	CollectionService:AddTag(top, Protocol.Tag.Interactable) -- Show-off behaviour is Beta; the spot exists now

	local px, pz = Hub.Prism.pos[1], Hub.Prism.pos[2]
	local py = Hub.Prism.height
	local pm = newModel(landmarks, "Prism", Enum.ModelStreamingMode.Persistent)
	local crystal = hex(Palette.PrismCrystal)
	-- The big crystal: two wedge pairs make a chunky diamond; a missing chunk = "broken".
	local centre = CFrame.new(px, py, pz) * CFrame.Angles(0, math.rad(20), math.rad(6))
	local upper = wedge(pm, "Upper", Vector3.new(5, 7, 3), centre * CFrame.new(0, 3.5, -1.5), crystal)
	local upper2 = wedge(
		pm,
		"Upper2",
		Vector3.new(5, 7, 3),
		centre * CFrame.new(0, 3.5, 1.5) * CFrame.Angles(0, math.pi, 0),
		crystal
	)
	wedge(
		pm,
		"Lower",
		Vector3.new(5, 6, 3),
		centre * CFrame.new(0, -3, -1.5) * CFrame.Angles(math.pi, math.pi, 0),
		Color.darken(crystal, 0.08)
	)
	upper.Transparency = 0.1
	upper2.Transparency = 0.1
	-- The glowing heart: progress without text (04 §2.1). Neon is allowed: it is the one hub "gameplay" light.
	local core: BasePart = ball(pm, "Core", 3.2, centre, hex(Palette.LegendarySkyBeam))
	core.Material = Enum.Material.Neon
	core.CastShadow = false
	local light = pointLight(core, Palette.PrismCrystal, 18, PRISM_BASE_BRIGHTNESS)
	-- Broken-off shards drifting around it.
	for i, off in { { 6, -1, 2 }, { -5, 2, -3 }, { 2, -4, -5 } } do
		local shard = wedge(
			pm,
			"Shard" .. i,
			Vector3.new(1.6, 3, 1.6),
			CFrame.new(px + off[1], py + off[2], pz + off[3]) * CFrame.Angles(math.rad(25 * i), math.rad(40 * i), 0),
			crystal
		)
		shard.CastShadow = false
	end
	pm.PrimaryPart = core
	prism = { model = pm, core = core, light = light }
end

---------------------------------------------------------------------------------------------
-- Lumi: a small round light-spirit with a teal leaf hat, floating next to the Map.

local function buildLumi(m: Model)
	local lx, lz = Hub.Lumi.pos[1], Hub.Lumi.pos[2]
	local lm = newModel(m, "Lumi", Enum.ModelStreamingMode.Persistent)
	local look = CFrame.lookAt(Vector3.new(lx, LUMI_FLOAT_Y, lz), Vector3.new(Hub.spawn[1], LUMI_FLOAT_Y, Hub.spawn[2]))
	local body = ball(lm, "Body", 2.6, look, hex(Palette.Parchment))
	body.CastShadow = false
	local cheek = ball(lm, "Cheek", 2.1, look * CFrame.new(0, -0.5, -0.4), hex(Palette.LegendarySkyBeam))
	cheek.CastShadow = false
	for _, s in { -1, 1 } do
		local eye = ball(lm, "Eye", 0.42, look * CFrame.new(s * 0.45, 0.25, -1.15), hex(Palette.Ink))
		eye.CastShadow = false
		local leaf = wedge(
			lm,
			"Leaf",
			Vector3.new(0.3, 0.9, 1.1),
			look * CFrame.new(s * 0.55, 1.55, 0) * CFrame.Angles(0, 0, s * math.rad(-30)),
			hex(Lumen.Accent)
		)
		leaf.CastShadow = false
	end
	-- Soft glow + a little pedestal shadow so she reads as floating.
	pointLight(body, HEX_LANTERN, 10, 0.8)
	local shadow = cylinder(lm, "Shadow", 2, 0.06, CFrame.new(lx, 0.02, lz), hex(Lumen.Shadow))
	shadow.Transparency = 0.5
	shadow.CastShadow = false

	body:SetAttribute(Protocol.Attr.InteractId, Protocol.InteractId.Lumi)
	CollectionService:AddTag(body, Protocol.Tag.Interactable)
	prompt(body, "Talk", "Lumi", Hub.Lumi.talkRadius)
	lm.PrimaryPart = body
	lumiModel = lm
end

---------------------------------------------------------------------------------------------
-- Stations: one Atomic model each, an invisible anchor (tag Station) with the prompt, a counter,
-- an awning in the station color, an unnamed keeper and one prop that says what it does.

type Paint = (Color3) -> Color3

type KeeperSpec = { hex: string, lateral: number, back: number }

local function keeper(parent: Instance, f: CFrame, spec: KeeperSpec, paint: Paint)
	local body = ball(parent, "KeeperBody", 2.8, f * CFrame.new(spec.lateral, 1.6, spec.back), paint(hex(spec.hex)))
	ball(parent, "KeeperHead", 2, body.CFrame * CFrame.new(0, 2, 0), paint(hex(Palette.Parchment)))
	for _, s in { -1, 1 } do
		local eye = ball(parent, "Eye", 0.3, body.CFrame * CFrame.new(s * 0.4, 2.2, -0.95), hex(Palette.Ink))
		eye.CastShadow = false
	end
end

local function mapProps(m: Model, f: CFrame, paint: Paint)
	local top = block(
		m,
		"MapTable",
		Vector3.new(7.4, 0.6, 4.6),
		f * CFrame.new(0, 3.5, STATION_BACK) * CFrame.Angles(math.rad(15), 0, 0),
		paint(hex(HEX_WOOD_DARK))
	)
	local sheet = block(
		m,
		"MapSheet",
		Vector3.new(6.6, 0.3, 3.8),
		top.CFrame * CFrame.new(0, 0.4, 0),
		paint(hex(Palette.Parchment))
	)
	sheet.CastShadow = false
	-- Glimmerwood lit (teal), Coralcrest still a dark silhouette (05 §5.3).
	cylinder(m, "IslandLit", 1.6, 0.3, sheet.CFrame * CFrame.new(-1.4, 0.15, 0.4), paint(hex(Lumen.Accent)))
	cylinder(m, "IslandDark", 1.2, 0.3, sheet.CFrame * CFrame.new(1.6, 0.15, -0.6), hex(Palette.Disabled))
	pointLight(sheet, HEX_LANTERN, 10, 1.2)
	-- Signpost with arrows: "places to go".
	local px = f * CFrame.new(-4.6, 0, STATION_BACK + 1)
	block(m, "SignPost", Vector3.new(0.6, 8, 0.6), px * CFrame.new(0, 4, 0), paint(hex(HEX_WOOD_DARK)))
	for i, yaw in { 25, -40, 70 } do
		block(
			m,
			"SignArrow",
			Vector3.new(3, 0.8, 0.3),
			px * CFrame.new(0, 4.5 + i * 1.1, 0) * CFrame.Angles(0, math.rad(yaw), 0) * CFrame.new(1.2, 0, 0),
			paint(hex(HEX_WOOD))
		)
	end
end

local function heroProps(m: Model, f: CFrame, paint: Paint)
	-- Tailor's mannequin (switch hero) and a tall mirror (see your hero).
	local mq = f * CFrame.new(-4, 0, STATION_BACK + 1.5)
	cylinder(m, "MannequinStand", 0.5, 3, mq, paint(hex(HEX_WOOD_DARK)))
	cylinder(m, "MannequinBody", 2.2, 2.6, mq * CFrame.new(0, 3, 0), paint(hex(HEX_STONE_DARK)))
	ball(m, "MannequinHead", 1.4, mq * CFrame.new(0, 6.3, 0), paint(hex(Palette.Parchment)))
	local mirror = f * CFrame.new(4.2, 0, STATION_BACK + 3)
	block(m, "MirrorFrame", Vector3.new(3.4, 7, 0.6), mirror * CFrame.new(0, 3.5, 0), paint(hex(HEX_WOOD)))
	local glass =
		block(m, "MirrorGlass", Vector3.new(2.6, 6, 0.2), mirror * CFrame.new(0, 3.6, -0.35), hex(Palette.PrismCrystal))
	glass.Material = Enum.Material.Glass
	glass.Transparency = 0.2
end

local function stashProps(m: Model, f: CFrame, paint: Paint)
	-- A big chest with brass bands and a sleepy cat on the lid.
	local c = f * CFrame.new(0, 0, STATION_BACK + 3.5)
	solid(block(m, "Chest", Vector3.new(7, 3.4, 3.6), c * CFrame.new(0, 1.7, 0), paint(hex(HEX_WOOD))))
	block(m, "ChestLid", Vector3.new(7.2, 1, 3.8), c * CFrame.new(0, 3.9, 0), paint(hex(HEX_WOOD_DARK)))
	for _, s in { -1, 1 } do
		block(m, "ChestBand", Vector3.new(0.5, 4.6, 3.9), c * CFrame.new(s * 2.4, 2.2, 0), paint(hex(HEX_BRASS)))
	end
	block(m, "ChestLock", Vector3.new(1, 1.2, 0.3), c * CFrame.new(0, 3, -1.9), paint(hex(HEX_BRASS)))
	local cat = c * CFrame.new(1.2, 5, 0)
	ball(m, "CatBody", 2.2, cat, paint(hex(HEX_STONE_DARK)))
	ball(m, "CatHead", 1.3, cat * CFrame.new(-1.1, -0.2, -0.3), paint(hex(HEX_STONE_DARK)))
	for _, s in { -1, 1 } do
		wedge(
			m,
			"CatEar",
			Vector3.new(0.3, 0.6, 0.5),
			cat * CFrame.new(-1.2, 0.55, -0.3 + s * 0.35),
			paint(hex(HEX_STONE_DARK))
		)
	end
end

local function boardProps(m: Model, f: CFrame, paint: Paint)
	local b = f * CFrame.new(0, 0, STATION_BACK + 3)
	for _, s in { -1, 1 } do
		block(m, "BoardPost", Vector3.new(0.6, 8, 0.6), b * CFrame.new(s * 4, 4, 0), paint(hex(HEX_WOOD_DARK)))
	end
	local board = block(m, "Board", Vector3.new(8.6, 5, 0.5), b * CFrame.new(0, 4.8, 0), paint(hex(HEX_WOOD)))
	-- Pinned notes = "parties and goals live here".
	for i, off in { { -2.6, 0.8 }, { 0, 1.2 }, { 2.5, 0.6 }, { -1.3, -1.1 }, { 1.6, -1.2 } } do
		local note = block(
			m,
			"Note" .. i,
			Vector3.new(1.8, 1.6, 0.1),
			board.CFrame * CFrame.new(off[1], off[2], -0.3) * CFrame.Angles(0, 0, math.rad((i % 3 - 1) * 6)),
			paint(hex(Palette.Parchment))
		)
		note.CastShadow = false
	end
	-- The busy postman bird perched on top (it replaces the standing keeper).
	local bird = b * CFrame.new(2.6, 8, 0)
	ball(m, "BirdBody", 1.6, bird, paint(hex(Hub.Stations.board.color)))
	ball(m, "BirdHead", 1, bird * CFrame.new(-0.5, 0.9, 0), paint(hex(Hub.Stations.board.color)))
	wedge(
		m,
		"BirdBeak",
		Vector3.new(0.3, 0.3, 0.6),
		bird * CFrame.new(-0.6, 0.9, -0.6) * CFrame.Angles(0, 0, 0),
		paint(hex(HEX_BRASS))
	)
end

local function forgeProps(m: Model, f: CFrame, paint: Paint)
	local a = f * CFrame.new(-3, 0, STATION_BACK + 0.5)
	block(m, "AnvilBase", Vector3.new(1.6, 2, 1.6), a * CFrame.new(0, 1, 0), paint(hex(HEX_STONE_DARK)))
	block(
		m,
		"AnvilTop",
		Vector3.new(3.2, 0.9, 1.6),
		a * CFrame.new(0, 2.45, 0),
		paint(Color.darken(hex(HEX_STONE_DARK), 0.3))
	)
	wedge(
		m,
		"AnvilHorn",
		Vector3.new(1.6, 0.9, 1.4),
		a * CFrame.new(-2.2, 2.45, 0) * CFrame.Angles(0, math.rad(90), 0),
		paint(Color.darken(hex(HEX_STONE_DARK), 0.3))
	)
	-- Furnace with a warm mouth (station color, low brightness: never brighter than loot beams).
	local fu = f * CFrame.new(2.8, 0, STATION_BACK + 3)
	solid(block(m, "Furnace", Vector3.new(5, 5, 4), fu * CFrame.new(0, 2.5, 0), paint(hex(HEX_STONE_DARK))))
	local mouth = block(
		m,
		"FurnaceMouth",
		Vector3.new(2.4, 1.6, 0.2),
		fu * CFrame.new(0, 1.6, -2.05),
		paint(hex(Hub.Stations.forge.color))
	)
	mouth.CastShadow = false
	pointLight(mouth, Hub.Stations.forge.color, 12, 1)
	block(
		m,
		"Chimney",
		Vector3.new(1.6, 6, 1.6),
		fu * CFrame.new(1, 8, 0.8),
		paint(Color.darken(hex(HEX_STONE_DARK), 0.15))
	)
end

local function shopProps(m: Model, f: CFrame, paint: Paint)
	-- Alpha: a covered stall ("Coming soon!" comes from the client marker).
	local s = f * CFrame.new(0, 0, STATION_BACK + 2.5)
	for i, off in { -2.4, 0, 2.4 } do
		block(
			m,
			"Crate" .. i,
			Vector3.new(2, 2, 2),
			s * CFrame.new(off, 1, 0.5) * CFrame.Angles(0, math.rad(8 * i), 0),
			paint(hex(HEX_WOOD))
		)
	end
	local cloth = block(
		m,
		"Cover",
		Vector3.new(8, 0.4, 3.6),
		s * CFrame.new(0, 2.25, 0.5) * CFrame.Angles(math.rad(4), 0, 0),
		hex(Palette.Disabled)
	)
	cloth.CastShadow = false
end

local PROPS: { [string]: (Model, CFrame, Paint) -> () } = {
	map = mapProps,
	hero = heroProps,
	stash = stashProps,
	board = boardProps,
	forge = forgeProps,
	shop = shopProps,
}

-- Unnamed keepers stand behind the counter, clear of the props (local X = lateral, Z = back).
-- Lumi keeps the Map, the cat sleeps on the Stash chest and the bird sits on the Board.
local KEEPERS: { [string]: KeeperSpec } = {
	hero = { hex = "#F2A28A", lateral = 0.5, back = STATION_BACK + 2.4 },
	forge = { hex = HEX_WOOD_DARK, lateral = -3, back = STATION_BACK + 2.9 },
	shop = { hex = "#B69CFF", lateral = 0, back = STATION_BACK + 4.7 },
}

local function buildStation(m: Model, id: string)
	local st = (Hub.Stations :: any)[id]
	if st == nil then
		warn("[HubBuilder] unknown station", id)
		return
	end
	local x, z = st.pos[1], st.pos[2]
	local f = facingCentre(x, z)
	local dim = st.placeholder == true
	local disabled = hex(Palette.Disabled)
	local paint: Paint = function(c: Color3): Color3
		return if dim then c:Lerp(disabled, DIM_TOWARD_DISABLED) else c
	end

	-- Atomic: the whole station streams in at once, so the client never sees half a stall (06 §18).
	local sm = newModel(m, "Station_" .. id, Enum.ModelStreamingMode.Atomic)
	sm:SetAttribute(Protocol.Attr.StationId, id)
	sm:SetAttribute("Placeholder", dim)

	-- Rug in front of the counter: where you stand to use it (inside StationRange).
	local rug = block(
		sm,
		"Rug",
		Vector3.new(10, 0.1, 6),
		f * CFrame.new(0, 0.08, -1),
		paint(hex(st.color):Lerp(hex(Lumen.Dominant), 0.55))
	)
	rug.CastShadow = false
	if id ~= "stash" then
		solid(block(sm, "Counter", Vector3.new(8, 3, 2.4), f * CFrame.new(0, 1.5, STATION_BACK), paint(hex(HEX_WOOD))))
		block(
			sm,
			"CounterTop",
			Vector3.new(8.4, 0.4, 2.8),
			f * CFrame.new(0, 3.2, STATION_BACK),
			paint(hex(Lumen.Dominant))
		)
	end
	for _, s in { -1, 1 } do
		block(
			sm,
			"Pole",
			Vector3.new(0.6, 8, 0.6),
			f * CFrame.new(s * 4.6, 4, STATION_BACK + 4.5),
			paint(hex(HEX_WOOD_DARK))
		)
		block(
			sm,
			"PoleFront",
			Vector3.new(0.5, 6.6, 0.5),
			f * CFrame.new(s * 4.6, 3.3, STATION_BACK - 0.6),
			paint(hex(HEX_WOOD_DARK))
		)
	end
	-- Awning in the station color; the slope faces the plaza.
	wedge(
		sm,
		"Awning",
		Vector3.new(10.4, 2, 6),
		f * CFrame.new(0, 7.6, STATION_BACK + 2),
		paint(hex(st.color):Lerp(hex(Lumen.Dominant), 0.25))
	)
	block(
		sm,
		"AwningBack",
		Vector3.new(10.4, 1, 0.4),
		f * CFrame.new(0, 8.1, STATION_BACK + 5.2),
		paint(hex(Lumen.Accent))
	)

	local props = PROPS[id]
	if props then
		props(sm, f, paint)
	end
	local spec = KEEPERS[id]
	if spec then
		keeper(sm, f, spec, paint)
	end

	-- The anchor: invisible, at Hub.Stations[id].pos, carries the tag, the id and the prompt.
	local anchor = invisible(block(sm, "Anchor", Vector3.new(4, 6, 4), f * CFrame.new(0, 3, 0), hex(st.color)))
	anchor:SetAttribute(Protocol.Attr.StationId, id)
	anchor:SetAttribute(Protocol.Attr.InteractId, Protocol.InteractId.Station .. id)
	anchor:SetAttribute("Placeholder", dim)
	CollectionService:AddTag(anchor, Protocol.Tag.Station)
	prompt(anchor, if dim then "Look" else "Open", st.name, AntiCheatConfig.StationRange)
	sm.PrimaryPart = anchor

	stationAnchors[id] = anchor
	stationModels[id] = sm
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
	assert(folder ~= nil, "unreachable")
	return folder
end

function HubBuilder.Init(reg: Types.Registry)
	registry = reg
	if not PlaceKind.hosts("hub") then
		return
	end
	local parent = worldFolder()
	-- Lumen Square replaces the MVP hub stub at the same coordinates (§4).
	local old = parent:FindFirstChild("Hub")
	if old then
		old:Destroy()
	end
	-- Build detached, parent once: one replication burst instead of hundreds of small ones.
	local m = Instance.new("Model")
	m.Name = "Hub"
	m.ModelStreamingMode = Enum.ModelStreamingMode.Default
	buildGround(m)
	buildWalls(m)
	buildMarkers(m)
	buildTown(m)
	buildCentre(m)
	buildLumi(m)
	for _, id in Hub.StationOrder do
		buildStation(m, id)
	end
	m.Parent = parent
	hubModel = m
	HubBuilder.setPrismGlow(0)
end

function HubBuilder.Start()
	-- Static world: HubService drives everything that changes.
	local _ = registry
end

---------------------------------------------------------------------------------------------
-- Public API

function HubBuilder.getStationAnchor(stationId: string): BasePart?
	return stationAnchors[stationId]
end

function HubBuilder.getStationModel(stationId: string): Model?
	return stationModels[stationId]
end

-- Hub.spawn, facing the Map (04 §2.3: you come back next to the Map).
function HubBuilder.getSpawnCFrame(): CFrame
	local pos = Vector3.new(Hub.spawn[1], SPAWN_ROOT_Y, Hub.spawn[2])
	local fx, fz = Hub.spawnFacing[1], Hub.spawnFacing[2]
	return CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz))
end

function HubBuilder.getLumi(): Model?
	return lumiModel
end

-- 0..1: Hub.Prism.glowPerBiome per biome boss beaten. The global glow is the hub's shared look;
-- per-player glow is drawn by the client from the same "Glow" attribute range.
function HubBuilder.setPrismGlow(fraction: number)
	if fraction ~= fraction then
		return -- NaN
	end
	glowFraction = math.clamp(fraction, 0, 1)
	local p = prism
	if p == nil then
		return
	end
	p.core.Transparency = 0.75 - 0.65 * glowFraction
	p.light.Brightness = PRISM_BASE_BRIGHTNESS + (PRISM_GLOW_BRIGHTNESS - PRISM_BASE_BRIGHTNESS) * glowFraction
	p.light.Range = 18 + 14 * glowFraction
	p.model:SetAttribute("Glow", glowFraction)
end

-- Extras (not in the contract; reported): the fixed hub camera anchor, the "Adventure!" spot and
-- the hub model itself.
function HubBuilder.getCameraAnchor(): BasePart?
	return cameraAnchor
end

function HubBuilder.getAdventureSpot(): BasePart?
	return adventureSpot
end

function HubBuilder.getModel(): Model?
	return hubModel
end

function HubBuilder.getPrismGlow(): number
	return glowFraction
end

return HubBuilder
