--!strict
-- Quick Chat (07 §3.2, ARCHITECTURE §6.21): pre-written lines and map pings, never typed text.
-- A speech-bubble button (shown while you are in a party, in runs and in the hub) opens a wheel of
-- the 6 lines in Config/Social.QuickChat → Intent QuickChat index. A long-press on the minimap
-- (MinimapController.onLongPress) → Intent QuickPing {x, z}. Incoming QuickChat events become a
-- bubble over the speaker's head for BubbleSeconds; pings become a minimap marker and a cyan ring
-- on the ground for PingSeconds. The client mirrors the server's cooldown so the button greys out
-- instead of silently dropping taps.
-- [v3] Hidden while the "quickChat" kill switch is on (LiveConfig).

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Social = require(Shared.Config.Social)
local UI = require(Shared.Config.UI)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local ArcadeButton = require(UIFolder.ArcadeButton)
local IconTile = require(UIFolder.IconTile)
local ConfirmDialog = require(UIFolder.ConfirmDialog)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local EDGE = 16
local BUTTON = 64 -- an IconTile like the HUD's top-right row
local BUTTON_TOP_RUN = 72 + 12 + 180 + 30 -- under the Bag button, the minimap and its meter
local WHEEL_RADIUS = 130
local WHEEL_BUTTON = 108
local WHEEL_HUB = 92 -- the slate square in the middle of the wheel
local BUBBLE_W = 190
local BUBBLE_H = 58
local BUBBLE_OFFSET = Vector3.new(0, 4.2, 0) -- above the head
local RING_SIZE = 7 -- studs across the ground ping ring
local RING_POOL = 4
local ACTION_CLOSE = "ShardfallQuickChatClose"

-- Emoji stand-ins until AssetIds.Images has the chat icons (Social.QuickChat.Lines[*].icon keys).
local ICON_GLYPH: { [string]: string } = {
	ChatHelp = "🆘",
	ChatGo = "➡️",
	ChatWait = "✋",
	ChatNice = "👍",
	ChatThanks = "🙏",
	ChatBoss = "💀",
}

local QuickChatController = {}

type Bubble = { gui: BillboardGui, text: TextLabel, token: number }
type Ring = { part: Part, token: number, active: boolean }

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

local gui: ScreenGui
local canvas: Frame
local chatTile: IconTile.IconTile
local wheel: Frame
local wheelButtons: { ArcadeButton.ArcadeButton } = {}
local isOpenFlag = false
local nextSendAt = 0
local bubbles: { [number]: Bubble } = {}
local rings: { Ring } = {}
local ringFolder: Folder

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function playSound(key: string)
	local Audio = controller("AudioController")
	if Audio and Audio.play then
		Audio.play(key)
	end
end

local function lineIcon(index: number): string
	local line = Social.QuickChat.Lines[index]
	if line == nil then
		return "💬"
	end
	return ICON_GLYPH[line.icon] or "💬"
end

local function lineImage(index: number): string?
	local line = Social.QuickChat.Lines[index]
	if line == nil then
		return nil
	end
	return AssetIds.content((AssetIds.Images :: any)[line.icon])
end

local function canChat(): boolean
	-- Lines go to your party (hub) or your run: solo there is nobody to talk to.
	if ClientState.party() == nil or ClientState.isKilled("quickChat") then
		return false
	end
	return ClientState.inHub() or ClientState.zone() ~= nil
end

local function onCooldown(): boolean
	return os.clock() < nextSendAt
end

local function startCooldown()
	nextSendAt = os.clock() + Social.QuickChat.CooldownSeconds
	chatTile.setDim(true)
	task.delay(Social.QuickChat.CooldownSeconds, function()
		if not onCooldown() then
			chatTile.setDim(false)
		end
	end)
end

local function layoutButton()
	-- In runs the minimap owns the top-right; in the hub there is no minimap.
	local top = if ClientState.inHub() then EDGE + 72 + 12 else BUTTON_TOP_RUN
	chatTile.button.Position = UDim2.new(1, -EDGE - BUTTON, 0, top)
end

local function refreshButton()
	local show = canChat()
	chatTile.button.Visible = show
	if show then
		layoutButton()
	elseif isOpenFlag then
		QuickChatController.close()
	end
end

---------------------------------------------------------------------------------------------
-- Bubbles over heads (pooled per speaker; a new line replaces the old one)

local function headOf(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end
	local head = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
	if head and head:IsA("BasePart") then
		return head
	end
	return nil
end

local function bubbleFor(userId: number): Bubble
	local b = bubbles[userId]
	if b then
		return b
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "QuickChat_" .. userId
	bb.Size = UDim2.fromOffset(BUBBLE_W, BUBBLE_H)
	bb.StudsOffsetWorldSpace = BUBBLE_OFFSET
	bb.AlwaysOnTop = true
	bb.MaxDistance = 150
	bb.ResetOnSpawn = false
	bb.Enabled = false
	-- A speech bubble built like prestige.png's inner info panel (Ink outline, solid grey rim, dark
	-- dropping face) with stroked white text, and a tail in the panel's bottom color.
	local panel = ConfirmDialog.infoBox(bb, "Bubble", UDim2.new(1, 0, 1, -12))
	local tail = Widgets.label(bb, "Tail", "▼", 20, UDim2.fromOffset(22, 16), UDim2.new(0.5, -11, 1, -16), true)
	tail.TextColor3 = ConfirmDialog.InfoBottom
	local rimPx = UI.DialogPanels.infoRimPx
	local text = Widgets.label(
		panel,
		"Text",
		"",
		24,
		UDim2.new(1, -2 * (rimPx + 4), 1, -2 * rimPx),
		UDim2.fromOffset(rimPx + 4, rimPx),
		true
	)
	text.ZIndex = 3
	text.TextWrapped = false
	Widgets.fit(text, text.TextSize)
	bb.Parent = localPlayer:WaitForChild("PlayerGui")
	trove:Add(bb)
	local fresh: Bubble = { gui = bb, text = text, token = 0 }
	bubbles[userId] = fresh
	return fresh
end

local function showBubble(userId: number, line: number)
	local entry = Social.QuickChat.Lines[line]
	local speaker = Players:GetPlayerByUserId(userId)
	if entry == nil or speaker == nil then
		return
	end
	local head = headOf(speaker)
	if head == nil then
		return
	end
	local b = bubbleFor(userId)
	b.token += 1
	local token = b.token
	b.gui.Adornee = head
	b.text.Text = lineIcon(line) .. " " .. entry.text
	b.gui.Enabled = true
	Widgets.pop(b.text, 0.3)
	task.delay(Social.QuickChat.BubbleSeconds, function()
		if b.token == token then
			b.gui.Enabled = false
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Ground ping rings (pooled)

local function takeRing(): Ring
	local oldest: Ring? = nil
	for _, r in rings do
		if not r.active then
			return r
		end
		if oldest == nil or r.token < oldest.token then
			oldest = r
		end
	end
	if #rings < RING_POOL then
		local p = Instance.new("Part")
		p.Name = "PingRing"
		p.Shape = Enum.PartType.Cylinder
		p.Size = Vector3.new(0.2, RING_SIZE, RING_SIZE)
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Color = Theme.Cyan
		p.Transparency = 1
		p.Parent = ringFolder
		local r: Ring = { part = p, token = 0, active = false }
		table.insert(rings, r)
		trove:Add(p)
		return r
	end
	assert(oldest ~= nil, "unreachable")
	return oldest
end

local function showRing(x: number, z: number)
	local r = takeRing()
	r.token = os.clock()
	local token = r.token
	-- Cylinders stand on their X axis: roll 90° so the disc lies flat on the floor.
	r.part.CFrame = CFrame.new(x, 0.15, z) * CFrame.Angles(0, 0, math.rad(90))
	r.part.Size = Vector3.new(0.2, RING_SIZE * 0.4, RING_SIZE * 0.4)
	r.part.Transparency = 0.35
	r.active = true
	Widgets.tween(r.part, 0.3, { Size = Vector3.new(0.2, RING_SIZE, RING_SIZE) }, Enum.EasingStyle.Back)
	task.delay(Social.QuickChat.PingSeconds, function()
		if r.token == token then
			r.part.Transparency = 1
			r.active = false
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Sending

local function send(index: number)
	if onCooldown() or not canChat() then
		return
	end
	startCooldown()
	playSound("UIClick")
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.QuickChat, index)
	QuickChatController.close()
end

local function sendPing(x: number, z: number)
	if onCooldown() or ClientState.zone() == nil or ClientState.isKilled("quickChat") or x ~= x or z ~= z then
		return
	end
	startCooldown()
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.QuickPing, { x = x, z = z })
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	local g, c, stopScale = Widgets.screenGui("QuickChat", 8) -- under every menu (12+): the tile never sits on a window
	gui, canvas = g, c
	trove:Add(stopScale)
	trove:Add(gui)

	chatTile = IconTile.new(canvas, {
		name = "QuickChat",
		icon = "💬",
		size = BUTTON,
		position = UDim2.new(1, -EDGE - BUTTON, 0, BUTTON_TOP_RUN),
		style = "hud",
	})
	chatTile.button.Visible = false
	trove:Connect(chatTile.button.Activated, function()
		if isOpenFlag then
			QuickChatController.close()
		else
			QuickChatController.open()
		end
	end)

	-- The wheel: a dim backdrop (tap to close) with 6 lines around the centre.
	wheel = Widgets.frame(canvas, "Wheel", UDim2.fromScale(1, 1), nil, Theme.Arcade.Ink)
	wheel.BackgroundTransparency = 0.6
	wheel.Visible = false
	wheel.ZIndex = 20
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.BackgroundTransparency = 1
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = 20
	backdrop.Parent = wheel
	trove:Connect(backdrop.Activated, function()
		QuickChatController.close()
	end)

	local lines = Social.QuickChat.Lines
	for i, line in lines do
		-- Start at 12 o'clock and go clockwise.
		local a = (i - 1) / #lines * math.pi * 2
		local ox, oy = math.sin(a) * WHEEL_RADIUS, -math.cos(a) * WHEEL_RADIUS
		-- Square chunky green buttons (grey while the cooldown runs): icon on top, stroked line below,
		-- both above the button's bottom band (UI.Arcade.bandRatio).
		local b = ArcadeButton.new(wheel, {
			name = "Line" .. i,
			size = UDim2.fromOffset(WHEEL_BUTTON, WHEEL_BUTTON),
			position = UDim2.new(0.5, ox - WHEEL_BUTTON / 2, 0.5, oy - WHEEL_BUTTON / 2),
			variant = "green",
			text = "",
		})
		b.button.ZIndex = 21
		b.label.Visible = false
		local face = b.toy.face
		local icon =
			Widgets.label(face, "Icon", lineIcon(i), 34, UDim2.fromScale(1, 0.5), UDim2.fromScale(0, 0.03), true)
		icon.ZIndex = 4
		local image = lineImage(i)
		if image then
			icon.Text = ""
			local img = Instance.new("ImageLabel")
			img.Name = "Image"
			img.BackgroundTransparency = 1
			img.Image = image
			img.Size = UDim2.fromScale(0.44, 0.4)
			img.Position = UDim2.fromScale(0.28, 0.08)
			img.ZIndex = 4
			img.Parent = face
		end
		local text =
			Widgets.label(face, "Text", line.text, 18, UDim2.new(1, -12, 0.32, 0), UDim2.new(0, 6, 0.52, 0), true)
		text.ZIndex = 4
		Widgets.fit(text, text.TextSize)
		trove:Connect(b.button.Activated, function()
			send(i)
		end)
		wheelButtons[i] = b
	end
	-- The wheel's hub: a square info panel like prestige.png's with the chat icon (no circles).
	local hub = ConfirmDialog.infoBox(
		wheel,
		"Hub",
		UDim2.fromOffset(WHEEL_HUB, WHEEL_HUB),
		UDim2.new(0.5, -WHEEL_HUB / 2, 0.5, -WHEEL_HUB / 2)
	)
	hub.ZIndex = 21
	local hint = Widgets.label(hub, "Hint", "💬", 40, UDim2.fromScale(1, 1), nil, true)
	hint.ZIndex = 23

	local folder = Instance.new("Folder")
	folder.Name = "QuickChatPings"
	ringFolder = folder
	trove:Add(folder)
end

local function attachRingFolder()
	-- Workspace.ClientFx is created by the client core; make it ourselves if it is not there yet.
	local fx = Workspace:FindFirstChild("ClientFx")
	if fx == nil then
		local f = Instance.new("Folder")
		f.Name = "ClientFx"
		f.Parent = Workspace
		fx = f
	end
	ringFolder.Parent = fx
end

---------------------------------------------------------------------------------------------
-- Public API

function QuickChatController.open()
	if isOpenFlag or not canChat() then
		return
	end
	isOpenFlag = true
	wheel.Visible = true
	for _, b in wheelButtons do
		b.setVariant(if onCooldown() then "grey" else "green")
	end
	Widgets.pop(wheel, 0.1)
	playSound("UIClick")
	ContextActionService:BindActionAtPriority(
		ACTION_CLOSE,
		function(_name: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
			if state == Enum.UserInputState.Begin then
				QuickChatController.close()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 5,
		Enum.KeyCode.Escape,
		Enum.KeyCode.ButtonB
	)
end

function QuickChatController.close()
	if not isOpenFlag then
		return
	end
	isOpenFlag = false
	wheel.Visible = false
	ContextActionService:UnbindAction(ACTION_CLOSE)
end

function QuickChatController.isOpen(): boolean
	return isOpenFlag
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function QuickChatController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function QuickChatController.Start()
	attachRingFolder()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.QuickChat, function(ev)
		local userId = tonumber(ev.userId)
		if userId == nil then
			return
		end
		local line = tonumber(ev.line)
		if line then
			showBubble(userId, line)
			return
		end
		local x, z = tonumber(ev.x), tonumber(ev.z)
		if x and z and x == x and z == z then
			local Minimap = controller("MinimapController")
			if Minimap and Minimap.addMarker then
				Minimap.addMarker("ping:" .. userId, x, z, "ping", Social.QuickChat.PingSeconds)
			end
			showRing(x, z)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "party" or what == "room" or what == "zone" or what == "profile" or what == "live" then
			refreshButton()
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		QuickChatController.close()
	end))
	trove:Connect(Players.PlayerRemoving, function(player: Player)
		local b = bubbles[player.UserId]
		if b then
			bubbles[player.UserId] = nil
			b.gui:Destroy()
		end
	end)
	local Minimap = controller("MinimapController")
	if Minimap and Minimap.onLongPress then
		trove:Add(Minimap.onLongPress(sendPing))
	end
	trove:Add(function()
		ContextActionService:UnbindAction(ACTION_CLOSE)
	end)
	refreshButton()
end

function QuickChatController.Destroy()
	QuickChatController.close()
	trove:Clean()
end

return QuickChatController
