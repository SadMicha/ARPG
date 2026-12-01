--!strict
-- The HUD (05 §4, 06 §8; ARCHITECTURE §6.8): Health, level + XP (party / catch-up icons), ⚡ Power,
-- the Bag button, the boss bar, the five action buttons (touch arc or PC/console bar) with cooldown
-- sweeps, locks, uses pips and Spark badges, the prompt anchor the tutorial fills, the toast queue,
-- party portraits with revive state, Lumi's bubble, the travel screen, countdowns, "Still there?"
-- and the hub HUD (Adventure! + story line). Pure view: numbers come from ClientState /
-- StateEvents, presses go to InputController or a Request; the server decides everything.
--
-- [v3] Beta: Vela's Star Count pips on the Attack button, the Lantern chip + Lumi line, the Prism
-- Climb Twist banner / Floor chip + timer / result card, the wordless ending scene (letterbox +
-- sound captions), the Beta label (UI/BetaHud builds those), touch buttons that follow the
-- Settings (size, opacity, left-handed), color-blind repaints and the "Bag full" / sweep bubble.
-- Every word comes from UI/Text so Roblox auto-translation can swap it.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Skills = require(Shared.Config.Skills)
local Progression = require(Shared.Config.Progression)
local Heroes = require(Shared.Config.Heroes)
local Hub = require(Shared.Config.Hub)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Palette = require(Shared.Config.Palette)
local Lumi = require(Shared.Config.Lumi)
local Climb = require(Shared.Config.Climb)
local Coralcrest = require(Shared.Config.Coralcrest)
local LanternConfig = require(Shared.Config.Lantern)
local SparksConfig = require(Shared.Config.Sparks)
local AssetIds = require(Shared.Assets.AssetIds)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local Scale = require(UIFolder.Scale)
local ItemInfo = require(UIFolder.ItemInfo)
local Text = require(UIFolder.Text)
local BetaHud = require(UIFolder.BetaHud)

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local K = {
	EDGE = 16, -- px from the safe-area edge
	HEALTH_WIDTH = 300,
	HEALTH_HEIGHT = 30,
	XP_WIDTH = 240,
	BAG_SIZE = 72,
	BOSS_WIDTH = 440,
	ARC_RADIUS = 105, -- skill arc around the Attack button
	ARC_ANGLES = { skill1 = 160, skill2 = 120, super = 80 } :: { [string]: number }, -- degrees, 0 = right, 90 = up
	DODGE_OFFSET = Vector2.new(-185, 10), -- from the Attack button center
	PC_BUTTON = 60,
	DRAG_MIN = 18, -- px before a touch skill press becomes drag-to-aim (01 §4)
	DRAG_MAX = 110, -- px of drag that maps to the full cast range
	LOW_HEALTH = 0.3, -- edge pulse below this Health fraction
	BOSS_POLL = 0.1,
	PARTY_ROW_W = 230,
	PARTY_ROW_H = 40,
	PARTY_POLL = 0.25, -- seconds between ally Health reads
	RING_STALE = 1, -- seconds without a ReviveRing update = the ring is gone
	LUMI_SECONDS = 4.5, -- default bubble time (Lumi lines are skippable by moving)
	LUMI_MOVE_GRACE = 0.6, -- moving only skips the bubble after this long
	LUMI_DEDUPE = 1.5, -- HubController may forward the same LumiLine we already showed
	TRAVEL_MAX_SECONDS = 12, -- the travel screen never stays up longer than this on its own
	TRAVEL_MIN_SECONDS = 1.2,
	MAX_USES_PIPS = 3,
	-- One tip per travel screen (06 §14: biome image + one tip). ≤ 8 words each (UI/Text keys).
	GOLD_PILL_W = 150, -- HUD Gold pill width
	TRAVEL_TIPS = { "tip1", "tip2", "tip3", "tip4", "tip5", "tip6", "tip7", "tip8" },
	MAX_STAR_PIPS = 5, -- Star Count: every 5th Attack (4 with the Faster Count Spark)
	TOUCH_CLUSTER = Vector2.new(400, 330), -- area the touch buttons live in (scaled by button size)
	JUMP_ROOM = 100, -- touch: Roblox's jump button needs the bottom-right corner (hub jumping is on)
	COMPACT_H = 450, -- canvas points: below this the HUD uses its compact layout (short phones)
	COMPACT_SCALE = 0.78, -- top-left cluster size on short phones (read-only info, not touch targets)
}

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
	usesPips: { Frame },
	sparkBadge: TextLabel,
	sparkTween: Tween?,
	sparkState: string,
	aimDot: Frame?,
	keyChip: Frame?,
	keyLabel: TextLabel?,
	starPips: { Frame },
	center: Vector2,
	size: number,
	unlocked: boolean,
	lastShown: number,
	cooling: boolean,
}

type ToastEntry = { text: string, icon: string?, priority: number }

type PartyRow = {
	frame: Frame,
	portrait: Frame,
	portraitIcon: TextLabel,
	name: TextLabel,
	bar: Widgets.Bar,
	flag: TextLabel,
	ring: TextLabel,
	lantern: TextLabel,
	userId: number,
}

type Ring = { x: number, z: number, secondsLeft: number, progress: number, seenAt: number }

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

-- Every HUD instance the build functions create (filled in by HUDController.init).
type UiRefs = {
	canvas: Frame,
	healthBar: Widgets.Bar,
	xpBar: Widgets.Bar,
	levelLabel: TextLabel,
	levelCircle: Frame,
	powerFrame: Frame,
	powerLabel: TextLabel,
	powerArrow: TextLabel,
	bagToy: Widgets.ToyButton,
	bagBadge: Frame,
	bossFrame: Frame,
	bossBar: Widgets.Bar,
	bossName: TextLabel,
	bossNotches: Frame,
	promptAnchor: Frame,
	toastHost: Frame,
	lowHealthEdge: Frame,
	lowHealthStroke: UIStroke,
	deathLabel: TextLabel,
	touchRoot: Frame,
	pcRoot: Frame,
	adventureToy: Widgets.ToyButton,
	storyLabel: TextLabel,
	goldPill: Frame,
	goldLabel: TextLabel,
	xpPartyIcon: TextLabel,
	xpCatchUpIcon: TextLabel,
	partyRoot: Frame,
	partyRows: { PartyRow },
	reviveChip: Frame,
	reviveText: TextLabel,
	reviveBar: Widgets.Bar,
	lumiFrame: Frame,
	lumiText: TextLabel,
	countdownLabel: TextLabel,
	afkBubble: Frame,
	afkText: TextLabel,
	travelScreen: Frame,
	travelTitle: TextLabel,
	travelTip: TextLabel,
	travelImage: ImageLabel,
	travelCrystal: Frame,
	travelRetry: Widgets.ToyButton,
	bonusFrame: Frame,
	bonusIcon: TextLabel,
	bonusTitle: TextLabel,
	bonusTimer: TextLabel,
	bonusBar: Widgets.Bar,
	overlayCanvas: Frame,
	touchCluster: Frame,
	touchScale: UIScale,
	betaHud: BetaHud.BetaHud,
}
local Ui: UiRefs = { partyRows = {} } :: any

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
local sparkOverrides: { [string]: string } = {} -- setSparkBadge from SparkController wins until the next refresh
local rings: { [number]: Ring } = {} -- userId -> latest ReviveRing
local partyPollAccumulator = 0
local lumiShownAt = 0
local lumiLastText = ""
local lumiToken = 0
local countdownToken = 0
local travelToken = 0
local travelShownAt = 0
local retryFn: (() -> ())? = nil
local bonusToken = 0
local tipIndex = 0

local starCount = 0 -- Vela's Attack shots since the last Star Bolt (predicted; CombatMarks resyncs)
local lanternWasOn = false
local endingSeenThisSession = false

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
	Widgets.setIcon(toy.label, slot, 0.7)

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
	Widgets.setIcon(lockIcon, "lock")
	local lockText = Widgets.label(lock, "Level", "", 18, UDim2.fromScale(1, 0.4), UDim2.fromScale(0, 0.55), true)
	lockText.ZIndex = 9

	-- ✦ = a Spark is picked for this skill, "!" = one waits (02 §3, 05 §8 "no ! spam").
	local sparkBadge =
		Widgets.label(toy.button, "Spark", "", 18, UDim2.fromOffset(26, 26), UDim2.fromOffset(-6, -6), true)
	sparkBadge.ZIndex = 11
	sparkBadge.Visible = false

	-- "uses" pips for multi-use skills (Double Leap, Two Mines); built once, shown when max > 1.
	local usesPips: { Frame } = {}
	if slot ~= "dodge" and slot ~= "attack" then
		for i = 1, K.MAX_USES_PIPS do
			local pip = Widgets.frame(toy.button, "Use" .. i, UDim2.fromOffset(10, 10), nil, Theme.White)
			pip.ZIndex = 6
			pip.Visible = false
			Widgets.corner(pip, 0.5)
			Widgets.stroke(pip)
			usesPips[i] = pip
		end
	end

	-- Star Count (Vela's Special): a row of small stars over the Attack button.
	local starPips: { Frame } = {}
	if slot == "attack" then
		for i = 1, K.MAX_STAR_PIPS do
			local pip = Widgets.frame(toy.button, "Star" .. i, UDim2.fromOffset(12, 12), nil, Theme.Disabled)
			pip.Position = UDim2.new(0.5, (i - (K.MAX_STAR_PIPS + 1) / 2) * 15 - 6, 0, -16)
			pip.Rotation = 45
			pip.ZIndex = 6
			pip.Visible = false
			Widgets.stroke(pip)
			starPips[i] = pip
		end
	end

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
		usesPips = usesPips,
		sparkBadge = sparkBadge,
		sparkTween = nil,
		sparkState = "none",
		aimDot = nil,
		keyChip = nil,
		keyLabel = nil,
		starPips = starPips,
		center = center,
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
		if dragAim and delta.Magnitude >= K.DRAG_MIN then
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
				local reach = math.clamp(delta.Magnitude / K.DRAG_MAX, 0, 1) * castRangeFor(b.slot)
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
		if delta.Magnitude >= K.DRAG_MIN then
			dragged = true
			local clamped = if delta.Magnitude > K.DRAG_MAX then delta.Unit * K.DRAG_MAX else delta
			local r = b.size / 2
			b.aimDot.Position = UDim2.fromOffset(r + clamped.X * (r / K.DRAG_MAX), r + clamped.Y * (r / K.DRAG_MAX))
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
			b.lockText.Text = Text.f("lvN", unlockLevel(slot))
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
	if #b.usesPips > 0 and Input.getUses then
		local left, max = Input.getUses(b.slot)
		local shown = if max > 1 then math.min(max, K.MAX_USES_PIPS) else 0
		for i, pip in b.usesPips do
			pip.Visible = i <= shown
			if i <= shown then
				pip.Position = UDim2.new(0.5, (i - (shown + 1) / 2) * 13 - 5, 1, 1)
				pip.BackgroundColor3 = if left >= i then Theme.White else Theme.Disabled
			end
		end
	end
end

local function paintSparkBadge(b: ActionButton, state: string)
	if b.sparkState == state then
		return
	end
	b.sparkState = state
	if b.sparkTween then
		b.sparkTween:Cancel()
		b.sparkTween = nil
	end
	b.sparkBadge.Rotation = 0
	if state == "picked" then
		Widgets.setIcon(b.sparkBadge, "spark")
		b.sparkBadge.TextColor3 = Theme.Cyan
		b.sparkBadge.Visible = true
	elseif state == "waiting" then
		Widgets.setIcon(b.sparkBadge, "!")
		b.sparkBadge.TextColor3 = Theme.Gold
		b.sparkBadge.Visible = true
		-- A slow wobble so the "!" is noticed without flashing (05 §7 motion).
		local t = TweenService:Create(
			b.sparkBadge,
			TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Rotation = 14 }
		)
		t:Play()
		b.sparkTween = t
	else
		b.sparkBadge.Visible = false
	end
end

-- Badge state per skill slot from the profile mirror: picked beats waiting beats none.
local function sparkStateFor(slot: string): string
	local override = sparkOverrides[slot]
	if override then
		return override
	end
	local hero = ClientState.hero()
	local pick = hero and hero.sparks[slot]
	if pick == "A" or pick == "B" then
		return "picked"
	end
	if table.find(ClientState.sparkOffer(), slot) then
		return "waiting"
	end
	return "none"
end

local function refreshSparkBadges()
	for _, set in { touchButtons, pcButtons } do
		for slot, b in set do
			if slot ~= "dodge" then
				paintSparkBadge(b, if b.unlocked then sparkStateFor(slot) else "none")
			end
		end
	end
end

local function activeHeroId(): string
	local profile = ClientState.get()
	return if profile then profile.activeHero else Heroes.Starting
end

-- Skill buttons follow the active hero (Brann's hammer, Mox's wrench).
local function refreshSkillIcons()
	local heroId = activeHeroId()
	for _, set in { touchButtons, pcButtons } do
		for slot, b in set do
			if slot ~= "dodge" then
				Widgets.setIcon(b.toy.label, Glyphs.skillKey(heroId, slot), 0.7)
			end
		end
	end
end

local function activeSet(): { [string]: ActionButton }
	return if inputKind() == "Touch" then touchButtons else pcButtons
end

local function refreshButtonSet()
	local touch = inputKind() == "Touch"
	Ui.touchRoot.Visible = combatVisible and touch
	Ui.pcRoot.Visible = combatVisible and not touch
	local kind = inputKind()
	for slot, b in pcButtons do
		if b.keyLabel and b.keyChip then
			local key = Glyphs.keyFor(slot, kind) or ""
			b.keyLabel.Text = key
			b.keyChip.Size = UDim2.fromOffset(math.max(30, #key * 11 + 14), 26)
		end
	end
end

local function setting(key: string): any
	local p = ClientState.get()
	local value = if p then (p.settings :: any)[key] else nil
	if value == nil then
		value = (UI.Settings.Defaults :: any)[key]
	end
	return value
end

-- [v3] Touch buttons follow Settings > Controls: size S/M/L (UI.Settings.buttonScale) and opacity.
-- The cluster is anchored at its corner, so scaling keeps the buttons in reach of the thumb.
-- Never mirrored: the default PlayerModule thumbstick always owns the left half of the screen, so
-- left-side buttons would sit on top of it. The saved leftHanded value waits for a custom joystick.
local function layoutTouch()
	local mirrored = false
	local scale = (UI.Settings.buttonScale :: any)[tostring(setting("buttonSize"))] or 1
	local opacity = math.clamp(tonumber(setting("buttonOpacity")) or 1, 0.05, 1)
	Ui.touchCluster.AnchorPoint = if mirrored then Vector2.new(0, 1) else Vector2.new(1, 1)
	Ui.touchCluster.Position = if mirrored then UDim2.fromScale(0, 1) else UDim2.fromScale(1, 1)
	Ui.touchScale.Scale = scale
	local fade = 1 - opacity
	for _, b in touchButtons do
		local half = b.size / 2
		local x = if mirrored then -b.center.X - half else b.center.X - half
		local pos = UDim2.new(if mirrored then 0 else 1, x, 1, b.center.Y - half)
		b.toy.button.Position = pos
		b.glow.Position = pos - UDim2.fromOffset(11, 11)
		b.toy.face.BackgroundTransparency = fade
		b.toy.base.BackgroundTransparency = fade
		IconText.fade(b.toy.label, fade * 0.6)
		b.toy.stroke.Transparency = fade * 0.6
		local baseStroke = b.toy.base:FindFirstChildOfClass("UIStroke")
		if baseStroke then
			baseStroke.Transparency = fade * 0.6
		end
	end
end

-- Star Count every N shots: Heroes.vela.special.every, or the Faster Count Spark's `every`.
local function starEvery(): number
	local def = (Heroes :: any)[activeHeroId()]
	local special = def and def.special
	if special == nil or special.id ~= "StarCount" then
		return 0
	end
	local every = tonumber(special.every) or K.MAX_STAR_PIPS
	local hero = ClientState.hero()
	local pick = hero and hero.sparks.special
	local sparks = (SparksConfig :: any)[activeHeroId()]
	local option = sparks and sparks.special and pick and sparks.special[pick]
	if option and option.set and tonumber(option.set.every) then
		every = tonumber(option.set.every) :: number
	end
	return math.clamp(math.floor(every), 1, K.MAX_STAR_PIPS)
end

local function refreshStars()
	local every = if ClientState.isUnlocked("attack") then starEvery() else 0
	if every > 0 then
		starCount = starCount % every
	end
	for _, set in { touchButtons, pcButtons } do
		local b = set.attack
		if b then
			for i, pip in b.starPips do
				pip.Visible = i <= every
				pip.BackgroundColor3 = if i <= starCount then Theme.Gold else Theme.Disabled
			end
		end
	end
end

local function onAttackCast()
	local every = starEvery()
	if every == 0 then
		return
	end
	starCount += 1
	if starCount >= every then
		-- This shot was the Star Bolt: flash the row, start again.
		starCount = 0
		for _, set in { touchButtons, pcButtons } do
			local b = set.attack
			if b then
				Widgets.pop(b.toy.button, 0.2)
			end
		end
	end
	refreshStars()
end

---------------------------------------------------------------------------------------------
-- Build

local function buildTopLeft()
	local root = Widgets.frame(
		Ui.canvas,
		"TopLeft",
		UDim2.fromOffset(K.HEALTH_WIDTH + 60, 180),
		UDim2.fromOffset(K.EDGE, K.EDGE)
	)
	local heart =
		Widgets.label(root, "Heart", Glyphs.ActionIcon.heart, 30, UDim2.fromOffset(36, K.HEALTH_HEIGHT), nil, true)
	heart.TextColor3 = Theme.Health
	Widgets.setIcon(heart, "heart")
	Ui.healthBar = Widgets.bar(
		root,
		"Health",
		UDim2.fromOffset(K.HEALTH_WIDTH, K.HEALTH_HEIGHT),
		UDim2.fromOffset(40, 0),
		Theme.Health,
		20
	)

	Ui.levelCircle =
		Widgets.frame(root, "Level", UDim2.fromOffset(40, 40), UDim2.fromOffset(0, K.HEALTH_HEIGHT + 6), Theme.Cyan)
	Widgets.corner(Ui.levelCircle, 0.5)
	Widgets.stroke(Ui.levelCircle, 3)
	local levelTile = Widgets.tileSkin(Ui.levelCircle)
	if levelTile then
		levelTile(Theme.Cyan) -- the level badge is a glossy cyan tile (cyan = you)
	end
	Ui.levelLabel = Widgets.label(Ui.levelCircle, "Text", "1", 20, UDim2.fromScale(1, 1), nil, true)
	Ui.xpBar = Widgets.bar(
		root,
		"Xp",
		UDim2.fromOffset(K.XP_WIDTH, 14),
		UDim2.fromOffset(46, K.HEALTH_HEIGHT + 19),
		Theme.Xp,
		12
	)
	Ui.xpBar.text.Visible = false
	-- Party (two heads) and catch-up (×2) XP icons sit at the end of the XP bar (02 §4.2).
	Ui.xpPartyIcon = Widgets.label(
		root,
		"XpParty",
		Glyphs.ActionIcon.party,
		16,
		UDim2.fromOffset(28, 22),
		UDim2.fromOffset(46 + K.XP_WIDTH + 4, K.HEALTH_HEIGHT + 15),
		true
	)
	Widgets.setIcon(Ui.xpPartyIcon, "party")
	Ui.xpPartyIcon.Visible = false
	Ui.xpCatchUpIcon = Widgets.label(
		root,
		"XpCatchUp",
		"×2",
		16,
		UDim2.fromOffset(30, 22),
		UDim2.fromOffset(46 + K.XP_WIDTH + 32, K.HEALTH_HEIGHT + 15),
		true
	)
	Ui.xpCatchUpIcon.TextColor3 = Theme.Gold
	Ui.xpCatchUpIcon.Visible = false

	Ui.powerFrame = Widgets.frame(root, "Power", UDim2.fromOffset(200, 34), UDim2.fromOffset(0, K.HEALTH_HEIGHT + 52))
	Ui.powerLabel = Widgets.label(Ui.powerFrame, "Value", "0", 26, UDim2.fromOffset(140, 34), nil, true)
	Ui.powerLabel.TextXAlignment = Enum.TextXAlignment.Left
	IconText.set(Ui.powerLabel, "power", "0")
	Ui.powerLabel.TextColor3 = Theme.Gold
	Ui.powerArrow =
		Widgets.label(Ui.powerFrame, "Up", "▲", 24, UDim2.fromOffset(40, 34), UDim2.fromOffset(140, 0), true)
	Ui.powerArrow.TextColor3 = Theme.Better
	Ui.powerArrow.Visible = false
	Ui.powerFrame.Visible = false

	-- Gold pill (05 §3 ladder L1 "Gold counter"): dark pill, coin overlapping its left edge, big
	-- outlined number. Every popular Roblox game keeps its currency on screen like this.
	if Widgets.hasSkin() then
		-- Slanted striped counter with the coin bursting out of its left end (owner's references).
		local plate, face = Widgets.plate(
			root,
			"Gold",
			UDim2.fromOffset(K.GOLD_PILL_W + 10, 38),
			UDim2.fromOffset(20, K.HEALTH_HEIGHT + 88),
			Theme.Pill,
			5
		)
		Ui.goldPill = plate
		local coinIcon = Widgets.label(plate, "Coin", "", 20, UDim2.fromOffset(46, 46), UDim2.fromOffset(-22, -6), true)
		coinIcon.ZIndex = 5
		Widgets.setIcon(coinIcon, "gold")
		Ui.goldLabel = Widgets.label(face, "Value", "0", 22, UDim2.new(1, -46, 1, 0), UDim2.fromOffset(30, 0), true)
		Ui.goldLabel.ZIndex = 4
		Ui.goldLabel.TextXAlignment = Enum.TextXAlignment.Left
		Ui.goldLabel.TextColor3 = Theme.Gold
	else
		Ui.goldPill = Widgets.frame(
			root,
			"Gold",
			UDim2.fromOffset(K.GOLD_PILL_W, 32),
			UDim2.fromOffset(14, K.HEALTH_HEIGHT + 92),
			Theme.Pill
		)
		Ui.goldPill.BackgroundTransparency = 0.15
		Widgets.corner(Ui.goldPill, 0.5)
		Widgets.stroke(Ui.goldPill, 3)
		local coin = Widgets.frame(Ui.goldPill, "Coin", UDim2.fromOffset(36, 36), UDim2.fromOffset(-16, -2), Theme.Gold)
		coin.ZIndex = 2
		Widgets.corner(coin, 0.5)
		local coinStroke = Widgets.stroke(coin, 3)
		local coinShade = Widgets.shade(coin)
		local coinMark = Widgets.label(coin, "Mark", "G", 20, UDim2.fromScale(1, 1), nil, true)
		coinMark.ZIndex = 3
		-- The Gold icon is a whole coin: drop the drawn one when it is uploaded.
		if Widgets.setIcon(coinMark, "gold", 1.2) then
			coin.BackgroundTransparency = 1
			coinStroke.Enabled = false
			coinShade.Enabled = false
		end
		Ui.goldLabel =
			Widgets.label(Ui.goldPill, "Value", "0", 22, UDim2.new(1, -30, 1, 0), UDim2.fromOffset(24, 0), true)
		Ui.goldLabel.TextXAlignment = Enum.TextXAlignment.Left
		Ui.goldLabel.TextColor3 = Theme.Gold
	end

	-- Hub only: the one story line (05 §4.5 "Story: Heal Glimmerwood (n/3)").
	Ui.storyLabel = Widgets.label(
		root,
		"Story",
		"",
		18,
		UDim2.fromOffset(K.HEALTH_WIDTH + 40, 24),
		UDim2.fromOffset(0, K.HEALTH_HEIGHT + 132),
		false
	)
	Ui.storyLabel.TextXAlignment = Enum.TextXAlignment.Left
	Ui.storyLabel.Visible = false
end

-- Up to 3 ally portraits under your own bars (05 §4.2 "party: ◉◉◉ mini HP").
local function buildParty()
	Ui.partyRoot = Widgets.frame(
		Ui.canvas,
		"Party",
		UDim2.fromOffset(K.PARTY_ROW_W, 3 * (K.PARTY_ROW_H + 6)),
		UDim2.fromOffset(K.EDGE, K.EDGE + K.HEALTH_HEIGHT + 118)
	)
	for i = 1, 3 do
		local frame = Widgets.frame(
			Ui.partyRoot,
			"Ally" .. i,
			UDim2.fromOffset(K.PARTY_ROW_W, K.PARTY_ROW_H),
			UDim2.fromOffset(0, (i - 1) * (K.PARTY_ROW_H + 6))
		)
		local portrait =
			Widgets.frame(frame, "Portrait", UDim2.fromOffset(K.PARTY_ROW_H, K.PARTY_ROW_H), nil, Theme.Panel)
		Widgets.corner(portrait, 0.5)
		Widgets.stroke(portrait, 3)
		local portraitIcon = Widgets.label(portrait, "Icon", "", 20, UDim2.fromScale(1, 1), nil, true)
		local name = Widgets.label(
			frame,
			"Name",
			"",
			16,
			UDim2.fromOffset(K.PARTY_ROW_W - K.PARTY_ROW_H - 34, 18),
			UDim2.fromOffset(K.PARTY_ROW_H + 6, 0),
			false
		)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.TextWrapped = false
		local bar = Widgets.bar(
			frame,
			"Health",
			UDim2.fromOffset(K.PARTY_ROW_W - K.PARTY_ROW_H - 10, 14),
			UDim2.fromOffset(K.PARTY_ROW_H + 6, 22),
			Theme.Health,
			10
		)
		bar.text.Visible = false
		local flag = Widgets.label(
			frame,
			"Leader",
			Glyphs.ActionIcon.flag,
			16,
			UDim2.fromOffset(24, 18),
			UDim2.new(1, -26, 0, 0),
			true
		)
		local lantern = Widgets.label(
			frame,
			"Lantern",
			Glyphs.ActionIcon.lantern,
			16,
			UDim2.fromOffset(24, 18),
			UDim2.new(1, -52, 0, 0),
			true
		)
		lantern.Visible = false
		Widgets.setIcon(flag, "flag")
		Widgets.setIcon(lantern, "lantern")
		local ring = Widgets.label(portrait, "Down", Glyphs.ActionIcon.ring, 30, UDim2.fromScale(1, 1), nil, true)
		ring.TextColor3 = Theme.Cyan
		ring.ZIndex = 4
		ring.Visible = false
		frame.Visible = false
		Ui.partyRows[i] = {
			frame = frame,
			portrait = portrait,
			portraitIcon = portraitIcon,
			name = name,
			bar = bar,
			flag = flag,
			ring = ring,
			lantern = lantern,
			userId = 0,
		}
	end
end

-- Revive chip (01 §9): no button and no remote; it only says where to stand and how it goes.
local function buildRevive(parent: Frame)
	Ui.reviveChip = Widgets.panel(parent, "Revive", UDim2.fromOffset(380, 70), UDim2.new(0.5, -190, 0, K.EDGE + 150))
	local icon = Widgets.label(
		Ui.reviveChip,
		"Icon",
		Glyphs.ActionIcon.ring,
		30,
		UDim2.fromOffset(52, 52),
		UDim2.fromOffset(6, 2)
	)
	icon.TextColor3 = Theme.Cyan
	Ui.reviveText =
		Widgets.label(Ui.reviveChip, "Text", "", 22, UDim2.new(1, -70, 0, 36), UDim2.fromOffset(60, 2), true)
	Ui.reviveText.TextXAlignment = Enum.TextXAlignment.Left
	Ui.reviveBar =
		Widgets.bar(Ui.reviveChip, "Progress", UDim2.new(1, -74, 0, 16), UDim2.fromOffset(60, 44), Theme.Cyan, 10)
	Ui.reviveBar.text.Visible = false
	Ui.reviveChip.Visible = false
end

-- Bonus room banner (04 §3.5): below the revive chip so both can show at once.
local function buildBonus(parent: Frame)
	Ui.bonusFrame = Widgets.panel(parent, "BonusRoom", UDim2.fromOffset(380, 70), UDim2.new(0.5, -190, 0, K.EDGE + 226))
	Ui.bonusIcon = Widgets.label(Ui.bonusFrame, "Icon", "", 30, UDim2.fromOffset(52, 52), UDim2.fromOffset(6, 2), true)
	Ui.bonusTitle =
		Widgets.label(Ui.bonusFrame, "Title", "", 22, UDim2.new(1, -140, 0, 36), UDim2.fromOffset(60, 2), true)
	Ui.bonusTitle.TextXAlignment = Enum.TextXAlignment.Left
	Ui.bonusTimer =
		Widgets.label(Ui.bonusFrame, "Timer", "", 22, UDim2.fromOffset(70, 36), UDim2.new(1, -78, 0, 2), true)
	Ui.bonusTimer.TextColor3 = Theme.Gold
	Ui.bonusBar =
		Widgets.bar(Ui.bonusFrame, "Progress", UDim2.new(1, -74, 0, 18), UDim2.fromOffset(60, 44), Theme.Gold, 14)
	Ui.bonusFrame.Visible = false
end

-- Lumi's portrait bubble (04 §5): bottom-center, out of the sacred middle, skipped by moving.
local function buildLumi(parent: Frame)
	Ui.lumiFrame = Widgets.panel(parent, "Lumi", UDim2.fromOffset(480, 84), UDim2.new(0.5, -240, 1, -K.EDGE - 200))
	Ui.lumiFrame.BackgroundColor3 = Theme.Parchment
	Ui.lumiFrame.BackgroundTransparency = 0
	local portrait =
		Widgets.frame(Ui.lumiFrame, "Portrait", UDim2.fromOffset(64, 64), UDim2.fromOffset(10, 10), Theme.Gold)
	Widgets.corner(portrait, 0.5)
	Widgets.stroke(portrait, 3)
	local image = AssetIds.content((AssetIds.Images :: any)[Lumi.PortraitImage])
	if image then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = image
		img.Parent = portrait
	else
		Widgets.setIcon(Widgets.label(portrait, "Glyph", "", 32, UDim2.fromScale(1, 1), nil, true), "lumi", 0.8)
	end
	local name =
		Widgets.label(Ui.lumiFrame, "Name", Lumi.Name, 16, UDim2.fromOffset(120, 20), UDim2.fromOffset(84, 6), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextColor3 = Theme.Gold
	Ui.lumiText = Widgets.label(Ui.lumiFrame, "Text", "", 22, UDim2.new(1, -96, 0, 54), UDim2.fromOffset(84, 26), false)
	Ui.lumiText.TextColor3 = Theme.TextOnParchment
	Ui.lumiText.TextXAlignment = Enum.TextXAlignment.Left
	Widgets.noStroke(Ui.lumiText)
	Ui.lumiFrame.Visible = false
end

local function buildCountdown(parent: Frame)
	Ui.countdownLabel = Widgets.label(
		parent,
		"Countdown",
		"",
		72,
		UDim2.fromOffset(200, 90),
		UDim2.new(0.5, -100, 0, K.EDGE + 230),
		true
	)
	Ui.countdownLabel.TextColor3 = Theme.Gold
	Ui.countdownLabel.Visible = false
end

local function buildAfk(parent: Frame)
	Ui.afkBubble = Widgets.panel(parent, "StillThere", UDim2.fromOffset(300, 64), UDim2.new(0.5, -150, 0.42, -32))
	Ui.afkBubble.BackgroundColor3 = Theme.Parchment
	Ui.afkBubble.BackgroundTransparency = 0
	Ui.afkText = Widgets.label(Ui.afkBubble, "Text", "", 24, UDim2.fromScale(1, 1), nil, true)
	Ui.afkText.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(Ui.afkText)
	Ui.afkBubble.Visible = false
end

-- Travel screen (06 §14): biome color or image, the server's line, one tip; "Try again" on failure.
local function buildTravel(parent: Frame)
	Ui.travelScreen = Widgets.frame(parent, "Travel", UDim2.fromScale(1, 1), nil, Theme.Panel)
	Ui.travelScreen.ZIndex = 40
	Ui.travelScreen.Active = true
	Ui.travelScreen.Visible = false
	Ui.travelImage = Instance.new("ImageLabel")
	Ui.travelImage.Name = "Biome"
	Ui.travelImage.BackgroundTransparency = 1
	Ui.travelImage.Size = UDim2.fromScale(1, 1)
	Ui.travelImage.ScaleType = Enum.ScaleType.Crop
	Ui.travelImage.ZIndex = 40
	Ui.travelImage.Visible = false
	Ui.travelImage.Parent = Ui.travelScreen
	Ui.travelCrystal =
		Widgets.frame(Ui.travelScreen, "Crystal", UDim2.fromOffset(70, 70), UDim2.fromScale(0.5, 0.38), Theme.Cyan)
	Ui.travelCrystal.AnchorPoint = Vector2.new(0.5, 0.5)
	Ui.travelCrystal.Rotation = 45
	Ui.travelCrystal.ZIndex = 41
	Widgets.corner(Ui.travelCrystal, 0.15)
	Widgets.stroke(Ui.travelCrystal, 4)
	Ui.travelTitle =
		Widgets.label(Ui.travelScreen, "Text", "", 40, UDim2.new(1, -40, 0, 60), UDim2.new(0, 20, 0.52, 0), true)
	Ui.travelTitle.ZIndex = 41
	Ui.travelTip =
		Widgets.label(Ui.travelScreen, "Tip", "", 22, UDim2.new(1, -40, 0, 34), UDim2.new(0, 20, 0.52, 66), false)
	Ui.travelTip.ZIndex = 41
	Ui.travelRetry = Widgets.toyButton(
		Ui.travelScreen,
		"Retry",
		UDim2.fromOffset(240, 72),
		UDim2.new(0.5, -120, 0.52, 110),
		Theme.Cyan,
		Text.tr(UI.Toasts.teleportFail),
		30,
		nil,
		true
	)
	Ui.travelRetry.button.ZIndex = 42
	Ui.travelRetry.face.ZIndex = 43
	Ui.travelRetry.label.ZIndex = 44
	Ui.travelRetry.label.TextColor3 = Theme.Ink
	Widgets.noStroke(Ui.travelRetry.label)
	Ui.travelRetry.button.Visible = false
end

local function buildBag()
	if Widgets.hasSkin() then
		Ui.bagToy = Widgets.navButton(
			Ui.canvas,
			"Bag",
			K.BAG_SIZE,
			UDim2.new(1, -K.EDGE - K.BAG_SIZE, 0, K.EDGE + 10),
			Theme.Accent,
			"bag",
			Text.get("bagTitle")
		)
	else
		Ui.bagToy = Widgets.toyButton(
			Ui.canvas,
			"Bag",
			UDim2.fromOffset(K.BAG_SIZE, K.BAG_SIZE),
			UDim2.new(1, -K.EDGE - K.BAG_SIZE, 0, K.EDGE),
			Theme.Parchment,
			Glyphs.ActionIcon.bag,
			36
		)
		Widgets.setIcon(Ui.bagToy.label, "bag", 0.8)
		-- Outlined name across the tile's bottom edge, like the menu tiles of the top Roblox games.
		local bagName = Widgets.label(
			Ui.bagToy.face,
			"Name",
			Text.get("bagTitle"),
			18,
			UDim2.new(1, 8, 0, 22),
			UDim2.new(0, -4, 1, -14),
			true
		)
		bagName.ZIndex = 5
		Widgets.fit(bagName, bagName.TextSize)
	end
	Ui.bagBadge =
		Widgets.frame(Ui.bagToy.button, "Badge", UDim2.fromOffset(28, 28), UDim2.new(1, -16, 0, -10), Theme.Better)
	Ui.bagBadge.ZIndex = 6
	Widgets.corner(Ui.bagBadge, 0.5)
	Widgets.stroke(Ui.bagBadge)
	local arrow = Widgets.label(Ui.bagBadge, "Arrow", "▲", 16, UDim2.fromScale(1, 1), nil, true)
	arrow.ZIndex = 7
	Ui.bagBadge.Visible = false
	trove:Connect(Ui.bagToy.button.Activated, function()
		playSound("UIClick")
		local Bag = controller("BagController")
		if Bag and Bag.toggle then
			Bag.toggle()
		end
	end)
end

local function buildBoss()
	Ui.bossFrame = Widgets.frame(
		Ui.canvas,
		"Boss",
		UDim2.fromOffset(K.BOSS_WIDTH, 62),
		UDim2.new(0.5, -K.BOSS_WIDTH / 2, 0, K.EDGE - 6)
	)
	Ui.bossName = Widgets.label(Ui.bossFrame, "Name", "", 24, UDim2.new(1, 0, 0, 28), nil, true)
	Ui.bossBar = Widgets.bar(Ui.bossFrame, "Bar", UDim2.new(1, 0, 0, 24), UDim2.fromOffset(0, 32), Theme.Boss, 16)
	Ui.bossBar.text.Visible = false
	Ui.bossNotches = Widgets.frame(Ui.bossBar.frame, "Notches", UDim2.fromScale(1, 1))
	Ui.bossNotches.ZIndex = 4
	Ui.bossFrame.Visible = false
end

local function buildTouchButtons()
	Ui.touchRoot = Widgets.frame(Ui.canvas, "TouchButtons", UDim2.fromScale(1, 1))
	Ui.touchCluster = Widgets.frame(Ui.touchRoot, "Cluster", UDim2.fromOffset(K.TOUCH_CLUSTER.X, K.TOUCH_CLUSTER.Y))
	Ui.touchCluster.AnchorPoint = Vector2.new(1, 1)
	Ui.touchCluster.Position = UDim2.fromScale(1, 1)
	Ui.touchScale = Instance.new("UIScale")
	Ui.touchScale.Parent = Ui.touchCluster
	local attackSize = UI.TouchButtons.attack
	local center = Vector2.new(-K.EDGE - attackSize / 2 - 8, -K.EDGE - attackSize / 2 - 8)
	touchButtons.attack = newActionButton(Ui.touchCluster, "attack", attackSize, center, true)
	for slot, deg in K.ARC_ANGLES do
		local a = math.rad(deg)
		local c = center + Vector2.new(math.cos(a), -math.sin(a)) * K.ARC_RADIUS
		touchButtons[slot] = newActionButton(Ui.touchCluster, slot, UI.TouchButtons.skill, c, true)
	end
	touchButtons.dodge = newActionButton(Ui.touchCluster, "dodge", UI.TouchButtons.dodge, center + K.DODGE_OFFSET, true)
	for _, b in touchButtons do
		wireTouch(b)
	end
end

local function buildPcBar()
	local count = #Glyphs.ActionOrder
	local spacing = UI.TouchButtons.spacing
	local width = count * K.PC_BUTTON + (count - 1) * spacing
	Ui.pcRoot = Widgets.frame(
		Ui.canvas,
		"PcBar",
		UDim2.fromOffset(width, K.PC_BUTTON + 30),
		UDim2.new(0.5, -width / 2, 1, -K.EDGE - K.PC_BUTTON - 30)
	)
	for i, slot in Glyphs.ActionOrder do
		local x = (i - 1) * (K.PC_BUTTON + spacing) + K.PC_BUTTON / 2
		local b = newActionButton(Ui.pcRoot, slot, K.PC_BUTTON, Vector2.new(x, 26 + K.PC_BUTTON / 2), false)
		local chip, glyph = Widgets.keyChip(Ui.pcRoot, slot .. "Key", "", 16)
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

-- Hub: "Adventure!" runs to the Map; a second press or arriving opens it (05 §4.5).
local function openMap(): boolean
	local Map = controller("MapController")
	if Map and Map.open then
		adventureArmed = false
		Map.open()
		return true
	end
	return false
end

local function nearMap(): boolean
	local root = heroRoot()
	if root == nil then
		return false
	end
	local pos = Hub.Stations.map.pos
	local dx, dz = root.Position.X - pos[1], root.Position.Z - pos[2]
	local r = Hub.Adventure.arriveRadius
	return dx * dx + dz * dz <= r * r
end

local function buildAdventure()
	Ui.adventureToy = Widgets.toyButton(
		Ui.canvas,
		"Adventure",
		UDim2.fromOffset(190, 72),
		UDim2.new(1, -K.EDGE - 190, 1, -K.EDGE - 76),
		Theme.Cyan,
		Text.get("adventure"),
		26,
		nil,
		true
	)
	Ui.adventureToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(Ui.adventureToy.label)
	Ui.adventureToy.button.Visible = false

	trove:Connect(Ui.adventureToy.button.Activated, function()
		playSound("UIClick")
		if adventureArmed or nearMap() then
			openMap() -- second press (or already there): open at once
			return
		end
		local root = heroRoot()
		local character = localPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if root == nil or humanoid == nil then
			openMap()
			return
		end
		adventureArmed = true
		local pos = Hub.Stations.map.pos
		-- Stop a little in front of the Map (toward the plaza center) so we never walk into it.
		local cx, cz = Hub.center[1], Hub.center[2]
		local dx, dz = cx - pos[1], cz - pos[2]
		local len = math.max(1e-3, math.sqrt(dx * dx + dz * dz))
		local stop = Hub.Adventure.arriveRadius * 0.5
		humanoid:MoveTo(Vector3.new(pos[1] + dx / len * stop, root.Position.Y, pos[2] + dz / len * stop))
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
	-- Only does work while armed (a walk to the Map is in progress).
	trove:Connect(RunService.Heartbeat, function()
		if adventureArmed and nearMap() then
			openMap()
		end
	end)
end

local function buildOverlay()
	local overlayGui, oc, stopScale = Widgets.screenGui("HUDOverlay", 15)
	trove:Add(stopScale)
	trove:Add(overlayGui)
	Ui.overlayCanvas = oc
	Ui.promptAnchor = Widgets.frame(oc, "PromptAnchor", UDim2.fromOffset(620, 64), UDim2.new(0.5, -310, 0, K.EDGE))
	Ui.toastHost = Widgets.frame(oc, "Toasts", UDim2.fromOffset(520, 60), UDim2.new(0.5, -260, 0, K.EDGE + 76))

	Ui.deathLabel = Widgets.label(oc, "Death", "", 30, UDim2.fromOffset(460, 44), UDim2.new(0.5, -230, 0.3, 0), true)
	Ui.deathLabel.Visible = false
	buildRevive(oc)
	buildBonus(oc)
	buildLumi(oc)
	buildCountdown(oc)
	buildAfk(oc)
	buildTravel(oc)
end

local function buildLowHealth()
	Ui.lowHealthEdge = Widgets.frame(Ui.canvas, "LowHealth", UDim2.fromScale(1, 1))
	Ui.lowHealthEdge.ZIndex = 0
	Ui.lowHealthStroke = Widgets.stroke(Ui.lowHealthEdge, 14, Theme.Danger, 1)
	Ui.lowHealthEdge.Visible = false
end

---------------------------------------------------------------------------------------------
-- Live updates

local function setLowHealth(on: boolean)
	if on == Ui.lowHealthEdge.Visible then
		return
	end
	Ui.lowHealthEdge.Visible = on
	if lowHealthTween then
		lowHealthTween:Cancel()
		lowHealthTween = nil
	end
	if on then
		Ui.lowHealthStroke.Transparency = 0.2
		local t = TweenService:Create(
			Ui.lowHealthStroke,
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
	Ui.healthBar.set(hp / maxHp, tostring(math.ceil(hp)))
	setLowHealth(hp > 0 and hp / maxHp < K.LOW_HEALTH)
end

local function refreshXp()
	local s = ClientState.stats
	Ui.levelLabel.Text = tostring(s.level)
	Ui.xpBar.set(if s.xpToNext > 0 then s.xp / s.xpToNext else 1)
end

-- 1234 -> "1,234"; 12345 -> "12.3K"; 1234567 -> "1.2M" (short enough for a phone pill).
local function shortNumber(n: number): string
	if n >= 1e6 then
		return string.format("%.1fM", n / 1e6)
	elseif n >= 1e4 then
		return string.format("%.1fK", n / 1e3)
	end
	local s = tostring(math.floor(n))
	return (string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,"))):gsub("^,", ""))
end

local shownGold = -1
local function refreshGold()
	local profile = ClientState.get()
	local gold = if profile then profile.gold else 0
	if gold == shownGold then
		return
	end
	if shownGold >= 0 and gold > shownGold then
		Widgets.pop(Ui.goldPill, 0.12)
	end
	shownGold = gold
	Ui.goldLabel.Text = shortNumber(gold)
end

local function refreshPower()
	local visible = ItemInfo.equipTaught()
	local target = ClientState.stats.power
	if not visible then
		Ui.powerFrame.Visible = false
		return
	end
	local firstShow = not Ui.powerFrame.Visible
	Ui.powerFrame.Visible = true
	if shownPower == target and not firstShow then
		return
	end
	local from = if firstShow or shownPower < 0 then 0 else shownPower
	local rose = target > from
	shownPower = target
	if cancelPowerCount then
		cancelPowerCount()
	end
	cancelPowerCount = Widgets.countUp(Ui.powerLabel, from, target, UI.CountUpSeconds, function(n: number): string
		return tostring(n) -- the power icon sits before it (IconText)
	end)
	if firstShow then
		Widgets.pop(Ui.powerFrame, 0.35)
	end
	if rose and powerFlashPending then
		powerFlashPending = false
		Ui.powerArrow.Visible = true
		Widgets.pop(Ui.powerArrow, 0.4)
		task.delay(UI.PowerFlashSeconds, function()
			Ui.powerArrow.Visible = false
		end)
	end
end

local function refreshBagBadge()
	Ui.bagBadge.Visible = ItemInfo.bagHasUpgrade()
	Ui.bagToy.button.Visible = ClientState.isUnlocked("bag")
end

local function setBossNotches(phases: { number })
	Ui.bossNotches:ClearAllChildren()
	for i, fraction in phases do
		if i > 1 and fraction > 0 and fraction < 1 then
			local notch = Widgets.frame(
				Ui.bossNotches,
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
	-- The prompt slot sits under the boss bar during bosses (05 §4.2); in Prism Climb both sit
	-- under the Floor chip.
	local climbOffset = if Ui.betaHud and Ui.betaHud.inClimb() then Ui.betaHud.floorChip.Size.Y.Offset + 4 else 0
	Ui.bossFrame.Position = UDim2.new(0.5, -K.BOSS_WIDTH / 2, 0, K.EDGE - 6 + climbOffset)
	local y = (if Ui.bossFrame.Visible then K.EDGE + 66 else K.EDGE) + climbOffset
	Ui.promptAnchor.Position = UDim2.new(0.5, -310, 0, y)
	Ui.toastHost.Position = UDim2.new(0.5, -260, 0, y + 76)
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
		if bossPollAccumulator >= K.BOSS_POLL then
			bossPollAccumulator = 0
			local Renderer = controller("EntityRenderer")
			if Renderer and Renderer.getTargets then
				local n = Renderer.getTargets(bossTargets)
				for i = 1, n do
					local c = bossTargets[i]
					if c.id == bossEntityId then
						Ui.bossBar.set(c.hp)
						break
					end
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Party, revive rings, XP icons, story line

local function highestHeroLevel(): number
	local profile = ClientState.get()
	local best = ClientState.stats.level
	if profile then
		for _, hero in profile.heroes do
			best = math.max(best, hero.level)
		end
	end
	return best
end

local function allies(): { Types.PartyMemberView }
	local out: { Types.PartyMemberView } = {}
	local party = ClientState.party()
	if party then
		for _, m in party.members do
			if m.userId ~= localPlayer.UserId then
				table.insert(out, m)
			end
		end
	end
	return out
end

local function ringFor(userId: number): Ring?
	local ring = rings[userId]
	if ring and os.clock() - ring.seenAt <= K.RING_STALE then
		return ring
	end
	return nil
end

-- Health fraction of an ally (nil = unknown: keep the bar full rather than lie with a guess).
local function allyHealth(userId: number): number?
	local player = Players:GetPlayerByUserId(userId)
	if player == nil then
		return nil
	end
	-- Ally Health is read from these Player attributes (CombatService; reported as a contract gap).
	local hp = player:GetAttribute(Protocol.PlayerAttr.Health)
	local maxHp = player:GetAttribute(Protocol.PlayerAttr.MaxHealth)
	if type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 then
		return math.clamp(hp / maxHp, 0, 1)
	end
	return nil
end

local function refreshPartyHealth()
	for _, row in Ui.partyRows do
		if row.userId ~= 0 then
			local down = ringFor(row.userId) ~= nil
			row.ring.Visible = down
			row.portraitIcon.Visible = not down
			local f = if down then 0 else allyHealth(row.userId)
			row.bar.set(f or 1)
			row.frame.BackgroundTransparency = 1
			local player = Players:GetPlayerByUserId(row.userId)
			row.name.TextTransparency = if player then 0 else 0.5
			-- Allies with Lumi's Lantern show it too (Protocol.PlayerAttr.Lantern).
			row.lantern.Visible = player ~= nil and player:GetAttribute(Protocol.PlayerAttr.Lantern) == true
		end
	end
end

local function refreshParty()
	local list = allies()
	local party = ClientState.party()
	for i, row in Ui.partyRows do
		local m = list[i]
		if m == nil then
			row.userId = 0
			row.frame.Visible = false
		else
			row.userId = m.userId
			row.frame.Visible = true
			local colorHex = Palette.Party[math.clamp(m.colorIndex, 1, #Palette.Party)] or Palette.Party[1]
			local color = Color.fromHex(colorHex)
			row.portrait.BackgroundColor3 = color
			Widgets.setIcon(row.portraitIcon, Glyphs.heroKey(m.heroId), 0.8)
			row.name.Text = string.format("%s · %s", m.name, Text.f("lvN", m.level))
			row.name.TextColor3 = color
			row.flag.Visible = party ~= nil and party.leaderUserId == m.userId
		end
	end
	refreshPartyHealth()
end

local function applyXpIcons(party: boolean, catchUp: boolean)
	if party and not Ui.xpPartyIcon.Visible then
		Widgets.pop(Ui.xpPartyIcon, 0.3)
	end
	if catchUp and not Ui.xpCatchUpIcon.Visible then
		Widgets.pop(Ui.xpCatchUpIcon, 0.3)
	end
	Ui.xpPartyIcon.Visible = party
	Ui.xpCatchUpIcon.Visible = catchUp
end

-- Party XP only counts inside a run with allies; catch-up while > CatchUpLevels below the best hero.
local function refreshXpIcons()
	local inParty = #allies() > 0 and ClientState.zone() ~= nil
	local catchUp = ClientState.stats.level < highestHeroLevel() - Progression.CatchUpLevels
	applyXpIcons(inParty, catchUp)
end

local function refreshStory()
	local inHub = ClientState.inHub()
	local profile = ClientState.get()
	if not inHub or profile == nil or not profile.tutorial.prologueDone then
		Ui.storyLabel.Visible = false
		return
	end
	-- One line for the whole story: Glimmerwood, then Coralcrest Shores, then the Prism Climb.
	local climb = ClientState.climb()
	if climb and climb.unlocked then
		IconText.set(
			Ui.storyLabel,
			"crack",
			if climb.bestFloor > 0 then Text.f("storyClimb", climb.bestFloor) else Text.get("storyClimbNew")
		)
		Ui.storyLabel.Visible = true
		return
	end
	local biome: any = Glimmerwood
	for _, zoneId in Glimmerwood.ZoneOrder do
		if not profile.world.zonesCleared[zoneId] then
			break
		end
		biome = Coralcrest
	end
	local done = 0
	for _, zoneId in biome.ZoneOrder do
		if profile.world.zonesCleared[zoneId] then
			done += 1
		end
	end
	IconText.clear(Ui.storyLabel, Text.f("storyHeal", Text.tr(biome.Biome.name), done, #biome.ZoneOrder))
	Ui.storyLabel.Visible = true
end

-- The revive chip shows the most urgent ring: your own first, else the nearest ally's.
local function refreshRevive()
	local mine = ringFor(localPlayer.UserId)
	if mine then
		Ui.reviveChip.Visible = true
		Ui.reviveText.Text = Text.get("reviveSelf")
		Ui.reviveBar.set(mine.progress)
		Ui.deathLabel.Text = Text.f("backIn", math.max(0, math.ceil(mine.secondsLeft)))
		Ui.deathLabel.Visible = true
		return
	end
	local root = heroRoot()
	local best: Ring? = nil
	local bestD = math.huge
	for userId, ring in rings do
		if userId ~= localPlayer.UserId and ringFor(userId) then
			local d = if root then (root.Position.X - ring.x) ^ 2 + (root.Position.Z - ring.z) ^ 2 else 0
			if d < bestD then
				best, bestD = ring, d
			end
		end
	end
	if best and ClientState.stats.hp > 0 then
		Ui.reviveChip.Visible = true
		Ui.reviveText.Text = Text.get("reviveAlly")
		Ui.reviveBar.set(best.progress)
	else
		Ui.reviveChip.Visible = false
	end
end

local function onReviveRing(ev: any)
	local userId = tonumber(ev.userId)
	if userId == nil then
		return
	end
	local ring = rings[userId]
	local fresh = ring == nil or os.clock() - ring.seenAt > K.RING_STALE
	rings[userId] = {
		x = tonumber(ev.x) or 0,
		z = tonumber(ev.z) or 0,
		secondsLeft = tonumber(ev.secondsLeft) or 0,
		progress = math.clamp(tonumber(ev.progress) or 0, 0, 1),
		seenAt = os.clock(),
	}
	if fresh and userId ~= localPlayer.UserId then
		Widgets.pop(Ui.reviveChip, 0.15)
	end
	refreshRevive()
	refreshPartyHealth()
end

local function clearRing(userId: number)
	rings[userId] = nil
	refreshRevive()
	refreshPartyHealth()
end

---------------------------------------------------------------------------------------------
-- Lumi, countdown, "Still there?", travel screen

-- Any open menu (UI/Menu tags its ScreenGui): toasts go to the bottom of the screen so they never
-- cover a menu's title or its close button (playtest 2026-12-01). Otherwise under the prompt slot.
local function menuOpen(): boolean
	local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return false
	end
	for _, gui in playerGui:GetChildren() do
		if gui:IsA("ScreenGui") and gui.Enabled and gui:GetAttribute("ShardfallMenu") then
			return true
		end
	end
	return false
end

local function hideLumi()
	lumiToken += 1
	Ui.lumiFrame.Visible = false
end

local function stepLumi()
	-- An open menu covers the middle of the screen: Lumi's bubble must never draw over it.
	if Ui.lumiFrame.Visible and menuOpen() then
		hideLumi()
		return
	end
	if not Ui.lumiFrame.Visible or os.clock() - lumiShownAt < K.LUMI_MOVE_GRACE then
		return
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.MoveDirection.Magnitude > 0.1 then
		hideLumi()
	end
end

local function biomeFor(target: string, zoneId: string?): (string, number?)
	if zoneId == Climb.ZoneId then
		return Palette.PrismClimb.Dominant, AssetIds.Images.BiomePrismClimb
	elseif zoneId ~= nil and (Coralcrest.Zones :: any)[zoneId] ~= nil then
		return Palette.Coralcrest.Dominant, AssetIds.Images.BiomeCoralcrest
	elseif target == "run" or (zoneId ~= nil and (Glimmerwood.Zones :: any)[zoneId] ~= nil) then
		return Palette.Glimmerwood.Dominant, AssetIds.Images.BiomeGlimmerwood
	elseif target == "prologue" then
		return Palette.SunfallCove.Dominant, nil
	end
	return Palette.LumenSquare.Accent, nil
end

local function hideTravel()
	travelToken += 1
	if not Ui.travelScreen.Visible then
		return
	end
	local token = travelToken
	Widgets.tween(Ui.travelScreen, 0.35, { BackgroundTransparency = 1 })
	Widgets.tween(Ui.travelTitle, 0.35, { TextTransparency = 1 })
	Widgets.tween(Ui.travelTip, 0.35, { TextTransparency = 1 })
	task.delay(0.35, function()
		if token == travelToken then
			Ui.travelScreen.Visible = false
		end
	end)
end

local function showTravel(text: string, target: string, zoneId: string?)
	travelToken += 1
	local token = travelToken
	travelShownAt = os.clock()
	local hex, imageId = biomeFor(target, zoneId)
	local image = AssetIds.content(imageId)
	Ui.travelScreen.BackgroundColor3 = Color.fromHex(hex)
	Ui.travelImage.Image = image or ""
	Ui.travelImage.Visible = image ~= nil
	Ui.travelTitle.Text = Text.tr(text)
	tipIndex = tipIndex % #K.TRAVEL_TIPS + 1
	Ui.travelTip.Text = Text.get(K.TRAVEL_TIPS[tipIndex])
	Ui.travelRetry.button.Visible = false
	Ui.travelCrystal.Visible = true
	Ui.travelScreen.BackgroundTransparency = 1
	Ui.travelTitle.TextTransparency = 1
	Ui.travelTip.TextTransparency = 1
	Ui.travelScreen.Visible = true
	Widgets.tween(Ui.travelScreen, 0.25, { BackgroundTransparency = 0 })
	Widgets.tween(Ui.travelTitle, 0.25, { TextTransparency = 0 })
	Widgets.tween(Ui.travelTip, 0.25, { TextTransparency = 0 })
	-- A real teleport takes us away; an in-place move ends with a Room event. Never hang here.
	task.delay(K.TRAVEL_MAX_SECONDS, function()
		if token == travelToken then
			hideTravel()
		end
	end)
end

local function showTravelFailed(text: string)
	if not Ui.travelScreen.Visible then
		showTravel(text, "hub", nil)
	end
	travelToken += 1 -- cancels the auto-hide: the player decides now
	Ui.travelTitle.Text = Text.tr(text)
	Ui.travelCrystal.Visible = false
	Ui.travelRetry.button.Visible = true
	Widgets.pop(Ui.travelRetry.button, 0.2)
	if inputKind() == "Gamepad" then
		GuiService.SelectedObject = Ui.travelRetry.button
	end
end

local function stepTravel(dt: number)
	if Ui.travelScreen.Visible and Ui.travelCrystal.Visible then
		Ui.travelCrystal.Rotation = (Ui.travelCrystal.Rotation + dt * 180) % 360
	end
end

---------------------------------------------------------------------------------------------
-- Toasts (05 §8: 1 visible, 3 queued, priority Boss/Legendary > Unlock > the rest)

-- Boss/Legendary > Unlock > Daily Goal > everything else (social, info).
local function priorityOf(icon: string?): number
	if icon == Glyphs.ActionIcon.boss or icon == "boss" or icon == "legendary" then
		return 4
	elseif icon == Glyphs.ActionIcon.unlock or icon == "unlock" then
		return 3
	elseif icon == "daily" or icon == Glyphs.ActionIcon.daily then
		return 2
	end
	return 1
end

local function iconText(icon: string?): string
	if icon == nil or icon == "" then
		return Glyphs.ActionIcon.info
	elseif icon == "legendary" then
		return Theme.RarityMarkerText[4]
	end
	local mapped = (Glyphs.ActionIcon :: any)[icon]
	return if type(mapped) == "string" then mapped else icon
end

local function placeToastHost()
	if menuOpen() then
		Ui.toastHost.Position = UDim2.new(0.5, -260, 1, -(60 + K.EDGE))
	else
		layoutTop()
	end
end

local function runToasts()
	if toastRunning then
		return
	end
	toastRunning = true
	task.spawn(function()
		while #toastQueue > 0 do
			local entry = table.remove(toastQueue, 1) :: ToastEntry
			placeToastHost()
			local card = Widgets.panel(Ui.toastHost, "Toast", UDim2.fromScale(1, 1))
			card.BackgroundColor3 = Theme.Parchment
			card.BackgroundTransparency = 0
			local icon = Widgets.label(card, "Icon", iconText(entry.icon), 30, UDim2.fromOffset(56, 60), nil, true)
			icon.Position = UDim2.fromOffset(6, 0)
			local iconKey = if entry.icon == nil or entry.icon == "" then "info" else Glyphs.keyOf(entry.icon)
			if iconKey then
				Widgets.setIcon(icon, iconKey, 0.8)
			end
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
	return Ui.bagToy.button
end

function HUDController.getPromptAnchor(): GuiObject
	return Ui.promptAnchor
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
	local entry: ToastEntry = { text = Text.tr(text), icon = icon, priority = priorityOf(icon) }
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

function HUDController.setCombatHudVisible(on: boolean)
	combatVisible = on
	refreshButtonSet()
	-- The hub swaps the 5 combat buttons for one Adventure! button (05 §4.5).
	Ui.adventureToy.button.Visible = not on and ClientState.isUnlocked("map")
	if on then
		adventureArmed = false
	else
		Ui.bossFrame.Visible = false
		bossEntityId = 0
		layoutTop()
	end
	refreshStory()
end

-- Extension (contract gap): the HUD Power label, so the Bag can fly a number to it if wanted.
function HUDController.getPowerLabel(): GuiObject
	return Ui.powerFrame
end

-- [v2] ✦ / "!" on a skill button. SparkController keeps it in sync; "none" hands the badge
-- back to the HUD's own reading of the profile.
function HUDController.setSparkBadge(slotKey: string, state: string)
	if state == "picked" or state == "waiting" then
		sparkOverrides[slotKey] = state
	else
		sparkOverrides[slotKey] = nil
	end
	for _, set in { touchButtons, pcButtons } do
		local b = set[slotKey]
		if b then
			paintSparkBadge(b, if b.unlocked then sparkStateFor(slotKey) else "none")
		end
	end
end

function HUDController.getAdventureButton(): GuiObject?
	if Ui.adventureToy.button.Visible then
		return Ui.adventureToy.button
	end
	return nil
end

-- [v2] Lumi's portrait bubble. Moving skips it; the same line twice in a row shows once.
function HUDController.showLumi(text: string, seconds: number?)
	if type(text) ~= "string" or text == "" then
		return
	end
	local now = os.clock()
	if text == lumiLastText and Ui.lumiFrame.Visible and now - lumiShownAt < K.LUMI_DEDUPE then
		return
	end
	lumiLastText = text
	lumiShownAt = now
	lumiToken += 1
	local token = lumiToken
	Ui.lumiText.Text = Text.tr(text)
	Ui.lumiFrame.Visible = true
	Widgets.pop(Ui.lumiFrame, 0.12)
	playSound(Lumi.ChirpSound)
	task.delay(seconds or K.LUMI_SECONDS, function()
		if token == lumiToken then
			Ui.lumiFrame.Visible = false
		end
	end)
end

-- [v2] Two-heads / ×2 icons on the XP bar. The HUD also derives them itself on every change.
function HUDController.setXpIcons(party: boolean, catchUp: boolean)
	applyXpIcons(party, catchUp)
end

-- [v2] Big centered number (party Ready countdown, travel). 0 cancels.
function HUDController.showCountdown(seconds: number, reason: string)
	countdownToken += 1
	local token = countdownToken
	local total = math.floor(tonumber(seconds) or 0)
	if total <= 0 then
		Ui.countdownLabel.Visible = false
		return
	end
	Ui.countdownLabel.TextColor3 = if reason == "party" then Theme.Gold else Theme.Cyan
	task.spawn(function()
		for n = total, 1, -1 do
			if token ~= countdownToken then
				return
			end
			Ui.countdownLabel.Text = tostring(n)
			Ui.countdownLabel.Visible = true
			Widgets.pop(Ui.countdownLabel, 0.3)
			playSound("CountdownTick")
			task.wait(UI.Countdown.tickSeconds)
		end
		if token == countdownToken then
			Ui.countdownLabel.Visible = false
		end
	end)
end

-- Extension (contract gap): what "Try again" re-sends after TravelFailed (the last travel
-- request). Callers that send StartZone / ReturnToHub register it right before sending.
function HUDController.setTravelRetry(fn: (() -> ())?)
	retryFn = fn
end

-- Extension (contract gap): a small bubble under the Bag button ("Bag full" after a Loot Sweep,
-- "+3" when swept items land). LootLabelController calls it; `good` colors it Better.
function HUDController.bagBubble(text: string, good: boolean?)
	if type(text) ~= "string" or text == "" or Ui.betaHud == nil then
		return
	end
	Ui.betaHud.bagBubble(Ui.bagToy.button, text, if good then Theme.Better else nil)
	Widgets.wiggle(Ui.bagToy.button)
end

-- Extension (contract gap): true while the wordless ending scene runs (no prompts, no menus).
function HUDController.isCinematic(): boolean
	return Ui.betaHud ~= nil and Ui.betaHud.inEnding()
end

---------------------------------------------------------------------------------------------
-- Beta [v3] events

local function refreshLantern()
	local on = ClientState.lantern() ~= nil and not ClientState.isKilled("lantern")
	Ui.betaHud.setLantern(on)
	if on and not lanternWasOn then
		-- One Lumi line when it lights (GDD 3.1); the server may send the same LumiLine (deduped).
		HUDController.showLumi(LanternConfig.LumiLine)
	end
	lanternWasOn = on
end

local function climbFloor(): number
	local twist = ClientState.twist()
	return if twist then tonumber(twist.floor) or 1 else 1
end

-- The Twist arrives before the climb starts, often while the travel screen is still up: wait for
-- it to clear so the big icon is actually seen.
local function onTwist()
	local ev = ClientState.twist()
	if ev == nil then
		return
	end
	local twistId = if type(ev.twistId) == "string" then ev.twistId else nil
	local floor = tonumber(ev.floor) or 1
	task.spawn(function()
		local deadline = os.clock() + K.TRAVEL_MAX_SECONDS
		while Ui.travelScreen.Visible and os.clock() < deadline do
			task.wait(0.2)
		end
		Ui.betaHud.showTwist(twistId, floor)
		layoutTop()
	end)
end

local function onZoneStart(ev: any)
	if ev.zoneId == Climb.ZoneId then
		Ui.betaHud.startFloor(climbFloor())
	else
		Ui.betaHud.stopFloor()
	end
	layoutTop()
end

local function onEndingScene(ev: any)
	local beat = tonumber(ev.beat) or 0
	-- Menus close: the scene is short and it is the payoff.
	for _, name in { "BagController", "SettingsController", "HeroPickerController", "ForgeController" } do
		local c = controller(name)
		if c and c.isOpen and c.isOpen() and c.close then
			c.close()
		end
	end
	hideLumi()
	Ui.betaHud.endingBeat(beat, Coralcrest.Ending.seconds)
	if beat == Protocol.EndingBeat.Done and not endingSeenThisSession then
		endingSeenThisSession = true
		HUDController.showLumi(Climb.LumiLine)
	end
end

local function repaintColors()
	Ui.healthBar.fill.BackgroundColor3 = Theme.Health
	Ui.powerArrow.TextColor3 = Theme.Better
	Ui.bagBadge.BackgroundColor3 = Theme.Better
	for _, row in Ui.partyRows do
		row.bar.fill.BackgroundColor3 = Theme.Health
	end
end

local function listenBeta()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "lantern" or what == "live" then
			refreshLantern()
		end
		if what == "twist" then
			onTwist()
		end
		if what == "climb" then
			refreshStory()
		end
		if what == "settings" or what == "profile" then
			layoutTouch()
		end
		if what == "hero" or what == "sparks" or what == "profile" or what == "level" then
			refreshStars()
		end
		if what == "room" and ClientState.inHub() then
			Ui.betaHud.stopFloor()
			layoutTop()
		end
	end))
	trove:Add(StateEvents.on(E.ZoneStart, onZoneStart))
	trove:Add(StateEvents.on(E.FloorClear, function(ev)
		Ui.betaHud.showFloorClear(ev)
		refreshStory()
	end))
	trove:Add(StateEvents.on(E.EndingScene, onEndingScene))
	trove:Add(StateEvents.on(E.Teleport, function()
		Ui.betaHud.endEnding()
		Ui.betaHud.stopFloor()
		layoutTop()
	end))
	trove:Add(StateEvents.on(E.HeroSwitched, function()
		starCount = 0
		refreshStars()
	end))
	trove:Add(Theme.onColorsChanged(repaintColors))
	local Input = controller("InputController")
	if Input and Input.onAction then
		trove:Add(Input.onAction(function(slot: string, phase: string)
			if slot == "attack" and phase == "cast" then
				onAttackCast()
			end
		end))
	end
	-- The server's count (StateEvent CombatMarks) corrects the instant local prediction: a shot
	-- the server refused or a reset in the hub never leaves the pips wrong.
	trove:Add(StateEvents.on(E.CombatMarks, function(ev)
		if type(ev.starCount) == "number" then
			starCount = math.max(0, math.floor(ev.starCount))
			refreshStars()
		end
	end))
end

---------------------------------------------------------------------------------------------
-- Lifecycle

-- Work that needs the helpers above (the main Heartbeat runs the buttons and the boss bar).
local function onHeartbeatExtras(dt: number)
	partyPollAccumulator += dt
	if partyPollAccumulator >= K.PARTY_POLL then
		partyPollAccumulator = 0
		if Ui.partyRows[1].userId ~= 0 then
			refreshPartyHealth()
		end
		-- Rings go stale when the server stops repeating them (revived, respawned, left).
		local stale = false
		for userId, ring in rings do
			if os.clock() - ring.seenAt > K.RING_STALE then
				rings[userId] = nil
				stale = true
			end
		end
		if stale or Ui.reviveChip.Visible then
			refreshRevive()
		end
	end
	stepLumi()
	stepTravel(dt)
	Ui.betaHud.step()
end

local function hideBonus()
	bonusToken += 1
	Ui.bonusFrame.Visible = false
end

local function onBonusRoom(ev: any)
	-- The server tells the whole run; only heroes in that room get the banner.
	if type(ev.roomId) == "string" and ev.roomId ~= ClientState.room() then
		return
	end
	local copy = UI.BonusRoom
	local kind = if type(ev.kind) == "string" then ev.kind else ""
	local state = ev.state
	local progress = tonumber(ev.progress) or 0
	local goal = math.max(1, tonumber(ev.goal) or 1)
	local fraction = math.clamp(progress / goal, 0, 1)
	local wasVisible = Ui.bonusFrame.Visible
	bonusToken += 1
	Widgets.setIcon(Ui.bonusIcon, Glyphs.BonusKey[kind] or "info", 0.85)
	Ui.bonusFrame.Visible = true
	if state == "done" or state == "failed" then
		local done = state == "done"
		Ui.bonusTitle.Text = if done then copy.done else copy.failed
		Ui.bonusTitle.TextColor3 = if done then Theme.Gold else Theme.Danger
		Ui.bonusTimer.Text = ""
		Ui.bonusBar.set(
			if done then 1 else fraction,
			string.format(copy.progress, math.floor(progress), math.floor(goal))
		)
		Widgets.pop(Ui.bonusFrame, 0.25)
		local token = bonusToken
		task.delay(copy.endSeconds, function()
			if token == bonusToken then
				Ui.bonusFrame.Visible = false
			end
		end)
		return
	end
	Ui.bonusTitle.Text = (copy.titles :: any)[kind] or ""
	Ui.bonusTitle.TextColor3 = Theme.Text
	local secondsLeft = tonumber(ev.secondsLeft)
	Ui.bonusTimer.Text = if secondsLeft then string.format(copy.seconds, math.ceil(secondsLeft)) else ""
	Ui.bonusBar.set(fraction, string.format(copy.progress, math.floor(progress), math.floor(goal)))
	if not wasVisible then
		Widgets.pop(Ui.bonusFrame, 0.15)
	end
end

local function onRoomChanged()
	local inHub = ClientState.inHub()
	-- StateEvent Room is the one signal for combat on/off (roomId "hub" = off).
	HUDController.setCombatHudVisible(not inHub)
	-- Arriving anywhere ends an in-place move.
	if Ui.travelScreen.Visible and not Ui.travelRetry.button.Visible then
		local shown = os.clock() - travelShownAt
		task.delay(math.max(0, K.TRAVEL_MIN_SECONDS - shown), hideTravel)
	end
	if inHub then
		table.clear(rings)
		refreshRevive()
	end
	-- A bonus banner belongs to the room it started in.
	hideBonus()
end

local function listen()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "health" or what == "stats" or what == "profile" then
			refreshHealth()
		end
		if what == "stats" or what == "level" or what == "profile" or what == "hero" then
			refreshXp()
			refreshLocks()
			refreshSparkBadges()
			refreshXpIcons()
		end
		if what == "stats" or what == "profile" or what == "gear" then
			refreshPower()
		end
		if what == "gold" or what == "profile" then
			refreshGold()
		end
		if what == "bag" or what == "gear" or what == "profile" or what == "level" or what == "stats" then
			refreshBagBadge()
		end
		if what == "hero" or what == "profile" then
			refreshSkillIcons()
		end
		if what == "sparks" then
			refreshSparkBadges()
		end
		if what == "party" then
			refreshParty()
			refreshXpIcons()
		end
		if what == "zone" then
			refreshXpIcons()
		end
		if what == "world" or what == "tutorial" or what == "profile" then
			refreshStory()
		end
		if what == "room" then
			onRoomChanged()
		end
		if what == "level" and not combatVisible then
			Ui.adventureToy.button.Visible = ClientState.isUnlocked("map")
		end
	end))
	trove:Add(StateEvents.on(E.Toast, function(ev)
		if type(ev.text) == "string" then
			HUDController.toast(ev.text, if type(ev.icon) == "string" then ev.icon else nil)
		end
	end))
	trove:Add(StateEvents.on(E.BagAdded, function()
		Widgets.wiggle(Ui.bagToy.button)
	end))
	trove:Add(StateEvents.on(E.StashAdded, function(ev)
		-- "Bag full → Stash": the Bag icon still reacts, so the pickup is never silent.
		if ev.reason == "bagFull" then
			Widgets.wiggle(Ui.bagToy.button)
		end
	end))
	trove:Add(StateEvents.on(E.Equipped, function()
		powerFlashPending = true
		refreshPower()
	end))
	trove:Add(StateEvents.on(E.ItemUpgraded, function()
		powerFlashPending = true
	end))
	trove:Add(StateEvents.on(E.LevelUp, function(ev)
		Widgets.pop(Ui.levelCircle, 0.5)
		refreshLocks()
		refreshSparkBadges()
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
		Ui.bossName.Text = if type(ev.name) == "string" then Text.tr(ev.name) else Text.get("boss")
		setBossNotches(if type(ev.phases) == "table" then ev.phases else {})
		Ui.bossBar.set(1)
		Ui.bossFrame.Visible = combatVisible
		layoutTop()
		Widgets.pop(Ui.bossFrame, 0.15)
	end))
	trove:Add(StateEvents.on(E.BossPhase, function()
		Widgets.pop(Ui.bossFrame, 0.25)
		Ui.bossBar.fill.BackgroundColor3 = Theme.White
		Widgets.tween(Ui.bossBar.fill, 0.4, { BackgroundColor3 = Theme.Boss })
	end))
	trove:Add(StateEvents.on(E.BossEnd, function(ev)
		local id = tonumber(ev.entityId) or 0
		if id ~= bossEntityId then
			return
		end
		bossEntityId = 0
		if ev.defeated then
			Ui.bossBar.set(0)
		end
		task.delay(1.5, function()
			if bossEntityId == 0 then
				Ui.bossFrame.Visible = false
				layoutTop()
			end
		end)
	end))
	trove:Add(StateEvents.on(E.Dizzy, function()
		-- Old Thornhorn's opening: flash the bar so "hit him now" reads at a glance.
		if bossEntityId ~= 0 then
			Ui.bossBar.fill.BackgroundColor3 = Theme.Gold
			Widgets.tween(Ui.bossBar.fill, 0.8, { BackgroundColor3 = Theme.Boss })
			Widgets.pop(Ui.bossFrame, 0.2)
		end
	end))
	trove:Add(StateEvents.on(E.Died, function(ev)
		local wait = tonumber(ev.respawnIn) or 0
		Ui.deathLabel.Text = if wait > 0 then Text.f("backIn", math.ceil(wait)) else Text.get("backSoon")
		Ui.deathLabel.Visible = true
	end))
	trove:Add(StateEvents.on(E.Respawned, function()
		Ui.deathLabel.Visible = false
		clearRing(localPlayer.UserId)
	end))
	trove:Add(StateEvents.on(E.ReviveRing, onReviveRing))
	trove:Add(StateEvents.on(E.Revived, function(ev)
		local userId = tonumber(ev.userId)
		if userId == nil then
			return
		end
		clearRing(userId)
		playSound("Revive")
		if userId == localPlayer.UserId then
			Ui.deathLabel.Visible = false
		end
	end))
	trove:Add(StateEvents.on(E.AfkWarning, function(ev)
		local left = tonumber(ev.secondsLeft) or 0
		if left <= 0 then
			Ui.afkBubble.Visible = false
			return
		end
		Ui.afkText.Text = string.format("%s (%d)", Text.tr(UI.Toasts.stillThere), math.ceil(left))
		if not Ui.afkBubble.Visible then
			Ui.afkBubble.Visible = true
			Widgets.pop(Ui.afkBubble, 0.2)
		end
	end))
	trove:Add(StateEvents.on(E.LumiLine, function(ev)
		if type(ev.text) == "string" then
			HUDController.showLumi(ev.text)
		end
	end))
	trove:Add(StateEvents.on(E.Countdown, function(ev)
		HUDController.showCountdown(tonumber(ev.seconds) or 0, if type(ev.reason) == "string" then ev.reason else "")
	end))
	trove:Add(StateEvents.on(E.Teleport, function(ev)
		adventureArmed = false
		hideLumi()
		local text = if type(ev.text) == "string" then ev.text else UI.Toasts.travelling
		showTravel(text, if type(ev.target) == "string" then ev.target else "hub", ev.zoneId)
	end))
	trove:Add(StateEvents.on(E.TravelFailed, function(ev)
		showTravelFailed(if type(ev.text) == "string" then ev.text else UI.Toasts.teleportFail)
	end))
	trove:Add(StateEvents.on(E.BonusRoom, onBonusRoom))
	trove:Add(StateEvents.on(E.ZoneEnd, function()
		hideBonus()
	end))
	trove:Add(StateEvents.on(E.ZoneStart, function()
		-- The run has begun: any travel screen still up is done.
		if Ui.travelScreen.Visible and not Ui.travelRetry.button.Visible then
			hideTravel()
		end
	end))
	trove:Add(StateEvents.on(E.LegendaryFound, function(ev)
		-- Yours gets the VFX Legendary moment; a party member's is a toast (03 §5).
		if tonumber(ev.userId) ~= localPlayer.UserId and type(ev.playerName) == "string" then
			HUDController.toast(string.format(Text.tr(UI.Toasts.legendaryParty), ev.playerName), "legendary")
		end
	end))
	trove:Connect(Ui.travelRetry.button.Activated, function()
		playSound("UIClick")
		hideTravel()
		local fn = retryFn
		if fn then
			task.spawn(fn)
		end
	end)
end

function HUDController.Init(reg: Types.Registry)
	registry = reg
	local gui, c, stopScale = Widgets.screenGui("HUD", 5)
	Ui.canvas = c
	trove:Add(stopScale)
	trove:Add(gui)
	buildLowHealth()
	buildTopLeft()
	buildParty()
	buildBag()
	buildBoss()
	buildTouchButtons()
	buildPcBar()
	buildAdventure()
	buildOverlay()
	-- Short phones (canvas under COMPACT_H points tall, e.g. 800x360 Android): the read-only
	-- top-left cluster shrinks and Lumi's bubble sits lower, so neither covers the other or the
	-- world. Touch buttons keep their size (05 §4.1 touch minimum).
	local topLeft = Ui.canvas:FindFirstChild("TopLeft")
	local function compactLayout()
		local h = Ui.canvas.AbsoluteSize.Y / Scale.get()
		local short = h > 0 and h < K.COMPACT_H
		if topLeft then
			local s = topLeft:FindFirstChild("Compact") :: UIScale?
			if s == nil then
				local made = Instance.new("UIScale")
				made.Name = "Compact"
				made.Parent = topLeft
				s = made
			end
			assert(s, "unreachable")
			s.Scale = if short then K.COMPACT_SCALE else 1
		end
		local lumiScale = Ui.lumiFrame:FindFirstChild("PopScale") :: UIScale?
		if lumiScale == nil then
			local made = Instance.new("UIScale")
			made.Name = "PopScale"
			made.Parent = Ui.lumiFrame
			lumiScale = made
		end
		assert(lumiScale, "unreachable")
		local k = if short then 0.85 else 1
		lumiScale:SetAttribute("Base", k)
		lumiScale.Scale = k
		Ui.lumiFrame.AnchorPoint = Vector2.new(0.5, 1)
		Ui.lumiFrame.Position = UDim2.new(0.5, 0, 1, if short then -K.EDGE - 70 else -K.EDGE - 116)
	end
	trove:Connect(Ui.canvas:GetPropertyChangedSignal("AbsoluteSize"), compactLayout)
	compactLayout()
	Ui.betaHud = BetaHud.new(Ui.canvas, Ui.overlayCanvas, trove, playSound)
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
	listenBeta()
	local Input = controller("InputController")
	local function placeAdventure()
		local shift = if inputKind() == "Touch" then K.JUMP_ROOM else 0
		Ui.adventureToy.button.Position = UDim2.new(1, -K.EDGE - 190 - shift, 1, -K.EDGE - 76)
	end
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(function()
			refreshButtonSet()
			placeAdventure()
		end))
	end
	placeAdventure()
	trove:Connect(RunService.Heartbeat, onHeartbeat)
	trove:Connect(RunService.Heartbeat, onHeartbeatExtras)
	refreshButtonSet()
	refreshLocks()
	refreshHealth()
	refreshXp()
	refreshPower()
	refreshGold()
	refreshBagBadge()
	refreshSkillIcons()
	refreshSparkBadges()
	refreshParty()
	refreshXpIcons()
	layoutTouch()
	refreshStars()
	refreshLantern()
	repaintColors()
	if ClientState.room() ~= "" then
		HUDController.setCombatHudVisible(not ClientState.inHub())
	end
end

function HUDController.Destroy()
	trove:Clean()
end

return HUDController
