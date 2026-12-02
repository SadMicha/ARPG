--!strict
-- IconTile (UI_STYLE §4, §5): a square slate tile with a big icon, a stroked label over its bottom
-- edge, an optional red "!" badge and an optional small status line ("Ready!", "Day 3") above it.
-- The whole tile is a button with a square, flat striped face in one Ink outline (no lip or shadow,
-- UI_STYLE v3): a press darkens it and scales it to 96%, PC hover brightens it (Widgets.feedback).
-- Used for the hub's left grid, the top-right row and the run's compact column.
-- Styles (owner review v3.1): "slate" (default: a striped slate tile, as in menus), "hud" (the HUD
-- tiles of the hud-boss reference: darker, slightly translucent, thinner outline, no stripes) and
-- "bare" (the reference's bottom row: no frame at all, a bigger icon and the stroked label).
--
--   local bag = IconTile.new(column, { name = "Bag", icon = "bag", label = Text.get("bag") })
--   trove:Connect(bag.button.Activated, openBag)
--   bag.badge.set(true)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Badge = require(script.Parent.Badge)

local A = UI.Arcade
local CFG = A.tile

local IconTile = {}

export type Options = {
	name: string,
	icon: string, -- Glyphs key or emoji
	label: string?, -- stroked label over the bottom edge (nil = icon only)
	size: number?, -- square side in phone points (default UI.Arcade.tile.size, never below 56)
	position: UDim2?,
	timer: string?, -- small status line above the tile ("Ready!" / "Day 3"); never a countdown
	badge: boolean?,
	layoutOrder: number?,
	-- How far the label may overhang each side (points). Default 20% of the side; tiles packed in
	-- a grid or row pass half their gap so neighbouring labels never overlap.
	labelOverhang: number?,
	-- 2 = a long label wraps onto a second line at the text floor instead of being cut off.
	labelLines: number?,
	style: Style?, -- default "slate"
}

export type Style = "slate" | "hud" | "bare"

export type IconTile = {
	button: TextButton, -- the tile itself; connect Activated
	face: Frame,
	icon: Widgets.IconView,
	label: TextLabel,
	timer: TextLabel,
	badge: Badge.Badge,
	setIcon: (icon: string) -> (),
	setLabel: (text: string?) -> (),
	setTimer: (text: string?, gold: boolean?) -> (), -- nil hides; gold draws it in GoldText
	setDim: (dim: boolean) -> (), -- greyed (locked / not ready)
	setVariant: (variant: string?) -> (), -- nil = slate; else a Theme.variant ("red" for Leave)
}

function IconTile.new(parent: Instance?, opts: Options): IconTile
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

	local style: Style = opts.style or "slate"
	local bare = style == "bare"
	local function basePair(): Theme.Pair
		return if style == "hud"
			then { top = Theme.Arcade.HudTileTop, bottom = Theme.Arcade.HudTileBottom }
			else { top = Theme.Arcade.SlateTop, bottom = Theme.Arcade.SlateBottom }
	end
	local face = Widgets.frame(button, "Face", UDim2.fromScale(1, 1), nil, Theme.Arcade.SlateTop)
	local stroke = Widgets.outline(face, style == "hud")
	local gradient = Widgets.fill(face, basePair())
	if style == "hud" then
		face.BackgroundTransparency = CFG.hudTransparency
	elseif bare then
		face.BackgroundTransparency = 1
		stroke.Enabled = false -- only gamepad focus shows an outline on a bare tile
	else
		Widgets.stripes(face)
	end
	local scaler = Instance.new("UIScale")
	scaler.Parent = face
	local feedback = Widgets.feedback(button, face, scaler, 1)
	-- A bare tile has no face to tint: it only scales on press.
	feedback.tint.Visible = not bare

	local iconScale = if bare then 0.92 else 0.72
	local icon = Widgets.icon(
		face,
		"Icon",
		opts.icon,
		math.floor(side * (if bare then 0.75 else 0.55)),
		UDim2.fromScale(iconScale, iconScale)
	)
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, if bare then 0.42 else 0.4)
	icon.root.ZIndex = 2
	icon.text.ZIndex = 2
	icon.image.ZIndex = 2

	-- The label overhangs the tile (like the references) so long translations stay at the text
	-- floor instead of shrinking below it; with labelLines = 2 it wraps up over the icon.
	local overhang = opts.labelOverhang or math.floor(side * 0.2)
	local lines = math.clamp(opts.labelLines or 1, 1, 2)
	local labelH = lines * (CFG.labelPx + 4) + 2
	local label = Widgets.label(
		face,
		"Label",
		opts.label or "",
		CFG.labelPx,
		UDim2.new(1, overhang * 2, 0, labelH),
		UDim2.new(0, -overhang, 1, -labelH),
		true
	)
	label.TextWrapped = lines > 1
	label.TextYAlignment = Enum.TextYAlignment.Bottom
	label.ZIndex = 3
	Widgets.fit(label, label.TextSize)

	local timer = Widgets.label(
		button,
		"Timer",
		"",
		CFG.timerPx,
		UDim2.new(1, 16, 0, CFG.timerPx + 4),
		UDim2.fromOffset(-8, -CFG.timerPx - 4),
		true
	)
	timer.TextWrapped = false
	timer.ZIndex = 4
	Widgets.fit(timer, timer.TextSize)

	local badge = Badge.new(button, { visible = opts.badge == true })

	local function setLabel(text: string?)
		label.Text = text or ""
		label.Visible = text ~= nil and text ~= ""
	end
	local function setTimer(text: string?, gold: boolean?)
		timer.Text = text or ""
		timer.Visible = text ~= nil and text ~= ""
		timer.TextColor3 = if gold then Theme.Arcade.GoldText else Theme.Text
	end
	setLabel(opts.label)
	setTimer(opts.timer)

	-- Face colors: slate by default, a Theme.variant when set, grey while dimmed. Repainted on a
	-- color-blind change (never cache a variant pair).
	local variant: string? = nil
	local dimmed = false
	local function paint()
		local pair = if dimmed then Theme.variant("grey") elseif variant then Theme.variant(variant) else basePair()
		gradient.Color = Theme.sequence(pair)
	end
	Widgets.onRepaint(button, paint)

	button.SelectionGained:Connect(function()
		stroke.Color = Theme.Cyan
		stroke.Enabled = true
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Arcade.Ink
		stroke.Enabled = not bare
	end)

	button.Parent = parent
	return {
		button = button,
		face = face,
		icon = icon,
		label = label,
		timer = timer,
		badge = badge,
		setIcon = icon.set,
		setLabel = setLabel,
		setTimer = setTimer,
		setDim = function(dim: boolean)
			dimmed = dim
			paint()
			icon.text.TextTransparency = if dim then 0.45 else 0
			icon.image.ImageTransparency = if dim then 0.45 else 0
		end,
		setVariant = function(name: string?)
			variant = name
			paint()
		end,
	}
end

return IconTile
