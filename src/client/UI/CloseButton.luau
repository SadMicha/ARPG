--!strict
-- The red X (UI_STYLE §1.12, measured on banner-closeup.jpg), shared by every window, card and
-- dialog so they all match: a square tile with the sampled stepped coral face and stripes, a solid
-- light-coral rim on the top, left and right sides, a 4 pt light line over a 12% maroon band, and a
-- white X glyph (43% of the tile) with a round black stroke. No bevel, no outer shadow.
--
--   local x = CloseButton.new(panel, { size = 76, outlinePx = UI.Arcade.outlinePx })
--   x.button.Position = UDim2.new(1, -76, 0, 0)
--   x.resize(60) -- e.g. a lower banner on phones
--   trove:Connect(x.button.Activated, close)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
-- Font size as a share of the tile: Montserrat's capital X is ~70% of the font size, so 0.61
-- gives the reference's white X at 43% of the tile height.
local GLYPH = 0.61
local GLYPH_STROKE = 0.085 -- of the font size, round joins

local CloseButton = {}

export type Options = {
	size: number, -- tile side in points (square, like the reference)
	outlinePx: number?, -- Ink outline (default: the window outline)
	name: string?,
}

export type CloseButton = {
	button: TextButton,
	toy: Widgets.ToyButton,
	resize: (size: number) -> (),
}

function CloseButton.new(parent: Instance, opts: Options): CloseButton
	local size = opts.size
	local toy = Widgets.toyButton(
		parent,
		opts.name or "Close",
		UDim2.fromOffset(size, size),
		nil,
		Theme.Danger,
		"X",
		math.floor(size * GLYPH),
		false
	)
	toy.setVariant("red")
	local function paintFace()
		toy.gradient.Color = Theme.headerSequence("close")
	end
	paintFace()
	Widgets.onRepaint(toy.button, function()
		task.defer(paintFace)
	end)
	toy.setFlat(opts.outlinePx or A.outlinePx)
	toy.button.ZIndex = 5

	-- Built like the banner, not like the other buttons: no bevel, the band's light line shown.
	local bevel = toy.face:FindFirstChild("Bevel")
	if bevel then
		bevel:Destroy()
	end
	toy.band.line.Visible = true
	toy.band.frame.Size = UDim2.new(1, 0, A.headerBandRatio, A.headerBandLinePx)
	toy.band.line.Size = UDim2.new(1, 0, 0, A.headerBandLinePx)
	local stripes = Widgets.stripes(toy.face, A.stripeTransparencyBright)
	stripes.ZIndex = toy.band.frame.ZIndex - 1

	-- The solid rim on the top, left and right sides, down to the band's light line (a stroke on a
	-- frame inset by its own width fills the outer rim of the face).
	local rimPx = A.headerRimPx
	local rim = Widgets.frame(
		toy.face,
		"Rim",
		UDim2.new(1, -2 * rimPx, 1 - A.headerBandRatio, -A.headerBandLinePx - rimPx),
		UDim2.fromOffset(rimPx, rimPx)
	)
	rim.ZIndex = toy.band.frame.ZIndex
	local rimStroke = Widgets.stroke(rim, rimPx, Theme.Arcade.CloseRim, 0)
	rimStroke.LineJoinMode = Enum.LineJoinMode.Miter

	local glyphStroke = toy.label:FindFirstChildOfClass("UIStroke")
	local function resize(newSize: number)
		toy.button.Size = UDim2.fromOffset(newSize, newSize)
		Widgets.fit(toy.label, math.floor(newSize * GLYPH))
		if glyphStroke then
			glyphStroke.Thickness = math.max(2, newSize * GLYPH * GLYPH_STROKE)
			glyphStroke.LineJoinMode = Enum.LineJoinMode.Round
		end
	end
	resize(size)

	return { button = toy.button, toy = toy, resize = resize }
end

return CloseButton
