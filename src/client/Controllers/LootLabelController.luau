--!strict
-- Ground-loot labels (03 §5, 06 §7.4; ARCHITECTURE §6.9). Each LootDropped gets a pooled
-- BillboardGui that pops out from where the enemy died: a small dark "Chunky Arcade" chip with an
-- Ink outline, a rarity-colored rim and tab, the shape marker, the name and ▲/▼ (UI_STYLE §1).
-- Tap/click sends Intent Pickup; far labels make the hero walk over (the server's walk-over pickup
-- does the rest). At most Budgets.LootLabels are visible; the lowest Power hides first.
--
-- [v2] Legendary labels: the power's name in Legend Amber, the ★ marker, a thicker outline, the
-- 4× beam (VFXController.lootBeam with rarity 4) and a star on the minimap until it is picked up.
--
-- [v3] Loot Sweep (GDD 3.1): when a room is clear the server sends LootSweep { itemIds, leftIds }.
-- Every swept label flies to the Bag button over Loot.Sweep.flySeconds and the Bag shows one "+N"
-- bubble; labels left on the ground (Bag full) get a "Bag full" bubble on the label and on the Bag.
--
-- Labels live in PlayerGui (BillboardGuis are only clickable there) and are adorned to invisible
-- anchor parts in Workspace.ClientFx.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Items = require(Shared.Config.Items)
local UI = require(Shared.Config.UI)
local Loot = require(Shared.Config.Loot)
local Budgets = require(Shared.Config.Budgets)
local Trove = require(Shared.Util.Trove)
local Pool = require(Shared.Util.Pool)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local ItemInfo = require(UIFolder.ItemInfo)
local Text = require(UIFolder.Text)

type Item = Types.Item

-- Local feel constants (not in Config; reported as contract gaps).
local POP_SECONDS = 0.5 -- arc from the enemy to the landing spot
local POP_HEIGHT = 4 -- studs at the top of the arc
local LABEL_HEIGHT = 2.2 -- studs above the ground
local LABEL_SIZE = Vector2.new(230, 34)
local TAB_W = 8 -- rarity color tab on the chip's left end
local MAX_DISTANCE = 140 -- studs; labels further away are not drawn
local TAP_DEBOUNCE = 0.4
local FLY_SECONDS = 0.4 -- picked loot flies to the Bag icon
local BUBBLE_H = 26 -- "Bag full" bubble above a label
local SWEEP_STAGGER = 0.04 -- swept labels leave one after another, not all in one frame

local LootLabelController = {}

type Label = {
	gui: BillboardGui,
	anchor: Part,
	button: TextButton,
	stroke: UIStroke,
	tab: Frame,
	marker: TextLabel,
	name: TextLabel,
	delta: TextLabel,
	bubble: TextLabel,
	itemId: number,
	rarity: number,
	slot: string,
	power: number,
	x: number,
	z: number,
	fromX: number,
	fromZ: number,
	popStart: number,
	lastTap: number,
}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

local labelFolder: Folder
local anchorFolder: Folder
local flyGui: ScreenGui
local labelPool: Pool.Pool<Label>
local flyPool: Pool.Pool<TextLabel>

local active: { [number]: Label } = {}
local popping: { Label } = {}
local ranked: { Label } = {}
local activeCount = 0
local allLabels: { Label } = {} -- every label ever created, so teardown can destroy parked ones
local pickup: (itemId: number) -> boolean -- forward declaration (labels are built before the API)

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function clientFx(): Folder
	local existing = Workspace:FindFirstChild("ClientFx")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "ClientFx"
	f.Parent = Workspace
	return f
end

local function newLabel(): Label
	local anchor = Instance.new("Part")
	anchor.Name = "LootAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)

	local gui = Instance.new("BillboardGui")
	gui.Name = "LootLabel"
	gui.Size = UDim2.fromOffset(LABEL_SIZE.X, LABEL_SIZE.Y + BUBBLE_H)
	gui.StudsOffsetWorldSpace = Vector3.new(0, LABEL_HEIGHT, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = MAX_DISTANCE
	gui.ResetOnSpawn = false
	gui.Active = true
	gui.Adornee = anchor

	-- The chip: dark trough, 3 px Ink outline, a rarity rim just inside it and a rarity tab on the
	-- left end. Shape markers keep rarity readable without color (05 §7).
	local button = Instance.new("TextButton")
	button.Name = "Tap"
	button.Text = ""
	button.AutoButtonColor = false
	button.Size = UDim2.new(1, 0, 0, LABEL_SIZE.Y)
	button.Position = UDim2.fromOffset(0, BUBBLE_H)
	button.BackgroundColor3 = Theme.Arcade.Trough
	button.BackgroundTransparency = 0.05
	button.BorderSizePixel = 0
	button.ClipsDescendants = false
	button.Parent = gui
	Widgets.cornerPx(button, UI.Arcade.corner.chip)
	Widgets.outline(button, true)
	local rim = Widgets.frame(button, "Rim", UDim2.new(1, -4, 1, -4), UDim2.fromOffset(2, 2))
	Widgets.cornerPx(rim, UI.Arcade.corner.chip - 2)
	local stroke = Widgets.stroke(rim, 2)
	local tab = Widgets.frame(button, "Tab", UDim2.new(0, TAB_W, 1, -8), UDim2.fromOffset(4, 4), Theme.White)
	Widgets.cornerPx(tab, 3)

	local marker = Widgets.label(
		button,
		"Marker",
		"",
		16,
		UDim2.fromOffset(28, LABEL_SIZE.Y),
		UDim2.fromOffset(TAB_W + 8, 0),
		true
	)
	marker.TextXAlignment = Enum.TextXAlignment.Left
	marker.ZIndex = 2
	local name = Widgets.label(
		button,
		"Name",
		"",
		18,
		UDim2.new(1, -(TAB_W + 36) - 70, 1, 0),
		UDim2.fromOffset(TAB_W + 34, 0),
		true
	)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.TextWrapped = false
	name.ZIndex = 2
	local delta =
		Widgets.label(button, "Delta", "", 18, UDim2.fromOffset(64, LABEL_SIZE.Y), UDim2.new(1, -70, 0, 0), true)
	delta.TextXAlignment = Enum.TextXAlignment.Right
	delta.ZIndex = 2

	-- "Bag full" bubble: a small slate chip with white stroked text above the label.
	local bubble = Widgets.label(gui, "Bubble", "", 16, UDim2.fromOffset(110, BUBBLE_H - 4), nil, true)
	bubble.AnchorPoint = Vector2.new(0.5, 0)
	bubble.Position = UDim2.fromScale(0.5, 0)
	bubble.BackgroundColor3 = Theme.Arcade.SlateTop
	bubble.BackgroundTransparency = 0
	Widgets.cornerPx(bubble, UI.Arcade.corner.chip)
	Widgets.stroke(bubble, UI.Arcade.outlineSmallPx, Theme.Arcade.Ink)
	Widgets.fit(bubble, 16)
	bubble.Visible = false

	local label: Label = {
		gui = gui,
		anchor = anchor,
		button = button,
		stroke = stroke,
		tab = tab,
		marker = marker,
		name = name,
		delta = delta,
		bubble = bubble,
		itemId = 0,
		rarity = 1,
		slot = "Weapon",
		power = 0,
		x = 0,
		z = 0,
		fromX = 0,
		fromZ = 0,
		popStart = 0,
		lastTap = 0,
	}
	button.Activated:Connect(function()
		pickup(label.itemId)
	end)
	table.insert(allLabels, label)
	return label
end

local function resetLabel(label: Label)
	label.itemId = 0
	label.bubble.Visible = false
	label.gui.Enabled = false
	label.gui.Parent = nil
	label.anchor.Parent = nil
end

-- Also the pool's destroy callback: labels are tables, so the pool cannot free their GUIs itself.
local function destroyLabel(label: Label)
	label.gui:Destroy()
	label.anchor:Destroy()
	local i = table.find(allLabels, label)
	if i then
		table.remove(allLabels, i)
	end
end

-- Cap visible labels; the lowest Power hides first (UI.LootLabels.hideLowestFirst).
local function applyCap()
	table.clear(ranked)
	for _, label in active do
		table.insert(ranked, label)
	end
	if #ranked > Budgets.LootLabels then
		table.sort(ranked, function(a: Label, b: Label): boolean
			if a.power ~= b.power then
				return a.power > b.power
			end
			return a.itemId > b.itemId
		end)
	end
	for i, label in ranked do
		label.gui.Enabled = i <= Budgets.LootLabels
	end
end

local function removePopping(label: Label)
	local i = table.find(popping, label)
	if i then
		popping[i] = popping[#popping]
		popping[#popping] = nil
	end
end

local function markerId(itemId: number): string
	return "loot:" .. tostring(itemId)
end

local function release(itemId: number)
	local label = active[itemId]
	if label == nil then
		return
	end
	active[itemId] = nil
	activeCount -= 1
	removePopping(label)
	local VFX = controller("VFXController")
	if VFX and VFX.clearLootBeam then
		VFX.clearLootBeam(itemId)
	end
	if label.rarity >= Protocol.Rarity.Legendary then
		local Minimap = controller("MinimapController")
		if Minimap and Minimap.removeMarker then
			Minimap.removeMarker(markerId(itemId))
		end
	end
	labelPool:Release(label)
	applyCap()
end

local function landed(label: Label)
	label.anchor.CFrame = CFrame.new(label.x, 0, label.z)
	if label.rarity >= Protocol.Rarity.Magic then
		local VFX = controller("VFXController")
		if VFX and VFX.lootBeam then
			VFX.lootBeam(label.itemId, Vector3.new(label.x, 0, label.z), label.rarity)
		end
	end
	if label.rarity >= Protocol.Rarity.Legendary then
		-- A Legendary must never be missed: a minimap star until it is picked up (03 §5).
		local Minimap = controller("MinimapController")
		if Minimap and Minimap.addMarker then
			Minimap.addMarker(markerId(label.itemId), label.x, label.z, "legendary", Items.GroundLootLifetime)
		end
	end
end

local function stepPops()
	if #popping == 0 then
		return
	end
	local now = os.clock()
	for i = #popping, 1, -1 do
		local label = popping[i]
		local t = math.clamp((now - label.popStart) / POP_SECONDS, 0, 1)
		if t >= 1 then
			popping[i] = popping[#popping]
			popping[#popping] = nil
			landed(label)
		else
			local x = label.fromX + (label.x - label.fromX) * t
			local z = label.fromZ + (label.z - label.fromZ) * t
			label.anchor.CFrame = CFrame.new(x, 4 * POP_HEIGHT * t * (1 - t), z)
		end
	end
end

-- Picked loot: a little icon flies from the label to the Bag button (05 §2 "0:45").
local function flyToBag(label: Label, seconds: number?)
	local HUD = controller("HUDController")
	local camera = Workspace.CurrentCamera
	if HUD == nil or HUD.getBagButton == nil or camera == nil then
		return
	end
	local bag: GuiObject = HUD.getBagButton()
	local screen, onScreen = camera:WorldToScreenPoint(label.anchor.Position + Vector3.new(0, LABEL_HEIGHT, 0))
	if not onScreen then
		return
	end
	local icon = flyPool:Get()
	icon.Text = Glyphs.SlotIcon[label.slot] or Glyphs.ActionIcon.bag
	icon.TextColor3 = Theme.rarityColor(label.rarity)
	local origin = flyGui.AbsolutePosition
	icon.Position = UDim2.fromOffset(screen.X - origin.X, screen.Y - origin.Y)
	icon.Parent = flyGui
	local target = bag.AbsolutePosition + bag.AbsoluteSize / 2 - origin
	local flight = seconds or FLY_SECONDS
	Widgets.tween(icon, flight, { Position = UDim2.fromOffset(target.X, target.Y) }, Enum.EasingStyle.Quad)
	task.delay(flight, function()
		flyPool:Release(icon)
	end)
end

---------------------------------------------------------------------------------------------
-- Events

local function onDropped(ev: any)
	local item = ev.item
	local itemId = tonumber(ev.itemId)
	local x, z = tonumber(ev.x), tonumber(ev.z)
	if type(item) ~= "table" or itemId == nil or x == nil or z == nil then
		return
	end
	release(itemId) -- a repeated drop replaces the old label
	local label = labelPool:Get()
	label.itemId = itemId
	label.rarity = math.clamp(tonumber(item.r) or 1, 1, #Theme.RarityMarkerText)
	label.power = ItemInfo.power(item :: Item)
	label.slot = ItemInfo.slot(item :: Item)
	label.x, label.z = x, z
	label.fromX = tonumber(ev.fromX) or x
	label.fromZ = tonumber(ev.fromZ) or z
	label.popStart = os.clock()
	label.lastTap = 0

	local color = Theme.rarityColor(label.rarity)
	label.stroke.Color = color
	label.stroke.Thickness = if label.rarity >= Protocol.Rarity.Legendary
		then 3
		elseif label.rarity >= Protocol.Rarity.Rare then 2.5
		else 2
	label.tab.BackgroundColor3 = color
	label.marker.Text = Theme.RarityMarkerText[label.rarity] or ""
	label.marker.TextColor3 = color
	-- ItemInfo.name gives a Legendary its power's name ("Thundernap Hammer").
	label.name.Text = if Items.Bases[tonumber(item.b) or 0] then ItemInfo.name(item :: Item) else Text.get("item")
	label.name.TextColor3 = color
	local delta = tonumber(ev.delta) or 0
	if ev.isUpgrade and delta > 0 then
		label.delta.Text = string.format("▲ +%d", delta)
		label.delta.TextColor3 = Theme.Better
	elseif delta < 0 then
		label.delta.Text = "▼"
		label.delta.TextColor3 = Theme.Worse
	else
		label.delta.Text = ""
	end

	label.anchor.CFrame = CFrame.new(label.fromX, 0, label.fromZ)
	label.anchor.Parent = anchorFolder
	label.gui.Parent = labelFolder
	label.gui.Enabled = true
	active[itemId] = label
	activeCount += 1
	table.insert(popping, label)
	applyCap()
end

local function onPicked(ev: any)
	local itemId = tonumber(ev.itemId)
	if itemId == nil then
		return
	end
	local label = active[itemId]
	if label then
		flyToBag(label)
	end
	release(itemId)
end

local function onExpired(ev: any)
	local itemId = tonumber(ev.itemId)
	if itemId then
		release(itemId)
	end
end

local function hudBubble(text: string, good: boolean)
	local HUD = controller("HUDController")
	if HUD and HUD.bagBubble then
		HUD.bagBubble(text, good)
	end
end

-- [v3] Loot Sweep: swept items fly in (BagAdded / Gold already updated the Bag), the rest stay
-- on the ground saying why.
local function onSweep(ev: any)
	local swept = if type(ev.itemIds) == "table" then ev.itemIds else {}
	local left = if type(ev.leftIds) == "table" then ev.leftIds else {}
	local count = 0
	for _, raw in swept do
		local itemId = tonumber(raw)
		local label = itemId and active[itemId]
		if itemId and label then
			count += 1
			removePopping(label)
			label.anchor.CFrame = CFrame.new(label.x, 0, label.z)
			local id = itemId :: number
			task.delay((count - 1) * SWEEP_STAGGER, function()
				local still = active[id]
				if still then
					flyToBag(still, Loot.Sweep.flySeconds)
					release(id)
				end
			end)
		end
	end
	if count > 0 then
		task.delay(Loot.Sweep.flySeconds + (count - 1) * SWEEP_STAGGER, function()
			hudBubble(Text.f("sweepCount", count), true)
		end)
	end
	local bagFullText = Text.tr(Loot.Sweep.bagFullBubble)
	local anyLeft = false
	for _, raw in left do
		local itemId = tonumber(raw)
		local label = itemId and active[itemId]
		if label then
			anyLeft = true
			label.bubble.Text = Glyphs.ActionIcon.bag .. " " .. bagFullText
			label.bubble.Visible = true
			label.gui.Enabled = true -- a "Bag full" item is never hidden by the label cap
			Widgets.pop(label.bubble, 0.3)
		end
	end
	if anyLeft then
		task.delay(if count > 0 then Loot.Sweep.flySeconds + 0.6 else 0, function()
			hudBubble(bagFullText, false)
		end)
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- Tap/click on a label (also used by pickupNearest).
function LootLabelController.pickup(itemId: number): boolean
	local label = active[itemId]
	local root = heroRoot()
	if label == nil or root == nil then
		return false
	end
	local now = os.clock()
	if now - label.lastTap < TAP_DEBOUNCE then
		return false
	end
	label.lastTap = now
	local dx, dz = label.x - root.Position.X, label.z - root.Position.Z
	if dx * dx + dz * dz > Items.PickupRange * Items.PickupRange then
		-- Too far for a tap pickup: walk there; walking over it picks it up on the server.
		local character = localPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid:MoveTo(Vector3.new(label.x, root.Position.Y, label.z))
		end
		return true
	end
	Widgets.pop(label.button, 0.2)
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.Pickup, itemId)
	return true
end

pickup = LootLabelController.pickup

function LootLabelController.pickupNearest(): boolean
	local root = heroRoot()
	if root == nil or activeCount == 0 then
		return false
	end
	local bestId, bestD2 = 0, Items.PickupRange * Items.PickupRange
	for itemId, label in active do
		local dx, dz = label.x - root.Position.X, label.z - root.Position.Z
		local d2 = dx * dx + dz * dz
		if d2 <= bestD2 then
			bestId, bestD2 = itemId, d2
		end
	end
	if bestId == 0 then
		return false
	end
	return LootLabelController.pickup(bestId)
end

-- Extension (contract gap): world position of the nearest label (tutorial "Grab it!" ghost).
function LootLabelController.getNearestPosition(): Vector3?
	local root = heroRoot()
	local best: Label? = nil
	local bestD2 = math.huge
	for _, label in active do
		local d2 = if root then (label.x - root.Position.X) ^ 2 + (label.z - root.Position.Z) ^ 2 else 0
		if d2 < bestD2 then
			best, bestD2 = label, d2
		end
	end
	if best == nil then
		return nil
	end
	return Vector3.new(best.x, LABEL_HEIGHT, best.z)
end

-- Extension (contract gap): number of labels on the ground (tutorial / debug overlays).
function LootLabelController.count(): number
	return activeCount
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function LootLabelController.Init(reg: Types.Registry)
	registry = reg
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	labelFolder = Instance.new("Folder")
	labelFolder.Name = "LootLabels"
	labelFolder.Parent = playerGui
	trove:Add(labelFolder)
	anchorFolder = Instance.new("Folder")
	anchorFolder.Name = "LootAnchors"
	anchorFolder.Parent = clientFx()
	trove:Add(anchorFolder)

	flyGui = Instance.new("ScreenGui")
	flyGui.Name = "LootFly"
	flyGui.ResetOnSpawn = false
	flyGui.DisplayOrder = 16
	flyGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	flyGui.Parent = playerGui
	trove:Add(flyGui)

	labelPool = Pool.new(newLabel, resetLabel, Budgets.LootLabels + 10, destroyLabel)
	labelPool:Prewarm(8)
	flyPool = Pool.new(function(): TextLabel
		local l = Widgets.label(nil, "Fly", "", 28, UDim2.fromOffset(40, 40), nil, true)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		return l
	end, function(l: TextLabel)
		l.Parent = nil
	end, 8)
	trove:Add(function()
		for itemId in active do
			release(itemId)
		end
		labelPool:Destroy()
		flyPool:Destroy()
		for _, label in table.clone(allLabels) do
			destroyLabel(label)
		end
		table.clear(allLabels)
	end)
end

function LootLabelController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.LootDropped, onDropped))
	trove:Add(StateEvents.on(E.LootPicked, onPicked))
	trove:Add(StateEvents.on(E.LootExpired, onExpired))
	trove:Add(StateEvents.on(E.LootSweep, onSweep))
	trove:Connect(RunService.Heartbeat, stepPops)
end

function LootLabelController.Destroy()
	trove:Clean()
end

return LootLabelController
