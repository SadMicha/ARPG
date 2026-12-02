--!strict
-- The one window shell every station screen uses (05 §5 menu rule, UI_STYLE §4 "Window"): the
-- measured WindowBody (UI_STYLE §1.13), a blue striped title banner with a big tilted icon over its left end, the title,
-- an optional right status line (such as the Gold balance, value in gold) and a red square X flush right
-- at banner height. Full-screen on phones, a centered window elsewhere, Esc / B to close, never
-- pauses, and a red pulsing edge while enemies are within UI.EnemyNearWarning studs. Controllers
-- build their content into `body` and get open/close bookkeeping (an `openTrove` cleaned on every
-- close).

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Scale = require(script.Parent.Scale)
local CloseButton = require(script.Parent.CloseButton)
local WindowBody = require(script.Parent.WindowBody)
local Glyphs = require(script.Parent.Glyphs)

local WIN = UI.Arcade.window
local PAD = WIN.pad
local HEADER = WIN.bannerPx
local HEADER_COMPACT = WIN.bannerCompactPx
local CORNER_PX = UI.Arcade.corner.window
local BODY_GAP = WIN.bodyGap
-- The reference X is square: as wide as the banner is tall (measured on banner-closeup.jpg).
local CLOSE_WIDE = 1
local function closeWidth(h: number): number
	return math.max(UI.MenuCloseButton, math.floor(h * CLOSE_WIDE + 0.5))
end
local CLOSE = closeWidth(HEADER)
local ICON = WIN.iconPx
local MENU_ATTR = "ShardfallMenu"
local PHONE_MARGIN = WIN.phoneMargin -- full-screen windows on phones (05 §5)
local DESKTOP_MARGIN = 8 -- a non-phone screen too small for the window keeps this edge
local ENEMY_CHECK = 0.25
local OUTLINE = UI.Arcade.outlinePx

local Menu = {}

export type Options = {
	name: string,
	title: string,
	displayOrder: number,
	width: number, -- preferred panel size in phone points (centered panel)
	height: number,
	controller: (name: string) -> any, -- registry lookup (EntityRenderer, InputController, Audio)
	icon: string?, -- Glyphs key or emoji for the big tilted banner icon (none = title starts at the edge)
}

export type Menu = {
	gui: ScreenGui,
	canvas: Frame,
	panel: Frame,
	body: Frame, -- content area under the header (fills the panel minus padding)
	title: TextLabel,
	closeToy: Widgets.ToyButton,
	banner: Frame, -- the blue title banner (ZIndex 1; put extra banner content at ZIndex 4+)
	status: TextLabel, -- right status line (RichText); set it with setStatus
	openTrove: Trove.Trove, -- cleaned on every close
	open: () -> boolean, -- false if it was already open
	close: () -> (),
	isOpen: () -> boolean,
	isCompact: () -> boolean, -- phone-sized: panel fills the screen
	onClosed: (fn: () -> ()) -> () -> (),
	onLayout: (fn: (compact: boolean) -> ()) -> () -> (),
	setStatus: (prefix: string?, value: string?) -> (), -- prefix + gold value (never a countdown); nil hides it
	setIcon: (icon: string?) -> (), -- Glyphs key or emoji; nil removes the banner icon
	headerPx: () -> number, -- the banner height right now (smaller on phones, UI.Arcade.window)
	destroy: () -> (),
}

-- `trove` owns the ScreenGui and the static connections; the menu cleans its open work itself.
function Menu.new(opts: Options, trove: Trove.Trove): Menu
	local gui, canvas, stopScale = Widgets.screenGui(opts.name, opts.displayOrder)
	gui.Enabled = false
	trove:Add(stopScale)
	trove:Add(gui)

	-- The backdrop sinks taps so the world is not clicked through the menu.
	local backdrop = Widgets.frame(canvas, "Backdrop", UDim2.fromScale(1, 1), nil, Theme.Ink)
	backdrop.BackgroundTransparency = 0.45
	backdrop.Active = true

	-- The measured window body (prestige.png, UI_STYLE §1.13): the same as the dialogs'.
	local panel = Widgets.frame(canvas, "Panel", UDim2.fromOffset(opts.width, opts.height), nil, Theme.Panel)
	local windowBody = WindowBody.apply(panel, HEADER)
	local panelStroke = panel:FindFirstChildOfClass("UIStroke") :: UIStroke
	panel.Active = true
	gui:SetAttribute(MENU_ATTR, true) -- HUD toasts move out of the way while any menu is open
	local banner = Widgets.windowChrome(panel, HEADER, CORNER_PX)

	-- Big icon over the banner's left end, tilted like a sticker (UI_STYLE §1.4).
	local icon =
		Widgets.icon(panel, "BannerIcon", opts.icon or "", math.floor(ICON * 0.8), UDim2.fromOffset(ICON, ICON))
	icon.root.Rotation = WIN.iconTilt
	icon.root.ZIndex = 6
	icon.text.ZIndex = 6
	icon.image.ZIndex = 6
	local hasIcon = opts.icon ~= nil and opts.icon ~= ""
	icon.root.Visible = hasIcon

	local title = Widgets.label(panel, "Title", opts.title, WIN.titlePx, UDim2.new(1, 0, 0, HEADER), nil, true)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextWrapped = false
	title.ZIndex = 4
	Widgets.fit(title, title.TextSize)

	local status = Widgets.label(panel, "Status", "", WIN.statusPx, UDim2.new(0.45, 0, 0, HEADER), nil, true)
	status.TextXAlignment = Enum.TextXAlignment.Right
	status.TextWrapped = false
	status.RichText = true
	status.ZIndex = 4
	status.Visible = false
	Widgets.fit(status, status.TextSize)
	-- An icon key as the status prefix ("gold", "power", "clock") draws the icon (image or emoji)
	-- just left of the drawn value, so a coin is a picture, never a font glyph.
	local statusIcon =
		Widgets.icon(panel, "StatusIcon", "gold", WIN.statusPx, UDim2.fromOffset(WIN.statusPx + 6, WIN.statusPx + 6))
	statusIcon.root.AnchorPoint = Vector2.new(1, 0.5)
	statusIcon.root.ZIndex = 4
	statusIcon.image.ZIndex = 4
	statusIcon.text.ZIndex = 4
	statusIcon.root.Visible = false
	local function placeStatusIcon()
		local right = status.AbsolutePosition.X + status.AbsoluteSize.X - panel.AbsolutePosition.X
		local scale = if panel.AbsoluteSize.X > 0 and panel.Size.X.Offset > 0
			then panel.AbsoluteSize.X / panel.Size.X.Offset
			else 1
		local x = (right - status.TextBounds.X) / scale - 6
		statusIcon.root.Position = UDim2.fromOffset(math.floor(x), math.floor(status.Size.Y.Offset / 2))
	end
	status:GetPropertyChangedSignal("TextBounds"):Connect(placeStatusIcon)
	status:GetPropertyChangedSignal("AbsolutePosition"):Connect(placeStatusIcon)
	status:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeStatusIcon)

	-- The red square X built into the banner's right end (UI_STYLE §1.12): the shared CloseButton,
	-- as tall as the banner, sharing its single outline.
	local closeX = CloseButton.new(panel, { size = CLOSE, outlinePx = OUTLINE })
	local closeToy = closeX.toy
	closeToy.button.Position = UDim2.new(1, -CLOSE, 0, 0)

	-- BODY_GAP keeps content off the line under the header banner.
	local body = Widgets.frame(
		panel,
		"Body",
		UDim2.new(1, -PAD * 2, 1, -HEADER - PAD - BODY_GAP),
		UDim2.fromOffset(PAD, HEADER + BODY_GAP)
	)
	body.ZIndex = 2

	-- Banner height, title size, close button and body follow full-screen (phone) mode: phones get
	-- a lower banner and a smaller title so the content keeps its room.
	local headerLine = panel:FindFirstChild("HeaderLine") :: Frame?
	local currentHeader = HEADER
	local function setHeader(h: number, titlePx: number)
		currentHeader = h
		banner.Size = UDim2.new(1, 0, 0, h)
		windowBody.setTop(h)
		if headerLine then
			headerLine.Position = UDim2.fromOffset(0, h)
		end
		closeX.resize(closeWidth(h))
		closeToy.button.Position = UDim2.new(1, -closeWidth(h), 0, 0)
		Widgets.fit(title, titlePx)
		Widgets.fit(status, WIN.statusPx)
		body.Size = UDim2.new(1, -PAD * 2, 1, -h - PAD - BODY_GAP)
		body.Position = UDim2.fromOffset(PAD, h + BODY_GAP)
	end

	-- Title/status/icon placement depends on the icon and on full-screen mode.
	local function placeHeader(isCompact: boolean)
		local h = if isCompact then HEADER_COMPACT else HEADER
		if h ~= currentHeader then
			setHeader(h, if isCompact then WIN.titleCompactPx else WIN.titlePx)
		end
		local close = closeWidth(h)
		local iconSize = if isCompact then h - 4 else ICON
		local iconRight = 0
		if icon.root.Visible then
			icon.root.Size = UDim2.fromOffset(iconSize, iconSize)
			if isCompact then
				icon.root.Position = UDim2.fromOffset(6, 2)
				iconRight = 6 + iconSize
			else
				-- Overhangs the window's top-left corner like the reference windows.
				local x = -math.floor(iconSize * 0.3)
				icon.root.Position = UDim2.fromOffset(x, math.floor((h - iconSize) / 2) - 6)
				iconRight = x + iconSize
			end
		end
		local left = math.max(PAD, iconRight + 8)
		local statusShown = status.Visible
		local right = close + PAD
		status.Size = UDim2.new(0.45, 0, 0, h)
		status.Position = UDim2.new(0.55, -right, 0, 0)
		title.Position = UDim2.fromOffset(left, 0)
		title.Size = if statusShown then UDim2.new(0.55, -left - right - 8, 0, h) else UDim2.new(1, -left - right, 0, h)
	end
	placeHeader(false)

	local openTrove = trove:Extend()
	local isOpenFlag = false
	local compact = false
	local closedListeners: { () -> () } = {}
	local layoutListeners: { (boolean) -> () } = {}
	local actionName = "ShardfallMenuClose_" .. opts.name

	local function playSound(key: string)
		local Audio = opts.controller("AudioController")
		if Audio and Audio.play then
			Audio.play(key)
		end
	end

	local function layout()
		local s = Scale.get()
		local availW = canvas.AbsoluteSize.X / s
		local availH = canvas.AbsoluteSize.Y / s
		local Input = opts.controller("InputController")
		local touch = Input and Input.getInputKind and Input.getInputKind() == "Touch"
		-- Phones (or any screen too small for the panel) get the full-screen menu (05 §5).
		local phone = (touch == true or Scale.isPhone()) and availW < opts.width + 120
		compact = phone or availW < opts.width + 2 * DESKTOP_MARGIN or availH < opts.height + 2 * DESKTOP_MARGIN
		if compact then
			local margin = if phone then PHONE_MARGIN else DESKTOP_MARGIN
			local w = math.max(200, availW - 2 * margin)
			local h = math.max(200, availH - 2 * margin)
			panel.Size = UDim2.fromOffset(w, h)
			panel.Position = UDim2.fromOffset(margin, margin)
		else
			panel.Size = UDim2.fromOffset(opts.width, opts.height)
			panel.Position = UDim2.new(0.5, -opts.width / 2, 0.5, -opts.height / 2)
		end
		placeHeader(compact)
		for _, fn in table.clone(layoutListeners) do
			fn(compact)
		end
	end

	local menu: Menu
	local function close()
		if not isOpenFlag then
			return
		end
		isOpenFlag = false
		openTrove:Clean()
		gui.Enabled = false
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(gui) then
			GuiService.SelectedObject = nil
		end
		for _, fn in table.clone(closedListeners) do
			task.spawn(fn)
		end
	end

	local function startEnemyEdge()
		local acc = 0
		local targets: { any } = {}
		local localPlayer = Players.LocalPlayer
		openTrove:Connect(RunService.Heartbeat, function(dt: number)
			acc += dt
			if acc < ENEMY_CHECK then
				return
			end
			acc = 0
			local near = false
			local Renderer = opts.controller("EntityRenderer")
			local character = localPlayer.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if Renderer and Renderer.getTargets and root and root:IsA("BasePart") then
				local n = Renderer.getTargets(targets)
				local px, pz = root.Position.X, root.Position.Z
				local r2 = UI.EnemyNearWarning * UI.EnemyNearWarning
				for i = 1, n do
					local c = targets[i]
					local dx, dz = c.x - px, c.z - pz
					if dx * dx + dz * dz <= r2 then
						near = true
						break
					end
				end
			end
			panelStroke.Color = if near then Theme.Danger else Theme.Ink
			panelStroke.Thickness = if near then 6 + math.sin(os.clock() * 8) * 2 else OUTLINE
		end)
		openTrove:Add(function()
			panelStroke.Color = Theme.Ink
			panelStroke.Thickness = OUTLINE
		end)
	end

	local function open(): boolean
		if isOpenFlag then
			return false
		end
		isOpenFlag = true
		gui.Enabled = true
		layout()
		startEnemyEdge()
		ContextActionService:BindActionAtPriority(
			actionName,
			function(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
				if state == Enum.UserInputState.Begin then
					close()
				end
				return Enum.ContextActionResult.Sink
			end,
			false,
			Enum.ContextActionPriority.High.Value + 10,
			Enum.KeyCode.Escape,
			Enum.KeyCode.ButtonB
		)
		openTrove:Add(function()
			ContextActionService:UnbindAction(actionName)
		end)
		openTrove:Connect(canvas:GetPropertyChangedSignal("AbsoluteSize"), layout)
		local Input = opts.controller("InputController")
		if Input and Input.onInputKindChanged then
			openTrove:Add(Input.onInputKindChanged(function()
				layout()
			end))
		end
		playSound("UIClick")
		Widgets.pop(panel, -0.12) -- pops in from 88% with a little overshoot
		return true
	end

	trove:Connect(closeToy.button.Activated, function()
		playSound("UIClick")
		close()
	end)

	menu = {
		gui = gui,
		canvas = canvas,
		panel = panel,
		body = body,
		title = title,
		closeToy = closeToy,
		banner = banner,
		status = status,
		openTrove = openTrove,
		open = open,
		close = close,
		isOpen = function(): boolean
			return isOpenFlag
		end,
		isCompact = function(): boolean
			return compact
		end,
		onClosed = function(fn: () -> ()): () -> ()
			table.insert(closedListeners, fn)
			return function()
				local i = table.find(closedListeners, fn)
				if i then
					table.remove(closedListeners, i)
				end
			end
		end,
		onLayout = function(fn: (boolean) -> ()): () -> ()
			table.insert(layoutListeners, fn)
			return function()
				local i = table.find(layoutListeners, fn)
				if i then
					table.remove(layoutListeners, i)
				end
			end
		end,
		setStatus = function(prefix: string?, value: string?)
			local shown = prefix ~= nil or value ~= nil
			local iconKey = prefix ~= nil and value ~= nil and Glyphs.ActionIcon[prefix] ~= nil
			statusIcon.root.Visible = shown and iconKey
			if iconKey and prefix then
				statusIcon.set(prefix)
			end
			status.Text = if shown then Widgets.goldRich(if iconKey then "" else prefix or "", value) else ""
			if status.Visible ~= shown then
				status.Visible = shown
				placeHeader(compact)
			end
		end,
		headerPx = function(): number
			return currentHeader
		end,
		setIcon = function(newIcon: string?)
			local shown = newIcon ~= nil and newIcon ~= ""
			if newIcon and shown then
				icon.set(newIcon)
			end
			icon.root.Visible = shown
			placeHeader(compact)
		end,
		destroy = function()
			close()
		end,
	}
	return menu
end

return Menu
