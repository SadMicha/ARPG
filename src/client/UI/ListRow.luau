--!strict
-- ListRow (UI_STYLE §1.13, §6): one list row like quests.png's (Daily Goals, Leaderboard, Party,
-- Settings, the Forge list, Inspect's gear list): the Ink outline, the even blue face with darker
-- ends, soft stripes, a 3 pt light rim, a dark bottom band and a claimed dim (CardFace "row").
-- `variant` "green" / "purple" / "red" / "slate" paints the card colors on the row's anatomy (the
-- Leaderboard's "you" and top-three rows). Content goes at ZIndex 3+; the dim covers it at 10.
--
--   local row = ListRow.new(list, { name = "Row1", size = UDim2.new(1, -8, 0, 96) })
--   row.setDim(goal.claimed)

local CardFace = require(script.Parent.CardFace)
local Widgets = require(script.Parent.Widgets)

local ListRow = {}

export type Options = {
	name: string,
	size: UDim2,
	position: UDim2?,
	variant: string?, -- default "row"
	layoutOrder: number?,
}

export type ListRow = {
	root: Frame,
	face: CardFace.CardFace,
	dim: Frame,
	setVariant: (variant: string) -> (),
	setDim: (on: boolean) -> (),
	setHighlight: (on: boolean) -> (), -- the "you" frame just outside the outline (like RewardCard's)
}

function ListRow.new(parent: Instance?, opts: Options): ListRow
	local root = Widgets.frame(parent, opts.name, opts.size, opts.position, Color3.new(1, 1, 1))
	root.LayoutOrder = opts.layoutOrder or 0
	return ListRow.apply(root, opts.variant)
end

-- Paints the row look on an existing frame (its Ink outline is kept or added).
function ListRow.apply(root: Frame, variant: string?): ListRow
	local face = CardFace.apply(root, variant or "row", "row")
	local highlight: Frame? = nil
	return {
		root = root,
		face = face,
		dim = face.dim,
		setVariant = face.setVariant,
		setDim = face.setDim,
		setHighlight = function(on: boolean)
			if on and highlight == nil then
				highlight = CardFace.highlight(root)
			end
			if highlight then
				highlight.Visible = on == true
			end
		end,
	}
end

return ListRow
