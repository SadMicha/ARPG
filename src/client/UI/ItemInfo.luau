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
local ItemSlot = require(script.Parent.ItemSlot)

type Item = Types.Item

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
-- Item tile (UI_STYLE §4 / §6 v2): the Bag, Stash, Forge and Inspect slot, built on the kit's
-- ItemSlot: a dark square with a thick rarity-colored border, the slot icon centered, the rarity
-- shape marker top-left (color is never the only signal), a stroked bottom caption (the ▲/▼ Power
-- delta in the Bag) and a top-right 🔒 marker on a locked item. Built once and re-painted (pooled
-- cells), so paint() only writes properties.

export type ItemTile = {
	button: TextButton, -- the tap target (Selectable); size it from the caller
	ring: GuiObject, -- glow target ("press this" pulse)
	face: Frame,
	icon: Widgets.IconView,
	marker: TextLabel, -- top-right marker (🔒)
	caption: TextLabel, -- bottom caption ("▲42", "Lv 5" on a locked slot)
	slot: ItemSlot.ItemSlot,
	paint: (item: Item?, showDelta: boolean) -> (),
	placeholder: (icon: string, caption: string?, locked: boolean) -> (), -- empty or locked slot
	setSelected: (on: boolean) -> (),
}

-- The icon key for an item's slot ("weapon"), so an uploaded slot image replaces the emoji.
function ItemInfo.iconKey(item: Item): string
	return Glyphs.slotKey(ItemInfo.slot(item))
end

function ItemInfo.tile(parent: Instance?, name: string, size: number?): ItemTile
	local slot = ItemSlot.new(parent, { name = name, size = size })
	local button = slot.button
	-- An empty Bag cell reads as an empty spot in the well, not as a gear slot.
	local function paint(item: Item?, showDelta: boolean)
		if item == nil then
			slot.setEmpty("", nil)
			slot.setMarker(nil)
			button.Selectable = false
			return
		end
		local caption: string? = nil
		local color: Color3? = nil
		if showDelta then
			local delta, sign = ItemInfo.compare(item)
			if (sign > 0 and ItemInfo.canEquip(item)) or sign < 0 then
				caption, color = Theme.deltaShort(delta)
			end
		end
		slot.setItem(ItemInfo.iconKey(item), item.r, caption, color)
		slot.setMarker(if item.lk == true then Glyphs.ActionIcon.lock else nil)
		button.Selectable = true
	end

	local function placeholder(iconKey: string, text: string?, locked: boolean)
		if locked then
			slot.setLocked(text)
		else
			slot.setEmpty(iconKey, text)
		end
		button.Selectable = true
	end

	paint(nil, false)
	return {
		button = button,
		ring = slot.border,
		face = slot.face,
		icon = slot.icon,
		marker = slot.marker,
		caption = slot.caption,
		slot = slot,
		paint = paint,
		placeholder = placeholder,
		setSelected = function(on: boolean)
			slot.setSelected(on)
		end,
	}
end

return ItemInfo
