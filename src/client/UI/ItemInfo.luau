--!strict
-- Read-only item helpers for the Bag, loot labels and the HUD upgrade badge: names, stat lines,
-- Power and the ▲/▼ comparison against the worn item. Wraps Config/Items + Logic/Power so the
-- three controllers always agree on what "better" means.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Legendaries = require(Shared.Config.Legendaries)
local Power = require(Shared.Logic.Power)
local ClientState = require(Shared.Net.ClientState)
local Text = require(script.Parent.Text)
local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Glyphs = require(script.Parent.Glyphs)

type Item = Types.Item

local RING_PX = 4 -- the rarity-colored ring between the Ink outline and the dark face
local CORNER = 8

local ItemInfo = {}

local function base(item: Item): any
	return Items.Bases[item.b]
end

-- The Legendary power of an item (03 §4), or nil.
function ItemInfo.legendary(item: Item): Types.LegendaryDef?
	local lp = item.lp
	if lp == nil or item.r < 4 then
		return nil
	end
	return (Legendaries.List :: any)[lp]
end

-- Legendary items carry their power's name ("Thundernap Hammer"); everything else the base name.
function ItemInfo.name(item: Item): string
	local legendary = ItemInfo.legendary(item)
	if legendary then
		return Text.tr(legendary.name)
	end
	local b = base(item)
	return if b then Text.tr(b.name) else Text.get("mysteryItem")
end

function ItemInfo.slot(item: Item): string
	local b = base(item)
	return if b then b.slot else "Weapon"
end

function ItemInfo.slotOrder(item: Item): number
	return table.find(Items.Slots, ItemInfo.slot(item)) or #Items.Slots + 1
end

function ItemInfo.power(item: Item): number
	return Power.itemPower(item, Items.PowerWeights, Items.LegendaryPowerBonus)
end

-- "+38 Damage", "-6% Cooldown" per stat line (Config/Items.Stats formats).
function ItemInfo.statLines(item: Item): { string }
	local out = {}
	for _, line in item.s do
		local def = Items.Stats[line[1]]
		if def then
			table.insert(out, string.format(def.format, line[2]))
		end
	end
	return out
end

-- The item worn in this item's slot by the active hero (nil = empty slot).
function ItemInfo.worn(item: Item): Item?
	local hero = ClientState.hero()
	if hero == nil then
		return nil
	end
	local worn = hero.gear[ItemInfo.slot(item)]
	if worn and worn.id == item.id then
		return nil
	end
	return worn
end

-- Power delta vs the worn item (sign 1 ▲ / -1 ▼ / 0 =), the same rule the server uses.
function ItemInfo.compare(item: Item): (number, number)
	local worn = ItemInfo.worn(item)
	local wornPower = if worn then ItemInfo.power(worn) else 0
	return Power.compare(ItemInfo.power(item), wornPower)
end

-- The slot must be unlocked and a weapon must match the active hero's weapon type.
function ItemInfo.canEquip(item: Item): (boolean, string?)
	local slot = ItemInfo.slot(item)
	if not ClientState.isUnlocked("slot:" .. slot) then
		local lvl = (Items.SlotUnlockLevel :: any)[slot] or 1
		return false, Text.f("lvN", lvl)
	end
	local b = base(item)
	if b and b.weaponType then
		local profile = ClientState.get()
		local heroId = if profile then profile.activeHero else Heroes.Starting
		local def = (Heroes :: any)[heroId]
		if def and def.weaponType and def.weaponType ~= b.weaponType then
			return false, Text.get("wrongHero")
		end
	end
	return true, nil
end

-- True when some Bag item would raise Power in an unlocked slot (HUD green ▲ badge).
function ItemInfo.bagHasUpgrade(): boolean
	local profile = ClientState.get()
	if profile == nil then
		return false
	end
	for _, item in profile.bag do
		local _, sign = ItemInfo.compare(item)
		if sign > 0 and ItemInfo.canEquip(item) then
			return true
		end
	end
	return false
end

-- Bag sort (03 §6) via the shared rule.
function ItemInfo.bagLess(a: Item, b: Item): boolean
	return Power.bagLess(a, b, ItemInfo.slotOrder :: any, ItemInfo.power :: any)
end

-- Equip taught? ClientState flips the mirrored flag on every Equipped event.
function ItemInfo.equipTaught(): boolean
	local profile = ClientState.get()
	return profile ~= nil and profile.tutorial.equipTaught == true
end

-- Power of `item` if it had these stat lines at this item level (Forge preview).
function ItemInfo.powerWith(item: Item, lines: { { number } }, itemLevel: number): number
	local copy = table.clone(item)
	copy.s = lines
	copy.il = itemLevel
	return ItemInfo.power(copy)
end

-- A clear upgrade for the active hero (the same rule Sell junk uses on the server).
function ItemInfo.isUpgrade(item: Item): boolean
	local _, sign = ItemInfo.compare(item)
	return sign > 0 and (ItemInfo.canEquip(item))
end

-- Is this item worn by any hero (gear), and by which one?
function ItemInfo.wornBy(itemId: number): string?
	local profile = ClientState.get()
	if profile == nil then
		return nil
	end
	for heroId, hero in profile.heroes do
		for _, worn in hero.gear do
			if worn.id == itemId then
				return heroId
			end
		end
	end
	return nil
end

---------------------------------------------------------------------------------------------
-- Item tile (UI_STYLE "Chunky Arcade"): the outlined rarity tile the Bag, Stash, Forge and Inspect
-- share. Ink outline, a rarity-colored ring, a dark rarity-tinted striped face, the slot icon, the
-- rarity marker (color is never the only signal), an optional ▲/▼ chip and a lock. Built once and
-- re-painted (pooled cells), so paint() only writes properties.

export type ItemTile = {
	button: TextButton, -- the tap target (Selectable); size it from the caller
	ring: Frame,
	face: Frame,
	icon: Widgets.IconView,
	marker: TextLabel,
	deltaChip: Frame,
	delta: TextLabel,
	lock: TextLabel,
	caption: TextLabel, -- small line over the bottom edge ("Lv 5" on a locked slot)
	paint: (item: Item?, showDelta: boolean) -> (),
	placeholder: (icon: string, caption: string?, locked: boolean) -> (), -- empty or locked slot
	setSelected: (on: boolean) -> (),
}

function ItemInfo.tile(parent: Instance?, name: string, iconPx: number): ItemTile
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Selectable = true
	button.Size = UDim2.fromOffset(60, 60)

	local ring = Widgets.frame(button, "Ring", UDim2.fromScale(1, 1), nil, Theme.Arcade.Trough)
	Widgets.cornerPx(ring, CORNER)
	local outline = Widgets.outline(ring, true)
	local face = Widgets.frame(
		ring,
		"Face",
		UDim2.new(1, -2 * RING_PX, 1, -2 * RING_PX),
		UDim2.fromOffset(RING_PX, RING_PX),
		Theme.Arcade.Trough
	)
	face.ZIndex = 1
	Widgets.cornerPx(face, CORNER - 2)
	local shade = Widgets.fill(face, { top = Theme.Arcade.SlateTop, bottom = Theme.Arcade.SlateBottom })
	local stripes = Widgets.stripes(face, nil, CORNER - 2)
	stripes.ZIndex = 1

	local icon = Widgets.icon(face, "Icon", "", iconPx, UDim2.fromScale(0.8, 0.8), UDim2.fromScale(0.1, 0.08))
	icon.root.ZIndex = 3
	icon.text.ZIndex = 3
	icon.image.ZIndex = 3
	local marker = Widgets.label(face, "Marker", "", 14, UDim2.fromOffset(30, 16), UDim2.fromOffset(3, 1), true)
	marker.TextXAlignment = Enum.TextXAlignment.Left
	marker.ZIndex = 4
	local lock =
		Widgets.label(face, "Lock", Glyphs.ActionIcon.lock, 14, UDim2.fromOffset(18, 18), UDim2.new(1, -18, 0, 0), true)
	lock.ZIndex = 4
	lock.Visible = false
	local caption = Widgets.label(face, "Caption", "", 14, UDim2.new(1, 0, 0, 16), UDim2.new(0, 0, 1, -16), true)
	caption.ZIndex = 4

	-- ▲ / ▼ chip in the bottom-right corner, like a badge (green better, red worse).
	local deltaChip = Widgets.frame(button, "Delta", UDim2.fromOffset(24, 24), UDim2.new(1, 4, 1, 4), Theme.Better)
	deltaChip.AnchorPoint = Vector2.new(1, 1)
	deltaChip.ZIndex = 20
	Widgets.corner(deltaChip, 0.5)
	Widgets.stroke(deltaChip, 2, Theme.Arcade.Ink)
	local delta = Widgets.label(deltaChip, "Arrow", "", 14, UDim2.fromScale(1, 1), nil, true)
	delta.ZIndex = 21
	deltaChip.Visible = false

	local selected = false
	local focused = false
	local function paintOutline()
		outline.Color = if focused then Theme.White elseif selected then Theme.Arcade.Highlight else Theme.Arcade.Ink
		outline.Thickness = if focused or selected then 4 else 3
	end
	button.SelectionGained:Connect(function()
		focused = true
		paintOutline()
	end)
	button.SelectionLost:Connect(function()
		focused = false
		paintOutline()
	end)

	local function tint(color: Color3, dark: boolean)
		ring.BackgroundColor3 = color
		ring.BackgroundTransparency = 0
		shade.Color = if dark
			then ColorSequence.new(Theme.Arcade.SlateTop, Theme.Arcade.SlateBottom)
			else ColorSequence.new(Theme.darken(color, 0.55), Theme.darken(color, 0.78))
	end

	local function paint(item: Item?, showDelta: boolean)
		if item == nil then
			ring.BackgroundColor3 = Theme.Arcade.Trough
			ring.BackgroundTransparency = 0.25
			face.BackgroundTransparency = 1
			stripes.Visible = false
			icon.set("")
			marker.Text = ""
			caption.Text = ""
			lock.Visible = false
			deltaChip.Visible = false
			button.Selectable = false
			return
		end
		face.BackgroundTransparency = 0
		stripes.Visible = true
		tint(Theme.rarityColor(item.r), false)
		icon.set(Glyphs.SlotIcon[ItemInfo.slot(item)] or "?")
		icon.text.TextTransparency = 0
		marker.Text = Theme.RarityMarkerText[item.r] or ""
		caption.Text = ""
		lock.Visible = item.lk == true
		button.Selectable = true
		local shown = false
		if showDelta then
			local _, sign = ItemInfo.compare(item)
			if sign > 0 and ItemInfo.canEquip(item) then
				shown = true
				delta.Text = "▲"
				deltaChip.BackgroundColor3 = Theme.Better
			elseif sign < 0 then
				shown = true
				delta.Text = "▼"
				deltaChip.BackgroundColor3 = Theme.Worse
			end
		end
		deltaChip.Visible = shown
	end

	local function placeholder(iconKey: string, text: string?, locked: boolean)
		face.BackgroundTransparency = 0
		stripes.Visible = true
		tint(if locked then Theme.variant("grey").bottom else Theme.Arcade.Trough, true)
		icon.set(iconKey)
		icon.text.TextTransparency = if locked then 0 else 0.5
		marker.Text = ""
		caption.Text = text or ""
		lock.Visible = false
		deltaChip.Visible = false
		button.Selectable = true
	end

	paint(nil, false)
	button.Parent = parent
	return {
		button = button,
		ring = ring,
		face = face,
		icon = icon,
		marker = marker,
		deltaChip = deltaChip,
		delta = delta,
		lock = lock,
		caption = caption,
		paint = paint,
		placeholder = placeholder,
		setSelected = function(on: boolean)
			selected = on
			paintOutline()
		end,
	}
end

return ItemInfo
