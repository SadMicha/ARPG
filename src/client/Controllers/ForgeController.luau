--!strict
-- The Forge station (03 §7, 05 §3.1; ARCHITECTURE §6.15): one big **Upgrade** button with its fixed
-- Gold price (UpgradeCostPerItemLevel × item level, "Free!" for the account's first one), and Sell.
-- Left: every item you own (worn gear of the active hero first, then the Bag, then the Stash).
-- Right: a compare-style card with the next level's numbers (Logic/Forge.upgradedLines) and the
-- ⚡ Power change. An item can rise up to the hero's level; past that the button says "Level up to
-- upgrade this more." First open = Simple Mode: the weakest worn item is selected and Upgrade
-- glows, then "firstOpen:forge" is acked. Item level itself is never shown (05 §6).
-- [v3] Hidden while LiveConfig kills "forge" (toast "Back soon!"); every word comes from UI/Text.
-- [v4] Craft (10 §3, from L13): an Orb strip beside the Power box. Tap an Orb and the big
-- button turns into "Use <Orb>" with its one-line rule in the note; tap it again for Upgrade. The
-- pick stays while you switch items, so one Orb can be tried on several items in a row.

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
local Orbs = require(Shared.Config.Orbs)
local AssetIds = require(Shared.Assets.AssetIds)
local Craft = require(Shared.Logic.Craft)
local UI = require(Shared.Config.UI)
local Progression = require(Shared.Config.Progression)
local Hub = require(Shared.Config.Hub)
local Forge = require(Shared.Logic.Forge)
local LootRoll = require(Shared.Logic.LootRoll)
local Damage = require(Shared.Logic.Damage)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)
local Menu = require(UIFolder.Menu)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local ListRow = require(UIFolder.ListRow)
local InfoPanel = require(UIFolder.InfoPanel)
local ValueBox = require(UIFolder.ValueBox)
local Text = require(UIFolder.Text)
local ArcadeButton = require(UIFolder.ArcadeButton)

type Item = Types.Item

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local LIST_W = 360
local ROW_H = 70
local ROW_TILE = 62 -- the ItemSlot at the left of each row (56 pt inside the row)
local WELL_EDGE = 4 -- the list sits this far inside its dark inset well
local UPGRADE_H = 84 -- the one big yellow button
local SELL_H = 56
local SHORT_ROW_H = 64 -- Upgrade + Sell side by side on short screens
local HEADER_ROW_H = 28
local GAP = UI.Arcade.WindowBody.gap -- between the card's panels and buttons (prestige.png: 24 px)
local HEAD_H = 112 -- the info panel with the name, rarity line and Legendary power
local POWER_H = 52 -- the value box with ⚡ now → next (prestige.png "146 Souls → 1.3k Souls")
local NOTE_H = 26
local SELL_W = 200
local ROW_RIM = UI.Arcade.Row.rimPx
local INFO_RIM = UI.Arcade.InfoPanel.tallRimPx -- text stays clear of a tall panel's rim
local ORB_BTN = 48 -- the round Orb buttons in the Craft strip (fits the Power row)
local ORB_GAP = 8
local BUSY_TIMEOUT = 3 -- seconds to wait for ItemUpgraded before the button works again

local ForgeController = {}

type Row = {
	button: TextButton,
	face: Frame,
	stroke: UIStroke,
	tile: ItemInfo.ItemTile,
	name: TextLabel,
	power: TextLabel,
	itemId: number,
}

type Entry = { item: Item, where: string } -- where: "worn" | "bag" | "stash"

type OrbButton = { def: Orbs.OrbDef, button: TextButton, stroke: UIStroke, count: TextLabel }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local confirm: ConfirmDialog.Dialog
local list: ScrollingFrame
local listWell: Frame
local headers: { [string]: TextLabel } = {}
local rows: { Row } = {}
local entries: { Entry } = {}
local card: Frame
local statsBox: Frame
local cardTop = 0 -- y where the stats box starts
local cardName: TextLabel
local cardInfo: TextLabel
local cardLegend: TextLabel
local cardPower: TextLabel
local cardStats: TextLabel
local cardNote: TextLabel
local upgradeButton: ArcadeButton.ArcadeButton
local sellButton: ArcadeButton.ArcadeButton
local emptyLabel: TextLabel
local orbStrip: Frame
local powerBox: Frame
local orbButtons: { OrbButton } = {}
local selectedOrb: string? = nil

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

-- A pickup goes to the HUD's corner loot feed, not the big toast.
local function loot(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.loot then
		HUD.loot(text, icon)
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

local function orbCount(key: string): number
	local profile = ClientState.get()
	local purse = profile and profile.orbs
	return if purse then purse[key] or 0 else 0
end

local function orbDef(key: string?): Orbs.OrbDef?
	for _, def in Orbs.List do
		if def.key == key then
			return def
		end
	end
	return nil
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
local refreshCard: () -> () -- forward declaration (the Orb strip repaints the card)

local function paintRowOutline(row: Row, focused: boolean)
	local selected = row.itemId ~= 0 and row.itemId == selectedId
	row.stroke.Color = if focused then Theme.White elseif selected then Theme.Arcade.Highlight else Theme.Arcade.Ink
	row.stroke.Thickness = if focused or selected then UI.Arcade.outlinePx else UI.Arcade.outlineSmallPx
end

-- A list row: slate striped strip with an outlined rarity tile, the name and ⚡ Power.
local function newRow(): Row
	local button = Instance.new("TextButton")
	button.Name = "Row"
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Size = UDim2.new(1, -10, 0, ROW_H)
	button.Selectable = true
	-- A quests.png row (the kit's ListRow) inside the Ink outline (the outline turns yellow when
	-- selected, white under gamepad focus).
	local face = Widgets.frame(button, "Face", UDim2.new(1, -4, 1, -6), UDim2.fromOffset(2, 3), Theme.White)
	local stroke = Widgets.outline(face, true)
	ListRow.apply(face)
	local tile = ItemInfo.tile(face, "Tile", ROW_TILE - 6 - ROW_RIM)
	tile.button.Size = UDim2.fromOffset(ROW_TILE - 6 - ROW_RIM, ROW_TILE - 6 - ROW_RIM)
	tile.button.AnchorPoint = Vector2.new(0, 0.5)
	tile.button.Position = UDim2.new(0, ROW_RIM + 3, 0.5, 0)
	tile.button.Selectable = false
	local name =
		Widgets.label(face, "Name", "", 18, UDim2.new(1, -ROW_TILE - 96, 1, 0), UDim2.fromOffset(ROW_TILE + 2, 0), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.TextWrapped = false
	name.ZIndex = 3
	local power =
		Widgets.label(face, "Power", "", 18, UDim2.fromOffset(84, ROW_H - 6), UDim2.new(1, -92 - ROW_RIM, 0, 0), true)
	power.TextColor3 = Theme.Arcade.GoldText
	power.TextXAlignment = Enum.TextXAlignment.Right
	power.ZIndex = 3
	local row: Row = {
		button = button,
		face = face,
		stroke = stroke,
		tile = tile,
		name = name,
		power = power,
		itemId = 0,
	}
	local function onTap()
		if row.itemId ~= 0 then
			playSound("UIClick")
			selectItem(row.itemId)
		end
	end
	-- The tile is a button of its own (it sits over the row), so both select the row.
	trove:Connect(button.Activated, onTap)
	trove:Connect(tile.button.Activated, onTap)
	trove:Connect(button.SelectionGained, function()
		paintRowOutline(row, true)
	end)
	trove:Connect(button.SelectionLost, function()
		paintRowOutline(row, false)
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
	-- The list sits in a dark inset well, like the Bag grid (UI_STYLE §6).
	local well = Widgets.inset(menu.body, "ItemsWell", UDim2.new(0, LIST_W, 1, 0))
	listWell = well
	list.Position = UDim2.fromOffset(WELL_EDGE, WELL_EDGE)
	list.Size = UDim2.new(1, -2 * WELL_EDGE, 1, -2 * WELL_EDGE)
	list.Parent = well
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 2)
	layout.Parent = list
	for _, key in { "worn", "bag", "stash" } do
		local text = if key == "worn"
			then Text.get("worn")
			elseif key == "bag" then Text.get("actBag")
			else Text.tr(Hub.Stations.stash.name)
		local h = Widgets.label(list, "Header_" .. key, text, 18, UDim2.new(1, -10, 0, HEADER_ROW_H), nil, true)
		h.TextXAlignment = Enum.TextXAlignment.Left
		h.TextColor3 = Theme.Arcade.GoldText
		headers[key] = h
	end
	emptyLabel = Widgets.label(list, "Empty", Text.get("forgeEmpty"), 18, UDim2.new(1, -10, 0, 40), nil, false)
	emptyLabel.Visible = false
end

-- The compare card, built like prestige.png's body: an info panel with the name, rarity line and
-- Legendary power; a value box with ⚡ now → next; an info panel with the next level's stat lines;
-- then the one big yellow Upgrade button with its price row, and Sell beside or under it.
local function layoutCard(short: boolean)
	local buttonsH = if short then SHORT_ROW_H else UPGRADE_H + GAP + SELL_H
	statsBox.Size = UDim2.new(1, 0, 1, -(cardTop + buttonsH + NOTE_H + 8))
	cardNote.Position = UDim2.new(0, 0, 1, -(buttonsH + NOTE_H + 4))
	if short then
		upgradeButton.button.Size = UDim2.new(1, -(SELL_W + GAP), 0, SHORT_ROW_H)
		upgradeButton.button.Position = UDim2.new(0, 0, 1, -SHORT_ROW_H)
		sellButton.button.Size = UDim2.fromOffset(SELL_W, SHORT_ROW_H)
		sellButton.button.Position = UDim2.new(1, -SELL_W, 1, -SHORT_ROW_H)
	else
		upgradeButton.button.Size = UDim2.new(1, 0, 0, UPGRADE_H)
		upgradeButton.button.Position = UDim2.new(0, 0, 1, -(UPGRADE_H + GAP + SELL_H))
		sellButton.button.Size = UDim2.fromOffset(SELL_W, SELL_H)
		sellButton.button.Position = UDim2.new(1, -SELL_W, 1, -SELL_H)
	end
end

local function buildCard()
	card = Widgets.frame(menu.body, "Card", UDim2.new(1, -(LIST_W + GAP), 1, 0), UDim2.fromOffset(LIST_W + GAP, 0))
	local edge = INFO_RIM + 8 -- text inset inside an info panel
	local head = InfoPanel.new(card, "Head", UDim2.new(1, 0, 0, HEAD_H))
	cardName = Widgets.label(head, "Name", "", 26, UDim2.new(1, -2 * edge, 0, 34), UDim2.fromOffset(edge, 6), true)
	cardName.TextXAlignment = Enum.TextXAlignment.Left
	cardName.TextWrapped = false
	cardName.ZIndex = 3
	Widgets.fit(cardName, cardName.TextSize)
	cardInfo = Widgets.label(head, "Info", "", 18, UDim2.new(1, -2 * edge, 0, 24), UDim2.fromOffset(edge, 40), true)
	cardInfo.TextXAlignment = Enum.TextXAlignment.Left
	cardInfo.ZIndex = 3
	cardLegend = Widgets.label(
		head,
		"Legendary",
		"",
		18,
		UDim2.new(1, -2 * edge, 0, HEAD_H - 70),
		UDim2.fromOffset(edge, 64),
		false
	)
	cardLegend.TextColor3 = Theme.rarityColor(Protocol.Rarity.Legendary)
	cardLegend.TextXAlignment = Enum.TextXAlignment.Left
	cardLegend.TextYAlignment = Enum.TextYAlignment.Top
	cardLegend.ZIndex = 3
	powerBox = ValueBox.new(card, "PowerBox", UDim2.new(1, 0, 0, POWER_H), UDim2.fromOffset(0, HEAD_H + GAP))
	cardPower = Widgets.label(
		powerBox,
		"Power",
		"",
		math.floor(POWER_H * ValueBox.textRatio),
		UDim2.new(1, -16, 1, -8),
		UDim2.fromOffset(8, 4),
		true
	)
	cardPower.RichText = true
	cardPower.ZIndex = 3
	Widgets.fit(cardPower, cardPower.TextSize)
	-- Stat lines in an info panel, the next level's numbers in the panels' green.
	cardTop = HEAD_H + GAP + POWER_H + GAP
	local inset = InfoPanel.new(card, "StatsBox", UDim2.fromScale(1, 0), UDim2.fromOffset(0, cardTop))
	statsBox = inset
	cardStats = Widgets.label(
		inset,
		"Stats",
		"",
		19,
		UDim2.new(1, -2 * edge, 1, -2 * (INFO_RIM + 4)),
		UDim2.fromOffset(edge, INFO_RIM + 4),
		false
	)
	cardStats.TextYAlignment = Enum.TextYAlignment.Top
	cardStats.TextXAlignment = Enum.TextXAlignment.Left
	cardStats.RichText = true
	cardStats.ZIndex = 3
	cardNote = Widgets.label(card, "Note", "", 18, UDim2.new(1, 0, 0, NOTE_H), nil, false)
	cardNote.TextColor3 = InfoPanel.TextGold

	upgradeButton = ArcadeButton.new(card, {
		name = "Upgrade",
		size = UDim2.new(1, 0, 0, UPGRADE_H),
		variant = "yellow",
		text = Text.get("upgrade"),
		textPx = 32,
		price = "0",
	})
	sellButton = ArcadeButton.new(card, {
		name = "Sell",
		size = UDim2.fromOffset(SELL_W, SELL_H),
		variant = "blue",
		text = Text.get("sell"),
		textPx = 20,
		price = "0",
	})
	-- [v4] Orb strip: four round Orbs with their counts, right of the Power box in the same row, so
	-- Craft costs the card no height. Tap one to switch the big button to Craft.
	local stripW = #Orbs.List * ORB_BTN + (#Orbs.List - 1) * ORB_GAP
	orbStrip = Widgets.frame(card, "Orbs", UDim2.fromOffset(stripW, POWER_H), UDim2.new(1, -stripW, 0, HEAD_H + GAP))
	orbStrip.BackgroundTransparency = 1
	orbStrip.ZIndex = 3
	local stripLayout = Instance.new("UIListLayout")
	stripLayout.FillDirection = Enum.FillDirection.Horizontal
	stripLayout.Padding = UDim.new(0, ORB_GAP)
	stripLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	stripLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stripLayout.Parent = orbStrip
	for i, def in Orbs.List do
		local button = Instance.new("TextButton")
		button.Name = "Orb_" .. def.key
		button.Text = ""
		button.AutoButtonColor = false
		button.LayoutOrder = i
		button.Size = UDim2.fromOffset(ORB_BTN, ORB_BTN)
		button.BackgroundColor3 = Color3.fromHex(def.colorHex)
		button.Selectable = true
		button.ZIndex = 3
		button.Parent = orbStrip
		Widgets.corner(button, 1)
		local stroke = Widgets.stroke(button, 3, Theme.Ink)
		local art = AssetIds.content((AssetIds.Images :: any)[def.icon])
		if art then
			-- the orb art already has its outline; the ring only shows the pick
			button.BackgroundTransparency = 1
			stroke.Transparency = 1
			local image = Instance.new("ImageLabel")
			image.Name = "Art"
			image.BackgroundTransparency = 1
			image.Image = art
			image.ScaleType = Enum.ScaleType.Fit
			image.Size = UDim2.fromScale(1, 1)
			image.ZIndex = 3
			image.Parent = button
		end
		local count = Widgets.label(button, "Count", "0", 18, UDim2.fromOffset(34, 22), UDim2.new(1, -24, 1, -16), true)
		count.ZIndex = 4
		table.insert(orbButtons, { def = def, button = button, stroke = stroke, count = count })
		trove:Connect(button.Activated, function()
			playSound("UIClick")
			selectedOrb = if selectedOrb == def.key then nil else def.key
			Widgets.pop(button, 0.12)
			refreshCard()
		end)
	end
	layoutCard(false)
	confirm = ConfirmDialog.new(menu.canvas, trove)
end

---------------------------------------------------------------------------------------------
-- Refresh

local function paintRow(row: Row, item: Item)
	row.itemId = item.id
	row.tile.paint(item, false)
	row.tile.button.Selectable = false -- the row is the gamepad stop
	row.name.Text = ItemInfo.name(item)
	row.name.TextColor3 = Theme.rarityColor(item.r)
	row.power.Text = Glyphs.ActionIcon.power .. " " .. tostring(ItemInfo.power(item))
	paintRowOutline(row, false)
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
				table.insert(
					out,
					string.format('%s  <font color="%s">→ %s</font>', now, InfoPanel.TextGreenHex, num or better)
				)
			else
				table.insert(out, now)
			end
		end
	end
	return table.concat(out, "\n")
end

refreshCard = function()
	local entry = findEntry(selectedId)
	local profile = ClientState.get()
	menu.setStatus("gold", Damage.formatShort(gold()))
	if entry == nil or profile == nil then
		card.Visible = false
		return
	end
	card.Visible = true
	local item = entry.item
	cardName.Text = ItemInfo.name(item)
	cardName.TextColor3 = Theme.Text
	local rarityDef = Items.Rarities[item.r]
	local whereText = if entry.where == "worn" then "Worn" elseif entry.where == "bag" then "Bag" else "Stash"
	cardInfo.TextColor3 = Theme.rarityColor(item.r)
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

	-- [v4] Orb strip (hidden until "orbs" unlocks at L13); the stat text makes room for it.
	local craftOn = ClientState.isUnlocked(Orbs.UnlockId) and not ClientState.isKilled("craft")
	orbStrip.Visible = craftOn
	local stripW = orbStrip.Size.X.Offset
	powerBox.Size = UDim2.new(1, if craftOn then -(stripW + GAP) else 0, 0, POWER_H)
	if not craftOn then
		selectedOrb = nil
	end
	for _, orb in orbButtons do
		local n = orbCount(orb.def.key)
		orb.count.Text = tostring(n)
		local picked = selectedOrb == orb.def.key
		orb.stroke.Color = if picked then Theme.Cyan else Theme.Ink
		orb.stroke.Thickness = if picked then 5 else 3
		local art = orb.button:FindFirstChild("Art") :: ImageLabel?
		if art then
			orb.stroke.Transparency = if picked then 0 else 1
			art.ImageTransparency = if n > 0 then 0 else 0.55
		else
			orb.button.BackgroundTransparency = if n > 0 then 0 else 0.55
		end
	end

	local canRise = Forge.canUpgrade(item.il, heroLevel())
	local powerNow = ItemInfo.power(item)
	-- Craft results are random, so Craft mode shows today's numbers, not a preview.
	if canRise and selectedOrb == nil then
		local nextLines = Forge.upgradedLines(item.s, item.il, Items.StatPerItemLevel)
		local powerNext = ItemInfo.powerWith(item, nextLines, item.il + 1)
		cardPower.Text = string.format(
			'%s %d  →  <font color="%s">%s %d</font>',
			Glyphs.ActionIcon.power,
			powerNow,
			InfoPanel.TextGreenHex,
			Glyphs.ActionIcon.power,
			powerNext
		)
		cardStats.Text = statPreview(item, nextLines)
	else
		cardPower.Text = string.format("%s %d", Glyphs.ActionIcon.power, powerNow)
		cardStats.Text = table.concat(ItemInfo.statLines(item), "\n")
	end

	-- The one button (03 §7): price always on it; Free! for the first; disabled at the cap.
	local cost = costOf(item)
	local free = cost == 0
	local inHub = ClientState.inHub()
	local busy = os.clock() < busyUntil
	-- Yellow while it can work; grey (still tappable, so a tap explains why) at the cap or when
	-- Gold is short. The price row shows the cost; the first upgrade says Free!
	local affordable = gold() >= cost
	if not canRise then
		upgradeButton.setText(Text.get("upgrade"))
		upgradeButton.setPrice(nil)
		upgradeButton.setVariant("grey")
		cardNote.Text = Text.tr(UI.Toasts.maxItemLevel)
	elseif free then
		upgradeButton.setText(Text.get("upgradeFree"))
		upgradeButton.setPrice(nil)
		upgradeButton.setVariant("yellow")
		cardNote.Text = Text.tr(UI.Toasts.freeUpgrade)
	else
		upgradeButton.setText(Text.get("upgrade"))
		upgradeButton.setPrice(Damage.formatShort(cost))
		upgradeButton.setVariant(if affordable then "yellow" else "grey")
		cardNote.Text = if affordable then "" else Text.tr(UI.Toasts.notEnoughGold)
	end
	local orb = orbDef(selectedOrb)
	if orb then
		-- Craft mode: the big button spends one of the picked Orb.
		local have = orbCount(orb.key)
		local ok, why = Craft.check(orb.key, item :: any, Items :: any)
		upgradeButton.setText(Text.f("useOrb", orb.name))
		upgradeButton.setPrice(nil)
		upgradeButton.setVariant(if ok and have > 0 then "yellow" else "grey")
		cardNote.Text = if have <= 0
			then Text.tr(UI.Toasts.noOrb)
			elseif why == "perfect" then Text.tr(UI.Toasts.craftPerfect)
			elseif not ok then Text.tr(UI.Toasts.craftRarity)
			else orb.does
	elseif craftOn and cardNote.Text == "" then
		cardNote.Text = Text.get("pickOrb")
	end
	if not inHub then
		cardNote.Text = Text.tr(UI.Toasts.hubOnly)
	end
	upgradeButton.button.Active = (canRise or orb ~= nil) and not busy

	local canSell = entry.where ~= "worn" and ClientState.isUnlocked("sell")
	sellButton.button.Visible = canSell
	if canSell then
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		sellButton.setPrice(Damage.formatShort(price))
		sellButton.setVariant(if item.lk then "grey" else "blue")
	end
end

selectItem = function(id: number)
	selectedId = id
	for _, row in rows do
		if row.itemId ~= 0 then
			paintRowOutline(row, false)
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

local function craft(entry: Entry, orb: Orbs.OrbDef)
	local item = entry.item
	if not ClientState.inHub() then
		playSound("UIInvalid")
		toast(UI.Toasts.hubOnly, "info")
		return
	end
	if orbCount(orb.key) <= 0 then
		playSound("UIInvalid")
		Widgets.wiggle(upgradeButton.button)
		toast(UI.Toasts.noOrb, "info")
		return
	end
	local ok, why = Craft.check(orb.key, item :: any, Items :: any)
	if not ok then
		playSound("UIInvalid")
		Widgets.wiggle(upgradeButton.button)
		toast(if why == "perfect" then UI.Toasts.craftPerfect else UI.Toasts.craftRarity, "info")
		return
	end
	busyUntil = os.clock() + BUSY_TIMEOUT
	playSound("UIConfirm")
	fireIntent(Protocol.IntentAction.Craft, { itemId = item.id, orb = orb.key })
	task.delay(BUSY_TIMEOUT, function()
		if busyUntil ~= 0 and os.clock() >= busyUntil then
			busyUntil = 0
			refreshCard()
		end
	end)
end

local function upgrade()
	local entry = findEntry(selectedId)
	if entry == nil or os.clock() < busyUntil then
		return
	end
	local orb = orbDef(selectedOrb)
	if orb then
		craft(entry, orb)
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
		Widgets.wiggle(upgradeButton.button)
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
		stopSimpleGlow = Widgets.glow(upgradeButton.toy.face)
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. firstOpenId)
	end
	menu.openTrove:Add(function()
		stopGlow()
		confirm.hide()
	end)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = upgradeButton.button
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
		displayOrder = 12,
		width = 900,
		height = 560,
		controller = controller,
		icon = "forge",
	}, trove)
	buildList()
	buildCard()
	trove:Connect(upgradeButton.button.Activated, upgrade)
	trove:Connect(sellButton.button.Activated, sell)
	trove:Add(menu.onLayout(function(compact: boolean)
		-- Phones: a narrower list keeps the card (and its big button) readable.
		local listW = if compact then math.floor(menu.panel.Size.X.Offset * 0.4) else LIST_W
		listWell.Size = UDim2.new(0, listW, 1, 0)
		card.Size = UDim2.new(1, -(listW + GAP), 1, 0)
		card.Position = UDim2.fromOffset(listW + GAP, 0)
		-- Short screens (phones in landscape): Upgrade and Sell share one row so the stats keep room.
		local bodyH = menu.panel.Size.Y.Offset - menu.headerPx() - UI.Arcade.window.pad - UI.Arcade.window.bodyGap
		layoutCard(bodyH < cardTop + UPGRADE_H + GAP + SELL_H + NOTE_H + 90)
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
	trove:Add(Theme.onColorsChanged(refreshAll))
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
			or what == "orbs"
		then
			refreshAll()
		end
	end))
	-- [v4] Orbs from drops: a short toast per pickup ("+1 Swirl Orb").
	trove:Add(StateEvents.on(E.Orbs, function(ev)
		local def = orbDef(ev.key)
		if def and type(ev.delta) == "number" and ev.delta > 0 then
			loot(Text.f("orbGained", ev.delta, def.name), def.icon)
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
