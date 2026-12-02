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
-- "Chunky Arcade" (docs/tech/UI_STYLE.md): the Bag is a UI/Menu window (blue banner, red square X,
-- Gold in the status line, full-screen on phones). Items are outlined rarity tiles (ItemInfo.tile),
-- the compare card is a purple striped card with a big ▲/▼ box, Equip is the green button, and
-- the Stash pages are green/grey tab buttons.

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
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local ArcadeButton = require(UIFolder.ArcadeButton)
local HeroViewport = require(UIFolder.HeroViewport)

type Item = Types.Item

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local A = UI.Arcade
local WIN = A.window
local GAP = 10
local TOOL_H = 56 -- row over the grid: Stash count and Sell junk (Bag count in the Stash)
local CELL_MAX = 60
local CELL_MIN = UI.TouchButtons.minHit
local CELL_GAP = 6
local CELL_PAD = 6 -- room inside the scrolling grid for outlines and the ▲/▼ chips
local SCROLL_BAR = 6
local ICON_PX = 28
local DOLL_W = 250
local CARD_W = 270
local SLOT = 56
local BEST_H = 62 -- Equip Best row under the hero
local PAGE_TAB_W = 52
local PAGE_TAB_MIN = 40
local HINT_H = 30
local BACK_PX = 48
local DOUBLE_TAP = 0.35 -- seconds
local LONG_PRESS = 0.5 -- seconds (touch Lock, 05 §5.1)
local LOCK_ACTION = "ShardfallBagLock"
local MAX_STASH_TABS = Items.StashBaseTabs + 1 + Items.MaxBoughtStashTabs -- base + free + bought
local GRID_W = UI.Bag.columns * CELL_MAX + (UI.Bag.columns - 1) * CELL_GAP + SCROLL_BAR + 2 * CELL_PAD
local MENU_W = 2 * WIN.pad + DOLL_W + GAP + GRID_W + GAP + CARD_W
local MENU_H = 560

-- Paper-doll layout (05 §5.1 wireframe), centers in doll-frame scale.
local DOLL_POS: { [string]: Vector2 } = {
	Helmet = Vector2.new(0.5, 0.1),
	Weapon = Vector2.new(0.15, 0.36),
	Charm = Vector2.new(0.85, 0.36),
	Gloves = Vector2.new(0.15, 0.66),
	Armor = Vector2.new(0.85, 0.66),
	Boots = Vector2.new(0.5, 0.86),
}

local BagController = {}

type Cell = {
	tile: ItemInfo.ItemTile,
	item: Item?,
	pressedAt: number,
}

type SlotView = {
	slot: string,
	tile: ItemInfo.ItemTile,
}

-- Every screen part lives in one table (keeps this big file far below Luau's local limit).
type UiRefs = {
	menu: Menu.Menu,
	confirm: ConfirmDialog.Dialog,
	toolbar: Frame,
	countLabel: TextLabel,
	sellJunk: ArcadeButton.ArcadeButton,
	doll: Frame,
	viewport: HeroViewport.View,
	equipRing: Frame,
	ringStroke: UIStroke,
	dollPower: TextLabel,
	equipBest: ArcadeButton.ArcadeButton,
	grid: ScrollingFrame,
	emptyHint: TextLabel,
	card: Frame,
	cardFill: UIGradient,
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
	stashGrid: ScrollingFrame,
	stashEmpty: TextLabel,
	stashHint: TextLabel,
	pageTabs: { ArcadeButton.ArcadeButton },
}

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
local compact = false -- the compare card covers the doll (narrow screens)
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

-- Forward declarations: build-time handlers call these before their definitions below.
local equipSelected: () -> ()
local sellJunk: () -> ()
local refreshAll: () -> ()
local refreshCard: () -> ()
local selectItem: (id: number, worn: boolean) -> ()
local layout: () -> ()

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

-- A striped Arcade surface: Ink outline, card corner, exact gradient and soft stripes.
local function surface(parent: Instance, name: string, pair: Theme.Pair, bright: boolean): (Frame, UIGradient)
	local f = Widgets.frame(parent, name, UDim2.fromScale(1, 1), nil, Theme.White)
	Widgets.cornerPx(f, A.corner.card)
	Widgets.outline(f)
	local g = Widgets.fill(f, pair)
	Widgets.stripes(f, if bright then A.stripeTransparencyBright else nil)
	return f, g
end

-- Dark inset box (stats, ▲/▼) so white text reads on the stripes.
local function inset(parent: Instance, name: string): Frame
	local f = Widgets.frame(parent, name, UDim2.fromScale(1, 1), nil, Theme.Arcade.Trough)
	f.BackgroundTransparency = 0.2
	f.ZIndex = 2
	Widgets.cornerPx(f, A.corner.chip)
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
		local cell: Cell = { tile = ItemInfo.tile(parent, "Cell" .. i, ICON_PX), item = nil, pressedAt = 0 }
		wireCell(cell, inStash)
		list[i] = cell
	end
end

-- Toolbar over the grid: where "Bag full → Stash" items went (Stash count) and Sell junk.
local function buildToolbar(body: Frame)
	Ui.toolbar = Widgets.frame(body, "Toolbar", UDim2.fromOffset(GRID_W, TOOL_H))
	Ui.countLabel = Widgets.label(Ui.toolbar, "Count", "", 20, UDim2.fromScale(0.5, 1), nil, true)
	Ui.countLabel.TextXAlignment = Enum.TextXAlignment.Left
	Ui.countLabel.TextWrapped = false
	Widgets.fit(Ui.countLabel, Ui.countLabel.TextSize)
	Ui.sellJunk = ArcadeButton.new(Ui.toolbar, {
		name = "SellJunk",
		size = UDim2.new(0.5, -4, 1, -4),
		position = UDim2.new(0.5, 4, 0, 0),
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

local function buildDoll(body: Frame)
	local doll = surface(body, "Doll", Theme.card("slate"), false)
	Ui.doll = doll
	Ui.viewport = HeroViewport.new(doll, UDim2.fromScale(0.5, 0.58), UDim2.fromScale(0.25, 0.19))
	Ui.viewport.frame.ZIndex = 2
	trove:Add(Ui.viewport.destroy)

	local ring = Widgets.frame(doll, "EquipRing", UDim2.fromOffset(60, 60))
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.48)
	ring.ZIndex = 4
	Widgets.corner(ring, 0.5)
	Ui.ringStroke = Widgets.stroke(ring, 6, Theme.Arcade.Highlight)
	ring.Visible = false
	Ui.equipRing = ring

	for _, slot in Items.Slots do
		local pos = DOLL_POS[slot]
		local tile = ItemInfo.tile(doll, slot, ICON_PX)
		tile.button.AnchorPoint = Vector2.new(0.5, 0.5)
		tile.button.Position = UDim2.fromScale(pos.X, pos.Y)
		tile.button.Size = UDim2.fromOffset(SLOT, SLOT)
		tile.button.ZIndex = 3
		slotViews[slot] = { slot = slot, tile = tile }
		trove:Connect(tile.button.Activated, function()
			local hero = ClientState.hero()
			local worn = hero and hero.gear[slot]
			if worn then
				playSound("UIClick")
				selectItem(worn.id, true)
			end
		end)
	end

	Ui.dollPower = Widgets.label(doll, "Power", "", 24, UDim2.new(1, 0, 0, 30), UDim2.new(0, 0, 1, -32), true)
	Ui.dollPower.TextColor3 = Theme.Arcade.GoldText
	Ui.dollPower.ZIndex = 3

	Ui.equipBest = ArcadeButton.new(body, {
		name = "EquipBest",
		size = UDim2.fromOffset(DOLL_W - 8, BEST_H - 6),
		variant = "green",
		text = Text.get("equipBest"),
		textPx = 22,
		icon = "equipBest",
	})
	Ui.equipBest.button.Visible = false
	trove:Connect(Ui.equipBest.button.Activated, function()
		BagController.equipBest()
	end)
end

local function buildGrid(body: Frame)
	Ui.grid = scrollGrid(body, "Grid")
	newCells(Ui.grid, cells, Items.BagSize, false)
	Ui.emptyHint = Widgets.label(
		Ui.grid,
		"Empty",
		Text.get("bagEmpty"),
		20,
		UDim2.new(1, 0, 0, 40),
		UDim2.fromScale(0, 0.4),
		false
	)
	Ui.emptyHint.ZIndex = 5
	Ui.emptyHint.Visible = false
end

-- Stats, the Legendary power and the "Worn:" line are stacked by their real text height inside
-- the stats box; a line that would overflow the box hides (the ▲ box already compares).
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
	Ui.cardWorn.Position = UDim2.fromOffset(8, y)
	if Ui.card.AbsoluteSize.Y > 0 and y + 18 > boxH then
		Ui.cardWorn.Visible = false
	end
end

-- The compare card: a RewardCard-style purple striped item card (slate for worn gear) with the
-- name, the rarity line, a big ▲/▼ box, Power, the stat lines and Lock / Sell / Equip.
local function buildCard(body: Frame)
	local card, fill = surface(body, "Compare", Theme.card("purple"), true)
	Ui.card = card
	Ui.cardFill = fill
	card.Size = UDim2.fromOffset(CARD_W, 300)
	card.ZIndex = 5
	Ui.cardName = Widgets.label(card, "Name", "", 24, UDim2.new(1, -BACK_PX - 20, 0, 30), UDim2.fromOffset(10, 8), true)
	Ui.cardName.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardName.TextWrapped = false
	Ui.cardName.ZIndex = 3
	Widgets.fit(Ui.cardName, Ui.cardName.TextSize)
	Ui.cardRarity = Widgets.label(card, "Rarity", "", 18, UDim2.new(1, -20, 0, 22), UDim2.fromOffset(10, 40), false)
	Ui.cardRarity.TextXAlignment = Enum.TextXAlignment.Left
	Ui.cardRarity.ZIndex = 3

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
	Ui.cardWorn.ZIndex = 3

	Ui.equip = ArcadeButton.new(card, {
		name = "Equip",
		size = UDim2.new(1, -20, 0, 60),
		position = UDim2.new(0, 10, 1, -66),
		variant = "green",
		text = Text.get("equip"),
		textPx = 28,
	})
	Ui.equipHighlight = Widgets.frame(Ui.equip.button, "Highlight", UDim2.new(1, 8, 1, 8), UDim2.fromOffset(-4, -4))
	Ui.equipHighlight.ZIndex = 6
	Widgets.cornerPx(Ui.equipHighlight, UI.Arcade.corner.button + 4)
	Widgets.stroke(Ui.equipHighlight, 4, Theme.Arcade.Highlight)
	Ui.equipHighlight.Visible = false
	Ui.lock = ArcadeButton.new(card, {
		name = "Lock",
		size = UDim2.new(0.5, -14, 0, 52),
		position = UDim2.new(0, 10, 1, -124),
		variant = "grey",
		text = Text.get("lockItem"),
		textPx = 18,
		icon = "lock",
	})
	Ui.sell = ArcadeButton.new(card, {
		name = "Sell",
		size = UDim2.new(0.5, -14, 0, 52),
		position = UDim2.new(0.5, 4, 1, -124),
		variant = "blue",
		text = Text.get("sell"),
		textPx = 18,
		price = "0",
	})

	-- Phones show the card over the doll; this button brings the doll back.
	Ui.cardBack = Widgets.toyButton(
		card,
		"Back",
		UDim2.fromOffset(BACK_PX, BACK_PX),
		UDim2.new(1, -BACK_PX - 6, 0, 6),
		Theme.Danger,
		"X",
		22
	)
	Ui.cardBack.setVariant("red")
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
	Ui.stashTitle = Widgets.label(frame, "Title", "", 20, UDim2.fromOffset(150, TOOL_H), UDim2.new(), true)
	Ui.stashTitle.TextXAlignment = Enum.TextXAlignment.Left
	Ui.stashTitle.TextWrapped = false
	Widgets.fit(Ui.stashTitle, 20)
	Ui.stashGrid = scrollGrid(frame, "Grid")
	newCells(Ui.stashGrid, stashCells, Items.StashTabSize, true)
	Ui.stashEmpty = Widgets.label(
		Ui.stashGrid,
		"Empty",
		Text.get("stashEmpty"),
		20,
		UDim2.new(1, 0, 0, 40),
		UDim2.fromScale(0, 0.4),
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
	return panel.Size.X.Offset - 2 * WIN.pad, panel.Size.Y.Offset - WIN.bannerPx - WIN.pad - WIN.bodyGap
end

-- The cell size that fits `width` × `height`, between the touch minimum and the desktop size.
local function fitCell(width: number, height: number): number
	local cols, rows = UI.Bag.columns, UI.Bag.rows
	local byW = math.floor((width - SCROLL_BAR - 2 * CELL_PAD - (cols - 1) * CELL_GAP) / cols)
	local byH = math.floor((height - 2 * CELL_PAD - (rows - 1) * CELL_GAP) / rows)
	return math.clamp(math.min(byW, byH), CELL_MIN, CELL_MAX)
end

-- Places a pooled grid; when the cells cannot all fit (short phones) the grid scrolls.
local function placeGrid(grid: ScrollingFrame, list: { Cell }, cell: number, x: number, y: number, w: number, h: number)
	local cols, rows = UI.Bag.columns, UI.Bag.rows
	local gridW = cols * cell + (cols - 1) * CELL_GAP + 2 * CELL_PAD + SCROLL_BAR
	local gridH = rows * cell + (rows - 1) * CELL_GAP + 2 * CELL_PAD
	local width = math.min(w, gridW)
	grid.Position = UDim2.fromOffset(x + math.floor((w - width) / 2), y)
	grid.Size = UDim2.fromOffset(width, math.min(h, gridH))
	grid.CanvasSize = UDim2.fromOffset(0, gridH)
	for i, c in list do
		local col = (i - 1) % cols
		local row = (i - 1) // cols
		c.tile.button.Size = UDim2.fromOffset(cell, cell)
		c.tile.button.Position =
			UDim2.fromOffset(CELL_PAD + col * (cell + CELL_GAP), CELL_PAD + row * (cell + CELL_GAP))
	end
end

-- Buttons sit at the card's bottom; the stats box takes what is left (hidden when too small).
local function layoutCard(height: number)
	local boxH = height - 148 - 132
	Ui.statsBox.Size = UDim2.new(1, -20, 0, math.max(0, boxH))
	statsRoom = boxH >= 40
	Ui.statsBox.Visible = statsRoom
end

local function layoutStash(width: number, height: number)
	compact = false
	local half = math.floor((width - 2 * GAP) / 2)
	stashHalf = half
	local gridH = height - TOOL_H - HINT_H - 8
	local cell = fitCell(half, gridH)
	Ui.toolbar.Position = UDim2.new()
	Ui.toolbar.Size = UDim2.fromOffset(half, TOOL_H)
	placeGrid(Ui.grid, cells, cell, 0, TOOL_H + 4, half, gridH)
	Ui.stashFrame.Position = UDim2.fromOffset(half + 2 * GAP, 0)
	Ui.stashFrame.Size = UDim2.fromOffset(half, height - HINT_H - 4)
	placeGrid(Ui.stashGrid, stashCells, cell, 0, TOOL_H + 4, half, gridH)
	Ui.stashHint.Position = UDim2.fromOffset(0, height - HINT_H)
end

local function layoutBag(width: number, height: number)
	local wide = width >= DOLL_W + GAP + GRID_W + GAP + CARD_W
	compact = not wide
	local leftW = if compact then math.max(DOLL_W, CARD_W) else DOLL_W
	-- The Equip Best row takes the bottom of the doll column only when it is shown.
	local bestH = if equipBestShown() then BEST_H else 0
	Ui.doll.Size = UDim2.fromOffset(leftW, height - bestH)
	Ui.doll.Position = UDim2.new()
	Ui.equipBest.button.Size = UDim2.fromOffset(leftW - 8, BEST_H - 6)
	Ui.equipBest.button.Position = UDim2.fromOffset(4, height - BEST_H + 4)
	local centerX = leftW + GAP
	local centerW = if compact then width - centerX else width - centerX - GAP - CARD_W
	Ui.toolbar.Position = UDim2.fromOffset(centerX, 0)
	Ui.toolbar.Size = UDim2.fromOffset(math.min(centerW, GRID_W), TOOL_H)
	local gridH = height - TOOL_H - 4
	placeGrid(Ui.grid, cells, fitCell(centerW, gridH), centerX, TOOL_H + 4, centerW, gridH)
	Ui.card.Size = UDim2.fromOffset(if compact then leftW else CARD_W, height)
	Ui.card.Position = if compact then UDim2.new() else UDim2.fromOffset(width - CARD_W, 0)
	layoutCard(height)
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

local function refreshDoll()
	local hero = ClientState.hero()
	for slot, view in slotViews do
		local unlocked = ClientState.isUnlocked("slot:" .. slot)
		local worn = hero and hero.gear[slot]
		if not unlocked then
			view.tile.placeholder("lock", Text.f("lvN", (Items.SlotUnlockLevel :: any)[slot] or 1), true)
		elseif worn then
			view.tile.paint(worn, false)
		else
			-- Empty but unlocked: a faded slot icon.
			view.tile.placeholder(Glyphs.SlotIcon[slot] or "?", nil, false)
		end
		view.tile.setSelected(selectedWorn and worn ~= nil and worn.id == selectedId)
	end
	Ui.dollPower.Visible = ItemInfo.equipTaught()
	Ui.dollPower.Text = Glyphs.ActionIcon.power .. " " .. tostring(ClientState.stats.power)
end

refreshCard = function()
	local item = selectedItem()
	if item == nil or stashMode then
		Ui.card.Visible = false
		Ui.doll.Visible = not stashMode
		return
	end
	Ui.card.Visible = true
	Ui.doll.Visible = not compact
	Ui.cardBack.button.Visible = compact
	Ui.cardFill.Color = Theme.sequence(Theme.card(if selectedWorn then "slate" else "purple"))
	local taught = ItemInfo.equipTaught()
	Ui.cardName.Text = ItemInfo.name(item)
	local rarityDef = Items.Rarities[item.r]
	Ui.cardRarity.Text = string.format(
		"%s %s · %s",
		Theme.RarityMarkerText[item.r] or "",
		if rarityDef then rarityDef.name else "",
		ItemInfo.slot(item)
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
			Ui.cardWorn.Text = Text.f(
				"wornLine",
				ItemInfo.name(worn),
				Glyphs.ActionIcon.power,
				ItemInfo.power(worn),
				table.concat(ItemInfo.statLines(worn), " · ")
			)
		else
			Ui.cardWorn.Text = Text.get("wornEmpty")
		end
		stackCardLines()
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

-- Shown on the doll column (hidden while the compact card covers it). The first time it appears it
-- glows once and the server records equipBestSeen, so the glow never repeats.
local function refreshEquipBest()
	local shown = equipBestShown() and Ui.doll.Visible
	if shown ~= Ui.equipBest.button.Visible then
		Ui.equipBest.button.Visible = shown
		layout()
	end
	local profile = ClientState.get()
	if shown and profile and not (profile.tutorial :: any).equipBestSeen and stopBestGlow == nil then
		stopBestGlow = Widgets.glow(Ui.equipBest.toy.face)
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.EquipBestSeen)
	end
	Ui.equipBest.setVariant(if equipBestBusy then "grey" else "green")
end

refreshAll = function()
	if not isOpenFlag then
		return -- open() refreshes everything
	end
	local profile = ClientState.get()
	Ui.menu.setStatus(nil, Glyphs.ActionIcon.gold .. " " .. Damage.formatShort(if profile then profile.gold else 0))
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
	Ui.sellJunk.button.Visible = not simpleMode() and not stashMode
	if selectedId ~= 0 and selectedItem() == nil then
		selectedId, selectedWorn = 0, false
	end
	refreshGrid()
	if stashMode then
		refreshStash()
		Ui.doll.Visible = false
		Ui.card.Visible = false
		Ui.equipBest.button.Visible = false
		return
	end
	refreshDoll()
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
	if stashMode then
		stashMode = false
		Ui.stashFrame.Visible = false
		Ui.stashHint.Visible = false
	end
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
			else cells[1].tile.button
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
	Ui.stashFrame.Visible = true
	Ui.stashHint.Visible = true
	BagController.open()
	if not isOpenFlag then
		stashMode = false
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
		GuiService.SelectedObject = if cells[1].item then cells[1].tile.button else stashCells[1].tile.button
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
	Widgets.tween(ring, 0.5, { Size = UDim2.fromOffset(DOLL_W * 0.9, DOLL_W * 0.9) })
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
	buildToolbar(body)
	buildDoll(body)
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
		toast(string.format(Text.tr(UI.Toasts.soldJunk), gold), "gold")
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
