--!strict
-- Placeholder custom hero (DECISIONS A1, docs/tech/ARCHITECTURE.md §5.12). Brann is built from Parts
-- as an R6-compatible rig (standard limb names + Motor6Ds), so the Humanoid, default movement and
-- any R6 animation work unchanged. Chunky proportions per 06 §3.2: about 3 heads tall, the widest
-- silhouette of the cast, a big stone-and-brass hammer on his back.
--
-- The rig goes to StarterPlayer.StarterCharacter (every player spawns as it) and a copy to
-- ReplicatedStorage.HeroModels.Brann (the Bag viewport clones it). On each character we add the
-- display-name plate, the Heroes collision group, the zone jump rule and the worn weapon's look.

local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Heroes = require(Shared.Config.Heroes)
local Palette = require(Shared.Config.Palette)
local Items = require(Shared.Config.Items)
local Combat = require(Shared.Config.Combat)
local UIConfig = require(Shared.Config.UI)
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
local RIG_ATTRIBUTE = "HeroRig" -- marks characters built from our template

local HeroRigService = {}

local registry: Types.Registry
local templates: { [string]: Model } = {}
local jumpEnabled: { [Player]: boolean } = {}
local troves: { [Player]: Trove.Trove } = {}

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

local function onCharacterAdded(player: Player, character: Model)
	if character:GetAttribute(RIG_ATTRIBUTE) == nil then
		-- Not our rig (spawned before StarterCharacter existed): respawn as the hero.
		task.defer(function()
			if player.Parent == Players and player.Character == character then
				player:LoadCharacter()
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

	local brann = buildBrann()
	setCollisionGroup(brann)
	templates.brann = brann

	local folder = ReplicatedStorage:FindFirstChild("HeroModels")
	if folder == nil then
		folder = Instance.new("Folder")
		assert(folder ~= nil, "unreachable")
		folder.Name = "HeroModels"
		folder.Parent = ReplicatedStorage
	end
	local oldTemplate = folder:FindFirstChild(brann.Name)
	if oldTemplate then
		oldTemplate:Destroy()
	end
	brann.Parent = folder

	-- Every player spawns as the starting hero (only Brann is playable in the MVP).
	local starting = templates[Heroes.Starting] or brann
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
	-- The save may arrive after the first character: refresh the weapon look then.
	local Data = registry.Services.DataService
	if Data and Data.onProfileLoaded then
		Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			HeroRigService.setWeaponLook(player, weaponItem(player))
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
	local color = hex(HEX_STONE)
	if item then
		local base = Items.Bases[item.b]
		if item.r >= 2 then
			local rarityHex = Palette.Rarity[item.r] or Palette.Rarity[1]
			-- Keep it a material, not a light: rarity tint over the stone, no Neon.
			color = hex(HEX_STONE):Lerp(hex(rarityHex), 0.75)
		elseif base and base.look == "mallet" then
			color = hex(HEX_MALLET)
		end
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("WeaponHead") then
			d.Color = color
		end
	end
end

function HeroRigService.setJumpEnabled(player: Player, on: boolean)
	jumpEnabled[player] = on
	applyJump(player)
end

return HeroRigService
