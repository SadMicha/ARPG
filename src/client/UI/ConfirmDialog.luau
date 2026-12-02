--!strict
-- One small confirm card (05 §7 "confirm before selling Rare+", 03 §6 "one confirm with the Gold
-- total"). Built once per screen into that screen's canvas and reused; it sits above everything in
-- the screen and sinks taps behind it. No timers: it waits until the player answers.
-- Look: a small Window built like prestige.png (UI_STYLE §6, §1.13): the kit's WindowBody, the blue
-- banner holding the question with the shared red X at its right end, the optional second line in
-- an InfoPanel, and a row of fat ArcadeButtons (grey "no", colored "yes").

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local ArcadeButton = require(script.Parent.ArcadeButton)
local CloseButton = require(script.Parent.CloseButton)
local WindowBody = require(script.Parent.WindowBody)
local InfoPanel = require(script.Parent.InfoPanel)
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
local IP = A.InfoPanel
local WHITE = Color3.new(1, 1, 1)

---------------------------------------------------------------------------------------------
-- The dialog

local WIDTH = 440
-- The question is the dialog's title: the kit's compact window banner and title size (UI_STYLE §3
-- "window titles are big"); a long question shrinks to fit, never below the floor.
local BANNER = A.window.bannerCompactPx
local TITLE_PX = A.window.titleCompactPx
local CLOSE = math.max(UI.MenuCloseButton, BANNER) -- the X is square, as tall as the banner
local PAD = WindowBody.pad
local GAP = WindowBody.gap
local BUTTON_H = WindowBody.buttonH
local DETAIL_H = 76 -- the info panel: two lines of its body text
local TOP = BANNER + A.outlinePx + GAP -- first panel under the banner's Ink line
local SHORT_HEIGHT = TOP + BUTTON_H + WindowBody.bottomPad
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
	WindowBody.apply(card, BANNER)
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
	local detailBox = InfoPanel.new(card, "DetailBox", UDim2.new(1, -2 * PAD, 0, DETAIL_H), UDim2.fromOffset(PAD, TOP))
	detailBox.ZIndex = 2
	local rimPx = InfoPanel.rimFor(DETAIL_H)
	local detail = Widgets.label(
		detailBox,
		"Detail",
		"",
		IP.textPx,
		UDim2.new(1, -2 * (rimPx + 8), 1, -2 * (rimPx + 4)),
		UDim2.fromOffset(rimPx + 8, rimPx + 4),
		true
	)
	detail.ZIndex = 4
	Widgets.fit(detail, detail.TextSize)

	-- The button row: equal buttons with one gap, like prestige.png's bottom row.
	local buttonSize = UDim2.new(0.5, -PAD - GAP / 2, 0, BUTTON_H)
	local yes = ArcadeButton.new(card, {
		name = "Yes",
		size = buttonSize,
		position = UDim2.new(0.5, GAP / 2, 1, -BUTTON_H - WindowBody.bottomPad),
		variant = "green",
		text = Text.get("yes"),
		textPx = 24,
	})
	local no = ArcadeButton.new(card, {
		name = "No",
		size = buttonSize,
		position = UDim2.new(0, PAD, 1, -BUTTON_H - WindowBody.bottomPad),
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
