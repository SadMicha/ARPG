--!strict
-- One small confirm card (05 §7 "confirm before selling Rare+", 03 §6 "one confirm with the Gold
-- total"). Built once per screen into that screen's canvas and reused; it sits above everything in
-- the screen and sinks taps behind it. No timers: it waits until the player answers.

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local ConfirmDialog = {}

export type Request = {
	text: string, -- ≤ 15 words, icon first where it helps
	yes: string,
	no: string?,
	yesColor: Color3?,
	detail: string?, -- optional second line (e.g. a Legendary's power in orange)
	detailColor: Color3?,
}

export type Dialog = {
	show: (request: Request, onYes: () -> ()) -> (),
	hide: () -> (),
	isOpen: () -> boolean,
	yesButton: () -> GuiObject,
}

local WIDTH = 380
local HEIGHT = 210

function ConfirmDialog.new(canvas: Frame, trove: any): Dialog
	local shade = Widgets.frame(canvas, "ConfirmShade", UDim2.fromScale(1, 1), nil, Theme.Ink)
	shade.BackgroundTransparency = 0.4
	shade.Active = true
	shade.ZIndex = 50
	shade.Visible = false

	local card = Widgets.panel(shade, "Confirm", UDim2.fromOffset(WIDTH, HEIGHT))
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.BackgroundColor3 = Theme.Parchment
	card.BackgroundTransparency = 0
	card.ZIndex = 51

	local text = Widgets.label(card, "Text", "", 24, UDim2.new(1, -28, 0, 70), UDim2.fromOffset(14, 14), true)
	text.TextColor3 = Theme.TextOnParchment
	text.ZIndex = 52
	local textStroke = text:FindFirstChildOfClass("UIStroke")
	if textStroke then
		textStroke.Enabled = false
	end
	local detail = Widgets.label(card, "Detail", "", 18, UDim2.new(1, -28, 0, 44), UDim2.fromOffset(14, 84), false)
	detail.ZIndex = 52

	local yes = Widgets.toyButton(
		card,
		"Yes",
		UDim2.new(0.5, -21, 0, 60),
		UDim2.new(0.5, 7, 1, -74),
		Theme.Better,
		"Yes",
		24,
		nil,
		true
	)
	local no = Widgets.toyButton(
		card,
		"No",
		UDim2.new(0.5, -21, 0, 60),
		UDim2.new(0, 14, 1, -74),
		Theme.Disabled,
		"Keep",
		24,
		nil,
		true
	)
	for _, b in { yes, no } do
		b.button.ZIndex = 52
		b.face.ZIndex = 53
		b.label.ZIndex = 54
	end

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
			no.setText(request.no or "Keep")
			yes.setColor(request.yesColor or Theme.Better)
			detail.Text = request.detail or ""
			detail.TextColor3 = request.detailColor or Theme.Gold
			detail.Visible = request.detail ~= nil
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
