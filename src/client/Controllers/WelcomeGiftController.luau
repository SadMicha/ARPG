--!strict
-- Welcome Gifts (07 §2.3, GDD 3.1 "Tomorrow's gift", ARCHITECTURE §6.26), drawn like the Daily
-- Rewards window of UI_STYLE §6: a 7-card grid (Days 1-6 in two rows, Day 7 as a tall highlighted
-- card on the right). Opened gifts carry the dimmed "✓ CLAIMED!" overlay, today's card has the
-- yellow frame and a CLAIM! button (Request ClaimWelcomeGift), tomorrow's gift is a silhouette with
-- "Tomorrow!", later days stay a "?" surprise. The banner status line says "Ready!" or "Next in
-- 18h 26m" (the HUD gift tile shows the same time). Counted by days played: a skipped day only
-- pauses it; after the 7th gift the HUD tile goes away for good. DailyService owns the truth
-- (StateEvent WelcomeGift). The HUD's top-right gift tile opens this window (UI_STYLE §5).

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local WelcomeGifts = require(Shared.Config.WelcomeGifts)
local Palette = require(Shared.Config.Palette)
local Shop = require(Shared.Config.Shop)
local Lumi = require(Shared.Config.Lumi)
local UI = require(Shared.Config.UI)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)
local Color = require(Shared.Util.Color)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local RewardCard = require(UIFolder.RewardCard)
local ItemSlot = require(UIFolder.ItemSlot)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 820
local MENU_H = 560
local GAP = 12
local COMPACT_CARD_W = 136 -- phones: one scrolling row of cards, each the full body height
local COMPACT_LAST_W = 176
local CLAIM_TIMEOUT = 4
local STATUS_TICK = 1 -- seconds between "Next in" updates while the window is open

local SC = UI.ScreenCards
local PC = Palette.ScreenCards

local RARITY_NAME = { "Common", "Magic", "Rare", "Legendary" }
local COSMETIC_GLYPH: { [string]: string } =
	{ nameplate = "🏷️", glow = "✨", back = "🪁", title = "📜", skin = "🧥", emote = "💃" }

local WelcomeGiftController = {}

type Gift = { kind: string, amount: number?, rarity: number?, ids: { string }?, icon: string }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu

local cards: { RewardCard.RewardCard } = {}
local skins: { (variant: string) -> () } = {} -- repaints a card's measured face and rim
-- An item gift shows as the kit's Bag slot (rarity border + marker) in its card's icon spot.
local slots: { ItemSlot.ItemSlot } = {}
local sparkle: TextLabel
local sparkleScale: UIScale

local claimingAt = -math.huge
local firstOpenSent = false
local hinted = false
local justGot: number? = nil -- the gift opened while this window is up (sparkle on its card)
local lastStatus = ""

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

local function gift(index: number?): Gift?
	return if index then (WelcomeGifts.Gifts :: any)[index] else nil
end

local function giftGlyph(g: Gift): string
	if g.kind == "gold" then
		return "gold"
	elseif g.kind == "item" then
		return "gift"
	end
	local first = g.ids and (Shop.Cosmetics :: any)[g.ids[1]]
	local base = if first then string.match(first.category, "^([^:]+)") else nil
	return (base and COSMETIC_GLYPH[base]) or "✨"
end

local function giftText(g: Gift): string
	if g.kind == "gold" then
		local n = Widgets.formatGrouped(g.amount or 0)
		return Text.f("goldAmount", n)
	elseif g.kind == "item" then
		return Text.f("rarityItem", Text.tr(RARITY_NAME[g.rarity or 3] or "Rare"))
	end
	local names: { string } = {}
	local ids: { string } = g.ids or {}
	for _, id in ids do
		local def = (Shop.Cosmetics :: any)[id]
		if def then
			table.insert(names, Text.tr(def.name))
		end
	end
	return table.concat(names, " + ")
end

-- Card colors (UI_STYLE §2): Gold = green, items and looks = purple, the Day 7 gift = red.
local function giftVariant(index: number, g: Gift): string
	if index == WelcomeGifts.Days then
		return "red"
	end
	return if g.kind == "gold" then "green" else "purple"
end

-- The gift's own art (AssetIds.Images) wins over the emoji once it is uploaded.
local function setGiftIcon(card: RewardCard.RewardCard, g: Gift)
	card.setIcon(giftGlyph(g))
	local image = AssetIds.content((AssetIds.Images :: any)[g.icon])
	if image then
		card.icon.image.Image = image
		card.icon.image.Visible = true
		card.icon.text.Visible = false
	end
end

local function dayText(i: number): string
	return Text.f("dayN", i)
end

local function view(): { [string]: any }?
	return ClientState.welcomeGift()
end

local function boxShouldShow(): boolean
	local v = view()
	return ClientState.inHub()
		and ClientState.isUnlocked(WelcomeGifts.UnlockId)
		and not ClientState.isKilled("welcomeGifts")
		and v ~= nil
		and v.done ~= true
end

local function claiming(): boolean
	return os.clock() - claimingAt < CLAIM_TIMEOUT
end

-- Seconds to the next UTC day (the next gift can be opened then).
---------------------------------------------------------------------------------------------
-- Card skin, measured on daily-rewards.png and playtime-rewards.png (UI_STYLE §6). The kit's
-- RewardCard paints a two-color face with no rim (a kit gap), so each card gets the references'
-- details on top: the sampled 5-stop face, the solid light rim inside the Ink outline, the dark
-- band along the bottom, the claimed dim, the "today" frame color and the "?" chip as a grey
-- mini button (Ink, light bevel, even face, dark band).

local function greenSwapped(): boolean
	local swaps = (Palette.ColorBlind :: any)[Theme.colorBlind()]
	return swaps ~= nil and swaps.ArcadeCardGreenTop ~= nil
end

local function cardKey(variant: string): string
	if variant == "green" and greenSwapped() then
		return "greenCB"
	end
	return if (PC.CardStops :: any)[variant] then variant else "slate"
end

local function stopSequence(hexes: { string }, at: { number }): ColorSequence
	local points = {}
	for i, hex in hexes do
		table.insert(points, ColorSequenceKeypoint.new(at[i], Color.fromHex(hex)))
	end
	return ColorSequence.new(points)
end

local function ring(parent: GuiObject, name: string, px: number, zIndex: number): (Frame, UIStroke)
	local frame = Widgets.frame(parent, name, UDim2.new(1, -2 * px, 1, -2 * px), UDim2.fromOffset(px, px))
	frame.ZIndex = zIndex
	frame.Active = false
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = px
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame
	return frame, stroke
end

-- The "?" chip (daily-rewards.png "Mythic Hero"): built like a grey button, 21% of the card
-- wide, right under the top label.
local function skinCornerChip(root: Frame)
	local chip = root:FindFirstChild("Corner")
	if chip == nil or not chip:IsA("Frame") then
		return
	end
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.Size = UDim2.fromScale(SC.cornerChipRatio, SC.cornerChipRatio)
	chip.Position = UDim2.new(1, -SC.cornerChipInsetPx, 0, UI.Arcade.card.labelPx + 20)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = chip
	local outline = chip:FindFirstChildOfClass("UIStroke")
	if outline then
		outline.Thickness = UI.Arcade.outlinePx
	end
	local gradient = Widgets.fill(chip, Theme.variant("grey"))
	local band = Widgets.frame(chip, "Band", UDim2.fromScale(1, SC.cornerChipBandRatio), nil, Color3.new(1, 1, 1))
	band.AnchorPoint = Vector2.new(0, 1)
	band.Position = UDim2.fromScale(0, 1)
	band.ZIndex = 12
	local t = UI.Arcade.bevelPx + 1 -- 4 px light inner frame like the reference chip
	local bevel =
		Widgets.frame(chip, "Bevel", UDim2.new(1, -2 * t, 1 - SC.cornerChipBandRatio, -2 * t), UDim2.fromOffset(t, t))
	bevel.ZIndex = 12
	local bevelStroke = Instance.new("UIStroke")
	bevelStroke.Thickness = t
	bevelStroke.LineJoinMode = Enum.LineJoinMode.Miter
	bevelStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	bevelStroke.Color = Color3.new(1, 1, 1)
	bevelStroke.Parent = bevel
	local bevelGradient = Instance.new("UIGradient")
	bevelGradient.Rotation = 90
	bevelGradient.Parent = bevelStroke
	local mark = chip:FindFirstChild("Mark")
	if mark and mark:IsA("TextLabel") then
		local pad = Instance.new("UIPadding")
		pad.PaddingBottom = UDim.new(SC.cornerChipBandRatio, 0)
		pad.Parent = mark
		local function fitMark()
			local side = chip.AbsoluteSize.Y / math.max(Scale.get(), 0.01)
			if side > 0 then
				mark.TextSize = math.max(Theme.textSize(0), math.floor(side * SC.cornerChipTextRatio))
			end
		end
		trove:Connect(chip:GetPropertyChangedSignal("AbsoluteSize"), fitMark)
		fitMark()
	end
	local function paint()
		gradient.Color = Theme.linear(Theme.variant("grey"))
		band.BackgroundColor3 = Theme.band("grey").band
		local b = Theme.bevel("grey")
		bevelGradient.Color = ColorSequence.new(b.top, b.bottom)
	end
	paint()
	Widgets.onRepaint(chip, paint)
end

-- The center glow of a card face: horizontal strips of the rim color, each with a horizontal
-- opacity curve (UI.ScreenCards.glowX) scaled by its band's peak, under the stripes.
local function cardGlow(root: Frame): { Frame }
	local strips: { Frame } = {}
	for _, band in SC.glowBands do
		local from, to, peak = band[1], band[2], band[3]
		local strip =
			Widgets.frame(root, "Glow", UDim2.fromScale(1, to - from), UDim2.fromScale(0, from), Color3.new(1, 1, 1))
		strip.ZIndex = 0
		strip.Active = false
		local points = {}
		for _, k in SC.glowX do
			table.insert(points, NumberSequenceKeypoint.new(k[1], 1 - k[2] * peak))
		end
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new(points)
		g.Parent = strip
		table.insert(strips, strip)
	end
	-- The stripes sit over the glow, like the references' stripes run across the bright middle.
	local stripes = root:FindFirstChild("Stripes")
	if stripes and stripes:IsA("Frame") then
		stripes.ZIndex = 1
	end
	return strips
end

local function skinCard(card: RewardCard.RewardCard, variant: string): (string) -> ()
	local root = card.root
	local face = root:FindFirstChild("Shade")
	local _, rim = ring(root, "Rim", SC.rimPx, 2)
	local glow = cardGlow(root)
	local shade = Widgets.frame(
		root,
		"BottomShade",
		UDim2.new(1, -2 * SC.rimPx, 0, SC.cardShadePx),
		UDim2.new(0, SC.rimPx, 1, -SC.rimPx),
		Color3.new(0, 0, 0)
	)
	shade.AnchorPoint = Vector2.new(0, 1)
	shade.BackgroundTransparency = SC.shadeTransparency
	shade.ZIndex = 1
	shade.Active = false
	local highlight = root:FindFirstChild("Highlight")
	local frameStroke = highlight and highlight:FindFirstChildOfClass("UIStroke")
	if frameStroke then
		frameStroke.Color = Color.fromHex(PC.Highlight)
	end
	local dim = root:FindFirstChild("Dim")
	if dim and dim:IsA("Frame") then
		dim.BackgroundTransparency = SC.cardDimTransparency
	end
	skinCornerChip(root)
	local current = variant
	local function paint(v: string)
		current = v
		local key = cardKey(v)
		if face and face:IsA("UIGradient") then
			face.Color = stopSequence((PC.CardStops :: any)[key], SC.stopAt)
		end
		local rimColor = Color.fromHex((PC.CardRims :: any)[key])
		rim.Color = rimColor
		for _, strip in glow do
			strip.BackgroundColor3 = rimColor
		end
	end
	paint(variant)
	-- Registered after the card's own repaint, so it runs after it and keeps the measured face.
	Widgets.onRepaint(root, function()
		paint(current)
	end)
	return paint
end

local function setCardVariant(i: number, variant: string)
	cards[i].setVariant(variant)
	skins[i](variant)
end

---------------------------------------------------------------------------------------------
-- Drawing

local function refreshStatus()
	if not menu.isOpen() then
		return
	end
	local v: { [string]: any } = view() or {}
	local text: string
	if v.done == true then
		text = WelcomeGifts.DoneText
		if text ~= lastStatus then
			menu.setStatus(Text.tr(text), nil)
		end
	elseif v.canClaim == true then
		text = "ready"
		if text ~= lastStatus then
			menu.setStatus(nil, Text.get("ready"))
		end
	else
		-- No countdown (owner decision 2026-12-02, GDD "no timers, no push"): tomorrow's gift is
		-- simply there tomorrow.
		text = "none"
		if text ~= lastStatus then
			menu.setStatus(nil)
		end
	end
	lastStatus = text
end

-- One card: opened (CLAIMED overlay), today (frame + CLAIM!), tomorrow (silhouette) or a surprise.
local function drawCard(i: number, card: RewardCard.RewardCard, claimed: number, todayIndex: number?, tomorrow: number?)
	local g = gift(i)
	if g == nil then
		card.root.Visible = false
		return
	end
	card.root.Visible = true
	local isToday = i == todayIndex
	local opened = i <= claimed
	card.setHighlight(isToday or i == WelcomeGifts.Days)
	card.badge.set(isToday and not claiming())
	if opened or isToday then
		setCardVariant(i, giftVariant(i, g))
		card.setLabel(giftText(g))
		setGiftIcon(card, g)
		card.icon.text.TextTransparency = 0
		card.icon.image.ImageTransparency = 0
		card.setCornerChip(nil)
	else
		-- Tomorrow's gift is a silhouette you can already see (07 §2.3); later ones stay a surprise.
		local isTomorrow = i == tomorrow
		setCardVariant(i, if i == WelcomeGifts.Days then "red" else "slate")
		card.setLabel(if isTomorrow then Text.tr(WelcomeGifts.TomorrowText) else "")
		if isTomorrow then
			setGiftIcon(card, g)
		else
			card.setIcon("?")
		end
		card.icon.text.TextTransparency = if isTomorrow then 0.55 else 0
		card.icon.image.ImageTransparency = if isTomorrow then 0.55 else 0
		card.setCornerChip(if isTomorrow then "?" else nil)
	end
	-- An opened or today's item gift is drawn as an ItemSlot (UI_STYLE §4 v2); the card's own icon
	-- hides under it. Tomorrow's silhouette and the "?" surprises keep the plain icon.
	local slot = slots[i]
	local asItem = g.kind == "item" and (opened or isToday)
	slot.button.Visible = asItem
	if asItem then
		slot.setItem(giftGlyph(g), g.rarity or 3)
		local image = AssetIds.content((AssetIds.Images :: any)[g.icon])
		if image then
			slot.icon.image.Image = image
			slot.icon.image.Visible = true
			slot.icon.text.Visible = false
		end
		card.icon.text.Visible = false
		card.icon.image.Visible = false
	end
	if opened then
		card.setFooter("claimed", Text.get("claimed"))
	elseif isToday then
		local wait = claiming()
		card.setFooter("claim", if wait then "…" else Text.get("claim"))
		card.claim.setEnabled(not wait)
	else
		card.setFooter("label", dayText(i))
	end
end

local function refreshCard()
	if not menu.isOpen() then
		return
	end
	local v: { [string]: any } = view() or {}
	local claimed = tonumber(v.claimed) or 0
	local todayIndex = tonumber(v.today)
	local tomorrow = tonumber(v.tomorrow)
	for i, card in cards do
		drawCard(i, card, claimed, todayIndex, tomorrow)
	end
	lastStatus = ""
	refreshStatus()
end

local function refreshBox()
	if not boxShouldShow() then
		return
	end
	local v = view()
	if v ~= nil and v.canClaim == true and not hinted then
		hinted = true
		local HUD = controller("HUDController")
		if HUD and HUD.showLumi then
			HUD.showLumi(Lumi.Hub.giftReady)
		end
	end
end

local function playSparkle(index: number)
	playSound("GiftOpen")
	local card = cards[index]
	if card == nil then
		return
	end
	Widgets.pop(card.root, 0.15)
	if Widgets.isReducedMotion() then
		return
	end
	sparkle.Parent = card.root
	sparkle.Visible = true
	sparkle.TextTransparency = 0
	sparkle.Rotation = 0
	sparkleScale.Scale = 0.5
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(sparkleScale, info, { Scale = 2.2 }):Play()
	TweenService:Create(sparkle, info, { TextTransparency = 1, Rotation = 90 }):Play()
	task.delay(0.95, function()
		sparkle.Visible = false
	end)
end

---------------------------------------------------------------------------------------------
-- Actions

local function claim()
	local v = view()
	if v == nil or v.canClaim ~= true or claiming() then
		return
	end
	if not ClientState.inHub() then
		toast(UI.Errors.notInHub)
		return
	end
	claimingAt = os.clock()
	playSound("UIClick")
	refreshCard()
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.ClaimWelcomeGift, nil)
		end)
		claimingAt = -math.huge
		if ok and type(result) == "table" and result.ok then
			-- The WelcomeGift event (gotIndex) plays the sparkle; the data is a fallback.
			local data = result.data
			local index = if type(data) == "table" then tonumber(data.index) else nil
			if index and justGot == nil then
				justGot = index
				playSparkle(index)
			end
		else
			local err = if ok and type(result) == "table" then result.err else nil
			toast((err and (UI.Errors :: any)[err]) or Text.get("tryAgain"))
		end
		refreshCard()
	end)
end

---------------------------------------------------------------------------------------------
-- Build

local function buildCard()
	menu = Menu.new({
		name = "WelcomeGifts",
		title = Text.get("welcomeGifts"),
		displayOrder = 14,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "gift",
	}, trove)

	-- Wide windows: Days 1-6 in three columns × two rows, Day 7 the tall card in the fourth column.
	-- Full-screen phone windows are too short for two rows of cards with a 56 pt CLAIM!, so the
	-- seven cards sit in one horizontally scrolling row there, each the full body height.
	local grid = Instance.new("ScrollingFrame")
	grid.Name = "Days"
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.Size = UDim2.fromScale(1, 1)
	grid.CanvasSize = UDim2.fromScale(1, 1)
	grid.ScrollingDirection = Enum.ScrollingDirection.X
	grid.ScrollBarThickness = 6
	grid.Parent = menu.body
	for i = 1, WelcomeGifts.Days do
		local card = RewardCard.new(grid, {
			name = "Day" .. i,
			size = UDim2.fromScale(0.25, 0.5),
			variant = "slate",
			icon = "?",
			iconScale = if i == WelcomeGifts.Days then 0.7 else 0.5,
			highlight = i == WelcomeGifts.Days,
		})
		card.hit.Selectable = false -- the CLAIM! button is the gamepad target
		trove:Connect(card.claim.button.Activated, claim)
		-- The whole claimable card is the tap target (UI_STYLE §1.7: 56 pt or more).
		trove:Connect(card.hit.Activated, function()
			if card.claim.button.Visible then
				claim()
			end
		end)
		cards[i] = card
		skins[i] = skinCard(card, "slate")
		-- Built once per card and re-set by drawCard; it fills the card's icon square.
		local slot = ItemSlot.new(card.icon.root, { name = "ItemSlot" })
		slot.button.Size = UDim2.fromScale(1, 1)
		slot.button.Selectable = false
		slot.button.Visible = false
		trove:Connect(slot.button.Activated, function()
			if card.claim.button.Visible then
				claim()
			end
		end)
		slots[i] = slot
	end
	local function placeCards(compact: boolean)
		local x = 0
		for i, card in cards do
			local last = i == WelcomeGifts.Days
			if compact then
				local w = if last then COMPACT_LAST_W else COMPACT_CARD_W
				card.root.Size = UDim2.new(0, w, 1, -10)
				card.root.Position = UDim2.fromOffset(x, 0)
				x += w + GAP
			elseif last then
				card.root.Size = UDim2.new(0.25, -GAP * 3 / 4, 1, 0)
				card.root.Position = UDim2.new(0.75, GAP * 3 / 4, 0, 0)
			else
				local col = (i - 1) % 3
				local row = (i - 1) // 3
				card.root.Size = UDim2.new(0.25, -GAP * 3 / 4, 0.5, -GAP / 2)
				card.root.Position = UDim2.new(col * 0.25, col * GAP / 4, row * 0.5, row * GAP / 2)
			end
		end
		grid.CanvasSize = if compact then UDim2.new(0, x - GAP, 1, 0) else UDim2.fromScale(1, 1)
		grid.ScrollBarThickness = if compact then 6 else 0
	end
	placeCards(menu.isCompact())
	trove:Add(menu.onLayout(placeCards))

	-- One sparkle label, moved onto the card that was just opened.
	sparkle = Widgets.label(nil, "Sparkle", "✨", 90, UDim2.fromScale(1, 1), nil, true)
	sparkle.ZIndex = 14
	sparkle.Visible = false
	sparkleScale = Instance.new("UIScale")
	sparkleScale.Parent = sparkle
	trove:Add(sparkle)

	trove:Add(menu.onClosed(function()
		justGot = nil
		sparkle.Visible = false
	end))
end

---------------------------------------------------------------------------------------------
-- Public API

function WelcomeGiftController.open()
	if ClientState.isKilled("welcomeGifts") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not boxShouldShow() then
		return
	end
	if not menu.open() then
		return
	end
	justGot = nil
	refreshCard()
	-- "Next in 18h 26m" ticks once a second while the window is open (no per-frame work).
	menu.openTrove:Add(task.spawn(function()
		while true do
			task.wait(STATUS_TICK)
			refreshStatus()
		end
	end))
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		local v = view()
		local today = if v then tonumber(v.today) else nil
		local card = if today then cards[today] else nil
		GuiService.SelectedObject = if card and card.claim.button.Visible
			then card.claim.button
			else menu.closeToy.button
	end
	if not firstOpenSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Gifts) then
		firstOpenSent = true
		Remotes.wait().Intent
			:FireServer(
				Protocol.IntentAction.TutorialAck,
				Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Gifts
			)
	end
end

function WelcomeGiftController.close()
	menu.close()
end

function WelcomeGiftController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

-- Extension (contract gap): the HUD gift button, e.g. for a tutorial pointer. The gift box lives
-- in the HUD's top-right tile row (UI_STYLE §5); nil while that tile is hidden.
function WelcomeGiftController.getBoxButton(): GuiObject?
	local HUD = controller("HUDController")
	if HUD and HUD.getTileButton then
		return HUD.getTileButton("gift")
	end
	return nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function WelcomeGiftController.Init(reg: Types.Registry)
	registry = reg
	buildCard()
end

function WelcomeGiftController.Start()
	trove:Add(StateEvents.on(Protocol.StateEvent.WelcomeGift, function(ev)
		local got = tonumber(ev.gotIndex)
		if got and menu.isOpen() and justGot == nil then
			justGot = got
			playSparkle(got)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "welcome" or what == "room" or what == "live" or what == "level" or what == "profile" then
			refreshBox()
			if menu.isOpen() and not boxShouldShow() and justGot == nil then
				menu.close()
			else
				refreshCard()
			end
		end
	end))
	trove:Add(StateEvents.on(Protocol.StateEvent.Teleport, function()
		menu.close()
	end))
	refreshBox()
end

function WelcomeGiftController.Destroy()
	menu.close()
	trove:Clean()
end

return WelcomeGiftController
