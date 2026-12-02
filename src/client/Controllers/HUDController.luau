--!strict
-- The HUD (05 §4, 06 §8; ARCHITECTURE §6.8) in the "Chunky Arcade" look (docs/tech/UI_STYLE.md §5).
--
-- Hub (Lumen Square): the CurrencyBar bottom-left (on touch: under the left grid, clear of the
-- thumbstick), a 2-wide grid of IconTiles on the left (Forge,
-- Goals, Party: each appears once the unlock ladder reaches it and pops in), the bottom dock (Bag ·
-- Shop · the yellow ADVENTURE! · Hero · Map), the top-right row (Welcome Gift with "Ready!" when a gift
-- waits, the Ranks; the Settings gear keeps its slot between them) and the hero chip top-center.
-- Runs: Health + level/XP + Power top-left with a compact row of 3 small IconTiles (Bag, Map,
-- Party), ally portraits, the StageTrack top-center (rooms, or endless Prism Climb floors) that the
-- BossBar replaces during a boss, square ActionButtons with draining cooldowns (touch arc or
-- PC/console bar with key chips), the CurrencyBar under the run tiles. Red "!" badges sit on
-- anything that wants a tap.
--
-- Also here: the prompt anchor the tutorial fills, the toast banner queue, Lumi's bubble, the travel
-- screen, countdowns, "Still there?", the revive chip and the bonus room banner. Pure view: numbers
-- come from ClientState / StateEvents, presses go to InputController or a controller's open(); the
-- server decides everything.
--
-- [v3] Beta: Vela's Star Count pips on the Attack button, the Lantern chip + Lumi line, the Prism
-- Climb Twist banner / timer chip / result card, the wordless ending scene (UI/BetaHud builds those),
-- touch buttons that follow the Settings (size, opacity), color-blind repaints and the bag bubble.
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
local TouchLayout = require(Shared.Logic.TouchLayout)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)
local Text = require(UIFolder.Text)
local Scale = require(UIFolder.Scale)
local BetaHud = require(UIFolder.BetaHud)
local ArcadeButton = require(UIFolder.ArcadeButton)
local Badge = require(UIFolder.Badge)
local IconTile = require(UIFolder.IconTile)
local CurrencyBar = require(UIFolder.CurrencyBar)
local ActionButtonKit = require(UIFolder.ActionButton)
local StageTrack = require(UIFolder.StageTrack)
local BossBar = require(UIFolder.BossBar)

-- Local layout/feel constants (not in Config/UI; reported as contract gaps). Phone points.
local K = {
	EDGE = 16, -- px from the safe-area edge
	HEALTH_MIN = 200, -- the Health bar shrinks on narrow screens so it never meets the StageTrack
	HEALTH_MAX = 300,
	HEALTH_HEIGHT = 32,
	LEVEL_PX = 44,
	XP_HEIGHT = 16,
	POWER_H = 34,
	BOSS_WIDTH = 440,
	-- The skill arc and the Dodge spot around Attack live in Logic/TouchLayout (tested: no overlaps).
	PC_BUTTON = 62,
	DRAG_MIN = 18, -- px before a touch skill press becomes drag-to-aim (01 §4)
	DRAG_MAX = 110, -- px of drag that maps to the full cast range
	LOW_HEALTH = 0.3, -- edge pulse below this Health fraction
	BOSS_POLL = 0.1,
	PARTY_ROW_W = 230,
	PARTY_ROW_H = 40,
	PARTY_CELL_W = 64, -- short canvases: allies sit side by side (portrait over a mini Health bar)
	PARTY_CELL_PORTRAIT = 36,
	PARTY_CELL_H = 36 + 4 + 10,
	PARTY_POLL = 0.25, -- seconds between ally Health reads
	RING_STALE = 1, -- seconds without a ReviveRing update = the ring is gone
	LUMI_SECONDS = 4.5, -- default bubble time (Lumi lines are skippable by moving)
	LUMI_MOVE_GRACE = 0.6, -- moving only skips the bubble after this long
	LUMI_DEDUPE = 1.5, -- HubController may forward the same LumiLine we already showed
	TRAVEL_MAX_SECONDS = 12, -- the travel screen never stays up longer than this on its own
	TRAVEL_MIN_SECONDS = 1.2,
	MAX_USES_PIPS = 3,
	-- One tip per travel screen (06 §14: biome image + one tip). ≤ 8 words each (UI/Text keys).
	TRAVEL_TIPS = { "tip1", "tip2", "tip3", "tip4", "tip5", "tip6", "tip7", "tip8" },
	MAX_STAR_PIPS = 5, -- Star Count: every 5th Attack (4 with the Faster Count Spark)
	TOUCH_CLUSTER = Vector2.new(400, 330), -- area the touch buttons live in (scaled by button size)
	-- Chunky Arcade HUD (UI_STYLE §5)
	TILE = 76, -- hub grid + dock tiles (PC / console)
	TILE_PHONE = 64, -- phones: the canvas is only ~390 pt tall
	RUN_TILE = 58, -- the run's compact Bag / Map / Party row (touch minimum 56)
	ROW_TILE = 56, -- top-right row (its timer line must clear Quick Chat's button under it)
	GAP = 10,
	RUN_ROW_Y = 32 + 6 + 44 + 8, -- the run tiles sit under the level/XP line (Health + gap + level + gap)
	DOCK_GAP = 12,
	ADVENTURE_W = 210,
	ADVENTURE_H = 84,
	HERO_CHIP_W = 300,
	HERO_CHIP_H = 64,
	HERO_PORTRAIT = 72,
	BOSS_MIN_W = 260, -- the BossBar shrinks to fit between the Health bar and the top-right row
	STAGE_H = 104, -- StageTrack (big node + number)
	BOSS_H = 100, -- BossBar (portrait + title)
	PROMPT_W = 620,
	PROMPT_H = 64,
	TOAST_W = 500,
	TOAST_H = 62,
	TOAST_ICON = 64,
	LOOT_W = 260, -- the corner loot feed (pickups): small rows on the right edge
	LOOT_H = 40,
	LOOT_TOP = 300, -- under the minimap / the top-right row
	LOOT_MAX = 5,
	LOOT_SECONDS = 3,
}

-- Square action buttons: yellow = the main action (Attack), blue = the rest; grey while locked.
local ACTION_VARIANT: { [string]: string } = {
	attack = "yellow",
	skill1 = "blue",
	skill2 = "blue",
	super = "blue",
	dodge = "blue",
}

-- Room kinds -> StageTrack node icons (Glyphs keys).
local ROOM_ICON: { [string]: string } = { fight = "room", bonus = "chest", elite = "crown", arena = "boss" }

local HUDController = {}

type ActionButton = {
	slot: string,
	view: ActionButtonKit.ActionButton, -- the kit's square button (key chip, drain, lock)
	toy: Widgets.ToyButton,
	glowStop: (() -> ())?, -- stops the "press this" pulse
	pips: { Frame },
	usesPips: { Frame },
	sparkBadge: Badge.Badge, -- "!" = a Spark waits for this skill
	sparkChip: TextLabel, -- ✦ = a Spark is picked
	sparkState: string,
	aimDot: Frame?,
	starPips: { Frame },
	center: Vector2,
	size: number,
	unlocked: boolean,
	lastCharges: number, -- dodge charges last painted (skip unchanged writes)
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

-- One IconTile on the HUD. `group` decides where it lives: "grid" (hub, left), "dock" (hub,
-- bottom), "row" (top-right, right-aligned in LayoutOrder) or "run" (runs, under the bars).
type TileDef = {
	id: string,
	group: string,
	icon: string,
	word: string,
	unlock: string, -- Progression.UnlockLadder id ("" = custom rule in tileUnlocked)
	menu: string, -- controller that opens on tap
	firstOpen: string?, -- Protocol.FirstOpen id: a "!" until the screen was opened once
	order: number,
	scene: string?, -- "hub" | "run" | "both" (default: "run" for the run group, else "hub")
	action: string?, -- call menu[action]() instead of toggling the menu open / closed
	variant: string?, -- IconTile face variant (nil = slate)
	walkTo: string?, -- Hub.Stations id: walk there first, open on arrival (the server's station rule)
}
type Tile = { def: TileDef, view: IconTile.IconTile, shown: boolean, unlocked: boolean }

local FO = Protocol.FirstOpen
local TILE_DEFS: { TileDef } = {
	{
		id = "forge",
		group = "grid",
		icon = "forge",
		word = "forge",
		unlock = "forge",
		menu = "ForgeController",
		firstOpen = FO.Forge,
		order = 1,
		walkTo = "forge",
	},
	{
		id = "board",
		group = "grid",
		icon = "board",
		word = "goals",
		unlock = "dailyGoals",
		menu = "DailyController",
		firstOpen = FO.Daily,
		order = 2,
		walkTo = "board",
	},
	{
		id = "party",
		group = "grid",
		icon = "party",
		word = "party",
		unlock = "party",
		menu = "PartyController",
		firstOpen = FO.Board,
		order = 3,
	},
	{ id = "bag", group = "dock", icon = "bag", word = "actBag", unlock = "bag", menu = "BagController", order = 1 },
	{
		id = "shop",
		group = "dock",
		icon = "shop",
		word = "shop",
		unlock = "shop",
		menu = "ShopController",
		firstOpen = FO.Shop,
		order = 2,
	},
	-- order 3 is the ADVENTURE! button
	{
		id = "hero",
		group = "dock",
		icon = "hero",
		word = "actHero",
		unlock = "heroStation",
		menu = "HeroPickerController",
		firstOpen = FO.Hero,
		order = 4,
		walkTo = "hero",
	},
	{
		id = "map",
		group = "dock",
		icon = "map",
		word = "actMap",
		unlock = "map",
		menu = "MapController",
		firstOpen = FO.Map,
		order = 5,
	},
	{ id = "runBag", group = "run", icon = "bag", word = "actBag", unlock = "bag", menu = "BagController", order = 1 },
	{ id = "runMap", group = "run", icon = "map", word = "actMap", unlock = "map", menu = "MapController", order = 2 },
	{
		id = "runParty",
		group = "run",
		icon = "party",
		word = "party",
		unlock = "party",
		menu = "PartyController",
		order = 3,
	},
	-- Top-right row, right-aligned (LayoutOrder runs left to right): hub = Ranks · gear · Gift,
	-- runs = Leave · gear. One owner and one gap for the whole row.
	{
		id = "leave",
		group = "row",
		icon = "portal",
		word = "leave",
		unlock = "",
		menu = "SettingsController",
		action = "requestLeave",
		variant = "red",
		order = 0,
		scene = "run",
	},
	{
		id = "ranks",
		group = "row",
		icon = "leaderboard",
		word = "ranks",
		unlock = "",
		menu = "LeaderboardController",
		firstOpen = FO.Leaderboard,
		order = 1,
	},
	{
		id = "settings",
		group = "row",
		icon = "settings",
		word = "",
		unlock = "",
		menu = "SettingsController",
		order = 2,
		scene = "both",
	},
	{
		id = "gift",
		group = "row",
		icon = "gift",
		word = "gifts",
		unlock = "welcomeGifts",
		menu = "WelcomeGiftController",
		firstOpen = FO.Gifts,
		order = 3,
	},
}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

-- Every HUD instance the build functions create (filled in by HUDController.Init).
type UiRefs = {
	canvas: Frame,
	topLeft: Frame,
	heart: TextLabel,
	healthBar: Widgets.Bar,
	xpBar: Widgets.Bar,
	levelLabel: TextLabel,
	levelCircle: Frame,
	powerFrame: Frame,
	powerLabel: TextLabel,
	powerArrow: TextLabel,
	heroChip: Frame,
	heroPortrait: Widgets.IconView,
	heroName: TextLabel,
	heroLevel: TextLabel,
	heroXp: Widgets.Bar,
	heroPower: Frame, -- where the Power label sits in the hub
	grid: Frame,
	dock: Frame,
	dockScale: UIScale,
	runRow: Frame,
	row: Frame,
	tiles: { [string]: Tile },
	adventure: ArcadeButton.ArcadeButton,
	gold: CurrencyBar.CurrencyBar,
	storyLabel: TextLabel,
	stage: StageTrack.StageTrack,
	boss: BossBar.BossBar,
	bossNotches: Frame,
	promptAnchor: Frame,
	toastHost: Frame,
	lootFeed: Frame?, -- the corner loot feed (HUDController.loot)
	toastCard: Frame,
	toastFill: UIGradient,
	toastIcon: Widgets.IconView,
	toastText: TextLabel,
	lowHealthEdge: Frame,
	lowHealthStroke: UIStroke,
	deathLabel: TextLabel,
	touchRoot: Frame,
	pcRoot: Frame,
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
	travelRetry: ArcadeButton.ArcadeButton,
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
local Ui: UiRefs = { partyRows = {}, tiles = {} } :: any

local touchButtons: { [string]: ActionButton } = {}
local pcButtons: { [string]: ActionButton } = {}

-- Mutable view state (one table keeps the file under Luau's 200-locals limit).
local S = {
	combatVisible = true,
	tilesSettled = false, -- tiles pop in only for unlocks after the first refresh
	bossEntityId = 0,
	bossMaxHp = 0,
	bossName = "",
	bossPollAccumulator = 0,
	bossTargets = {} :: { any },
	lowHealthTween = nil :: Tween?,
	shownPower = -1,
	powerFlashPending = false,
	cancelPowerCount = nil :: (() -> ())?,
	shownGold = -1,
	adventureArmed = false,
	sparkOverrides = {} :: { [string]: string }, -- setSparkBadge from SparkController wins until the next refresh
	rings = {} :: { [number]: Ring }, -- userId -> latest ReviveRing
	partyPollAccumulator = 0,
	lumiShownAt = 0,
	lumiLastText = "",
	lumiToken = 0,
	countdownToken = 0,
	travelToken = 0,
	travelShownAt = 0,
	retryFn = nil :: (() -> ())?,
	bonusToken = 0,
	tipIndex = 0,
	starCount = 0, -- Vela's Attack shots since the last Star Bolt (predicted; CombatMarks resyncs)
	lanternWasOn = false,
	endingSeenThisSession = false,
	toastQueue = {} :: { ToastEntry },
	toastRunning = false,
	lootOrder = 0, -- LayoutOrder of the newest loot feed row
	-- StageTrack: "none" (hub / prologue), "rooms" (a zone run) or "climb" (endless floors)
	stageMode = "none",
	roomIds = {} :: { string },
	roomKinds = {} :: { string },
	roomIndex = 1,
	climbFloor = 1,
	giftSecond = -1, -- last whole second the gift countdown showed
	giftWrapped = false,
	partyCompact = false, -- the countdown passed UTC midnight: "…" until the server's WelcomeGift update
	tilesDirty = false, -- refreshTiles at most once per Heartbeat for ClientState changes
	storyWanted = false, -- refreshStory has a line to show
	storyFits = true, -- relayout found room for it
	walkToken = 0, -- the current walk-to-station (hub tiles); a new tap cancels the old one
	walkStop = nil :: (() -> ())?, -- disconnects the current walk's listeners
	tileSize = K.TILE,
}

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

-- A looping tween that Reduced Motion replaces with the steady end state (05 §7 motion).
local function loopTween(target: Instance, seconds: number, props: { [string]: any }): Tween?
	if Widgets.isReducedMotion() then
		return nil
	end
	local t = TweenService:Create(
		target,
		TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		props
	)
	t:Play()
	return t
end

-- Paints `surface` with a Theme variant/card pair now and again after every color-blind change.
local function paint(surface: GuiObject, pair: () -> Theme.Pair): UIGradient
	local gradient = Widgets.fill(surface, pair())
	Widgets.onRepaint(surface, function()
		gradient.Color = Theme.sequence(pair())
	end)
	return gradient
end

---------------------------------------------------------------------------------------------
-- Action buttons: the kit's square ActionButton (square, flat face, one Ink outline, key chip
-- on PC, draining cooldown overlay with big stroked seconds). Extra marks (Spark chip, uses /
-- charge pips, Star Count) are small squares on top (UI_KIT §11b).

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
	local view = ActionButtonKit.new(parent, {
		name = slot,
		icon = Glyphs.ActionIcon[slot] or "?",
		size = sizePx,
		position = pos,
		variant = ACTION_VARIANT[slot] or "blue",
		bigNumberBelow = UI.Cooldown.bigNumberBelow,
	})
	local toy = view.toy
	toy.button.ZIndex = 2

	-- "!" = a Spark waits (the kit's bobbing red badge), ✦ = a Spark is picked (02 §3, 05 §8).
	local sparkChip =
		Widgets.label(toy.button, "Spark", Glyphs.ActionIcon.spark, 18, UDim2.fromOffset(26, 26), nil, true)
	sparkChip.AnchorPoint = Vector2.new(0.5, 0.5)
	sparkChip.Position = UDim2.new(1, -4, 0, 4)
	sparkChip.BackgroundColor3 = Theme.Arcade.Trough
	sparkChip.BackgroundTransparency = 0
	sparkChip.TextColor3 = Theme.Cyan
	sparkChip.ZIndex = 11
	Widgets.outline(sparkChip, true)
	sparkChip.Visible = false

	-- "uses" pips for multi-use skills (Double Leap, Two Mines); built once, shown when max > 1.
	local usesPips: { Frame } = {}
	if slot ~= "dodge" and slot ~= "attack" then
		for i = 1, K.MAX_USES_PIPS do
			local pip = Widgets.frame(toy.button, "Use" .. i, UDim2.fromOffset(11, 11), nil, Theme.White)
			pip.ZIndex = 6
			pip.Visible = false
			Widgets.stroke(pip, 2, Theme.Arcade.Ink)
			usesPips[i] = pip
		end
	end

	-- Star Count (Vela's Special): a row of small diamonds over the Attack button.
	local starPips: { Frame } = {}
	if slot == "attack" then
		for i = 1, K.MAX_STAR_PIPS do
			local pip = Widgets.frame(toy.button, "Star" .. i, UDim2.fromOffset(13, 13), nil, Theme.Disabled)
			pip.Position = UDim2.new(0.5, (i - (K.MAX_STAR_PIPS + 1) / 2) * 16 - 6, 0, -18)
			pip.Rotation = 45
			pip.ZIndex = 6
			pip.Visible = false
			Widgets.stroke(pip, 2, Theme.Arcade.Ink)
			starPips[i] = pip
		end
	end

	local pips: { Frame } = {}
	if slot == "dodge" then
		for i = 1, Skills.Dodge.charges do
			local pip = Widgets.frame(toy.button, "Pip" .. i, UDim2.fromOffset(13, 13), nil, Theme.Cyan)
			pip.Position = UDim2.new(0.5, (i - (Skills.Dodge.charges + 1) / 2) * 17 - 6, 1, 2)
			pip.ZIndex = 6
			Widgets.stroke(pip, 2, Theme.Arcade.Ink)
			pips[i] = pip
		end
	end

	return {
		slot = slot,
		view = view,
		toy = toy,
		glowStop = nil,
		pips = pips,
		usesPips = usesPips,
		sparkBadge = view.badge,
		sparkChip = sparkChip,
		sparkState = "none",
		aimDot = nil,
		starPips = starPips,
		center = center,
		size = sizePx,
		unlocked = true,
		lastCharges = -1,
		cooling = false,
	}
end

local function stopGlow(b: ActionButton)
	local stop = b.glowStop
	if stop then
		b.glowStop = nil
		stop()
	end
end

-- The kit's "press this" pulse on the button's Ink outline; it follows Reduced Motion by itself.
local function startGlow(b: ActionButton)
	stopGlow(b)
	b.glowStop = Widgets.glow(b.toy.face, Theme.Cyan)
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
		Widgets.outline(dot, true)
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
			-- The kit's lock look, kept interactable (a tap on a locked skill explains itself), so
			-- view.isLocked() stays true while the button looks locked.
			b.view.setLocked(not unlocked, Text.f("lvN", unlockLevel(slot)), true)
			if unlocked ~= b.unlocked then
				b.unlocked = unlocked
				if unlocked then
					Widgets.pop(b.toy.button, 0.3)
				else
					stopGlow(b)
				end
			end
		end
	end
end

local function updateButton(b: ActionButton, Input: any)
	if not b.unlocked then
		return -- the kit's lock already cleared the drain and the seconds
	end
	local remaining, total = Input.getCooldown(b.slot)
	-- The kit's setCooldown skips every write while nothing visible changes (no per-frame allocs).
	b.view.setCooldown(remaining, total)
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
		if charges ~= b.lastCharges then
			b.lastCharges = charges
			for i, pip in b.pips do
				pip.BackgroundColor3 = if charges >= i then Theme.Cyan else Theme.Disabled
			end
		end
	end
	if #b.usesPips > 0 and Input.getUses then
		local left, max = Input.getUses(b.slot)
		local shown = if max > 1 then math.min(max, K.MAX_USES_PIPS) else 0
		for i, pip in b.usesPips do
			pip.Visible = i <= shown
			if i <= shown then
				pip.Position = UDim2.new(0.5, (i - (shown + 1) / 2) * 14 - 5, 1, 1)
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
	b.sparkChip.Visible = state == "picked"
	b.sparkBadge.set(state == "waiting")
end

-- Badge state per skill slot from the profile mirror: picked beats waiting beats none.
local function sparkStateFor(slot: string): string
	local override = S.sparkOverrides[slot]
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
				b.view.setIcon(Glyphs.skillIcon(heroId, slot))
			end
		end
	end
end

local function activeSet(): { [string]: ActionButton }
	return if inputKind() == "Touch" then touchButtons else pcButtons
end

local function refreshButtonSet()
	local touch = inputKind() == "Touch"
	Ui.touchRoot.Visible = S.combatVisible and touch
	Ui.pcRoot.Visible = S.combatVisible and not touch
	local kind = inputKind()
	for slot, b in pcButtons do
		b.view.setKey(Glyphs.keyFor(slot, kind))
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
	local scale = (UI.Settings.buttonScale :: any)[tostring(setting("buttonSize"))] or 1
	local opacity = math.clamp(tonumber(setting("buttonOpacity")) or 1, 0.05, 1)
	Ui.touchCluster.AnchorPoint = Vector2.new(1, 1)
	Ui.touchCluster.Position = UDim2.fromScale(1, 1)
	Ui.touchScale.Scale = scale
	local soft = (1 - opacity) * 0.6
	for _, b in touchButtons do
		local half = b.size / 2
		local pos = UDim2.new(1, b.center.X - half, 1, b.center.Y - half)
		b.toy.button.Position = pos
		-- The kit fades its own parts (face, icon, drain, seconds, lock); the HUD's
		-- extras (Spark chip, pips) follow here.
		b.view.setOpacity(opacity)
		b.sparkChip.TextTransparency = soft
		b.sparkChip.BackgroundTransparency = soft
		for _, list in { b.pips, b.usesPips, b.starPips } do
			for _, pip in list do
				pip.BackgroundTransparency = soft
				local stroke = pip:FindFirstChildOfClass("UIStroke")
				if stroke then
					stroke.Transparency = soft
				end
			end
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
		S.starCount = S.starCount % every
	end
	for _, set in { touchButtons, pcButtons } do
		local b = set.attack
		if b then
			for i, pip in b.starPips do
				pip.Visible = i <= every
				pip.BackgroundColor3 = if i <= S.starCount then Theme.Arcade.GoldText else Theme.Disabled
			end
		end
	end
end

local function onAttackCast()
	local every = starEvery()
	if every == 0 then
		return
	end
	S.starCount += 1
	if S.starCount >= every then
		-- This shot was the Star Bolt: flash the row, start again.
		S.starCount = 0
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
-- Build: run bars (top-left)

-- In runs ⚡ Power sits right of the Bag / Map / Party tiles (keeps the left column short on phones).
local function runPowerPosition(): UDim2
	return UDim2.fromOffset(3 * K.RUN_TILE + 2 * K.GAP + 12, K.RUN_ROW_Y + (K.RUN_TILE - K.POWER_H) / 2)
end

local function buildTopLeft()
	local root = Widgets.frame(Ui.canvas, "TopLeft", UDim2.fromOffset(K.HEALTH_MAX + 60, K.RUN_ROW_Y + K.RUN_TILE))
	root.Position = UDim2.fromOffset(K.EDGE, K.EDGE)
	Ui.topLeft = root
	Ui.heart = Widgets.label(
		root,
		"Heart",
		Glyphs.ActionIcon.heart,
		34,
		UDim2.fromOffset(40, K.HEALTH_HEIGHT),
		UDim2.fromOffset(0, -1),
		true
	)
	Ui.heart.TextColor3 = Theme.Health
	Ui.heart.ZIndex = 4
	Ui.healthBar = Widgets.bar(
		root,
		"Health",
		UDim2.fromOffset(K.HEALTH_MAX, K.HEALTH_HEIGHT),
		UDim2.fromOffset(40, 0),
		Theme.Health,
		22
	)

	-- Level: a round blue chip with the number, the XP bar runs out of it.
	Ui.levelCircle = Widgets.frame(
		root,
		"Level",
		UDim2.fromOffset(K.LEVEL_PX, K.LEVEL_PX),
		UDim2.fromOffset(0, K.HEALTH_HEIGHT + 6),
		Color3.new(1, 1, 1)
	)
	Ui.levelCircle.ZIndex = 3
	Widgets.corner(Ui.levelCircle, 0.5)
	Widgets.outline(Ui.levelCircle, true)
	paint(Ui.levelCircle, function()
		return Theme.variant("blue")
	end)
	Ui.levelLabel = Widgets.label(Ui.levelCircle, "Text", "1", 22, UDim2.fromScale(1, 1), nil, true)
	Ui.levelLabel.ZIndex = 4
	Ui.xpBar = Widgets.bar(
		root,
		"Xp",
		UDim2.fromOffset(K.HEALTH_MAX - 60, K.XP_HEIGHT),
		UDim2.fromOffset(K.LEVEL_PX - 4, K.HEALTH_HEIGHT + 6 + (K.LEVEL_PX - K.XP_HEIGHT) / 2),
		Theme.Xp,
		12
	)
	Ui.xpBar.text.Visible = false
	-- Party (two heads) and catch-up (×2) XP icons sit at the end of the XP bar (02 §4.2).
	Ui.xpPartyIcon = Widgets.label(root, "XpParty", "👥", 18, UDim2.fromOffset(28, 24), nil, true)
	Ui.xpPartyIcon.Visible = false
	Ui.xpCatchUpIcon = Widgets.label(root, "XpCatchUp", "×2", 18, UDim2.fromOffset(32, 24), nil, true)
	Ui.xpCatchUpIcon.TextColor3 = Theme.Arcade.GoldText
	Ui.xpCatchUpIcon.Visible = false

	-- ⚡ Power: stroked gold number (lives here in runs, under the hero chip in the hub).
	Ui.powerFrame = Widgets.frame(root, "Power", UDim2.fromOffset(200, K.POWER_H), runPowerPosition())
	Ui.powerLabel = Widgets.label(Ui.powerFrame, "Value", "⚡ 0", 26, UDim2.fromOffset(140, K.POWER_H), nil, true)
	Ui.powerLabel.TextXAlignment = Enum.TextXAlignment.Left
	Ui.powerLabel.TextColor3 = Theme.Arcade.GoldText
	Ui.powerArrow =
		Widgets.label(Ui.powerFrame, "Up", "▲", 24, UDim2.fromOffset(40, K.POWER_H), UDim2.fromOffset(140, 0), true)
	Ui.powerArrow.TextColor3 = Theme.Better
	Ui.powerArrow.Visible = false
	Ui.powerFrame.Visible = false

	-- The compact Bag / Map / Party row under the bars (UI_STYLE §5 runs).
	Ui.runRow = Widgets.frame(
		Ui.canvas,
		"RunTiles",
		UDim2.fromOffset(3 * K.RUN_TILE + 2 * K.GAP, K.RUN_TILE),
		UDim2.fromOffset(K.EDGE, K.EDGE + K.RUN_ROW_Y)
	)
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, K.GAP)
	list.Parent = Ui.runRow
end

-- Hub top-center: hero portrait + name + level + a thin XP bar (UI_STYLE §5 hub).
local function buildHeroChip()
	local chip = Widgets.panel(
		Ui.canvas,
		"HeroChip",
		UDim2.fromOffset(K.HERO_CHIP_W, K.HERO_CHIP_H),
		UDim2.new(0.5, K.HERO_PORTRAIT / 4, 0, K.EDGE)
	)
	chip.AnchorPoint = Vector2.new(0.5, 0)
	Ui.heroChip = chip
	local disc = Widgets.frame(
		chip,
		"Portrait",
		UDim2.fromOffset(K.HERO_PORTRAIT, K.HERO_PORTRAIT),
		UDim2.new(0, -K.HERO_PORTRAIT / 2, 0.5, -K.HERO_PORTRAIT / 2),
		Color3.new(1, 1, 1)
	)
	disc.ZIndex = 4
	Widgets.outline(disc)
	paint(disc, function()
		return Theme.variant("blue")
	end)
	Ui.heroPortrait = Widgets.icon(disc, "Icon", "hero", 40, UDim2.fromScale(0.8, 0.8))
	Ui.heroPortrait.root.AnchorPoint = Vector2.new(0.5, 0.5)
	Ui.heroPortrait.root.Position = UDim2.fromScale(0.5, 0.5)
	Ui.heroPortrait.text.ZIndex = 5
	Ui.heroPortrait.image.ZIndex = 5
	local left = K.HERO_PORTRAIT / 2 + 8
	Ui.heroName = Widgets.label(chip, "Name", "", 24, UDim2.new(0.62, -left, 0, 34), UDim2.fromOffset(left, 2), true)
	Ui.heroName.TextXAlignment = Enum.TextXAlignment.Left
	Ui.heroName.TextWrapped = false
	Ui.heroName.ZIndex = 3
	Widgets.fit(Ui.heroName, 24)
	Ui.heroLevel = Widgets.label(chip, "Level", "", 22, UDim2.new(0.38, -10, 0, 34), UDim2.fromScale(0.62, 0), true)
	Ui.heroLevel.TextXAlignment = Enum.TextXAlignment.Right
	Ui.heroLevel.TextColor3 = Theme.Arcade.GoldText
	Ui.heroLevel.ZIndex = 3
	Ui.heroXp = Widgets.bar(chip, "Xp", UDim2.new(1, -left - 10, 0, 14), UDim2.new(0, left, 1, -22), Theme.Xp, 12)
	Ui.heroXp.text.Visible = false
	Ui.heroXp.frame.ZIndex = 3
	-- The Power label moves here in the hub (gear is chosen in the hub).
	Ui.heroPower = Widgets.frame(chip, "PowerSlot", UDim2.fromOffset(200, K.POWER_H), UDim2.new(0, left, 1, 6))
end

-- Up to 3 ally portraits under the run tiles (05 §4.2 "party: ◉◉◉ mini HP").
local function buildParty()
	Ui.partyRoot = Widgets.frame(
		Ui.canvas,
		"Party",
		UDim2.fromOffset(K.PARTY_ROW_W, 3 * (K.PARTY_ROW_H + 6)),
		UDim2.fromOffset(K.EDGE, K.EDGE + K.RUN_ROW_Y + K.RUN_TILE + 10)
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
		Widgets.outline(portrait, true)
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

-- Rows (portrait + name + Health) or, on short canvases, side-by-side cells (portrait over a
-- mini Health bar, no name) so the column never runs into the bottom-left thumbstick corner.
local function layoutParty(compact: boolean)
	local P, RH = K.PARTY_CELL_PORTRAIT, K.PARTY_ROW_H
	if compact then
		Ui.partyRoot.Size = UDim2.fromOffset(3 * K.PARTY_CELL_W + 2 * 6, K.PARTY_CELL_H)
	else
		Ui.partyRoot.Size = UDim2.fromOffset(K.PARTY_ROW_W, 3 * (RH + 6))
	end
	for i, row in Ui.partyRows do
		if compact then
			row.frame.Size = UDim2.fromOffset(K.PARTY_CELL_W, K.PARTY_CELL_H)
			row.frame.Position = UDim2.fromOffset((i - 1) * (K.PARTY_CELL_W + 6), 0)
			row.portrait.Size = UDim2.fromOffset(P, P)
			row.portrait.Position = UDim2.fromOffset((K.PARTY_CELL_W - P) / 2, 0)
			row.name.Visible = false
			row.bar.frame.Size = UDim2.fromOffset(K.PARTY_CELL_W, 10)
			row.bar.frame.Position = UDim2.fromOffset(0, P + 4)
			row.flag.Position = UDim2.fromOffset(K.PARTY_CELL_W - 22, -6)
			row.lantern.Position = UDim2.fromOffset(-2, -6)
		else
			row.frame.Size = UDim2.fromOffset(K.PARTY_ROW_W, RH)
			row.frame.Position = UDim2.fromOffset(0, (i - 1) * (RH + 6))
			row.portrait.Size = UDim2.fromOffset(RH, RH)
			row.portrait.Position = UDim2.new()
			row.name.Visible = true
			row.bar.frame.Size = UDim2.fromOffset(K.PARTY_ROW_W - RH - 10, 14)
			row.bar.frame.Position = UDim2.fromOffset(RH + 6, 22)
			row.flag.Position = UDim2.new(1, -26, 0, 0)
			row.lantern.Position = UDim2.new(1, -52, 0, 0)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Build: tiles (hub grid, hub dock, top-right row, run row)

local function nearStation(id: string): boolean
	local root = heroRoot()
	local station = (Hub.Stations :: any)[id]
	if root == nil or station == nil then
		return false
	end
	local dx, dz = root.Position.X - station.pos[1], root.Position.Z - station.pos[2]
	local r = Hub.Adventure.arriveRadius
	return dx * dx + dz * dz <= r * r
end

-- Forge, Board and Hero act only at their station (the server checks range), so their hub tiles
-- walk the hero there first and open the screen on arrival, like ADVENTURE! does for the Map.
-- A new tap (or reaching nowhere) cancels the walk.
local function walkToStation(id: string, onArrive: () -> ())
	S.walkToken += 1
	local token = S.walkToken
	if S.walkStop then
		S.walkStop()
	end
	local root = heroRoot()
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local station = (Hub.Stations :: any)[id]
	if nearStation(id) or root == nil or humanoid == nil or station == nil then
		onArrive()
		return
	end
	local pos = station.pos
	-- Stop a little in front of the station (toward the plaza center) so we never walk into it.
	local dx, dz = Hub.center[1] - pos[1], Hub.center[2] - pos[2]
	local len = math.max(1e-3, math.sqrt(dx * dx + dz * dz))
	local stop = Hub.Adventure.arriveRadius * 0.5
	humanoid:MoveTo(Vector3.new(pos[1] + dx / len * stop, root.Position.Y, pos[2] + dz / len * stop))
	local beat: RBXScriptConnection? = nil
	local finished: RBXScriptConnection? = nil
	local function done()
		if beat then
			beat:Disconnect()
		end
		if finished then
			finished:Disconnect()
		end
		if S.walkStop == done then
			S.walkStop = nil
		end
	end
	S.walkStop = done
	beat = RunService.Heartbeat:Connect(function()
		if token ~= S.walkToken or S.combatVisible then
			done()
		elseif nearStation(id) then
			done()
			onArrive()
		end
	end)
	finished = humanoid.MoveToFinished:Connect(function(reached: boolean)
		if not reached then
			done() -- walked off or got stuck: wait for a new tap
		end
	end)
end

local function openMenu(def: TileDef)
	playSound("UIClick")
	local c = controller(def.menu)
	if c == nil then
		return
	end
	if def.action then
		local fn = c[def.action]
		if type(fn) == "function" then
			fn()
		end
		return
	end
	if c.isOpen and c.isOpen() and c.close then
		S.walkToken += 1
		c.close()
	elseif c.open then
		if def.walkTo and not S.combatVisible then
			walkToStation(def.walkTo, c.open)
		else
			c.open()
		end
	end
end

local function buildTiles()
	S.tileSize = if Scale.isPhone() then K.TILE_PHONE else K.TILE
	local T = S.tileSize

	-- Hub left: a 2-wide grid.
	Ui.grid = Widgets.frame(Ui.canvas, "Tiles", UDim2.fromOffset(2 * T + K.GAP, 2 * T + K.GAP))
	Ui.grid.Position = UDim2.fromOffset(K.EDGE, K.EDGE + 4)
	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.fromOffset(T, T)
	gridLayout.CellPadding = UDim2.fromOffset(K.GAP, K.GAP)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.FillDirectionMaxCells = 2
	gridLayout.Parent = Ui.grid

	-- Hub bottom: the dock, centered, the yellow ADVENTURE! in the middle.
	Ui.dock = Widgets.frame(Ui.canvas, "Dock", UDim2.fromOffset(0, K.ADVENTURE_H))
	Ui.dock.AnchorPoint = Vector2.new(0.5, 1)
	Ui.dock.Position = UDim2.new(0.5, 0, 1, -K.EDGE)
	Ui.dock.AutomaticSize = Enum.AutomaticSize.X
	Ui.dockScale = Instance.new("UIScale")
	Ui.dockScale.Parent = Ui.dock
	local dockLayout = Instance.new("UIListLayout")
	dockLayout.FillDirection = Enum.FillDirection.Horizontal
	dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
	dockLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	dockLayout.Padding = UDim.new(0, K.DOCK_GAP)
	dockLayout.Parent = Ui.dock

	-- Top-right: one right-aligned row with one gap (hub: Ranks · gear · Gift; runs: Leave · gear).
	Ui.row = Widgets.frame(Ui.canvas, "TopRight", UDim2.fromOffset(0, K.ROW_TILE))
	Ui.row.AnchorPoint = Vector2.new(1, 0)
	Ui.row.Position = UDim2.new(1, -K.EDGE, 0, K.EDGE + 4)
	Ui.row.AutomaticSize = Enum.AutomaticSize.X
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Padding = UDim.new(0, K.GAP)
	rowLayout.Parent = Ui.row

	for _, def in TILE_DEFS do
		local parent: Instance = if def.group == "grid"
			then Ui.grid
			elseif def.group == "dock" then Ui.dock
			elseif def.group == "run" then Ui.runRow
			else Ui.row
		local size = if def.group == "run" then K.RUN_TILE elseif def.group == "row" then K.ROW_TILE else T
		local view = IconTile.new(parent, {
			name = def.id,
			icon = def.icon,
			label = if def.word ~= "" then Text.get(def.word) else nil,
			size = size,
			layoutOrder = def.order,
			-- Packed tiles: labels overhang at most half the gap, and long words wrap to a second
			-- line at the text floor instead of running into the neighbour (UI_KIT IconTile).
			labelOverhang = if def.group == "dock" then nil else math.floor(K.GAP / 2),
			labelLines = 2,
			-- Like the references: the bottom dock is bare big icons with stroked labels; the left
			-- grid, the top-right row and the run column are dark, translucent HUD tiles.
			style = if def.group == "dock" then "bare" else "hud",
		})
		view.button.Visible = false
		if def.variant then
			view.setVariant(def.variant)
		end
		if def.group == "row" then
			-- Row tiles hang their timer line under the tile (the gear row reads level).
			view.timer.Position = UDim2.new(0, -8, 1, 2)
		end
		trove:Connect(view.button.Activated, function()
			openMenu(def)
		end)
		Ui.tiles[def.id] = { def = def, view = view, shown = false, unlocked = false }
	end

	-- ADVENTURE!: the one big yellow action of the hub; runs to the Map (05 §4.5).
	Ui.adventure = ArcadeButton.new(Ui.dock, {
		name = "Adventure",
		size = UDim2.fromOffset(K.ADVENTURE_W, K.ADVENTURE_H),
		variant = "yellow",
		text = Text.get("adventure"),
		textPx = 30,
		icon = "adventure",
	})
	Ui.adventure.button.LayoutOrder = 3
	Ui.adventure.button.Visible = false
	trove:Add(function()
		if S.walkStop then
			S.walkStop()
		end
	end)
end

local function buildGold()
	Ui.gold = CurrencyBar.new(Ui.canvas, {
		name = "Gold",
		position = UDim2.new(0, K.EDGE, 1, -K.EDGE),
		anchor = Vector2.new(0, 1),
		icon = "gold",
	})
	-- Hub only: the one story line (05 §4.5 "Story: Heal Glimmerwood (n/3)"), right above the Gold bar.
	Ui.storyLabel = Widgets.label(Ui.canvas, "Story", "", 18, UDim2.fromOffset(380, 26), nil, false)
	Ui.storyLabel.AnchorPoint = Vector2.new(0, 1)
	Ui.storyLabel.TextXAlignment = Enum.TextXAlignment.Left
	Ui.storyLabel.Visible = false
end

---------------------------------------------------------------------------------------------
-- Build: overlay pieces

-- Revive chip (01 §9): no button and no remote; it only says where to stand and how it goes.
local function buildRevive(parent: Frame)
	Ui.reviveChip = Widgets.panel(parent, "Revive", UDim2.fromOffset(380, 70), UDim2.new(0.5, -190, 0, K.EDGE + 220))
	local icon = Widgets.label(
		Ui.reviveChip,
		"Icon",
		Glyphs.ActionIcon.ring,
		34,
		UDim2.fromOffset(52, 52),
		UDim2.fromOffset(6, 6)
	)
	icon.TextColor3 = Theme.Cyan
	icon.ZIndex = 3
	Ui.reviveText =
		Widgets.label(Ui.reviveChip, "Text", "", 22, UDim2.new(1, -70, 0, 36), UDim2.fromOffset(60, 2), true)
	Ui.reviveText.TextXAlignment = Enum.TextXAlignment.Left
	Ui.reviveText.ZIndex = 3
	Ui.reviveBar =
		Widgets.bar(Ui.reviveChip, "Progress", UDim2.new(1, -74, 0, 18), UDim2.fromOffset(60, 42), Theme.Cyan, 10)
	Ui.reviveBar.text.Visible = false
	Ui.reviveChip.Visible = false
end

-- Bonus room banner (04 §3.5): below the revive chip so both can show at once.
local function buildBonus(parent: Frame)
	Ui.bonusFrame = Widgets.panel(parent, "BonusRoom", UDim2.fromOffset(380, 74), UDim2.new(0.5, -190, 0, K.EDGE + 296))
	Ui.bonusIcon = Widgets.label(Ui.bonusFrame, "Icon", "", 34, UDim2.fromOffset(52, 52), UDim2.fromOffset(6, 6), true)
	Ui.bonusIcon.ZIndex = 3
	Ui.bonusIcon.Rotation = UI.Arcade.window.iconTilt
	Ui.bonusTitle =
		Widgets.label(Ui.bonusFrame, "Title", "", 22, UDim2.new(1, -140, 0, 36), UDim2.fromOffset(60, 2), true)
	Ui.bonusTitle.TextXAlignment = Enum.TextXAlignment.Left
	Ui.bonusTitle.ZIndex = 3
	Ui.bonusTimer =
		Widgets.label(Ui.bonusFrame, "Timer", "", 22, UDim2.fromOffset(70, 36), UDim2.new(1, -78, 0, 2), true)
	Ui.bonusTimer.TextColor3 = Theme.Arcade.GoldText
	Ui.bonusTimer.ZIndex = 3
	Ui.bonusBar = Widgets.bar(
		Ui.bonusFrame,
		"Progress",
		UDim2.new(1, -74, 0, 22),
		UDim2.fromOffset(60, 42),
		Theme.Arcade.GoldText,
		16
	)
	Ui.bonusFrame.Visible = false
end

-- Lumi's portrait bubble (04 §5): bottom-center, out of the sacred middle, skipped by moving.
local function buildLumi(parent: Frame)
	Ui.lumiFrame = Widgets.panel(parent, "Lumi", UDim2.fromOffset(480, 88), UDim2.new(0.5, -240, 1, -K.EDGE - 210))
	local portrait = Widgets.frame(
		Ui.lumiFrame,
		"Portrait",
		UDim2.fromOffset(72, 72),
		UDim2.fromOffset(-18, -14),
		Color3.new(1, 1, 1)
	)
	portrait.ZIndex = 4
	portrait.Rotation = UI.Arcade.window.iconTilt
	Widgets.outline(portrait)
	paint(portrait, function()
		return Theme.variant("yellow")
	end)
	local image = AssetIds.content((AssetIds.Images :: any)[Lumi.PortraitImage])
	if image then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = image
		img.ZIndex = 5
		img.Parent = portrait
	else
		local glyph = Widgets.label(portrait, "Glyph", Glyphs.ActionIcon.lumi, 36, UDim2.fromScale(1, 1), nil, true)
		glyph.ZIndex = 5
	end
	local name =
		Widgets.label(Ui.lumiFrame, "Name", Lumi.Name, 18, UDim2.fromOffset(160, 22), UDim2.fromOffset(64, 6), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextColor3 = Theme.Arcade.GoldText
	name.ZIndex = 3
	Ui.lumiText = Widgets.label(Ui.lumiFrame, "Text", "", 22, UDim2.new(1, -76, 0, 56), UDim2.fromOffset(64, 28), false)
	Ui.lumiText.TextXAlignment = Enum.TextXAlignment.Left
	Ui.lumiText.ZIndex = 3
	Ui.lumiFrame.Visible = false
end

local function buildCountdown(parent: Frame)
	Ui.countdownLabel = Widgets.label(
		parent,
		"Countdown",
		"",
		80,
		UDim2.fromOffset(200, 96),
		UDim2.new(0.5, -100, 0, K.EDGE + 230),
		true
	)
	Ui.countdownLabel.TextColor3 = Theme.Arcade.GoldText
	Ui.countdownLabel.Visible = false
end

local function buildAfk(parent: Frame)
	Ui.afkBubble = Widgets.panel(parent, "StillThere", UDim2.fromOffset(320, 64), UDim2.new(0.5, -160, 0.42, -32))
	Ui.afkText = Widgets.label(Ui.afkBubble, "Text", "", 24, UDim2.fromScale(1, 1), nil, true)
	Ui.afkText.ZIndex = 3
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
	Ui.travelCrystal = Widgets.frame(
		Ui.travelScreen,
		"Crystal",
		UDim2.fromOffset(76, 76),
		UDim2.fromScale(0.5, 0.38),
		Color3.new(1, 1, 1)
	)
	Ui.travelCrystal.AnchorPoint = Vector2.new(0.5, 0.5)
	Ui.travelCrystal.Rotation = 45
	Ui.travelCrystal.ZIndex = 41
	Widgets.outline(Ui.travelCrystal)
	paint(Ui.travelCrystal, function()
		return Theme.variant("blue")
	end)
	Ui.travelTitle =
		Widgets.label(Ui.travelScreen, "Text", "", 44, UDim2.new(1, -40, 0, 64), UDim2.new(0, 20, 0.52, 0), true)
	Ui.travelTitle.ZIndex = 41
	Ui.travelTip =
		Widgets.label(Ui.travelScreen, "Tip", "", 22, UDim2.new(1, -40, 0, 34), UDim2.new(0, 20, 0.52, 70), false)
	Ui.travelTip.ZIndex = 41
	Ui.travelRetry = ArcadeButton.new(Ui.travelScreen, {
		name = "Retry",
		size = UDim2.fromOffset(260, 72),
		position = UDim2.new(0.5, -130, 0.52, 114),
		variant = "green",
		text = Text.tr(UI.Toasts.teleportFail),
		textPx = 28,
	})
	Ui.travelRetry.button.ZIndex = 42
	Ui.travelRetry.toy.face.ZIndex = 43
	Ui.travelRetry.label.ZIndex = 44
	Ui.travelRetry.button.Visible = false
end

local function buildBoss()
	Ui.boss = BossBar.new(Ui.canvas, {
		name = "Boss",
		position = UDim2.new(0.5, 0, 0, K.EDGE - 4),
		width = K.BOSS_WIDTH,
		title = Text.get("bossFight"),
	})
	Ui.bossNotches = Widgets.frame(Ui.boss.bar.frame, "Notches", UDim2.fromScale(1, 1))
	Ui.bossNotches.ZIndex = 4
	Ui.boss.root.Visible = false
	Ui.stage = StageTrack.new(Ui.canvas, { name = "Stage", position = UDim2.new(0.5, 0, 0, K.EDGE - 6) })
	Ui.stage.root.Visible = false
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
	local boxes = TouchLayout.boxes({
		attack = attackSize,
		skill = UI.TouchButtons.skill,
		dodge = UI.TouchButtons.dodge,
	})
	for slot, box in boxes do
		if slot ~= "attack" then
			local c = center + Vector2.new(box.x, box.y)
			touchButtons[slot] = newActionButton(Ui.touchCluster, slot, box.w, c, true)
		end
	end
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
		UDim2.fromOffset(width, K.PC_BUTTON + 36),
		UDim2.new(0.5, -width / 2, 1, -K.EDGE - K.PC_BUTTON - 36)
	)
	for i, slot in Glyphs.ActionOrder do
		local x = (i - 1) * (K.PC_BUTTON + spacing) + K.PC_BUTTON / 2
		local b = newActionButton(Ui.pcRoot, slot, K.PC_BUTTON, Vector2.new(x, 36 + K.PC_BUTTON / 2), false)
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
		S.adventureArmed = false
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

local function wireAdventure()
	trove:Connect(Ui.adventure.button.Activated, function()
		playSound("UIClick")
		if S.adventureArmed or nearMap() then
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
		S.adventureArmed = true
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
				S.adventureArmed = false -- walked off or got stuck: wait for a new press
			end
		end)
	end)
	-- Only does work while armed (a walk to the Map is in progress).
	trove:Connect(RunService.Heartbeat, function()
		if S.adventureArmed and nearMap() then
			openMap()
		end
	end)
end

-- Toast banner (UI_STYLE §6 "Toasts and unlocks"): built once and reused for every toast.
local function buildToast(host: Frame)
	local card = Widgets.frame(host, "Toast", UDim2.fromScale(1, 1), nil, Color3.new(1, 1, 1))
	Widgets.outline(card)
	Ui.toastFill = Widgets.fill(card, Theme.variant("blue"))
	Widgets.stripes(card, UI.Arcade.stripeTransparencyBright)
	Ui.toastIcon = Widgets.icon(
		card,
		"Icon",
		"info",
		38,
		UDim2.fromOffset(K.TOAST_ICON, K.TOAST_ICON),
		UDim2.new(0, -K.TOAST_ICON / 3, 0.5, -K.TOAST_ICON / 2 - 4)
	)
	Ui.toastIcon.root.Rotation = UI.Arcade.window.iconTilt
	Ui.toastIcon.root.ZIndex = 4
	Ui.toastIcon.text.ZIndex = 4
	Ui.toastIcon.image.ZIndex = 4
	local left = K.TOAST_ICON * 2 / 3 + 8
	Ui.toastText = Widgets.label(card, "Text", "", 26, UDim2.new(1, -left - 12, 1, 0), UDim2.fromOffset(left, 0), true)
	Ui.toastText.TextXAlignment = Enum.TextXAlignment.Left
	Ui.toastText.ZIndex = 3
	Widgets.fit(Ui.toastText, 26)
	card.Visible = false
	Ui.toastCard = card
end

local function buildOverlay()
	local overlayGui, oc, stopScale = Widgets.screenGui("HUDOverlay", 15)
	trove:Add(stopScale)
	trove:Add(overlayGui)
	Ui.overlayCanvas = oc
	Ui.promptAnchor = Widgets.frame(
		oc,
		"PromptAnchor",
		UDim2.fromOffset(K.PROMPT_W, K.PROMPT_H),
		UDim2.new(0.5, -K.PROMPT_W / 2, 0, K.EDGE)
	)
	Ui.toastHost = Widgets.frame(
		oc,
		"Toasts",
		UDim2.fromOffset(K.TOAST_W, K.TOAST_H),
		UDim2.new(0.5, -K.TOAST_W / 2, 0, K.EDGE + 76)
	)
	buildToast(Ui.toastHost)
	-- Loot feed (pickups): a column of small rows on the right edge, newest at the bottom.
	local lootFeed = Widgets.frame(
		oc,
		"LootFeed",
		UDim2.fromOffset(K.LOOT_W, (K.LOOT_H + 6) * K.LOOT_MAX),
		UDim2.new(1, -K.EDGE, 0, K.LOOT_TOP)
	)
	lootFeed.AnchorPoint = Vector2.new(1, 0)
	Ui.lootFeed = lootFeed
	local lootLayout = Instance.new("UIListLayout")
	lootLayout.FillDirection = Enum.FillDirection.Vertical
	lootLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	lootLayout.SortOrder = Enum.SortOrder.LayoutOrder
	lootLayout.Padding = UDim.new(0, 6)
	lootLayout.Parent = lootFeed

	Ui.deathLabel = Widgets.label(oc, "Death", "", 34, UDim2.fromOffset(460, 48), UDim2.new(0.5, -230, 0.3, 0), true)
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
-- Layout

-- Width of the shown top-right row tiles (the row is right-aligned at EDGE).
local function rowWidth(): number
	local n = 0
	for _, tile in Ui.tiles do
		if tile.def.group == "row" and tile.shown then
			n += 1
		end
	end
	return if n > 0 then n * K.ROW_TILE + (n - 1) * K.GAP else 0
end

-- Places a top-center piece of total width `extent` between `left` and `right` (canvas points):
-- screen-centered when it fits, else pushed inside the band. Returns the center x.
local function centerInBand(W: number, extent: number, left: number, right: number): number
	local half = extent / 2
	local x = W / 2
	if x - half < left then
		x = left + half
	end
	if x + half > right then
		x = right - half
	end
	return x
end

-- Responsive placement (canvas points). Every corner is checked against its neighbours: the
-- Health bar against the StageTrack / BossBar, the hero chip and the BossBar against the
-- top-right row, the run column (tiles, Gold, allies) against the canvas bottom, and the hub's
-- story line against the left grid and the dock.
local function relayout()
	local pts = Scale.canvasPoints(Ui.canvas)
	local W, H = pts.X, pts.Y
	if W <= 0 or H <= 0 then
		return
	end
	local healthW = math.clamp(math.floor(W * 0.25), K.HEALTH_MIN, K.HEALTH_MAX)
	Ui.healthBar.frame.Size = UDim2.fromOffset(healthW, K.HEALTH_HEIGHT)
	-- The XP bar leaves room for the two XP icons and the Lantern chip on its line, all left of
	-- the StageTrack even on a 390 pt tall phone.
	local xpW = math.max(100, healthW - 100)
	Ui.xpBar.frame.Size = UDim2.fromOffset(xpW, K.XP_HEIGHT)
	local xpEnd = K.LEVEL_PX - 4 + xpW
	local iconY = K.HEALTH_HEIGHT + 6 + (K.LEVEL_PX - 24) / 2
	Ui.xpPartyIcon.Position = UDim2.fromOffset(xpEnd + 4, iconY)
	Ui.xpCatchUpIcon.Position = UDim2.fromOffset(xpEnd + 32, iconY)
	if Ui.betaHud then
		Ui.betaHud.placeLantern(UDim2.fromOffset(K.EDGE + xpEnd + 66, K.EDGE + K.HEALTH_HEIGHT + 6))
	end

	local hub = not S.combatVisible
	local rowLeft = W - K.EDGE - rowWidth()

	-- BossBar and StageTrack (runs): the free band between the Health bar (or the XP line with its
	-- icons and the Lantern chip, whichever ends further right) and the top-right row.
	local leftEnd = math.max(40 + healthW, xpEnd + 66 + 44)
	local bandL = K.EDGE + leftEnd + 12
	local bandR = rowLeft - 12
	local overhang = math.floor(UI.Arcade.bossBar.portraitPx * 0.4)
	local bossW = math.clamp(bandR - bandL - overhang, K.BOSS_MIN_W, K.BOSS_WIDTH)
	Ui.boss.setWidth(bossW)
	Ui.boss.root.Position = UDim2.fromOffset(centerInBand(W, bossW + overhang, bandL, bandR), K.EDGE - 4)
	-- The StageTrack drops its dots, then scales down, when the band is narrow (notched phones).
	local stageW = Ui.stage.fit(math.max(0, bandR - bandL))
	Ui.stage.root.Position = UDim2.fromOffset(centerInBand(W, stageW, bandL, bandR), K.EDGE - 6)

	-- Hero chip (hub): between the left grid and the top-right row; shrinks on narrow canvases.
	local T = S.tileSize
	local gridRight = K.EDGE + 2 * T + K.GAP
	local chipBandL, chipBandR = gridRight + K.GAP, rowLeft - K.GAP
	local portraitOver = K.HERO_PORTRAIT / 2
	local chipW = math.clamp(chipBandR - chipBandL - portraitOver, 200, K.HERO_CHIP_W)
	Ui.heroChip.Size = UDim2.fromOffset(chipW, K.HERO_CHIP_H)
	local chipCenter = centerInBand(W, chipW + portraitOver, chipBandL, chipBandR)
	Ui.heroChip.Position = UDim2.fromOffset(chipCenter + portraitOver / 2, K.EDGE)

	-- Dock (hub): scaled down to fit the width.
	local count, dockW = 0, 0
	for _, tile in Ui.tiles do
		if tile.def.group == "dock" and tile.shown then
			count += 1
			dockW += T
		end
	end
	if Ui.adventure.button.Visible then
		count += 1
		dockW += K.ADVENTURE_W
	end
	dockW += math.max(0, count - 1) * K.DOCK_GAP
	local room = W - 2 * K.EDGE
	local dockScale = if dockW > room and dockW > 0 then room / dockW else 1
	Ui.dockScale.Scale = dockScale
	local dockH = (if Ui.adventure.button.Visible then K.ADVENTURE_H else T) * dockScale

	local pillW = Ui.gold.root.Size.X.Offset
	local pillH = Ui.gold.root.Size.Y.Offset
	if hub then
		local shownGrid = 0
		for _, tile in Ui.tiles do
			if tile.def.group == "grid" and tile.shown then
				shownGrid += 1
			end
		end
		local rows = math.ceil(shownGrid / 2)
		local gridBottom = K.EDGE + 4 + rows * T + math.max(0, rows - 1) * K.GAP
		local storyH = 26
		local storyW = 380
		-- Touch: the thumbstick lives in the bottom-left corner (the hero walks in the hub too), so
		-- Gold sits under the left grid, the story line under it (UI_STYLE §5 touch exception).
		-- Mouse and gamepad: Gold bottom-left, lifted over the dock when both would meet.
		local freeLeft = (W - dockW * dockScale) / 2
		local touch = inputKind() == "Touch"
		local lifted = not touch and count > 0 and freeLeft < K.EDGE + pillW + 8
		local pillBottom = if touch
			then gridBottom + (if rows > 0 then 8 else 0) + pillH
			elseif lifted then H - K.EDGE - dockH - 10
			else H - K.EDGE
		Ui.gold.root.Position = UDim2.fromOffset(K.EDGE, pillBottom)
		-- The story line goes above the pill when the band under the grid has room, else to the
		-- right of the pill (a lifted pill has the full width there; a low one only up to the dock).
		local aboveTop = pillBottom - pillH - 2 - storyH
		if touch then
			Ui.storyLabel.Position = UDim2.fromOffset(K.EDGE, pillBottom + 4 + storyH)
			Ui.storyLabel.Size = UDim2.fromOffset(math.min(storyW, W - 2 * K.EDGE), storyH)
			S.storyFits = pillBottom + 4 + storyH <= H - K.EDGE - dockH
		elseif aboveTop >= gridBottom + 6 then
			Ui.storyLabel.Position = UDim2.fromOffset(K.EDGE, pillBottom - pillH - 2)
			Ui.storyLabel.Size = UDim2.fromOffset(math.min(storyW, W - 2 * K.EDGE), storyH)
			S.storyFits = true
		else
			local x = K.EDGE + pillW + 12
			local limit = if lifted then W - K.EDGE else freeLeft - 8
			local w = math.min(storyW, limit - x)
			Ui.storyLabel.Position = UDim2.fromOffset(x, pillBottom - (pillH - storyH) / 2)
			Ui.storyLabel.Size = UDim2.fromOffset(math.max(0, w), storyH)
			S.storyFits = w >= 160
		end
	else
		-- Runs: the thumbstick corner stays clear. Gold goes under the run tiles, the allies under
		-- the Gold, side by side when the canvas is too short for three rows.
		local tilesBottom = K.EDGE + K.RUN_ROW_Y + K.RUN_TILE
		local pillBottom = tilesBottom + 8 + pillH
		Ui.gold.root.Position = UDim2.fromOffset(K.EDGE, pillBottom)
		local partyTop = pillBottom + 8
		local compact = partyTop + 3 * (K.PARTY_ROW_H + 6) > H - K.EDGE
		if compact ~= S.partyCompact then
			S.partyCompact = compact
			layoutParty(compact)
		end
		Ui.partyRoot.Position = UDim2.fromOffset(K.EDGE, partyTop)
		S.storyFits = true
	end
	Ui.storyLabel.Visible = S.storyWanted and S.storyFits
end

-- Top-center stack: hero chip (hub) or StageTrack / BossBar (runs), then the Prism Climb timer
-- chip, then the prompt slot, then the toasts (05 §4.2: the prompt sits under the boss bar).
local function layoutTop()
	local y = K.EDGE
	if not S.combatVisible then
		y = K.EDGE + K.HERO_CHIP_H + (if Ui.powerFrame.Visible then K.POWER_H + 8 else 10)
	elseif Ui.boss.root.Visible then
		y = K.EDGE + K.BOSS_H
	elseif Ui.stage.root.Visible then
		y = K.EDGE + K.STAGE_H
	end
	if Ui.betaHud and Ui.betaHud.inClimb() then
		local chip = Ui.betaHud.floorChip
		chip.Position = UDim2.new(0.5, 0, 0, y)
		y += chip.Size.Y.Offset + 6
	end
	Ui.promptAnchor.Position = UDim2.new(0.5, -K.PROMPT_W / 2, 0, y)
	Ui.toastHost.Position = UDim2.new(0.5, -K.TOAST_W / 2, 0, y + K.PROMPT_H + 12)
end

---------------------------------------------------------------------------------------------
-- Tiles: unlock gating and badges

local function giftView(): { [string]: any }?
	local v = ClientState.welcomeGift()
	if v == nil or v.done == true or ClientState.isKilled("welcomeGifts") then
		return nil
	end
	return v
end

local function tileUnlocked(def: TileDef): boolean
	if def.id == "ranks" then
		local climb = ClientState.climb()
		return climb ~= nil and climb.unlocked == true and not ClientState.isKilled("leaderboard")
	elseif def.id == "settings" then
		return true
	elseif def.id == "leave" then
		-- Runs only (never the hub, the prologue or the ending scene), as before in Settings.
		return ClientState.zone() ~= nil and not ClientState.inHub()
	end
	if def.id == "gift" and giftView() == nil then
		return false
	end
	return ClientState.isUnlocked(def.unlock)
end

-- "!" only when something waits (05 §8 "no ! spam"): an upgrade in the Bag, a Spark to pick, a
-- goal or gift to claim, or a hub screen never opened. Run tiles only show the Bag's.
local function tileBadge(def: TileDef): boolean
	if def.id == "bag" or def.id == "runBag" then
		return ItemInfo.bagHasUpgrade()
	elseif def.group == "run" then
		return false
	end
	local pending = def.firstOpen ~= nil and not ClientState.firstOpenDone(def.firstOpen :: string)
	if def.id == "hero" then
		return pending or #ClientState.sparkOffer() > 0
	elseif def.id == "board" then
		local Daily = controller("DailyController")
		return pending or (Daily ~= nil and Daily.hasClaimable ~= nil and Daily.hasClaimable())
	elseif def.id == "gift" then
		local v = giftView()
		return v ~= nil and v.canClaim == true
	end
	return pending
end

local function refreshGiftTimer()
	local tile = Ui.tiles.gift
	if tile == nil or not tile.shown then
		return
	end
	local v = giftView()
	if v and v.canClaim == true then
		if S.giftSecond ~= -2 then
			S.giftSecond = -2
			tile.view.setTimer(Text.get("ready"), true)
		end
		return
	end
	-- No countdown on the tile (owner decision 2026-12-02, GDD "no timers, no push"): it only says
	-- "Ready!" when a gift waits.
	if S.giftSecond ~= -4 then
		S.giftSecond = -4
		tile.view.setTimer(nil)
	end
end

local function refreshTiles()
	local hub = not S.combatVisible
	S.tilesDirty = false
	for _, tile in Ui.tiles do
		local def = tile.def
		local scene = def.scene or (if def.group == "run" then "run" else "hub")
		local groupOn = scene == "both" or (if scene == "run" then not hub else hub)
		local unlocked = tileUnlocked(def)
		local show = groupOn and unlocked
		if show and not tile.unlocked and S.tilesSettled then
			-- Unlock pop-in (UI_STYLE §5): the tile grows out of nothing; Reduced Motion just shows it.
			Widgets.pop(tile.view.button, 0.5)
		end
		tile.unlocked = unlocked
		tile.shown = show
		tile.view.button.Visible = show
		-- Hidden tiles drop their badge too (and with it the bob tween).
		tile.view.badge.set(show and tileBadge(def))
	end
	Ui.adventure.button.Visible = hub and ClientState.isUnlocked("map")
	if S.giftSecond ~= -3 then
		S.giftSecond = -1
	end
	refreshGiftTimer()
	relayout()
end

-- The Bag tile the player sees right now: the dock in the hub, the run row in runs.
local function bagTile(): IconTile.IconTile
	return (if S.combatVisible then Ui.tiles.runBag else Ui.tiles.bag).view
end

---------------------------------------------------------------------------------------------
-- Live updates

local function setLowHealth(on: boolean)
	if on == Ui.lowHealthEdge.Visible then
		return
	end
	Ui.lowHealthEdge.Visible = on
	if S.lowHealthTween then
		S.lowHealthTween:Cancel()
		S.lowHealthTween = nil
	end
	if on then
		Ui.lowHealthStroke.Transparency = if Widgets.isReducedMotion() then 0.5 else 0.2
		S.lowHealthTween = loopTween(Ui.lowHealthStroke, 0.5, { Transparency = 0.8 })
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
	local fraction = if s.xpToNext > 0 then s.xp / s.xpToNext else 1
	Ui.levelLabel.Text = tostring(s.level)
	Ui.xpBar.set(fraction)
	Ui.heroLevel.Text = Text.f("lvN", s.level)
	Ui.heroXp.set(fraction)
end

local function refreshHeroChip()
	local heroId = activeHeroId()
	local def = (Heroes :: any)[heroId]
	Ui.heroName.Text = if def and type(def.name) == "string" then Text.tr(def.name) else ""
	Ui.heroPortrait.set("hero") -- the same painted icon as the dock's Hero button
end

local function refreshGold()
	local profile = ClientState.get()
	local gold = if profile then profile.gold else 0
	if gold == S.shownGold then
		return
	end
	if S.shownGold >= 0 and gold > S.shownGold then
		Ui.gold.countTo(gold)
	else
		Ui.gold.set(gold)
	end
	S.shownGold = gold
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
	if S.shownPower == target and not firstShow then
		return
	end
	local from = if firstShow or S.shownPower < 0 then 0 else S.shownPower
	local rose = target > from
	S.shownPower = target
	if S.cancelPowerCount then
		S.cancelPowerCount()
	end
	local format = function(n: number): string
		return Glyphs.ActionIcon.power .. " " .. tostring(n)
	end
	if Widgets.isReducedMotion() then
		S.cancelPowerCount = nil
		Ui.powerLabel.Text = format(target)
	else
		S.cancelPowerCount = Widgets.countUp(Ui.powerLabel, from, target, UI.CountUpSeconds, format)
	end
	if firstShow then
		Widgets.pop(Ui.powerFrame, 0.35)
	end
	if rose and S.powerFlashPending then
		S.powerFlashPending = false
		Ui.powerArrow.Visible = true
		Widgets.pop(Ui.powerArrow, 0.4)
		task.delay(UI.PowerFlashSeconds, function()
			Ui.powerArrow.Visible = false
		end)
	end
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
				Theme.Arcade.Ink
			)
			notch.ZIndex = 4
		end
	end
end

local function bossHpText(fraction: number): string
	if S.bossMaxHp <= 0 then
		return ""
	end
	return Glyphs.ActionIcon.heart .. " " .. Widgets.formatShort(math.ceil(fraction * S.bossMaxHp))
end

-- StageTrack: the room (or Climb floor) you are in. Hidden in the hub, the prologue and bosses.
local function refreshStage()
	local show = S.combatVisible and S.bossEntityId == 0 and not Ui.boss.root.Visible and S.stageMode ~= "none"
	Ui.stage.root.Visible = show
	if not show then
		return
	end
	if S.stageMode == "climb" then
		Ui.stage.setIcons("floor", "floor", "floor")
		Ui.stage.set(S.climbFloor, nil)
		relayout() -- the first and last rooms hide a node: re-fit the track in its band
		return
	end
	local idx = table.find(S.roomIds, ClientState.room()) or S.roomIndex
	S.roomIndex = idx
	local function icon(i: number): string
		return ROOM_ICON[S.roomKinds[i] or "fight"] or "room"
	end
	Ui.stage.setIcons(icon(idx - 1), icon(idx), icon(idx + 1))
	Ui.stage.set(idx, math.max(idx, #S.roomIds))
	relayout()
end

local function onHeartbeat(dt: number)
	local Input = controller("InputController")
	if Input and S.combatVisible then
		for _, b in activeSet() do
			updateButton(b, Input)
		end
	end
	if S.bossEntityId ~= 0 then
		S.bossPollAccumulator += dt
		if S.bossPollAccumulator >= K.BOSS_POLL then
			S.bossPollAccumulator = 0
			local Renderer = controller("EntityRenderer")
			if Renderer and Renderer.getTargets then
				local n = Renderer.getTargets(S.bossTargets)
				for i = 1, n do
					local c = S.bossTargets[i]
					if c.id == S.bossEntityId then
						Ui.boss.set(S.bossName, c.hp, bossHpText(c.hp))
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
	local ring = S.rings[userId]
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
			row.portraitIcon.Text = Glyphs.skillEmoji(m.heroId, "attack")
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
		S.storyWanted = false
		Ui.storyLabel.Visible = false
		return
	end
	-- One line for the whole story: Glimmerwood, then Coralcrest Shores, then the Prism Climb.
	local climb = ClientState.climb()
	if climb and climb.unlocked then
		Ui.storyLabel.Text = if climb.bestFloor > 0
			then Glyphs.ActionIcon.crack .. " " .. Text.f("storyClimb", climb.bestFloor)
			else Glyphs.ActionIcon.crack .. " " .. Text.get("storyClimbNew")
		S.storyWanted = true
		Ui.storyLabel.Visible = S.storyFits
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
	Ui.storyLabel.Text = Text.f("storyHeal", Text.tr(biome.Biome.name), done, #biome.ZoneOrder)
	S.storyWanted = true
	Ui.storyLabel.Visible = S.storyFits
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
	for userId, ring in S.rings do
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
	local ring = S.rings[userId]
	local fresh = ring == nil or os.clock() - ring.seenAt > K.RING_STALE
	S.rings[userId] = {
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
	S.rings[userId] = nil
	refreshRevive()
	refreshPartyHealth()
end

---------------------------------------------------------------------------------------------
-- Lumi, countdown, "Still there?", travel screen

local function hideLumi()
	S.lumiToken += 1
	Ui.lumiFrame.Visible = false
end

local function stepLumi()
	if not Ui.lumiFrame.Visible or os.clock() - S.lumiShownAt < K.LUMI_MOVE_GRACE then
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

local function fadeTravel(to: number, seconds: number)
	if Widgets.isReducedMotion() then
		Ui.travelScreen.BackgroundTransparency = to
		Ui.travelTitle.TextTransparency = to
		Ui.travelTip.TextTransparency = to
		return
	end
	Widgets.tween(Ui.travelScreen, seconds, { BackgroundTransparency = to })
	Widgets.tween(Ui.travelTitle, seconds, { TextTransparency = to })
	Widgets.tween(Ui.travelTip, seconds, { TextTransparency = to })
end

local function hideTravel()
	S.travelToken += 1
	if not Ui.travelScreen.Visible then
		return
	end
	local token = S.travelToken
	fadeTravel(1, 0.35)
	task.delay(0.35, function()
		if token == S.travelToken then
			Ui.travelScreen.Visible = false
		end
	end)
end

local function showTravel(text: string, target: string, zoneId: string?)
	S.travelToken += 1
	local token = S.travelToken
	S.travelShownAt = os.clock()
	local hex, imageId = biomeFor(target, zoneId)
	local image = AssetIds.content(imageId)
	Ui.travelScreen.BackgroundColor3 = Color.fromHex(hex)
	Ui.travelImage.Image = image or ""
	Ui.travelImage.Visible = image ~= nil
	Ui.travelTitle.Text = Text.tr(text)
	S.tipIndex = S.tipIndex % #K.TRAVEL_TIPS + 1
	Ui.travelTip.Text = Text.get(K.TRAVEL_TIPS[S.tipIndex])
	Ui.travelRetry.button.Visible = false
	Ui.travelCrystal.Visible = true
	Ui.travelScreen.BackgroundTransparency = 1
	Ui.travelTitle.TextTransparency = 1
	Ui.travelTip.TextTransparency = 1
	Ui.travelScreen.Visible = true
	fadeTravel(0, 0.25)
	-- A real teleport takes us away; an in-place move ends with a Room event. Never hang here.
	task.delay(K.TRAVEL_MAX_SECONDS, function()
		if token == S.travelToken then
			hideTravel()
		end
	end)
end

local function showTravelFailed(text: string)
	if not Ui.travelScreen.Visible then
		showTravel(text, "hub", nil)
	end
	S.travelToken += 1 -- cancels the auto-hide: the player decides now
	Ui.travelTitle.Text = Text.tr(text)
	Ui.travelCrystal.Visible = false
	Ui.travelRetry.button.Visible = true
	Widgets.pop(Ui.travelRetry.button, 0.2)
	if inputKind() == "Gamepad" then
		GuiService.SelectedObject = Ui.travelRetry.button
	end
end

local function stepTravel(dt: number)
	if Ui.travelScreen.Visible and Ui.travelCrystal.Visible and not Widgets.isReducedMotion() then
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

-- Icon slot key for a toast: a Glyphs key or a literal emoji both work (Glyphs.resolve).
local function toastIconKey(icon: string?): string
	if icon == nil or icon == "" then
		return "info"
	elseif icon == "legendary" then
		return Theme.RarityMarkerText[4]
	end
	return icon
end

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

local function placeToastHost()
	if menuOpen() then
		Ui.toastHost.Position = UDim2.new(0.5, -K.TOAST_W / 2, 1, -(K.TOAST_H + K.EDGE))
	else
		layoutTop()
	end
end

local function runToasts()
	if S.toastRunning then
		return
	end
	S.toastRunning = true
	task.spawn(function()
		local card = Ui.toastCard
		while #S.toastQueue > 0 do
			local entry = table.remove(S.toastQueue, 1) :: ToastEntry
			placeToastHost()
			-- Red = boss / Legendary, green = an unlock, blue = everything else (UI_STYLE §1.5).
			local variant = if entry.priority >= 4 then "red" elseif entry.priority == 3 then "green" else "blue"
			Ui.toastFill.Color = Theme.sequence(Theme.variant(variant))
			Ui.toastIcon.set(toastIconKey(entry.icon))
			Ui.toastText.Text = entry.text
			card.Visible = true
			local calm = Widgets.isReducedMotion()
			if calm then
				card.Position = UDim2.new()
			else
				-- Slides in from under the top center (UI_STYLE §6).
				card.Position = UDim2.fromOffset(0, -24)
				Widgets.tween(card, 0.22, { Position = UDim2.new() }, Enum.EasingStyle.Back)
				Widgets.pop(Ui.toastIcon.root, 0.3)
			end
			task.wait(UI.Toast.seconds)
			if not calm then
				Widgets.tween(card, 0.2, { Position = UDim2.fromOffset(0, -16) })
				task.wait(0.2)
			end
			card.Visible = false
		end
		S.toastRunning = false
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function HUDController.getSlotButton(slotKey: string): GuiObject?
	local b = activeSet()[slotKey]
	if b == nil or not S.combatVisible then
		return nil
	end
	return b.toy.button
end

-- Extension (contract gap): a HUD tile's button while it is shown ("gift", "forge", "bag", ...),
-- for tutorial pointers.
function HUDController.getTileButton(id: string): GuiObject?
	local tile = Ui.tiles[id]
	return if tile and tile.shown then tile.view.button else nil
end

function HUDController.getBagButton(): GuiObject
	return bagTile().button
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
	if #S.toastQueue >= UI.Toast.maxQueued then
		-- Full: the new toast only gets in by pushing out a lower-priority one.
		local lowestIdx, lowest = 0, math.huge
		for i, e in S.toastQueue do
			if e.priority <= lowest then
				lowestIdx, lowest = i, e.priority
			end
		end
		if entry.priority <= lowest then
			return
		end
		table.remove(S.toastQueue, lowestIdx)
	end
	local at = #S.toastQueue + 1
	for i, e in S.toastQueue do
		if entry.priority > e.priority then
			at = i
			break
		end
	end
	table.insert(S.toastQueue, at, entry)
	runToasts()
end

-- A pickup ("+1 Prism Orb", "+200 Gold!") in the corner loot feed: a small HUD-tile row with the
-- icon, sliding in from the right edge and fading out after a few seconds. Never blocks the view;
-- the big toast stays for messages the player has to read.
function HUDController.loot(text: string, icon: string?)
	local feed = Ui.lootFeed
	if feed == nil then
		HUDController.toast(text, icon)
		return
	end
	S.lootOrder += 1
	local row = Instance.new("CanvasGroup")
	row.Name = "Loot"
	row.BackgroundTransparency = 1
	row.Size = UDim2.fromOffset(K.LOOT_W, K.LOOT_H)
	row.LayoutOrder = S.lootOrder
	local card = Widgets.frame(row, "Card", UDim2.new(1, -4, 1, -4), UDim2.fromOffset(2, 2), Color3.new(1, 1, 1))
	Widgets.fill(card, { top = Theme.Arcade.HudTileTop, bottom = Theme.Arcade.HudTileBottom })
	card.BackgroundTransparency = 0.1
	Widgets.outline(card, true)
	local iconView =
		Widgets.icon(card, "Icon", toastIconKey(icon), 28, UDim2.fromOffset(32, 32), UDim2.fromOffset(4, 2))
	iconView.root.ZIndex = 3
	iconView.image.ZIndex = 3
	iconView.text.ZIndex = 3
	local label = Widgets.label(card, "Text", Text.tr(text), 20, UDim2.new(1, -46, 1, 0), UDim2.fromOffset(40, 0), true)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = false
	label.ZIndex = 3
	Widgets.fit(label, 20)
	row.Parent = feed
	-- Keep the newest few; the oldest goes first.
	local rows = {}
	for _, child in feed:GetChildren() do
		if child:IsA("CanvasGroup") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i = 1, #rows - K.LOOT_MAX do
		rows[i]:Destroy()
	end
	local calm = Widgets.isReducedMotion()
	if not calm then
		card.Position = UDim2.fromOffset(K.LOOT_W, 2)
		Widgets.tween(card, 0.2, { Position = UDim2.fromOffset(2, 2) }, Enum.EasingStyle.Back)
		Widgets.pop(iconView.root, 0.3)
	end
	task.delay(K.LOOT_SECONDS, function()
		if row.Parent == nil then
			return
		end
		if calm then
			row:Destroy()
			return
		end
		Widgets.tween(row, 0.3, { GroupTransparency = 1 })
		task.delay(0.3, function()
			row:Destroy()
		end)
	end)
end

function HUDController.setCombatHudVisible(on: boolean)
	S.combatVisible = on
	refreshButtonSet()
	-- Hub and runs swap layouts (UI_STYLE §5): the hub trades the 5 combat buttons for the dock.
	local hub = not on
	Ui.topLeft.Visible = on
	Ui.runRow.Visible = on
	Ui.partyRoot.Visible = on
	Ui.heroChip.Visible = hub
	Ui.grid.Visible = hub
	Ui.dock.Visible = hub
	Ui.powerFrame.Parent = if hub then Ui.heroPower else Ui.topLeft
	Ui.powerFrame.Position = if hub then UDim2.new() else runPowerPosition()
	if on then
		S.adventureArmed = false
	else
		Ui.boss.root.Visible = false
		S.bossEntityId = 0
		S.stageMode = "none"
	end
	refreshTiles()
	refreshStage()
	layoutTop()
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
		S.sparkOverrides[slotKey] = state
	else
		S.sparkOverrides[slotKey] = nil
	end
	for _, set in { touchButtons, pcButtons } do
		local b = set[slotKey]
		if b then
			paintSparkBadge(b, if b.unlocked then sparkStateFor(slotKey) else "none")
		end
	end
end

function HUDController.getAdventureButton(): GuiObject?
	if Ui.adventure.button.Visible and Ui.dock.Visible then
		return Ui.adventure.button
	end
	return nil
end

-- [v2] Lumi's portrait bubble. Moving skips it; the same line twice in a row shows once.
function HUDController.showLumi(text: string, seconds: number?)
	if type(text) ~= "string" or text == "" then
		return
	end
	local now = os.clock()
	if text == S.lumiLastText and Ui.lumiFrame.Visible and now - S.lumiShownAt < K.LUMI_DEDUPE then
		return
	end
	S.lumiLastText = text
	S.lumiShownAt = now
	S.lumiToken += 1
	local token = S.lumiToken
	Ui.lumiText.Text = Text.tr(text)
	Ui.lumiFrame.Visible = true
	Widgets.pop(Ui.lumiFrame, 0.12)
	playSound(Lumi.ChirpSound)
	task.delay(seconds or K.LUMI_SECONDS, function()
		if token == S.lumiToken then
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
	S.countdownToken += 1
	local token = S.countdownToken
	local total = math.floor(tonumber(seconds) or 0)
	if total <= 0 then
		Ui.countdownLabel.Visible = false
		return
	end
	Ui.countdownLabel.TextColor3 = if reason == "party" then Theme.Arcade.GoldText else Theme.Cyan
	task.spawn(function()
		for n = total, 1, -1 do
			if token ~= S.countdownToken then
				return
			end
			Ui.countdownLabel.Text = tostring(n)
			Ui.countdownLabel.Visible = true
			Widgets.pop(Ui.countdownLabel, 0.3)
			playSound("CountdownTick")
			task.wait(UI.Countdown.tickSeconds)
		end
		if token == S.countdownToken then
			Ui.countdownLabel.Visible = false
		end
	end)
end

-- Extension (contract gap): what "Try again" re-sends after TravelFailed (the last travel
-- request). Callers that send StartZone / ReturnToHub register it right before sending.
function HUDController.setTravelRetry(fn: (() -> ())?)
	S.retryFn = fn
end

-- Extension (contract gap): a small bubble under the Bag tile ("Bag full" after a Loot Sweep,
-- "+3" when swept items land). LootLabelController calls it; `good` colors it Better.
function HUDController.bagBubble(text: string, good: boolean?)
	if type(text) ~= "string" or text == "" or Ui.betaHud == nil then
		return
	end
	local bag = bagTile().button
	Ui.betaHud.bagBubble(bag, text, if good then Theme.Better else nil)
	Widgets.wiggle(bag)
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
	if on and not S.lanternWasOn then
		-- One Lumi line when it lights (GDD 3.1); the server may send the same LumiLine (deduped).
		HUDController.showLumi(LanternConfig.LumiLine)
	end
	S.lanternWasOn = on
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

-- ZoneStart: the run's rooms feed the StageTrack; a Prism Climb run counts floors instead.
local function onZoneStart(ev: any)
	table.clear(S.roomIds)
	table.clear(S.roomKinds)
	S.roomIndex = 1
	if ev.zoneId == Climb.ZoneId then
		S.stageMode = "climb"
		S.climbFloor = math.max(1, math.floor(tonumber(ev.floor) or climbFloor()))
		Ui.betaHud.startFloor(S.climbFloor)
	else
		Ui.betaHud.stopFloor()
		local rooms = if type(ev.rooms) == "table" then ev.rooms else {}
		for i, r in rooms do
			if type(r) == "table" then
				local at = math.floor(tonumber(r.index) or i)
				S.roomIds[at] = if type(r.id) == "string" then r.id else ""
				S.roomKinds[at] = if type(r.kind) == "string" then r.kind else "fight"
			end
		end
		S.stageMode = if #S.roomIds > 0 then "rooms" else "none"
	end
	refreshStage()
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
	if beat == Protocol.EndingBeat.Done and not S.endingSeenThisSession then
		S.endingSeenThisSession = true
		HUDController.showLumi(Climb.LumiLine)
	end
end

local function repaintColors()
	Ui.healthBar.fill.BackgroundColor3 = Theme.Health
	Ui.heart.TextColor3 = Theme.Health
	Ui.powerArrow.TextColor3 = Theme.Better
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
			refreshTiles()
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
		S.stageMode = "none"
		refreshStage()
		layoutTop()
	end))
	trove:Add(StateEvents.on(E.HeroSwitched, function()
		S.starCount = 0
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
			S.starCount = math.max(0, math.floor(ev.starCount))
			refreshStars()
		end
	end))
end

---------------------------------------------------------------------------------------------
-- Lifecycle

-- Work that needs the helpers above (the main Heartbeat runs the buttons and the boss bar).
local function onHeartbeatExtras(dt: number)
	if S.tilesDirty then
		refreshTiles()
	end
	S.partyPollAccumulator += dt
	if S.partyPollAccumulator >= K.PARTY_POLL then
		S.partyPollAccumulator = 0
		if Ui.partyRows[1].userId ~= 0 then
			refreshPartyHealth()
		end
		-- Rings go stale when the server stops repeating them (revived, respawned, left).
		local stale = false
		for userId, ring in S.rings do
			if os.clock() - ring.seenAt > K.RING_STALE then
				S.rings[userId] = nil
				stale = true
			end
		end
		if stale or Ui.reviveChip.Visible then
			refreshRevive()
		end
		refreshGiftTimer() -- string work only when the shown second changes
	end
	stepLumi()
	stepTravel(dt)
	Ui.betaHud.step()
end

local function hideBonus()
	S.bonusToken += 1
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
	S.bonusToken += 1
	Ui.bonusIcon.Text = Glyphs.BonusIcon[kind] or Glyphs.ActionIcon.info
	Ui.bonusFrame.Visible = true
	if state == "done" or state == "failed" then
		local done = state == "done"
		Ui.bonusTitle.Text = if done then copy.done else copy.failed
		Ui.bonusTitle.TextColor3 = if done then Theme.Arcade.GoldText else Theme.Danger
		Ui.bonusTimer.Text = ""
		Ui.bonusBar.set(
			if done then 1 else fraction,
			string.format(copy.progress, math.floor(progress), math.floor(goal))
		)
		Widgets.pop(Ui.bonusFrame, 0.25)
		local token = S.bonusToken
		task.delay(copy.endSeconds, function()
			if token == S.bonusToken then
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
		local shown = os.clock() - S.travelShownAt
		task.delay(math.max(0, K.TRAVEL_MIN_SECONDS - shown), hideTravel)
	end
	if inHub then
		table.clear(S.rings)
		refreshRevive()
	end
	-- A bonus banner belongs to the room it started in.
	hideBonus()
end

local function onBossStart(ev: any)
	S.bossEntityId = tonumber(ev.entityId) or 0
	S.bossMaxHp = math.max(0, tonumber(ev.maxHp) or 0)
	S.bossName = if type(ev.name) == "string" then Text.tr(ev.name) else Text.get("boss")
	setBossNotches(if type(ev.phases) == "table" then ev.phases else {})
	Ui.boss.setTitle(if ev.miniBoss == true then nil else Text.get("bossFight"))
	Ui.boss.set(S.bossName, 1, bossHpText(1))
	Ui.boss.root.Visible = S.combatVisible
	refreshStage()
	layoutTop()
	Widgets.pop(Ui.boss.root, 0.15)
end

local function flashBoss(color: Color3, seconds: number)
	Ui.boss.bar.fill.BackgroundColor3 = color
	if Widgets.isReducedMotion() then
		task.delay(seconds, function()
			Ui.boss.bar.fill.BackgroundColor3 = Theme.Arcade.BossFill
		end)
	else
		Widgets.tween(Ui.boss.bar.fill, seconds, { BackgroundColor3 = Theme.Arcade.BossFill })
	end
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
		if what == "welcome" then
			S.giftWrapped = false
			S.giftSecond = -1
		end
		-- Tile unlocks and badges ("stats" fires on every XP gain, so it is not in this list; the
		-- refresh itself runs at most once per Heartbeat).
		if
			what == "bag"
			or what == "gear"
			or what == "profile"
			or what == "level"
			or what == "sparks"
			or what == "daily"
			or what == "welcome"
			or what == "tutorial"
			or what == "live"
			or what == "zone"
			or what == "room"
		then
			S.tilesDirty = true
		end
		if what == "hero" or what == "profile" then
			refreshSkillIcons()
			refreshHeroChip()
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
	end))
	trove:Add(StateEvents.on(E.Toast, function(ev)
		if type(ev.text) == "string" then
			HUDController.toast(ev.text, if type(ev.icon) == "string" then ev.icon else nil)
		end
	end))
	trove:Add(StateEvents.on(E.BagAdded, function()
		Widgets.wiggle(bagTile().button)
	end))
	trove:Add(StateEvents.on(E.StashAdded, function(ev)
		-- "Bag full → Stash": the Bag icon still reacts, so the pickup is never silent.
		if ev.reason == "bagFull" then
			Widgets.wiggle(bagTile().button)
		end
	end))
	trove:Add(StateEvents.on(E.Equipped, function()
		S.powerFlashPending = true
		refreshPower()
	end))
	trove:Add(StateEvents.on(E.ItemUpgraded, function()
		S.powerFlashPending = true
	end))
	trove:Add(StateEvents.on(E.LevelUp, function(ev)
		Widgets.pop(Ui.levelCircle, 0.5)
		Widgets.pop(Ui.heroLevel, 0.4)
		refreshLocks()
		refreshSparkBadges()
		refreshTiles()
		if type(ev.unlocks) == "table" then
			for _, id in ev.unlocks do
				if table.find(Glyphs.ActionOrder, id) then
					HUDController.pulse(id)
				end
			end
		end
	end))
	trove:Add(StateEvents.on(E.BossStart, onBossStart))
	trove:Add(StateEvents.on(E.BossPhase, function()
		Widgets.pop(Ui.boss.root, 0.25)
		flashBoss(Theme.White, 0.4)
	end))
	trove:Add(StateEvents.on(E.BossEnd, function(ev)
		local id = tonumber(ev.entityId) or 0
		if id ~= S.bossEntityId then
			return
		end
		S.bossEntityId = 0
		if ev.defeated then
			Ui.boss.set(S.bossName, 0, bossHpText(0))
		end
		task.delay(1.5, function()
			if S.bossEntityId == 0 then
				Ui.boss.root.Visible = false
				refreshStage()
				layoutTop()
			end
		end)
	end))
	trove:Add(StateEvents.on(E.Dizzy, function()
		-- Old Thornhorn's opening: flash the bar so "hit him now" reads at a glance.
		if S.bossEntityId ~= 0 then
			flashBoss(Theme.Arcade.GoldText, 0.8)
			Widgets.pop(Ui.boss.root, 0.2)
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
		Ui.afkText.Text = string.format("%s 👋 (%d)", Text.tr(UI.Toasts.stillThere), math.ceil(left))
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
		S.adventureArmed = false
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
		local fn = S.retryFn
		if fn then
			task.spawn(fn)
		end
	end)
	trove:Connect(Ui.canvas:GetPropertyChangedSignal("AbsoluteSize"), relayout)
	-- Reduced Motion toggled mid-loop: settle or restart the low-health pulse (the button glows
	-- follow Reduced Motion inside Widgets.glow).
	trove:Add(Widgets.onReducedMotionChanged(function()
		if Ui.lowHealthEdge.Visible then
			Ui.lowHealthEdge.Visible = false
			setLowHealth(true)
		end
	end))
end

function HUDController.Init(reg: Types.Registry)
	registry = reg
	local gui, c, stopScale = Widgets.screenGui("HUD", 5)
	Ui.canvas = c
	trove:Add(stopScale)
	trove:Add(gui)
	buildLowHealth()
	buildTopLeft()
	buildHeroChip()
	buildParty()
	buildTiles()
	buildGold()
	buildBoss()
	buildTouchButtons()
	buildPcBar()
	buildOverlay()
	wireAdventure()
	Ui.betaHud = BetaHud.new(Ui.canvas, Ui.overlayCanvas, trove, playSound)
	-- A running glow holds a Reduced Motion listener: stop every glow when the HUD goes away.
	trove:Add(function()
		for _, set in { touchButtons, pcButtons } do
			for _, b in set do
				stopGlow(b)
			end
		end
	end)
	-- Start every button as locked; refreshLocks unlocks what the level allows.
	for _, set in { touchButtons, pcButtons } do
		for _, b in set do
			b.unlocked = false
			b.view.setLocked(true, nil, true)
		end
	end
end

function HUDController.Start()
	Theme.checkFonts() -- warns once if the Montserrat family fails to load
	listen()
	listenBeta()
	local Input = controller("InputController")
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(function()
			refreshButtonSet()
			relayout() -- the hub Gold bar moves out of the thumbstick corner on touch
		end))
	end
	trove:Connect(RunService.Heartbeat, onHeartbeat)
	trove:Connect(RunService.Heartbeat, onHeartbeatExtras)
	refreshButtonSet()
	refreshLocks()
	refreshHealth()
	refreshXp()
	refreshHeroChip()
	refreshPower()
	refreshGold()
	refreshSkillIcons()
	refreshSparkBadges()
	refreshParty()
	refreshXpIcons()
	layoutTouch()
	refreshStars()
	refreshLantern()
	repaintColors()
	HUDController.setCombatHudVisible(ClientState.room() == "" or not ClientState.inHub())
	S.tilesSettled = true
end

function HUDController.Destroy()
	trove:Clean()
end

return HUDController
