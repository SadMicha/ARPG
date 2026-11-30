--!strict
-- Lumen Square on the client (04 §2, 05 §3.1/§4.5, ARCHITECTURE §6.19). HubBuilder builds the
-- stations neutral; everything per player is drawn here:
--   * floating station markers (icon + name; locked = dim + 🔒 "Lv N" from the ladder; Shop =
--     "Coming soon!"; a "!" when something waits there; the newest unlocked station glows),
--     locked stations greyed out with a local Highlight,
--   * one sky beam (VFXController.stationBeam) when a level-up unlocks a station,
--   * station ProximityPrompts → the right screen (Map, Hero, Stash, Board, Forge; Shop toast),
--   * Lumi: talking to her shows short lines in a speech bubble over her head,
--   * the Show-off Stage placeholder (Beta behaviour: a spotlight and a "soon" toast),
--   * the Prism glow per player (HubService's PrismGlow attribute).
-- The golden trail toward a new station belongs to TutorialController's unlock guide.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Hub = require(Shared.Config.Hub)
local Lumi = require(Shared.Config.Lumi)
local UI = require(Shared.Config.UI)
local Progression = require(Shared.Config.Progression)
local Heroes = require(Shared.Config.Heroes)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)
local PlaceKind = require(Shared.Util.PlaceKind)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MARKER_HEIGHT = 13 -- studs above the floor (over the awnings)
local MARKER_W = 150
local MARKER_H = 92
local MARKER_MAX_DISTANCE = 160
local LUMI_BUBBLE_HEIGHT = 7.5
local LUMI_BUBBLE_W = 300
local LUMI_BUBBLE_H = 90
local LUMI_LINE_SECONDS = 5
local LUMI_SERVER_WAIT = 0.6 -- the server answers a Lumi prompt with its own LumiLine; prefer it
local LUMI_WALK_AWAY = 1.6 -- × Hub.Lumi.talkRadius: walking this far closes her bubble
local STAGE_SPOT_SECONDS = 2.5
local DIM_FILL = 0.55
local PROMPT_SLACK = 4 -- studs added to the stage radius for its local prompt
local PRISM_BASE_BRIGHTNESS = 0.6 -- mirrors HubBuilder's look for 0 and 1 glow
local PRISM_GLOW_BRIGHTNESS = 3
local ATTR_GLOW_STATION = Protocol.PlayerAttr.HubGlowStation
local ATTR_PRISM_GLOW = Protocol.PlayerAttr.PrismGlow
local BADGE_POLL = 0.5

local HubController = {}

type MarkerView = {
	id: string,
	anchor: Part,
	gui: BillboardGui,
	frame: Frame,
	icon: TextLabel,
	name: TextLabel,
	sub: TextLabel,
	badge: TextLabel,
	stopGlow: (() -> ())?,
	bob: UIScale,
}

local registry: Types.Registry
local trove = Trove.new()
local hubTrove = trove:Extend() -- everything that only exists while the hub is hosted
local localPlayer = Players.LocalPlayer

local hosted = false
local fxFolder: Folder
local markers: { [string]: MarkerView } = {}
local dimHighlights: { [string]: Highlight } = {}
local pendingBeam: string? = nil -- a station unlocked away from the hub; beam on arrival
local lumiAnchor: Part
local lumiGui: BillboardGui
local lumiText: TextLabel
local lumiToken = 0
local lumiCursor = 0
local lumiAwaitUntil = 0
local stagePrompt: ProximityPrompt? = nil
local stageBeam: Part? = nil
local stageToken = 0
local badgeAcc = 0

local hardColor = Theme.rarityColor(Protocol.Rarity.Legendary)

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

local function toast(text: string, icon: string?)
	local HUD = controller("HUDController")
	if HUD and HUD.toast then
		HUD.toast(text, icon)
	end
end

local function stationDef(id: string): any
	return (Hub.Stations :: any)[id]
end

local function unlockLevel(unlockId: string): number
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, unlockId) or table.find(step.quiet, unlockId) then
			return step.level
		end
	end
	return 0
end

local function isPlaceholder(def: any): boolean
	return def.placeholder == true or (Progression.Placeholder :: any)[def.unlock] == true
end

local function stationUnlocked(id: string): boolean
	local def = stationDef(id)
	return def ~= nil and ClientState.isUnlocked(def.unlock)
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function clientFx(): Instance
	local fx = Workspace:FindFirstChild("ClientFx")
	if fx == nil then
		local f = Instance.new("Folder")
		f.Name = "ClientFx"
		f.Parent = Workspace
		fx = f
	end
	assert(fx ~= nil, "unreachable")
	return fx
end

local function anchorPart(name: string, x: number, y: number, z: number): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.CFrame = CFrame.new(x, y, z)
	p.Parent = fxFolder
	return p
end

-- Other screens close first so two menus never stack.
local MENUS = {
	"BagController",
	"MapController",
	"PartyController",
	"DailyController",
	"ForgeController",
	"HeroPickerController",
}
local function closeMenus()
	for _, name in MENUS do
		local c = controller(name)
		if c and c.isOpen and c.close and c.isOpen() then
			c.close()
		end
	end
end

---------------------------------------------------------------------------------------------
-- Station markers

local function waitingAt(id: string): boolean
	if id == Protocol.StationId.Hero then
		return #ClientState.sparkOffer() > 0
	elseif id == Protocol.StationId.Board then
		local Daily = controller("DailyController")
		return Daily ~= nil and Daily.hasClaimable ~= nil and Daily.hasClaimable() == true
	end
	return false
end

local function refreshMarker(view: MarkerView)
	local def = stationDef(view.id)
	local unlocked = stationUnlocked(view.id)
	local placeholder = isPlaceholder(def)
	local glowId = localPlayer:GetAttribute(ATTR_GLOW_STATION)
	local glowing = unlocked and not placeholder and glowId == view.id

	view.name.Text = def.name
	if not unlocked then
		view.sub.Text = string.format("%s Lv %d", Glyphs.ActionIcon.lock, unlockLevel(def.unlock))
		view.sub.TextColor3 = Theme.Text
	elseif placeholder then
		view.sub.Text = "Coming soon!"
		view.sub.TextColor3 = Theme.Gold
	elseif view.id == Protocol.StationId.Board and ClientState.isUnlocked("dailyGoals") then
		view.sub.Text = "Party · Goals"
		view.sub.TextColor3 = Theme.Text
	else
		view.sub.Text = ""
	end
	local dim = not unlocked or placeholder
	view.frame.BackgroundColor3 = if dim then Theme.Disabled else Theme.Panel
	view.icon.TextTransparency = if dim then 0.45 else 0
	view.name.TextTransparency = if dim then 0.3 else 0
	view.badge.Visible = unlocked and not placeholder and waitingAt(view.id)

	if glowing and view.stopGlow == nil then
		view.stopGlow = Widgets.glow(view.frame, Theme.Cyan)
	elseif not glowing and view.stopGlow then
		view.stopGlow()
		view.stopGlow = nil
	end
end

local function refreshMarkers()
	if not hosted then
		return
	end
	local show = ClientState.inHub()
	for _, view in markers do
		view.gui.Enabled = show
		if show then
			refreshMarker(view)
		end
	end
end

local function buildMarker(id: string)
	local def = stationDef(id)
	local anchor = anchorPart("StationMarker_" .. id, def.pos[1], MARKER_HEIGHT, def.pos[2])
	local gui = Instance.new("BillboardGui")
	gui.Name = "Marker"
	gui.Size = UDim2.fromOffset(MARKER_W, MARKER_H)
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.MaxDistance = MARKER_MAX_DISTANCE
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Adornee = anchor
	local frame = Widgets.panel(gui, "Marker", UDim2.fromOffset(MARKER_W - 10, MARKER_H - 10))
	frame.Position = UDim2.fromOffset(5, 5)
	local bob = Instance.new("UIScale")
	bob.Parent = frame
	local accent = Color.fromHex(def.color or Palette.PlayerCyan)
	local strip = Widgets.frame(frame, "Accent", UDim2.new(1, -16, 0, 4), UDim2.fromOffset(8, 4), accent)
	Widgets.corner(strip, 0.5)
	local icon = Widgets.label(
		frame,
		"Icon",
		Glyphs.StationIcon[id] or "?",
		30,
		UDim2.fromOffset(44, 44),
		UDim2.fromOffset(6, 10)
	)
	local name = Widgets.label(frame, "Name", def.name, 24, UDim2.new(1, -56, 0, 30), UDim2.fromOffset(50, 10), true)
	name.TextXAlignment = Enum.TextXAlignment.Left
	local sub = Widgets.label(frame, "Sub", "", 18, UDim2.new(1, -12, 0, 26), UDim2.fromOffset(6, 52), false)
	local badge = Widgets.label(frame, "Badge", "!", 26, UDim2.fromOffset(30, 30), UDim2.new(1, -18, 0, -14), true)
	badge.BackgroundColor3 = hardColor
	badge.BackgroundTransparency = 0
	Widgets.corner(badge, 0.5)
	badge.ZIndex = 3
	badge.Visible = false
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	hubTrove:Add(gui)
	hubTrove:Add(anchor)
	markers[id] = {
		id = id,
		anchor = anchor,
		gui = gui,
		frame = frame,
		icon = icon,
		name = name,
		sub = sub,
		badge = badge,
		stopGlow = nil,
		bob = bob,
	}
end

---------------------------------------------------------------------------------------------
-- Station models: grey out locked ones, label the prompt with the level

local function stationModelOf(anchor: Instance): Instance
	local parent = anchor.Parent
	if parent and parent:IsA("Model") then
		return parent
	end
	return anchor
end

local function decorateStation(anchor: Instance)
	local id = anchor:GetAttribute(Protocol.Attr.StationId)
	if type(id) ~= "string" or stationDef(id) == nil or not anchor:IsA("BasePart") then
		return
	end
	local def = stationDef(id)
	local unlocked = stationUnlocked(id)
	local dim = not unlocked or isPlaceholder(def)
	local h: Highlight? = dimHighlights[id]
	if dim then
		if h == nil then
			local fresh = Instance.new("Highlight")
			fresh.Name = "StationDim_" .. id
			fresh.FillColor = Theme.Disabled
			fresh.FillTransparency = DIM_FILL
			fresh.OutlineTransparency = 1
			fresh.DepthMode = Enum.HighlightDepthMode.Occluded
			fresh.Parent = fxFolder
			hubTrove:Add(fresh)
			dimHighlights[id] = fresh
			h = fresh
		end
		assert(h ~= nil, "unreachable")
		h.Adornee = stationModelOf(anchor)
		h.Enabled = ClientState.inHub()
	elseif h then
		h.Enabled = false
	end
	-- The server builds one neutral prompt; this player's copy says what the tap will do.
	local prompt = anchor:FindFirstChildOfClass("ProximityPrompt")
	if prompt then
		prompt.ObjectText = def.name
		if not unlocked then
			prompt.ActionText = string.format("Lv %d", unlockLevel(def.unlock))
		elseif isPlaceholder(def) then
			prompt.ActionText = "Soon"
		else
			prompt.ActionText = "Open"
		end
	end
end

local function decorateAllStations()
	if not hosted then
		return
	end
	for _, anchor in CollectionService:GetTagged(Protocol.Tag.Station) do
		decorateStation(anchor)
	end
end

---------------------------------------------------------------------------------------------
-- Sky beam on a station unlock (05 §3.1 step 1: one beam per level)

local function beamFor(stationId: string)
	local def = stationDef(stationId)
	local VFX = controller("VFXController")
	if def == nil or VFX == nil or VFX.stationBeam == nil then
		return
	end
	VFX.stationBeam(Vector3.new(def.pos[1], 0, def.pos[2]), Hub.BeamSeconds)
	local view = markers[stationId]
	if view then
		Widgets.pop(view.frame, 0.4)
	end
end

local function onLevelUp(unlocks: { string })
	local found: string? = nil
	for _, unlockId in unlocks do
		for _, id in Hub.StationOrder do
			local def = stationDef(id)
			if def.unlock == unlockId and not isPlaceholder(def) then
				found = id
			end
		end
	end
	if found == nil then
		return
	end
	if ClientState.inHub() then
		beamFor(found)
	else
		pendingBeam = found
	end
end

---------------------------------------------------------------------------------------------
-- Lumi's lines

local function heroCount(): number
	local p = ClientState.get()
	local n = 0
	if p then
		for _ in p.heroes do
			n += 1
		end
	end
	return n
end

local function islandHealed(): boolean
	local p = ClientState.get()
	if p == nil then
		return false
	end
	local last = Glimmerwood.ZoneOrder[#Glimmerwood.ZoneOrder]
	local zone = (Glimmerwood.Zones :: any)[last]
	return zone ~= nil and p.world.bossesBeaten[zone.boss] == true
end

-- What Lumi has to say right now, most useful first (all lines live in Config/Lumi.Hub).
local function lumiLines(): { string }
	local keys: { string } = {}
	local function add(key: string)
		if not table.find(keys, key) then
			table.insert(keys, key)
		end
	end
	if not ClientState.firstOpenDone(Protocol.FirstOpen.Map) then
		add("firstArrival")
	end
	if #ClientState.sparkOffer() > 0 then
		add("sparkReady")
	end
	if ClientState.isUnlocked("forge") and not ClientState.firstOpenDone(Protocol.FirstOpen.Forge) then
		add("forgeUnlocked")
	end
	if ClientState.isUnlocked("dailyGoals") and not ClientState.firstOpenDone(Protocol.FirstOpen.Daily) then
		add("dailyUnlocked")
	end
	if ClientState.isUnlocked("party") and not ClientState.firstOpenDone(Protocol.FirstOpen.Board) then
		add("partyUnlocked")
	end
	if ClientState.isUnlocked("secondHero") and heroCount() < #Heroes.Playable then
		add("secondHero")
	end
	if islandHealed() then
		add("islandHealed")
	end
	add("firstArrival") -- "Tap the Map to adventure!" is always good advice
	add("welcomeBack")
	local out: { string } = {}
	for _, key in keys do
		local text = (Lumi.Hub :: any)[key]
		if type(text) == "string" then
			table.insert(out, text)
		end
	end
	return out
end

local function showLumiBubble(text: string, chirp: boolean)
	lumiToken += 1
	local token = lumiToken
	lumiText.Text = text
	lumiGui.Enabled = true
	Widgets.pop(lumiText, 0.15)
	if chirp then
		playSound(Lumi.ChirpSound)
	end
	task.delay(LUMI_LINE_SECONDS, function()
		if token == lumiToken then
			lumiGui.Enabled = false
		end
	end)
end

local function talkToLumi()
	-- The first tap may bring the server's own line (HubService); later taps walk our list.
	lumiAwaitUntil = os.clock() + LUMI_SERVER_WAIT
	local token = lumiToken
	task.delay(LUMI_SERVER_WAIT, function()
		if lumiToken ~= token then
			return -- the server line arrived and is on screen
		end
		local lines = lumiLines()
		if #lines == 0 then
			return
		end
		lumiCursor = lumiCursor % #lines + 1
		showLumiBubble(lines[lumiCursor], true)
	end)
end

---------------------------------------------------------------------------------------------
-- Show-off Stage placeholder (07 §3.3; the real behaviour is Beta)

local function stageSpotlight()
	stageToken += 1
	local token = stageToken
	local beam = stageBeam
	if beam == nil then
		local p = Instance.new("Part")
		p.Name = "StageSpotlight"
		p.Shape = Enum.PartType.Cylinder
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Color = Color.fromHex(Palette.LegendarySkyBeam)
		p.Transparency = 0.7
		hubTrove:Add(p)
		stageBeam = p
		beam = p
	end
	assert(beam ~= nil, "unreachable")
	local root = heroRoot()
	local x = if root then root.Position.X else Hub.Stage.pos[1]
	local z = if root then root.Position.Z else Hub.Stage.pos[2]
	local height = 40
	beam.Size = Vector3.new(height, 6, 6)
	-- Cylinders run along X: stand it up over the hero.
	beam.CFrame = CFrame.new(x, height / 2, z) * CFrame.Angles(0, 0, math.rad(90))
	beam.Transparency = 0.7
	beam.Parent = fxFolder
	task.delay(STAGE_SPOT_SECONDS, function()
		if token == stageToken then
			Widgets.tween(beam, 0.4, { Transparency = 1 })
			task.delay(0.45, function()
				if token == stageToken then
					beam.Transparency = 1
				end
			end)
		end
	end)
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Jump = true -- a little hop: the closest thing to a pose until emotes exist
	end
end

local function onStage()
	playSound("UIConfirm")
	stageSpotlight()
	toast("Show-off Stage opens soon!", "crown")
end

local function attachStagePrompt(part: Instance)
	if stagePrompt or not part:IsA("BasePart") then
		return
	end
	if part:GetAttribute(Protocol.Attr.InteractId) ~= Protocol.InteractId.Stage then
		return
	end
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "ShowOffPrompt"
	pp.ActionText = "Show off"
	pp.ObjectText = "Stage"
	pp.HoldDuration = 0
	pp.RequiresLineOfSight = false
	pp.MaxActivationDistance = Hub.Stage.radius + PROMPT_SLACK
	pp.Parent = part
	hubTrove:Add(pp)
	hubTrove:Add(function()
		stagePrompt = nil
	end)
	stagePrompt = pp
end

---------------------------------------------------------------------------------------------
-- Prism glow (per player at Alpha, ARCHITECTURE §5.15)

local function applyPrismGlow()
	local raw = localPlayer:GetAttribute(ATTR_PRISM_GLOW)
	local glow = if type(raw) == "number" and raw == raw then math.clamp(raw, 0, 1) else 0
	local world = Workspace:FindFirstChild("World")
	local prism = world and world:FindFirstChild("Prism", true)
	local core = prism and prism:FindFirstChild("Core")
	if core == nil or not core:IsA("BasePart") then
		return
	end
	core.Transparency = 0.75 - 0.65 * glow
	local light = core:FindFirstChildOfClass("PointLight")
	if light then
		light.Brightness = PRISM_BASE_BRIGHTNESS + (PRISM_GLOW_BRIGHTNESS - PRISM_BASE_BRIGHTNESS) * glow
		light.Range = 18 + 14 * glow
	end
end

---------------------------------------------------------------------------------------------
-- Prompt routing

local function onPromptTriggered(prompt: ProximityPrompt, player: Player)
	if player ~= localPlayer or not ClientState.inHub() then
		return
	end
	local part = prompt.Parent
	if part == nil then
		return
	end
	local stationId = part:GetAttribute(Protocol.Attr.StationId)
	if type(stationId) == "string" and CollectionService:HasTag(part, Protocol.Tag.Station) then
		HubController.openStation(stationId)
		return
	end
	local interactId = part:GetAttribute(Protocol.Attr.InteractId)
	if interactId == Protocol.InteractId.Lumi then
		talkToLumi()
	elseif interactId == Protocol.InteractId.Stage then
		onStage()
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function HubController.openStation(stationId: string)
	local def = stationDef(stationId)
	if def == nil then
		return
	end
	if not ClientState.isUnlocked(def.unlock) then
		toast(string.format(UI.Toasts.slotLocked, unlockLevel(def.unlock)), "lock")
		return
	end
	if isPlaceholder(def) then
		toast("Coming soon!", Glyphs.StationIcon[stationId])
		return
	end
	closeMenus()
	local target: any = nil
	local method = "open"
	if stationId == Protocol.StationId.Map then
		target = controller("MapController")
	elseif stationId == Protocol.StationId.Hero then
		target = controller("HeroPickerController")
	elseif stationId == Protocol.StationId.Stash then
		target, method = controller("BagController"), "openStash"
	elseif stationId == Protocol.StationId.Board then
		target = controller("PartyController")
	elseif stationId == Protocol.StationId.Forge then
		target = controller("ForgeController")
	end
	local fn = target and target[method]
	if type(fn) == "function" then
		fn()
	end
	-- The station is now "opened": its marker stops glowing even before the server ack lands.
	local view = markers[stationId]
	if view and view.stopGlow then
		view.stopGlow()
		view.stopGlow = nil
	end
end

function HubController.getStationMarker(stationId: string): GuiObject?
	local view = markers[stationId]
	return if view then view.frame else nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function buildLumiBubble()
	local pos = Hub.Lumi.pos
	lumiAnchor = anchorPart("LumiBubble", pos[1], LUMI_BUBBLE_HEIGHT, pos[2])
	hubTrove:Add(lumiAnchor)
	lumiGui = Instance.new("BillboardGui")
	lumiGui.Name = "LumiBubble"
	lumiGui.Size = UDim2.fromOffset(LUMI_BUBBLE_W, LUMI_BUBBLE_H)
	lumiGui.AlwaysOnTop = true
	lumiGui.LightInfluence = 0
	lumiGui.MaxDistance = 80
	lumiGui.ResetOnSpawn = false
	lumiGui.Enabled = false
	lumiGui.Adornee = lumiAnchor
	local bubble = Widgets.frame(lumiGui, "Bubble", UDim2.new(1, 0, 1, -14), nil, Theme.Parchment)
	Widgets.corner(bubble, 0.3)
	Widgets.stroke(bubble, 3)
	local tail = Widgets.label(lumiGui, "Tail", "▼", 22, UDim2.fromOffset(24, 18), UDim2.new(0.5, -12, 1, -18), true)
	tail.TextColor3 = Theme.Parchment
	local who = Widgets.label(
		bubble,
		"Name",
		Glyphs.ActionIcon.lumi .. " " .. Lumi.Name,
		18,
		UDim2.new(1, -16, 0, 22),
		UDim2.fromOffset(10, 4),
		true
	)
	who.TextXAlignment = Enum.TextXAlignment.Left
	who.TextColor3 = Color.fromHex(Palette.LumenSquare.Accent)
	Widgets.noStroke(who)
	lumiText = Widgets.label(bubble, "Text", "", 22, UDim2.new(1, -20, 1, -30), UDim2.fromOffset(10, 26), false)
	lumiText.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(lumiText)
	lumiGui.Parent = localPlayer:WaitForChild("PlayerGui")
	hubTrove:Add(lumiGui)
end

function HubController.Init(reg: Types.Registry)
	registry = reg
	hosted = PlaceKind.hosts("hub")
	if not hosted then
		return -- the API stays callable; there is just nothing to draw in this place
	end
	local folder = Instance.new("Folder")
	folder.Name = "HubClient"
	fxFolder = folder
	hubTrove:Add(folder)
	for _, id in Hub.StationOrder do
		buildMarker(id)
	end
	buildLumiBubble()
end

function HubController.Start()
	if not hosted then
		return
	end
	fxFolder.Parent = clientFx()
	local E = Protocol.StateEvent

	hubTrove:Connect(ProximityPromptService.PromptTriggered, onPromptTriggered)
	hubTrove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Station), decorateStation)
	hubTrove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Interactable), attachStagePrompt)
	for _, part in CollectionService:GetTagged(Protocol.Tag.Interactable) do
		attachStagePrompt(part)
	end
	hubTrove:Connect(localPlayer:GetAttributeChangedSignal(ATTR_GLOW_STATION), refreshMarkers)
	hubTrove:Connect(localPlayer:GetAttributeChangedSignal(ATTR_PRISM_GLOW), applyPrismGlow)

	hubTrove:Add(ClientState.onChanged(function(what: string)
		if what == "room" then
			refreshMarkers()
			decorateAllStations()
			if ClientState.inHub() then
				applyPrismGlow()
				if pendingBeam then
					local id = pendingBeam
					pendingBeam = nil
					task.delay(1, beamFor, id) -- let the travel screen fade first
				end
			else
				lumiGui.Enabled = false
			end
		elseif
			what == "level"
			or what == "profile"
			or what == "sparks"
			or what == "daily"
			or what == "tutorial"
			or what == "hero"
		then
			refreshMarkers()
			decorateAllStations()
		end
	end))
	hubTrove:Add(StateEvents.on(E.LevelUp, function(ev)
		if type(ev.unlocks) == "table" then
			onLevelUp(ev.unlocks)
		end
	end))
	hubTrove:Add(StateEvents.on(E.LumiLine, function(ev)
		-- Only the answer to a Lumi tap goes into her bubble; other lines stay on the HUD.
		if os.clock() <= lumiAwaitUntil and type(ev.text) == "string" then
			lumiAwaitUntil = 0
			showLumiBubble(ev.text, false)
		end
	end))

	-- Light per-frame work: the marker bob, the "!" badges and closing Lumi's bubble on walk-away.
	hubTrove:Connect(RunService.Heartbeat, function(dt: number)
		if not ClientState.inHub() then
			return
		end
		local t = os.clock()
		for _, view in markers do
			if view.stopGlow then
				view.bob.Scale = 1 + math.sin(t * 4) * 0.05
			end
		end
		badgeAcc += dt
		if badgeAcc < BADGE_POLL then
			return
		end
		badgeAcc = 0
		for _, view in markers do
			local def = stationDef(view.id)
			view.badge.Visible = stationUnlocked(view.id) and not isPlaceholder(def) and waitingAt(view.id)
		end
		if lumiGui.Enabled then
			local root = heroRoot()
			local pos = Hub.Lumi.pos
			if root then
				local dx, dz = root.Position.X - pos[1], root.Position.Z - pos[2]
				local r = Hub.Lumi.talkRadius * LUMI_WALK_AWAY
				if dx * dx + dz * dz > r * r then
					lumiToken += 1
					lumiGui.Enabled = false
				end
			end
		end
	end)

	refreshMarkers()
	decorateAllStations()
	applyPrismGlow()
end

function HubController.Destroy()
	trove:Clean()
end

return HubController
