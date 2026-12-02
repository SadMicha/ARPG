--!strict
-- Small builders for the "Chunky Arcade" UI (docs/tech/UI_STYLE.md, docs/tech/UI_KIT.md): Ink
-- outlines on everything, soft 45° stripes, glossy boxy buttons that drop into a darker lip,
-- chunky bars and stroked Montserrat Black text (UI_STYLE v2: 4 px corners, nothing round except
-- badges, coins and the level disc). All UI is built in code (no image assets); icons are emoji
-- or Glyphs until Assets/AssetIds.Icons get real ids. The bigger components (ArcadeButton,
-- RewardCard, IconTile, Tabs, ...) live in their own files next to this one and build on these.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local AssetIds = require(Shared.Assets.AssetIds)
local Damage = require(Shared.Logic.Damage)

local Theme = require(script.Parent.Theme)
local Scale = require(script.Parent.Scale)
local Glyphs = require(script.Parent.Glyphs)

local ARCADE = UI.Arcade

local Widgets = {}

export type ToyButton = {
	button: TextButton, -- the hit area (transparent); connect Activated / InputBegan to it
	face: Frame, -- colored top that moves down on press
	base: Frame, -- darker block underneath (the toy look)
	label: TextLabel,
	stroke: UIStroke,
	setColor: (Color3) -> (),
	setText: (string) -> (),
	setPressed: (boolean) -> (),
	gradient: UIGradient, -- the face's vertical gradient (tint mode or an exact variant)
	setVariant: (variant: string) -> (), -- paint with a Theme.variant pair (green/yellow/grey/red/blue)
	-- Flat (no lip): the face fills the whole button with square corners and the given Ink outline,
	-- and a press shrinks it a little instead of dropping it (the window banner's built-in X).
	setFlat: (outlinePx: number) -> (),
}

local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local WHITE = Color3.new(1, 1, 1)
local FIT_MIN_RATIO = 0.6 -- a long line may shrink to 60% of the designed size, never below
-- the UI.MinTextPx floor (Theme.textSize)

-- Settings "Fewer flashes" also calms the UI (05 §7 motion): no bounces, wiggles or pulsing rings.
local reducedMotion = false

local motionListeners: { (boolean) -> () } = {}

function Widgets.setReducedMotion(on: boolean)
	local value = on == true
	if value == reducedMotion then
		return
	end
	reducedMotion = value
	for _, fn in table.clone(motionListeners) do
		task.spawn(fn, value)
	end
end

-- Looping effects (badge bob, pulses) listen so they stop or start when the setting changes.
function Widgets.onReducedMotionChanged(fn: (boolean) -> ()): () -> ()
	table.insert(motionListeners, fn)
	return function()
		local i = table.find(motionListeners, fn)
		if i then
			table.remove(motionListeners, i)
		end
	end
end

-- Runs `fn` whenever the color-blind preset changes, until `root` is destroyed. Components use it
-- to repaint their green/blue variants without leaking a listener.
function Widgets.onRepaint(root: Instance, fn: () -> ()): () -> ()
	local stop = Theme.onColorsChanged(fn)
	local conn = root.Destroying:Connect(stop)
	return function()
		stop()
		conn:Disconnect()
	end
end

function Widgets.isReducedMotion(): boolean
	return reducedMotion
end

-- Keeps `label` at `maxPx` when the text fits and shrinks it (never clips) when a longer line
-- does not (a translation of the English base text can run longer). Safe to call again.
function Widgets.fit(label: TextLabel, maxPx: number?)
	local cap = math.floor(maxPx or label.TextSize)
	local constraint = label:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint == nil then
		local made = Instance.new("UITextSizeConstraint")
		made.Parent = label
		constraint = made
	end
	assert(constraint, "unreachable")
	constraint.MaxTextSize = cap
	-- Never below the phone / TV text floor (05 §7, UI_STYLE §1.7): what still does not fit at the
	-- floor is truncated, not shrunk further.
	constraint.MinTextSize = math.min(cap, math.max(Theme.textSize(0), math.floor(cap * FIT_MIN_RATIO)))
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextScaled = true
end

function Widgets.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(radius or Theme.ButtonCorner, 0)
	c.Parent = parent
	return c
end

-- Fixed pixel corner (the Arcade kit is boxy: windows 10, cards 8, buttons 10).
function Widgets.cornerPx(parent: Instance, px: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, px)
	c.Parent = parent
	return c
end

function Widgets.stroke(parent: Instance, thickness: number?, color: Color3?, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Thickness = thickness or Theme.StrokePx
	s.Color = color or Theme.Ink
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = parent
	return s
end

-- The thick Arcade Ink outline (UI_STYLE §1.1): 4 px on panels and cards, 3 px on small parts.
function Widgets.outline(parent: Instance, small: boolean?): UIStroke
	return Widgets.stroke(parent, if small then ARCADE.outlineSmallPx else ARCADE.outlinePx, Theme.Arcade.Ink)
end

-- Top-to-bottom shading (Theme.ShadeTop -> ShadeBottom). Safe inside layouts (not a GuiObject).
-- It multiplies BackgroundColor3, so a later color change keeps the shading.
function Widgets.shade(parent: Instance, bottom: Color3?): UIGradient
	local g = Instance.new("UIGradient")
	g.Name = "Shade"
	g.Color = ColorSequence.new(Theme.ShadeTop, bottom or Theme.ShadeBottom)
	g.Rotation = 90
	g.Parent = parent
	return g
end

-- Exact vertical gradient (pair.top -> pair.bottom): the surface turns white and the gradient
-- carries the color. Returns the UIGradient so a repaint only swaps its Color.
function Widgets.fill(surface: GuiObject, pair: Theme.Pair): UIGradient
	surface.BackgroundColor3 = WHITE
	surface.BackgroundTransparency = 0
	local g = surface:FindFirstChild("Shade")
	local gradient: UIGradient
	if g and g:IsA("UIGradient") then
		gradient = g
	else
		gradient = Instance.new("UIGradient")
		gradient.Name = "Shade"
		gradient.Rotation = 90
		gradient.Parent = surface
	end
	gradient.Color = Theme.sequence(pair)
	return gradient
end

-- Crisp 45° diagonal stripes (UI_STYLE §1.2) as an overlay under `parent`'s content. The overlay is
-- a clipping frame holding a centered square (so the 45° gradient is never skewed by a wide frame)
-- whose UIGradient switches transparency in hard steps (two keypoints per edge), not a soft wave.
-- The stripe count follows the element's size so small and mid-size parts get about the same
-- pitch; a NumberSequence holds at most 20 keypoints, so very large windows get at most
-- STRIPE_MAX_PERIODS wider bands. ZIndex 0 keeps it under siblings at ZIndex 1+.
local STRIPE_MAX_PERIODS = 4 -- 2 + 2 × (2 × 4 − 1) = 16 keypoints
local STRIPE_EDGE = 0.002
local stripeCache: { [string]: NumberSequence } = {}
local function stripeSequence(transparency: number, periods: number): NumberSequence
	local key = string.format("%.3f:%d", transparency, periods)
	local cached = stripeCache[key]
	if cached then
		return cached
	end
	local steps = periods * 2
	local points = { NumberSequenceKeypoint.new(0, transparency) }
	for i = 1, steps - 1 do
		local t = i / steps
		local before = if i % 2 == 1 then transparency else 1
		local after = if i % 2 == 1 then 1 else transparency
		table.insert(points, NumberSequenceKeypoint.new(t - STRIPE_EDGE, before))
		table.insert(points, NumberSequenceKeypoint.new(t, after))
	end
	table.insert(points, NumberSequenceKeypoint.new(1, if steps % 2 == 1 then transparency else 1))
	local seq = NumberSequence.new(points)
	stripeCache[key] = seq
	return seq
end

function Widgets.stripes(parent: GuiObject, transparency: number?, cornerPx: number?): Frame
	local overlay = Widgets.frame(parent, "Stripes", UDim2.fromScale(1, 1))
	overlay.ZIndex = 0
	overlay.Active = false
	overlay.ClipsDescendants = true
	local parentCorner = parent:FindFirstChildOfClass("UICorner")
	if cornerPx then
		Widgets.cornerPx(overlay, cornerPx)
	elseif parentCorner then
		Widgets.corner(overlay, 0).CornerRadius = parentCorner.CornerRadius
	end
	-- A square of the larger side × √2, so the diagonal bands reach every corner of the frame.
	local square = Widgets.frame(overlay, "Square", UDim2.fromScale(1.42, 1.42), nil, Theme.Arcade.Stripe)
	square.BackgroundTransparency = 0
	square.AnchorPoint = Vector2.new(0.5, 0.5)
	square.Position = UDim2.fromScale(0.5, 0.5)
	square.ZIndex = 0
	square.Active = false
	local g = Instance.new("UIGradient")
	g.Rotation = 45
	g.Parent = square
	local alpha = transparency or ARCADE.stripeTransparency
	local function fit()
		local size = overlay.AbsoluteSize
		local wide = size.X >= size.Y
		square.SizeConstraint = if wide then Enum.SizeConstraint.RelativeXX else Enum.SizeConstraint.RelativeYY
		-- Pitch in pixels follows the UI scale; the square's side decides how many periods fit.
		local side = math.max(size.X, size.Y) * 1.42
		local pitch = ARCADE.stripePitchPx * Scale.get()
		local periods = math.clamp(math.floor(side / math.max(1, pitch) + 0.5), 1, STRIPE_MAX_PERIODS)
		g.Transparency = stripeSequence(alpha, periods)
	end
	fit()
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	return overlay
end

-- Glossy highlight across the top half of a button face (the shine on arcade buttons).
function Widgets.gloss(parent: GuiObject, radius: number, zIndex: number): Frame
	local gloss = Widgets.frame(parent, "Gloss", UDim2.new(1, -8, 0.45, 0), UDim2.fromOffset(4, 3), WHITE)
	gloss.BackgroundTransparency = ARCADE.glossTransparency
	gloss.ZIndex = zIndex
	if radius <= 1 then
		Widgets.corner(gloss, radius)
	else
		Widgets.cornerPx(gloss, math.max(2, radius - 3))
	end
	local fade = Instance.new("UIGradient")
	fade.Rotation = 90
	fade.Transparency = NumberSequence.new(0, 0.7)
	fade.Parent = gloss
	return gloss
end

function Widgets.padding(parent: Instance, px: number)
	local p = Instance.new("UIPadding")
	local u = UDim.new(0, px)
	p.PaddingLeft, p.PaddingRight, p.PaddingTop, p.PaddingBottom = u, u, u, u
	p.Parent = parent
end

function Widgets.frame(parent: Instance?, name: string, size: UDim2, position: UDim2?, color: Color3?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = size
	f.Position = position or UDim2.new()
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.Parent = parent
	return f
end

-- Slate panel (menus, prompt chips, toasts): slate gradient, soft stripes, 4 px Ink outline and
-- the 10 px window corner. Callers may recolor BackgroundColor3; the shade multiplies it.
local SLATE_RATIO = Color3.new(
	Theme.Arcade.SlateBottom.R / math.max(Theme.Arcade.SlateTop.R, 0.01),
	Theme.Arcade.SlateBottom.G / math.max(Theme.Arcade.SlateTop.G, 0.01),
	Theme.Arcade.SlateBottom.B / math.max(Theme.Arcade.SlateTop.B, 0.01)
)

function Widgets.panel(parent: Instance?, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Panel)
	f.BackgroundTransparency = Theme.PanelTransparency
	Widgets.cornerPx(f, ARCADE.corner.window)
	Widgets.outline(f)
	Widgets.shade(f, SLATE_RATIO)
	Widgets.stripes(f)
	return f
end

-- Window look for a big panel (menus, the Bag): a blue striped title banner with an Ink line
-- under it and a faint inner light edge. Header and bevel sit at ZIndex 1/3: put header content
-- at ZIndex 2+. Corners are capped at the Arcade window corner (boxy, never pill-shaped).
function Widgets.windowChrome(panel: Frame, headerPx: number, cornerPx: number): Frame
	local radius = math.min(cornerPx, ARCADE.corner.window)
	local panelCorner = panel:FindFirstChildOfClass("UICorner")
	if panelCorner then
		panelCorner.CornerRadius = UDim.new(0, radius)
	end
	local blue = Theme.variant("blue")
	local header = Widgets.frame(panel, "Header", UDim2.new(1, 0, 0, headerPx), nil, WHITE)
	Widgets.cornerPx(header, radius)
	local headerGradient = Widgets.fill(header, blue)
	-- Squares off the banner's bottom corners where it meets the body (under the stripes).
	local fill = Widgets.frame(header, "Fill", UDim2.new(1, 0, 0, radius), UDim2.new(0, 0, 1, -radius), blue.bottom)
	fill.ZIndex = 0
	local stripes = Widgets.stripes(header, ARCADE.stripeTransparencyBright)
	stripes.ZIndex = 1
	Widgets.onRepaint(header, function()
		local pair = Theme.variant("blue")
		headerGradient.Color = Theme.sequence(pair)
		fill.BackgroundColor3 = pair.bottom
	end)
	local line = Widgets.frame(
		panel,
		"HeaderLine",
		UDim2.new(1, 0, 0, ARCADE.outlinePx),
		UDim2.fromOffset(0, headerPx),
		Theme.Ink
	)
	line.ZIndex = 2
	local bevel = Widgets.frame(panel, "Bevel", UDim2.new(1, -6, 1, -6), UDim2.fromOffset(3, 3))
	Widgets.cornerPx(bevel, math.max(2, radius - 3))
	Widgets.stroke(bevel, 2, WHITE, 0.88)
	bevel.ZIndex = 3
	return header
end

-- Text with an Ink outline so it reads on any background. `title` (default) picks Montserrat
-- Black; `title == false` picks Montserrat Bold for body text and small captions.
function Widgets.label(
	parent: Instance?,
	name: string,
	text: string,
	textPx: number,
	size: UDim2,
	position: UDim2?,
	title: boolean?
): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.Text = text
	l.Size = size
	l.Position = position or UDim2.new()
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.FontFace = if title == false then Theme.BodyFont else Theme.TitleFont
	l.TextSize = Theme.textSize(textPx)
	l.TextColor3 = Theme.Text
	l.TextWrapped = true
	l.RichText = false
	local s = Instance.new("UIStroke")
	-- UI_STYLE §3: titles stroke at 9% of the size (min 2 px), body text at 1.75 px.
	s.Thickness = Theme.strokeFor(textPx, title ~= false)
	s.Color = Theme.Ink
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.Parent = l
	l.Parent = parent
	return l
end

-- ScreenGui + scaled canvas. ResetOnSpawn off and safe-area insets per ARCHITECTURE §6.
function Widgets.screenGui(name: string, displayOrder: number): (ScreenGui, Frame, () -> ())
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.DisplayOrder = displayOrder
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	-- CoreUISafeInsets keeps the HUD clear of Roblox's own top-bar buttons (menu, chat) as well as
	-- notches; with DeviceSafeInsets they covered the Health bar (playtest 2026-12-01).
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	local canvas = Widgets.frame(gui, "Canvas", UDim2.fromScale(1, 1))
	local stopScale = Scale.attach(canvas)
	local player = Players.LocalPlayer
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui, canvas, stopScale
end

-- An arcade button: a glossy face over a darker lip it drops into when pressed, Ink outline, a
-- slight grow on PC hover (UI_STYLE §1.3). Every button is boxy (4 px corner, UI_STYLE §2 v2):
-- `round` is kept for old callers and now means a square tile (the HUD action buttons). `color`
-- tints the face (setColor keeps working); setVariant paints an exact Arcade variant gradient
-- instead. ArcadeButton.new adds price rows and badges on top; ActionButton.new adds cooldowns.
function Widgets.toyButton(
	parent: Instance?,
	name: string,
	size: UDim2,
	position: UDim2?,
	color: Color3,
	text: string,
	textPx: number,
	round: boolean?
): ToyButton
	local _ = round -- v2: square tiles only
	local radius: number = ARCADE.corner.button
	local function rounded(target: Instance)
		Widgets.cornerPx(target, ARCADE.corner.button)
	end
	local button = Instance.new("TextButton")
	button.Name = name
	button.Size = size
	button.Position = position or UDim2.new()
	button.BackgroundTransparency = 1
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.Selectable = true

	local base = Widgets.frame(button, "Base", UDim2.new(1, 0, 1, -Theme.BasePx), UDim2.fromOffset(0, Theme.BasePx))
	base.BackgroundTransparency = 0
	base.BackgroundColor3 = Theme.darken(color, 0.45)
	rounded(base)
	Widgets.stroke(base)

	local face = Widgets.frame(button, "Face", UDim2.new(1, 0, 1, -Theme.BasePx), UDim2.new(), color)
	face.ZIndex = 2
	rounded(face)
	local stroke = Widgets.stroke(face)
	local gradient = Widgets.shade(face)
	Widgets.gloss(face, radius, 2)
	local bounce = Instance.new("UIScale")
	bounce.Parent = face

	local label = Widgets.label(face, "Label", text, textPx, UDim2.fromScale(1, 1), nil, true)
	label.ZIndex = 3
	-- Buttons have a fixed size, so a long label shrinks instead of spilling out.
	Widgets.fit(label, label.TextSize)
	local inset = Instance.new("UIPadding")
	inset.PaddingLeft, inset.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
	inset.Parent = label

	local pressed = false
	local flatOutline: number? = nil
	local function setPressed(on: boolean)
		if on == pressed then
			return
		end
		pressed = on
		if flatOutline then
			-- Flat buttons have no lip to drop into: a quick squeeze instead.
			local target = if on and not reducedMotion then 0.92 else 1
			TweenService:Create(bounce, QUICK, { Scale = target }):Play()
			return
		end
		local y = if on then Theme.PressDropPx else 0
		TweenService:Create(face, QUICK, { Position = UDim2.fromOffset(0, y) }):Play()
		if not on and not reducedMotion then
			bounce.Scale = 1 + Theme.PressBounce
			TweenService:Create(bounce, TweenInfo.new(Theme.PressBounce, Enum.EasingStyle.Back), { Scale = 1 }):Play()
		end
	end

	button.MouseButton1Down:Connect(function()
		setPressed(true)
	end)
	button.MouseButton1Up:Connect(function()
		setPressed(false)
	end)
	-- PC hover: the button grows a little, so it feels alive under the mouse.
	button.MouseEnter:Connect(function()
		if not pressed and not reducedMotion then
			TweenService:Create(bounce, QUICK, { Scale = ARCADE.hoverGrow }):Play()
		end
	end)
	button.MouseLeave:Connect(function()
		setPressed(false)
		TweenService:Create(bounce, QUICK, { Scale = 1 }):Play()
	end)
	button.SelectionGained:Connect(function()
		stroke.Color = Theme.Cyan
		stroke.Thickness = 4
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Ink
		stroke.Thickness = flatOutline or Theme.StrokePx
	end)

	local variantName: string? = nil
	local function paintVariant()
		local name = variantName
		if name == nil then
			return
		end
		local pair = Theme.variant(name)
		face.BackgroundColor3 = WHITE
		gradient.Color = Theme.sequence(pair)
		base.BackgroundColor3 = Theme.darken(pair.bottom, 0.35)
	end
	local stopRepaint: (() -> ())? = nil

	button.Parent = parent
	return {
		button = button,
		face = face,
		base = base,
		label = label,
		stroke = stroke,
		gradient = gradient,
		setColor = function(c: Color3)
			variantName = nil
			face.BackgroundColor3 = c
			gradient.Color = ColorSequence.new(Theme.ShadeTop, Theme.ShadeBottom)
			base.BackgroundColor3 = Theme.darken(c, 0.45)
		end,
		setText = function(t: string)
			label.Text = t
		end,
		setPressed = setPressed,
		setFlat = function(outlinePx: number)
			flatOutline = outlinePx
			base.Visible = false
			face.Size = UDim2.fromScale(1, 1)
			face.Position = UDim2.new()
			local corner = face:FindFirstChildOfClass("UICorner")
			if corner then
				corner.CornerRadius = UDim.new(0, 0)
			end
			stroke.Thickness = outlinePx
		end,
		setVariant = function(v: string)
			variantName = v
			if stopRepaint == nil then
				stopRepaint = Widgets.onRepaint(button, paintVariant)
			end
			paintVariant()
		end,
	}
end

export type Bar = {
	frame: Frame,
	fill: Frame,
	trail: Frame,
	text: TextLabel,
	set: (fraction: number, text: string?) -> (),
}

-- Chunky bar (Health, XP, timers): dark trough, Ink outline, glossy striped fill and a white
-- "trail" that catches up (shows chunks of damage). Text is a stroked FredokaOne number.
function Widgets.bar(parent: Instance?, name: string, size: UDim2, position: UDim2?, color: Color3, textPx: number): Bar
	local frame = Widgets.frame(parent, name, size, position, Theme.Arcade.Trough)
	frame.BackgroundTransparency = 0
	Widgets.cornerPx(frame, ARCADE.corner.card)
	Widgets.outline(frame, true)
	local trail = Widgets.frame(frame, "Trail", UDim2.fromScale(1, 1), nil, Theme.White)
	Widgets.cornerPx(trail, ARCADE.corner.card)
	local fill = Widgets.frame(frame, "Fill", UDim2.fromScale(1, 1), nil, color)
	Widgets.cornerPx(fill, ARCADE.corner.card)
	Widgets.shade(fill)
	Widgets.stripes(fill, ARCADE.stripeTransparencyBright)
	local shine = Widgets.frame(fill, "Shine", UDim2.new(1, -6, 0.35, 0), UDim2.fromOffset(3, 2), WHITE)
	shine.BackgroundTransparency = 0.75
	Widgets.cornerPx(shine, 4)
	local text = Widgets.label(frame, "Text", "", textPx, UDim2.fromScale(1, 1), nil, true)
	text.ZIndex = 3
	local lastFraction = 1
	local function set(fraction: number, t: string?)
		local f = math.clamp(fraction, 0, 1)
		fill.Size = UDim2.fromScale(f, 1)
		fill.Visible = f > 0.001
		if f < lastFraction and not reducedMotion then
			TweenService
				:Create(trail, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.15), {
					Size = UDim2.fromScale(f, 1),
				})
				:Play()
		else
			trail.Size = UDim2.fromScale(f, 1)
		end
		trail.Visible = true
		lastFraction = f
		if t then
			text.Text = t
		end
	end
	return { frame = frame, fill = fill, trail = trail, text = text, set = set }
end

-- Rarity shape marker (plain / dot / dots / star) in the top-left corner of `parent`.
function Widgets.rarityMarker(parent: Instance, rarity: number, px: number): TextLabel
	local marker =
		Widgets.label(parent, "Marker", Theme.RarityMarkerText[rarity] or "", px, UDim2.fromOffset(px * 2, px))
	marker.TextXAlignment = Enum.TextXAlignment.Left
	marker.TextColor3 = Theme.rarityColor(rarity)
	marker.Position = UDim2.fromOffset(4, 2)
	marker.ZIndex = 4
	return marker
end

-- Number that counts up over `seconds` (05 §8). Returns a cancel function.
function Widgets.countUp(
	label: TextLabel,
	from: number,
	to: number,
	seconds: number,
	format: (number) -> string
): () -> ()
	local cancelled = false
	task.spawn(function()
		local t0 = os.clock()
		while not cancelled do
			local a = math.clamp((os.clock() - t0) / seconds, 0, 1)
			label.Text = format(math.floor(from + (to - from) * a + 0.5))
			if a >= 1 then
				break
			end
			task.wait()
		end
	end)
	return function()
		cancelled = true
	end
end

-- Short scale "pop" used for wiggles, level-ups and toasts.
function Widgets.pop(target: GuiObject, amount: number?)
	if reducedMotion then
		return
	end
	local s = target:FindFirstChild("PopScale")
	local uiScale: UIScale
	if s and s:IsA("UIScale") then
		uiScale = s
	else
		uiScale = Instance.new("UIScale")
		uiScale.Name = "PopScale"
		uiScale.Parent = target
	end
	uiScale.Scale = 1 + (amount or 0.2)
	TweenService:Create(uiScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		:Play()
end

-- Left-right wiggle (Bag icon on pickup).
function Widgets.wiggle(target: GuiObject)
	if reducedMotion then
		return
	end
	task.spawn(function()
		for _, r in { -12, 10, -6, 4, 0 } do
			TweenService:Create(target, TweenInfo.new(0.06), { Rotation = r }):Play()
			task.wait(0.06)
		end
	end)
end

function Widgets.tween(target: Instance, seconds: number, props: { [string]: any }, style: Enum.EasingStyle?): Tween
	local t = TweenService:Create(
		target,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		props
	)
	t:Play()
	return t
end

-- Turns off a label's Ink outline (dark text on parchment reads better without it).
function Widgets.noStroke(l: TextLabel)
	local st = l:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
end

-- Pulsing cyan outline that says "press this" (Simple Mode, 05 §3.1 step 3). Returns a stop fn
-- that restores the original outline; calling it twice is harmless.
function Widgets.glow(target: GuiObject, color: Color3?): () -> ()
	-- Roblox draws one Border UIStroke per GuiObject, so the glow takes over the kit's Ink outline
	-- when the target has one (restored on stop) and only adds its own ring when it has none.
	local ring: UIStroke? = nil
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			ring = child
			break
		end
	end
	local owned = ring == nil
	if ring == nil then
		local made = Instance.new("UIStroke")
		made.Name = "Glow"
		made.Thickness = 5
		made.Transparency = 0
		made.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		made.LineJoinMode = Enum.LineJoinMode.Round
		made.Parent = target
		ring = made
	end
	assert(ring, "unreachable")
	local stroke: UIStroke = ring
	local saved = { color = stroke.Color, thickness = stroke.Thickness, transparency = stroke.Transparency }
	local glowColor = color or Theme.Cyan
	local base = math.max(5, saved.thickness)
	stroke.Color = glowColor
	stroke.Thickness = base
	stroke.Transparency = 0
	-- Selection handlers (gamepad focus) repaint the outline; keep the glow color while it runs.
	local colorConn = stroke:GetPropertyChangedSignal("Color"):Connect(function()
		if stroke.Color ~= glowColor then
			stroke.Color = glowColor
		end
	end)
	local tween = TweenService:Create(
		stroke,
		TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Thickness = base + 4, Transparency = 0.6 }
	)
	-- Reduced motion keeps a steady ring: still says "press this", without pulsing.
	local function applyMotion(reduced: boolean)
		if reduced then
			tween:Cancel()
			stroke.Thickness = base
			stroke.Transparency = 0
		else
			tween:Play()
		end
	end
	applyMotion(reducedMotion)
	local stopMotion = Widgets.onReducedMotionChanged(applyMotion)
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		stopMotion()
		colorConn:Disconnect()
		tween:Cancel()
		if owned then
			stroke:Destroy()
		elseif stroke.Parent ~= nil then
			stroke.Color = saved.color
			stroke.Thickness = saved.thickness
			stroke.Transparency = saved.transparency
		end
	end
	target.Destroying:Once(stop)
	return stop
end

-- Key/button glyph chip ("Q", "Space", "RT"): a small dark Arcade chip with stroked white text.
function Widgets.keyChip(parent: Instance?, name: string, text: string, textPx: number): (Frame, TextLabel)
	local width = math.max(textPx + 12, #text * textPx * 0.6 + 16)
	local chip = Widgets.frame(parent, name, UDim2.fromOffset(width, textPx + 12), nil, Theme.Arcade.Trough)
	Widgets.cornerPx(chip, ARCADE.corner.chip)
	Widgets.stroke(chip, 2)
	local l = Widgets.label(chip, "Glyph", text, textPx, UDim2.fromScale(1, 1), nil, true)
	l.TextColor3 = Theme.Text
	return chip, l
end

-- Cooldown overlay (UI_STYLE §4 ActionButton): a dark layer over the whole face that drains from
-- the top down as the cooldown runs out, with a thin light edge on its top. Boxy like the button
-- (it copies the parent's corner). The name and API stay from the old radial sweep.
export type Sweep = {
	frame: Frame,
	set: (fraction: number) -> (), -- 0 = hidden, 1 = the whole face darkened
}

function Widgets.sweep(parent: Instance, color: Color3, transparency: number): Sweep
	local frame = Widgets.frame(parent, "Sweep", UDim2.fromScale(1, 1))
	frame.ZIndex = 5
	frame.ClipsDescendants = true
	local fill = Widgets.frame(frame, "Drain", UDim2.fromScale(1, 1), UDim2.fromScale(0, 1), color)
	fill.AnchorPoint = Vector2.new(0, 1)
	fill.BackgroundTransparency = transparency
	fill.ZIndex = 5
	local parentCorner = parent:FindFirstChildOfClass("UICorner")
	if parentCorner then
		Widgets.corner(fill, 0).CornerRadius = parentCorner.CornerRadius
	else
		Widgets.cornerPx(fill, ARCADE.corner.button)
	end
	local edge = Widgets.frame(fill, "Edge", UDim2.new(1, 0, 0, 2), nil, WHITE)
	edge.BackgroundTransparency = 0.55
	edge.ZIndex = 6
	-- Called every frame by the HUD: quantized to 1/200 and skipped while unchanged, so an idle or
	-- slowly draining button writes (and allocates) nothing (UI_KIT §11b).
	local last = -1
	local function set(fraction: number)
		local f = math.floor(math.clamp(fraction, 0, 1) * 200 + 0.5) / 200
		if f == last then
			return
		end
		last = f
		frame.Visible = f > 0
		fill.Size = UDim2.fromScale(1, f)
		edge.Visible = f < 0.995
	end
	set(0)
	return { frame = frame, set = set }
end

-- A coin drawn in code (UI_STYLE §4: coins stay round): gold gradient disc, Ink rim, an inner
-- embossed ring and a shine. Used by Widgets.icon for "gold" / "coin" until AssetIds.Icons.gold
-- holds an illustrated coin. A UIAspectRatioConstraint keeps it round in any `size`.
function Widgets.coin(parent: Instance?, name: string, size: UDim2): Frame
	local cfg = ARCADE.coin
	local root = Widgets.frame(parent, name, size, nil, WHITE)
	root.BackgroundTransparency = 0
	Widgets.corner(root, 0.5)
	Widgets.stroke(root, cfg.rimPx, Theme.Arcade.Ink)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(Theme.Arcade.CoinTop, Theme.Arcade.CoinBottom)
	g.Rotation = 60
	g.Parent = root
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = root
	local r = cfg.innerRatio
	local inner = Widgets.frame(root, "Inner", UDim2.fromScale(r, r), UDim2.fromScale(0.5, 0.5), WHITE)
	inner.AnchorPoint = Vector2.new(0.5, 0.5)
	inner.BackgroundTransparency = 0
	Widgets.corner(inner, 0.5)
	local ig = Instance.new("UIGradient")
	ig.Color = ColorSequence.new(Theme.Arcade.CoinBottom, Theme.Arcade.CoinTop)
	ig.Rotation = 60
	ig.Parent = inner
	local ring = Instance.new("UIStroke")
	ring.Thickness = 2
	ring.Color = Theme.Arcade.CoinRim
	ring.Transparency = 0.2
	ring.Parent = inner
	local shine = Widgets.frame(root, "Shine", UDim2.fromScale(0.28, 0.16), UDim2.fromScale(0.2, 0.16), WHITE)
	shine.BackgroundTransparency = 0.35
	shine.Rotation = -35
	Widgets.corner(shine, 0.5)
	return root
end

-- A dark inset panel (UI_STYLE §6 Bag: the item grid's well, the blue-slate gear panel). `tone`
-- "blue" gives the blue-slate gradient; default is the near-black Inset. Ink outline, 4 px corner.
function Widgets.inset(parent: Instance?, name: string, size: UDim2, position: UDim2?, tone: string?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Arcade.Inset)
	f.BackgroundTransparency = 0
	Widgets.cornerPx(f, ARCADE.corner.card)
	Widgets.outline(f, true)
	if tone == "blue" then
		Widgets.fill(f, { top = Theme.Arcade.InsetBlueTop, bottom = Theme.Arcade.InsetBlueBottom })
		Widgets.stripes(f)
	end
	-- A faint light edge just inside the outline (the inset look of the references).
	local edge = Widgets.frame(f, "Edge", UDim2.new(1, -4, 1, -4), UDim2.fromOffset(2, 2))
	Widgets.cornerPx(edge, math.max(1, ARCADE.corner.card - 2))
	Widgets.stroke(edge, 1.5, WHITE, 0.9)
	edge.ZIndex = 0
	return f
end

export type IconView = {
	root: Frame, -- sized by the caller; holds the image and the emoji fallback
	image: ImageLabel,
	text: TextLabel,
	set: (icon: string) -> (),
}

-- An icon slot (UI_STYLE §4): `icon` is a Glyphs key ("gold", "bag", ...) or a literal emoji/text.
-- When Assets/AssetIds.Icons has an id for the key, the image shows; otherwise the emoji does.
function Widgets.icon(
	parent: Instance?,
	name: string,
	icon: string,
	px: number,
	size: UDim2?,
	position: UDim2?
): IconView
	local root = Widgets.frame(parent, name, size or UDim2.fromOffset(px, px), position)
	local image = Instance.new("ImageLabel")
	image.Name = "Image"
	image.BackgroundTransparency = 1
	image.Size = UDim2.fromScale(1, 1)
	image.ScaleType = Enum.ScaleType.Fit
	image.Parent = root
	local text = Widgets.label(root, "Emoji", "", px, UDim2.fromScale(1, 1), nil, true)
	text.TextWrapped = false
	Widgets.fit(text, px)
	-- An emoji icon is a picture, not words: it may shrink below the text floor and never truncates.
	local iconFit = text:FindFirstChildOfClass("UITextSizeConstraint")
	if iconFit then
		iconFit.MinTextSize = math.max(1, math.floor(px * FIT_MIN_RATIO))
	end
	text.TextTruncate = Enum.TextTruncate.None
	-- "gold" / "coin" without an uploaded image draw the code-built coin instead of the emoji.
	local coin: Frame? = nil
	local function set(key: string)
		local content, emoji = Glyphs.resolve(key)
		local drawCoin = content == nil and (key == "gold" or key == "coin")
		image.Image = content or ""
		image.Visible = content ~= nil
		text.Text = if content or drawCoin then "" else emoji
		text.Visible = content == nil and not drawCoin
		if drawCoin and coin == nil then
			local made = Widgets.coin(root, "Coin", UDim2.fromScale(0.86, 0.86))
			made.AnchorPoint = Vector2.new(0.5, 0.5)
			made.Position = UDim2.fromScale(0.5, 0.5)
			coin = made
		end
		local c = coin
		if c then
			c.Visible = drawCoin
			c.ZIndex = text.ZIndex
		end
	end
	set(icon)
	return { root = root, image = image, text = text, set = set }
end

-- AssetIds lookup used by Widgets.icon (exposed for screens that build their own ImageLabels).
function Widgets.iconContent(key: string): string?
	local id = (AssetIds.Icons :: any)[key]
	return AssetIds.content(if type(id) == "number" then id else nil)
end

-- Short numbers (UI_STYLE §3): 950, 1.2K, 3.4M (never rounds up).
function Widgets.formatShort(n: number): string
	return Damage.formatShort(n)
end

-- 1768 -> "1,768" (progress text such as "1,768/2,500").
function Widgets.formatGrouped(n: number): string
	local whole = tostring(math.floor(math.abs(n)))
	local grouped = string.reverse((string.gsub(string.reverse(whole), "(%d%d%d)", "%1,")))
	grouped = string.gsub(grouped, "^,", "")
	return if n < 0 then "-" .. grouped else grouped
end

-- Short in-run clock (UI_STYLE §3): "07:05" (party countdown, Prism Climb floor). There are no
-- long countdowns in Shardfall (GDD "no timers, no push"), so there is no hour form.
function Widgets.formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%02d:%02d", s // 60, s % 60)
end

-- Escapes text for RichText labels.
function Widgets.escape(text: string): string
	local out = string.gsub(text, "&", "&amp;")
	out = string.gsub(out, "<", "&lt;")
	out = string.gsub(out, ">", "&gt;")
	return out
end

-- "Gold <gold>12,500</gold>": a RichText line with the value in GoldText (banner status lines).
function Widgets.goldRich(prefix: string, value: string?): string
	if value == nil or value == "" then
		return Widgets.escape(prefix)
	end
	local c = Theme.Arcade.GoldText
	local hex = string.format(
		"#%02X%02X%02X",
		math.floor(c.R * 255 + 0.5),
		math.floor(c.G * 255 + 0.5),
		math.floor(c.B * 255 + 0.5)
	)
	local spacer = if prefix == "" then "" else " "
	return string.format('%s%s<font color="%s">%s</font>', Widgets.escape(prefix), spacer, hex, Widgets.escape(value))
end

return Widgets
