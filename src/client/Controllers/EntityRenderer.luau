--!strict
-- Draws server enemy records (ARCHITECTURE §3.4, §6.3; 06 §17). The server sends buffer snapshots
-- at 10 Hz on an UnreliableRemoteEvent; this controller decodes them into reused tables, keeps the
-- last three samples per entity and renders Combat.Lag.interpDelay behind server time so motion is
-- smooth even when a packet is lost. Models are pooled per typeId and built from plain Parts held
-- together by Welds to one anchored root, so moving an enemy is a single CFrame write per frame.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local Enemies = require(Shared.Config.Enemies)
local Combat = require(Shared.Config.Combat)
local Palette = require(Shared.Config.Palette)
local VFX = require(Shared.Config.VFX)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)

-- Local constants (not design numbers; reported as gaps where relevant).
local SPAWN_RISE_SECONDS = 0.4 -- enemies pop out of the sand instead of blinking in
local TOMBSTONE_SECONDS = 0.5 -- ignore stale "alive" samples of an id that just died
local FLASH_BACKUP_GAP = 0.15 -- snapshot HitFlash only flashes if no CombatEvent did recently
local PLATE_GAP = 1.2 -- studs between the model top and its nameplate
local PLATE_MAX_DISTANCE = 140
local POOL_PARK = { [1] = 30, [2] = 10, [3] = 1 }
local POOL_PREWARM = { [1] = 8, [2] = 2 }
local DEFAULT_PARK = 8

local State = Protocol.EntityState
local Flag = Protocol.EntityFlag

local EntityRenderer = {}

local registry: Types.Registry
local trove = Trove.new()

type ModelData = {
	typeId: number,
	model: Model,
	root: BasePart,
	parts: { BasePart },
	colors: { Color3 },
	materials: { Enum.Material },
	height: number,
	radius: number,
	scale: number,
	plate: BillboardGui,
	crown: TextLabel,
	hpBack: Frame,
	hpFill: Frame,
}

type View = {
	id: number,
	typeId: number,
	variant: number,
	flags: number,
	state: number,
	hpFrac: number,
	data: ModelData,
	-- three most recent samples: old (o), previous (p), current (c)
	tO: number,
	xO: number,
	zO: number,
	yawO: number,
	tP: number,
	xP: number,
	zP: number,
	yawP: number,
	tC: number,
	xC: number,
	zC: number,
	yawC: number,
	px: number, -- last rendered position (targets, VFX anchors)
	pz: number,
	stateSince: number, -- anim clock when the current state started
	spawnedAt: number,
	flashUntil: number,
	flashing: boolean,
	lastSeq: number,
	phase: number, -- per-entity anim offset so a pack does not bob in lockstep
}

local views: { [number]: View } = {}
local tombstones: { [number]: number } = {}
local pools: { [number]: Pool.Pool<ModelData> } = {}

local header: SnapshotCodec.Header = { seq = 0, chunkIndex = 0, chunkCount = 0, count = 0, time = 0 }
local decoded: { SnapshotCodec.Entity } = {}
local latestSeq = -1
local chunksSeen: { boolean } = {}
local chunksSeenCount = 0
local chunkCountForSeq = 0

local timeScale = 1
local animClock = 0
local hitStopUntil = 0
local targetId = 0

local enemyFolder: Folder
local chevron: BillboardGui

local WHITE = Color.fromHex(Palette.SkillWhite)
local INK = Color.fromHex(Palette.Ink)
local ELITE = Color.fromHex(Palette.ElitePurple)

---------------------------------------------------------------------------------------------
-- Helpers

local function hasFlag(flags: number, bit: number): boolean
	return (flags // bit) % 2 == 1
end

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function clientFx(): Folder
	local existing = Workspace:FindFirstChild("ClientFx")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "ClientFx"
	folder.Parent = Workspace
	return folder
end

-- Is seq `a` newer than `b` on a wrapping u16 counter?
local function seqNewer(a: number, b: number): boolean
	local d = (a - b) % 65536
	return d > 0 and d < 32768
end

local function lerpAngle(a: number, b: number, t: number): number
	local d = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + d * t
end

local function enemyDef(typeId: number): any
	local key = Enemies.TypeIdToKey[typeId]
	return if key then (Enemies :: any)[key] else nil
end

local function eliteScale(variant: number): number
	local mod = Enemies.Elite.Modifiers[variant]
	return if mod then mod.scale else 1
end

---------------------------------------------------------------------------------------------
-- Placeholder low-poly models (06 §3: chunky, readable silhouettes, palette colors only)

local function newData(typeId: number, radius: number): ModelData
	local model = Instance.new("Model")
	model.Name = "Enemy" .. typeId
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 1, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CastShadow = false
	root.CFrame = CFrame.identity
	root.Parent = model
	model.PrimaryPart = root

	local plate = Instance.new("BillboardGui")
	plate.Name = "Plate"
	plate.Size = UDim2.fromOffset(96, 36)
	plate.AlwaysOnTop = true
	plate.LightInfluence = 0
	plate.MaxDistance = PLATE_MAX_DISTANCE
	plate.ResetOnSpawn = false
	plate.Enabled = false
	plate.Parent = root

	local crown = Instance.new("TextLabel")
	crown.Name = "Crown"
	crown.BackgroundTransparency = 1
	crown.Size = UDim2.new(1, 0, 0, 22)
	crown.Font = Enum.Font.FredokaOne
	crown.TextSize = 18
	crown.TextColor3 = ELITE
	crown.TextStrokeColor3 = INK
	crown.TextStrokeTransparency = 0
	crown.Text = "♛"
	crown.Visible = false
	crown.Parent = plate

	local hpBack = Instance.new("Frame")
	hpBack.Name = "HpBack"
	hpBack.AnchorPoint = Vector2.new(0.5, 1)
	hpBack.Position = UDim2.fromScale(0.5, 1)
	hpBack.Size = UDim2.new(0.8, 0, 0, 8)
	hpBack.BackgroundColor3 = INK
	hpBack.BorderSizePixel = 0
	hpBack.Visible = false
	hpBack.Parent = plate
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(UI.ButtonCorner, 0)
	corner.Parent = hpBack

	local hpFill = Instance.new("Frame")
	hpFill.Name = "Fill"
	hpFill.Size = UDim2.fromScale(1, 1)
	hpFill.BackgroundColor3 = Color.fromHex(Palette.Text)
	hpFill.BorderSizePixel = 0
	hpFill.Parent = hpBack
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(UI.ButtonCorner, 0)
	fillCorner.Parent = hpFill

	return {
		typeId = typeId,
		model = model,
		root = root,
		parts = {},
		colors = {},
		materials = {},
		height = 2,
		radius = radius,
		scale = 1,
		plate = plate,
		crown = crown,
		hpBack = hpBack,
		hpFill = hpFill,
	}
end

local function addPart(
	data: ModelData,
	wedge: boolean,
	size: Vector3,
	offset: CFrame,
	hex: string,
	material: Enum.Material?
): BasePart
	local part: BasePart = if wedge then Instance.new("WedgePart") else Instance.new("Part")
	part.Size = size
	part.CFrame = offset
	part.Color = Color.fromHex(hex)
	part.Material = material or Enum.Material.SmoothPlastic
	part.Anchored = false
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- Welds (not WeldConstraints) so Model:ScaleTo scales the joint offsets for Elites.
	local weld = Instance.new("Weld")
	weld.Part0 = data.root
	weld.Part1 = part
	weld.C0 = offset
	weld.Parent = part
	part.Parent = data.model
	table.insert(data.parts, part)
	table.insert(data.colors, part.Color)
	table.insert(data.materials, part.Material)
	return part
end

local function addLegs(
	data: ModelData,
	count: number,
	sideX: number,
	y: number,
	size: Vector3,
	zs: { number },
	hex: string
)
	for i = 1, count do
		local z = zs[i]
		addPart(data, false, size, CFrame.new(sideX, y, z) * CFrame.Angles(0, 0, -0.5), hex)
		addPart(data, false, size, CFrame.new(-sideX, y, z) * CFrame.Angles(0, 0, 0.5), hex)
	end
end

-- Crystal Crab (Swarmer): small, wide, six legs, turquoise crystals on its back.
local function buildCrab(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	local P = Palette.SunfallCove
	addPart(d, false, Vector3.new(2.4, 0.9, 2.0), CFrame.new(0, 0.9, 0), P.EnemyBody)
	addPart(d, false, Vector3.new(2.0, 0.45, 1.6), CFrame.new(0, 1.5, 0.05), P.Shadow)
	addPart(d, true, Vector3.new(0.35, 0.9, 0.5), CFrame.new(-0.5, 2.1, 0.2) * CFrame.Angles(0, 0.4, 0), P.Dominant)
	addPart(d, true, Vector3.new(0.35, 1.1, 0.5), CFrame.new(0.1, 2.2, -0.1) * CFrame.Angles(0, -0.3, 0), P.Dominant)
	addPart(d, true, Vector3.new(0.35, 0.8, 0.5), CFrame.new(0.6, 2.05, 0.35) * CFrame.Angles(0, 2.6, 0), P.Dominant)
	-- claws face -Z (the model's front, matching the Shapes2D yaw convention)
	addPart(d, false, Vector3.new(0.7, 0.55, 0.8), CFrame.new(1.05, 0.85, -1.25), P.Accent)
	addPart(d, false, Vector3.new(0.7, 0.55, 0.8), CFrame.new(-1.05, 0.85, -1.25), P.Accent)
	addPart(d, true, Vector3.new(0.6, 0.35, 0.6), CFrame.new(1.05, 1.25, -1.35), P.Accent)
	addPart(d, true, Vector3.new(0.6, 0.35, 0.6), CFrame.new(-1.05, 1.25, -1.35), P.Accent)
	addLegs(d, 3, 1.55, 0.45, Vector3.new(1.1, 0.25, 0.25), { -0.6, 0.1, 0.75 }, P.EnemyBody)
	addPart(d, false, Vector3.new(0.22, 0.5, 0.22), CFrame.new(0.4, 1.55, -0.85), Palette.Parchment)
	addPart(d, false, Vector3.new(0.22, 0.5, 0.22), CFrame.new(-0.4, 1.55, -0.85), Palette.Parchment)
	addPart(d, false, Vector3.new(0.3, 0.3, 0.3), CFrame.new(0.4, 1.9, -0.85), Palette.Ink)
	addPart(d, false, Vector3.new(0.3, 0.3, 0.3), CFrame.new(-0.4, 1.9, -0.85), Palette.Ink)
	d.height = 2.6
	return d
end

-- Bristle Boar (Brute): a big, heavy block with tusks and a bristle ridge.
local function buildBrute(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	local P = Palette.SunfallCove
	addPart(d, false, Vector3.new(3.6, 2.8, 5.0), CFrame.new(0, 2.6, 0.3), P.EnemyBody)
	addPart(d, false, Vector3.new(2.6, 2.2, 2.0), CFrame.new(0, 2.5, -2.9), P.Shadow)
	addPart(d, false, Vector3.new(1.4, 1.0, 0.8), CFrame.new(0, 1.95, -4.2), P.Accent)
	addPart(
		d,
		true,
		Vector3.new(0.3, 0.9, 0.5),
		CFrame.new(0.8, 2.2, -4.1) * CFrame.Angles(math.pi, 0, 0),
		Palette.Parchment
	)
	addPart(
		d,
		true,
		Vector3.new(0.3, 0.9, 0.5),
		CFrame.new(-0.8, 2.2, -4.1) * CFrame.Angles(math.pi, 0, 0),
		Palette.Parchment
	)
	addPart(d, true, Vector3.new(0.35, 0.9, 0.7), CFrame.new(1.0, 4.0, -2.6), P.Shadow)
	addPart(d, true, Vector3.new(0.35, 0.9, 0.7), CFrame.new(-1.0, 4.0, -2.6), P.Shadow)
	addPart(d, false, Vector3.new(0.35, 0.35, 0.1), CFrame.new(0.7, 2.9, -3.92), Palette.Ink)
	addPart(d, false, Vector3.new(0.35, 0.35, 0.1), CFrame.new(-0.7, 2.9, -3.92), Palette.Ink)
	for i, z in { -1.6, -0.4, 0.8, 2.0 } do
		local h = if i == 1 then 1.1 else 0.9
		addPart(d, true, Vector3.new(0.5, h, 1.1), CFrame.new(0, 4.0 + h / 2, z), P.Shadow)
	end
	for _, x in { 1.2, -1.2 } do
		addPart(d, false, Vector3.new(0.9, 1.4, 0.9), CFrame.new(x, 0.7, -1.4), P.EnemyBody)
		addPart(d, false, Vector3.new(0.9, 1.4, 0.9), CFrame.new(x, 0.7, 2.0), P.EnemyBody)
	end
	d.height = 4.9
	return d
end

-- Old Crackshell (boss): a giant crab with a glowing magenta crack in its shell (the weak spot).
local function buildCrackshell(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	local P = Palette.SunfallCove
	local def = enemyDef(typeId)
	local weakHex = if def and def.weakSpotHex then def.weakSpotHex else Palette.WeakSpotMagenta
	addPart(d, false, Vector3.new(9, 3, 7.5), CFrame.new(0, 2.6, 0), P.EnemyBody)
	addPart(d, false, Vector3.new(8, 2.2, 6.5), CFrame.new(0, 4.6, 0.3), P.Shadow)
	addPart(d, true, Vector3.new(1.0, 2.2, 1.6), CFrame.new(-2.2, 6.8, -0.6) * CFrame.Angles(0, 0.5, 0), P.Dominant)
	addPart(d, true, Vector3.new(1.0, 2.8, 1.6), CFrame.new(0.3, 7.1, -1.0) * CFrame.Angles(0, -0.2, 0), P.Dominant)
	addPart(d, true, Vector3.new(1.0, 2.0, 1.6), CFrame.new(2.4, 6.7, 0.2) * CFrame.Angles(0, 2.4, 0), P.Dominant)
	addPart(d, false, Vector3.new(2.4, 0.6, 1.8), CFrame.new(0, 5.75, 1.9), weakHex, Enum.Material.Neon)
	for _, side in { 1, -1 } do
		addPart(d, false, Vector3.new(1.3, 1.3, 3.0), CFrame.new(4.4 * side, 2.6, -3.4), P.EnemyBody)
		addPart(d, false, Vector3.new(2.6, 2.0, 2.6), CFrame.new(4.8 * side, 2.8, -5.4), P.Accent)
		addPart(d, true, Vector3.new(2.4, 1.2, 2.2), CFrame.new(4.8 * side, 4.4, -5.5), P.Accent)
		addPart(d, false, Vector3.new(0.5, 1.6, 0.5), CFrame.new(1.3 * side, 5.2, -3.2), P.EnemyBody)
		addPart(d, false, Vector3.new(0.9, 0.9, 0.9), CFrame.new(1.3 * side, 6.3, -3.2), Palette.Parchment)
		addPart(d, false, Vector3.new(0.45, 0.45, 0.2), CFrame.new(1.3 * side, 6.3, -3.7), Palette.Ink)
	end
	addLegs(d, 3, 5.4, 1.2, Vector3.new(3.0, 0.6, 0.6), { -1.8, 0.4, 2.6 }, P.EnemyBody)
	d.height = 8
	return d
end

local function buildGeneric(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	addPart(
		d,
		false,
		Vector3.new(radius * 2, radius * 1.5, radius * 2),
		CFrame.new(0, radius * 0.75, 0),
		Palette.SunfallCove.EnemyBody
	)
	d.height = radius * 1.5
	return d
end

local BUILDERS: { [number]: (number, number) -> ModelData } = {
	[1] = buildCrab,
	[2] = buildBrute,
	[3] = buildCrackshell,
}

local function resetData(d: ModelData)
	d.model.Parent = nil
	if d.scale ~= 1 then
		d.model:ScaleTo(1)
		d.scale = 1
	end
	for i, part in d.parts do
		part.Color = d.colors[i]
		part.Material = d.materials[i]
	end
	d.plate.Enabled = false
	d.crown.Visible = false
	d.hpBack.Visible = false
end

local function poolFor(typeId: number): Pool.Pool<ModelData>
	local pool = pools[typeId]
	if pool then
		return pool
	end
	local def = enemyDef(typeId)
	local radius = if def then def.radius else 1.5
	local build = BUILDERS[typeId] or buildGeneric
	local newPool = Pool.new(function(): ModelData
		return build(typeId, radius)
	end, resetData, POOL_PARK[typeId] or DEFAULT_PARK)
	pools[typeId] = newPool
	return newPool
end

---------------------------------------------------------------------------------------------
-- Views

local function applyFlash(view: View, on: boolean)
	if view.flashing == on then
		return
	end
	view.flashing = on
	local d = view.data
	for i, part in d.parts do
		if on then
			part.Color = WHITE
			part.Material = Enum.Material.Neon
		else
			part.Color = d.colors[i]
			part.Material = d.materials[i]
		end
	end
end

local function updatePlate(view: View)
	local d = view.data
	local elite = hasFlag(view.flags, Flag.Elite)
	local boss = hasFlag(view.flags, Flag.Boss)
	if boss then
		-- The HUD boss bar shows the boss's Health; a plate would only add clutter.
		d.plate.Enabled = false
		return
	end
	local damaged = view.hpFrac < 0.999
	d.crown.Visible = elite
	if elite then
		local mod = Enemies.Elite.Modifiers[view.variant]
		d.crown.Text = if mod then "♛ " .. mod.name else "♛"
	end
	d.hpBack.Visible = damaged or elite
	d.hpFill.Size = UDim2.fromScale(math.clamp(view.hpFrac, 0, 1), 1)
	d.hpFill.BackgroundColor3 = if elite then ELITE else Color.fromHex(Palette.Text)
	d.plate.StudsOffsetWorldSpace = Vector3.new(0, d.height * d.scale + PLATE_GAP, 0)
	d.plate.Enabled = elite or damaged
end

local function placeChevron()
	local view = views[targetId]
	if view then
		chevron.Adornee = view.data.root
		chevron.StudsOffsetWorldSpace = Vector3.new(0, view.data.height * view.data.scale + PLATE_GAP + 1.4, 0)
		chevron.Enabled = true
	else
		-- Roblox accepts nil here, but the definitions type BillboardGui.Adornee as non-optional.
		(chevron :: any).Adornee = nil
		chevron.Enabled = false
	end
end

local function createView(e: SnapshotCodec.Entity, time: number): View
	local d = poolFor(e.typeId):Get()
	local scale = if hasFlag(e.flags, Flag.Elite) then eliteScale(e.variant) else 1
	if scale ~= d.scale then
		d.model:ScaleTo(scale)
		d.scale = scale
	end
	d.root.CFrame = CFrame.new(e.x, 0, e.z) * CFrame.Angles(0, e.yaw, 0)
	d.model.Parent = enemyFolder
	local view: View = {
		id = e.id,
		typeId = e.typeId,
		variant = e.variant,
		flags = e.flags,
		state = e.state,
		hpFrac = e.hpFrac,
		data = d,
		tO = time,
		xO = e.x,
		zO = e.z,
		yawO = e.yaw,
		tP = time,
		xP = e.x,
		zP = e.z,
		yawP = e.yaw,
		tC = time,
		xC = e.x,
		zC = e.z,
		yawC = e.yaw,
		px = e.x,
		pz = e.z,
		stateSince = animClock,
		spawnedAt = if e.state == State.Spawning then animClock else -math.huge,
		flashUntil = 0,
		flashing = false,
		lastSeq = latestSeq,
		phase = (e.id * 0.618) % 1 * 2 * math.pi,
	}
	views[e.id] = view
	updatePlate(view)
	if e.id == targetId then
		placeChevron()
	end
	return view
end

local function releaseView(view: View)
	if views[view.id] == view then
		views[view.id] = nil
	end
	applyFlash(view, false)
	poolFor(view.typeId):Release(view.data)
	if view.id == targetId then
		placeChevron()
	end
end

local function burstFor(typeId: number, scale: number, x: number, z: number, height: number)
	local VFXController = controller("VFXController")
	if VFXController and VFXController.deathBurst then
		local def = enemyDef(typeId)
		local radius = if def then def.radius else 1.5
		VFXController.deathBurst(Vector3.new(x, height * 0.5, z), radius * scale)
	end
end

local function killView(view: View, burst: boolean)
	tombstones[view.id] = os.clock() + TOMBSTONE_SECONDS
	if burst then
		local d = view.data
		burstFor(view.typeId, d.scale, view.px, view.pz, d.height * d.scale)
	end
	releaseView(view)
end

local function applySample(e: SnapshotCodec.Entity, time: number)
	local view: View? = views[e.id]
	if view and view.typeId ~= e.typeId then
		-- The id was recycled for a different enemy while we missed the death.
		releaseView(view)
		view = nil
	end
	if e.state == State.Dead or e.hpFrac <= 0 then
		-- Missed EntityDied (it is reliable, but order vs. snapshots is not guaranteed).
		if view then
			killView(view, true)
		end
		return
	end
	if view == nil then
		local tomb = tombstones[e.id]
		if tomb and os.clock() < tomb and e.state ~= State.Spawning then
			return -- a late sample of the enemy that just died
		end
		tombstones[e.id] = nil
		view = createView(e, time)
	end
	assert(view ~= nil, "unreachable")

	if time > view.tC then
		view.tO, view.xO, view.zO, view.yawO = view.tP, view.xP, view.zP, view.yawP
		view.tP, view.xP, view.zP, view.yawP = view.tC, view.xC, view.zC, view.yawC
		view.tC, view.xC, view.zC, view.yawC = time, e.x, e.z, e.yaw
	end
	if e.state ~= view.state then
		view.state = e.state
		view.stateSince = animClock
	end
	local platesDirty = e.hpFrac ~= view.hpFrac or e.flags ~= view.flags or e.variant ~= view.variant
	view.hpFrac = e.hpFrac
	view.variant = e.variant
	if hasFlag(e.flags, Flag.HitFlash) and view.flashUntil < os.clock() - FLASH_BACKUP_GAP then
		EntityRenderer.flash(e.id)
	end
	view.flags = e.flags
	view.lastSeq = latestSeq
	if platesDirty then
		updatePlate(view)
	end
end

local function sweepMissing()
	for _, view in views do
		if view.lastSeq ~= latestSeq then
			-- Gone from a complete snapshot: despawned (no burst) unless it was already dying.
			killView(view, view.hpFrac <= 0)
		end
	end
end

local function onSnapshot(buf: any)
	if typeof(buf) ~= "buffer" then
		return
	end
	if not SnapshotCodec.decodeHeader(buf, header) then
		return
	end
	if latestSeq < 0 or seqNewer(header.seq, latestSeq) then
		latestSeq = header.seq
		table.clear(chunksSeen)
		chunksSeenCount = 0
		chunkCountForSeq = header.chunkCount
	elseif header.seq ~= latestSeq then
		return -- an older snapshot arriving late: newer data already won
	end
	local idx = header.chunkIndex + 1
	if chunksSeen[idx] then
		return
	end
	chunksSeen[idx] = true
	chunksSeenCount += 1

	local n = SnapshotCodec.decodeInto(buf, header, decoded)
	local time = header.time
	for i = 1, n do
		applySample(decoded[i], time)
	end
	if chunksSeenCount >= chunkCountForSeq then
		sweepMissing()
	end
end

---------------------------------------------------------------------------------------------
-- Per-frame rendering

local function sampleAt(view: View, rt: number): (number, number, number)
	if rt >= view.tC then
		return view.xC, view.zC, view.yawC
	elseif rt >= view.tP then
		local span = view.tC - view.tP
		local t = if span > 1e-6 then (rt - view.tP) / span else 1
		return view.xP + (view.xC - view.xP) * t, view.zP + (view.zC - view.zP) * t, lerpAngle(view.yawP, view.yawC, t)
	elseif rt >= view.tO then
		local span = view.tP - view.tO
		local t = if span > 1e-6 then (rt - view.tO) / span else 1
		return view.xO + (view.xP - view.xO) * t, view.zO + (view.zP - view.zO) * t, lerpAngle(view.yawO, view.yawP, t)
	end
	return view.xO, view.zO, view.yawO
end

-- State-driven placeholder animation: only root offsets, so it costs one CFrame per enemy.
local function pose(view: View): (number, number, number, number)
	local t = animClock - view.stateSince
	local s = view.state
	local h = view.data.height * view.data.scale
	local y, pitch, roll, yawWobble = 0, 0, 0, 0
	local spawnT = (animClock - view.spawnedAt) / SPAWN_RISE_SECONDS
	if spawnT < 1 then
		y -= (1 - spawnT) * h
	end
	if s == State.Idle then
		y += math.sin(animClock * 2 + view.phase) * 0.05 * h
	elseif s == State.Notice then
		y += math.max(0, math.sin(math.min(t, 0.3) / 0.3 * math.pi)) * 0.25 * h
	elseif s == State.Approach then
		y += math.abs(math.sin(animClock * 9 + view.phase)) * 0.06 * h
		roll = math.sin(animClock * 9 + view.phase) * 0.06
	elseif s == State.Telegraph then
		-- Wind-up: rear back and crouch, with a tremble that grows (readable "about to hit").
		local k = math.min(1, t / 0.4)
		pitch = 0.22 * k
		y -= 0.08 * h * k
		yawWobble = math.sin(animClock * 40) * 0.03 * k
	elseif s == State.Attack then
		pitch = -0.3 * math.max(0, 1 - t / 0.25)
	elseif s == State.Recover then
		pitch = -0.12
		y -= 0.05 * h
		roll = math.sin(animClock * 1.5 + view.phase) * 0.05
	elseif s == State.Stunned then
		yawWobble = math.sin(animClock * 6) * 0.25
		roll = math.sin(animClock * 5) * 0.08
	elseif s == State.Roar then
		pitch = 0.45 * math.min(1, t / 0.3)
		yawWobble = math.sin(animClock * 35) * 0.05
		y += 0.05 * h
	end
	return y, pitch, roll, yawWobble
end

local function onRender(dt: number)
	animClock += dt * timeScale
	local nowClock = os.clock()
	local frozen = nowClock < hitStopUntil
	local rt = Workspace:GetServerTimeNow() - Combat.Lag.interpDelay
	for _, view in views do
		if view.flashing and nowClock >= view.flashUntil then
			applyFlash(view, false)
		end
		if frozen then
			continue
		end
		local x, z, yaw = sampleAt(view, rt)
		view.px, view.pz = x, z
		local y, pitch, roll, yawWobble = pose(view)
		view.data.root.CFrame = CFrame.new(x, y, z)
			* CFrame.Angles(0, yaw + yawWobble, 0)
			* CFrame.Angles(pitch, 0, roll)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- Fills `out` with AutoAim.Candidate records (tables are reused) and returns the count.
function EntityRenderer.getTargets(out: { any }): number
	local n = 0
	for _, view in views do
		if view.hpFrac > 0 then
			n += 1
			local c = out[n]
			if c == nil then
				c = { id = 0, x = 0, z = 0, r = 0, hp = 0, isBoss = false }
				out[n] = c
			end
			c.id = view.id
			c.x = view.px
			c.z = view.pz
			c.r = view.data.radius * view.data.scale
			c.hp = view.hpFrac
			c.isBoss = hasFlag(view.flags, Flag.Boss)
		end
	end
	return n
end

-- Body center of the enemy as currently drawn (damage numbers, sounds, VFX anchors).
function EntityRenderer.getPosition(id: number): Vector3?
	local view = views[id]
	if view == nil then
		return nil
	end
	local d = view.data
	return Vector3.new(view.px, d.height * d.scale * 0.6, view.pz)
end

-- Top of the model (damage numbers float from here).
function EntityRenderer.getHeight(id: number): number?
	local view = views[id]
	if view == nil then
		return nil
	end
	return view.data.height * view.data.scale
end

function EntityRenderer.getModel(id: number): Model?
	local view = views[id]
	return if view then view.data.model else nil
end

function EntityRenderer.flash(id: number)
	local view = views[id]
	if view == nil then
		return
	end
	view.flashUntil = os.clock() + VFX.HitFlashSeconds
	applyFlash(view, true)
end

function EntityRenderer.getAggroCount(): number
	local n = 0
	for _, view in views do
		if hasFlag(view.flags, Flag.Aggro) then
			n += 1
		end
	end
	return n
end

-- Extension (contract gap): local hit-stop freeze for crits / Super hits (01 §7).
function EntityRenderer.hitStop(seconds: number)
	hitStopUntil = math.max(hitStopUntil, os.clock() + seconds)
end

-- Extension (contract gap): the white chevron over the current auto-aim target (01 §4).
function EntityRenderer.setTarget(id: number)
	if id == targetId then
		return
	end
	targetId = id
	placeChevron()
end

-- Extension (contract gap): VFX/Audio pick the hit material sound by archetype.
function EntityRenderer.getTypeId(id: number): number
	local view = views[id]
	return if view then view.typeId else 0
end

function EntityRenderer.isBoss(id: number): boolean
	local view = views[id]
	return view ~= nil and hasFlag(view.flags, Flag.Boss)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function EntityRenderer.Init(reg: Types.Registry)
	registry = reg
	local fx = clientFx()
	local folder = Instance.new("Folder")
	folder.Name = "Enemies"
	folder.Parent = fx
	enemyFolder = folder
	trove:Add(folder)

	chevron = Instance.new("BillboardGui")
	chevron.Name = "TargetChevron"
	chevron.Size = UDim2.fromOffset(28, 22)
	chevron.AlwaysOnTop = true
	chevron.LightInfluence = 0
	chevron.Enabled = false
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.Text = "▼"
	label.TextColor3 = WHITE
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0
	label.Parent = chevron
	chevron.Parent = folder

	for typeId, count in POOL_PREWARM do
		poolFor(typeId):Prewarm(count)
	end
end

function EntityRenderer.Start()
	local remotes = Remotes.wait()
	trove:Connect(remotes.Snapshots.OnClientEvent, onSnapshot)
	trove:Connect(RunService.RenderStepped, onRender)

	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.EntityDied, function(ev)
		local id = ev.id
		local view = if type(id) == "number" then views[id] else nil
		if view then
			killView(view, true)
		elseif type(id) == "number" and type(ev.x) == "number" and type(ev.z) == "number" then
			tombstones[id] = os.clock() + TOMBSTONE_SECONDS
			local def = enemyDef(ev.typeId)
			local scale = if ev.elite then eliteScale(1) else 1
			local height = if def then def.radius * 2 else 2
			burstFor(ev.typeId, scale, ev.x, ev.z, height * scale)
		end
	end))
	trove:Add(StateEvents.on(E.TimeScale, function(ev)
		if type(ev.scale) == "number" then
			timeScale = math.clamp(ev.scale, 0, 1)
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		-- A new area: anything still drawn belongs to the old one.
		for _, view in views do
			releaseView(view)
		end
	end))

	trove:Connect(Players.LocalPlayer.CharacterRemoving, function()
		EntityRenderer.setTarget(0)
	end)
	trove:Add(function()
		for _, view in views do
			releaseView(view)
		end
		for _, pool in pools do
			pool:Destroy()
		end
		table.clear(pools)
	end)
end

function EntityRenderer.Destroy()
	trove:Clean()
end

return EntityRenderer
