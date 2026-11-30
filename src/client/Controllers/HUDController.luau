--!strict
-- The combat HUD (05 §4, 06 §8; ARCHITECTURE §6.6): Health, level + XP, ⚡ Power, the Bag button,
-- the boss bar, the five action buttons (touch arc or PC/console bar) with cooldown sweeps and
-- locks, the prompt anchor the tutorial fills, and the toast queue. Pure view: numbers come from
-- ClientState / StateEvents, presses go to InputController, which talks to the server.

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
local UI = require(Shared.Config.UI)
local Skills = require(Shared.Config.Skills)
local Progression = require(Shared.Config.Progression)
local Zones = require(Shared.Config.Zones)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local EDGE = 16 -- px from the safe-area edge
local HEALTH_WIDTH = 300
local HEALTH_HEIGHT = 30
local XP_WIDTH = 240
local BAG_SIZE = 72
local BOSS_WIDTH = 440
local ARC_RADIUS = 105 -- skill arc around the Attack button
local ARC_ANGLES: { [string]: number } = { skill1 = 160, skill2 = 120, super = 80 } -- degrees, 0 = right, 90 = up
local DODGE_OFFSET = Vector2.new(-185, 10) -- from the Attack button center
local PC_BUTTON = 60
local DRAG_MIN = 18 -- px before a touch skill press becomes drag-to-aim (01 §4)
local DRAG_MAX = 110 -- px of drag that maps to the full cast range
local LOW_HEALTH = 0.3 -- edge pulse below this Health fraction
local BOSS_POLL = 0.1
local MAP_NEAR = 10 -- studs: Adventure button starts the zone instead of walking

local HUDController = {}

type ActionButton = {
	slot: string,
	toy: Widgets.ToyButton,
	sweep: Widgets.Sweep,
	lock: Frame,
	lockText: TextLabel,
	cd: TextLabel,
	glow: Frame,
	glowTween: Tween?,
	pips: { Frame },
	aimDot: Frame?,
	keyChip: Frame?,
	keyLabel: TextLabel?,
	size: number,
	unlocked: boolean,
	lastShown: number,
	cooling: boolean,
}

type ToastEntry = { text: string, icon: string?, priority: number }

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

local canvas: Frame
local healthBar: Widgets.Bar
local xpBar: Widgets.Bar
local levelLabel: TextLabel
local levelCircle: Frame
local powerFrame: Frame
local powerLabel: TextLabel
local powerArrow: TextLabel
local bagToy: Widgets.ToyButton
local bagBadge: Frame
local bossFrame: Frame
local bossBar: Widgets.Bar
local bossName: TextLabel
local bossNotches: Frame
local promptAnchor: Frame
local toastHost: Frame
local lowHealthEdge: Frame
local lowHealthStroke: UIStroke
local deathLabel: TextLabel
local touchRoot: Frame
local pcRoot: Frame
local adventureToy: Widgets.ToyButton

local touchButtons: { [string]: ActionButton } = {}
local pcButtons: { [string]: ActionButton } = {}

local combatVisible = true
local bossEntityId = 0
local bossPollAccumulator = 0
local bossTargets: { any } = {}
local lowHealthTween: Tween? = nil
local shownPower = -1
local powerFlashPending = false
local cancelPowerCount: (() -> ())? = nil
local adventureArmed = false

local showToast: (text: string, icon: string?) -> () -- forward declaration (see HUDController.toast)
local toastQueue: { ToastEntry } = {}
local toastRunning = false

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function playSound(key: string)
	local Audio = controller("AudioController")
	if Audio and Audio.play then
		Audio.play(key)
	end
end

local function inputKind(): string
	local Input = controller("InputController")
	return if Input and Input.getInputKind then Input.getInputKind() else "KeyboardMouse"
end

-- Level at which an unlock id appears on the ladder (for "Lv N" lock labels).
local function unlockLevel(id: string): number
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return step.level
		end
	end
	return 1
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function castRangeFor(slot: string): number
	local Input = controller("InputController")
	local id = Input and Input.getSkillId and Input.getSkillId(slot)
	local skill = id and (Skills :: any)[id]
	return if skill and skill.castRange then skill.castRange else 0
end

---------------------------------------------------------------------------------------------
-- Action buttons

local function newActionButton(
	parent: Instance,
	slot: string,
	sizePx: number,
	center: Vector2,
	anchorCorner: boolean
): ActionButton
	local pos = if anchorCorner
		then UDim2.new(1, center.X - sizePx / 2, 1, center.Y - sizePx / 2)
		else UDim2.fromOffset(center.X - sizePx / 2, center.Y - sizePx / 2)
	local glow = Widgets.frame(parent, slot .. "Glow", UDim2.fromOffset(sizePx + 22, sizePx + 22), nil, Theme.Cyan)
	glow.Position = pos - UDim2.fromOffset(11, 11)
	glow.BackgroundTransparency = 1
	Widgets.corner(glow, 0.5)

	local color = if slot == "attack" then Theme.Gold elseif slot == "dodge" then Theme.Cyan else Theme.White
	local textPx = if sizePx >= 80 then 40 else 28
	local toy = Widgets.toyButton(
		parent,
		slot,
		UDim2.fromOffset(sizePx, sizePx),
		pos,
		color,
		Glyphs.ActionIcon[slot] or "?",
		textPx,
		true
	)
	toy.button.ZIndex = 2

	local sweep = Widgets.sweep(toy.face, Theme.Ink, 0.35)

	local cd =
		Widgets.label(toy.face, "Cooldown", "", if sizePx >= 80 then 40 else 30, UDim2.fromScale(1, 1), nil, true)
	cd.ZIndex = 7
	cd.Visible = false

	local lock = Widgets.frame(toy.face, "Lock", UDim2.fromScale(1, 1), nil, Theme.Ink)
	lock.BackgroundTransparency = 0.25
	lock.ZIndex = 8
	Widgets.corner(lock, 0.5)
	local lockIcon = Widgets.label(lock, "Icon", Glyphs.ActionIcon.lock, 22, UDim2.fromScale(1, 0.6), nil, true)
	lockIcon.ZIndex = 9
	local lockText = Widgets.label(lock, "Level", "", 18, UDim2.fromScale(1, 0.4), UDim2.fromScale(0, 0.55), true)
	lockText.ZIndex = 9

	local pips: { Frame } = {}
	if slot == "dodge" then
		for i = 1, Skills.Dodge.charges do
			local pip = Widgets.frame(toy.button, "Pip" .. i, UDim2.fromOffset(12, 12), nil, Theme.Cyan)
			pip.Position = UDim2.new(0.5, (i - (Skills.Dodge.charges + 1) / 2) * 16 - 6, 1, 2)
			pip.ZIndex = 6
			Widgets.corner(pip, 0.5)
			Widgets.stroke(pip)
			pips[i] = pip
		end
	end

	return {
		slot = slot,
		toy = toy,
		sweep = sweep,
		lock = lock,
		lockText = lockText,
		cd = cd,
		glow = glow,
		glowTween = nil,
		pips = pips,
		aimDot = nil,
		keyChip = nil,
		keyLabel = nil,
		size = sizePx,
		unlocked = true,
		lastShown = -1,
		cooling = false,
	}
end

local function stopGlow(b: ActionButton)
	if b.glowTween then
		b.glowTween:Cancel()
		b.glowTween = nil
	end
	b.glow.BackgroundTransparency = 1
end

local function startGlow(b: ActionButton)
	stopGlow(b)
	b.glow.BackgroundTransparency = 0.2
	local looping = TweenService:Create(
		b.glow,
		TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundTransparency = 0.85 }
	)
	looping:Play()
	b.glowTween = looping
end

-- Touch: press on touch-down, drag skills to aim, release casts (InputController decides).
local function wireTouch(b: ActionButton)
	local active: InputObject? = nil
	local startPos = Vector2.zero
	local dragged = false
	local dragAim = b.slot == "skill1" or b.slot == "skill2"

	if dragAim then
		local dot = Widgets.frame(b.toy.button, "AimDot", UDim2.fromOffset(22, 22), nil, Theme.Cyan)
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.Visible = false
		dot.ZIndex = 10
		Widgets.corner(dot, 0.5)
		Widgets.stroke(dot)
		b.aimDot = dot
	end

	local function finish(input: InputObject)
		if active ~= input then
			return
		end
		active = nil
		b.toy.setPressed(false)
		if b.aimDot then
			b.aimDot.Visible = false
		end
		local Input = controller("InputController")
		if Input == nil then
			return
		end
		local p = input.Position
		local delta = Vector2.new(p.X, p.Y) - startPos
		if dragAim and delta.Magnitude >= DRAG_MIN then
			local root = heroRoot()
			local camera = Workspace.CurrentCamera
			if root and camera then
				-- Screen drag -> camera-relative ground direction (up on screen = away from camera).
				local look = camera.CFrame.LookVector
				local right = camera.CFrame.RightVector
				local fwd = Vector2.new(look.X, look.Z)
				local rgt = Vector2.new(right.X, right.Z)
				fwd = if fwd.Magnitude > 1e-3 then fwd.Unit else Vector2.new(0, -1)
				rgt = if rgt.Magnitude > 1e-3 then rgt.Unit else Vector2.new(1, 0)
				local dir = rgt * delta.X - fwd * delta.Y
				local reach = math.clamp(delta.Magnitude / DRAG_MAX, 0, 1) * castRangeFor(b.slot)
				local world = if dir.Magnitude > 1e-3 then dir.Unit * reach else Vector2.zero
				Input.pressAt(b.slot, root.Position.X + world.X, root.Position.Z + world.Y)
				return
			end
		end
		if dragged and Input.cancel then
			-- Dragged out and back onto the button: cancel (01 §4).
			Input.cancel(b.slot)
		else
			Input.release(b.slot)
		end
	end

	trove:Connect(b.toy.button.InputBegan, function(input: InputObject)
		local t = input.UserInputType
		if t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton1 then
			return
		end
		if active ~= nil or not b.unlocked then
			if not b.unlocked then
				playSound("UIInvalid")
				Widgets.wiggle(b.toy.button)
			end
			return
		end
		active = input
		startPos = Vector2.new(input.Position.X, input.Position.Y)
		dragged = false
		b.toy.setPressed(true)
		stopGlow(b)
		local Input = controller("InputController")
		if Input then
			Input.press(b.slot)
		end
	end)
	trove:Connect(UserInputService.InputChanged, function(input: InputObject)
		if input ~= active or not dragAim or b.aimDot == nil then
			return
		end
		local delta = Vector2.new(input.Position.X, input.Position.Y) - startPos
		if delta.Magnitude >= DRAG_MIN then
			dragged = true
			local clamped = if delta.Magnitude > DRAG_MAX then delta.Unit * DRAG_MAX else delta
			local r = b.size / 2
			b.aimDot.Position = UDim2.fromOffset(r + clamped.X * (r / DRAG_MAX), r + clamped.Y * (r / DRAG_MAX))
			b.aimDot.Visible = true
		else
			b.aimDot.Visible = false
		end
	end)
	trove:Connect(UserInputService.InputEnded, finish)
end

local function refreshLocks()
	for _, set in { touchButtons, pcButtons } do
		for slot, b in set do
			local unlocked = ClientState.isUnlocked(slot)
			if unlocked ~= b.unlocked then
				b.unlocked = unlocked
				b.lock.Visible = not unlocked
				if unlocked then
					Widgets.pop(b.toy.button, 0.3)
				else
					stopGlow(b)
				end
			end
			b.lockText.Text = string.format("Lv %d", unlockLevel(slot))
		end
	end
end

local function updateButton(b: ActionButton, Input: any)
	if not b.unlocked then
		b.sweep.set(0)
		b.cd.Visible = false
		return
	end
	local remaining, total = Input.getCooldown(b.slot)
	local fraction = if total > 0 then remaining / total else 0
	b.sweep.set(fraction)
	local show = if remaining > 0 and remaining < UI.Cooldown.bigNumberBelow then math.ceil(remaining) else 0
	if show ~= b.lastShown then
		b.lastShown = show
		b.cd.Visible = show > 0
		if show > 0 then
			b.cd.Text = tostring(show)
		end
	end
	local cooling = remaining > 0
	if b.cooling and not cooling and b.slot ~= "attack" then
		Widgets.pop(b.toy.button, 0.15) -- ready again
		if b.slot ~= "dodge" then
			playSound("CooldownReady")
		end
	end
	b.cooling = cooling
	if #b.pips > 0 then
		local charges = Input.getDodgeCharges()
		for i, pip in b.pips do
			pip.BackgroundColor3 = if charges >= i then Theme.Cyan else Theme.Disabled
		end
	end
end

local function activeSet(): { [string]: ActionButton }
	return if inputKind() == "Touch" then touchButtons else pcButtons
end

local function refreshButtonSet()
	local touch = inputKind() == "Touch"
	touchRoot.Visible = combatVisible and touch
	pcRoot.Visible = combatVisible and not touch
	local kind = inputKind()
	for slot, b in pcButtons do
		if b.keyLabel and b.keyChip then
			local key = Glyphs.keyFor(slot, kind) or ""
			b.keyLabel.Text = key
			b.keyChip.Size = UDim2.fromOffset(math.max(30, #key * 11 + 14), 26)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Build

local function buildTopLeft()
	local root =
		Widgets.frame(canvas, "TopLeft", UDim2.fromOffset(HEALTH_WIDTH + 60, 140), UDim2.fromOffset(EDGE, EDGE))
	local heart =
		Widgets.label(root, "Heart", Glyphs.ActionIcon.heart, 30, UDim2.fromOffset(36, HEALTH_HEIGHT), nil, true)
	heart.TextColor3 = Theme.Health
	healthBar = Widgets.bar(
		root,
		"Health",
		UDim2.fromOffset(HEALTH_WIDTH, HEALTH_HEIGHT),
		UDim2.fromOffset(40, 0),
		Theme.Health,
		20
	)

	levelCircle =
		Widgets.frame(root, "Level", UDim2.fromOffset(40, 40), UDim2.fromOffset(0, HEALTH_HEIGHT + 6), Theme.Cyan)
	Widgets.corner(levelCircle, 0.5)
	Widgets.stroke(levelCircle, 3)
	levelLabel = Widgets.label(levelCircle, "Text", "1", 20, UDim2.fromScale(1, 1), nil, true)
	xpBar =
		Widgets.bar(root, "Xp", UDim2.fromOffset(XP_WIDTH, 14), UDim2.fromOffset(46, HEALTH_HEIGHT + 19), Theme.Xp, 12)
	xpBar.text.Visible = false

	powerFrame = Widgets.frame(root, "Power", UDim2.fromOffset(200, 34), UDim2.fromOffset(0, HEALTH_HEIGHT + 52))
	powerLabel = Widgets.label(powerFrame, "Value", "⚡ 0", 26, UDim2.fromOffset(140, 34), nil, true)
	powerLabel.TextXAlignment = Enum.TextXAlignment.Left
	powerLabel.TextColor3 = Theme.Gold
	powerArrow = Widgets.label(powerFrame, "Up", "▲", 24, UDim2.fromOffset(40, 34), UDim2.fromOffset(140, 0), true)
	powerArrow.TextColor3 = Theme.Better
	powerArrow.Visible = false
	powerFrame.Visible = false
end

local function buildBag()
	bagToy = Widgets.toyButton(
		canvas,
		"Bag",
		UDim2.fromOffset(BAG_SIZE, BAG_SIZE),
		UDim2.new(1, -EDGE - BAG_SIZE, 0, EDGE),
		Theme.Parchment,
		Glyphs.ActionIcon.bag,
		36
	)
	bagBadge = Widgets.frame(bagToy.button, "Badge", UDim2.fromOffset(28, 28), UDim2.new(1, -16, 0, -10), Theme.Better)
	bagBadge.ZIndex = 6
	Widgets.corner(bagBadge, 0.5)
	Widgets.stroke(bagBadge)
	local arrow = Widgets.label(bagBadge, "Arrow", "▲", 16, UDim2.fromScale(1, 1), nil, true)
	arrow.ZIndex = 7
	bagBadge.Visible = false
	trove:Connect(bagToy.button.Activated, function()
		playSound("UIClick")
		local Bag = controller("BagController")
		if Bag and Bag.toggle then
			Bag.toggle()
		end
	end)
end

local function buildBoss()
	bossFrame =
		Widgets.frame(canvas, "Boss", UDim2.fromOffset(BOSS_WIDTH, 62), UDim2.new(0.5, -BOSS_WIDTH / 2, 0, EDGE - 6))
	bossName = Widgets.label(bossFrame, "Name", "", 24, UDim2.new(1, 0, 0, 28), nil, true)
	bossBar = Widgets.bar(bossFrame, "Bar", UDim2.new(1, 0, 0, 24), UDim2.fromOffset(0, 32), Theme.Boss, 16)
	bossBar.text.Visible = false
	bossNotches = Widgets.frame(bossBar.frame, "Notches", UDim2.fromScale(1, 1))
	bossNotches.ZIndex = 4
	bossFrame.Visible = false
end

local function buildTouchButtons()
	touchRoot = Widgets.frame(canvas, "TouchButtons", UDim2.fromScale(1, 1))
	local attackSize = UI.TouchButtons.attack
	local center = Vector2.new(-EDGE - attackSize / 2 - 8, -EDGE - attackSize / 2 - 8)
	touchButtons.attack = newActionButton(touchRoot, "attack", attackSize, center, true)
	for slot, deg in ARC_ANGLES do
		local a = math.rad(deg)
		local c = center + Vector2.new(math.cos(a), -math.sin(a)) * ARC_RADIUS
		touchButtons[slot] = newActionButton(touchRoot, slot, UI.TouchButtons.skill, c, true)
	end
	touchButtons.dodge = newActionButton(touchRoot, "dodge", UI.TouchButtons.dodge, center + DODGE_OFFSET, true)
	for _, b in touchButtons do
		wireTouch(b)
	end
end

local function buildPcBar()
	local count = #Glyphs.ActionOrder
	local spacing = UI.TouchButtons.spacing
	local width = count * PC_BUTTON + (count - 1) * spacing
	pcRoot = Widgets.frame(
		canvas,
		"PcBar",
		UDim2.fromOffset(width, PC_BUTTON + 30),
		UDim2.new(0.5, -width / 2, 1, -EDGE - PC_BUTTON - 30)
	)
	for i, slot in Glyphs.ActionOrder do
		local x = (i - 1) * (PC_BUTTON + spacing) + PC_BUTTON / 2
		local b = newActionButton(pcRoot, slot, PC_BUTTON, Vector2.new(x, 26 + PC_BUTTON / 2), false)
		local chip, glyph = Widgets.keyChip(pcRoot, slot .. "Key", "", 16)
		chip.AnchorPoint = Vector2.new(0.5, 0)
		chip.Position = UDim2.fromOffset(x, 0)
		chip.ZIndex = 4
		b.keyChip = chip
		b.keyLabel = glyph
		pcButtons[slot] = b
		-- Clicking the bar works like the key (InputController casts at once on PC).
		trove:Connect(b.toy.button.MouseButton1Down, function()
			local Input = controller("InputController")
			if Input and b.unlocked then
				Input.press(slot)
			elseif not b.unlocked then
				playSound("UIInvalid")
			end
		end)
		trove:Connect(b.toy.button.MouseButton1Up, function()
			local Input = controller("InputController")
			if Input then
				Input.release(slot)
			end
		end)
	end
end

local function buildAdventure()
	adventureToy = Widgets.toyButton(
		canvas,
		"Adventure",
		UDim2.fromOffset(190, 72),
		UDim2.new(1, -EDGE - 190, 1, -EDGE - 76),
		Theme.Cyan,
		"Adventure!",
		26
	)
	adventureToy.label.TextColor3 = Theme.Ink
	local st = adventureToy.label:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
	adventureToy.button.Visible = false

	local stand = Zones.HubStub.mapStand
	local function nearStand(): boolean
		local root = heroRoot()
		if root == nil then
			return false
		end
		local dx, dz = root.Position.X - stand[1], root.Position.Z - stand[2]
		return dx * dx + dz * dz <= MAP_NEAR * MAP_NEAR
	end
	local function startAdventure()
		adventureArmed = false
		task.spawn(function()
			local ok, result = pcall(function()
				return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.StartZone, Zones.ArenaReplay.id)
			end)
			if not ok or type(result) ~= "table" or not result.ok then
				showToast(UI.Toasts.teleportFail, Glyphs.ActionIcon.info)
			end
		end)
	end

	trove:Connect(adventureToy.button.Activated, function()
		playSound("UIClick")
		-- The server only accepts StartZone at the stand, so never send it from afar.
		if nearStand() then
			startAdventure()
			return
		end
		local root = heroRoot()
		local character = localPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if root == nil or humanoid == nil then
			return
		end
		-- First press walks to the Map (05 §4.5); arriving starts the adventure by itself.
		adventureArmed = true
		humanoid:MoveTo(Vector3.new(stand[1], root.Position.Y, stand[2] + 4))
		local conn: RBXScriptConnection? = nil
		conn = humanoid.MoveToFinished:Connect(function(reached: boolean)
			if conn then
				conn:Disconnect()
			end
			if not reached then
				adventureArmed = false -- walked off or got stuck: wait for a new press
			end
		end)
	end)
	-- Only does work while armed (a walk to the stand is in progress).
	trove:Connect(RunService.Heartbeat, function()
		if adventureArmed and nearStand() then
			startAdventure()
		end
	end)
end

local function buildOverlay()
	local overlayGui, oc, stopScale = Widgets.screenGui("HUDOverlay", 15)
	trove:Add(stopScale)
	trove:Add(overlayGui)
	promptAnchor = Widgets.frame(oc, "PromptAnchor", UDim2.fromOffset(620, 64), UDim2.new(0.5, -310, 0, EDGE))
	toastHost = Widgets.frame(oc, "Toasts", UDim2.fromOffset(520, 60), UDim2.new(0.5, -260, 0, EDGE + 76))

	deathLabel = Widgets.label(oc, "Death", "", 30, UDim2.fromOffset(400, 44), UDim2.new(0.5, -200, 0.3, 0), true)
	deathLabel.Visible = false
end

local function buildLowHealth()
	lowHealthEdge = Widgets.frame(canvas, "LowHealth", UDim2.fromScale(1, 1))
	lowHealthEdge.ZIndex = 0
	lowHealthStroke = Widgets.stroke(lowHealthEdge, 14, Theme.Danger, 1)
	lowHealthEdge.Visible = false
end

---------------------------------------------------------------------------------------------
-- Live updates

local function setLowHealth(on: boolean)
	if on == lowHealthEdge.Visible then
		return
	end
	lowHealthEdge.Visible = on
	if lowHealthTween then
		lowHealthTween:Cancel()
		lowHealthTween = nil
	end
	if on then
		lowHealthStroke.Transparency = 0.2
		local t = TweenService:Create(
			lowHealthStroke,
			TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Transparency = 0.8 }
		)
		t:Play()
		lowHealthTween = t
	end
end

local function refreshHealth()
	local s = ClientState.stats
	local maxHp = math.max(1, s.maxHealth)
	local hp = math.clamp(s.hp, 0, maxHp)
	healthBar.set(hp / maxHp, tostring(math.ceil(hp)))
	setLowHealth(hp > 0 and hp / maxHp < LOW_HEALTH)
end

local function refreshXp()
	local s = ClientState.stats
	levelLabel.Text = tostring(s.level)
	xpBar.set(if s.xpToNext > 0 then s.xp / s.xpToNext else 1)
end

local function refreshPower()
	local visible = ItemInfo.equipTaught()
	local target = ClientState.stats.power
	if not visible then
		powerFrame.Visible = false
		return
	end
	local firstShow = not powerFrame.Visible
	powerFrame.Visible = true
	if shownPower == target and not firstShow then
		return
	end
	local from = if firstShow or shownPower < 0 then 0 else shownPower
	local rose = target > from
	shownPower = target
	if cancelPowerCount then
		cancelPowerCount()
	end
	cancelPowerCount = Widgets.countUp(powerLabel, from, target, UI.CountUpSeconds, function(n: number): string
		return Glyphs.ActionIcon.power .. " " .. tostring(n)
	end)
	if firstShow then
		Widgets.pop(powerFrame, 0.35)
	end
	if rose and powerFlashPending then
		powerFlashPending = false
		powerArrow.Visible = true
		Widgets.pop(powerArrow, 0.4)
		task.delay(UI.PowerFlashSeconds, function()
			powerArrow.Visible = false
		end)
	end
end

local function refreshBagBadge()
	bagBadge.Visible = ItemInfo.bagHasUpgrade()
	bagToy.button.Visible = ClientState.isUnlocked("bag")
end

local function setBossNotches(phases: { number })
	bossNotches:ClearAllChildren()
	for i, fraction in phases do
		if i > 1 and fraction > 0 and fraction < 1 then
			local notch = Widgets.frame(
				bossNotches,
				"Notch" .. i,
				UDim2.new(0, 4, 1, 6),
				UDim2.new(fraction, -2, 0, -3),
				Theme.Ink
			)
			notch.ZIndex = 4
		end
	end
end

local function layoutTop()
	-- The prompt slot sits under the boss bar during bosses (05 §4.2).
	local y = if bossFrame.Visible then EDGE + 66 else EDGE
	promptAnchor.Position = UDim2.new(0.5, -310, 0, y)
	toastHost.Position = UDim2.new(0.5, -260, 0, y + 76)
end

local function onHeartbeat(dt: number)
	local Input = controller("InputController")
	if Input and combatVisible then
		for _, b in activeSet() do
			updateButton(b, Input)
		end
	end
	if bossEntityId ~= 0 then
		bossPollAccumulator += dt
		if bossPollAccumulator >= BOSS_POLL then
			bossPollAccumulator = 0
			local Renderer = controller("EntityRenderer")
			if Renderer and Renderer.getTargets then
				local n = Renderer.getTargets(bossTargets)
				for i = 1, n do
					local c = bossTargets[i]
					if c.id == bossEntityId then
						bossBar.set(c.hp)
						break
					end
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Toasts (05 §8: 1 visible, 3 queued, priority Boss/Legendary > Unlock > the rest)

local function priorityOf(icon: string?): number
	if icon == Glyphs.ActionIcon.boss or icon == "boss" or icon == "legendary" then
		return 3
	elseif icon == Glyphs.ActionIcon.unlock or icon == "unlock" then
		return 2
	end
	return 1
end

local function iconText(icon: string?): string
	if icon == nil or icon == "" then
		return Glyphs.ActionIcon.info
	end
	local mapped = (Glyphs.ActionIcon :: any)[icon]
	return if type(mapped) == "string" then mapped else icon
end

local function runToasts()
	if toastRunning then
		return
	end
	toastRunning = true
	task.spawn(function()
		while #toastQueue > 0 do
			local entry = table.remove(toastQueue, 1) :: ToastEntry
			local card = Widgets.panel(toastHost, "Toast", UDim2.fromScale(1, 1))
			card.BackgroundColor3 = Theme.Parchment
			card.BackgroundTransparency = 0
			local icon = Widgets.label(card, "Icon", iconText(entry.icon), 30, UDim2.fromOffset(56, 60), nil, true)
			icon.Position = UDim2.fromOffset(6, 0)
			local text =
				Widgets.label(card, "Text", entry.text, 24, UDim2.new(1, -72, 1, 0), UDim2.fromOffset(62, 0), true)
			text.TextColor3 = Theme.TextOnParchment
			text.TextXAlignment = Enum.TextXAlignment.Left
			local st = text:FindFirstChildOfClass("UIStroke")
			if st then
				st.Enabled = false
			end
			card.Position = UDim2.fromOffset(0, -20)
			Widgets.tween(card, 0.2, { Position = UDim2.new() }, Enum.EasingStyle.Back)
			Widgets.pop(card, 0.1)
			task.wait(UI.Toast.seconds)
			Widgets.tween(card, 0.2, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, -12) })
			task.wait(0.2)
			card:Destroy()
		end
		toastRunning = false
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function HUDController.getSlotButton(slotKey: string): GuiObject?
	local b = activeSet()[slotKey]
	if b == nil or not combatVisible then
		return nil
	end
	return b.toy.button
end

function HUDController.getBagButton(): GuiObject
	return bagToy.button
end

function HUDController.getPromptAnchor(): GuiObject
	return promptAnchor
end

function HUDController.pulse(slotKey: string)
	for _, set in { touchButtons, pcButtons } do
		local b = set[slotKey]
		if b then
			startGlow(b)
			Widgets.pop(b.toy.button, 0.3)
		end
	end
end

function HUDController.toast(text: string, icon: string?)
	local entry: ToastEntry = { text = text, icon = icon, priority = priorityOf(icon) }
	if #toastQueue >= UI.Toast.maxQueued then
		-- Full: the new toast only gets in by pushing out a lower-priority one.
		local lowestIdx, lowest = 0, math.huge
		for i, e in toastQueue do
			if e.priority <= lowest then
				lowestIdx, lowest = i, e.priority
			end
		end
		if entry.priority <= lowest then
			return
		end
		table.remove(toastQueue, lowestIdx)
	end
	local at = #toastQueue + 1
	for i, e in toastQueue do
		if entry.priority > e.priority then
			at = i
			break
		end
	end
	table.insert(toastQueue, at, entry)
	runToasts()
end

showToast = HUDController.toast

function HUDController.setCombatHudVisible(on: boolean)
	combatVisible = on
	refreshButtonSet()
	adventureToy.button.Visible = not on
	if not on then
		bossFrame.Visible = false
		bossEntityId = 0
		layoutTop()
	end
end

-- Extension (contract gap): the HUD Power label, so the Bag can fly a number to it if wanted.
function HUDController.getPowerLabel(): GuiObject
	return powerFrame
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function listen()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "health" or what == "stats" or what == "profile" then
			refreshHealth()
		end
		if what == "stats" or what == "level" or what == "profile" then
			refreshXp()
			refreshLocks()
		end
		if what == "stats" or what == "profile" or what == "gear" then
			refreshPower()
		end
		if what == "bag" or what == "gear" or what == "profile" or what == "level" or what == "stats" then
			refreshBagBadge()
		end
		if what == "room" then
			-- StateEvent Room is the one signal for combat on/off (roomId "hub" = off).
			HUDController.setCombatHudVisible(not ClientState.inHub())
		end
	end))
	trove:Add(StateEvents.on(E.Toast, function(ev)
		if type(ev.text) == "string" then
			HUDController.toast(ev.text, if type(ev.icon) == "string" then ev.icon else nil)
		end
	end))
	trove:Add(StateEvents.on(E.BagAdded, function()
		Widgets.wiggle(bagToy.button)
	end))
	trove:Add(StateEvents.on(E.Equipped, function()
		powerFlashPending = true
		refreshPower()
	end))
	trove:Add(StateEvents.on(E.LevelUp, function(ev)
		Widgets.pop(levelCircle, 0.5)
		refreshLocks()
		if type(ev.unlocks) == "table" then
			for _, id in ev.unlocks do
				if table.find(Glyphs.ActionOrder, id) then
					HUDController.pulse(id)
				end
			end
		end
	end))
	trove:Add(StateEvents.on(E.BossStart, function(ev)
		bossEntityId = tonumber(ev.entityId) or 0
		bossName.Text = if type(ev.name) == "string" then ev.name else "Boss"
		setBossNotches(if type(ev.phases) == "table" then ev.phases else {})
		bossBar.set(1)
		bossFrame.Visible = combatVisible
		layoutTop()
		Widgets.pop(bossFrame, 0.15)
	end))
	trove:Add(StateEvents.on(E.BossPhase, function()
		Widgets.pop(bossFrame, 0.25)
		bossBar.fill.BackgroundColor3 = Theme.White
		Widgets.tween(bossBar.fill, 0.4, { BackgroundColor3 = Theme.Boss })
	end))
	trove:Add(StateEvents.on(E.BossEnd, function(ev)
		local id = tonumber(ev.entityId) or 0
		if id ~= bossEntityId then
			return
		end
		bossEntityId = 0
		if ev.defeated then
			bossBar.set(0)
		end
		task.delay(1.5, function()
			if bossEntityId == 0 then
				bossFrame.Visible = false
				layoutTop()
			end
		end)
	end))
	trove:Add(StateEvents.on(E.Died, function(ev)
		local wait = tonumber(ev.respawnIn) or 0
		deathLabel.Text = if wait > 0 then string.format("Back in %d…", math.ceil(wait)) else "Back in a moment…"
		deathLabel.Visible = true
	end))
	trove:Add(StateEvents.on(E.Respawned, function()
		deathLabel.Visible = false
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		adventureArmed = false
	end))
end

function HUDController.Init(reg: Types.Registry)
	registry = reg
	local gui, c, stopScale = Widgets.screenGui("HUD", 5)
	canvas = c
	trove:Add(stopScale)
	trove:Add(gui)
	buildLowHealth()
	buildTopLeft()
	buildBag()
	buildBoss()
	buildTouchButtons()
	buildPcBar()
	buildAdventure()
	buildOverlay()
	-- Start every button as locked; refreshLocks unlocks what the level allows.
	for _, set in { touchButtons, pcButtons } do
		for _, b in set do
			b.unlocked = false
			b.lock.Visible = true
		end
	end
end

function HUDController.Start()
	listen()
	local Input = controller("InputController")
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(function()
			refreshButtonSet()
		end))
	end
	trove:Connect(RunService.Heartbeat, onHeartbeat)
	refreshButtonSet()
	refreshLocks()
	refreshHealth()
	refreshXp()
	refreshPower()
	refreshBagBadge()
	if ClientState.room() ~= "" then
		HUDController.setCombatHudVisible(not ClientState.inHub())
	end
end

function HUDController.Destroy()
	trove:Clean()
end

return HUDController
