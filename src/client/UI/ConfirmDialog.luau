--!strict
-- One small confirm card (05 §7 "confirm before selling Rare+", 03 §6 "one confirm with the Gold
-- total"). Built once per screen into that screen's canvas and reused; it sits above everything in
-- the screen and sinks taps behind it. No timers: it waits until the player answers.
-- Look (UI_STYLE §1, §4): a small Window (slate striped body, blue striped banner holding the
-- question) with a fat colored "yes" ArcadeButton and a grey "no" one.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local ArcadeButton = require(script.Parent.ArcadeButton)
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
local WIDTH = 420
-- The question is the dialog's title: it uses the kit's (compact) window banner and title size
-- (UI_STYLE §3 v2 "window titles are big"); a long question shrinks to fit, never below the floor.
local BANNER = A.window.bannerCompactPx
local TITLE_PX = A.window.titleCompactPx
local HEIGHT = BANNER + 198
local BUTTON_H = 64
local SHORT_HEIGHT = BANNER + BUTTON_H + 44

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

	local card = Widgets.panel(shade, "Confirm", UDim2.fromOffset(WIDTH, HEIGHT))
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.BackgroundTransparency = 0
	card.ZIndex = 51
	Widgets.windowChrome(card, BANNER, A.corner.window)

	-- The question sits in the blue banner like a window title.
	local text =
		Widgets.label(card, "Text", "", TITLE_PX, UDim2.new(1, -24, 0, BANNER - 6), UDim2.fromOffset(12, 3), true)
	text.ZIndex = 4
	Widgets.fit(text, text.TextSize)

	local detail = Widgets.label(
		card,
		"Detail",
		"",
		20,
		UDim2.new(1, -28, 0, HEIGHT - BANNER - BUTTON_H - 40),
		UDim2.fromOffset(14, BANNER + 12),
		false
	)
	detail.ZIndex = 4

	local yes = ArcadeButton.new(card, {
		name = "Yes",
		size = UDim2.new(0.5, -21, 0, BUTTON_H),
		position = UDim2.new(0.5, 7, 1, -BUTTON_H - 14),
		variant = "green",
		text = Text.get("yes"),
		textPx = 24,
	})
	local no = ArcadeButton.new(card, {
		name = "No",
		size = UDim2.new(0.5, -21, 0, BUTTON_H),
		position = UDim2.new(0, 14, 1, -BUTTON_H - 14),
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

	return {
		show = function(request: Request, onYes: () -> ())
			pending = onYes
			text.Text = request.text
			yes.setText(request.yes)
			no.setText(request.no or Text.get("keep"))
			yes.setVariant(variantFor(request))
			detail.Text = request.detail or ""
			detail.TextColor3 = request.detailColor or Theme.Arcade.GoldText
			detail.Visible = request.detail ~= nil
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
