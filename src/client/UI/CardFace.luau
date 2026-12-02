--!strict
-- CardFace (UI_STYLE §1.13): the measured card / list-row anatomy painted on any frame, the one
-- look behind RewardCard and ListRow (and any card-like panel). Inside one Ink outline: the face's
-- multi-stop gradient (a card's middle column, or the row's even blue), soft wide stripes, the
-- darker sides (cards) or ends (rows), a dark band along the bottom, a solid light rim, and a
-- claimed dim over face and rim. Colors follow the color-blind preset (green turns teal).
--
--   local face = CardFace.apply(frame, "purple", "card")
--   face.setVariant("green"); face.setDim(true)
--
-- Layers: stripes ZIndex 0, shade and band 1, rim 2; put content at ZIndex 3+. The dim sits at
-- `dimZ` (default 10, over the content, like the references' claimed cards and rows).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CARD = A.CardFaces
local ROW = A.Row

local CardFace = {}

export type Kind = "card" | "row"

export type CardFace = {
	gradient: UIGradient, -- the face (on the frame itself)
	rim: UIStroke,
	dim: Frame, -- the claimed / locked dim (hidden by default)
	setVariant: (variant: string) -> (), -- "green" | "purple" | "red" | "slate" | "row"
	setDim: (on: boolean) -> (),
	variant: () -> string,
}

-- The "today" / "best" / "you" frame (daily-rewards.png Day 2): highlightPx wide in the Highlight
-- color, with highlightGapPx of window body between it and the Ink outline. A Border stroke grows
-- outward from its frame, so the frame is `root` plus the outline and the gap on every side. It
-- reaches outlinePx + highlightGapPx + highlightPx outside `root` (CardFace.highlightReach).
CardFace.highlightReach = A.outlinePx + CARD.highlightGapPx + CARD.highlightPx

function CardFace.highlight(root: GuiObject, zIndex: number?): Frame
	local out = A.outlinePx + CARD.highlightGapPx
	local frame = Widgets.frame(root, "Highlight", UDim2.new(1, 2 * out, 1, 2 * out), UDim2.fromOffset(-out, -out))
	frame.ZIndex = zIndex or 12
	frame.Active = false
	local stroke = Widgets.stroke(frame, CARD.highlightPx, Theme.Arcade.Highlight)
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	return frame
end

function CardFace.apply(root: GuiObject, variant: string?, kind: Kind?, dimZ: number?): CardFace
	local isRow = kind == "row"
	local current = variant or (if isRow then "row" else "slate")
	local rimPx = if isRow then ROW.rimPx else CARD.rimPx
	if root:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(root)
	end
	local gradient = Widgets.fill(root, { top = Theme.Arcade.SlateTop, bottom = Theme.Arcade.SlateBottom })
	local old = root:FindFirstChild("Stripes")
	if old then
		old:Destroy()
	end
	Widgets.stripes(root, if isRow then ROW.stripeTransparency else CARD.stripeTransparency, nil, Widgets.SoftStripes)

	if isRow then
		-- Even across, darker only at the very ends (quests.png).
		local ends = Widgets.frame(root, "EndShade", UDim2.fromScale(1, 1), nil, Color3.new())
		ends.ZIndex = 1
		ends.Active = false
		local points = table.create(#ROW.endShade)
		for i, k in ROW.endShade do
			points[i] = NumberSequenceKeypoint.new(k[1], 1 - k[2])
		end
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new(points)
		g.Parent = ends
	else
		-- The middle about 1.6x brighter than the sides (daily-rewards.png, playtime-rewards.png).
		Widgets.sideShade(root, CARD.edgeX, CARD.edgeBands, 1)
	end

	local bandPx = if isRow then ROW.bandPx else CARD.bandPx
	local band = Widgets.frame(
		root,
		"BottomBand",
		UDim2.new(1, -2 * rimPx, 0, bandPx),
		UDim2.new(0, rimPx, 1, -rimPx),
		Color3.new()
	)
	band.AnchorPoint = Vector2.new(0, 1)
	band.BackgroundTransparency = CARD.bandTransparency
	band.ZIndex = 1
	band.Active = false

	local rimFrame, rim = Widgets.rim(root, rimPx)
	rimFrame.ZIndex = 2

	local dim = Widgets.frame(root, "Dim", UDim2.fromScale(1, 1), nil, Color3.new())
	dim.BackgroundTransparency = if isRow then ROW.dimTransparency else CARD.dimTransparency
	dim.ZIndex = dimZ or 10
	dim.Active = false
	dim.Visible = false

	local function paint()
		local face, rimColor = Theme.cardFace(current)
		gradient.Color = face
		rim.Color = rimColor
	end
	paint()
	Widgets.onRepaint(root, paint)

	return {
		gradient = gradient,
		rim = rim,
		dim = dim,
		setVariant = function(v: string)
			current = v
			paint()
		end,
		setDim = function(on: boolean)
			dim.Visible = on == true
		end,
		variant = function(): string
			return current
		end,
	}
end

return CardFace
