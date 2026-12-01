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
local ForgeConfig = require(Shared.Config.Forge)
local Damage = require(Shared.Logic.Damage)
local LootRoll = require(Shared.Logic.LootRoll)
local Forge = require(Shared.Logic.Forge)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local ItemInfo = require(UIFolder.ItemInfo)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local Text = require(UIFolder.Text)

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
local LOCK_ACTION = "ShardfallBagLock"
local TAB_W = 56
local STASH_HINT_H = 30
local BEST_H = 46 -- Equip Best row under the hero
local MAX_STASH_TABS = Items.StashBaseTabs + 1 + Items.MaxBoughtStashTabs -- base + free + bought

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
	skin: ((Color3?) -> ())?, -- image tile skin (Widgets.tileSkin); nil = colored frame look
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
	skin: ((Color3?) -> ())?,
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
local cardTint: Frame? -- rarity glow at the top of the dark card (image skin only)
local cardName: TextLabel
local cardRarity: TextLabel
local cardDelta: TextLabel
local cardStats: TextLabel
local cardPower: TextLabel
local cardWorn: TextLabel
local equipToy: Widgets.ToyButton
local equipBestToy: Widgets.ToyButton
local equipBestBusy = false
local stopBestGlow: (() -> ())? = nil
local lockToy: Widgets.ToyButton
local sellToy: Widgets.ToyButton
local cardBack: Widgets.ToyButton
local emptyHint: TextLabel
local stashCountLabel: TextLabel
local titleLabel: TextLabel
local cardLegend: TextLabel
local stashFrame: Frame
local stashTitle: TextLabel
local stashEmpty: TextLabel
local stashHint: TextLabel
local stashTabs: { Widgets.ToyButton } = {}
local confirm: ConfirmDialog.Dialog

local cells: { Cell } = {}
local stashCells: { Cell } = {}
local stashSorted: { Item } = {}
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
local stashMode = false
local stashTab = 1
local stopSimpleGlow: (() -> ())? = nil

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

local function stashCapacity(): number
	return ClientState.stashSize()
end

local function stashTabCount(): number
	return math.max(1, math.ceil(stashCapacity() / Items.StashTabSize))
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
	local face = Widgets.frame(button, "Face", UDim2.fromScale(1, 1), nil, Theme.PanelDark)
	Widgets.corner(face, 0.2)
	local stroke = Widgets.stroke(face, 3)
	Widgets.shade(face) -- items read as glossy rarity tiles, like the top simulators' inventories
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
	Widgets.setIcon(lockIcon, "lock")
	button.SelectionGained:Connect(function()
		stroke.Color = Theme.Cyan
		stroke.Thickness = 4
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Ink
		stroke.Thickness = 3
	end)
	return {
		button = button,
		face = face,
		stroke = stroke,
		icon = icon,
		marker = marker,
		badge = badge,
		lockIcon = lockIcon,
		skin = Widgets.tileSkin(face),
		item = nil,
		pressedAt = 0,
	}
end

local refreshAll: () -> ()
local selectItem: (id: number, worn: boolean) -> ()
local stackCardLines: () -> ()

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
	trove:Connect(cell.button.Activated, function()
		if inStash then
			if cell.item then
				moveAcross(cell.item, "bag")
			end
		else
			onCellActivated(cell)
		end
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
	titleLabel = Widgets.label(
		panel,
		"Title",
		Text.get("bagTitle"),
		30,
		UDim2.fromOffset(160, HEADER),
		UDim2.fromOffset(PAD, 0),
		true
	)
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.ZIndex = 4
	goldLabel = Widgets.label(panel, "Gold", "", 24, UDim2.fromOffset(200, HEADER), UDim2.new(0.5, -100, 0, 0), true)
	goldLabel.TextColor3 = Theme.Gold
	-- Where "Bag full → Stash" items went, readable from anywhere (the Stash itself is hub-only).
	stashCountLabel =
		Widgets.label(panel, "StashCount", "", 18, UDim2.fromOffset(150, HEADER), UDim2.fromOffset(PAD + 110, 0), false)
	stashCountLabel.TextXAlignment = Enum.TextXAlignment.Left
	goldLabel.ZIndex = 4
	stashCountLabel.ZIndex = 4
	-- Same X over the corner as every other window (UI/Menu).
	closeToy = Widgets.closeButton(panel, 14, UI.MenuCloseButton)
	trove:Connect(closeToy.button.Activated, function()
		playSound("UIClick")
		closeBag()
	end)
	sellJunkToy = Widgets.toyButton(
		panel,
		"SellJunk",
		UDim2.fromOffset(130, 44),
		UDim2.new(1, -PAD - UI.MenuCloseButton - 110, 0, 6),
		Theme.Gold,
		Text.get("sellJunk"),
		18,
		nil,
		true
	)
	sellJunkToy.button.ZIndex = 4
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
		local icon = Widgets.label(face, "Icon", "", 26, UDim2.fromScale(1, 1), nil, true)
		icon.ZIndex = 3
		Widgets.setIcon(icon, Glyphs.slotKey(slot), 0.8)
		local marker = Widgets.label(face, "Marker", "", 12, UDim2.fromOffset(30, 14), UDim2.fromOffset(3, 1), true)
		marker.TextXAlignment = Enum.TextXAlignment.Left
		marker.ZIndex = 4
		local lockText = Widgets.label(face, "Locked", "", 14, UDim2.new(1, 0, 0, 18), UDim2.new(0, 0, 1, -18), true)
		lockText.ZIndex = 4
		local view: SlotView = {
			slot = slot,
			button = button,
			face = face,
			icon = icon,
			marker = marker,
			lockText = lockText,
			skin = Widgets.tileSkin(face),
		}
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

	equipBestToy = Widgets.toyButton(
		panel,
		"EquipBest",
		UDim2.fromOffset(DOLL_W - 16, BEST_H - 6),
		nil,
		Theme.Better,
		Text.get("equipBest"),
		22,
		nil,
		true
	)
	IconText.set(equipBestToy.label, "equipBest", Text.get("equipBest"))
	equipBestToy.label.TextColor3 = Theme.Ink
	noStroke(equipBestToy.label)
	equipBestToy.button.Visible = false
	trove:Connect(equipBestToy.button.Activated, function()
		BagController.equipBest()
	end)
end

local function buildGrid()
	gridFrame = Widgets.frame(panel, "Grid", UDim2.fromOffset(100, 100))
	for i = 1, Items.BagSize do
		local cell = newCell(i)
		cell.button.Parent = gridFrame
		wireCell(cell, false)
		cells[i] = cell
	end
	emptyHint = Widgets.label(
		gridFrame,
		"Empty",
		Text.get("bagEmpty"),
		20,
		UDim2.new(1, 0, 0, 40),
		UDim2.fromScale(0, 0.4),
		false
	)
	emptyHint.Visible = false
end

-- Stats, the Legendary power and the "Worn:" line are stacked by their real text height: a 3-line
-- Legendary plus a 2-line power used to run into the Worn line (playtest 2026-12-01). TextBounds
-- is in screen pixels (after UIScale), positions are not: heights are divided by the scale, or
-- the lines overlapped on small screens (second playtest 2026-12-01).
local function textHeight(label: TextLabel, minPx: number): number
	return math.max(label.TextBounds.Y / Scale.of(label), minPx)
end

stackCardLines = function()
	if not cardStats.Visible then
		return
	end
	local y = cardStats.Position.Y.Offset + textHeight(cardStats, 18) + 4
	if cardLegend.Visible then
		cardLegend.Position = UDim2.fromOffset(8, y)
		y += textHeight(cardLegend, 16) + 4
	end
	cardWorn.Position = UDim2.fromOffset(8, y)
	-- No room above the Lock/Sell row (a Legendary's power takes it): the ▲ delta already compares.
	local rowTop = card.AbsoluteSize.Y / Scale.of(card) - 112
	local fits = card.AbsoluteSize.Y <= 0 or y + textHeight(cardWorn, 18) <= rowTop
	cardWorn.Visible = fits and cardWorn.Text ~= "" and not selectedWorn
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
	-- The Legendary power in orange (06 §8), in the stats slot's last line.
	-- Tall enough for 3 lines: TextBounds is clipped to the label, so a short box under-measures.
	cardLegend = Widgets.label(card, "Legendary", "", 16, UDim2.new(1, -16, 0, 64), UDim2.fromOffset(8, y + 52), false)
	cardLegend.TextColor3 = Theme.rarityColor(Protocol.Rarity.Legendary)
	cardLegend.TextYAlignment = Enum.TextYAlignment.Top
	cardLegend.Visible = false
	y += 70
	cardWorn = Widgets.label(card, "Worn", "", 16, UDim2.new(1, -16, 0, 56), UDim2.fromOffset(8, y), false)
	cardWorn.TextColor3 = Theme.Disabled
	cardWorn.TextYAlignment = Enum.TextYAlignment.Top
	noStroke(cardWorn)
	if Widgets.hasSkin() then
		-- Dark sunken card with a glow in the item's rarity color (owner's references), white text.
		card.BackgroundTransparency = 1
		local shade = card:FindFirstChildOfClass("UIGradient")
		if shade then
			shade:Destroy()
		end
		local edge = card:FindFirstChildOfClass("UIStroke")
		if edge then
			edge.Enabled = false
		end
		Widgets.piece(card, "Well", "Well", 0)
		local tint = Widgets.frame(card, "Tint", UDim2.new(1, -6, 0.6, 0), UDim2.fromOffset(3, 3), Theme.Gold)
		tint.ZIndex = 0
		Widgets.corner(tint, 0).CornerRadius = UDim.new(0, 8)
		local fade = Instance.new("UIGradient")
		fade.Rotation = 90
		fade.Transparency = NumberSequence.new(0.35, 1)
		fade.Parent = tint
		cardTint = tint
		for _, l in { cardRarity, cardPower, cardStats } do
			l.TextColor3 = Theme.Text
		end
	end
	-- Text lays out after it is set: re-stack once the real heights are known.
	for _, l in { cardStats, cardLegend, cardWorn } do
		trove:Connect(l:GetPropertyChangedSignal("TextBounds"), function()
			stackCardLines()
		end)
	end

	equipToy = Widgets.toyButton(
		card,
		"Equip",
		UDim2.new(1, -16, 0, 56),
		UDim2.new(0, 8, 1, -66),
		Theme.Better,
		"Equip",
		28,
		nil,
		true
	)
	lockToy = Widgets.toyButton(
		card,
		"Lock",
		UDim2.new(0.5, -12, 0, 40),
		UDim2.new(0, 8, 1, -112),
		Theme.Parchment,
		Text.get("lockItem"),
		16
	)
	lockToy.label.TextColor3 = Theme.Ink
	noStroke(lockToy.label)
	sellToy = Widgets.toyButton(
		card,
		"Sell",
		UDim2.new(0.5, -12, 0, 40),
		UDim2.new(0.5, 4, 1, -112),
		Theme.Gold,
		"Sell",
		16,
		nil,
		true
	)
	sellToy.label.TextColor3 = Theme.Ink
	noStroke(sellToy.label)

	-- Phones show the card over the doll; this button brings the doll back.
	cardBack =
		Widgets.toyButton(card, "Back", UDim2.fromOffset(44, 40), UDim2.new(1, -52, 0, 6), Theme.Disabled, "X", 20)
	trove:Connect(cardBack.button.Activated, function()
		playSound("UIClick")
		selectItem(0, false)
	end)

	trove:Connect(equipToy.button.Activated, function()
		equipSelected()
	end)
	trove:Connect(lockToy.button.Activated, function()
		-- Lock works on worn gear too, so a favourite stays safe after you swap it out.
		local item = selectedItem()
		if item then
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
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		local legendary = ItemInfo.legendary(item)
		if item.r >= ForgeConfig.ConfirmSellRarity then
			-- A Legendary asks with a real dialog that shows the power you would lose (03 §7).
			local id = item.id
			confirm.show({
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
			sellToy.setText(Text.get("sure"))
			return
		end
		sellConfirmId = 0
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.Sell, item.id)
	end)
	card.Visible = false
end

-- The Stash grid (one tab of 30 at a time) with its tab buttons and a one-line how-to.
local function buildStash()
	stashFrame = Widgets.frame(panel, "Stash", UDim2.fromOffset(100, 100))
	stashFrame.Visible = false
	stashTitle = Widgets.label(stashFrame, "Title", "", 20, UDim2.fromOffset(150, 34), UDim2.new(), true)
	Widgets.fit(stashTitle, 20)
	stashTitle.TextXAlignment = Enum.TextXAlignment.Left
	local grid = Widgets.frame(stashFrame, "Grid", UDim2.fromScale(1, 1))
	for i = 1, Items.StashTabSize do
		local cell = newCell(i)
		cell.button.Parent = grid
		wireCell(cell, true)
		stashCells[i] = cell
	end
	stashEmpty =
		Widgets.label(grid, "Empty", Text.get("stashEmpty"), 20, UDim2.new(1, 0, 0, 40), UDim2.fromScale(0, 0.4), false)
	stashEmpty.Visible = false
	-- Room for a bought or free tab later (Items.MaxBoughtStashTabs); only real tabs are shown.
	for t = 1, MAX_STASH_TABS do
		local tab = Widgets.toyButton(
			stashFrame,
			"Tab" .. t,
			UDim2.fromOffset(TAB_W, 32),
			UDim2.new(1, -(MAX_STASH_TABS + 1 - t) * (TAB_W + 6), 0, 0),
			Theme.Parchment,
			tostring(t),
			18,
			nil,
			true
		)
		tab.label.TextColor3 = Theme.Ink
		noStroke(tab.label)
		stashTabs[t] = tab
		trove:Connect(tab.button.Activated, function()
			playSound("UIClick")
			stashTab = t
			refreshAll()
		end)
	end
	stashHint = Widgets.label(panel, "StashHint", "", 18, UDim2.new(1, -2 * PAD, 0, STASH_HINT_H), UDim2.new(), false)
	stashHint.Visible = false
end

-- Sizes everything for the current device and screen (phones: compare card over the doll).
local function placeCells(list: { Cell }, cols: number, cell: number, gap: number)
	for i, c in list do
		local col = (i - 1) % cols
		local row = (i - 1) // cols
		c.button.Size = UDim2.fromOffset(cell, cell)
		c.button.Position = UDim2.fromOffset(col * (cell + gap), row * (cell + gap))
	end
end

-- Short phones (05 §5): when the Bag is taller or wider than the screen, the whole panel scales
-- down to fit (an 800x360 phone needs ~0.8: 48 pt touch cells become ~38 pt; a cut-off Bag is
-- worse). FIT_MIN only guards against absurd screens. TODO: a scrolling grid for tiny screens.
-- Centered, nudged down so the title plate sticking out above it stays on screen.
local FIT_MIN = 0.6
local PLATE_ROOM = 30
local function fitPanel(width: number, height: number)
	local s = Scale.get()
	local availW = canvas.AbsoluteSize.X / s
	local availH = canvas.AbsoluteSize.Y / s
	local room = if Widgets.hasSkin() then PLATE_ROOM else 0
	local k = math.clamp(math.min((availW - 16) / width, (availH - 12 - room) / height), FIT_MIN, 1)
	-- Shares Widgets.pop's UIScale (one UIScale per object): the pop animates around Base.
	local fit = panel:FindFirstChild("PopScale") :: UIScale?
	if fit == nil then
		local made = Instance.new("UIScale")
		made.Name = "PopScale"
		made.Parent = panel
		fit = made
	end
	assert(fit, "unreachable")
	fit:SetAttribute("Base", k)
	-- A tween (not a plain set): it cancels an open pop still running toward the old scale.
	Widgets.tween(fit, 0.12, { Scale = k })
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.new(0.5, 0, 0.5, room / 2)
end

-- Stash mode: Bag grid left, Stash grid right; cells shrink on narrow phones rather than scroll,
-- but never below the touch minimum (UI.TouchButtons.minHit).
local function layoutStash(touch: boolean)
	local cols, rows = UI.Bag.columns, UI.Bag.rows
	local gap = if touch then CELL_GAP.touch else CELL_GAP.desktop
	local wanted = if touch then CELL.touch else CELL.desktop
	local available = canvas.AbsoluteSize.X / Scale.get()
	local fit = math.floor((available - 4 * PAD - GAP - 2 * (cols - 1) * gap) / (2 * cols))
	local cell = math.max(UI.TouchButtons.minHit, math.min(wanted, fit))
	local gridW = cols * cell + (cols - 1) * gap
	local gridH = rows * cell + (rows - 1) * gap
	local top = HEADER + 34 -- room for the Stash title/tabs row
	local width = PAD + gridW + GAP * 2 + gridW + PAD
	local height = top + gridH + STASH_HINT_H + PAD
	compact = false
	panel.Size = UDim2.fromOffset(width, height)
	fitPanel(width, height)
	gridFrame.Size = UDim2.fromOffset(gridW, gridH)
	gridFrame.Position = UDim2.fromOffset(PAD, top)
	placeCells(cells, cols, cell, gap)
	stashFrame.Size = UDim2.fromOffset(gridW, gridH + 34)
	stashFrame.Position = UDim2.fromOffset(PAD + gridW + GAP * 2, HEADER)
	local grid = stashFrame:FindFirstChild("Grid") :: Frame
	grid.Size = UDim2.fromOffset(gridW, gridH)
	grid.Position = UDim2.fromOffset(0, 34)
	placeCells(stashCells, cols, cell, gap)
	stashHint.Position = UDim2.fromOffset(PAD, top + gridH + 4)
end

local function layout()
	local touch = inputKind() == "Touch"
	if stashMode then
		layoutStash(touch)
		return
	end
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
	fitPanel(width, height)

	local leftW = if compact then math.max(DOLL_W, CARD_W) else DOLL_W
	-- The Equip Best row takes the bottom of the doll column only when it is shown.
	local bestH = if equipBestShown() then BEST_H else 0
	doll.Size = UDim2.fromOffset(leftW, bodyH - bestH)
	doll.Position = UDim2.fromOffset(PAD, HEADER)
	equipBestToy.button.Size = UDim2.fromOffset(leftW - 16, BEST_H - 6)
	equipBestToy.button.Position = UDim2.fromOffset(PAD + 8, HEADER + bodyH - BEST_H + 2)
	gridFrame.Size = UDim2.fromOffset(gridW, gridH)
	gridFrame.Position = UDim2.fromOffset(PAD + leftW + GAP, HEADER + (bodyH - gridH) / 2)
	placeCells(cells, cols, cell, gap)
	card.Size = UDim2.fromOffset(if compact then leftW else CARD_W, bodyH)
	card.Position = if compact then doll.Position else UDim2.fromOffset(PAD + leftW + GAP + gridW + GAP, HEADER)
end

---------------------------------------------------------------------------------------------
-- Refresh

local function paintCell(cell: Cell, item: Item?)
	cell.item = item
	if item == nil then
		cell.face.BackgroundColor3 = Theme.PanelDark
		cell.face.BackgroundTransparency = 0.2
		Widgets.setIcon(cell.icon, "")
		cell.marker.Text = ""
		cell.badge.Text = ""
		cell.lockIcon.Visible = false
		cell.button.Selectable = false
		cell.stroke.Color = Theme.Ink
		if cell.skin then
			cell.skin(nil)
		end
		return
	end
	local color = Theme.rarityColor(item.r)
	cell.face.BackgroundColor3 = color
	cell.face.BackgroundTransparency = 0
	if cell.skin then
		cell.skin(color)
	end
	Widgets.setIcon(cell.icon, Glyphs.slotKey(ItemInfo.slot(item)), 0.8)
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
			Widgets.setIcon(view.icon, "lock")
			view.lockText.Text = string.format("Lv %d", (Items.SlotUnlockLevel :: any)[slot] or 1)
		elseif worn then
			view.face.BackgroundColor3 = Theme.darken(Theme.rarityColor(worn.r), 0.15)
			Widgets.setIcon(view.icon, Glyphs.slotKey(slot), 0.8)
			view.marker.Text = Theme.RarityMarkerText[worn.r] or ""
		else
			-- Empty but unlocked: a faded slot icon.
			view.face.BackgroundColor3 = Theme.Panel
			Widgets.setIcon(view.icon, Glyphs.slotKey(slot), 0.8)
			view.icon.TextTransparency = 0.5
		end
		IconText.fade(view.icon, view.icon.TextTransparency)
		if view.skin then
			-- locked = grey tile, worn = its rarity, empty = sunken well with the faded slot icon
			view.skin(if not unlocked then Theme.Disabled elseif worn then Theme.rarityColor(worn.r) else nil)
		end
	end
	local taught = ItemInfo.equipTaught()
	dollPower.Visible = taught
	IconText.set(dollPower, "power", tostring(ClientState.stats.power))
end

local function refreshCard()
	-- Stash mode shows the Bag and Stash grids only (the doll would draw over the Bag grid).
	if stashMode then
		card.Visible = false
		doll.Visible = false
		return
	end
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
	if cardTint then
		cardTint.BackgroundColor3 = Theme.rarityColor(item.r)
	end
	local rarityDef = Items.Rarities[item.r]
	cardRarity.Text = string.format(
		"%s %s · %s",
		Theme.RarityMarkerText[item.r] or "",
		if rarityDef then rarityDef.name else "",
		ItemInfo.slot(item)
	)

	local delta, sign = ItemInfo.compare(item)
	if selectedWorn then
		cardDelta.Text = Text.get("worn")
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
	local legendary = ItemInfo.legendary(item)
	cardLegend.Visible = taught and legendary ~= nil
	cardLegend.Text = if legendary then Theme.RarityMarkerText[4] .. " " .. legendary.text else ""
	if taught then
		IconText.set(cardPower, "power", tostring(ItemInfo.power(item)))
		cardStats.Text = table.concat(ItemInfo.statLines(item), "\n")
		local worn = ItemInfo.worn(item)
		if worn then
			cardWorn.Text = Text.f(
				"wornLine",
				ItemInfo.name(worn),
				ItemInfo.power(worn),
				table.concat(ItemInfo.statLines(worn), " · ")
			)
		else
			cardWorn.Text = Text.get("wornEmpty")
		end
		stackCardLines()
	end

	local canEquip, why = ItemInfo.canEquip(item)
	equipToy.button.Visible = not selectedWorn
	if canEquip then
		equipToy.setColor(Theme.Better)
		IconText.clear(equipToy.label, Text.get("equip"))
	else
		equipToy.setColor(Theme.Disabled)
		IconText.set(equipToy.label, "lock", why or "")
	end
	-- The glowing Equip on a clear upgrade is the whole lesson (05 §2).
	equipToy.stroke.Color = if canEquip and sign > 0 then Theme.Cyan else Theme.Ink
	equipToy.stroke.Thickness = if canEquip and sign > 0 then 4 else Theme.StrokePx

	local full = not simpleMode() and not selectedWorn
	lockToy.button.Visible = not simpleMode()
	IconText.set(lockToy.label, if item.lk then nil else "lock", Text.get(if item.lk then "unlockItem" else "lockItem"))
	sellToy.button.Visible = full
	if full then
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		sellToy.setText(
			if sellConfirmId == item.id then Text.get("sure") else Text.f("sellFor", Damage.formatShort(price))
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
	-- Up to 7 tabs share the row right of the title; they narrow (never below the touch minimum
	-- width of 32) rather than overlap it.
	local room = stashFrame.AbsoluteSize.X / Scale.of(stashFrame) - 156
	local tabW = math.clamp(math.floor(room / math.max(1, tabs)) - 6, 32, TAB_W)
	for t, tab in stashTabs do
		tab.button.Visible = t <= tabs and tabs > 1
		-- Right-aligned, so the visible tabs never leave a hole for a tab you do not have.
		tab.button.Size = UDim2.fromOffset(tabW, 32)
		tab.button.Position = UDim2.new(1, -(tabs - t + 1) * (tabW + 6), 0, 0)
		tab.setColor(if t == stashTab then Theme.Cyan else Theme.Parchment)
	end
	stashEmpty.Visible = #stashSorted == 0
	IconText.set(stashTitle, "stash", Text.f("stashTitle", #stashSorted, stashCapacity()))
	stashHint.Text = stashHintText()
end

-- Shown on the doll column (hidden while the compact card covers it). The first time it appears it
-- glows once and the server records equipBestSeen, so the glow never repeats.
local function refreshEquipBest()
	local shown = equipBestShown() and doll.Visible
	if shown ~= equipBestToy.button.Visible then
		equipBestToy.button.Visible = shown
		layout()
	end
	local profile = ClientState.get()
	if shown and profile and not (profile.tutorial :: any).equipBestSeen and stopBestGlow == nil then
		stopBestGlow = Widgets.glow(equipBestToy.face)
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.EquipBestSeen)
	end
	equipBestToy.setColor(if equipBestBusy then Theme.Disabled else Theme.Better)
end

refreshAll = function()
	if not isOpenFlag then
		return -- open() refreshes everything
	end
	local profile = ClientState.get()
	IconText.set(goldLabel, "gold", Damage.formatShort(if profile then profile.gold else 0))
	local stashCount = if profile then #profile.stash else 0
	IconText.set(stashCountLabel, "stash", Text.f("stashCount", stashCount, stashCapacity()))
	stashCountLabel.Visible = not stashMode and ClientState.isUnlocked("stash")
	sellJunkToy.button.Visible = not simpleMode() and not stashMode
	if selectedId ~= 0 and selectedItem() == nil then
		selectedId, selectedWorn = 0, false
	end
	refreshGrid()
	if stashMode then
		refreshStash()
		doll.Visible = false
		card.Visible = false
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
		local selected = cell.item ~= nil and (cell.item :: Item).id == id and not worn
		if cell.item then
			cell.stroke.Color = if selected then Theme.Cyan else Theme.Ink
			cell.stroke.Thickness = if selected then 4 else 2
		end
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
					if c.button == focused and c.item then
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
	if not stashMode then
		pickDefault()
		mountHero()
	end
	startOpenWork()
	playSound("UIClick")
	Widgets.pop(panel, 0.08)
	if inputKind() == "Gamepad" and not stashMode then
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
	confirm.hide()
	if stopSimpleGlow then
		stopSimpleGlow()
		stopSimpleGlow = nil
	end
	if stopBestGlow then
		stopBestGlow()
		stopBestGlow = nil
	end
	equipBestToy.button.Visible = false
	if stashMode then
		stashMode = false
		stashFrame.Visible = false
		stashHint.Visible = false
	end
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
	stashFrame.Visible = true
	stashHint.Visible = true
	BagController.open()
	if not isOpenFlag then
		stashMode = false
		stashFrame.Visible = false
		stashHint.Visible = false
		return
	end
	local firstOpenId = Protocol.FirstOpen.Stash
	if not ClientState.firstOpenDone(firstOpenId) then
		local first = cells[1]
		if first.item then
			stopSimpleGlow = Widgets.glow(first.face)
		end
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. firstOpenId)
	end
	if inputKind() == "Gamepad" then
		GuiService.SelectedObject = if cells[1].item then cells[1].button else stashCells[1].button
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
	confirm.show({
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
	gui:SetAttribute("ShardfallMenu", true) -- HUD toasts move out of the way while the Bag is open
	Widgets.windowChrome(panel, HEADER, 16)
	buildHeader()
	if Widgets.hasSkin() then
		-- Same slanted title plate with the bag bursting out of it as every other window (UI/Menu).
		Widgets.titlePlate(panel, titleLabel, "bag")
		-- the plate covers the top-left, so the Stash count moves next to the gold
		stashCountLabel.Position = UDim2.new(0.5, 104, 0, 0)
		stashCountLabel.Size = UDim2.fromOffset(110, HEADER)
	end
	buildDoll()
	buildGrid()
	buildCard()
	buildStash()
	confirm = ConfirmDialog.new(canvas, trove)
end

function BagController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what ~= "health" then
			refreshAll()
		end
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
