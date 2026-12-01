--!strict
-- The Forge station (03 §7, 05 §3.1; ARCHITECTURE §6.15): one big **Upgrade** button with its fixed
-- Gold price (UpgradeCostPerItemLevel × item level, "Free!" for the account's first one), and Sell.
-- Left: every item you own (worn gear of the active hero first, then the Bag, then the Stash).
-- Right: a compare-style card with the next level's numbers (Logic/Forge.upgradedLines) and the
-- ⚡ Power change. An item can rise up to the hero's level; past that the button says "Level up to
-- upgrade this more." First open = Simple Mode: the weakest worn item is selected and Upgrade
-- glows, then "firstOpen:forge" is acked. Item level itself is never shown (05 §6).
-- [v3] Hidden while LiveConfig kills "forge" (toast "Back soon!"); every word comes from UI/Text.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Items = require(Shared.Config.Items)
local ForgeConfig = require(Shared.Config.Forge)
local UI = require(Shared.Config.UI)
local Progression = require(Shared.Config.Progression)
local Forge = require(Shared.Logic.Forge)
local LootRoll = require(Shared.Logic.LootRoll)
local Damage = require(Shared.Logic.Damage)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local ItemInfo = require(UIFolder.ItemInfo)
local Menu = require(UIFolder.Menu)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local Text = require(UIFolder.Text)

type Item = Types.Item

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local LIST_W = 360
local ROW_H = 52
local CARD_TEXT_H = 240 -- the card's scrolling text (name .. stats)
local CARD_BOTTOM = 154 -- note + Upgrade + Sell under it
local SHORT_PANEL_H = 420 -- panels shorter than this use the one-row button layout
local HEADER_ROW_H = 28
local GAP = 12
local BUSY_TIMEOUT = 3 -- seconds to wait for ItemUpgraded before the button works again

local ForgeController = {}

type Row = {
	button: TextButton,
	face: Frame,
	stroke: UIStroke,
	marker: TextLabel,
	icon: TextLabel,
	name: TextLabel,
	power: TextLabel,
	lock: TextLabel,
	tile: ((Color3?) -> ())?, -- small rarity tile behind the icon (image skin only)
	itemId: number,
}

type Entry = { item: Item, where: string } -- where: "worn" | "bag" | "stash"

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local confirm: ConfirmDialog.Dialog
local list: ScrollingFrame
local headers: { [string]: TextLabel } = {}
local rows: { Row } = {}
local entries: { Entry } = {}
local card: Frame
local goldLabel: TextLabel
local cardScroll: ScrollingFrame
local cardName: TextLabel
local cardInfo: TextLabel
local cardLegend: TextLabel
local cardPower: TextLabel
local cardStats: TextLabel
local cardNote: TextLabel
local upgradeToy: Widgets.ToyButton
local sellToy: Widgets.ToyButton
local emptyLabel: TextLabel

local selectedId = 0
local busyUntil = 0
local stopSimpleGlow: (() -> ())? = nil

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

local function toast(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.toast then
		HUD.toast(text, icon)
	end
end

local function fireIntent(action: number, arg: any)
	Remotes.wait().Intent:FireServer(action, arg)
end

-- Ladder level of an unlock id (for "Unlocks at level N!").
local function unlockLevel(id: string): number
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return step.level
		end
	end
	return 1
end

local function heroLevel(): number
	local hero = ClientState.hero()
	return if hero then hero.level else ClientState.stats.level
end

local function freeNext(): boolean
	local profile = ClientState.get()
	return ForgeConfig.FirstUpgradeFree and profile ~= nil and profile.tutorial.freeUpgradeUsed ~= true
end

local function gold(): number
	local profile = ClientState.get()
	return if profile then profile.gold else 0
end

local function costOf(item: Item): number
	return Forge.upgradeCost(item.il, ForgeConfig.UpgradeCostPerItemLevel, freeNext())
end

local function findEntry(id: number): Entry?
	for _, e in entries do
		if e.item.id == id then
			return e
		end
	end
	return nil
end

local function stopGlow()
	if stopSimpleGlow then
		stopSimpleGlow()
		stopSimpleGlow = nil
	end
end

-- Worn gear (slot order), then the Bag and the Stash, each in the usual sort (03 §6).
local function collect()
	table.clear(entries)
	local profile = ClientState.get()
	if profile == nil then
		return
	end
	local hero = ClientState.hero()
	if hero then
		for _, slot in Items.Slots do
			local worn = hero.gear[slot]
			if worn then
				table.insert(entries, { item = worn, where = "worn" })
			end
		end
	end
	for _, where in { "bag", "stash" } do
		local source = if where == "bag" then profile.bag else profile.stash
		local sorted = table.clone(source)
		table.sort(sorted, ItemInfo.bagLess)
		for _, item in sorted do
			table.insert(entries, { item = item, where = where })
		end
	end
end

---------------------------------------------------------------------------------------------
-- Build

local selectItem: (id: number) -> () -- forward declaration

local function newRow(): Row
	local button = Instance.new("TextButton")
	button.Name = "Row"
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Size = UDim2.new(1, -10, 0, ROW_H)
	button.Selectable = true
	local face = Widgets.frame(button, "Face", UDim2.new(1, 0, 1, -4), nil, Theme.Panel)
	Widgets.corner(face, 0.2)
	local stroke = Widgets.stroke(face, 2)
	local marker = Widgets.label(face, "Marker", "", 14, UDim2.fromOffset(30, 16), UDim2.fromOffset(4, 2), true)
	marker.TextXAlignment = Enum.TextXAlignment.Left
	-- the item sits on a small rarity tile, like the Bag grid
	local tileFrame = Widgets.frame(face, "IconTile", UDim2.fromOffset(ROW_H - 12, ROW_H - 12), UDim2.fromOffset(6, 4))
	Widgets.corner(tileFrame, 0.2)
	local tile = Widgets.tileSkin(tileFrame)
	tileFrame.Visible = tile ~= nil
	local icon = Widgets.label(face, "Icon", "", 24, UDim2.fromOffset(40, ROW_H - 4), UDim2.fromOffset(6, 0), true)
	icon.ZIndex = 3
	local name = Widgets.label(face, "Name", "", 18, UDim2.new(1, -150, 1, 0), UDim2.fromOffset(48, 0), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.TextWrapped = false
	local power = Widgets.label(face, "Power", "", 18, UDim2.fromOffset(80, ROW_H - 4), UDim2.new(1, -100, 0, 0), true)
	power.TextColor3 = Theme.Gold
	power.TextXAlignment = Enum.TextXAlignment.Right
	local lock =
		Widgets.label(face, "Lock", Glyphs.ActionIcon.lock, 14, UDim2.fromOffset(20, 20), UDim2.new(1, -20, 0, 0), true)
	lock.Visible = false
	Widgets.setIcon(lock, "lock")
	local row: Row = {
		button = button,
		face = face,
		stroke = stroke,
		marker = marker,
		icon = icon,
		name = name,
		power = power,
		lock = lock,
		tile = tile,
		itemId = 0,
	}
	trove:Connect(button.Activated, function()
		if row.itemId ~= 0 then
			playSound("UIClick")
			selectItem(row.itemId)
		end
	end)
	trove:Connect(button.SelectionGained, function()
		stroke.Color = Theme.Cyan
		stroke.Thickness = 4
	end)
	trove:Connect(button.SelectionLost, function()
		stroke.Thickness = 2
		stroke.Color = if row.itemId == selectedId then Theme.Cyan else Theme.Ink
	end)
	return row
end

local function buildList()
	list = Instance.new("ScrollingFrame")
	list.Name = "Items"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 6
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.Size = UDim2.new(0, LIST_W, 1, 0)
	list.Parent = menu.body
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 2)
	layout.Parent = list
	for _, key in { "worn", "bag", "stash" } do
		local text = if key == "worn" then "WORN" elseif key == "bag" then "BAG" else "STASH"
		local h = Widgets.label(list, "Header_" .. key, text, 18, UDim2.new(1, -10, 0, HEADER_ROW_H), nil, true)
		h.TextXAlignment = Enum.TextXAlignment.Left
		h.TextColor3 = Theme.Cyan
		headers[key] = h
	end
	emptyLabel = Widgets.label(list, "Empty", Text.get("forgeEmpty"), 18, UDim2.new(1, -10, 0, 40), nil, false)
	emptyLabel.Visible = false
end

local function buildCard()
	card = Widgets.panel(menu.body, "Card", UDim2.new(1, -(LIST_W + GAP), 1, 0), UDim2.fromOffset(LIST_W + GAP, 0))
	card.BackgroundColor3 = Theme.Parchment
	card.BackgroundTransparency = 0
	-- The item text scrolls above the buttons: short phone cards (~200 pt) cannot fit it all.
	cardScroll = Instance.new("ScrollingFrame")
	cardScroll.Name = "Scroll"
	cardScroll.BackgroundTransparency = 1
	cardScroll.BorderSizePixel = 0
	cardScroll.ScrollBarThickness = 6
	cardScroll.ScrollBarImageColor3 = Theme.Ink
	cardScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	cardScroll.CanvasSize = UDim2.fromOffset(0, CARD_TEXT_H)
	cardScroll.Size = UDim2.new(1, 0, 1, -CARD_BOTTOM)
	cardScroll.Parent = card
	local y = 10
	cardName = Widgets.label(cardScroll, "Name", "", 26, UDim2.new(1, -20, 0, 32), UDim2.fromOffset(10, y), true)
	y += 32
	cardInfo = Widgets.label(cardScroll, "Info", "", 17, UDim2.new(1, -20, 0, 22), UDim2.fromOffset(10, y), false)
	cardInfo.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(cardInfo)
	y += 24
	cardLegend =
		Widgets.label(cardScroll, "Legendary", "", 17, UDim2.new(1, -20, 0, 40), UDim2.fromOffset(10, y), false)
	cardLegend.TextColor3 = Theme.rarityColor(Protocol.Rarity.Legendary)
	cardLegend.TextYAlignment = Enum.TextYAlignment.Top
	y += 40
	cardPower = Widgets.label(cardScroll, "Power", "", 30, UDim2.new(1, -20, 0, 40), UDim2.fromOffset(10, y), true)
	cardPower.TextColor3 = Theme.Gold
	y += 42
	cardStats = Widgets.label(cardScroll, "Stats", "", 19, UDim2.new(1, -20, 0, 84), UDim2.fromOffset(10, y), false)
	cardStats.TextColor3 = Theme.TextOnParchment
	cardStats.TextYAlignment = Enum.TextYAlignment.Top
	cardStats.TextXAlignment = Enum.TextXAlignment.Left
	cardStats.RichText = true
	Widgets.noStroke(cardStats)
	cardNote = Widgets.label(card, "Note", "", 18, UDim2.new(1, -20, 0, 26), UDim2.new(0, 10, 1, -150), false)
	cardNote.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(cardNote)

	upgradeToy = Widgets.toyButton(
		card,
		"Upgrade",
		UDim2.new(1, -20, 0, 72),
		UDim2.new(0, 10, 1, -126),
		Theme.Better,
		"Upgrade",
		28,
		nil,
		true
	)
	sellToy = Widgets.toyButton(
		card,
		"Sell",
		UDim2.fromOffset(170, 40),
		UDim2.new(1, -180, 1, -46),
		Theme.Gold,
		"Sell",
		18,
		nil,
		true
	)
	sellToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(sellToy.label)
	confirm = ConfirmDialog.new(menu.canvas, trove)
end

---------------------------------------------------------------------------------------------
-- Refresh

local function paintRow(row: Row, item: Item)
	row.itemId = item.id
	local color = Theme.rarityColor(item.r)
	row.face.BackgroundColor3 = Theme.darken(color, 0.55)
	if row.tile then
		row.tile(color)
	end
	row.marker.Text = Theme.RarityMarkerText[item.r] or ""
	row.marker.TextColor3 = color
	Widgets.setIcon(row.icon, Glyphs.slotKey(ItemInfo.slot(item)), 0.8)
	row.name.Text = ItemInfo.name(item)
	row.name.TextColor3 = color
	IconText.set(row.power, "power", tostring(ItemInfo.power(item)))
	row.lock.Visible = item.lk == true
	local selected = item.id == selectedId
	row.stroke.Color = if selected then Theme.Cyan else Theme.Ink
	row.stroke.Thickness = if selected then 4 else 2
end

local function refreshList()
	collect()
	local order = 0
	local used = 0
	local counts: { [string]: number } = { worn = 0, bag = 0, stash = 0 }
	for _, where in { "worn", "bag", "stash" } do
		order += 1
		headers[where].LayoutOrder = order
		for _, e in entries do
			if e.where == where then
				used += 1
				local row = rows[used]
				if row == nil then
					row = newRow()
					rows[used] = row
				end
				order += 1
				row.button.LayoutOrder = order
				row.button.Parent = list
				row.button.Visible = true
				paintRow(row, e.item)
				counts[where] += 1
			end
		end
		headers[where].Visible = counts[where] > 0
	end
	for i = used + 1, #rows do
		rows[i].itemId = 0
		rows[i].button.Visible = false
	end
	emptyLabel.Visible = used == 0
	emptyLabel.LayoutOrder = order + 1
end

-- "+38 → +43 Damage" per line: the next level's numbers in green (05 §5.1 compare style).
local function statPreview(item: Item, nextLines: { { number } }): string
	local out: { string } = {}
	for i, line in item.s do
		local def = Items.Stats[line[1]]
		local after = nextLines[i]
		if def then
			local now = string.format(def.format, line[2])
			if after and after[2] ~= line[2] then
				local better = string.format(def.format, after[2])
				-- Only the number changes; show it once with an arrow.
				local num = string.match(better, "[%+%-]?%d+")
				table.insert(out, string.format('%s  <font color="#3BE37A">→ %s</font>', now, num or better))
			else
				table.insert(out, now)
			end
		end
	end
	return table.concat(out, "\n")
end

local function refreshCard()
	local entry = findEntry(selectedId)
	local profile = ClientState.get()
	IconText.set(goldLabel, "gold", Damage.formatShort(gold()))
	if entry == nil or profile == nil then
		card.Visible = false
		return
	end
	card.Visible = true
	local item = entry.item
	local color = Theme.rarityColor(item.r)
	cardName.Text = ItemInfo.name(item)
	cardName.TextColor3 = color
	local rarityDef = Items.Rarities[item.r]
	local whereText = if entry.where == "worn" then "Worn" elseif entry.where == "bag" then "Bag" else "Stash"
	cardInfo.Text = string.format(
		"%s %s · %s · %s",
		Theme.RarityMarkerText[item.r] or "",
		if rarityDef then rarityDef.name else "",
		ItemInfo.slot(item),
		whereText
	)
	local legendary = ItemInfo.legendary(item)
	cardLegend.Visible = legendary ~= nil
	cardLegend.Text = if legendary then Theme.RarityMarkerText[4] .. " " .. legendary.text else ""

	local canRise = Forge.canUpgrade(item.il, heroLevel())
	local powerNow = ItemInfo.power(item)
	if canRise then
		local nextLines = Forge.upgradedLines(item.s, item.il, Items.StatPerItemLevel)
		local powerNext = ItemInfo.powerWith(item, nextLines, item.il + 1)
		IconText.set(cardPower, "power", string.format("%d  →  %d", powerNow, powerNext))
		cardStats.Text = statPreview(item, nextLines)
	else
		IconText.set(cardPower, "power", tostring(powerNow))
		cardStats.Text = table.concat(ItemInfo.statLines(item), "\n")
	end

	-- The one button (03 §7): price always on it; Free! for the first; disabled at the cap.
	local cost = costOf(item)
	local free = cost == 0
	local inHub = ClientState.inHub()
	local busy = os.clock() < busyUntil
	if not canRise then
		IconText.clear(upgradeToy.label, Text.get("upgrade"))
		upgradeToy.setColor(Theme.Disabled)
		cardNote.Text = Text.tr(UI.Toasts.maxItemLevel)
	elseif free then
		IconText.clear(upgradeToy.label, Text.get("upgradeFree"))
		upgradeToy.setColor(Theme.Better)
		cardNote.Text = Text.tr(UI.Toasts.freeUpgrade)
	else
		IconText.set(upgradeToy.label, "gold", Text.f("upgradeCost", Damage.formatShort(cost)))
		upgradeToy.setColor(if gold() >= cost then Theme.Better else Theme.Disabled)
		cardNote.Text = if gold() >= cost then "" else Text.tr(UI.Toasts.notEnoughGold)
	end
	if not inHub then
		cardNote.Text = Text.tr(UI.Toasts.hubOnly)
	end
	upgradeToy.button.Active = canRise and not busy

	local canSell = entry.where ~= "worn" and ClientState.isUnlocked("sell")
	sellToy.button.Visible = canSell
	if canSell then
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		sellToy.setText(Text.f("sellFor", Damage.formatShort(price)))
		sellToy.setColor(if item.lk then Theme.Disabled else Theme.Gold)
	end
end

selectItem = function(id: number)
	selectedId = id
	for _, row in rows do
		if row.itemId ~= 0 then
			local selected = row.itemId == id
			row.stroke.Color = if selected then Theme.Cyan else Theme.Ink
			row.stroke.Thickness = if selected then 4 else 2
		end
	end
	refreshCard()
end

local function refreshAll()
	if not menu.isOpen() then
		return
	end
	refreshList()
	if selectedId ~= 0 and findEntry(selectedId) == nil then
		selectedId = 0
	end
	if selectedId == 0 and entries[1] then
		selectedId = entries[1].item.id
	end
	selectItem(selectedId)
end

-- Simple Mode (03 §7): the weakest worn item that can still rise, else the weakest worn item.
local function weakestWorn(): number
	local bestId, bestPower = 0, math.huge
	local fallbackId, fallbackPower = 0, math.huge
	for _, e in entries do
		if e.where == "worn" then
			local p = ItemInfo.power(e.item)
			if p < fallbackPower then
				fallbackId, fallbackPower = e.item.id, p
			end
			if Forge.canUpgrade(e.item.il, heroLevel()) and p < bestPower then
				bestId, bestPower = e.item.id, p
			end
		end
	end
	return if bestId ~= 0 then bestId else fallbackId
end

---------------------------------------------------------------------------------------------
-- Actions

local function upgrade()
	local entry = findEntry(selectedId)
	if entry == nil or os.clock() < busyUntil then
		return
	end
	local item = entry.item
	if not Forge.canUpgrade(item.il, heroLevel()) then
		playSound("UIInvalid")
		toast(UI.Toasts.maxItemLevel, "info")
		return
	end
	if not ClientState.inHub() then
		playSound("UIInvalid")
		toast(UI.Toasts.hubOnly, "info")
		return
	end
	local cost = costOf(item)
	if gold() < cost then
		playSound("UIInvalid")
		Widgets.wiggle(upgradeToy.button)
		toast(UI.Toasts.notEnoughGold, "gold")
		return
	end
	stopGlow()
	busyUntil = os.clock() + BUSY_TIMEOUT
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Upgrade, item.id)
	task.delay(BUSY_TIMEOUT, function()
		if busyUntil ~= 0 and os.clock() >= busyUntil then
			busyUntil = 0
			refreshCard()
		end
	end)
end

local function sell()
	local entry = findEntry(selectedId)
	if entry == nil or entry.where == "worn" or not ClientState.isUnlocked("sell") then
		return
	end
	local item = entry.item
	if item.lk then
		playSound("UIInvalid")
		toast(Text.get("lockedNeverSold"), "lock")
		return
	end
	local id = item.id
	local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
	local function doSell()
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.Sell, id)
	end
	if item.r < Protocol.Rarity.Rare then
		doSell()
		return
	end
	-- Rare+ always asks (05 §7); a Legendary shows the power you would lose (ConfirmSellRarity).
	local legendary = if item.r >= ForgeConfig.ConfirmSellRarity then ItemInfo.legendary(item) else nil
	confirm.show({
		text = Text.f("sellConfirm", ItemInfo.name(item), Damage.formatShort(price)),
		yes = Text.get("sell"),
		no = Text.get("keep"),
		yesColor = Theme.Gold,
		detail = if legendary then legendary.text else nil,
		detailColor = Theme.rarityColor(Protocol.Rarity.Legendary),
	}, doSell)
end

---------------------------------------------------------------------------------------------
-- Public API

function ForgeController.open()
	if menu.isOpen() then
		return
	end
	if not ClientState.isUnlocked("forge") then
		toast(string.format(Text.tr(UI.Toasts.slotLocked), unlockLevel("forge")), "lock")
		return
	end
	if ClientState.isKilled("forge") then
		toast(UI.Errors.featureOff, "info")
		return
	end
	local Bag = controller("BagController")
	if Bag and Bag.isOpen and Bag.isOpen() and Bag.close then
		Bag.close()
	end
	if not menu.open() then
		return
	end
	busyUntil = 0
	refreshList()
	local firstOpenId = Protocol.FirstOpen.Forge
	local simple = not ClientState.firstOpenDone(firstOpenId)
	local preferred = if simple then weakestWorn() else 0
	if preferred == 0 and findEntry(selectedId) == nil then
		preferred = weakestWorn()
	end
	if preferred ~= 0 then
		selectedId = preferred
	end
	refreshAll()
	if simple then
		stopGlow()
		stopSimpleGlow = Widgets.glow(upgradeToy.face)
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. firstOpenId)
	end
	menu.openTrove:Add(function()
		stopGlow()
		confirm.hide()
	end)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = upgradeToy.button
	end
end

function ForgeController.close()
	menu.close()
end

function ForgeController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ForgeController.Init(reg: Types.Registry)
	registry = reg
	menu = Menu.new({
		name = "Forge",
		title = Text.get("forgeTitle"),
		icon = "forge",
		displayOrder = 12,
		width = 900,
		height = 520,
		controller = controller,
	}, trove)
	goldLabel = Widgets.label(menu.panel, "Gold", "", 24, UDim2.fromOffset(200, 60), UDim2.new(0.5, -100, 0, 0), true)
	goldLabel.TextColor3 = Theme.Gold
	buildList()
	buildCard()
	trove:Connect(upgradeToy.button.Activated, upgrade)
	trove:Connect(sellToy.button.Activated, sell)
	trove:Add(menu.onLayout(function(compact: boolean)
		-- Phones: a narrower list keeps the card (and its big button) readable.
		local listW = if compact then math.floor(menu.panel.Size.X.Offset * 0.4) else LIST_W
		list.Size = UDim2.new(0, listW, 1, 0)
		card.Size = UDim2.new(1, -(listW + GAP), 1, 0)
		card.Position = UDim2.fromOffset(listW + GAP, 0)
		-- Short screens (landscape phones): Upgrade and Sell share one smaller row at the bottom.
		local short = menu.panel.Size.Y.Offset < SHORT_PANEL_H
		if short then
			upgradeToy.button.Size = UDim2.new(0.6, -14, 0, 52)
			upgradeToy.button.Position = UDim2.new(0, 10, 1, -60)
			sellToy.button.Size = UDim2.new(0.4, -6, 0, 52)
			sellToy.button.Position = UDim2.new(0.6, -2, 1, -60)
			cardNote.Position = UDim2.new(0, 10, 1, -88)
			cardScroll.Size = UDim2.new(1, 0, 1, -92)
		else
			upgradeToy.button.Size = UDim2.new(1, -20, 0, 72)
			upgradeToy.button.Position = UDim2.new(0, 10, 1, -126)
			sellToy.button.Size = UDim2.fromOffset(170, 40)
			sellToy.button.Position = UDim2.new(1, -180, 1, -46)
			cardNote.Position = UDim2.new(0, 10, 1, -150)
			cardScroll.Size = UDim2.new(1, 0, 1, -CARD_BOTTOM)
		end
	end))
end

function ForgeController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.ItemUpgraded, function(ev)
		busyUntil = 0
		if not menu.isOpen() then
			return
		end
		playSound("ForgeUpgrade")
		refreshAll()
		if type(ev.item) == "table" and ev.item.id == selectedId then
			Widgets.pop(card, 0.08)
			Widgets.pop(cardPower, 0.3)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if
			what == "gold"
			or what == "bag"
			or what == "stash"
			or what == "gear"
			or what == "hero"
			or what == "tutorial"
			or what == "level"
			or what == "room"
			or what == "profile"
		then
			refreshAll()
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
end

function ForgeController.Destroy()
	menu.close()
	trove:Clean()
end

return ForgeController
