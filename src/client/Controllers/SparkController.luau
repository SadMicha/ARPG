--!strict
-- Spark cards (02 §3, 05 §5.2; ARCHITECTURE §6.13). When the server offers Sparks (SparkOffer, sent
-- only after a room clear or in the hub), two big cards appear: icon, name and ≤ 12 words each,
-- never a number. Tap one → it flips and sparkles → Intent ChooseSpark. The first card ever is the
-- one guided moment (Sparks.CardPrompt + a ghost hand) and acks "sparkCardSeen"; the Special Spark
-- (L16) uses Sparks.SpecialPrompt. In the hub a picked Spark can be changed for free (Respec of
-- that slot, then the new pick). Keeps the HUD's ✦ / "!" skill badges in sync.
-- [v3] Vela's cards are data (Config/Sparks.vela); card words go through UI/Text so Roblox
-- auto-translation reaches them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local SparksConfig = require(Shared.Config.Sparks)
local Skills = require(Shared.Config.Skills)
local Heroes = require(Shared.Config.Heroes)
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local Scale = require(UIFolder.Scale)
local RewardCard = require(UIFolder.RewardCard)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local OPEN_DELAY = 0.6 -- after a room clear, let the last death burst play first
local CHOICE_TIMEOUT = 3 -- seconds to wait for SparksChanged before unlocking the cards again
local SUBTITLE_H = 36
local FOOTER_H = 34
local CARD_GAP = 16
local GHOST_BOB_PX = 12
local CARD_ICON_SCALE = 0.3 -- of the card width; the words take the lower half
local NAME_PX = 30
local SKILL_SLOTS = { "attack", "skill1", "skill2", "super" } -- slots with a HUD button

local SparkController = {}

type CardView = {
	pick: string, -- "A" | "B"
	card: RewardCard.RewardCard, -- purple striped card (CardPurple); `hit` is the tap target
	text: TextLabel,
	scale: UIScale,
}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local subtitle: TextLabel
local footer: TextLabel
local cardRow: Frame
local cards: { CardView } = {}
local ghostHand: TextLabel

local currentSlot: string? = nil
local roomState = "" -- last StateEvent Room state ("fighting" | "cleared" | "locked")
local dismissed = false -- closed with X: wait for the next offer before opening by itself
local busyUntil = 0 -- a pick is on its way; ignore taps until SparksChanged (or the timeout)
local guided = false -- the first-card-ever guided moment is on screen

---------------------------------------------------------------------------------------------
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

-- The Palette.MenuScreens card key for a RewardCard variant ("green" turns teal under the
-- red-green color-blind presets, like Theme.card("green")).
function Look.cardKey(variant: string): string
	local key = string.upper(string.sub(variant, 1, 1)) .. string.sub(variant, 2)
	if MP["Card" .. key .. "Rim"] == nil then
		return "Slate"
	end
	local swaps = (Palette.ColorBlind :: any)[Theme.colorBlind()]
	if key == "Green" and swaps and swaps.ArcadeCardGreenTop then
		return "GreenTeal"
	end
	return key
end

-- daily-rewards.png card anatomy on a card-like frame (Ink outline already on it): the measured
-- 5-stop face, the reference's stripe strength, a darker bottom band and a solid 3 pt light rim
-- inside the outline. Returns paint(variant); a color-blind change repaints after the kit's own
-- repaint (deferred), so the measured face always wins.
function Look.face(root: GuiObject, variant: string): (string) -> ()
	local shade = root:FindFirstChild("Shade")
	local gradient = if shade and shade:IsA("UIGradient") then shade else Widgets.fill(root, Theme.card(variant))
	local old = root:FindFirstChild("Stripes")
	if old then
		old:Destroy()
	end
	Widgets.stripes(root, MS.cardStripeTransparency)
	local band =
		Widgets.frame(root, "BottomBand", UDim2.fromScale(1, MS.cardBandRatio), UDim2.fromScale(0, 1), Color3.new())
	band.AnchorPoint = Vector2.new(0, 1)
	band.ZIndex = 1
	local r = MS.cardRimPx
	local rim = Widgets.frame(root, "Rim", UDim2.new(1, -2 * r, 1, -2 * r), UDim2.fromOffset(r, r))
	rim.ZIndex = 2
	local rimStroke = Widgets.stroke(rim, r, Color3.new(1, 1, 1), 0)
	rimStroke.LineJoinMode = Enum.LineJoinMode.Miter
	local current = variant
	local function apply()
		local key = Look.cardKey(current)
		gradient.Color = Look.sequence(MS.cardStops, MP["Card" .. key .. "Stops"])
		rimStroke.Color = Color.fromHex(MP["Card" .. key .. "Rim"])
		band.BackgroundColor3 = Color.fromHex(MP["Card" .. key .. "Band"])
	end
	apply()
	Widgets.onRepaint(root, function()
		task.defer(apply)
	end)
	return function(v: string)
		current = v
		apply()
	end
end

-- Dresses a kit RewardCard with Look.face; its setVariant keeps working and repaints both.
function Look.card(card: RewardCard.RewardCard, variant: string)
	local paint = Look.face(card.root, variant)
	local kitSetVariant = card.setVariant
	card.setVariant = function(v: string)
		kitSetVariant(v)
		paint(v)
	end
	card.setVariant(variant)
end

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

local function fireIntent(action: number, arg: any)
	Remotes.wait().Intent:FireServer(action, arg)
end

local function activeHeroId(): string
	local profile = ClientState.get()
	return if profile then profile.activeHero else Heroes.Starting
end

local function heroSparks(): { [string]: Types.SparkDef }?
	return (SparksConfig :: any)[activeHeroId()]
end

local function currentPick(slot: string): string?
	local hero = ClientState.hero()
	local pick = hero and hero.sparks[slot]
	return if pick == "A" or pick == "B" then pick else nil
end

-- Offered slots that still have no pick for the active hero (the offer may be a frame stale).
local function pendingSlots(): { string }
	local out: { string } = {}
	for _, slot in ClientState.sparkOffer() do
		if currentPick(slot) == nil and heroSparks() and (heroSparks() :: any)[slot] then
			table.insert(out, slot)
		end
	end
	return out
end

-- Sparks are never picked mid-fight (02 §3): the hub, or a cleared room with no aggro.
local function safeNow(): boolean
	if ClientState.inHub() then
		return true
	end
	if roomState == "fighting" then
		return false
	end
	local Renderer = controller("EntityRenderer")
	return not (Renderer and Renderer.getAggroCount and Renderer.getAggroCount() > 0)
end

local function sparkTaught(): boolean
	local profile = ClientState.get()
	return profile ~= nil and profile.tutorial.sparkTaught == true
end

-- What the skill (or the Special) is called, for the card view's subtitle.
local function slotName(slot: string): string
	local def = (Heroes :: any)[activeHeroId()]
	if def == nil then
		return ""
	end
	if slot == "special" then
		return if def.special and def.special.name then def.special.name else "Special"
	end
	local skillId = def.skills and def.skills[slot]
	local skill = skillId and (Skills :: any)[skillId]
	return if skill then skill.name else ""
end

local function refreshBadges()
	local HUD = controller("HUDController")
	if HUD == nil or HUD.setSparkBadge == nil then
		return
	end
	local offer = ClientState.sparkOffer()
	for _, slot in SKILL_SLOTS do
		local state = if currentPick(slot) then "picked" elseif table.find(offer, slot) then "waiting" else "none"
		HUD.setSparkBadge(slot, state)
	end
end

---------------------------------------------------------------------------------------------
-- Build

-- A Spark card is a purple RewardCard (UI_STYLE §6: items and Sparks are purple), dressed like
-- playtime-rewards.png's potion cards (Look.card: measured face, rim and band): the name on top,
-- the icon, then the words. Never a number. The picked card wears the yellow highlight frame and a
-- "✦ Your pick" footer.
local function newCard(pick: string): CardView
	local card = RewardCard.new(cardRow, {
		name = "Card" .. pick,
		size = UDim2.fromScale(0.5, 1),
		variant = "purple",
		label = "",
		icon = "spark",
		iconScale = CARD_ICON_SCALE,
	})
	Look.card(card, "purple")
	local scale = Instance.new("UIScale")
	scale.Parent = card.root

	-- A bigger name than a reward label: it is the card's headline.
	card.label.Size = UDim2.new(1, -16, 0, NAME_PX + 14)
	card.label.Position = UDim2.fromOffset(8, 8)
	card.label.TextSize = Theme.textSize(NAME_PX)
	Widgets.fit(card.label, card.label.TextSize)
	card.icon.root.Position = UDim2.fromScale(0.5, 0.33)

	local text = Widgets.label(
		card.root,
		"Text",
		"",
		22,
		UDim2.new(1, -28, 0.5, -UI.Arcade.card.footerH - 12),
		UDim2.new(0, 14, 0.5, 4),
		false
	)
	text.TextYAlignment = Enum.TextYAlignment.Top
	text.ZIndex = 3

	return { pick = pick, card = card, text = text, scale = scale }
end

local function layoutCards()
	local half = CARD_GAP / 2
	cards[1].card.root.Size = UDim2.new(0.5, -half, 1, 0)
	cards[1].card.root.Position = UDim2.new()
	cards[2].card.root.Size = UDim2.new(0.5, -half, 1, 0)
	cards[2].card.root.Position = UDim2.new(0.5, half, 0, 0)
end

---------------------------------------------------------------------------------------------
-- Show / pick

local function paintCard(view: CardView, option: Types.SparkOption, picked: boolean)
	local card = view.card
	local image = AssetIds.content((AssetIds.Images :: any)[option.icon])
	if image then
		card.icon.image.Image = image
		card.icon.image.Visible = true
		card.icon.text.Visible = false
	else
		card.setIcon("spark")
	end
	card.setLabel(Text.tr(option.name))
	view.text.Text = Text.tr(option.text)
	card.setHighlight(picked)
	card.setFooter(if picked then "label" else "none", Glyphs.ActionIcon.spark .. " Your pick")
	view.scale.Scale = 1
end

local stopGuideGlows: { () -> () } = {}

local function endGuide()
	guided = false
	ghostHand.Visible = false
	for _, stop in stopGuideGlows do
		stop()
	end
	table.clear(stopGuideGlows)
end

local function fill(slot: string): boolean
	local defs = heroSparks()
	local def = defs and (defs :: any)[slot]
	if def == nil then
		return false
	end
	currentSlot = slot
	local pick = currentPick(slot)
	menu.title.Text = Text.tr(if slot == "special" then SparksConfig.SpecialPrompt else SparksConfig.CardPrompt)
	subtitle.Text = string.format("%s  %s", Glyphs.ActionIcon.spark, slotName(slot))
	paintCard(cards[1], def.A, pick == "A")
	paintCard(cards[2], def.B, pick == "B")
	local canChange = pick == nil or ClientState.inHub()
	footer.Text = Text.tr(if canChange then SparksConfig.Footer else UI.Toasts.sparkHubOnly)
	endGuide()
	if not sparkTaught() and pick == nil then
		-- The one guided card moment (05 §2): a ghost hand and both cards glowing.
		guided = true
		ghostHand.Visible = true
		for _, card in cards do
			table.insert(stopGuideGlows, Widgets.glow(card.card.root))
		end
	end
	return true
end

-- Next offered slot after a pick, or close when nothing waits.
local function advance()
	busyUntil = 0
	if not menu.isOpen() then
		return
	end
	local slot = currentSlot
	if slot and currentPick(slot) == nil then
		fill(slot)
		return
	end
	local pending = pendingSlots()
	if #pending > 0 then
		fill(pending[1])
	else
		if slot then
			fill(slot) -- show "✦ Your pick" for a moment before closing
		end
		task.delay(0.5, function()
			if busyUntil == 0 and #pendingSlots() == 0 then
				menu.close()
			end
		end)
	end
end

local function flip(card: CardView)
	-- A quick squash to nothing and back reads as a card flip; stars pop around it. Reduced Motion
	-- keeps only the highlight that follows.
	if Widgets.isReducedMotion() then
		return
	end
	local half = UI.SparkCards.flipSeconds / 2
	Widgets.tween(card.scale, half, { Scale = 0.85 })
	task.delay(half, function()
		card.scale.Scale = 1.08
		Widgets.tween(card.scale, half, { Scale = 1 }, Enum.EasingStyle.Back)
	end)
	for i = 1, 5 do
		local star = Widgets.label(
			card.card.root,
			"Sparkle",
			Glyphs.ActionIcon.spark,
			26,
			UDim2.fromOffset(30, 30),
			UDim2.fromScale(0.5, 0.45),
			true
		)
		star.TextColor3 = Theme.Arcade.GoldText
		star.ZIndex = 14
		local a = (i / 5) * math.pi * 2
		Widgets.tween(star, 0.5, {
			Position = UDim2.new(0.5 + math.cos(a) * 0.45, -15, 0.45 + math.sin(a) * 0.35, -15),
			TextTransparency = 1,
		})
		task.delay(0.55, function()
			star:Destroy()
		end)
	end
end

local function choose(card: CardView)
	local slot = currentSlot
	if slot == nil or os.clock() < busyUntil then
		return
	end
	local current = currentPick(slot)
	if current == card.pick then
		playSound("UIClick")
		advance()
		return
	end
	if current ~= nil and not ClientState.inHub() then
		-- Changing a pick is a hub thing (02 §5); a first pick works after any room clear.
		playSound("UIInvalid")
		local HUD = controller("HUDController")
		if HUD and HUD.toast then
			HUD.toast(UI.Toasts.sparkHubOnly, "info")
		end
		return
	end
	if not safeNow() then
		playSound("UIInvalid")
		return
	end
	busyUntil = os.clock() + CHOICE_TIMEOUT
	playSound("SparkCardFlip")
	flip(card)
	if current ~= nil then
		fireIntent(Protocol.IntentAction.Respec, slot) -- free and hub-only; the new pick follows
	end
	fireIntent(Protocol.IntentAction.ChooseSpark, { slot = slot, pick = card.pick })
	if guided or not sparkTaught() then
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.SparkCardSeen)
	end
	endGuide()
	task.delay(CHOICE_TIMEOUT, function()
		if busyUntil ~= 0 and os.clock() >= busyUntil then
			advance() -- no answer: let the player try again
		end
	end)
end

local function stepGhost()
	if not guided then
		return
	end
	-- The fingertip taps card A from below, bobbing like a tap (same ghost as the prologue).
	local target = cards[1].card.root
	local center = Scale.toCanvas(menu.canvas, target.AbsolutePosition + target.AbsoluteSize / 2)
	local bob = if Widgets.isReducedMotion() then 0 else math.abs(math.sin(os.clock() * 4)) * GHOST_BOB_PX
	ghostHand.Position = UDim2.fromOffset(center.X - 32, center.Y + 10 + bob)
end

---------------------------------------------------------------------------------------------
-- Public API

function SparkController.open(slot: string?): ()
	local target = slot
	if target == nil then
		target = pendingSlots()[1]
	end
	if target == nil then
		return
	end
	if menu.isOpen() then
		fill(target :: string)
		return
	end
	if not fill(target :: string) then
		return
	end
	if not menu.open() then
		return
	end
	busyUntil = 0
	dismissed = false
	layoutCards()
	menu.openTrove:Connect(RunService.RenderStepped, stepGhost)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = cards[1].card.hit
	end
end

function SparkController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function maybeAutoOpen()
	if dismissed or menu.isOpen() or #pendingSlots() == 0 then
		return
	end
	task.delay(OPEN_DELAY, function()
		-- Another menu (Bag, Map...) keeps priority; the "!" badge waits instead.
		local Bag = controller("BagController")
		local Map = controller("MapController")
		local busy = (Bag and Bag.isOpen and Bag.isOpen()) or (Map and Map.isOpen and Map.isOpen())
		if not dismissed and not menu.isOpen() and not busy and safeNow() and #pendingSlots() > 0 then
			SparkController.open()
		end
	end)
end

function SparkController.Init(reg: Types.Registry)
	registry = reg
	menu = Menu.new({
		name = "Sparks",
		title = SparksConfig.CardPrompt,
		displayOrder = 14,
		width = 760,
		height = 470,
		controller = controller,
		icon = "spark",
	}, trove)

	subtitle = Widgets.label(menu.body, "Skill", "", 24, UDim2.new(1, 0, 0, SUBTITLE_H), nil, true)
	subtitle.TextColor3 = Theme.Arcade.GoldText
	cardRow = Widgets.frame(
		menu.body,
		"Cards",
		UDim2.new(1, 0, 1, -SUBTITLE_H - FOOTER_H - 8),
		UDim2.fromOffset(0, SUBTITLE_H + 4)
	)
	cards[1] = newCard("A")
	cards[2] = newCard("B")
	layoutCards()
	footer =
		Widgets.label(menu.body, "Footer", "", 20, UDim2.new(1, 0, 0, FOOTER_H), UDim2.new(0, 0, 1, -FOOTER_H), false)

	ghostHand = Widgets.label(menu.canvas, "Ghost", "👆", 56, UDim2.fromOffset(64, 64), nil, true)
	ghostHand.ZIndex = 30
	ghostHand.Visible = false

	for _, card in cards do
		trove:Connect(card.card.hit.Activated, function()
			choose(card)
		end)
	end
	trove:Add(menu.onClosed(function()
		endGuide()
		if #pendingSlots() > 0 then
			dismissed = true -- "later": the "!" badge stays, the next offer opens again
		end
		currentSlot = nil
	end))
end

function SparkController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.SparkOffer, function()
		dismissed = false
		refreshBadges()
		maybeAutoOpen()
	end))
	trove:Add(StateEvents.on(E.SparksChanged, function(ev)
		refreshBadges()
		local slot = currentSlot
		if not menu.isOpen() or ev.heroId ~= activeHeroId() or slot == nil then
			return
		end
		if busyUntil ~= 0 and currentPick(slot) ~= nil then
			advance() -- our pick landed: next waiting card, or close
		else
			-- A hub change sends Respec first (the slot is empty for a moment): just repaint.
			fill(slot)
		end
	end))
	trove:Add(StateEvents.on(E.Room, function(ev)
		roomState = if type(ev.state) == "string" then ev.state else ""
		if roomState == "fighting" and menu.isOpen() and not ClientState.inHub() then
			menu.close() -- never mid-fight; the server re-offers after the next clear
		end
	end))
	trove:Add(StateEvents.on(E.HeroSwitched, function()
		if menu.isOpen() then
			menu.close()
		end
		refreshBadges()
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "profile" or what == "hero" or what == "sparks" or what == "level" then
			refreshBadges()
		end
	end))
	refreshBadges()
end

function SparkController.Destroy()
	menu.close()
	trove:Clean()
end

return SparkController
