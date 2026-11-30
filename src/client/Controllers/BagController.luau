--!strict
-- The Bag (05 §5.1, 03 §6; ARCHITECTURE §6.7): 6 gear slots around a hero ViewportFrame, the
-- 30-cell pooled grid (always sorted), and a compare card with ▲/▼. Simple Mode (until "sellJunk"
-- unlocks at L9) shows only Equip and ✕. Power numbers stay hidden until the first equip is
-- taught, so the very first card reads just "▲ +40". All actions are Intents; the server decides.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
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
local Damage = require(Shared.Logic.Damage)
local LootRoll = require(Shared.Logic.LootRoll)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)

type Item = Types.Item

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local PAD = 14
local HEADER = 56
local GAP = 10
local CELL = { touch = 48, desktop = 60 }
local CELL_GAP = { touch = 6, desktop = 8 }
local DOLL_W = 250
local CARD_W = 270
local SLOT = 54
local DOUBLE_TAP = 0.35 -- seconds
local LONG_PRESS = 0.5 -- seconds (touch Lock, 05 §5.1)
local ENEMY_CHECK = 0.25 -- seconds between "enemy near" checks while open
local SPIN_SPEED = 0.4 -- rad/s idle turn of the hero in the viewport
local CLOSE_ACTION = "ShardfallBagClose"

-- Paper-doll layout (05 §5.1 wireframe), centers in doll-frame scale.
local DOLL_POS: { [string]: Vector2 } = {
	Helmet = Vector2.new(0.5, 0.09),
	Weapon = Vector2.new(0.14, 0.36),
	Charm = Vector2.new(0.86, 0.36),
	Gloves = Vector2.new(0.14, 0.66),
	Armor = Vector2.new(0.86, 0.66),
	Boots = Vector2.new(0.5, 0.86),
}

local BagController = {}

type Cell = {
	button: TextButton,
	face: Frame,
	stroke: UIStroke,
	icon: TextLabel,
	marker: TextLabel,
	badge: TextLabel,
	lockIcon: TextLabel,
	item: Item?,
	pressedAt: number,
}

type SlotView = {
	slot: string,
	button: TextButton,
	face: Frame,
	icon: TextLabel,
	marker: TextLabel,
	lockText: TextLabel,
}

local registry: Types.Registry
local trove = Trove.new()
local openTrove = trove:Extend()
local localPlayer = Players.LocalPlayer

local gui: ScreenGui
local canvas: Frame
local panel: Frame
local panelStroke: UIStroke
local goldLabel: TextLabel
local sellJunkToy: Widgets.ToyButton
local closeToy: Widgets.ToyButton
local doll: Frame
local viewport: ViewportFrame
local viewportCamera: Camera
local equipRing: Frame
local dollPower: TextLabel
local gridFrame: Frame
local card: Frame
local cardName: TextLabel
local cardRarity: TextLabel
local cardDelta: TextLabel
local cardStats: TextLabel
local cardPower: TextLabel
local cardWorn: TextLabel
local equipToy: Widgets.ToyButton
local lockToy: Widgets.ToyButton
local sellToy: Widgets.ToyButton
local cardBack: Widgets.ToyButton
local emptyHint: TextLabel

local cells: { Cell } = {}
local slotViews: { [string]: SlotView } = {}
local sorted: { Item } = {}
local openListeners: { () -> () } = {}

local isOpenFlag = false
local compact = false
local selectedId = 0
local selectedWorn = false
local lastTapId, lastTapAt = 0, 0
local firstEquipPending = false
local sellConfirmId = 0
local heroModel: Model? = nil

-- Forward declarations: build-time handlers call these before their definitions below.
local closeBag: () -> ()
local equipSelected: () -> ()
local sellJunk: () -> ()
local heroModelId = ""
local spinAngle = 0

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

local function noStroke(l: TextLabel)
	local st = l:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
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

local function selectedItem(): Item?
	if selectedId == 0 then
		return nil
	end
	if selectedWorn then
		return ClientState.findItem(selectedId)
	end
	return findBagItem(selectedId)
end

---------------------------------------------------------------------------------------------
-- Hero viewport (renders only while open: the model is parented only then)

local function templateFor(heroId: string): Model?
	local folder = ReplicatedStorage:FindFirstChild("HeroModels")
	if folder == nil then
		return nil
	end
	local def = (Heroes :: any)[heroId]
	local found = folder:FindFirstChild(heroId) or (def and folder:FindFirstChild(def.name))
	return if found and found:IsA("Model") then found else nil
end

local function mountHero()
	local profile = ClientState.get()
	local heroId = if profile then profile.activeHero else Heroes.Starting
	if heroModel == nil or heroModelId ~= heroId then
		if heroModel then
			heroModel:Destroy()
			heroModel = nil
		end
		local template = templateFor(heroId)
		if template == nil then
			return
		end
		local clone = template:Clone()
		for _, d in clone:GetDescendants() do
			if d:IsA("Script") or d:IsA("LocalScript") then
				d:Destroy()
			end
		end
		heroModel = clone
		heroModelId = heroId
	end
	local model = heroModel :: Model
	local _, size = model:GetBoundingBox()
	model:PivotTo(CFrame.new(0, size.Y / 2, 0))
	model.Parent = viewport
	local dist = math.max(size.Y, size.X) * 1.6 + 2
	viewportCamera.CFrame = CFrame.lookAt(Vector3.new(0, size.Y * 0.55, -dist), Vector3.new(0, size.Y * 0.5, 0))
end

local function unmountHero()
	if heroModel then
		heroModel.Parent = nil
	end
end

---------------------------------------------------------------------------------------------
-- Build

local function newCell(index: number): Cell
	local button = Instance.new("TextButton")
	button.Name = "Cell" .. index
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Selectable = true
	local face = Widgets.frame(button, "Face", UDim2.fromScale(1, 1), nil, Theme.Panel)
	Widgets.corner(face, 0.2)
	local stroke = Widgets.stroke(face, 2)
	local icon = Widgets.label(face, "Icon", "", 26, UDim2.fromScale(1, 1), nil, true)
	icon.ZIndex = 3
	local marker = Widgets.label(face, "Marker", "", 14, UDim2.fromOffset(30, 16), UDim2.fromOffset(3, 1), true)
	marker.TextXAlignment = Enum.TextXAlignment.Left
	marker.ZIndex = 4
	local badge = Widgets.label(face, "Badge", "", 16, UDim2.fromOffset(22, 20), UDim2.new(1, -22, 1, -20), true)
	badge.ZIndex = 4
	local lockIcon =
		Widgets.label(face, "Lock", Glyphs.ActionIcon.lock, 12, UDim2.fromOffset(18, 18), UDim2.new(1, -18, 0, 0), true)
	lockIcon.ZIndex = 4
	lockIcon.Visible = false
	button.SelectionGained:Connect(function()
		stroke.Color = Theme.Cyan
		stroke.Thickness = 4
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Ink
		stroke.Thickness = 2
	end)
	return {
		button = button,
		face = face,
		stroke = stroke,
		icon = icon,
		marker = marker,
		badge = badge,
		lockIcon = lockIcon,
		item = nil,
		pressedAt = 0,
	}
end

local refreshAll: () -> ()
local selectItem: (id: number, worn: boolean) -> ()

local function onCellActivated(cell: Cell)
	local item = cell.item
	if item == nil then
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
		return -- Simple Mode: Equip and ✕ only
	end
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Lock, item.id)
end

local function wireCell(cell: Cell)
	trove:Connect(cell.button.Activated, function()
		onCellActivated(cell)
	end)
	trove:Connect(cell.button.MouseButton2Click, function()
		if cell.item then
			toggleLockOf(cell.item)
		end
	end)
	trove:Connect(cell.button.InputBegan, function(input: InputObject)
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
	trove:Connect(cell.button.InputEnded, function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then
			cell.pressedAt = 0
		end
	end)
end

local function buildHeader()
	local title =
		Widgets.label(panel, "Title", "BAG", 30, UDim2.fromOffset(160, HEADER), UDim2.fromOffset(PAD, 0), true)
	title.TextXAlignment = Enum.TextXAlignment.Left
	goldLabel = Widgets.label(panel, "Gold", "", 24, UDim2.fromOffset(200, HEADER), UDim2.new(0.5, -100, 0, 0), true)
	goldLabel.TextColor3 = Theme.Gold
	closeToy = Widgets.toyButton(
		panel,
		"Close",
		UDim2.fromOffset(UI.MenuCloseButton, UI.MenuCloseButton - 8),
		UDim2.new(1, -PAD - UI.MenuCloseButton, 0, 4),
		Theme.Danger,
		"✕",
		28
	)
	trove:Connect(closeToy.button.Activated, function()
		playSound("UIClick")
		closeBag()
	end)
	sellJunkToy = Widgets.toyButton(
		panel,
		"SellJunk",
		UDim2.fromOffset(130, 44),
		UDim2.new(1, -PAD - UI.MenuCloseButton - 140, 0, 6),
		Theme.Gold,
		"Sell junk",
		18
	)
	sellJunkToy.label.TextColor3 = Theme.Ink
	noStroke(sellJunkToy.label)
	trove:Connect(sellJunkToy.button.Activated, function()
		playSound("UIClick")
		sellJunk()
	end)
end

local function buildDoll()
	doll = Widgets.frame(panel, "Doll", UDim2.fromOffset(DOLL_W, 300))
	viewport = Instance.new("ViewportFrame")
	viewport.Name = "Hero"
	viewport.BackgroundTransparency = 1
	viewport.AnchorPoint = Vector2.new(0.5, 0.5)
	viewport.Position = UDim2.fromScale(0.5, 0.48)
	viewport.Size = UDim2.fromScale(0.5, 0.58)
	viewport.Ambient = Color3.fromRGB(200, 200, 210)
	viewport.LightColor = Color3.fromRGB(255, 244, 230)
	viewport.Parent = doll
	viewportCamera = Instance.new("Camera")
	viewportCamera.FieldOfView = 40
	viewportCamera.Parent = viewport
	viewport.CurrentCamera = viewportCamera

	equipRing = Widgets.frame(doll, "EquipRing", UDim2.fromOffset(60, 60), nil, nil)
	equipRing.AnchorPoint = Vector2.new(0.5, 0.5)
	equipRing.Position = UDim2.fromScale(0.5, 0.48)
	Widgets.corner(equipRing, 0.5)
	local ringStroke = Widgets.stroke(equipRing, 6, Theme.Cyan)
	ringStroke.Name = "Ring"
	equipRing.Visible = false

	for _, slot in Items.Slots do
		local pos = DOLL_POS[slot]
		local button = Instance.new("TextButton")
		button.Name = slot
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundTransparency = 1
		button.AnchorPoint = Vector2.new(0.5, 0.5)
		button.Position = UDim2.fromScale(pos.X, pos.Y)
		button.Size = UDim2.fromOffset(SLOT, SLOT)
		button.Parent = doll
		local face = Widgets.frame(button, "Face", UDim2.fromScale(1, 1), nil, Theme.Panel)
		Widgets.corner(face, 0.2)
		Widgets.stroke(face, 2)
		local icon = Widgets.label(face, "Icon", Glyphs.SlotIcon[slot] or "?", 26, UDim2.fromScale(1, 1), nil, true)
		icon.ZIndex = 3
		local marker = Widgets.label(face, "Marker", "", 12, UDim2.fromOffset(30, 14), UDim2.fromOffset(3, 1), true)
		marker.TextXAlignment = Enum.TextXAlignment.Left
		marker.ZIndex = 4
		local lockText = Widgets.label(face, "Locked", "", 14, UDim2.new(1, 0, 0, 18), UDim2.new(0, 0, 1, -18), true)
		lockText.ZIndex = 4
		local view: SlotView =
			{ slot = slot, button = button, face = face, icon = icon, marker = marker, lockText = lockText }
		slotViews[slot] = view
		trove:Connect(button.Activated, function()
			local hero = ClientState.hero()
			local worn = hero and hero.gear[slot]
			if worn then
				playSound("UIClick")
				selectItem(worn.id, true)
			end
		end)
	end

	dollPower = Widgets.label(doll, "Power", "", 24, UDim2.new(1, 0, 0, 30), UDim2.new(0, 0, 1, -30), true)
	dollPower.TextColor3 = Theme.Gold
end

local function buildGrid()
	gridFrame = Widgets.frame(panel, "Grid", UDim2.fromOffset(100, 100))
	for i = 1, Items.BagSize do
		local cell = newCell(i)
		cell.button.Parent = gridFrame
		wireCell(cell)
		cells[i] = cell
	end
	emptyHint = Widgets.label(
		gridFrame,
		"Empty",
		"Your Bag is empty.",
		20,
		UDim2.new(1, 0, 0, 40),
		UDim2.fromScale(0, 0.4),
		false
	)
	emptyHint.Visible = false
end

local function buildCard()
	card = Widgets.panel(panel, "Compare", UDim2.fromOffset(CARD_W, 300))
	card.BackgroundColor3 = Theme.Parchment
	card.BackgroundTransparency = 0
	local y = 8
	cardName = Widgets.label(card, "Name", "", 22, UDim2.new(1, -64, 0, 28), UDim2.fromOffset(8, y), true)
	y += 28
	cardRarity = Widgets.label(card, "Rarity", "", 16, UDim2.new(1, -16, 0, 20), UDim2.fromOffset(8, y), false)
	cardRarity.TextColor3 = Theme.TextOnParchment
	noStroke(cardRarity)
	y += 20
	cardDelta = Widgets.label(card, "Delta", "", 34, UDim2.new(1, -16, 0, 42), UDim2.fromOffset(8, y), true)
	y += 42
	cardPower = Widgets.label(card, "Power", "", 18, UDim2.new(1, -16, 0, 22), UDim2.fromOffset(8, y), true)
	cardPower.TextColor3 = Theme.TextOnParchment
	noStroke(cardPower)
	y += 22
	cardStats = Widgets.label(card, "Stats", "", 18, UDim2.new(1, -16, 0, 70), UDim2.fromOffset(8, y), false)
	cardStats.TextColor3 = Theme.TextOnParchment
	cardStats.TextYAlignment = Enum.TextYAlignment.Top
	noStroke(cardStats)
	y += 70
	cardWorn = Widgets.label(card, "Worn", "", 16, UDim2.new(1, -16, 0, 56), UDim2.fromOffset(8, y), false)
	cardWorn.TextColor3 = Theme.Disabled
	cardWorn.TextYAlignment = Enum.TextYAlignment.Top
	noStroke(cardWorn)

	equipToy =
		Widgets.toyButton(card, "Equip", UDim2.new(1, -16, 0, 56), UDim2.new(0, 8, 1, -66), Theme.Better, "Equip", 28)
	lockToy = Widgets.toyButton(
		card,
		"Lock",
		UDim2.new(0.5, -12, 0, 40),
		UDim2.new(0, 8, 1, -112),
		Theme.Parchment,
		"Lock 🔒",
		16
	)
	lockToy.label.TextColor3 = Theme.Ink
	noStroke(lockToy.label)
	sellToy =
		Widgets.toyButton(card, "Sell", UDim2.new(0.5, -12, 0, 40), UDim2.new(0.5, 4, 1, -112), Theme.Gold, "Sell", 16)
	sellToy.label.TextColor3 = Theme.Ink
	noStroke(sellToy.label)

	-- Phones show the card over the doll; this button brings the doll back.
	cardBack =
		Widgets.toyButton(card, "Back", UDim2.fromOffset(44, 40), UDim2.new(1, -52, 0, 6), Theme.Disabled, "✕", 20)
	trove:Connect(cardBack.button.Activated, function()
		playSound("UIClick")
		selectItem(0, false)
	end)

	trove:Connect(equipToy.button.Activated, function()
		equipSelected()
	end)
	trove:Connect(lockToy.button.Activated, function()
		local item = selectedItem()
		if item and not selectedWorn then
			toggleLockOf(item)
		end
	end)
	trove:Connect(sellToy.button.Activated, function()
		local item = selectedItem()
		if item == nil or selectedWorn or simpleMode() then
			return
		end
		if item.lk then
			playSound("UIInvalid")
			return
		end
		-- Confirm before selling Rare+ (05 §7): first tap asks, second sells.
		if item.r >= Protocol.Rarity.Rare and sellConfirmId ~= item.id then
			sellConfirmId = item.id
			sellToy.setText("Sure?")
			return
		end
		sellConfirmId = 0
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.Sell, item.id)
	end)
	card.Visible = false
end

-- Sizes everything for the current device and screen (phones: compare card over the doll).
local function layout()
	local touch = inputKind() == "Touch"
	local cell = if touch then CELL.touch else CELL.desktop
	local gap = if touch then CELL_GAP.touch else CELL_GAP.desktop
	local cols, rows = UI.Bag.columns, UI.Bag.rows
	local gridW = cols * cell + (cols - 1) * gap
	local gridH = rows * cell + (rows - 1) * gap
	local bodyH = math.max(gridH, 300)
	local available = canvas.AbsoluteSize.X / Scale.get()
	local wide = PAD + DOLL_W + GAP + gridW + GAP + CARD_W + PAD
	compact = wide > available - 2 * PAD
	local width = if compact then PAD + math.max(DOLL_W, CARD_W) + GAP + gridW + PAD else wide
	local height = HEADER + bodyH + PAD
	panel.Size = UDim2.fromOffset(width, height)
	panel.Position = UDim2.new(0.5, -width / 2, 0.5, -height / 2)

	local leftW = if compact then math.max(DOLL_W, CARD_W) else DOLL_W
	doll.Size = UDim2.fromOffset(leftW, bodyH)
	doll.Position = UDim2.fromOffset(PAD, HEADER)
	gridFrame.Size = UDim2.fromOffset(gridW, gridH)
	gridFrame.Position = UDim2.fromOffset(PAD + leftW + GAP, HEADER + (bodyH - gridH) / 2)
	for i, c in cells do
		local col = (i - 1) % cols
		local row = (i - 1) // cols
		c.button.Size = UDim2.fromOffset(cell, cell)
		c.button.Position = UDim2.fromOffset(col * (cell + gap), row * (cell + gap))
	end
	card.Size = UDim2.fromOffset(if compact then leftW else CARD_W, bodyH)
	card.Position = if compact then doll.Position else UDim2.fromOffset(PAD + leftW + GAP + gridW + GAP, HEADER)
end

---------------------------------------------------------------------------------------------
-- Refresh

local function paintCell(cell: Cell, item: Item?)
	cell.item = item
	if item == nil then
		cell.face.BackgroundColor3 = Theme.Panel
		cell.face.BackgroundTransparency = 0.5
		cell.icon.Text = ""
		cell.marker.Text = ""
		cell.badge.Text = ""
		cell.lockIcon.Visible = false
		cell.button.Selectable = false
		cell.stroke.Color = Theme.Ink
		return
	end
	local color = Theme.rarityColor(item.r)
	cell.face.BackgroundColor3 = Theme.darken(color, 0.15)
	cell.face.BackgroundTransparency = 0
	cell.icon.Text = Glyphs.SlotIcon[ItemInfo.slot(item)] or "?"
	cell.marker.Text = Theme.RarityMarkerText[item.r] or ""
	cell.marker.TextColor3 = Theme.White
	local _, sign = ItemInfo.compare(item)
	if sign > 0 and ItemInfo.canEquip(item) then
		cell.badge.Text = "▲"
		cell.badge.TextColor3 = Theme.Better
	elseif sign < 0 then
		cell.badge.Text = "▼"
		cell.badge.TextColor3 = Theme.Worse
	else
		cell.badge.Text = ""
	end
	cell.lockIcon.Visible = item.lk == true
	cell.button.Selectable = true
	local selected = item.id == selectedId and not selectedWorn
	cell.stroke.Color = if selected then Theme.Cyan else Theme.Ink
	cell.stroke.Thickness = if selected then 4 else 2
end

local function refreshDoll()
	local hero = ClientState.hero()
	for slot, view in slotViews do
		local unlocked = ClientState.isUnlocked("slot:" .. slot)
		local worn = hero and hero.gear[slot]
		view.icon.TextTransparency = 0
		view.lockText.Text = ""
		view.marker.Text = ""
		if not unlocked then
			view.face.BackgroundColor3 = Theme.Disabled
			view.icon.Text = Glyphs.ActionIcon.lock
			view.lockText.Text = string.format("Lv %d", (Items.SlotUnlockLevel :: any)[slot] or 1)
		elseif worn then
			view.face.BackgroundColor3 = Theme.darken(Theme.rarityColor(worn.r), 0.15)
			view.icon.Text = Glyphs.SlotIcon[slot] or "?"
			view.marker.Text = Theme.RarityMarkerText[worn.r] or ""
		else
			-- Empty but unlocked: a faded slot icon.
			view.face.BackgroundColor3 = Theme.Panel
			view.icon.Text = Glyphs.SlotIcon[slot] or "?"
			view.icon.TextTransparency = 0.5
		end
	end
	local taught = ItemInfo.equipTaught()
	dollPower.Visible = taught
	dollPower.Text = Glyphs.ActionIcon.power .. " " .. tostring(ClientState.stats.power)
end

local function refreshCard()
	local item = selectedItem()
	if item == nil then
		card.Visible = false
		doll.Visible = true
		return
	end
	card.Visible = true
	doll.Visible = not compact
	cardBack.button.Visible = compact
	local taught = ItemInfo.equipTaught()
	cardName.Text = ItemInfo.name(item)
	cardName.TextColor3 = Theme.rarityColor(item.r)
	local rarityDef = Items.Rarities[item.r]
	cardRarity.Text = string.format(
		"%s %s · %s",
		Theme.RarityMarkerText[item.r] or "",
		if rarityDef then rarityDef.name else "",
		ItemInfo.slot(item)
	)

	local delta, sign = ItemInfo.compare(item)
	if selectedWorn then
		cardDelta.Text = "Worn"
		cardDelta.TextColor3 = Theme.Cyan
	else
		local text, color = Theme.deltaText(delta)
		cardDelta.Text = text
		cardDelta.TextColor3 = color
	end

	-- First equip: only the ▲ delta, no Power numbers or stat lines (05 §2 "1:00").
	cardPower.Visible = taught
	cardStats.Visible = taught
	cardWorn.Visible = taught and not selectedWorn
	if taught then
		cardPower.Text = Glyphs.ActionIcon.power .. " " .. tostring(ItemInfo.power(item))
		cardStats.Text = table.concat(ItemInfo.statLines(item), "\n")
		local worn = ItemInfo.worn(item)
		if worn then
			cardWorn.Text = string.format(
				"Worn: %s  %s %d\n%s",
				ItemInfo.name(worn),
				Glyphs.ActionIcon.power,
				ItemInfo.power(worn),
				table.concat(ItemInfo.statLines(worn), " · ")
			)
		else
			cardWorn.Text = "Worn: empty slot"
		end
	end

	local canEquip, why = ItemInfo.canEquip(item)
	equipToy.button.Visible = not selectedWorn
	if canEquip then
		equipToy.setColor(Theme.Better)
		equipToy.setText("Equip")
	else
		equipToy.setColor(Theme.Disabled)
		equipToy.setText(Glyphs.ActionIcon.lock .. " " .. (why or ""))
	end
	-- The glowing Equip on a clear upgrade is the whole lesson (05 §2).
	equipToy.stroke.Color = if canEquip and sign > 0 then Theme.Cyan else Theme.Ink
	equipToy.stroke.Thickness = if canEquip and sign > 0 then 4 else Theme.StrokePx

	local full = not simpleMode() and not selectedWorn
	lockToy.button.Visible = full
	sellToy.button.Visible = full
	if full then
		lockToy.setText(if item.lk then "Unlock" else "Lock " .. Glyphs.ActionIcon.lock)
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		sellToy.setText(
			if sellConfirmId == item.id then "Sure?" else string.format("Sell +%s", Damage.formatShort(price))
		)
		sellToy.setColor(if item.lk then Theme.Disabled else Theme.Gold)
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
	emptyHint.Visible = #sorted == 0
end

refreshAll = function()
	if not isOpenFlag then
		return -- open() refreshes everything
	end
	local profile = ClientState.get()
	goldLabel.Text = Glyphs.ActionIcon.gold .. " " .. Damage.formatShort(if profile then profile.gold else 0)
	sellJunkToy.button.Visible = not simpleMode()
	if selectedId ~= 0 and selectedItem() == nil then
		selectedId, selectedWorn = 0, false
	end
	refreshGrid()
	refreshDoll()
	refreshCard()
end

selectItem = function(id: number, worn: boolean)
	if id ~= sellConfirmId then
		sellConfirmId = 0
	end
	selectedId, selectedWorn = id, worn
	for _, cell in cells do
		local selected = cell.item ~= nil and (cell.item :: Item).id == id and not worn
		if cell.item then
			cell.stroke.Color = if selected then Theme.Cyan else Theme.Ink
			cell.stroke.Thickness = if selected then 4 else 2
		end
	end
	refreshCard()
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

---------------------------------------------------------------------------------------------
-- Open-only work: enemy-near edge, idle spin, close bindings

local function startOpenWork()
	local acc = 0
	local targets: { any } = {}
	openTrove:Connect(RunService.RenderStepped, function(dt: number)
		if heroModel and heroModel.Parent then
			spinAngle = (spinAngle + dt * SPIN_SPEED) % (2 * math.pi)
			local _, size = heroModel:GetBoundingBox()
			heroModel:PivotTo(CFrame.new(0, size.Y / 2, 0) * CFrame.Angles(0, spinAngle, 0))
		end
		acc += dt
		if acc < ENEMY_CHECK then
			return
		end
		acc = 0
		-- Menus never pause: a red edge warns when enemies are close (05 §5).
		local near = false
		local Renderer = controller("EntityRenderer")
		local character = localPlayer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if Renderer and Renderer.getTargets and root and root:IsA("BasePart") then
			local n = Renderer.getTargets(targets)
			local px, pz = root.Position.X, root.Position.Z
			local r2 = UI.EnemyNearWarning * UI.EnemyNearWarning
			for i = 1, n do
				local c = targets[i]
				local dx, dz = c.x - px, c.z - pz
				if dx * dx + dz * dz <= r2 then
					near = true
					break
				end
			end
		end
		panelStroke.Color = if near then Theme.Danger else Theme.Ink
		panelStroke.Thickness = if near then 6 + math.sin(os.clock() * 8) * 2 else 3
	end)
	ContextActionService:BindActionAtPriority(
		CLOSE_ACTION,
		function(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
			if state == Enum.UserInputState.Begin then
				closeBag()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 10,
		Enum.KeyCode.Escape,
		Enum.KeyCode.ButtonB
	)
	openTrove:Add(function()
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end)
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
	gui.Enabled = true
	layout()
	refreshAll()
	pickDefault()
	mountHero()
	startOpenWork()
	playSound("UIClick")
	Widgets.pop(panel, 0.08)
	if inputKind() == "Gamepad" then
		GuiService.SelectedObject = if card.Visible and equipToy.button.Visible
			then equipToy.button
			else cells[1].button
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
	isOpenFlag = false
	openTrove:Clean()
	unmountHero()
	gui.Enabled = false
	sellConfirmId = 0
	local selectedObj = GuiService.SelectedObject
	if selectedObj and selectedObj:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
end

closeBag = BagController.close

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
	if isOpenFlag and card.Visible and equipToy.button.Visible then
		return equipToy.button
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
		Widgets.wiggle(equipToy.button)
		return
	end
	firstEquipPending = not ItemInfo.equipTaught()
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Equip, item.id)
end

equipSelected = BagController.equipSelected

-- Extension (contract gap): full mode "Sell junk" = sell unlocked Commons that are ▼ worse.
function BagController.sellJunk()
	if simpleMode() then
		return
	end
	local profile = ClientState.get()
	if profile == nil then
		return
	end
	local ids: { number } = {}
	for _, item in profile.bag do
		local _, sign = ItemInfo.compare(item)
		if item.r == Protocol.Rarity.Common and not item.lk and sign < 0 then
			table.insert(ids, item.id)
		end
	end
	if #ids == 0 then
		playSound("UIInvalid")
		return
	end
	playSound("UIConfirm")
	task.spawn(function()
		for _, id in ids do
			fireIntent(Protocol.IntentAction.Sell, id)
			task.wait(0.1) -- stays under the Intent token bucket
		end
	end)
end

sellJunk = BagController.sellJunk

---------------------------------------------------------------------------------------------
-- Lifecycle

local function onEquipped(ev: any)
	if not isOpenFlag then
		firstEquipPending = false
		return
	end
	-- Ring of light around the hero, then (first time) close after 1 s (05 §2).
	equipRing.Visible = true
	equipRing.Size = UDim2.fromOffset(40, 40)
	local ring = equipRing:FindFirstChild("Ring") :: UIStroke?
	if ring then
		ring.Transparency = 0
		Widgets.tween(ring, 0.5, { Transparency = 1 })
	end
	Widgets.tween(equipRing, 0.5, { Size = UDim2.fromOffset(DOLL_W * 0.9, DOLL_W * 0.9) })
	task.delay(0.5, function()
		equipRing.Visible = false
	end)
	local item = ev and ev.item
	if type(item) == "table" and item.id == selectedId then
		selectedId, selectedWorn = 0, false
	end
	local closing = firstEquipPending
	firstEquipPending = false
	if closing then
		task.delay(UI.Bag.closeAfterFirstEquip, BagController.close)
	end
	refreshAll()
	if not closing and selectedId == 0 then
		pickDefault()
	end
end

function BagController.Init(reg: Types.Registry)
	registry = reg
	local g, c, stopScale = Widgets.screenGui("Bag", 10)
	gui = g
	canvas = c
	gui.Enabled = false
	trove:Add(stopScale)
	trove:Add(gui)

	-- Backdrop sinks taps so the world is not hit through the menu.
	local backdrop = Widgets.frame(canvas, "Backdrop", UDim2.fromScale(1, 1), nil, Theme.Ink)
	backdrop.BackgroundTransparency = 0.45
	backdrop.Active = true

	panel = Widgets.panel(canvas, "Panel", UDim2.fromOffset(900, 420))
	panelStroke = panel:FindFirstChildOfClass("UIStroke") :: UIStroke
	buildHeader()
	buildDoll()
	buildGrid()
	buildCard()
end

function BagController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what ~= "health" then
			refreshAll()
		end
	end))
	trove:Add(StateEvents.on(E.Equipped, onEquipped))
	trove:Add(StateEvents.on(E.ItemLocked, function()
		refreshAll()
	end))
	local Input = controller("InputController")
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(function()
			if isOpenFlag then
				layout()
				refreshCard()
			end
		end))
	end
	trove:Connect(canvas:GetPropertyChangedSignal("AbsoluteSize"), function()
		if isOpenFlag then
			layout()
			refreshCard()
		end
	end)
	trove:Add(function()
		if heroModel then
			heroModel:Destroy()
			heroModel = nil
		end
	end)
end

function BagController.Destroy()
	BagController.close()
	trove:Clean()
end

return BagController
