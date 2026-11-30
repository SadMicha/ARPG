--!strict
-- The hero card shown when a statue is tapped (05 §2 "0:00"): name + title, the one-line fantasy,
-- difficulty stars, the "Good first pick" ribbon and a big cyan Play button. Heroes that are not
-- playable yet show "Coming soon!" instead of Play. Only TutorialController uses it. [v3] All three
-- launch heroes are playable; Vela shows ★★ and no "Good first pick" ribbon (data-driven).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Heroes = require(Shared.Config.Heroes)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Text = require(script.Parent.Text)

local MAX_STARS = 3
local CARD_SIZE = Vector2.new(420, 330)

local HeroCard = {}

export type View = {
	frame: Frame,
	play: Widgets.ToyButton,
	close: Widgets.ToyButton,
	show: (heroId: string, alreadyPicked: boolean) -> (),
	hide: () -> (),
	heroId: () -> string,
	isOpen: () -> boolean,
}

local function noStroke(l: TextLabel)
	local st = l:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
end

function HeroCard.build(canvas: Frame): View
	local frame = Widgets.panel(canvas, "HeroCard", UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y))
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.BackgroundColor3 = Theme.Parchment
	frame.BackgroundTransparency = 0
	frame.Visible = false

	local accent = Widgets.frame(frame, "Accent", UDim2.new(1, 0, 0, 10), nil, Theme.Cyan)
	Widgets.corner(accent, 0.5)

	local name = Widgets.label(frame, "Name", "", 40, UDim2.new(1, -90, 0, 48), UDim2.fromOffset(20, 18), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	local title = Widgets.label(frame, "Title", "", 20, UDim2.new(1, -40, 0, 24), UDim2.fromOffset(20, 64), false)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Theme.TextOnParchment
	noStroke(title)

	local ribbon = Widgets.frame(frame, "Ribbon", UDim2.fromOffset(170, 30), UDim2.new(1, -180, 0, 92), Theme.Better)
	Widgets.corner(ribbon, 0.3)
	Widgets.stroke(ribbon)
	local ribbonText = Widgets.label(ribbon, "Text", "", 16, UDim2.fromScale(1, 1), nil, true)

	local stars = Widgets.label(frame, "Stars", "", 26, UDim2.fromOffset(160, 30), UDim2.fromOffset(20, 92), true)
	stars.TextXAlignment = Enum.TextXAlignment.Left
	stars.TextColor3 = Theme.Gold

	local fantasy = Widgets.label(frame, "Fantasy", "", 24, UDim2.new(1, -40, 0, 70), UDim2.fromOffset(20, 130), false)
	fantasy.TextColor3 = Theme.TextOnParchment
	noStroke(fantasy)

	local play = Widgets.toyButton(
		frame,
		"Play",
		UDim2.new(1, -40, 0, 72),
		UDim2.new(0, 20, 1, -92),
		Theme.Cyan,
		Text.get("play"),
		36
	)
	play.label.TextColor3 = Theme.Ink
	noStroke(play.label)

	local close =
		Widgets.toyButton(frame, "Close", UDim2.fromOffset(56, 48), UDim2.new(1, -70, 0, 18), Theme.Danger, "✕", 26)

	local currentId = ""
	local open = false

	local function show(heroId: string, alreadyPicked: boolean)
		local def = (Heroes :: any)[heroId]
		if type(def) ~= "table" then
			return
		end
		currentId = heroId
		open = true
		name.Text = def.name
		title.Text = Text.tr(def.title or "")
		fantasy.Text = string.format("“%s”", Text.tr(def.fantasy or ""))
		local filled = math.clamp(def.difficulty or 1, 1, MAX_STARS)
		stars.Text = string.rep("★", filled) .. string.rep("☆", MAX_STARS - filled)
		ribbon.Visible = def.ribbon ~= nil and def.playable == true
		ribbonText.Text = Text.tr(def.ribbon or "")
		accent.BackgroundColor3 = Color.fromHex((Palette.HeroAccent :: any)[heroId] or Palette.PlayerCyan)
		if def.playable ~= true then
			play.setText(Text.tr(Heroes.ComingSoonText))
			play.setColor(Theme.Disabled)
			play.button.Active = false
		elseif alreadyPicked then
			play.setText(Text.get("yourHero"))
			play.setColor(Theme.Better)
			play.button.Active = false
		else
			play.setText(Text.get("play"))
			play.setColor(Theme.Cyan)
			play.button.Active = true
		end
		frame.Visible = true
		Widgets.pop(frame, 0.12)
	end

	local function hide()
		open = false
		frame.Visible = false
	end

	return {
		frame = frame,
		play = play,
		close = close,
		show = show,
		hide = hide,
		heroId = function(): string
			return currentId
		end,
		isOpen = function(): boolean
			return open
		end,
	}
end

return HeroCard
