--!strict
-- The hero card shown when a statue is tapped (05 §2 "0:00"): name + title, the one-line fantasy,
-- difficulty stars, the "Good first pick" ribbon and a big Play button. Heroes that are not
-- playable yet show "Coming soon!" instead of Play. Only TutorialController uses it. [v3] All three
-- launch heroes are playable; Vela shows ★★ and no "Good first pick" ribbon (data-driven).
-- "Chunky Arcade" look (docs/tech/UI_STYLE.md): a red striped hero card (CardRed) with an Ink
-- outline, the hero's icon tilted over the top-left corner, a red square X and one yellow Play.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Heroes = require(Shared.Config.Heroes)
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Glyphs = require(script.Parent.Glyphs)
local ArcadeButton = require(script.Parent.ArcadeButton)
local Text = require(script.Parent.Text)

local A = UI.Arcade
local MAX_STARS = 3
local CARD_SIZE = Vector2.new(440, 360)
local CLOSE_PX = 56
local ICON_PX = 76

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

function HeroCard.build(canvas: Frame): View
	local frame = Widgets.frame(canvas, "HeroCard", UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y), nil, Theme.White)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.Active = true
	frame.Visible = false
	Widgets.cornerPx(frame, A.corner.window)
	Widgets.outline(frame)
	local fill = Widgets.fill(frame, Theme.card("red"))
	Widgets.stripes(frame, A.stripeTransparencyBright)
	Widgets.onRepaint(frame, function()
		fill.Color = Theme.sequence(Theme.card("red"))
	end)

	-- The hero's icon overlaps the top-left corner, tilted like a sticker (UI_STYLE §1.4).
	local icon = Widgets.icon(
		frame,
		"HeroIcon",
		"hero",
		math.floor(ICON_PX * 0.8),
		UDim2.fromOffset(ICON_PX, ICON_PX),
		UDim2.fromOffset(-math.floor(ICON_PX * 0.3), -math.floor(ICON_PX * 0.35))
	)
	icon.root.Rotation = A.window.iconTilt
	icon.root.ZIndex = 6
	icon.text.ZIndex = 6
	icon.image.ZIndex = 6

	local left = ICON_PX - math.floor(ICON_PX * 0.3) + 4
	local name = Widgets.label(
		frame,
		"Name",
		"",
		40,
		UDim2.new(1, -left - CLOSE_PX - 8, 0, 48),
		UDim2.fromOffset(left, 10),
		true
	)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextWrapped = false
	name.ZIndex = 3
	Widgets.fit(name, name.TextSize)
	local title = Widgets.label(frame, "Title", "", 20, UDim2.new(1, -40, 0, 24), UDim2.fromOffset(20, 62), false)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Theme.Arcade.GoldText
	title.ZIndex = 3

	local stars = Widgets.label(frame, "Stars", "", 26, UDim2.fromOffset(160, 30), UDim2.fromOffset(20, 90), true)
	stars.TextXAlignment = Enum.TextXAlignment.Left
	stars.TextColor3 = Theme.Arcade.GoldText
	stars.ZIndex = 3

	-- "Good first pick" chip: green = the recommended, claimable choice.
	local ribbon = Widgets.frame(frame, "Ribbon", UDim2.fromOffset(180, 32), UDim2.new(1, -196, 0, 90), Theme.White)
	ribbon.ZIndex = 3
	Widgets.cornerPx(ribbon, A.corner.chip)
	Widgets.outline(ribbon, true)
	local ribbonFill = Widgets.fill(ribbon, Theme.variant("green"))
	local ribbonText = Widgets.label(ribbon, "Text", "", 18, UDim2.fromScale(1, 1), nil, true)
	ribbonText.ZIndex = 4
	Widgets.fit(ribbonText, ribbonText.TextSize)
	Widgets.onRepaint(ribbon, function()
		ribbonFill.Color = Theme.sequence(Theme.variant("green"))
	end)

	-- The fantasy line sits on a dark inset so white text reads on the red stripes.
	local inset =
		Widgets.frame(frame, "Fantasy", UDim2.new(1, -32, 0, 92), UDim2.fromOffset(16, 130), Theme.Arcade.Trough)
	inset.BackgroundTransparency = 0.25
	inset.ZIndex = 2
	Widgets.cornerPx(inset, A.corner.card)
	Widgets.outline(inset, true)
	local fantasy = Widgets.label(inset, "Text", "", 22, UDim2.new(1, -20, 1, -8), UDim2.fromOffset(10, 4), false)
	fantasy.ZIndex = 3

	local play = ArcadeButton.new(frame, {
		name = "Play",
		size = UDim2.new(1, -32, 0, 76),
		position = UDim2.new(0, 16, 1, -94),
		variant = "yellow",
		text = Text.get("play"),
		textPx = 36,
	})

	local closeToy = Widgets.toyButton(
		frame,
		"Close",
		UDim2.fromOffset(CLOSE_PX, CLOSE_PX),
		UDim2.new(1, -CLOSE_PX - 8, 0, 8),
		Theme.Danger,
		"X",
		30
	)
	closeToy.setVariant("red")
	closeToy.button.ZIndex = 5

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
		icon.set(Glyphs.skillIcon(heroId, "attack"))
		local filled = math.clamp(def.difficulty or 1, 1, MAX_STARS)
		stars.Text = string.rep("★", filled) .. string.rep("☆", MAX_STARS - filled)
		ribbon.Visible = def.ribbon ~= nil and def.playable == true
		ribbonText.Text = Text.tr(def.ribbon or "")
		-- The button keeps firing Activated in every state: TutorialController answers a tap on a
		-- hero that cannot be picked with the "invalid" sound.
		if def.playable ~= true then
			play.setText(Text.tr(Heroes.ComingSoonText))
			play.setVariant("grey")
			play.button.Active = false
		elseif alreadyPicked then
			play.setText(Text.get("yourHero"))
			play.setVariant("green")
			play.button.Active = false
		else
			play.setText(Text.get("play"))
			play.setVariant("yellow")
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
		play = play.toy,
		close = closeToy,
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
