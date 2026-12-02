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
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local Menu = require(UIFolder.Menu)
local HeroViewport = require(UIFolder.HeroViewport)
local Text = require(UIFolder.Text)
local ArcadeButton = require(UIFolder.ArcadeButton)
local IconTile = require(UIFolder.IconTile)
local RewardCard = require(UIFolder.RewardCard)
local InfoPanel = require(UIFolder.InfoPanel)
local NamePlate = require(UIFolder.NamePlate)
local CardFace = require(UIFolder.CardFace)

-- Local layout constants (not in Config/UI; reported as contract gaps).
local VIEW_W = 220
local GAP = 12
local SECTION_H = 28
local TILE_H = 104 -- square IconTile per skill button
local SPARK_BTN_H = 56 -- touch minimum (UI.Arcade.minTouchPx)
local HERO_CARD_H = 150
-- The playing hero's yellow frame reaches CardFace.highlightReach outside its card: the card holder
-- keeps that much room on every side (no scroll frame clips it) and the card gap keeps the frame
-- clear of the next card's outline.
local REACH = CardFace.highlightReach
local HERO_GAP = REACH + UI.Arcade.outlinePx + 2
-- Wide windows: "Switch hero" and the hero cards stacked in their own column right of the buttons,
-- so every part of the screen shows at once (the 540 pt window pushed them below the fold).
local PANE_W = 200
local MENU_W = 880 + PANE_W + GAP
local MENU_H = 640
local HERO_ICON_SCALE = 0.5 -- big enough to read on the hero cards (renders showed 0.3 at ~28 pt)
local NARROW = 640 -- below this panel width the hero viewport hides to give the buttons room
local SKILL_SLOTS = { "attack", "skill1", "skill2", "super" }
local MAX_STARS = 3

local HeroPickerController = {}

type SkillTile = {
	slot: string,
	tile: IconTile.IconTile,
	outline: UIStroke?, -- the tile face's Ink outline (yellow while selected)
	spark: TextLabel, -- ✦ when a Spark is picked, 🔒 while the skill is locked
	sparkButton: ArcadeButton.ArcadeButton, -- "! Spark" (green = something to claim)
}

type HeroCardView = {
	heroId: string,
	card: RewardCard.RewardCard, -- red when you can play it, slate + lock when not yet
}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local viewport: HeroViewport.View
local stage: Frame -- the gear-panel-style stage behind the viewport (backpack.png)
local plateCaption: TextLabel -- the hero's title on the name plate under the hero ("LEADER")
local plateName: TextLabel -- the hero's name on it
local column: ScrollingFrame
local heroPane: Frame -- wide windows: the right column holding the hero section
local heroTitle: TextLabel -- "Switch hero"
local heroRow: Frame -- the hero cards' holder
local tiles: { SkillTile } = {}
local detail: TextLabel
local specialLabel: TextLabel
local specialSparkButton: ArcadeButton.ArcadeButton
local respecButton: ArcadeButton.ArcadeButton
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
	l.TextColor3 = Theme.Arcade.GoldText
	return l
end

local function buildTiles(order: number)
	local row = Widgets.frame(column, "Buttons", UDim2.new(1, -8, 0, TILE_H + SPARK_BTN_H + 14))
	row.LayoutOrder = order
	for i, slot in SKILL_SLOTS do
		local x = (i - 1) * 0.25
		local cell = Widgets.frame(row, slot, UDim2.new(0.25, -GAP, 1, 0), UDim2.new(x, GAP / 2, 0, 0))
		-- Long skill names ("Hammer Swing") wrap onto a second line instead of being cut off.
		local tile = IconTile.new(cell, { name = "Tile", icon = "", label = "", size = TILE_H, labelLines = 2 })
		tile.button.AnchorPoint = Vector2.new(0.5, 0)
		tile.button.Position = UDim2.new(0.5, 0, 0, 4)
		local spark = Widgets.label(tile.face, "Spark", "", 22, UDim2.fromOffset(28, 28), UDim2.new(1, -30, 0, 2), true)
		spark.TextColor3 = Theme.Arcade.GoldText
		spark.ZIndex = 6
		local sparkButton = ArcadeButton.new(cell, {
			name = "Spark",
			size = UDim2.new(1, 0, 0, SPARK_BTN_H),
			position = UDim2.fromOffset(0, TILE_H + 12),
			variant = "green",
			text = Text.get("sparkWaiting"),
			textPx = 20,
			badge = true,
		})
		local view: SkillTile = {
			slot = slot,
			tile = tile,
			outline = tile.face:FindFirstChildOfClass("UIStroke"),
			spark = spark,
			sparkButton = sparkButton,
		}
		tiles[i] = view
		trove:Connect(tile.button.Activated, function()
			playSound("UIClick")
			selectedSlot = slot
			refresh()
		end)
		trove:Connect(sparkButton.button.Activated, function()
			playSound("UIClick")
			stopGlow()
			openSpark(slot)
		end)
	end
end

local function buildDetail(order: number)
	-- The skill sentence sits in an inner info panel (prestige.png) so it reads on the window.
	local inset = InfoPanel.new(column, "DetailBox", UDim2.new(1, -8, 0, 64))
	inset.LayoutOrder = order
	local pad = InfoPanel.rimFor(64) + 6
	detail = Widgets.label(inset, "Detail", "", 19, UDim2.new(1, -2 * pad, 1, -8), UDim2.fromOffset(pad, 4), false)
	detail.ZIndex = 3
	detail.TextXAlignment = Enum.TextXAlignment.Left
	detail.TextYAlignment = Enum.TextYAlignment.Top
end

local function buildSpecial(order: number)
	-- The Special sits in an info panel like the skill sentence, with its Spark button inside.
	local row = InfoPanel.new(column, "Special", UDim2.new(1, -8, 0, 62))
	row.LayoutOrder = order
	local pad = InfoPanel.rimFor(62) + 6
	specialLabel = Widgets.label(row, "Text", "", 19, UDim2.new(1, -164 - pad, 1, -8), UDim2.fromOffset(pad, 4), false)
	specialLabel.ZIndex = 3
	specialLabel.TextXAlignment = Enum.TextXAlignment.Left
	specialSparkButton = ArcadeButton.new(row, {
		name = "SpecialSpark",
		size = UDim2.fromOffset(150, SPARK_BTN_H),
		position = UDim2.new(1, -154, 0, 2),
		variant = "green",
		text = Text.get("sparkWaiting"),
		textPx = 20,
		badge = true,
	})
	trove:Connect(specialSparkButton.button.Activated, function()
		playSound("UIClick")
		stopGlow()
		openSpark("special")
	end)
end

local function buildRespec(order: number)
	local row = Widgets.frame(column, "Respec", UDim2.new(1, -8, 0, 64))
	row.LayoutOrder = order
	respecButton = ArcadeButton.new(row, {
		name = "ChangeSparks",
		size = UDim2.fromOffset(260, 58),
		position = UDim2.fromOffset(0, 2),
		variant = "blue",
		text = Text.get("changeSparks"),
		textPx = 22,
		icon = "spark",
	})
	local note = Widgets.label(row, "Free", Text.get("freeInHub"), 18, UDim2.new(1, -276, 1, 0), nil, false)
	note.Position = UDim2.fromOffset(272, 0)
	note.TextXAlignment = Enum.TextXAlignment.Left
	trove:Connect(respecButton.button.Activated, function()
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
		Widgets.wiggle(card.card.root)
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
	card.card.setSubtitle("…")
	fireIntent(Protocol.IntentAction.SwitchHero, heroId)
	-- The server may refuse (too far from the station): never stay stuck on "…".
	task.delay(3, function()
		if switchingTo == heroId then
			switchingTo = nil
			refresh()
		end
	end)
end

-- One card per hero (UI_STYLE §6 "Hero"), the kit's measured RewardCard: red when
-- you can play it, slate with a lock chip when you cannot yet; the yellow highlight frame marks the
-- hero you are playing.
local function buildHeroCards(order: number)
	heroRow = Widgets.frame(column, "HeroCards", UDim2.new(1, -8, 0, HERO_CARD_H + 2 * REACH))
	heroRow.LayoutOrder = order
	for i, heroId in Heroes.Order do
		local def = heroDef(heroId)
		local card = RewardCard.new(heroRow, {
			name = heroId,
			size = UDim2.fromOffset(HERO_CARD_H, HERO_CARD_H),
			variant = "red",
			label = if def then def.name else heroId,
			icon = Glyphs.skillIcon(heroId, "attack"),
			iconScale = HERO_ICON_SCALE,
		})
		card.label.TextSize = Theme.textSize(24)
		Widgets.fit(card.label, card.label.TextSize)
		card.icon.root.Position = UDim2.fromScale(0.5, 0.42)
		-- The status line ("Playing · Lv 7", "Reach level 6 to unlock") takes the card's bottom.
		card.subtitle.Size = UDim2.new(1, -12, 0, 40)
		card.subtitle.Position = UDim2.new(0, 6, 1, -44)
		card.subtitle.TextColor3 = Theme.Text
		local view: HeroCardView = { heroId = heroId, card = card }
		heroCards[i] = view
		trove:Connect(card.hit.Activated, function()
			onHeroCard(view)
		end)
	end
end

-- Side by side under the buttons (full-screen windows), or stacked in the right column (wide).
local function placeHeroCards(stacked: boolean)
	local n = #heroCards
	if stacked then
		heroRow.Size = UDim2.new(1, 0, 0, n * HERO_CARD_H + (n - 1) * HERO_GAP + 2 * REACH)
		for i, view in heroCards do
			view.card.root.Size = UDim2.new(1, -2 * REACH, 0, HERO_CARD_H)
			view.card.root.Position = UDim2.fromOffset(REACH, REACH + (i - 1) * (HERO_CARD_H + HERO_GAP))
		end
	else
		heroRow.Size = UDim2.new(1, -8, 0, HERO_CARD_H + 2 * REACH)
		local trim = (2 * REACH + (n - 1) * HERO_GAP) / n -- each card's share of the edges and gaps
		for i, view in heroCards do
			view.card.root.Size = UDim2.new(1 / n, -trim, 0, HERO_CARD_H)
			view.card.root.Position = UDim2.new((i - 1) / n, REACH + (i - 1) * (HERO_GAP - trim), 0, REACH)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Refresh

local function refreshTiles()
	local heroId = activeHeroId()
	for _, view in tiles do
		local skill = skillDef(view.slot)
		view.tile.setIcon(Glyphs.skillIcon(heroId, view.slot))
		view.tile.setLabel(if skill then Text.tr(skill.name) else "?")
		local unlocked = ClientState.isUnlocked(view.slot)
		view.tile.setDim(not unlocked)
		view.spark.Text = if pickOf(view.slot)
			then Glyphs.ActionIcon.spark
			elseif not unlocked then Glyphs.ActionIcon.lock
			else ""
		view.sparkButton.button.Visible = isWaiting(view.slot)
		local outline = view.outline
		if outline then
			local selected = view.slot == selectedSlot
			outline.Color = if selected then Theme.Arcade.Highlight else Theme.Arcade.Ink
			outline.Thickness = if selected then UI.Arcade.outlinePx + 1 else UI.Arcade.outlinePx
		end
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
	specialSparkButton.button.Visible = isWaiting("special")
end

local function refreshHeroCards()
	local profile = ClientState.get()
	local active = activeHeroId()
	local highest = highestHeroLevel()
	for _, view in heroCards do
		local def = heroDef(view.heroId)
		local save = profile and profile.heroes[view.heroId]
		local status = ""
		local variant = "red"
		local locked = false
		if def == nil or def.playable ~= true then
			status = Text.tr(Heroes.ComingSoonText)
			variant = "slate"
		elseif switchingTo == view.heroId then
			status = "…"
		elseif view.heroId == active then
			status = Text.f("playingLv", if save then save.level else ClientState.stats.level)
		elseif save then
			status = Text.f("tapToPlay", save.level)
		elseif highest < Heroes.SecondHeroStartLevel then
			-- A clear reason, not just a padlock (05 §6 station tooltip rule).
			status = Text.f("reachLevel", Heroes.SecondHeroStartLevel)
			variant = "slate"
			locked = true
		else
			status = Text.f("startsAt", Heroes.SecondHeroStartLevel) .. "  " .. stars(view.heroId)
		end
		view.card.setSubtitle(status)
		view.card.setVariant(variant)
		view.card.setCornerChip(if locked then Glyphs.ActionIcon.lock else nil)
		view.card.setHighlight(view.heroId == active)
		view.card.icon.text.TextTransparency = if variant == "slate" then 0.45 else 0
	end
end

refresh = function()
	if menu == nil or not menu.isOpen() then
		return
	end
	local def = heroDef(activeHeroId())
	plateCaption.Text = string.upper(if def and def.title then Text.tr(def.title) else "")
	plateName.Text = if def then def.name else "?"
	menu.title.Text = Text.f("heroTitle", if def then def.name else "?", ClientState.stats.level)
	menu.setStatus("power", Widgets.formatShort(ClientState.stats.power))
	refreshTiles()
	refreshSpecial()
	respecButton.button.Visible = anyPick()
	respecButton.setVariant(if ClientState.inHub() then "blue" else "grey")
	refreshHeroCards()
	if viewport.frame.Visible then
		showViewport()
	end
end

-- Simple Mode first open (05 §3.1 step 3): one obvious action glows. A waiting Spark first, else
-- the second hero once reachable.
local function simpleModeGlow()
	stopGlow()
	for _, view in tiles do
		if view.sparkButton.button.Visible then
			stopSimpleGlow = Widgets.glow(view.sparkButton.toy.face)
			return
		end
	end
	if specialSparkButton.button.Visible then
		stopSimpleGlow = Widgets.glow(specialSparkButton.toy.face)
		return
	end
	local profile = ClientState.get()
	for _, view in heroCards do
		local def = heroDef(view.heroId)
		local hasSave = profile ~= nil and profile.heroes[view.heroId] ~= nil
		if def and def.playable == true and not hasSave and highestHeroLevel() >= Heroes.SecondHeroStartLevel then
			stopSimpleGlow = Widgets.glow(view.card.root)
			return
		end
	end
end

local function layout(compact: boolean)
	local width = menu.panel.Size.X.Offset
	local showView = not compact or width >= NARROW
	viewport.frame.Visible = showView
	stage.Visible = showView
	-- Wide: the hero section has its own column; full-screen: it scrolls at the end of the column.
	local paneW = if compact then 0 else PANE_W + GAP
	heroPane.Visible = not compact
	heroTitle.Parent = if compact then column else heroPane
	heroRow.Parent = if compact then column else heroPane
	placeHeroCards(not compact)
	if showView then
		column.Size = UDim2.new(1, -(VIEW_W + GAP) - paneW, 1, 0)
		column.Position = UDim2.fromOffset(VIEW_W + GAP, 0)
		if menu.isOpen() then
			showViewport()
		end
	else
		viewport.hide()
		column.Size = UDim2.new(1, -paneW, 1, 0)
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
		GuiService.SelectedObject = tiles[1].tile.button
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
		displayOrder = 12,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "hero",
	}, trove)
	-- The turning hero stands on the kit's gear panel (backpack.png, Widgets.inset "blue": lighter
	-- behind the hero, blue-grey rim and top strip, no stripes) with the "LEADER / Necromancer"
	-- NamePlate under the hero.
	stage = Widgets.inset(menu.body, "Stage", UDim2.new(0, VIEW_W, 1, 0), nil, "blue")
	local G = UI.Arcade.GearPanel
	local plateH, platePad = G.plateH, G.platePad
	viewport = HeroViewport.new(stage, UDim2.new(1, 0, 1, -plateH - 2 * platePad), UDim2.new())
	viewport.frame.ZIndex = 2
	trove:Add(viewport.destroy)
	local plate = NamePlate.new(stage, {
		name = "Plate",
		size = UDim2.new(1, -2 * platePad, 0, plateH),
		position = UDim2.new(0, platePad, 1, -plateH - platePad),
		heightPx = plateH,
		caption = true,
	})
	plate.root.ZIndex = 4
	plateCaption = plate.caption
	plateName = plate.name

	column = Instance.new("ScrollingFrame")
	column.Name = "Column"
	column.BackgroundTransparency = 1
	column.BorderSizePixel = 0
	column.ScrollBarThickness = 6
	column.ScrollingDirection = Enum.ScrollingDirection.Y
	column.AutomaticCanvasSize = Enum.AutomaticSize.Y
	column.CanvasSize = UDim2.new()
	column.Size = UDim2.new(1, -(VIEW_W + GAP) - (PANE_W + GAP), 1, 0)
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
	heroTitle = sectionLabel(Text.get("switchHero"), 6)
	buildHeroCards(7)
	heroPane = Widgets.frame(menu.body, "HeroPane", UDim2.new(0, PANE_W, 1, 0), UDim2.new(1, -PANE_W, 0, 0))
	local paneList = Instance.new("UIListLayout")
	paneList.SortOrder = Enum.SortOrder.LayoutOrder
	paneList.Padding = UDim.new(0, 6)
	paneList.Parent = heroPane
	layout(false)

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
