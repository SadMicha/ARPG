--!strict
-- Lumen Square on the client (04 §2, 05 §3.1/§4.5, ARCHITECTURE §6.19). HubBuilder builds the
-- stations neutral; everything per player is drawn here:
--   * floating station markers (icon + name; locked = dim + 🔒 "Lv N" from the ladder; a "!" when
--     something waits there, e.g. new looks at the Shop or a new Floor at the Map; the newest
--     unlocked station glows; a killed feature says "Back soon!"), locked stations greyed out,
--   * one sky beam (VFXController.stationBeam) when a level-up unlocks a station,
--   * station ProximityPrompts → the right screen (Map, Hero, Stash, Board, Forge, Shop),
--   * Lumi: talking to her shows short lines in a speech bubble over her head,
--   * [v3] the Show-off Stage: a floating card + spotlight (gold for Supporters) over everyone the
--     server says is on stage (Request ShowoffStage, then ShowoffCard events); its prompt walks you on,
--   * [v3] Inspect: tap (or the "Inspect" prompt on) another player in the hub → InspectController,
--   * the Prism glow per player (HubService's PrismGlow attribute).
-- The golden trail toward a new station belongs to TutorialController's unlock guide.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Remotes = require(Shared.Net.Remotes)
local Social = require(Shared.Config.Social)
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
local Badge = require(UIFolder.Badge)
local WindowBody = require(UIFolder.WindowBody)
local InfoPanel = require(UIFolder.InfoPanel)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MARKER_HEIGHT = 13 -- studs above the floor (over the awnings)
local MARKER_W = 190
local MARKER_H = 96
local MARKER_BANNER_H = 46 -- the blue name banner; the sub line sits in the slate strip under it
local MARKER_ICON = 54 -- big tilted station icon over the banner's left end
local MARKER_MAX_DISTANCE = 160
local LUMI_BUBBLE_HEIGHT = 7.5
local LUMI_BUBBLE_W = 320
local LUMI_BUBBLE_H = 112
local LUMI_BANNER_H = 34
local LUMI_LINE_SECONDS = 5
local LUMI_SERVER_WAIT = 0.6 -- the server answers a Lumi prompt with its own LumiLine; prefer it
local LUMI_WALK_AWAY = 1.6 -- × Hub.Lumi.talkRadius: walking this far closes her bubble
local DIM_FILL = 0.55
local PROMPT_SLACK = 4 -- studs added to the stage radius for its local prompt
local PRISM_BASE_BRIGHTNESS = 0.6 -- mirrors HubBuilder's look for 0 and 1 glow
local PRISM_GLOW_BRIGHTNESS = 3
local ATTR_GLOW_STATION = Protocol.PlayerAttr.HubGlowStation
local ATTR_PRISM_GLOW = Protocol.PlayerAttr.PrismGlow
local BADGE_POLL = 0.5
local STAGE_CARD_W = 280
local STAGE_CARD_H = 118
local STAGE_BEAM_HEIGHT = 36
local STAGE_BEAM_WIDTH = 7
local INSPECT_PROMPT_RANGE = 10 -- studs; the server allows up to Social.Inspect.maxDistance
local INSPECT_RAY = 400
local ATTR_INSPECT = "InspectUserId" -- on our client-only Inspect prompts
local HERO_GLYPH: { [string]: string } = { brann = "🔨", mox = "🔧", vela = "🏹" }
-- Stations whose screen is a Beta feature with a kill switch (LiveConfig).
local STATION_KILL: { [string]: string } = { shop = "shop" }

local HubController = {}

type MarkerView = {
	id: string,
	anchor: Part,
	gui: BillboardGui,
	frame: Frame,
	banner: Frame,
	bannerFill: UIGradient,
	bannerBand: Frame?,
	bannerBandLine: Frame?,
	bannerRim: Frame?,
	icon: Widgets.IconView,
	name: TextLabel,
	sub: TextLabel,
	badge: Badge.Badge,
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
local badgeAcc = 0

type StageView = {
	userId: number,
	gui: BillboardGui,
	stroke: UIStroke,
	name: TextLabel,
	info: TextLabel,
	legend: TextLabel,
	badge: TextLabel,
	beam: Part,
}
local stageViews: { [number]: StageView } = {}
local stageFetchToken = 0
local inspectTroves: { [Player]: Trove.Trove } = {}
local inspectPrompts: { [Player]: ProximityPrompt } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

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
	"ShopController",
	"LeaderboardController",
	"InspectController",
	"WelcomeGiftController",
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
	elseif id == Protocol.StationId.Shop then
		return not ClientState.isKilled("shop") and not ClientState.firstOpenDone(Protocol.FirstOpen.Shop)
	elseif id == Protocol.StationId.Map then
		local climb = ClientState.climb()
		return climb ~= nil
			and climb.unlocked
			and not ClientState.isKilled("climb")
			and not ClientState.firstOpenDone(Protocol.FirstOpen.Climb)
	end
	return false
end

local function stationKilled(id: string): boolean
	local feature = STATION_KILL[id]
	return feature ~= nil and ClientState.isKilled(feature)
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
		view.sub.TextColor3 = Theme.Arcade.GoldText
	elseif stationKilled(view.id) then
		view.sub.Text = UI.Toasts.featureOff
		view.sub.TextColor3 = Theme.Arcade.GoldText
	elseif view.id == Protocol.StationId.Shop and waitingAt(view.id) then
		view.sub.Text = "New looks!"
		view.sub.TextColor3 = Theme.Arcade.GoldText
	elseif view.id == Protocol.StationId.Board and ClientState.isUnlocked("dailyGoals") then
		view.sub.Text = "Party · Goals"
		view.sub.TextColor3 = Theme.Text
	else
		view.sub.Text = ""
	end
	-- Blue banner = open, grey = locked or not built yet (UI_STYLE §1.5): the kit's measured
	-- banner, or the grey button colors on the same anatomy (face, top strip, light line, band).
	local dim = not unlocked or placeholder
	view.bannerFill.Color = if dim then Theme.linear(Theme.variant("grey")) else Theme.headerSequence("banner")
	local band = Theme.band(if dim then "grey" else "blue")
	if view.bannerBand then
		view.bannerBand.BackgroundColor3 = band.band
	end
	if view.bannerBandLine then
		view.bannerBandLine.BackgroundColor3 = band.line
	end
	if view.bannerRim then
		view.bannerRim.BackgroundColor3 = if dim then Theme.bevel("grey").top else Theme.Arcade.BannerRim
	end
	view.icon.text.TextTransparency = if dim then 0.45 else 0
	view.icon.image.ImageTransparency = if dim then 0.45 else 0
	view.name.TextTransparency = if dim then 0.3 else 0
	view.badge.set(unlocked and not placeholder and waitingAt(view.id))

	if glowing and view.stopGlow == nil then
		view.stopGlow = Widgets.glow(view.frame, Theme.Arcade.Highlight)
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
	-- A small Window like prestige.png: the dark window body with its solid grey rim, the kit's
	-- measured blue name banner (stepped face, top strip, light line, dark band), the station's big
	-- icon tilted over the banner's left end, a gold sub line under it and the kit's red "!" badge.
	local frame = Widgets.frame(
		gui,
		"Marker",
		UDim2.fromOffset(MARKER_W - MARKER_ICON / 2 - 8, MARKER_H - 14),
		UDim2.fromOffset(MARKER_ICON / 2, 10),
		Color3.new(1, 1, 1)
	)
	WindowBody.apply(frame, MARKER_BANNER_H)
	local bob = Instance.new("UIScale")
	bob.Parent = frame
	local banner = Widgets.windowChrome(frame, MARKER_BANNER_H, UI.Arcade.corner.window)
	local bannerFill = banner:FindFirstChildOfClass("UIGradient") :: UIGradient
	local bandFrame = banner:FindFirstChild("Band") :: Frame?
	local bandLine = if bandFrame then bandFrame:FindFirstChild("Line") :: Frame? else nil
	-- The station's own color as a thin accent under the banner (each station stays recognisable).
	local accent = Color.fromHex(def.color or Palette.PlayerCyan)
	local strip =
		Widgets.frame(frame, "Accent", UDim2.new(1, -16, 0, 4), UDim2.fromOffset(8, MARKER_BANNER_H + 8), accent)
	strip.ZIndex = 2
	local name = Widgets.label(
		banner,
		"Name",
		def.name,
		24,
		UDim2.new(1, -MARKER_ICON / 2 - 12, 1 - UI.Arcade.headerBandRatio, -4),
		UDim2.fromOffset(MARKER_ICON / 2 + 6, 2),
		true
	)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextWrapped = false
	name.ZIndex = 3
	Widgets.fit(name, name.TextSize)
	local sub =
		Widgets.label(frame, "Sub", "", 18, UDim2.new(1, -12, 0, 26), UDim2.fromOffset(6, MARKER_BANNER_H + 12), false)
	sub.ZIndex = 3
	local icon = Widgets.icon(
		gui,
		"Icon",
		Glyphs.StationIcon[id] or "?",
		MARKER_ICON - 8,
		UDim2.fromOffset(MARKER_ICON, MARKER_ICON)
	)
	icon.root.Position = UDim2.fromOffset(0, 0)
	icon.root.Rotation = UI.Arcade.window.iconTilt
	icon.root.ZIndex = 5
	icon.text.ZIndex = 5
	icon.image.ZIndex = 5
	local badge = Badge.new(frame)
	-- A color-blind change repaints the banner on the next pass of refreshMarker (deferred, so it
	-- runs after the kit banner's own repaint).
	Widgets.onRepaint(banner, function()
		task.defer(function()
			local view = markers[id]
			if view and hosted then
				refreshMarker(view)
			end
		end)
	end)
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	hubTrove:Add(gui)
	hubTrove:Add(anchor)
	markers[id] = {
		id = id,
		anchor = anchor,
		gui = gui,
		frame = frame,
		banner = banner,
		bannerFill = bannerFill,
		bannerBand = bandFrame,
		bannerBandLine = bandLine,
		bannerRim = banner:FindFirstChild("TopRim") :: Frame?,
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
	local welcome = ClientState.welcomeGift()
	if welcome and welcome.canClaim == true and not ClientState.isKilled("welcomeGifts") then
		add("giftReady")
	end
	if ClientState.isUnlocked("shop") and not ClientState.firstOpenDone(Protocol.FirstOpen.Shop) then
		add("shopOpen")
	end
	local climb = ClientState.climb()
	if climb and climb.unlocked and not ClientState.firstOpenDone(Protocol.FirstOpen.Climb) then
		add("climbOpen")
	end
	local p = ClientState.get()
	if p and p.world.unlockedZones.cc1 == true and p.world.zonesCleared.cc1 ~= true then
		add("coralcrestOpen")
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
	Widgets.pop(lumiText.Parent :: GuiObject, 0.1)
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
-- Show-off Stage (07 §3.3): HubService decides who stands on it; every client draws the cards

local function rootOf(player: Player?): BasePart?
	local character = player and player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	return if hrp and hrp:IsA("BasePart") then hrp else nil
end

local function removeStageView(userId: number)
	local view = stageViews[userId]
	if view == nil then
		return
	end
	stageViews[userId] = nil
	view.gui:Destroy()
	view.beam:Destroy()
end

local function clearStage()
	for userId in stageViews do
		removeStageView(userId)
	end
end

local function makeStageView(userId: number): StageView
	local gui = Instance.new("BillboardGui")
	gui.Name = "ShowoffCard_" .. userId
	gui.Size = UDim2.fromOffset(STAGE_CARD_W, STAGE_CARD_H)
	gui.StudsOffsetWorldSpace = Vector3.new(0, Social.Showoff.cardHeight, 0)
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.MaxDistance = MARKER_MAX_DISTANCE
	gui.ResetOnSpawn = false
	-- A bubble card built like prestige.png's inner info panel (grey rim, dark dropping face).
	local card = InfoPanel.new(gui, "Card", UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4))
	local stroke = card:FindFirstChildOfClass("UIStroke") :: UIStroke
	local name = Widgets.label(card, "Name", "", 24, UDim2.new(1, -16, 0, 30), UDim2.fromOffset(8, 4), true)
	name.ZIndex = 3
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.TextWrapped = false
	local info = Widgets.label(card, "Info", "", 18, UDim2.new(1, -16, 0, 24), UDim2.fromOffset(8, 34), false)
	local legend = Widgets.label(card, "Legendary", "", 18, UDim2.new(1, -16, 0, 24), UDim2.fromOffset(8, 58), true)
	legend.TextColor3 = hardColor
	name.TextColor3 = InfoPanel.TextGold
	local badge = Widgets.label(card, "Badge", "", 16, UDim2.new(1, -16, 0, 22), UDim2.fromOffset(8, 84), false)
	info.ZIndex = 3
	legend.ZIndex = 3
	badge.ZIndex = 3
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	local beam = Instance.new("Part")
	beam.Name = "StageSpotlight_" .. userId
	beam.Shape = Enum.PartType.Cylinder
	beam.Anchored = true
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.CastShadow = false
	beam.Material = Enum.Material.Neon
	beam.Transparency = 0.75
	beam.Size = Vector3.new(STAGE_BEAM_HEIGHT, STAGE_BEAM_WIDTH, STAGE_BEAM_WIDTH)
	beam.Parent = fxFolder
	local view: StageView = {
		userId = userId,
		gui = gui,
		stroke = stroke,
		name = name,
		info = info,
		legend = legend,
		badge = badge,
		beam = beam,
	}
	stageViews[userId] = view
	return view
end

local function setStageCard(userId: number, card: any)
	if type(card) ~= "table" or ClientState.isKilled("showoff") then
		removeStageView(userId)
		return
	end
	local fresh = stageViews[userId] == nil
	local view = stageViews[userId] or makeStageView(userId)
	local heroId = if type(card.heroId) == "string" then card.heroId else ""
	local heroDef = (Heroes :: any)[heroId]
	view.name.Text = if type(card.name) == "string" then card.name else "?"
	view.info.Text = string.format(
		"%s %s  ·  Lv %d  ·  %s%d",
		HERO_GLYPH[heroId] or "",
		if heroDef then heroDef.name else heroId,
		tonumber(card.level) or 1,
		Glyphs.ActionIcon.power,
		tonumber(card.power) or 0
	)
	view.legend.Text = if type(card.legendary) == "string" then "★ " .. card.legendary else ""
	local supporter, founder = card.supporter == true, card.founder == true
	local frameHex = if supporter then Palette.Nameplate.supporter elseif founder then Palette.Nameplate.founder else nil
	view.stroke.Color = if frameHex then Color.fromHex(frameHex) else Theme.Ink
	view.stroke.Thickness = if frameHex then UI.Arcade.outlinePx + 2 else UI.Arcade.outlinePx
	view.badge.Text = if supporter and founder
		then "Supporter · Founder"
		elseif supporter then "Supporter"
		elseif founder then "Founder"
		else ""
	-- Gold spotlight is the Supporter pass's thank-you (Shop spotlightGold); everyone else gets white.
	view.beam.Color = Color.fromHex(if supporter then Palette.Nameplate.supporter else Palette.LegendarySkyBeam)
	view.gui.Adornee = rootOf(Players:GetPlayerByUserId(userId)) :: any
	if fresh then
		Widgets.pop(view.name, 0.3)
		if userId == localPlayer.UserId then
			playSound("StageSpotlight")
		end
	end
end

local function fetchStage()
	stageFetchToken += 1
	local token = stageFetchToken
	if not ClientState.inHub() or ClientState.isKilled("showoff") then
		clearStage()
		return
	end
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.ShowoffStage, nil)
		end)
		if token ~= stageFetchToken or not ok or type(result) ~= "table" or not result.ok then
			return
		end
		local cards = if type(result.data) == "table" then result.data.cards else nil
		local seen: { [number]: boolean } = {}
		if type(cards) == "table" then
			for _, card in cards do
				local userId = if type(card) == "table" then tonumber(card.userId) else nil
				if userId then
					seen[userId] = true
					setStageCard(userId, card)
				end
			end
		end
		for userId in stageViews do
			if not seen[userId] then
				removeStageView(userId)
			end
		end
	end)
end

-- Spotlights follow their hero; ≤ Social.Showoff.maxOnStage of them, so this stays cheap.
local function stepStage()
	for userId, view in stageViews do
		local root = rootOf(Players:GetPlayerByUserId(userId))
		if root == nil then
			view.beam.Transparency = 1
			continue
		end
		if view.gui.Adornee ~= root then
			view.gui.Adornee = root
		end
		local pos = root.Position
		view.beam.Transparency = 0.75
		-- Cylinders run along X: stand it up over the hero.
		view.beam.CFrame = CFrame.new(pos.X, STAGE_BEAM_HEIGHT / 2, pos.Z) * CFrame.Angles(0, 0, math.rad(90))
	end
end

local function refreshStagePrompt()
	local pp = stagePrompt
	if pp then
		pp.Enabled = ClientState.inHub()
			and not ClientState.isKilled("showoff")
			and localPlayer:GetAttribute(Protocol.PlayerAttr.OnStage) ~= true
	end
end

-- The stage prompt walks you onto the stage; HubService notices and shows your card.
local function onStage()
	if ClientState.isKilled("showoff") then
		toast(UI.Toasts.featureOff)
		return
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:MoveTo(Vector3.new(Hub.Stage.pos[1], Hub.Stage.height, Hub.Stage.pos[2]))
	end
	playSound("UIConfirm")
end

local function attachStagePrompt(part: Instance)
	if stagePrompt or not part:IsA("BasePart") then
		return
	end
	local isStage = CollectionService:HasTag(part, Protocol.Tag.ShowoffStage)
		or part:GetAttribute(Protocol.Attr.InteractId) == Protocol.InteractId.Stage
	if not isStage then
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
	refreshStagePrompt()
end

---------------------------------------------------------------------------------------------
-- Inspect (07 §3.3): tap another hero in the hub, or use the "Inspect" prompt (gamepad/PC)

local function inspectAllowed(): boolean
	return ClientState.inHub() and not ClientState.isKilled("inspect")
end

local function openInspect(userId: number)
	if not inspectAllowed() or userId == localPlayer.UserId then
		return
	end
	local Inspect = controller("InspectController")
	if Inspect and Inspect.open then
		closeMenus()
		Inspect.open(userId)
	end
end

local function attachInspectPrompt(player: Player, character: Model)
	local hrp = character:WaitForChild("HumanoidRootPart", 5)
	if hrp == nil or not hrp:IsA("BasePart") or player.Parent == nil then
		return
	end
	local old = inspectPrompts[player]
	if old then
		old:Destroy()
	end
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "InspectPrompt"
	pp.ActionText = "Inspect"
	pp.ObjectText = player.DisplayName
	pp.HoldDuration = 0
	pp.RequiresLineOfSight = false
	pp.MaxActivationDistance = INSPECT_PROMPT_RANGE
	pp.KeyboardKeyCode = Enum.KeyCode.F -- E belongs to stations and Lumi
	pp.GamepadKeyCode = Enum.KeyCode.ButtonY
	pp.Enabled = inspectAllowed()
	pp:SetAttribute(ATTR_INSPECT, player.UserId)
	pp.Parent = hrp
	inspectPrompts[player] = pp
end

local function watchInspect(player: Player)
	if player == localPlayer or inspectTroves[player] then
		return
	end
	local t = hubTrove:Extend()
	inspectTroves[player] = t
	t:Connect(player.CharacterAdded, function(character: Model)
		attachInspectPrompt(player, character)
	end)
	t:Add(function()
		local pp = inspectPrompts[player]
		inspectPrompts[player] = nil
		if pp then
			pp:Destroy()
		end
	end)
	if player.Character then
		task.spawn(attachInspectPrompt, player, player.Character)
	end
end

local function refreshInspectPrompts()
	local on = inspectAllowed()
	for _, pp in inspectPrompts do
		pp.Enabled = on
	end
end

local function tryInspectAt(x: number, y: number)
	if not inspectAllowed() then
		return
	end
	for _, name in MENUS do
		local c = controller(name)
		if c and c.isOpen and c.isOpen() then
			return -- a tap on a menu's backdrop is not a tap on the world
		end
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local ray = camera:ScreenPointToRay(x, y)
	local ignore: { Instance } = { fxFolder }
	if localPlayer.Character then
		table.insert(ignore, localPlayer.Character)
	end
	rayParams.FilterDescendantsInstances = ignore
	local hit = Workspace:Raycast(ray.Origin, ray.Direction * INSPECT_RAY, rayParams)
	local node: Instance? = hit and hit.Instance
	while node and node ~= Workspace do
		if node:IsA("Model") then
			local player = Players:GetPlayerFromCharacter(node)
			if player then
				openInspect(player.UserId)
				return
			end
		end
		node = node.Parent
	end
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
	local inspectId = prompt:GetAttribute(ATTR_INSPECT)
	if type(inspectId) == "number" then
		openInspect(inspectId)
		return
	end
	if prompt == stagePrompt then
		onStage()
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
	if stationKilled(stationId) then
		toast(UI.Toasts.featureOff, Glyphs.StationIcon[stationId])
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
	elseif stationId == Protocol.StationId.Shop then
		target = controller("ShopController")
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
	-- A small banner bubble: the kit's measured blue name banner with Lumi's icon tilted over its
	-- left end, a body built like prestige.png's inner info panel holding her line, and a tail in
	-- the panel's bottom color pointing at her.
	local bubble = InfoPanel.new(lumiGui, "Bubble", UDim2.new(1, -16, 1, -26), UDim2.fromOffset(16, 12), LUMI_BANNER_H)
	local banner = Widgets.windowChrome(bubble, LUMI_BANNER_H, UI.Arcade.corner.window)
	local icon = Widgets.icon(lumiGui, "Icon", Glyphs.ActionIcon.lumi, 34, UDim2.fromOffset(44, 44))
	icon.root.Rotation = UI.Arcade.window.iconTilt
	icon.root.ZIndex = 5
	icon.text.ZIndex = 5
	icon.image.ZIndex = 5
	local who = Widgets.label(
		banner,
		"Name",
		Lumi.Name,
		22,
		UDim2.new(1, -40, 1 - UI.Arcade.headerBandRatio, -2),
		UDim2.fromOffset(32, 1),
		true
	)
	who.TextXAlignment = Enum.TextXAlignment.Left
	who.ZIndex = 3
	local tail = Widgets.label(lumiGui, "Tail", "▼", 24, UDim2.fromOffset(28, 18), UDim2.new(0.5, -6, 1, -20), true)
	tail.TextColor3 = InfoPanel.Bottom
	lumiText = Widgets.label(
		bubble,
		"Text",
		"",
		22,
		UDim2.new(1, -20, 1, -LUMI_BANNER_H - UI.Arcade.outlinePx - 8),
		UDim2.fromOffset(10, LUMI_BANNER_H + UI.Arcade.outlinePx + 4),
		false
	)
	lumiText.ZIndex = 3
	Widgets.fit(lumiText, lumiText.TextSize)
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
	hubTrove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.ShowoffStage), attachStagePrompt)
	for _, part in CollectionService:GetTagged(Protocol.Tag.ShowoffStage) do
		attachStagePrompt(part)
	end
	for _, part in CollectionService:GetTagged(Protocol.Tag.Interactable) do
		attachStagePrompt(part)
	end
	hubTrove:Connect(localPlayer:GetAttributeChangedSignal(Protocol.PlayerAttr.OnStage), refreshStagePrompt)
	hubTrove:Add(clearStage)

	-- Inspect: prompts on other heroes, and plain taps / clicks on them.
	hubTrove:Connect(Players.PlayerAdded, watchInspect)
	hubTrove:Connect(Players.PlayerRemoving, function(player: Player)
		local t = inspectTroves[player]
		if t then
			inspectTroves[player] = nil
			hubTrove:Remove(t)
		end
		removeStageView(player.UserId)
	end)
	for _, player in Players:GetPlayers() do
		watchInspect(player)
	end
	hubTrove:Connect(UserInputService.TouchTap, function(positions: { Vector2 }, processed: boolean)
		if not processed and positions[1] then
			tryInspectAt(positions[1].X, positions[1].Y)
		end
	end)
	hubTrove:Connect(UserInputService.InputBegan, function(input: InputObject, processed: boolean)
		if not processed and input.UserInputType == Enum.UserInputType.MouseButton1 then
			tryInspectAt(input.Position.X, input.Position.Y)
		end
	end)
	hubTrove:Add(StateEvents.on(E.ShowoffCard, function(ev)
		local userId = tonumber(ev.userId)
		if userId and ClientState.inHub() then
			setStageCard(userId, ev.card)
		end
	end))
	hubTrove:Connect(localPlayer:GetAttributeChangedSignal(ATTR_GLOW_STATION), refreshMarkers)
	hubTrove:Connect(localPlayer:GetAttributeChangedSignal(ATTR_PRISM_GLOW), applyPrismGlow)

	hubTrove:Add(ClientState.onChanged(function(what: string)
		if what == "room" then
			refreshMarkers()
			decorateAllStations()
			refreshStagePrompt()
			refreshInspectPrompts()
			fetchStage() -- arriving shows who is on stage; leaving clears the cards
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
			or what == "climb"
			or what == "welcome"
		then
			refreshMarkers()
			decorateAllStations()
		elseif what == "live" then
			refreshMarkers()
			decorateAllStations()
			refreshStagePrompt()
			refreshInspectPrompts()
			if ClientState.isKilled("showoff") then
				clearStage()
			elseif next(stageViews) == nil then
				fetchStage()
			end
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
		stepStage()
		local t = os.clock()
		local reduced = Widgets.isReducedMotion()
		for _, view in markers do
			if view.stopGlow then
				view.bob.Scale = if reduced then 1 else 1 + math.sin(t * 4) * 0.05
			end
		end
		badgeAcc += dt
		if badgeAcc < BADGE_POLL then
			return
		end
		badgeAcc = 0
		for _, view in markers do
			local def = stationDef(view.id)
			view.badge.set(stationUnlocked(view.id) and not isPlaceholder(def) and waitingAt(view.id))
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
	fetchStage()
end

function HubController.Destroy()
	trove:Clean()
end

return HubController
