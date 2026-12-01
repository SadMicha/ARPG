--!strict
-- Welcome Gifts (07 §2.3, GDD 3.1 "Tomorrow's gift", ARCHITECTURE §6.26): from L11 a gift box sits on
-- the hub HUD (a "!" dot only when today's gift waits). Tap → a card with today's gift big and an
-- Open button (Request ClaimWelcomeGift), then a sparkle and what you got. Tomorrow's gift is always
-- there as a dark silhouette with "Tomorrow!". Counted by days played, never a timer, never a push;
-- after the 7th gift the box goes away for good. DailyService owns the truth (StateEvent WelcomeGift).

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
local Shop = require(Shared.Config.Shop)
local Lumi = require(Shared.Config.Lumi)
local UI = require(Shared.Config.UI)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Menu = require(UIFolder.Menu)
local IconText = require(UIFolder.IconText)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 600
local MENU_H = 470
local EDGE = 16
local BOX = 64
local BOX_TOP = EDGE + 72 + 12 + 64 + 12 -- under the Bag button and the Quick Chat button
local TOP_ROW_LEFT = 72 + 16 + 56 + 14 -- touch: left of the Bag and the Settings gear
local PIP = 30
local GAP = 10
local CLAIM_TIMEOUT = 4

local RARITY_NAME = { "Common", "Magic", "Rare", "Legendary" }
-- Cosmetic category -> Glyphs.ActionIcon key (shown with Widgets.setIcon).
local COSMETIC_GLYPH: { [string]: string } = {
	nameplate = "catNameplate",
	glow = "catGlow",
	back = "catBack",
	title = "catTitle",
	skin = "catSkin",
	emote = "catEmote",
}

local WelcomeGiftController = {}

type Gift = { kind: string, amount: number?, rarity: number?, ids: { string }?, icon: string }
type GiftView = { frame: Frame, glyph: TextLabel, image: ImageLabel, text: TextLabel, caption: TextLabel }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu

local boxGui: ScreenGui
local boxToy: Widgets.ToyButton
local boxDot: TextLabel
local boxBob: UIScale
local pips: { TextLabel } = {}
local header: TextLabel
local todayView: GiftView
local tomorrowView: GiftView
local openToy: Widgets.ToyButton
local sparkle: TextLabel

local claimingAt = -math.huge
local firstOpenSent = false
local hinted = false
local justGot: number? = nil -- the gift opened while this card is up (sparkle + "You got")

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
	return (base and COSMETIC_GLYPH[base]) or "sparkle"
end

local function giftText(g: Gift): string
	if g.kind == "gold" then
		return string.format("%d Gold", g.amount or 0)
	elseif g.kind == "item" then
		return string.format("%s item", RARITY_NAME[g.rarity or 3] or "Rare")
	end
	local names: { string } = {}
	local ids: { string } = g.ids or {}
	for _, id in ids do
		local def = (Shop.Cosmetics :: any)[id]
		if def then
			table.insert(names, def.name)
		end
	end
	return table.concat(names, " + ")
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

---------------------------------------------------------------------------------------------
-- Drawing

local function setGift(gv: GiftView, g: Gift?, silhouette: boolean)
	if g == nil then
		Widgets.setIcon(gv.glyph, "")
		gv.image.Visible = false
		gv.text.Text = ""
		return
	end
	local image = AssetIds.content((AssetIds.Images :: any)[g.icon])
	gv.image.Visible = image ~= nil
	gv.image.Image = image or ""
	gv.glyph.Visible = image == nil
	Widgets.setIcon(gv.glyph, giftGlyph(g), 0.8)
	-- The silhouette keeps the shape but hides what it is (07 §2.3: you can see that one is coming).
	gv.glyph.TextColor3 = if silhouette then Theme.Ink else Theme.White
	IconText.fade(gv.glyph, if silhouette then 0.15 else 0)
	local glyphImage = gv.glyph:FindFirstChild("IconImage")
	if glyphImage and glyphImage:IsA("ImageLabel") then
		glyphImage.ImageColor3 = if silhouette then Theme.Ink else Color3.new(1, 1, 1)
	end
	gv.image.ImageColor3 = if silhouette then Theme.Ink else Color3.new(1, 1, 1)
	gv.text.Text = if silhouette then "?" else giftText(g)
end

local function refreshBox()
	local show = boxShouldShow()
	boxGui.Enabled = show
	if not show then
		return
	end
	local v = view()
	local ready = v ~= nil and v.canClaim == true
	boxDot.Visible = ready
	if ready and not hinted then
		hinted = true
		local HUD = controller("HUDController")
		if HUD and HUD.showLumi then
			HUD.showLumi(Lumi.Hub.giftReady)
		end
	end
end

local function refreshCard()
	if not menu.isOpen() then
		return
	end
	local v: { [string]: any } = view() or {}
	local claimed = tonumber(v.claimed) or 0
	local todayIndex = tonumber(v.today)
	header.Text = string.format(
		"Gift %d of %d",
		math.min(claimed + (if todayIndex then 1 else 0), WelcomeGifts.Days),
		WelcomeGifts.Days
	)
	for i, pip in pips do
		if i <= claimed then
			Widgets.setIcon(pip, "check", 0.85)
			pip.BackgroundColor3 = Theme.Better
		elseif i == todayIndex then
			Widgets.setIcon(pip, "gift", 0.85)
			pip.BackgroundColor3 = Theme.Gold
		else
			Widgets.setIcon(pip, tostring(i))
			pip.BackgroundColor3 = Theme.Disabled
		end
	end
	if todayIndex then
		todayView.caption.Text = "Today!"
		setGift(todayView, gift(todayIndex), false)
		local wait = claiming()
		openToy.button.Visible = true
		openToy.setText(if wait then "…" else "Open!")
		openToy.setColor(if wait then Theme.Disabled else Theme.Better)
	else
		-- Already opened today (or every gift is opened): show what you got.
		local last = justGot or (if claimed > 0 then claimed else nil)
		todayView.caption.Text = if v.done == true then "All gifts opened!" else "Opened!"
		setGift(todayView, gift(last), false)
		openToy.button.Visible = false
	end
	local tomorrowIndex = tonumber(v.tomorrow)
	tomorrowView.frame.Visible = tomorrowIndex ~= nil
	tomorrowView.caption.Text = WelcomeGifts.TomorrowText
	setGift(tomorrowView, gift(tomorrowIndex), true)
end

local function playSparkle()
	playSound("GiftOpen")
	Widgets.pop(todayView.frame, 0.3)
	sparkle.Visible = true
	IconText.fade(sparkle, 0)
	sparkle.Rotation = 0
	local scale = sparkle:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = sparkle
	scale.Scale = 0.5
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(scale, info, { Scale = 2.2 }):Play()
	TweenService:Create(sparkle, info, { TextTransparency = 1, Rotation = 90 }):Play()
	local sparkleImage = sparkle:FindFirstChild("IconImage")
	if sparkleImage and sparkleImage:IsA("ImageLabel") then
		TweenService:Create(sparkleImage, info, { ImageTransparency = 1 }):Play()
	end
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
			if type(data) == "table" and tonumber(data.index) and justGot == nil then
				justGot = tonumber(data.index)
				playSparkle()
			end
		else
			local err = if ok and type(result) == "table" then result.err else nil
			toast((err and (UI.Errors :: any)[err]) or "Try again")
		end
		refreshCard()
	end)
end

---------------------------------------------------------------------------------------------
-- Build

local function giftCard(parent: Instance, name: string, size: UDim2, pos: UDim2, dark: boolean): GiftView
	local frame = Widgets.frame(parent, name, size, pos, if dark then Theme.Ink else Theme.Parchment)
	frame.BackgroundTransparency = if dark then 0.3 else 0
	Widgets.corner(frame, 0.1)
	Widgets.stroke(frame, 3, if dark then Theme.Disabled else Theme.Gold)
	local caption = Widgets.label(frame, "Caption", "", 22, UDim2.new(1, -12, 0, 30), UDim2.fromOffset(6, 6), true)
	caption.TextColor3 = if dark then Theme.Text else Theme.TextOnParchment
	if not dark then
		Widgets.noStroke(caption)
	end
	local glyph = Widgets.label(
		frame,
		"Glyph",
		"",
		if dark then 64 else 90,
		UDim2.fromScale(1, 0.55),
		UDim2.fromScale(0, 0.18),
		true
	)
	local image = Instance.new("ImageLabel")
	image.Name = "Image"
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	image.Size = UDim2.fromScale(0.6, 0.5)
	image.Position = UDim2.fromScale(0.2, 0.2)
	image.Visible = false
	image.Parent = frame
	local text = Widgets.label(frame, "Text", "", 22, UDim2.new(1, -12, 0, 52), UDim2.new(0, 6, 1, -58), true)
	text.TextColor3 = if dark then Theme.Text else Theme.TextOnParchment
	if not dark then
		Widgets.noStroke(text)
	end
	return { frame = frame, glyph = glyph, image = image, text = text, caption = caption }
end

local function buildCard()
	menu = Menu.new({
		name = "WelcomeGifts",
		title = "WELCOME GIFTS",
		icon = "gift",
		headerColor = Theme.HeaderGift,
		displayOrder = 14,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
	}, trove)

	header = Widgets.label(menu.body, "Header", "", 22, UDim2.new(1, 0, 0, 28), nil, true)
	header.TextXAlignment = Enum.TextXAlignment.Left
	local pipRow = Widgets.frame(menu.body, "Pips", UDim2.new(1, 0, 0, PIP), UDim2.fromOffset(0, 32))
	local pipList = Instance.new("UIListLayout")
	pipList.FillDirection = Enum.FillDirection.Horizontal
	pipList.Padding = UDim.new(0, 6)
	pipList.SortOrder = Enum.SortOrder.LayoutOrder
	pipList.Parent = pipRow
	for i = 1, WelcomeGifts.Days do
		local pip = Widgets.label(pipRow, "Pip" .. i, tostring(i), 16, UDim2.fromOffset(PIP + 6, PIP), nil, true)
		pip.BackgroundTransparency = 0
		pip.LayoutOrder = i
		Widgets.corner(pip, 0.5)
		pips[i] = pip
	end

	local top = 32 + PIP + GAP
	local cards = Widgets.frame(menu.body, "Cards", UDim2.new(1, 0, 1, -top - 80), UDim2.fromOffset(0, top))
	todayView = giftCard(cards, "Today", UDim2.new(0.6, -GAP / 2, 1, 0), UDim2.new(), false)
	tomorrowView = giftCard(cards, "Tomorrow", UDim2.new(0.4, -GAP / 2, 1, 0), UDim2.new(0.6, GAP / 2, 0, 0), true)

	sparkle = Widgets.label(todayView.frame, "Sparkle", "", 90, UDim2.fromScale(1, 1), nil, true)
	sparkle.ZIndex = 6
	Widgets.setIcon(sparkle, "sparkle", 0.6)
	sparkle.Visible = false

	openToy = Widgets.toyButton(
		menu.body,
		"Open",
		UDim2.new(1, 0, 0, 68),
		UDim2.new(0, 0, 1, -70),
		Theme.Better,
		"Open!",
		30,
		nil,
		true
	)
	openToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(openToy.label)
	trove:Connect(openToy.button.Activated, claim)

	trove:Add(menu.onClosed(function()
		justGot = nil
	end))
end

local function buildBox()
	local gui, canvas, stopScale = Widgets.screenGui("GiftBox", 7)
	boxGui = gui
	gui.Enabled = false
	trove:Add(stopScale)
	trove:Add(gui)
	if Widgets.hasSkin() then
		boxToy = Widgets.navButton(
			canvas,
			"GiftBox",
			BOX,
			UDim2.new(1, -EDGE - BOX, 0, BOX_TOP + 10),
			Theme.HeaderGift,
			"gift"
		)
	else
		boxToy = Widgets.toyButton(
			canvas,
			"GiftBox",
			UDim2.fromOffset(BOX, BOX),
			UDim2.new(1, -EDGE - BOX, 0, BOX_TOP),
			Theme.Gold,
			"🎁",
			32,
			true
		)
		Widgets.setIcon(boxToy.label, "gift", 0.75)
		boxToy.label.TextColor3 = Theme.Ink
	end
	boxBob = Instance.new("UIScale")
	boxBob.Parent = boxToy.button
	boxDot = Widgets.label(boxToy.button, "Dot", "!", 20, UDim2.fromOffset(24, 24), UDim2.new(1, -18, 0, -6), true)
	boxDot.BackgroundColor3 = Theme.Danger
	boxDot.BackgroundTransparency = 0
	boxDot.ZIndex = 5
	Widgets.corner(boxDot, 0.5)
	boxDot.Visible = false
	trove:Connect(boxToy.button.Activated, function()
		if menu.isOpen() then
			menu.close()
		else
			WelcomeGiftController.open()
		end
	end)
	-- A gentle bob while a gift waits; the box never shakes or counts down.
	trove:Add(task.spawn(function()
		while true do
			task.wait(0.05)
			if boxGui.Enabled and boxDot.Visible then
				boxBob.Scale = 1 + math.abs(math.sin(os.clock() * 3)) * 0.08
			elseif boxBob.Scale ~= 1 then
				boxBob.Scale = 1
			end
		end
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
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = if openToy.button.Visible then openToy.button else menu.closeToy.button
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

-- Extension (contract gap): the HUD gift box, e.g. for a tutorial pointer.
function WelcomeGiftController.getBoxButton(): GuiObject?
	return if boxGui and boxGui.Enabled then boxToy.button else nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function WelcomeGiftController.Init(reg: Types.Registry)
	registry = reg
	buildCard()
	buildBox()
end

-- Touch screens: Roblox's own jump button (hub jumping is on) sits in the bottom-right, right
-- where the box would be; the box moves to the top row, left of the Settings gear.
local function placeBox()
	if boxToy == nil then
		return
	end
	local Input = controller("InputController")
	local touch = Input and Input.getInputKind and Input.getInputKind() == "Touch"
	boxToy.button.Position = if touch
		then UDim2.new(1, -EDGE - TOP_ROW_LEFT - BOX, 0, EDGE + 18)
		else UDim2.new(1, -EDGE - BOX, 0, BOX_TOP + 10)
end

function WelcomeGiftController.Start()
	placeBox()
	local Input = controller("InputController")
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(placeBox))
	end
	trove:Add(StateEvents.on(Protocol.StateEvent.WelcomeGift, function(ev)
		local got = tonumber(ev.gotIndex)
		if got and menu.isOpen() and justGot == nil then
			justGot = got
			playSparkle()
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
