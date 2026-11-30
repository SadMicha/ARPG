--!strict
-- Builds the placeholder world at server start (docs/tech/ARCHITECTURE.md §4, §5.10; 06 §1-§5).
-- "Toy box at golden hour": chunky Parts/WedgeParts in the biome palettes, flat SmoothPlastic,
-- Neon only on gameplay things (portal, fountain ring, boss-door frame). Everything lives under
-- Workspace.World: one Atomic Model per room (streams as a unit), the Hub, and a Persistent folder
-- of doors + the exit portal (they must exist on the client before the player reaches them).
--
-- Layout numbers all come from Config/Zones (floor top at Y = 0). Decoration placement uses a
-- fixed-seed Random so every server builds the same diorama.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Zones = require(Shared.Config.Zones)
local Palette = require(Shared.Config.Palette)
local LightingConfig = require(Shared.Config.Lighting)
local Heroes = require(Shared.Config.Heroes)
local UIConfig = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)

-- Prop colors the Palette does not list yet (reported as a contract gap). Kept at <= 60%
-- saturation so reserved gameplay colors stay the loudest thing on screen (06 §1 rule 6).
local HEX_WOOD = "#B9825A"
local HEX_WOOD_DARK = "#8A5A3C"
local HEX_STONE = "#C9C0D8"
local HEX_STONE_DARK = "#9C92B2"
local HEX_LEAF = "#3C9E7E" -- blue-leaning and darker than Mint Green (06 §2.3 rule)
local HEX_LEAF_DARK = "#2F7F6A"
local HEX_FOAM = "#F3FFFB"
local HEX_BRASS = "#C8A46E"
local HEX_ROPE = "#D9C29A"
local HEX_SKIN = "#E9B48A"
local HEX_PRISM = "#B9A6F0"
local HEX_LANTERN = "#FFD9A0"

-- Geometry constants that are art direction, not tuning (not in Config).
local SEA_TOP_Y = -2.5 -- water surface; floors sit 2.5 studs above it like toy islands
local WALL_HEIGHT = 14 -- invisible soft walls (05 §2.3 "invisible soft walls")
local WALL_THICKNESS = 2
local BOUNDS_HEIGHT = 200 -- RoomBounds parts are very tall (§4)
local DOOR_HEIGHT = 10
local SPAWN_ROOT_Y = 3.5 -- HumanoidRootPart height for a 2-stud-leg R6 hero, plus a small drop
local SHADOW_MIN_SIZE = 2 -- props smaller than this do not cast shadows (06 §5.1)
local PROMPT_DISTANCE = 12 -- statues and the Map stand (matches ZoneService pick range)
local HUB_LANTERNS = 12 -- 06 §5.2 Lumen Square: 12 lantern PointLights, no shadows
local DECOR_SEED = 20240611

local WorldBuilder = {}

type DoorRec = {
	model: Model,
	slab: BasePart,
	closedCF: CFrame,
	openCF: CFrame,
	open: boolean,
}

type PortalRec = {
	model: Model,
	gate: BasePart,
	light: PointLight,
	parts: { [BasePart]: number }, -- part -> visible transparency
	open: boolean,
}

local registry: Types.Registry
local worldFolder: Folder
local persistentFolder: Folder
local roomModels: { [string]: Model } = {}
local interactables: { [string]: BasePart } = {}
local statues: { [string]: Model } = {}
local doors: { [string]: DoorRec } = {}
local portal: PortalRec? = nil
local rng = Random.new(DECOR_SEED)

local postFx: {
	atmosphere: Atmosphere?,
	bloom: BloomEffect?,
	color: ColorCorrectionEffect?,
	sunRays: SunRaysEffect?,
} =
	{}

local function hex(h: string): Color3
	return Color.fromHex(h)
end

---------------------------------------------------------------------------------------------
-- Part helpers. Defaults are "decor": anchored, no collision/query/touch, so props never snag
-- the hero or eat clicks; floors and walls opt in with solid().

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
local function cylinder(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	pos: Vector3,
	color: Color3
): Part
	local p = block(
		parent,
		name,
		Vector3.new(height, diameter, diameter),
		CFrame.new(pos) * CFrame.Angles(0, 0, math.pi / 2),
		color
	)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function ball(parent: Instance, name: string, diameter: number, pos: Vector3, color: Color3): Part
	local p = block(parent, name, Vector3.new(diameter, diameter, diameter), CFrame.new(pos), color)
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

local function smallTilt(): CFrame
	-- Environment pieces are tilted 3-5° so the diorama reads hand-made (06 §3.1).
	local function deg(): number
		return math.rad(rng:NextNumber(3, 5)) * (if rng:NextNumber() < 0.5 then -1 else 1)
	end
	return CFrame.Angles(deg(), rng:NextNumber(0, math.pi * 2), deg())
end

local function billboardText(parent: BasePart, text: string, offsetY: number, colorHex: string, dim: boolean)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.fromOffset(220, 44)
	gui.StudsOffsetWorldSpace = Vector3.new(0, offsetY, 0)
	gui.MaxDistance = 90
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextScaled = true
	label.Font = ((Enum.Font :: any)[UIConfig.Fonts.title] or Enum.Font.FredokaOne) :: Enum.Font
	label.TextColor3 = hex(colorHex)
	label.TextTransparency = if dim then 0.25 else 0
	label.TextStrokeColor3 = hex(Palette.Ink)
	label.TextStrokeTransparency = 0
	label.Parent = gui
	gui.Parent = parent
end

---------------------------------------------------------------------------------------------
-- Room shell: floor island, foam rim, invisible soft walls with openings, a ring of rocks.

type Openings = { north: number?, south: number? } -- opening width at x = box center, 0/nil = closed

local function boxOf(b: { number }): (number, number, number, number)
	return b[1], b[2], b[3], b[4]
end

local function softWall(parent: Instance, size: Vector3, pos: Vector3)
	local w = block(parent, "SoftWall", size, CFrame.new(pos), hex(HEX_STONE))
	w.Transparency = 1
	w.CanCollide = true
	w.CastShadow = false
end

local function edgeWalls(parent: Instance, box: { number }, openings: Openings)
	local cx, cz, sx, sz = boxOf(box)
	local y = WALL_HEIGHT / 2
	local t = WALL_THICKNESS
	-- East / west: always closed.
	softWall(parent, Vector3.new(t, WALL_HEIGHT, sz + 2 * t), Vector3.new(cx + sx / 2 + t / 2, y, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, sz + 2 * t), Vector3.new(cx - sx / 2 - t / 2, y, cz))
	-- North (+Z) and south (-Z): split around the opening.
	for _, side in { "north", "south" } do
		local z = if side == "north" then cz + sz / 2 + t / 2 else cz - sz / 2 - t / 2
		local gap = (openings :: any)[side] or 0
		local full = sx + 2 * t
		if gap <= 0 then
			softWall(parent, Vector3.new(full, WALL_HEIGHT, t), Vector3.new(cx, y, z))
		else
			local seg = (full - gap) / 2
			softWall(parent, Vector3.new(seg, WALL_HEIGHT, t), Vector3.new(cx - gap / 2 - seg / 2, y, z))
			softWall(parent, Vector3.new(seg, WALL_HEIGHT, t), Vector3.new(cx + gap / 2 + seg / 2, y, z))
		end
	end
end

local function island(parent: Instance, name: string, box: { number }, ground: Color3)
	local cx, cz, sx, sz = boxOf(box)
	solid(block(parent, name, Vector3.new(sx, 4, sz), CFrame.new(cx, -2, cz), ground))
	-- A darker skirt below the lip gives the "bevelled toy" edge without extra geometry.
	block(parent, name .. "Skirt", Vector3.new(sx + 3, 4, sz + 3), CFrame.new(cx, -3.4, cz), Color.darken(ground, 0.14))
	local foam = block(
		parent,
		name .. "Foam",
		Vector3.new(sx + 7, 0.4, sz + 7),
		CFrame.new(cx, SEA_TOP_Y + 0.15, cz),
		hex(HEX_FOAM)
	)
	foam.Transparency = 0.25
	foam.CastShadow = false
end

-- Chunky rocks around the rim (outside the floor), skipping the openings.
local function rimRocks(parent: Instance, box: { number }, openings: Openings, stoneHex: string, darkHex: string)
	local cx, cz, sx, sz = boxOf(box)
	local step = 7
	local function rock(x: number, z: number, i: number)
		local h = rng:NextNumber(2.5, 6)
		local size = Vector3.new(rng:NextNumber(3.5, 6.5), h, rng:NextNumber(3.5, 6.5))
		local color = if i % 3 == 0 then hex(darkHex) else hex(stoneHex)
		local r = block(parent, "Rock", size, CFrame.new(x, h / 2 - 0.8, z) * smallTilt(), color)
		if h > 4 then
			tag(r, Protocol.Tag.Occluder)
		end
	end
	local i = 0
	-- North/south rims.
	for _, side in { "north", "south" } do
		local z = if side == "north" then cz + sz / 2 + 2 else cz - sz / 2 - 2
		local gap = (openings :: any)[side] or 0
		local x = cx - sx / 2
		while x <= cx + sx / 2 do
			if gap <= 0 or math.abs(x - cx) > gap / 2 + 3 then
				i += 1
				rock(x, z, i)
			end
			x += step
		end
	end
	-- East/west rims.
	local z = cz - sz / 2 + step / 2
	while z <= cz + sz / 2 do
		i += 1
		rock(cx + sx / 2 + 2, z, i)
		i += 1
		rock(cx - sx / 2 - 2, z, i)
		z += step
	end
end

local function roomBounds(parent: Instance, roomId: string, box: { number })
	local cx, cz, sx, sz = boxOf(box)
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

local function corridor(
	parent: Instance,
	name: string,
	x: number,
	zFrom: number,
	zTo: number,
	width: number,
	ground: Color3
)
	local len = math.abs(zFrom - zTo)
	local cz = (zFrom + zTo) / 2
	island(parent, name, { x, cz, width, len }, ground)
	local t = WALL_THICKNESS
	-- Side walls overlap the room walls by a wall thickness so there is no seam to slip through.
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x + width / 2 + t / 2, WALL_HEIGHT / 2, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(x - width / 2 - t / 2, WALL_HEIGHT / 2, cz))
end

---------------------------------------------------------------------------------------------
-- Props

local function palm(parent: Instance, x: number, z: number, lean: number)
	local trunk = hex(HEX_WOOD)
	local pos = Vector3.new(x, 0, z)
	local yaw = rng:NextNumber(0, math.pi * 2)
	local cf = CFrame.new(pos) * CFrame.Angles(0, yaw, 0)
	-- Three stacked segments, each leaning a bit more: a toy palm curve.
	for i = 0, 2 do
		local seg = cf * CFrame.Angles(math.rad(lean * (i + 1)), 0, 0) * CFrame.new(0, 1.6, 0)
		local p = block(
			parent,
			"PalmTrunk",
			Vector3.new(1.3 - i * 0.15, 3.4, 1.3 - i * 0.15),
			seg,
			if i == 1 then Color.darken(trunk, 0.1) else trunk
		)
		tag(p, Protocol.Tag.Occluder)
		cf = seg * CFrame.new(0, 1.6, 0)
	end
	for i = 1, 5 do
		local a = (i / 5) * math.pi * 2
		local leaf = wedge(
			parent,
			"PalmLeaf",
			Vector3.new(0.5, 1.4, 4.6),
			cf * CFrame.Angles(0, a, 0) * CFrame.Angles(math.rad(-20), 0, 0) * CFrame.new(0, 0, -2.3),
			hex(if i % 2 == 0 then HEX_LEAF_DARK else HEX_LEAF)
		)
		tag(leaf, Protocol.Tag.Occluder)
	end
	ball(parent, "Coconut", 0.9, (cf * CFrame.new(0.4, -0.5, 0.3)).Position, hex(HEX_WOOD_DARK))
end

local function crystalCluster(parent: Instance, x: number, z: number, colorHex: string, scale: number)
	local base = CFrame.new(x, 0, z) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local c = hex(colorHex)
	local sizes = { 3.2, 2.2, 1.6 }
	for i, h in sizes do
		local hh = h * scale
		local off = CFrame.new((i - 2) * 0.9 * scale, hh / 2 - 0.2, (i % 2) * 0.6 * scale)
		wedge(
			parent,
			"Crystal",
			Vector3.new(0.9 * scale, hh, 1.1 * scale),
			base * off * CFrame.Angles(0, 0, math.rad((i - 2) * 12)),
			if i == 2 then Color.darken(c, 0.12) else c
		)
	end
end

local function shell(parent: Instance, x: number, z: number)
	local p = ball(parent, "Shell", 1.2, Vector3.new(x, 0.15, z), hex(Palette.SunfallCove.Accent))
	p.Size = Vector3.new(1.4, 0.6, 1.2)
	p.CFrame = CFrame.new(x, 0.2, z) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
end

local function tidePool(parent: Instance, x: number, z: number, d: number)
	local rim = cylinder(
		parent,
		"TidePoolRim",
		d + 1,
		0.3,
		Vector3.new(x, 0.1, z),
		Color.darken(hex(Palette.SunfallCove.Ground), 0.12)
	)
	rim.CastShadow = false
	local water = cylinder(parent, "TidePool", d, 0.32, Vector3.new(x, 0.12, z), hex(Palette.SunfallCove.Dominant))
	water.Transparency = 0.1
end

local function scatter(
	parent: Instance,
	box: { number },
	count: number,
	margin: number,
	fn: (Instance, number, number) -> ()
)
	local cx, cz, sx, sz = boxOf(box)
	for _ = 1, count do
		local x = cx + rng:NextNumber(-sx / 2 + margin, sx / 2 - margin)
		local z = cz + rng:NextNumber(-sz / 2 + margin, sz / 2 - margin)
		-- Keep the middle lane clear: it is where the golden trail and the fights are.
		if math.abs(x - cx) < 6 then
			x += if x < cx then -6 else 6
		end
		fn(parent, x, z)
	end
end

---------------------------------------------------------------------------------------------
-- Hero statues (05 §2: Brann playable, Vela/Mox "coming soon")

local function statueFigure(parent: Instance, heroId: string, base: CFrame, dim: boolean)
	-- Figures are built facing -Z in local space; `base` turns them toward the player.
	local function col(h: string): Color3
		local c = hex(h)
		return if dim then c:Lerp(hex(Palette.Disabled), 0.7) else c
	end
	local accent = (Palette.HeroAccent :: any)[heroId] or Palette.Parchment
	local function at(x: number, y: number, z: number): CFrame
		return base * CFrame.new(x, y, z)
	end
	if heroId == "brann" then
		-- Widest silhouette: block body, big head, beard, hammer raised over the shoulder.
		block(parent, "Legs", Vector3.new(2.6, 2.4, 1.6), at(0, 1.2, 0), col(HEX_WOOD_DARK))
		block(parent, "Body", Vector3.new(3.6, 2.6, 2.2), at(0, 3.7, 0), col("#4F7FA8"))
		block(parent, "Belt", Vector3.new(3.7, 0.6, 2.3), at(0, 2.7, 0), col(HEX_BRASS))
		block(parent, "Head", Vector3.new(2.2, 2.2, 2.2), at(0, 6.1, 0), col(HEX_SKIN))
		wedge(
			parent,
			"Beard",
			Vector3.new(2.2, 1.6, 0.9),
			at(0, 5.0, -1.2) * CFrame.Angles(0, math.pi, math.pi),
			col("#C8743A")
		)
		block(parent, "Helmet", Vector3.new(2.5, 0.8, 2.5), at(0, 7.4, 0), col(HEX_BRASS))
		block(parent, "ArmL", Vector3.new(1.3, 2.4, 1.3), at(-2.5, 3.6, 0), col(HEX_SKIN))
		block(
			parent,
			"ArmR",
			Vector3.new(1.3, 2.4, 1.3),
			at(2.5, 4.4, 0) * CFrame.Angles(0, 0, math.rad(-30)),
			col(HEX_SKIN)
		)
		block(
			parent,
			"HammerHandle",
			Vector3.new(0.6, 5, 0.6),
			at(3.4, 6.2, 0) * CFrame.Angles(0, 0, math.rad(-20)),
			col(HEX_WOOD)
		)
		block(
			parent,
			"HammerHead",
			Vector3.new(2.8, 1.8, 1.8),
			at(4.2, 8.6, 0) * CFrame.Angles(0, 0, math.rad(-20)),
			col(HEX_STONE_DARK)
		)
	elseif heroId == "vela" then
		-- Slim and tall with a cape and a crossbow.
		block(parent, "Legs", Vector3.new(1.6, 2.6, 1.2), at(0, 1.3, 0), col("#5B4A7A"))
		block(parent, "Body", Vector3.new(2.2, 2.6, 1.4), at(0, 3.9, 0), col(accent))
		wedge(parent, "Cape", Vector3.new(2.4, 4, 1), at(0, 3.4, 1.1), col("#7A5BB0"))
		block(parent, "Head", Vector3.new(1.7, 1.7, 1.7), at(0, 6.1, 0), col(HEX_SKIN))
		wedge(parent, "Hood", Vector3.new(1.9, 1.2, 1.9), at(0, 7.4, 0), col("#7A5BB0"))
		block(parent, "Crossbow", Vector3.new(3.2, 0.5, 0.6), at(0, 4.2, -1.4), col(HEX_WOOD))
		block(parent, "Stock", Vector3.new(0.5, 0.5, 2.2), at(0, 4.2, -0.6), col(HEX_WOOD_DARK))
	else
		-- Mox: goggles, apron and a little robot buddy at her feet.
		block(parent, "Legs", Vector3.new(2, 2.2, 1.4), at(0, 1.1, 0), col("#4A5A6E"))
		block(parent, "Body", Vector3.new(2.8, 2.4, 1.8), at(0, 3.4, 0), col("#E08A4A"))
		block(parent, "Apron", Vector3.new(2.2, 2.2, 0.4), at(0, 3.1, -1), col(HEX_WOOD))
		block(parent, "Head", Vector3.new(2, 2, 2), at(0, 5.6, 0), col(HEX_SKIN))
		block(parent, "Goggles", Vector3.new(2.1, 0.6, 0.6), at(0, 6.0, -1), col(accent))
		block(
			parent,
			"Wrench",
			Vector3.new(0.5, 3, 0.5),
			at(1.9, 3.6, -0.4) * CFrame.Angles(0, 0, math.rad(25)),
			col(HEX_STONE_DARK)
		)
		block(parent, "Buddy", Vector3.new(1.6, 1.4, 1.6), at(-2.6, 0.7, -0.8), col(HEX_STONE))
		block(parent, "BuddyEye", Vector3.new(0.9, 0.5, 0.2), at(-2.6, 0.9, -1.65), col(accent))
		block(parent, "BuddyAntenna", Vector3.new(0.5, 1.2, 0.5), at(-2.6, 2.0, -0.8), col(HEX_BRASS))
	end
end

local function buildStatue(parent: Instance, heroId: string, pos: { number })
	local def = (Heroes :: any)[heroId]
	local playable = def ~= nil and def.playable == true
	local model = Instance.new("Model")
	model.Name = "Statue_" .. heroId
	model:SetAttribute(Protocol.Attr.HeroId, heroId)
	model.Parent = parent

	local x, z = pos[1], pos[2]
	local pedestal = solid(
		cylinder(model, "Pedestal", 6, 1.4, Vector3.new(x, 0.7, z), hex(if playable then HEX_STONE else HEX_STONE_DARK))
	)
	cylinder(model, "PedestalTop", 5, 0.3, Vector3.new(x, 1.55, z), hex(if playable then HEX_BRASS else HEX_STONE_DARK))
	model.PrimaryPart = pedestal

	-- Face the spawn (+Z) where the player arrives.
	local facing = CFrame.new(x, 1.7, z) * CFrame.Angles(0, math.pi, 0)
	statueFigure(model, heroId, facing, not playable)

	local interactId = "statue_" .. heroId
	pedestal:SetAttribute(Protocol.Attr.InteractId, interactId)
	pedestal:SetAttribute(Protocol.Attr.HeroId, heroId)
	tag(pedestal, Protocol.Tag.Interactable)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Prompt"
	prompt.ActionText = if playable then "Choose" else "Look"
	prompt.ObjectText = if def then def.name else heroId
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.MaxActivationDistance = PROMPT_DISTANCE
	prompt.Parent = pedestal

	if def then
		billboardText(pedestal, def.name, 9.5, Palette.Text, not playable)
	end
	if not playable then
		billboardText(pedestal, Heroes.ComingSoonText, 8, Palette.Disabled, true)
	end

	interactables[interactId] = pedestal
	statues[heroId] = model
end

---------------------------------------------------------------------------------------------
-- Rooms

local Rooms = Zones.Prologue.Rooms
local Doors = Zones.Prologue.Doors
local Sunfall = Palette.SunfallCove

local function roomModel(roomId: string): Model
	local m = newModel(worldFolder, roomId, Enum.ModelStreamingMode.Atomic)
	roomModels[roomId] = m
	return m
end

local function buildStart()
	local cfg = Rooms.start
	local m = roomModel("start")
	island(m, "Floor", cfg.floor, hex(Sunfall.Ground))
	local openings: Openings = { south = Doors.doorStart.width }
	edgeWalls(m, cfg.floor, openings)
	rimRocks(m, cfg.floor, openings, HEX_STONE, HEX_STONE_DARK)
	roomBounds(m, "start", cfg.bounds)
	spawnPoint(m, "start", "entrance", cfg.entrance[1], cfg.entrance[2])

	for heroId, pos in cfg.statues :: any do
		buildStatue(m, heroId, pos)
	end

	local cx, cz, sx, sz = boxOf(cfg.floor)
	palm(m, cx - sx / 2 + 4, cz + sz / 2 - 4, 6)
	palm(m, cx + sx / 2 - 4, cz + sz / 2 - 5, 8)
	palm(m, cx - sx / 2 + 5, cz - sz / 2 + 6, 7)
	palm(m, cx + sx / 2 - 5, cz - sz / 2 + 5, 5)
	scatter(m, cfg.floor, 7, 4, shell)
	tidePool(m, cx + 15, cz + 8, 4)
	-- An arrival pad where the hero drops in (05 §2 "drops in with a shockwave").
	local pad =
		cylinder(m, "ArrivalPad", 7, 0.25, Vector3.new(cfg.entrance[1], 0.05, cfg.entrance[2]), hex(Sunfall.Accent))
	pad.CastShadow = false

	-- The cracked Prism hangs in the sky over the cove (intro fly-down starts here).
	local prismCF = CFrame.new(0, 110, -70)
	for i = 1, 3 do
		local p = wedge(
			m,
			"Prism",
			Vector3.new(6, 18 - i * 3, 6),
			prismCF * CFrame.Angles(0, i * 2.1, math.rad(i * 9)) * CFrame.new(i * 1.5, 0, 0),
			Color.darken(hex(HEX_PRISM), i * 0.06)
		)
		p.CastShadow = false
	end
end

local function buildRoom1()
	local cfg = Rooms.room1
	local m = roomModel("room1")
	-- Sandy path from the start beach, through doorStart.
	corridor(
		m,
		"PathFromStart",
		0,
		Rooms.start.floor[2] - Rooms.start.floor[4] / 2,
		cfg.floor[2] + cfg.floor[4] / 2,
		Doors.doorStart.width,
		hex(Sunfall.Ground)
	)
	island(m, "Floor", cfg.floor, hex(Sunfall.Ground))
	local openings: Openings = { north = Doors.doorStart.width, south = Doors.door1.width }
	edgeWalls(m, cfg.floor, openings)
	rimRocks(m, cfg.floor, openings, HEX_STONE, HEX_STONE_DARK)
	roomBounds(m, "room1", cfg.bounds)
	spawnPoint(m, "room1", "entrance", cfg.entrance[1], cfg.entrance[2])

	local cx, cz, sx, sz = boxOf(cfg.floor)
	palm(m, cx - sx / 2 + 4, cz + sz / 2 - 5, 7)
	palm(m, cx + sx / 2 - 4, cz - 2, 6)
	palm(m, cx - sx / 2 + 5, cz - sz / 2 + 6, 8)
	crystalCluster(m, cx + sx / 2 - 6, cz + sz / 2 - 6, Sunfall.Accent, 1)
	crystalCluster(m, cx - sx / 2 + 7, cz - 4, Sunfall.Dominant, 1.2)
	crystalCluster(m, cx + sx / 2 - 7, cz - sz / 2 + 7, Sunfall.Accent, 0.9)
	tidePool(m, cx - 16, cz + 10, 5)
	tidePool(m, cx + 17, cz - 14, 3.5)
	scatter(m, cfg.floor, 9, 4, shell)
end

local function bridge(parent: Instance, zFrom: number, zTo: number, width: number)
	local len = math.abs(zFrom - zTo)
	local cz = (zFrom + zTo) / 2
	-- One invisible walkable slab keeps collision seamless; the planks above it are the look.
	local walk = solid(block(parent, "BridgeWalk", Vector3.new(width, 1, len), CFrame.new(0, -0.5, cz), hex(HEX_WOOD)))
	walk.Transparency = 1
	walk.CastShadow = false
	local t = WALL_THICKNESS
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(width / 2 + t / 2, WALL_HEIGHT / 2, cz))
	softWall(parent, Vector3.new(t, WALL_HEIGHT, len + 2 * t), Vector3.new(-width / 2 - t / 2, WALL_HEIGHT / 2, cz))

	local z = math.max(zFrom, zTo) - 1
	local i = 0
	while z > math.min(zFrom, zTo) do
		i += 1
		local plank = block(
			parent,
			"Plank",
			Vector3.new(width + (if i % 4 == 0 then -2 else 0.6), 0.6, 1.6),
			CFrame.new(0, -0.3, z) * CFrame.Angles(0, math.rad(rng:NextNumber(-3, 3)), 0),
			hex(if i % 2 == 0 then HEX_WOOD else HEX_WOOD_DARK)
		)
		plank.CastShadow = false
		z -= 1.8
	end
	-- Posts and rope rails; a few are missing or tilted: it is the *broken* bridge.
	local postZ = math.max(zFrom, zTo) - 1
	local n = 0
	while postZ > math.min(zFrom, zTo) do
		n += 1
		for _, sx in { -1, 1 } do
			local broken = (n + (if sx > 0 then 1 else 0)) % 4 == 0
			local tilt = if broken then CFrame.Angles(math.rad(18) * sx, 0, math.rad(14)) else CFrame.identity
			block(
				parent,
				"Post",
				Vector3.new(0.8, 3, 0.8),
				CFrame.new(sx * (width / 2 + 0.2), 1.2, postZ) * tilt,
				hex(HEX_WOOD_DARK)
			)
			if not broken and postZ - 4.5 > math.min(zFrom, zTo) then
				block(
					parent,
					"Rope",
					Vector3.new(0.45, 0.45, 4.5),
					CFrame.new(sx * (width / 2 + 0.2), 2.3, postZ - 2.25),
					hex(HEX_ROPE)
				)
			end
		end
		postZ -= 4.5
	end
	-- Floating plank debris beside the bridge.
	for k = 1, 4 do
		local side = if k % 2 == 0 then 1 else -1
		block(
			parent,
			"Debris",
			Vector3.new(3, 0.5, 1.4),
			CFrame.new(side * (width / 2 + 4 + k), SEA_TOP_Y + 0.2, cz + (k - 2.5) * 4) * CFrame.Angles(0, k, 0),
			hex(HEX_WOOD_DARK)
		)
	end
end

local function buildFountain(parent: Instance, roomId: string, pos: { number })
	local x, z = pos[1], pos[2]
	local m = Instance.new("Model")
	m.Name = "HealingFountain"
	m.Parent = parent
	-- Low walk-in basin: the heal triggers within Combat.Fountain.radius, so only the column collides.
	local basin = cylinder(m, "Basin", 11, 0.8, Vector3.new(x, 0.4, z), hex(HEX_STONE))
	local water = cylinder(m, "Water", 9.4, 0.85, Vector3.new(x, 0.45, z), hex(Sunfall.Dominant))
	water.Transparency = 0.15
	neon(cylinder(m, "HealRing", 11.4, 0.2, Vector3.new(x, 0.85, z), hex(Palette.MintGreen))).Transparency = 0.35
	solid(cylinder(m, "Column", 1.6, 4, Vector3.new(x, 2, z), hex(HEX_STONE_DARK)))
	cylinder(m, "Bowl", 4, 0.7, Vector3.new(x, 4.2, z), hex(HEX_STONE))
	local top = cylinder(m, "BowlWater", 3.4, 0.75, Vector3.new(x, 4.25, z), hex(Sunfall.Dominant))
	top.Transparency = 0.15
	local light = Instance.new("PointLight")
	light.Color = hex(Palette.MintGreen)
	light.Range = 12
	light.Brightness = 0.8
	light.Shadows = false
	light.Parent = top

	local id = Protocol.InteractId.Fountain .. "_" .. roomId
	basin:SetAttribute(Protocol.Attr.InteractId, id)
	basin:SetAttribute(Protocol.Attr.RoomId, roomId)
	tag(basin, Protocol.Tag.Interactable)
	interactables[id] = basin
end

local function buildRoom2()
	local cfg = Rooms.room2
	local m = roomModel("room2")
	bridge(m, Rooms.room1.floor[2] - Rooms.room1.floor[4] / 2, cfg.floor[2] + cfg.floor[4] / 2, Doors.door1.width)
	island(m, "Floor", cfg.floor, hex(Sunfall.Ground))
	local openings: Openings = { north = Doors.door1.width, south = Doors.doorBoss.width }
	edgeWalls(m, cfg.floor, openings)
	-- Cliffier room: bigger, darker rocks.
	rimRocks(m, cfg.floor, openings, HEX_STONE_DARK, Sunfall.Shadow)
	roomBounds(m, "room2", cfg.bounds)
	spawnPoint(m, "room2", "entrance", cfg.entrance[1], cfg.entrance[2])
	buildFountain(m, "room2", cfg.fountain)

	local cx, cz, sx, sz = boxOf(cfg.floor)
	crystalCluster(m, cx - sx / 2 + 6, cz + sz / 2 - 8, Sunfall.Accent, 1.4)
	crystalCluster(m, cx + sx / 2 - 6, cz + 4, Sunfall.Dominant, 1.3)
	crystalCluster(m, cx - sx / 2 + 7, cz - sz / 2 + 9, Sunfall.Dominant, 1)
	crystalCluster(m, cx + sx / 2 - 8, cz - sz / 2 + 8, Sunfall.Accent, 1.1)
	palm(m, cx + sx / 2 - 4, cz + sz / 2 - 4, 7)
	palm(m, cx - sx / 2 + 4, cz - 6, 6)
	tidePool(m, cx + 20, cz - 6, 4)
	scatter(m, cfg.floor, 8, 5, shell)
end

local function buildArena()
	local cfg = Rooms.arena
	local m = roomModel("arena")
	local roomFloor2 = Rooms.room2.floor
	-- Darker sand path to the nest: the mood shifts before the boss door.
	local nestSand = Color.lerpHex(Sunfall.Ground, Sunfall.Shadow, 0.18)
	corridor(
		m,
		"PathToNest",
		0,
		roomFloor2[2] - roomFloor2[4] / 2,
		cfg.floor[2] + cfg.floor[4] / 2,
		Doors.doorBoss.width,
		nestSand
	)
	island(m, "Floor", cfg.floor, nestSand)
	local openings: Openings = { north = Doors.doorBoss.width }
	edgeWalls(m, cfg.floor, openings)
	rimRocks(m, cfg.floor, openings, HEX_STONE_DARK, Sunfall.EnemyBody)
	roomBounds(m, "arena", cfg.bounds)
	spawnPoint(m, "arena", "entrance", cfg.entrance[1], cfg.entrance[2])
	spawnPoint(m, "arena", "boss", cfg.bossSpawn[1], cfg.bossSpawn[2])

	-- Flat floor, no pillars (01 §13); the nest is a ring of shell shards outside the floor.
	local cx, cz, sx, sz = boxOf(cfg.floor)
	local r = math.min(sx, sz) / 2 + 4
	for i = 1, 14 do
		local a = i / 14 * math.pi * 2
		local h = rng:NextNumber(5, 9)
		local shard = wedge(
			m,
			"ShellShard",
			Vector3.new(rng:NextNumber(3, 5), h, rng:NextNumber(2, 3)),
			CFrame.new(cx + math.cos(a) * r, h / 2 - 1, cz + math.sin(a) * r)
				* CFrame.Angles(0, -a + math.pi / 2, math.rad(8)),
			if i % 2 == 0 then hex(Sunfall.Accent) else Color.darken(hex(Sunfall.Accent), 0.25)
		)
		tag(shard, Protocol.Tag.Occluder)
	end
	-- Flat egg-shell bits on the floor (decals of shape, never obstacles).
	for i = 1, 6 do
		local a = i * 1.7
		local d = rng:NextNumber(10, 24)
		local bit = block(
			m,
			"ShellBit",
			Vector3.new(rng:NextNumber(1.5, 2.5), 0.3, rng:NextNumber(1, 2)),
			CFrame.new(cx + math.cos(a) * d, 0.15, cz + math.sin(a) * d) * CFrame.Angles(0, a, 0),
			hex(HEX_FOAM)
		)
		bit.CastShadow = false
	end
end

---------------------------------------------------------------------------------------------
-- Doors and the exit portal (Persistent: they must exist client-side before the player arrives)

-- Details on a door slab are welded to it, so moving the slab's CFrame carries them along.
local function rideOnSlab(slab: BasePart, part: BasePart)
	part.Anchored = false
	part.Massless = true
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = slab
	weld.Part1 = part
	weld.Parent = part
end

local function buildDoor(doorId: string, cfg: any)
	local x, z, w = cfg.pos[1], cfg.pos[2], cfg.width
	local isBoss = doorId == "doorBoss"
	local m = newModel(persistentFolder, "Door_" .. doorId, Enum.ModelStreamingMode.Persistent)
	m:SetAttribute(Protocol.Attr.DoorId, doorId)
	m:SetAttribute("Open", false)

	local stone = hex(if isBoss then HEX_STONE_DARK else HEX_STONE)
	for _, s in { -1, 1 } do
		solid(
			block(
				m,
				"Post",
				Vector3.new(2, DOOR_HEIGHT + 2, 2.4),
				CFrame.new(x + s * (w / 2 + 1), (DOOR_HEIGHT + 2) / 2, z),
				stone
			)
		)
	end
	block(m, "Lintel", Vector3.new(w + 4, 2, 2.6), CFrame.new(x, DOOR_HEIGHT + 3, z), stone)

	local closedCF = CFrame.new(x, DOOR_HEIGHT / 2, z)
	local slabColor = if isBoss then hex(Sunfall.EnemyBody) else hex(HEX_WOOD)
	local slab = solid(block(m, "Slab", Vector3.new(w, DOOR_HEIGHT, 1.2), closedCF, slabColor))
	slab:SetAttribute(Protocol.Attr.DoorId, doorId)
	tag(slab, Protocol.Tag.Door)

	if isBoss then
		-- Red frame + crab icon (05 §2 4:15): the one place danger red marks a door.
		local red = hex(Palette.DangerRed)
		for _, s in { -1, 1 } do
			neon(
				block(
					m,
					"Frame",
					Vector3.new(0.5, DOOR_HEIGHT + 1, 0.5),
					CFrame.new(x + s * (w / 2 + 0.1), (DOOR_HEIGHT + 1) / 2, z + 1.4),
					red
				)
			)
		end
		neon(block(m, "Frame", Vector3.new(w + 1, 0.5, 0.5), CFrame.new(x, DOOR_HEIGHT + 1.2, z + 1.4), red))
		-- Crab icon facing the player coming from +Z; a disc plus two claw wedges.
		local icon = cylinder(m, "CrabIcon", 3, 0.3, Vector3.zero, hex(Sunfall.Accent))
		icon.CFrame = closedCF * CFrame.new(0, 1, 0.75) * CFrame.Angles(0, math.pi / 2, 0)
		rideOnSlab(slab, icon)
		for _, s in { -1, 1 } do
			local claw = wedge(
				m,
				"CrabClaw",
				Vector3.new(0.4, 1, 1),
				closedCF * CFrame.new(s * 1.8, 2.4, 0.75),
				hex(Sunfall.Accent)
			)
			rideOnSlab(slab, claw)
		end
	else
		rideOnSlab(
			slab,
			block(m, "SlabBand", Vector3.new(w + 0.1, 0.6, 1.3), closedCF * CFrame.new(0, 2.5, 0), hex(HEX_BRASS))
		)
	end

	doors[doorId] = {
		model = m,
		slab = slab,
		closedCF = closedCF,
		-- Open = sunk into the sand: no swing arc to collide with heroes.
		openCF = closedCF * CFrame.new(0, -DOOR_HEIGHT - 0.5, 0),
		open = false,
	}
	-- The client DoorController animates the slab locally between these two.
	slab:SetAttribute("ClosedCFrame", closedCF)
	slab:SetAttribute("OpenCFrame", closedCF * CFrame.new(0, -DOOR_HEIGHT - 0.5, 0))
end

local function buildPortal()
	local cfg = Rooms.arena
	local x, z = cfg.portal[1], cfg.portal[2]
	local m = newModel(persistentFolder, "ExitPortal", Enum.ModelStreamingMode.Persistent)
	m:SetAttribute("Open", false)
	-- The stone ring on the floor is always there: it foreshadows "something opens here".
	local base = cylinder(m, "Base", 10, 0.4, Vector3.new(x, 0.2, z), hex(HEX_STONE))
	base.CastShadow = false
	local parts: { [BasePart]: number } = {}
	local stone = hex(HEX_STONE)
	for _, s in { -1, 1 } do
		parts[block(m, "Pillar", Vector3.new(1.6, 9, 1.6), CFrame.new(x + s * 4.5, 4.5, z), stone)] = 0
	end
	parts[block(m, "Arch", Vector3.new(11, 1.6, 1.8), CFrame.new(x, 9.8, z), stone)] = 0
	local gate = neon(block(m, "Gate", Vector3.new(7.4, 8.2, 0.4), CFrame.new(x, 4.9, z), hex(Palette.PlayerCyan)))
	parts[gate] = 0.2
	local core = neon(block(m, "GateCore", Vector3.new(4, 5, 0.5), CFrame.new(x, 4.9, z), hex(Palette.SkillWhite)))
	parts[core] = 0.35
	gate:SetAttribute(Protocol.Attr.InteractId, Protocol.InteractId.Portal)
	tag(gate, Protocol.Tag.Interactable)
	interactables[Protocol.InteractId.Portal] = gate

	local light = Instance.new("PointLight")
	light.Color = hex(Palette.PlayerCyan)
	light.Range = 18
	light.Brightness = 2
	light.Shadows = false
	light.Enabled = false
	light.Parent = gate

	for p in parts do
		p.Transparency = 1
	end
	portal = { model = m, gate = gate, light = light, parts = parts, open = false }
end

---------------------------------------------------------------------------------------------
-- Hub stub: Lumen Square (ROADMAP MVP). An empty plaza, a Map stand, 3 dim locked stations.

local Hub = Zones.HubStub
local LumenPal = Palette.LumenSquare

local function lantern(parent: Instance, x: number, z: number)
	block(parent, "LanternPost", Vector3.new(0.8, 6, 0.8), CFrame.new(x, 3, z), hex(HEX_WOOD_DARK))
	local lamp = block(parent, "Lantern", Vector3.new(1.4, 1.6, 1.4), CFrame.new(x, 6.6, z), hex(HEX_LANTERN))
	lamp.CastShadow = false
	local roof = wedge(parent, "LanternCap", Vector3.new(1.8, 0.8, 1.8), CFrame.new(x, 7.8, z), hex(LumenPal.Accent))
	roof.CastShadow = false
	local light = Instance.new("PointLight")
	light.Color = hex(HEX_LANTERN)
	light.Range = 14
	light.Brightness = 1
	light.Shadows = false
	light.Parent = lamp
end

local function house(parent: Instance, x: number, z: number, w: number, d: number, yaw: number)
	local cf = CFrame.new(x, 0, z) * CFrame.Angles(0, yaw, 0)
	local h = 8
	local wall = block(parent, "House", Vector3.new(w, h, d), cf * CFrame.new(0, h / 2, 0), hex(LumenPal.Dominant))
	tag(wall, Protocol.Tag.Occluder)
	-- Two wedges make a gable roof in Roof Teal.
	local roofH = 4
	local r1 = wedge(
		parent,
		"Roof",
		Vector3.new(w + 1, roofH, d / 2 + 0.5),
		cf * CFrame.new(0, h + roofH / 2, -d / 4 - 0.25) * CFrame.Angles(0, math.pi, 0),
		hex(LumenPal.Accent)
	)
	local r2 = wedge(
		parent,
		"Roof",
		Vector3.new(w + 1, roofH, d / 2 + 0.5),
		cf * CFrame.new(0, h + roofH / 2, d / 4 + 0.25),
		hex(LumenPal.Accent)
	)
	tag(r1, Protocol.Tag.Occluder)
	tag(r2, Protocol.Tag.Occluder)
	block(parent, "Door", Vector3.new(2.2, 3.6, 0.4), cf * CFrame.new(0, 1.8, -d / 2 - 0.1), hex(HEX_WOOD_DARK))
	block(parent, "Window", Vector3.new(1.6, 1.6, 0.3), cf * CFrame.new(w / 4 + 0.5, 5, -d / 2 - 0.1), hex(HEX_LANTERN))
end

local function mapStand(parent: Instance)
	local x, z = Hub.mapStand[1], Hub.mapStand[2]
	local m = Instance.new("Model")
	m.Name = "MapStand"
	m.Parent = parent
	local base = solid(block(m, "Base", Vector3.new(5, 3, 3), CFrame.new(x, 1.5, z), hex(HEX_WOOD)))
	local top = block(
		m,
		"Top",
		Vector3.new(6.4, 0.6, 4.2),
		CFrame.new(x, 3.6, z) * CFrame.Angles(math.rad(-15), 0, 0),
		hex(HEX_WOOD_DARK)
	)
	local map = block(m, "Map", Vector3.new(5.6, 0.3, 3.4), top.CFrame * CFrame.new(0, 0.4, 0), hex(Palette.Parchment))
	map.CastShadow = false
	-- One lit island on the map (Glimmerwood ✓ in 05 §5.3); the rest are dark silhouettes.
	cylinder(m, "Island", 1.4, 0.3, (map.CFrame * CFrame.new(-1.2, 0.25, 0.3)).Position, hex(LumenPal.Accent))
	cylinder(m, "IslandDark", 1.1, 0.3, (map.CFrame * CFrame.new(1.4, 0.25, -0.5)).Position, hex(Palette.Disabled))
	local glow = Instance.new("PointLight")
	glow.Color = hex(HEX_LANTERN)
	glow.Range = 10
	glow.Brightness = 1.5
	glow.Shadows = false
	glow.Parent = map

	base:SetAttribute(Protocol.Attr.InteractId, Protocol.InteractId.MapStand)
	tag(base, Protocol.Tag.Interactable)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Prompt"
	prompt.ActionText = "Adventure"
	prompt.ObjectText = "Map"
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.MaxActivationDistance = PROMPT_DISTANCE
	prompt.Parent = base
	billboardText(base, "Map", 6.5, Palette.Text, false)
	interactables[Protocol.InteractId.MapStand] = base
end

local function lockedStation(parent: Instance, st: any)
	local x, z = st.pos[1], st.pos[2]
	local dimStone = hex(LumenPal.Dominant):Lerp(hex(Palette.Disabled), 0.6)
	local m = newModel(parent, "Station_" .. st.id, Enum.ModelStreamingMode.Atomic)
	solid(block(m, "Counter", Vector3.new(7, 3, 3), CFrame.new(x, 1.5, z), dimStone))
	for _, s in { -1, 1 } do
		block(m, "Pole", Vector3.new(0.6, 5, 0.6), CFrame.new(x + s * 3.2, 5.5, z), Color.darken(dimStone, 0.15))
	end
	local roofColor = hex(LumenPal.Accent):Lerp(hex(Palette.Disabled), 0.6)
	wedge(m, "Awning", Vector3.new(8, 1.6, 4), CFrame.new(x, 8.8, z), roofColor)
	-- Padlock: chunky body + shackle (lock = "not yet", 05 §2 ~7:15).
	block(m, "LockBody", Vector3.new(1.8, 1.6, 0.8), CFrame.new(x, 4.2, z - 1.6), hex(HEX_BRASS))
	block(m, "LockShackle", Vector3.new(1.2, 1, 0.5), CFrame.new(x, 5.4, z - 1.6), hex(HEX_STONE_DARK))
	local label = block(m, "LabelAnchor", Vector3.new(1, 1, 1), CFrame.new(x, 6, z), dimStone)
	label.Transparency = 1
	billboardText(label, string.format("%s · Lv %d", st.name, st.level), 4.5, Palette.Disabled, true)
end

local function buildHub()
	local m = newModel(worldFolder, "Hub", Enum.ModelStreamingMode.Atomic)
	roomModels.hub = m
	local cx, cz, sx, sz = boxOf(Hub.floor)
	island(m, "Floor", Hub.floor, hex(LumenPal.Ground))
	-- 4 x 4 checker of plaza tiles: cheap pattern, reads as "town square".
	local tile = sx / 4
	for i = 0, 3 do
		for j = 0, 3 do
			if (i + j) % 2 == 0 then
				local t = block(
					m,
					"Tile",
					Vector3.new(tile - 0.6, 0.2, tile - 0.6),
					CFrame.new(cx - sx / 2 + tile * (i + 0.5), 0.05, cz - sz / 2 + tile * (j + 0.5)),
					hex(LumenPal.Dominant)
				)
				t.CastShadow = false
			end
		end
	end
	edgeWalls(m, Hub.floor, {})
	roomBounds(m, Hub.id, Hub.bounds)
	spawnPoint(m, Hub.id, "hub", Hub.spawn[1], Hub.spawn[2])

	-- Houses frame the plaza on three sides, lanterns ring it (12 lights total).
	house(m, cx - sx / 2 + 7, cz - sz / 2 + 6, 10, 8, math.rad(10))
	house(m, cx + sx / 2 - 7, cz - sz / 2 + 6, 10, 8, math.rad(-10))
	house(m, cx - sx / 2 + 6, cz + 6, 8, 10, math.rad(90))
	house(m, cx + sx / 2 - 6, cz + 6, 8, 10, math.rad(-90))
	-- Lanterns along the plaza edges, clear of the corner houses (HUB_LANTERNS lights in total).
	local inset = sx / 2 - 3
	local spots = {
		{ -30, inset },
		{ -15, inset },
		{ 0, inset },
		{ 15, inset },
		{ 30, inset },
		{ -15, -inset },
		{ 0, -inset },
		{ 15, -inset },
		{ inset, -18 },
		{ inset, 20 },
		{ -inset, -18 },
		{ -inset, 20 },
	}
	for i = 1, math.min(HUB_LANTERNS, #spots) do
		lantern(m, cx + spots[i][1], cz + spots[i][2])
	end
	-- Side piece: a little Prism-shard fountain (no gameplay, no Neon), off the spawn -> Map path.
	local fx, fz = cx + 18, cz + 12
	cylinder(m, "PlazaFountain", 8, 1, Vector3.new(fx, 0.5, fz), hex(LumenPal.Dominant))
	local pw = cylinder(m, "PlazaWater", 6.6, 1.05, Vector3.new(fx, 0.55, fz), hex(Sunfall.Dominant))
	pw.Transparency = 0.15
	wedge(
		m,
		"PlazaShard",
		Vector3.new(1.6, 4, 1.6),
		CFrame.new(fx, 3, fz) * CFrame.Angles(0, 0.6, math.rad(8)),
		hex(HEX_PRISM)
	)

	mapStand(m)
	for _, st in Hub.LockedStations do
		lockedStation(m, st)
	end
end

local function buildSea()
	-- One big water plane under everything (prologue and hub are islands in it). It collides so a
	-- hero that slips past a wall lands on water instead of falling into the void.
	local minX, maxX = -220, Hub.floor[1] + 140
	local minZ, maxZ = -360, 140
	local sea = solid(
		block(
			worldFolder,
			"Sea",
			Vector3.new(maxX - minX, 2, maxZ - minZ),
			CFrame.new((minX + maxX) / 2, SEA_TOP_Y - 1, (minZ + maxZ) / 2),
			hex(Sunfall.Dominant)
		)
	)
	sea.CastShadow = false
	sea.CanQuery = false
end

local function buildSpawnLocation()
	-- Roblox needs a SpawnLocation for the first character; ZoneService moves the hero to the right
	-- place once the save loads, so this only has to be somewhere valid (start entrance).
	local s = Instance.new("SpawnLocation")
	s.Name = "FirstSpawn"
	s.Anchored = true
	s.Size = Vector3.new(6, 1, 6)
	s.CFrame = CFrame.new(Rooms.start.entrance[1], -0.45, Rooms.start.entrance[2])
	s.Transparency = 1
	s.CanCollide = false
	s.CanQuery = false
	s.CanTouch = false
	s.Neutral = true
	s.Duration = 0 -- no spawn ForceField: the prologue is safe anyway
	s.Parent = worldFolder
end

---------------------------------------------------------------------------------------------
-- Lighting (06 §5)

local function findOrCreate<T>(className: string, name: string): T
	local inst = Lighting:FindFirstChild(name)
	if inst == nil or not inst:IsA(className) then
		if inst then
			inst:Destroy()
		end
		inst = Instance.new(className)
		assert(inst ~= nil, "unreachable")
		inst.Name = name
		inst.Parent = Lighting
	end
	return (inst :: any) :: T
end

local function presetTargets(name: string): any
	local preset = (LightingConfig.Presets :: any)[name] or LightingConfig.Presets.SunfallCove
	local base = LightingConfig.Baseline
	local shadow = hex(preset.ShadowHex)
	local fog = hex(preset.FogHex)
	return {
		lighting = {
			ClockTime = preset.ClockTime,
			-- Colored shadows, never black: the biome shadow tint at 40% / 60% (06 §5.1).
			Ambient = Color3.new(0, 0, 0):Lerp(shadow, base.AmbientStrength),
			OutdoorAmbient = Color3.new(0, 0, 0):Lerp(shadow, base.OutdoorAmbientStrength),
		},
		atmosphere = { Color = fog, Decay = fog:Lerp(shadow, 0.45) },
		bloom = { Intensity = preset.Bloom },
		color = { TintColor = hex(preset.TintHex) },
	}
end

local function applyBaseline()
	local base = LightingConfig.Baseline
	Lighting.GeographicLatitude = base.GeographicLatitude
	Lighting.Brightness = base.Brightness
	Lighting.ExposureCompensation = base.ExposureCompensation
	Lighting.EnvironmentDiffuseScale = base.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = base.EnvironmentSpecularScale
	Lighting.ShadowSoftness = base.ShadowSoftness
	Lighting.GlobalShadows = base.GlobalShadows
	Lighting.FogEnd = 100000 -- Atmosphere does the haze; legacy fog stays out of the way

	local atmo = findOrCreate("Atmosphere", "Atmosphere") :: Atmosphere
	atmo.Density = base.Atmosphere.Density
	atmo.Offset = base.Atmosphere.Offset
	atmo.Haze = base.Atmosphere.Haze
	atmo.Glare = base.Atmosphere.Glare
	postFx.atmosphere = atmo

	local bloom = findOrCreate("BloomEffect", "Bloom") :: BloomEffect
	bloom.Intensity = base.Bloom.Intensity
	bloom.Size = base.Bloom.Size
	bloom.Threshold = base.Bloom.Threshold
	postFx.bloom = bloom

	local cc = findOrCreate("ColorCorrectionEffect", "ColorCorrection") :: ColorCorrectionEffect
	cc.Saturation = base.ColorCorrection.Saturation
	cc.Contrast = base.ColorCorrection.Contrast
	cc.TintColor = hex(base.ColorCorrection.TintHex)
	postFx.color = cc

	local rays = findOrCreate("SunRaysEffect", "SunRays") :: SunRaysEffect
	rays.Intensity = base.SunRays.Intensity
	rays.Spread = base.SunRays.Spread
	postFx.sunRays = rays

	-- DepthOfField is off by design (everything sharp): remove one if a template added it.
	for _, child in Lighting:GetChildren() do
		if child:IsA("DepthOfFieldEffect") then
			child:Destroy()
		end
	end

	-- No skybox asset yet (AssetIds.Images has none): keep Roblox's sky, just tame the sun disc.
	local sky = findOrCreate("Sky", "Sky") :: Sky
	sky.CelestialBodiesShown = true
	sky.SunAngularSize = 14
	sky.StarCount = 0
end

local function applyPreset(name: string, seconds: number)
	local targets = presetTargets(name)
	local function go(inst: Instance?, props: { [string]: any })
		if inst == nil then
			return
		end
		if seconds <= 0 then
			for k, v in props do
				(inst :: any)[k] = v
			end
		else
			TweenService:Create(inst, TweenInfo.new(seconds, Enum.EasingStyle.Sine), props):Play()
		end
	end
	go(Lighting, targets.lighting)
	go(postFx.atmosphere, targets.atmosphere)
	go(postFx.bloom, targets.bloom)
	go(postFx.color, targets.color)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function WorldBuilder.Init(reg: Types.Registry)
	registry = reg
	local old = Workspace:FindFirstChild("World")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "World"
	worldFolder = folder
	local pers = Instance.new("Folder")
	pers.Name = "Persistent"
	pers.Parent = folder
	persistentFolder = pers

	-- Build detached, parent once: one replication burst instead of thousands of small ones.
	buildSea()
	buildStart()
	buildRoom1()
	buildRoom2()
	buildArena()
	for doorId, cfg in Doors :: any do
		buildDoor(doorId, cfg)
	end
	buildPortal()
	buildHub()
	buildSpawnLocation()
	folder.Parent = Workspace

	applyBaseline()
	applyPreset("SunfallCove", 0)
end

function WorldBuilder.Start()
	-- Nothing to connect: the world is static; ZoneService drives doors, portal and lighting.
	local _ = registry
end

---------------------------------------------------------------------------------------------
-- Public API

function WorldBuilder.getRoomModel(roomId: string): Model?
	if roomId == Zones.ArenaReplay.id then
		roomId = Zones.ArenaReplay.room
	end
	return roomModels[roomId]
end

function WorldBuilder.getInteractable(interactId: string): BasePart?
	return interactables[interactId]
end

function WorldBuilder.getStatue(heroId: string): Model?
	return statues[heroId]
end

function WorldBuilder.setDoorOpen(doorId: string, open: boolean)
	local d = doors[doorId]
	if d == nil or d.open == open then
		return
	end
	d.open = open
	-- The server jumps straight to the end state (one replicated change instead of a CFrame per
	-- frame); the client DoorController plays the slide locally, smoothly. Collision changes at
	-- once: an opening door never blocks, a closing one blocks right away (ZoneService only
	-- closes doors behind a hero, never on top of one).
	d.slab.CanCollide = not open
	d.slab.CanQuery = not open
	d.slab.CFrame = if open then d.openCF else d.closedCF
	d.slab:SetAttribute("Open", open)
	d.model:SetAttribute("Open", open)
end

-- Extra (not in the contract): current door state, so ZoneService can avoid redundant work.
function WorldBuilder.isDoorOpen(doorId: string): boolean
	local d = doors[doorId]
	return d ~= nil and d.open
end

function WorldBuilder.setPortalOpen(open: boolean)
	local p = portal
	if p == nil or p.open == open then
		return
	end
	p.open = open
	p.model:SetAttribute("Open", open)
	for part, visible in p.parts do
		part.Transparency = if open then visible else 1
	end
	p.light.Enabled = open
end

function WorldBuilder.applyLightingPreset(name: string)
	applyPreset(name, LightingConfig.TweenSeconds)
end

function WorldBuilder.getSpawnCFrame(roomId: string): CFrame
	local x: number, z: number
	if roomId == Hub.id then
		x, z = Hub.spawn[1], Hub.spawn[2]
	else
		if roomId == Zones.ArenaReplay.id then
			roomId = Zones.ArenaReplay.room
		end
		local room = (Rooms :: any)[roomId] or Rooms.start
		x, z = room.entrance[1], room.entrance[2]
	end
	-- Every room (and the hub's Map stand) lies toward -Z from its entrance.
	local pos = Vector3.new(x, SPAWN_ROOT_Y, z)
	return CFrame.lookAt(pos, pos + Vector3.new(0, 0, -1))
end

return WorldBuilder
