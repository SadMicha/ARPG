--!strict
-- Client-only visuals (06 §7, 01 §7-§8, ARCHITECTURE §6.4): own skill shapes in Player Cyan /
-- Skill White, red grow-fill telegraphs, damage numbers, death bursts, loot beams, health orbs and
-- level-up flair. Everything is built from pooled flat Neon parts (no external assets yet) and
-- animated by one Heartbeat loop, so a busy fight allocates almost nothing after warm-up.
-- Telegraphs are never dropped; everything else respects the particle budget (06 §7.3).

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
local Heroes = require(Shared.Config.Heroes)
local Color = require(Shared.Util.Color)
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)

-- Local constants (visual tuning, not design numbers; listed as gaps).
local FAR = CFrame.new(0, -5000, 0)
local PIECE_THICKNESS = 0.06
local Y_OWN = 0.03 -- own ground VFX sit below telegraphs (06 §7.2: telegraphs draw on top)
local Y_TELE_FILL = VFX.Telegraph.heightAboveFloor
local Y_TELE_EDGE = VFX.Telegraph.heightAboveFloor + 0.02
local RING_SEGMENTS = 24
local SMALL_RING_SEGMENTS = 16
local FAN_SLICES = 8
local EDGE_WIDTH = 0.35
local ARC_LIFE = 0.18
local IMPACT_LIFE = 0.3
local DODGE_TRAIL_LIFE = 0.3
local NUMBER_RISE = 3 -- studs over the float time
local NUMBER_TEXT = 26
local ORB_SIZE = 1.2
local ORB_FLY = 0.2
local BEAM_WIDTH = 0.45
local LEVEL_UP_LIFE = 0.9
local FPS_SAMPLE_SECONDS = VFX.BatterySaver.sampleSeconds -- auto-detect window (06 §5.3)
local FPS_LOW = VFX.BatterySaver.fpsLow
local DODGE_TRAIL_DEDUPE = 0.5 -- a Dodged event right after a local dodge needs no second trail
local MAX_TELEGRAPHS = 64

local Kind = Protocol.CombatEventKind
local CFlag = Protocol.CombatFlag

local VFXController = {}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer
local rng = Random.new()

local CYAN = Color.fromHex(Palette.PlayerCyan)
local WHITE = Color.fromHex(Palette.SkillWhite)
local RED = Color.fromHex(Palette.DangerRed)
local MINT = Color.fromHex(Palette.MintGreen)
local INK = Color.fromHex(Palette.Ink)
local MAGENTA = Color.fromHex(Palette.WeakSpotMagenta)
local ENEMY_BODY = Color.fromHex(Palette.SunfallCove.EnemyBody)

local folder: Folder
local numberAnchor: Part
local isMobile = false
local batterySaver = false
local batterySaverForced = false -- the player chose explicitly; auto-detect must not override
local timeScale = 1
local lastLocalDodgeAt = -math.huge
local lastDodgeCharges = Skills.Dodge.charges

---------------------------------------------------------------------------------------------
-- Piece pools

local livePieces = 0
local liveShards = 0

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
	part.CFrame = FAR
	part.Parent = folder
	return part
end

local function parkPiece(part: BasePart)
	part.Transparency = 1
	part.CFrame = FAR
	part.Material = Enum.Material.Neon -- a few effects (the anvil) borrow pieces as plastic
end

local flatPool: Pool.Pool<BasePart>
local wedgePool: Pool.Pool<BasePart>
local discPool: Pool.Pool<BasePart>
local ballPool: Pool.Pool<BasePart>

local function particleBudget(): number
	local base = if isMobile then Budgets.Particles.mobile else Budgets.Particles.desktop
	return if batterySaver then base * VFX.BatterySaver.particleMult else base
end

local function shardBudget(): number
	local base = if isMobile then Budgets.DeathBurstPool.mobile else Budgets.DeathBurstPool.desktop
	return if batterySaver then base * VFX.BatterySaver.particleMult else base
end

-- Drop order (06 §7.3): ally skills, enemy deaths, loot beams, own skills; telegraphs never.
local DROP_RANK = { ally = 1, death = 2, loot = 3, own = 4, telegraph = 5, ui = 5 }

local function canSpend(category: string, count: number): boolean
	if category == "telegraph" or category == "ui" then
		return true
	end
	local budget = particleBudget()
	local rank = DROP_RANK[category] or 4
	-- Lower-ranked categories get a smaller share so higher ones still fit when we are busy.
	local share = budget * (0.55 + 0.1 * rank)
	return livePieces + count <= share
end

local function take(pool: Pool.Pool<BasePart>): BasePart
	livePieces += 1
	return pool:Get()
end

local function give(pool: Pool.Pool<BasePart>, part: BasePart)
	livePieces -= 1
	pool:Release(part)
end

---------------------------------------------------------------------------------------------
-- Shape placement (all on the XZ plane; Shapes2D yaw convention)

-- Flat bar from (ax, az) to (bx, bz).
local function placeBar(part: BasePart, ax: number, az: number, bx: number, bz: number, y: number, width: number)
	local dx, dz = bx - ax, bz - az
	local len = math.sqrt(dx * dx + dz * dz)
	if len < 1e-3 then
		part.Size = Vector3.new(width, PIECE_THICKNESS, width)
		part.CFrame = CFrame.new(ax, y, az)
		return
	end
	local mid = Vector3.new((ax + bx) / 2, y, (az + bz) / 2)
	part.Size = Vector3.new(width, PIECE_THICKNESS, len)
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
	wA.Size = Vector3.new(PIECE_THICKNESS, w, L)
	wA.CFrame = CFrame.fromMatrix(centerA, p:Cross(u), p, u)
	local q = -p
	local centerB = apex + u * (L / 2) + q * (w / 2)
	wB.Size = Vector3.new(PIECE_THICKNESS, w, L)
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
	part.Size = Vector3.new(PIECE_THICKNESS, d, d)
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

local effects: { Effect } = {}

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
	liveShards -= fx.shards
	fx.shards = 0
end

local function start(fx: Effect)
	table.insert(effects, fx)
	fx.update(fx, 0, 0)
end

local function clearCategory(category: string)
	for i = #effects, 1, -1 do
		local fx = effects[i]
		if fx.category == category then
			table.remove(effects, i)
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
	return registry and registry.Controllers[name]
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
	life: number
)
	if not canSpend(category, SMALL_RING_SEGMENTS) then
		return
	end
	local fx = newEffect(category, life, function(e, t)
		local r = r0 + (r1 - r0) * (1 - (1 - t) * (1 - t))
		placeRing(e.pieces, 1, SMALL_RING_SEGMENTS, x, z, y, r, EDGE_WIDTH)
		setTransparency(e.pieces, t)
	end)
	addPieces(fx, flatPool, SMALL_RING_SEGMENTS)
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
	addPieces(fx, discPool, 1)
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
		count = math.min(count, math.floor(shardBudget()) - liveShards)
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
	addPieces(fx, flatPool, count)
	fx.shards = if category == "death" then count else 0
	liveShards += fx.shards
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

local function skillFor(slotKey: string): any
	local profile = ClientState.get()
	local heroId = if profile then profile.activeHero else Heroes.Starting
	local hero = (Heroes :: any)[heroId] or (Heroes :: any)[Heroes.Starting]
	local id = hero and hero.skills and hero.skills[slotKey]
	return if id then (Skills :: any)[id] else nil
end

local function playArc(skill: any, x: number, z: number, dirX: number, dirZ: number)
	local range = skill.range or 8
	local half = math.rad(skill.halfAngleDeg or 60)
	local edgeN = 10
	if not canSpend("own", FAN_SLICES * 2 + edgeN) then
		return
	end
	local fx = newEffect("own", ARC_LIFE, function(e, t)
		-- The swing sweeps out quickly, then fades.
		local reach = range * math.min(1, 0.6 + t * 1.6)
		placeFan(e.pieces, 1, FAN_SLICES, x, z, dirX, dirZ, reach, half, Y_OWN)
		placeArc(e.pieces, FAN_SLICES * 2 + 1, edgeN, x, z, dirX, dirZ, reach, half, Y_OWN + 0.01, EDGE_WIDTH)
		colorAll(e.pieces, 1, FAN_SLICES * 2, CYAN, 0.45 + 0.55 * t)
		colorAll(e.pieces, FAN_SLICES * 2 + 1, #e.pieces, WHITE, t)
	end)
	addPieces(fx, wedgePool, FAN_SLICES * 2)
	addPieces(fx, flatPool, edgeN)
	start(fx)
end

local function impact(skill: any, x: number, z: number)
	local r = skill.radius or 5
	discFlash("own", x, z, Y_OWN, r * 0.3, r, WHITE, 0.2, IMPACT_LIFE)
	ringBurst("own", x, z, Y_OWN + 0.01, r * 0.8, r * 1.25, CYAN, IMPACT_LIFE)
	shardBurst("own", Vector3.new(x, 0.6, z), 8, 0.6, 10, CYAN, WHITE, 0.45)
	if skill.shake then
		shake(skill.shake)
	end
	sound(skill.id .. "Impact", Vector3.new(x, 1, z))
end

local function playCircle(skill: any, x: number, z: number)
	local r = skill.radius or 5
	local delay = skill.delay or 0.4
	local anvil = skill.id == "AnvilDrop"
	local count = SMALL_RING_SEGMENTS + (if anvil then 2 else 0)
	if not canSpend("own", count) then
		impact(skill, x, z)
		return
	end
	local fx = newEffect("own", delay, function(e, t)
		placeRing(e.pieces, 1, SMALL_RING_SEGMENTS, x, z, Y_OWN, r, EDGE_WIDTH)
		colorAll(e.pieces, 1, SMALL_RING_SEGMENTS, CYAN, 0.15)
		if anvil then
			-- A chunky anvil falls in with ease-in so it lands with weight.
			local h = 22 * (1 - t * t)
			local body, top = e.pieces[SMALL_RING_SEGMENTS + 1], e.pieces[SMALL_RING_SEGMENTS + 2]
			body.Size = Vector3.new(2.6, 1.6, 3.6)
			body.CFrame = CFrame.new(x, h + 0.8, z)
			top.Size = Vector3.new(3.2, 0.7, 4.6)
			top.CFrame = CFrame.new(x, h + 1.95, z)
		end
	end)
	addPieces(fx, flatPool, count)
	if anvil then
		local body, top = fx.pieces[SMALL_RING_SEGMENTS + 1], fx.pieces[SMALL_RING_SEGMENTS + 2]
		body.Material = Enum.Material.SmoothPlastic
		top.Material = Enum.Material.SmoothPlastic
		body.Color, body.Transparency = INK, 0
		top.Color, top.Transparency = Color.fromHex(Palette.Disabled), 0
	end
	fx.onDone = function()
		impact(skill, x, z)
	end
	start(fx)
end

local function playAura(skill: any)
	local r = skill.radius or 7
	local spokes = 3
	local count = SMALL_RING_SEGMENTS + spokes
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
		placeRing(e.pieces, 1, SMALL_RING_SEGMENTS, p.X, p.Z, Y_OWN, r, EDGE_WIDTH)
		colorAll(e.pieces, 1, SMALL_RING_SEGMENTS, CYAN, 0.1 + 0.9 * fade)
		local spin = t * life * 14
		for i = 1, spokes do
			local a = spin + i * (2 * math.pi / spokes)
			local part = e.pieces[SMALL_RING_SEGMENTS + i]
			placeBar(part, p.X, p.Z, p.X + math.cos(a) * r, p.Z + math.sin(a) * r, Y_OWN + 0.01, 0.6)
			part.Color = WHITE
			part.Transparency = 0.25 + 0.75 * fade
		end
	end)
	addPieces(fx, flatPool, count)
	start(fx)
	if skill.shake then
		shake(skill.shake)
	end
end

local function playDodge(x: number, z: number, dirX: number, dirZ: number)
	lastLocalDodgeAt = os.clock()
	local dist = Skills.Dodge.distance
	local ex, ez = x + dirX * dist, z + dirZ * dist
	if not canSpend("own", 3) then
		return
	end
	local fx = newEffect("own", DODGE_TRAIL_LIFE, function(e, t)
		e.pieces[1].Transparency = 0.3 + 0.7 * t
		e.pieces[2].Transparency = 0.55 + 0.45 * t
		e.pieces[3].Transparency = 0.6 + 0.4 * t
	end)
	addPieces(fx, flatPool, 3)
	placeBar(fx.pieces[1], x, z, ex, ez, Y_OWN, 1.4)
	fx.pieces[1].Color = CYAN
	local look = CFrame.lookAt(Vector3.zero, Vector3.new(dirX, 0, dirZ))
	fx.pieces[2].Size = Vector3.new(2, 4.5, 1)
	fx.pieces[2].CFrame = CFrame.new(x, 2.5, z) * look.Rotation
	fx.pieces[2].Color = CYAN
	fx.pieces[3].Size = Vector3.new(2, 4.5, 1)
	fx.pieces[3].CFrame = CFrame.new(x + dirX * dist * 0.5, 2.5, z + dirZ * dist * 0.5) * look.Rotation
	fx.pieces[3].Color = CYAN
	start(fx)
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
}

local telegraphs: { [number]: Telegraph } = {}
local telegraphCount = 0
local Shape = Protocol.TelegraphShape
local FILL_T = 1 - VFX.Telegraph.fillAlpha
local EDGE_T = 1 - VFX.Telegraph.edgeAlpha
local ARC_EDGE_SEGMENTS = 12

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
			FAN_SLICES,
			tg.x,
			tg.z,
			tg.dirX,
			tg.dirZ,
			math.max(tg.radius * p, 0.05),
			tg.half,
			Y_TELE_FILL
		)
		local e = FAN_SLICES * 2 + 1
		placeArc(
			fx.pieces,
			e,
			ARC_EDGE_SEGMENTS,
			tg.x,
			tg.z,
			tg.dirX,
			tg.dirZ,
			tg.radius,
			tg.half,
			Y_TELE_EDGE,
			EDGE_WIDTH
		)
		local base = math.atan2(tg.dirZ, tg.dirX)
		for side = 0, 1 do
			local a = base + (if side == 0 then -tg.half else tg.half)
			placeBar(
				fx.pieces[e + ARC_EDGE_SEGMENTS + side],
				tg.x,
				tg.z,
				tg.x + math.cos(a) * tg.radius,
				tg.z + math.sin(a) * tg.radius,
				Y_TELE_EDGE,
				EDGE_WIDTH
			)
		end
	elseif tg.shape == Shape.Line then
		local len, w = tg.length, tg.width
		local px, pz = -tg.dirZ, tg.dirX
		local fill = fx.pieces[1]
		local fl = math.max(len * p, 0.05)
		local mid = Vector3.new(tg.x + tg.dirX * fl / 2, Y_TELE_FILL, tg.z + tg.dirZ * fl / 2)
		fill.Size = Vector3.new(w * 2, PIECE_THICKNESS, fl)
		fill.CFrame = CFrame.lookAt(mid, mid + Vector3.new(tg.dirX, 0, tg.dirZ))
		local ex, ez = tg.x + tg.dirX * len, tg.z + tg.dirZ * len
		placeBar(fx.pieces[2], tg.x + px * w, tg.z + pz * w, ex + px * w, ez + pz * w, Y_TELE_EDGE, EDGE_WIDTH)
		placeBar(fx.pieces[3], tg.x - px * w, tg.z - pz * w, ex - px * w, ez - pz * w, Y_TELE_EDGE, EDGE_WIDTH)
		placeBar(fx.pieces[4], tg.x + px * w, tg.z + pz * w, tg.x - px * w, tg.z - pz * w, Y_TELE_EDGE, EDGE_WIDTH)
		placeBar(fx.pieces[5], ex + px * w, ez + pz * w, ex - px * w, ez - pz * w, Y_TELE_EDGE, EDGE_WIDTH)
	else
		placeDisc(fx.pieces[1], tg.x, tg.z, Y_TELE_FILL, math.max(tg.radius * p, 0.05))
		placeRing(fx.pieces, 2, RING_SEGMENTS, tg.x, tg.z, Y_TELE_EDGE, tg.radius, EDGE_WIDTH)
	end
end

local function updateTelegraph(tg: Telegraph, dt: number)
	local simDt = dt * timeScale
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
end

local function endTelegraph(tid: number, hit: boolean)
	local tg = telegraphs[tid]
	if tg == nil then
		return
	end
	telegraphs[tid] = nil
	telegraphCount -= 1
	local idx = table.find(effects, tg.fx)
	if idx then
		table.remove(effects, idx)
	end
	freeEffect(tg.fx)
	if hit then
		-- A short red pop tells the player "that one landed".
		local r = if tg.shape == Shape.Circle then tg.radius else math.max(2, tg.radius * 0.5)
		discFlash("telegraph", tg.x, tg.z, Y_TELE_FILL, r, r * 1.1, RED, 0.3, 0.15)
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
	if telegraphs[tid] then
		endTelegraph(tid, false)
	end
	if telegraphCount >= MAX_TELEGRAPHS then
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
	}
	-- Duration of the visual is open-ended: TelegraphEnd closes it (time scale can pause it).
	local fx = newEffect("telegraph", math.huge, function(_e, _t, dt)
		updateTelegraph(tg, dt)
	end)
	tg.fx = fx
	if shape == Shape.Cone then
		addPieces(fx, wedgePool, FAN_SLICES * 2)
		addPieces(fx, flatPool, ARC_EDGE_SEGMENTS + 2)
		colorAll(fx.pieces, 1, FAN_SLICES * 2, RED, FILL_T)
		colorAll(fx.pieces, FAN_SLICES * 2 + 1, #fx.pieces, RED, EDGE_T)
	elseif shape == Shape.Line then
		addPieces(fx, flatPool, 5)
		colorAll(fx.pieces, 1, 1, RED, FILL_T)
		colorAll(fx.pieces, 2, 5, RED, EDGE_T)
	else
		tg.shape = Shape.Circle
		addPieces(fx, discPool, 1)
		addPieces(fx, flatPool, RING_SEGMENTS)
		colorAll(fx.pieces, 1, 1, RED, FILL_T)
		colorAll(fx.pieces, 2, #fx.pieces, RED, EDGE_T)
	end
	telegraphs[tid] = tg
	telegraphCount += 1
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

local numberPool: Pool.Pool<NumberEntry>
local activeNumbers: { NumberEntry } = {}

local function numberCap(): number
	if batterySaver then
		return Budgets.DamageNumbers.batterySaver
	end
	return if isMobile then Budgets.DamageNumbers.mobile else Budgets.DamageNumbers.desktop
end

local function newNumber(): NumberEntry
	local attach = Instance.new("Attachment")
	attach.Parent = numberAnchor
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(140, 60)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Adornee = attach
	gui.Parent = numberAnchor
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextSize = NUMBER_TEXT
	label.TextStrokeColor3 = INK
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

local function resetNumber(entry: NumberEntry)
	entry.gui.Enabled = false
end

local function numberText(entry: NumberEntry): string
	local text = Damage.formatShort(entry.amount)
	if entry.kind == "heal" then
		return "+" .. text
	elseif entry.crit then
		return text .. "!"
	end
	return text
end

local function styleNumber(entry: NumberEntry)
	local label = entry.label
	if entry.kind == "taken" then
		label.TextColor3 = RED
		label.TextSize = NUMBER_TEXT * 0.85
	elseif entry.kind == "heal" then
		label.TextColor3 = MINT
		label.TextSize = NUMBER_TEXT
	else
		label.TextColor3 = WHITE
		label.TextSize = if entry.crit then NUMBER_TEXT * UI.DamageNumbers.critScale else NUMBER_TEXT
	end
	label.Text = numberText(entry)
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0
	label.Rotation = 0
end

local function releaseNumberAt(i: number)
	local entry = activeNumbers[i]
	table.remove(activeNumbers, i)
	numberPool:Release(entry)
end

local function updateNumbers(now: number)
	local float = UI.DamageNumbers.floatSeconds
	local i = 1
	while i <= #activeNumbers do
		local entry = activeNumbers[i]
		local t = (now - entry.born) / float
		if t >= 1 then
			releaseNumberAt(i)
		else
			entry.gui.StudsOffsetWorldSpace = Vector3.new(0, NUMBER_RISE * t, 0)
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
local orbs: { [number]: Orb } = {}

type Beam = { pieces: { BasePart }, pools: { Pool.Pool<BasePart> }, rarity: number, x: number, z: number, born: number }
local beams: { [number]: Beam } = {}

local function freeBeam(beam: Beam)
	for i, part in beam.pieces do
		give(beam.pools[i], part)
	end
	table.clear(beam.pieces)
end

local function updateOrbsAndBeams(now: number)
	local root = heroRoot()
	for id, orb in orbs do
		if orb.takenAt > 0 and orb.expired then
			local t = (now - orb.takenAt) / ORB_FLY
			if t >= 1 then
				orbs[id] = nil
				give(ballPool, orb.part)
			else
				orb.part.Transparency = t
			end
		elseif orb.takenAt > 0 then
			local t = (now - orb.takenAt) / ORB_FLY
			if t >= 1 or root == nil then
				orbs[id] = nil
				give(ballPool, orb.part)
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
	for _, beam in beams do
		if beam.rarity >= Protocol.Rarity.Rare then
			-- Sparkles orbit the beam base (Rare: 4 sparkles, 06 §7.4).
			local spin = (now - beam.born) * 2
			for i = 2, #beam.pieces do
				local part = beam.pieces[i]
				if beam.pools[i] == ballPool then
					local a = spin + i * (math.pi / 2)
					local h = 1 + ((now - beam.born) * 1.5 + i * 0.7) % 4
					part.CFrame = CFrame.new(beam.x + math.cos(a) * 1.1, h, beam.z + math.sin(a) * 1.1)
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Main loop

local function onHeartbeat(dt: number)
	local now = os.clock()
	local i = 1
	while i <= #effects do
		local fx = effects[i]
		local t = (now - fx.born) / fx.life
		if t >= 1 then
			table.remove(effects, i)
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
	updateNumbers(now)
	updateOrbsAndBeams(now)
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

local storedLighting: { [Instance]: boolean } = {}

local function applyLightingSaver(on: boolean)
	for _, inst in Lighting:GetChildren() do
		local isBloom = inst:IsA("BloomEffect") and not VFX.BatterySaver.bloom
		local isRays = inst:IsA("SunRaysEffect") and not VFX.BatterySaver.sunRays
		if isBloom or isRays then
			local effect = inst :: PostEffect
			if on then
				if storedLighting[effect] == nil then
					storedLighting[effect] = effect.Enabled
				end
				effect.Enabled = false
			elseif storedLighting[effect] ~= nil then
				effect.Enabled = storedLighting[effect]
				storedLighting[effect] = nil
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
		playCircle(skill, x, z)
	elseif skill.shape == "aura" then
		playAura(skill)
	elseif skill.shape == "line" then
		local len = skill.range or 10
		ringBurst("own", x, z, Y_OWN, 0.5, 2, CYAN, 0.2)
		discFlash("own", x + dirX * len, z + dirZ * len, Y_OWN, 0.5, 2, WHITE, 0.2, 0.2)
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
		for _, entry in activeNumbers do
			if entry.key == key and entry.kind == family and now - entry.lastAt <= UI.DamageNumbers.mergeWindow then
				entry.amount += amount
				entry.crit = entry.crit or crit
				entry.born = now
				entry.lastAt = now
				entry.attach.WorldPosition = position
				styleNumber(entry)
				return
			end
		end
	end
	while #activeNumbers >= numberCap() do
		releaseNumberAt(1) -- the oldest number makes room
	end
	local entry = numberPool:Get()
	entry.key = key
	entry.kind = family
	entry.amount = amount
	entry.crit = crit
	entry.born = now
	entry.lastAt = now
	entry.attach.WorldPosition = position
	entry.gui.StudsOffsetWorldSpace = Vector3.zero
	styleNumber(entry)
	entry.gui.Enabled = true
	table.insert(activeNumbers, entry)
end

function VFXController.deathBurst(position: Vector3, scale: number)
	local s = math.max(scale, 0.5)
	local min, max = VFX.DeathBurst.shardsMin, VFX.DeathBurst.shardsMax
	local count = math.clamp(min + (max - min) * (s - 1) / 4, min, max)
	if batterySaver then
		count *= VFX.BatterySaver.particleMult
	end
	shardBurst("death", position, count, 0.5 + 0.25 * s, 6 + s, MAGENTA, ENEMY_BODY, VFX.DeathBurst.seconds)
	ringBurst("death", position.X, position.Z, Y_OWN, s * 0.5, s * 1.8, WHITE, VFX.DeathBurst.seconds * 0.6)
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
	local hex = if legendary then Palette.LegendarySkyBeam else Palette.Rarity[rarity]
	local color = Color.fromHex(hex or Palette.Rarity[1])
	local core = take(discPool)
	core.Size =
		Vector3.new(height, BEAM_WIDTH * (if legendary then 2 else 1), BEAM_WIDTH * (if legendary then 2 else 1))
	core.CFrame = CFrame.new(position.X, height / 2, position.Z) * CFrame.Angles(0, 0, math.pi / 2)
	core.Color = color
	core.Transparency = 0.25
	table.insert(beam.pieces, core)
	table.insert(beam.pools, discPool)
	for _ = 1, sparkles do
		local spark = take(ballPool)
		spark.Size = Vector3.new(0.35, 0.35, 0.35)
		spark.Color = Color.fromHex(Palette.Rarity[rarity] or Palette.Gold)
		spark.Transparency = 0
		table.insert(beam.pieces, spark)
		table.insert(beam.pools, ballPool)
	end
	beams[itemId] = beam
	if legendary then
		local amber = Color.fromHex(Palette.Rarity[Protocol.Rarity.Legendary])
		ringBurst("loot", position.X, position.Z, Y_OWN, 1, 8, amber, 0.6)
		shardBurst("loot", position + Vector3.new(0, 1, 0), 6, 0.4, 6, amber, WHITE, 0.6)
		local Renderer = controller("EntityRenderer")
		if Renderer and Renderer.hitStop then
			Renderer.hitStop(VFX.LegendarySlowMo) -- the 0.3 s "moment" (06 §7.4), local only
		end
	end
end

function VFXController.clearLootBeam(itemId: number)
	local beam = beams[itemId]
	if beam then
		beams[itemId] = nil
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
		local fx = newEffect("ui", LEVEL_UP_LIFE, function(e, t)
			local tt = math.clamp(t * 1.3 - k * 0.15, 0, 1)
			local r = 2 + tt * 3
			placeRing(e.pieces, 1, SMALL_RING_SEGMENTS, p.X, p.Z, floorY + 0.2 + tt * 6, r, EDGE_WIDTH)
			setTransparency(e.pieces, if tt <= 0 then 1 else tt)
		end)
		addPieces(fx, flatPool, SMALL_RING_SEGMENTS)
		colorAll(fx.pieces, 1, #fx.pieces, if k == 1 then WHITE else CYAN, 1)
		start(fx)
	end
	local column = newEffect("ui", LEVEL_UP_LIFE, function(e, t)
		local part = e.pieces[1]
		local h = 4 + t * 10
		part.Size = Vector3.new(h, 2.6, 2.6)
		part.CFrame = CFrame.new(p.X, floorY + h / 2, p.Z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Transparency = 0.4 + 0.6 * t
	end)
	addPieces(column, discPool, 1)
	column.pieces[1].Color = WHITE
	start(column)
end

function VFXController.setBatterySaver(on: boolean)
	batterySaver = on
	applyLightingSaver(on)
	while #activeNumbers > numberCap() do
		releaseNumberAt(1)
	end
end

function VFXController.isBatterySaver(): boolean
	return batterySaver
end

---------------------------------------------------------------------------------------------
-- Event handlers

local decodedEvents: { CombatEventCodec.Event } = {}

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

local function hitSoundFor(id: number): string
	local Renderer = controller("EntityRenderer")
	local typeId = if Renderer and Renderer.getTypeId then Renderer.getTypeId(id) else 0
	-- Crystal Crab and Old Crackshell are crystal; the Bristle Boar is a dull "thock".
	return if typeId == 2 then "HitWood" else "HitCrystal"
end

local function onCombatEvents(packet: any)
	if typeof(packet) ~= "buffer" then
		return
	end
	local n = CombatEventCodec.decodeInto(packet, decodedEvents)
	local Renderer = controller("EntityRenderer")
	local root = heroRoot()
	for i = 1, n do
		local e = decodedEvents[i]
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
				ringBurst("ui", p.X, p.Z, p.Y - 2.5, 1, 6, CYAN, VFX.PerfectDodgeFlash * 2)
				discFlash("ui", p.X, p.Z, p.Y - 2.6, 1, 4, CYAN, 0.3, VFX.PerfectDodgeFlash)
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
	local old = orbs[id]
	if old then
		give(ballPool, old.part)
	end
	local part = take(ballPool)
	part.Size = Vector3.new(ORB_SIZE, ORB_SIZE, ORB_SIZE)
	part.Color = MINT
	part.Transparency = 0
	part.CFrame = CFrame.new(x, 1.2, z)
	orbs[id] = { part = part, x = x, z = z, born = os.clock(), takenAt = 0, expired = false, fromPos = nil }
end

local function onOrbTaken(ev: { [string]: any })
	local orb = orbs[ev.orbId]
	if orb and orb.takenAt == 0 then
		orb.takenAt = os.clock()
		orb.fromPos = orb.part.Position
	end
end

local function onOrbExpired(ev: { [string]: any })
	local orb = orbs[ev.orbId]
	if orb and orb.takenAt == 0 then
		orb.takenAt = os.clock()
		orb.expired = true
	end
end

-- Battery Saver default (06 §5.3): on when the first minute averages under 28 FPS and the
-- player never chose. We cannot read device memory, so frame rate is the only signal.
local function autoDetectBatterySaver()
	local frames, elapsed = 0, 0
	local conn: RBXScriptConnection? = nil
	conn = RunService.Heartbeat:Connect(function(dt)
		frames += 1
		elapsed += dt
		if elapsed >= FPS_SAMPLE_SECONDS then
			if conn then
				conn:Disconnect()
			end
			if not batterySaverForced and frames / elapsed < FPS_LOW then
				VFXController.setBatterySaver(true)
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
		batterySaverForced = true
		if s.batterySaver ~= batterySaver then
			VFXController.setBatterySaver(s.batterySaver)
		end
	end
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
	registry = reg
	isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

	local f = Instance.new("Folder")
	f.Name = "VFX"
	f.Parent = clientFx()
	folder = f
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
	numberAnchor = anchor

	local budget = if isMobile then Budgets.Particles.mobile else Budgets.Particles.desktop
	flatPool = Pool.new(function()
		return newPiece("Flat")
	end, parkPiece, budget)
	wedgePool = Pool.new(function()
		return newPiece("Wedge")
	end, parkPiece, 64)
	discPool = Pool.new(function()
		return newPiece("Disc")
	end, parkPiece, 48)
	ballPool = Pool.new(function()
		return newPiece("Ball")
	end, parkPiece, 48)
	numberPool = Pool.new(newNumber, resetNumber, Budgets.DamageNumbers.desktop)

	-- Warm up enough for a telegraph, a swing and a few numbers so the first fight never hitches.
	flatPool:Prewarm(96)
	wedgePool:Prewarm(FAN_SLICES * 4)
	discPool:Prewarm(8)
	numberPool:Prewarm(12)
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
			timeScale = math.clamp(ev.scale, 0, 1)
		end
	end))
	trove:Add(StateEvents.on(E.OrbDropped, onOrbDropped))
	trove:Add(StateEvents.on(E.OrbTaken, onOrbTaken))
	trove:Add(StateEvents.on(E.OrbExpired, onOrbExpired))
	trove:Add(StateEvents.on(E.LevelUp, function()
		VFXController.levelUp()
	end))
	trove:Add(StateEvents.on(E.Dodged, function(ev)
		local charges = tonumber(ev.chargesLeft) or lastDodgeCharges
		if charges < lastDodgeCharges and os.clock() - lastLocalDodgeAt > DODGE_TRAIL_DEDUPE then
			local root = heroRoot()
			if root then
				local look = root.CFrame.LookVector
				playDodge(root.Position.X, root.Position.Z, look.X, look.Z)
			end
		end
		lastDodgeCharges = charges
	end))
	trove:Add(StateEvents.on(E.Died, function()
		clearCategory("own")
		local root = heroRoot()
		if root then
			shardBurst("ui", root.Position, 10, 0.6, 8, CYAN, WHITE, 0.7)
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		-- Telegraphs and orbs belong to the area we just left.
		for tid in telegraphs do
			endTelegraph(tid, false)
		end
		for id, orb in orbs do
			orbs[id] = nil
			give(ballPool, orb.part)
		end
	end))

	trove:Add(ClientState.onChanged(function(what)
		if what == "profile" then
			syncSettings()
		end
	end))
	syncSettings()
	autoDetectBatterySaver()

	trove:Add(function()
		for tid in telegraphs do
			endTelegraph(tid, false)
		end
		for i = #effects, 1, -1 do
			freeEffect(effects[i])
		end
		table.clear(effects)
		for id in beams do
			VFXController.clearLootBeam(id)
		end
		applyLightingSaver(false)
		flatPool:Destroy()
		wedgePool:Destroy()
		discPool:Destroy()
		ballPool:Destroy()
	end)
end

function VFXController.Destroy()
	trove:Clean()
end

return VFXController
