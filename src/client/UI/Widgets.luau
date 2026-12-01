--!strict
-- Small builders for the chunky toy UI (06 §8): navy panels with glossy header bars, thick Ink
-- outlines, glossy buttons with a darker 4 px base that drop 3 px when pressed, bars and rarity
-- markers. All UI is built in code. Icons are images where AssetIds.Images has an id
-- (Widgets.setIcon) and emoji/text glyphs everywhere else.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AssetIds = require(Shared.Assets.AssetIds)

local Theme = require(script.Parent.Theme)
local Scale = require(script.Parent.Scale)
local Glyphs = require(script.Parent.Glyphs)
local Slices = require(script.Parent.Slices)

local Widgets = {}

-- UI skin pieces (scripts/ui/slices.js) are rendered at 2x: SliceScale 1/2 shows them at design size.
local SLICE_PX = 2
local TOY_H = Slices.ToyTint.size.Y -- design height of the slanted toy face
local TOY_SLANT = 12 -- design slant (px at TOY_H) in slices.js
local STRIPES_FADE = 0.8 -- stripe texture transparency on toys and header bands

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

-- Shows the icon for a Glyphs.ActionIcon key inside a glyph-only TextLabel: the uploaded image
-- when AssetIds.Images has its id (Glyphs.ImageKey), else the emoji. Any other string is shown
-- as plain text (e.g. "!"), so call it again to switch icons. `fill` is the image size as a
-- fraction of the label (default 1). Returns true when an image is shown.
function Widgets.setIcon(label: TextLabel, action: string, fill: number?): boolean
	local key = Glyphs.ImageKey[action]
	local content = if key then AssetIds.content((AssetIds.Images :: any)[key]) else nil
	local image = label:FindFirstChild("IconImage") :: ImageLabel?
	if content == nil then
		if image then
			image:Destroy()
		end
		label.Text = Glyphs.ActionIcon[action] or action
		return false
	end
	if image == nil then
		local made = Instance.new("ImageLabel")
		made.Name = "IconImage"
		made.AnchorPoint = Vector2.new(0.5, 0.5)
		made.Position = UDim2.fromScale(0.5, 0.5)
		made.BackgroundTransparency = 1
		made.BorderSizePixel = 0
		made.ScaleType = Enum.ScaleType.Fit
		made.Parent = label
		image = made
	end
	assert(image, "unreachable")
	local f = fill or 1
	image.Size = UDim2.fromScale(f, f)
	image.ZIndex = label.ZIndex
	image.Image = content
	label.Text = ""
	return true
end

-- An ImageLabel showing one uploaded UI skin piece (UI/Slices), filling `parent`. Nil while the
-- piece is not uploaded (AssetIds id 0), so callers keep their shape-based fallback.
function Widgets.piece(parent: Instance, name: string, sliceName: string, zIndex: number?): ImageLabel?
	local p = Slices[sliceName]
	if p == nil then
		return nil
	end
	local content = AssetIds.content((AssetIds.Images :: any)[p.key])
	if content == nil then
		return nil
	end
	local img = Instance.new("ImageLabel")
	img.Name = name
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Size = UDim2.fromScale(1, 1)
	img.Image = content
	img.ZIndex = zIndex or 1
	if p.mode == "slice" and p.center then
		img.ScaleType = Enum.ScaleType.Slice
		img.SliceCenter = p.center
		img.SliceScale = 1 / SLICE_PX
	elseif p.mode == "tile" then
		img.ScaleType = Enum.ScaleType.Tile
		img.TileSize = UDim2.fromOffset(p.size.X, p.size.Y)
	else
		img.ScaleType = Enum.ScaleType.Fit
	end
	img.Parent = parent
	return img
end

-- True when the image skin is uploaded (else every widget uses its shape-based look).
function Widgets.hasSkin(): boolean
	return AssetIds.content(AssetIds.Images.UiToyTint) ~= nil and AssetIds.content(AssetIds.Images.UiWinFrame) ~= nil
end

-- Tiled diagonal stripes over `parent` (inset by `insetPx` on every side).
function Widgets.stripes(parent: Instance, transparency: number, zIndex: number, insetPx: number?): ImageLabel?
	local img = Widgets.piece(parent, "Stripes", "Stripes", zIndex)
	if img then
		local d = insetPx or 0
		img.ImageTransparency = transparency
		img.Position = UDim2.fromOffset(d, d)
		img.Size = UDim2.new(1, -2 * d, 1, -2 * d)
	end
	return img
end

-- Slanted toy skin (the angular buttons/plates of the owner's references): tinted gradient face,
-- tiled stripes, bevel + gloss + Ink outline, and the lip + drop shadow on `base`. The slant keeps
-- its angle at any height (SliceScale follows the height). Returns the tint setter.
local function slantSkin(face: GuiObject, base: GuiObject?, color: Color3): (Color3) -> ()
	local tint = Widgets.piece(face, "SkinTint", "ToyTint", 1) :: ImageLabel
	local stripes = Widgets.piece(face, "SkinStripes", "Stripes", 2) :: ImageLabel
	local top = Widgets.piece(face, "SkinTop", "ToyTop", 3) :: ImageLabel
	stripes.ImageTransparency = STRIPES_FADE
	local lip = if base then Widgets.piece(base, "SkinLip", "ToyBase", 1) else nil
	if lip then
		lip.Size = UDim2.fromScale(1, Slices.ToyBase.size.Y / TOY_H)
	end
	local function rescale()
		local h = face.AbsoluteSize.Y / Scale.of(face)
		if h <= 1 then
			return
		end
		local k = h / TOY_H
		tint.SliceScale = k / SLICE_PX
		top.SliceScale = k / SLICE_PX
		if lip then
			lip.SliceScale = k / SLICE_PX
		end
		-- stripes stay inside the parallelogram: inset past the slant on both ends
		local slant = math.ceil(TOY_SLANT * k) + 3
		stripes.Position = UDim2.fromOffset(slant, 4)
		stripes.Size = UDim2.new(1, -2 * slant, 1, -8)
	end
	face:GetPropertyChangedSignal("AbsoluteSize"):Connect(rescale)
	rescale()
	local function setColor(c: Color3)
		tint.ImageColor3 = c
		if lip then
			lip.ImageColor3 = c
		end
	end
	setColor(color)
	return setColor
end

-- Item-tile skin on a cell's `face` (Bag/Stash grid, gear slots): a rarity-tinted gradient tile with
-- a checker texture and a white inner rim, or the sunken well when painted with nil (empty slot).
-- Keeps the face's UIStroke (selection outline) and rounds it to the tile corner. Returns the
-- painter, or nil without the image skin (callers keep their colored frame).
function Widgets.tileSkin(face: Frame): ((Color3?) -> ())?
	if not Widgets.hasSkin() then
		return nil
	end
	local well = Widgets.piece(face, "TileWell", "Well", 1)
	local tint = Widgets.piece(face, "TileTint", "TileTint", 1)
	local checker = Widgets.piece(face, "TileChecker", "Checker", 2)
	local top = Widgets.piece(face, "TileTop", "TileTop", 2)
	if not (well and tint and checker and top) then
		return nil
	end
	checker.ImageTransparency = 0.84
	checker.Position = UDim2.fromOffset(4, 4)
	checker.Size = UDim2.new(1, -8, 1, -8)
	local corner = face:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(0, 9)
	end
	local shade = face:FindFirstChildOfClass("UIGradient")
	if shade then
		shade:Destroy()
	end
	return function(color: Color3?)
		face.BackgroundTransparency = 1
		local filled = color ~= nil
		well.Visible = not filled
		tint.Visible = filled
		checker.Visible = filled
		top.Visible = filled
		if color then
			tint.ImageColor3 = color
		end
	end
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
	if Widgets.hasSkin() then
		-- Image skin: colored beveled frame -> recessed navy body (faint stripes) -> colored striped
		-- header band with stitching -> outlines on top. The panel's own UIStroke stays (hidden) for
		-- the red enemy-near edge (UI/Menu). Content keeps ZIndex 1+; the outlines sit at ZIndex 3.
		panel.BackgroundTransparency = 1
		local shade = panel:FindFirstChildOfClass("UIGradient")
		if shade then
			shade:Destroy()
		end
		local edge = panel:FindFirstChildOfClass("UIStroke")
		if edge then
			edge.Transparency = 1
		end
		local chrome = Widgets.frame(panel, "Chrome", UDim2.fromScale(1, 1))
		chrome.ZIndex = 0
		local frameImg = Widgets.piece(chrome, "Frame", "WinFrame", 1)
		if frameImg then
			frameImg.ImageColor3 = fill
		end
		Widgets.piece(chrome, "Body", "WinBody", 2)
		local bodyStripes = Widgets.piece(chrome, "BodyStripes", "Stripes", 3)
		if bodyStripes then
			bodyStripes.ImageTransparency = 0.965
			bodyStripes.Position = UDim2.fromOffset(14, 44)
			bodyStripes.Size = UDim2.new(1, -28, 1, -58)
		end
		local band = Widgets.piece(chrome, "Band", "WinBand", 4)
		if band then
			band.ImageColor3 = fill
			band.ImageTransparency = 0.35
		end
		local bandStripes = Widgets.piece(chrome, "BandStripes", "Stripes", 5)
		if bandStripes then
			bandStripes.ImageTransparency = STRIPES_FADE
			bandStripes.Position = UDim2.fromOffset(12, 9)
			bandStripes.Size = UDim2.new(1, -24, 0, 30)
		end
		local stitch = Widgets.piece(chrome, "Stitch", "Stitch", 6)
		if stitch then
			stitch.ImageTransparency = 0.45
			stitch.Position = UDim2.fromOffset(18, 21)
			stitch.Size = UDim2.new(1, -36, 0, 6)
		end
		Widgets.piece(panel, "ChromeTop", "WinTop", 3)
		return chrome
	end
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
	if Widgets.hasSkin() then
		-- Slanted accent toy with the outlined white X (06 §1: still not red).
		local toy = Widgets.toyButton(
			panel,
			"Close",
			UDim2.fromOffset(sizePx + 4, sizePx),
			UDim2.new(1, -sizePx + overhangPx, 0, -overhangPx),
			Theme.Accent,
			"",
			30,
			nil,
			true
		)
		toy.button.ZIndex = 5
		local x = Widgets.piece(toy.face, "X", "CloseX", 5)
		if x then
			x.AnchorPoint = Vector2.new(0.5, 0.5)
			x.Position = UDim2.fromScale(0.5, 0.5)
			x.Size = UDim2.fromScale(0.62, 0.72)
		else
			toy.setText("X")
		end
		return toy
	end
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

-- A slanted striped plate that is not a button (HUD counters, hanging name plates). Returns the
-- container and its face: put content in the face at ZIndex 4+.
function Widgets.plate(
	parent: Instance?,
	name: string,
	size: UDim2,
	position: UDim2?,
	color: Color3,
	lipPx: number?
): (Frame, Frame)
	local lip = lipPx or 5
	local plate = Widgets.frame(parent, name, size, position)
	local base = Widgets.frame(plate, "Base", UDim2.new(1, 0, 1, -lip), UDim2.fromOffset(0, lip))
	base.ZIndex = 1
	local face = Widgets.frame(plate, "Face", UDim2.new(1, 0, 1, -lip))
	face.ZIndex = 2
	if Widgets.hasSkin() then
		slantSkin(face, base, color)
	else
		face.BackgroundColor3 = color
		face.BackgroundTransparency = 0
		Widgets.corner(face, 0.3)
		Widgets.stroke(face)
	end
	return plate, face
end

-- HUD menu button in the reference style: a colored slanted toy whose icon pops out above it, with
-- a dark name plate hanging off its bottom edge (Bag, Settings, gifts).
function Widgets.navButton(
	parent: Instance?,
	name: string,
	sizePx: number,
	position: UDim2?,
	color: Color3,
	iconKey: string,
	text: string?
): ToyButton
	local toy = Widgets.toyButton(parent, name, UDim2.fromOffset(sizePx, sizePx), position, color, "", 30, nil, true)
	Widgets.setIcon(toy.label, iconKey, 1)
	if Widgets.hasSkin() then
		-- the icon is bigger than the button and rises out of its top
		toy.label.Size = UDim2.fromScale(0.92, 0.92)
		toy.label.Position = UDim2.fromScale(0.04, if text then -0.2 else -0.12)
		local glow = Widgets.frame(toy.face, "Glow", UDim2.fromScale(0.8, 0.8), UDim2.fromScale(0.1, 0.1), Theme.White)
		glow.BackgroundTransparency = 0.82
		glow.ZIndex = 3
		Widgets.corner(glow, 0.5)
	end
	if text then
		local plate, face =
			Widgets.plate(toy.face, "NamePlate", UDim2.new(1, 4, 0, 26), UDim2.new(0, -2, 1, -14), Theme.PanelDark, 4)
		plate.ZIndex = 5
		local l = Widgets.label(face, "Name", text, 16, UDim2.fromScale(1, 1), nil, true)
		l.ZIndex = 4
		Widgets.fit(l, 16)
	end
	return toy
end

export type TitlePlate = {
	frame: Frame, -- the slanted plate (title label lives inside its face)
	icon: TextLabel?, -- the big icon that breaks out of the plate's left end
	setCompact: (compact: boolean) -> (), -- full-screen windows have no room above: tuck it inside
}

local PLATE_H = 62 -- plate incl. its lip
local PLATE_LIP = 7
local PLATE_OVERHANG = 30 -- how far the plate sticks out above the window
local PLATE_ICON = 84

-- The window title as a slanted striped plate over the top-left corner, with the screen's icon
-- (Glyphs action key) bursting out of its left end — the header style of the owner's references.
-- Moves `title` into the plate and sizes the plate to the text. Only with the image skin.
function Widgets.titlePlate(panel: Frame, title: TextLabel, iconKey: string?, color: Color3?): TitlePlate
	local fill = Theme.lighten(color or Theme.Header, 0.12)
	local plate = Widgets.frame(panel, "TitlePlate", UDim2.fromOffset(220, PLATE_H))
	plate.ZIndex = 4
	local base = Widgets.frame(plate, "Base", UDim2.new(1, 0, 1, -PLATE_LIP), UDim2.fromOffset(0, PLATE_LIP))
	base.ZIndex = 1
	local face = Widgets.frame(plate, "Face", UDim2.new(1, 0, 1, -PLATE_LIP))
	face.ZIndex = 2
	slantSkin(face, base, fill)
	local iconLabel: TextLabel? = nil
	local leftPx = 18
	if iconKey then
		local il = Widgets.label(panel, "TitleIcon", "", 40, UDim2.fromOffset(PLATE_ICON, PLATE_ICON), nil, true)
		il.ZIndex = 5
		Widgets.setIcon(il, iconKey)
		iconLabel = il
		leftPx = PLATE_ICON - 22
	end
	title.Parent = face
	title.ZIndex = 4
	title.AnchorPoint = Vector2.new(0, 0.5)
	title.Position = UDim2.new(0, leftPx, 0.5, 0)
	title.Size = UDim2.new(1, -leftPx - 18, 1, 0)
	title.TextXAlignment = Enum.TextXAlignment.Left
	-- The plate grows with the title; a title wider than the room left shrinks instead of being cut
	-- off ("HERO:..." measured its own ellipsis and never grew).
	title.TextTruncate = Enum.TextTruncate.None
	title.TextWrapped = false
	local plateX = 24
	local function resize()
		local textW = title.TextBounds.X / Scale.of(title)
		local maxW = math.max(160, panel.AbsoluteSize.X / Scale.of(panel) - 140)
		local want = textW + leftPx + 40
		if want > maxW and textW > 0 then
			title.TextSize = math.max(14, math.floor(title.TextSize * (maxW - leftPx - 40) / textW))
		end
		plate.Size = UDim2.fromOffset(math.clamp(want, 160, maxW), PLATE_H)
	end
	title:GetPropertyChangedSignal("TextBounds"):Connect(resize)
	panel:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	local function setCompact(compact: boolean)
		-- full-screen panels sit 8 pt from the screen top: the plate may only peek out 4 pt
		local y = if compact then -4 else -PLATE_OVERHANG
		plate.Position = UDim2.fromOffset(plateX + (if iconLabel then 18 else 0), y)
		if iconLabel then
			iconLabel.Position = UDim2.fromOffset(plateX - 22, y - 16)
			iconLabel.Size = if compact
				then UDim2.fromOffset(PLATE_ICON - 16, PLATE_ICON - 16)
				else UDim2.fromOffset(PLATE_ICON, PLATE_ICON)
		end
	end
	setCompact(false)
	return { frame = plate, icon = iconLabel, setCompact = setCompact }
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
-- `round` makes it a circle (HUD action buttons); menus use the 0.25 corner. `slant` gives the
-- angular image skin (text action buttons, tabs, the close X); square cells keep the rounded box
-- with a stripe texture (controllers recolor their face/stroke directly).
function Widgets.toyButton(
	parent: Instance?,
	name: string,
	size: UDim2,
	position: UDim2?,
	color: Color3,
	text: string,
	textPx: number,
	round: boolean?,
	slant: boolean?
): ToyButton
	local skinned = slant == true and not round and Widgets.hasSkin()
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
	local skinColor: ((Color3) -> ())? = nil
	if skinned then
		-- Images draw the face, lip and outline; the frames only hold them (and keep the colors so
		-- code that reads face.BackgroundColor3 still works). The stroke shows only when selected.
		face.BackgroundTransparency = 1
		base.BackgroundTransparency = 1
		stroke.Enabled = false
		local baseStroke = base:FindFirstChildOfClass("UIStroke")
		if baseStroke then
			baseStroke.Enabled = false
		end
		skinColor = slantSkin(face, base, color)
		-- Controllers that recolor face.BackgroundColor3 directly still tint the skin.
		face:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			if skinColor then
				skinColor(face.BackgroundColor3)
			end
		end)
	else
		Widgets.shade(face)
		Widgets.gloss(face, UDim.new(radius, 0), 2)
		if not round then
			Widgets.stripes(face, 0.86, 2, 4)
		end
	end
	local bounce = Instance.new("UIScale")
	bounce.Parent = face

	local label = Widgets.label(face, "Label", text, textPx, UDim2.fromScale(1, 1), nil, true)
	label.ZIndex = if skinned then 4 else 3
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
		stroke.Enabled = true
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = Theme.Ink
		stroke.Thickness = Theme.StrokePx
		stroke.Enabled = not skinned
	end)

	button.Parent = parent
	return {
		button = button,
		face = face,
		base = base,
		label = label,
		stroke = stroke,
		setColor = function(c: Color3)
			face.BackgroundColor3 = c -- also retints the skin (BackgroundColor3 listener)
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
	if Widgets.hasSkin() then
		-- Sunken track (dark top edge) and a textured fill: shading, stripes and a shine band.
		local sink = Widgets.frame(frame, "Sink", UDim2.fromScale(1, 0.5), nil, Theme.Ink)
		sink.BackgroundTransparency = 0.4
		Widgets.corner(sink, 0.5)
		local fade = Instance.new("UIGradient")
		fade.Rotation = 90
		fade.Transparency = NumberSequence.new(0, 1)
		fade.Parent = sink
		sink.ZIndex = 1
		trail.ZIndex = 1
		fill.ZIndex = 2
		Widgets.shade(fill)
		local stripes = Widgets.stripes(fill, 0.8, 2)
		if stripes then
			stripes.Position = UDim2.fromOffset(8, 2)
			stripes.Size = UDim2.new(1, -16, 1, -4)
		end
		local shine = Widgets.frame(fill, "Shine", UDim2.new(1, -12, 0.28, 0), UDim2.new(0, 6, 0.1, 0), Theme.White)
		shine.BackgroundTransparency = 0.55
		shine.ZIndex = 2
		Widgets.corner(shine, 0.5)
	end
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
	-- "Base" lets a panel keep a fit-to-screen scale (Roblox applies one UIScale per object).
	local base = uiScale:GetAttribute("Base")
	local rest = if type(base) == "number" then base else 1
	uiScale.Scale = rest * (1 + (amount or 0.2))
	TweenService:Create(uiScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = rest })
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
