--!strict
-- ItemSlot (UI_STYLE §4 v2, §6 Bag): the Bag / gear slot. A dark square with a thick
-- rarity-colored border, the item icon centered, a short stroked caption along the bottom
-- ("▲42", a stat or the slot name; it may overhang the border so it never clips on phones) and an optional stroked marker top-right ("x2", "🔒"). The
-- rarity shape marker (●, ●●, ★) sits top-left, so rarity never relies on color alone (05 §7).
-- States: item (setItem), empty gear slot (setEmpty: grey frame, faded slot icon), locked
-- (setLocked: dark grey, lock icon and the unlock reason) and selected (a white inner frame).
-- The whole slot is a button. Pool slots in grids and re-set them; every setter is cheap.
--
--   local slot = ItemSlot.new(grid, { name = "Slot1", layoutOrder = 1 })
--   slot.setItem(Glyphs.SlotIcon.Weapon, item.rarity, Theme.deltaShort(delta))
--   trove:Connect(slot.button.Activated, function() showCompare(item) end)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Badge = require(script.Parent.Badge)
local Scale = require(script.Parent.Scale)

local A = UI.Arcade
local CFG = A.slot
local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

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
	rarityMarker: TextLabel, -- top-left shape (●, ●●, ★)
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
	-- border inside it, and the dark face inside that.
	local ink = Widgets.frame(button, "Ink", UDim2.fromScale(1, 1), nil, Theme.Arcade.Ink)
	Widgets.cornerPx(ink, A.corner.tile)
	local o = A.outlineSmallPx -- the same Ink token as every other small kit part (UI_STYLE §1.1)
	local border =
		Widgets.frame(ink, "Border", UDim2.new(1, -o * 2, 1, -o * 2), UDim2.fromOffset(o, o), Theme.rarityColor(1))
	Widgets.cornerPx(border, math.max(1, A.corner.tile - 1))
	local b = CFG.borderPx
	local face =
		Widgets.frame(border, "Face", UDim2.new(1, -b * 2, 1, -b * 2), UDim2.fromOffset(b, b), Theme.Arcade.SlotFill)
	Widgets.cornerPx(face, 2)
	Widgets.stroke(face, 1.5, Theme.Arcade.Ink, 0.2)
	-- Soft top light so the dark square is not flat.
	local light = Widgets.frame(face, "Light", UDim2.fromScale(1, 0.5), nil, Color3.new(1, 1, 1))
	light.BackgroundTransparency = 0.94
	Widgets.cornerPx(light, math.max(1, A.corner.tile - 1))
	local grow = Instance.new("UIScale")
	grow.Parent = ink

	local inset = CFG.selectedPx + 2
	local inner =
		Widgets.frame(face, "Selected", UDim2.new(1, -inset * 2, 1, -inset * 2), UDim2.fromOffset(inset, inset))
	Widgets.cornerPx(inner, 2)
	local innerStroke = Widgets.stroke(inner, CFG.selectedPx, Theme.Text)
	inner.ZIndex = 5
	inner.Visible = false

	local icon = Widgets.icon(face, "Icon", "", math.floor(side * 0.5), UDim2.fromScale(0.66, 0.66))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.42)
	icon.root.ZIndex = 2
	icon.text.ZIndex = 2
	icon.image.ZIndex = 2

	-- The caption spans the whole outer slot and overhangs it by CAPTION_OVERHANG on each side
	-- (like IconTile's label), sitting on the bottom border, so "▲42" fits a 56 pt phone cell at
	-- the text floor instead of clipping to "▲…".
	local CAPTION_OVERHANG = 4
	local caption = Widgets.label(
		button,
		"Caption",
		"",
		CFG.captionPx,
		UDim2.new(1, CAPTION_OVERHANG * 2, 0, CFG.captionPx + 6),
		UDim2.new(0, -CAPTION_OVERHANG, 1, -CFG.captionPx - 6),
		false
	)
	caption.TextWrapped = false
	caption.ZIndex = 6
	Widgets.fit(caption, caption.TextSize)

	local marker = Widgets.label(
		face,
		"Marker",
		"",
		CFG.markerPx,
		UDim2.new(0.6, 0, 0, CFG.markerPx + 6),
		UDim2.new(0.4, -4, 0, 1),
		true
	)
	marker.TextXAlignment = Enum.TextXAlignment.Right
	marker.TextWrapped = false
	marker.ZIndex = 4
	Widgets.fit(marker, marker.TextSize)

	local rarityMarker = Widgets.rarityMarker(face, 1, CFG.markerPx - 4)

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
		rarityMarker.Text = Theme.RarityMarkerText[rarity] or ""
		rarityMarker.TextColor3 = Theme.rarityColor(rarity)
		rarityMarker.Visible = true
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
		rarityMarker.Visible = false
		setCaption(text, Theme.Disabled)
		setMarker(nil)
	end
	local function setLocked(reason: string?)
		current = "locked"
		icon.set("lock")
		setIconAlpha(0.2)
		face.BackgroundColor3 = Theme.Arcade.SlotLocked
		border.BackgroundColor3 = Theme.darken(Theme.Arcade.SlotEmpty, 0.35)
		rarityMarker.Visible = false
		setCaption(reason, Theme.Text)
		setMarker(nil)
	end
	setEmpty("", nil)

	button.MouseEnter:Connect(function()
		if not Widgets.isReducedMotion() then
			TweenService:Create(grow, QUICK, { Scale = A.hoverGrow }):Play()
		end
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(grow, QUICK, { Scale = 1 }):Play()
	end)
	button.Activated:Connect(function()
		Widgets.pop(ink, 0.06)
	end)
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
