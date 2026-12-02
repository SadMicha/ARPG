--!strict
-- Client-only visuals (06 §7, 01 §7-§8, ARCHITECTURE §6.4): own skill shapes in Player Cyan /
-- Skill White, red grow-fill telegraphs, damage numbers, death bursts, loot beams, health orbs and
-- level-up flair. Everything is built from pooled flat Neon parts (no external assets yet) and
-- animated by one Heartbeat loop, so a busy fight allocates almost nothing after warm-up.
-- Telegraphs are never dropped; everything else respects the particle budget (06 §7.3).
--
-- [v2]
-- - Mox skill shapes in the cyan family with his teal accent (06 §7.1): Bolt Wrench toss flash,
--   Turret Pop drop-in, Magnet Mine pull ring, Mega Gizmo growth + stomps on your Gizmo. Brann's
--   Sparks show too (Triple Drop line, pull rings from Thundernap Hammer).
-- - Summon pops (SummonSpawned), the co-op revive ring (cyan ring + shrinking timer + a "stand
--   here" icon, no words), the Lantern Keeper's gold link beam, the run's golden trail, end-portal
--   glow, Spark and Forge feedback, station sky beams, the Legendary sky beam + Legendary moment.
-- - Dev place: the per-player lighting preset (Player attribute "LightingPreset", set by
--   WorldBuilder.applyLightingFor) is applied here, next to the Battery Saver lighting switches.
--
-- [v3]
-- - Vela (cyan/white + pale star glints, HeroAccent.vela): Quick Shot muzzle glint, Arrow Rain ring
--   with falling streaks for its whole duration (follows her with Stargazer Grips), Hop Back
--   afterimage + fan flash, Constellation star marks joined by lines and the star beams, the Star
--   Burst pop where a Star Bolt stops, Comet Boots' lingering cyan dodge trail, Shellheart's shell.
-- - Coralcrest: Queen Clatterclaw's tide (red flood fill everywhere except the raised sandbar
--   outlines, then water), Frost Blue ripple rings on tide pools (+ the splash sound on entry).
-- - Prism Climb: Popcorn pops are normal red circles (a local one is drawn if the server's never
--   arrives), Zoomies speed lines behind moving heroes.
-- - Loot Sweep: swept items fly from where they lay into the hero (pooled, capped).
-- - Lumi's Lantern: a warm glow ring + floating lantern under every hero with the Lantern attribute.
-- - The wordless ending (EndingScene beats): the Prism glows, the sky cracks, violet light pours out.
-- - Settings: colorBlind swaps colors from Palette.ColorBlind[preset] and dashes telegraph edges;
--   reduceFlashes turns screen flashes into soft edge glows; allyVfx scales allies' VFX.
-- - Battery Saver tiers: 0 = full, 1 = Battery Saver (06 §5.3), 2 = Minimal (auto, when the Saver is
--   on and the frame rate is still too low): fewer pieces again, no speed lines or ally pops.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local CombatEventCodec = require(Shared.Logic.CombatEventCodec)
local Damage = require(Shared.Logic.Damage)
local Shapes2D = require(Shared.Logic.Shapes2D)
local VFX = require(Shared.Config.VFX)
local Palette = require(Shared.Config.Palette)
local Budgets = require(Shared.Config.Budgets)
local UI = require(Shared.Config.UI)
local Skills = require(Shared.Config.Skills)
local Summons = require(Shared.Config.Summons)
local Heroes = require(Shared.Config.Heroes)
local Combat = require(Shared.Config.Combat)
local Enemies = require(Shared.Config.Enemies)
local Hub = require(Shared.Config.Hub)
local LightingConfig = require(Shared.Config.Lighting)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local Loot = require(Shared.Config.Loot)
local Legendaries = require(Shared.Config.Legendaries)
local SparksConfig = require(Shared.Config.Sparks)
local CameraConfig = require(Shared.Config.Camera)
local Legendary = require(Shared.Logic.Legendary)
local Twists = require(Shared.Logic.Twists)
local Color = require(Shared.Util.Color)
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)

-- Local constants (visual tuning, not design numbers; listed as gaps).
local K = {
	-- Damage numbers, revive markers and the Legendary moment use the UI's Montserrat Black
	-- (UI_STYLE §3), like the reference's heavy geometric sans.
	WORLD_FONT = Font.new(UI.Fonts.uiFamily, Enum.FontWeight.Heavy, Enum.FontStyle.Normal),
	FAR = CFrame.new(0, -5000, 0),
	PIECE_THICKNESS = 0.06,
	Y_OWN = 0.03, -- own ground VFX sit below telegraphs (06 §7.2: telegraphs draw on top)
	Y_TELE_FILL = VFX.Telegraph.heightAboveFloor,
	Y_TELE_EDGE = VFX.Telegraph.heightAboveFloor + 0.02,
	RING_SEGMENTS = 24,
	SMALL_RING_SEGMENTS = 16,
	FAN_SLICES = 8,
	EDGE_WIDTH = 0.35,
	ARC_LIFE = 0.18,
	IMPACT_LIFE = 0.3,
	DODGE_TRAIL_LIFE = 0.3,
	NUMBER_RISE = 3, -- studs over the float time
	NUMBER_TEXT = 26,
	ORB_SIZE = 1.2,
	ORB_FLY = 0.2,
	BEAM_WIDTH = 0.45,
	LEVEL_UP_LIFE = 0.9,
	FPS_SAMPLE_SECONDS = VFX.BatterySaver.sampleSeconds, -- auto-detect window (06 §5.3)
	FPS_LOW = VFX.BatterySaver.fpsLow,
	DODGE_TRAIL_DEDUPE = 0.5, -- a Dodged event right after a local dodge needs no second trail
	MAX_TELEGRAPHS = 64,
	-- [v2]
	LINE_IMPACT_SPACING = Combat.LineImpactSpacing,
	MAX_TRAIL_DOTS = 80,
	TRAIL_DOT_RADIUS = 0.45,
	REVIVE_TIMEOUT = 1.5, -- seconds without a ReviveRing update: the ring is gone
	REVIVE_ICON_TEXT = "▼", -- the "stand here" marker (an icon, never a word)
	LINK_BEAM_WIDTH = 0.35,
	LINK_BEAM_TIMEOUT = 1, -- seconds an end entity may be missing before the beam drops
	SKY_BEAM_HEIGHT = 200, -- "to the screen top" (VFX.LootBeamHeight[4])
	LEGENDARY_BANNER_SECONDS = 2.4,
	SUMMON_POP_DELAY = 0.15, -- SummonSpawned can beat the first snapshot; look a moment later
	LIGHTING_ATTRIBUTE = Protocol.PlayerAttr.LightingPreset, -- WorldBuilder.applyLightingFor
	-- [v3]
	MINIMAL_FPS = 20, -- Battery Saver on and still below this: drop to the Minimal tier
	MINIMAL_PARTICLE_MULT = 0.5, -- Minimal tier: on top of VFX.BatterySaver.particleMult
	RAIN_STREAKS = 6,
	RAIN_FALL_SECONDS = 0.22,
	RAIN_FALL_HEIGHT = 12,
	MARK_HEIGHT = 1.5, -- studs above the target's top
	MARK_LINE_WIDTH = 0.18,
	HOP_AFTERIMAGE_LIFE = 0.35,
	TIDE_SHAPE = 4, -- AIService flags tide circles with `tide = true`; a shape 4 / "tide" also counts
	TIDE_SANDBAR_RIM = 0.6, -- studs of the white sandbar outline (the shape cue)
	TIDE_SANDBAR_LIFT = 0.04, -- sandbars draw above the red fill so the fill reads as "around" them
	POOL_DRAW_RANGE = 90, -- studs from the hero; farther tide pools are not decorated
	POOL_MAX_DRAWN = 8,
	POOL_RING_SEGMENTS = 12,
	POOL_RIPPLE_SECONDS = 1.6,
	POP_GRACE = 0.2, -- seconds to wait for the server's Popcorn telegraph before drawing our own
	POP_MATCH_STUDS = 2, -- a server circle this close to a death counts as its pop
	SPEED_LINES = 16, -- Zoomies: pooled streaks shared by every hero
	SPEED_LINE_INTERVAL = 0.06,
	SPEED_LINE_LIFE = 0.25,
	SPEED_LINE_MIN_SPEED = 8, -- studs/s before a hero sprouts speed lines
	SPEED_LINE_RANGE = 60, -- other heroes' lines only this close (same rule as cosmetics, 06 §7.5)
	SWEEP_MAX_FLY = 12, -- Loot Sweep: at most this many items fly at once; the rest just vanish
	SWEEP_STAGGER = 0.04,
	LOOT_MEMORY_SECONDS = 2, -- keep a picked item's spot this long for a late LootSweep
	LANTERN_RING_RADIUS = 2.2,
	ENDING_SKY_DISTANCE = 110, -- the sky crack hangs this far ahead of the camera's view ...
	ENDING_SKY_HEIGHT = 55, -- ... and this high
	ENDING_CRACK_BARS = 8,
	ENDING_FADE = 1.5,
	EDGE_GLOW_SECONDS = 0.35, -- reduceFlashes: a screen flash becomes an edge glow this long
	DROP_RANK = { ally = 1, death = 2, loot = 3, own = 4, telegraph = 5, ui = 5 },
	FILL_T = 1 - VFX.Telegraph.fillAlpha,
	EDGE_T = 1 - VFX.Telegraph.edgeAlpha,
	ARC_EDGE_SEGMENTS = 12,
	RECENT_CIRCLES = 16,
	REVIVE_TOTAL = Combat.Respawn.coopRingSeconds,
}

local Kind = Protocol.CombatEventKind
local CFlag = Protocol.CombatFlag

local VFXController = {}

-- Mutable controller state (one table keeps the chunk under Luau's 200-local limit).
local S = {
	registry = (nil :: any) :: Types.Registry,
	folder = (nil :: any) :: Folder,
	numberAnchor = (nil :: any) :: Part,
	isMobile = false,
	batterySaver = false,
	batterySaverForced = false, -- the player chose explicitly; auto-detect must not override
	-- [v3] 0 = full, 1 = Battery Saver, 2 = Minimal (auto only).
	qualityTier = 0,
	colorBlindPreset = "off",
	reduceFlashes = false,
	allyVfx = 1, -- settings.allyVfx: 0..1 multiplier on allies' VFX opacity
	playerList = {} :: { Player }, -- kept by PlayerAdded/Removing so per-frame loops never allocate
	timeScale = 1,
	lastLocalDodgeAt = -math.huge,
	lastDodgeCharges = Skills.Dodge.charges,
	livePieces = 0,
	liveShards = 0,
	flatPool = (nil :: any) :: Pool.Pool<BasePart>,
	wedgePool = (nil :: any) :: Pool.Pool<BasePart>,
	discPool = (nil :: any) :: Pool.Pool<BasePart>,
	ballPool = (nil :: any) :: Pool.Pool<BasePart>,
	effects = {} :: { Effect },
	hooksCache = nil :: { [string]: any }?,
	markCandidates = {} :: { any },
	shieldShell = nil :: BasePart?,
	telegraphs = {} :: { [number]: Telegraph },
	telegraphCount = 0,
	localTelegraphEnds = {} :: { number }, -- local telegraphs that finished this frame
	nextLocalTid = -1, -- local tids are negative so they never collide with the server's
	recentCircles = {} :: { RecentCircle },
	recentHead = 0,
	numberPool = (nil :: any) :: Pool.Pool<NumberEntry>,
	activeNumbers = {} :: { NumberEntry },
	orbs = {} :: { [number]: Orb },
	beams = {} :: { [number]: Beam },
	tides = {} :: { [number]: Tide }, -- by boss entity id
	tideByTid = {} :: { [number]: Tide },
	tidePools = {} :: { [BasePart]: boolean },
	poolViews = {} :: { [BasePart]: PoolView },
	poolViewCount = 0,
	poolCheckAccumulator = 0,
	inPool = false,
	pendingPops = {} :: { PendingPop },
	speedLines = {} :: { SpeedLine },
	speedHead = 0,
	speedAccumulator = 0,
	lootSpots = {} :: { [number]: LootSpot },
	lootPurgeAccumulator = 0,
	lanternViews = {} :: { [Player]: LanternView },
	glowGui = nil :: ScreenGui?,
	glowEdges = {} :: { Frame },
	glowToken = 0,
	ending = nil :: Ending?,
	storedLighting = {} :: { [Instance]: boolean },
	reviveRings = {} :: { [number]: ReviveRing },
	linkBeams = {} :: { [number]: LinkBeam },
	trailDots = {} :: { BasePart },
	momentGui = nil :: ScreenGui?,
	momentEdges = {} :: { Frame },
	momentTitle = nil :: TextLabel?,
	momentName = nil :: TextLabel?,
	momentToken = 0,
	decodedEvents = {} :: { CombatEventCodec.Event },
}
local trove = Trove.new()
local localPlayer = Players.LocalPlayer
local rng = Random.new()

-- Reserved colors (applyColorBlind swaps some of them).
local C = {
	CYAN = Color.fromHex(Palette.PlayerCyan),
	WHITE = Color.fromHex(Palette.SkillWhite),
	RED = Color.fromHex(Palette.DangerRed),
	MINT = Color.fromHex(Palette.MintGreen),
	INK = Color.fromHex(Palette.Ink),
	MAGENTA = Color.fromHex(Palette.WeakSpotMagenta),
	ENEMY_BODY = Color.fromHex(Palette.SunfallCove.EnemyBody),
	AMBER = Color.fromHex(Palette.Rarity[Protocol.Rarity.Legendary]),
	SKY = Color.fromHex(Palette.LegendarySkyBeam),
	TRAIL_GOLD = Color.fromHex(Palette.GoldenTrail),
	LANTERN_GOLD = Color.fromHex(Palette.Glimmerwood.Accent),
	EMBER = Color.fromHex(Palette.Ember),
	RARE_GOLD = Color.fromHex(Palette.Gold),
	-- [v3]
	FROST = Color.fromHex(Palette.FrostBlue),
	SHELL = Color.fromHex(Palette.Coralcrest.Shell),
	WATER = Color.fromHex(Coralcrest.Tide.waterHex or Palette.Coralcrest.Water),
	VIOLET = Color.fromHex(Palette.PrismClimb.Accent),
	PRISM = Color.fromHex(Palette.PrismCrystal),
	VELA = Color.fromHex(Palette.HeroAccent.vela),
}

-- [v3] Color-blind presets (05 §7): Palette.ColorBlind[preset][key] replaces a reserved color.
local function swapHex(key: string, fallback: string): string
	local preset = (Palette.ColorBlind :: any)[S.colorBlindPreset]
	local hex = if type(preset) == "table" then preset[key] else nil
	return if type(hex) == "string" then hex else fallback
end

local function rarityColor(rarity: number): Color3
	local preset = (Palette.ColorBlind :: any)[S.colorBlindPreset]
	local swapped = if type(preset) == "table" and type(preset.Rarity) == "table" then preset.Rarity[rarity] else nil
	return Color.fromHex(swapped or Palette.Rarity[rarity] or Palette.Rarity[1])
end

local function applyColorBlind()
	C.MINT = Color.fromHex(swapHex("MintGreen", Palette.MintGreen))
	C.FROST = Color.fromHex(swapHex("FrostBlue", Palette.FrostBlue))
	C.RED = Color.fromHex(swapHex("DangerRed", Palette.DangerRed))
	C.CYAN = Color.fromHex(swapHex("PlayerCyan", Palette.PlayerCyan))
end

---------------------------------------------------------------------------------------------
-- Piece pools

local function newPiece(className: string): BasePart
	local part: BasePart
	if className == "Wedge" then
		part = Instance.new("WedgePart")
	else
		local p = Instance.new("Part")
		if className == "Disc" then
			p.Shape = Enum.PartType.Cylinder
		elseif className == "Ball" then
			p.Shape = Enum.PartType.Ball
		end
		part = p
	end
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Transparency = 1
	part.CFrame = K.FAR
	part.Parent = S.folder
	return part
end

local function parkPiece(part: BasePart)
	part.Transparency = 1
	part.CFrame = K.FAR
	part.Material = Enum.Material.Neon -- a few effects (the anvil) borrow pieces as plastic
end

-- Budget multiplier per quality tier (06 §5.3: Battery Saver = particles × 0.5).
local function tierMult(): number
	if S.qualityTier >= 2 then
		return VFX.BatterySaver.particleMult * K.MINIMAL_PARTICLE_MULT
	elseif S.qualityTier == 1 then
		return VFX.BatterySaver.particleMult
	end
	return 1
end

local function particleBudget(): number
	local base = if S.isMobile then Budgets.Particles.mobile else Budgets.Particles.desktop
	return base * tierMult()
end

local function shardBudget(): number
	local base = if S.isMobile then Budgets.DeathBurstPool.mobile else Budgets.DeathBurstPool.desktop
	return base * tierMult()
end

-- Drop order (06 §7.3): ally skills, enemy deaths, loot beams, own skills; telegraphs never.

local function canSpend(category: string, count: number): boolean
	if category == "telegraph" or category == "ui" then
		return true
	end
	local budget = particleBudget()
	local rank = K.DROP_RANK[category] or 4
	-- Lower-ranked categories get a smaller share so higher ones still fit when we are busy.
	local share = budget * (0.55 + 0.1 * rank)
	return S.livePieces + count <= share
end

local function take(pool: Pool.Pool<BasePart>): BasePart
	S.livePieces += 1
	return pool:Get()
end

local function give(pool: Pool.Pool<BasePart>, part: BasePart)
	S.livePieces -= 1
	pool:Release(part)
end

---------------------------------------------------------------------------------------------
-- Shape placement (all on the XZ plane; Shapes2D yaw convention)

-- Flat bar from (ax, az) to (bx, bz).
local function placeBar(part: BasePart, ax: number, az: number, bx: number, bz: number, y: number, width: number)
	local dx, dz = bx - ax, bz - az
	local len = math.sqrt(dx * dx + dz * dz)
	if len < 1e-3 then
		part.Size = Vector3.new(width, K.PIECE_THICKNESS, width)
		part.CFrame = CFrame.new(ax, y, az)
		return
	end
	local mid = Vector3.new((ax + bx) / 2, y, (az + bz) / 2)
	part.Size = Vector3.new(width, K.PIECE_THICKNESS, len)
	part.CFrame = CFrame.lookAt(mid, mid + Vector3.new(dx, 0, dz))
end

local function placeRing(
	pieces: { BasePart },
	first: number,
	n: number,
	cx: number,
	cz: number,
	y: number,
	radius: number,
	width: number
)
	local step = 2 * math.pi / n
	for i = 0, n - 1 do
		local a0, a1 = i * step, (i + 1) * step
		local part = pieces[first + i]
		placeBar(
			part,
			cx + math.cos(a0) * radius,
			cz + math.sin(a0) * radius,
			cx + math.cos(a1) * radius,
			cz + math.sin(a1) * radius,
			y,
			width
		)
	end
end

-- Arc edge of a cone (n segments from -half to +half around (dirX, dirZ)).
local function placeArc(
	pieces: { BasePart },
	first: number,
	n: number,
	ox: number,
	oz: number,
	dirX: number,
	dirZ: number,
	range: number,
	half: number,
	y: number,
	width: number
)
	local base = math.atan2(dirZ, dirX)
	local step = 2 * half / n
	for i = 0, n - 1 do
		local a0 = base - half + i * step
		local a1 = a0 + step
		placeBar(
			pieces[first + i],
			ox + math.cos(a0) * range,
			oz + math.sin(a0) * range,
			ox + math.cos(a1) * range,
			oz + math.sin(a1) * range,
			y,
			width
		)
	end
end

-- An isosceles triangle from apex (ox, oz) along unit (ux, uz), length L, half width w, made of
-- two right-angle WedgeParts (their right angle sits on the far edge midpoint).
local function placeTriangle(
	wA: BasePart,
	wB: BasePart,
	ox: number,
	oz: number,
	ux: number,
	uz: number,
	L: number,
	w: number,
	y: number
)
	L = math.max(L, 0.05)
	w = math.max(w, 0.05)
	local u = Vector3.new(ux, 0, uz)
	local p = Vector3.new(-uz, 0, ux)
	local apex = Vector3.new(ox, y, oz)
	-- Wedge local axes: Z runs from the apex side (front, -Z) to the full-height back (+Z) = u;
	-- Y runs from the base line to the tip = p; X completes a right-handed frame.
	local centerA = apex + u * (L / 2) + p * (w / 2)
	wA.Size = Vector3.new(K.PIECE_THICKNESS, w, L)
	wA.CFrame = CFrame.fromMatrix(centerA, p:Cross(u), p, u)
	local q = -p
	local centerB = apex + u * (L / 2) + q * (w / 2)
	wB.Size = Vector3.new(K.PIECE_THICKNESS, w, L)
	wB.CFrame = CFrame.fromMatrix(centerB, q:Cross(u), q, u)
end

local function placeFan(
	pieces: { BasePart },
	first: number,
	slices: number,
	ox: number,
	oz: number,
	dirX: number,
	dirZ: number,
	range: number,
	half: number,
	y: number
)
	local base = math.atan2(dirZ, dirX)
	local step = 2 * half / slices
	local w = range * math.tan(step / 2)
	for i = 0, slices - 1 do
		local a = base - half + (i + 0.5) * step
		placeTriangle(pieces[first + 2 * i], pieces[first + 2 * i + 1], ox, oz, math.cos(a), math.sin(a), range, w, y)
	end
end

local function placeDisc(part: BasePart, cx: number, cz: number, y: number, radius: number)
	local d = math.max(radius * 2, 0.05)
	part.Size = Vector3.new(K.PIECE_THICKNESS, d, d)
	-- Cylinder axis is X; roll it upright so the flat face lies on the ground.
	part.CFrame = CFrame.new(cx, y, cz) * CFrame.Angles(0, 0, math.pi / 2)
end

local function colorAll(pieces: { BasePart }, first: number, last: number, color: Color3, transparency: number)
	for i = first, last do
		local part = pieces[i]
		part.Color = color
		part.Transparency = transparency
	end
end

local function setTransparency(pieces: { BasePart }, transparency: number)
	for _, part in pieces do
		part.Transparency = transparency
	end
end

---------------------------------------------------------------------------------------------
-- Effects (one Heartbeat loop drives all of them)

type Effect = {
	pieces: { BasePart },
	pools: { Pool.Pool<BasePart> },
	born: number,
	life: number,
	category: string,
	update: (Effect, number, number) -> (), -- (fx, t01, dt)
	onDone: ((Effect) -> ())?,
	data: { [string]: any },
	shards: number,
}

local function newEffect(category: string, life: number, update: (Effect, number, number) -> ()): Effect
	local fx: Effect = {
		pieces = {},
		pools = {},
		born = os.clock(),
		life = life,
		category = category,
		update = update,
		onDone = nil,
		data = {},
		shards = 0,
	}
	return fx
end

local function addPieces(fx: Effect, pool: Pool.Pool<BasePart>, n: number)
	for _ = 1, n do
		table.insert(fx.pieces, take(pool))
		table.insert(fx.pools, pool)
	end
end

local function freeEffect(fx: Effect)
	for i, part in fx.pieces do
		give(fx.pools[i], part)
	end
	table.clear(fx.pieces)
	table.clear(fx.pools)
	S.liveShards -= fx.shards
	fx.shards = 0
end

local function start(fx: Effect)
	table.insert(S.effects, fx)
	fx.update(fx, 0, 0)
end

local function clearCategory(category: string)
	for i = #S.effects, 1, -1 do
		local fx = S.effects[i]
		if fx.category == category then
			table.remove(S.effects, i)
			freeEffect(fx)
		end
	end
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function controller(name: string): any
	return S.registry and S.registry.Controllers[name]
end

local function sound(key: string, position: Vector3?)
	local Audio = controller("AudioController")
	if Audio and Audio.play then
		Audio.play(key, position)
	end
end

local function shake(kind: string)
	local Camera = controller("CameraController")
	if Camera and Camera.shake then
		Camera.shake(kind)
	end
end

-- Expanding ring: radius from r0 to r1, fading.
local function ringBurst(
	category: string,
	x: number,
	z: number,
	y: number,
	r0: number,
	r1: number,
	color: Color3,
	life: number,
	base: number? -- starting transparency (ally VFX); nil = 0
)
	if not canSpend(category, K.SMALL_RING_SEGMENTS) then
		return
	end
	local from = base or 0
	local fx = newEffect(category, life, function(e, t)
		local r = r0 + (r1 - r0) * (1 - (1 - t) * (1 - t))
		placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, x, z, y, r, K.EDGE_WIDTH)
		setTransparency(e.pieces, from + (1 - from) * t)
	end)
	addPieces(fx, S.flatPool, K.SMALL_RING_SEGMENTS)
	colorAll(fx.pieces, 1, #fx.pieces, color, 0)
	start(fx)
end

local function discFlash(
	category: string,
	x: number,
	z: number,
	y: number,
	r0: number,
	r1: number,
	color: Color3,
	from: number,
	life: number
)
	if not canSpend(category, 1) then
		return
	end
	local fx = newEffect(category, life, function(e, t)
		placeDisc(e.pieces[1], x, z, y, r0 + (r1 - r0) * t)
		e.pieces[1].Transparency = from + (1 - from) * t
	end)
	addPieces(fx, S.discPool, 1)
	fx.pieces[1].Color = color
	start(fx)
end

-- Shards: anchored, tweened by hand, never physics (06 §7.3).
local function shardBurst(
	category: string,
	position: Vector3,
	count: number,
	size: number,
	speed: number,
	colorA: Color3,
	colorB: Color3,
	life: number
)
	count = math.floor(count)
	if count <= 0 then
		return
	end
	if category == "death" then
		count = math.min(count, math.floor(shardBudget()) - S.liveShards)
		if count <= 0 then
			return
		end
	end
	if not canSpend(category, count) then
		return
	end
	local fx = newEffect(category, life, function(e, t)
		local d = e.data
		for i, part in e.pieces do
			local vx, vy, vz = d.vx[i], d.vy[i], d.vz[i]
			local tt = t * life
			local y = position.Y + vy * tt - 12 * tt * tt
			part.CFrame = CFrame.new(position.X + vx * tt, math.max(y, 0.2), position.Z + vz * tt)
				* CFrame.Angles(d.spin[i] * tt, d.spin[i] * 0.7 * tt, 0)
			part.Transparency = if t < 0.5 then 0 else (t - 0.5) * 2
		end
	end)
	addPieces(fx, S.flatPool, count)
	fx.shards = if category == "death" then count else 0
	S.liveShards += fx.shards
	local vx, vy, vz, spin = table.create(count), table.create(count), table.create(count), table.create(count)
	for i, part in fx.pieces do
		local a = rng:NextNumber(0, 2 * math.pi)
		local s = speed * rng:NextNumber(0.6, 1.2)
		vx[i], vz[i] = math.cos(a) * s, math.sin(a) * s
		vy[i] = rng:NextNumber(4, 9)
		spin[i] = rng:NextNumber(-10, 10)
		local sz = size * rng:NextNumber(0.7, 1.2)
		part.Size = Vector3.new(sz, sz * 0.6, sz)
		part.Color = if i % 2 == 0 then colorA else colorB
	end
	fx.data.vx, fx.data.vy, fx.data.vz, fx.data.spin = vx, vy, vz, spin
	start(fx)
end

---------------------------------------------------------------------------------------------
-- Own skills (cyan/white, full opacity)

local function activeHeroId(): string
	local profile = ClientState.get()
	return if profile then profile.activeHero else Heroes.Starting
end

-- The resolved skill (Sparks + Legendaries) from InputController, so a Big Crater looks big.
local function skillFor(slotKey: string): any
	local Input = controller("InputController")
	local resolved = if Input and Input.getResolvedSkill then Input.getResolvedSkill(slotKey) else nil
	if resolved then
		return resolved
	end
	local hero = (Heroes :: any)[activeHeroId()] or (Heroes :: any)[Heroes.Starting]
	local id = hero and hero.skills and hero.skills[slotKey]
	return if id then (Skills :: any)[id] else nil
end

-- One small accent inside the cyan family per hero (06 §7.1): Brann warm white, Mox teal.
local function accent(): Color3
	local hex = (Palette.HeroAccent :: any)[activeHeroId()]
	return if type(hex) == "string" then Color.fromHex(hex) else C.WHITE
end

local function playArc(skill: any, x: number, z: number, dirX: number, dirZ: number)
	local range = skill.range or 8
	local half = math.rad(skill.halfAngleDeg or 60)
	local edgeN = 10
	if not canSpend("own", K.FAN_SLICES * 2 + edgeN) then
		return
	end
	local fx = newEffect("own", K.ARC_LIFE, function(e, t)
		-- The swing sweeps out quickly, then fades.
		local reach = range * math.min(1, 0.6 + t * 1.6)
		placeFan(e.pieces, 1, K.FAN_SLICES, x, z, dirX, dirZ, reach, half, K.Y_OWN)
		placeArc(e.pieces, K.FAN_SLICES * 2 + 1, edgeN, x, z, dirX, dirZ, reach, half, K.Y_OWN + 0.01, K.EDGE_WIDTH)
		colorAll(e.pieces, 1, K.FAN_SLICES * 2, C.CYAN, 0.45 + 0.55 * t)
		colorAll(e.pieces, K.FAN_SLICES * 2 + 1, #e.pieces, C.WHITE, t)
	end)
	addPieces(fx, S.wedgePool, K.FAN_SLICES * 2)
	addPieces(fx, S.flatPool, edgeN)
	start(fx)
end

local function impact(skill: any, x: number, z: number)
	local r = skill.radius or 5
	discFlash("own", x, z, K.Y_OWN, r * 0.3, r, C.WHITE, 0.2, K.IMPACT_LIFE)
	ringBurst("own", x, z, K.Y_OWN + 0.01, r * 0.8, r * 1.25, C.CYAN, K.IMPACT_LIFE)
	shardBurst("own", Vector3.new(x, 0.6, z), 8, 0.6, 10, C.CYAN, accent(), 0.45)
	if skill.shake then
		shake(skill.shake)
	end
	sound(skill.id .. "Impact", Vector3.new(x, 1, z))
end

local function playCircle(skill: any, x: number, z: number)
	local r = skill.radius or 5
	local delay = skill.delay or 0.4
	local anvil = skill.id == "AnvilDrop"
	-- Pulls (Magnet Mine, Thundernap Hammer): a second ring sweeps in from the pull radius.
	local pullR = tonumber(skill.pullRadius) or 0
	local pull = pullR > 0 and (tonumber(skill.pullStuds) or 0) > 0
	local mine = skill.id == "MagnetMine"
	local first = K.SMALL_RING_SEGMENTS + (if anvil then 2 else 0)
	local count = first + (if pull then K.SMALL_RING_SEGMENTS else 0) + (if mine then 1 else 0)
	if not canSpend("own", count) then
		impact(skill, x, z)
		return
	end
	local tint = accent()
	local fx = newEffect("own", delay, function(e, t)
		placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, x, z, K.Y_OWN, r, K.EDGE_WIDTH)
		colorAll(e.pieces, 1, K.SMALL_RING_SEGMENTS, C.CYAN, 0.15)
		if pull then
			-- Two sweeps per wind-up read as "pulling in", ending on the blast radius.
			local k = (t * 2) % 1
			local pr = pullR + (r - pullR) * k * k
			placeRing(e.pieces, first + 1, K.SMALL_RING_SEGMENTS, x, z, K.Y_OWN + 0.01, pr, K.EDGE_WIDTH)
			colorAll(e.pieces, first + 1, first + K.SMALL_RING_SEGMENTS, tint, 0.2 + 0.6 * k)
		end
		if mine then
			local core = e.pieces[count]
			local blink = if math.floor(t * delay * 8) % 2 == 0 then 0 else 0.6
			core.Size = Vector3.new(1.2, 1.2, 1.2)
			core.CFrame = CFrame.new(x, 0.6, z)
			core.Color = tint
			core.Transparency = blink
		end
		if anvil then
			-- A chunky anvil falls in with ease-in so it lands with weight.
			local h = 22 * (1 - t * t)
			local body, top = e.pieces[K.SMALL_RING_SEGMENTS + 1], e.pieces[K.SMALL_RING_SEGMENTS + 2]
			body.Size = Vector3.new(2.6, 1.6, 3.6)
			body.CFrame = CFrame.new(x, h + 0.8, z)
			top.Size = Vector3.new(3.2, 0.7, 4.6)
			top.CFrame = CFrame.new(x, h + 1.95, z)
		end
	end)
	addPieces(fx, S.flatPool, count - (if mine then 1 else 0))
	if mine then
		addPieces(fx, S.ballPool, 1)
		sound("MagnetMinePull", Vector3.new(x, 1, z))
	end
	if anvil then
		local body, top = fx.pieces[K.SMALL_RING_SEGMENTS + 1], fx.pieces[K.SMALL_RING_SEGMENTS + 2]
		body.Material = Enum.Material.SmoothPlastic
		top.Material = Enum.Material.SmoothPlastic
		body.Color, body.Transparency = C.INK, 0
		top.Color, top.Transparency = Color.fromHex(Palette.Disabled), 0
	end
	fx.onDone = function()
		impact(skill, x, z)
		if mine then
			sound("MagnetMineBoom", Vector3.new(x, 1, z))
		end
	end
	start(fx)
end

---------------------------------------------------------------------------------------------
-- [v2] Mox skill shapes

local function heroRootPos(): Vector3?
	local root = heroRoot()
	return if root then root.Position else nil
end

-- Bolt Wrench: the wrench itself flies from the server's Projectiles; here only the toss.
local function playToss(x: number, z: number, dirX: number, dirZ: number)
	local hx, hz = x + dirX * 1.5, z + dirZ * 1.5
	ringBurst("own", hx, hz, K.Y_OWN, 0.3, 1.6, accent(), 0.18)
	shardBurst("own", Vector3.new(hx, 2.2, hz), 4, 0.3, 8, C.CYAN, accent(), 0.25)
end

-- Turret Pop (and any placed summon): a teal column drops in, the ring lands with it.
local function playSummonDrop(skill: any, x: number, z: number)
	local def = skill.summon and (Summons :: any)[skill.summon]
	local r = if def then def.radius * 1.6 else 2
	if not canSpend("own", 1) then
		return
	end
	local tint = accent()
	local column = newEffect("own", 0.25, function(e, t)
		local part = e.pieces[1]
		local h = 8 * (1 - t)
		part.Size = Vector3.new(h + 0.1, r, r)
		part.CFrame = CFrame.new(x, h / 2 + 0.1, z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Transparency = 0.35 + 0.5 * t
	end)
	addPieces(column, S.discPool, 1)
	column.pieces[1].Color = tint
	column.onDone = function()
		ringBurst("own", x, z, K.Y_OWN, r * 0.4, r * 1.4, C.CYAN, 0.3)
		shardBurst("own", Vector3.new(x, 0.5, z), 6, 0.35, 7, C.CYAN, tint, 0.35)
	end
	start(column)
end

-- Mega Gizmo: a growth burst on your Gizmo, then one ring per stomp while the buff lasts.
local function playMega(skill: any)
	local Renderer = controller("EntityRenderer")
	local gizmoId = if Renderer and Renderer.findSummon then Renderer.findSummon(localPlayer.UserId, "gizmo") else 0
	local function gizmoPos(): Vector3?
		if gizmoId ~= 0 and Renderer and Renderer.getPosition then
			return Renderer.getPosition(gizmoId)
		end
		return heroRootPos()
	end
	local start0 = gizmoPos()
	if start0 == nil then
		return
	end
	local tint = accent()
	ringBurst("own", start0.X, start0.Z, K.Y_OWN, 1, 6, tint, 0.4)
	shardBurst("own", start0 + Vector3.new(0, 1.5, 0), 10, 0.5, 9, C.CYAN, tint, 0.5)
	local r = skill.radius or 7
	local period = math.max(skill.tickInterval or 1, 0.2)
	local life = skill.duration or 8
	if not canSpend("own", K.SMALL_RING_SEGMENTS) then
		return
	end
	local fx = newEffect("own", life, function(e, t)
		local p = gizmoPos()
		if p == nil then
			setTransparency(e.pieces, 1)
			return
		end
		local k = (t * life % period) / period
		placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, p.X, p.Z, K.Y_OWN, r * (0.4 + 0.6 * k), K.EDGE_WIDTH * 1.4)
		colorAll(e.pieces, 1, K.SMALL_RING_SEGMENTS, if k < 0.5 then C.CYAN else tint, 0.1 + 0.9 * k)
	end)
	addPieces(fx, S.flatPool, K.SMALL_RING_SEGMENTS)
	start(fx)
	shake("small")
end

local function playAura(skill: any)
	local r = skill.radius or 7
	local spokes = 3
	local count = K.SMALL_RING_SEGMENTS + spokes
	if not canSpend("own", count) then
		return
	end
	local fx = newEffect("own", skill.duration or 3, function(e, t)
		local root = heroRoot()
		if root == nil then
			return
		end
		local p = root.Position
		local life = e.life
		local fade = if t * life > life - 0.3 then (t * life - (life - 0.3)) / 0.3 else 0
		placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, p.X, p.Z, K.Y_OWN, r, K.EDGE_WIDTH)
		colorAll(e.pieces, 1, K.SMALL_RING_SEGMENTS, C.CYAN, 0.1 + 0.9 * fade)
		local spin = t * life * 14
		for i = 1, spokes do
			local a = spin + i * (2 * math.pi / spokes)
			local part = e.pieces[K.SMALL_RING_SEGMENTS + i]
			placeBar(part, p.X, p.Z, p.X + math.cos(a) * r, p.Z + math.sin(a) * r, K.Y_OWN + 0.01, 0.6)
			part.Color = C.WHITE
			part.Transparency = 0.25 + 0.75 * fade
		end
	end)
	addPieces(fx, S.flatPool, count)
	start(fx)
	if skill.shake then
		shake(skill.shake)
	end
end

-- [v3] The local hero's Legendary hooks (Comet Boots, Shellheart Plate): rebuilt on gear changes.

local function currentHooks(): { [string]: any }
	local cached = S.hooksCache
	if cached then
		return cached
	end
	local save = ClientState.hero()
	local lps: { number } = {}
	if save and save.gear then
		for _, item in save.gear do
			if type(item.lp) == "number" and item.lp > 0 then
				table.insert(lps, item.lp)
			end
		end
	end
	local effects = Legendary.effectsFor(activeHeroId(), lps, Legendaries.List :: any)
	local hooks = Legendary.resolveHooks(effects) :: any
	S.hooksCache = hooks
	return hooks
end

-- Comet Boots (Legendary): the dodge leaves a glowing cyan lane that hurts enemies (never red).
local function cometTrail(x: number, z: number, ex: number, ez: number, trail: { [string]: any })
	local seconds = tonumber(trail.seconds) or 1.5
	local width = (tonumber(trail.width) or 2) * 2
	if not canSpend("own", 2) then
		return
	end
	local fx = newEffect("own", seconds, function(e, t)
		local pulse = 0.5 + 0.5 * math.sin(t * seconds * 12)
		e.pieces[1].Transparency = 0.35 + 0.2 * pulse + 0.45 * t * t
		e.pieces[2].Transparency = 0.15 + 0.85 * t * t
	end)
	addPieces(fx, S.flatPool, 2)
	placeBar(fx.pieces[1], x, z, ex, ez, K.Y_OWN, width)
	placeBar(fx.pieces[2], x, z, ex, ez, K.Y_OWN + 0.01, width * 0.3)
	fx.pieces[1].Color = C.CYAN
	fx.pieces[2].Color = C.WHITE
	start(fx)
end

local function playDodge(x: number, z: number, dirX: number, dirZ: number)
	S.lastLocalDodgeAt = os.clock()
	local dist = Skills.Dodge.distance
	local ex, ez = x + dirX * dist, z + dirZ * dist
	local trail = currentHooks().dodgeTrail
	if type(trail) == "table" then
		cometTrail(x, z, ex, ez, trail)
	end
	if not canSpend("own", 3) then
		return
	end
	local fx = newEffect("own", K.DODGE_TRAIL_LIFE, function(e, t)
		e.pieces[1].Transparency = 0.3 + 0.7 * t
		e.pieces[2].Transparency = 0.55 + 0.45 * t
		e.pieces[3].Transparency = 0.6 + 0.4 * t
	end)
	addPieces(fx, S.flatPool, 3)
	placeBar(fx.pieces[1], x, z, ex, ez, K.Y_OWN, 1.4)
	fx.pieces[1].Color = C.CYAN
	local look = CFrame.lookAt(Vector3.zero, Vector3.new(dirX, 0, dirZ))
	fx.pieces[2].Size = Vector3.new(2, 4.5, 1)
	fx.pieces[2].CFrame = CFrame.new(x, 2.5, z) * look.Rotation
	fx.pieces[2].Color = C.CYAN
	fx.pieces[3].Size = Vector3.new(2, 4.5, 1)
	fx.pieces[3].CFrame = CFrame.new(x + dirX * dist * 0.5, 2.5, z + dirZ * dist * 0.5) * look.Rotation
	fx.pieces[3].Color = C.CYAN
	start(fx)
end

---------------------------------------------------------------------------------------------
-- [v3] Vela (cyan/white with pale star glints)

-- Quick Shot: a small star glint at the crossbow; the bolt itself is a server projectile.
local function playShot(x: number, z: number, dirX: number, dirZ: number)
	local hx, hz = x + dirX * 1.4, z + dirZ * 1.4
	ringBurst("own", hx, hz, K.Y_OWN, 0.2, 1.1, C.VELA, 0.14)
	shardBurst("own", Vector3.new(hx, 2.4, hz), 2, 0.25, 6, C.CYAN, C.VELA, 0.18)
end

-- Arrow Rain: the ring holds for the whole duration while bolts streak down inside it; each tick
-- flashes softly. With Stargazer Grips (followCaster) the whole thing follows the hero.
local function playRain(skill: any, x: number, z: number)
	local r = skill.radius or 6
	local delay = skill.delay or 0.3
	local duration = skill.duration or 2
	local tick = math.max(skill.tickInterval or 0.25, 0.05)
	local follow = skill.followCaster == true
	local sticky = (tonumber(skill.slowOnHit) or 0) > 0
	local streaks = if S.qualityTier >= 1 then K.RAIN_STREAKS // 2 else K.RAIN_STREAKS
	local count = K.SMALL_RING_SEGMENTS + streaks + 1
	if not canSpend("own", count) then
		return
	end
	local life = delay + duration
	local sx: { number }, sz: { number }, born: { number } = {}, {}, {}
	for i = 1, streaks do
		local a, d = rng:NextNumber(0, 2 * math.pi), r * math.sqrt(rng:NextNumber(0, 1))
		sx[i], sz[i] = math.cos(a) * d, math.sin(a) * d
		-- Staggered so they never land together; the first lands on the first tick.
		born[i] = delay - K.RAIN_FALL_SECONDS + (i - 1) * K.RAIN_FALL_SECONDS / streaks
	end
	local lastTick = -1
	local fx = newEffect("own", life, function(e, t)
		local now = t * life
		local cx, cz = x, z
		if follow then
			local p = heroRootPos()
			if p then
				cx, cz = p.X, p.Z
			end
		end
		local fade = if now > life - 0.25 then (now - (life - 0.25)) / 0.25 else 0
		placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, cx, cz, K.Y_OWN, r, K.EDGE_WIDTH)
		colorAll(e.pieces, 1, K.SMALL_RING_SEGMENTS, C.CYAN, 0.15 + 0.85 * fade)
		local fill = e.pieces[count]
		placeDisc(fill, cx, cz, K.Y_OWN - 0.01, r)
		fill.Color = if sticky then C.FROST else C.CYAN
		local k = if now >= delay then ((now - delay) % tick) / tick else 1
		fill.Transparency = 0.75 + 0.2 * k + 0.05 * fade
		if now >= delay then
			local n = math.floor((now - delay) / tick)
			if n ~= lastTick then
				lastTick = n
				sound("ArrowRainTick", Vector3.new(cx, 1, cz))
			end
		end
		for i = 1, streaks do
			local part = e.pieces[K.SMALL_RING_SEGMENTS + i]
			local age = now - born[i]
			if age >= K.RAIN_FALL_SECONDS then
				-- Landed: re-roll a spot inside the circle and fall again.
				local a, d = rng:NextNumber(0, 2 * math.pi), r * math.sqrt(rng:NextNumber(0, 1))
				sx[i], sz[i] = math.cos(a) * d, math.sin(a) * d
				born[i] += K.RAIN_FALL_SECONDS * math.floor(age / K.RAIN_FALL_SECONDS)
				age = now - born[i]
			end
			if age < 0 or fade >= 1 then
				part.Transparency = 1
			else
				local h = K.RAIN_FALL_HEIGHT * (1 - age / K.RAIN_FALL_SECONDS)
				part.Size = Vector3.new(0.18, 2.4, 0.18)
				part.CFrame = CFrame.new(cx + sx[i], h + 1.2, cz + sz[i])
				part.Color = if i % 2 == 0 then C.WHITE else C.VELA
				part.Transparency = 0.1 + 0.9 * fade
			end
		end
	end)
	addPieces(fx, S.flatPool, K.SMALL_RING_SEGMENTS + streaks)
	addPieces(fx, S.discPool, 1)
	start(fx)
end

-- Hop Back: a cyan afterimage where she stood, a streak to where she lands (away from the aim) and
-- a fan flash toward the aim. The 5 bolts are server projectiles.
local function playHop(skill: any, x: number, z: number, dirX: number, dirZ: number)
	local hop = skill.hopStuds or 10
	local lx, lz = x - dirX * hop, z - dirZ * hop
	ringBurst("own", x + dirX * 1.5, z + dirZ * 1.5, K.Y_OWN, 0.3, 2.4, C.VELA, 0.2)
	if not canSpend("own", 2) then
		return
	end
	local fx = newEffect("own", K.HOP_AFTERIMAGE_LIFE, function(e, t)
		e.pieces[1].Transparency = 0.35 + 0.65 * t
		e.pieces[2].Transparency = 0.5 + 0.5 * t
	end)
	addPieces(fx, S.flatPool, 2)
	local look = CFrame.lookAt(Vector3.zero, Vector3.new(dirX, 0, dirZ))
	fx.pieces[1].Size = Vector3.new(1.8, 4.2, 0.9)
	fx.pieces[1].CFrame = CFrame.new(x, 2.3, z) * look.Rotation
	fx.pieces[1].Color = C.CYAN
	placeBar(fx.pieces[2], x, z, lx, lz, K.Y_OWN, 1.2)
	fx.pieces[2].Color = C.WHITE
	start(fx)
end

-- Constellation: star marks over the nearest enemies (the same pick the server makes: closest
-- first within castRange), thin star lines between them, then one sky beam per mark per wave.

local function playConstellation(skill: any, x: number, z: number)
	local Renderer = controller("EntityRenderer")
	if Renderer == nil or Renderer.getTargets == nil then
		return
	end
	local range = skill.castRange or 30
	local marks = math.min(math.floor(skill.marks or 6), Budgets.MaxMarksPerCast)
	local n = Renderer.getTargets(S.markCandidates)
	local picked: { { id: number, d: number } } = {}
	for i = 1, n do
		local c = S.markCandidates[i]
		local dx, dz = c.x - x, c.z - z
		local d = dx * dx + dz * dz
		if d <= range * range then
			table.insert(picked, { id = c.id, d = d })
		end
	end
	table.sort(picked, function(a, b)
		return a.d < b.d
	end)
	while #picked > marks do
		table.remove(picked)
	end
	ringBurst("own", x, z, K.Y_OWN, 1, 5, C.VELA, 0.5)
	local m = #picked
	if m == 0 then
		return
	end
	local beams = math.max(1, math.floor(skill.beamsPerMark or 4))
	local interval = math.max(skill.beamInterval or 0.3, 0.05)
	local life = beams * interval + 0.35
	local per = 3 -- two star wedges + one beam column
	local lines = m - 1
	if not canSpend("own", m * per + lines) then
		return
	end
	local ids: { number } = {}
	for i, p in picked do
		ids[i] = p.id
	end
	local lastWave = 0
	local fx = newEffect("own", life, function(e, t)
		local now = t * life
		local wave = math.floor(now / interval)
		local waveT = (now % interval) / interval
		if wave ~= lastWave and wave <= beams then
			lastWave = wave
			sound("ConstellationBeam", heroRootPos())
		end
		local prevX, prevZ, prevY = 0, 0, 0
		for i, id in ids do
			local pos = Renderer.getPosition(id)
			local top = if Renderer.getHeight then Renderer.getHeight(id) else nil
			local base = (i - 1) * per
			local starA, starB, beam = e.pieces[base + 1], e.pieces[base + 2], e.pieces[base + 3]
			if pos == nil then
				starA.Transparency, starB.Transparency, beam.Transparency = 1, 1, 1
			else
				local y = (top or pos.Y) + K.MARK_HEIGHT
				local spin = now * 4 + i
				local starT = if t > 0.9 then (t - 0.9) * 10 else 0
				-- Two wedges back to back make a spinning diamond star (like the Legendary drop star).
				local at = CFrame.new(pos.X, y, pos.Z) * CFrame.Angles(0, spin, 0)
				starA.CFrame, starA.Transparency = at, starT
				starB.CFrame, starB.Transparency = at * CFrame.Angles(0, 0, math.pi), starT
				-- The beam drops from the sky at the start of each wave and fades over the wave.
				local h = 40
				beam.Size = Vector3.new(h, 0.9 - 0.5 * waveT, 0.9 - 0.5 * waveT)
				beam.CFrame = CFrame.new(pos.X, h / 2, pos.Z) * CFrame.Angles(0, 0, math.pi / 2)
				beam.Color = if wave % 2 == 0 then C.WHITE else C.CYAN
				beam.Transparency = if wave < beams then 0.2 + 0.8 * waveT else 1
				if i > 1 then
					local line = e.pieces[m * per + i - 1]
					local mid = Vector3.new((prevX + pos.X) / 2, (prevY + y) / 2, (prevZ + pos.Z) / 2)
					local to = Vector3.new(pos.X, y, pos.Z)
					local len = (to - mid).Magnitude * 2
					line.Size = Vector3.new(K.MARK_LINE_WIDTH, K.MARK_LINE_WIDTH, math.max(len, 0.05))
					if len > 1e-3 then
						line.CFrame = CFrame.lookAt(mid, to)
					end
					line.Color = C.VELA
					line.Transparency = 0.3 + 0.7 * t
				end
				prevX, prevZ, prevY = pos.X, pos.Z, y
			end
		end
	end)
	for _ = 1, m do
		addPieces(fx, S.wedgePool, 2)
		addPieces(fx, S.discPool, 1)
	end
	addPieces(fx, S.flatPool, lines)
	for i = 1, m do
		for k = 1, 2 do
			local star = fx.pieces[(i - 1) * per + k]
			star.Size = Vector3.new(0.15, 1.1, 1.1)
			star.Color = C.VELA
		end
	end
	start(fx)
	shake(skill.shake or "small")
end

-- Shellheart Plate: a pale shell around the own hero while a shield is up (StateEvent Health shield).

local function setShieldShell(on: boolean)
	local shell = S.shieldShell
	if on and shell == nil then
		local part = take(S.ballPool)
		part.Color = C.SHELL
		part.Material = Enum.Material.ForceField
		part.Transparency = 0.4
		part.Size = Vector3.new(6, 6, 6)
		S.shieldShell = part
	elseif not on and shell then
		give(S.ballPool, shell)
		S.shieldShell = nil
	end
end

local function updateShieldShell()
	local shell = S.shieldShell
	if shell == nil then
		return
	end
	local p = heroRootPos()
	if p == nil then
		shell.Transparency = 1
		return
	end
	shell.CFrame = CFrame.new(p)
	shell.Transparency = 0.4
end

---------------------------------------------------------------------------------------------
-- Telegraphs (red, edge 100 %, fill 35 % growing center -> edge; never dropped)

type Telegraph = {
	tid: number,
	shape: number,
	entityId: number,
	x: number,
	z: number,
	dirX: number,
	dirZ: number,
	radius: number,
	half: number,
	length: number,
	width: number,
	duration: number, -- sim seconds
	progress: number, -- 0..1
	followUserId: number,
	followFor: number, -- sim seconds
	followed: number,
	fx: Effect,
	localOnly: boolean, -- [v3] drawn by us (a Popcorn pop the server never showed): ends itself
}

local Shape = Protocol.TelegraphShape

local function playerRootByUserId(userId: number): BasePart?
	local player = Players:GetPlayerByUserId(userId)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function drawTelegraph(tg: Telegraph)
	local fx = tg.fx
	local p = math.clamp(tg.progress, 0, 1)
	if tg.shape == Shape.Cone then
		placeFan(
			fx.pieces,
			1,
			K.FAN_SLICES,
			tg.x,
			tg.z,
			tg.dirX,
			tg.dirZ,
			math.max(tg.radius * p, 0.05),
			tg.half,
			K.Y_TELE_FILL
		)
		local e = K.FAN_SLICES * 2 + 1
		placeArc(
			fx.pieces,
			e,
			K.ARC_EDGE_SEGMENTS,
			tg.x,
			tg.z,
			tg.dirX,
			tg.dirZ,
			tg.radius,
			tg.half,
			K.Y_TELE_EDGE,
			K.EDGE_WIDTH
		)
		local base = math.atan2(tg.dirZ, tg.dirX)
		for side = 0, 1 do
			local a = base + (if side == 0 then -tg.half else tg.half)
			placeBar(
				fx.pieces[e + K.ARC_EDGE_SEGMENTS + side],
				tg.x,
				tg.z,
				tg.x + math.cos(a) * tg.radius,
				tg.z + math.sin(a) * tg.radius,
				K.Y_TELE_EDGE,
				K.EDGE_WIDTH
			)
		end
	elseif tg.shape == Shape.Line then
		local len, w = tg.length, tg.width
		local px, pz = -tg.dirZ, tg.dirX
		local fill = fx.pieces[1]
		local fl = math.max(len * p, 0.05)
		local mid = Vector3.new(tg.x + tg.dirX * fl / 2, K.Y_TELE_FILL, tg.z + tg.dirZ * fl / 2)
		fill.Size = Vector3.new(w * 2, K.PIECE_THICKNESS, fl)
		fill.CFrame = CFrame.lookAt(mid, mid + Vector3.new(tg.dirX, 0, tg.dirZ))
		local ex, ez = tg.x + tg.dirX * len, tg.z + tg.dirZ * len
		placeBar(fx.pieces[2], tg.x + px * w, tg.z + pz * w, ex + px * w, ez + pz * w, K.Y_TELE_EDGE, K.EDGE_WIDTH)
		placeBar(fx.pieces[3], tg.x - px * w, tg.z - pz * w, ex - px * w, ez - pz * w, K.Y_TELE_EDGE, K.EDGE_WIDTH)
		placeBar(fx.pieces[4], tg.x + px * w, tg.z + pz * w, tg.x - px * w, tg.z - pz * w, K.Y_TELE_EDGE, K.EDGE_WIDTH)
		placeBar(fx.pieces[5], ex + px * w, ez + pz * w, ex - px * w, ez - pz * w, K.Y_TELE_EDGE, K.EDGE_WIDTH)
	else
		placeDisc(fx.pieces[1], tg.x, tg.z, K.Y_TELE_FILL, math.max(tg.radius * p, 0.05))
		placeRing(fx.pieces, 2, K.RING_SEGMENTS, tg.x, tg.z, K.Y_TELE_EDGE, tg.radius, K.EDGE_WIDTH)
	end
end

local function updateTelegraph(tg: Telegraph, dt: number)
	local simDt = dt * S.timeScale
	if tg.duration > 0 then
		tg.progress += simDt / tg.duration
	else
		tg.progress = 1
	end
	if tg.followUserId ~= 0 and tg.followed < tg.followFor then
		tg.followed += simDt
		local root = playerRootByUserId(tg.followUserId)
		if root then
			tg.x, tg.z = root.Position.X, root.Position.Z
		end
	end
	drawTelegraph(tg)
	if tg.localOnly and tg.progress >= 1 then
		table.insert(S.localTelegraphEnds, tg.tid) -- ended after the effects loop, never inside it
	end
end

-- Color-blind presets: dashed telegraph edges so the danger shape does not rely on red alone (06 §8).
local function dashEdges(pieces: { BasePart }, first: number, last: number)
	if S.colorBlindPreset == "off" then
		return
	end
	for i = first, last, 2 do
		pieces[i].Transparency = 1
	end
end

-- [v3] Defined with the Coralcrest tide below.
local startTide: (ev: { [string]: any }) -> ()
local endTide: (tid: number, hit: boolean) -> boolean

-- [v3] Recent server circles, so a Popcorn death knows whether the server already showed its pop.
type RecentCircle = { x: number, z: number, at: number }
for i = 1, K.RECENT_CIRCLES do
	S.recentCircles[i] = { x = 0, z = 0, at = -math.huge }
end

local function endTelegraph(tid: number, hit: boolean)
	if endTide(tid, hit) then
		return
	end
	local tg = S.telegraphs[tid]
	if tg == nil then
		return
	end
	S.telegraphs[tid] = nil
	S.telegraphCount -= 1
	local idx = table.find(S.effects, tg.fx)
	if idx then
		table.remove(S.effects, idx)
	end
	freeEffect(tg.fx)
	if hit then
		-- A short red pop tells the player "that one landed".
		local r = if tg.shape == Shape.Circle then tg.radius else math.max(2, tg.radius * 0.5)
		discFlash("telegraph", tg.x, tg.z, K.Y_TELE_FILL, r, r * 1.1, C.RED, 0.3, 0.15)
		local Renderer = controller("EntityRenderer")
		if Renderer and Renderer.isBoss and Renderer.isBoss(tg.entityId) then
			shake("medium")
		end
	end
end

local function startTelegraph(ev: { [string]: any })
	local tid = ev.tid
	if type(tid) ~= "number" then
		return
	end
	if ev.shape == K.TIDE_SHAPE or ev.shape == "tide" or ev.tide == true then
		startTide(ev)
		return
	end
	if S.telegraphs[tid] then
		endTelegraph(tid, false)
	end
	if S.telegraphCount >= K.MAX_TELEGRAPHS then
		return -- a safety cap against a broken server; real fights never get close
	end
	local minR = VFX.Telegraph.minSize / 2
	local dx, dz = Shapes2D.normalize(tonumber(ev.dirX) or 0, tonumber(ev.dirZ) or 0)
	if dx == 0 and dz == 0 then
		dz = -1
	end
	local shape = tonumber(ev.shape) or Shape.Circle
	local tg: Telegraph = {
		tid = tid,
		shape = shape,
		entityId = tonumber(ev.entityId) or 0,
		x = tonumber(ev.x) or 0,
		z = tonumber(ev.z) or 0,
		dirX = dx,
		dirZ = dz,
		radius = math.max(tonumber(ev.radius) or minR, minR),
		half = math.max(tonumber(ev.halfAngle) or 0.5, 0.05),
		length = math.max(tonumber(ev.length) or 0, VFX.Telegraph.minSize),
		width = math.max(tonumber(ev.width) or 0, minR),
		duration = math.max(tonumber(ev.duration) or 0.5, 0.05),
		progress = 0,
		followUserId = tonumber(ev.followUserId) or 0,
		followFor = tonumber(ev.followFor) or 0,
		followed = 0,
		fx = nil :: any,
		localOnly = ev.localOnly == true,
	}
	-- Duration of the visual is open-ended: TelegraphEnd closes it (time scale can pause it).
	local fx = newEffect("telegraph", math.huge, function(_e, _t, dt)
		updateTelegraph(tg, dt)
	end)
	tg.fx = fx
	if shape == Shape.Cone then
		addPieces(fx, S.wedgePool, K.FAN_SLICES * 2)
		addPieces(fx, S.flatPool, K.ARC_EDGE_SEGMENTS + 2)
		colorAll(fx.pieces, 1, K.FAN_SLICES * 2, C.RED, K.FILL_T)
		colorAll(fx.pieces, K.FAN_SLICES * 2 + 1, #fx.pieces, C.RED, K.EDGE_T)
		dashEdges(fx.pieces, K.FAN_SLICES * 2 + 1, K.FAN_SLICES * 2 + K.ARC_EDGE_SEGMENTS)
	elseif shape == Shape.Line then
		addPieces(fx, S.flatPool, 5)
		colorAll(fx.pieces, 1, 1, C.RED, K.FILL_T)
		colorAll(fx.pieces, 2, 5, C.RED, K.EDGE_T)
	else
		tg.shape = Shape.Circle
		addPieces(fx, S.discPool, 1)
		addPieces(fx, S.flatPool, K.RING_SEGMENTS)
		colorAll(fx.pieces, 1, 1, C.RED, K.FILL_T)
		colorAll(fx.pieces, 2, #fx.pieces, C.RED, K.EDGE_T)
		dashEdges(fx.pieces, 2, #fx.pieces)
		if not tg.localOnly then
			S.recentHead = S.recentHead % K.RECENT_CIRCLES + 1
			local rc = S.recentCircles[S.recentHead]
			rc.x, rc.z, rc.at = tg.x, tg.z, os.clock()
		end
	end
	S.telegraphs[tid] = tg
	S.telegraphCount += 1
	start(fx)
end

---------------------------------------------------------------------------------------------
-- Damage numbers (pooled BillboardGuis on Attachments of one anchor part)

type NumberEntry = {
	gui: BillboardGui,
	label: TextLabel,
	attach: Attachment,
	key: number, -- entity id; -1 = own hero
	kind: string,
	amount: number,
	born: number,
	lastAt: number,
	crit: boolean,
}

local Num = {}

function Num.numberCap(): number
	if S.batterySaver then
		return Budgets.DamageNumbers.batterySaver
	end
	return if S.isMobile then Budgets.DamageNumbers.mobile else Budgets.DamageNumbers.desktop
end

function Num.newNumber(): NumberEntry
	local attach = Instance.new("Attachment")
	attach.Parent = S.numberAnchor
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(140, 60)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Adornee = attach
	gui.Parent = S.numberAnchor
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.FontFace = K.WORLD_FONT
	label.TextSize = K.NUMBER_TEXT
	label.TextStrokeColor3 = C.INK
	label.TextStrokeTransparency = 0
	label.Parent = gui
	return {
		gui = gui,
		label = label,
		attach = attach,
		key = 0,
		kind = "hit",
		amount = 0,
		born = 0,
		lastAt = 0,
		crit = false,
	}
end

function Num.resetNumber(entry: NumberEntry)
	entry.gui.Enabled = false
end

function Num.numberText(entry: NumberEntry): string
	local text = Damage.formatShort(entry.amount)
	if entry.kind == "heal" then
		return "+" .. text
	elseif entry.crit then
		return text .. "!"
	end
	return text
end

function Num.styleNumber(entry: NumberEntry)
	local label = entry.label
	if entry.kind == "taken" then
		label.TextColor3 = C.RED
		label.TextSize = K.NUMBER_TEXT * 0.85
	elseif entry.kind == "heal" then
		label.TextColor3 = C.MINT
		label.TextSize = K.NUMBER_TEXT
	else
		label.TextColor3 = C.WHITE
		label.TextSize = if entry.crit then K.NUMBER_TEXT * UI.DamageNumbers.critScale else K.NUMBER_TEXT
	end
	label.Text = Num.numberText(entry)
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0
	label.Rotation = 0
end

function Num.releaseNumberAt(i: number)
	local entry = S.activeNumbers[i]
	table.remove(S.activeNumbers, i)
	S.numberPool:Release(entry)
end

function Num.updateNumbers(now: number)
	local float = UI.DamageNumbers.floatSeconds
	local i = 1
	while i <= #S.activeNumbers do
		local entry = S.activeNumbers[i]
		local t = (now - entry.born) / float
		if t >= 1 then
			Num.releaseNumberAt(i)
		else
			entry.gui.StudsOffsetWorldSpace = Vector3.new(0, K.NUMBER_RISE * t, 0)
			local fade = if t > 0.6 then (t - 0.6) / 0.4 else 0
			entry.label.TextTransparency = fade
			entry.label.TextStrokeTransparency = fade
			if entry.crit and t < 0.3 then
				entry.label.Rotation = math.sin(t * 80) * 6 -- the crit "small shake" (01 §8)
			else
				entry.label.Rotation = 0
			end
			i += 1
		end
	end
end

---------------------------------------------------------------------------------------------
-- Orbs and loot beams

type Orb = {
	part: BasePart,
	x: number,
	z: number,
	born: number,
	takenAt: number, -- picked up or expired at (0 = still on the ground)
	expired: boolean, -- true: fade out in place instead of flying into the hero
	fromPos: Vector3?,
}

type Beam = { pieces: { BasePart }, pools: { Pool.Pool<BasePart> }, rarity: number, x: number, z: number, born: number }

local function freeBeam(beam: Beam)
	for i, part in beam.pieces do
		give(beam.pools[i], part)
	end
	table.clear(beam.pieces)
end

local function updateOrbsAndBeams(now: number)
	local root = heroRoot()
	for id, orb in S.orbs do
		if orb.takenAt > 0 and orb.expired then
			local t = (now - orb.takenAt) / K.ORB_FLY
			if t >= 1 then
				S.orbs[id] = nil
				give(S.ballPool, orb.part)
			else
				orb.part.Transparency = t
			end
		elseif orb.takenAt > 0 then
			local t = (now - orb.takenAt) / K.ORB_FLY
			if t >= 1 or root == nil then
				S.orbs[id] = nil
				give(S.ballPool, orb.part)
			else
				local from = orb.fromPos or orb.part.Position
				orb.fromPos = from
				orb.part.CFrame = CFrame.new(from:Lerp((root :: BasePart).Position, t))
			end
		else
			local bob = math.sin((now - orb.born) * 3) * 0.3
			orb.part.CFrame = CFrame.new(orb.x, 1.2 + bob, orb.z)
		end
	end
	for _, beam in S.beams do
		if beam.rarity >= Protocol.Rarity.Rare then
			-- Sparkles orbit the beam base (Rare: 4 sparkles, 06 §7.4).
			local spin = (now - beam.born) * 2
			for i = 2, #beam.pieces do
				local part = beam.pieces[i]
				if beam.pools[i] == S.ballPool then
					local a = spin + i * (math.pi / 2)
					local h = 1 + ((now - beam.born) * 1.5 + i * 0.7) % 4
					part.CFrame = CFrame.new(beam.x + math.cos(a) * 1.1, h, beam.z + math.sin(a) * 1.1)
				elseif beam.pools[i] == S.wedgePool then
					-- Two wedges back to back make a spinning diamond star.
					local bob = 5 + math.sin((now - beam.born) * 2) * 0.4
					part.CFrame = CFrame.new(beam.x, bob, beam.z) * CFrame.Angles(0, spin, (i % 2) * math.pi)
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Queen Clatterclaw's tide (04 §4): "When the tide rises, stand on the sandbars." AIService
-- sends one inverted red circle per sandbar (Telegraph with tide = true: "the danger is everywhere
-- EXCEPT this circle"). They are merged here into one overlay per boss: a red fill over the whole
-- arena that grows to full over the wind-up, with the sandbars drawn ABOVE it as sand discs ringed
-- in white (the shape cue: safe = round islands). On TelegraphEnd water floods in for
-- Tide.floodSeconds and recedes. Never dropped, like every telegraph.

type Tide = {
	key: number, -- the boss entity id (one tide per boss)
	tids: { number },
	cx: number,
	cz: number,
	sizeX: number,
	sizeZ: number,
	bars: { { number } }, -- { x, z, r } from the events
	duration: number,
	progress: number,
	phase: string, -- "warn" | "flood" | "recede"
	phaseAt: number,
	fx: Effect,
}
local Tide = Coralcrest.Tide

-- Mean of the Config sandbars in arena-local space: the arena centre is the events' sandbar mean
-- minus this (mirroring only flips X, whose local mean is 0 for the launch spots).
local SANDBAR_LOCAL_X, SANDBAR_LOCAL_Z = 0, 0
for _, s in Coralcrest.Arena.sandbars do
	SANDBAR_LOCAL_X += s[1] / #Coralcrest.Arena.sandbars
	SANDBAR_LOCAL_Z += s[2] / #Coralcrest.Arena.sandbars
end

local Tides = {}

function Tides.recentreTide(tg: Tide)
	local sx, sz = 0, 0
	for _, bar in tg.bars do
		sx += bar[1]
		sz += bar[2]
	end
	local n = #tg.bars
	if #tg.bars == #Coralcrest.Arena.sandbars then
		tg.cx, tg.cz = sx / n - SANDBAR_LOCAL_X, sz / n - SANDBAR_LOCAL_Z
	else
		tg.cx, tg.cz = sx / n, sz / n -- a custom arena: centre on what we were given
	end
end

function Tides.freeTide(tg: Tide)
	if S.tides[tg.key] == tg then
		S.tides[tg.key] = nil
	end
	for _, tid in tg.tids do
		if S.tideByTid[tid] == tg then
			S.tideByTid[tid] = nil
		end
	end
	local idx = table.find(S.effects, tg.fx)
	if idx then
		table.remove(S.effects, idx)
	end
	freeEffect(tg.fx)
end

function Tides.drawTide(tg: Tide, now: number)
	local pieces = tg.fx.pieces
	local fill = pieces[1]
	local p = math.clamp(tg.progress, 0, 1)
	local fillT, color, scale = K.FILL_T, C.RED, p
	if tg.phase == "flood" then
		fillT, color, scale = 0.35, C.WATER, 1
	elseif tg.phase == "recede" then
		local k = math.clamp((now - tg.phaseAt) / math.max(Tide.recedeSeconds, 0.05), 0, 1)
		fillT, color, scale = 0.35 + 0.65 * k, C.WATER, 1 - 0.3 * k
	end
	fill.Size = Vector3.new(math.max(tg.sizeX * scale, 0.05), K.PIECE_THICKNESS, math.max(tg.sizeZ * scale, 0.05))
	fill.CFrame = CFrame.new(tg.cx, K.Y_TELE_FILL, tg.cz)
	fill.Color = color
	fill.Transparency = fillT
	-- Square edge (4 bars), red while warning.
	local hx, hz = tg.sizeX / 2, tg.sizeZ / 2
	local edgeT = if tg.phase == "warn" then K.EDGE_T else 1
	placeBar(pieces[2], tg.cx - hx, tg.cz - hz, tg.cx + hx, tg.cz - hz, K.Y_TELE_EDGE, K.EDGE_WIDTH)
	placeBar(pieces[3], tg.cx + hx, tg.cz - hz, tg.cx + hx, tg.cz + hz, K.Y_TELE_EDGE, K.EDGE_WIDTH)
	placeBar(pieces[4], tg.cx + hx, tg.cz + hz, tg.cx - hx, tg.cz + hz, K.Y_TELE_EDGE, K.EDGE_WIDTH)
	placeBar(pieces[5], tg.cx - hx, tg.cz + hz, tg.cx - hx, tg.cz - hz, K.Y_TELE_EDGE, K.EDGE_WIDTH)
	for i = 2, 5 do
		pieces[i].Color = C.RED
		pieces[i].Transparency = edgeT
	end
	-- Sandbars: a white rim disc with the sand disc on top (the safe islands), above the fill.
	local pulse = 0.5 + 0.5 * math.sin(now * 6)
	for i, bar in tg.bars do
		local rim: BasePart?, sand: BasePart? = pieces[5 + i * 2 - 1], pieces[5 + i * 2]
		if not rim or not sand then
			break
		end
		placeDisc(rim, bar[1], bar[2], K.Y_TELE_EDGE + K.TIDE_SANDBAR_LIFT, bar[3] + K.TIDE_SANDBAR_RIM)
		rim.Color = C.WHITE
		rim.Transparency = if tg.phase == "warn" then 0.1 * pulse else 0.3
		placeDisc(sand, bar[1], bar[2], K.Y_TELE_EDGE + K.TIDE_SANDBAR_LIFT * 2, bar[3])
		sand.Color = C.SHELL
		sand.Transparency = 0.15
	end
end

function Tides.newTide(key: number, duration: number): Tide
	local tg: Tide = {
		key = key,
		tids = {},
		cx = 0,
		cz = 0,
		sizeX = Coralcrest.Arena.size[1],
		sizeZ = Coralcrest.Arena.size[2],
		bars = {},
		duration = duration,
		progress = 0,
		phase = "warn",
		phaseAt = os.clock(),
		fx = nil :: any,
	}
	local fx = newEffect("telegraph", math.huge, function(_e, _t, dt)
		local now = os.clock()
		if tg.phase == "warn" and tg.progress >= 1 and now - tg.phaseAt > tg.duration + 1 then
			-- The server's TelegraphEnd went missing: flood anyway so the warning never sticks.
			tg.phase, tg.phaseAt = "flood", now
		elseif tg.phase == "warn" then
			tg.progress += dt * S.timeScale / tg.duration
		elseif tg.phase == "flood" and now - tg.phaseAt >= Tide.floodSeconds then
			tg.phase, tg.phaseAt = "recede", now
		elseif tg.phase == "recede" and now - tg.phaseAt >= Tide.recedeSeconds then
			table.insert(S.localTelegraphEnds, tg.tids[1]) -- removed after the effects loop
			return
		end
		Tides.drawTide(tg, now)
	end)
	tg.fx = fx
	addPieces(fx, S.flatPool, 5)
	setTransparency(fx.pieces, 1)
	return tg
end

-- One event per sandbar: the first opens the overlay, the others add their island to it.
startTide = function(ev: { [string]: any })
	local tid = ev.tid :: number
	local key = tonumber(ev.entityId) or 0
	local x, z = tonumber(ev.x), tonumber(ev.z)
	local r = tonumber(ev.radius)
	local tg: Tide? = S.tides[key]
	if tg and tg.phase ~= "warn" then
		Tides.freeTide(tg) -- a new tide while the last one still recedes: start fresh
		tg = nil
	end
	local fresh = tg == nil
	if tg == nil then
		local created = Tides.newTide(key, math.max(tonumber(ev.duration) or Tide.warnSeconds, 0.05))
		S.tides[key] = created
		tg = created
	end
	assert(tg ~= nil, "unreachable")
	table.insert(tg.tids, tid)
	S.tideByTid[tid] = tg
	if x and z and r then
		table.insert(tg.bars, { x, z, r })
		addPieces(tg.fx, S.discPool, 2)
		Tides.recentreTide(tg)
	end
	if fresh then
		start(tg.fx)
	end
end

-- TelegraphEnd of a tide (the first of its sandbar circles): the water rolls in. The damage ticks
-- are the server's; the other sandbar circles' ends are absorbed here.
endTide = function(tid: number, _hit: boolean): boolean
	local tg = S.tideByTid[tid]
	if tg == nil then
		return false
	end
	if tg.phase == "warn" then
		tg.phase, tg.phaseAt = "flood", os.clock()
		sound("TideSplash", Vector3.new(tg.cx, 1, tg.cz))
		shake("small")
	elseif tg.phase == "recede" and os.clock() - tg.phaseAt >= Tide.recedeSeconds then
		Tides.freeTide(tg) -- the effect finished its recede: clean up for real
	end
	return true
end

function Tides.clearTides()
	for _, tg in S.tides do
		Tides.freeTide(tg)
	end
	table.clear(S.tideByTid)
end

---------------------------------------------------------------------------------------------
-- [v3] Tide pools: a Frost Blue outline + a soft ripple on every TidePool near the hero (the Slow
-- color plus a ring shape, 06 §2.3), and a splash when the hero steps in.

type PoolView = { part: BasePart, pieces: { BasePart }, pools: { Pool.Pool<BasePart> }, phase: number }

local TidePools = {}

function TidePools.poolRadius(part: BasePart): number
	return tonumber(part:GetAttribute(Protocol.Attr.PoolRadius)) or math.max(part.Size.X, part.Size.Z) / 2
end

function TidePools.releasePoolView(part: BasePart)
	local view = S.poolViews[part]
	if view == nil then
		return
	end
	S.poolViews[part] = nil
	S.poolViewCount -= 1
	for i, piece in view.pieces do
		give(view.pools[i], piece)
	end
end

function TidePools.claimPoolView(part: BasePart)
	if S.poolViews[part] or S.poolViewCount >= K.POOL_MAX_DRAWN then
		return
	end
	local segments = if S.qualityTier >= 1 then K.POOL_RING_SEGMENTS // 2 else K.POOL_RING_SEGMENTS
	local view: PoolView = { part = part, pieces = {}, pools = {}, phase = rng:NextNumber(0, 1) }
	for _ = 1, segments do
		table.insert(view.pieces, take(S.flatPool))
		table.insert(view.pools, S.flatPool)
	end
	if S.qualityTier < 2 then
		table.insert(view.pieces, take(S.discPool)) -- the ripple
		table.insert(view.pools, S.discPool)
	end
	S.poolViews[part] = view
	S.poolViewCount += 1
end

-- 4 Hz: which pools are close enough to decorate, and is the hero standing in one?
function TidePools.refreshPools(root: BasePart?)
	local p = if root then root.Position else nil
	for part in S.poolViews do
		if part.Parent == nil or p == nil or (part.Position - p).Magnitude > K.POOL_DRAW_RANGE then
			TidePools.releasePoolView(part)
		end
	end
	local nowIn = false
	if p then
		for part in S.tidePools do
			local d = Vector3.new(part.Position.X - p.X, 0, part.Position.Z - p.Z).Magnitude
			if d <= K.POOL_DRAW_RANGE then
				TidePools.claimPoolView(part)
			end
			if d <= TidePools.poolRadius(part) then
				nowIn = true
			end
		end
	end
	if nowIn and not S.inPool and p then
		sound("PoolSplash", p)
		ringBurst("ui", p.X, p.Z, K.Y_OWN, 0.5, 2.5, C.FROST, 0.35)
	end
	S.inPool = nowIn
end

function TidePools.updatePools(now: number, dt: number)
	S.poolCheckAccumulator += dt
	if S.poolCheckAccumulator >= 0.25 then
		S.poolCheckAccumulator = 0
		TidePools.refreshPools(heroRoot())
	end
	for part, view in S.poolViews do
		local pos = part.Position
		local r = TidePools.poolRadius(part)
		-- Pools sit a little under the floor top (04 §3.1): draw on whichever is higher.
		local y = math.max(pos.Y + part.Size.Y / 2, 0) + K.Y_OWN
		local hasRipple = view.pools[#view.pieces] == S.discPool
		local segments = if hasRipple then #view.pieces - 1 else #view.pieces
		placeRing(view.pieces, 1, segments, pos.X, pos.Z, y, r, K.EDGE_WIDTH)
		colorAll(view.pieces, 1, segments, C.FROST, 0.25)
		if hasRipple then
			local k = ((now / K.POOL_RIPPLE_SECONDS) + view.phase) % 1
			local ripple = view.pieces[#view.pieces]
			placeDisc(ripple, pos.X, pos.Z, y - 0.01, math.max(r * k, 0.05))
			ripple.Color = C.FROST
			ripple.Transparency = 0.6 + 0.4 * k
		end
	end
end

function TidePools.clearPools()
	for part in S.poolViews do
		TidePools.releasePoolView(part)
	end
	S.inPool = false
end

---------------------------------------------------------------------------------------------
-- [v3] Prism Climb Twists: Popcorn pops and Zoomies speed lines.

local function currentTwist(): any
	local ev = ClientState.twist()
	local id = if ev then ev.twistId else nil
	return if type(id) == "string" then (Climb.Twists :: any)[id] else nil
end

type PendingPop = { x: number, z: number, at: number }

-- A Popcorn death: wait a moment for the server's red circle; if none came, draw the same one.
local function onPopcornDeath(x: number, z: number)
	if not Twists.popsOnDeath(currentTwist()) then
		return
	end
	table.insert(S.pendingPops, { x = x, z = z, at = os.clock() })
end

local function updatePops(now: number)
	local i = 1
	while i <= #S.pendingPops do
		local pop = S.pendingPops[i]
		if now - pop.at < K.POP_GRACE then
			i += 1
			continue
		end
		table.remove(S.pendingPops, i)
		local shown = false
		for _, rc in S.recentCircles do
			if
				math.abs(rc.at - pop.at) <= K.POP_GRACE * 2
				and (rc.x - pop.x) ^ 2 + (rc.z - pop.z) ^ 2 <= K.POP_MATCH_STUDS ^ 2
			then
				shown = true
				break
			end
		end
		if not shown then
			local tid = S.nextLocalTid
			S.nextLocalTid -= 1
			startTelegraph({
				tid = tid,
				shape = Shape.Circle,
				x = pop.x,
				z = pop.z,
				radius = Climb.Popcorn.radius,
				duration = math.max(Climb.Popcorn.telegraph - K.POP_GRACE, 0.1),
				localOnly = true,
			})
		end
	end
end

type SpeedLine = { part: BasePart?, born: number }
for i = 1, K.SPEED_LINES do
	S.speedLines[i] = { part = nil, born = -math.huge }
end

local Speed = {}

function Speed.emitSpeedLine(root: BasePart, mine: boolean)
	local v = root.AssemblyLinearVelocity
	local speed = Vector3.new(v.X, 0, v.Z).Magnitude
	if speed < K.SPEED_LINE_MIN_SPEED then
		return
	end
	S.speedHead = S.speedHead % K.SPEED_LINES + 1
	local line = S.speedLines[S.speedHead]
	local part = line.part
	if part == nil then
		part = take(S.flatPool)
		line.part = part
	end
	assert(part ~= nil, "unreachable")
	local p = root.Position
	local dx, dz = -v.X / speed, -v.Z / speed
	local side = rng:NextNumber(-1.2, 1.2)
	local sx, sz = p.X + dz * side + dx * 1.2, p.Z - dx * side + dz * 1.2
	placeBar(part, sx, sz, sx + dx * 3, sz + dz * 3, p.Y + rng:NextNumber(-1.5, 1.5), 0.14)
	part.Color = C.WHITE
	part.Transparency = if mine then 0.2 else 1 - (1 - 0.2) * VFX.AllyOpacity * S.allyVfx
	line.born = os.clock()
end

function Speed.releaseSpeedLines()
	for _, line in S.speedLines do
		local part = line.part
		if part then
			give(S.flatPool, part)
			line.part = nil
		end
	end
end

function Speed.updateSpeedLines(now: number, dt: number)
	local twist = currentTwist()
	local active = S.qualityTier < 2 and Twists.speedMult(twist) > 1 and ClientState.zone() ~= nil
	if not active then
		if S.speedLines[1].part ~= nil or S.speedLines[K.SPEED_LINES].part ~= nil then
			Speed.releaseSpeedLines()
		end
		return
	end
	for _, line in S.speedLines do
		local part = line.part
		if part then
			local t = (now - line.born) / K.SPEED_LINE_LIFE
			part.Transparency = if t >= 1 then 1 else math.max(part.Transparency, 0.2 + 0.8 * t)
		end
	end
	S.speedAccumulator += dt
	if S.speedAccumulator < K.SPEED_LINE_INTERVAL then
		return
	end
	S.speedAccumulator = 0
	local own = heroRoot()
	if own then
		Speed.emitSpeedLine(own, true)
	end
	if S.allyVfx <= 0 then
		return
	end
	for _, player in S.playerList do
		if player ~= localPlayer then
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if
				root
				and root:IsA("BasePart")
				and own
				and (root.Position - own.Position).Magnitude <= K.SPEED_LINE_RANGE
			then
				Speed.emitSpeedLine(root, false)
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Loot Sweep (GDD 3.1): swept items fly from where they lay into the hero.

type LootSpot = { x: number, z: number, rarity: number, goneAt: number }

local LootFx = {}

function LootFx.onLootDropped(ev: { [string]: any })
	local id, x, z = tonumber(ev.itemId), tonumber(ev.x), tonumber(ev.z)
	if id == nil or x == nil or z == nil then
		return
	end
	local item = ev.item
	local rarity = if type(item) == "table" then tonumber(item.r) or 1 else 1
	S.lootSpots[id] = { x = x, z = z, rarity = rarity, goneAt = 0 }
end

function LootFx.onLootGone(ev: { [string]: any })
	local spot = S.lootSpots[tonumber(ev.itemId) or 0]
	if spot and spot.goneAt == 0 then
		spot.goneAt = os.clock() -- kept a moment: the LootSweep event may come right after
	end
end

function LootFx.purgeLootSpots(now: number, dt: number)
	S.lootPurgeAccumulator += dt
	if S.lootPurgeAccumulator < 1 then
		return
	end
	S.lootPurgeAccumulator = 0
	for id, spot in S.lootSpots do
		if spot.goneAt > 0 and now - spot.goneAt > K.LOOT_MEMORY_SECONDS then
			S.lootSpots[id] = nil
		end
	end
end

function LootFx.flyToHero(x: number, z: number, color: Color3, delay: number)
	if not canSpend("loot", 1) then
		return
	end
	local fly = math.max(Loot.Sweep.flySeconds, 0.1)
	local life = delay + fly
	local from = Vector3.new(x, 1, z)
	local fx = newEffect("loot", life, function(e, t)
		local part = e.pieces[1]
		local now = t * life
		if now < delay then
			part.CFrame = CFrame.new(from)
			part.Transparency = 0.2
			return
		end
		local k = (now - delay) / fly
		local target = heroRootPos() or from
		local pos = from:Lerp(target, k * k) + Vector3.new(0, math.sin(k * math.pi) * 4, 0)
		local size = 0.9 * (1 - 0.6 * k)
		part.Size = Vector3.new(size, size, size)
		part.CFrame = CFrame.new(pos)
		part.Transparency = 0.1 + 0.6 * k * k
	end)
	addPieces(fx, S.ballPool, 1)
	fx.pieces[1].Color = color
	fx.onDone = function()
		local p = heroRootPos()
		if p then
			ringBurst("loot", p.X, p.Z, p.Y - 2.6, 0.4, 2, color, 0.25)
		end
	end
	start(fx)
end

function LootFx.onLootSweep(ev: { [string]: any })
	local ids = ev.itemIds
	if type(ids) ~= "table" then
		return
	end
	local flown = 0
	for _, id in ids do
		if type(id) ~= "number" then
			continue
		end
		local spot = S.lootSpots[id]
		VFXController.clearLootBeam(id)
		if spot and flown < K.SWEEP_MAX_FLY then
			flown += 1
			LootFx.flyToHero(spot.x, spot.z, rarityColor(spot.rarity), (flown - 1) * K.SWEEP_STAGGER)
		end
		S.lootSpots[id] = nil
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Lumi's Lantern: a warm ring and a small floating lantern under every hero with the Lantern
-- player attribute (party portraits show the icon; this is what you see in the world).

type LanternView = { ring: { BasePart }, lamp: BasePart }

local function releaseLantern(player: Player)
	local view = S.lanternViews[player]
	if view == nil then
		return
	end
	S.lanternViews[player] = nil
	for _, part in view.ring do
		give(S.flatPool, part)
	end
	give(S.ballPool, view.lamp)
end

local function updateLanterns(now: number)
	for _, player in S.playerList do
		local on = player:GetAttribute(Protocol.PlayerAttr.Lantern) == true
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local view = S.lanternViews[player]
		if on and root and root:IsA("BasePart") then
			if view == nil then
				local ring: { BasePart } = {}
				for i = 1, K.SMALL_RING_SEGMENTS do
					ring[i] = take(S.flatPool)
				end
				local lamp = take(S.ballPool)
				lamp.Size = Vector3.new(0.7, 0.7, 0.7)
				view = { ring = ring, lamp = lamp }
				S.lanternViews[player] = view
			end
			assert(view ~= nil, "unreachable")
			local p = root.Position
			local floorY = p.Y - 2.9
			local breathe = 0.5 + 0.5 * math.sin(now * 2.4)
			placeRing(
				view.ring,
				1,
				K.SMALL_RING_SEGMENTS,
				p.X,
				p.Z,
				floorY,
				K.LANTERN_RING_RADIUS + 0.2 * breathe,
				K.EDGE_WIDTH
			)
			colorAll(view.ring, 1, K.SMALL_RING_SEGMENTS, C.LANTERN_GOLD, 0.25 + 0.25 * breathe)
			local a = now * 1.5
			view.lamp.CFrame =
				CFrame.new(p.X + math.cos(a) * 1.6, p.Y + 2 + math.sin(now * 3) * 0.25, p.Z + math.sin(a) * 1.6)
			view.lamp.Color = C.LANTERN_GOLD
			view.lamp.Transparency = 0.05
		elseif view then
			releaseLantern(player)
		end
	end
	for player in S.lanternViews do
		if player.Parent == nil then
			releaseLantern(player)
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Screen flashes. With Reduce Flashes (05 §7) they become a soft glow on the screen edges.

local function ensureGlowGui(): ScreenGui?
	if S.glowGui and S.glowGui.Parent then
		return S.glowGui
	end
	local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return nil
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "EdgeGlow"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 49
	gui.Enabled = false
	table.clear(S.glowEdges)
	local function edge(anchor: Vector2, pos: UDim2, size: UDim2, rotation: number)
		local f = Instance.new("Frame")
		f.AnchorPoint = anchor
		f.Position = pos
		f.Size = size
		f.BorderSizePixel = 0
		f.BackgroundTransparency = 1
		local grad = Instance.new("UIGradient")
		grad.Rotation = rotation
		grad.Transparency = NumberSequence.new(0, 1)
		grad.Parent = f
		f.Parent = gui
		table.insert(S.glowEdges, f)
	end
	edge(Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.14), 90)
	edge(Vector2.new(0, 1), UDim2.fromScale(0, 1), UDim2.fromScale(1, 0.14), -90)
	edge(Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(0.08, 1), 0)
	edge(Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromScale(0.08, 1), 180)
	gui.Parent = playerGui
	trove:Add(gui)
	S.glowGui = gui
	return gui
end

local function edgeGlow(color: Color3, seconds: number)
	local gui = ensureGlowGui()
	if gui == nil then
		return
	end
	S.glowToken += 1
	local token = S.glowToken
	gui.Enabled = true
	for _, edge in S.glowEdges do
		edge.BackgroundColor3 = color
		edge.BackgroundTransparency = 0.35
		TweenService:Create(edge, TweenInfo.new(seconds, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 }):Play()
	end
	task.delay(seconds, function()
		if token == S.glowToken then
			gui.Enabled = false
		end
	end)
end

-- A full-screen-ish flash on the ground (perfect dodge): an edge glow instead when reduceFlashes.
local function heroFlash(color: Color3, seconds: number)
	if S.reduceFlashes then
		edgeGlow(color, K.EDGE_GLOW_SECONDS)
		return
	end
	local p = heroRootPos()
	if p then
		discFlash("ui", p.X, p.Z, p.Y - 2.6, 1, 4, color, 0.3, seconds)
	end
end

---------------------------------------------------------------------------------------------
-- [v3] The wordless ending (04 §5, Coralcrest.Ending): beats come as EndingScene events. The scene
-- hangs in the sky ahead of the camera (CameraController tilts up to it).

local syncLightingAttribute: () -> () -- defined with the lighting presets below

type Ending = {
	fx: Effect,
	beat: number,
	beatAt: { number },
	cx: number,
	cy: number,
	cz: number,
	rx: number,
	rz: number,
	doneAt: number,
}

-- Zig-zag of the crack in its own plane: { right, up } offsets, top to bottom.
local CRACK_POINTS = {
	{ -2, 22 },
	{ 3, 15 },
	{ -3, 8 },
	{ 4, 1 },
	{ -2, -6 },
	{ 3, -12 },
	{ -1, -18 },
	{ 2, -24 },
	{ 0, -30 },
}

local EndingFx = {}

function EndingFx.endingPoint(e: Ending, right: number, up: number): Vector3
	return Vector3.new(e.cx + e.rx * right, e.cy + up, e.cz + e.rz * right)
end

function EndingFx.drawEnding(e: Ending, now: number)
	local pieces = e.fx.pieces
	local crackAt = e.beatAt[Protocol.EndingBeat.SkyCrack]
	local openAt = e.beatAt[Protocol.EndingBeat.CrackOpens]
	local fade = if e.doneAt > 0 then math.clamp((now - e.doneAt) / K.ENDING_FADE, 0, 1) else 0
	-- 1: the Prism's glow, a pale column far behind the crack.
	local glowAt = e.beatAt[Protocol.EndingBeat.PrismGlow]
	local column = pieces[1]
	if glowAt > 0 then
		local k = math.clamp((now - glowAt) / 1.5, 0, 1)
		local h = 260
		local w = 10 * (0.9 + 0.1 * math.sin(now * 2))
		column.Size = Vector3.new(h, w, w)
		column.CFrame = CFrame.new(e.cx - e.rx * 30, h / 2, e.cz - e.rz * 30) * CFrame.Angles(0, 0, math.pi / 2)
		column.Color = C.PRISM
		column.Transparency = 1 - 0.6 * k + 0.6 * fade
	end
	-- 2-3: the crack draws top to bottom, dark; then it glows violet and widens.
	for i = 1, K.ENDING_CRACK_BARS do
		local bar = pieces[1 + i]
		local grow = if crackAt > 0 then math.clamp((now - crackAt) * K.ENDING_CRACK_BARS / 1.5 - (i - 1), 0, 1) else 0
		if grow <= 0 then
			bar.Transparency = 1
			continue
		end
		local a, b = CRACK_POINTS[i], CRACK_POINTS[i + 1]
		local pa = EndingFx.endingPoint(e, a[1], a[2])
		local pb = pa:Lerp(EndingFx.endingPoint(e, b[1], b[2]), grow)
		local open = if openAt > 0 then math.clamp((now - openAt) / 1.2, 0, 1) else 0
		local width = 0.8 + 2.2 * open
		local len = (pb - pa).Magnitude
		bar.Size = Vector3.new(width, width, math.max(len, 0.05))
		if len > 1e-3 then
			bar.CFrame = CFrame.lookAt((pa + pb) / 2, pb)
		end
		bar.Material = if open > 0 then Enum.Material.Neon else Enum.Material.SmoothPlastic
		bar.Color = C.INK:Lerp(C.VIOLET, open)
		bar.Transparency = fade
	end
	-- 3: violet light pours down from the crack in three shafts.
	for i = 1, 3 do
		local shaft = pieces[1 + K.ENDING_CRACK_BARS + i]
		local k = if openAt > 0 then math.clamp((now - openAt - i * 0.3) / 1.2, 0, 1) else 0
		if k <= 0 then
			shaft.Transparency = 1
			continue
		end
		local top = EndingFx.endingPoint(e, (i - 2) * 4, 0)
		local h = top.Y * k
		shaft.Size = Vector3.new(h, 3, 3)
		shaft.CFrame = CFrame.new(top.X, top.Y - h / 2, top.Z) * CFrame.Angles(0, 0, math.pi / 2)
		shaft.Color = C.VIOLET
		shaft.Transparency = 0.45 + 0.1 * math.sin(now * 5 + i) + 0.5 * fade
	end
end

function EndingFx.startEnding(): Ending?
	local p = heroRootPos()
	if p == nil then
		return nil
	end
	-- The camera looks along -OFFSET (yaw 45°): the crack sits straight ahead of it, high up.
	local yaw = math.rad(CameraConfig.YawDeg)
	local fx, fz = -math.sin(yaw), -math.cos(yaw)
	local e: Ending = {
		fx = nil :: any,
		beat = 0,
		beatAt = { 0, 0, 0, 0, 0 },
		cx = p.X + fx * K.ENDING_SKY_DISTANCE,
		cy = K.ENDING_SKY_HEIGHT,
		cz = p.Z + fz * K.ENDING_SKY_DISTANCE,
		rx = -fz, -- right-hand side of the view, along the ground
		rz = fx,
		doneAt = 0,
	}
	local total = (Coralcrest.Ending.seconds or 15) + K.ENDING_FADE + 5 -- a safety end if Done never comes
	local fxEffect = newEffect("ui", total, function(_fx, _t)
		local cur = S.ending
		if cur then
			EndingFx.drawEnding(cur, os.clock())
		end
	end)
	addPieces(fxEffect, S.discPool, 1)
	addPieces(fxEffect, S.flatPool, K.ENDING_CRACK_BARS)
	addPieces(fxEffect, S.discPool, 3)
	setTransparency(fxEffect.pieces, 1)
	e.fx = fxEffect
	fxEffect.onDone = function()
		if S.ending == e then
			S.ending = nil
			syncLightingAttribute()
		end
	end
	S.ending = e
	start(fxEffect)
	return e
end

function EndingFx.tintLighting(color: Color3, seconds: number)
	local cc = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if cc then
		TweenService:Create(cc, TweenInfo.new(seconds, Enum.EasingStyle.Sine), { TintColor = color }):Play()
	end
end

function EndingFx.onEndingScene(ev: { [string]: any })
	local beat = tonumber(ev.beat)
	if beat == nil then
		return
	end
	local e = S.ending or EndingFx.startEnding()
	if e == nil then
		return
	end
	local now = os.clock()
	e.beat = beat
	if beat <= #e.beatAt and e.beatAt[beat] == 0 then
		e.beatAt[beat] = now
	end
	local B = Protocol.EndingBeat
	if beat == B.PrismGlow then
		EndingFx.tintLighting(C.PRISM, 1.5)
	elseif beat == B.SkyCrack then
		shake("small")
	elseif beat == B.CrackOpens then
		EndingFx.tintLighting(C.VIOLET:Lerp(C.WHITE, 0.6), 1.2)
		if S.reduceFlashes then
			edgeGlow(C.VIOLET, 0.8)
		end
		shake("medium")
	elseif beat == B.MapCrack then
		local p = heroRootPos()
		if p then
			ringBurst("ui", p.X, p.Z, p.Y - 2.6, 1, 10, C.VIOLET, 0.8)
		end
	elseif beat == B.Done then
		e.doneAt = now
		-- Fade out, then end the effect and give the area its own lighting back.
		local fxEffect = e.fx
		fxEffect.life = math.min(fxEffect.life, now - fxEffect.born + K.ENDING_FADE)
	end
end

---------------------------------------------------------------------------------------------
-- Main loop

-- [v2] Defined further down with the features they animate.
local updateReviveRings: (now: number) -> ()
local updateLinkBeams: (now: number) -> ()
local updateTrail: (now: number) -> ()

local function onHeartbeat(dt: number)
	local now = os.clock()
	local i = 1
	while i <= #S.effects do
		local fx = S.effects[i]
		local t = (now - fx.born) / fx.life
		if t >= 1 then
			table.remove(S.effects, i)
			fx.update(fx, 1, dt)
			local done = fx.onDone
			freeEffect(fx)
			if done then
				done(fx)
			end
		else
			fx.update(fx, t, dt)
			i += 1
		end
	end
	Num.updateNumbers(now)
	updateOrbsAndBeams(now)
	updateReviveRings(now)
	updateLinkBeams(now)
	updateTrail(now)
	-- [v3]
	if #S.localTelegraphEnds > 0 then
		for _, tid in S.localTelegraphEnds do
			endTelegraph(tid, false)
		end
		table.clear(S.localTelegraphEnds)
	end
	TidePools.updatePools(now, dt)
	updatePops(now)
	Speed.updateSpeedLines(now, dt)
	updateLanterns(now)
	updateShieldShell()
	LootFx.purgeLootSpots(now, dt)
end

---------------------------------------------------------------------------------------------
-- Settings

local function settings(): Types.Settings?
	local profile = ClientState.get()
	return if profile then profile.settings else nil
end

local function numbersMode(): string
	local s = settings()
	return if s and type(s.numbers) == "string" then s.numbers else "mine"
end

local function applyLightingSaver(on: boolean)
	for _, inst in Lighting:GetChildren() do
		local isBloom = inst:IsA("BloomEffect") and not VFX.BatterySaver.bloom
		local isRays = inst:IsA("SunRaysEffect") and not VFX.BatterySaver.sunRays
		if isBloom or isRays then
			local effect = inst :: PostEffect
			if on then
				if S.storedLighting[effect] == nil then
					S.storedLighting[effect] = effect.Enabled
				end
				effect.Enabled = false
			elseif S.storedLighting[effect] ~= nil then
				effect.Enabled = S.storedLighting[effect]
				S.storedLighting[effect] = nil
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function VFXController.playSkill(slotKey: string, x: number, z: number, dirX: number, dirZ: number)
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return
	end
	dirX, dirZ = Shapes2D.normalize(dirX, dirZ)
	if dirX == 0 and dirZ == 0 then
		dirZ = -1
	end
	if slotKey == "dodge" then
		playDodge(x, z, dirX, dirZ)
		return
	end
	local skill = skillFor(slotKey)
	if skill == nil then
		return
	end
	if skill.shape == "arc" then
		playArc(skill, x, z, dirX, dirZ)
	elseif skill.shape == "circle" then
		local impacts = math.max(1, math.floor(tonumber(skill.count) or 1))
		if skill.duration and skill.tickInterval then
			playRain(skill, x, z) -- Arrow Rain: a lasting area with ticks
		elseif impacts > 1 and skill.pattern == "line" then
			-- Triple Drop: the same spacing CombatService uses, centred on the aim point.
			local spacing = (skill.radius or 5) * K.LINE_IMPACT_SPACING
			for i = 1, impacts do
				local offset = (i - (impacts + 1) / 2) * spacing
				playCircle(skill, x + dirX * offset, z + dirZ * offset)
			end
		else
			playCircle(skill, x, z)
		end
	elseif skill.shape == "projectile" then
		if skill.hopStuds then
			playHop(skill, x, z, dirX, dirZ) -- Hop Back
		elseif activeHeroId() == "vela" then
			playShot(x, z, dirX, dirZ) -- Quick Shot
		else
			playToss(x, z, dirX, dirZ) -- Bolt Wrench
		end
	elseif skill.shape == "mark" then
		playConstellation(skill, x, z)
	elseif skill.shape == "summon" then
		playSummonDrop(skill, x, z)
	elseif skill.shape == "buff" then
		playMega(skill)
	elseif skill.shape == "aura" then
		playAura(skill)
	elseif skill.shape == "line" then
		local len = skill.range or 10
		ringBurst("own", x, z, K.Y_OWN, 0.5, 2, C.CYAN, 0.2)
		discFlash("own", x + dirX * len, z + dirZ * len, K.Y_OWN, 0.5, 2, C.WHITE, 0.2, 0.2)
	end
end

-- kind: "hit" | "crit" | "taken" | "heal". Merges hits on the same spot within the merge window.
function VFXController.damageNumber(position: Vector3, amount: number, kind: string)
	VFXController.damageNumberFor(-2, position, amount, kind)
end

-- Extension (contract gap): same as damageNumber but merges per target key (entity id, -1 hero).
function VFXController.damageNumberFor(key: number, position: Vector3, amount: number, kind: string)
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local now = os.clock()
	local crit = kind == "crit"
	local family = if crit then "hit" else kind
	if key ~= -2 then
		for _, entry in S.activeNumbers do
			if entry.key == key and entry.kind == family and now - entry.lastAt <= UI.DamageNumbers.mergeWindow then
				entry.amount += amount
				entry.crit = entry.crit or crit
				entry.born = now
				entry.lastAt = now
				entry.attach.WorldPosition = position
				Num.styleNumber(entry)
				return
			end
		end
	end
	while #S.activeNumbers >= Num.numberCap() do
		Num.releaseNumberAt(1) -- the oldest number makes room
	end
	local entry = S.numberPool:Get()
	entry.key = key
	entry.kind = family
	entry.amount = amount
	entry.crit = crit
	entry.born = now
	entry.lastAt = now
	entry.attach.WorldPosition = position
	entry.gui.StudsOffsetWorldSpace = Vector3.zero
	Num.styleNumber(entry)
	entry.gui.Enabled = true
	table.insert(S.activeNumbers, entry)
end

-- [v2] body (optional): the dead entity's body color for half the shards (biome skins).
function VFXController.deathBurst(position: Vector3, scale: number, body: Color3?)
	local s = math.max(scale, 0.5)
	local min, max = VFX.DeathBurst.shardsMin, VFX.DeathBurst.shardsMax
	local count = math.clamp(min + (max - min) * (s - 1) / 4, min, max)
	if S.qualityTier >= 2 then
		count = 0 -- Minimal tier: the ring alone says "gone"
	elseif S.batterySaver then
		count *= VFX.BatterySaver.particleMult
	end
	shardBurst("death", position, count, 0.5 + 0.25 * s, 6 + s, C.MAGENTA, body or C.ENEMY_BODY, VFX.DeathBurst.seconds)
	ringBurst("death", position.X, position.Z, K.Y_OWN, s * 0.5, s * 1.8, C.WHITE, VFX.DeathBurst.seconds * 0.6)
end

function VFXController.lootBeam(itemId: number, position: Vector3, rarity: number)
	VFXController.clearLootBeam(itemId)
	local height = VFX.LootBeamHeight[rarity] or 0
	if height <= 0 then
		return -- Common: label only (06 §7.4)
	end
	local sparkles = if rarity >= Protocol.Rarity.Rare then 4 else 0
	if not canSpend("loot", 1 + sparkles) then
		return
	end
	local beam: Beam = { pieces = {}, pools = {}, rarity = rarity, x = position.X, z = position.Z, born = os.clock() }
	local legendary = rarity >= Protocol.Rarity.Legendary
	local color = if legendary then C.SKY else rarityColor(rarity)
	local core = take(S.discPool)
	core.Size =
		Vector3.new(height, K.BEAM_WIDTH * (if legendary then 2 else 1), K.BEAM_WIDTH * (if legendary then 2 else 1))
	core.CFrame = CFrame.new(position.X, height / 2, position.Z) * CFrame.Angles(0, 0, math.pi / 2)
	core.Color = color
	core.Transparency = 0.25
	table.insert(beam.pieces, core)
	table.insert(beam.pools, S.discPool)
	for _ = 1, sparkles do
		local spark = take(S.ballPool)
		spark.Size = Vector3.new(0.35, 0.35, 0.35)
		spark.Color = rarityColor(rarity)
		spark.Transparency = 0
		table.insert(beam.pieces, spark)
		table.insert(beam.pools, S.ballPool)
	end
	if legendary then
		-- Amber sky beam around the pale core, and a star that spins over the drop (06 §7.4).
		local outer = take(S.discPool)
		outer.Size = Vector3.new(height, K.BEAM_WIDTH * 5, K.BEAM_WIDTH * 5)
		outer.CFrame = CFrame.new(position.X, height / 2, position.Z) * CFrame.Angles(0, 0, math.pi / 2)
		outer.Color = C.AMBER
		outer.Transparency = 0.65
		table.insert(beam.pieces, outer)
		table.insert(beam.pools, S.discPool)
		for k = 0, 1 do
			local star = take(S.wedgePool)
			star.Size = Vector3.new(0.2, 1.4, 1.4)
			star.Color = C.AMBER
			star.Transparency = 0
			star.CFrame = CFrame.new(position.X, 5, position.Z) * CFrame.Angles(0, 0, k * math.pi)
			table.insert(beam.pieces, star)
			table.insert(beam.pools, S.wedgePool)
		end
	end
	S.beams[itemId] = beam
	if legendary then
		local amber = C.AMBER
		ringBurst("loot", position.X, position.Z, K.Y_OWN, 1, 8, amber, 0.6)
		shardBurst("loot", position + Vector3.new(0, 1, 0), 6, 0.4, 6, amber, C.WHITE, 0.6)
		local Renderer = controller("EntityRenderer")
		if Renderer and Renderer.hitStop then
			Renderer.hitStop(VFX.LegendarySlowMo) -- the 0.3 s "moment" (06 §7.4), local only
		end
	end
end

function VFXController.clearLootBeam(itemId: number)
	local beam = S.beams[itemId]
	if beam then
		S.beams[itemId] = nil
		freeBeam(beam)
	end
end

function VFXController.levelUp()
	local root = heroRoot()
	if root == nil then
		return
	end
	local p = root.Position
	local floorY = p.Y - 3
	for k = 0, 2 do
		local fx = newEffect("ui", K.LEVEL_UP_LIFE, function(e, t)
			local tt = math.clamp(t * 1.3 - k * 0.15, 0, 1)
			local r = 2 + tt * 3
			placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, p.X, p.Z, floorY + 0.2 + tt * 6, r, K.EDGE_WIDTH)
			setTransparency(e.pieces, if tt <= 0 then 1 else tt)
		end)
		addPieces(fx, S.flatPool, K.SMALL_RING_SEGMENTS)
		colorAll(fx.pieces, 1, #fx.pieces, if k == 1 then C.WHITE else C.CYAN, 1)
		start(fx)
	end
	local column = newEffect("ui", K.LEVEL_UP_LIFE, function(e, t)
		local part = e.pieces[1]
		local h = 4 + t * 10
		part.Size = Vector3.new(h, 2.6, 2.6)
		part.CFrame = CFrame.new(p.X, floorY + h / 2, p.Z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Transparency = 0.4 + 0.6 * t
	end)
	addPieces(column, S.discPool, 1)
	column.pieces[1].Color = C.WHITE
	start(column)
end

function VFXController.setBatterySaver(on: boolean)
	S.batterySaver = on
	S.qualityTier = if on then math.max(S.qualityTier, 1) else 0
	applyLightingSaver(on)
	while #S.activeNumbers > Num.numberCap() do
		Num.releaseNumberAt(1)
	end
end

function VFXController.isBatterySaver(): boolean
	return S.batterySaver
end

-- Extension (contract gap): 0 = full, 1 = Battery Saver, 2 = Minimal (auto). HeroAnimator trims
-- cosmetics with it.
function VFXController.getQualityTier(): number
	return S.qualityTier
end

---------------------------------------------------------------------------------------------
-- [v2] Projectile hits (EntityRenderer flies the bolts; this is the spark where one lands)

-- [v3] kind (optional, Protocol.ProjectileKind) picks the look: bubbles pop, Vela's bolts glint.
function VFXController.projectileHit(position: Vector3, enemy: boolean, kind: number?)
	local PK = Protocol.ProjectileKind
	if kind == PK.Bubble then
		ringBurst("telegraph", position.X, position.Z, K.Y_TELE_FILL, 0.4, 2.4, C.RED, 0.2)
	elseif enemy then
		discFlash("telegraph", position.X, position.Z, K.Y_TELE_FILL, 0.5, 2, C.EMBER, 0.3, 0.15)
	elseif kind == PK.StarBolt or kind == PK.BigStarBolt or kind == PK.HopBolt then
		shardBurst("own", position, if kind == PK.BigStarBolt then 6 else 3, 0.3, 6, C.CYAN, C.VELA, 0.2)
	else
		shardBurst("own", position, 3, 0.3, 6, C.CYAN, C.WHITE, 0.2)
	end
end

-- Extension (contract gap): EntityRenderer reports where every projectile stopped. Star Burst
-- (Vela's Special Spark B): your Star Bolts pop in a circle where they stop.
function VFXController.projectileEnd(kind: number, ownerUserId: number, position: Vector3)
	if kind ~= Protocol.ProjectileKind.BigStarBolt or ownerUserId ~= localPlayer.UserId then
		return
	end
	local save = ClientState.hero()
	local pick = save and save.sparks and save.sparks.special
	local spark = (SparksConfig :: any).vela and (SparksConfig :: any).vela.special
	local option = if spark and pick then spark[pick] else nil
	local r = option and option.set and tonumber(option.set.burstRadius)
	if r == nil or activeHeroId() ~= "vela" then
		return
	end
	discFlash("own", position.X, position.Z, K.Y_OWN, r * 0.3, r, C.WHITE, 0.25, K.IMPACT_LIFE)
	ringBurst("own", position.X, position.Z, K.Y_OWN + 0.01, r * 0.7, r * 1.2, C.VELA, K.IMPACT_LIFE)
	shardBurst("own", position, 6, 0.4, 8, C.CYAN, C.VELA, 0.4)
end

---------------------------------------------------------------------------------------------
-- [v2] Revive rings (01 §9): cyan ring, a timer ring shrinking toward the centre, a fill that grows
-- while an ally stands in it, and a bobbing "stand here" marker. No words on screen.

type ReviveRing = {
	userId: number,
	x: number,
	z: number,
	secondsLeft: number,
	progress: number,
	updatedAt: number,
	fx: Effect,
	attach: Attachment,
	gui: BillboardGui,
}

local function removeReviveRing(userId: number)
	local ring = S.reviveRings[userId]
	if ring == nil then
		return
	end
	S.reviveRings[userId] = nil
	local idx = table.find(S.effects, ring.fx)
	if idx then
		table.remove(S.effects, idx)
	end
	freeEffect(ring.fx)
	ring.gui:Destroy()
	ring.attach:Destroy()
end

local function newReviveGui(attach: Attachment, mine: boolean): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(56, 56)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Adornee = attach
	gui.Enabled = not mine -- you cannot stand in your own ring: the marker is for allies
	local label = Instance.new("TextLabel")
	label.Name = "Icon"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.FontFace = K.WORLD_FONT
	label.TextScaled = true
	label.Text = K.REVIVE_ICON_TEXT
	label.TextColor3 = C.CYAN
	label.TextStrokeColor3 = C.INK
	label.TextStrokeTransparency = 0
	label.Parent = gui
	gui.Parent = S.numberAnchor
	return gui
end

local function onReviveRing(ev: { [string]: any })
	local userId, x, z = tonumber(ev.userId), tonumber(ev.x), tonumber(ev.z)
	if userId == nil or x == nil or z == nil then
		return
	end
	local secondsLeft = tonumber(ev.secondsLeft) or 0
	if secondsLeft <= 0 then
		removeReviveRing(userId)
		return
	end
	local ring = S.reviveRings[userId]
	if ring == nil then
		local attach = Instance.new("Attachment")
		attach.Parent = S.numberAnchor
		local r = Combat.Respawn.reviveRadius
		local newRing: ReviveRing
		local fx = newEffect("ui", math.huge, function(_e, _t, dt)
			local rr = newRing
			if rr == nil then
				return
			end
			rr.secondsLeft = math.max(0, rr.secondsLeft - dt)
			local e = rr.fx
			placeRing(e.pieces, 1, K.RING_SEGMENTS, rr.x, rr.z, K.Y_OWN, r, K.EDGE_WIDTH)
			local timer = math.clamp(rr.secondsLeft / K.REVIVE_TOTAL, 0, 1)
			placeRing(
				e.pieces,
				K.RING_SEGMENTS + 1,
				K.SMALL_RING_SEGMENTS,
				rr.x,
				rr.z,
				K.Y_OWN + 0.01,
				r * timer,
				K.EDGE_WIDTH
			)
			local fill = e.pieces[K.RING_SEGMENTS + K.SMALL_RING_SEGMENTS + 1]
			placeDisc(fill, rr.x, rr.z, K.Y_OWN - 0.01, math.max(r * rr.progress, 0.05))
			fill.Transparency = if rr.progress > 0 then 0.45 else 1
			rr.attach.WorldPosition = Vector3.new(rr.x, 4 + math.sin(os.clock() * 4) * 0.4, rr.z)
		end)
		addPieces(fx, S.flatPool, K.RING_SEGMENTS + K.SMALL_RING_SEGMENTS)
		addPieces(fx, S.discPool, 1)
		colorAll(fx.pieces, 1, K.RING_SEGMENTS, C.CYAN, 0)
		colorAll(fx.pieces, K.RING_SEGMENTS + 1, K.RING_SEGMENTS + K.SMALL_RING_SEGMENTS, C.WHITE, 0.2)
		fx.pieces[#fx.pieces].Color = C.CYAN
		newRing = {
			userId = userId,
			x = x,
			z = z,
			secondsLeft = secondsLeft,
			progress = 0,
			updatedAt = os.clock(),
			fx = fx,
			attach = attach,
			gui = newReviveGui(attach, userId == localPlayer.UserId),
		}
		ring = newRing
		S.reviveRings[userId] = newRing
		start(fx)
	end
	assert(ring ~= nil, "unreachable")
	ring.x, ring.z = x, z
	ring.secondsLeft = secondsLeft
	ring.progress = math.clamp(tonumber(ev.progress) or 0, 0, 1)
	ring.updatedAt = os.clock()
end

function updateReviveRings(now: number)
	for userId, ring in S.reviveRings do
		if now - ring.updatedAt > K.REVIVE_TIMEOUT then
			removeReviveRing(userId)
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v2] Lantern Keeper link beams (StateEvent LinkBeam): a gold bar between the two entities.

type LinkBeam = { toId: number, part: BasePart, missingSince: number }

local function removeLinkBeam(fromId: number)
	local beam = S.linkBeams[fromId]
	if beam then
		S.linkBeams[fromId] = nil
		give(S.flatPool, beam.part)
	end
end

local function onLinkBeam(ev: { [string]: any })
	local fromId, toId = tonumber(ev.fromId), tonumber(ev.toId)
	if fromId == nil then
		return
	end
	removeLinkBeam(fromId)
	if ev.on ~= true or toId == nil then
		return
	end
	local part = take(S.flatPool)
	part.Color = C.LANTERN_GOLD
	part.Transparency = 0.15
	S.linkBeams[fromId] = { toId = toId, part = part, missingSince = 0 }
end

function updateLinkBeams(now: number)
	if next(S.linkBeams) == nil then
		return
	end
	local Renderer = controller("EntityRenderer")
	for fromId, beam in S.linkBeams do
		local a = Renderer and Renderer.getPosition(fromId)
		local b = Renderer and Renderer.getPosition(beam.toId)
		if a == nil or b == nil then
			if beam.missingSince == 0 then
				beam.missingSince = now
			elseif now - beam.missingSince > K.LINK_BEAM_TIMEOUT then
				removeLinkBeam(fromId)
			end
			beam.part.Transparency = 1
		else
			beam.missingSince = 0
			local mid = (a + b) / 2
			local len = (b - a).Magnitude
			beam.part.Size = Vector3.new(K.LINK_BEAM_WIDTH, K.LINK_BEAM_WIDTH, math.max(len, 0.05))
			if len > 1e-3 then
				beam.part.CFrame = CFrame.lookAt(mid, b)
			end
			beam.part.Transparency = 0.15 + math.sin(now * 8) * 0.1
		end
	end
end

---------------------------------------------------------------------------------------------
-- [v2] Golden trail (runs): soft gold dots to the next door, a slow wave runs along them.

function VFXController.clearTrail()
	for _, dot in S.trailDots do
		give(S.discPool, dot)
	end
	table.clear(S.trailDots)
end

-- points = flat { x1, z1, x2, z2, ... } in world studs (StateEvent GoldenTrail).
function VFXController.showTrail(points: { number })
	VFXController.clearTrail()
	local n = math.min(#points // 2, K.MAX_TRAIL_DOTS)
	for i = 1, n do
		local x, z = points[i * 2 - 1], points[i * 2]
		if Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z) then
			local dot = take(S.discPool)
			placeDisc(dot, x, z, K.Y_OWN, K.TRAIL_DOT_RADIUS)
			dot.Color = C.TRAIL_GOLD
			dot.Transparency = 0.3
			table.insert(S.trailDots, dot)
		end
	end
end

function updateTrail(now: number)
	for i, dot in S.trailDots do
		dot.Transparency = 0.2 + 0.4 * (0.5 + 0.5 * math.sin(now * 3 - i * 0.45))
	end
end

---------------------------------------------------------------------------------------------
-- [v2] Sky beams: a station unlock (05 §3.1) and the end portals opening

local function skyBeam(x: number, z: number, color: Color3, seconds: number, width: number)
	local fx = newEffect("ui", seconds, function(e, t)
		local part = e.pieces[1]
		local life = e.life
		local fadeIn = math.min(1, t * life / 0.3)
		local fadeOut = if t * life > life - 0.6 then (t * life - (life - 0.6)) / 0.6 else 0
		local pulse = 0.5 + 0.5 * math.sin(t * life * 4)
		part.Size = Vector3.new(K.SKY_BEAM_HEIGHT, width * (0.9 + 0.1 * pulse), width * (0.9 + 0.1 * pulse))
		part.CFrame = CFrame.new(x, K.SKY_BEAM_HEIGHT / 2, z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Transparency = 1 - (0.7 * fadeIn) + 0.7 * fadeOut
	end)
	addPieces(fx, S.discPool, 1)
	fx.pieces[1].Color = color
	start(fx)
	ringBurst("ui", x, z, K.Y_OWN, 1, width * 3, color, 0.8)
end

function VFXController.stationBeam(position: Vector3, seconds: number)
	skyBeam(position.X, position.Z, C.TRAIL_GOLD, math.max(seconds, 0.5), 2.2)
end

local function onPortalsOpen(ev: { [string]: any })
	local hx, hz = tonumber(ev.hubX), tonumber(ev.hubZ)
	if hx and hz then
		skyBeam(hx, hz, C.CYAN, 1.6, 3)
	end
	local nx, nz = tonumber(ev.nextX), tonumber(ev.nextZ)
	if nx and nz and type(ev.nextZoneId) == "string" then
		skyBeam(nx, nz, C.LANTERN_GOLD, 1.6, 3)
	end
end

---------------------------------------------------------------------------------------------
-- [v2] The Legendary moment (06 §7.4, 03 §5): 0.3 s local freeze, orange edge glow, a banner.

local function edgeFrame(parent: Instance, anchor: Vector2, pos: UDim2, size: UDim2, rotation: number): Frame
	local f = Instance.new("Frame")
	f.AnchorPoint = anchor
	f.Position = pos
	f.Size = size
	f.BackgroundColor3 = C.AMBER
	f.BorderSizePixel = 0
	f.BackgroundTransparency = 1
	local grad = Instance.new("UIGradient")
	grad.Rotation = rotation
	grad.Transparency = NumberSequence.new(0, 1)
	grad.Parent = f
	f.Parent = parent
	return f
end

local function ensureMomentGui(): ScreenGui?
	if S.momentGui and S.momentGui.Parent then
		return S.momentGui
	end
	local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return nil
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "LegendaryMoment"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 50
	gui.Enabled = false
	table.clear(S.momentEdges)
	table.insert(S.momentEdges, edgeFrame(gui, Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.18), 90))
	table.insert(S.momentEdges, edgeFrame(gui, Vector2.new(0, 1), UDim2.fromScale(0, 1), UDim2.fromScale(1, 0.18), -90))
	table.insert(S.momentEdges, edgeFrame(gui, Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(0.12, 1), 0))
	table.insert(S.momentEdges, edgeFrame(gui, Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromScale(0.12, 1), 180))
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.3)
	title.Size = UDim2.fromScale(0.8, 0.1)
	title.BackgroundTransparency = 1
	-- A 2D overlay: the UI's Montserrat Black with a UIStroke, like every other screen (UI_STYLE §3).
	title.FontFace = K.WORLD_FONT
	title.TextScaled = true
	title.Text = require(script.Parent.Parent.UI.Text).get("legendaryMoment")
	title.TextColor3 = C.AMBER
	title.TextStrokeTransparency = 1
	local titleStroke = Instance.new("UIStroke")
	titleStroke.Color = C.INK
	titleStroke.Thickness = 4
	titleStroke.Parent = title
	title.Parent = gui
	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "ItemName"
	nameLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	nameLabel.Position = UDim2.fromScale(0.5, 0.38)
	nameLabel.Size = UDim2.fromScale(0.7, 0.06)
	nameLabel.BackgroundTransparency = 1
	nameLabel.FontFace = K.WORLD_FONT
	nameLabel.TextScaled = true
	nameLabel.TextColor3 = C.SKY
	nameLabel.TextStrokeTransparency = 1
	local nameStroke = Instance.new("UIStroke")
	nameStroke.Color = C.INK
	nameStroke.Thickness = 3
	nameStroke.Parent = nameLabel
	nameLabel.Parent = gui
	gui.Parent = playerGui
	trove:Add(gui)
	S.momentGui, S.momentTitle, S.momentName = gui, title, nameLabel
	return gui
end

function VFXController.legendaryMoment(name: string)
	local Renderer = controller("EntityRenderer")
	if Renderer and Renderer.hitStop then
		Renderer.hitStop(VFX.LegendarySlowMo)
	end
	local p = heroRootPos()
	if p then
		ringBurst("ui", p.X, p.Z, p.Y - 2.5, 1, 9, C.AMBER, 0.7)
		shardBurst("ui", p + Vector3.new(0, 1, 0), 10, 0.45, 8, C.AMBER, C.SKY, 0.8)
	end
	local gui = ensureMomentGui()
	local title, nameLabel = S.momentTitle, S.momentName
	if gui == nil or title == nil or nameLabel == nil then
		return
	end
	S.momentToken += 1
	local token = S.momentToken
	nameLabel.Text = name
	gui.Enabled = true
	local inInfo = TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local outInfo = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	title.TextTransparency, title.TextStrokeTransparency = 1, 1
	nameLabel.TextTransparency, nameLabel.TextStrokeTransparency = 1, 1
	title.Size = UDim2.fromScale(0.4, 0.05)
	TweenService
		:Create(title, inInfo, { Size = UDim2.fromScale(0.8, 0.1), TextTransparency = 0, TextStrokeTransparency = 0 })
		:Play()
	TweenService:Create(nameLabel, inInfo, { TextTransparency = 0, TextStrokeTransparency = 0 }):Play()
	for _, edge in S.momentEdges do
		edge.BackgroundTransparency = 1
		TweenService:Create(edge, TweenInfo.new(0.15), { BackgroundTransparency = 0.25 }):Play()
	end
	task.delay(K.LEGENDARY_BANNER_SECONDS, function()
		if token ~= S.momentToken or gui.Parent == nil then
			return
		end
		TweenService:Create(title, outInfo, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		TweenService:Create(nameLabel, outInfo, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		for _, edge in S.momentEdges do
			TweenService:Create(edge, outInfo, { BackgroundTransparency = 1 }):Play()
		end
		task.delay(outInfo.Time, function()
			if token == S.momentToken then
				gui.Enabled = false
			end
		end)
	end)
end

---------------------------------------------------------------------------------------------
-- [v2] Summon pops, Spark and Forge feedback

local function onSummonSpawned(ev: { [string]: any })
	local id, owner, kind = tonumber(ev.id), tonumber(ev.ownerUserId), ev.kind
	if id == nil or owner == nil or type(kind) ~= "string" then
		return
	end
	local mine = owner == localPlayer.UserId
	if not mine and (S.allyVfx <= 0 or S.qualityTier >= 2) then
		return -- allies' pops are the first thing to go (06 §7.3) and the player may turn them off
	end
	task.delay(K.SUMMON_POP_DELAY, function()
		local Renderer = controller("EntityRenderer")
		local pos = Renderer and Renderer.getPosition(id)
		if pos == nil then
			return
		end
		local def = (Summons :: any)[kind]
		local r = if def then def.radius else 1.5
		local category = if mine then "own" else "ally"
		local base = if mine then 0 else 1 - VFX.AllyOpacity * S.allyVfx
		local tint = Color.fromHex(Palette.HeroAccent.mox)
		if kind == "decoy" then
			tint = C.VELA
		elseif kind == "anvilWall" then
			tint = Color.fromHex(Palette.HeroAccent.brann)
			if mine then
				shake("small")
			end
		end
		ringBurst(category, pos.X, pos.Z, K.Y_OWN, r * 0.5, r * 2.6, tint, 0.35, base)
		if mine then
			shardBurst(category, pos, if kind == "gizmo" then 10 else 5, 0.35, 7, C.CYAN, tint, 0.4)
		end
	end)
end

local function onSparksChanged(ev: { [string]: any })
	if ev.heroId ~= activeHeroId() then
		return
	end
	local p = heroRootPos()
	if p == nil then
		return
	end
	local floorY = p.Y - 2.8
	for k = 0, 2 do
		local fx = newEffect("ui", 0.8, function(e, t)
			local tt = math.clamp(t * 1.2 - k * 0.12, 0, 1)
			placeRing(e.pieces, 1, K.SMALL_RING_SEGMENTS, p.X, p.Z, floorY + tt * 5, 1.5 + tt * 1.5, K.EDGE_WIDTH)
			setTransparency(e.pieces, if tt <= 0 then 1 else tt)
		end)
		addPieces(fx, S.flatPool, K.SMALL_RING_SEGMENTS)
		colorAll(fx.pieces, 1, #fx.pieces, if k == 1 then C.WHITE else accent(), 1)
		start(fx)
	end
	shardBurst("ui", p, 8, 0.35, 6, C.CYAN, C.WHITE, 0.6)
end

local function forgePosition(): Vector3
	for _, anchor in CollectionService:GetTagged(Protocol.Tag.Station) do
		if anchor:IsA("BasePart") and anchor:GetAttribute(Protocol.Attr.StationId) == Protocol.StationId.Forge then
			return anchor.Position
		end
	end
	local pos = Hub.Stations.forge.pos
	return Vector3.new(pos[1], 2, pos[2])
end

local function onItemUpgraded()
	local f = forgePosition()
	shardBurst("ui", f + Vector3.new(0, 1.5, 0), 12, 0.35, 9, C.EMBER, C.RARE_GOLD, 0.7)
	ringBurst("ui", f.X, f.Z, K.Y_OWN, 1, 6, C.RARE_GOLD, 0.5)
	local p = heroRootPos()
	if p then
		ringBurst("ui", p.X, p.Z, p.Y - 2.7, 0.8, 3.5, C.RARE_GOLD, 0.5)
	end
	shake("small")
end

---------------------------------------------------------------------------------------------
-- [v2] Dev place: per-player lighting preset (mirrors WorldBuilder.applyLightingPreset)

function VFXController.applyLightingPreset(name: string)
	local preset = (LightingConfig.Presets :: any)[name]
	if preset == nil then
		return
	end
	local base = LightingConfig.Baseline
	local shadow = Color.fromHex(preset.ShadowHex)
	local fog = Color.fromHex(preset.FogHex)
	local info = TweenInfo.new(LightingConfig.TweenSeconds, Enum.EasingStyle.Sine)
	TweenService:Create(Lighting, info, {
		ClockTime = preset.ClockTime,
		Brightness = preset.Brightness or base.Brightness,
		Ambient = Color3.new(0, 0, 0):Lerp(shadow, base.AmbientStrength),
		OutdoorAmbient = Color3.new(0, 0, 0):Lerp(shadow, base.OutdoorAmbientStrength),
	}):Play()
	local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmo then
		TweenService:Create(atmo, info, {
			Color = fog,
			Decay = fog:Lerp(shadow, 0.45),
			Density = preset.Density or base.Atmosphere.Density,
		}):Play()
	end
	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom then
		TweenService:Create(bloom, info, { Intensity = preset.Bloom }):Play()
	end
	local cc = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if cc then
		TweenService:Create(cc, info, {
			TintColor = Color.fromHex(preset.TintHex),
			Saturation = preset.Saturation or base.ColorCorrection.Saturation,
			Contrast = preset.Contrast or base.ColorCorrection.Contrast,
		}):Play()
	end
end

function syncLightingAttribute()
	local name = localPlayer:GetAttribute(K.LIGHTING_ATTRIBUTE)
	if type(name) == "string" then
		VFXController.applyLightingPreset(name)
	end
end

---------------------------------------------------------------------------------------------
-- Event handlers

local function numbersAllowed(flags: number): boolean
	local mode = numbersMode()
	if mode == "off" then
		return false
	end
	if CombatEventCodec.hasFlag(flags, CFlag.Ally) then
		return mode == "all"
	end
	return true
end

-- Material layer per enemy (06 §12): crystal "tink", wood "thock", goo "splat".
local HIT_SOUND: { [string]: string } = {
	crab = "HitCrystal",
	brute = "HitWood",
	crackshell = "HitCrystal",
	acornBeetle = "HitWood",
	stumpGolem = "HitWood",
	seedSpitter = "HitGoo",
	bristleBoar = "HitWood",
	popPod = "HitGoo",
	lanternKeeper = "HitCrystal",
	logNest = "HitWood",
	bristleback = "HitWood",
	puffcapMother = "HitGoo",
	thornhorn = "HitWood",
	-- [v3] Coralcrest Shellfolk: shells "clack", jellies and polyps "splat"; Keepers sound like their boss.
	hermitCrab = "HitShell",
	crabKnight = "HitShell",
	coralPolyp = "HitCrystal",
	shellTortoise = "HitShell",
	pufferUrchin = "HitGoo",
	jellyLantern = "HitGoo",
	coralNest = "HitCrystal",
	sirPinchington = "HitShell",
	grandPuffer = "HitGoo",
	queenClatterclaw = "HitShell",
	keeperThornhorn = "HitWood",
	keeperClatterclaw = "HitShell",
}

local function hitSoundFor(id: number): string
	local Renderer = controller("EntityRenderer")
	local typeId = if Renderer and Renderer.getTypeId then Renderer.getTypeId(id) else 0
	local key = Enemies.TypeIdToKey[typeId]
	return (key and HIT_SOUND[key]) or "HitCrystal"
end

local function onCombatEvents(packet: any)
	if typeof(packet) ~= "buffer" then
		return
	end
	local n = CombatEventCodec.decodeInto(packet, S.decodedEvents)
	local Renderer = controller("EntityRenderer")
	local root = heroRoot()
	for i = 1, n do
		local e = S.decodedEvents[i]
		if e.kind == Kind.Damage then
			if Renderer then
				Renderer.flash(e.id)
			end
			local pos = Renderer and Renderer.getPosition(e.id)
			local crit = CombatEventCodec.hasFlag(e.flags, CFlag.Crit)
			local mine = not CombatEventCodec.hasFlag(e.flags, CFlag.Ally)
			if pos then
				local height = if Renderer.getHeight then Renderer.getHeight(e.id) else nil
				local top = Vector3.new(pos.X, (height or pos.Y) + 0.8, pos.Z)
				if numbersAllowed(e.flags) and ClientState.isUnlocked("damageNumbers") then
					VFXController.damageNumberFor(e.id, top, e.amount, if crit then "crit" else "hit")
				end
				if mine then
					sound(hitSoundFor(e.id), pos)
				end
			end
			if crit and mine and Renderer and Renderer.hitStop then
				Renderer.hitStop(VFX.HitStopSeconds)
			end
		elseif e.kind == Kind.PlayerHit then
			if root and numbersMode() ~= "off" then
				VFXController.damageNumberFor(-1, root.Position + Vector3.new(0, 3.5, 0), e.amount, "taken")
			end
		elseif e.kind == Kind.Heal then
			if root and numbersMode() ~= "off" then
				VFXController.damageNumberFor(-1, root.Position + Vector3.new(0, 3.5, 0), e.amount, "heal")
			end
		elseif e.kind == Kind.PerfectDodge then
			if root then
				local p = root.Position
				ringBurst("ui", p.X, p.Z, p.Y - 2.5, 1, 6, C.CYAN, VFX.PerfectDodgeFlash * 2)
				heroFlash(C.CYAN, VFX.PerfectDodgeFlash)
			end
			sound("PerfectDodge", nil)
		end
	end
end

local function onOrbDropped(ev: { [string]: any })
	local id, x, z = ev.orbId, ev.x, ev.z
	if type(id) ~= "number" or type(x) ~= "number" or type(z) ~= "number" then
		return
	end
	local old = S.orbs[id]
	if old then
		give(S.ballPool, old.part)
	end
	local part = take(S.ballPool)
	part.Size = Vector3.new(K.ORB_SIZE, K.ORB_SIZE, K.ORB_SIZE)
	part.Color = C.MINT
	part.Transparency = 0
	part.CFrame = CFrame.new(x, 1.2, z)
	S.orbs[id] = { part = part, x = x, z = z, born = os.clock(), takenAt = 0, expired = false, fromPos = nil }
end

local function onOrbTaken(ev: { [string]: any })
	local orb = S.orbs[ev.orbId]
	if orb and orb.takenAt == 0 then
		orb.takenAt = os.clock()
		orb.fromPos = orb.part.Position
	end
end

local function onOrbExpired(ev: { [string]: any })
	local orb = S.orbs[ev.orbId]
	if orb and orb.takenAt == 0 then
		orb.takenAt = os.clock()
		orb.expired = true
	end
end

-- Battery Saver default (06 §5.3): on when the first minute averages under 28 FPS and the
-- player never chose. We cannot read device memory, so frame rate is the only signal.
-- [v3] A second window with the Saver on: still under MINIMAL_FPS drops to the Minimal tier (also
-- when the player turned the Saver on themselves: they asked for speed, Minimal only adds to it).
local function autoDetectBatterySaver()
	local frames, elapsed = 0, 0
	local conn: RBXScriptConnection? = nil
	conn = RunService.Heartbeat:Connect(function(dt)
		frames += 1
		elapsed += dt
		if elapsed >= K.FPS_SAMPLE_SECONDS then
			local fps = frames / elapsed
			frames, elapsed = 0, 0
			if S.batterySaver then
				if fps < K.MINIMAL_FPS then
					S.qualityTier = 2
				end
				if conn then
					conn:Disconnect() -- nothing lower to fall back to
				end
			elseif not S.batterySaverForced and fps < K.FPS_LOW then
				VFXController.setBatterySaver(true) -- then sample once more for the Minimal tier
			elseif conn then
				conn:Disconnect()
			end
		end
	end)
	trove:Add(function()
		if conn then
			conn:Disconnect()
		end
	end)
end

local function syncSettings()
	local s = settings()
	if s and type(s.batterySaver) == "boolean" then
		S.batterySaverForced = true
		if s.batterySaver ~= S.batterySaver then
			VFXController.setBatterySaver(s.batterySaver)
		end
	end
	-- [v3] Accessibility (05 §7).
	local preset = if s and type(s.colorBlind) == "string" then s.colorBlind else "off"
	if preset ~= S.colorBlindPreset then
		S.colorBlindPreset = preset
		applyColorBlind() -- new effects use the new colors; running ones finish in the old
	end
	S.reduceFlashes = s ~= nil and s.reduceFlashes == true
	S.allyVfx = if s and type(s.allyVfx) == "number" then math.clamp(s.allyVfx, 0, 1) else 1
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function clientFx(): Folder
	local existing = Workspace:FindFirstChild("ClientFx")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "ClientFx"
	f.Parent = Workspace
	return f
end

function VFXController.Init(reg: Types.Registry)
	S.registry = reg
	S.isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

	local f = Instance.new("Folder")
	f.Name = "VFX"
	f.Parent = clientFx()
	S.folder = f
	trove:Add(f)

	local anchor = Instance.new("Part")
	anchor.Name = "NumberAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.1, 0.1, 0.1)
	anchor.CFrame = CFrame.identity
	anchor.Parent = f
	S.numberAnchor = anchor

	local budget = if S.isMobile then Budgets.Particles.mobile else Budgets.Particles.desktop
	S.flatPool = Pool.new(function()
		return newPiece("Flat")
	end, parkPiece, budget)
	S.wedgePool = Pool.new(function()
		return newPiece("Wedge")
	end, parkPiece, 64)
	S.discPool = Pool.new(function()
		return newPiece("Disc")
	end, parkPiece, 48)
	S.ballPool = Pool.new(function()
		return newPiece("Ball")
	end, parkPiece, 48)
	S.numberPool = Pool.new(Num.newNumber, Num.resetNumber, Budgets.DamageNumbers.desktop)

	-- Warm up enough for a telegraph, a swing and a few numbers so the first fight never hitches.
	S.flatPool:Prewarm(96)
	S.wedgePool:Prewarm(K.FAN_SLICES * 4)
	S.discPool:Prewarm(8)
	S.numberPool:Prewarm(12)
end

function VFXController.Start()
	local remotes = Remotes.wait()
	trove:Connect(RunService.Heartbeat, onHeartbeat)
	trove:Connect(remotes.CombatEvents.OnClientEvent, onCombatEvents)

	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.Telegraph, startTelegraph))
	trove:Add(StateEvents.on(E.TelegraphEnd, function(ev)
		if type(ev.tid) == "number" then
			endTelegraph(ev.tid, ev.hit == true)
		end
	end))
	trove:Add(StateEvents.on(E.TimeScale, function(ev)
		if type(ev.scale) == "number" then
			S.timeScale = math.clamp(ev.scale, 0, 1)
		end
	end))
	trove:Add(StateEvents.on(E.OrbDropped, onOrbDropped))
	trove:Add(StateEvents.on(E.OrbTaken, onOrbTaken))
	trove:Add(StateEvents.on(E.OrbExpired, onOrbExpired))
	trove:Add(StateEvents.on(E.LevelUp, function()
		VFXController.levelUp()
	end))
	trove:Add(StateEvents.on(E.Dodged, function(ev)
		local charges = tonumber(ev.chargesLeft) or S.lastDodgeCharges
		if charges < S.lastDodgeCharges and os.clock() - S.lastLocalDodgeAt > K.DODGE_TRAIL_DEDUPE then
			local root = heroRoot()
			if root then
				local look = root.CFrame.LookVector
				playDodge(root.Position.X, root.Position.Z, look.X, look.Z)
			end
		end
		S.lastDodgeCharges = charges
	end))
	trove:Add(StateEvents.on(E.Died, function()
		clearCategory("own")
		local root = heroRoot()
		if root then
			shardBurst("ui", root.Position, 10, 0.6, 8, C.CYAN, C.WHITE, 0.7)
		end
	end))
	local function clearArea()
		-- Telegraphs, orbs, rings, beams and the trail belong to the area we just left.
		for tid in S.telegraphs do
			endTelegraph(tid, false)
		end
		for id, orb in S.orbs do
			S.orbs[id] = nil
			give(S.ballPool, orb.part)
		end
		for userId in S.reviveRings do
			removeReviveRing(userId)
		end
		for fromId in S.linkBeams do
			removeLinkBeam(fromId)
		end
		VFXController.clearTrail()
		-- [v3]
		Tides.clearTides()
		TidePools.clearPools()
		table.clear(S.pendingPops)
		Speed.releaseSpeedLines()
		setShieldShell(false)
		table.clear(S.lootSpots)
	end
	trove:Add(StateEvents.on(E.Teleport, function()
		S.timeScale = 1 -- per-room on the server: a slowed room we leave may never send its reset
		clearArea()
	end))

	-- [v2]
	trove:Add(StateEvents.on(E.ReviveRing, onReviveRing))
	trove:Add(StateEvents.on(E.Revived, function(ev)
		local userId = tonumber(ev.userId)
		if userId then
			local ring = S.reviveRings[userId]
			if ring then
				ringBurst("ui", ring.x, ring.z, K.Y_OWN, 1, Combat.Respawn.reviveRadius * 1.8, C.MINT, 0.5)
			end
			removeReviveRing(userId)
		end
	end))
	trove:Add(StateEvents.on(E.Respawned, function()
		removeReviveRing(localPlayer.UserId)
	end))
	trove:Add(StateEvents.on(E.LinkBeam, onLinkBeam))
	trove:Add(StateEvents.on(E.GoldenTrail, function(ev)
		-- Runs only: the prologue keeps TutorialController's own trail (ARCHITECTURE §6.4).
		local points = ev.points
		if type(points) ~= "table" or #points < 2 or ClientState.zone() == nil then
			VFXController.clearTrail()
		else
			VFXController.showTrail(points)
		end
	end))
	trove:Add(StateEvents.on(E.ZoneEnd, function()
		VFXController.clearTrail()
	end))
	trove:Add(StateEvents.on(E.PortalsOpen, onPortalsOpen))
	trove:Add(StateEvents.on(E.LegendaryFound, function(ev)
		-- Yours: the full moment. A party member's: HUDController shows the toast (§3.4).
		if ev.userId == localPlayer.UserId then
			VFXController.legendaryMoment(if type(ev.name) == "string" then ev.name else "")
		end
	end))
	trove:Add(StateEvents.on(E.SummonSpawned, onSummonSpawned))
	trove:Add(StateEvents.on(E.SparksChanged, onSparksChanged))
	trove:Add(StateEvents.on(E.ItemUpgraded, onItemUpgraded))
	trove:Add(StateEvents.on(E.Dizzy, function(ev)
		local Renderer = controller("EntityRenderer")
		local pos = Renderer and type(ev.id) == "number" and Renderer.getPosition(ev.id)
		if pos then
			-- Crystal chips fly off the rock he crashed into.
			shardBurst("ui", pos, 10, 0.5, 9, Color.fromHex(Palette.PrismCrystal), C.WHITE, 0.6)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "room" and ClientState.inHub() then
			clearArea()
		end
	end))
	trove:Connect(localPlayer:GetAttributeChangedSignal(K.LIGHTING_ATTRIBUTE), syncLightingAttribute)
	syncLightingAttribute()

	trove:Add(ClientState.onChanged(function(what)
		if what == "profile" or what == "settings" then
			syncSettings()
		end
		if what == "profile" or what == "gear" or what == "hero" or what == "sparks" then
			S.hooksCache = nil -- Comet Boots / Shellheart may have come or gone
		end
	end))
	syncSettings()
	autoDetectBatterySaver()

	-- [v3] ------------------------------------------------------------------------------------
	for _, player in Players:GetPlayers() do
		table.insert(S.playerList, player)
	end
	trove:Connect(Players.PlayerAdded, function(player: Player)
		table.insert(S.playerList, player)
	end)
	trove:Connect(Players.PlayerRemoving, function(player: Player)
		local i = table.find(S.playerList, player)
		if i then
			table.remove(S.playerList, i)
		end
		releaseLantern(player)
	end)
	for _, inst in CollectionService:GetTagged(Protocol.Tag.TidePool) do
		if inst:IsA("BasePart") then
			S.tidePools[inst] = true
		end
	end
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.TidePool), function(inst: Instance)
		if inst:IsA("BasePart") then
			S.tidePools[inst] = true
		end
	end)
	trove:Connect(CollectionService:GetInstanceRemovedSignal(Protocol.Tag.TidePool), function(inst: Instance)
		if inst:IsA("BasePart") then
			S.tidePools[inst] = nil
			TidePools.releasePoolView(inst)
		end
	end)
	trove:Add(StateEvents.on(E.Health, function(ev)
		-- Shellheart Plate: the shell shows while the hero carries a shield.
		setShieldShell((tonumber(ev.shield) or 0) > 0)
	end))
	trove:Add(StateEvents.on(E.Died, function()
		setShieldShell(false)
	end))
	trove:Add(StateEvents.on(E.Lantern, function(ev)
		if ev.on == true then
			local p = heroRootPos()
			if p then
				ringBurst("ui", p.X, p.Z, p.Y - 2.6, 0.5, 6, C.LANTERN_GOLD, 0.7)
				shardBurst("ui", p + Vector3.new(0, 1.5, 0), 8, 0.35, 6, C.LANTERN_GOLD, C.WHITE, 0.6)
			end
		end
	end))
	trove:Add(StateEvents.on(E.LootDropped, LootFx.onLootDropped))
	trove:Add(StateEvents.on(E.LootPicked, LootFx.onLootGone))
	trove:Add(StateEvents.on(E.LootExpired, LootFx.onLootGone))
	trove:Add(StateEvents.on(E.LootSweep, LootFx.onLootSweep))
	trove:Add(StateEvents.on(E.EntityDied, function(ev)
		local x, z = tonumber(ev.x), tonumber(ev.z)
		if x and z then
			onPopcornDeath(x, z)
		end
	end))
	trove:Add(StateEvents.on(E.EndingScene, EndingFx.onEndingScene))
	trove:Add(StateEvents.on(E.Twist, function(ev)
		if type(ev.twistId) == "string" then
			-- The Twist banner moment: a ring pulse under the hero in the climb's violet.
			local p = heroRootPos()
			if p then
				ringBurst("ui", p.X, p.Z, p.Y - 2.6, 1, 8, C.VIOLET, 0.8)
			end
		end
	end))

	trove:Add(function()
		for tid in S.telegraphs do
			endTelegraph(tid, false)
		end
		for i = #S.effects, 1, -1 do
			freeEffect(S.effects[i])
		end
		table.clear(S.effects)
		for id in S.beams do
			VFXController.clearLootBeam(id)
		end
		for userId in S.reviveRings do
			removeReviveRing(userId)
		end
		for fromId in S.linkBeams do
			removeLinkBeam(fromId)
		end
		VFXController.clearTrail()
		Tides.clearTides()
		TidePools.clearPools()
		Speed.releaseSpeedLines()
		setShieldShell(false)
		for player in S.lanternViews do
			releaseLantern(player)
		end
		applyLightingSaver(false)
		S.flatPool:Destroy()
		S.wedgePool:Destroy()
		S.discPool:Destroy()
		S.ballPool:Destroy()
	end)
end

function VFXController.Destroy()
	trove:Clean()
end

return VFXController
