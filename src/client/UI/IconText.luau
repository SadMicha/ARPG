--!strict
-- "Icon + text" in one TextLabel: the Glyphs image sits just left of the text (it follows the
-- label's TextXAlignment and the text's real width), so gold amounts, titles and prompts never
-- need an emoji inside the string. Falls back to "<emoji> text" while the image id is 0.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AssetIds = require(Shared.Assets.AssetIds)

local Glyphs = require(script.Parent.Glyphs)
local Scale = require(script.Parent.Scale)

local IconText = {}

local GAP = 4 -- px between the icon and the text
local ICON_RATIO = 1.25 -- icon size relative to TextSize

type State = {
	image: ImageLabel,
	pad: UIPadding,
	basePad: UDim,
	ownPad: boolean,
	active: boolean,
	conns: { RBXScriptConnection },
}

local states: { [TextLabel]: State } = setmetatable({}, { __mode = "k" }) :: any

local function imageFor(action: string?): string?
	local key = if action then Glyphs.ImageKey[action] else nil
	return if key then AssetIds.content((AssetIds.Images :: any)[key]) else nil
end

local function layout(label: TextLabel, st: State)
	if not st.active then
		st.image.Visible = false
		st.pad.PaddingLeft = st.basePad
		return
	end
	local px = math.floor(label.TextSize * ICON_RATIO + 0.5)
	local push = px + GAP
	-- TextBounds is in screen pixels after UIScale; positions here are in unscaled points.
	local tb = label.TextBounds.X / Scale.of(label)
	st.image.Visible = true
	st.image.Size = UDim2.fromOffset(px, px)
	st.image.ZIndex = label.ZIndex
	local align = label.TextXAlignment
	if align == Enum.TextXAlignment.Right then
		st.pad.PaddingLeft = st.basePad
		st.image.Position = UDim2.new(1, -tb - push, 0.5, 0)
	elseif align == Enum.TextXAlignment.Left then
		st.pad.PaddingLeft = UDim.new(st.basePad.Scale, st.basePad.Offset + push)
		st.image.Position = UDim2.new(0, -push, 0.5, 0)
	else
		st.pad.PaddingLeft = UDim.new(st.basePad.Scale, st.basePad.Offset + push)
		st.image.Position = UDim2.new(0.5, -tb / 2 - push, 0.5, 0)
	end
end

local function stateFor(label: TextLabel): State
	local st = states[label]
	if st then
		return st
	end
	local pad = label:FindFirstChildOfClass("UIPadding")
	local own = pad == nil
	if pad == nil then
		local made = Instance.new("UIPadding")
		made.Name = "IconTextPad"
		made.Parent = label
		pad = made
	end
	assert(pad, "unreachable")
	local image = Instance.new("ImageLabel")
	image.Name = "LeadIcon"
	image.AnchorPoint = Vector2.new(0, 0.5)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Fit
	image.Visible = false
	image.Parent = label
	local created: State = {
		image = image,
		pad = pad,
		basePad = pad.PaddingLeft,
		ownPad = own,
		active = false,
		conns = {},
	}
	states[label] = created
	local function relayout()
		layout(label, created)
	end
	for _, prop in { "TextBounds", "TextSize", "TextXAlignment", "ZIndex" } do
		table.insert(created.conns, label:GetPropertyChangedSignal(prop):Connect(relayout))
	end
	table.insert(
		created.conns,
		label.Destroying:Connect(function()
			for _, c in created.conns do
				c:Disconnect()
			end
			states[label] = nil
		end)
	)
	return created
end

-- Shows the icon for Glyphs.ActionIcon key `action` before `text`. Pass nil/"" for text only.
-- Always set the text through this function on a label that has (or had) an icon.
function IconText.set(label: TextLabel, action: string?, text: string)
	local content = imageFor(action)
	if content == nil then
		local st = states[label]
		if st then
			st.active = false
			layout(label, st)
		end
		local emoji = if action and action ~= "" then Glyphs.ActionIcon[action] or action else nil
		label.Text = if emoji and text ~= "" then emoji .. " " .. text elseif emoji then emoji else text
		return
	end
	local st = stateFor(label)
	st.image.Image = content
	st.active = true
	label.Text = text
	layout(label, st)
end

-- Fades the text and any icon image inside `label` (Widgets.setIcon's IconImage, our LeadIcon).
function IconText.fade(label: TextLabel, transparency: number)
	label.TextTransparency = transparency
	for _, child in label:GetChildren() do
		if child:IsA("ImageLabel") and (child.Name == "IconImage" or child.Name == "LeadIcon") then
			child.ImageTransparency = transparency
		end
	end
end

-- Text only (removes the icon).
function IconText.clear(label: TextLabel, text: string)
	IconText.set(label, nil, text)
end

return IconText
