--!strict
-- The Bag (05 §5.1, 03 §6; ARCHITECTURE §6.9): 6 gear slots around a hero ViewportFrame, the
-- 30-cell pooled grid (always sorted), and a compare card with ▲/▼. Simple Mode (until "sellJunk"
-- unlocks at L9) shows only Equip and X. Power numbers stay hidden until the first equip is
-- taught, so the very first card reads just "▲ +40". All actions are Intents; the server decides.
--
-- [v2] Full mode: Sell, Sell junk (one confirm with the Gold total, Intent SellJunk), Lock
-- everywhere (long-press / right-click / Y), Legendary power line in orange and a confirm before
-- selling one. The hub Stash station opens the Stash: the Bag grid and the Stash grid (tabs of 30)
-- side by side; a tap moves an item across (Intent StashMove). "Bag full → Stash" arrives as
-- StashAdded and only shows as the Stash count here.
--
-- [v3] Equip Best (GDD 3.1): under the hero, shown after the first manual equip (Items.EquipBest.
-- showAfter) and hidden when LiveConfig kills it. One tap -> Request EquipBest; the server picks
-- (Logic/EquipBest, never swaps out a worn Legendary) and equips through the normal path. The
-- first time it appears it glows once (TutorialAck "equipBestSeen"). The Stash grows with the
-- profile's tabs (base + free L20 tab + bought tabs: ClientState.stashSize()).
--
-- "Chunky Arcade" v2 (docs/tech/UI_STYLE.md §6, the Backpack composition with our content): a
-- UI/Menu window (blue banner, red square X, Gold in the status line, full-screen on phones). Tabs
-- top-left (Bag, plus Stash when opened at the Stash station). Left: a blue-slate gear panel with
-- the 3D hero in the middle, the 6 gear ItemSlots in two columns (Weapon, Helmet, Armor | Gloves,
-- Boots, Charm) and a name plate (name, Lv, Power) with the grey Equip Best button under the hero.
-- Right: a dark inset well with the 30 Bag ItemSlots (rarity border, ▲/▼ caption, 🔒 marker). The
-- compare card is a square panel over the gear panel (it compares against the worn gear), so the
-- grid always stays visible on PC and tablets; full-screen phone windows, whose gear panel is too
-- narrow, float it over the grid on the side away from the selected item.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Items = require(Shared.Config.Items)
local UI = require(Shared.Config.UI)
local Heroes = require(Shared.Config.Heroes)
local ForgeConfig = require(Shared.Config.Forge)
local Damage = require(Shared.Logic.Damage)
local LootRoll = require(Shared.Logic.LootRoll)
local Forge = require(Shared.Logic.Forge)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local CloseButton = require(UIFolder.CloseButton)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local NamePlate = require(UIFolder.NamePlate)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local ArcadeButton = require(UIFolder.ArcadeButton)
local Tabs = require(UIFolder.Tabs)
local CardFace = require(UIFolder.CardFace)
local HeroViewport = require(UIFolder.HeroViewport)

type Item = Types.Item

-- Local layout/feel constants (not in Config/UI; reported as contract gaps). Phone points.
local A = UI.Arcade
local WIN = A.window
local COLS, ROWS = UI.Bag.columns, UI.Bag.rows
local GAP = 10
local TOP_H = A.tabs.height -- the tabs row (and the toolbar beside it)
local TAB_W = 170
local TOOL_W = 400 -- Stash count + Sell junk, right of the tabs
local TOOL_H = 56
local CELL_MAX = 76
local CELL_MIN = A.minTouchPx
local CELL_GAP = 8
local CELL_PAD = 6 -- room inside the scrolling grid for the slot hover grow
local WELL_EDGE = 4 -- the grid sits this far inside the inset well's outline
local SCROLL_BAR = 6
local SLOT_MAX = 84 -- gear slots
local SLOT_MIN = A.minTouchPx
local SLOT_GAP = 10 -- between a gear column and the hero
local GEAR_PAD = 10
local HERO_W = 180
local HERO_MIN = 110
local PLATE_H = 60
local BEST_H = 62 -- Equip Best row under the name plate
local CARD_W = 290
local CARD_MIN_W = 240 -- the narrowest card that sits over the gear panel (narrower: over the grid)
local BTN_H = A.minTouchPx
local ONE_ROW_BELOW = 340 -- a shorter card puts Equip, Lock and Sell in one row
local PAGE_TAB_W = 52
local PAGE_TAB_MIN = 40
local HINT_H = 30
local BACK_PX = 52
local DOUBLE_TAP = 0.35 -- seconds
local LONG_PRESS = 0.5 -- seconds (touch Lock, 05 §5.1)
local LOCK_ACTION = "ShardfallBagLock"
local MAX_STASH_TABS = Items.StashBaseTabs + 1 + Items.MaxBoughtStashTabs -- base + free + bought
local GEAR_W = 2 * GEAR_PAD + 2 * SLOT_MAX + 2 * SLOT_GAP + HERO_W
local GRID_W = COLS * CELL_MAX + (COLS - 1) * CELL_GAP + SCROLL_BAR + 2 * CELL_PAD + 2 * WELL_EDGE
local GRID_H = ROWS * CELL_MAX + (ROWS - 1) * CELL_GAP + 2 * CELL_PAD + 2 * WELL_EDGE
local MIN_WELL_W = COLS * CELL_MIN + (COLS - 1) * CELL_GAP + SCROLL_BAR + 2 * CELL_PAD + 2 * WELL_EDGE
local MENU_W = 2 * WIN.pad + GEAR_W + GAP + GRID_W
local MENU_H = WIN.bannerPx + WIN.bodyGap + WIN.pad + TOP_H + GAP + GRID_H

-- The gear panel's two columns (UI_STYLE §6): left Weapon, Helmet, Armor; right Gloves, Boots, Charm.
local GEAR_COLUMNS: { { string } } = { { "Weapon", "Helmet", "Armor" }, { "Gloves", "Boots", "Charm" } }

local BagController = {}

type Cell = {
	tile: ItemInfo.ItemTile,
	item: Item?,
	pressedAt: number,
}

type SlotView = {
	slot: string,
	tile: ItemInfo.ItemTile,
	col: number, -- 1 left, 2 right
	row: number, -- 1..3
}

-- Every screen part lives in one table (keeps this big file far below Luau's local limit).
type UiRefs = {
	menu: Menu.Menu,
	confirm: ConfirmDialog.Dialog,
	tabs: Tabs.Tabs,
	toolbar: Frame,
	countLabel: TextLabel,
	sellJunk: ArcadeButton.ArcadeButton,
	gear: Frame, -- the blue-slate gear panel
	viewport: HeroViewport.View,
	equipRing: Frame,
	ringStroke: UIStroke,
	plate: Frame,
	plateName: TextLabel,
	plateInfo: TextLabel, -- "Lv 16 · ⚡ 1,240" (Power once equipping is taught)
	equipBest: ArcadeButton.ArcadeButton,
	well: Frame, -- dark inset well around the Bag grid
	grid: ScrollingFrame,
	emptyHint: TextLabel,
	card: Frame,
	cardFace: CardFace.CardFace, -- the kit's measured card face: purple, slate for worn gear
	cardName: TextLabel,
	cardRarity: TextLabel,
	deltaBox: Frame,
	cardDelta: TextLabel,
	cardPower: TextLabel,
	statsBox: Frame,
	cardStats: TextLabel,
	cardLegend: TextLabel,
	cardWorn: TextLabel,
	equip: ArcadeButton.ArcadeButton,
	equipHighlight: Frame, -- yellow "equip this" frame (its own stroke, so gamepad focus keeps it)
	lock: ArcadeButton.ArcadeButton,
	sell: ArcadeButton.ArcadeButton,
	cardBack: Widgets.ToyButton,
	stashFrame: Frame,
	stashTitle: TextLabel,
	stashWell: Frame,
	stashGrid: ScrollingFrame,
	stashEmpty: TextLabel,
	stashHint: TextLabel,
	pageTabs: { ArcadeButton.ArcadeButton },
}

-- The gear panel and the well the compare card floats over (body points), set by the Bag layout.
type Rect = { x: number, y: number, w: number, h: number }

local registry: Types.Registry
local trove = Trove.new()
local Ui: UiRefs = {} :: any

local cells: { Cell } = {}
local stashCells: { Cell } = {}
local stashSorted: { Item } = {}
local slotViews: { [string]: SlotView } = {}
local sorted: { Item } = {}
local openListeners: { () -> () } = {}

local isOpenFlag = false
local wellRect: Rect = { x = 0, y = 0, w = 0, h = 0 }
local gearRect: Rect = { x = 0, y = 0, w = 0, h = 0 }
local stashAccess = false -- opened at the Stash station: the Stash tab is offered
local stashHalf = 0 -- width of one grid column in Stash mode
local selectedId = 0
local selectedWorn = false
local lastTapId, lastTapAt = 0, 0
local firstEquipPending = false
local openCount = 0 -- bumps on every open: the delayed first-equip close only closes its own window
local sellConfirmId = 0
local stashMode = false
local stashTab = 1
local equipBestBusy = false
local stopSimpleGlow: (() -> ())? = nil
local stopBestGlow: (() -> ())? = nil

local statsRoom = true -- the card is tall enough for the stats box
local wornFull, wornShort = "", "" -- the Worn line with and without the worn item's stats
local WORN_LINE_H = 22 -- one 18 pt body line
local WORN_FULL_LINES = 4 -- the full Worn line wraps to at most this many lines on a 240 pt card
local cardRows: { { ArcadeButton.ArcadeButton } } = { {}, {} } -- reused by placeButtons

-- Forward declarations: build-time handlers call these before their definitions below.
local equipSelected: () -> ()
local sellJunk: () -> ()
local refreshAll: () -> ()
local refreshCard: () -> ()
local selectItem: (id: number, worn: boolean) -> ()
local layout: () -> ()
local setStashMode: (on: boolean) -> ()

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

local function fireIntent(action: number, arg: any)
	Remotes.wait().Intent:FireServer(action, arg)
end

local function simpleMode(): boolean
	return not ClientState.isUnlocked("sellJunk")
end

local function findBagItem(id: number): Item?
	local profile = ClientState.get()
	if profile == nil then
		return nil
	end
	for _, item in profile.bag do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function stashCapacity(): number
	return ClientState.stashSize()
end

local function stashTabCount(): number
	return math.clamp(math.ceil(stashCapacity() / Items.StashTabSize), 1, MAX_STASH_TABS)
end

local function equipBestShown(): boolean
	local profile = ClientState.get()
	local flag = Items.EquipBest.showAfter
	return profile ~= nil
		and (profile.tutorial :: any)[flag] == true
		and not ClientState.isKilled("equipBest")
		and not stashMode
end

local function toast(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.toast then
		HUD.toast(text, icon)
	end
end

-- A pickup goes to the HUD's corner loot feed, not the big toast.
local function loot(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.loot then
		HUD.loot(text, icon)
	end
end

local function selectedItem(): Item?
	if selectedId == 0 then
		return nil
	end
	if selectedWorn then
		return ClientState.findItem(selectedId)
	end
	return findBagItem(selectedId)
end

local function stopGlows()
	if stopSimpleGlow then
		stopSimpleGlow()
		stopSimpleGlow = nil
	end
	if stopBestGlow then
		stopBestGlow()
		stopBestGlow = nil
	end
end

-- A striped Arcade surface: Ink outline, square corners, exact gradient and thin stripes.
-- Dark inset box (stats, ▲/▼) so white text reads on the stripes.
local function inset(parent: Instance, name: string): Frame
	local f = Widgets.frame(parent, name, UDim2.fromScale(1, 1), nil, Theme.Arcade.Trough)
	f.BackgroundTransparency = 0.2
	f.ZIndex = 2
	Widgets.outline(f, true)
	return f
end

local function scrollGrid(parent: Instance, name: string): ScrollingFrame
	local grid = Instance.new("ScrollingFrame")
	grid.Name = name
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.ScrollBarThickness = SCROLL_BAR
	grid.ScrollBarImageColor3 = Theme.Arcade.GoldText
	grid.ScrollingDirection = Enum.ScrollingDirection.Y
	grid.CanvasSize = UDim2.new()
	grid.Parent = parent
	return grid
end

---------------------------------------------------------------------------------------------
-- Build

-- Stash mode: a tap moves the item to the other side (05 §5.1 "tap moves an item across").
local function moveAcross(item: Item, to: string)
	local profile = ClientState.get()
	if profile == nil then
		return
	end
	if to == "stash" and #profile.stash >= stashCapacity() then
		playSound("UIInvalid")
		toast(Text.get("stashFull"), "stash")
		return
	elseif to == "bag" and #profile.bag >= Items.BagSize then
		playSound("UIInvalid")
		toast(Text.get("bagFull"), "bag")
		return
	end
	if stopSimpleGlow then
		stopSimpleGlow()
		stopSimpleGlow = nil
	end
	playSound("StashMove")
	fireIntent(Protocol.IntentAction.StashMove, { itemId = item.id, to = to })
end

local function onCellActivated(cell: Cell)
	local item = cell.item
	if item == nil then
		return
	end
	if stashMode then
		moveAcross(item, "stash")
		return
	end
	playSound("UIClick")
	local now = os.clock()
	if lastTapId == item.id and now - lastTapAt < DOUBLE_TAP then
		-- Double-tap = quick equip (05 §5.1).
		lastTapId = 0
		selectItem(item.id, false)
		equipSelected()
		return
	end
	lastTapId, lastTapAt = item.id, now
	selectItem(item.id, false)
end

local function toggleLockOf(item: Item)
	if simpleMode() then
		return -- Simple Mode: Equip and X only
	end
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Lock, item.id)
end

local function wireCell(cell: Cell, inStash: boolean)
	local button = cell.tile.button
	trove:Connect(button.Activated, function()
		if inStash then
			if cell.item then
				moveAcross(cell.item, "bag")
			end
		else
			onCellActivated(cell)
		end
	end)
	trove:Connect(button.MouseButton2Click, function()
		if cell.item then
			toggleLockOf(cell.item)
		end
	end)
	trove:Connect(button.InputBegan, function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local stamp = os.clock()
		cell.pressedAt = stamp
		task.delay(LONG_PRESS, function()
			if cell.pressedAt == stamp and cell.item then
				cell.pressedAt = 0
				lastTapId = 0
				toggleLockOf(cell.item)
			end
		end)
	end)
	trove:Connect(button.InputEnded, function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then
			cell.pressedAt = 0
		end
	end)
end

local function newCells(parent: ScrollingFrame, list: { Cell }, count: number, inStash: boolean)
	for i = 1, count do
		local cell: Cell = { tile = ItemInfo.tile(parent, "Cell" .. i, CELL_MAX), item = nil, pressedAt = 0 }
		wireCell(cell, inStash)
		list[i] = cell
	end
end

-- Toolbar beside the tabs: where "Bag full → Stash" items went (Stash count) and Sell junk.
local function buildToolbar(body: Frame)
	Ui.toolbar = Widgets.frame(body, "Toolbar", UDim2.fromOffset(TOOL_W, TOOL_H))
	Ui.countLabel = Widgets.label(Ui.toolbar, "Count", "", 22, UDim2.new(0.5, -8, 1, 0), nil, true)
	Ui.countLabel.TextXAlignment = Enum.TextXAlignment.Right
	Ui.countLabel.TextWrapped = false
	Widgets.fit(Ui.countLabel, Ui.countLabel.TextSize)
	Ui.sellJunk = ArcadeButton.new(Ui.toolbar, {
		name = "SellJunk",
		size = UDim2.fromScale(0.5, 1),
		position = UDim2.fromScale(0.5, 0),
		variant = "blue",
		text = Text.get("sellJunk"),
		textPx = 20,
		icon = "gold",
	})
	trove:Connect(Ui.sellJunk.button.Activated, function()
		playSound("UIClick")
		sellJunk()
	end)
end

-- Bag / Stash tabs (UI_STYLE §6: icon + label, the active one green). Stash only at the station.
local function buildTabs(body: Frame)
	Ui.tabs = Tabs.new(body, {
		name = "Tabs",
		tabs = {
			{ id = "bag", text = Text.get("tabBag"), icon = "bag" },
			{ id = "stash", text = Text.get("tabStash"), icon = "stash" },
		},
		selected = "bag",
		size = UDim2.fromOffset(2 * TAB_W + A.tabs.gap, TOP_H),
	})
	trove:Add(Ui.tabs.onChanged(function(id: string)
		if not isOpenFlag then
			return
		end
		local want = id == "stash"
		if want == stashMode then
			return
		end
		if want and not stashAccess then
			Ui.tabs.select("bag")
			return
		end
		playSound("UIClick")
		setStashMode(want)
	end))
end

-- The gear panel: a blue-slate inset with the hero in the middle, the 6 gear slots in two columns
-- and the name plate (name, Lv, Power) with Equip Best under the hero.
local function buildGear(body: Frame)
	local gear = Widgets.inset(body, "Gear", UDim2.fromOffset(GEAR_W, GRID_H), nil, "blue")
	Ui.gear = gear
	Ui.viewport = HeroViewport.new(gear, UDim2.fromOffset(HERO_W, 200), UDim2.fromOffset(GEAR_PAD, GEAR_PAD))
	Ui.viewport.frame.ZIndex = 2
	trove:Add(Ui.viewport.destroy)

	-- A square flash of light around the hero on equip (boxy, UI_STYLE §2).
	local ring = Widgets.frame(gear, "EquipRing", UDim2.fromOffset(60, 60))
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.ZIndex = 4
	Ui.ringStroke = Widgets.stroke(ring, 6, Theme.Arcade.Highlight)
	ring.Visible = false
	Ui.equipRing = ring

	for col, slots in GEAR_COLUMNS do
		for row, slot in slots do
			local tile = ItemInfo.tile(gear, slot, SLOT_MAX)
			tile.button.ZIndex = 3
			slotViews[slot] = { slot = slot, tile = tile, col = col, row = row }
			trove:Connect(tile.button.Activated, function()
				local hero = ClientState.hero()
				local worn = hero and hero.gear[slot]
				if worn then
					playSound("UIClick")
					selectItem(worn.id, true)
				end
			end)
		end
	end

	-- Name plate under the hero (the reference's dark plate): hero name, then Lv and Power.
	local plate = Widgets.frame(gear, "Plate", UDim2.fromOffset(HERO_W, PLATE_H), nil, Theme.Arcade.Trough)
	plate.ZIndex = 3
	NamePlate.apply(plate) -- the kit's measured plate (backpack.png): top rim, dark gradient
	Ui.plate = plate
	Ui.plateName = Widgets.label(plate, "Name", "", 24, UDim2.new(1, -8, 0, 30), UDim2.fromOffset(4, 4), true)
	Ui.plateName.TextWrapped = false
	Ui.plateName.ZIndex = 4
	Widgets.fit(Ui.plateName, Ui.plateName.TextSize)
	Ui.plateInfo = Widgets.label(plate, "Info", "", 18, UDim2.new(1, -8, 0, 24), UDim2.fromOffset(4, 32), false)
	Ui.plateInfo.TextColor3 = Theme.Arcade.GoldText
	Ui.plateInfo.TextWrapped = false
	Ui.plateInfo.ZIndex = 4
	Widgets.fit(Ui.plateInfo, Ui.plateInfo.TextSize)

	-- Grey like the reference's plate button: a quiet helper, never the screen's main action.
	Ui.equipBest = ArcadeButton.new(gear, {
		name = "EquipBest",
		size = UDim2.fromOffset(HERO_W, BTN_H),
		variant = "grey",
		text = Text.get("equipBest"),
		textPx = 20,
		icon = "equipBest",
	})
	Ui.equipBest.button.ZIndex = 3
	Ui.equipBest.button.Visible = false
	trove:Connect(Ui.equipBest.button.Activated, function()
		BagController.equipBest()
	end)
end

-- The dark inset well with the pooled 30-slot grid.
local function buildGrid(body: Frame)
	Ui.well = Widgets.inset(body, "BagWell", UDim2.fromOffset(GRID_W, GRID_H))
	Ui.grid = scrollGrid(Ui.well, "Grid")
	newCells(Ui.grid, cells, Items.BagSize, false)
	Ui.emptyHint = Widgets.label(
		Ui.well,
		"Empty",
		Text.get("bagEmpty"),
		20,
		UDim2.new(1, -20, 0, 40),
		UDim2.new(0, 10, 0.5, -20),
		false
	)
	Ui.emptyHint.ZIndex = 5
	Ui.emptyHint.Visible = false
end

-- Stats, the Legendary power and the "Worn:" line are stacked by their real text height inside
-- the stats box; a line that would overflow the box hides (the ▲ box already compares). The Worn
-- line gets all the room left under them: the full line (worn name, Power and its stats) when it
-- has room for WORN_FULL_LINES, else the short form (name and Power) on what is left, truncated
-- with "…" rather than cut off by the box.
local function stackCardLines()
	local boxH = Ui.statsBox.Size.Y.Offset
	local y = Ui.cardStats.Position.Y.Offset + math.max(Ui.cardStats.TextBounds.Y, 18) + 4
	if Ui.cardLegend.Visible then
		Ui.cardLegend.Position = UDim2.fromOffset(8, y)
		y += math.max(Ui.cardLegend.TextBounds.Y, 16) + 4
		if y > boxH then
			Ui.cardLegend.Visible = false
		end
	end
	local room = boxH - y - 4
	Ui.cardWorn.Position = UDim2.fromOffset(8, y)
	Ui.cardWorn.Size = UDim2.new(1, -16, 0, math.max(0, room))
	if room >= WORN_FULL_LINES * WORN_LINE_H then
		Ui.cardWorn.Text = wornFull
	else
		Ui.cardWorn.Text = wornShort
	end
	if Ui.card.AbsoluteSize.Y > 0 and room < WORN_LINE_H then
		Ui.cardWorn.Visible = false
	end
end

local function cardButton(name: string, variant: string, text: string, icon: string?, price: string?)
	local b = ArcadeButton.new(Ui.card, {
		name = name,
		size = UDim2.fromOffset(100, BTN_H),
		variant = variant :: any,
		text = text,
		textPx = if name == "Equip" then 26 else 18,
		icon = icon,
		price = price,
	})
	b.button.ZIndex = 3 -- over the card face's band and rim
	return b
end

-- The compare card: a square purple item card (slate for worn gear) over the gear panel (phones:
-- over the grid) with the name, the rarity line, a big ▲/▼ box, Power, the stat lines and
-- Equip / Lock / Sell.
local function buildCard(body: Frame)
	-- The kit's measured CardFace (UI_STYLE §1.13): face gradient, soft stripes, darker sides,
	-- the bottom band and the light rim inside one Ink outline.
	local card = Widgets.frame(body, "Compare", UDim2.fromScale(1, 1), nil, Theme.White)
	Ui.card = card
	Ui.cardFace = CardFace.apply(card, "purple", "card")
	card.Size = UDim2.fromOffset(CARD_W, 300)
	card.ZIndex = 5
	card.Active = true -- taps on the card never fall through to the grid under it
	Ui.cardName = Widgets.label(card, "Name", "", 24, UDim2.new(1, -BACK_PX - 20, 0, 30), UDim2.fromOffset(10, 8), true)
	Ui.cardName.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardName.TextWrapped = false
	Ui.cardName.ZIndex = 3
	Widgets.fit(Ui.cardName, Ui.cardName.TextSize)
	Ui.cardRarity =
		Widgets.label(card, "Rarity", "", 18, UDim2.new(1, -BACK_PX - 20, 0, 22), UDim2.fromOffset(10, 40), false)
	Ui.cardRarity.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardRarity.TextWrapped = false
	Ui.cardRarity.ZIndex = 3
	Widgets.fit(Ui.cardRarity, Ui.cardRarity.TextSize)

	local deltaBox = inset(card, "DeltaBox")
	deltaBox.Size = UDim2.new(1, -20, 0, 50)
	deltaBox.Position = UDim2.fromOffset(10, 66)
	Ui.deltaBox = deltaBox
	Ui.cardDelta = Widgets.label(deltaBox, "Delta", "", 34, UDim2.fromScale(1, 1), nil, true)
	Ui.cardDelta.ZIndex = 3
	Ui.cardPower = Widgets.label(card, "Power", "", 20, UDim2.new(1, -20, 0, 24), UDim2.fromOffset(10, 120), true)
	Ui.cardPower.TextColor3 = Theme.Arcade.GoldText
	Ui.cardPower.ZIndex = 3

	local stats = inset(card, "StatsBox")
	stats.Position = UDim2.fromOffset(10, 148)
	stats.ClipsDescendants = true
	Ui.statsBox = stats
	Ui.cardStats = Widgets.label(stats, "Stats", "", 18, UDim2.new(1, -16, 0, 70), UDim2.fromOffset(8, 4), false)
	Ui.cardStats.TextYAlignment = Enum.TextYAlignment.Top
	Ui.cardStats.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardStats.AutomaticSize = Enum.AutomaticSize.Y
	Ui.cardStats.ZIndex = 3
	-- The Legendary power in orange (06 §8), under the stat lines.
	Ui.cardLegend = Widgets.label(stats, "Legendary", "", 16, UDim2.new(1, -16, 0, 40), UDim2.fromOffset(8, 56), false)
	Ui.cardLegend.TextColor3 = Theme.rarityColor(Protocol.Rarity.Legendary)
	Ui.cardLegend.TextYAlignment = Enum.TextYAlignment.Top
	Ui.cardLegend.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardLegend.ZIndex = 3
	Ui.cardLegend.Visible = false
	Ui.cardWorn = Widgets.label(stats, "Worn", "", 16, UDim2.new(1, -16, 0, 56), UDim2.fromOffset(8, 80), false)
	Ui.cardWorn.TextColor3 = Theme.Disabled
	Ui.cardWorn.TextYAlignment = Enum.TextYAlignment.Top
	Ui.cardWorn.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardWorn.TextTruncate = Enum.TextTruncate.AtEnd -- never clipped mid-line by the stats box
	Ui.cardWorn.ZIndex = 3

	-- Sizes and places come from placeButtons (one or two rows, by the card's height).
	Ui.equip = cardButton("Equip", "green", Text.get("equip"), nil, nil)
	Ui.equipHighlight = Widgets.frame(Ui.equip.button, "Highlight", UDim2.new(1, 8, 1, 8), UDim2.fromOffset(-4, -4))
	Ui.equipHighlight.ZIndex = 6
	Widgets.stroke(Ui.equipHighlight, 4, Theme.Arcade.Highlight)
	Ui.equipHighlight.Visible = false
	Ui.lock = cardButton("Lock", "grey", Text.get("lockItem"), "lock", nil)
	Ui.sell = cardButton("Sell", "blue", Text.get("sell"), nil, "0")

	-- The card covers the gear panel (or part of the grid on phones); this red square X puts it away.
	Ui.cardBack = CloseButton.new(card, { size = BACK_PX, name = "Back" }).toy
	Ui.cardBack.button.Position = UDim2.new(1, -BACK_PX - 6, 0, 6)
	Ui.cardBack.button.ZIndex = 6
	trove:Connect(Ui.cardBack.button.Activated, function()
		playSound("UIClick")
		selectItem(0, false)
	end)

	trove:Connect(Ui.equip.button.Activated, function()
		equipSelected()
	end)
	trove:Connect(Ui.lock.button.Activated, function()
		-- Lock works on worn gear too, so a favourite stays safe after you swap it out.
		local item = selectedItem()
		if item then
			toggleLockOf(item)
		end
	end)
	trove:Connect(Ui.sell.button.Activated, function()
		local item = selectedItem()
		if item == nil or selectedWorn or simpleMode() then
			return
		end
		if item.lk then
			playSound("UIInvalid")
			return
		end
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		local legendary = ItemInfo.legendary(item)
		if item.r >= ForgeConfig.ConfirmSellRarity then
			-- A Legendary asks with a real dialog that shows the power you would lose (03 §7).
			local id = item.id
			Ui.confirm.show({
				text = Text.f("sellConfirm", ItemInfo.name(item), Damage.formatShort(price)),
				yes = Text.get("sell"),
				no = Text.get("keep"),
				yesColor = Theme.Gold,
				detail = if legendary then legendary.text else nil,
				detailColor = Theme.rarityColor(Protocol.Rarity.Legendary),
			}, function()
				playSound("UIConfirm")
				fireIntent(Protocol.IntentAction.Sell, id)
			end)
			return
		end
		-- Confirm before selling Rare+ (05 §7): first tap asks, second sells.
		if item.r >= Protocol.Rarity.Rare and sellConfirmId ~= item.id then
			sellConfirmId = item.id
			refreshCard()
			return
		end
		sellConfirmId = 0
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.Sell, item.id)
	end)
	card.Visible = false
end

-- The Stash column (one page of 30 at a time) with its page tabs and a one-line how-to.
local function buildStash(body: Frame)
	local frame = Widgets.frame(body, "Stash", UDim2.fromOffset(100, 100))
	frame.Visible = false
	Ui.stashFrame = frame
	Ui.stashTitle = Widgets.label(frame, "Title", "", 22, UDim2.fromOffset(150, TOOL_H), UDim2.new(), true)
	Ui.stashTitle.TextXAlignment = Enum.TextXAlignment.Left
	Ui.stashTitle.TextWrapped = false
	Widgets.fit(Ui.stashTitle, 22)
	Ui.stashWell = Widgets.inset(frame, "StashWell", UDim2.fromOffset(100, 100))
	Ui.stashGrid = scrollGrid(Ui.stashWell, "Grid")
	newCells(Ui.stashGrid, stashCells, Items.StashTabSize, true)
	Ui.stashEmpty = Widgets.label(
		Ui.stashWell,
		"Empty",
		Text.get("stashEmpty"),
		20,
		UDim2.new(1, -20, 0, 40),
		UDim2.new(0, 10, 0.5, -20),
		false
	)
	Ui.stashEmpty.ZIndex = 5
	Ui.stashEmpty.Visible = false
	-- Room for every tab the profile can own (Items.MaxBoughtStashTabs); only real tabs are shown.
	Ui.pageTabs = {}
	for t = 1, MAX_STASH_TABS do
		local tab = ArcadeButton.new(frame, {
			name = "Tab" .. t,
			size = UDim2.fromOffset(PAGE_TAB_W, TOOL_H),
			variant = "grey",
			text = Text.f("stashTab", t),
			textPx = 20,
		})
		Ui.pageTabs[t] = tab
		trove:Connect(tab.button.Activated, function()
			playSound("UIClick")
			stashTab = t
			refreshAll()
		end)
	end
	Ui.stashHint = Widgets.label(body, "StashHint", "", 18, UDim2.new(1, 0, 0, HINT_H), UDim2.new(), false)
	Ui.stashHint.Visible = false
end

---------------------------------------------------------------------------------------------
-- Layout (all sizes in body points; UI/Menu sizes the window and calls layout on changes)

local function bodySize(): (number, number)
	local panel = Ui.menu.panel
	return panel.Size.X.Offset - 2 * WIN.pad, panel.Size.Y.Offset - Ui.menu.headerPx() - WIN.pad - WIN.bodyGap
end

-- The cell size that fits a `width` × `height` well, between the touch minimum and the desktop size.
local function fitCell(width: number, height: number): number
	local inner = 2 * WELL_EDGE + 2 * CELL_PAD
	local byW = math.floor((width - inner - SCROLL_BAR - (COLS - 1) * CELL_GAP) / COLS)
	local byH = math.floor((height - inner - (ROWS - 1) * CELL_GAP) / ROWS)
	return math.clamp(math.min(byW, byH), CELL_MIN, CELL_MAX)
end

-- Places a pooled grid inside its well (w × h); when the cells cannot all fit (short phones) the
-- grid scrolls.
local function placeGrid(grid: ScrollingFrame, list: { Cell }, cell: number, w: number, h: number)
	local gridW = COLS * cell + (COLS - 1) * CELL_GAP + 2 * CELL_PAD + SCROLL_BAR
	local gridH = ROWS * cell + (ROWS - 1) * CELL_GAP + 2 * CELL_PAD
	local innerW, innerH = w - 2 * WELL_EDGE, h - 2 * WELL_EDGE
	local width = math.min(innerW, gridW)
	grid.Position = UDim2.fromOffset(WELL_EDGE + math.floor((innerW - width) / 2), WELL_EDGE)
	grid.Size = UDim2.fromOffset(width, math.max(0, innerH))
	grid.CanvasSize = UDim2.fromOffset(0, gridH)
	for i, c in list do
		local col = (i - 1) % COLS
		local row = (i - 1) // COLS
		c.tile.button.Size = UDim2.fromOffset(cell, cell)
		c.tile.button.Position =
			UDim2.fromOffset(CELL_PAD + col * (cell + CELL_GAP), CELL_PAD + row * (cell + CELL_GAP))
	end
end

-- Equip / Lock / Sell along the card's bottom: two rows on a tall card (Lock + Sell, then the big
-- Equip), one row on a short one. Hidden buttons take no room. Returns the top of the buttons.
local function placeButtons(w: number, h: number): number
	local oneRow = h < ONE_ROW_BELOW
	local top, bottom = cardRows[1], cardRows[2]
	table.clear(top)
	table.clear(bottom)
	for _, b in { Ui.lock, Ui.sell } do
		if b.button.Visible then
			table.insert(if oneRow then bottom else top, b)
		end
	end
	if Ui.equip.button.Visible then
		table.insert(bottom, 1, Ui.equip)
	end
	local y = h - 10
	for r = 2, 1, -1 do
		local row = cardRows[r]
		if #row > 0 then
			y -= BTN_H
			local weights = 0
			for _, b in row do
				weights += if b == Ui.equip then 1.6 else 1
			end
			local x = 10
			local free = w - 20 - (#row - 1) * 8
			for _, b in row do
				local bw = math.floor(free * (if b == Ui.equip then 1.6 else 1) / weights)
				b.button.Size = UDim2.fromOffset(bw, BTN_H)
				b.button.Position = UDim2.fromOffset(x, y)
				x += bw + 8
			end
			y -= 8
		end
	end
	return y
end

-- PC and tablets: the card covers the gear panel (it compares against the worn gear), so the Bag
-- grid stays fully visible (UI_STYLE §6, backpack reference). Full-screen phone windows: the card
-- floats over the well, on the side away from the selected item; a well too narrow for two cards
-- gets the card over its whole width (the X puts it away).
local function placeCard()
	local r = wellRect
	if r.w <= 0 then
		return
	end
	local g = gearRect
	local w, h = r.w - 12, r.h - 12
	local x, y = r.x + 6, r.y + 6
	if not Ui.menu.isCompact() and g.w - 12 >= CARD_MIN_W then
		w = math.min(CARD_W, g.w - 12)
		h = g.h - 12
		x = g.x + math.floor((g.w - w) / 2)
		y = g.y + 6
	elseif r.w >= 2 * CARD_W then
		w = CARD_W
		local leftSide = selectedWorn
		if not selectedWorn then
			for i, cell in cells do
				local item = cell.item
				if item and item.id == selectedId then
					leftSide = (i - 1) % COLS >= COLS / 2
					break
				end
			end
		end
		x = if leftSide then r.x + 6 else r.x + r.w - CARD_W - 6
	end
	Ui.card.Position = UDim2.fromOffset(x, y)
	Ui.card.Size = UDim2.fromOffset(w, h)
	local boxH = placeButtons(w, h) - 148
	Ui.statsBox.Size = UDim2.new(1, -20, 0, math.max(0, boxH))
	statsRoom = boxH >= 40
end

local function layoutStash(width: number, height: number)
	local y0 = TOP_H + GAP
	local half = math.floor((width - GAP) / 2)
	stashHalf = half
	local wellY = y0 + TOOL_H + 4
	local wellH = height - wellY - HINT_H - 4
	local cell = fitCell(half, wellH)
	Ui.toolbar.Position = UDim2.fromOffset(0, y0)
	Ui.toolbar.Size = UDim2.fromOffset(half, TOOL_H)
	Ui.well.Position = UDim2.fromOffset(0, wellY)
	Ui.well.Size = UDim2.fromOffset(half, wellH)
	placeGrid(Ui.grid, cells, cell, half, wellH)
	Ui.stashFrame.Position = UDim2.fromOffset(width - half, y0)
	Ui.stashFrame.Size = UDim2.fromOffset(half, TOOL_H + 4 + wellH)
	Ui.stashWell.Position = UDim2.fromOffset(0, TOOL_H + 4)
	Ui.stashWell.Size = UDim2.fromOffset(half, wellH)
	placeGrid(Ui.stashGrid, stashCells, cell, half, wellH)
	Ui.stashHint.Position = UDim2.fromOffset(0, height - HINT_H)
	wellRect.w = 0
	gearRect.w = 0
end

local function layoutBag(width: number, height: number)
	local y0 = TOP_H + GAP
	local availH = height - y0
	-- Toolbar right of the tabs.
	local toolW = math.max(0, math.min(TOOL_W, width - (2 * TAB_W + A.tabs.gap) - GAP))
	Ui.toolbar.Position = UDim2.fromOffset(width - toolW, 0)
	Ui.toolbar.Size = UDim2.fromOffset(toolW, TOOL_H)

	-- Gear panel: the slot size follows the height, the hero column gives way on narrow screens.
	local s = math.clamp(math.floor((availH - 2 * GEAR_PAD - 2 * 8) / 3), SLOT_MIN, SLOT_MAX)
	local fixed = 2 * GEAR_PAD + 2 * s + 2 * SLOT_GAP
	local heroW = math.clamp(width - GAP - MIN_WELL_W - fixed, HERO_MIN, HERO_W)
	local gearW = fixed + heroW
	Ui.gear.Position = UDim2.fromOffset(0, y0)
	Ui.gear.Size = UDim2.fromOffset(gearW, availH)
	local step = math.floor((availH - 2 * GEAR_PAD - s) / 2)
	for _, view in slotViews do
		local x = if view.col == 1 then GEAR_PAD else gearW - GEAR_PAD - s
		view.tile.button.Size = UDim2.fromOffset(s, s)
		view.tile.button.Position = UDim2.fromOffset(x, GEAR_PAD + (view.row - 1) * step)
	end
	local mx = GEAR_PAD + s + SLOT_GAP
	local bestH = if equipBestShown() then BEST_H else 0
	Ui.equipBest.button.Size = UDim2.fromOffset(heroW, BTN_H)
	Ui.equipBest.button.Position = UDim2.fromOffset(mx, availH - GEAR_PAD - BTN_H)
	local plateY = availH - GEAR_PAD - bestH - PLATE_H
	Ui.plate.Size = UDim2.fromOffset(heroW, PLATE_H)
	Ui.plate.Position = UDim2.fromOffset(mx, plateY)
	local heroH = math.max(40, plateY - GEAR_PAD - 4)
	Ui.viewport.frame.Size = UDim2.fromOffset(heroW, heroH)
	Ui.viewport.frame.Position = UDim2.fromOffset(mx, GEAR_PAD)
	Ui.equipRing.Position = UDim2.fromOffset(mx + heroW / 2, GEAR_PAD + heroH / 2)

	-- The Bag well fills the rest.
	local wellX = gearW + GAP
	local wellW = width - wellX
	Ui.well.Position = UDim2.fromOffset(wellX, y0)
	Ui.well.Size = UDim2.fromOffset(wellW, availH)
	placeGrid(Ui.grid, cells, fitCell(wellW, availH), wellW, availH)
	wellRect.x, wellRect.y, wellRect.w, wellRect.h = wellX, y0, wellW, availH
	gearRect.x, gearRect.y, gearRect.w, gearRect.h = 0, y0, gearW, availH
	placeCard()
end

layout = function()
	local width, height = bodySize()
	if stashMode then
		layoutStash(width, height)
	else
		layoutBag(width, height)
	end
end

---------------------------------------------------------------------------------------------
-- Refresh

local function paintCell(cell: Cell, item: Item?)
	cell.item = item
	cell.tile.paint(item, true)
	cell.tile.setSelected(item ~= nil and item.id == selectedId and not selectedWorn)
end

local function refreshGear()
	local hero = ClientState.hero()
	for slot, view in slotViews do
		local unlocked = ClientState.isUnlocked("slot:" .. slot)
		local worn = hero and hero.gear[slot]
		if not unlocked then
			view.tile.placeholder("lock", Text.f("lvN", (Items.SlotUnlockLevel :: any)[slot] or 1), true)
		elseif worn then
			view.tile.paint(worn, false)
		else
			-- Empty but unlocked: grey frame, faded slot icon and the slot's name.
			view.tile.placeholder(Glyphs.slotKey(slot), Text.tr(slot), false)
		end
		view.tile.setSelected(selectedWorn and worn ~= nil and worn.id == selectedId)
	end
	-- Name plate: the hero's name, then Lv and (once equipping is taught, 05 §2) Power.
	local profile = ClientState.get()
	local heroId = if profile then profile.activeHero else Heroes.Starting
	local def = (Heroes :: any)[heroId]
	Ui.plateName.Text = if def and type(def.name) == "string" then Text.tr(def.name) else heroId
	local level = if hero then hero.level else ClientState.stats.level
	local info = Text.f("lvN", level)
	if ItemInfo.equipTaught() then
		info ..= "  ·  " .. Glyphs.ActionIcon.power .. " " .. Damage.formatShort(ClientState.stats.power)
	end
	Ui.plateInfo.Text = info
end

refreshCard = function()
	local item = selectedItem()
	if item == nil or stashMode then
		Ui.card.Visible = false
		return
	end
	Ui.card.Visible = true
	Ui.cardFace.setVariant(if selectedWorn then "slate" else "purple")
	local taught = ItemInfo.equipTaught()
	Ui.cardName.Text = ItemInfo.name(item)
	local rarityDef = Items.Rarities[item.r]
	Ui.cardRarity.Text = string.format(
		"%s %s · %s",
		Theme.RarityMarkerText[item.r] or "",
		if rarityDef then Text.tr(rarityDef.name) else "",
		Text.tr(ItemInfo.slot(item))
	)
	Ui.cardRarity.TextColor3 = Theme.rarityColor(item.r)

	local delta, sign = ItemInfo.compare(item)
	if selectedWorn then
		Ui.cardDelta.Text = Text.get("worn")
		Ui.cardDelta.TextColor3 = Theme.Text
	else
		local text, color = Theme.deltaText(delta)
		Ui.cardDelta.Text = text
		Ui.cardDelta.TextColor3 = color
	end

	local canEquip, why = ItemInfo.canEquip(item)
	Ui.equip.button.Visible = not selectedWorn
	if canEquip then
		Ui.equip.setVariant("green")
		Ui.equip.setText(Text.get("equip"))
		Ui.equip.setIcon(nil)
	else
		-- Still tappable: a tap wiggles and says why with the sound.
		Ui.equip.setVariant("grey")
		Ui.equip.setText(why or "")
		Ui.equip.setIcon("lock")
	end
	-- The glowing Equip on a clear upgrade is the whole lesson (05 §2): yellow frame + "!" badge.
	local clear = canEquip and sign > 0
	Ui.equip.badge.set(clear)
	Ui.equipHighlight.Visible = clear

	local full = not simpleMode() and not selectedWorn
	Ui.lock.button.Visible = not simpleMode()
	Ui.lock.setText(if item.lk then Text.get("unlockItem") else Text.get("lockItem"))
	Ui.lock.setIcon(if item.lk then "unlock" else "lock")
	Ui.sell.button.Visible = full
	if full then
		if sellConfirmId == item.id then
			Ui.sell.setText(Text.get("sure"))
			Ui.sell.setPrice(nil)
			Ui.sell.setVariant("red")
		else
			Ui.sell.setText(Text.get("sell"))
			Ui.sell.setPrice(Damage.formatShort(LootRoll.sellPrice(item.r, item.il, Items.SellPrice)))
			Ui.sell.setVariant(if item.lk then "grey" else "blue")
		end
	end
	-- Place the card (side, size, button rows) now that the visible buttons are known.
	placeCard()

	-- First equip: only the ▲ delta, no Power numbers or stat lines (05 §2 "1:00").
	Ui.cardPower.Visible = taught
	Ui.statsBox.Visible = taught and statsRoom
	Ui.cardStats.Visible = taught
	Ui.cardWorn.Visible = taught and not selectedWorn
	local legendary = ItemInfo.legendary(item)
	Ui.cardLegend.Visible = taught and legendary ~= nil
	Ui.cardLegend.Text = if legendary then Theme.RarityMarkerText[4] .. " " .. legendary.text else ""
	if taught then
		Ui.cardPower.Text = Glyphs.ActionIcon.power .. " " .. tostring(ItemInfo.power(item))
		Ui.cardStats.Text = table.concat(ItemInfo.statLines(item), "\n")
		local worn = ItemInfo.worn(item)
		if worn then
			wornFull = Text.f(
				"wornLine",
				ItemInfo.name(worn),
				Glyphs.ActionIcon.power,
				ItemInfo.power(worn),
				table.concat(ItemInfo.statLines(worn), " · ")
			)
			wornShort = Text.f("wornShort", ItemInfo.name(worn), Glyphs.ActionIcon.power, ItemInfo.power(worn))
		else
			wornFull = Text.get("wornEmpty")
			wornShort = wornFull
		end
		stackCardLines()
	end
end

local function refreshGrid()
	local profile = ClientState.get()
	table.clear(sorted)
	if profile then
		for _, item in profile.bag do
			table.insert(sorted, item)
		end
	end
	table.sort(sorted, ItemInfo.bagLess)
	for i, cell in cells do
		paintCell(cell, sorted[i])
	end
	Ui.emptyHint.Visible = #sorted == 0
end

local function stashHintText(): string
	local device = inputKind()
	if device == "Touch" then
		return Text.get(if simpleMode() then "hintTouchSimple" else "hintTouch")
	elseif device == "Gamepad" then
		return Text.get(if simpleMode() then "hintPadSimple" else "hintPad")
	end
	return Text.get(if simpleMode() then "hintMouseSimple" else "hintMouse")
end

local function refreshStash()
	local profile = ClientState.get()
	table.clear(stashSorted)
	if profile then
		for _, item in profile.stash do
			table.insert(stashSorted, item)
		end
	end
	table.sort(stashSorted, ItemInfo.bagLess)
	local tabs = stashTabCount()
	stashTab = math.clamp(stashTab, 1, tabs)
	local offset = (stashTab - 1) * Items.StashTabSize
	for i, cell in stashCells do
		paintCell(cell, stashSorted[offset + i])
	end
	-- Up to 7 page tabs share the row right of the title; they narrow (never below
	-- PAGE_TAB_MIN) and the title shrinks to what is left, so they never overlap.
	local shown = tabs > 1
	local room = math.max(0, stashHalf - 150)
	local tabW = math.clamp(math.floor(room / math.max(1, tabs)) - 6, PAGE_TAB_MIN, PAGE_TAB_W)
	for t, tab in Ui.pageTabs do
		tab.button.Visible = shown and t <= tabs
		-- Right-aligned, so the visible tabs never leave a hole for a tab you do not have.
		tab.button.Size = UDim2.fromOffset(tabW, TOOL_H)
		tab.button.Position = UDim2.new(1, -(tabs - t + 1) * (tabW + 6), 0, 0)
		tab.setVariant(if t == stashTab then "green" else "grey")
	end
	local tabsW = if shown then tabs * (tabW + 6) else 0
	Ui.stashTitle.Size = UDim2.fromOffset(math.max(60, stashHalf - tabsW - 4), TOOL_H)
	Ui.stashEmpty.Visible = #stashSorted == 0
	Ui.stashTitle.Text = Text.f("stashTitle", Glyphs.ActionIcon.stash, #stashSorted, stashCapacity())
	Ui.stashHint.Text = stashHintText()
end

-- Grey under the name plate. The first time it appears it glows once and the server records
-- equipBestSeen, so the glow never repeats. While a request runs it is disabled.
local function refreshEquipBest()
	local shown = equipBestShown()
	if shown ~= Ui.equipBest.button.Visible then
		Ui.equipBest.button.Visible = shown
		layout()
	end
	local profile = ClientState.get()
	if shown and profile and not (profile.tutorial :: any).equipBestSeen and stopBestGlow == nil then
		stopBestGlow = Widgets.glow(Ui.equipBest.toy.face)
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.EquipBestSeen)
	end
	if Ui.equipBest.isEnabled() == equipBestBusy then
		Ui.equipBest.setEnabled(not equipBestBusy)
	end
end

refreshAll = function()
	if not isOpenFlag then
		return -- open() refreshes everything
	end
	local profile = ClientState.get()
	Ui.menu.setStatus("gold", Damage.formatShort(if profile then profile.gold else 0))
	Ui.tabs.buttons.stash.button.Visible = stashAccess
	if stashMode then
		-- Stash mode: the row over the Bag grid shows how full the Bag is.
		Ui.countLabel.Text =
			Text.f("stashCount", Glyphs.ActionIcon.bag, if profile then #profile.bag else 0, Items.BagSize)
		Ui.countLabel.Visible = true
	else
		local stashCount = if profile then #profile.stash else 0
		Ui.countLabel.Text = Text.f("stashCount", Glyphs.ActionIcon.stash, stashCount, stashCapacity())
		Ui.countLabel.Visible = ClientState.isUnlocked("stash")
	end
	local junkShown = not simpleMode() and not stashMode
	Ui.sellJunk.button.Visible = junkShown
	Ui.countLabel.Size = if junkShown then UDim2.new(0.5, -8, 1, 0) else UDim2.fromScale(1, 1)
	Ui.countLabel.TextXAlignment = if stashMode then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
	if selectedId ~= 0 and selectedItem() == nil then
		selectedId, selectedWorn = 0, false
	end
	refreshGrid()
	Ui.gear.Visible = not stashMode
	if stashMode then
		refreshStash()
		Ui.card.Visible = false
		Ui.equipBest.button.Visible = false
		return
	end
	refreshGear()
	refreshCard()
	refreshEquipBest()
end

selectItem = function(id: number, worn: boolean)
	if id ~= sellConfirmId then
		sellConfirmId = 0
	end
	selectedId, selectedWorn = id, worn
	for _, cell in cells do
		local item = cell.item
		cell.tile.setSelected(item ~= nil and item.id == id and not worn)
	end
	local hero = ClientState.hero()
	for slot, view in slotViews do
		local wornItem = hero and hero.gear[slot]
		view.tile.setSelected(worn and wornItem ~= nil and wornItem.id == id)
	end
	refreshCard()
	refreshEquipBest()
end

-- Default selection on open: the best equippable upgrade (the new weapon on the first open).
-- Gamepad focus on open: the first cell that holds an item (empty cells are not Selectable), else
-- the Bag tab, else the X.
local function firstFocus(): GuiObject
	if cells[1] and cells[1].item then
		return cells[1].tile.button
	end
	if stashMode and stashCells[1] and stashCells[1].item then
		return stashCells[1].tile.button
	end
	local tab = Ui.tabs.buttons.bag
	if tab and tab.button.Visible then
		return tab.button
	end
	return Ui.menu.closeToy.button
end

local function pickDefault()
	local bestId, bestDelta = 0, 0
	local profile = ClientState.get()
	if profile then
		for _, item in profile.bag do
			local delta, sign = ItemInfo.compare(item)
			if sign > 0 and ItemInfo.canEquip(item) and delta > bestDelta then
				bestId, bestDelta = item.id, delta
			end
		end
	end
	if bestId == 0 and simpleMode() then
		return -- nothing to teach; leave the card closed
	end
	if bestId == 0 and #sorted > 0 then
		bestId = sorted[1].id
	end
	if bestId ~= 0 then
		selectItem(bestId, false)
	end
end

local function showHero()
	local profile = ClientState.get()
	local heroId = if profile then profile.activeHero else Heroes.Starting
	Ui.viewport.show(heroId, HeroViewport.skinFor(profile and profile.cosmetics, heroId))
end

-- Bag <-> Stash inside the open window (the tabs; the Stash only after opening at the station).
setStashMode = function(on: boolean)
	stashMode = on
	selectedId, selectedWorn, sellConfirmId = 0, false, 0
	stopGlows()
	Ui.stashFrame.Visible = on
	Ui.stashHint.Visible = on
	Ui.menu.setIcon(if on then "stash" else "bag")
	Ui.tabs.select(if on then "stash" else "bag")
	layout()
	refreshAll()
	if on then
		Ui.viewport.hide()
	else
		pickDefault()
		showHero()
	end
end

---------------------------------------------------------------------------------------------
-- Open-only work: idle spin and the gamepad Lock binding (UI/Menu owns close and the red edge)

local function startOpenWork()
	local openTrove = Ui.menu.openTrove
	openTrove:Connect(RunService.RenderStepped, function(dt: number)
		Ui.viewport.step(dt)
	end)
	-- Gamepad Lock (03 §6 "Y"): the focused cell, else the item on the compare card.
	ContextActionService:BindActionAtPriority(
		LOCK_ACTION,
		function(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
			if state ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Sink
			end
			local focused = GuiService.SelectedObject
			for _, list in { cells, stashCells } do
				for _, c in list do
					if c.tile.button == focused and c.item then
						toggleLockOf(c.item)
						return Enum.ContextActionResult.Sink
					end
				end
			end
			local item = selectedItem()
			if item then
				toggleLockOf(item)
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 10,
		Enum.KeyCode.ButtonY
	)
	openTrove:Add(function()
		ContextActionService:UnbindAction(LOCK_ACTION)
	end)
end

-- Runs once per close, whichever way the window closed (X, Esc / B, BagController.close).
local function finishClose()
	if not isOpenFlag then
		return
	end
	isOpenFlag = false
	Ui.viewport.hide()
	sellConfirmId = 0
	Ui.confirm.hide()
	stopGlows()
	Ui.equipBest.button.Visible = false
	stashAccess = false
	if stashMode then
		stashMode = false
		Ui.stashFrame.Visible = false
		Ui.stashHint.Visible = false
	end
	Ui.tabs.select("bag")
end

---------------------------------------------------------------------------------------------
-- Public API

function BagController.open()
	if isOpenFlag then
		return
	end
	if not ClientState.isUnlocked("bag") then
		return
	end
	isOpenFlag = true
	openCount += 1
	Ui.menu.setIcon(if stashMode then "stash" else "bag")
	Ui.tabs.select(if stashMode then "stash" else "bag")
	if not Ui.menu.open() then -- lays the window out through onLayout
		isOpenFlag = false
		return
	end
	refreshAll()
	if not stashMode then
		pickDefault()
		showHero()
	end
	startOpenWork()
	if inputKind() == "Gamepad" and not stashMode then
		GuiService.SelectedObject = if Ui.card.Visible and Ui.equip.button.Visible
			then Ui.equip.button
			else firstFocus()
	end
	fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.BagOpened)
	for _, fn in table.clone(openListeners) do
		task.spawn(fn)
	end
end

function BagController.close()
	if not isOpenFlag then
		return
	end
	Ui.menu.close()
	finishClose()
end

function BagController.toggle()
	if isOpenFlag then
		BagController.close()
	else
		BagController.open()
	end
end

function BagController.isOpen(): boolean
	return isOpenFlag
end

-- [v2] Hub Stash station: Bag + Stash side by side. First open = Simple Mode (05 §3.1): the
-- first Bag item glows and the one-line how-to says "tap to move".
function BagController.openStash()
	if not ClientState.isUnlocked("stash") then
		return
	end
	if isOpenFlag and not stashMode then
		BagController.close()
	end
	if isOpenFlag then
		return
	end
	stashMode = true
	stashAccess = true
	Ui.stashFrame.Visible = true
	Ui.stashHint.Visible = true
	BagController.open()
	if not isOpenFlag then
		stashMode = false
		stashAccess = false
		Ui.stashFrame.Visible = false
		Ui.stashHint.Visible = false
		return
	end
	local firstOpenId = Protocol.FirstOpen.Stash
	if not ClientState.firstOpenDone(firstOpenId) then
		local first = cells[1]
		if first.item then
			stopSimpleGlow = Widgets.glow(first.tile.ring)
		end
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. firstOpenId)
	end
	if inputKind() == "Gamepad" then
		GuiService.SelectedObject = firstFocus()
	end
end

function BagController.isStashOpen(): boolean
	return isOpenFlag and stashMode
end

function BagController.onOpened(fn: () -> ()): () -> ()
	table.insert(openListeners, fn)
	return function()
		local i = table.find(openListeners, fn)
		if i then
			table.remove(openListeners, i)
		end
	end
end

function BagController.getEquipButton(): GuiObject?
	if isOpenFlag and Ui.card.Visible and Ui.equip.button.Visible then
		return Ui.equip.button
	end
	return nil
end

-- Extension (contract gap): equip whatever the compare card shows (Equip button, double-tap).
function BagController.equipSelected()
	local item = selectedItem()
	if item == nil or selectedWorn then
		return
	end
	if not ItemInfo.canEquip(item) then
		playSound("UIInvalid")
		Widgets.wiggle(Ui.equip.button)
		return
	end
	firstEquipPending = not ItemInfo.equipTaught()
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Equip, item.id)
end

equipSelected = BagController.equipSelected

-- Sell junk (03 §6): every Bag item that is not an upgrade, not Rare+ and not locked, after one
-- confirm with the Gold total. The server recomputes the same list (Logic/Forge.junkTotal).
function BagController.sellJunk()
	if simpleMode() or not isOpenFlag then
		return
	end
	local profile = ClientState.get()
	if profile == nil then
		return
	end
	local ids, gold = Forge.junkTotal(profile.bag :: any, function(item: any): boolean
		return ItemInfo.isUpgrade(item)
	end, Items.SellPrice, ForgeConfig.JunkMaxRarity)
	if #ids == 0 then
		playSound("UIInvalid")
		toast(Text.get("noJunk"), "gold")
		return
	end
	Ui.confirm.show({
		text = Text.f("sellJunkConfirm", #ids, Damage.formatShort(gold)),
		yes = Text.get("sell"),
		no = Text.get("keep"),
		yesColor = Theme.Gold,
	}, function()
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.SellJunk, nil)
	end)
end

sellJunk = BagController.sellJunk

-- [v3] Equip Best (contract §6.9): one Request; the Equipped events that follow refresh the Bag.
function BagController.equipBest()
	if equipBestBusy or not equipBestShown() then
		playSound("UIInvalid")
		return
	end
	if stopBestGlow then
		stopBestGlow()
		stopBestGlow = nil
	end
	equipBestBusy = true
	refreshEquipBest()
	playSound("UIConfirm")
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.EquipBest, nil)
		end)
		equipBestBusy = false
		if isOpenFlag then
			refreshEquipBest()
		end
		if not ok or type(result) ~= "table" or not result.ok then
			local err = if ok and type(result) == "table" then result.err else nil
			playSound("UIInvalid")
			toast(Text.tr((UI.Errors :: any)[err] or UI.Toasts.teleportFail), "info")
			return
		end
		local data = result.data
		local count = if type(data) == "table" and type(data.itemIds) == "table" then #data.itemIds else 0
		if count > 0 then
			playSound("EquipBest")
			toast(Text.tr(UI.Toasts.equipBest), "equip")
		else
			toast(Text.tr(UI.Toasts.equipBestNone), "equip")
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

-- Ring of light around the hero (skipped with Reduced Motion).
local function playEquipRing()
	if Widgets.isReducedMotion() then
		return
	end
	local ring = Ui.equipRing
	ring.Visible = true
	ring.Size = UDim2.fromOffset(40, 40)
	Ui.ringStroke.Transparency = 0
	Widgets.tween(Ui.ringStroke, 0.5, { Transparency = 1 })
	local side = Ui.viewport.frame.Size.X.Offset
	Widgets.tween(ring, 0.5, { Size = UDim2.fromOffset(side, side) })
	task.delay(0.5, function()
		ring.Visible = false
	end)
end

local function onEquipped(ev: any)
	if not isOpenFlag then
		firstEquipPending = false
		return
	end
	-- Ring of light around the hero, then (first time) close after 1 s (05 §2).
	playEquipRing()
	local item = ev and ev.item
	if type(item) == "table" and item.id == selectedId then
		selectedId, selectedWorn = 0, false
	end
	local closing = firstEquipPending
	firstEquipPending = false
	if closing then
		local token = openCount
		task.delay(UI.Bag.closeAfterFirstEquip, function()
			-- Only the window that equipped: a close-and-reopen within the delay stays open.
			if token == openCount and isOpenFlag then
				BagController.close()
			end
		end)
	end
	refreshAll()
	if not closing and selectedId == 0 then
		pickDefault()
	end
end

function BagController.Init(reg: Types.Registry)
	registry = reg
	Ui.menu = Menu.new({
		name = "Bag",
		title = Text.get("bagTitle"),
		displayOrder = 12, -- every menu sits above the always-on HUD guis (HUD 5, Minimap 6, Quick Chat 8)
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "bag",
	}, trove)
	local body = Ui.menu.body
	buildTabs(body)
	buildToolbar(body)
	buildGear(body)
	buildGrid(body)
	buildCard(body)
	buildStash(body)
	Ui.confirm = ConfirmDialog.new(Ui.menu.canvas, trove)
	trove:Add(Ui.menu.onClosed(finishClose))
	trove:Add(Ui.menu.onLayout(function()
		layout()
		refreshAll()
	end))
end

function BagController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what ~= "health" then
			refreshAll()
		end
	end))
	trove:Add(Theme.onColorsChanged(function()
		refreshAll()
	end))
	trove:Add(StateEvents.on(E.Equipped, onEquipped))
	trove:Add(StateEvents.on(E.ItemLocked, function(ev)
		refreshAll()
		if isOpenFlag then
			playSound(if ev.locked then "UIConfirm" else "UIClick")
		end
	end))
	trove:Add(StateEvents.on(E.SoldJunk, function(ev)
		local gold = tonumber(ev.gold) or 0
		loot(string.format(Text.tr(UI.Toasts.soldJunk), gold), "gold")
		playSound("Coin")
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		BagController.close() -- a travel screen covers everything; never leave a menu behind it
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if isOpenFlag and not stashMode and (what == "hero" or what == "cosmetics" or what == "profile") then
			showHero()
		end
	end))
end

function BagController.Destroy()
	BagController.close()
	trove:Clean()
end

return BagController
