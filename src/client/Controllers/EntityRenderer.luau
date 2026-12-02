--!strict
-- Draws server entity records (ARCHITECTURE §3.4-§3.6, §6.3; 06 §17). The server sends buffer
-- snapshots at 10 Hz on an UnreliableRemoteEvent; this controller decodes them into reused tables,
-- keeps the last three samples per entity and renders Combat.Lag.interpDelay behind server time so
-- motion is smooth even when a packet is lost. Models are pooled per typeId and built from plain
-- Parts held together by Welds to one anchored root, so moving an entity is a single CFrame write
-- per frame (animation is root offsets only).
--
-- [v2]
-- - The 7 shared enemy rigs (Config/Enemies.Rigs) in their Glimmerwood skins (dark desaturated
--   bodies, magenta weak spots), the mini-bosses Bristleback and Puffcap Mother as scaled rigs with
--   their own decorations, and Old Thornhorn. Bosses and mini-bosses carry a name nameplate;
--   Elites a purple crown + modifier name. The prologue crab, boar and Old Crackshell are unchanged.
-- - Summons (Config/Summons, typeId 20+) travel in the same snapshots with the Summon flag and are
--   interpolated exactly like enemies. SummonSpawned names the owner: a ground ring in the owner's
--   party color (you = Player Cyan, allies = Palette.Party at 60%). Mega Gizmo = snapshot variant 1.
-- - Projectiles are never streamed (§3.6): the Projectiles remote sends one spawn (a path of
--   straight hops + speed) and one end per projectile; pooled bolts fly the path locally.
-- - Dizzy (Old Thornhorn hit a crystal rock) spins stars over the boss.
--
-- [v3]
-- - The 7 Coralcrest Shellfolk skins on the same rig pools (dark bodies, coral/sand accents, shells
--   where Glimmerwood grows mushrooms, magenta weak spots) plus one small biome prop per rig.
-- - Sir Pinchington (Brute rig: giant claws, shell helmet), Grand Puffer (Bomber rig: spikes, fins)
--   and Queen Clatterclaw (a giant crab with a shell castle on her back). Crack Keepers reuse their
--   boss rig, tinted Enemies[key].tintHex with glowing violet crack lines. Shielded records wear a
--   pale shell bubble. The Decoy summon is a star-glass copy of Vela.
-- - Prism Climb "Big Ones": every enemy is drawn Twist.enemyScale bigger (ClientState.twist()).
-- - Projectiles fly with Logic/ProjectilePath.pointAt (no allocation per frame): Vela's StarBolt,
--   BigStarBolt (fat, pale star glints), HopBolt, and the enemy Bubble and Spike (red, Ember core).
-- - Settings: reduceFlashes softens and rate-limits hit flashes; allyVfx scales allies' bolts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local ProjectilePath = require(Shared.Logic.ProjectilePath)
local Twists = require(Shared.Logic.Twists)
local Climb = require(Shared.Config.Climb)
local Enemies = require(Shared.Config.Enemies)
local Summons = require(Shared.Config.Summons)
local Combat = require(Shared.Config.Combat)
local Budgets = require(Shared.Config.Budgets)
local Palette = require(Shared.Config.Palette)
local VFX = require(Shared.Config.VFX)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)
local Widgets = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("Widgets"))

-- Local constants (not design numbers; reported as gaps where relevant).
-- Grouped in one table: this file sits near Luau's 200-locals-per-scope limit.
local K = {
	SPAWN_RISE_SECONDS = 0.4, -- enemies pop out of the ground instead of blinking in
	SUMMON_DROP_STUDS = 3, -- summons drop in from above instead
	TOMBSTONE_SECONDS = 0.5, -- ignore stale "alive" samples of an id that just died
	FLASH_BACKUP_GAP = 0.15, -- snapshot HitFlash only flashes if no CombatEvent did recently
	PLATE_GAP = 1.2, -- studs between the model top and its nameplate
	PLATE_MAX_DISTANCE = 140,
	STALE_SNAPSHOT_SECONDS = 2, -- no snapshot this long: whatever is drawn left with the area
	BLINK_HZ = 8, -- Bomber body blink while its pop is telegraphed
	SUPPORT_HOVER = 1.2, -- studs a lantern keeper floats (× its rig unit)
	SUMMON_RING_SCALE = 1.35, -- owner ring radius × the summon's radius
	OWN_RING_TRANSPARENCY = 0.25,
	DIZZY_STARS = 3,
	DIZZY_SPIN_HZ = 0.8,
	PROJECTILE_Y_PLAYER = 2.5, -- chest height of a hero
	PROJECTILE_Y_ENEMY = 2.2,
	PROJECTILE_SPIN = 18, -- rad/s, the wrench tumbles
	DEFAULT_PARK = 8,
	REDUCED_FLASH_GAP = 0.25, -- reduceFlashes: at most one hit flash per entity per this many seconds
	REDUCED_FLASH_MIX = 0.45, -- ... and a soft lighten instead of a full white neon flash
	SHIELD_BUBBLE_SCALE = 1.25, -- bubble diameter × the model's widest radius × 2
	SHIELD_BUBBLE_TRANSPARENCY = 0.65,
	KEEPER_TINT = 0.45, -- how far a Keeper's body leans toward its crack tint
	DECOY_TRANSPARENCY = 0.35, -- star glass: see-through, so nobody mistakes it for Vela
	-- Nameplates, elite crowns and the target chevron use the UI's heavy geometric sans
	-- (Montserrat Black, UI_STYLE §3), like the reference's world text.
	WORLD_FONT = Font.new(UI.Fonts.uiFamily, Enum.FontWeight.Heavy, Enum.FontStyle.Normal),
}
local POOL_PARK: { [number]: number } = {
	[1] = 30,
	[2] = 10,
	[3] = 1,
	[4] = 30,
	[11] = 1,
	[12] = 1,
	[13] = 1,
	[21] = 12,
	-- [v3] Hermit Crabs come in swarms; bosses, mini-bosses and Keepers are one at a time.
	[30] = 30,
	[37] = 1,
	[38] = 1,
	[39] = 1,
	[40] = 1,
	[41] = 1,
}
local POOL_PREWARM: { [number]: number } = { [1] = 8, [2] = 2 }
-- [v3]

local State = Protocol.EntityState
local Flag = Protocol.EntityFlag
local PKind = Protocol.ProjectileKind

local EntityRenderer = {}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

-- [art] A bone of a skinned enemy mesh that the code animates (legs walk, mandibles bite).
type MeshBone = {
	bone: Bone,
	kind: string, -- "leg" | "mandible"
	side: number, -- +1 left, -1 right
	phase: number, -- tripod gait group: 0 or pi
	swing: Vector3, -- the mesh's side axis in the bone's own frame (legs swing around it)
	yaw: Vector3, -- the mesh's up axis in the bone's own frame (mandibles open around it)
}

type ModelData = {
	typeId: number,
	model: Model,
	root: BasePart,
	parts: { BasePart },
	colors: { Color3 },
	materials: { Enum.Material },
	height: number, -- studs at scale 1 (rig unit already applied)
	radius: number,
	scale: number, -- dynamic Model:ScaleTo factor (Elite modifier, Mega Gizmo)
	unit: number, -- rig unit baked into the geometry (mini-bosses are big rigs)
	rig: string,
	hover: number, -- studs above the floor (Support floats)
	pivot: number, -- studs above the root the body tilts around (Bomber rolls around its centre)
	plate: BillboardGui,
	crown: TextLabel,
	nameLabel: TextLabel,
	hpBack: Frame,
	hpFill: Frame,
	ring: BasePart?, -- summons: owner party-color ring (not in `parts`: never flashes)
	bubble: BasePart?, -- [v3] Shielded shell bubble, built on first use (not in `parts` either)
	bones: { MeshBone }?, -- [art] skinned mesh enemies (AssetIds.Models); nil = code-built rig
}

type View = {
	id: number,
	typeId: number,
	variant: number,
	flags: number,
	state: number,
	hpFrac: number,
	data: ModelData,
	summonKind: string?, -- Config/Summons key; nil = enemy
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
	tint: number, -- 0 = own colors, 1 = hit flash, 2 = Bomber blink
	lastSeq: number,
	phase: number, -- per-entity anim offset so a pack does not bob in lockstep
	roll: number, -- Bomber: accumulated rolling angle
	dizzyUntil: number, -- os.clock(); stars while > now
	stars: { BasePart }?,
	gait: number, -- [art] leg cycle angle of a skinned mesh enemy (advances with distance walked)
}

local views: { [number]: View } = {}
local tombstones: { [number]: number } = {}
local pools: { [number]: Pool.Pool<ModelData> } = {}
local summonOwners: { [number]: number } = {} -- entity id -> owner userId (SummonSpawned)
local dizzyPending: { [number]: number } = {} -- Dizzy that arrived before the boss was drawn

local header: SnapshotCodec.Header = { seq = 0, chunkIndex = 0, chunkCount = 0, count = 0, time = 0 }
local decoded: { SnapshotCodec.Entity } = {}
local latestSeq = -1
local chunksSeen: { boolean } = {}
local chunksSeenCount = 0
local chunkCountForSeq = 0
local lastSnapshotAt = 0

local timeScale = 1
local twistScale = 1 -- [v3] Prism Climb "Big Ones": every enemy drawn this much bigger
local reduceFlashes = false
local allyOpacity = VFX.AllyOpacity
local animClock = 0
local hitStopUntil = 0
local targetId = 0

local enemyFolder: Folder
local chevron: BillboardGui
local starPool: Pool.Pool<BasePart>

local WHITE = Color.fromHex(Palette.SkillWhite)
local INK = Color.fromHex(Palette.Ink)
local ELITE = Color.fromHex(Palette.ElitePurple)
local RED = Color.fromHex(Palette.DangerRed)
local CYAN = Color.fromHex(Palette.PlayerCyan)
local ENEMY_RED = Color.fromHex(Palette.DangerRed) -- enemy Health, like the reference plates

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

local function summonKey(typeId: number): string?
	return Summons.TypeIdToKey[typeId]
end

local function summonDef(typeId: number): any
	local key = summonKey(typeId)
	return if key then (Summons :: any)[key] else nil
end

local function defRadius(typeId: number): number
	local def = enemyDef(typeId) or summonDef(typeId)
	return if def and type(def.radius) == "number" then def.radius else 1.5
end

local function modifierScale(variant: number): number
	local mod = Enemies.Elite.Modifiers[variant]
	return if mod then mod.scale else 1
end

-- Model:ScaleTo factor on top of the rig unit: Elite / mini-boss modifier, Mega Gizmo, and [v3] the
-- Big Ones Twist (enemies only: summons belong to the players).
local function dynamicScale(typeId: number, flags: number, variant: number): number
	if hasFlag(flags, Flag.Summon) or summonKey(typeId) ~= nil then
		if variant <= 0 then
			return 1
		end
		local def = summonDef(typeId)
		local mega = def and def.mega
		return if mega and type(mega.scale) == "number" then mega.scale else 1
	end
	local scale = twistScale
	if variant > 0 and (hasFlag(flags, Flag.Elite) or hasFlag(flags, Flag.Boss)) then
		scale *= modifierScale(variant)
	end
	return scale
end

-- [v3] The current climb's Twist record (nil outside Prism Climb or below Climb.TwistFromFloor).
local function currentTwist(): Twists.Twist?
	local ev = ClientState.twist()
	local id = if ev then ev.twistId else nil
	return if type(id) == "string" then (Climb.Twists :: any)[id] else nil
end

-- Palette.Party color for a summon owner: you = cyan, party members by their colorIndex.
local function ownerColor(userId: number): (Color3, boolean)
	if userId == localPlayer.UserId then
		return CYAN, true
	end
	local party = ClientState.party()
	if party then
		for _, m in party.members do
			if m.userId == userId then
				local hex = Palette.Party[m.colorIndex] or Palette.Party[1]
				return Color.fromHex(hex), false
			end
		end
	end
	return Color.fromHex(Palette.Party[1]), false
end

---------------------------------------------------------------------------------------------
-- Placeholder low-poly models (06 §3: chunky, readable silhouettes, palette colors only)

local function newData(typeId: number, radius: number): ModelData
	local model = Instance.new("Model")
	model.Name = "Entity" .. typeId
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
	plate.Size = UDim2.fromOffset(150, 52)
	plate.AlwaysOnTop = true
	plate.LightInfluence = 0
	plate.MaxDistance = K.PLATE_MAX_DISTANCE
	plate.ResetOnSpawn = false
	plate.Enabled = false
	plate.Parent = root

	local crown = Instance.new("TextLabel")
	crown.Name = "Crown"
	crown.BackgroundTransparency = 1
	crown.Size = UDim2.new(1, 0, 0, 20)
	crown.FontFace = K.WORLD_FONT
	crown.TextSize = 18
	crown.TextColor3 = ELITE
	crown.TextStrokeColor3 = INK
	crown.TextStrokeTransparency = 0
	crown.Text = "👑"
	crown.Visible = false
	crown.Parent = plate

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "Name"
	nameLabel.BackgroundTransparency = 1
	nameLabel.Position = UDim2.fromOffset(0, 18)
	nameLabel.Size = UDim2.new(1, 0, 0, 22)
	nameLabel.FontFace = K.WORLD_FONT
	nameLabel.TextSize = 20
	nameLabel.TextColor3 = Color.fromHex(Palette.Text)
	nameLabel.TextStrokeColor3 = INK
	nameLabel.TextStrokeTransparency = 0
	nameLabel.Visible = false
	nameLabel.Parent = plate

	local hpBack = Instance.new("Frame")
	hpBack.Name = "HpBack"
	hpBack.AnchorPoint = Vector2.new(0.5, 1)
	-- The same bar anatomy as the HUD's Health bar (Widgets.bar): Ink outline, dark trough, a fill
	-- with a light top line and a dark bottom band (UI_STYLE §1.13).
	hpBack.Position = UDim2.new(0.5, 0, 1, -2)
	hpBack.Size = UDim2.new(0.6, 0, 0, 12)
	hpBack.BorderSizePixel = 0
	hpBack.Visible = false
	hpBack.Parent = plate
	Widgets.barTrough(hpBack)
	local hpStroke = Instance.new("UIStroke")
	hpStroke.Color = INK
	hpStroke.Thickness = 2
	hpStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	hpStroke.Parent = hpBack

	local hpFill = Instance.new("Frame")
	hpFill.Name = "Fill"
	hpFill.Size = UDim2.fromScale(1, 1)
	hpFill.BackgroundColor3 = ENEMY_RED
	hpFill.BorderSizePixel = 0
	hpFill.Parent = hpBack
	Widgets.barFace(hpFill, 2)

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
		unit = 1,
		rig = "",
		hover = 0,
		pivot = 0,
		plate = plate,
		crown = crown,
		nameLabel = nameLabel,
		hpBack = hpBack,
		hpFill = hpFill,
		ring = nil,
		bubble = nil,
		bones = nil,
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

---------------------------------------------------------------------------------------------
-- [v2] Shared rigs. Geometry is authored in "rig units" (the rig's own radius below); `piece`
-- multiplies sizes and offsets by data.unit, so a mini-boss is the same rig built bigger.

-- trim = the biome's small decoration color (Glimmerwood mushroom caps, Coralcrest shells);
-- crack = [v3] Keeper crack-line color ("" = none).
type Skin = { body: string, accent: string, weak: string, shade: string, trim: string, biome: string, crack: string }

-- Authored radius of each rig: unit = Config radius / this.
local RIG_RADIUS: { [string]: number } = {
	Swarmer = 1.2,
	Brute = 2.6,
	Shooter = 1.5,
	Charger = 2.0,
	Bomber = 1.4,
	Support = 1.4,
	Spawner = 3.0,
	Boss = 5.0,
}

local function piece(
	d: ModelData,
	shape: string, -- "block" | "wedge" | "ball" | "cyl" (cylinder axis = local X)
	size: Vector3,
	pos: Vector3,
	hex: string,
	rot: CFrame?,
	material: Enum.Material?
): BasePart
	local u = d.unit
	if shape == "ball" then
		-- Ball parts are always uniform in Roblox; say so here instead of letting it surprise us.
		local dia = math.max(size.X, size.Y, size.Z)
		size = Vector3.new(dia, dia, dia)
	end
	local part = addPart(d, shape == "wedge", size * u, CFrame.new(pos * u) * (rot or CFrame.identity), hex, material)
	if shape == "ball" then
		(part :: Part).Shape = Enum.PartType.Ball
	elseif shape == "cyl" then
		(part :: Part).Shape = Enum.PartType.Cylinder
	end
	return part
end

local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- cylinder axis X -> Y (a standing stump)
local ALONG_Z = CFrame.Angles(0, math.pi / 2, 0) -- cylinder axis X -> Z (a barrel pointing forward)
local NEON = Enum.Material.Neon

-- Swarmer: 6-legged critter. Glimmerwood: the Acorn Beetle (a beetle wearing an acorn cap).
local function rigSwarmer(d: ModelData, s: Skin)
	piece(d, "ball", Vector3.new(2.0, 2.0, 2.0), Vector3.new(0, 1.1, 0.15), s.body)
	piece(d, "cyl", Vector3.new(0.6, 2.2, 2.2), Vector3.new(0, 1.95, 0.25), s.accent, UPRIGHT)
	piece(d, "block", Vector3.new(0.2, 0.45, 0.2), Vector3.new(0, 2.45, 0.25), s.shade)
	piece(d, "ball", Vector3.new(0.95, 0.95, 0.95), Vector3.new(0, 0.95, -1.2), s.body)
	for _, side in { 1, -1 } do
		piece(d, "ball", Vector3.new(0.3, 0.3, 0.3), Vector3.new(0.28 * side, 1.1, -1.66), s.weak, nil, NEON)
		piece(
			d,
			"wedge",
			Vector3.new(0.2, 0.3, 0.6),
			Vector3.new(0.3 * side, 0.7, -1.85),
			s.shade,
			CFrame.Angles(math.pi, 0, 0)
		)
		for i, z in { -0.6, 0.1, 0.8 } do
			local tilt = if i == 2 then 0.45 else 0.55
			piece(
				d,
				"block",
				Vector3.new(1.0, 0.22, 0.22),
				Vector3.new(1.1 * side, 0.45, z),
				s.shade,
				CFrame.Angles(0, 0, -tilt * side)
			)
		end
	end
	-- One small triangle spike on the back: cute-scary, "bonk-able" (06 §3.1).
	piece(d, "wedge", Vector3.new(0.3, 0.5, 0.7), Vector3.new(0, 2.0, 0.9), s.shade)
	d.height = 2.3
end

-- Brute: big biped. Glimmerwood: the Stump Golem (a walking tree stump with mushroom sprouts).
local function rigBrute(d: ModelData, s: Skin)
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(1.0, 1.8, 1.1), Vector3.new(0.8 * side, 0.9, 0), s.body)
		piece(
			d,
			"block",
			Vector3.new(0.9, 2.3, 0.9),
			Vector3.new(2.05 * side, 3.1, -0.2),
			s.body,
			CFrame.Angles(0.15, 0, 0.12 * side)
		)
		piece(d, "ball", Vector3.new(1.35, 1.35, 1.35), Vector3.new(2.15 * side, 1.75, -0.45), s.shade)
		piece(d, "block", Vector3.new(0.45, 0.45, 0.12), Vector3.new(0.6 * side, 3.95, -1.62), s.weak, nil, NEON)
	end
	piece(d, "cyl", Vector3.new(3.0, 3.2, 3.2), Vector3.new(0, 3.3, 0), s.body, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.35, 3.3, 3.3), Vector3.new(0, 4.95, 0), s.accent, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.3, 2.2, 2.2), Vector3.new(0, 5.1, 0), s.shade, UPRIGHT) -- growth rings
	piece(d, "block", Vector3.new(1.3, 0.4, 0.2), Vector3.new(0, 3.2, -1.62), s.shade) -- grumpy mouth
	for _, m in { { 0.8, 0.5, 1.0 }, { -0.7, -0.6, 0.8 } } do
		piece(d, "cyl", Vector3.new(0.5, 0.25, 0.25), Vector3.new(m[1], 5.35, m[2]), Palette.Parchment, UPRIGHT)
		piece(d, "cyl", Vector3.new(0.35, m[3], m[3]), Vector3.new(m[1], 5.6, m[2]), s.trim, UPRIGHT)
	end
	d.height = 5.9
end

-- Shooter: rooted turret. Glimmerwood: the Seed Spitter (a flower with a seed-cannon mouth).
local function rigShooter(d: ModelData, s: Skin)
	piece(d, "cyl", Vector3.new(0.4, 2.6, 2.6), Vector3.new(0, 0.2, 0), s.shade, UPRIGHT)
	piece(d, "block", Vector3.new(0.6, 2.2, 0.6), Vector3.new(0, 1.3, 0), s.body)
	for _, side in { 1, -1 } do
		piece(
			d,
			"wedge",
			Vector3.new(0.2, 0.8, 1.2),
			Vector3.new(0.6 * side, 0.9, 0.2),
			s.shade,
			CFrame.Angles(0, side * 0.6, -0.9 * side)
		)
	end
	piece(d, "ball", Vector3.new(1.9, 1.9, 1.9), Vector3.new(0, 2.9, 0), s.body)
	for i = 0, 5 do
		local a = i * math.pi / 3
		piece(
			d,
			"block",
			Vector3.new(0.55, 0.95, 0.2),
			Vector3.new(math.cos(a) * 1.0, 2.9 + math.sin(a) * 1.0, 0.55),
			s.accent,
			CFrame.Angles(0, 0, a - math.pi / 2)
		)
	end
	piece(d, "cyl", Vector3.new(1.1, 0.95, 0.95), Vector3.new(0, 2.9, -1.05), s.shade, ALONG_Z)
	piece(d, "cyl", Vector3.new(0.12, 0.6, 0.6), Vector3.new(0, 2.9, -1.62), s.weak, ALONG_Z, NEON)
	d.height = 4.0
end

-- Charger: four-legged rusher. Glimmerwood: the Bristle Boar.
local function rigCharger(d: ModelData, s: Skin)
	piece(d, "block", Vector3.new(2.4, 1.9, 3.4), Vector3.new(0, 1.85, 0.3), s.body)
	piece(d, "block", Vector3.new(1.8, 1.5, 1.4), Vector3.new(0, 1.85, -1.95), s.body)
	piece(d, "block", Vector3.new(1.0, 0.7, 0.6), Vector3.new(0, 1.5, -2.85), s.shade)
	for _, side in { 1, -1 } do
		piece(
			d,
			"wedge",
			Vector3.new(0.25, 0.8, 0.45),
			Vector3.new(0.5 * side, 1.65, -2.95),
			Palette.Parchment,
			CFrame.Angles(math.pi, 0, 0)
		)
		piece(d, "block", Vector3.new(0.3, 0.3, 0.1), Vector3.new(0.5 * side, 2.2, -2.66), s.weak, nil, NEON)
		piece(d, "wedge", Vector3.new(0.3, 0.6, 0.5), Vector3.new(0.65 * side, 2.85, -1.75), s.shade)
		piece(d, "block", Vector3.new(0.6, 1.0, 0.6), Vector3.new(0.75 * side, 0.5, -1.0), s.shade)
		piece(d, "block", Vector3.new(0.6, 1.0, 0.6), Vector3.new(0.75 * side, 0.5, 1.5), s.shade)
	end
	for i, z in { -1.1, -0.2, 0.7, 1.6 } do
		local h = if i == 1 then 0.95 else 0.75
		piece(d, "wedge", Vector3.new(0.4, h, 0.9), Vector3.new(0, 2.8 + h / 2, z), s.accent)
	end
	d.height = 3.4
end

-- Bomber: round roller. Glimmerwood: the Pop-pod Beetle (a seed pod with a glowing fuse).
local function rigBomber(d: ModelData, s: Skin)
	piece(d, "ball", Vector3.new(2.5, 2.5, 2.5), Vector3.new(0, 1.3, 0), s.body)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3
		piece(d, "block", Vector3.new(0.25, 2.55, 0.5), Vector3.new(0, 1.3, 0), s.shade, CFrame.Angles(0, a, 0))
	end
	piece(d, "block", Vector3.new(0.25, 0.6, 0.25), Vector3.new(0, 2.75, 0), s.shade)
	piece(d, "ball", Vector3.new(0.55, 0.55, 0.55), Vector3.new(0, 3.1, 0), s.accent, nil, NEON)
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(0.4, 0.5, 0.2), Vector3.new(0.4 * side, 1.6, -1.18), Palette.Parchment)
		piece(d, "block", Vector3.new(0.2, 0.25, 0.12), Vector3.new(0.4 * side, 1.55, -1.3), Palette.Ink)
	end
	d.height = 3.3
	d.pivot = 1.3
end

-- Support: floating lantern. Glimmerwood: the Firefly Lantern-keeper.
local function rigSupport(d: ModelData, s: Skin)
	piece(d, "block", Vector3.new(1.5, 1.8, 1.5), Vector3.new(0, 1.2, 0), s.body)
	piece(d, "ball", Vector3.new(1.1, 1.1, 1.1), Vector3.new(0, 1.2, 0), s.accent, nil, NEON)
	piece(d, "wedge", Vector3.new(1.7, 0.7, 0.85), Vector3.new(0, 2.45, -0.42), s.shade)
	piece(d, "wedge", Vector3.new(1.7, 0.7, 0.85), Vector3.new(0, 2.45, 0.42), s.shade, CFrame.Angles(0, math.pi, 0))
	piece(d, "ball", Vector3.new(0.5, 0.5, 0.5), Vector3.new(0, 2.95, 0), s.accent, nil, NEON)
	for _, side in { 1, -1 } do
		piece(
			d,
			"block",
			Vector3.new(1.2, 0.08, 0.7),
			Vector3.new(1.15 * side, 1.9, 0.2),
			Palette.Parchment,
			CFrame.Angles(0, 0, 0.35 * side)
		)
		piece(d, "ball", Vector3.new(0.3, 0.3, 0.3), Vector3.new(0.35 * side, 1.65, -0.78), s.weak, nil, NEON)
	end
	piece(d, "ball", Vector3.new(0.75, 0.75, 0.75), Vector3.new(0, 0.35, 0.5), s.accent, nil, NEON) -- firefly tail
	d.height = 3.3
	d.hover = K.SUPPORT_HOVER * d.unit
end

-- Spawner: static nest. Glimmerwood: the Hollow Log Nest (critters peek from the dark hole).
local function rigSpawner(d: ModelData, s: Skin)
	piece(d, "cyl", Vector3.new(5.0, 2.8, 2.8), Vector3.new(0, 1.4, 0), s.body, ALONG_Z)
	piece(d, "cyl", Vector3.new(0.2, 2.9, 2.9), Vector3.new(0, 1.4, -2.5), s.shade, ALONG_Z)
	piece(d, "cyl", Vector3.new(0.25, 2.0, 2.0), Vector3.new(0, 1.4, -2.55), Palette.Ink, ALONG_Z)
	for _, side in { 1, -1 } do
		piece(d, "ball", Vector3.new(0.35, 0.35, 0.35), Vector3.new(0.38 * side, 1.55, -2.58), s.weak, nil, NEON)
	end
	piece(d, "block", Vector3.new(2.0, 0.4, 3.6), Vector3.new(0, 2.85, 0.2), s.accent)
	for _, m in { { 0.6, 0.9, 0.8 }, { -0.5, -0.4, 1.0 } } do
		piece(d, "cyl", Vector3.new(0.5, 0.3, 0.3), Vector3.new(m[1], 3.3, m[2]), Palette.Parchment, UPRIGHT)
		piece(d, "cyl", Vector3.new(0.35, m[3], m[3]), Vector3.new(m[1], 3.55, m[2]), s.trim, UPRIGHT)
	end
	for _, z in { -1.2, 1.3 } do
		piece(d, "wedge", Vector3.new(0.3, 0.7, 0.6), Vector3.new(1.2, 2.5, z), s.shade, CFrame.Angles(0, 0, -0.8))
	end
	d.height = 3.9
end

-- Old Thornhorn (04 §4): a huge mossy stag with glowing gold antlers and one magenta weak spot.
local function rigThornhorn(d: ModelData, s: Skin)
	local G = Palette.Glimmerwood
	piece(d, "block", Vector3.new(5.0, 4.4, 9.0), Vector3.new(0, 6.0, 0.4), s.body)
	piece(d, "block", Vector3.new(5.4, 1.3, 6.2), Vector3.new(0, 8.6, 0.8), G.Ground) -- moss mantle
	piece(d, "block", Vector3.new(2.2, 0.9, 2.8), Vector3.new(0, 9.4, 1.6), s.weak, nil, NEON) -- weak spot
	for _, side in { 1, -1 } do
		for _, z in { -3.0, 3.4 } do
			piece(d, "block", Vector3.new(1.3, 4.2, 1.3), Vector3.new(1.75 * side, 2.1, z), s.body)
			piece(d, "block", Vector3.new(1.5, 0.6, 1.5), Vector3.new(1.75 * side, 0.3, z), Palette.Ink)
		end
		-- Antlers: a main beam and three tines per side, glowing Lantern Gold.
		piece(
			d,
			"block",
			Vector3.new(0.5, 4.2, 0.5),
			Vector3.new(1.35 * side, 13.2, -5.4),
			G.Accent,
			CFrame.Angles(0, 0, -0.4 * side),
			NEON
		)
		piece(
			d,
			"block",
			Vector3.new(0.4, 2.2, 0.4),
			Vector3.new(2.6 * side, 14.0, -5.0),
			G.Accent,
			CFrame.Angles(0.3, 0, -0.9 * side),
			NEON
		)
		piece(
			d,
			"block",
			Vector3.new(0.4, 2.0, 0.4),
			Vector3.new(1.6 * side, 15.3, -5.9),
			G.Accent,
			CFrame.Angles(-0.4, 0, -0.2 * side),
			NEON
		)
		piece(
			d,
			"wedge",
			Vector3.new(0.35, 1.3, 0.5),
			Vector3.new(2.3 * side, 15.7, -5.3),
			G.Accent,
			CFrame.Angles(0, 0, -0.5 * side),
			NEON
		)
		piece(d, "block", Vector3.new(0.45, 0.45, 0.12), Vector3.new(0.65 * side, 10.6, -7.72), G.Accent, nil, NEON) -- eyes
		piece(
			d,
			"wedge",
			Vector3.new(0.3, 0.9, 1.0),
			Vector3.new(1.3 * side, 11.0, -5.6),
			s.shade,
			CFrame.Angles(0, 0, -0.7 * side)
		) -- ears
	end
	piece(d, "block", Vector3.new(2.2, 3.4, 2.2), Vector3.new(0, 8.4, -4.6), s.body, CFrame.Angles(0.45, 0, 0))
	piece(d, "block", Vector3.new(2.4, 2.2, 3.4), Vector3.new(0, 10.3, -6.0), s.body)
	piece(d, "block", Vector3.new(1.6, 1.3, 1.6), Vector3.new(0, 9.7, -7.7), s.shade)
	piece(d, "wedge", Vector3.new(0.8, 1.2, 1.4), Vector3.new(0, 7.8, 5.2), G.Ground, CFrame.Angles(0, math.pi, 0)) -- tail tuft
	for _, x in { -1.6, 0.2, 1.7 } do
		piece(d, "cyl", Vector3.new(0.5, 0.3, 0.3), Vector3.new(x, 9.45, -0.6 + x * 0.3), Palette.Parchment, UPRIGHT)
		piece(d, "cyl", Vector3.new(0.35, 0.9, 0.9), Vector3.new(x, 9.7, -0.6 + x * 0.3), G.MushroomCap, UPRIGHT)
	end
	d.height = 16
end

-- Mini-boss decorations on top of their shared rig (same rig units).
local function decorateBristleback(d: ModelData, s: Skin)
	for _, z in { -0.6, 0.4, 1.4 } do
		piece(d, "block", Vector3.new(0.5, 0.35, 0.6), Vector3.new(0, 2.95, z), s.weak, nil, NEON)
	end
	for _, side in { 1, -1 } do
		piece(
			d,
			"wedge",
			Vector3.new(0.3, 1.2, 0.6),
			Vector3.new(0.75 * side, 1.9, -3.1),
			Palette.Glimmerwood.Accent,
			CFrame.Angles(math.pi, 0, 0)
		)
	end
end

local function decoratePuffcap(d: ModelData, s: Skin)
	local G = Palette.Glimmerwood
	piece(d, "cyl", Vector3.new(2.0, 1.7, 1.7), Vector3.new(0, 3.6, 0.2), Palette.Parchment, UPRIGHT)
	-- Stacked short cylinders read as a low-poly dome cap.
	piece(d, "cyl", Vector3.new(1.2, 5.6, 5.6), Vector3.new(0, 4.7, 0.2), G.MushroomCap, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.9, 4.2, 4.2), Vector3.new(0, 5.6, 0.2), G.MushroomCap, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.6, 2.4, 2.4), Vector3.new(0, 6.2, 0.2), G.MushroomCap, UPRIGHT)
	for i = 0, 4 do
		local a = i * 2 * math.pi / 5
		piece(
			d,
			"ball",
			Vector3.new(0.6, 0.6, 0.6),
			Vector3.new(math.cos(a) * 2.4, 5.3, 0.2 + math.sin(a) * 2.4),
			s.weak,
			nil,
			NEON
		)
	end
	d.height = 6.6
end

---------------------------------------------------------------------------------------------
-- [v3] Coralcrest Shores. The Shellfolk keep their rig's body plan; one small biome prop per rig
-- tells the islands apart at a glance (shell, claws, coral, tortoise dome, spikes, tentacles).

local C = Palette.Coralcrest

local function decoHermitCrab(d: ModelData, s: Skin)
	-- A spiral shell on the back, sitting on the rig's cap.
	piece(d, "cyl", Vector3.new(0.5, 1.6, 1.6), Vector3.new(0, 2.35, 0.35), s.trim, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.45, 1.1, 1.1), Vector3.new(0, 2.75, 0.45), s.accent, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.4, 0.6, 0.6), Vector3.new(0, 3.1, 0.5), s.trim, UPRIGHT)
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(0.5, 0.4, 0.6), Vector3.new(0.6 * side, 0.8, -1.55), s.accent)
	end
	d.height = 3.3
end

local function decoCrabKnight(d: ModelData, s: Skin)
	-- One oversized pincer and a coral plume: a knight, not a stump.
	piece(d, "block", Vector3.new(1.4, 1.0, 1.6), Vector3.new(2.4, 1.3, -1.2), s.accent)
	piece(d, "wedge", Vector3.new(1.2, 0.6, 1.2), Vector3.new(2.4, 2.1, -1.4), s.accent)
	piece(d, "wedge", Vector3.new(0.3, 1.3, 1.7), Vector3.new(0, 6.0, 0.1), C.Dominant)
	d.height = 6.6
end

local function decoCoralCannon(d: ModelData, s: Skin)
	for _, b in { { 0.7, 3.9, 0.3, -0.5 }, { -0.7, 3.9, 0.3, 0.5 }, { 0, 4.2, 0.45, 0 } } do
		piece(
			d,
			"block",
			Vector3.new(0.3, 1.2, 0.3),
			Vector3.new(b[1], b[2], b[3]),
			C.Dominant,
			CFrame.Angles(0, 0, b[4])
		)
	end
	piece(d, "ball", Vector3.new(0.4, 0.4, 0.4), Vector3.new(0, 4.85, 0.45), s.trim)
	d.height = 5.0
end

local function decoTortoise(d: ModelData, s: Skin)
	-- A sand-shell dome on the back; the rig's accent spikes poke through it.
	piece(d, "cyl", Vector3.new(0.9, 3.4, 3.4), Vector3.new(0, 2.95, 0.3), s.trim, UPRIGHT)
	piece(d, "cyl", Vector3.new(0.6, 2.3, 2.3), Vector3.new(0, 3.55, 0.3), s.accent, UPRIGHT)
	d.height = 4.0
end

local function decoUrchin(d: ModelData, s: Skin)
	-- Spikes all around the ball (blocks pointing out from the centre).
	for i = 0, 7 do
		local a = i * math.pi / 4
		local dir = Vector3.new(math.cos(a), 0.15, math.sin(a)).Unit
		piece(
			d,
			"block",
			Vector3.new(0.18, 0.18, 0.8),
			Vector3.new(0, 1.3, 0) + dir * 1.35,
			s.trim,
			CFrame.lookAt(Vector3.zero, dir)
		)
	end
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		local dir = Vector3.new(math.cos(a) * 0.6, 0.8, math.sin(a) * 0.6).Unit
		piece(
			d,
			"block",
			Vector3.new(0.18, 0.18, 0.7),
			Vector3.new(0, 1.3, 0) + dir * 1.3,
			s.trim,
			CFrame.lookAt(Vector3.zero, dir)
		)
	end
end

local function decoJelly(d: ModelData, s: Skin)
	for _, p in { { 0.45, 0.45 }, { -0.45, 0.45 }, { 0.45, -0.45 }, { -0.45, -0.45 } } do
		piece(d, "block", Vector3.new(0.15, 1.2, 0.15), Vector3.new(p[1], -0.1, p[2]), s.trim)
	end
end

local function decoCoralNest(d: ModelData, _s: Skin)
	for _, b in { { 0.8, 3.6, -0.6, -0.4 }, { -0.8, 3.7, -0.4, 0.4 }, { 0, 3.9, 0.9, 0.1 } } do
		piece(
			d,
			"block",
			Vector3.new(0.35, 1.6, 0.35),
			Vector3.new(b[1], b[2], b[3]),
			C.Dominant,
			CFrame.Angles(0, 0, b[4])
		)
	end
	d.height = 4.6
end

local BIOME_DECOR: { [string]: { [string]: (ModelData, Skin) -> () } } = {
	Coralcrest = {
		Swarmer = decoHermitCrab,
		Brute = decoCrabKnight,
		Shooter = decoCoralCannon,
		Charger = decoTortoise,
		Bomber = decoUrchin,
		Support = decoJelly,
		Spawner = decoCoralNest,
	},
}

-- Sir Pinchington (Brute rig): two giant claws with weak-spot joints and a shell helmet.
local function decoratePinchington(d: ModelData, s: Skin)
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(1.7, 1.3, 2.1), Vector3.new(2.5 * side, 1.5, -1.7), C.Dominant)
		piece(d, "wedge", Vector3.new(1.5, 0.7, 1.6), Vector3.new(2.5 * side, 2.5, -1.9), C.Dominant)
		piece(d, "ball", Vector3.new(0.45, 0.45, 0.45), Vector3.new(2.5 * side, 1.5, -0.55), s.weak, nil, NEON)
	end
	piece(d, "cyl", Vector3.new(0.7, 2.6, 2.6), Vector3.new(0, 5.9, 0), s.trim, UPRIGHT)
	for i = 0, 2 do
		local x = (i - 1) * 0.8
		piece(d, "wedge", Vector3.new(0.3, 0.9, 0.6), Vector3.new(x, 6.65, 0), C.Dominant)
	end
	d.height = 7.1
end

-- Grand Puffer (Bomber rig): a crown of long spikes, side fins and a little shell crown.
local function decorateGrandPuffer(d: ModelData, s: Skin)
	decoUrchin(d, s)
	for i = 0, 5 do
		local a = i * math.pi / 3
		local dir = Vector3.new(math.cos(a) * 0.5, 0.85, math.sin(a) * 0.5).Unit
		piece(
			d,
			"block",
			Vector3.new(0.2, 0.2, 1.2),
			Vector3.new(0, 1.3, 0) + dir * 1.5,
			C.Dominant,
			CFrame.lookAt(Vector3.zero, dir)
		)
	end
	for _, side in { 1, -1 } do
		piece(d, "wedge", Vector3.new(0.15, 0.9, 1.0), Vector3.new(1.35 * side, 1.2, 0.3), C.Dominant)
	end
	piece(d, "cyl", Vector3.new(0.35, 0.9, 0.9), Vector3.new(0, 3.35, 0), s.trim, UPRIGHT)
	d.height = 3.7
end

-- Queen Clatterclaw (04 §4): a huge crab carrying a shell castle; the castle gate is her weak spot.
local function rigQueen(d: ModelData, s: Skin)
	piece(d, "block", Vector3.new(9, 3, 7.5), Vector3.new(0, 2.8, 0), s.body)
	piece(d, "block", Vector3.new(8, 1.2, 6.5), Vector3.new(0, 4.9, 0.2), s.shade)
	-- The shell castle: a keep, four towers with coral roofs, crenellations.
	piece(d, "block", Vector3.new(5.6, 2.6, 4.6), Vector3.new(0, 6.8, 0.5), s.trim)
	for _, t in { { 2.6, -1.6 }, { -2.6, -1.6 }, { 2.6, 2.6 }, { -2.6, 2.6 } } do
		piece(d, "cyl", Vector3.new(4.0, 1.5, 1.5), Vector3.new(t[1], 7.4, t[2]), s.trim, UPRIGHT)
		piece(d, "wedge", Vector3.new(1.5, 1.4, 1.5), Vector3.new(t[1], 10.1, t[2]), C.Dominant)
	end
	piece(d, "block", Vector3.new(2.4, 3.2, 2.4), Vector3.new(0, 9.4, 0.5), s.trim)
	piece(d, "wedge", Vector3.new(2.4, 1.8, 2.4), Vector3.new(0, 11.9, 0.5), s.accent)
	for i = 0, 3 do
		piece(d, "block", Vector3.new(0.6, 0.6, 0.6), Vector3.new(-2.1 + i * 1.4, 8.4, -1.8), s.trim)
	end
	piece(d, "block", Vector3.new(1.4, 1.6, 0.2), Vector3.new(0, 6.4, -1.82), s.weak, nil, NEON) -- castle gate
	for _, side in { 1, -1 } do
		-- Claws reach forward; eyes on stalks peek over them.
		piece(d, "block", Vector3.new(1.4, 1.4, 3.2), Vector3.new(4.4 * side, 2.6, -3.6), s.body)
		piece(d, "block", Vector3.new(2.8, 2.2, 2.8), Vector3.new(4.9 * side, 2.9, -5.8), C.Dominant)
		piece(d, "wedge", Vector3.new(2.6, 1.3, 2.4), Vector3.new(4.9 * side, 4.6, -5.9), C.Dominant)
		piece(d, "block", Vector3.new(0.5, 1.8, 0.5), Vector3.new(1.4 * side, 5.0, -3.4), s.body)
		piece(d, "ball", Vector3.new(0.95, 0.95, 0.95), Vector3.new(1.4 * side, 6.2, -3.4), Palette.Parchment)
		piece(d, "block", Vector3.new(0.45, 0.45, 0.2), Vector3.new(1.4 * side, 6.2, -3.9), Palette.Ink)
	end
	for _, z in { -1.8, 0.4, 2.6 } do
		for _, side in { 1, -1 } do
			piece(
				d,
				"block",
				Vector3.new(3.0, 0.6, 0.6),
				Vector3.new(5.4 * side, 1.2, z),
				s.shade,
				CFrame.Angles(0, 0, -0.5 * side)
			)
		end
	end
	d.height = 12.8
end

-- Crack Keepers (04 §8.2): the boss rig with glowing violet crack lines zig-zagging over the body.
-- halfX = the body's half width (the lines sit just outside it), yBase = the lowest crack point.
local CRACK_ZIG = { { -2.6, 0 }, { -1.4, 1.4 }, { -0.2, 0.3 }, { 1.2, 1.7 }, { 2.6, 0.6 } } -- { z, y }
local function decorateCracks(d: ModelData, s: Skin, halfX: number, yBase: number)
	if s.crack == "" then
		return
	end
	for _, side in { 1, -1 } do
		for i = 1, #CRACK_ZIG - 1 do
			local a, b = CRACK_ZIG[i], CRACK_ZIG[i + 1]
			local pa = Vector3.new(halfX * side, yBase + a[2], a[1])
			local pb = Vector3.new(halfX * side, yBase + b[2], b[1])
			local len = (pb - pa).Magnitude
			piece(
				d,
				"block",
				Vector3.new(0.2, 0.2, len),
				(pa + pb) / 2,
				s.crack,
				CFrame.lookAt(Vector3.zero, pb - pa),
				NEON
			)
		end
	end
end

local RIG_BUILDERS: { [string]: (ModelData, Skin) -> () } = {
	Swarmer = rigSwarmer,
	Brute = rigBrute,
	Shooter = rigShooter,
	Charger = rigCharger,
	Bomber = rigBomber,
	Support = rigSupport,
	Spawner = rigSpawner,
	Boss = rigThornhorn,
}

-- The "Boss" rig differs per boss. Keepers are deep copies, so their attacks name their boss.
local function bossRigFor(def: any): (ModelData, Skin) -> ()
	if def.key == "queenClatterclaw" or (def.attacks and def.attacks.TideRise) then
		return rigQueen
	end
	return rigThornhorn
end

local DECORATORS: { [string]: (ModelData, Skin) -> () } = {
	bristleback = decorateBristleback,
	puffcapMother = decoratePuffcap,
	sirPinchington = decoratePinchington,
	grandPuffer = decorateGrandPuffer,
}

local function skinFor(def: any): Skin
	local G = Palette.Glimmerwood
	local skin = def.skin
	local coral = def.biome == "Coralcrest" or (def.attacks and def.attacks.TideRise ~= nil)
	local body = if skin and skin.body then skin.body elseif coral then C.EnemyBody else G.EnemyBody
	local crack = ""
	if type(def.tintHex) == "string" then
		body = "#" .. Color.lerpHex(body, def.tintHex, K.KEEPER_TINT):ToHex()
		crack = Palette.PrismClimb.Accent
	end
	return {
		body = body,
		accent = if skin and skin.accent then skin.accent elseif coral then C.Accent else G.Accent,
		weak = def.weakSpotHex or Palette.WeakSpotMagenta,
		shade = if coral then C.Rock else G.Bark,
		trim = if coral then C.Shell else G.MushroomCap,
		biome = if coral then "Coralcrest" else "Glimmerwood",
		crack = crack,
	}
end

local function buildFromRig(typeId: number, radius: number): ModelData
	local def = enemyDef(typeId)
	local d = newData(typeId, radius)
	local rig = if def and type(def.rig) == "string" then def.rig else "Swarmer"
	local build: (ModelData, Skin) -> () = if rig == "Boss" and def
		then bossRigFor(def)
		else RIG_BUILDERS[rig] or rigSwarmer
	d.rig = rig
	d.unit = radius / (RIG_RADIUS[rig] or radius)
	local skin = skinFor(def or {})
	build(d, skin)
	local biomeDecor = BIOME_DECOR[skin.biome]
	local propFor = if biomeDecor and not (def and (def.boss or def.miniBoss)) then biomeDecor[rig] else nil
	if propFor then
		propFor(d, skin)
	end
	local decorate = def and DECORATORS[def.key]
	if decorate then
		decorate(d, skin)
	end
	if rig == "Boss" then
		if build == rigQueen then
			decorateCracks(d, skin, 4.55, 1.7)
		else
			decorateCracks(d, skin, 2.55, 4.4)
		end
	end
	d.height *= d.unit
	d.pivot *= d.unit
	return d
end

---------------------------------------------------------------------------------------------
-- [v2] Summons: Mox's teal toys (and Brann's Anvil Wall). Hero accent + cyan family (06 §7.1).

local function ownerRing(d: ModelData)
	local ring = Instance.new("Part")
	ring.Name = "OwnerRing"
	ring.Shape = Enum.PartType.Cylinder
	local diameter = d.radius * K.SUMMON_RING_SCALE * 2
	ring.Size = Vector3.new(0.08, diameter, diameter)
	ring.Material = NEON
	ring.Color = CYAN
	ring.Transparency = K.OWN_RING_TRANSPARENCY
	ring.Anchored = false
	ring.Massless = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	local offset = CFrame.new(0, 0.06, 0) * UPRIGHT
	ring.CFrame = offset
	local weld = Instance.new("Weld")
	weld.Part0 = d.root
	weld.Part1 = ring
	weld.C0 = offset
	weld.Parent = ring
	ring.Parent = d.model
	d.ring = ring
end

local function buildGizmo(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	local teal = Palette.HeroAccent.mox
	d.rig = "Summon"
	piece(d, "ball", Vector3.new(2.0, 2.0, 2.0), Vector3.new(0, 1.35, 0), teal)
	piece(d, "block", Vector3.new(1.3, 0.85, 0.2), Vector3.new(0, 1.45, -0.92), Palette.Ink)
	piece(d, "block", Vector3.new(0.8, 0.26, 0.1), Vector3.new(0, 1.5, -1.04), Palette.PlayerCyan, nil, NEON)
	piece(d, "block", Vector3.new(0.12, 0.7, 0.12), Vector3.new(0, 2.6, 0), Palette.Disabled)
	piece(d, "ball", Vector3.new(0.38, 0.38, 0.38), Vector3.new(0, 3.05, 0), Palette.PlayerCyan, nil, NEON)
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(0.55, 0.3, 0.75), Vector3.new(0.5 * side, 0.2, 0), Palette.Ink)
		piece(d, "ball", Vector3.new(0.55, 0.55, 0.55), Vector3.new(1.1 * side, 1.2, -0.1), Palette.SkillWhite)
	end
	d.height = 3.2
	ownerRing(d)
	return d
end

local function buildTurret(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	local teal = Palette.HeroAccent.mox
	d.rig = "Summon"
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3
		piece(
			d,
			"block",
			Vector3.new(0.18, 1.1, 0.18),
			Vector3.new(math.cos(a) * 0.5, 0.45, math.sin(a) * 0.5),
			Palette.Ink,
			CFrame.Angles(math.sin(a) * 0.5, 0, -math.cos(a) * 0.5)
		)
	end
	piece(d, "cyl", Vector3.new(0.4, 1.3, 1.3), Vector3.new(0, 1.0, 0), teal, UPRIGHT)
	piece(d, "block", Vector3.new(1.0, 0.75, 1.15), Vector3.new(0, 1.6, 0.05), teal)
	piece(d, "cyl", Vector3.new(1.2, 0.36, 0.36), Vector3.new(0, 1.65, -0.85), Palette.SkillWhite, ALONG_Z)
	piece(d, "cyl", Vector3.new(0.12, 0.3, 0.3), Vector3.new(0, 1.65, -1.48), Palette.PlayerCyan, ALONG_Z, NEON)
	d.height = 2.2
	ownerRing(d)
	return d
end

local function buildAnvilWall(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	d.rig = "Summon"
	piece(d, "block", Vector3.new(3.4, 1.0, 1.6), Vector3.new(0, 0.5, 0), Palette.Ink)
	piece(d, "block", Vector3.new(4.4, 1.6, 1.8), Vector3.new(0, 1.8, 0), Palette.Disabled)
	piece(d, "block", Vector3.new(5.0, 0.5, 2.0), Vector3.new(0, 2.85, 0), Palette.Ink)
	piece(
		d,
		"wedge",
		Vector3.new(2.0, 0.5, 1.0),
		Vector3.new(3.0, 2.85, 0),
		Palette.Ink,
		CFrame.Angles(0, -math.pi / 2, 0)
	)
	piece(d, "block", Vector3.new(5.0, 0.15, 0.1), Vector3.new(0, 2.55, -1.02), Palette.HeroAccent.brann, nil, NEON)
	d.height = 3.1
	ownerRing(d)
	return d
end

-- [v3] Vela's Decoy (Spark "Decoy"): a see-through star-glass copy of her, so enemies chase it and
-- players never mistake it for the real hero.
local function buildDecoy(typeId: number, radius: number): ModelData
	local d = newData(typeId, radius)
	d.rig = "Summon"
	local glass = Enum.Material.Glass
	local star = Palette.HeroAccent.vela
	for _, side in { 1, -1 } do
		piece(d, "block", Vector3.new(0.5, 1.9, 0.5), Vector3.new(0.35 * side, 0.95, 0), Palette.SkillWhite, nil, glass)
		piece(d, "block", Vector3.new(0.4, 1.7, 0.4), Vector3.new(0.85 * side, 2.8, 0), Palette.SkillWhite, nil, glass)
	end
	piece(d, "block", Vector3.new(1.3, 1.8, 0.7), Vector3.new(0, 2.8, 0), Palette.PlayerCyan, nil, glass)
	piece(d, "ball", Vector3.new(1.2, 1.2, 1.2), Vector3.new(0, 4.3, 0), Palette.SkillWhite, nil, glass)
	piece(d, "wedge", Vector3.new(1.4, 2.2, 0.3), Vector3.new(0, 2.6, 0.5), star, CFrame.Angles(0, math.pi, 0), glass) -- cape
	piece(d, "ball", Vector3.new(0.4, 0.4, 0.4), Vector3.new(0, 5.1, 0), star, nil, NEON) -- star glint
	for _, part in d.parts do
		part.Transparency = K.DECOY_TRANSPARENCY
	end
	d.height = 5.3
	ownerRing(d)
	return d
end

---------------------------------------------------------------------------------------------
-- [art] Skinned enemy meshes (06 §3.2, §9): ModelService loads AssetIds.Models into
-- ReplicatedStorage.EnemyModels. The mesh is welded to the same Root as a code-built rig, so
-- placement, Elite scaling, flashes and nameplates work unchanged; animateBones moves its bones.

local MODEL_FOLDER = "EnemyModels"
local LEG_SWING = 0.5 -- radians at full walking speed
local WALK_SPEED_FULL = 6 -- studs/s where the legs reach full swing
local MANDIBLE_OPEN = 0.6 -- radians during the bite wind-up

local function meshTemplate(typeId: number): Model?
	local def = enemyDef(typeId)
	local folder = ReplicatedStorage:FindFirstChild(MODEL_FOLDER)
	local m = if def and folder then folder:FindFirstChild(def.key) else nil
	return if m and m:IsA("Model") then m else nil
end

local function buildMesh(typeId: number, radius: number): ModelData
	local def = enemyDef(typeId)
	local template = meshTemplate(typeId)
	assert(template, "buildMesh without a template")
	local d = newData(typeId, radius)
	local rig = if def and type(def.rig) == "string" then def.rig else "Swarmer"
	d.rig = rig
	d.unit = radius / (RIG_RADIUS[rig] or radius)
	local clone = template:Clone()
	if math.abs(d.unit - 1) > 0.01 then
		clone:ScaleTo(d.unit)
	end
	local mesh = clone:FindFirstChildWhichIsA("MeshPart", true)
	assert(mesh, "enemy model without a MeshPart")
	local offset = CFrame.new(0, mesh.Size.Y / 2, 0) -- feet on the Root (the floor); faces -Z like every rig
	mesh.CFrame = offset
	mesh.Anchored = false
	mesh.Massless = true
	mesh.CanCollide = false
	mesh.CanQuery = false
	mesh.CanTouch = false
	local weld = Instance.new("Weld")
	weld.Part0 = d.root
	weld.Part1 = mesh
	weld.C0 = offset
	weld.Parent = mesh
	mesh.Parent = d.model
	clone:Destroy()
	table.insert(d.parts, mesh)
	table.insert(d.colors, mesh.Color)
	table.insert(d.materials, mesh.Material)
	d.height = mesh.Size.Y
	local bones: { MeshBone } = {}
	for _, b in mesh:GetDescendants() do
		if b:IsA("Bone") then
			local name = b.Name
			local kind = if name:sub(1, 3) == "Leg"
				then "leg"
				elseif name:sub(1, 8) == "Mandible" then "mandible"
				else ""
			if kind ~= "" then
				local rel = mesh.CFrame:ToObjectSpace(b.WorldCFrame)
				local side = if name:sub(-1) == "L" then 1 else -1
				local index = tonumber(name:sub(4, 4)) or 0
				-- Tripod gait: Leg0_L, Leg1_R and Leg2_L step together, the other three opposite.
				local group = (index + (if side == 1 then 0 else 1)) % 2
				table.insert(bones, {
					bone = b,
					kind = kind,
					side = side,
					phase = group * math.pi,
					swing = rel:VectorToObjectSpace(Vector3.xAxis),
					yaw = rel:VectorToObjectSpace(Vector3.yAxis),
				})
			end
		end
	end
	d.bones = bones
	return d
end

-- Legs walk with the distance covered (tripod gait), twitch while stunned and breathe at idle;
-- the mandibles open over the bite's wind-up and snap shut on the bite.
local function animateBones(view: View, moved: number, dt: number)
	local bones = view.data.bones
	if bones == nil then
		return
	end
	local d = view.data
	local s = view.state
	local t = animClock - view.stateSince
	local stride = math.max(0.5, d.radius * d.scale * 0.6)
	view.gait = (view.gait + moved / stride * math.pi) % (2 * math.pi)
	local walk = if dt > 0 then math.clamp(moved / dt / WALK_SPEED_FULL, 0, 1) else 0
	local open = 0
	if s == State.Telegraph then
		open = math.min(1, t / 0.3)
	elseif s == State.Attack then
		open = math.max(0, 1 - t / 0.08)
	end
	local stunned = s == State.Stunned
	for _, mb in bones do
		if mb.kind == "leg" then
			local a = math.sin(view.gait + mb.phase) * LEG_SWING * walk
			if stunned then
				a += math.sin(animClock * 18 + mb.phase) * 0.25
			elseif walk < 0.05 then
				a += math.sin(animClock * 2 + view.phase + mb.phase) * 0.04
			end
			mb.bone.Transform = CFrame.fromAxisAngle(mb.swing, a)
		else
			mb.bone.Transform = CFrame.fromAxisAngle(mb.yaw, open * MANDIBLE_OPEN * mb.side)
		end
	end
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
	[20] = buildGizmo,
	[21] = buildTurret,
	[22] = buildAnvilWall,
	[23] = buildDecoy,
}

local function builderFor(typeId: number): (number, number) -> ModelData
	if meshTemplate(typeId) then
		return buildMesh
	end
	local fixed = BUILDERS[typeId]
	if fixed then
		return fixed
	end
	local def = enemyDef(typeId)
	if def and type(def.rig) == "string" then
		return buildFromRig
	end
	return buildGeneric
end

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
	d.nameLabel.Visible = false
	d.hpBack.Visible = false
	if d.bubble then
		d.bubble.Transparency = 1
	end
	if d.bones then
		for _, mb in d.bones do
			mb.bone.Transform = CFrame.identity
		end
	end
end

local function poolFor(typeId: number): Pool.Pool<ModelData>
	local pool = pools[typeId]
	if pool then
		return pool
	end
	local radius = defRadius(typeId)
	local build = builderFor(typeId)
	local newPool = Pool.new(
		function(): ModelData
			return build(typeId, radius)
		end,
		resetData,
		POOL_PARK[typeId] or K.DEFAULT_PARK,
		function(d: ModelData)
			d.model:Destroy()
		end
	)
	pools[typeId] = newPool
	return newPool
end

---------------------------------------------------------------------------------------------
-- Views

-- 0 = own colors, 1 = hit flash (white neon), 2 = blink (Danger Red neon).
local function setTint(view: View, tint: number)
	if view.tint == tint then
		return
	end
	view.tint = tint
	local d = view.data
	for i, part in d.parts do
		if tint == 1 and reduceFlashes then
			-- Reduce Flashes (05 §7): a soft lighten in the model's own material, no neon pop.
			part.Color = d.colors[i]:Lerp(WHITE, K.REDUCED_FLASH_MIX)
			part.Material = d.materials[i]
		elseif tint == 1 then
			part.Color = WHITE
			part.Material = NEON
		elseif tint == 2 then
			part.Color = RED
			part.Material = NEON
		else
			part.Color = d.colors[i]
			part.Material = d.materials[i]
		end
	end
end

local function applyOwner(view: View)
	local ring = view.data.ring
	local owner = summonOwners[view.id]
	if ring == nil then
		return
	end
	if owner == nil then
		ring.Transparency = 1 -- unknown owner yet: no ring rather than a wrong color
		return
	end
	local color, mine = ownerColor(owner)
	ring.Color = color
	ring.Transparency = if mine then K.OWN_RING_TRANSPARENCY else 1 - VFX.AllyOpacity
end

local function updatePlate(view: View)
	local d = view.data
	local elite = hasFlag(view.flags, Flag.Elite)
	local boss = hasFlag(view.flags, Flag.Boss)
	local top = d.height * d.scale + d.hover + K.PLATE_GAP
	d.plate.StudsOffsetWorldSpace = Vector3.new(0, top, 0)
	if view.summonKind then
		-- Only summons that can break show Health, in their owner's color.
		local damaged = view.hpFrac < 0.999
		local owner = summonOwners[view.id]
		d.hpBack.Visible = damaged
		d.hpFill.Size = UDim2.fromScale(math.clamp(view.hpFrac, 0, 1), 1)
		d.hpFill.BackgroundColor3 = if owner then (ownerColor(owner)) else CYAN
		d.crown.Visible = false
		d.nameLabel.Visible = false
		d.plate.Enabled = damaged
		return
	end
	if boss then
		-- The HUD boss bar shows the Health; the plate only names the boss (and its modifier).
		local def = enemyDef(view.typeId)
		d.nameLabel.Text = if def then def.name else ""
		d.nameLabel.Visible = true
		local mod = Enemies.Elite.Modifiers[view.variant]
		d.crown.Visible = mod ~= nil
		if mod then
			d.crown.Text = mod.name
		end
		d.hpBack.Visible = false
		d.plate.Enabled = true
		return
	end
	local damaged = view.hpFrac < 0.999
	d.nameLabel.Visible = false
	d.crown.Visible = elite
	if elite then
		local mod = Enemies.Elite.Modifiers[view.variant]
		d.crown.Text = if mod then "👑 " .. mod.name else "👑"
	end
	d.hpBack.Visible = damaged or elite
	d.hpFill.Size = UDim2.fromScale(math.clamp(view.hpFrac, 0, 1), 1)
	d.hpFill.BackgroundColor3 = if elite then ELITE else ENEMY_RED
	d.plate.Enabled = elite or damaged
end

local function placeChevron()
	local view = views[targetId]
	if view then
		local d = view.data
		chevron.Adornee = d.root
		chevron.StudsOffsetWorldSpace = Vector3.new(0, d.height * d.scale + d.hover + K.PLATE_GAP + 1.4, 0)
		chevron.Enabled = true
	else
		-- Roblox accepts nil here, but the definitions type BillboardGui.Adornee as non-optional.
		(chevron :: any).Adornee = nil
		chevron.Enabled = false
	end
end

local function applyScale(view: View)
	local d = view.data
	local scale = dynamicScale(view.typeId, view.flags, view.variant)
	if scale ~= d.scale then
		d.model:ScaleTo(scale)
		d.scale = scale
		if view.id == targetId then
			placeChevron()
		end
	end
end

-- [v3] Shielded (Config/Enemies.Elite.Modifiers *.shieldOfMaxHp): a pale shell bubble. Snapshots carry
-- no shield amount (contract gap), so it shows for the whole life of a Shielded record.
local function bubbleFor(d: ModelData): BasePart
	local existing = d.bubble
	if existing then
		return existing
	end
	-- Built at the model's current scale: a later Model:ScaleTo resizes it with everything else.
	local widest = math.max(d.radius, d.height / 2)
	local dia = widest * 2 * K.SHIELD_BUBBLE_SCALE * d.scale
	local bubble = Instance.new("Part")
	bubble.Name = "ShieldBubble"
	bubble.Shape = Enum.PartType.Ball
	bubble.Size = Vector3.new(dia, dia, dia)
	bubble.Material = Enum.Material.ForceField
	bubble.Color = Color.fromHex(Palette.Coralcrest.Shell)
	bubble.Transparency = 1
	bubble.Anchored = false
	bubble.Massless = true
	bubble.CanCollide = false
	bubble.CanQuery = false
	bubble.CanTouch = false
	bubble.CastShadow = false
	local offset = CFrame.new(0, d.height * 0.5 * d.scale, 0)
	bubble.CFrame = d.root.CFrame * offset
	local weld = Instance.new("Weld")
	weld.Part0 = d.root
	weld.Part1 = bubble
	weld.C0 = offset
	weld.Parent = bubble
	bubble.Parent = d.model
	d.bubble = bubble
	return bubble
end

local function isShielded(view: View): boolean
	if view.summonKind or view.variant <= 0 then
		return false
	end
	local mod = Enemies.Elite.Modifiers[view.variant] :: any
	return mod ~= nil and type(mod.shieldOfMaxHp) == "number" and mod.shieldOfMaxHp > 0
end

local function applyBubble(view: View)
	local d = view.data
	if isShielded(view) then
		bubbleFor(d).Transparency = K.SHIELD_BUBBLE_TRANSPARENCY
	elseif d.bubble then
		d.bubble.Transparency = 1
	end
end

local function releaseStars(view: View)
	local stars = view.stars
	if stars then
		for _, star in stars do
			starPool:Release(star)
		end
		view.stars = nil
	end
end

local function createView(e: SnapshotCodec.Entity, time: number): View
	local d = poolFor(e.typeId):Get()
	local kind = summonKey(e.typeId)
	if kind == nil then
		summonOwners[e.id] = nil -- a recycled id that used to be a summon
	end
	d.root.CFrame = CFrame.new(e.x, d.hover, e.z) * CFrame.Angles(0, e.yaw, 0)
	d.model.Parent = enemyFolder
	local view: View = {
		id = e.id,
		typeId = e.typeId,
		variant = e.variant,
		flags = e.flags,
		state = e.state,
		hpFrac = e.hpFrac,
		data = d,
		summonKind = kind,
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
		spawnedAt = if e.state == State.Spawning or kind ~= nil then animClock else -math.huge,
		flashUntil = 0,
		tint = 0,
		lastSeq = latestSeq,
		phase = (e.id * 0.618) % 1 * 2 * math.pi,
		roll = 0,
		dizzyUntil = dizzyPending[e.id] or 0,
		stars = nil,
		gait = 0,
	}
	dizzyPending[e.id] = nil
	views[e.id] = view
	applyScale(view)
	applyBubble(view)
	applyOwner(view)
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
	setTint(view, 0)
	releaseStars(view)
	poolFor(view.typeId):Release(view.data)
	if view.id == targetId then
		placeChevron()
	end
end

local function burstFor(typeId: number, scale: number, x: number, z: number, height: number)
	local VFXController = controller("VFXController")
	if VFXController and VFXController.deathBurst then
		local def = enemyDef(typeId)
		local summon = summonDef(typeId)
		local bodyHex = if summon and summon.key == "decoy"
			then Palette.HeroAccent.vela
			elseif summon then Palette.HeroAccent.mox
			elseif def and def.skin then def.skin.body
			else nil
		VFXController.deathBurst(
			Vector3.new(x, height * 0.5, z),
			defRadius(typeId) * scale,
			if bodyHex then Color.fromHex(bodyHex) else nil
		)
	end
end

local function killView(view: View, burst: boolean)
	tombstones[view.id] = os.clock() + K.TOMBSTONE_SECONDS
	if burst then
		local d = view.data
		burstFor(view.typeId, d.scale, view.px, view.pz, d.height * d.scale)
	end
	summonOwners[view.id] = nil
	releaseView(view)
end

local function applySample(e: SnapshotCodec.Entity, time: number)
	local view: View? = views[e.id]
	if view and view.typeId ~= e.typeId then
		-- The id was recycled for a different entity while we missed the death.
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
			return -- a late sample of the entity that just died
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
	local scaleDirty = e.variant ~= view.variant or e.flags ~= view.flags
	view.hpFrac = e.hpFrac
	view.variant = e.variant
	if hasFlag(e.flags, Flag.HitFlash) and view.flashUntil < os.clock() - K.FLASH_BACKUP_GAP then
		EntityRenderer.flash(e.id)
	end
	view.flags = e.flags
	view.lastSeq = latestSeq
	if scaleDirty then
		applyScale(view) -- Mega Gizmo grows / shrinks mid-life
		applyBubble(view)
	end
	if platesDirty then
		updatePlate(view)
	end
end

local function sweepMissing()
	for _, view in views do
		if view.lastSeq ~= latestSeq then
			-- Gone from a complete snapshot: despawned (no burst) unless it was already dying.
			-- Summons always vanish with a small pop (expired turret, broken Gizmo).
			killView(view, view.hpFrac <= 0 or view.summonKind ~= nil)
		end
	end
end

local function releaseAllViews()
	for _, view in views do
		releaseView(view)
	end
	table.clear(summonOwners)
	table.clear(dizzyPending)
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
	lastSnapshotAt = os.clock()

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
-- [v2] Projectiles (§3.6): fly the server's path locally, release on "end" or arrival.

type ProjModel = { model: Model, root: BasePart, parts: { BasePart }, trail: Trail?, base: { number } }

type Projectile = {
	id: number,
	kind: number,
	ownerUserId: number,
	path: { number }, -- flat x1, z1, x2, z2, ... (Logic/ProjectilePath)
	total: number,
	speed: number,
	born: number,
	y: number,
	pm: ProjModel,
	x: number,
	z: number,
}

local projectiles: { [number]: Projectile } = {}
local projectileCount = 0
local projectilePools: { [number]: Pool.Pool<ProjModel> } = {}
local projectileListeners: { (number, number, number, number) -> () } = {}
local projectileRecords: { Projectile } = {} -- recycled record tables

local function newProjModel(): ProjModel
	local model = Instance.new("Model")
	model.Name = "Projectile"
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(0.2, 0.2, 0.2)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CastShadow = false
	root.Parent = model
	model.PrimaryPart = root
	return { model = model, root = root, parts = {}, trail = nil, base = {} }
end

local function projPart(
	pm: ProjModel,
	shape: string,
	size: Vector3,
	offset: CFrame,
	hex: string,
	transparency: number
): BasePart
	local part: BasePart = if shape == "wedge" then Instance.new("WedgePart") else Instance.new("Part")
	if shape == "ball" then
		(part :: Part).Shape = Enum.PartType.Ball
	end
	part.Size = size
	part.CFrame = offset
	part.Color = Color.fromHex(hex)
	part.Material = NEON
	part.Transparency = transparency
	part.Anchored = false
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	local weld = Instance.new("Weld")
	weld.Part0 = pm.root
	weld.Part1 = part
	weld.C0 = offset
	weld.Parent = part
	part.Parent = pm.model
	table.insert(pm.parts, part)
	table.insert(pm.base, transparency)
	return part
end

local function addTrail(pm: ProjModel, hex: string, width: number)
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, width / 2, 0)
	a0.Parent = pm.root
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -width / 2, 0)
	a1.Parent = pm.root
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(Color.fromHex(hex))
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Lifetime = 0.15
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = pm.root
	pm.trail = trail
end

local PROJECTILE_BUILDERS: { [number]: () -> ProjModel } = {
	[PKind.Wrench] = function()
		local pm = newProjModel()
		projPart(pm, "block", Vector3.new(0.25, 0.25, 1.4), CFrame.identity, Palette.SkillWhite, 0)
		projPart(pm, "block", Vector3.new(0.75, 0.25, 0.5), CFrame.new(0, 0, -0.7), Palette.HeroAccent.mox, 0)
		projPart(pm, "ball", Vector3.new(0.35, 0.35, 0.35), CFrame.new(0, 0, -0.75), Palette.PlayerCyan, 0)
		addTrail(pm, Palette.PlayerCyan, 0.5)
		return pm
	end,
	[PKind.TurretShot] = function()
		local pm = newProjModel()
		projPart(pm, "ball", Vector3.new(0.6, 0.6, 0.6), CFrame.identity, Palette.PlayerCyan, 0.2)
		projPart(pm, "ball", Vector3.new(0.3, 0.3, 0.3), CFrame.identity, Palette.SkillWhite, 0)
		addTrail(pm, Palette.PlayerCyan, 0.3)
		return pm
	end,
	[PKind.EnemyBolt] = function()
		-- Enemy bolts are bigger and slower than ours, red with an Ember core (06 §7.1).
		local pm = newProjModel()
		projPart(pm, "ball", Vector3.new(1.3, 1.3, 1.3), CFrame.identity, Palette.DangerRed, 0.35)
		projPart(pm, "ball", Vector3.new(0.7, 0.7, 0.7), CFrame.identity, Palette.Ember, 0)
		addTrail(pm, Palette.DangerRed, 0.8)
		return pm
	end,
	[PKind.ThornVolley] = function()
		local pm = newProjModel()
		projPart(pm, "wedge", Vector3.new(0.5, 0.5, 1.8), CFrame.Angles(0, math.pi, 0), Palette.DangerRed, 0.2)
		projPart(pm, "ball", Vector3.new(0.6, 0.6, 0.6), CFrame.new(0, 0, -0.4), Palette.Ember, 0)
		addTrail(pm, Palette.DangerRed, 0.6)
		return pm
	end,
	-- [v3] Vela: slim cyan/white bolts with a pale star glint at the tip (06 §7.1, HeroAccent.vela).
	[PKind.StarBolt] = function()
		local pm = newProjModel()
		projPart(pm, "block", Vector3.new(0.18, 0.18, 1.6), CFrame.identity, Palette.SkillWhite, 0)
		projPart(pm, "block", Vector3.new(0.32, 0.32, 0.32), CFrame.new(0, 0, -0.85), Palette.PlayerCyan, 0)
		projPart(pm, "block", Vector3.new(0.4, 0.08, 0.08), CFrame.new(0, 0, -0.85), Palette.HeroAccent.vela, 0)
		addTrail(pm, Palette.PlayerCyan, 0.3)
		return pm
	end,
	-- The Star Count bolt: fat and bright, with two crossed glints so it reads as "special" at a glance.
	[PKind.BigStarBolt] = function()
		local pm = newProjModel()
		projPart(pm, "ball", Vector3.new(1.4, 1.4, 1.4), CFrame.identity, Palette.PlayerCyan, 0.35)
		projPart(pm, "ball", Vector3.new(0.8, 0.8, 0.8), CFrame.identity, Palette.SkillWhite, 0)
		projPart(pm, "block", Vector3.new(2.2, 0.16, 0.16), CFrame.identity, Palette.HeroAccent.vela, 0)
		projPart(pm, "block", Vector3.new(0.16, 2.2, 0.16), CFrame.identity, Palette.HeroAccent.vela, 0)
		addTrail(pm, Palette.HeroAccent.vela, 1.2)
		return pm
	end,
	[PKind.HopBolt] = function()
		local pm = newProjModel()
		projPart(pm, "block", Vector3.new(0.16, 0.16, 1.3), CFrame.identity, Palette.SkillWhite, 0)
		projPart(pm, "ball", Vector3.new(0.3, 0.3, 0.3), CFrame.new(0, 0, -0.7), Palette.PlayerCyan, 0)
		addTrail(pm, Palette.PlayerCyan, 0.25)
		return pm
	end,
	-- Coralcrest enemies: still red with an Ember core, bigger and slower than ours (06 §7.1).
	[PKind.Bubble] = function()
		local pm = newProjModel()
		projPart(pm, "ball", Vector3.new(1.6, 1.6, 1.6), CFrame.identity, Palette.DangerRed, 0.55)
		projPart(pm, "ball", Vector3.new(0.7, 0.7, 0.7), CFrame.identity, Palette.Ember, 0)
		projPart(pm, "ball", Vector3.new(0.35, 0.35, 0.35), CFrame.new(0.4, 0.45, -0.3), Palette.SkillWhite, 0.2)
		addTrail(pm, Palette.DangerRed, 0.8)
		return pm
	end,
	[PKind.Spike] = function()
		local pm = newProjModel()
		projPart(pm, "wedge", Vector3.new(0.45, 0.45, 1.9), CFrame.Angles(0, math.pi, 0), Palette.DangerRed, 0.15)
		projPart(pm, "ball", Vector3.new(0.55, 0.55, 0.55), CFrame.new(0, 0, 0.5), Palette.Ember, 0)
		addTrail(pm, Palette.DangerRed, 0.5)
		return pm
	end,
}

local ENEMY_KINDS: { [number]: boolean } = {
	[PKind.EnemyBolt] = true,
	[PKind.ThornVolley] = true,
	[PKind.Bubble] = true,
	[PKind.Spike] = true,
}
-- Kinds that spin around their flight axis (the wrench tumbles, star glints twinkle).
local SPIN_KINDS: { [number]: number } = {
	[PKind.Wrench] = K.PROJECTILE_SPIN,
	[PKind.BigStarBolt] = K.PROJECTILE_SPIN * 0.5,
	[PKind.StarBolt] = K.PROJECTILE_SPIN * 0.7,
}

local function resetProjModel(pm: ProjModel)
	pm.model.Parent = nil
	for i, part in pm.parts do
		part.Transparency = pm.base[i]
	end
	if pm.trail then
		pm.trail.Enabled = false
	end
end

local function isEnemyKind(kind: number): boolean
	return ENEMY_KINDS[kind] == true
end

local function projectilePool(kind: number): Pool.Pool<ProjModel>?
	local pool = projectilePools[kind]
	if pool then
		return pool
	end
	local build = PROJECTILE_BUILDERS[kind]
	if build == nil then
		return nil
	end
	local park = if isEnemyKind(kind) then Budgets.MaxEnemyProjectiles else Budgets.MaxPlayerProjectiles
	local newPool = Pool.new(build, resetProjModel, park, function(pm: ProjModel)
		pm.model:Destroy()
	end)
	projectilePools[kind] = newPool
	return newPool
end

-- [v3] A projectile that already reached its path end locally may still get the server's "end" with
-- hit = true a moment later: remember where it stopped for a short while so the hit spark still plays.
type Arrived = { kind: number, ownerUserId: number, x: number, y: number, z: number, at: number }
local arrived: { [number]: Arrived } = {}
local arrivedFree: { Arrived } = {}
local ARRIVED_KEEP_SECONDS = 0.5

local function hitEffects(kind: number, _ownerUserId: number, x: number, y: number, z: number, hit: boolean)
	local VFXController = controller("VFXController")
	local pos = Vector3.new(x, y, z)
	if hit and VFXController and VFXController.projectileHit then
		VFXController.projectileHit(pos, isEnemyKind(kind), kind)
	end
	if kind == PKind.Bubble and hit then
		local Audio = controller("AudioController")
		if Audio and Audio.play then
			Audio.play("BubblePop", pos)
		end
	end
end

-- how: "end" (the server said so), "arrived" (flew its whole path), "clear" (area change: no effects)
local function endProjectile(p: Projectile, hit: boolean, how: string)
	if projectiles[p.id] ~= p then
		return
	end
	projectiles[p.id] = nil
	projectileCount -= 1
	if how ~= "clear" then
		hitEffects(p.kind, p.ownerUserId, p.x, p.y, p.z, hit)
		-- Star Burst and friends: where a bolt stops matters even without a hit (VFXController decides).
		local VFXController = controller("VFXController")
		if VFXController and VFXController.projectileEnd then
			VFXController.projectileEnd(p.kind, p.ownerUserId, Vector3.new(p.x, p.y, p.z))
		end
	end
	if how == "arrived" then
		local rec: Arrived = table.remove(arrivedFree) or { kind = 0, ownerUserId = 0, x = 0, y = 0, z = 0, at = 0 }
		rec.kind, rec.ownerUserId, rec.x, rec.y, rec.z, rec.at = p.kind, p.ownerUserId, p.x, p.y, p.z, os.clock()
		arrived[p.id] = rec
	end
	local pool = projectilePools[p.kind]
	if pool then
		pool:Release(p.pm)
	end
	table.insert(projectileRecords, p)
end

local function onProjectileEnded(id: number, hit: boolean)
	local p = projectiles[id]
	if p then
		endProjectile(p, hit, "end")
		return
	end
	local rec = arrived[id]
	if rec then
		arrived[id] = nil
		if hit then
			hitEffects(rec.kind, rec.ownerUserId, rec.x, rec.y, rec.z, true)
		end
		table.insert(arrivedFree, rec)
	end
end

local function sweepArrived(now: number)
	for id, rec in arrived do
		if now - rec.at > ARRIVED_KEEP_SECONDS then
			arrived[id] = nil
			table.insert(arrivedFree, rec)
		end
	end
end

local function spawnProjectile(ev: { [string]: any })
	local id, kind, path, speed = ev.id, ev.kind, ev.path, ev.speed
	if type(id) ~= "number" or type(kind) ~= "number" or type(path) ~= "table" or type(speed) ~= "number" then
		return
	end
	if #path < 4 or #path % 2 ~= 0 or speed <= 0 or projectiles[id] then
		return
	end
	for _, v in path do
		if type(v) ~= "number" or v ~= v or math.abs(v) > SnapshotCodec.MAX_COORD then
			return -- a malformed path would put a bolt at NaN / far away
		end
	end
	local cap = Budgets.MaxPlayerProjectiles + Budgets.MaxEnemyProjectiles
	if projectileCount >= cap then
		return -- the server never gets here; a broken batch must not flood the client
	end
	local pool = projectilePool(kind)
	if pool == nil then
		return
	end
	local owner = tonumber(ev.ownerUserId) or 0
	local p: Projectile = table.remove(projectileRecords)
		or {
			id = 0,
			kind = 0,
			ownerUserId = 0,
			path = {},
			total = 0,
			speed = 0,
			born = 0,
			y = 0,
			pm = nil :: any,
			x = 0,
			z = 0,
		}
	p.id, p.kind, p.ownerUserId, p.path, p.speed = id, kind, owner, path, speed
	p.born = os.clock()
	p.y = if isEnemyKind(kind) then K.PROJECTILE_Y_ENEMY else K.PROJECTILE_Y_PLAYER
	p.total = ProjectilePath.length(path)
	p.x, p.z = path[1], path[2]
	arrived[id] = nil
	local pm = pool:Get()
	p.pm = pm
	local ally = not isEnemyKind(kind) and owner ~= localPlayer.UserId
	-- Allies' bolts drop to 40% (× the allyVfx setting) so your own stay readable (06 §7.2);
	-- enemies' never fade.
	if ally then
		for i, part in pm.parts do
			part.Transparency = 1 - (1 - pm.base[i]) * allyOpacity
		end
	end
	pm.root.CFrame = CFrame.new(p.x, p.y, p.z)
	pm.model.Parent = enemyFolder
	if pm.trail then
		pm.trail:Clear()
		-- Battery Saver draws allies' bolts as plain shapes (06 §5.3: "ally VFX as simple").
		local VFXController = controller("VFXController")
		local saver = VFXController and VFXController.isBatterySaver and VFXController.isBatterySaver()
		pm.trail.Enabled = not (ally and saver)
	end
	projectiles[id] = p
	projectileCount += 1

	local Audio = controller("AudioController")
	if Audio and Audio.play then
		local at = Vector3.new(p.x, 1, p.z)
		if kind == PKind.TurretShot then
			Audio.play("TurretShot", at)
		elseif kind == PKind.Wrench and owner ~= localPlayer.UserId then
			Audio.play("BoltWrenchCast", at)
		elseif kind == PKind.BigStarBolt then
			Audio.play("StarBoltCast", at)
		elseif (kind == PKind.StarBolt or kind == PKind.HopBolt) and owner ~= localPlayer.UserId then
			Audio.play(if kind == PKind.StarBolt then "QuickShotCast" else "HopBackCast", at)
		end
	end
	for _, fn in table.clone(projectileListeners) do
		xpcall(fn, function(err: unknown)
			warn("[EntityRenderer] onProjectile listener error:", err)
		end, kind, owner, p.x, p.z)
	end
end

local function onProjectiles(batch: any)
	if type(batch) ~= "table" then
		return
	end
	for _, ev in batch do
		if type(ev) == "table" then
			if ev.op == "spawn" then
				spawnProjectile(ev)
			elseif ev.op == "end" and type(ev.id) == "number" then
				onProjectileEnded(ev.id, ev.hit == true)
			end
		end
	end
end

local LOOK_AHEAD = 0.5 -- studs: the second sample that gives the flight direction

local function updateProjectiles(now: number)
	if projectileCount == 0 then
		if next(arrived) ~= nil then
			sweepArrived(now)
		end
		return
	end
	for _, p in projectiles do
		local age = now - p.born
		local dist = age * p.speed
		if dist >= p.total then
			endProjectile(p, false, "arrived") -- arrived; a late server "end" still finds it in `arrived`
			continue
		end
		local x, z = ProjectilePath.pointAt(p.path, dist)
		local ax, az = ProjectilePath.pointAt(p.path, dist + LOOK_AHEAD)
		p.x, p.z = x, z
		local dx, dz = ax - x, az - z
		if dx * dx + dz * dz < 1e-8 then
			dx, dz = 0, -1 -- the very end of a hop: keep any forward direction
		end
		local cf = CFrame.lookAt(Vector3.new(x, p.y, z), Vector3.new(x + dx, p.y, z + dz))
		local spin = SPIN_KINDS[p.kind]
		if spin then
			cf *= if p.kind == PKind.Wrench then CFrame.Angles(0, age * spin, 0) else CFrame.Angles(0, 0, age * spin)
		end
		p.pm.root.CFrame = cf
	end
	sweepArrived(now)
end

local function clearProjectiles()
	for _, p in projectiles do
		endProjectile(p, false, "clear")
	end
	for id, rec in arrived do
		arrived[id] = nil
		table.insert(arrivedFree, rec)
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

-- State-driven placeholder animation: only root offsets, so it costs one CFrame per entity.
local function pose(view: View, moved: number): (number, number, number, number)
	local t = animClock - view.stateSince
	local s = view.state
	local d = view.data
	local h = d.height * d.scale
	local rig = d.rig
	local y, pitch, roll, yawWobble = d.hover * d.scale, 0, 0, 0
	local spawnT = (animClock - view.spawnedAt) / K.SPAWN_RISE_SECONDS
	if spawnT < 1 then
		if view.summonKind then
			y += (1 - spawnT) * (1 - spawnT) * K.SUMMON_DROP_STUDS -- drops in and lands
		else
			y -= (1 - spawnT) * h
		end
	end
	if rig == "Support" then
		y += math.sin(animClock * 2.2 + view.phase) * 0.25 -- lanterns always bob in the air
	elseif rig == "Bomber" then
		-- A round roller: the body rolls with the distance it covers.
		view.roll = (view.roll + moved / math.max(d.radius * d.scale, 0.5)) % (2 * math.pi)
		pitch = -view.roll
	end
	if s == State.Idle then
		y += math.sin(animClock * 2 + view.phase) * 0.05 * h
	elseif s == State.Notice then
		y += math.max(0, math.sin(math.min(t, 0.3) / 0.3 * math.pi)) * 0.25 * h
	elseif s == State.Approach then
		if rig ~= "Bomber" and rig ~= "Spawner" and rig ~= "Shooter" then
			y += math.abs(math.sin(animClock * 9 + view.phase)) * 0.06 * h
			roll = math.sin(animClock * 9 + view.phase) * 0.06
		end
	elseif s == State.Telegraph then
		local k = math.min(1, t / 0.4)
		if rig == "Charger" then
			-- Head down, scraping the ground before the rush.
			pitch = -0.15 * k
			roll = math.sin(animClock * 30) * 0.04 * k
		elseif rig == "Spawner" then
			y += math.abs(math.sin(animClock * 10)) * 0.08 * h * k -- the nest pulses
		else
			-- Wind-up: rear back and crouch, with a tremble that grows (readable "about to hit").
			pitch += 0.22 * k
			y -= 0.08 * h * k
		end
		yawWobble = math.sin(animClock * 40) * 0.03 * k
	elseif s == State.Attack then
		pitch += -0.3 * math.max(0, 1 - t / 0.25)
	elseif s == State.Recover then
		pitch += -0.12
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

local function updateStars(view: View, now: number)
	if view.dizzyUntil <= now then
		if view.stars then
			releaseStars(view)
		end
		return
	end
	local stars = view.stars
	if stars == nil then
		local list: { BasePart } = {}
		for i = 1, K.DIZZY_STARS do
			list[i] = starPool:Get()
		end
		stars = list
		view.stars = list
	end
	assert(stars ~= nil, "unreachable")
	local d = view.data
	local top = d.height * d.scale + d.hover * d.scale + 0.6
	local r = math.max(1.2, d.radius * d.scale * 0.5)
	local spin = now * K.DIZZY_SPIN_HZ * 2 * math.pi
	for i, star in stars do
		local a = spin + i * (2 * math.pi / K.DIZZY_STARS)
		star.CFrame = CFrame.new(view.px + math.cos(a) * r, top + math.sin(a * 2) * 0.3, view.pz + math.sin(a) * r)
			* CFrame.Angles(0, a * 2, math.pi / 4)
	end
end

local function onRender(dt: number)
	animClock += dt * timeScale
	local nowClock = os.clock()
	local frozen = nowClock < hitStopUntil
	if next(views) ~= nil and nowClock - lastSnapshotAt > K.STALE_SNAPSHOT_SECONDS then
		releaseAllViews() -- the stream stopped (left the run in the Dev place, lost connection)
	end
	local rt = Workspace:GetServerTimeNow() - Combat.Lag.interpDelay
	for _, view in views do
		local blink = view.state == State.Telegraph
			and view.data.rig == "Bomber"
			and math.floor(animClock * K.BLINK_HZ) % 2 == 0
		if nowClock < view.flashUntil then
			setTint(view, 1)
		else
			setTint(view, if blink then 2 else 0)
		end
		if frozen then
			continue
		end
		local x, z, yaw = sampleAt(view, rt)
		local dx, dz = x - view.px, z - view.pz
		local moved = math.sqrt(dx * dx + dz * dz)
		view.px, view.pz = x, z
		local y, pitch, roll, yawWobble = pose(view, moved)
		local d = view.data
		if d.pivot > 0 then
			local pivot = d.pivot * d.scale
			d.root.CFrame = CFrame.new(x, y + pivot, z)
				* CFrame.Angles(0, yaw + yawWobble, 0)
				* CFrame.Angles(pitch, 0, roll)
				* CFrame.new(0, -pivot, 0)
		else
			d.root.CFrame = CFrame.new(x, y, z) * CFrame.Angles(0, yaw + yawWobble, 0) * CFrame.Angles(pitch, 0, roll)
		end
		animateBones(view, moved, dt * timeScale)
		updateStars(view, nowClock)
	end
	if not frozen then
		updateProjectiles(nowClock)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- Fills `out` with AutoAim.Candidate records (tables are reused) and returns the count.
-- Enemies only: summons are on the players' team.
function EntityRenderer.getTargets(out: { any }): number
	local n = 0
	for _, view in views do
		if view.hpFrac > 0 and view.summonKind == nil then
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

-- Body center of the entity as currently drawn (damage numbers, sounds, VFX anchors).
function EntityRenderer.getPosition(id: number): Vector3?
	local view = views[id]
	if view == nil then
		return nil
	end
	local d = view.data
	return Vector3.new(view.px, (d.height * 0.6 + d.hover) * d.scale, view.pz)
end

-- Top of the model (damage numbers float from here).
function EntityRenderer.getHeight(id: number): number?
	local view = views[id]
	if view == nil then
		return nil
	end
	local d = view.data
	return (d.height + d.hover) * d.scale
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
	local now = os.clock()
	if reduceFlashes and now < view.flashUntil + K.REDUCED_FLASH_GAP then
		return -- a fast hit stream would strobe; one soft flash per gap is enough feedback
	end
	view.flashUntil = now + VFX.HitFlashSeconds
	setTint(view, 1)
end

-- Enemies fighting a player (drives the music Fight stem). Summons never count.
function EntityRenderer.getAggroCount(): number
	local n = 0
	for _, view in views do
		if view.summonKind == nil and hasFlag(view.flags, Flag.Aggro) then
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

-- [v2]
function EntityRenderer.isSummon(id: number): boolean
	local view = views[id]
	if view then
		return view.summonKind ~= nil
	end
	return summonOwners[id] ~= nil
end

-- [v2] Owner userId from SummonSpawned (nil = enemy or not announced yet).
function EntityRenderer.getOwner(id: number): number?
	return summonOwners[id]
end

-- [v2] Minimap feed: { id, x, z, kind } with kind "enemy" | "elite" | "boss" | "summon".
-- Entries are reused tables; returns the count.
function EntityRenderer.getAll(out: { { id: number, x: number, z: number, kind: string } }): number
	local n = 0
	for _, view in views do
		n += 1
		local e = out[n]
		if e == nil then
			e = { id = 0, x = 0, z = 0, kind = "enemy" }
			out[n] = e
		end
		e.id, e.x, e.z = view.id, view.px, view.pz
		if view.summonKind then
			e.kind = "summon"
		elseif hasFlag(view.flags, Flag.Boss) then
			e.kind = "boss"
		elseif hasFlag(view.flags, Flag.Elite) then
			e.kind = "elite"
		else
			e.kind = "enemy"
		end
	end
	return n
end

-- Extension (contract gap): the drawn summon of `kind` owned by `ownerUserId` (0 = none).
-- VFXController anchors Mega Gizmo stomps on the local player's Gizmo with it.
function EntityRenderer.findSummon(ownerUserId: number, kind: string): number
	for id, view in views do
		if view.summonKind == kind and summonOwners[id] == ownerUserId then
			return id
		end
	end
	return 0
end

-- Extension (contract gap): fn(kind, ownerUserId, x, z) when a projectile spawns (HeroAnimator
-- plays other heroes' throw pose from it). Returns a disconnect function.
function EntityRenderer.onProjectile(fn: (number, number, number, number) -> ()): () -> ()
	table.insert(projectileListeners, fn)
	return function()
		local i = table.find(projectileListeners, fn)
		if i then
			table.remove(projectileListeners, i)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function newStar(): BasePart
	local star = Instance.new("Part")
	star.Name = "DizzyStar"
	star.Size = Vector3.new(0.6, 0.6, 0.15)
	star.Material = NEON
	star.Color = Color.fromHex(Palette.Gold)
	star.Anchored = true
	star.CanCollide = false
	star.CanQuery = false
	star.CanTouch = false
	star.CastShadow = false
	return star
end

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
	label.FontFace = K.WORLD_FONT
	label.TextScaled = true
	label.Text = "▼"
	label.TextColor3 = WHITE
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0
	label.Parent = chevron
	chevron.Parent = folder

	starPool = Pool.new(function(): BasePart
		local star = newStar()
		star.Parent = folder
		return star
	end, function(star: BasePart)
		star.CFrame = CFrame.new(0, -5000, 0)
	end, K.DIZZY_STARS * 2)

	for typeId, count in POOL_PREWARM do
		poolFor(typeId):Prewarm(count)
	end
end

function EntityRenderer.Start()
	local remotes = Remotes.wait()
	trove:Connect(remotes.Snapshots.OnClientEvent, onSnapshot)
	trove:Connect(remotes.Projectiles.OnClientEvent, onProjectiles)
	trove:Connect(RunService.RenderStepped, onRender)

	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.EntityDied, function(ev)
		local id = ev.id
		local view = if type(id) == "number" then views[id] else nil
		if view then
			killView(view, true)
		elseif type(id) == "number" and type(ev.x) == "number" and type(ev.z) == "number" then
			tombstones[id] = os.clock() + K.TOMBSTONE_SECONDS
			local typeId = tonumber(ev.typeId) or 0
			local scale = if ev.elite then modifierScale(1) else 1
			local height = defRadius(typeId) * 2
			burstFor(typeId, scale, ev.x, ev.z, height * scale)
		end
	end))
	trove:Add(StateEvents.on(E.SummonSpawned, function(ev)
		local id, owner = ev.id, ev.ownerUserId
		if type(id) ~= "number" or type(owner) ~= "number" then
			return
		end
		summonOwners[id] = owner
		local view = views[id]
		if view then
			applyOwner(view)
			updatePlate(view)
		end
	end))
	trove:Add(StateEvents.on(E.Dizzy, function(ev)
		local id, seconds = ev.id, tonumber(ev.seconds)
		if type(id) ~= "number" or seconds == nil then
			return
		end
		local untilClock = os.clock() + seconds / math.max(timeScale, 0.05)
		local view = views[id]
		if view then
			view.dizzyUntil = untilClock
		else
			dizzyPending[id] = untilClock
		end
	end))
	trove:Add(StateEvents.on(E.BossEnd, function(ev)
		local view = if type(ev.entityId) == "number" then views[ev.entityId] else nil
		if view then
			view.dizzyUntil = 0
		end
	end))
	trove:Add(StateEvents.on(E.TimeScale, function(ev)
		if type(ev.scale) == "number" then
			timeScale = math.clamp(ev.scale, 0, 1)
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		-- A new area: anything still drawn belongs to the old one. Time scale is per room on the
		-- server, so a slowed room we leave may never send us its reset.
		timeScale = 1
		releaseAllViews()
		clearProjectiles()
	end))
	-- [v3] Settings (reduceFlashes, allyVfx) and the climb's Twist (Big Ones scale).
	local function syncSettings()
		local profile = ClientState.get()
		local s = profile and profile.settings
		reduceFlashes = s ~= nil and s.reduceFlashes == true
		local ally = if s and type(s.allyVfx) == "number" then math.clamp(s.allyVfx, 0, 1) else 1
		allyOpacity = VFX.AllyOpacity * ally
	end
	local function applyTwist()
		local scale = Twists.enemyScale(currentTwist())
		if scale == twistScale then
			return
		end
		twistScale = scale
		for _, view in views do
			if view.summonKind == nil then
				applyScale(view)
				updatePlate(view)
			end
		end
	end
	syncSettings()
	applyTwist()

	trove:Add(ClientState.onChanged(function(what: string)
		if what == "profile" or what == "settings" then
			syncSettings()
		elseif what == "twist" then
			applyTwist()
		end
		if what == "room" and ClientState.inHub() then
			releaseAllViews() -- the hub has no enemies; the run's stream may simply stop
			clearProjectiles()
		elseif what == "party" then
			for _, view in views do
				if view.summonKind then
					applyOwner(view) -- party colors may have changed
				end
			end
		end
	end))

	trove:Connect(localPlayer.CharacterRemoving, function()
		EntityRenderer.setTarget(0)
	end)
	trove:Add(function()
		releaseAllViews()
		clearProjectiles()
		for _, pool in pools do
			pool:Destroy()
		end
		table.clear(pools)
		for _, pool in projectilePools do
			pool:Destroy()
		end
		table.clear(projectilePools)
		starPool:Destroy()
	end)
end

function EntityRenderer.Destroy()
	trove:Clean()
end

return EntityRenderer
