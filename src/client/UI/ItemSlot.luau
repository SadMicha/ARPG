--!strict
-- ItemSlot (UI_STYLE §4 v3, §6 Bag): the Bag / gear slot, like the Backpack reference. A square
-- dark gradient face with a thick rarity-colored border (about 7% of the side) inside one Ink edge
-- (square corners, no light band or shadow), the item icon centered a little high, a short stroked
-- caption inside the face above the bottom border ("▲42", a stat or the slot name) and an optional
-- big stroked marker top-right ("x2", "🔒"). The rarity shape marker (a drawn dot, two dots or a diamond, about 8 px) sits on the
-- top-left border corner, outside the icon's box, so rarity never relies on color alone (05 §7)
-- and never covers the icon.
-- States: item (setItem), empty gear slot (setEmpty: grey frame, faded slot icon), locked
-- (setLocked: dark grey, lock icon and the unlock reason) and selected (a white inner frame).
-- The whole slot is a button: a press darkens and scales it to 96%, PC hover brightens it. Pool
-- slots in grids and re-set them; every setter is cheap.
--
--   local slot = ItemSlot.new(grid, { name = "Slot1", layoutOrder = 1 })
--   slot.setItem(Glyphs.SlotIcon.Weapon, item.rarity, Theme.deltaShort(delta))
--   trove:Connect(slot.button.Activated, function() showCompare(item) end)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Badge = require(script.Parent.Badge)
local Scale = require(script.Parent.Scale)

local A = UI.Arcade
local CFG = A.slot

local ItemSlot = {}

export type State = "item" | "empty" | "locked"

export type Options = {
	name: string,
	size: number?, -- square side in phone points (default UI.Arcade.slot.size, never below 56)
	position: UDim2?,
	layoutOrder: number?,
}

export type ItemSlot = {
	button: TextButton, -- the slot; connect Activated
	face: Frame, -- the dark square
	border: Frame, -- the thick rarity-colored frame around the face
	icon: Widgets.IconView,
	caption: TextLabel,
	marker: TextLabel, -- top-right ("x2", "🔒")
	rarityMarker: Widgets.RarityMarker, -- top-left drawn shape (dot, two dots, diamond)
	badge: Badge.Badge, -- "!" for a new item (hidden by default)
	setItem: (icon: string, rarity: number, caption: string?, captionColor: Color3?) -> (),
	setEmpty: (slotIcon: string, caption: string?) -> (),
	setLocked: (reason: string?) -> (), -- reason such as "Lv 20" (from UI/Text)
	setCaption: (text: string?, color: Color3?) -> (),
	setMarker: (text: string?) -> (),
	setSelected: (on: boolean, color: Color3?) -> (), -- white (default) or yellow inner frame
	state: () -> State,
}

function ItemSlot.new(parent: Instance?, opts: Options): ItemSlot
	local side = math.max(A.minTouchPx, opts.size or CFG.size)
	local button = Instance.new("TextButton")
	button.Name = opts.name
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Selectable = true
	button.Size = UDim2.fromOffset(side, side)
	button.Position = opts.position or UDim2.new()
	button.LayoutOrder = opts.layoutOrder or 0

	-- Three nested squares (no strokes, so the widths are exact): the Ink edge, the thick rarity
	-- border inside it (about 7% of the side, re-fit when the caller resizes the slot), and the
	-- dark gradient face inside that.
	local ink = Widgets.frame(button, "Ink", UDim2.fromScale(1, 1), nil, Theme.Arcade.Ink)
	local o = CFG.inkPx
	local border =
		Widgets.frame(ink, "Border", UDim2.new(1, -o * 2, 1, -o * 2), UDim2.fromOffset(o, o), Theme.rarityColor(1))
	local face = Widgets.frame(border, "Face", UDim2.fromScale(1, 1), nil, Theme.Arcade.SlotFill)
	-- Multiplies BackgroundColor3, so setItem / setEmpty / setLocked keep recoloring the face.
	local shade = CFG.faceShade
	Widgets.shade(face, Color3.new(shade, shade, shade))
	local scaler = Instance.new("UIScale")
	scaler.Parent = ink
	Widgets.feedback(button, face, scaler, 1)

	local inset = CFG.selectedPx + 2
	local inner =
		Widgets.frame(face, "Selected", UDim2.new(1, -inset * 2, 1, -inset * 2), UDim2.fromOffset(inset, inset))
	local innerStroke = Widgets.stroke(inner, CFG.selectedPx, Theme.Text)
	inner.ZIndex = 5
	inner.Visible = false

	-- The icon sits a little high so the caption below it reads like the reference's "x3 Gold".
	local icon = Widgets.icon(face, "Icon", "", math.floor(side * 0.48), UDim2.fromScale(0.62, 0.62))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.4)
	icon.root.ZIndex = 2
	icon.text.ZIndex = 2
	icon.image.ZIndex = 2

	-- The caption sits inside the face, just above the bottom border. It may run under the side
	-- borders (the whole border box is its width), so "▲1.2k" still fits a 56 pt phone cell at the
	-- text floor; short captions stay inside the face.
	local captionH = CFG.captionPx + 4
	local caption = Widgets.label(border, "Caption", "", CFG.captionPx, UDim2.new(1, 0, 0, captionH), nil, true)
	caption.TextWrapped = false
	caption.TextYAlignment = Enum.TextYAlignment.Bottom
	caption.ZIndex = 6
	Widgets.fit(caption, caption.TextSize)

	-- The count / marker top-right ("x2", "🔒"), big like the reference's "x2".
	local marker = Widgets.label(
		face,
		"Marker",
		"",
		CFG.markerPx,
		UDim2.new(0.7, 0, 0, CFG.markerPx + 4),
		UDim2.new(0.3, -3, 0, 0),
		true
	)
	marker.TextXAlignment = Enum.TextXAlignment.Right
	marker.TextWrapped = false
	marker.ZIndex = 4
	Widgets.fit(marker, marker.TextSize)

	-- Border width from the slot's real size (the Bag and Forge resize pooled slots).
	local lastBorder = -1
	local function fitBorder()
		local px = button.AbsoluteSize.X / math.max(Scale.get(), 0.01)
		local sidePts = if px > 0 then px else button.Size.X.Offset
		local b = math.max(CFG.borderMinPx, math.floor(sidePts * CFG.borderRatio + 0.5))
		if b == lastBorder then
			return
		end
		lastBorder = b
		face.Size = UDim2.new(1, -b * 2, 1, -b * 2)
		face.Position = UDim2.fromOffset(b, b)
		caption.Position = UDim2.new(0, 0, 1, -b - captionH - 1)
	end
	fitBorder()
	button:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitBorder)

	-- On the Ink edge and rarity border at the top-left corner: the icon's box starts further in
	-- (it is 62% of the face, centered), so the shapes never cover the icon at any slot size.
	local rarityMarker = Widgets.rarityMarker(ink, 1, CFG.rarityPx)
	rarityMarker.frame.Position = UDim2.fromOffset(0, 0)

	local badge = Badge.new(button, { size = 24 })

	local current: State = "empty"
	local function setCaption(text: string?, color: Color3?)
		caption.Text = text or ""
		caption.Visible = text ~= nil and text ~= ""
		caption.TextColor3 = color or Theme.Text
	end
	local function setMarker(text: string?)
		marker.Text = text or ""
		marker.Visible = text ~= nil and text ~= ""
	end
	local function setIconAlpha(alpha: number)
		icon.text.TextTransparency = alpha
		icon.image.ImageTransparency = alpha
	end

	local function setItem(newIcon: string, rarity: number, text: string?, color: Color3?)
		current = "item"
		icon.set(newIcon)
		setIconAlpha(0)
		face.BackgroundColor3 = Theme.Arcade.SlotFill
		border.BackgroundColor3 = Theme.rarityColor(rarity)
		rarityMarker.set(rarity)
		setCaption(text, color)
	end
	local function setEmpty(slotIcon: string, text: string?)
		current = "empty"
		-- Phones: the faded slot icon already names the slot, and "Weapon" would clip.
		if Scale.isPhone() then
			text = nil
		end
		icon.set(slotIcon)
		setIconAlpha(CFG.emptyIconAlpha)
		face.BackgroundColor3 = Theme.Arcade.SlotFill
		border.BackgroundColor3 = Theme.Arcade.SlotEmpty
		rarityMarker.set(1)
		setCaption(text, Theme.Disabled)
		setMarker(nil)
	end
	local function setLocked(reason: string?)
		current = "locked"
		icon.set("lock")
		setIconAlpha(0.2)
		face.BackgroundColor3 = Theme.Arcade.SlotLocked
		border.BackgroundColor3 = Theme.darken(Theme.Arcade.SlotEmpty, 0.35)
		rarityMarker.set(1)
		setCaption(reason, Theme.Text)
		setMarker(nil)
	end
	setEmpty("", nil)

	-- Gamepad focus: the Ink edge turns cyan (the rarity border stays the rarity color).
	button.SelectionGained:Connect(function()
		ink.BackgroundColor3 = Theme.Cyan
	end)
	button.SelectionLost:Connect(function()
		ink.BackgroundColor3 = Theme.Arcade.Ink
	end)

	button.Parent = parent
	return {
		button = button,
		face = face,
		border = border,
		icon = icon,
		caption = caption,
		marker = marker,
		rarityMarker = rarityMarker,
		badge = badge,
		setItem = setItem,
		setEmpty = setEmpty,
		setLocked = setLocked,
		setCaption = setCaption,
		setMarker = setMarker,
		setSelected = function(on: boolean, color: Color3?)
			inner.Visible = on == true
			innerStroke.Color = color or Theme.Text
		end,
		state = function(): State
			return current
		end,
	}
end

return ItemSlot
