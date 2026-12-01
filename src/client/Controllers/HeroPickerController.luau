--!strict
-- The Hero station screen (05 §5.2, 02 §1.2 / §5; ARCHITECTURE §6.14): your 4 buttons with their
-- names, ✦ per picked Spark and "! Spark" on waiting ones (opens SparkController), the Special line,
-- **Change Sparks** (free Respec, hub only) and **Switch hero**: one card per hero in
-- Heroes.Order. A new hero is locked until any hero reaches Heroes.SecondHeroStartLevel and says
-- so; once reachable it "Starts at level 6". One tap switches (Intent SwitchHero); the server
-- checks hub + station range. First open = Simple Mode: the one useful action glows, then
-- "firstOpen:hero" is acked.
--
-- [v3] All three launch heroes are playable: Vela joins at L6 like Mox (★★ shown on her card, the
-- difficulty from Config/Heroes). The viewport wears the equipped skin for the active hero
-- (cosmetics.equipped["skin:<hero>"]). Every word comes from UI/Text.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Heroes = require(Shared.Config.Heroes)
local Skills = require(Shared.Config.Skills)
local SparksConfig = require(Shared.Config.Sparks)
local Palette = require(Shared.Config.Palette)
local UI = require(Shared.Config.UI)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local Menu = require(UIFolder.Menu)
local HeroViewport = require(UIFolder.HeroViewport)
local Text = require(UIFolder.Text)

-- Local layout constants (not in Config/UI; reported as contract gaps).
local VIEW_W = 220
local GAP = 12
local SECTION_H = 28
local TILE_H = 118
local SPARK_BTN_H = 36
local HERO_CARD_H = 96
local NARROW = 640 -- below this panel width the hero viewport hides to give the buttons room
local SKILL_SLOTS = { "attack", "skill1", "skill2", "super" }
local MAX_STARS = 3

local HeroPickerController = {}

type SkillTile = {
	slot: string,
	toy: Widgets.ToyButton,
	icon: TextLabel,
	name: TextLabel,
	badge: TextLabel,
	sparkToy: Widgets.ToyButton,
}

type HeroCardView = {
	heroId: string,
	toy: Widgets.ToyButton,
	icon: TextLabel,
	name: TextLabel,
	status: TextLabel,
}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local viewport: HeroViewport.View
local column: ScrollingFrame
local tiles: { SkillTile } = {}
local detail: TextLabel
local specialLabel: TextLabel
local specialSparkToy: Widgets.ToyButton
local respecToy: Widgets.ToyButton
local heroCards: { HeroCardView } = {}

local selectedSlot = "attack"
local switchingTo: string? = nil -- SwitchHero sent, waiting for HeroSwitched
local switchingIsNew = false -- that hero had no save yet (the server creates it at L6)
local refresh: () -> () -- forward declaration (build-time handlers call it)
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

local function activeHeroId(): string
	local profile = ClientState.get()
	return if profile then profile.activeHero else Heroes.Starting
end

local function heroDef(heroId: string): any
	return (Heroes :: any)[heroId]
end

local function highestHeroLevel(): number
	local profile = ClientState.get()
	local best = ClientState.stats.level
	if profile then
		for _, hero in profile.heroes do
			best = math.max(best, hero.level)
		end
	end
	return best
end

local function pickOf(slot: string): string?
	local hero = ClientState.hero()
	local pick = hero and hero.sparks[slot]
	return if pick == "A" or pick == "B" then pick else nil
end

local function sparkOption(slot: string): Types.SparkOption?
	local defs = (SparksConfig :: any)[activeHeroId()]
	local def = defs and defs[slot]
	local pick = pickOf(slot)
	if def == nil or pick == nil then
		return nil
	end
	return def[pick]
end

local function isWaiting(slot: string): boolean
	return table.find(ClientState.sparkOffer(), slot) ~= nil and pickOf(slot) == nil
end

local function anyPick(): boolean
	for _, slot in Protocol.SparkSlots do
		if pickOf(slot) then
			return true
		end
	end
	return false
end

local function skillDef(slot: string): any
	local def = heroDef(activeHeroId())
	local id = def and def.skills and def.skills[slot]
	return id and (Skills :: any)[id]
end

local function showViewport()
	local profile = ClientState.get()
	local heroId = activeHeroId()
	viewport.show(heroId, HeroViewport.skinFor(profile and profile.cosmetics, heroId))
end

local function stars(heroId: string): string
	local def = heroDef(heroId)
	local filled = math.clamp(if def then def.difficulty or 1 else 1, 1, MAX_STARS)
	return string.rep(Glyphs.ActionIcon.star, filled) .. string.rep(Glyphs.ActionIcon.starEmpty, MAX_STARS - filled)
end

local function openSpark(slot: string)
	local Spark = controller("SparkController")
	if Spark and Spark.open then
		Spark.open(slot)
	end
end

local function stopGlow()
	if stopSimpleGlow then
		stopSimpleGlow()
		stopSimpleGlow = nil
	end
end

---------------------------------------------------------------------------------------------
-- Build

local function sectionLabel(text: string, order: number): TextLabel
	local l = Widgets.label(column, "Section" .. order, text, 20, UDim2.new(1, -8, 0, SECTION_H), nil, true)
	l.LayoutOrder = order
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3 = Theme.Cyan
	return l
end

local function buildTiles(order: number)
	local row = Widgets.frame(column, "Buttons", UDim2.new(1, -8, 0, TILE_H + SPARK_BTN_H + 6))
	row.LayoutOrder = order
	for i, slot in SKILL_SLOTS do
		local x = (i - 1) * 0.25
		local toy = Widgets.toyButton(
			row,
			slot,
			UDim2.new(0.25, -GAP, 0, TILE_H),
			UDim2.new(x, GAP / 2, 0, 0),
			Theme.Parchment,
			"",
			18
		)
		toy.label.Visible = false
		local icon = Widgets.label(toy.face, "Icon", "", 34, UDim2.new(1, 0, 0, 48), UDim2.fromOffset(0, 8), true)
		icon.ZIndex = 3
		local name = Widgets.label(toy.face, "Name", "", 18, UDim2.new(1, -8, 0, 44), UDim2.fromOffset(4, 58), true)
		name.TextColor3 = Theme.TextOnParchment
		name.ZIndex = 3
		Widgets.noStroke(name)
		local badge = Widgets.label(toy.face, "Spark", "", 22, UDim2.fromOffset(28, 28), UDim2.new(1, -30, 0, 2), true)
		badge.TextColor3 = Theme.Cyan
		badge.ZIndex = 4
		local sparkToy = Widgets.toyButton(
			row,
			slot .. "Spark",
			UDim2.new(0.25, -GAP, 0, SPARK_BTN_H),
			UDim2.new(x, GAP / 2, 0, TILE_H + 6),
			Theme.Gold,
			Text.get("sparkWaiting"),
			18
		)
		sparkToy.label.TextColor3 = Theme.Ink
		Widgets.noStroke(sparkToy.label)
		local tile: SkillTile = {
			slot = slot,
			toy = toy,
			icon = icon,
			name = name,
			badge = badge,
			sparkToy = sparkToy,
		}
		tiles[i] = tile
		trove:Connect(toy.button.Activated, function()
			playSound("UIClick")
			selectedSlot = slot
			refresh()
		end)
		trove:Connect(sparkToy.button.Activated, function()
			playSound("UIClick")
			stopGlow()
			openSpark(slot)
		end)
	end
end

local function buildDetail(order: number)
	detail = Widgets.label(column, "Detail", "", 19, UDim2.new(1, -8, 0, 52), nil, false)
	detail.LayoutOrder = order
	detail.TextXAlignment = Enum.TextXAlignment.Left
	detail.TextYAlignment = Enum.TextYAlignment.Top
end

local function buildSpecial(order: number)
	local row = Widgets.frame(column, "Special", UDim2.new(1, -8, 0, 54))
	row.LayoutOrder = order
	specialLabel = Widgets.label(row, "Text", "", 19, UDim2.new(1, -140, 1, 0), nil, false)
	specialLabel.TextXAlignment = Enum.TextXAlignment.Left
	specialSparkToy = Widgets.toyButton(
		row,
		"SpecialSpark",
		UDim2.fromOffset(128, 44),
		UDim2.new(1, -128, 0, 4),
		Theme.Gold,
		Text.get("sparkWaiting"),
		18
	)
	specialSparkToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(specialSparkToy.label)
	trove:Connect(specialSparkToy.button.Activated, function()
		playSound("UIClick")
		stopGlow()
		openSpark("special")
	end)
end

local function buildRespec(order: number)
	local row = Widgets.frame(column, "Respec", UDim2.new(1, -8, 0, 54))
	row.LayoutOrder = order
	respecToy = Widgets.toyButton(
		row,
		"ChangeSparks",
		UDim2.fromOffset(240, 48),
		UDim2.fromOffset(0, 2),
		Theme.Cyan,
		Text.get("changeSparks"),
		20,
		nil,
		true
	)
	IconText.set(respecToy.label, "spark", Text.get("changeSparks"))
	respecToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(respecToy.label)
	local note = Widgets.label(row, "Free", Text.get("freeInHub"), 18, UDim2.new(1, -256, 1, 0), nil, false)
	note.Position = UDim2.fromOffset(252, 0)
	note.TextXAlignment = Enum.TextXAlignment.Left
	trove:Connect(respecToy.button.Activated, function()
		if not ClientState.inHub() then
			playSound("UIInvalid")
			toast(Text.tr(UI.Toasts.sparkHubOnly), "info")
			return
		end
		if not anyPick() then
			playSound("UIInvalid")
			return
		end
		-- Free and instant (02 §5); the server re-offers the cards right away in the hub.
		playSound("UIConfirm")
		fireIntent(Protocol.IntentAction.Respec, "all")
	end)
end

local function onHeroCard(card: HeroCardView)
	local heroId = card.heroId
	local def = heroDef(heroId)
	if def == nil then
		return
	end
	if def.playable ~= true then
		playSound("UIInvalid")
		toast(Text.tr(Heroes.ComingSoonText), "info")
		return
	end
	if heroId == activeHeroId() or switchingTo ~= nil then
		return
	end
	local profile = ClientState.get()
	local hasSave = profile ~= nil and profile.heroes[heroId] ~= nil
	if not hasSave and highestHeroLevel() < Heroes.SecondHeroStartLevel then
		playSound("UIInvalid")
		Widgets.wiggle(card.toy.button)
		toast(Text.f("reachLevel", Heroes.SecondHeroStartLevel) .. "!", "lock")
		return
	end
	if not ClientState.inHub() then
		playSound("UIInvalid")
		toast(Text.tr(UI.Toasts.hubOnly), "info")
		return
	end
	stopGlow()
	playSound("UIConfirm")
	switchingTo = heroId
	switchingIsNew = not hasSave
	IconText.clear(card.status, "…")
	fireIntent(Protocol.IntentAction.SwitchHero, heroId)
	-- The server may refuse (too far from the station): never stay stuck on "…".
	task.delay(3, function()
		if switchingTo == heroId then
			switchingTo = nil
			refresh()
		end
	end)
end

local function buildHeroCards(order: number)
	local row = Widgets.frame(column, "HeroCards", UDim2.new(1, -8, 0, HERO_CARD_H))
	row.LayoutOrder = order
	local count = #Heroes.Order
	for i, heroId in Heroes.Order do
		local def = heroDef(heroId)
		local accent = Color.fromHex((Palette.HeroAccent :: any)[heroId] or Palette.PlayerCyan)
		local toy = Widgets.toyButton(
			row,
			heroId,
			UDim2.new(1 / count, -GAP, 1, 0),
			UDim2.new((i - 1) / count, GAP / 2, 0, 0),
			Theme.Panel,
			"",
			18
		)
		toy.label.Visible = false
		local icon = Widgets.label(toy.face, "Icon", "", 28, UDim2.fromOffset(44, 44), UDim2.fromOffset(8, 8), true)
		Widgets.setIcon(icon, Glyphs.heroKey(heroId), 0.9)
		icon.ZIndex = 3
		local name = Widgets.label(
			toy.face,
			"Name",
			if def then def.name else heroId,
			24,
			UDim2.new(1, -60, 0, 32),
			UDim2.fromOffset(56, 8),
			true
		)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextColor3 = accent
		name.ZIndex = 3
		local status =
			Widgets.label(toy.face, "Status", "", 17, UDim2.new(1, -16, 0, 40), UDim2.fromOffset(8, 48), false)
		status.TextXAlignment = Enum.TextXAlignment.Left
		status.ZIndex = 3
		local card: HeroCardView = { heroId = heroId, toy = toy, icon = icon, name = name, status = status }
		heroCards[i] = card
		trove:Connect(toy.button.Activated, function()
			onHeroCard(card)
		end)
	end
end

---------------------------------------------------------------------------------------------
-- Refresh

local function refreshTiles()
	local heroId = activeHeroId()
	for _, tile in tiles do
		local skill = skillDef(tile.slot)
		Widgets.setIcon(tile.icon, Glyphs.skillKey(heroId, tile.slot), 0.9)
		tile.name.Text = if skill then Text.tr(skill.name) else "?"
		local unlocked = ClientState.isUnlocked(tile.slot)
		IconText.fade(tile.icon, if unlocked then 0 else 0.6)
		Widgets.setIcon(tile.badge, if pickOf(tile.slot) then "spark" elseif not unlocked then "lock" else "")
		tile.sparkToy.button.Visible = isWaiting(tile.slot)
		local selected = tile.slot == selectedSlot
		tile.toy.stroke.Color = if selected then Theme.Cyan else Theme.Ink
		tile.toy.stroke.Thickness = if selected then 4 else Theme.StrokePx
	end
	-- One sentence + cooldown, then its Spark (05 §6 skill tooltip; ≤ 15 words, no formulas).
	local skill = skillDef(selectedSlot)
	if skill then
		local line = string.format("%s: %s", Text.tr(skill.name), Text.tr(skill.description or ""))
		if skill.cooldown and skill.cooldown > 0 then
			line ..= Text.f("cooldownSeconds", math.floor(skill.cooldown + 0.5))
		end
		local option = sparkOption(selectedSlot)
		if option then
			line ..= string.format("\n%s %s: %s", Glyphs.ActionIcon.spark, Text.tr(option.name), Text.tr(option.text))
		end
		detail.Text = line
	else
		detail.Text = ""
	end
end

local function refreshSpecial()
	local def = heroDef(activeHeroId())
	local special = def and def.special
	local option = sparkOption("special")
	local text = if special then Text.f("specialLine", Text.tr(special.name), Text.tr(special.description)) else ""
	if option then
		text ..= string.format("\n%s %s", Glyphs.ActionIcon.spark, Text.tr(option.name))
	end
	specialLabel.Text = text
	specialSparkToy.button.Visible = isWaiting("special")
end

local function refreshHeroCards()
	local profile = ClientState.get()
	local active = activeHeroId()
	local highest = highestHeroLevel()
	for _, card in heroCards do
		local def = heroDef(card.heroId)
		local save = profile and profile.heroes[card.heroId]
		local status = ""
		local statusIcon: string? = nil
		local color = Theme.Panel
		if def == nil or def.playable ~= true then
			status = Text.tr(Heroes.ComingSoonText)
			color = Theme.Disabled
		elseif switchingTo == card.heroId then
			status = "…"
		elseif card.heroId == active then
			status = Text.f("playingLv", if save then save.level else ClientState.stats.level)
			color = Theme.darken(Theme.Cyan, 0.45)
		elseif save then
			status = Text.f("tapToPlay", save.level)
		elseif highest < Heroes.SecondHeroStartLevel then
			-- A clear reason, not just a padlock (05 §6 station tooltip rule).
			status = Text.f("reachLevel", Heroes.SecondHeroStartLevel)
			statusIcon = "lock"
			color = Theme.Disabled
		else
			status = Text.f("startsAt", Heroes.SecondHeroStartLevel) .. "  " .. stars(card.heroId)
		end
		IconText.set(card.status, statusIcon, status)
		card.toy.setColor(color)
		card.toy.stroke.Color = if card.heroId == active then Theme.Cyan else Theme.Ink
		card.toy.stroke.Thickness = if card.heroId == active then 4 else Theme.StrokePx
	end
end

refresh = function()
	if menu == nil or not menu.isOpen() then
		return
	end
	local def = heroDef(activeHeroId())
	menu.title.Text = Text.f(
		"heroTitle",
		if def then def.name else "?",
		if def and def.title then Text.tr(def.title) else "",
		ClientState.stats.level,
		ClientState.stats.power
	)
	refreshTiles()
	refreshSpecial()
	respecToy.button.Visible = anyPick()
	respecToy.setColor(if ClientState.inHub() then Theme.Cyan else Theme.Disabled)
	refreshHeroCards()
	if viewport.frame.Visible then
		showViewport()
	end
end

-- Simple Mode first open (05 §3.1 step 3): one obvious action glows. A waiting Spark first, else
-- the second hero once reachable.
local function simpleModeGlow()
	stopGlow()
	for _, tile in tiles do
		if tile.sparkToy.button.Visible then
			stopSimpleGlow = Widgets.glow(tile.sparkToy.face)
			return
		end
	end
	if specialSparkToy.button.Visible then
		stopSimpleGlow = Widgets.glow(specialSparkToy.face)
		return
	end
	local profile = ClientState.get()
	for _, card in heroCards do
		local def = heroDef(card.heroId)
		local hasSave = profile ~= nil and profile.heroes[card.heroId] ~= nil
		if def and def.playable == true and not hasSave and highestHeroLevel() >= Heroes.SecondHeroStartLevel then
			stopSimpleGlow = Widgets.glow(card.toy.face)
			return
		end
	end
end

local function layout(compact: boolean)
	local width = menu.panel.Size.X.Offset
	local showView = not compact or width >= NARROW
	viewport.frame.Visible = showView
	if showView then
		column.Size = UDim2.new(1, -(VIEW_W + GAP), 1, 0)
		column.Position = UDim2.fromOffset(VIEW_W + GAP, 0)
		if menu.isOpen() then
			showViewport()
		end
	else
		viewport.hide()
		column.Size = UDim2.fromScale(1, 1)
		column.Position = UDim2.new()
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function HeroPickerController.open()
	if menu.isOpen() then
		return
	end
	if not ClientState.isUnlocked("heroStation") then
		toast(string.format(Text.tr(UI.Toasts.slotLocked), Heroes.SecondHeroStartLevel), "lock")
		return
	end
	local Bag = controller("BagController")
	if Bag and Bag.isOpen and Bag.isOpen() and Bag.close then
		Bag.close()
	end
	if not menu.open() then
		return
	end
	-- Start on a waiting Spark if there is one, so "! Spark" is right under the finger.
	selectedSlot = "attack"
	for _, slot in SKILL_SLOTS do
		if isWaiting(slot) then
			selectedSlot = slot
			break
		end
	end
	layout(menu.isCompact())
	refresh()
	menu.openTrove:Connect(RunService.RenderStepped, function(dt: number)
		viewport.step(dt)
	end)
	menu.openTrove:Add(function()
		viewport.hide()
		stopGlow()
	end)
	local firstOpenId = Protocol.FirstOpen.Hero
	if not ClientState.firstOpenDone(firstOpenId) then
		simpleModeGlow()
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. firstOpenId)
	end
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = tiles[1].toy.button
	end
end

function HeroPickerController.close()
	menu.close()
end

function HeroPickerController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function HeroPickerController.Init(reg: Types.Registry)
	registry = reg
	menu = Menu.new({
		name = "HeroScreen",
		title = Text.get("actHero"),
		icon = "hero",
		displayOrder = 12,
		width = 880,
		height = 540,
		controller = controller,
	}, trove)
	viewport = HeroViewport.new(menu.body, UDim2.new(0, VIEW_W, 1, 0), UDim2.new())
	trove:Add(viewport.destroy)

	column = Instance.new("ScrollingFrame")
	column.Name = "Column"
	column.BackgroundTransparency = 1
	column.BorderSizePixel = 0
	column.ScrollBarThickness = 6
	column.ScrollingDirection = Enum.ScrollingDirection.Y
	column.AutomaticCanvasSize = Enum.AutomaticSize.Y
	column.CanvasSize = UDim2.new()
	column.Size = UDim2.new(1, -(VIEW_W + GAP), 1, 0)
	column.Position = UDim2.fromOffset(VIEW_W + GAP, 0)
	column.Parent = menu.body
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = column

	sectionLabel(Text.get("yourButtons"), 1)
	buildTiles(2)
	buildDetail(3)
	buildSpecial(4)
	buildRespec(5)
	sectionLabel(Text.get("switchHero"), 6)
	buildHeroCards(7)

	trove:Add(menu.onLayout(layout))
end

function HeroPickerController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if
			what == "sparks"
			or what == "hero"
			or what == "profile"
			or what == "stats"
			or what == "level"
			or what == "room"
			or what == "cosmetics"
		then
			refresh()
		end
	end))
	trove:Add(StateEvents.on(E.HeroSwitched, function(ev)
		local heroId = if type(ev.heroId) == "string" then ev.heroId else ""
		local created = switchingTo == heroId and switchingIsNew
		switchingTo = nil
		playSound("Unlock")
		if created then
			toast(string.format(Text.tr(UI.Toasts.heroCreated), Heroes.SecondHeroStartLevel), "unlock")
		end
		refresh()
		if menu.isOpen() then
			Widgets.pop(viewport.frame, 0.15)
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
end

function HeroPickerController.Destroy()
	menu.close()
	trove:Clean()
end

return HeroPickerController
