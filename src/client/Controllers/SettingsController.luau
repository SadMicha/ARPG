--!strict
-- Settings (05 §5.5, §7; ARCHITECTURE §6.12) and the run "Leave" button.
--
--   * The gear in the HUD's top-right row (HUDController owns the row) opens the Settings menu
--     (UI/Menu: full screen on phones). Max 4 tabs
--     (UI.Settings.Tabs): Controls, Display, Accessibility ("Easy Play"), Loot. On/off rows are a
--     chunky On/Off toggle; every other row is a chunky step track (tap a step, or the value to
--     cycle). Each tab's rows are built once and only re-set afterwards. A change applies
--     locally at once and goes to the server through ClientState.setSetting, which validates and
--     saves it (values from UI.Settings.Choices / Ranges / opacitySteps).
--   * Accessibility holds the color-blind preset, fewer flashes (also calms UI motion), slow motion,
--     text size and the ⓘ word list (UI.Glossary, GDD §8). Controls lists the PC/console keys.
--   * Footer: the Beta label + the LiveConfig version when the server sends one.
--   * [v2] In any run (ClientState.zone() ~= nil) the HUD row's red Leave tile calls requestLeave:
--     one confirm (never a one-tap exit next to the thumbstick), then Request ReturnToHub: you keep
--     all loot and XP, the run goes on for the others (04 §7.1).

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Beta = require(Shared.Config.Beta)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Menu = require(UIFolder.Menu)
local Glyphs = require(UIFolder.Glyphs)
local Text = require(UIFolder.Text)
local ArcadeButton = require(UIFolder.ArcadeButton)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local Tabs = require(UIFolder.Tabs)

-- Layout (phone points; UIScale adapts them). Local constants, reported as contract gaps.
local ROW_H = 64 -- toggle rows
local STEP_ROW_H = 84 -- step-track rows (name + value line, then the track)
local TOGGLE_W = 140
local ROW_INSET = 4 -- row edge to its toggle (inside the 3 pt rim)
local TRACK_H = 34
local TAB_H = UI.Arcade.tabs.height
local FOOTER_H = 26
local GAP = 8
local ALLY_VFX_STEPS = { 1, 0.6, 0.3, 0 }
local KEY_ACTIONS = { "attack", "skill1", "skill2", "super", "dodge", "bag", "map", "hero" }
local KEY_NAMES: { [string]: string } = {
	attack = "actAttack",
	skill1 = "actSkill1",
	skill2 = "actSkill2",
	super = "actSuper",
	dodge = "actDodge",
	bag = "actBag",
	map = "actMap",
	hero = "actHero",
}

-- Measured looks (UI_STYLE §6; values in UI.MenuScreens / Palette.MenuScreens, sampled pixel by
-- pixel from the references). The kit's RewardCard has no rim, band or measured face and the kit
-- has no list row, so these pieces live here until the kit grows them (reported as a kit gap).

local MS = UI.MenuScreens
local MP = Palette.MenuScreens :: any
local Look = {}

-- A vertical ColorSequence from stop positions and hex colors.
function Look.sequence(stops: { number }, hexes: { string }): ColorSequence
	local points = {}
	for i, t in stops do
		points[i] = ColorSequenceKeypoint.new(t, Color.fromHex(hexes[i]))
	end
	return ColorSequence.new(points)
end

-- A quests.png list row on a plain frame: Ink outline, the measured 5-stop blue face with darker
-- ends, faint stripes, a darker bottom band and the light-blue rim (ConfirmDialog.rowRim, ZIndex
-- 2). Row content goes at ZIndex 3+.
function Look.row(frame: Frame)
	local gradient = Widgets.fill(frame, Theme.card("row"))
	gradient.Color = Look.sequence(MS.rowStops, MP.RowStops)
	if frame:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(frame)
	end
	Widgets.stripes(frame, MS.rowStripeTransparency)
	local edges = Widgets.frame(frame, "Edges", UDim2.fromScale(1, 1), nil, Color3.new())
	edges.ZIndex = 1
	local shade = Instance.new("UIGradient")
	shade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, MS.rowEdgeShade[1]),
		NumberSequenceKeypoint.new(0.5, MS.rowEdgeShade[2]),
		NumberSequenceKeypoint.new(1, MS.rowEdgeShade[3]),
	})
	shade.Parent = edges
	local band = Widgets.frame(
		frame,
		"BottomBand",
		UDim2.fromScale(1, MS.rowBandRatio),
		UDim2.fromScale(0, 1),
		Color.fromHex(MP.RowBand)
	)
	band.AnchorPoint = Vector2.new(0, 1)
	band.ZIndex = 1
	ConfirmDialog.rowRim(frame)
end

type Row = {
	kind: string, -- "cycle" | "glossary" | "keys"
	key: string?, -- Protocol.SettingKeys key
	label: string, -- Text key
	choices: { any }?,
	text: ((any) -> string)?,
	hidden: (() -> boolean)?,
}

local function percent(v: any): string
	return string.format("%d%%", math.floor((tonumber(v) or 0) * 100 + 0.5))
end

local function onOff(v: any): string
	return Text.get(if v then "on" else "off")
end

local function valueText(map: { [string]: string }): (any) -> string
	return function(v: any): string
		local key = map[tostring(v)]
		return if key then Text.get(key) else tostring(v)
	end
end

local choices = UI.Settings.Choices
local shakeText = valueText({ full = "valueFull", low = "valueLow", off = "off" })
local numbersText = valueText({ all = "valueAll", mine = "valueMine", off = "off" })
local sizeText = valueText({ S = "valueSmall", M = "valueMedium", L = "valueLarge" })
local colorText = valueText({
	off = "off",
	protanopia = "valueProtanopia",
	deuteranopia = "valueDeuteranopia",
	tritanopia = "valueTritanopia",
})

local function cycle(key: string, label: string, list: { any }, text: (any) -> string): Row
	return { kind = "cycle", key = key, label = label, choices = list, text = text }
end

-- Rows per tab id (UI.Settings.Tabs). uiScale shows twice on purpose: "UI size" in Display and
-- "Text size" in Easy Play are the same setting (05 §5.5 + §7), reachable where players look.
local ROWS: { [string]: { Row } } = {
	Controls = {
		cycle("buttonSize", "rowButtonSize", choices.buttonSize, sizeText),
		cycle("buttonOpacity", "rowButtonOpacity", UI.Settings.opacitySteps, percent),
		-- No "left-handed" row yet: the default thumbstick cannot move sides (HUDController).
		cycle("autoAttack", "rowAutoAttack", { false, true }, onOff),
		{ kind = "keys", label = "rowKeys" },
	},
	Display = {
		cycle("uiScale", "rowUiScale", UI.Settings.uiScaleSteps, percent),
		cycle("numbers", "rowNumbers", { "mine", "all", "off" }, numbersText),
		cycle("shake", "rowShake", { "full", "low", "off" }, shakeText),
		{ kind = "cycle", key = "batterySaver", label = "rowBatterySaver", choices = { false, true }, text = onOff },
		cycle("allyVfx", "rowAllyVfx", ALLY_VFX_STEPS, percent),
		cycle("music", "rowMusic", UI.Settings.volumeSteps, percent),
		cycle("sfx", "rowSfx", UI.Settings.volumeSteps, percent),
		cycle("ui", "rowUiSounds", UI.Settings.volumeSteps, percent),
	},
	Accessibility = {
		cycle("colorBlind", "rowColorBlind", choices.colorBlind, colorText),
		cycle("reduceFlashes", "rowReduceFlashes", { false, true }, onOff),
		cycle("slowMotion", "rowSlowMotion", { true, false }, onOff),
		cycle("uiScale", "rowTextSize", UI.Settings.uiScaleSteps, percent),
		{ kind = "glossary", label = "rowGlossary" },
	},
	Loot = {
		cycle("autoSell", "rowAutoSell", { true, false }, onOff),
		{
			kind = "cycle",
			key = "lootSweep",
			label = "rowLootSweep",
			choices = { true, false },
			text = onOff,
			hidden = function(): boolean
				return ClientState.isKilled("lootSweep")
			end,
		},
	},
}

local SettingsController = {}

-- One built row: `refresh` re-reads the setting; `visible` hides rows a kill switch removed.
type RowView = { row: Row, frame: GuiObject, refresh: () -> () }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local tabs: Tabs.Tabs
local list: ScrollingFrame
local footer: TextLabel
local leaveConfirm: ConfirmDialog.Dialog
local pages: { [string]: Frame } = {}
local rowViews: { RowView } = {}
local glossaryPage: Frame? = nil
local currentTab = UI.Settings.Tabs[1]
local showingGlossary = false
local leaving = false

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function playSound(key: string)
	local Audio = controller("AudioController")
	if Audio and Audio.play then
		Audio.play(key)
	end
end

local function current(key: string): any
	local p = ClientState.get()
	local value = if p then (p.settings :: any)[key] else nil
	if value == nil then
		value = (UI.Settings.Defaults :: any)[key]
	end
	return value
end

-- Battery Saver starts undecided (nil = from the device, 06 §5.3): show what is actually on.
local function batteryOn(): boolean
	local value = current("batterySaver")
	if value ~= nil then
		return value == true
	end
	local VFX = controller("VFXController")
	return VFX ~= nil and VFX.isBatterySaver ~= nil and VFX.isBatterySaver() == true
end

-- Pushes settings that need a call; HUD, Input and VFX read the rest live on "settings".
local function applyLocal(key: string, value: any)
	if key == "music" or key == "sfx" or key == "ui" then
		local Audio = controller("AudioController")
		local p = ClientState.get()
		if Audio and Audio.setVolumes and p then
			Audio.setVolumes(p.settings.music, p.settings.sfx, p.settings.ui)
		end
	elseif key == "batterySaver" then
		local VFX = controller("VFXController")
		if VFX and VFX.setBatterySaver then
			VFX.setBatterySaver(value == true)
		end
	elseif key == "uiScale" then
		Scale.setUserScale(tonumber(value) or 1)
	elseif key == "colorBlind" then
		Theme.setColorBlind(if type(value) == "string" then value else "off")
	elseif key == "reduceFlashes" then
		Widgets.setReducedMotion(value == true)
	end
end

-- The value words of a row ("75%", "Red weak", "Auto (On)").
local function valueWord(row: Row): string
	local key = row.key :: string
	local valueFn = row.text :: (any) -> string
	if key == "batterySaver" then
		return if current(key) == nil
			then string.format("%s (%s)", Text.get("auto"), onOff(batteryOn()))
			else onOff(batteryOn())
	end
	return valueFn(current(key))
end

local function refreshRows()
	for _, view in rowViews do
		view.refresh()
	end
end

-- Index of the current value in the row's choices (numbers match the nearest step).
local function currentIndex(row: Row): number?
	local key = row.key :: string
	local choiceList = row.choices :: { any }
	local value = current(key)
	local index = table.find(choiceList, value)
	if index == nil and type(value) == "number" then
		local best = math.huge
		for i, c in choiceList do
			local d = math.abs((c :: number) - value)
			if d < best then
				best, index = d, i
			end
		end
	end
	return index
end

-- Next choice after the current value.
local function nextChoice(row: Row): any
	local choiceList = row.choices :: { any }
	if row.key == "batterySaver" then
		return not batteryOn()
	end
	return choiceList[((currentIndex(row) or 0) % #choiceList) + 1]
end

local function setValue(row: Row, value: any)
	local key = row.key :: string
	playSound("UIClick")
	ClientState.setSetting(key, value)
	applyLocal(key, value)
	refreshRows()
end

-- A row strip like the quests.png rows (Look.row): the row name on the left, sized like the
-- reference row titles (UI.MenuScreens.rowTitleRatio of a toggle row).
local function rowFrame(parent: Instance, order: number, height: number, name: string): (Frame, TextLabel)
	local frame = Widgets.frame(parent, "Row" .. order, UDim2.new(1, -12, 0, height))
	frame.LayoutOrder = order
	Look.row(frame)
	local label = Widgets.label(
		frame,
		"Name",
		name,
		math.floor(ROW_H * MS.rowTitleRatio + 0.5),
		UDim2.new(0.55, -14, 0, ROW_H - 4),
		UDim2.fromOffset(14, 2),
		true
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = false
	label.ZIndex = 3
	Widgets.fit(label, label.TextSize)
	return frame, label
end

local function isToggle(row: Row): boolean
	local c = row.choices
	return c ~= nil and #c == 2 and type(c[1]) == "boolean" and type(c[2]) == "boolean"
end

-- Chunky On/Off toggle: green "On" / grey "Off" (Auto (On) for an undecided Battery Saver).
local function buildToggle(parent: Instance, order: number, row: Row): RowView
	local frame = rowFrame(parent, order, ROW_H, Text.get(row.label))
	local toggle = ArcadeButton.new(frame, {
		name = "Toggle",
		size = UDim2.fromOffset(TOGGLE_W, ROW_H - 2 * ROW_INSET),
		position = UDim2.new(1, -TOGGLE_W - ROW_INSET - 4, 0, ROW_INSET),
		variant = "grey",
		text = "",
		textPx = 22,
	})
	toggle.button.ZIndex = 3
	trove:Connect(toggle.button.Activated, function()
		setValue(row, nextChoice(row))
	end)
	local function refresh()
		local on = if row.key == "batterySaver" then batteryOn() else current(row.key :: string) == true
		toggle.setText(valueWord(row))
		toggle.setVariant(if on then "green" else "grey")
	end
	refresh()
	return { row = row, frame = frame, refresh = refresh }
end

-- Chunky step track: one square block per choice, each built like the reference buttons (Ink
-- outline, light bevel, even gradient, dark bottom band: Widgets.toyButton): green when lit, grey
-- when not. Ordered choices (numbers, S/M/L) fill up to the value like a slider; named choices
-- (color help, shake) light only the chosen block. Tapping the value word cycles, so the row still
-- works as one big button.
local function buildSteps(parent: Instance, order: number, row: Row): RowView
	local frame = rowFrame(parent, order, STEP_ROW_H, Text.get(row.label))
	local choiceList = row.choices :: { any }
	local ordered = type(choiceList[1]) == "number" or row.key == "buttonSize"
	local value = Instance.new("TextButton")
	value.Name = "Value"
	value.Text = ""
	value.BackgroundTransparency = 1
	value.Size = UDim2.new(0.45, -8, 0, ROW_H - 26)
	value.Position = UDim2.new(0.55, 0, 0, 4)
	value.ZIndex = 3
	value.Parent = frame
	local valueLabel = Widgets.label(value, "Text", "", 22, UDim2.fromScale(1, 1), nil, true)
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	valueLabel.TextColor3 = Theme.Arcade.GoldText
	valueLabel.TextWrapped = false
	Widgets.fit(valueLabel, valueLabel.TextSize)
	trove:Connect(value.Activated, function()
		setValue(row, nextChoice(row))
	end)

	local track = Widgets.frame(frame, "Track", UDim2.new(1, -28, 0, TRACK_H), UDim2.new(0, 14, 1, -TRACK_H - 10))
	track.ZIndex = 3
	local gap = MS.stepGap
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, gap)
	layout.Parent = track
	local n = #choiceList
	local steps: { Widgets.ToyButton } = {}
	for i, choice in choiceList do
		local step = Widgets.toyButton(
			track,
			"Step" .. i,
			UDim2.new(1 / n, -gap + gap / n, 1, 0),
			nil,
			Theme.variant("grey").top,
			"",
			18
		)
		step.button.LayoutOrder = i
		step.setVariant("grey")
		steps[i] = step
		trove:Connect(step.button.Activated, function()
			setValue(row, choice)
		end)
	end

	-- setVariant repaints itself on a color-blind change (the green moves to teal).
	local function refresh()
		valueLabel.Text = valueWord(row)
		local index = currentIndex(row) or 0
		for i, step in steps do
			local lit = if ordered then i <= index else i == index
			step.setVariant(if lit then "green" else "grey")
		end
	end
	refresh()
	return { row = row, frame = frame, refresh = refresh }
end

-- A big full-width ArcadeButton row (the ⓘ word list, ◀ Back).
local function buildLinkButton(
	parent: Instance,
	order: number,
	text: string,
	variant: string
): ArcadeButton.ArcadeButton
	local b = ArcadeButton.new(parent, {
		name = "Row" .. order,
		size = UDim2.new(1, -12, 0, ROW_H),
		variant = variant,
		text = text,
		textPx = 22,
	})
	b.button.LayoutOrder = order
	return b
end

local function addLine(parent: Instance, order: number, text: string, textPx: number, color: Color3?): TextLabel
	local l = Widgets.label(parent, "Line" .. order, text, textPx, UDim2.new(1, -12, 0, 0), nil, false)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	if color then
		l.TextColor3 = color
	end
	return l
end

local function newPage(name: string): Frame
	local page = Widgets.frame(list, name, UDim2.fromScale(1, 0))
	page.AutomaticSize = Enum.AutomaticSize.Y
	page.Visible = false
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, GAP)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Parent = page
	return page
end

-- An inner info panel like prestige.png's (ConfirmDialog.infoBox); the lines stack in a content
-- frame so the panel's rim stays out of the list layout.
local function infoPanel(parent: Instance, name: string, order: number, padding: number): (Frame, Frame)
	local box = ConfirmDialog.infoBox(parent, name, UDim2.new(1, -12, 0, 0))
	box.AutomaticSize = Enum.AutomaticSize.Y
	box.LayoutOrder = order
	local content = Widgets.frame(box, "Content", UDim2.fromScale(1, 0))
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.ZIndex = 3
	Widgets.padding(content, UI.DialogPanels.infoRimPx + 9)
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, padding)
	layout.Parent = content
	return box, content
end

local showTab: (tab: string) -> ()

-- ⓘ word list (GDD §8): every player-facing word with one short line, never scrolls sideways.
-- Built once on first open; info panels (prestige.png) with a gold word and a white line.
local function showGlossary()
	showingGlossary = true
	for _, page in pages do
		page.Visible = false
	end
	local page = glossaryPage
	if page == nil then
		local made = newPage("Glossary")
		local back = buildLinkButton(made, 0, "◀ " .. Text.get("back"), "grey")
		trove:Connect(back.button.Activated, function()
			playSound("UIClick")
			showTab(currentTab)
		end)
		for i, entry in UI.Glossary do
			local _, card = infoPanel(made, "Word" .. i, i, 0)
			local word = Widgets.label(card, "Word", Text.tr(entry.word), 22, UDim2.fromScale(1, 0), nil, true)
			word.AutomaticSize = Enum.AutomaticSize.Y
			word.TextXAlignment = Enum.TextXAlignment.Left
			word.TextColor3 = Theme.Arcade.GoldText
			word.ZIndex = 3
			local line = Widgets.label(card, "Text", Text.tr(entry.text), 18, UDim2.fromScale(1, 0), nil, false)
			line.AutomaticSize = Enum.AutomaticSize.Y
			line.TextXAlignment = Enum.TextXAlignment.Left
			line.LayoutOrder = 1
			line.ZIndex = 3
		end
		glossaryPage = made
		page = made
	end
	assert(page ~= nil, "unreachable")
	page.Visible = true
	list.CanvasPosition = Vector2.zero
end

-- Read-only list: the keys live in InputController (rebinding is not exposed yet; contract gap).
local function addKeys(parent: Instance, order: number): number
	local _, box = infoPanel(parent, "Keys", order, 4)
	addLine(box, 0, Text.get("keysHeader"), 20, Theme.Arcade.GoldText)
	for i, action in KEY_ACTIONS do
		local pc = Glyphs.keyFor(action, "KeyboardMouse") or "-"
		local pad = Glyphs.keyFor(action, "Gamepad") or "-"
		addLine(box, i, Text.f("keyRow", Text.get(KEY_NAMES[action]), pc, pad), 18)
	end
	return order + 1
end

-- Builds a tab's page once (rows, toggles, tracks); later visits only re-set it.
local function buildPage(tab: string): Frame
	local page = newPage(tab)
	local order = 1
	local rows: { Row } = ROWS[tab] or {}
	for _, row in rows do
		if row.kind == "keys" then
			order = addKeys(page, order)
		elseif row.kind == "glossary" then
			local b = buildLinkButton(page, order, Text.get(row.label), "blue")
			trove:Connect(b.button.Activated, function()
				playSound("UIClick")
				showGlossary()
			end)
			order += 1
		else
			local view = if isToggle(row) or row.key == "batterySaver"
				then buildToggle(page, order, row)
				else buildSteps(page, order, row)
			table.insert(rowViews, view)
			order += 1
		end
	end
	pages[tab] = page
	return page
end

-- Rows a kill switch removed (Loot Sweep) stay built but hidden.
local function refreshHidden()
	for _, view in rowViews do
		local hidden = view.row.hidden
		view.frame.Visible = not (hidden and hidden())
	end
end

showTab = function(tab: string)
	currentTab = tab
	showingGlossary = false
	tabs.select(tab)
	if glossaryPage then
		glossaryPage.Visible = false
	end
	local page = pages[tab] or buildPage(tab)
	for id, p in pages do
		p.Visible = id == tab
	end
	page.Visible = true
	refreshHidden()
	refreshRows()
	list.CanvasPosition = Vector2.zero
end

local function refreshFooter()
	local live = ClientState.liveConfig()
	local version = tonumber(live and live.version)
	local label = if Beta.IsBeta then Text.tr(Beta.Label) else ""
	footer.Text = if version and version > 0 then Text.f("footerVersion", label, version) else label
end

local function buildMenu()
	menu = Menu.new({
		name = "Settings",
		title = Text.get("settings"),
		displayOrder = 13,
		width = 620,
		height = 580,
		controller = controller,
		icon = "settings",
	}, trove)

	local defs: { Tabs.TabDef } = {}
	for _, id in UI.Settings.Tabs do
		table.insert(defs, { id = id, text = Text.get("tab" .. id) })
	end
	tabs = Tabs.new(menu.body, { name = "Tabs", tabs = defs, size = UDim2.new(1, 0, 0, TAB_H) })
	trove:Add(tabs.onChanged(function(id: string)
		if id ~= currentTab or showingGlossary then
			playSound("UIClick")
			showTab(id)
		end
	end))

	list = Instance.new("ScrollingFrame")
	list.Name = "Rows"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 6
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.Size = UDim2.new(1, 0, 1, -(TAB_H + GAP + FOOTER_H))
	list.Position = UDim2.fromOffset(0, TAB_H + GAP)
	list.Parent = menu.body
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Parent = list
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.Parent = list

	footer = Widgets.label(menu.body, "Footer", "", 16, UDim2.new(1, 0, 0, FOOTER_H), UDim2.new(0, 0, 1, -FOOTER_H))
	footer.TextColor3 = Theme.Disabled
	footer.TextXAlignment = Enum.TextXAlignment.Right
end

-- Leaving a run: Request ReturnToHub (the TravelFailed "Try again" re-sends it).
local function leave()
	if leaving then
		return
	end
	leaving = true
	local HUD = controller("HUDController")
	if HUD and HUD.setTravelRetry then
		HUD.setTravelRetry(leave)
	end
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.ReturnToHub, nil)
		end)
		leaving = false
		if not ok or type(result) ~= "table" or not result.ok then
			local err = if ok and type(result) == "table" then result.err else nil
			if HUD and HUD.toast then
				HUD.toast(Text.tr((UI.Errors :: any)[err] or UI.Toasts.teleportFail))
			end
		end
	end)
end

local function inRun(): boolean
	return ClientState.zone() ~= nil and not ClientState.inHub()
end

-- Settings that act outside this screen are applied once the profile arrives.
local function syncFromProfile()
	Scale.setUserScale(tonumber(current("uiScale")) or 1)
	Theme.setColorBlind(tostring(current("colorBlind") or "off"))
	Widgets.setReducedMotion(current("reduceFlashes") == true)
	refreshRows()
end

---------------------------------------------------------------------------------------------
-- Public API

-- Extension (contract gap): open on a tab ("Controls" | "Display" | "Accessibility" | "Loot").
function SettingsController.open(tab: string?)
	if not menu.open() then
		return
	end
	showTab(if tab and ROWS[tab] then tab else currentTab)
	refreshFooter()
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = tabs.buttons[currentTab].button
	end
end

function SettingsController.close()
	menu.close()
end

function SettingsController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

-- Extension (contract gap): the HUD's red Leave tile. Asks once, then returns to the hub.
function SettingsController.requestLeave()
	if not inRun() or leaving then
		return
	end
	playSound("UIClick")
	leaveConfirm.show({
		text = Glyphs.ActionIcon.portal .. " " .. Text.get("leaveConfirm"),
		yes = Text.get("leave"),
		no = Text.get("stay"),
		yesVariant = "red",
	}, leave)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function SettingsController.Init(reg: Types.Registry)
	registry = reg
	-- Only the Leave confirm lives on this canvas: above the HUD, overlays and menus.
	local gui, canvas, stopScale = Widgets.screenGui("Settings", 17)
	trove:Add(stopScale)
	trove:Add(gui)
	buildMenu()
	leaveConfirm = ConfirmDialog.new(canvas, trove)
end

function SettingsController.Start()
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "profile" then
			syncFromProfile()
		elseif (what == "room" or what == "zone") and not inRun() then
			leaveConfirm.hide()
		elseif what == "live" then
			refreshFooter()
			if menu.isOpen() and not showingGlossary then
				showTab(currentTab) -- a killed Loot Sweep hides its row
			end
		elseif what == "settings" then
			refreshRows()
		end
	end))
	if ClientState.get() then
		syncFromProfile()
	end
	if RunService:IsStudio() then
		for _, problem in Text.check() do
			warn("[Text] may not fit when translated:", problem)
		end
	end
end

function SettingsController.Destroy()
	menu.close()
	trove:Clean()
end

return SettingsController
