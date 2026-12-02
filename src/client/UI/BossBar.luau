--!strict
-- BossBar (UI_STYLE §4, §5): a dark pill with the boss portrait on its left end, the boss name and
-- Health text inside, a red fill (with the white damage trail) and a red stroked title such as
-- "BOSS FIGHT!" under it. During a boss it replaces the StageTrack at the top center.
--
--   local boss = BossBar.new(canvas, { name = "Boss", position = UDim2.new(0.5, 0, 0, 12),
--       title = Text.get("bossFight") })
--   boss.set(Text.tr(def.name), hp / maxHp, Widgets.formatShort(hp) .. " HP")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.bossBar

local BossBar = {}

export type Options = {
	name: string,
	position: UDim2?, -- anchored at its top center
	width: number?, -- default UI.Arcade.bossBar.width (phones may pass less)
	portrait: string?, -- Glyphs key or emoji (default "boss")
	title: string?, -- the red line under the bar; nil hides it
}

export type BossBar = {
	root: Frame,
	bar: Widgets.Bar, -- trough, red fill, white trail (Widgets.bar)
	portrait: Widgets.IconView,
	nameLabel: TextLabel,
	hpLabel: TextLabel,
	title: TextLabel,
	set: (name: string, fraction: number, hpText: string) -> (),
	setTitle: (text: string?) -> (),
	setPortrait: (icon: string) -> (),
	setWidth: (width: number) -> (), -- the bar's width without the portrait overhang (phones fit it between the HUD corners)
}

function BossBar.new(parent: Instance?, opts: Options): BossBar
	local width = opts.width or CFG.width
	local overhang = math.floor(CFG.portraitPx * 0.4)
	local root = Widgets.frame(
		parent,
		opts.name,
		UDim2.fromOffset(width + overhang, CFG.portraitPx + CFG.titlePx + 6),
		opts.position
	)
	root.AnchorPoint = Vector2.new(0.5, 0)

	local barTop = math.floor((CFG.portraitPx - CFG.height) / 2)
	local bar = Widgets.bar(
		root,
		"Bar",
		UDim2.new(1, -overhang, 0, CFG.height),
		UDim2.fromOffset(overhang, barTop),
		Theme.Arcade.BossFill,
		CFG.textPx
	)
	bar.frame.BackgroundTransparency = 0
	bar.text.Visible = false
	local inset = CFG.portraitPx - overhang + 6

	local nameLabel = Widgets.label(
		bar.frame,
		"BossName",
		"",
		CFG.textPx,
		UDim2.new(0.62, -inset, 1, 0),
		UDim2.fromOffset(inset, 0),
		true
	)
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextWrapped = false
	nameLabel.ZIndex = 4
	Widgets.fit(nameLabel, nameLabel.TextSize)
	local hpLabel =
		Widgets.label(bar.frame, "Hp", "", CFG.textPx, UDim2.new(0.38, -10, 1, 0), UDim2.fromScale(0.62, 0), true)
	hpLabel.TextXAlignment = Enum.TextXAlignment.Right
	hpLabel.TextWrapped = false
	hpLabel.ZIndex = 4
	Widgets.fit(hpLabel, hpLabel.TextSize)

	local disc =
		Widgets.frame(root, "Portrait", UDim2.fromOffset(CFG.portraitPx, CFG.portraitPx), nil, Color3.new(1, 1, 1))
	disc.ZIndex = 5
	Widgets.corner(disc, 0.5)
	Widgets.outline(disc)
	Widgets.fill(disc, Theme.card("red"))
	local portrait =
		Widgets.icon(disc, "Icon", opts.portrait or "boss", math.floor(CFG.portraitPx * 0.6), UDim2.fromScale(0.8, 0.8))
	portrait.root.AnchorPoint = Vector2.new(0.5, 0.5)
	portrait.root.Position = UDim2.fromScale(0.5, 0.5)
	portrait.text.ZIndex = 6
	portrait.image.ZIndex = 6

	local title = Widgets.label(
		root,
		"Title",
		"",
		CFG.titlePx,
		UDim2.new(1, -overhang, 0, CFG.titlePx + 4),
		UDim2.fromOffset(overhang, CFG.portraitPx),
		true
	)
	title.TextColor3 = Theme.Arcade.BossText
	title.TextWrapped = false
	Widgets.fit(title, title.TextSize)

	local function setTitle(text: string?)
		title.Text = text or ""
		title.Visible = text ~= nil and text ~= ""
	end
	setTitle(opts.title)

	return {
		root = root,
		bar = bar,
		portrait = portrait,
		nameLabel = nameLabel,
		hpLabel = hpLabel,
		title = title,
		set = function(name: string, fraction: number, hpText: string)
			nameLabel.Text = name
			hpLabel.Text = hpText
			bar.set(fraction)
		end,
		setTitle = setTitle,
		setPortrait = portrait.set,
		setWidth = function(w: number)
			root.Size = UDim2.fromOffset(math.floor(w) + overhang, root.Size.Y.Offset)
		end,
	}
end

return BossBar
