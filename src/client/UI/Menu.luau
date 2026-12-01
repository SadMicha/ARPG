--!strict
-- The one menu shell every station screen uses (05 §5 menu rule): full-screen on phones, a
-- centered panel elsewhere, a big X (UI.MenuCloseButton), Esc / B to close, never pauses, and a
-- red pulsing edge while enemies are within UI.EnemyNearWarning studs. Controllers build their
-- content into `body` and get open/close bookkeeping (an `openTrove` cleaned on every close).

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

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local PAD = 14
local HEADER = 60
local CORNER_PX = 22
local BODY_GAP = 10
local CLOSE_OVERHANG = 14 -- px the round X sticks out past the panel's corner
local MENU_ATTR = "ShardfallMenu"
local PHONE_MARGIN = 8 -- full-screen panels keep this much of the world visible
local ENEMY_CHECK = 0.25

local Menu = {}

export type Options = {
	name: string,
	title: string,
	displayOrder: number,
	width: number, -- preferred panel size in phone points (centered panel)
	height: number,
	controller: (name: string) -> any, -- registry lookup (EntityRenderer, InputController, Audio)
}

export type Menu = {
	gui: ScreenGui,
	canvas: Frame,
	panel: Frame,
	body: Frame, -- content area under the header (fills the panel minus padding)
	title: TextLabel,
	closeToy: Widgets.ToyButton,
	openTrove: Trove.Trove, -- cleaned on every close
	open: () -> boolean, -- false if it was already open
	close: () -> (),
	isOpen: () -> boolean,
	isCompact: () -> boolean, -- phone-sized: panel fills the screen
	onClosed: (fn: () -> ()) -> () -> (),
	onLayout: (fn: (compact: boolean) -> ()) -> () -> (),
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

	local panel = Widgets.panel(canvas, "Panel", UDim2.fromOffset(opts.width, opts.height))
	local panelStroke = panel:FindFirstChildOfClass("UIStroke") :: UIStroke
	panel.Active = true
	gui:SetAttribute(MENU_ATTR, true) -- HUD toasts move out of the way while any menu is open
	Widgets.windowChrome(panel, HEADER, CORNER_PX)

	local title = Widgets.label(
		panel,
		"Title",
		opts.title,
		30,
		UDim2.new(1, -(PAD * 2 + UI.MenuCloseButton + 8), 0, HEADER),
		UDim2.fromOffset(PAD, 0),
		true
	)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextWrapped = false
	title.ZIndex = 4

	-- Round red X that sits over the panel's top-right corner (the Roblox convention for "close").
	local closeToy = Widgets.toyButton(
		panel,
		"Close",
		UDim2.fromOffset(UI.MenuCloseButton, UI.MenuCloseButton + 4),
		UDim2.new(1, -UI.MenuCloseButton + CLOSE_OVERHANG, 0, -CLOSE_OVERHANG),
		Theme.Danger,
		"X",
		30,
		true
	)
	closeToy.button.ZIndex = 5

	-- BODY_GAP keeps content off the line under the header banner.
	local body = Widgets.frame(
		panel,
		"Body",
		UDim2.new(1, -PAD * 2, 1, -HEADER - PAD - BODY_GAP),
		UDim2.fromOffset(PAD, HEADER + BODY_GAP)
	)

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
		compact = (touch == true and availW < opts.width + 120)
			or availW < opts.width + 2 * PHONE_MARGIN
			or availH < opts.height + 2 * PHONE_MARGIN
		if compact then
			local w = math.max(200, availW - 2 * PHONE_MARGIN)
			local h = math.max(200, availH - 2 * PHONE_MARGIN)
			panel.Size = UDim2.fromOffset(w, h)
			panel.Position = UDim2.fromOffset(PHONE_MARGIN, PHONE_MARGIN)
		else
			panel.Size = UDim2.fromOffset(opts.width, opts.height)
			panel.Position = UDim2.new(0.5, -opts.width / 2, 0.5, -opts.height / 2)
		end
		-- Full-screen panels have no room above them: the X tucks inside the corner instead.
		local overhang = if compact then -6 else CLOSE_OVERHANG
		closeToy.button.Position = UDim2.new(1, -UI.MenuCloseButton + overhang, 0, -overhang)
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
			panelStroke.Thickness = if near then 6 + math.sin(os.clock() * 8) * 2 else 3
		end)
		openTrove:Add(function()
			panelStroke.Color = Theme.Ink
			panelStroke.Thickness = 3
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
		destroy = function()
			close()
		end,
	}
	return menu
end

return Menu
