--!strict
-- Tabs (UI_STYLE §4): a row of chunky square tabs; the active one is green, the others grey. Each
-- tab is an ArcadeButton (one gradient face in one Ink outline, no lip, shadow or second ring) with
-- an optional icon and a "!" badge. Besides the color, inactive tabs dim their label and icon, so
-- the active tab never relies on hue alone (05 §7). Selecting fires onChanged listeners.
--
--   local tabs = Tabs.new(menu.body, { name = "Tabs", tabs = { { id = "bag", text = Text.get("bag") },
--       { id = "stash", text = Text.get("stash") } }, selected = "bag" })
--   tabs.onChanged(function(id) showPage(id) end)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Widgets = require(script.Parent.Widgets)
local ArcadeButton = require(script.Parent.ArcadeButton)

local CFG = UI.Arcade.tabs
local MAX_TAB_WIDTH = 240
local INACTIVE_TEXT = 0.3 -- label/icon transparency of an inactive tab (a non-color cue)

local Tabs = {}

export type TabDef = { id: string, text: string, icon: string? }

export type Options = {
	name: string,
	tabs: { TabDef },
	selected: string?, -- default: the first tab
	size: UDim2?, -- default: full width, UI.Arcade.tabs.height tall
	position: UDim2?,
}

export type Tabs = {
	root: Frame,
	buttons: { [string]: ArcadeButton.ArcadeButton },
	select: (id: string) -> (), -- also fires onChanged when the tab changes
	selected: () -> string,
	onChanged: (fn: (id: string) -> ()) -> () -> (),
	setBadge: (id: string, on: boolean) -> (),
	setText: (id: string, text: string) -> (),
}

function Tabs.new(parent: Instance?, opts: Options): Tabs
	local root = Widgets.frame(parent, opts.name, opts.size or UDim2.new(1, 0, 0, CFG.height), opts.position)
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.Padding = UDim.new(0, CFG.gap)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Parent = root

	local n = math.max(1, #opts.tabs)
	local buttons: { [string]: ArcadeButton.ArcadeButton } = {}
	local listeners: { (string) -> () } = {}
	local current = opts.selected or (opts.tabs[1] and opts.tabs[1].id) or ""

	local function paint()
		for id, b in buttons do
			local active = id == current
			b.setVariant(if active then "green" else "grey")
			local alpha = if active then 0 else INACTIVE_TEXT
			b.label.TextTransparency = alpha
			local icon = b.toy.face:FindFirstChild("Icon")
			if icon then
				for _, part in icon:GetChildren() do
					if part:IsA("TextLabel") then
						part.TextTransparency = alpha
					elseif part:IsA("ImageLabel") then
						part.ImageTransparency = alpha
					end
				end
			end
		end
	end

	local function selectTab(id: string)
		if buttons[id] == nil or id == current then
			return
		end
		current = id
		paint()
		for _, fn in table.clone(listeners) do
			task.spawn(fn, id)
		end
	end

	for i, def in opts.tabs do
		local b = ArcadeButton.new(root, {
			name = "Tab_" .. def.id,
			size = UDim2.new(1 / n, -CFG.gap, 1, 0),
			variant = "grey",
			text = def.text,
			textPx = CFG.textPx,
			icon = def.icon,
		})
		b.button.LayoutOrder = i
		local cap = Instance.new("UISizeConstraint")
		cap.MaxSize = Vector2.new(MAX_TAB_WIDTH, math.huge)
		cap.MinSize = Vector2.new(math.min(CFG.minWidth, MAX_TAB_WIDTH), 0)
		cap.Parent = b.button
		buttons[def.id] = b
		b.button.Activated:Connect(function()
			selectTab(def.id)
		end)
	end
	paint()

	return {
		root = root,
		buttons = buttons,
		select = selectTab,
		selected = function(): string
			return current
		end,
		onChanged = function(fn: (string) -> ()): () -> ()
			table.insert(listeners, fn)
			return function()
				local i = table.find(listeners, fn)
				if i then
					table.remove(listeners, i)
				end
			end
		end,
		setBadge = function(id: string, on: boolean)
			local b = buttons[id]
			if b then
				b.badge.set(on)
			end
		end,
		setText = function(id: string, text: string)
			local b = buttons[id]
			if b then
				b.setText(text)
			end
		end,
	}
end

return Tabs
