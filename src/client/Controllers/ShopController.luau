--!strict
-- The Shop station screen (07 §4, ARCHITECTURE §6.23): "Robux buys looks, storage and a thank-you.
-- It never buys strength or chance." One "Always" list in Shop.Items order (Gold looks first) with
-- clear price icons, a 3D preview of the selected look on your own hero (a ViewportFrame clone of
-- HeroModels.<Hero> dressed from Shop.Cosmetics colors), Buy → Request BuyCosmetic (the SERVER shows
-- the Roblox prompt; that prompt is the only confirm), owned looks → Wear / Take off (Request
-- EquipCosmetic). The Stash tab row shows "n / 4", the Supporter row lists its looks. A last "Your
-- looks" section lists looks earned elsewhere (gifts, Prism Climb, Founder) so they can be worn too.
-- No timers, no discounts, no random boxes, never opened by itself and never outside the hub.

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
local AssetIds = require(Shared.Assets.AssetIds)
local Unlocks = require(Shared.Logic.Unlocks)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Menu = require(UIFolder.Menu)
local IconText = require(UIFolder.IconText)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 820
local MENU_H = 560
local ROW_H = 76
local LOOK_H = 50
local GAP = 10
local SPIN_SPEED = 0.6 -- rad/s of the preview turntable
local EMOTE_SPIN_SPEED = 5 -- the Happy Spin preview
local SKIN_TINT = 0.6 -- how far a skin color pulls the body parts (placeholder art)
local REQUEST_GAP = 0.55 -- Request is limited to 2/s for the whole client

local ShopController = {}

type Item = { [string]: any }
type CosDef = { id: string, name: string, category: string, source: string, icon: string, colorHex: string? }
type Row = { kind: string, id: string, toy: Widgets.ToyButton, sub: TextLabel, price: TextLabel }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local listScroll: ScrollingFrame
local detail: Frame
local viewport: ViewportFrame
local viewCamera: Camera
local stashGlyph: TextLabel
local titleGold: TextLabel -- your Gold beside the SHOP title (coin icon + number)
local plateLabel: TextLabel
local detailName: TextLabel
local detailNote: TextLabel
local looksFrame: Frame
local buyToy: Widgets.ToyButton
local rowsTrove = trove:Extend()
local looksTrove = trove:Extend()
local previewTrove = trove:Extend()

local rows: { Row } = {}
local selectedKind = "item" -- "item" (Shop.Items) | "look" (an owned Shop.Cosmetics id)
local selectedId = ""
local busyUntil = 0
local firstOpenSent = false
local previewModel: Model? = nil
local previewHeight = 0
local previewAngle = 0
local previewEmote: string? = nil

-- Cosmetic category -> Glyphs.ActionIcon key (images via Widgets.setIcon / IconText).
local CATEGORY_GLYPH: { [string]: string } = {
	skin = "catSkin",
	glow = "catGlow",
	emote = "catEmote",
	nameplate = "catNameplate",
	title = "catTitle",
	back = "catBack",
	follower = "catFollower",
	spotlight = "catSpotlight",
	frame = "catFrame",
	badge = "catBadge",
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
	return (err and (UI.Errors :: any)[err]) or "Try again"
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
	return CATEGORY_GLYPH[categoryBase(category)] or "sparkle"
end

local function itemGlyph(item: Item): string
	if item.kind == "stashTab" then
		return "stash"
	elseif item.kind == "pass" then
		return "founder"
	end
	local first = item.cosmetics and cosmetic(item.cosmetics[1])
	return if first then categoryGlyph(first.category) else "sparkle"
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

-- Price text and the icon that leads it (the Gold coin; Robux prices use their own image/"R$").
local function priceText(item: Item): (string, string?)
	if item.priceGold then
		return tostring(item.priceGold), "gold"
	end
	return string.format("%s %d", ROBUX_TEXT, item.robux or 0), nil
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
		Widgets.setIcon(stashGlyph, "…")
		stashGlyph.Visible = true
		return
	end
	Widgets.setIcon(stashGlyph, "stash", 0.6)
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
		IconText.set(plateLabel, categoryGlyph(plate.category), plate.name)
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
-- Drawing: detail panel

local function lookRow(id: string, order: number, owned: boolean)
	local def = cosmetic(id)
	if def == nil then
		return
	end
	local row = Widgets.frame(looksFrame, "Look_" .. id, UDim2.new(1, 0, 0, LOOK_H), nil, Theme.Ink)
	row.BackgroundTransparency = 0.5
	row.LayoutOrder = order
	Widgets.corner(row, 0.2)
	looksTrove:Add(row)
	local label = Widgets.label(
		row,
		"Name",
		def.name,
		18,
		UDim2.new(1, if owned then -130 else -16, 1, 0),
		UDim2.fromOffset(10, 0),
		false
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	IconText.set(label, categoryGlyph(def.category), def.name)
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextWrapped = false
	if not owned then
		return
	end
	local worn = isWorn(id)
	local toy = Widgets.toyButton(
		row,
		"Wear",
		UDim2.fromOffset(116, LOOK_H - 8),
		UDim2.new(1, -122, 0, 2),
		if worn then Theme.Disabled else Theme.Better,
		if worn then "Take off" else "Wear",
		18,
		nil,
		true
	)
	toy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(toy.label)
	looksTrove:Connect(toy.button.Activated, function()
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
		detailName.Text = def.name
		detailNote.Text = "Yours to wear!"
		lookRow(def.id, 1, true)
		buyToy.button.Visible = false
		showPreview({ def.id }, false)
		return
	end
	local item: Item? = (Shop.Items :: any)[selectedId]
	if item == nil then
		return
	end
	detailName.Text = item.name
	local owned = ownsItem(item)
	buyToy.button.Visible = true
	buyToy.label.TextColor3 = Theme.Ink
	if item.kind == "stashTab" then
		local n, max = boughtStashTabs(), item.max or Items.MaxBoughtStashTabs
		detailNote.Text = string.format("+%d Stash slots each.  %d / %d", Items.StashTabSize, n, max)
		if n >= max then
			IconText.clear(buyToy.label, UI.Errors.maxReached)
			buyToy.setColor(Theme.Disabled)
		end
	elseif owned then
		detailNote.Text = "Owned!"
	else
		detailNote.Text = if item.kind == "pass" then "A thank-you. Looks only." else "A look. Never strength."
	end
	if item.kind ~= "stashTab" or boughtStashTabs() < (item.max or Items.MaxBoughtStashTabs) then
		if owned then
			buyToy.button.Visible = false
		elseif not forSale(item) then
			IconText.clear(buyToy.label, "Not for sale yet")
			buyToy.setColor(Theme.Disabled)
		else
			local price, priceIcon = priceText(item)
			IconText.set(buyToy.label, priceIcon, "Buy  " .. price)
			local p = ClientState.get()
			local short = item.priceGold ~= nil and p ~= nil and p.gold < item.priceGold
			buyToy.setColor(if short then Theme.Disabled elseif item.priceGold then Theme.Gold else Theme.Better)
		end
	end
	local looks: { string } = if type(item.cosmetics) == "table" then item.cosmetics else {}
	for i, id in looks do
		lookRow(id, i, profileOwns(id))
	end
	showPreview(looks, item.kind == "stashTab")
end

---------------------------------------------------------------------------------------------
-- Drawing: list

local function selectRow(kind: string, id: string)
	selectedKind, selectedId = kind, id
	for _, r in rows do
		local on = r.kind == kind and r.id == id
		r.toy.stroke.Color = if on then Theme.Cyan else Theme.Ink
		r.toy.stroke.Thickness = if on then 4 else Theme.StrokePx
	end
	drawDetail()
end

local function addRow(kind: string, id: string, order: number, glyph: string, name: string): Row
	local toy =
		Widgets.toyButton(listScroll, kind .. "_" .. id, UDim2.new(1, -10, 0, ROW_H), nil, Theme.Parchment, "", 18)
	toy.button.LayoutOrder = order
	toy.label.Visible = false
	rowsTrove:Add(toy.button)
	local icon = Widgets.label(toy.face, "Icon", "", 30, UDim2.fromOffset(50, ROW_H - 8), UDim2.fromOffset(6, 0), true)
	icon.ZIndex = 4
	Widgets.setIcon(icon, glyph, 0.85)
	local title = Widgets.label(toy.face, "Name", name, 20, UDim2.new(1, -170, 0, 30), UDim2.fromOffset(60, 6), true)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Theme.TextOnParchment
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextWrapped = false
	title.ZIndex = 4
	Widgets.noStroke(title)
	local sub = Widgets.label(toy.face, "Sub", "", 16, UDim2.new(1, -170, 0, 24), UDim2.fromOffset(60, 38), false)
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextColor3 = Theme.TextOnParchment
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.TextWrapped = false
	sub.ZIndex = 4
	Widgets.noStroke(sub)
	local price =
		Widgets.label(toy.face, "Price", "", 20, UDim2.fromOffset(104, ROW_H - 8), UDim2.new(1, -110, 0, 0), true)
	price.ZIndex = 4
	local row: Row = { kind = kind, id = id, toy = toy, sub = sub, price = price }
	table.insert(rows, row)
	rowsTrove:Connect(toy.button.Activated, function()
		playSound("UIClick")
		selectRow(kind, id)
	end)
	return row
end

local function section(text: string, order: number)
	local l = Widgets.label(listScroll, "Section" .. order, text, 20, UDim2.new(1, -10, 0, 28), nil, true)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	rowsTrove:Add(l)
end

local function robuxImage(parent: GuiObject)
	-- The real Robux icon once it is uploaded; the "R$" text stays the fallback (id 0).
	local image = AssetIds.content((AssetIds.Images :: any).IconRobux)
	if image == nil then
		return
	end
	local img = Instance.new("ImageLabel")
	img.Name = "Robux"
	img.BackgroundTransparency = 1
	img.Image = image
	img.Size = UDim2.fromOffset(22, 22)
	img.Position = UDim2.new(0, 0, 0.5, -11)
	img.ZIndex = 5
	img.Parent = parent
end

local function updateRow(r: Row)
	if r.kind == "look" then
		local worn = isWorn(r.id)
		r.sub.Text = if worn then "Wearing!" else "Yours"
		r.price.Text = ""
		return
	end
	local item: Item = (Shop.Items :: any)[r.id]
	local owned = ownsItem(item)
	if item.kind == "stashTab" then
		r.sub.Text = string.format("+%d slots  ·  %d / %d", Items.StashTabSize, boughtStashTabs(), item.max or 4)
	elseif item.kind == "pass" then
		local names: { string } = {}
		for _, id in item.cosmetics or {} do
			local def = cosmetic(id)
			if def then
				table.insert(names, def.name)
			end
		end
		r.sub.Text = table.concat(names, ", ")
	elseif owned then
		local first = item.cosmetics and item.cosmetics[1]
		r.sub.Text = if first and isWorn(first) then "Wearing!" else "Owned!"
	else
		r.sub.Text = if item.priceGold then "Earn it with Gold" else "Looks only"
	end
	if owned then
		IconText.set(r.price, "check", "")
		r.price.TextColor3 = Theme.Better
	elseif not forSale(item) then
		IconText.clear(r.price, "Soon")
		r.price.TextColor3 = Theme.Disabled
	else
		local price, priceIcon = priceText(item)
		IconText.set(r.price, priceIcon, price)
		r.price.TextColor3 = if item.priceGold then Theme.Gold else Theme.White
	end
end

local function rebuildList()
	rowsTrove:Clean()
	table.clear(rows)
	local order = 0
	order += 1
	section("Always", order)
	local robuxOk = robuxAllowed()
	for _, item in sortedItems() do
		-- Where paid items are not allowed, unowned Robux rows are not shown at all (owned ones stay
		-- so their looks can still be worn).
		if isRobuxItem(item) and not robuxOk and not ownsItem(item) then
			continue
		end
		order += 1
		local r = addRow("item", item.id, order, itemGlyph(item), item.name)
		if isRobuxItem(item) then
			robuxImage(r.price)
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
	if #earned > 0 then
		order += 1
		section("Your looks", order)
		for _, def in earned do
			order += 1
			addRow("look", def.id, order, categoryGlyph(def.category), def.name)
		end
	end
	for _, r in rows do
		updateRow(r)
	end
end

refresh = function()
	if not menu.isOpen() then
		return
	end
	-- The balance next to the title: kids need it to know what they can afford (playtest 2026-12-01).
	local profile = ClientState.get()
	menu.title.Text = "SHOP"
	IconText.set(titleGold, if profile then "gold" else nil, if profile then tostring(profile.gold) else "")
	rebuildList()
	local exists = false
	for _, r in rows do
		if r.kind == selectedKind and r.id == selectedId then
			exists = true
		end
	end
	if not exists and rows[1] then
		selectedKind, selectedId = rows[1].kind, rows[1].id
	end
	selectRow(selectedKind, selectedId)
end

---------------------------------------------------------------------------------------------
-- Build

local function applyLayout(compact: boolean)
	-- Tall/narrow full-screen panels: preview on top, list below. Anything wide (PC, and landscape
	-- phones, whose full-screen panel is ~700x280) keeps the list left, preview right.
	local wide = menu.panel.Size.X.Offset > menu.panel.Size.Y.Offset * 1.6
	if compact and not wide then
		detail.Size = UDim2.new(1, 0, 0.5, -GAP / 2)
		detail.Position = UDim2.new()
		listScroll.Size = UDim2.new(1, 0, 0.5, -GAP / 2)
		listScroll.Position = UDim2.new(0, 0, 0.5, GAP / 2)
		viewport.Size = UDim2.new(0.42, 0, 1, -70)
		looksFrame.Position = UDim2.new(0.44, 0, 0, 64)
		looksFrame.Size = UDim2.new(0.56, 0, 1, -140)
	else
		listScroll.Size = UDim2.new(0.52, -GAP / 2, 1, 0)
		listScroll.Position = UDim2.new()
		detail.Size = UDim2.new(0.48, -GAP / 2, 1, 0)
		detail.Position = UDim2.new(0.52, GAP / 2, 0, 0)
		viewport.Size = UDim2.fromScale(1, 0.45)
		looksFrame.Position = UDim2.new(0, 0, 0.45, 70)
		looksFrame.Size = UDim2.new(1, 0, 0.55, -150)
	end
end

local function build()
	menu = Menu.new({
		name = "Shop",
		title = "SHOP",
		icon = "shop",
		headerColor = Theme.HeaderShop,
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
	}, trove)
	-- The balance next to the title, just right of the word SHOP.
	titleGold = Widgets.label(menu.title, "Gold", "", 26, UDim2.new(0, 200, 1, 0), nil, true)
	titleGold.TextXAlignment = Enum.TextXAlignment.Left
	titleGold.TextColor3 = Theme.Gold
	titleGold.ZIndex = menu.title.ZIndex
	local function placeGold()
		titleGold.Position = UDim2.fromOffset(menu.title.TextBounds.X + 24, 0)
	end
	placeGold()
	trove:Connect(menu.title:GetPropertyChangedSignal("TextBounds"), placeGold)

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "List"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.Selectable = false
	scroll.Parent = menu.body
	listScroll = scroll
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 8)
	list.Parent = scroll

	detail = Widgets.frame(menu.body, "Detail", UDim2.fromScale(0.5, 1), nil, Theme.Ink)
	detail.BackgroundTransparency = 0.5
	Widgets.corner(detail, 0.06)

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

	stashGlyph = Widgets.label(vp, "Stash", "", 80, UDim2.fromScale(1, 1), nil, true)
	Widgets.setIcon(stashGlyph, "stash", 0.6)
	stashGlyph.Visible = false
	plateLabel = Widgets.label(vp, "Plate", "", 18, UDim2.new(0.8, 0, 0, 30), UDim2.new(0.1, 0, 0, 6), true)
	plateLabel.BackgroundTransparency = 0
	plateLabel.TextColor3 = Theme.Ink
	Widgets.noStroke(plateLabel)
	Widgets.corner(plateLabel, 0.4)
	Widgets.stroke(plateLabel, 2)
	plateLabel.Visible = false

	detailName = Widgets.label(detail, "Name", "", 24, UDim2.new(1, -16, 0, 30), UDim2.new(0, 8, 0.45, 4), true)
	detailNote = Widgets.label(detail, "Note", "", 18, UDim2.new(1, -16, 0, 26), UDim2.new(0, 8, 0.45, 36), false)
	detailNote.TextColor3 = Theme.Gold

	looksFrame = Widgets.frame(detail, "Looks", UDim2.new(1, -16, 0, 100))
	local looksList = Instance.new("UIListLayout")
	looksList.SortOrder = Enum.SortOrder.LayoutOrder
	looksList.Padding = UDim.new(0, 6)
	looksList.Parent = looksFrame

	buyToy = Widgets.toyButton(
		detail,
		"Buy",
		UDim2.new(1, -16, 0, 64),
		UDim2.new(0, 8, 1, -72),
		Theme.Better,
		"Buy",
		26,
		nil,
		true
	)
	Widgets.noStroke(buyToy.label)
	trove:Connect(buyToy.button.Activated, function()
		local item = (Shop.Items :: any)[selectedId]
		if selectedKind == "item" and item then
			buy(item)
		end
	end)

	-- Compact mode moves the name/note next to the smaller preview.
	trove:Add(menu.onLayout(function(compact: boolean)
		applyLayout(compact)
		if compact then
			detailName.Position = UDim2.new(0.44, 0, 0, 4)
			detailName.Size = UDim2.new(0.56, -8, 0, 30)
			detailNote.Position = UDim2.new(0.44, 0, 0, 34)
			detailNote.Size = UDim2.new(0.56, -8, 0, 26)
		else
			detailName.Position = UDim2.new(0, 8, 0.45, 4)
			detailName.Size = UDim2.new(1, -16, 0, 30)
			detailNote.Position = UDim2.new(0, 8, 0.45, 36)
			detailNote.Size = UDim2.new(1, -16, 0, 26)
		end
	end))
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
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" and rows[1] then
		GuiService.SelectedObject = rows[1].toy.button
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
