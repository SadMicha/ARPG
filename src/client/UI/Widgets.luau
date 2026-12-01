--!strict
-- Small builders for the chunky toy UI (06 §8): navy panels with glossy header bars, thick Ink
-- outlines, glossy buttons with a darker 4 px base that drop 3 px when pressed, bars and rarity
-- markers. All UI is built in code
-- because no image assets exist yet; icons are emoji/text glyphs until AssetIds.Images are set.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Theme = require(script.Parent.Theme)
local Scale = require(script.Parent.Scale)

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
}

local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FIT_MIN_RATIO = 0.6 -- a long translation may shrink to 60% of the designed size, never below
local FIT_MIN_PX = 10

-- Settings "Fewer flashes" also calms the UI (05 §7 motion): no bounces, wiggles or pulsing rings.
local reducedMotion = false

function Widgets.setReducedMotion(on: boolean)
	reducedMotion = on == true
end

function Widgets.isReducedMotion(): boolean
	return reducedMotion
end

-- Keeps `label` at `maxPx` when the text fits and shrinks it (never clips) when a longer
-- translation does not (05 §7: DE/PT/ES fit). Safe to call again; it only updates the cap.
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
	constraint.MinTextSize = math.min(cap, math.max(FIT_MIN_PX, math.floor(cap * FIT_MIN_RATIO)))
	label.TextScaled = true
end

function Widgets.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(radius or Theme.ButtonCorner, 0)
	c.Parent = parent
	return c
end

function Widgets.stroke(parent: Instance, thickness: number?, color: Color3?, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Thickness = thickness or Theme.StrokePx
	s.Color = color or Theme.Ink
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

-- Top-to-bottom shading (Theme.ShadeTop -> ShadeBottom). Safe inside layouts (not a GuiObject).
function Widgets.shade(parent: Instance, bottom: Color3?): UIGradient
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(Theme.ShadeTop, bottom or Theme.ShadeBottom)
	g.Rotation = 90
	g.Parent = parent
	return g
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

-- Glossy highlight across the top of a face (the shine on top Roblox buttons and header bars).
function Widgets.gloss(parent: GuiObject, radius: UDim, zIndex: number): Frame
	local gloss = Widgets.frame(parent, "Gloss", UDim2.new(1, -8, 0.45, 0), UDim2.fromOffset(4, 3), Theme.ShadeTop)
	gloss.BackgroundTransparency = 0.7
	gloss.ZIndex = zIndex
	Widgets.corner(gloss, 0).CornerRadius = radius
	local fade = Instance.new("UIGradient")
	fade.Rotation = 90
	fade.Transparency = NumberSequence.new(0, 0.7)
	fade.Parent = gloss
	return gloss
end

-- Navy panel with a chunky Ink outline and a soft top-down shade (menus, prompt chip, toasts).
function Widgets.panel(parent: Instance?, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.frame(parent, name, size, position, Theme.Panel)
	f.BackgroundTransparency = Theme.PanelTransparency
	Widgets.corner(f, 0).CornerRadius = UDim.new(0, 12)
	Widgets.stroke(f, 3)
	Widgets.shade(f, Color3.fromRGB(205, 208, 228))
	return f
end

-- Window look for a big panel (menus, the Bag): a glossy colored header bar across the top with
-- an Ink line under it, and a faint inner light edge. Header and bevel sit at ZIndex 1-3: put
-- header content (title, header buttons) at ZIndex 4+.
function Widgets.windowChrome(panel: Frame, headerPx: number, cornerPx: number, color: Color3?): Frame
	local fill = color or Theme.Header
	local panelCorner = panel:FindFirstChildOfClass("UICorner")
	if panelCorner then
		panelCorner.CornerRadius = UDim.new(0, cornerPx)
	end
	local header = Widgets.frame(panel, "Header", UDim2.new(1, 0, 0, headerPx), nil, fill)
	Widgets.corner(header, 0).CornerRadius = UDim.new(0, cornerPx)
	Widgets.shade(header)
	-- Squares off the banner's bottom corners where it meets the body.
	local square = Widgets.frame(header, "Fill", UDim2.new(1, 0, 0, cornerPx), UDim2.new(0, 0, 1, -cornerPx), fill)
	Widgets.shade(square, Theme.ShadeBottom).Color = ColorSequence.new(Theme.ShadeBottom)
	Widgets.gloss(header, UDim.new(0, cornerPx - 2), 2)
	local line = Widgets.frame(panel, "HeaderLine", UDim2.new(1, 0, 0, 3), UDim2.fromOffset(0, headerPx), Theme.Ink)
	line.ZIndex = 2
	local bevel = Widgets.frame(panel, "Bevel", UDim2.new(1, -6, 1, -6), UDim2.fromOffset(3, 3))
	Widgets.corner(bevel, 0).CornerRadius = UDim.new(0, math.max(0, cornerPx - 3))
	Widgets.stroke(bevel, 2, Theme.ShadeTop, 0.85)
	bevel.ZIndex = 3
	return header
end

-- The window close button: a white square with an Ink X over the panel's top-right corner. White
-- (not red: red means danger, 06 §1) stands out against every header color.
function Widgets.closeButton(panel: Frame, overhangPx: number, sizePx: number): ToyButton
	local toy = Widgets.toyButton(
		panel,
		"Close",
		UDim2.fromOffset(sizePx, sizePx),
		UDim2.new(1, -sizePx + overhangPx, 0, -overhangPx),
		Theme.Light,
		"X",
		30
	)
	toy.button.ZIndex = 5
	return toy
end

-- Text with a thick Ink outline so it reads on any background. `title` picks FredokaOne.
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
	-- Thick outline on big text (the bold, outlined lettering of popular Roblox games), thinner on
	-- small text so it never turns into a blob.
	s.Thickness = math.clamp(textPx / 9, 1.5, 4)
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

-- A toy button: darker base, colored face, Ink outline, press drop + bounce (06 §8, 05 §8).
-- `round` makes it a circle (HUD action buttons); menus use the 0.25 corner.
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
	local radius = if round then 0.5 else Theme.ButtonCorner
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
	base.BackgroundColor3 = Theme.darken(color, 0.35)
	Widgets.corner(base, radius)
	Widgets.stroke(base)

	local face = Widgets.frame(button, "Face", UDim2.new(1, 0, 1, -Theme.BasePx), UDim2.new(), color)
	face.ZIndex = 2
	Widgets.corner(face, radius)
	local stroke = Widgets.stroke(face)
	Widgets.shade(face)
	Widgets.gloss(face, UDim.new(radius, 0), 2)
	local bounce = Instance.new("UIScale")
	bounce.Parent = face

	local label = Widgets.label(face, "Label", text, textPx, UDim2.fromScale(1, 1), nil, true)
	label.ZIndex = 3
	local labelStroke = label:FindFirstChildOfClass("UIStroke") :: UIStroke
	-- Dark text without an outline on light buttons, white outlined text on bright ones.
	local function inkFor(c: Color3)
		local light = Theme.isLight(c)
		label.TextColor3 = if light then Theme.TextOnParchment else Theme.Text
		labelStroke.Enabled = not light
	end
	inkFor(color)
	-- Buttons have a fixed size, so a long translation shrinks instead of spilling out.
	Widgets.fit(label, label.TextSize)
	local inset = Instance.new("UIPadding")
	inset.PaddingLeft, inset.PaddingRight = UDim.new(0, 4), UDim.new(0, 4)
	inset.Parent = label

	local pressed = false
	local function setPressed(on: boolean)
		if on == pressed then
			return
		end
		pressed = on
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
			TweenService:Create(bounce, QUICK, { Scale = 1.06 }):Play()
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
		stroke.Thickness = Theme.StrokePx
	end)

	button.Parent = parent
	return {
		button = button,
		face = face,
		base = base,
		label = label,
		stroke = stroke,
		setColor = function(c: Color3)
			face.BackgroundColor3 = c
			base.BackgroundColor3 = Theme.darken(c, 0.35)
			inkFor(c)
		end,
		setText = function(t: string)
			label.Text = t
		end,
		setPressed = setPressed,
	}
end

export type Bar = {
	frame: Frame,
	fill: Frame,
	trail: Frame,
	text: TextLabel,
	set: (fraction: number, text: string?) -> (),
}

-- Rounded progress bar with a white "trail" that catches up (shows chunks of damage).
function Widgets.bar(parent: Instance?, name: string, size: UDim2, position: UDim2?, color: Color3, textPx: number): Bar
	local frame = Widgets.frame(parent, name, size, position, Theme.Ink)
	frame.BackgroundTransparency = 0.25
	Widgets.corner(frame, 0.5)
	Widgets.stroke(frame)
	local trail = Widgets.frame(frame, "Trail", UDim2.fromScale(1, 1), nil, Theme.White)
	Widgets.corner(trail, 0.5)
	local fill = Widgets.frame(frame, "Fill", UDim2.fromScale(1, 1), nil, color)
	Widgets.corner(fill, 0.5)
	local text = Widgets.label(frame, "Text", "", textPx, UDim2.fromScale(1, 1), nil, true)
	text.ZIndex = 3
	local lastFraction = 1
	local function set(fraction: number, t: string?)
		local f = math.clamp(fraction, 0, 1)
		fill.Size = UDim2.fromScale(f, 1)
		fill.Visible = f > 0.001
		if f < lastFraction then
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
	local ring = Instance.new("UIStroke")
	ring.Name = "Glow"
	ring.Color = color or Theme.Cyan
	ring.Thickness = 5
	ring.Transparency = 0
	ring.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ring.Parent = target
	-- Reduced motion keeps a steady ring: still says "press this", without pulsing.
	local tween = TweenService:Create(
		ring,
		TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Thickness = 9, Transparency = 0.6 }
	)
	if not reducedMotion then
		tween:Play()
	end
	local stopped = false
	return function()
		if stopped then
			return
		end
		stopped = true
		tween:Cancel()
		ring:Destroy()
	end
end

-- Key/button glyph chip ("Q", "Space", "RT") in the toy style.
function Widgets.keyChip(parent: Instance?, name: string, text: string, textPx: number): (Frame, TextLabel)
	local width = math.max(textPx + 12, #text * textPx * 0.6 + 16)
	local chip = Widgets.frame(parent, name, UDim2.fromOffset(width, textPx + 12), nil, Theme.Parchment)
	Widgets.corner(chip, 0.3)
	Widgets.stroke(chip, 2)
	local l = Widgets.label(chip, "Glyph", text, textPx, UDim2.fromScale(1, 1), nil, true)
	l.TextColor3 = Theme.TextOnParchment
	local st = l:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
	return chip, l
end

-- Radial cooldown sweep built from two half-clips and rotating UIGradients (no image assets).
export type Sweep = {
	frame: Frame,
	set: (fraction: number) -> (), -- 0 = hidden, 1 = full circle darkened
}

function Widgets.sweep(parent: Instance, color: Color3, transparency: number): Sweep
	local frame = Widgets.frame(parent, "Sweep", UDim2.fromScale(1, 1))
	frame.ZIndex = 5
	local halves: { UIGradient } = {}
	for i = 1, 2 do
		-- i = 1 right half (first 180° clockwise from 12 o'clock), i = 2 left half.
		local clip = Widgets.frame(frame, if i == 1 then "Right" else "Left", UDim2.fromScale(0.5, 1))
		clip.Position = if i == 1 then UDim2.fromScale(0.5, 0) else UDim2.new()
		clip.ClipsDescendants = true
		clip.ZIndex = 5
		local disc = Widgets.frame(clip, "Disc", UDim2.fromScale(2, 1), nil, color)
		disc.Position = if i == 1 then UDim2.fromScale(-1, 0) else UDim2.new()
		disc.BackgroundTransparency = transparency
		disc.ZIndex = 5
		Widgets.corner(disc, 0.5)
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.501, 1),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = disc
		halves[i] = g
	end
	local function set(fraction: number)
		local angle = math.clamp(fraction, 0, 1) * 360
		frame.Visible = angle > 0.5
		halves[1].Rotation = math.min(angle, 180)
		halves[2].Rotation = 180 + math.clamp(angle - 180, 0, 180)
	end
	set(0)
	return { frame = frame, set = set }
end

return Widgets
