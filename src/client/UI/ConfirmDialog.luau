--!strict
-- One small confirm card (05 §7 "confirm before selling Rare+", 03 §6 "one confirm with the Gold
-- total"). Built once per screen into that screen's canvas and reused; it sits above everything in
-- the screen and sinks taps behind it. No timers: it waits until the player answers.
-- Look: a small Window built like prestige.png (UI_STYLE §6), measured pixel by pixel: the dark
-- window body with its solid grey rim, the kit's blue banner holding the question with the shared
-- red X at its right end, the optional second line in an inner info panel, and a row of fat
-- ArcadeButtons (grey "no", colored "yes").
--
-- This module also owns the dialog's panel pieces (the window body, the info panel, the value box,
-- the name plate and the quests-style row rim), so the Forge, Inspect, the hub's world cards and
-- Quick Chat draw the same measured panels (Config/Palette.DialogPanels, Config/UI.DialogPanels).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local ArcadeButton = require(script.Parent.ArcadeButton)
local CloseButton = require(script.Parent.CloseButton)
local Text = require(script.Parent.Text)

local ConfirmDialog = {}

export type Request = {
	text: string, -- ≤ 15 words, icon first where it helps
	yes: string,
	no: string?,
	yesColor: Color3?, -- legacy tint: Theme.Danger → red, Theme.Gold → yellow, anything else → green
	yesVariant: string?, -- an ArcadeButton variant; wins over yesColor
	detail: string?, -- optional second line (e.g. a Legendary's power in orange)
	detailColor: Color3?,
}

export type Dialog = {
	show: (request: Request, onYes: () -> ()) -> (),
	hide: () -> (),
	isOpen: () -> boolean,
	yesButton: () -> GuiObject,
}

local A = UI.Arcade
local P = UI.DialogPanels
local C = Palette.DialogPanels
local WHITE = Color3.new(1, 1, 1)

---------------------------------------------------------------------------------------------
-- Panel pieces (measured on prestige.png, backpack.png and quests.png)

local function hex(h: string): Color3
	return Color.fromHex(h)
end

local function gradient(surface: GuiObject, color: ColorSequence): UIGradient
	surface.BackgroundColor3 = WHITE
	surface.BackgroundTransparency = 0
	local g = Instance.new("UIGradient")
	g.Name = "Fill"
	g.Rotation = 90
	g.Color = color
	g.Parent = surface
	return g
end

-- A solid rim `px` wide just inside the parent's edge: a stroke on a frame inset by its own width
-- fills the parent's outer band (the same trick as the X's rim). `topPx` starts it lower.
local function rim(parent: GuiObject, px: number, color: Color3, topPx: number?): Frame
	local top = topPx or 0
	local f = Widgets.frame(parent, "Rim", UDim2.new(1, -2 * px, 1, -2 * px - top), UDim2.fromOffset(px, px + top))
	f.ZIndex = 1
	local s = Widgets.stroke(f, px, color, 0)
	s.LineJoinMode = Enum.LineJoinMode.Miter
	return f
end

-- The window body (prestige.png): Ink outline, a 4 px solid grey rim, a near-flat dark face with the
-- kit's faint window stripes. `topPx` keeps the rim under a banner. Content goes at ZIndex 2+.
function ConfirmDialog.body(panel: Frame, topPx: number?)
	gradient(panel, ColorSequence.new(hex(C.BodyTop), hex(C.BodyBottom)))
	if panel:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(panel)
	end
	local stripes = Widgets.stripes(panel, A.stripeTransparency)
	stripes.ZIndex = 0
	rim(panel, P.bodyRimPx, hex(C.BodyRim), topPx)
end

-- An inner info panel ("+2 Trinkets", "Prestige resets ..." in prestige.png): Ink outline, a 3 px
-- solid grey rim and a dark face that drops fast over its top third. No stripes. Content goes at
-- ZIndex 3+. `topPx` starts the rim lower, under a banner (a bubble with a name banner).
function ConfirmDialog.infoBox(parent: Instance?, name: string, size: UDim2, position: UDim2?, topPx: number?): Frame
	local f = Widgets.frame(parent, name, size, position, WHITE)
	gradient(
		f,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, hex(C.InfoStops[1])),
			ColorSequenceKeypoint.new(P.infoStopAt, hex(C.InfoStops[2])),
			ColorSequenceKeypoint.new(1, hex(C.InfoStops[3])),
		})
	)
	Widgets.outline(f)
	rim(f, P.infoRimPx, hex(C.InfoRim), topPx).ZIndex = 2
	return f
end

-- A value box ("146 Souls" in prestige.png): Ink outline, a flat dark face, then after a 1 px gap a
-- 3 px rim lit from the top (light top, darker sides, medium bottom). Content goes at ZIndex 3+.
function ConfirmDialog.valueBox(parent: Instance?, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.frame(parent, name, size, position, hex(C.ValueFace))
	f.BackgroundTransparency = 0
	Widgets.outline(f)
	local g, r = P.valueGapPx, P.valueRimPx
	local function bar(barName: string, barSize: UDim2, barPos: UDim2, color: string)
		Widgets.frame(f, barName, barSize, barPos, hex(color)).ZIndex = 2
	end
	bar("RimTop", UDim2.new(1, -2 * g, 0, r), UDim2.fromOffset(g, g), C.ValueRimTop)
	bar("RimBottom", UDim2.new(1, -2 * g, 0, r), UDim2.new(0, g, 1, -g - r), C.ValueRimBottom)
	bar("RimLeft", UDim2.new(0, r, 1, -2 * (g + r)), UDim2.fromOffset(g, g + r), C.ValueRimSide)
	bar("RimRight", UDim2.new(0, r, 1, -2 * (g + r)), UDim2.new(1, -g - r, 0, g + r), C.ValueRimSide)
	return f
end

-- A name plate (backpack.png "LEADER / Necromancer"): the small Ink outline, a 4 px light rim on
-- the top edge only and a dark vertical gradient. Content goes at ZIndex 3+.
function ConfirmDialog.plate(parent: Instance?, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.frame(parent, name, size, position, WHITE)
	gradient(f, ColorSequence.new(hex(C.PlateTop), hex(C.PlateBottom)))
	Widgets.outline(f, true)
	Widgets.frame(f, "RimTop", UDim2.new(1, 0, 0, P.plateRimPx), nil, hex(C.PlateRim)).ZIndex = 2
	return f
end

-- The plate's small caption color ("LEADER": grey, no stroke) and the panels' highlight colors.
ConfirmDialog.PlateCaption = hex(C.PlateCaption)
ConfirmDialog.TextGold = hex(C.TextGold)
ConfirmDialog.TextGreen = hex(C.TextGreen)
ConfirmDialog.TextGreenHex = C.TextGreen -- for RichText <font color>
ConfirmDialog.InfoBottom = hex(C.InfoStops[3]) -- a bubble's tail matches the info face's bottom

-- The light-blue rim inside a quests.png row's Ink outline (rows filled with Theme.card("row")).
function ConfirmDialog.rowRim(row: GuiObject): Frame
	local f = rim(row, P.rowRimPx, hex(C.RowRim))
	f.ZIndex = 2
	return f
end

---------------------------------------------------------------------------------------------
-- The dialog

local WIDTH = 440
-- The question is the dialog's title: the kit's compact window banner and title size (UI_STYLE §3
-- "window titles are big"); a long question shrinks to fit, never below the floor.
local BANNER = A.window.bannerCompactPx
local TITLE_PX = A.window.titleCompactPx
local CLOSE = math.max(UI.MenuCloseButton, BANNER) -- the X is square, as tall as the banner
local PAD = P.pad
local GAP = P.gap
local BUTTON_H = P.buttonH
local DETAIL_H = 76 -- the info panel: two lines of P.textPx
local TOP = BANNER + A.outlinePx + GAP -- first panel under the banner's Ink line
local SHORT_HEIGHT = TOP + BUTTON_H + P.bottomPad
local HEIGHT = SHORT_HEIGHT + DETAIL_H + GAP

-- Maps the old Color3 meaning to an Arcade variant (green = go, red = danger, yellow = spend).
local function variantFor(request: Request): string
	if request.yesVariant then
		return request.yesVariant
	end
	local c = request.yesColor
	if c == nil then
		return "green"
	elseif c == Theme.Danger then
		return "red"
	elseif c == Theme.Gold then
		return "yellow"
	end
	return "green"
end

function ConfirmDialog.new(canvas: Frame, trove: Trove.Trove): Dialog
	local shade = Widgets.frame(canvas, "ConfirmShade", UDim2.fromScale(1, 1), nil, Theme.Arcade.Ink)
	shade.BackgroundTransparency = 0.4
	shade.Active = true
	shade.ZIndex = 50
	shade.Visible = false
	trove:Add(shade)

	local card = Widgets.frame(shade, "Confirm", UDim2.fromOffset(WIDTH, HEIGHT), nil, WHITE)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.ZIndex = 51
	card.Active = true
	ConfirmDialog.body(card, BANNER)
	Widgets.windowChrome(card, BANNER, A.corner.window)

	-- The question sits in the blue banner like a window title, left of the X.
	local text = Widgets.label(
		card,
		"Text",
		"",
		TITLE_PX,
		UDim2.new(1, -CLOSE - 2 * PAD, 0, BANNER - 6),
		UDim2.fromOffset(PAD, 3),
		true
	)
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.ZIndex = 4
	Widgets.fit(text, text.TextSize)

	local closeX = CloseButton.new(card, { size = CLOSE, outlinePx = A.outlinePx })
	closeX.button.Position = UDim2.new(1, -CLOSE, 0, 0)

	-- The second line lives in an inner info panel, like "Prestige resets ..." in prestige.png.
	local detailBox =
		ConfirmDialog.infoBox(card, "DetailBox", UDim2.new(1, -2 * PAD, 0, DETAIL_H), UDim2.fromOffset(PAD, TOP))
	detailBox.ZIndex = 2
	local detail = Widgets.label(
		detailBox,
		"Detail",
		"",
		P.textPx,
		UDim2.new(1, -2 * (P.infoRimPx + 8), 1, -2 * (P.infoRimPx + 4)),
		UDim2.fromOffset(P.infoRimPx + 8, P.infoRimPx + 4),
		true
	)
	detail.ZIndex = 4
	Widgets.fit(detail, detail.TextSize)

	-- The button row: equal buttons with one gap, like prestige.png's bottom row.
	local buttonSize = UDim2.new(0.5, -PAD - GAP / 2, 0, BUTTON_H)
	local yes = ArcadeButton.new(card, {
		name = "Yes",
		size = buttonSize,
		position = UDim2.new(0.5, GAP / 2, 1, -BUTTON_H - P.bottomPad),
		variant = "green",
		text = Text.get("yes"),
		textPx = 24,
	})
	local no = ArcadeButton.new(card, {
		name = "No",
		size = buttonSize,
		position = UDim2.new(0, PAD, 1, -BUTTON_H - P.bottomPad),
		variant = "grey",
		text = Text.get("keep"),
		textPx = 24,
	})
	yes.button.ZIndex = 4
	no.button.ZIndex = 4

	local pending: (() -> ())? = nil

	local function hide()
		pending = nil
		shade.Visible = false
	end

	trove:Connect(yes.button.Activated, function()
		local fn = pending
		hide()
		if fn then
			fn()
		end
	end)
	trove:Connect(no.button.Activated, hide)
	trove:Connect(closeX.button.Activated, hide) -- the X answers "no"

	return {
		show = function(request: Request, onYes: () -> ())
			pending = onYes
			text.Text = request.text
			yes.setText(request.yes)
			no.setText(request.no or Text.get("keep"))
			yes.setVariant(variantFor(request))
			detail.Text = request.detail or ""
			detail.TextColor3 = request.detailColor or Theme.Arcade.GoldText
			detailBox.Visible = request.detail ~= nil
			-- No second line: the card shrinks to banner + buttons.
			card.Size = UDim2.fromOffset(WIDTH, if request.detail then HEIGHT else SHORT_HEIGHT)
			shade.Visible = true
			Widgets.pop(card, 0.1)
		end,
		hide = hide,
		isOpen = function(): boolean
			return shade.Visible
		end,
		yesButton = function(): GuiObject
			return yes.button
		end,
	}
end

return ConfirmDialog
