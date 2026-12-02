--!strict
-- The Shop station screen (07 §4, ARCHITECTURE §6.23): "Robux buys looks, storage and a thank-you.
-- It never buys strength or chance." Drawn like UI_STYLE §6: product RewardCards in a grid (Shop.Items
-- order, Gold looks first), each with a yellow BUY button carrying its price (coin or R$). A tap on a
-- card shows the look on your own hero in the preview panel (a ViewportFrame clone of
-- HeroModels.<Hero> dressed from Shop.Cosmetics colors). BUY → Request BuyCosmetic (the SERVER shows
-- the Roblox prompt; that prompt is the only confirm), owned looks → Wear / Take off in the panel
-- (Request EquipCosmetic). The Stash tab card shows "n / 4", the Supporter card lists its looks. A
-- last "Your looks" grid lists looks earned elsewhere (gifts, Prism Climb, Founder) so they can be
-- worn too. Cards are pooled per product and re-set on every refresh. The banner status line shows
-- your Gold. No timers, no discounts, no random boxes, never opened by itself, never outside the hub.

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Shop = require(Shared.Config.Shop)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Palette = require(Shared.Config.Palette)
local Progression = require(Shared.Config.Progression)
local UI = require(Shared.Config.UI)
local Unlocks = require(Shared.Logic.Unlocks)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local RewardCard = require(UIFolder.RewardCard)
local ArcadeButton = require(UIFolder.ArcadeButton)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 860
local MENU_H = 580
local CARD_W = 172
local CARD_H = 244
local BUY_H = 62
local LOOK_H = 72 -- the Wear button inside is LOOK_H - 16 = 56 (touch minimum), clear of the rim
local GAP = 10
local SECTION_H = 30
local DETAIL_PAD = UI.ScreenCards.infoRimPx + 4 -- preview inset from the detail panel's edge (inside its rim)
local SPIN_SPEED = 0.6 -- rad/s of the preview turntable
local EMOTE_SPIN_SPEED = 5 -- the Happy Spin preview
local SKIN_TINT = 0.6 -- how far a skin color pulls the body parts (placeholder art)
local REQUEST_GAP = 0.55 -- Request is limited to 2/s for the whole client

local SC = UI.ScreenCards
local PC = Palette.ScreenCards

local ShopController = {}

type Item = { [string]: any }
type CosDef = { id: string, name: string, category: string, source: string, icon: string, colorHex: string? }
-- One pooled product card: a Shop item (with its BUY button) or an owned look.
type CardView = { kind: string, id: string, card: RewardCard.RewardCard, buy: ArcadeButton.ArcadeButton? }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local listScroll: ScrollingFrame
local itemsGrid: Frame
local looksGrid: Frame
local looksTitle: TextLabel
local detail: Frame
local viewport: ViewportFrame
local viewCamera: Camera
local stashGlyph: TextLabel
local plateLabel: TextLabel
local detailName: TextLabel
local detailNote: TextLabel
local looksFrame: Frame
local looksTrove = trove:Extend()
local previewTrove = trove:Extend()

local cardsByKey: { [string]: CardView } = {}
local shown: { CardView } = {} -- the cards on screen, in order (selection and gamepad)
local selectedKind = "item" -- "item" (Shop.Items) | "look" (an owned Shop.Cosmetics id)
local selectedId = ""
local busyUntil = 0
local firstOpenSent = false
local previewModel: Model? = nil
local previewHeight = 0
local previewAngle = 0
local previewEmote: string? = nil

local CATEGORY_GLYPH: { [string]: string } = {
	skin = "🧥",
	glow = "✨",
	emote = "💃",
	nameplate = "🏷️",
	title = "📜",
	back = "🪁",
	follower = "🧚",
	spotlight = "🔦",
	frame = "🖼️",
	badge = "🏅",
}
local ROBUX_TEXT = "R$"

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

local function errText(err: string?): string
	return (err and (UI.Errors :: any)[err]) or Text.get("tryAgain")
end

local function request(kind: number, arg: any): Types.RequestResult
	local ok, result = pcall(function()
		return Remotes.wait().Request:InvokeServer(kind, arg)
	end)
	if ok and type(result) == "table" then
		return result :: Types.RequestResult
	end
	return { ok = false, err = "unavailable" }
end

local function cosmetic(id: string): CosDef?
	return (Shop.Cosmetics :: any)[id]
end

local function categoryBase(category: string): string
	return string.match(category, "^([^:]+)") or category
end

local function categoryGlyph(category: string): string
	return CATEGORY_GLYPH[categoryBase(category)] or "✨"
end

local function itemGlyph(item: Item): string
	if item.kind == "stashTab" then
		return "📦"
	elseif item.kind == "pass" then
		return "🌟"
	end
	local first = item.cosmetics and cosmetic(item.cosmetics[1])
	return if first then categoryGlyph(first.category) else "✨"
end

local function sortedItems(): { Item }
	local out: { Item } = {}
	for _, item in Shop.Items :: any do
		table.insert(out, item)
	end
	table.sort(out, function(a: Item, b: Item)
		return (a.order or 99) < (b.order or 99)
	end)
	return out
end

local function profileOwns(id: string): boolean
	local p = ClientState.get()
	return p ~= nil and p.cosmetics.owned[id] == true
end

local function isWorn(id: string): boolean
	local p = ClientState.get()
	local def = cosmetic(id)
	return p ~= nil and def ~= nil and p.cosmetics.equipped[def.category] == id
end

-- Bought tabs = total − base − the free L20 tab (the client only sees the total).
local function boughtStashTabs(): number
	local p = ClientState.get()
	local total = if p and p.stashTabs then p.stashTabs else Items.StashBaseTabs
	local highest = Unlocks.highestLevel(if p then p.heroes :: any else nil)
	local free = if highest >= Items.FreeStashTabLevel then 1 else 0
	return math.max(0, total - Items.StashBaseTabs - free)
end

local function ownsItem(item: Item): boolean
	if item.kind == "stashTab" then
		return boughtStashTabs() >= (item.max or Items.MaxBoughtStashTabs)
	end
	if item.kind == "pass" then
		local p = ClientState.get()
		if p and p.supporter == true then
			return true
		end
	end
	local list = item.cosmetics
	if type(list) ~= "table" or #list == 0 then
		return false
	end
	for _, id in list do
		if not profileOwns(id) then
			return false
		end
	end
	return true
end

-- PolicyService says Robux items may be shown (ShopService sets the attribute; unknown = no).
local function robuxAllowed(): boolean
	return localPlayer:GetAttribute(Protocol.PlayerAttr.ShopRobux) == true
end

local function isRobuxItem(item: Item): boolean
	return item.robux ~= nil and not item.priceGold
end

-- Robux ids 0 = "not created yet": the row stays (so the catalog can be checked) but greyed.
local function forSale(item: Item): boolean
	if item.priceGold then
		return true
	end
	if item.kind == "pass" then
		return (item.passId or 0) ~= 0
	end
	return (item.productId or 0) ~= 0
end

local function heroOfCategory(category: string): string?
	return string.match(category, "^skin:(.+)$")
end

local function activeHeroId(): string
	local p = ClientState.get()
	return if p then p.activeHero else Heroes.Starting
end

---------------------------------------------------------------------------------------------
-- Dressing a hero clone from cosmetics (placeholder art: tints, rings and simple Parts)

local function templateFor(heroId: string): Model?
	local folder = ReplicatedStorage:FindFirstChild("HeroModels")
	if folder == nil then
		return nil
	end
	local def = (Heroes :: any)[heroId]
	local found = folder:FindFirstChild(heroId) or (def and folder:FindFirstChild(def.name))
	return if found and found:IsA("Model") then found else nil
end

local function plainPart(name: string, size: Vector3, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Size = size
	p.Color = color
	p.Parent = parent
	return p
end

local function hexOf(id: string?, fallback: string): Color3
	local def = id and cosmetic(id)
	return Color.fromHex(if def and def.colorHex then def.colorHex else fallback)
end

-- Extension (contract gap): InspectController reuses this so both screens dress heroes the same way.
-- Tints the body for a skin and adds a glow ring, a back kite and a follower sprite as plain Parts.
function ShopController.dressModel(model: Model, heroId: string, equipped: { [string]: string })
	local skinId = equipped["skin:" .. heroId]
	if skinId and cosmetic(skinId) then
		local tint = hexOf(skinId, Palette.SkillWhite)
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 1 and d.Material ~= Enum.Material.Neon then
				if not string.find(string.lower(d.Name), "eye", 1, true) then
					d.Color = d.Color:Lerp(tint, SKIN_TINT)
				end
			end
		end
	end
	local cf, box = model:GetBoundingBox()
	local feet = cf.Position - Vector3.new(0, box.Y / 2, 0)
	local glowId = equipped.glow
	if glowId and cosmetic(glowId) then
		local ring =
			plainPart("GlowRing", Vector3.new(0.3, box.X + 3, box.X + 3), hexOf(glowId, Palette.SkillWhite), model)
		ring.Shape = Enum.PartType.Cylinder
		ring.Material = Enum.Material.Neon
		ring.Transparency = 0.35
		ring.CFrame = CFrame.new(feet + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end
	local backId = equipped.back
	if backId and cosmetic(backId) then
		local kite = plainPart(
			"BackKite",
			Vector3.new(0.3, box.Y * 0.45, box.Y * 0.3),
			hexOf(backId, Palette.PrismCrystal),
			model
		)
		kite.Material = Enum.Material.SmoothPlastic
		kite.CFrame = cf * CFrame.new(0, box.Y * 0.15, box.Z / 2 + 0.4) * CFrame.Angles(0, math.rad(90), math.rad(45))
	end
	local followerId = equipped.follower
	if followerId and cosmetic(followerId) then
		local sprite = plainPart("Follower", Vector3.new(1.2, 1.2, 1.2), hexOf(followerId, Palette.PrismCrystal), model)
		sprite.Shape = Enum.PartType.Ball
		sprite.Material = Enum.Material.Neon
		sprite.CFrame = cf * CFrame.new(box.X / 2 + 1.5, box.Y * 0.3, 0)
	end
end

-- Builds a dressed clone of `heroId`. nil when HeroRigService has not built the template yet.
function ShopController.cloneDressed(heroId: string, equipped: { [string]: string }): Model?
	local template = templateFor(heroId)
	if template == nil then
		return nil
	end
	local clone = template:Clone()
	for _, d in clone:GetDescendants() do
		if d:IsA("Script") or d:IsA("LocalScript") or d:IsA("BillboardGui") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	ShopController.dressModel(clone, heroId, equipped)
	return clone
end

---------------------------------------------------------------------------------------------
-- Preview

local function clearPreview()
	previewTrove:Clean()
	previewModel = nil
	previewEmote = nil
end

-- Shows `looks` (cosmetic ids) on the right hero: the skin's hero, or your active hero.
local function showPreview(looks: { string }, stash: boolean)
	clearPreview()
	stashGlyph.Visible = stash
	plateLabel.Visible = false
	if stash then
		return
	end
	local p = ClientState.get()
	local equipped: { [string]: string } = if p then table.clone(p.cosmetics.equipped) else {}
	local heroId = activeHeroId()
	local plate: CosDef? = nil
	local spotlight: CosDef? = nil
	for _, id in looks do
		local def = cosmetic(id)
		if def then
			equipped[def.category] = id
			heroId = heroOfCategory(def.category) or heroId
			local base = categoryBase(def.category)
			if base == "nameplate" or base == "title" or base == "frame" or base == "badge" then
				plate = plate or def
			elseif base == "spotlight" then
				spotlight = def
			elseif base == "emote" then
				previewEmote = id
			end
		end
	end
	local model = ShopController.cloneDressed(heroId, equipped)
	if model == nil then
		stashGlyph.Text = "…"
		stashGlyph.Visible = true
		return
	end
	stashGlyph.Text = "📦"
	local _, box = model:GetBoundingBox()
	previewHeight = box.Y
	if spotlight then
		local beam = plainPart(
			"Spotlight",
			Vector3.new(box.Y * 3, box.X + 2, box.X + 2),
			hexOf(spotlight.id, Palette.Gold),
			model
		)
		beam.Shape = Enum.PartType.Cylinder
		beam.Material = Enum.Material.Neon
		beam.Transparency = 0.75
		local cf = model:GetBoundingBox()
		beam.CFrame = CFrame.new(cf.Position + Vector3.new(0, box.Y, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end
	model:PivotTo(CFrame.new(0, box.Y / 2, 0) * CFrame.Angles(0, previewAngle, 0))
	model.Parent = viewport
	previewTrove:Add(model)
	previewModel = model
	local dist = math.max(box.Y, box.X) * 1.7 + 2
	viewCamera.CFrame = CFrame.lookAt(Vector3.new(0, box.Y * 0.6, -dist), Vector3.new(0, box.Y * 0.5, 0))
	if plate then
		plateLabel.Text = categoryGlyph(plate.category) .. " " .. plate.name
		plateLabel.BackgroundColor3 = hexOf(plate.id, Palette.Parchment)
		plateLabel.Visible = true
	end
end

local function stepPreview(dt: number)
	local m = previewModel
	if m == nil then
		return
	end
	local speed = if previewEmote == "emoteSpin" then EMOTE_SPIN_SPEED else SPIN_SPEED
	previewAngle = (previewAngle + dt * speed) % (2 * math.pi)
	local bob = if previewEmote == "emoteWave" then math.abs(math.sin(os.clock() * 4)) * 0.8 else 0
	m:PivotTo(CFrame.new(0, previewHeight / 2 + bob, 0) * CFrame.Angles(0, previewAngle, 0))
end

---------------------------------------------------------------------------------------------
-- Actions

local function canRequest(): boolean
	if os.clock() < busyUntil then
		return false
	end
	busyUntil = os.clock() + REQUEST_GAP
	return true
end

local refresh: () -> ()

local function buy(item: Item)
	if not ClientState.inHub() then
		toast(UI.Errors.notInHub)
		return
	end
	if not forSale(item) then
		toast(UI.Errors.notForSale)
		return
	end
	if not canRequest() then
		return
	end
	playSound("UIClick")
	task.spawn(function()
		local result = request(Protocol.RequestKind.BuyCosmetic, item.id)
		if not result.ok then
			playSound("UIInvalid")
			toast(errText(result.err))
		end
		-- Robux: the Roblox prompt is on screen now. Gold: ShopGranted + CosmeticsChanged follow.
		refresh()
	end)
end

local function wear(id: string)
	if not canRequest() then
		return
	end
	playSound("UIClick")
	task.spawn(function()
		local result = request(Protocol.RequestKind.EquipCosmetic, id)
		if not result.ok then
			toast(errText(result.err))
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Measured skins (UI_STYLE §6; daily-rewards.png, playtime-rewards.png, prestige.png). The kit's
-- RewardCard paints a two-color face with no rim and the kit has no info panel or value box (kit
-- gaps), so they are drawn here from Palette.ScreenCards / UI.ScreenCards.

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

-- A solid ring `inset` points inside `parent`'s edge, `px` wide (a UIStroke on an inset frame).
local function ring(parent: GuiObject, name: string, px: number, inset: number, zIndex: number): UIStroke
	local o = inset + px
	local frame = Widgets.frame(parent, name, UDim2.new(1, -2 * o, 1, -2 * o), UDim2.fromOffset(o, o))
	frame.ZIndex = zIndex
	frame.Active = false
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = px
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame
	return stroke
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

-- Product card: the sampled 5-stop face, the light rim inside the Ink outline, the dark bottom
-- band and the measured "selected" frame color, on top of the kit's RewardCard.
local function skinCard(card: RewardCard.RewardCard, variant: string)
	local root = card.root
	local face = root:FindFirstChild("Shade")
	local rim = ring(root, "Rim", SC.rimPx, 0, 2)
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
	local function paint()
		local key = cardKey(variant)
		if face and face:IsA("UIGradient") then
			face.Color = stopSequence((PC.CardStops :: any)[key], SC.stopAt)
		end
		local rimColor = Color.fromHex((PC.CardRims :: any)[key])
		rim.Color = rimColor
		for _, strip in glow do
			strip.BackgroundColor3 = rimColor
		end
	end
	paint()
	-- Registered after the card's own repaint, so it runs after it and keeps the measured face.
	Widgets.onRepaint(root, paint)
end

-- Value box (prestige.png "146 Souls"): flat dark face, a 1 px gap, then a 3 px rim lit from the
-- top (light top edge, darker sides, mid bottom edge) inside the Ink outline. `height` is the
-- box's fixed height, so the rim's top and bottom edges land on whole points.
local function valueBox(box: Frame, height: number)
	box.BackgroundColor3 = Color.fromHex(PC.ValueFace)
	box.BackgroundTransparency = 0
	Widgets.outline(box)
	local rim = ring(box, "Rim", SC.valueRimPx, SC.valueGapPx, 1)
	rim.Color = Color3.new(1, 1, 1)
	local e = SC.valueRimPx / math.max(1, height - 2 * SC.valueGapPx)
	local top, side, bottom =
		Color.fromHex(PC.ValueRimTop), Color.fromHex(PC.ValueRimSide), Color.fromHex(PC.ValueRimBottom)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, top),
		ColorSequenceKeypoint.new(e - 0.002, top),
		ColorSequenceKeypoint.new(e, side),
		ColorSequenceKeypoint.new(1 - e, side),
		ColorSequenceKeypoint.new(1 - e + 0.002, bottom),
		ColorSequenceKeypoint.new(1, bottom),
	})
	g.Parent = rim
end

-- Info panel (prestige.png "+2 Trinkets"): a grey rim inside the Ink outline and a dark face that
-- falls fast over its top quarter. No stripes.
local function infoPanel(panel: Frame)
	Widgets.fill(panel, { top = Color3.new(), bottom = Color3.new() }).Color = stopSequence(PC.InfoStops, SC.infoStopAt)
	Widgets.outline(panel)
	ring(panel, "Rim", SC.infoRimPx, 0, 2).Color = Color.fromHex(PC.InfoRim)
end

---------------------------------------------------------------------------------------------
-- Drawing: detail panel

local function lookRow(id: string, order: number, owned: boolean)
	local def = cosmetic(id)
	if def == nil then
		return
	end
	local row = Widgets.frame(looksFrame, "Look_" .. id, UDim2.new(1, 0, 0, LOOK_H), nil, Theme.Arcade.Trough)
	row.LayoutOrder = order
	valueBox(row, LOOK_H)
	looksTrove:Add(row)
	local label = Widgets.label(
		row,
		"Name",
		categoryGlyph(def.category) .. " " .. Text.tr(def.name),
		18,
		UDim2.new(1, if owned then -162 else -24, 1, 0),
		UDim2.fromOffset(12, 0),
		false
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextWrapped = false
	if not owned then
		return
	end
	local worn = isWorn(id)
	local wearButton = ArcadeButton.new(row, {
		name = "Wear",
		size = UDim2.fromOffset(136, LOOK_H - 16),
		position = UDim2.new(1, -144, 0, 8),
		variant = if worn then "grey" else "green",
		text = if worn then Text.get("takeOff") else Text.get("wear"),
		textPx = 20,
	})
	looksTrove:Connect(wearButton.button.Activated, function()
		wear(id)
	end)
end

local function drawDetail()
	looksTrove:Clean()
	if selectedKind == "look" then
		local def = cosmetic(selectedId)
		if def == nil then
			return
		end
		detailName.Text = Text.tr(def.name)
		detailNote.Text = Text.get("yoursToWear")
		lookRow(def.id, 1, true)
		showPreview({ def.id }, false)
		return
	end
	local item: Item? = (Shop.Items :: any)[selectedId]
	if item == nil then
		return
	end
	detailName.Text = Text.tr(item.name)
	if item.kind == "stashTab" then
		local n, max = boughtStashTabs(), item.max or Items.MaxBoughtStashTabs
		detailNote.Text = Text.tr(string.format("+%d Stash slots each.", Items.StashTabSize))
			.. string.format("  %d / %d", n, max)
	elseif ownsItem(item) then
		detailNote.Text = Text.get("owned")
	else
		detailNote.Text = Text.tr(if item.kind == "pass" then "A thank-you. Looks only." else "A look. Never strength.")
	end
	local looks: { string } = if type(item.cosmetics) == "table" then item.cosmetics else {}
	for i, id in looks do
		lookRow(id, i, profileOwns(id))
	end
	showPreview(looks, item.kind == "stashTab")
end

---------------------------------------------------------------------------------------------
-- Drawing: product cards (pooled per product)

local function selectCard(kind: string, id: string)
	selectedKind, selectedId = kind, id
	for _, cv in shown do
		cv.card.setHighlight(cv.kind == kind and cv.id == id)
	end
	drawDetail()
end

local function itemVariant(item: Item): string
	if item.kind == "pass" then
		return "red"
	elseif item.kind == "stashTab" then
		return "slate"
	end
	return if item.priceGold then "green" else "purple"
end

local function cardFor(kind: string, id: string): CardView?
	local key = kind .. "_" .. id
	local existing = cardsByKey[key]
	if existing then
		return existing
	end
	local item: Item? = if kind == "item" then (Shop.Items :: any)[id] else nil
	local def = if kind == "look" then cosmetic(id) else nil
	if item == nil and def == nil then
		return nil
	end
	local card = RewardCard.new(if kind == "item" then itemsGrid else looksGrid, {
		name = key,
		size = UDim2.fromOffset(CARD_W, CARD_H),
		variant = if item then itemVariant(item) else "purple",
		label = Text.tr(if item then item.name else (def :: CosDef).name),
		icon = if item then itemGlyph(item) else categoryGlyph((def :: CosDef).category),
		iconScale = 0.46,
	})
	skinCard(card, if item then itemVariant(item) else "purple")
	-- Room for the price button: the icon sits higher and the subtitle above the button.
	card.icon.root.Position = UDim2.fromScale(0.5, 0.38)
	card.subtitle.Position = UDim2.new(0, 6, 1, -BUY_H - 34)
	card.subtitle.TextWrapped = false
	local cv: CardView = { kind = kind, id = id, card = card, buy = nil }
	trove:Connect(card.hit.Activated, function()
		playSound("UIClick")
		selectCard(kind, id)
	end)
	if item then
		local product: Item = item
		local buyButton = ArcadeButton.new(card.root, {
			name = "Buy",
			size = UDim2.new(1, -12, 0, BUY_H),
			position = UDim2.new(0, 6, 1, -BUY_H - 6),
			variant = "yellow",
			text = Text.get("buy"),
			textPx = 22,
			price = "",
			priceIcon = if product.priceGold then "gold" else "", -- Robux: "R$ 99" in the price text
		})
		buyButton.button.ZIndex = 11
		trove:Connect(buyButton.button.Activated, function()
			selectCard(kind, id)
			buy(product)
		end)
		cv.buy = buyButton
	end
	cardsByKey[key] = cv
	return cv
end

local function updateCard(cv: CardView)
	local card = cv.card
	if cv.kind == "look" then
		card.setSubtitle(nil)
		card.setFooter("label", Text.tr(if isWorn(cv.id) then "Wearing ✓" else "Yours"))
		return
	end
	local item: Item = (Shop.Items :: any)[cv.id]
	local buyButton = cv.buy :: ArcadeButton.ArcadeButton
	local owned = ownsItem(item)
	if item.kind == "stashTab" then
		card.setSubtitle(
			Text.tr(string.format("+%d slots", Items.StashTabSize))
				.. string.format("  %d / %d", boughtStashTabs(), item.max or Items.MaxBoughtStashTabs)
		)
	elseif item.kind == "pass" then
		local names: { string } = {}
		for _, id in item.cosmetics or {} do
			local def = cosmetic(id)
			if def then
				table.insert(names, Text.tr(def.name))
			end
		end
		card.setSubtitle(table.concat(names, ", "))
	else
		card.setSubtitle(Text.tr(if item.priceGold then "Earn it with Gold" else "Looks only"))
	end
	if owned then
		buyButton.button.Visible = false
		local first = item.cosmetics and item.cosmetics[1]
		local text = if item.kind == "stashTab"
			then UI.Errors.maxReached
			elseif first and isWorn(first) then "Wearing ✓"
			else "Owned ✓"
		card.setFooter("label", Text.tr(text))
		return
	end
	card.setFooter("none")
	buyButton.button.Visible = true
	if not forSale(item) then
		-- Still tappable: the tap explains "not for sale yet" (UI.Errors.notForSale).
		buyButton.setVariant("grey")
		buyButton.setText(Text.get("soon"))
		buyButton.setPrice(nil)
		return
	end
	buyButton.setText(Text.get("buy"))
	if item.priceGold then
		local p = ClientState.get()
		local short = p ~= nil and p.gold < item.priceGold
		-- Grey when you cannot afford it yet; the tap still answers with the server's reason.
		buyButton.setVariant(if short then "grey" else "yellow")
		buyButton.setPrice(Widgets.formatGrouped(item.priceGold))
	else
		buyButton.setVariant("yellow")
		buyButton.setPrice(ROBUX_TEXT .. " " .. Widgets.formatGrouped(item.robux or 0))
	end
end

local function place(cv: CardView, order: number)
	cv.card.root.LayoutOrder = order
	cv.card.root.Visible = true
	table.insert(shown, cv)
	updateCard(cv)
end

local function rebuildList()
	table.clear(shown)
	for _, cv in cardsByKey do
		cv.card.root.Visible = false
	end
	local order = 0
	local robuxOk = robuxAllowed()
	for _, item in sortedItems() do
		-- Where paid items are not allowed, unowned Robux cards are not shown at all (owned ones
		-- stay so their looks can still be worn).
		if isRobuxItem(item) and not robuxOk and not ownsItem(item) then
			continue
		end
		local cv = cardFor("item", item.id)
		if cv then
			order += 1
			place(cv, order)
		end
	end
	-- Looks earned outside the Shop (gifts, climb milestones, Founder, Premium, level badge).
	local earned: { CosDef } = {}
	local p = ClientState.get()
	if p then
		for id in p.cosmetics.owned do
			local def = cosmetic(id)
			if def and def.source ~= "shop" and def.source ~= "pass" then
				table.insert(earned, def)
			end
		end
	end
	table.sort(earned, function(a: CosDef, b: CosDef)
		return a.name < b.name
	end)
	for _, def in earned do
		local cv = cardFor("look", def.id)
		if cv then
			order += 1
			place(cv, order)
		end
	end
	looksTitle.Visible = #earned > 0
	looksGrid.Visible = #earned > 0
end

refresh = function()
	if not menu.isOpen() then
		return
	end
	-- Your Gold in the banner: kids need it to know what they can afford (playtest 2026-12-01).
	local profile = ClientState.get()
	if profile then
		menu.setStatus("🪙", Widgets.formatGrouped(profile.gold))
	else
		menu.setStatus(nil)
	end
	rebuildList()
	local exists = false
	for _, cv in shown do
		if cv.kind == selectedKind and cv.id == selectedId then
			exists = true
		end
	end
	if not exists and shown[1] then
		selectedKind, selectedId = shown[1].kind, shown[1].id
	end
	selectCard(selectedKind, selectedId)
end

---------------------------------------------------------------------------------------------
-- Build

local function applyLayout(compact: boolean)
	-- Phones: preview on top, cards below. Wider screens: cards left, preview right.
	if compact then
		detail.Size = UDim2.new(1, 0, 0.42, -GAP / 2)
		detail.Position = UDim2.new()
		listScroll.Size = UDim2.new(1, 0, 0.58, -GAP / 2)
		listScroll.Position = UDim2.new(0, 0, 0.42, GAP / 2)
		viewport.Size = UDim2.new(0.4, 0, 1, -2 * DETAIL_PAD)
		viewport.Position = UDim2.fromOffset(DETAIL_PAD, DETAIL_PAD)
		detailName.Position = UDim2.new(0.42, 0, 0, 6)
		detailName.Size = UDim2.new(0.58, -8, 0, 32)
		detailNote.Position = UDim2.new(0.42, 0, 0, 38)
		detailNote.Size = UDim2.new(0.58, -8, 0, 26)
		looksFrame.Position = UDim2.new(0.42, 0, 0, 70)
		looksFrame.Size = UDim2.new(0.58, -8, 1, -76)
	else
		listScroll.Size = UDim2.new(0.6, -GAP / 2, 1, 0)
		listScroll.Position = UDim2.new()
		detail.Size = UDim2.new(0.4, -GAP / 2, 1, 0)
		detail.Position = UDim2.new(0.6, GAP / 2, 0, 0)
		viewport.Size = UDim2.new(1, -2 * DETAIL_PAD, 0.45, 0)
		viewport.Position = UDim2.fromOffset(DETAIL_PAD, DETAIL_PAD)
		detailName.Position = UDim2.new(0, 8, 0.45, 8)
		detailName.Size = UDim2.new(1, -16, 0, 32)
		detailNote.Position = UDim2.new(0, 8, 0.45, 40)
		detailNote.Size = UDim2.new(1, -16, 0, 26)
		looksFrame.Position = UDim2.new(0, 8, 0.45, 72)
		looksFrame.Size = UDim2.new(1, -16, 0.55, -80)
	end
end

local function grid(name: string, order: number): Frame
	local f = Widgets.frame(listScroll, name, UDim2.new(1, -12, 0, 0))
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.LayoutOrder = order
	local g = Instance.new("UIGridLayout")
	g.CellSize = UDim2.fromOffset(CARD_W, CARD_H)
	g.CellPadding = UDim2.fromOffset(GAP + 4, GAP + 4) -- room for the yellow highlight frame
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = f
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.Parent = f
	return f
end

local function build()
	menu = Menu.new({
		name = "Shop",
		title = Text.get("shop"),
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "shop",
	}, trove)

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "List"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = Theme.Arcade.SlateTop
	scroll.Selectable = false
	scroll.Parent = menu.body
	listScroll = scroll
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = scroll

	itemsGrid = grid("Items", 1)
	looksTitle =
		Widgets.label(scroll, "LooksTitle", Text.get("yourLooks"), 22, UDim2.new(1, -12, 0, SECTION_H), nil, true)
	looksTitle.TextXAlignment = Enum.TextXAlignment.Left
	looksTitle.LayoutOrder = 2
	looksTitle.Visible = false
	looksGrid = grid("Looks", 3)
	looksGrid.Visible = false

	detail = Widgets.frame(menu.body, "Detail", UDim2.fromScale(0.4, 1), nil, Theme.Arcade.Trough)
	infoPanel(detail)

	local vp = Instance.new("ViewportFrame")
	vp.Name = "Preview"
	vp.BackgroundTransparency = 1
	vp.Ambient = Color3.fromRGB(205, 205, 215)
	vp.LightColor = Color3.fromRGB(255, 244, 230)
	vp.LightDirection = Vector3.new(-1, -1, 1)
	vp.Parent = detail
	viewport = vp
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	cam.Parent = vp
	vp.CurrentCamera = cam
	viewCamera = cam

	stashGlyph = Widgets.label(vp, "Stash", "📦", 80, UDim2.fromScale(1, 1), nil, true)
	stashGlyph.Visible = false
	plateLabel = Widgets.label(vp, "Plate", "", 18, UDim2.new(0.8, 0, 0, 30), UDim2.new(0.1, 0, 0, 6), true)
	plateLabel.BackgroundTransparency = 0
	plateLabel.TextColor3 = Theme.Ink
	Widgets.noStroke(plateLabel)
	Widgets.outline(plateLabel, true)
	plateLabel.Visible = false

	detailName = Widgets.label(detail, "Name", "", 26, UDim2.new(1, -16, 0, 32), nil, true)
	detailName.TextWrapped = false
	Widgets.fit(detailName, detailName.TextSize)
	detailNote = Widgets.label(detail, "Note", "", 18, UDim2.new(1, -16, 0, 26), nil, false)
	detailNote.TextColor3 = Theme.Arcade.GoldText

	looksFrame = Widgets.frame(detail, "Looks", UDim2.new(1, -16, 0, 100))
	local looksList = Instance.new("UIListLayout")
	looksList.SortOrder = Enum.SortOrder.LayoutOrder
	looksList.Padding = UDim.new(0, 2 * UI.Arcade.outlinePx + 2) -- Ink outlines never touch
	looksList.Parent = looksFrame

	trove:Add(menu.onLayout(applyLayout))
	applyLayout(false)

	trove:Add(menu.onClosed(function()
		clearPreview()
		looksTrove:Clean()
	end))
end

---------------------------------------------------------------------------------------------
-- Public API

function ShopController.open()
	if ClientState.isKilled("shop") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not ClientState.inHub() then
		toast(UI.Errors.notInHub)
		return
	end
	if not ClientState.isUnlocked(Shop.UnlockId) then
		local need = Unlocks.levelFor(Progression.UnlockLadder :: any, Shop.UnlockId) or 0
		toast(string.format(UI.Toasts.slotLocked, need), "lock")
		return
	end
	if not menu.open() then
		return
	end
	refresh()
	menu.openTrove:Connect(RunService.Heartbeat, stepPreview)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" and shown[1] then
		local first = shown[1]
		GuiService.SelectedObject = if first.buy and first.buy.button.Visible then first.buy.button else first.card.hit
	end
	if not firstOpenSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Shop) then
		firstOpenSent = true
		Remotes.wait().Intent
			:FireServer(
				Protocol.IntentAction.TutorialAck,
				Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Shop
			)
	end
end

function ShopController.close()
	menu.close()
end

function ShopController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ShopController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function ShopController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.ShopGranted, function()
		playSound("ShopBuy")
		refresh()
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if not menu.isOpen() then
			return
		end
		local killed = what == "live" and ClientState.isKilled("shop")
		if killed or (what == "room" and not ClientState.inHub()) then
			menu.close() -- never a shop outside the hub
		elseif what == "cosmetics" or what == "gold" or what == "stash" or what == "profile" or what == "hero" then
			refresh()
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
	trove:Connect(localPlayer:GetAttributeChangedSignal(Protocol.PlayerAttr.ShopRobux), function()
		refresh()
	end)
	trove:Connect(localPlayer.CharacterRemoving, function()
		busyUntil = 0
	end)
end

function ShopController.Destroy()
	menu.close()
	trove:Clean()
end

return ShopController
