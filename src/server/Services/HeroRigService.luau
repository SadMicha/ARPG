--!strict
-- Placeholder custom heroes (DECISIONS A1, docs/tech/ARCHITECTURE.md §5.13). Each hero is built from
-- Parts as an R6-compatible rig (standard limb names + Motor6Ds), so the Humanoid, default movement
-- and any R6 animation work unchanged. Proportions per 06 §3.2 / §7.1:
--   Brann: about 3 heads tall, the widest silhouette of the cast, a big stone hammer on his back.
--   Mox [v2]: the smallest hero, big head with teal goggles, a backpack workshop (gears, chimney,
--             antenna) and a glowing teal wrench in hand (Palette.HeroAccent.mox).
--   Vela [v3]: the thinnest hero, a hood, a long cape tail and a folding star-crossbow held ready
--             (Palette.HeroAccent.vela pale star glints).
--
-- [v3] Placeholder cosmetics: ShopService sets PlayerAttr.Skin/Glow/Back/Follower (cosmetic ids);
-- each change recolors the limbs (skin), lights the weapon (glow), adds a back item or a little
-- follower orb (hub only), all from Config/Shop.Cosmetics[id].colorHex. The nameplate wears the
-- equipped nameplate's (or the Founder's) color. Respawning uses LoadCharacterAsync.
--
-- Brann goes to StarterPlayer.StarterCharacter (every player spawns as him); templates of both go
-- to ReplicatedStorage.HeroModels.<Name> (Bag, Hero station and Show-off viewports clone them).
-- [v2] The character follows the active hero: CharacterAdded swaps a wrong rig for the right one
-- in place, and ProgressionService.onHeroSwitched rebuilds the character at the same spot. A
-- swapped-in character carries the RigSwap attribute so ZoneService does not treat it as a respawn.
-- On each character we add the display-name plate, the Heroes collision group, the zone jump rule
-- and the worn weapon's look.

local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Heroes = require(Shared.Config.Heroes)
local Palette = require(Shared.Config.Palette)
local Items = require(Shared.Config.Items)
local Combat = require(Shared.Config.Combat)
local UIConfig = require(Shared.Config.UI)
local Shop = require(Shared.Config.Shop)
local Social = require(Shared.Config.Social)
local Protocol = require(Shared.Net.Protocol)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

-- Hero colors not in Config/Palette yet (reported as a contract gap).
local HEX_SKIN = "#E9B48A"
local HEX_BEARD = "#C8743A"
local HEX_TUNIC = "#4F7FA8"
local HEX_PANTS = "#5A4A3E"
local HEX_BOOTS = "#3E3346"
local HEX_BRASS = "#C8A46E"
local HEX_STONE = "#9C92B2"
local HEX_WOOD = "#8A5A3C"
local HEX_MALLET = "#B9825A"
local HEX_EYES = "#1B1F3B" -- Ink

local COLLISION_GROUP = "Heroes"
local HUB_JUMP_HEIGHT = 7.2 -- Roblox default; the hub allows jumping, zones do not (01 §3)
local NAMEPLATE_OFFSET = 2.4
local NAMEPLATE_MAX_DISTANCE = 120
local RIG_ATTRIBUTE = "HeroRig" -- marks characters built from our template (value = hero id)
local RIG_SWAP_ATTRIBUTE = "RigSwap" -- this character replaced one at the same spot (not a respawn)
local WEAPON_BASE_ATTRIBUTE = "WeaponBaseHex" -- the weapon head's color before rarity tint

-- Mox colors not in Config/Palette yet (reported as a contract gap).
local HEX_JUMPSUIT = "#E08A4A"
local HEX_APRON = "#B9825A"
local HEX_HAIR = "#7A3E2A"
local HEX_PACK = "#8A5A3C"
local HEX_METAL = "#A9B4C2"

-- Vela colors not in Config/Palette yet (reported as a contract gap); match her prologue statue.
local HEX_CLOAK = "#7A5BB0"
local HEX_LEGGINGS = "#5B4A7A"
local HEX_HAIR_VELA = "#3A2E4F"

-- [v3] Cosmetic placeholders.
local COSMETIC_ATTRIBUTE = "Cosmetic" -- parts added for a look (removed before re-dressing)
local BASE_COLOR_ATTRIBUTE = "BaseColor" -- a limb's color before a skin tint
local SKIN_TINT = 0.6
local SKIN_LIMBS = { "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }
local LOOK_ATTRS = { "Skin", "Glow", "Back", "Follower", "InHub", "Nameplate", "Founder" }

local HeroRigService = {}

local registry: Types.Registry
local templates: { [string]: Model } = {}
local jumpEnabled: { [Player]: boolean } = {}
local troves: { [Player]: Trove.Trove } = {}
local swapping: { [Player]: boolean } = {}

local function hex(h: string): Color3
	return Color.fromHex(h)
end

---------------------------------------------------------------------------------------------
-- Rig building. Sizes chosen so the legs stay 2 studs tall: R6 Humanoids derive the standing
-- height from the legs, so a standard leg length keeps hip height, stairs and camera normal.

local TORSO = Vector3.new(3, 2, 1.6)
local HEAD = Vector3.new(1.8, 1.8, 1.8)
local ARM = Vector3.new(1.2, 2, 1.2)
local LEG = Vector3.new(1.4, 2, 1.4)
local TORSO_Y = LEG.Y + TORSO.Y / 2 -- rig built standing on Y = 0

-- Standard R6 joint orientations (Motor6D axes). Only the positions differ from Roblox's rig.
local ROOT_ROT = CFrame.fromMatrix(Vector3.zero, Vector3.new(-1, 0, 0), Vector3.new(0, 0, 1), Vector3.new(0, 1, 0))
local RIGHT_ROT = CFrame.fromMatrix(Vector3.zero, Vector3.new(0, 0, -1), Vector3.new(0, 1, 0), Vector3.new(1, 0, 0))
local LEFT_ROT = CFrame.fromMatrix(Vector3.zero, Vector3.new(0, 0, 1), Vector3.new(0, 1, 0), Vector3.new(-1, 0, 0))

local function limb(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, collide: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = false
	p.CanCollide = collide
	p.CanTouch = true
	p.CanQuery = true
	p.Parent = model
	return p
end

-- Decoration welded to a limb: massless and non-colliding so it never changes how the hero moves.
local function deco(
	owner: BasePart,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = false
	p.Massless = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = math.max(size.X, size.Y, size.Z) >= 1
	if shape then
		p.Shape = shape
	end
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = owner
	weld.Part1 = p
	weld.Parent = p
	p.Parent = owner
	return p
end

local function wedgeDeco(owner: BasePart, name: string, size: Vector3, cf: CFrame, color: Color3): WedgePart
	local p = Instance.new("WedgePart")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = false
	p.Massless = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = owner
	weld.Part1 = p
	weld.Parent = p
	p.Parent = owner
	return p
end

local function motor(name: string, part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = c1
	m.Parent = part0
end

local function buildBrann(): Model
	local model = Instance.new("Model")
	model.Name = "Brann"
	model:SetAttribute(RIG_ATTRIBUTE, "brann")

	-- Model faces -Z (Roblox LookVector), built standing on Y = 0.
	local torsoCF = CFrame.new(0, TORSO_Y, 0)
	local root = limb(model, "HumanoidRootPart", TORSO, torsoCF, hex(HEX_TUNIC), false)
	root.Transparency = 1
	local torso = limb(model, "Torso", TORSO, torsoCF, hex(HEX_TUNIC), true)
	local headCF = torsoCF * CFrame.new(0, TORSO.Y / 2 + HEAD.Y / 2, 0)
	local head = limb(model, "Head", HEAD, headCF, hex(HEX_SKIN), true)
	local armX = TORSO.X / 2 + ARM.X / 2
	local rightArm = limb(model, "Right Arm", ARM, torsoCF * CFrame.new(armX, 0, 0), hex(HEX_SKIN), false)
	local leftArm = limb(model, "Left Arm", ARM, torsoCF * CFrame.new(-armX, 0, 0), hex(HEX_SKIN), false)
	local legX = TORSO.X / 2 - LEG.X / 2 - 0.05
	local legY = -TORSO.Y / 2 - LEG.Y / 2
	local rightLeg = limb(model, "Right Leg", LEG, torsoCF * CFrame.new(legX, legY, 0), hex(HEX_PANTS), false)
	local leftLeg = limb(model, "Left Leg", LEG, torsoCF * CFrame.new(-legX, legY, 0), hex(HEX_PANTS), false)

	-- Joints: same rotations as Roblox's R6 rig, pivots moved to the chunky sizes.
	motor("RootJoint", root, torso, ROOT_ROT, ROOT_ROT)
	motor("Neck", torso, head, CFrame.new(0, TORSO.Y / 2, 0) * ROOT_ROT, CFrame.new(0, -HEAD.Y / 2, 0) * ROOT_ROT)
	motor(
		"Right Shoulder",
		torso,
		rightArm,
		CFrame.new(TORSO.X / 2, 0.5, 0) * RIGHT_ROT,
		CFrame.new(-ARM.X / 2, 0.5, 0) * RIGHT_ROT
	)
	motor(
		"Left Shoulder",
		torso,
		leftArm,
		CFrame.new(-TORSO.X / 2, 0.5, 0) * LEFT_ROT,
		CFrame.new(ARM.X / 2, 0.5, 0) * LEFT_ROT
	)
	motor(
		"Right Hip",
		torso,
		rightLeg,
		CFrame.new(legX, -TORSO.Y / 2, 0) * RIGHT_ROT,
		CFrame.new(0, LEG.Y / 2, 0) * RIGHT_ROT
	)
	motor(
		"Left Hip",
		torso,
		leftLeg,
		CFrame.new(-legX, -TORSO.Y / 2, 0) * LEFT_ROT,
		CFrame.new(0, LEG.Y / 2, 0) * LEFT_ROT
	)

	-- Face: painted-style eyes (>= 0.4 studs so they survive the "0.5 stud" detail rule at zoom).
	local front = -HEAD.Z / 2 - 0.05
	for _, s in { -1, 1 } do
		deco(head, "Eye", Vector3.new(0.35, 0.45, 0.1), headCF * CFrame.new(s * 0.45, 0.15, front), hex(HEX_EYES))
	end
	-- The beard is Brann's triangle (06 §3.1: rounded rectangles + one bold triangle).
	wedgeDeco(
		head,
		"Beard",
		Vector3.new(1.9, 1.4, 0.7),
		headCF * CFrame.new(0, -0.9, front - 0.25) * CFrame.Angles(0, 0, math.pi),
		hex(HEX_BEARD)
	)
	deco(head, "Helmet", Vector3.new(2, 0.6, 2), headCF * CFrame.new(0, HEAD.Y / 2 + 0.2, 0), hex(HEX_BRASS))
	deco(head, "HelmetCrest", Vector3.new(0.5, 0.5, 1.8), headCF * CFrame.new(0, HEAD.Y / 2 + 0.7, 0), hex(HEX_BRASS))

	deco(
		torso,
		"Belt",
		Vector3.new(TORSO.X + 0.1, 0.5, TORSO.Z + 0.1),
		torsoCF * CFrame.new(0, -0.7, 0),
		hex(HEX_BRASS)
	)
	deco(torso, "Buckle", Vector3.new(0.6, 0.6, 0.2), torsoCF * CFrame.new(0, -0.7, -TORSO.Z / 2 - 0.1), hex(HEX_STONE))
	-- Pauldrons make the shoulders the widest part of the silhouette.
	local function dressArm(arm: BasePart, side: number)
		deco(
			arm,
			"Pauldron",
			Vector3.new(1.6, 0.7, 1.6),
			arm.CFrame * CFrame.new(side * 0.15, ARM.Y / 2 + 0.05, 0),
			hex(HEX_BRASS)
		)
		deco(arm, "Glove", Vector3.new(1.35, 0.6, 1.35), arm.CFrame * CFrame.new(0, -ARM.Y / 2 + 0.3, 0), hex(HEX_WOOD))
	end
	dressArm(rightArm, 1)
	dressArm(leftArm, -1)
	for _, leg in { rightLeg, leftLeg } do
		deco(
			leg,
			"Boot",
			Vector3.new(LEG.X + 0.1, 0.7, LEG.Z + 0.3),
			leg.CFrame * CFrame.new(0, -LEG.Y / 2 + 0.35, -0.1),
			hex(HEX_BOOTS)
		)
	end

	-- Big hammer on the back, diagonal, head above the left shoulder (1.4x weapon scale, 06 §3.2).
	local back = torsoCF * CFrame.new(0, 0.4, TORSO.Z / 2 + 0.35) * CFrame.Angles(0, 0, math.rad(35))
	local handle = deco(torso, "HammerHandle", Vector3.new(0.45, 4.2, 0.45), back, hex(HEX_WOOD))
	local headPart = deco(torso, "HammerHead", Vector3.new(2.2, 1.4, 1.4), back * CFrame.new(0, 2.3, 0), hex(HEX_STONE))
	headPart:SetAttribute("WeaponHead", true)
	headPart:SetAttribute(WEAPON_BASE_ATTRIBUTE, HEX_STONE)
	for _, s in { -1, 1 } do
		deco(torso, "HammerBand", Vector3.new(0.3, 1.5, 1.5), back * CFrame.new(s * 0.6, 2.3, 0), hex(HEX_BRASS))
	end
	handle:SetAttribute("WeaponHandle", true)

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None -- our own nameplate
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff -- the HUD shows Health
	humanoid.BreakJointsOnDeath = false
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = if Combat.JumpInZones then HUB_JUMP_HEIGHT else 0
	humanoid.WalkSpeed = Combat.MoveSpeed
	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	humanoid.Parent = model

	model.PrimaryPart = root
	return model
end

-- Mox (02 §2, 06 §7.1): small tinkerer. Same 2-stud legs and 2-stud root as Brann so the R6
-- Humanoid stands at the normal height; the visible torso is shorter and narrower, the head bigger,
-- which reads "smallest hero" from the 55° camera without changing physics.
local M_ROOT = Vector3.new(2.2, 2, 1.2)
local M_TORSO = Vector3.new(2.2, 1.6, 1.3)
local M_HEAD = Vector3.new(2, 1.9, 1.9)
local M_ARM = Vector3.new(0.9, 1.6, 0.9)
local M_LEG = Vector3.new(1, 2, 1)

local function buildMox(): Model
	local model = Instance.new("Model")
	model.Name = "Mox"
	model:SetAttribute(RIG_ATTRIBUTE, "mox")
	local accent = Palette.HeroAccent.mox

	local rootCF = CFrame.new(0, M_LEG.Y + M_ROOT.Y / 2, 0)
	local torsoCF = CFrame.new(0, M_LEG.Y + M_TORSO.Y / 2, 0)
	local root = limb(model, "HumanoidRootPart", M_ROOT, rootCF, hex(HEX_JUMPSUIT), false)
	root.Transparency = 1
	local torso = limb(model, "Torso", M_TORSO, torsoCF, hex(HEX_JUMPSUIT), true)
	local headCF = torsoCF * CFrame.new(0, M_TORSO.Y / 2 + M_HEAD.Y / 2, 0)
	local head = limb(model, "Head", M_HEAD, headCF, hex(HEX_SKIN), true)
	local armX = M_TORSO.X / 2 + M_ARM.X / 2
	local armY = M_TORSO.Y / 2 - M_ARM.Y / 2 -- shoulders level with the torso top
	local rightArm = limb(model, "Right Arm", M_ARM, torsoCF * CFrame.new(armX, armY, 0), hex(HEX_JUMPSUIT), false)
	local leftArm = limb(model, "Left Arm", M_ARM, torsoCF * CFrame.new(-armX, armY, 0), hex(HEX_JUMPSUIT), false)
	local legX = M_TORSO.X / 2 - M_LEG.X / 2 - 0.05
	local legY = -M_TORSO.Y / 2 - M_LEG.Y / 2
	local rightLeg = limb(model, "Right Leg", M_LEG, torsoCF * CFrame.new(legX, legY, 0), hex(HEX_PANTS), false)
	local leftLeg = limb(model, "Left Leg", M_LEG, torsoCF * CFrame.new(-legX, legY, 0), hex(HEX_PANTS), false)

	local drop = torsoCF.Y - rootCF.Y -- the visible torso sits a little below the root's centre
	motor("RootJoint", root, torso, CFrame.new(0, drop, 0) * ROOT_ROT, ROOT_ROT)
	motor("Neck", torso, head, CFrame.new(0, M_TORSO.Y / 2, 0) * ROOT_ROT, CFrame.new(0, -M_HEAD.Y / 2, 0) * ROOT_ROT)
	local shoulderY = M_TORSO.Y / 2 - 0.3
	motor(
		"Right Shoulder",
		torso,
		rightArm,
		CFrame.new(M_TORSO.X / 2, shoulderY, 0) * RIGHT_ROT,
		CFrame.new(-M_ARM.X / 2, shoulderY - armY, 0) * RIGHT_ROT
	)
	motor(
		"Left Shoulder",
		torso,
		leftArm,
		CFrame.new(-M_TORSO.X / 2, shoulderY, 0) * LEFT_ROT,
		CFrame.new(M_ARM.X / 2, shoulderY - armY, 0) * LEFT_ROT
	)
	motor(
		"Right Hip",
		torso,
		rightLeg,
		CFrame.new(legX, -M_TORSO.Y / 2, 0) * RIGHT_ROT,
		CFrame.new(0, M_LEG.Y / 2, 0) * RIGHT_ROT
	)
	motor(
		"Left Hip",
		torso,
		leftLeg,
		CFrame.new(-legX, -M_TORSO.Y / 2, 0) * LEFT_ROT,
		CFrame.new(0, M_LEG.Y / 2, 0) * LEFT_ROT
	)

	-- Face: big eyes under teal goggles pushed up on the forehead (her signature shape).
	local front = -M_HEAD.Z / 2 - 0.05
	for _, s in { -1, 1 } do
		deco(head, "Eye", Vector3.new(0.4, 0.5, 0.1), headCF * CFrame.new(s * 0.45, -0.1, front), hex(HEX_EYES))
		local lens = deco(
			head,
			"GoggleLens",
			Vector3.new(0.2, 0.75, 0.75),
			headCF * CFrame.new(s * 0.5, 0.55, front - 0.1) * CFrame.Angles(0, math.pi / 2, 0),
			hex(accent),
			Enum.PartType.Cylinder
		)
		lens.Material = Enum.Material.Neon
		lens.CastShadow = false
	end
	deco(
		head,
		"GoggleStrap",
		Vector3.new(M_HEAD.X + 0.1, 0.35, M_HEAD.Z + 0.1),
		headCF * CFrame.new(0, 0.55, 0),
		hex(HEX_PANTS)
	)
	deco(
		head,
		"Hair",
		Vector3.new(M_HEAD.X + 0.1, 0.5, M_HEAD.Z + 0.1),
		headCF * CFrame.new(0, M_HEAD.Y / 2 + 0.1, 0.05),
		hex(HEX_HAIR)
	)
	-- One bold triangle (06 §3.1): a spiky tuft sticking up at the back.
	wedgeDeco(
		head,
		"HairTuft",
		Vector3.new(0.6, 0.9, 1.1),
		headCF * CFrame.new(0.3, M_HEAD.Y / 2 + 0.7, 0.4),
		hex(HEX_HAIR)
	)

	-- Apron with a tool belt.
	deco(
		torso,
		"Apron",
		Vector3.new(M_TORSO.X - 0.4, M_TORSO.Y - 0.2, 0.2),
		torsoCF * CFrame.new(0, -0.1, -M_TORSO.Z / 2 - 0.1),
		hex(HEX_APRON)
	)
	deco(
		torso,
		"Belt",
		Vector3.new(M_TORSO.X + 0.1, 0.35, M_TORSO.Z + 0.1),
		torsoCF * CFrame.new(0, -0.55, 0),
		hex(HEX_BRASS)
	)
	for i = -1, 1 do
		deco(
			torso,
			"BeltPouch",
			Vector3.new(0.4, 0.45, 0.3),
			torsoCF * CFrame.new(i * 0.7, -0.75, -M_TORSO.Z / 2 - 0.25),
			hex(HEX_PACK)
		)
	end

	-- The backpack workshop: crate, two gears, a chimney and an antenna with a teal bulb.
	local packCF = torsoCF * CFrame.new(0, 0.2, M_TORSO.Z / 2 + 0.6)
	deco(torso, "Backpack", Vector3.new(1.9, 1.9, 1.1), packCF, hex(HEX_PACK))
	deco(torso, "PackBand", Vector3.new(2, 0.3, 1.2), packCF * CFrame.new(0, 0.5, 0), hex(HEX_BRASS))
	for _, g in { { -0.55, -0.3, 0.75 }, { 0.5, 0.35, 0.55 } } do
		deco(
			torso,
			"Gear",
			Vector3.new(0.25, g[3], g[3]),
			packCF * CFrame.new(g[1], g[2], 0.6) * CFrame.Angles(0, math.pi / 2, 0),
			hex(HEX_METAL),
			Enum.PartType.Cylinder
		)
	end
	deco(torso, "Chimney", Vector3.new(0.45, 0.9, 0.45), packCF * CFrame.new(0.6, 1.35, 0.1), hex(HEX_METAL))
	deco(torso, "Antenna", Vector3.new(0.15, 1.3, 0.15), packCF * CFrame.new(-0.6, 1.55, 0.1), hex(HEX_METAL))
	local bulb = deco(
		torso,
		"AntennaBulb",
		Vector3.new(0.4, 0.4, 0.4),
		packCF * CFrame.new(-0.6, 2.25, 0.1),
		hex(accent),
		Enum.PartType.Ball
	)
	bulb.Material = Enum.Material.Neon
	bulb.CastShadow = false

	-- Gloves and boots.
	for _, arm in { rightArm, leftArm } do
		deco(
			arm,
			"Glove",
			Vector3.new(M_ARM.X + 0.15, 0.5, M_ARM.Z + 0.15),
			arm.CFrame * CFrame.new(0, -M_ARM.Y / 2 + 0.25, 0),
			hex(HEX_APRON)
		)
	end
	for _, leg in { rightLeg, leftLeg } do
		deco(
			leg,
			"Boot",
			Vector3.new(M_LEG.X + 0.15, 0.6, M_LEG.Z + 0.35),
			leg.CFrame * CFrame.new(0, -M_LEG.Y / 2 + 0.3, -0.1),
			hex(HEX_BOOTS)
		)
	end

	-- The glowing teal wrench, held in the right hand and pointing forward.
	local hand = rightArm.CFrame * CFrame.new(0, -M_ARM.Y / 2 - 0.1, -0.2)
	local grip = hand * CFrame.Angles(math.rad(-80), 0, 0) * CFrame.new(0, 0.8, 0)
	local handle = deco(rightArm, "WrenchHandle", Vector3.new(0.3, 1.8, 0.3), grip, hex(HEX_METAL))
	handle:SetAttribute("WeaponHandle", true)
	local jaw = deco(rightArm, "WrenchHead", Vector3.new(0.9, 0.6, 0.35), grip * CFrame.new(0, 1.1, 0), hex(HEX_METAL))
	jaw:SetAttribute("WeaponHead", true)
	jaw:SetAttribute(WEAPON_BASE_ATTRIBUTE, HEX_METAL)
	local glow = deco(rightArm, "WrenchGlow", Vector3.new(0.35, 0.35, 0.4), grip * CFrame.new(0, 1.15, 0), hex(accent))
	glow.Material = Enum.Material.Neon
	glow.CastShadow = false

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.BreakJointsOnDeath = false
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = if Combat.JumpInZones then HUB_JUMP_HEIGHT else 0
	humanoid.WalkSpeed = Combat.MoveSpeed
	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	humanoid.Parent = model

	model.PrimaryPart = root
	return model
end

-- Vela (02 §2, 06 §7.1): the thinnest silhouette. Same 2-stud legs and root as the others, a narrow
-- torso, a hood with a point (her one bold triangle), a cape tail down to the knees and a small
-- crossbow held forward with a pale star on its tip.
local V_TORSO = Vector3.new(2.2, 2, 1.1)
local V_HEAD = Vector3.new(1.6, 1.6, 1.6)
local V_ARM = Vector3.new(0.85, 2, 0.85)
local V_LEG = Vector3.new(0.95, 2, 0.95)

local function buildVela(): Model
	local model = Instance.new("Model")
	model.Name = "Vela"
	model:SetAttribute(RIG_ATTRIBUTE, "vela")
	local accent = Palette.HeroAccent.vela

	local torsoCF = CFrame.new(0, V_LEG.Y + V_TORSO.Y / 2, 0)
	local root = limb(model, "HumanoidRootPart", V_TORSO, torsoCF, hex(HEX_CLOAK), false)
	root.Transparency = 1
	local torso = limb(model, "Torso", V_TORSO, torsoCF, hex(accent), true)
	local headCF = torsoCF * CFrame.new(0, V_TORSO.Y / 2 + V_HEAD.Y / 2, 0)
	local head = limb(model, "Head", V_HEAD, headCF, hex(HEX_SKIN), true)
	local armX = V_TORSO.X / 2 + V_ARM.X / 2
	local rightArm = limb(model, "Right Arm", V_ARM, torsoCF * CFrame.new(armX, 0, 0), hex(HEX_CLOAK), false)
	local leftArm = limb(model, "Left Arm", V_ARM, torsoCF * CFrame.new(-armX, 0, 0), hex(HEX_CLOAK), false)
	local legX = V_TORSO.X / 2 - V_LEG.X / 2 - 0.05
	local legY = -V_TORSO.Y / 2 - V_LEG.Y / 2
	local rightLeg = limb(model, "Right Leg", V_LEG, torsoCF * CFrame.new(legX, legY, 0), hex(HEX_LEGGINGS), false)
	local leftLeg = limb(model, "Left Leg", V_LEG, torsoCF * CFrame.new(-legX, legY, 0), hex(HEX_LEGGINGS), false)

	motor("RootJoint", root, torso, ROOT_ROT, ROOT_ROT)
	motor("Neck", torso, head, CFrame.new(0, V_TORSO.Y / 2, 0) * ROOT_ROT, CFrame.new(0, -V_HEAD.Y / 2, 0) * ROOT_ROT)
	motor(
		"Right Shoulder",
		torso,
		rightArm,
		CFrame.new(V_TORSO.X / 2, 0.5, 0) * RIGHT_ROT,
		CFrame.new(-V_ARM.X / 2, 0.5, 0) * RIGHT_ROT
	)
	motor(
		"Left Shoulder",
		torso,
		leftArm,
		CFrame.new(-V_TORSO.X / 2, 0.5, 0) * LEFT_ROT,
		CFrame.new(V_ARM.X / 2, 0.5, 0) * LEFT_ROT
	)
	motor(
		"Right Hip",
		torso,
		rightLeg,
		CFrame.new(legX, -V_TORSO.Y / 2, 0) * RIGHT_ROT,
		CFrame.new(0, V_LEG.Y / 2, 0) * RIGHT_ROT
	)
	motor(
		"Left Hip",
		torso,
		leftLeg,
		CFrame.new(-legX, -V_TORSO.Y / 2, 0) * LEFT_ROT,
		CFrame.new(0, V_LEG.Y / 2, 0) * LEFT_ROT
	)

	-- Face under the hood, a fringe of dark hair, the pointed hood itself.
	local front = -V_HEAD.Z / 2 - 0.05
	for _, s in { -1, 1 } do
		deco(head, "Eye", Vector3.new(0.3, 0.42, 0.1), headCF * CFrame.new(s * 0.38, 0, front), hex(HEX_EYES))
	end
	deco(
		head,
		"Fringe",
		Vector3.new(V_HEAD.X + 0.05, 0.4, 0.3),
		headCF * CFrame.new(0, V_HEAD.Y / 2 - 0.25, front + 0.1),
		hex(HEX_HAIR_VELA)
	)
	deco(
		head,
		"Hood",
		Vector3.new(V_HEAD.X + 0.3, V_HEAD.Y * 0.6, V_HEAD.Z + 0.3),
		headCF * CFrame.new(0, V_HEAD.Y * 0.3, 0.1),
		hex(HEX_CLOAK)
	)
	wedgeDeco(
		head,
		"HoodPoint",
		Vector3.new(0.8, 1.1, 1.2),
		headCF * CFrame.new(0, V_HEAD.Y / 2 + 0.6, 0.45),
		hex(HEX_CLOAK)
	)

	-- Belt with a star buckle, and the long cape tail (the widest thing behind her).
	deco(
		torso,
		"Belt",
		Vector3.new(V_TORSO.X + 0.1, 0.35, V_TORSO.Z + 0.1),
		torsoCF * CFrame.new(0, -0.7, 0),
		hex(HEX_LEGGINGS)
	)
	local buckle = deco(
		torso,
		"StarBuckle",
		Vector3.new(0.45, 0.45, 0.15),
		torsoCF * CFrame.new(0, -0.7, -V_TORSO.Z / 2 - 0.1) * CFrame.Angles(0, 0, math.rad(45)),
		hex(accent)
	)
	buckle.Material = Enum.Material.Neon
	buckle.CastShadow = false
	deco(
		torso,
		"Cape",
		Vector3.new(V_TORSO.X + 0.4, 3.2, 0.2),
		torsoCF * CFrame.new(0, -0.5, V_TORSO.Z / 2 + 0.15) * CFrame.Angles(math.rad(8), 0, 0),
		hex(HEX_CLOAK)
	)
	wedgeDeco(
		torso,
		"CapeTail",
		Vector3.new(V_TORSO.X + 0.4, 1.2, 0.2),
		torsoCF * CFrame.new(0, -2.6, V_TORSO.Z / 2 + 0.38) * CFrame.Angles(0, 0, math.pi),
		Color.darken(hex(HEX_CLOAK), 0.1)
	)

	for _, arm in { rightArm, leftArm } do
		deco(
			arm,
			"Bracer",
			Vector3.new(V_ARM.X + 0.12, 0.6, V_ARM.Z + 0.12),
			arm.CFrame * CFrame.new(0, -V_ARM.Y / 2 + 0.4, 0),
			hex(HEX_LEGGINGS)
		)
	end
	for _, leg in { rightLeg, leftLeg } do
		deco(
			leg,
			"Boot",
			Vector3.new(V_LEG.X + 0.12, 0.7, V_LEG.Z + 0.3),
			leg.CFrame * CFrame.new(0, -V_LEG.Y / 2 + 0.35, -0.1),
			hex(HEX_BOOTS)
		)
	end

	-- The folding star-crossbow: stock in the right hand pointing forward, a crosswise bow and a
	-- pale star at the tip (the weapon head that rarity tints).
	local hand = rightArm.CFrame * CFrame.new(0, -V_ARM.Y / 2 - 0.1, -0.2)
	local grip = hand * CFrame.Angles(math.rad(-90), 0, 0) * CFrame.new(0, 0.7, 0)
	local stock = deco(rightArm, "CrossbowStock", Vector3.new(0.35, 1.8, 0.35), grip, hex(HEX_WOOD))
	stock:SetAttribute("WeaponHandle", true)
	local bow = deco(rightArm, "CrossbowBow", Vector3.new(2, 0.25, 0.3), grip * CFrame.new(0, 0.7, 0), hex(HEX_STONE))
	bow:SetAttribute("WeaponHead", true)
	bow:SetAttribute(WEAPON_BASE_ATTRIBUTE, HEX_STONE)
	local star = deco(
		rightArm,
		"CrossbowStar",
		Vector3.new(0.4, 0.4, 0.15),
		grip * CFrame.new(0, 1.05, 0) * CFrame.Angles(0, 0, math.rad(45)),
		hex(accent)
	)
	star.Material = Enum.Material.Neon
	star.CastShadow = false

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.BreakJointsOnDeath = false
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = if Combat.JumpInZones then HUB_JUMP_HEIGHT else 0
	humanoid.WalkSpeed = Combat.MoveSpeed
	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	humanoid.Parent = model

	model.PrimaryPart = root
	return model
end

local BUILDERS: { [string]: () -> Model } = { brann = buildBrann, mox = buildMox, vela = buildVela }

local function setCollisionGroup(model: Instance)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = COLLISION_GROUP
		end
	end
end

---------------------------------------------------------------------------------------------
-- Per-character dressing

local function humanoidOf(character: Model): Humanoid?
	return character:FindFirstChildOfClass("Humanoid")
end

local function applyJump(player: Player)
	local character = player.Character
	local hum = if character then humanoidOf(character) else nil
	if hum then
		hum.UseJumpPower = false
		hum.JumpHeight = if jumpEnabled[player] then HUB_JUMP_HEIGHT else 0
	end
end

local function addNameplate(player: Player, character: Model)
	local head = character:FindFirstChild("Head")
	if head == nil or not head:IsA("BasePart") then
		return
	end
	local old = head:FindFirstChild("Nameplate")
	if old then
		old:Destroy()
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "Nameplate"
	gui.Adornee = head
	gui.Size = UDim2.fromOffset(200, 36)
	gui.StudsOffsetWorldSpace = Vector3.new(0, NAMEPLATE_OFFSET, 0)
	gui.MaxDistance = NAMEPLATE_MAX_DISTANCE
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = player.DisplayName
	label.TextScaled = true
	label.Font = ((Enum.Font :: any)[UIConfig.Fonts.title] or Enum.Font.FredokaOne) :: Enum.Font
	label.TextColor3 = hex(Palette.SkillWhite)
	label.TextStrokeColor3 = hex(Palette.Ink)
	label.TextStrokeTransparency = 0
	label.Parent = gui
	gui.Parent = head
end

local function weaponItem(player: Player): Types.Item?
	local Data = registry.Services.DataService
	if Data == nil then
		return nil
	end
	local hero = Data.getActiveHero(player)
	return if hero and hero.gear then hero.gear.Weapon else nil
end

-- [v3] Cosmetic placeholders -------------------------------------------------------------

local PA = Protocol.PlayerAttr

-- The colorHex of the cosmetic id in a player attribute, or nil ("" / unknown / no color).
local function cosmeticHex(player: Player, attr: string): string?
	local id = player:GetAttribute(attr)
	if type(id) ~= "string" or id == "" then
		return nil
	end
	local def = (Shop.Cosmetics :: any)[id]
	return if def and type(def.colorHex) == "string" then def.colorHex else nil
end

local function markCosmetic(inst: Instance)
	inst:SetAttribute(COSMETIC_ATTRIBUTE, true)
end

-- Skin: the limbs lean toward the skin's color (their own color is kept as BaseColor, so taking a
-- skin off restores it exactly).
local function applySkin(player: Player, character: Model)
	local skin = cosmeticHex(player, PA.Skin)
	for _, name in SKIN_LIMBS do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local stored = part:GetAttribute(BASE_COLOR_ATTRIBUTE)
			local base: Color3 = if typeof(stored) == "Color3" then stored else part.Color
			part:SetAttribute(BASE_COLOR_ATTRIBUTE, base)
			part.Color = if skin then base:Lerp(hex(skin), SKIN_TINT) else base
		end
	end
end

-- Glow on the weapon head, a back item, and (hub only, 91 §perf) a little follower orb.
local function applyExtras(player: Player, character: Model)
	local glow = cosmeticHex(player, PA.Glow)
	if glow then
		for _, d in character:GetDescendants() do
			if d:IsA("BasePart") and d:GetAttribute("WeaponHead") then
				local light = Instance.new("PointLight")
				light.Color = hex(glow)
				light.Range = 8
				light.Brightness = 1.2
				light.Shadows = false
				markCosmetic(light)
				light.Parent = d
			end
		end
	end
	local torso = character:FindFirstChild("Torso")
	if torso == nil or not torso:IsA("BasePart") then
		return
	end
	local back = cosmeticHex(player, PA.Back)
	if back then
		local item = wedgeDeco(
			torso,
			"BackItem",
			Vector3.new(0.2, 1.8, 1.6),
			torso.CFrame * CFrame.new(0, 0.7, torso.Size.Z / 2 + 0.9) * CFrame.Angles(0, math.pi / 2, 0),
			hex(back)
		)
		markCosmetic(item)
	end
	local follower = cosmeticHex(player, PA.Follower)
	if follower and player:GetAttribute(PA.InHub) == true then
		local orb = deco(
			torso,
			"Follower",
			Vector3.new(0.7, 0.7, 0.7),
			torso.CFrame * CFrame.new(1.8, 2.2, 0.8),
			hex(follower),
			Enum.PartType.Ball
		)
		orb.Material = Enum.Material.Neon
		orb.CastShadow = false
		markCosmetic(orb)
	end
end

-- The nameplate's outline wears the equipped nameplate's color, else the Founder frame. A hero
-- on the Show-off Stage (PlayerAttr.OnStage, set by HubService) is named hub-wide; owning the rule
-- here means a respawn or rig swap on stage keeps it (addNameplate rebuilds the gui).
local function applyNameplate(player: Player, character: Model)
	local head = character:FindFirstChild("Head")
	local gui = if head then head:FindFirstChild("Nameplate") else nil
	local label = if gui then gui:FindFirstChild("Name") else nil
	if gui == nil or not gui:IsA("BillboardGui") or label == nil or not label:IsA("TextLabel") then
		return
	end
	gui.MaxDistance = if player:GetAttribute(PA.OnStage) == true
		then Social.Showoff.nameplateDistance
		else NAMEPLATE_MAX_DISTANCE
	local plate = cosmeticHex(player, PA.Nameplate)
	if plate == nil and player:GetAttribute(PA.Founder) == true then
		plate = Palette.Nameplate.founder
	end
	label.TextStrokeColor3 = hex(plate or Palette.Ink)
end

local function applyLooks(player: Player)
	local character = player.Character
	if character == nil then
		return
	end
	for _, d in character:GetDescendants() do
		if d:GetAttribute(COSMETIC_ATTRIBUTE) then
			d:Destroy()
		end
	end
	applySkin(player, character)
	applyExtras(player, character)
	applyNameplate(player, character)
end

-- The hero the character should look like: the save's active hero once it is loaded (until then
-- the StarterCharacter, Brann, stands in).
local function wantedHero(player: Player): string?
	local Data = registry.Services.DataService
	local profile = if Data then Data.getProfile(player) else nil
	if profile == nil then
		return nil
	end
	local id = profile.activeHero
	return if templates[id] then id else Heroes.Starting
end

-- Replaces the player's character with a fresh copy of `heroId`'s rig at the same spot. Setting
-- Player.Character fires CharacterAdded again, which dresses the new rig (nameplate, jump, weapon).
local function swapRig(player: Player, heroId: string)
	local template: Model? = templates[heroId]
	local old = player.Character
	if template == nil or old == nil or swapping[player] then
		return
	end
	swapping[player] = true
	local pivot = old:GetPivot()
	local oldHum = old:FindFirstChildOfClass("Humanoid")
	local walkSpeed = if oldHum then oldHum.WalkSpeed else Combat.MoveSpeed

	local rig = template:Clone()
	rig.Name = player.Name
	rig:SetAttribute(RIG_SWAP_ATTRIBUTE, true)
	rig:PivotTo(pivot)
	local hum = rig:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = walkSpeed -- CombatService owns move speed; keep what it set
	end
	local AntiCheat = registry.Services.AntiCheatService
	if AntiCheat and AntiCheat.allowTeleport then
		AntiCheat.allowTeleport(player, pivot)
	end
	rig.Parent = Workspace
	player.Character = rig
	old:Destroy()
	local root = rig.PrimaryPart
	if root then
		-- Characters are client-simulated; make sure the new one is too (no-op if already).
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
	swapping[player] = false
end

local function onCharacterAdded(player: Player, character: Model)
	local rigId = character:GetAttribute(RIG_ATTRIBUTE)
	if rigId == nil then
		-- Not our rig (spawned before StarterCharacter existed): respawn as the hero.
		task.defer(function()
			if player.Parent == Players and player.Character == character then
				-- Yields until the new character exists; a failure just leaves the old one standing.
				local ok, err = pcall(player.LoadCharacterAsync, player)
				if not ok then
					warn("[HeroRigService] LoadCharacterAsync failed:", err)
				end
			end
		end)
		return
	end
	local want = wantedHero(player)
	if want and want ~= rigId then
		-- Every (re)spawn starts as the StarterCharacter: become the active hero right here.
		task.defer(function()
			if player.Parent == Players and player.Character == character then
				swapRig(player, want)
			end
		end)
		return
	end
	setCollisionGroup(character)
	-- Accessories/tools added later must not start colliding with other heroes.
	local trove = troves[player]
	if trove then
		local charTrove = trove:Extend()
		charTrove:Connect(character.DescendantAdded, function(d: Instance)
			if d:IsA("BasePart") then
				d.CollisionGroup = COLLISION_GROUP
			end
		end)
		charTrove:Connect(character.AncestryChanged, function(_, parent: Instance?)
			if parent == nil then
				-- Remove also cleans it, so respawns do not pile up empty child troves.
				trove:Remove(charTrove)
			end
		end)
	end
	addNameplate(player, character)
	applyJump(player)
	HeroRigService.setWeaponLook(player, weaponItem(player))
	player:SetAttribute(PA.ActiveHero, rigId)
	applyLooks(player)
end

local function onPlayerAdded(player: Player)
	if troves[player] then
		return
	end
	local trove = Trove.new()
	troves[player] = trove
	if jumpEnabled[player] == nil then
		jumpEnabled[player] = Combat.JumpInZones
	end
	trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(player, character)
	end)
	-- ShopService (looks), HubService (InHub) and DataService (Founder) set these at any time.
	for _, key in LOOK_ATTRS do
		local attr = (PA :: any)[key] or key
		trove:Connect(player:GetAttributeChangedSignal(attr), function()
			applyLooks(player)
		end)
	end
	-- Stage on/off only changes the nameplate's reach: no need to re-dress the whole rig.
	trove:Connect(player:GetAttributeChangedSignal(PA.OnStage), function()
		local character = player.Character
		if character then
			applyNameplate(player, character)
		end
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

local function onPlayerRemoving(player: Player)
	local trove = troves[player]
	if trove then
		trove:Clean()
	end
	troves[player] = nil
	jumpEnabled[player] = nil
	swapping[player] = nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function HeroRigService.Init(reg: Types.Registry)
	registry = reg

	-- Heroes walk through each other (06 §16.3: co-op bodies never block a dodge or a door).
	local ok, err = pcall(function()
		if not PhysicsService:IsCollisionGroupRegistered(COLLISION_GROUP) then
			PhysicsService:RegisterCollisionGroup(COLLISION_GROUP)
		end
		PhysicsService:CollisionGroupSetCollidable(COLLISION_GROUP, COLLISION_GROUP, false)
	end)
	if not ok then
		warn("[HeroRigService] collision group setup failed:", err)
	end

	local folder = ReplicatedStorage:FindFirstChild("HeroModels")
	if folder == nil then
		folder = Instance.new("Folder")
		assert(folder ~= nil, "unreachable")
		folder.Name = "HeroModels"
		folder.Parent = ReplicatedStorage
	end
	-- One template per playable hero, named like the hero (HeroModels.Brann, HeroModels.Mox).
	for heroId, build in BUILDERS do
		local rig = build()
		setCollisionGroup(rig)
		templates[heroId] = rig
		local oldTemplate = folder:FindFirstChild(rig.Name)
		if oldTemplate then
			oldTemplate:Destroy()
		end
		rig.Parent = folder
	end

	-- Every player spawns as the starting hero; CharacterAdded swaps to the active hero.
	local starting = templates[Heroes.Starting] or templates.brann
	local oldStarter = StarterPlayer:FindFirstChild("StarterCharacter")
	if oldStarter then
		oldStarter:Destroy()
	end
	local starter = starting:Clone()
	starter.Name = "StarterCharacter"
	starter.Parent = StarterPlayer

	StarterPlayer.CharacterUseJumpPower = false
	StarterPlayer.CharacterJumpHeight = if Combat.JumpInZones then HUB_JUMP_HEIGHT else 0
	StarterPlayer.CharacterWalkSpeed = Combat.MoveSpeed
	StarterPlayer.LoadCharacterAppearance = false
end

function HeroRigService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local Inventory = registry.Services.InventoryService
	if Inventory and Inventory.onEquipped then
		Inventory.onEquipped(function(player: Player, slot: string, item: Types.Item)
			if slot == "Weapon" then
				HeroRigService.setWeaponLook(player, item)
			end
		end)
	end
	-- The save may arrive after the first character: become the active hero, refresh the weapon.
	local Data = registry.Services.DataService
	if Data and Data.onProfileLoaded then
		Data.onProfileLoaded(function(player: Player, profile: Types.Profile)
			local character = player.Character
			local rigId = if character then character:GetAttribute(RIG_ATTRIBUTE) else nil
			if rigId ~= nil and rigId ~= profile.activeHero and templates[profile.activeHero] then
				-- Callbacks must not yield (§1.2); the swap itself does not, but defer past the loader.
				task.defer(HeroRigService.applyHero, player, profile.activeHero)
			else
				HeroRigService.setWeaponLook(player, weaponItem(player))
			end
		end)
	end
	local Progress = registry.Services.ProgressionService
	if Progress and Progress.onHeroSwitched then
		Progress.onHeroSwitched(function(player: Player, heroId: string)
			task.defer(HeroRigService.applyHero, player, heroId)
		end)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function HeroRigService.getTemplate(heroId: string): Model?
	return templates[heroId]
end

-- Recolors the hammer head by rarity (03: rarity colors), so an equip is visible on the hero.
function HeroRigService.setWeaponLook(player: Player, item: Types.Item?)
	local character = player.Character
	if character == nil then
		return
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("WeaponHead") then
			local baseHex = d:GetAttribute(WEAPON_BASE_ATTRIBUTE)
			local plain = hex(if type(baseHex) == "string" then baseHex else HEX_STONE)
			local color = plain
			if item then
				local base = Items.Bases[item.b]
				if item.r >= 2 then
					local rarityHex = Palette.Rarity[item.r] or Palette.Rarity[1]
					-- Keep it a material, not a light: rarity tint over the head, no Neon.
					color = plain:Lerp(hex(rarityHex), 0.75)
				elseif base and base.look == "mallet" then
					color = hex(HEX_MALLET)
				end
			end
			d.Color = color
		end
	end
end

function HeroRigService.setJumpEnabled(player: Player, on: boolean)
	jumpEnabled[player] = on
	applyJump(player)
end

-- [v2] Rebuild the character as `heroId`, keeping its position (Hero station switch, late load).
function HeroRigService.applyHero(player: Player, heroId: string)
	local template: Model? = templates[heroId]
	if player.Parent ~= Players or template == nil then
		return
	end
	local character = player.Character
	if character == nil or character:GetAttribute(RIG_ATTRIBUTE) == heroId then
		return -- no character yet (CharacterAdded will pick the right rig) or already that hero
	end
	swapRig(player, heroId)
end

-- Attribute name ZoneService checks on CharacterAdded (a swapped rig is not a respawn).
HeroRigService.RigSwapAttribute = RIG_SWAP_ATTRIBUTE

return HeroRigService
