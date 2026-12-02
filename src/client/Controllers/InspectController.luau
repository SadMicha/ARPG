--!strict
-- Inspect (07 §3.3, ARCHITECTURE §6.25): tap any player in the hub to see their hero and looks.
-- Read-only: the hero viewport dressed in their looks, the 6 gear cards (UI/ItemInfo; a Legendary's
-- power line in orange), Power, title and a Founder / Supporter frame. No actions, no trading.
-- HubController opens it (tap on a character or its "Inspect" prompt); Request Inspect checks that
-- both players are in the hub and close enough.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Heroes = require(Shared.Config.Heroes)
local Shop = require(Shared.Config.Shop)
local Palette = require(Shared.Config.Palette)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local Menu = require(UIFolder.Menu)
local ItemInfo = require(UIFolder.ItemInfo)
local Text = require(UIFolder.Text)
local ListRow = require(UIFolder.ListRow)
local InfoPanel = require(UIFolder.InfoPanel)
local NamePlate = require(UIFolder.NamePlate)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 760
-- Wide windows list the six gear cards in one column (6 × CARD_H + 5 × GAP + the outline room =
-- 540 pt of body), so each name and its stat line get the card's full width.
local MENU_H = 642
local CARD_H = 82 -- the 72 pt slot inside the row rims; the stat line gets two 18 pt lines
local GEAR_EDGE = UI.Arcade.outlinePx -- room for the cards' Ink outline inside the scroll frame
local SCROLL_BAR = 6
local GAP = 8
local SPIN_SPEED = 0.5
local TILE = 72 -- the ItemSlot on each gear card
local PLATE_H = 96 -- the name plate under the hero (backpack.png "LEADER / Necromancer")
local ROW_RIM = UI.Arcade.Row.rimPx

local HERO_GLYPH: { [string]: string } = { brann = "🔨", mox = "🔧", vela = "🏹" }

local InspectController = {}

type GearCard = { frame: Frame, tile: ItemInfo.ItemTile, name: TextLabel, power: TextLabel, line: TextLabel }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu

local viewport: ViewportFrame
local viewCamera: Camera
local waitLabel: TextLabel
local nameLabel: TextLabel
local infoLabel: TextLabel
local titleLabel: TextLabel
local frameStroke: UIStroke
local frameBase = UI.Arcade.outlineSmallPx -- the hero panel's own outline width
local gearCards: { [string]: GearCard } = {}
local viewTrove = trove:Extend()

local token = 0
local model: Model? = nil
local modelHeight = 0
local angle = 0

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function toast(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.toast then
		HUD.toast(text, icon)
	end
end

local function cosmeticName(id: string?): string?
	local def = id and (Shop.Cosmetics :: any)[id]
	return if def then def.name else nil
end

local function cleanItem(raw: any): Types.Item?
	if type(raw) ~= "table" or type(raw.b) ~= "number" or type(raw.r) ~= "number" then
		return nil
	end
	local lines: { { number } } = {}
	if type(raw.s) == "table" then
		for _, l in raw.s do
			if type(l) == "table" and type(l[1]) == "number" and type(l[2]) == "number" then
				table.insert(lines, { l[1], l[2] })
			end
		end
	end
	return {
		id = tonumber(raw.id) or 0,
		b = raw.b,
		r = raw.r,
		il = tonumber(raw.il) or 1,
		s = lines,
		lp = tonumber(raw.lp),
	}
end

---------------------------------------------------------------------------------------------
-- Drawing

local function showModel(heroId: string, equipped: { [string]: string })
	viewTrove:Clean()
	model = nil
	local Shop_ = controller("ShopController")
	local m: Model? = if Shop_ and Shop_.cloneDressed then Shop_.cloneDressed(heroId, equipped) else nil
	if m == nil then
		waitLabel.Text = HERO_GLYPH[heroId] or Glyphs.ActionIcon.hero
		waitLabel.Visible = true
		return
	end
	waitLabel.Visible = false
	local _, box = m:GetBoundingBox()
	modelHeight = box.Y
	m:PivotTo(CFrame.new(0, box.Y / 2, 0) * CFrame.Angles(0, angle, 0))
	m.Parent = viewport
	viewTrove:Add(m)
	model = m
	local dist = math.max(box.Y, box.X) * 1.7 + 2
	viewCamera.CFrame = CFrame.lookAt(Vector3.new(0, box.Y * 0.6, -dist), Vector3.new(0, box.Y * 0.5, 0))
end

local function drawGear(gear: { [string]: any })
	for _, slot in Protocol.GearSlots do
		local card = gearCards[slot]
		local item = cleanItem(gear[slot])
		if item == nil then
			card.tile.placeholder(Glyphs.slotKey(slot), nil, false)
			card.tile.button.Selectable = false
			card.name.Text = Text.get("emptySlot")
			card.name.TextColor3 = Theme.Disabled
			card.power.Text = ""
			card.line.Text = ""
			continue
		end
		local rarityColor = Theme.rarityColor(item.r)
		card.tile.paint(item, false)
		card.tile.button.Selectable = false
		card.name.Text = (Theme.RarityMarkerText[item.r] or "") .. " " .. ItemInfo.name(item)
		card.name.TextColor3 = rarityColor
		card.power.Text = string.format("%s%d", Glyphs.ActionIcon.power, ItemInfo.power(item))
		local legendary = ItemInfo.legendary(item)
		if legendary then
			card.line.Text = (legendary :: any).text or ""
			card.line.TextColor3 = Theme.rarityColor(Protocol.Rarity.Legendary)
		else
			card.line.Text = table.concat(ItemInfo.statLines(item), "  ")
			card.line.TextColor3 = Theme.Text
		end
	end
end

local function drawView(view: { [string]: any })
	local heroId = if type(view.heroId) == "string" then view.heroId else Heroes.Starting
	local heroDef = (Heroes :: any)[heroId]
	local equipped: { [string]: string } = {}
	if type(view.equipped) == "table" then
		for k, v in view.equipped do
			if type(k) == "string" and type(v) == "string" then
				equipped[k] = v
			end
		end
	end
	nameLabel.Text = if type(view.name) == "string" then view.name else "?"
	infoLabel.Text = string.format(
		"%s %s  ·  %s  ·  %s%d",
		HERO_GLYPH[heroId] or "",
		if heroDef then Text.tr(heroDef.name) else heroId,
		Text.f("lvN", tonumber(view.level) or 1),
		Glyphs.ActionIcon.power,
		tonumber(view.power) or 0
	)
	local badges: { string } = {}
	local title = cosmeticName(equipped.title)
	if title then
		table.insert(badges, "“" .. title .. "”")
	end
	if view.founder == true then
		table.insert(badges, Text.get("founder"))
	end
	if view.supporter == true then
		table.insert(badges, Text.get("supporter"))
	end
	titleLabel.Text = table.concat(badges, "  ·  ")
	-- Supporter gold wins over Founder lilac; nobody else gets a frame color.
	frameStroke.Color = if view.supporter == true
		then Color.fromHex(Palette.Nameplate.supporter)
		elseif view.founder == true then Color.fromHex(Palette.Nameplate.founder)
		else Theme.Ink
	frameStroke.Thickness = if view.supporter == true or view.founder == true then 6 else frameBase
	drawGear(if type(view.gear) == "table" then view.gear else {})
	showModel(heroId, equipped)
end

local function clearView()
	nameLabel.Text = "…"
	infoLabel.Text = ""
	titleLabel.Text = ""
	frameStroke.Color = Theme.Ink
	frameStroke.Thickness = frameBase
	drawGear({})
	viewTrove:Clean()
	model = nil
	waitLabel.Text = "…"
	waitLabel.Visible = true
end

local function step(dt: number)
	local m = model
	if m == nil or Widgets.isReducedMotion() then
		return
	end
	angle = (angle + dt * SPIN_SPEED) % (2 * math.pi)
	m:PivotTo(CFrame.new(0, modelHeight / 2, 0) * CFrame.Angles(0, angle, 0))
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	menu = Menu.new({
		name = "Inspect",
		title = Text.get("actHero"),
		displayOrder = 14,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "hero",
	}, trove)

	-- The hero stands in the Bag's blue-slate gear panel (backpack.png) with a name plate under him;
	-- the panel's outline turns Founder / Supporter.
	local left = Widgets.inset(menu.body, "Hero", UDim2.new(0.36, -GAP, 1, 0), nil, "blue")
	frameStroke = left:FindFirstChildOfClass("UIStroke") :: UIStroke
	frameBase = frameStroke.Thickness
	local plate = Widgets.frame(left, "Plate", UDim2.new(1, -16, 0, PLATE_H), UDim2.new(0, 8, 1, -PLATE_H - 8))
	NamePlate.apply(plate)
	plate.ZIndex = 2

	local vp = Instance.new("ViewportFrame")
	vp.Name = "Viewport"
	vp.BackgroundTransparency = 1
	vp.Size = UDim2.new(1, 0, 1, -PLATE_H - 12)
	vp.Ambient = Color3.fromRGB(205, 205, 215)
	vp.LightColor = Color3.fromRGB(255, 244, 230)
	vp.Parent = left
	viewport = vp
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	cam.Parent = vp
	vp.CurrentCamera = cam
	viewCamera = cam
	vp.ZIndex = 2
	waitLabel = Widgets.label(vp, "Wait", "…", 60, UDim2.fromScale(1, 1), nil, true)

	-- The plate: a small grey caption without a stroke (hero · level · Power, like "LEADER"), the big
	-- stroked player name, then the gold title / Founder line.
	local plateRim = UI.Arcade.Plate.rimPx
	infoLabel = Widgets.label(plate, "Info", "", 18, UDim2.new(1, -12, 0, 24), UDim2.fromOffset(6, plateRim + 2), true)
	Widgets.noStroke(infoLabel)
	infoLabel.TextColor3 = NamePlate.Caption
	Widgets.fit(infoLabel, infoLabel.TextSize)
	nameLabel = Widgets.label(
		plate,
		"Name",
		"",
		math.floor(PLATE_H * 0.3),
		UDim2.new(1, -12, 0, 34),
		UDim2.fromOffset(6, plateRim + 26),
		true
	)
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.TextWrapped = false
	Widgets.fit(nameLabel, nameLabel.TextSize)
	titleLabel = Widgets.label(plate, "Title", "", 16, UDim2.new(1, -12, 0, 26), UDim2.new(0, 6, 1, -28), false)
	titleLabel.TextColor3 = InfoPanel.TextGold
	infoLabel.ZIndex = 3
	nameLabel.ZIndex = 3
	titleLabel.ZIndex = 3

	-- The gear list scrolls when it does not fit (full-screen phone windows).
	local right = Instance.new("ScrollingFrame")
	right.Name = "Gear"
	right.BackgroundTransparency = 1
	right.BorderSizePixel = 0
	right.Size = UDim2.fromScale(0.64, 1)
	right.Position = UDim2.fromScale(0.36, 0)
	right.CanvasSize = UDim2.new()
	right.AutomaticCanvasSize = Enum.AutomaticSize.Y
	right.ScrollingDirection = Enum.ScrollingDirection.Y
	right.ScrollBarThickness = SCROLL_BAR
	right.ScrollBarImageColor3 = Theme.Arcade.SlateTop
	right.Selectable = false
	right.Parent = menu.body
	local edge = Instance.new("UIPadding")
	edge.PaddingTop = UDim.new(0, GEAR_EDGE)
	edge.PaddingBottom = UDim.new(0, GEAR_EDGE)
	edge.PaddingLeft = UDim.new(0, GEAR_EDGE)
	edge.Parent = right
	local grid = Instance.new("UIGridLayout")
	local oneColumn = UDim2.new(1, -2 * GEAR_EDGE - SCROLL_BAR, 0, CARD_H)
	grid.CellSize = oneColumn
	grid.CellPadding = UDim2.fromOffset(GAP, GAP)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = right
	for i, slot in Protocol.GearSlots do
		-- Each gear card is a quests.png row (the kit's ListRow), the item slot at the left.
		local card = Widgets.frame(right, "Gear_" .. slot, UDim2.new(), nil, Theme.White)
		card.LayoutOrder = i
		Widgets.outline(card, true)
		ListRow.apply(card)
		local tile = ItemInfo.tile(card, "Tile", TILE)
		-- Inspect is read-only: the slot is a picture, not a button (no hover, no taps eaten).
		tile.button.Interactable = false
		tile.button.Size = UDim2.fromOffset(TILE, TILE)
		tile.button.AnchorPoint = Vector2.new(0, 0.5)
		tile.button.Position = UDim2.new(0, ROW_RIM + 4, 0.5, 0)
		tile.button.ZIndex = 3
		local x = TILE + ROW_RIM + 12
		local name =
			Widgets.label(card, "Name", "", 18, UDim2.new(1, -x - 64, 0, 26), UDim2.fromOffset(x, ROW_RIM + 2), true)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.TextWrapped = false
		name.ZIndex = 3
		local power = Widgets.label(
			card,
			"Power",
			"",
			18,
			UDim2.fromOffset(60, 26),
			UDim2.new(1, -64 - ROW_RIM, 0, ROW_RIM + 2),
			true
		)
		power.TextColor3 = InfoPanel.TextGold
		power.ZIndex = 3
		local line = Widgets.label(
			card,
			"Line",
			"",
			18,
			UDim2.new(1, -x - ROW_RIM - 4, 1, -ROW_RIM - 32),
			UDim2.fromOffset(x, ROW_RIM + 28),
			false
		)
		line.TextXAlignment = Enum.TextXAlignment.Left
		line.TextYAlignment = Enum.TextYAlignment.Top
		-- Two lines at the text floor; a longer stat list is cut with "…" inside the card.
		Widgets.fit(line, line.TextSize)
		line.ZIndex = 3
		gearCards[slot] = { frame = card, tile = tile, name = name, power = power, line = line }
	end

	-- Phones: stack the hero above the gear.
	trove:Add(menu.onLayout(function(compact: boolean)
		if compact then
			left.Size = UDim2.new(1, 0, 0.42, -GAP)
			right.Size = UDim2.fromScale(1, 0.58)
			right.Position = UDim2.fromScale(0, 0.42)
			grid.CellSize = UDim2.new(0.5, -GAP - GEAR_EDGE - SCROLL_BAR / 2, 0, CARD_H)
		else
			left.Size = UDim2.new(0.36, -GAP, 1, 0)
			right.Size = UDim2.fromScale(0.64, 1)
			right.Position = UDim2.fromScale(0.36, 0)
			grid.CellSize = oneColumn
		end
	end))
	trove:Add(menu.onClosed(function()
		token += 1
		viewTrove:Clean()
		model = nil
	end))
end

---------------------------------------------------------------------------------------------
-- Public API

function InspectController.open(userId: number)
	if type(userId) ~= "number" or userId ~= userId then
		return
	end
	if ClientState.isKilled("inspect") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not ClientState.inHub() then
		return -- hub only (07 §3.3)
	end
	-- One menu at a time: a fresh open replaces whatever is showing.
	if menu.isOpen() then
		menu.close()
	end
	menu.open()
	clearView()
	menu.openTrove:Connect(RunService.Heartbeat, step)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = menu.closeToy.button
	end
	token += 1
	local my = token
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.Inspect, userId)
		end)
		if my ~= token or not menu.isOpen() then
			return
		end
		if ok and type(result) == "table" and result.ok and type(result.data) == "table" then
			drawView(result.data)
		else
			local err = if ok and type(result) == "table" then result.err else nil
			toast((err and (UI.Errors :: any)[err]) or Text.get("tryAgain"))
			menu.close()
		end
	end)
end

function InspectController.close()
	menu.close()
end

function InspectController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function InspectController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function InspectController.Start()
	trove:Add(ClientState.onChanged(function(what: string)
		if not menu.isOpen() then
			return
		end
		local killed = what == "live" and ClientState.isKilled("inspect")
		if killed or (what == "room" and not ClientState.inHub()) then
			menu.close()
		end
	end))
	trove:Add(StateEvents.on(Protocol.StateEvent.Teleport, function()
		menu.close()
	end))
end

function InspectController.Destroy()
	menu.close()
	trove:Clean()
end

return InspectController
