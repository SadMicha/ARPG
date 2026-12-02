--!strict
-- Small builders for the "Chunky Arcade" UI (docs/tech/UI_STYLE.md, docs/tech/UI_KIT.md): Ink
-- outlines on everything, fine 45° stripes, square buttons (one vertical gradient inside one Ink
-- outline with a painted darker bottom band: no offset lip, outer shadow or gloss), chunky bars and stroked Montserrat ExtraBold text
-- (UI_STYLE v3: square corners, nothing round except badges, coins, the level disc and tiny dots).
-- All UI is built in code (no image assets); icons are emoji or Glyphs until Assets/AssetIds.Icons
-- get real ids. The bigger components (ArcadeButton,
-- RewardCard, IconTile, Tabs, ...) live in their own files next to this one and build on these.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)
local AssetIds = require(Shared.Assets.AssetIds)
local Damage = require(Shared.Logic.Damage)

local Theme = require(script.Parent.Theme)
local Scale = require(script.Parent.Scale)
local Glyphs = require(script.Parent.Glyphs)

local ARCADE = UI.Arcade

local Widgets = {}

export type ToyButton = {
	button: TextButton, -- the hit area (transparent); connect Activated / InputBegan to it
	face: Frame, -- the gradient face (fills the whole button; the bottom band is painted inside)
	base: Frame, -- v3: an invisible no-op kept for old callers (there is no lip any more)
	label: TextLabel,
	stroke: UIStroke,
	setColor: (Color3) -> (),
	setText: (string) -> (),
	setPressed: (boolean) -> (),
	gradient: UIGradient, -- the face's vertical gradient (tint mode or an exact variant)
	setVariant: (variant: string) -> (), -- paint with a Theme.variant pair (green/yellow/grey/red/blue)
	-- Sets the Ink outline width (the window banner's built-in X uses the window outline).
	-- The name stays for old callers.
	setFlat: (outlinePx: number) -> (),
	band: Band, -- the bottom band painted inside the face (v3.2)
}

-- The bottom band (UI_STYLE §1.3 v3.2): a darker band of the face's hue along its bottom and a thin
-- lighter line on the band's top edge, both painted inside the face (no stroke, no outer shadow).
export type Band = {
	frame: Frame, -- the darker band
	line: Frame, -- the 2 px lighter line between the face and the band
	paint: (colors: Theme.Band) -> (),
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

-- Round corners are only for the few round parts (UI_STYLE §2 v3): the "!" badge, coins, the level
-- disc and tiny status dots (radius 0.5). Everything else is square and gets no UICorner.
function Widgets.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(radius or Theme.ButtonCorner, 0)
	c.Parent = parent
	return c
end

-- Fixed pixel corner. Not used by the kit since v3 (square corners); kept for old callers.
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
	-- Round joins give the outline the slightly soft outer corners of the references (owner
	-- review v3.3); the shapes inside stay square.
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = parent
	return s
end

-- The Arcade Ink outline (UI_STYLE §1.1): UI.Arcade.outlinePx (3) on panels and cards, outlineSmallPx (2.5) on small parts.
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

-- Thin, dense 45° diagonal stripes (UI_STYLE §1.2 v3) as an overlay under `parent`'s content. One
-- UIGradient holds at most 20 keypoints (4 hard-edged stripes), so the overlay is a clipping frame
-- holding a grid of square tiles, each with a 45° gradient of STRIPE_PERIODS stripes. An even
-- stripe count makes the bands run on seamlessly from one tile to the next (a step of one tile
-- moves the gradient by exactly two periods). The grid is sized from the overlay's AbsoluteSize,
-- rebuilt only when that changes (never per frame), and its tiles are pooled: a resize reuses and
-- hides tiles instead of making new ones. ZIndex 0 keeps it under siblings at ZIndex 1+.
local STRIPE_PERIODS = 4 -- 4 × 4 = 16 keypoints per tile
local STRIPE_EDGE = 0.002
local SQRT2 = math.sqrt(2)
local stripeCache: { [string]: NumberSequence } = {}
local function stripeSequence(transparency: number, periods: number, duty: number): NumberSequence
	local key = string.format("%.3f:%d:%.3f", transparency, periods, duty)
	local cached = stripeCache[key]
	if cached then
		return cached
	end
	-- Each period: a stripe line (`duty` of the period), then a clear gap.
	local points = { NumberSequenceKeypoint.new(0, transparency) }
	for p = 0, periods - 1 do
		local start = p / periods
		local lineEnd = start + duty / periods
		if p > 0 then
			table.insert(points, NumberSequenceKeypoint.new(start - STRIPE_EDGE, 1))
			table.insert(points, NumberSequenceKeypoint.new(start, transparency))
		end
		table.insert(points, NumberSequenceKeypoint.new(lineEnd, transparency))
		table.insert(points, NumberSequenceKeypoint.new(lineEnd + STRIPE_EDGE, 1))
	end
	table.insert(points, NumberSequenceKeypoint.new(1, 1))
	local seq = NumberSequence.new(points)
	stripeCache[key] = seq
	return seq
end

-- Per-element stripe shape (UI_STYLE §1.13): `pitchPx` across the stripes (UI scale 1) and `duty`,
-- the share of each pitch that is the line. Default: the banners' thin lines
-- (UI.Arcade.stripePitchPx / stripeDuty); cards and rows pass Widgets.SoftStripes (wide soft bands).
export type StripeStyle = { pitchPx: number?, duty: number? }
Widgets.SoftStripes = {
	pitchPx = ARCADE.CardFaces.stripePitchPx,
	duty = ARCADE.CardFaces.stripeDuty,
} :: StripeStyle

-- `cornerPx` is ignored since v3 (square corners); it stays for old callers.
function Widgets.stripes(parent: GuiObject, transparency: number?, cornerPx: number?, style: StripeStyle?): Frame
	local _ = cornerPx
	local overlay = Widgets.frame(parent, "Stripes", UDim2.fromScale(1, 1))
	overlay.ZIndex = 0
	overlay.Active = false
	overlay.ClipsDescendants = true
	local pitch = (style and style.pitchPx) or ARCADE.stripePitchPx
	local duty = (style and style.duty) or ARCADE.stripeDuty
	local sequence = stripeSequence(transparency or ARCADE.stripeTransparency, STRIPE_PERIODS, duty)
	local tiles: { Frame } = {}
	local lastCols, lastRows, lastSide = -1, -1, -1
	local function fit()
		local scale = math.max(Scale.get(), 0.01)
		local size = overlay.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		-- Tile side in screen pixels, whole so neighbouring tiles meet without a seam: a square of
		-- side S with P stripes at 45° has a pitch of S·√2/P across the stripes.
		local sidePx = math.max(4, math.floor(pitch * scale * STRIPE_PERIODS / SQRT2 + 0.5))
		local cols = math.ceil(size.X / sidePx)
		local rows = math.ceil(size.Y / sidePx)
		-- Very large areas widen the pitch a little instead of growing past the tile budget.
		while cols * rows > ARCADE.stripeTileBudget do
			sidePx = math.floor(sidePx * 1.25 + 1)
			cols = math.ceil(size.X / sidePx)
			rows = math.ceil(size.Y / sidePx)
		end
		local side = sidePx / scale
		if cols == lastCols and rows == lastRows and side == lastSide then
			return
		end
		lastCols, lastRows, lastSide = cols, rows, side
		local count = cols * rows
		for i = #tiles + 1, count do
			local tile = Widgets.frame(overlay, "Tile", UDim2.fromOffset(side, side), nil, Theme.Arcade.Stripe)
			tile.BackgroundTransparency = 0
			tile.ZIndex = 0
			tile.Active = false
			local g = Instance.new("UIGradient")
			g.Rotation = 45
			g.Transparency = sequence
			g.Parent = tile
			tiles[i] = tile
		end
		for i, tile in tiles do
			if i <= count then
				local col = (i - 1) % cols
				local row = (i - 1) // cols
				tile.Size = UDim2.fromOffset(side, side)
				tile.Position = UDim2.fromOffset(col * side, row * side)
				tile.Visible = true
			else
				tile.Visible = false
			end
		end
	end
	fit()
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	return overlay
end

-- The bottom band inside `face` (UI_STYLE §1.3 v3.2): UI.Arcade.bandRatio of the face's height,
-- anchored to its bottom (so it follows any resize, the banner's phone height included), with the
-- bandLinePx lighter line on its top edge. `zIndex` puts it over the face's fill and stripes but
-- under its text and icons. Call `paint` with Theme.band(variant) (or Theme.bandFor(color)).
function Widgets.band(face: GuiObject, zIndex: number): Band
	local frame = Widgets.frame(face, "Band", UDim2.fromScale(1, ARCADE.bandRatio), nil, WHITE)
	frame.AnchorPoint = Vector2.new(0, 1)
	frame.Position = UDim2.fromScale(0, 1)
	frame.ZIndex = zIndex
	frame.Active = false
	local line = Widgets.frame(frame, "Line", UDim2.new(1, 0, 0, ARCADE.bandLinePx), nil, WHITE)
	line.ZIndex = zIndex
	line.Active = false
	local function paint(colors: Theme.Band)
		frame.BackgroundColor3 = colors.band
		line.BackgroundColor3 = colors.line
	end
	return { frame = frame, line = line, paint = paint }
end

-- A solid rim `px` wide just inside `parent`'s edge (UI_STYLE §1.13): a mitred stroke on a frame
-- inset by its own width fills the parent's outer band. `insetPx` moves it further in (a gap of
-- face color first); `topPx` starts it lower (under a banner). Returns the frame and its stroke.
function Widgets.rim(parent: GuiObject, px: number, color: Color3?, insetPx: number?, topPx: number?): (Frame, UIStroke)
	local o = px + (insetPx or 0)
	local top = topPx or 0
	local f = Widgets.frame(parent, "Rim", UDim2.new(1, -2 * o, 1, -2 * o - top), UDim2.fromOffset(o, o + top))
	f.ZIndex = 1
	f.Active = false
	local s = Widgets.stroke(f, px, color or WHITE, 0)
	s.LineJoinMode = Enum.LineJoinMode.Miter
	return f, s
end

-- The darker sides of a card face (UI_STYLE §1.13): horizontal strips of black down the face, each
-- with the horizontal opacity curve `curve` ({ x, weight }) scaled by its band's peak (`bands` =
-- { from, to, peak } in fractions of the height). Over the stripes, so they darken too.
function Widgets.sideShade(parent: GuiObject, curve: { { number } }, bands: { { number } }, zIndex: number)
	for _, band in bands do
		local from, to, peak = band[1], band[2], band[3]
		local strip =
			Widgets.frame(parent, "SideShade", UDim2.fromScale(1, to - from), UDim2.fromScale(0, from), Color3.new())
		strip.ZIndex = zIndex
		strip.Active = false
		local points = table.create(#curve)
		for i, k in curve do
			points[i] = NumberSequenceKeypoint.new(k[1], 1 - k[2] * peak)
		end
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new(points)
		g.Parent = strip
	end
end

-- Press and hover feedback for a flat face (UI_STYLE §1.3 v3): a tint layer on `face` darkens it
-- while pressed and brightens it a little under the mouse (PC), and `scaler` takes the face to
-- UI.Arcade.pressScale while pressed. Reduced Motion keeps the tint and drops the scaling.
-- `tintZ` puts the tint over the face's fill and stripes but under its icon and text.
export type Feedback = {
	tint: Frame,
	setPressed: (on: boolean) -> (),
	setHover: (on: boolean) -> (),
	flash: () -> (), -- a brief press (gamepad / keyboard activation)
}

function Widgets.feedback(button: GuiButton, face: GuiObject, scaler: UIScale, tintZ: number): Feedback
	local tint = Widgets.frame(face, "Tint", UDim2.fromScale(1, 1), nil, WHITE)
	tint.BackgroundTransparency = 1
	tint.ZIndex = tintZ
	tint.Active = false
	local pressed, hovered = false, false
	local function apply()
		if pressed then
			tint.BackgroundColor3 = Color3.new(0, 0, 0)
			tint.BackgroundTransparency = ARCADE.pressDarken
		elseif hovered then
			tint.BackgroundColor3 = WHITE
			tint.BackgroundTransparency = ARCADE.hoverBrighten
		else
			tint.BackgroundTransparency = 1
		end
		local target = if pressed and not reducedMotion then ARCADE.pressScale else 1
		TweenService:Create(scaler, QUICK, { Scale = target }):Play()
	end
	local function setPressed(on: boolean)
		if on == pressed then
			return
		end
		pressed = on
		apply()
	end
	local function setHover(on: boolean)
		if on == hovered then
			return
		end
		hovered = on
		apply()
	end
	local flashId = 0
	local function flash()
		if pressed then
			return
		end
		flashId += 1
		local id = flashId
		setPressed(true)
		task.delay(ARCADE.pressFlashSeconds, function()
			if id == flashId then
				setPressed(false)
			end
		end)
	end
	button.MouseButton1Down:Connect(function()
		flashId += 1
		setPressed(true)
	end)
	button.MouseButton1Up:Connect(function()
		setPressed(false)
	end)
	button.MouseEnter:Connect(function()
		setHover(true)
	end)
	button.MouseLeave:Connect(function()
		setHover(false)
		setPressed(false)
	end)
	-- Gamepad / keyboard activation has no pointer press: show a brief one.
	button.Activated:Connect(function()
		if GuiService.SelectedObject == button then
			flash()
		end
	end)
	return { tint = tint, setPressed = setPressed, setHover = setHover, flash = flash }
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

-- Slate panel (menus, prompt chips, toasts): slate gradient, thin stripes and a 3 px Ink outline,
-- square corners. Callers may recolor BackgroundColor3; the shade multiplies it.
local SLATE_RATIO = Color3.new(
	Theme.Arcade.SlateBottom.R / math.max(Theme.Arcade.SlateTop.R, 0.01),
	Theme.Arcade.SlateBottom.G / math.max(Theme.Arcade.SlateTop.G, 0.01),
	Theme.Arcade.SlateBottom.B / math.max(Theme.Arcade.SlateTop.B, 0.01)
)

function Widgets.panel(parent: Instance?, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Panel)
	f.BackgroundTransparency = Theme.PanelTransparency
	Widgets.outline(f)
	Widgets.shade(f, SLATE_RATIO)
	Widgets.stripes(f)
	return f
end

-- Window look for a big panel (menus, the Bag): a blue striped title banner with an Ink line
-- under it. Square corners, one outline, no bevel or outer shadow, the painted bottom band like the
-- X's (UI_STYLE v3.2). The header sits at
-- ZIndex 1: put header content at ZIndex 2+. `cornerPx` is ignored since v3 (kept for callers).
function Widgets.windowChrome(panel: Frame, headerPx: number, cornerPx: number): Frame
	local _ = cornerPx
	local header = Widgets.frame(panel, "Header", UDim2.new(1, 0, 0, headerPx), nil, WHITE)
	local headerGradient = Widgets.fill(header, Theme.variant("blue"))
	headerGradient.Color = Theme.headerSequence("banner")
	local stripes = Widgets.stripes(header, ARCADE.stripeTransparencyBright)
	stripes.ZIndex = 1
	-- The banner's bottom band (v3.2): the same ratio as the X's, so the two bands line up.
	local band = Widgets.band(header, 2)
	band.paint(Theme.band("blue"))
	-- The banner's band is 12% plus its 4 pt light line (banner-closeup.jpg).
	band.frame.Size = UDim2.new(1, 0, ARCADE.headerBandRatio, ARCADE.headerBandLinePx)
	band.line.Size = UDim2.new(1, 0, 0, ARCADE.headerBandLinePx)
	-- The light-blue strip along the banner's top edge.
	local rim = Widgets.frame(header, "TopRim", UDim2.new(1, 0, 0, ARCADE.headerRimPx), nil, Theme.Arcade.BannerRim)
	rim.ZIndex = 2
	Widgets.onRepaint(header, function()
		headerGradient.Color = Theme.headerSequence("banner")
		band.paint(Theme.band("blue"))
	end)
	local line = Widgets.frame(
		panel,
		"HeaderLine",
		UDim2.new(1, 0, 0, ARCADE.outlinePx),
		UDim2.fromOffset(0, headerPx),
		Theme.Ink
	)
	line.ZIndex = 2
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
	-- UI_STYLE §3: titles stroke at 6% of the size (min 1.5 px), body text at 1.75 px.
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

-- An arcade button (UI_STYLE §1.3 v3.2): one face with a vertical gradient inside one Ink
-- outline, square corners, a darker bottom band painted inside the face (Widgets.band; no offset
-- lip, outer shadow or gloss). A press darkens the face and scales it to 96%
-- for a moment, PC hover brightens it slightly (Widgets.feedback). `round` is kept for old callers
-- and means nothing now. `color` tints the face (setColor keeps working); setVariant paints an
-- exact Arcade variant gradient instead. ArcadeButton.new adds price rows and badges on top;
-- ActionButton.new adds cooldowns.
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
	local _ = round
	local button = Instance.new("TextButton")
	button.Name = name
	button.Size = size
	button.Position = position or UDim2.new()
	button.BackgroundTransparency = 1
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.Selectable = true

	-- No lip any more: `base` stays as an invisible, empty frame so old callers keep working.
	local base = Widgets.frame(button, "Base", UDim2.fromScale(1, 1))
	base.Visible = false

	local face = Widgets.frame(button, "Face", UDim2.fromScale(1, 1), nil, color)
	face.ZIndex = 2
	local stroke = Widgets.stroke(face)
	local gradient = Widgets.shade(face)
	-- Under the press/hover tint (ZIndex 2), so a press darkens the band too and it stays visible.
	local band = Widgets.band(face, 1)
	band.paint(Theme.bandFor(color))
	-- The reference buttons have no line of their own on the band: the bottom edge of the light
	-- inner frame (the bevel) sits right above it.
	band.line.Visible = false
	-- Light inner frame around the face above the band (reference buttons: very light along the
	-- top, a medium tone along the bottom). A UIStroke on a frame inset by its own thickness, so
	-- the ring fills exactly the outer `t` points of the face.
	local t = ARCADE.bevelPx
	local bevel =
		Widgets.frame(face, "Bevel", UDim2.new(1, -2 * t, 1 - ARCADE.bandRatio, -2 * t), UDim2.fromOffset(t, t))
	bevel.ZIndex = 1
	bevel.Active = false
	local bevelStroke = Instance.new("UIStroke")
	bevelStroke.Thickness = t
	bevelStroke.Color = WHITE
	bevelStroke.LineJoinMode = Enum.LineJoinMode.Miter
	bevelStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	bevelStroke.Parent = bevel
	local bevelGradient = Instance.new("UIGradient")
	bevelGradient.Rotation = 90
	bevelGradient.Parent = bevelStroke
	local function paintBevel(pair: Theme.Pair)
		bevelGradient.Color = ColorSequence.new(pair.top, pair.bottom)
	end
	paintBevel({ top = color:Lerp(WHITE, 0.35), bottom = color:Lerp(WHITE, 0.12) })
	local scaler = Instance.new("UIScale")
	scaler.Parent = face
	local feedback = Widgets.feedback(button, face, scaler, 2)

	local label = Widgets.label(face, "Label", text, textPx, UDim2.fromScale(1, 1), nil, true)
	label.ZIndex = 3
	-- Buttons have a fixed size, so a long label shrinks instead of spilling out.
	Widgets.fit(label, label.TextSize)
	local inset = Instance.new("UIPadding")
	inset.PaddingLeft, inset.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
	-- Centered on the face above the band, like the references' button labels.
	inset.PaddingBottom = UDim.new(ARCADE.bandRatio, 0)
	inset.Name = "Inset"
	inset.Parent = label

	local outlinePx = Theme.StrokePx
	button.SelectionGained:Connect(function()
		stroke.Color = Theme.Cyan
		stroke.Thickness = math.max(4, outlinePx)
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Ink
		stroke.Thickness = outlinePx
	end)

	local variantName: string? = nil
	local function paintVariant()
		local vName = variantName
		if vName == nil then
			return
		end
		face.BackgroundColor3 = WHITE
		gradient.Color = Theme.linear(Theme.variant(vName))
		band.paint(Theme.band(vName))
		paintBevel(Theme.bevel(vName))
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
		band = band,
		setColor = function(c: Color3)
			variantName = nil
			face.BackgroundColor3 = c
			gradient.Color = ColorSequence.new(Theme.ShadeTop, Theme.ShadeBottom)
			band.paint(Theme.bandFor(Theme.darken(c, 0.15)))
			paintBevel({ top = c:Lerp(WHITE, 0.35), bottom = c:Lerp(WHITE, 0.12) })
		end,
		setText = function(t: string)
			label.Text = t
		end,
		setPressed = feedback.setPressed,
		setFlat = function(px: number)
			outlinePx = px
			stroke.Thickness = px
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

-- The measured bar anatomy (UI_STYLE §1.13, quests.png) for any fill color: an even gradient from a
-- lighter top to the color, a light line along the top and a darker band along the bottom, with no
-- stripes. It reads `fill.BackgroundColor3` and repaints when that changes, so callers keep setting
-- the fill's color as before (Health, XP, enemy plates). `linePx` defaults to UI.Arcade.Bar.linePx.
function Widgets.barFace(fill: Frame, linePx: number?)
	local z = fill.ZIndex
	local face = Instance.new("Frame")
	face.Name = "Face"
	face.BorderSizePixel = 0
	face.Size = UDim2.fromScale(1, 1)
	face.BackgroundColor3 = WHITE
	face.ZIndex = z
	face.Parent = fill
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Parent = face
	local line = Instance.new("Frame")
	line.Name = "Line"
	line.BorderSizePixel = 0
	line.Size = UDim2.new(1, 0, 0, linePx or ARCADE.Bar.linePx)
	line.ZIndex = z
	line.Parent = face
	local band = Instance.new("Frame")
	band.Name = "Band"
	band.BorderSizePixel = 0
	band.AnchorPoint = Vector2.new(0, 1)
	band.Position = UDim2.fromScale(0, 1)
	band.Size = UDim2.fromScale(1, ARCADE.Bar.bandRatio)
	band.ZIndex = z
	band.Parent = face
	local function paint()
		local c = fill.BackgroundColor3
		gradient.Color = ColorSequence.new(c:Lerp(WHITE, 0.25), c)
		line.BackgroundColor3 = c:Lerp(WHITE, 0.6)
		band.BackgroundColor3 = c:Lerp(Color3.new(0, 0, 0), 0.4)
	end
	paint()
	fill:GetPropertyChangedSignal("BackgroundColor3"):Connect(paint)
end

-- The measured trough (quests.png): dark, lightening downward. Turns `frame` white and lets a
-- UIGradient carry the colors.
function Widgets.barTrough(frame: GuiObject)
	local bar = (Palette.Arcade :: any).Bar
	frame.BackgroundColor3 = WHITE
	frame.BackgroundTransparency = 0
	local g = Instance.new("UIGradient")
	g.Name = "Trough"
	g.Rotation = 90
	g.Color = ColorSequence.new(Theme.hex(bar.TroughTop), Theme.hex(bar.TroughBottom))
	g.Parent = frame
end

-- Chunky bar (Health, XP, timers, the boss bar): the same anatomy as ProgressBar (Ink outline, dark
-- trough, a fill with a light top line, an even gradient and a dark bottom band, no stripes) in any
-- color, plus a white "trail" that catches up (shows chunks of damage). Square corners.
function Widgets.bar(parent: Instance?, name: string, size: UDim2, position: UDim2?, color: Color3, textPx: number): Bar
	local frame = Widgets.frame(parent, name, size, position, Theme.Arcade.Trough)
	Widgets.barTrough(frame)
	local tall = size.Y.Offset >= 24
	Widgets.stroke(frame, if tall then ARCADE.Bar.outlinePx else ARCADE.outlineSmallPx, Theme.Arcade.Ink)
	local trail = Widgets.frame(frame, "Trail", UDim2.fromScale(1, 1), nil, Theme.White)
	local fill = Widgets.frame(frame, "Fill", UDim2.fromScale(1, 1), nil, color)
	Widgets.barFace(fill, if tall then ARCADE.Bar.linePx else 2)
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

-- Rarity shape marker (05 §7: rarity never relies on color alone): small drawn shapes, not text,
-- so they never grow to the text floor and cover the icon. Common = nothing, Uncommon = one dot,
-- Rare = two dots (stacked), Legendary = a diamond. Each shape is white with an Ink edge so it
-- reads on any rarity border. `px` is the shape size (about 8). The caller places `frame`.
export type RarityMarker = {
	frame: Frame,
	set: (rarity: number) -> (),
}

function Widgets.rarityMarker(parent: Instance, rarity: number, px: number): RarityMarker
	local gap = 2
	local frame = Widgets.frame(parent, "RarityMarker", UDim2.fromOffset(px + 4, 2 * px + gap + 4))
	frame.ZIndex = 4
	local function shape(name: string, y: number): Frame
		local f = Widgets.frame(frame, name, UDim2.fromOffset(px, px), UDim2.fromOffset(2, y + 2), WHITE)
		f.ZIndex = 4
		Widgets.stroke(f, 1.5, Theme.Arcade.Ink)
		return f
	end
	local dot1 = shape("Dot1", 0)
	Widgets.corner(dot1, 0.5)
	local dot2 = shape("Dot2", px + gap)
	Widgets.corner(dot2, 0.5)
	local diamond = shape("Diamond", 0)
	diamond.Rotation = 45
	-- A rotated square reaches √2 × its side; shrink it so the diamond keeps the dots' footprint.
	local d = math.max(4, math.floor(px / 1.3))
	diamond.Size = UDim2.fromOffset(d, d)
	diamond.Position = UDim2.fromOffset(2 + math.floor((px - d) / 2), 2 + math.floor((px - d) / 2))
	local function set(r: number)
		dot1.Visible = r == 2 or r == 3
		dot2.Visible = r == 3
		diamond.Visible = r >= 4
		frame.Visible = r >= 2
	end
	set(rarity)
	return { frame = frame, set = set }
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
	Widgets.stroke(chip, 2)
	local l = Widgets.label(chip, "Glyph", text, textPx, UDim2.fromScale(1, 1), nil, true)
	l.TextColor3 = Theme.Text
	return chip, l
end

-- Cooldown overlay (UI_STYLE §4 ActionButton): a dark layer over the whole face that drains from
-- the top down as the cooldown runs out, with a thin light edge on its top. Square like the button.
-- The name and API stay from the old radial sweep.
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

-- A dark inset panel (UI_STYLE §6 Bag: the item grid's well) or, with `tone` "blue", the measured
-- gear panel (UI_STYLE §1.13, backpack.png; the Bag's gear panel and the Hero screen's stage): the
-- Ink outline, a face lighter in the middle behind the hero, a solid blue-grey rim and a light
-- strip under its top edge, no stripes. The rim and strip sit at ZIndex 3 (over a full-bleed
-- viewport). Default tone: the near-black Inset with a faint light edge. Square.
function Widgets.inset(parent: Instance?, name: string, size: UDim2, position: UDim2?, tone: string?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Arcade.Inset)
	f.BackgroundTransparency = 0
	if tone == "blue" then
		local G, GP = ARCADE.GearPanel, (Palette.Arcade :: any).GearPanel
		Widgets.outline(f)
		Widgets.fill(f, { top = Theme.Arcade.InsetBlueTop, bottom = Theme.Arcade.InsetBlueBottom }).Color =
			Theme.stops(GP.Stops, G.stopAt)
		local rim = Widgets.rim(f, G.rimPx, Theme.hex(GP.Rim))
		rim.ZIndex = 3
		local strip = Widgets.frame(
			f,
			"TopStrip",
			UDim2.new(1, -2 * G.rimPx, 0, G.stripPx),
			UDim2.fromOffset(G.rimPx, G.rimPx),
			Theme.hex(GP.Strip)
		)
		strip.ZIndex = 3
		strip.Active = false
		return f
	end
	Widgets.outline(f, true)
	-- A faint light edge just inside the outline (the inset look of the references).
	local edge = Widgets.frame(f, "Edge", UDim2.new(1, -4, 1, -4), UDim2.fromOffset(2, 2))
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
