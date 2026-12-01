--!strict
-- Settings (05 §5.5, §7; ARCHITECTURE §6.12) and the run "Leave" button.
--
--   * A gear next to the Bag opens the Settings menu (UI/Menu: full screen on phones). Max 4 tabs
--     (UI.Settings.Tabs): Controls, Display, Accessibility ("Easy Play"), Loot. Every row is one
--     big button that cycles through its choices (kid-friendly: no sliders). A change applies
--     locally at once and goes to the server through ClientState.setSetting, which validates and
--     saves it (values from UI.Settings.Choices / Ranges / opacitySteps).
--   * Accessibility holds the color-blind preset, fewer flashes (also calms UI motion), slow motion,
--     text size and the ⓘ word list (UI.Glossary, GDD §8). Controls lists the PC/console keys.
--   * Footer: the Beta label + the LiveConfig version when the server sends one.
--   * [v2] In any run (ClientState.zone() ~= nil) a "Leave" button invokes Request ReturnToHub: you
--     keep all loot and XP, the run goes on for the others (04 §7.1).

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
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Menu = require(UIFolder.Menu)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local Text = require(UIFolder.Text)

-- Layout (phone points; UIScale adapts them). Local constants, reported as contract gaps.
local EDGE = 16
local GEAR = 56
local BAG_SIZE = 72 -- the HUD Bag button sits in the top-right corner; the gear goes left of it
local ROW_H = 54
local TAB_H = 48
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

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local tabBar: Frame
local list: ScrollingFrame
local footer: TextLabel
local leaveToy: Widgets.ToyButton
local gearToy: Widgets.ToyButton
local tabToys: { [string]: Widgets.ToyButton } = {}
local rowToys: { { row: Row, toy: Widgets.ToyButton } } = {}
local contentTrove: Trove.Trove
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

local function rowText(row: Row): string
	local label = Text.get(row.label)
	if row.kind ~= "cycle" or row.key == nil or row.text == nil then
		return label
	end
	local key = row.key :: string
	local valueFn = row.text :: (any) -> string
	local shown = if key == "batterySaver"
		then (if current(key) == nil
			then string.format("%s (%s)", Text.get("auto"), onOff(batteryOn()))
			else onOff(batteryOn()))
		else valueFn(current(key))
	return Text.f("rowValue", label, shown)
end

local function refreshRows()
	for _, entry in rowToys do
		entry.toy.setText(rowText(entry.row))
	end
end

-- Next choice after the current value (numbers match the nearest step).
local function nextChoice(row: Row): any
	local key = row.key :: string
	local list = row.choices :: { any }
	if key == "batterySaver" then
		return not batteryOn()
	end
	local value = current(key)
	local index = table.find(list, value)
	if index == nil and type(value) == "number" then
		local best = math.huge
		for i, c in list do
			local d = math.abs((c :: number) - value)
			if d < best then
				best, index = d, i
			end
		end
	end
	return list[((index or 0) % #list) + 1]
end

local function addRowButton(order: number, row: Row, color: Color3): Widgets.ToyButton
	local toy = Widgets.toyButton(list, "Row" .. order, UDim2.new(1, -12, 0, ROW_H), nil, color, rowText(row), 22)
	toy.button.LayoutOrder = order
	toy.label.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(toy.label)
	contentTrove:Add(toy.button)
	return toy
end

local function addLine(order: number, text: string, textPx: number, color: Color3?): TextLabel
	local l = Widgets.label(list, "Line" .. order, text, textPx, UDim2.new(1, -12, 0, 0), nil, false)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	if color then
		l.TextColor3 = color
	end
	contentTrove:Add(l)
	return l
end

local showTab: (tab: string) -> ()

-- ⓘ word list (GDD §8): every player-facing word with one short line, never scrolls sideways.
local function showGlossary()
	showingGlossary = true
	contentTrove:Clean()
	table.clear(rowToys)
	local back = addRowButton(0, { kind = "back", label = "back" }, Theme.Parchment)
	IconText.set(back.label, "arrowLeft", Text.get("back"))
	contentTrove:Connect(back.button.Activated, function()
		playSound("UIClick")
		showTab(currentTab)
	end)
	for i, entry in UI.Glossary do
		local card = Widgets.frame(list, "Word" .. i, UDim2.new(1, -12, 0, 0), nil, Theme.Parchment)
		card.AutomaticSize = Enum.AutomaticSize.Y
		card.LayoutOrder = i
		Widgets.corner(card, 0.15)
		Widgets.padding(card, 8)
		local stack = Instance.new("UIListLayout")
		stack.SortOrder = Enum.SortOrder.LayoutOrder
		stack.Parent = card
		local word = Widgets.label(card, "Word", Text.tr(entry.word), 22, UDim2.fromScale(1, 0), nil, true)
		word.AutomaticSize = Enum.AutomaticSize.Y
		word.TextXAlignment = Enum.TextXAlignment.Left
		word.TextColor3 = Theme.TextOnParchment
		Widgets.noStroke(word)
		local line = Widgets.label(card, "Text", Text.tr(entry.text), 18, UDim2.fromScale(1, 0), nil, false)
		line.AutomaticSize = Enum.AutomaticSize.Y
		line.TextXAlignment = Enum.TextXAlignment.Left
		line.TextColor3 = Theme.TextOnParchment
		line.LayoutOrder = 1
		Widgets.noStroke(line)
		contentTrove:Add(card)
	end
	list.CanvasPosition = Vector2.zero
end

-- Read-only list: the keys live in InputController (rebinding is not exposed yet; contract gap).
local function addKeys(order: number): number
	addLine(order, Text.get("keysHeader"), 20, Theme.Cyan)
	for i, action in KEY_ACTIONS do
		local pc = Glyphs.keyFor(action, "KeyboardMouse") or "-"
		local pad = Glyphs.keyFor(action, "Gamepad") or "-"
		addLine(order + i, Text.f("keyRow", Text.get(KEY_NAMES[action]), pc, pad), 18)
	end
	return order + #KEY_ACTIONS + 1
end

showTab = function(tab: string)
	currentTab = tab
	showingGlossary = false
	contentTrove:Clean()
	table.clear(rowToys)
	for id, toy in tabToys do
		local active = id == tab
		toy.setColor(if active then Theme.Cyan else Theme.Parchment)
		toy.stroke.Thickness = if active then 4 else Theme.StrokePx
	end
	local order = 1
	local rows: { Row } = ROWS[tab] or {}
	for _, row in rows do
		if row.hidden and (row.hidden :: () -> boolean)() then
			continue
		end
		if row.kind == "keys" then
			order = addKeys(order)
		elseif row.kind == "glossary" then
			local toy = addRowButton(order, row, Theme.Gold)
			contentTrove:Connect(toy.button.Activated, function()
				playSound("UIClick")
				showGlossary()
			end)
			order += 1
		else
			local toy = addRowButton(order, row, Theme.Parchment)
			table.insert(rowToys, { row = row, toy = toy })
			contentTrove:Connect(toy.button.Activated, function()
				local key = row.key :: string
				local value = nextChoice(row)
				playSound("UIClick")
				ClientState.setSetting(key, value)
				applyLocal(key, value)
				refreshRows()
			end)
			order += 1
		end
	end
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
		icon = "settings",
		displayOrder = 13,
		width = 560,
		height = 560,
		controller = controller,
	}, trove)
	contentTrove = trove:Extend()

	tabBar = Widgets.frame(menu.body, "Tabs", UDim2.new(1, 0, 0, TAB_H))
	local tabs = UI.Settings.Tabs
	for i, id in tabs do
		local toy = Widgets.toyButton(
			tabBar,
			id,
			UDim2.new(1 / #tabs, -GAP, 1, 0),
			UDim2.new((i - 1) / #tabs, GAP / 2, 0, 0),
			Theme.Parchment,
			Text.get("tab" .. id),
			20
		)
		toy.label.TextColor3 = Theme.Ink
		Widgets.noStroke(toy.label)
		tabToys[id] = toy
		trove:Connect(toy.button.Activated, function()
			playSound("UIClick")
			showTab(id)
		end)
	end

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
	layout.Padding = UDim.new(0, GAP)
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

local function buildGear(canvas: Frame)
	if Widgets.hasSkin() then
		gearToy = Widgets.navButton(
			canvas,
			"SettingsGear",
			GEAR,
			UDim2.new(1, -EDGE - BAG_SIZE - 16 - GEAR, 0, EDGE + 18),
			Theme.Light,
			"settings"
		)
	else
		gearToy = Widgets.toyButton(
			canvas,
			"SettingsGear",
			UDim2.fromOffset(GEAR, GEAR),
			UDim2.new(1, -EDGE - BAG_SIZE - 12 - GEAR, 0, EDGE + 8),
			Theme.Parchment,
			"⚙️",
			30,
			true
		)
		Widgets.setIcon(gearToy.label, "settings", 0.8)
	end
	trove:Connect(gearToy.button.Activated, function()
		if menu.isOpen() then
			menu.close()
		else
			SettingsController.open()
		end
	end)
end

local function buildLeave(canvas: Frame)
	leaveToy = Widgets.toyButton(
		canvas,
		"Leave",
		UDim2.fromOffset(150, ROW_H),
		UDim2.new(0, EDGE, 1, -EDGE - ROW_H - 4),
		Theme.Parchment,
		Text.get("leave"),
		24,
		nil,
		true
	)
	leaveToy.label.TextColor3 = Theme.TextOnParchment
	leaveToy.button.Visible = false
	local function leave()
		if leaving then
			return
		end
		leaving = true
		local HUD = controller("HUDController")
		if HUD and HUD.setTravelRetry then
			HUD.setTravelRetry(leave) -- TravelFailed "Try again" re-sends this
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
	trove:Connect(leaveToy.button.Activated, leave)
end

-- The Leave button belongs to runs only (never the hub, the prologue or the ending scene).
local function refreshLeave()
	leaveToy.button.Visible = ClientState.zone() ~= nil and not ClientState.inHub()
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
		GuiService.SelectedObject = tabToys[currentTab].button
	end
end

function SettingsController.close()
	menu.close()
end

function SettingsController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function SettingsController.Init(reg: Types.Registry)
	registry = reg
	local gui, canvas, stopScale = Widgets.screenGui("Settings", 6) -- the HUD gear: under every menu
	trove:Add(stopScale)
	trove:Add(gui)
	buildMenu()
	buildGear(canvas)
	buildLeave(canvas)
end

function SettingsController.Start()
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "profile" then
			syncFromProfile()
		elseif what == "room" or what == "zone" then
			refreshLeave()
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
	refreshLeave()
	if RunService:IsStudio() then
		for _, problem in Text.check() do
			warn("[Text] may not fit in DE/PT/ES:", problem)
		end
	end
end

function SettingsController.Destroy()
	menu.close()
	trove:Clean()
end

return SettingsController
