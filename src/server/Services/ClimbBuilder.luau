--!strict
-- Prism Climb floor kit (docs/tech/ARCHITECTURE.md §5.24; 04 §8.2: "Rooms reuse the zone layouts, no
-- new art at launch"). A floor is a normal run of the chosen launch biome, built by that biome's
-- builder with the crack tint (Palette.PrismClimb: every biome color leans violet, gameplay colors
-- stay true), plus the crack entrance: a jagged violet tear in the world behind the start clearing,
-- flanked by two crystal spires, with the Floor number floating above it.
--
-- Doors, portals and bonus objects live in the shared run kit, so every slot function delegates to
-- GlimmerwoodBuilder (the kit owns the built slots whichever biome built them).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Climb = require(Shared.Config.Climb)
local Palette = require(Shared.Config.Palette)
local UIConfig = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)

local Glimmerwood = require(script.Parent.GlimmerwoodBuilder)
local Coralcrest = require(script.Parent.CoralcrestBuilder)
local Kit = Glimmerwood.Kit

local PC = Palette.PrismClimb

-- Art direction for the crack entrance.
local CRACK_BEHIND = 4 -- studs north (+Z) of the start clearing's back edge
local CRACK_HEIGHT = 16
local CRACK_SEGMENTS = 5
local SPIRE_OFFSET = 11 -- spires stand this far left/right of the entrance line
local FLOOR_LABEL_Y = 20

local ClimbBuilder = {}

local registry: Types.Registry

export type ClimbBuildOpts = {
	hasNext: boolean?, -- show the Next Floor portal (ZoneService: floor < Climb.MaxFloor)
	floor: number?, -- the number floating over the crack
}

local function floorLabel(parent: BasePart, floor: number)
	local gui = Instance.new("BillboardGui")
	gui.Name = "FloorLabel"
	gui.Size = UDim2.fromOffset(260, 70)
	gui.StudsOffsetWorldSpace = Vector3.new(0, FLOOR_LABEL_Y - parent.Position.Y, 0)
	gui.MaxDistance = 160
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = string.format("Floor %d", floor)
	label.TextScaled = true
	label.Font = ((Enum.Font :: any)[UIConfig.Fonts.title] or Enum.Font.FredokaOne) :: Enum.Font
	label.TextColor3 = Color.fromHex(Palette.SkillWhite)
	label.TextStrokeColor3 = Color.fromHex(PC.Shadow)
	label.TextStrokeTransparency = 0
	label.Parent = gui
	gui.Parent = parent
end

-- The crack entrance: the way IN, so it stands behind the party when they land (they walk away
-- from it toward room 1). Decor only: no collision, no queries.
local function buildCrack(model: Model, plan: Types.ZoneRunPlan, slot: number, floor: number?)
	local m = Instance.new("Model")
	m.Name = "CrackEntrance"
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local startX = Glimmerwood.getStartPoint(slot)
	local first = plan.rooms[1]
	local x = if first then first.entranceX else startX
	local z = plan.originZ + Glimmerwood.StartPadDepth + CRACK_BEHIND

	-- The dark tear: zig-zag slabs with a violet neon seam in each.
	local segH = CRACK_HEIGHT / CRACK_SEGMENTS
	local top: BasePart? = nil
	for i = 1, CRACK_SEGMENTS do
		local lean = if i % 2 == 0 then 0.35 else -0.35
		local cf = CFrame.new(x + lean * 2, segH * (i - 0.5), z) * CFrame.Angles(0, 0, lean)
		local slab = Kit.block(m, "Crack", Vector3.new(3.2, segH + 0.6, 0.6), cf, Color.fromHex(PC.Shadow))
		slab.CastShadow = false
		local seam = Kit.neon(Kit.block(m, "CrackSeam", Vector3.new(1, segH + 0.8, 0.7), cf, Color.fromHex(PC.Accent)))
		seam.Transparency = 0.15
		top = seam
	end
	if top then
		Kit.pointLight(top, Color.fromHex(PC.Accent), 24, 1.6)
		if floor then
			floorLabel(top, floor)
		end
	end

	-- Two crystal spires and a scatter of floating shards around the tear.
	for _, s in { -1, 1 } do
		local sx = x + s * SPIRE_OFFSET
		for k = 1, 3 do
			local h = 9 - k * 2
			local shard = Kit.wedge(
				m,
				"Spire",
				Vector3.new(2.2, h, 2.2),
				CFrame.new(sx + (k - 2) * 1.3, h / 2, z - (k % 2) * 1.2)
					* CFrame.Angles(0, k * 1.7, math.rad((k - 2) * 10)),
				if k == 1 then Color.fromHex(Palette.PrismCrystal) else Color.fromHex(PC.Ground)
			)
			shard.CastShadow = false
		end
	end
	for i = 1, 6 do
		local a = i / 6 * math.pi * 2
		local shard = Kit.wedge(
			m,
			"FloatingShard",
			Vector3.new(0.8, 1.6, 0.8),
			CFrame.new(x + math.cos(a) * 6, 8 + math.sin(a * 2) * 3, z + math.sin(a) * 1.5) * CFrame.Angles(a, a * 2, 0),
			Color.fromHex(PC.Accent)
		)
		Kit.neon(shard)
	end
	m.Parent = model
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ClimbBuilder.Init(reg: Types.Registry)
	registry = reg
end

function ClimbBuilder.Start()
	local _ = registry
end

---------------------------------------------------------------------------------------------
-- Public API

-- `biome` = a Climb.Biomes entry ("Glimmerwood" | "Coralcrest"); unknown biomes fall back to the
-- first one so a stale hand-off still builds a floor.
function ClimbBuilder.build(
	plan: Types.ZoneRunPlan,
	slot: number,
	liveRoomId: (planId: string) -> string,
	biome: string,
	opts: ClimbBuildOpts?
): Model
	local buildOpts = {
		tintHex = PC.Dominant,
		hasNext = if opts and opts.hasNext ~= nil then opts.hasNext else true,
	}
	local model: Model
	if biome == "Coralcrest" then
		model = Coralcrest.build(plan, slot, liveRoomId, buildOpts)
	else
		if biome ~= "Glimmerwood" then
			warn("[ClimbBuilder] unknown biome, using", Climb.Biomes[1], biome)
		end
		model = Glimmerwood.build(plan, slot, liveRoomId, buildOpts)
	end
	model:SetAttribute("ClimbFloor", if opts then opts.floor else nil)
	buildCrack(model, plan, slot, if opts then opts.floor else nil)
	return model
end

function ClimbBuilder.destroy(slot: number)
	Glimmerwood.destroy(slot)
end

function ClimbBuilder.setDoorOpen(slot: number, liveRoomId: string, open: boolean)
	Glimmerwood.setDoorOpen(slot, liveRoomId, open)
end

function ClimbBuilder.isDoorOpen(slot: number, liveRoomId: string): boolean
	return Glimmerwood.isDoorOpen(slot, liveRoomId)
end

function ClimbBuilder.setPortalsOpen(slot: number, open: boolean)
	Glimmerwood.setPortalsOpen(slot, open)
end

function ClimbBuilder.getPortal(slot: number, portalId: string): BasePart?
	return Glimmerwood.getPortal(slot, portalId)
end

function ClimbBuilder.getBonusObjects(slot: number): { BasePart }
	return Glimmerwood.getBonusObjects(slot)
end

function ClimbBuilder.removeBonusObject(part: BasePart)
	Glimmerwood.removeBonusObject(part)
end

function ClimbBuilder.getFountains(slot: number): { { x: number, z: number, roomId: string } }
	return Glimmerwood.getFountains(slot)
end

function ClimbBuilder.getStartPoint(slot: number): (number, number)
	return Glimmerwood.getStartPoint(slot)
end

function ClimbBuilder.getSpawnCFrame(x: number, z: number): CFrame
	return Glimmerwood.getSpawnCFrame(x, z)
end

-- A Coralcrest floor's tide pools / the Clatterclaw Keeper's sandbars (empty on Glimmerwood floors).
function ClimbBuilder.getTidePools(slot: number): { { number } }
	return Coralcrest.getTidePools(slot)
end

function ClimbBuilder.getSandbars(slot: number): { { number } }
	return Coralcrest.getSandbars(slot)
end

function ClimbBuilder.setFlooded(slot: number, flooded: boolean)
	Coralcrest.setFlooded(slot, flooded)
end

function ClimbBuilder.getCrystalRocks(slot: number): { { number } }
	return Glimmerwood.getCrystalRocks(slot)
end

ClimbBuilder.StartPadDepth = Glimmerwood.StartPadDepth

return ClimbBuilder
