--!strict
-- Badge (UI_STYLE §1.6, §4): a red circle with a white "!" (or a number) on the top-right corner
-- of anything that has something new. It bobs gently with a looping tween (no per-frame Lua);
-- Reduced Motion stops the bob and keeps the badge still.
--
--   local badge = Badge.new(tile.root)        -- "!" badge, hidden until shown
--   badge.set(true)                           -- or badge.setCount(3)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local CFG = UI.Arcade.badge

local Badge = {}

export type Options = {
	size: number?, -- diameter in phone points (default UI.Arcade.badge.size)
	text: string?, -- default "!"
	anchor: Vector2?, -- where on the parent the badge center sits (default top-right corner)
	visible: boolean?, -- default false
}

export type Badge = {
	root: Frame, -- holder positioned on the parent's corner (the bob moves the circle inside it)
	circle: Frame,
	label: TextLabel,
	set: (visible: boolean) -> (),
	setCount: (n: number) -> (), -- 0 hides; 1..99 shows the number; more shows "99+"
	setText: (text: string) -> (),
	isVisible: () -> boolean,
}

-- Live bobbing badges (weak keys: a destroyed badge drops out on its own).
local bobs: { [Frame]: Tween } = setmetatable({}, { __mode = "k" }) :: any
-- Shown badges, bobbing or not: a badge shown while Reduced Motion was on starts bobbing when it
-- is turned off again.
local shownCircles: { [Frame]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function bobInfo(): TweenInfo
	return TweenInfo.new(CFG.bobSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
end

local function startBob(circle: Frame)
	if Widgets.isReducedMotion() or bobs[circle] then
		return
	end
	circle.Position = UDim2.fromOffset(0, 0)
	local tween = TweenService:Create(circle, bobInfo(), { Position = UDim2.fromOffset(0, -CFG.bobPx) })
	bobs[circle] = tween
	tween:Play()
end

local function stopBob(circle: Frame)
	local tween = bobs[circle]
	if tween then
		tween:Cancel()
		bobs[circle] = nil
	end
	circle.Position = UDim2.fromOffset(0, 0)
end

Widgets.onReducedMotionChanged(function(on: boolean)
	if on then
		for circle, tween in bobs do
			tween:Cancel()
			circle.Position = UDim2.fromOffset(0, 0)
		end
		return
	end
	for circle in shownCircles do
		local tween = bobs[circle]
		if tween then
			tween:Play()
		else
			startBob(circle)
		end
	end
end)

function Badge.new(parent: GuiObject, opts: Options?): Badge
	local o: Options = opts or {}
	local size = o.size or CFG.size
	local anchor = o.anchor or Vector2.new(1, 0)
	local root = Widgets.frame(parent, "Badge", UDim2.fromOffset(size, size))
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.new(anchor.X, -math.floor(size * 0.15), anchor.Y, math.floor(size * 0.15))
	root.ZIndex = 20

	local circle = Widgets.frame(root, "Circle", UDim2.fromScale(1, 1), nil, Theme.Arcade.Badge)
	circle.ZIndex = 20
	Widgets.corner(circle, 0.5)
	Widgets.outline(circle, true)
	Widgets.shade(circle)
	local label = Widgets.label(
		circle,
		"Mark",
		o.text or "!",
		math.floor(CFG.textPx * size / CFG.size),
		UDim2.fromScale(1, 1),
		nil,
		true
	)
	label.ZIndex = 21
	label.TextWrapped = false
	Widgets.fit(label, label.TextSize)

	local shown = false
	local function set(visible: boolean)
		shown = visible == true
		root.Visible = shown
		if shown then
			shownCircles[circle] = true
		else
			shownCircles[circle] = nil
		end
		if shown then
			startBob(circle)
		else
			stopBob(circle)
		end
	end
	root.Destroying:Connect(function()
		shownCircles[circle] = nil
		stopBob(circle)
	end)
	-- "99+" does not fit a circle at the text floor: the badge widens into a pill for 3+ characters.
	local function fitText()
		local wide = utf8.len(label.Text) or #label.Text
		root.Size = UDim2.fromOffset(if wide >= 3 then math.floor(size * 1.5) else size, size)
	end
	set(o.visible == true)

	return {
		root = root,
		circle = circle,
		label = label,
		set = set,
		setCount = function(n: number)
			if n <= 0 then
				set(false)
				return
			end
			label.Text = if n > 99 then "99+" else tostring(math.floor(n))
			fitText()
			set(true)
		end,
		setText = function(text: string)
			label.Text = text
			fitText()
		end,
		isVisible = function(): boolean
			return shown
		end,
	}
end

return Badge
