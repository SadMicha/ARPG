--!strict
-- Studio-only visual check for the Chunky Arcade kit (docs/tech/UI_KIT.md): every component and
-- variant on one scrollable screen (v3: square shapes, flat faces with no lip or shadow, thin tiled
-- stripes, a pressed button, drawn rarity markers, Montserrat, CurrencyBar, ItemSlot,
-- ActionButton; v3.1: the slate / hud / bare IconTile styles and the blue-slate "row" card; v3.2:
-- the painted bottom band on every button variant, the tabs, the ActionButtons, the tint-mode toy
-- button and the sample window's banner and X; v3.6: the measured kit of UI_STYLE §1.13, ListRow,
-- InfoPanel, ValueBox, NamePlate and WindowBody), plus a "Window" button that opens a sample Menu
-- window. It is
-- built only in Studio while the local player has the attribute UIGallery = true (set it in the
-- Explorer or the command bar: game.Players.LocalPlayer:SetAttribute("UIGallery", true)); turning
-- the attribute off destroys it again. Never runs in a live server.
--
-- The sample words below are developer-only placeholders (never shown to players), so they are
-- not in UI/Text.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Menu = require(UIFolder.Menu)
local ArcadeButton = require(UIFolder.ArcadeButton)
local RewardCard = require(UIFolder.RewardCard)
local IconTile = require(UIFolder.IconTile)
local Badge = require(UIFolder.Badge)
local Tabs = require(UIFolder.Tabs)
local ProgressBar = require(UIFolder.ProgressBar)
local RewardChip = require(UIFolder.RewardChip)
local CurrencyBar = require(UIFolder.CurrencyBar)
local ItemSlot = require(UIFolder.ItemSlot)
local ActionButton = require(UIFolder.ActionButton)
local Glyphs = require(UIFolder.Glyphs)
local Text = require(UIFolder.Text)
local StageTrack = require(UIFolder.StageTrack)
local BossBar = require(UIFolder.BossBar)
local ListRow = require(UIFolder.ListRow)
local InfoPanel = require(UIFolder.InfoPanel)
local ValueBox = require(UIFolder.ValueBox)
local NamePlate = require(UIFolder.NamePlate)
local WindowBody = require(UIFolder.WindowBody)

local ATTRIBUTE = "UIGallery"
local DISPLAY_ORDER = 200
local SECTION_GAP = 18
local PAD = 16

-- Sample copy for the Studio gallery. Player-facing words come from UI/Text (the gallery is what
-- builders copy from); the gallery title and the section headings are developer-only kit names.
local DEMO = {
	title = "UI Gallery",
	window = Text.get("welcomeGifts"),
	statusGold = "gold",
	claim = Text.get("claim"),
	claimAll = Text.get("claimAll"),
	claimed = Text.get("claimed"),
	adventure = string.upper(Text.get("adventure")),
	day = Text.get("dayN"),
	gold = Text.get("goldAmount"),
	boss = Text.get("boss"),
	bossFight = Text.get("bossFight"),
	ready = Text.get("ready"),
	locked = Text.get("locked"),
	tabs = { Text.get("tabBag"), Text.get("tabStash"), Text.get("forge") },
	sections = {
		"ArcadeButton",
		"RewardCard",
		"IconTile + Badge",
		"Tabs",
		"ProgressBar + RewardChip",
		"CurrencyBar",
		"StageTrack",
		"BossBar",
		"Widgets (old API, restyled)",
		"ItemSlot + inset panels",
		"ActionButton",
		"ListRow + panels (InfoPanel, ValueBox, NamePlate, WindowBody)",
	},
	lv = Text.f("lvN", 20),
	slotName = Text.tr("Weapon"),
	delta = (Theme.deltaShort(42)),
}

local UIGalleryController = {}

local registry: Types.Registry
local trove = Trove.new()
local galleryTrove: Trove.Trove? = nil

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function row(parent: Instance, name: string, height: number, order: number): Frame
	local f = Widgets.frame(parent, name, UDim2.new(1, 0, 0, height))
	f.LayoutOrder = order
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.Padding = UDim.new(0, 14)
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = f
	return f
end

local function heading(parent: Instance, text: string, order: number)
	local l = Widgets.label(parent, "Heading", text, 26, UDim2.new(1, 0, 0, 34), nil, true)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
end

-- The measured kit pieces (UI_STYLE §1.13): list rows (plain, claimed, the "you" green with its
-- frame), a slim and a tall info panel, a value box, a name plate and a bare window body.
local function buildPanels(scroll: Instance, order: () -> number)
	heading(scroll, DEMO.sections[12], order())
	local rows = Widgets.frame(scroll, "Rows", UDim2.new(1, -60, 0, 3 * 74))
	rows.LayoutOrder = order()
	local rowList = Instance.new("UIListLayout")
	rowList.Padding = UDim.new(0, 14)
	rowList.SortOrder = Enum.SortOrder.LayoutOrder
	rowList.Parent = rows
	for i, v in { "row", "row", "green" } do
		local r =
			ListRow.new(rows, { name = "Row" .. i, size = UDim2.new(1, -20, 0, 60), variant = v, layoutOrder = i })
		local bar = ProgressBar.new(r.root, {
			name = "Bar",
			size = UDim2.new(0.5, 0, 0, 26),
			position = UDim2.new(0, 14, 0.5, -13),
		})
		bar.root.ZIndex = 3
		bar.set(i * 700, 2500)
		r.setDim(i == 2)
		r.setHighlight(i == 3)
	end
	local panels = row(scroll, "Panels", 150, order())
	InfoPanel.new(panels, "Slim", UDim2.fromOffset(220, 70)).LayoutOrder = 1
	InfoPanel.new(panels, "Tall", UDim2.fromOffset(220, 140)).LayoutOrder = 2
	local value = ValueBox.new(panels, "Value", UDim2.fromOffset(200, 54))
	value.LayoutOrder = 3
	local amount =
		Widgets.label(value, "Text", DEMO.lv, math.floor(54 * ValueBox.textRatio), UDim2.fromScale(1, 1), nil, true)
	amount.ZIndex = 3
	local plate = NamePlate.new(panels, {
		name = "Plate",
		size = UDim2.fromOffset(200, 64),
		heightPx = 64,
		caption = true,
	})
	plate.root.LayoutOrder = 4
	plate.setText(DEMO.locked, DEMO.slotName)
	local body = Widgets.frame(panels, "Body", UDim2.fromOffset(200, 140), nil, Theme.Panel)
	body.LayoutOrder = 5
	WindowBody.apply(body)
end

local function build(t: Trove.Trove)
	local gui, canvas, stopScale = Widgets.screenGui("UIGallery", DISPLAY_ORDER)
	t:Add(stopScale)
	t:Add(gui)
	local back = Widgets.panel(canvas, "Back", UDim2.new(1, -24, 1, -24), UDim2.fromOffset(12, 12))
	back.Active = true
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, -PAD * 2, 1, -PAD * 2)
	scroll.Position = UDim2.fromOffset(PAD, PAD)
	scroll.ZIndex = 2
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollBarThickness = 8
	scroll.Parent = back
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, SECTION_GAP)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = scroll
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingLeft = UDim.new(0, 40), UDim.new(0, 40)
	pad.PaddingBottom = UDim.new(0, 60)
	pad.Parent = scroll

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	heading(scroll, DEMO.title, nextOrder())

	-- Sample window (Menu shell): icon, title, gold status, red X.
	local menu = Menu.new({
		name = "UIGalleryWindow",
		title = DEMO.window,
		displayOrder = DISPLAY_ORDER + 1,
		width = 720,
		height = 460,
		controller = controller,
		icon = "gift",
	}, t)
	menu.setStatus(DEMO.statusGold, Widgets.formatGrouped(12500))

	-- ArcadeButton
	heading(scroll, DEMO.sections[1], nextOrder())
	local buttons = row(scroll, "Buttons", 90, nextOrder())
	for i, v in { "green", "yellow", "grey", "red", "blue" } do
		local b = ArcadeButton.new(buttons, {
			name = v,
			size = UDim2.fromOffset(170, 66),
			variant = v,
			text = string.upper(v),
			badge = i == 1,
		})
		b.button.LayoutOrder = i
	end
	local priced = ArcadeButton.new(buttons, {
		name = "Priced",
		size = UDim2.fromOffset(200, 78),
		variant = "yellow",
		text = DEMO.claimAll,
		price = Widgets.formatShort(179),
	})
	priced.button.LayoutOrder = 10
	local window = ArcadeButton.new(buttons, {
		name = "OpenWindow",
		size = UDim2.fromOffset(190, 66),
		variant = "blue",
		text = DEMO.window,
		icon = "gift",
	})
	window.button.LayoutOrder = 11
	t:Connect(window.button.Activated, function()
		menu.open()
	end)
	local disabled = ArcadeButton.new(buttons, {
		name = "Disabled",
		size = UDim2.fromOffset(150, 66),
		variant = "green",
		text = DEMO.locked,
	})
	disabled.setEnabled(false)
	disabled.button.LayoutOrder = 12
	-- The pressed look (UI_STYLE §1.3 v3): darker face at 96%, held here for a visual check.
	local pressed = ArcadeButton.new(buttons, {
		name = "Pressed",
		size = UDim2.fromOffset(150, 66),
		variant = "green",
		text = DEMO.claim,
	})
	pressed.toy.setPressed(true)
	pressed.button.LayoutOrder = 14
	local round = ArcadeButton.new(buttons, {
		name = "Round",
		size = UDim2.fromOffset(80, 84),
		variant = "yellow",
		text = "",
		icon = "attack",
		round = true,
	})
	round.button.LayoutOrder = 13

	-- ItemSlot: every rarity, empty, locked, selected, plus the two inset panels of the Bag
	heading(scroll, DEMO.sections[10], nextOrder())
	local slots = row(scroll, "Slots", 110, nextOrder())
	for rarity = 1, 4 do
		local slot = ItemSlot.new(slots, { name = "Rarity" .. rarity, layoutOrder = rarity })
		slot.setItem(Glyphs.slotKey("Weapon"), rarity, if rarity == 4 then DEMO.delta else "x1.5")
		if rarity == 2 then
			slot.setMarker("x2")
		elseif rarity == 3 then
			slot.setSelected(true, Theme.Arcade.Highlight)
		elseif rarity == 4 then
			slot.setCaption(DEMO.delta, Theme.Better)
			slot.badge.set(true)
		end
	end
	local empty = ItemSlot.new(slots, { name = "Empty", layoutOrder = 5 })
	empty.setEmpty(Glyphs.slotKey("Helmet"), DEMO.slotName)
	local lockedSlot = ItemSlot.new(slots, { name = "Locked", layoutOrder = 6 })
	lockedSlot.setLocked(DEMO.lv)
	local selected = ItemSlot.new(slots, { name = "Selected", layoutOrder = 7 })
	selected.setItem("gold", 3, Widgets.formatShort(1250))
	selected.setSelected(true)
	local insets = row(scroll, "Insets", 150, nextOrder())
	Widgets.inset(insets, "GearPanel", UDim2.fromOffset(260, 140), nil, "blue").LayoutOrder = 1
	Widgets.inset(insets, "GridWell", UDim2.fromOffset(260, 140)).LayoutOrder = 2
	Widgets.coin(insets, "Coin", UDim2.fromOffset(64, 64)).LayoutOrder = 3
	-- A slate window panel: the tiled stripe overlay at the window pitch (UI_STYLE §1.2 v3).
	Widgets.panel(insets, "StripedPanel", UDim2.fromOffset(260, 140)).LayoutOrder = 4

	-- ActionButton: attack, skills, cooldown, locked, key chips
	heading(scroll, DEMO.sections[11], nextOrder())
	local actions = row(scroll, "Actions", 130, nextOrder())
	local actionDefs = {
		{ slot = "attack", size = 90, variant = "yellow", key = "LMB" },
		{ slot = "skill1", size = 64, variant = "blue", key = "Q" },
		{ slot = "skill2", size = 64, variant = "blue", key = "E" },
		{ slot = "super", size = 64, variant = "blue", key = "R" },
		{ slot = "dodge", size = 64, variant = "blue", key = "Space" },
	}
	local actionButtons: { ActionButton.ActionButton } = {}
	for i, def in actionDefs do
		local b = ActionButton.new(actions, {
			name = def.slot,
			icon = Glyphs.skillIcon("brann", def.slot),
			size = def.size,
			variant = def.variant,
			key = def.key,
		})
		b.button.LayoutOrder = i
		actionButtons[i] = b
	end
	actionButtons[3].setLocked(true, DEMO.lv)
	actionButtons[5].badge.set(true)
	-- A looping demo cooldown on Skill 1 and Super.
	local cdTotal = 6
	local cdStart = os.clock()
	t:Connect(RunService.Heartbeat, function()
		local remaining = cdTotal - (os.clock() - cdStart)
		if remaining < -1 then
			cdStart = os.clock()
			remaining = cdTotal
		end
		actionButtons[2].setCooldown(remaining, cdTotal)
		actionButtons[4].setCooldown(remaining * 0.5, cdTotal * 0.5)
	end)

	-- RewardCard: every variant and footer
	heading(scroll, DEMO.sections[2], nextOrder())
	local cards = row(scroll, "Cards", 250, nextOrder())
	local footers = { "claimed", "claim", "label", "gold", "none" }
	for i, v in { "green", "red", "purple", "slate", "row" } do
		local card = RewardCard.new(cards, {
			name = "Card" .. i,
			size = UDim2.fromOffset(160, 210),
			variant = v,
			label = string.format(DEMO.gold, Widgets.formatShort(i * 1250)),
			icon = if v == "purple" then "spark" elseif v == "red" then "hero" else "gold",
			highlight = i == 2,
			cornerChip = if v == "red" then "?" else nil,
		})
		card.root.LayoutOrder = i
		local kind = footers[i]
		local text = if kind == "claimed"
			then DEMO.claimed
			elseif kind == "claim" then DEMO.claim
			elseif kind == "gold" then Widgets.formatShort(i * 1250)
			else string.format(DEMO.day, i)
		card.setFooter(kind, text)
	end
	local tall = RewardCard.new(cards, {
		name = "Tall",
		size = UDim2.fromOffset(200, 240),
		variant = "slate",
		label = string.format(DEMO.day, 7),
		icon = "chest",
		subtitle = DEMO.adventure,
		highlight = true,
		cornerChip = "?",
	})
	tall.root.LayoutOrder = 10
	tall.setFooter("claim", DEMO.claimAll)
	tall.badge.set(true)

	-- IconTile + Badge
	heading(scroll, DEMO.sections[3], nextOrder())
	local tiles = row(scroll, "Tiles", 120, nextOrder())
	local tileLabels = { "actHero", "actBag", "actMap", "forge", "goals", "party" }
	for i, key in { "hero", "bag", "map", "forge", "board", "party" } do
		local tile = IconTile.new(tiles, {
			name = key,
			icon = key,
			label = Text.get(tileLabels[i]),
			badge = i % 2 == 1,
			-- Status lines only, never countdowns (GDD "no timers, no push").
			timer = if i == 2 then string.format(DEMO.day, 3) elseif i == 3 then DEMO.ready else nil,
			layoutOrder = i,
			-- The three styles: slate (menus), hud (hub grid / top-right row), bare (hub dock).
			style = if i <= 2 then "slate" elseif i <= 4 then "hud" else "bare",
		})
		if i == 6 then
			tile.setDim(true)
		end
	end
	local holder = Widgets.frame(tiles, "Badges", UDim2.fromOffset(120, 60))
	holder.LayoutOrder = 20
	Badge.new(holder, { visible = true, anchor = Vector2.new(0.2, 0.5) })
	Badge.new(holder, { anchor = Vector2.new(0.6, 0.5) }).setCount(3)
	Badge.new(holder, { anchor = Vector2.new(1, 0.5) }).setCount(250)

	-- Tabs
	heading(scroll, DEMO.sections[4], nextOrder())
	local tabsHost = row(scroll, "TabsRow", 60, nextOrder())
	local tabs = Tabs.new(tabsHost, {
		name = "Tabs",
		size = UDim2.fromOffset(600, 52),
		tabs = {
			{ id = "a", text = DEMO.tabs[1], icon = "clock" },
			{ id = "b", text = DEMO.tabs[2], icon = "chest" },
			{ id = "c", text = DEMO.tabs[3], icon = "trophy" },
		},
	})
	tabs.setBadge("b", true)

	-- ProgressBar + RewardChip
	heading(scroll, DEMO.sections[5], nextOrder())
	local progress = row(scroll, "Progress", 70, nextOrder())
	local bar = ProgressBar.new(progress, { name = "Bar", size = UDim2.fromOffset(420, 30) })
	bar.root.LayoutOrder = 1
	bar.set(1768, 2500)
	local blueBar = ProgressBar.new(progress, { name = "Blue", size = UDim2.fromOffset(200, 30), variant = "blue" })
	blueBar.root.LayoutOrder = 2
	blueBar.set(0, 3)
	local gold = RewardChip.new(
		progress,
		{ name = "GoldChip", kind = "gold", icon = "gold", amount = Widgets.formatShort(18300), layoutOrder = 3 }
	)
	local item =
		RewardChip.new(progress, { name = "ItemChip", kind = "item", icon = "gift", amount = "x5", layoutOrder = 4 })
	local _ = gold
	local _ = item

	buildPanels(scroll, nextOrder)

	-- CurrencyBar
	heading(scroll, DEMO.sections[6], nextOrder())
	local pills = row(scroll, "Pills", 70, nextOrder())
	local pill = CurrencyBar.new(pills, { name = "Gold", value = 40700 })
	pill.root.LayoutOrder = 1
	t:Connect(pill.coin.root.InputBegan, function(input: InputObject)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			pill.countTo(pill.value() + 1234)
		end
	end)

	-- StageTrack
	heading(scroll, DEMO.sections[7], nextOrder())
	local tracks = row(scroll, "Tracks", 120, nextOrder())
	local first = StageTrack.new(tracks, { name = "First" })
	first.root.LayoutOrder = 1
	first.set(1, 6)
	local mid = StageTrack.new(tracks, { name = "Mid", icons = { "room", "skull", "room" } })
	mid.root.LayoutOrder = 2
	mid.set(231, nil)
	local last = StageTrack.new(tracks, { name = "Last" })
	last.root.LayoutOrder = 3
	last.set(6, 6)
	for _, track in { first, mid, last } do
		track.root.AnchorPoint = Vector2.new(0, 0)
	end

	-- BossBar
	heading(scroll, DEMO.sections[8], nextOrder())
	local bosses = row(scroll, "Bosses", 120, nextOrder())
	local boss = BossBar.new(bosses, { name = "Boss", title = DEMO.bossFight })
	boss.root.AnchorPoint = Vector2.new(0, 0)
	boss.set(DEMO.boss, 0.63, Glyphs.ActionIcon.heart .. " " .. Widgets.formatShort(3900))

	-- Old Widgets API, restyled in place
	heading(scroll, DEMO.sections[9], nextOrder())
	local old = row(scroll, "Old", 90, nextOrder())
	local toy = Widgets.toyButton(old, "Toy", UDim2.fromOffset(160, 64), nil, Theme.Cyan, DEMO.adventure, 24)
	toy.button.LayoutOrder = 1
	local hp = Widgets.bar(old, "Health", UDim2.fromOffset(260, 30), nil, Theme.Health, 18)
	hp.frame.LayoutOrder = 2
	hp.set(0.7, "70/100")
	local chip = Widgets.keyChip(old, "Key", "Q", 20)
	chip.LayoutOrder = 3
	local small = Widgets.panel(old, "Panel", UDim2.fromOffset(220, 70))
	small.LayoutOrder = 4

	-- Color-blind preview: cycles the preset so repaint hooks can be checked by eye.
	local presets = { "off", "protanopia", "deuteranopia", "tritanopia" }
	local cb = ArcadeButton.new(old, {
		name = "ColorBlind",
		size = UDim2.fromOffset(200, 64),
		variant = "blue",
		text = Theme.colorBlind(),
	})
	cb.button.LayoutOrder = 5
	t:Connect(cb.button.Activated, function()
		local i = table.find(presets, Theme.colorBlind()) or 1
		local nextPreset = presets[i % #presets + 1]
		Theme.setColorBlind(nextPreset)
		cb.setText(nextPreset)
	end)
	local motion = ArcadeButton.new(old, {
		name = "Motion",
		size = UDim2.fromOffset(200, 64),
		variant = "grey",
		text = "Reduced motion",
	})
	motion.button.LayoutOrder = 6
	t:Connect(motion.button.Activated, function()
		Widgets.setReducedMotion(not Widgets.isReducedMotion())
		motion.setVariant(if Widgets.isReducedMotion() then "green" else "grey")
	end)
end

local function refresh()
	local want = Players.LocalPlayer:GetAttribute(ATTRIBUTE) == true
	if want and galleryTrove == nil then
		local t = trove:Extend()
		galleryTrove = t
		local ok, err = pcall(function()
			build(t)
		end)
		if not ok then
			warn("[UIGallery] build failed: " .. tostring(err))
		end
	elseif not want and galleryTrove then
		local t = galleryTrove
		galleryTrove = nil
		t:Clean()
	end
end

function UIGalleryController.Init(reg: Types.Registry)
	registry = reg
end

function UIGalleryController.Start()
	if not RunService:IsStudio() then
		return
	end
	trove:Connect(Players.LocalPlayer:GetAttributeChangedSignal(ATTRIBUTE), refresh)
	refresh()
end

function UIGalleryController.Destroy()
	trove:Clean()
	galleryTrove = nil
end

return UIGalleryController
