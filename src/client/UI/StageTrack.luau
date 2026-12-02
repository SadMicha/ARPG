--!strict
-- StageTrack (UI_STYLE §4, §5): the room or floor track at the top center of a run. A small round node
-- for the previous step · · · a big node for the current one · · · a small node for the next, each
-- with its number underneath. The first step hides the left node, the last hides the right one.
--
--   local track = StageTrack.new(canvas, { name = "Rooms", position = UDim2.new(0.5, 0, 0, 12) })
--   track.set(3, 6)                         -- room 3 of 6 (shows 2 · 3 · 4)
--   track.setIcons("room", "skull", "room")  -- icons of the prev / current / next nodes

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local A = UI.Arcade
local CFG = A.stageTrack

local StageTrack = {}

export type Options = {
	name: string,
	position: UDim2?, -- the track is anchored at its top center
	icons: { string }?, -- prev / current / next icons (default "room")
}

export type StageTrack = {
	root: Frame,
	set: (current: number, total: number?) -> (), -- total nil = endless (Prism Climb floors)
	setIcons: (prev: string, current: string, next: string) -> (),
	-- Fits the track into `maxWidth` points: hides the dots when the full track is too wide, then
	-- scales down (never below the text floor). Returns the width it now takes.
	fit: (maxWidth: number) -> number,
}

type Node = { root: Frame, icon: Widgets.IconView, number: TextLabel }

local function node(parent: Instance, name: string, px: number, numberPx: number, order: number): Node
	local holder = Widgets.frame(parent, name, UDim2.fromOffset(px, px + numberPx * 0.6))
	holder.LayoutOrder = order
	-- Round node, as in the reference stage track (UI_STYLE v3: the references win).
	local circle = Widgets.frame(holder, "Circle", UDim2.fromOffset(px, px), nil, Color3.new(1, 1, 1))
	Widgets.corner(circle, 0.5)
	Widgets.outline(circle, px < CFG.bigNode)
	Widgets.fill(circle, { top = Theme.Arcade.SlateTop, bottom = Theme.Arcade.SlateBottom })
	-- A white ring just inside the Ink outline (a slightly smaller frame carries it).
	local inner = Widgets.frame(circle, "Inner", UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4))
	Widgets.corner(inner, 0.5)
	Widgets.stroke(inner, if px >= CFG.bigNode then 4 else 3, Theme.Text, 0.15)
	local icon = Widgets.icon(circle, "Icon", "room", math.floor(px * 0.5), UDim2.fromScale(0.7, 0.7))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.5)
	local number = Widgets.label(
		holder,
		"Number",
		"",
		numberPx,
		UDim2.new(1, 24, 0, numberPx + 4),
		UDim2.fromOffset(-12, px - numberPx * 0.45),
		true
	)
	number.TextWrapped = false
	number.ZIndex = 3
	return { root = holder, icon = icon, number = number }
end

local function dots(parent: Instance, name: string, order: number): Frame
	local row = Widgets.frame(parent, name, UDim2.fromOffset(CFG.dots * 12, CFG.smallNode))
	row.LayoutOrder = order
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 4)
	list.Parent = row
	for i = 1, CFG.dots do
		local dot = Widgets.frame(row, "Dot" .. i, UDim2.fromOffset(7, 7), nil, Theme.Text)
		Widgets.corner(dot, 0.5)
		Widgets.stroke(dot, 1.5)
	end
	return row
end

function StageTrack.new(parent: Instance?, opts: Options): StageTrack
	local height = CFG.bigNode + CFG.bigNumberPx
	local root = Widgets.frame(parent, opts.name, UDim2.fromOffset(0, height), opts.position)
	root.AnchorPoint = Vector2.new(0.5, 0)
	root.AutomaticSize = Enum.AutomaticSize.X
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Top
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, CFG.gap)
	list.Parent = root

	local prev = node(root, "Prev", CFG.smallNode, CFG.numberPx, 1)
	local leftDots = dots(root, "LeftDots", 2)
	local cur = node(root, "Current", CFG.bigNode, CFG.bigNumberPx, 3)
	local rightDots = dots(root, "RightDots", 4)
	local nxt = node(root, "Next", CFG.smallNode, CFG.numberPx, 5)
	-- Small nodes sit level with the big node's middle.
	local drop = math.floor((CFG.bigNode - CFG.smallNode) / 2)
	for _, n in { prev, nxt } do
		(n.root:FindFirstChild("Circle") :: Frame).Position = UDim2.fromOffset(0, drop)
		n.number.Position = UDim2.fromOffset(-12, drop + CFG.smallNode - CFG.numberPx * 0.45)
	end
	for _, row in { leftDots, rightDots } do
		row.Size = UDim2.fromOffset(CFG.dots * 12, CFG.bigNode)
	end

	local icons = opts.icons or { "room", "room", "room" }
	local function setIcons(a: string, b: string, c: string)
		prev.icon.set(a)
		cur.icon.set(b)
		nxt.icon.set(c)
	end
	setIcons(icons[1] or "room", icons[2] or "room", icons[3] or "room")

	local scale = Instance.new("UIScale")
	scale.Parent = root
	local compact = false
	local hasPrev, hasNext = false, true

	local function width(): number
		local n, w = 0, 0
		local function add(px: number)
			n += 1
			w += px
		end
		add(CFG.bigNode)
		if hasPrev then
			add(CFG.smallNode)
			if not compact then
				add(CFG.dots * 12)
			end
		end
		if hasNext then
			add(CFG.smallNode)
			if not compact then
				add(CFG.dots * 12)
			end
		end
		-- The numbers under the small nodes overhang their node by 12 pt on each side.
		return w + math.max(0, n - 1) * CFG.gap + 24
	end

	local function applyVisibility()
		prev.root.Visible = hasPrev
		leftDots.Visible = hasPrev and not compact
		nxt.root.Visible = hasNext
		rightDots.Visible = hasNext and not compact
	end

	-- Smallest scale that keeps the small numbers at the minimum text size.
	local minScale = math.min(1, UI.MinTextPx.phone / CFG.numberPx)
	local function fit(maxWidth: number): number
		compact = false
		local w = width()
		if w > maxWidth then
			compact = true
			w = width()
		end
		local s = math.clamp(maxWidth / w, minScale, 1)
		scale.Scale = s
		applyVisibility()
		return w * s
	end

	local shown = -1
	local function set(current: number, total: number?)
		hasPrev = current > 1
		hasNext = total == nil or current < total
		applyVisibility()
		prev.number.Text = tostring(current - 1)
		cur.number.Text = tostring(current)
		nxt.number.Text = tostring(current + 1)
		if shown >= 0 and current ~= shown then
			Widgets.pop(cur.root, 0.15)
		end
		shown = current
	end
	set(1, nil)

	return { root = root, set = set, setIcons = setIcons, fit = fit }
end

return StageTrack
