--!strict
-- The Map (05 §5.3, ARCHITECTURE §6.16). In the hub: island pins (Glimmerwood lit, Coralcrest
-- Shores 🔒, two "?" pins), tap one → its 3 zones, each with ⚡ recommended Power and the only
-- difficulty marker: green ✓ (you are at or above it), orange ! (might be hard) or 🔒. The selected
-- zone shows its name and boss, then PLAY (Request StartZone) and, from L7, PLAY WITH FRIENDS
-- (opens the Party panel with that zone chosen). In a party only the leader can Play. The first
-- open is the Simple Mode moment: Lumi says "Tap the glowing zone!" and the lit zone glows.
-- In a run the same screen shows the room map (GetMapData run shape).
-- [v3] Coralcrest Shores lights up once a cc* zone opens (Lumi says so once). After the story the
-- Prism Climb crack pin appears: a Floor picker pre-set to your best Floor + 1 (◀ ▶), ⚡ with ✓ / !,
-- a Twist icon preview from Climb.TwistFromFloor (only the icon: the server picks the Twist), CLIMB
-- (Request StartClimb) and a trophy button for the leaderboard. In a party the leader's CLIMB needs
-- everyone Ready first (otherwise the Party panel opens with the Floor chosen).
--
-- The server decides everything (unlocks, Power status, who may start); this screen only draws
-- GetMapData and sends one request per tap.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Lumi = require(Shared.Config.Lumi)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local Enemies = require(Shared.Config.Enemies)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local IconText = require(UIFolder.IconText)
local Menu = require(UIFolder.Menu)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 760
local MENU_H = 520
local PIN_H = 70
local ZONE_H = 112
local INFO_H = 86
local BOTTOM_H = 74
local GAP = 10
local REFETCH_DEBOUNCE = 0.6 -- Request is limited to 2/s for the whole client
local UNKNOWN_PINS = 2 -- "?" pins after the real islands (05 §5.3 wireframe)
local ROOM_TILE = 96
local CLIMB_H = 190
local ARROW_W = 72
local TROPHY_W = 74
-- Room kind → Glyphs.ActionIcon key for the run's room map (crowns are Elite-only, so the Elite
-- room wears one).
local ROOM_ICON: { [string]: string } = {
	fight = "fight",
	bonus = "gift",
	elite = "crown",
	arena = "boss",
}
local BONUS_ICON: { [string]: string } = {
	treasure = "gift",
	crystalSmash = "gem",
	lanternGuard = "lantern",
}

local MapController = {}

type ZoneData = {
	id: string,
	name: string,
	unlocked: boolean,
	cleared: boolean,
	recommendedPower: number,
	status: string,
	boss: string?,
	bossName: string?,
}
type IslandData = { id: string, name: string, unlocked: boolean, zones: { ZoneData } }
type ZoneView = { toy: Widgets.ToyButton, title: TextLabel, power: TextLabel, badge: TextLabel }
type ClimbData = { unlocked: boolean, bestFloor: number, maxFloor: number, bestTime: number }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu

-- Hub view
local hubView: Frame
local pinRow: Frame
local islandTitle: TextLabel
local zoneRow: Frame
local zoneViews: { ZoneView } = {}
local infoName: TextLabel
local infoLine: TextLabel
local infoNote: TextLabel
local playToy: Widgets.ToyButton
local friendsToy: Widgets.ToyButton
local loadingLabel: TextLabel
local trophyToy: Widgets.ToyButton
local infoFrame: Frame

-- Climb view (the crack pin)
local climbFrame: Frame
local climbBest: TextLabel
local floorLabel: TextLabel
local floorPower: TextLabel
local twistLabel: TextLabel
local downToy: Widgets.ToyButton
local upToy: Widgets.ToyButton

-- Run view
local runView: Frame
local runTitle: TextLabel
local roomRow: Frame
local runNote: TextLabel

local mode: "hub" | "run" = "hub"
local islands: { IslandData } = {}
local selectedIsland = 1
local selectedZone: string? = nil
local busy = false
local fetchToken = 0
local lastFetchAt = -math.huge
local stopGlow: (() -> ())? = nil
local firstOpenSent = false
local runRoomsTrove = trove:Extend()
local pinTrove = trove:Extend()
local climbData: ClimbData? = nil
local climbSelected = false
local selectedFloor = 1
local climbAckSent = false
local coralcrestLineShown = false

local okColor = Color.fromHex(Palette.MintGreen)
local hardColor = Theme.rarityColor(Protocol.Rarity.Legendary)
-- Keyed by the Config biome ids the server sends as island ids ("Glimmerwood", "Coralcrest").
local glimmerwoodColor = Color.fromHex(Palette.Glimmerwood.Dominant)
local islandColors: { [string]: Color3 } = {
	[Glimmerwood.Biome.id] = glimmerwoodColor,
	[Coralcrest.Biome.id] = Color.fromHex(Palette.Coralcrest.Dominant),
}
local crackColor = Color.fromHex(Palette.PrismClimb.Dominant)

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

local function errText(err: string?): string
	return (err and (UI.Errors :: any)[err]) or "Try again"
end

local function request(kind: number, arg: any): Types.RequestResult
	local ok, result = pcall(function()
		return Remotes.wait().Request:InvokeServer(kind, arg)
	end)
	if ok and type(result) == "table" then
		return result :: Types.RequestResult
	end
	return { ok = false, err = "unavailable" }
end

local function zoneDef(zoneId: string): any
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

local function zoneLabel(zoneId: string): string
	local z = zoneDef(zoneId)
	return if z and z.label then z.label else zoneId
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function climbShown(): boolean
	local c = climbData
	return c ~= nil and c.unlocked and not ClientState.isKilled("climb")
end

local function highestFloor(): number
	local c = climbData
	local best = if c then c.bestFloor else 0
	return ClimbScaling.highestStartable(best, Climb.MinFloor, if c then c.maxFloor else Climb.MaxFloor)
end

local function floorStatus(floor: number): (number, string)
	local rec = ClimbScaling.recommendedPower(floor, Climb.RecommendedPowerFloor1, Climb.RecommendedPowerPerFloor)
	return rec, if ClientState.stats.power >= rec then "ok" else "hard"
end

-- Climbs never start on half a party: every member but the leader must be Ready.
local function partyAllReady(): boolean
	local party = ClientState.party()
	if party == nil then
		return true
	end
	for _, m in party.members do
		if m.userId ~= party.leaderUserId and not m.ready then
			return false
		end
	end
	return true
end

local function isMiniBoss(bossKey: string?): boolean
	local def = bossKey and (Enemies :: any)[bossKey]
	return def ~= nil and def.miniBoss == true
end

-- Text marker after a Power number ("✓" fine / "!" hard; "" when locked: the lock icon leads).
local function statusMarker(status: string): (string, Color3)
	if status == "locked" then
		return "", Theme.Disabled
	elseif status == "hard" then
		return "!", hardColor
	end
	return "✓", okColor
end

-- The icon that leads a Power line: a lock while locked, else the Power icon.
local function powerIcon(status: string): string
	return if status == "locked" then "lock" else "power"
end

local function findZone(zoneId: string?): ZoneData?
	if zoneId == nil then
		return nil
	end
	for _, island in islands do
		for _, z in island.zones do
			if z.id == zoneId then
				return z
			end
		end
	end
	return nil
end

-- The "lit" zone: the first unlocked zone you have not cleared yet (else the last unlocked one).
local function litZone(island: IslandData?): ZoneData?
	if island == nil then
		return nil
	end
	local lastUnlocked: ZoneData? = nil
	for _, z in island.zones do
		if z.unlocked then
			if not z.cleared then
				return z
			end
			lastUnlocked = z
		end
	end
	return lastUnlocked
end

local function inParty(): boolean
	return ClientState.party() ~= nil
end

local function endGlow()
	if stopGlow then
		stopGlow()
		stopGlow = nil
	end
end

---------------------------------------------------------------------------------------------
-- Hub view: drawing

local function refreshButtons()
	local z = findZone(selectedZone)
	local canPlay = if climbSelected then climbShown() else z ~= nil and z.unlocked
	local waiting = inParty() and not ClientState.isLeader()
	local word = if climbSelected then "CLIMB" else "PLAY"
	if waiting then
		IconText.clear(playToy.label, "Waiting for the leader")
		playToy.setColor(Theme.Disabled)
	elseif not canPlay then
		IconText.set(playToy.label, "lock", word)
		playToy.setColor(Theme.Disabled)
	elseif climbSelected and inParty() and not partyAllReady() then
		IconText.clear(playToy.label, "Everyone Ready?")
		playToy.setColor(Theme.Gold)
	else
		IconText.clear(playToy.label, if busy then "…" else word)
		playToy.setColor(if climbSelected then crackColor else Theme.Cyan)
	end
	playToy.label.TextColor3 = if climbSelected and canPlay and not waiting then Theme.White else Theme.Ink
	friendsToy.button.Visible = ClientState.isUnlocked("playWithFriends") and not ClientState.isKilled("party")
	friendsToy.setColor(if canPlay then Theme.Gold else Theme.Disabled)
	trophyToy.button.Visible = climbSelected and not ClientState.isKilled("leaderboard")
	-- PLAY / CLIMB takes whatever width the friends and trophy buttons leave.
	local trophyW = if trophyToy.button.Visible then TROPHY_W + GAP else 0
	if friendsToy.button.Visible then
		playToy.button.Size = UDim2.new(0.5, -GAP / 2 - trophyW / 2, 1, 0)
		friendsToy.button.Size = UDim2.new(0.5, -GAP / 2 - trophyW / 2, 1, 0)
		friendsToy.button.Position = UDim2.new(0.5, GAP / 2 - trophyW / 2, 0, 0)
	else
		playToy.button.Size = UDim2.new(1, -trophyW, 1, 0)
	end
end

local function refreshClimb()
	local c = climbData
	local top = highestFloor()
	selectedFloor = math.clamp(selectedFloor, Climb.MinFloor, top)
	if c and c.bestFloor > 0 then
		IconText.set(
			climbBest,
			"trophy",
			string.format(
				"Best: Floor %d%s",
				c.bestFloor,
				if c.bestTime > 0 then "  ·  " .. formatTime(c.bestTime) else ""
			)
		)
	else
		IconText.clear(climbBest, "Climb numbered Floors. Each one is harder!")
	end
	floorLabel.Text = string.format("Floor %d", selectedFloor)
	local rec, status = floorStatus(selectedFloor)
	local marker, color = statusMarker(status)
	IconText.set(floorPower, powerIcon(status), string.format("%d %s", rec, marker))
	floorPower.TextColor3 = color
	if selectedFloor >= Climb.TwistFromFloor then
		IconText.set(twistLabel, "portal", "Twist! One rule changes.")
		twistLabel.TextColor3 = Theme.Gold
	else
		IconText.clear(twistLabel, string.format("Twists start at Floor %d.", Climb.TwistFromFloor))
		twistLabel.TextColor3 = Theme.Text
	end
	downToy.setColor(if selectedFloor > Climb.MinFloor then Theme.Parchment else Theme.Disabled)
	upToy.setColor(if selectedFloor < top then Theme.Parchment else Theme.Disabled)
	downToy.label.TextColor3 = Theme.Ink
	upToy.label.TextColor3 = Theme.Ink
end

local function setClimbMode(on: boolean)
	climbSelected = on
	zoneRow.Visible = not on
	infoFrame.Visible = not on
	climbFrame.Visible = on
	if on then
		IconText.set(islandTitle, "crack", "PRISM CLIMB")
		refreshClimb()
		if not climbAckSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Climb) then
			climbAckSent = true
			Remotes.wait().Intent:FireServer(
				Protocol.IntentAction.TutorialAck,
				Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Climb
			)
		end
	end
	refreshButtons()
end

local function refreshInfo()
	local z = findZone(selectedZone)
	if z == nil then
		infoName.Text = ""
		infoLine.Text = ""
		infoNote.Text = ""
		return
	end
	infoName.Text = string.format("%s  %s", zoneLabel(z.id), z.name)
	local marker = statusMarker(z.status)
	local bossWord = if isMiniBoss(z.boss) then "Mini-boss" else "Boss"
	local bossName = z.bossName or ""
	IconText.set(
		infoLine,
		powerIcon(z.status),
		string.format("%d %s     %s: %s", z.recommendedPower, marker, bossWord, bossName)
	)
	if not z.unlocked then
		infoNote.Text = UI.Toasts.zoneLocked
	elseif z.status == "hard" then
		infoNote.Text = "This might be hard. Upgrade gear or bring friends!"
	elseif z.cleared then
		infoNote.Text = "Cleared! Play again for more loot."
	else
		infoNote.Text = ""
	end
end

local function refreshZones()
	if climbSelected then
		refreshClimb()
		refreshButtons()
		return
	end
	local island = islands[selectedIsland]
	local zones = if island then island.zones else {}
	IconText.clear(islandTitle, if island then string.upper(island.name) else "")
	for i, view in zoneViews do
		local z = zones[i]
		view.toy.button.Visible = z ~= nil
		if z == nil then
			continue
		end
		local marker, markerColor = statusMarker(z.status)
		view.title.Text = zoneLabel(z.id)
		if z.unlocked then
			IconText.set(view.power, "power", string.format("%d %s", z.recommendedPower, marker))
			view.power.TextColor3 = markerColor
			view.toy.setColor(if z.id == selectedZone then Theme.Cyan else Theme.Parchment)
		else
			IconText.set(view.power, "lock", "")
			view.power.TextColor3 = Theme.Ink
			view.toy.setColor(Theme.Disabled)
		end
		view.title.TextColor3 = Theme.Ink
		view.badge.Visible = z.cleared
	end
	refreshInfo()
	refreshButtons()
end

local function selectZone(zoneId: string)
	selectedZone = zoneId
	refreshZones()
end

local function rebuildPins()
	pinTrove:Clean()
	local crack = climbShown()
	local unknown = if crack then UNKNOWN_PINS - 1 else UNKNOWN_PINS
	local total = #islands + (if crack then 1 else 0) + unknown
	local width = UDim2.new(1 / total, -GAP, 1, 0)
	for i, island in islands do
		local all = #island.zones > 0
		for _, z in island.zones do
			all = all and z.cleared
		end
		local text = island.name
		local textIcon = if not island.unlocked then "lock" elseif all then "check" else nil
		local toy = Widgets.toyButton(
			pinRow,
			"Island_" .. island.id,
			width,
			nil,
			if island.unlocked then (islandColors[island.id] or glimmerwoodColor) else Theme.Disabled,
			text,
			20
		)
		IconText.set(toy.label, textIcon, text)
		toy.button.LayoutOrder = i
		pinTrove:Add(toy.button)
		if i == selectedIsland and island.unlocked and not climbSelected then
			toy.stroke.Color = Theme.Cyan
			toy.stroke.Thickness = 4
		end
		pinTrove:Connect(toy.button.Activated, function()
			playSound("UIClick")
			if not island.unlocked then
				toast("Coming soon!", "lock")
				return
			end
			selectedIsland = i
			local lit = litZone(island)
			selectedZone = if lit then lit.id else nil
			setClimbMode(false)
			rebuildPins()
			refreshZones()
		end)
	end
	if crack then
		local toy = Widgets.toyButton(pinRow, "Crack", width, nil, crackColor, "Prism Climb", 20)
		IconText.set(toy.label, "crack", "Prism Climb")
		toy.button.LayoutOrder = #islands + 1
		pinTrove:Add(toy.button)
		if climbSelected then
			toy.stroke.Color = Theme.Cyan
			toy.stroke.Thickness = 4
		elseif not ClientState.firstOpenDone(Protocol.FirstOpen.Climb) then
			pinTrove:Add(Widgets.glow(toy.face, crackColor)) -- the crack glows until it is first opened
		end
		pinTrove:Connect(toy.button.Activated, function()
			playSound("CrackOpen")
			endGlow()
			selectedFloor = highestFloor()
			setClimbMode(true)
			rebuildPins()
		end)
	elseif climbSelected then
		setClimbMode(false)
	end
	local offset = #islands + (if crack then 1 else 0)
	for j = 1, unknown do
		local toy = Widgets.toyButton(pinRow, "Unknown" .. j, width, nil, Theme.Disabled, "?", 30)
		toy.button.LayoutOrder = offset + j
		pinTrove:Add(toy.button)
		toy.button.Active = false
		toy.button.AutoButtonColor = false
	end
end

local function applyHubData(data: any)
	table.clear(islands)
	if type(data) == "table" and type(data.islands) == "table" then
		for _, raw in data.islands do
			if type(raw) ~= "table" or type(raw.id) ~= "string" then
				continue
			end
			local zones: { ZoneData } = {}
			if type(raw.zones) == "table" then
				for _, rz in raw.zones do
					if type(rz) == "table" and type(rz.id) == "string" then
						table.insert(zones, {
							id = rz.id,
							name = if type(rz.name) == "string" then rz.name else rz.id,
							unlocked = rz.unlocked == true,
							cleared = rz.cleared == true,
							recommendedPower = tonumber(rz.recommendedPower) or 0,
							status = if type(rz.status) == "string" then rz.status else "locked",
							boss = if type(rz.boss) == "string" then rz.boss else nil,
							bossName = if type(rz.bossName) == "string" then rz.bossName else nil,
						})
					end
				end
			end
			table.insert(islands, {
				id = raw.id,
				name = if type(raw.name) == "string" then raw.name else raw.id,
				unlocked = raw.unlocked == true,
				zones = zones,
			})
		end
	end
	local c = if type(data) == "table" then data.climb else nil
	local mirror = ClientState.climb()
	if type(c) == "table" then
		climbData = {
			unlocked = c.unlocked == true,
			bestFloor = tonumber(c.bestFloor) or 0,
			maxFloor = tonumber(c.maxFloor) or Climb.MaxFloor,
			bestTime = if mirror then mirror.bestTime else 0,
		}
	elseif mirror then
		climbData = {
			unlocked = mirror.unlocked,
			bestFloor = mirror.bestFloor,
			maxFloor = Climb.MaxFloor,
			bestTime = mirror.bestTime,
		}
	else
		climbData = nil
	end
	if islands[selectedIsland] == nil or not islands[selectedIsland].unlocked then
		selectedIsland = 1
	end
	-- A freshly opened island: jump to it and let Lumi say so once.
	for i, island in islands do
		if island.id == Coralcrest.Biome.id and island.unlocked and not coralcrestLineShown then
			local anyCleared = false
			for _, z in island.zones do
				anyCleared = anyCleared or z.cleared
			end
			if not anyCleared then
				coralcrestLineShown = true
				selectedIsland = i
				selectedZone = nil
				local HUD = controller("HUDController")
				if HUD and HUD.showLumi then
					HUD.showLumi(Lumi.Hub.coralcrestOpen)
				end
			end
		end
	end
	if findZone(selectedZone) == nil then
		local lit = litZone(islands[selectedIsland])
		selectedZone = if lit then lit.id else nil
	end
	rebuildPins()
	refreshZones()
end

-- Simple Mode first open (05 §3.1 step 3): Lumi's line, the lit zone glows, then ack once.
local function firstOpenMoment()
	if firstOpenSent or ClientState.firstOpenDone(Protocol.FirstOpen.Map) then
		return
	end
	firstOpenSent = true
	local HUD = controller("HUDController")
	if HUD and HUD.showLumi then
		HUD.showLumi(Lumi.Hub.firstMap)
	end
	local lit = litZone(islands[selectedIsland])
	if lit then
		for i, z in islands[selectedIsland].zones do
			if z.id == lit.id and zoneViews[i] then
				endGlow()
				stopGlow = Widgets.glow(zoneViews[i].toy.face)
			end
		end
	end
	Remotes.wait().Intent
		:FireServer(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Map)
end

---------------------------------------------------------------------------------------------
-- Run view: the room map

local function applyRunData(data: any)
	runRoomsTrove:Clean()
	if type(data) ~= "table" then
		runTitle.Text = "Map"
		return
	end
	local level = tonumber(data.level)
	local name = if type(data.name) == "string" then data.name else zoneLabel(tostring(data.zoneId))
	runTitle.Text = if level then string.format("%s  ·  Lv %d", name, level) else name
	local rooms = if type(data.rooms) == "table" then data.rooms else {}
	local n = #rooms
	local currentKind = ""
	for i, room in rooms do
		if type(room) ~= "table" then
			continue
		end
		local kind = if type(room.kind) == "string" then room.kind else "fight"
		local icon = ROOM_ICON[kind] or "fight"
		if kind == "bonus" and type(room.bonusKind) == "string" then
			icon = BONUS_ICON[room.bonusKind] or icon
		end
		local current = room.current == true
		local cleared = room.cleared == true
		if current then
			currentKind = kind
		end
		local color = if current then Theme.Cyan elseif cleared then Theme.Parchment else Theme.Disabled
		local tile = Widgets.frame(roomRow, "Room" .. i, UDim2.fromOffset(ROOM_TILE, ROOM_TILE), nil, color)
		tile.LayoutOrder = i * 2
		Widgets.corner(tile, 0.25)
		local stroke = Widgets.stroke(tile, if current then 4 else 2)
		if kind == "elite" then
			stroke.Color = Theme.Elite
		end
		runRoomsTrove:Add(tile)
		local glyph = Widgets.label(tile, "Icon", "", 38, UDim2.fromScale(1, 0.7), nil, true)
		Widgets.setIcon(glyph, icon, 0.85)
		IconText.fade(glyph, if cleared and not current then 0.4 else 0)
		local caption = Widgets.label(
			tile,
			"Caption",
			if current then "You" else tostring(i),
			18,
			UDim2.fromScale(1, 0.3),
			UDim2.fromScale(0, 0.68),
			true
		)
		caption.TextColor3 = if current then Theme.Ink else Theme.Text
		if current then
			Widgets.noStroke(caption)
		end
		if cleared then
			local tick =
				Widgets.label(tile, "Cleared", "", 22, UDim2.fromOffset(28, 28), UDim2.new(1, -22, 0, -8), true)
			Widgets.setIcon(tick, "check")
			tick.TextColor3 = okColor
			tick.ZIndex = 3
		end
		if i < n then
			local link = Widgets.label(roomRow, "Link" .. i, "➜", 22, UDim2.fromOffset(24, ROOM_TILE), nil, true)
			link.LayoutOrder = i * 2 + 1
			link.TextColor3 = Color.fromHex(Palette.GoldenTrail)
			runRoomsTrove:Add(link)
		end
	end
	runNote.Text = if currentKind == "arena"
		then "Boss room! Dodge the red circles."
		elseif currentKind == "bonus" then "Bonus room: grab the extra loot!"
		else "Follow the golden path to the next door."
end

---------------------------------------------------------------------------------------------
-- Fetching

local function fetch()
	fetchToken += 1
	local token = fetchToken
	lastFetchAt = os.clock()
	loadingLabel.Visible = #islands == 0 and mode == "hub"
	task.spawn(function()
		local result = request(Protocol.RequestKind.GetMapData, nil)
		if token ~= fetchToken or not menu.isOpen() then
			return
		end
		loadingLabel.Visible = false
		if not result.ok then
			if result.err ~= "rateLimited" then
				toast(errText(result.err))
			end
			return
		end
		local data = result.data
		-- The server answers with the shape for where we really are (hub or run).
		local isRunShape = type(data) == "table" and type(data.rooms) == "table"
		mode = if isRunShape then "run" else "hub"
		hubView.Visible = mode == "hub"
		runView.Visible = mode == "run"
		menu.title.Text = if mode == "run" then "ROOM MAP" else "MAP"
		if mode == "run" then
			applyRunData(data)
		else
			applyHubData(data)
			firstOpenMoment()
		end
	end)
end

-- Refetch on changes, but never faster than the shared Request budget allows.
local function scheduleFetch()
	if not menu.isOpen() then
		return
	end
	local wait = math.max(0, REFETCH_DEBOUNCE - (os.clock() - lastFetchAt))
	local token = fetchToken
	task.delay(wait, function()
		if token == fetchToken and menu.isOpen() then
			fetch()
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Actions

local function startZone(zoneId: string)
	if busy then
		return
	end
	busy = true
	refreshButtons()
	local HUD = controller("HUDController")
	if HUD and HUD.setTravelRetry then
		-- "Try again" on a failed teleport re-sends exactly this request.
		HUD.setTravelRetry(function()
			request(Protocol.RequestKind.StartZone, zoneId)
		end)
	end
	local result = request(Protocol.RequestKind.StartZone, zoneId)
	busy = false
	if result.ok then
		playSound("UIConfirm")
		if inParty() then
			toast("Party: get Ready!", "flag")
		end
		menu.close()
	else
		toast(errText(result.err))
		refreshButtons()
	end
end

local function openPartyForClimb(floor: number)
	local Party = controller("PartyController")
	if Party == nil or Party.open == nil then
		return
	end
	if Party.setClimb then
		Party.setClimb(floor)
	end
	menu.close()
	Party.open()
end

local function startClimb(floor: number)
	if busy then
		return
	end
	busy = true
	refreshButtons()
	local HUD = controller("HUDController")
	if HUD and HUD.setTravelRetry then
		HUD.setTravelRetry(function()
			request(Protocol.RequestKind.StartClimb, floor)
		end)
	end
	local result = request(Protocol.RequestKind.StartClimb, floor)
	busy = false
	if result.ok then
		playSound("CrackOpen")
		menu.close()
	else
		toast(errText(result.err))
		refreshButtons()
	end
end

local function onPlay()
	playSound("UIClick")
	if climbSelected then
		if not climbShown() then
			toast(UI.Toasts.featureOff)
			return
		end
		if inParty() and not ClientState.isLeader() then
			toast(UI.Errors.notLeader)
			return
		end
		if inParty() and not partyAllReady() then
			toast("Everyone needs to be Ready!", "flag")
			openPartyForClimb(selectedFloor)
			return
		end
		task.spawn(startClimb, selectedFloor)
		return
	end
	local z = findZone(selectedZone)
	if z == nil then
		return
	end
	if inParty() and not ClientState.isLeader() then
		toast(UI.Errors.notLeader)
		return
	end
	if not z.unlocked then
		toast(UI.Toasts.zoneLocked, "lock")
		return
	end
	task.spawn(startZone, z.id)
end

local function onFriends()
	playSound("UIClick")
	if climbSelected then
		if climbShown() then
			openPartyForClimb(selectedFloor)
		end
		return
	end
	local z = findZone(selectedZone)
	if z == nil or not z.unlocked then
		toast(UI.Toasts.zoneLocked, "lock")
		return
	end
	local Party = controller("PartyController")
	if Party == nil or Party.open == nil then
		return
	end
	if Party.setZone then
		Party.setZone(z.id)
	end
	menu.close()
	Party.open()
end

---------------------------------------------------------------------------------------------
-- Build

local function buildHubView()
	hubView = Widgets.frame(menu.body, "Hub", UDim2.fromScale(1, 1))

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Content"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 1, -BOTTOM_H - GAP)
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.Parent = hubView
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, GAP)
	list.Parent = scroll

	pinRow = Widgets.frame(scroll, "Islands", UDim2.new(1, -8, 0, PIN_H))
	pinRow.LayoutOrder = 1
	local pinList = Instance.new("UIListLayout")
	pinList.FillDirection = Enum.FillDirection.Horizontal
	pinList.SortOrder = Enum.SortOrder.LayoutOrder
	pinList.Padding = UDim.new(0, GAP)
	pinList.Parent = pinRow

	islandTitle = Widgets.label(scroll, "IslandTitle", "", 24, UDim2.new(1, -8, 0, 30), nil, true)
	islandTitle.LayoutOrder = 2
	islandTitle.TextXAlignment = Enum.TextXAlignment.Left

	zoneRow = Widgets.frame(scroll, "Zones", UDim2.new(1, -8, 0, ZONE_H))
	zoneRow.LayoutOrder = 3
	local zoneList = Instance.new("UIListLayout")
	zoneList.FillDirection = Enum.FillDirection.Horizontal
	zoneList.SortOrder = Enum.SortOrder.LayoutOrder
	zoneList.Padding = UDim.new(0, GAP)
	zoneList.Parent = zoneRow
	for i = 1, #Glimmerwood.ZoneOrder do
		local toy = Widgets.toyButton(
			zoneRow,
			"Zone" .. i,
			UDim2.new(1 / #Glimmerwood.ZoneOrder, -GAP, 1, 0),
			nil,
			Theme.Parchment,
			"",
			20
		)
		toy.button.LayoutOrder = i
		toy.label.Visible = false
		local title = Widgets.label(toy.face, "Title", "", 34, UDim2.fromScale(1, 0.55), nil, true)
		title.ZIndex = 4
		Widgets.noStroke(title)
		local power = Widgets.label(toy.face, "Power", "", 22, UDim2.fromScale(1, 0.4), UDim2.fromScale(0, 0.52), true)
		power.ZIndex = 4
		local badge =
			Widgets.label(toy.face, "Cleared", "", 22, UDim2.fromOffset(30, 30), UDim2.new(1, -32, 0, 2), true)
		badge.ZIndex = 4
		Widgets.setIcon(badge, "check")
		badge.Visible = false
		zoneViews[i] = { toy = toy, title = title, power = power, badge = badge }
		trove:Connect(toy.button.Activated, function()
			local island = islands[selectedIsland]
			local z = island and island.zones[i]
			if z == nil then
				return
			end
			playSound("UIClick")
			endGlow()
			if not z.unlocked then
				toast(UI.Toasts.zoneLocked, "lock")
			end
			selectZone(z.id)
		end)
	end

	local info = Widgets.frame(scroll, "Info", UDim2.new(1, -8, 0, INFO_H), nil, Theme.Ink)
	infoFrame = info
	info.LayoutOrder = 4
	info.BackgroundTransparency = 0.5
	Widgets.corner(info, 0.15)
	infoName = Widgets.label(info, "Name", "", 26, UDim2.new(1, -20, 0, 32), UDim2.fromOffset(10, 4), true)
	infoName.TextXAlignment = Enum.TextXAlignment.Left
	infoLine = Widgets.label(info, "Line", "", 20, UDim2.new(1, -20, 0, 24), UDim2.fromOffset(10, 36), false)
	infoLine.TextXAlignment = Enum.TextXAlignment.Left
	infoNote = Widgets.label(info, "Note", "", 18, UDim2.new(1, -20, 0, 22), UDim2.fromOffset(10, 60), false)
	infoNote.TextXAlignment = Enum.TextXAlignment.Left
	infoNote.TextColor3 = Theme.Gold

	-- The crack's Floor picker replaces the zone row and info while the crack pin is selected.
	climbFrame = Widgets.frame(scroll, "Climb", UDim2.new(1, -8, 0, CLIMB_H), nil, Theme.Ink)
	climbFrame.LayoutOrder = 3
	climbFrame.BackgroundTransparency = 0.45
	climbFrame.Visible = false
	Widgets.corner(climbFrame, 0.1)
	Widgets.stroke(climbFrame, 3, crackColor)
	climbBest = Widgets.label(climbFrame, "Best", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 6), false)
	climbBest.TextXAlignment = Enum.TextXAlignment.Left
	local picker = Widgets.frame(climbFrame, "Picker", UDim2.new(1, -20, 0, 72), UDim2.fromOffset(10, 40))
	downToy = Widgets.toyButton(picker, "Down", UDim2.new(0, ARROW_W, 1, 0), nil, Theme.Parchment, "◀", 30)
	Widgets.setIcon(downToy.label, "arrowLeft", 0.6)
	upToy = Widgets.toyButton(
		picker,
		"Up",
		UDim2.new(0, ARROW_W, 1, 0),
		UDim2.new(1, -ARROW_W, 0, 0),
		Theme.Parchment,
		"▶",
		30
	)
	Widgets.setIcon(upToy.label, "arrowRight", 0.6)
	floorLabel = Widgets.label(
		picker,
		"Floor",
		"",
		40,
		UDim2.new(1, -ARROW_W * 2 - 20, 1, 0),
		UDim2.fromOffset(ARROW_W + 10, 0),
		true
	)
	floorPower = Widgets.label(climbFrame, "Power", "", 24, UDim2.new(1, -20, 0, 30), UDim2.fromOffset(10, 118), true)
	twistLabel = Widgets.label(climbFrame, "Twist", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 152), false)
	local function stepFloor(delta: number)
		local nextFloor = math.clamp(selectedFloor + delta, Climb.MinFloor, highestFloor())
		if nextFloor == selectedFloor then
			playSound("UIInvalid")
			if delta > 0 then
				toast(UI.Errors.floorLocked, "lock")
			end
			return
		end
		playSound("UIClick")
		selectedFloor = nextFloor
		refreshClimb()
		refreshButtons()
		Widgets.pop(floorLabel, 0.15)
	end
	trove:Connect(downToy.button.Activated, function()
		stepFloor(-1)
	end)
	trove:Connect(upToy.button.Activated, function()
		stepFloor(1)
	end)

	loadingLabel = Widgets.label(hubView, "Loading", "…", 40, UDim2.fromScale(1, 0.5), nil, true)
	loadingLabel.Visible = false

	local bottom = Widgets.frame(hubView, "Bottom", UDim2.new(1, 0, 0, BOTTOM_H), UDim2.new(0, 0, 1, -BOTTOM_H))
	playToy = Widgets.toyButton(bottom, "Play", UDim2.new(0.5, -GAP / 2, 1, 0), nil, Theme.Cyan, "PLAY", 30, nil, true)
	friendsToy = Widgets.toyButton(
		bottom,
		"PlayWithFriends",
		UDim2.new(0.5, -GAP / 2, 1, 0),
		UDim2.new(0.5, GAP / 2, 0, 0),
		Theme.Gold,
		"PLAY WITH FRIENDS",
		24,
		nil,
		true
	)
	friendsToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(playToy.label)
	Widgets.noStroke(friendsToy.label)
	trophyToy = Widgets.toyButton(
		bottom,
		"Leaderboard",
		UDim2.new(0, TROPHY_W, 1, 0),
		UDim2.new(1, -TROPHY_W, 0, 0),
		Theme.Parchment,
		"🏆",
		30
	)
	Widgets.setIcon(trophyToy.label, "trophy", 0.8)
	trophyToy.button.Visible = false
	trove:Connect(playToy.button.Activated, onPlay)
	trove:Connect(friendsToy.button.Activated, onFriends)
	trove:Connect(trophyToy.button.Activated, function()
		playSound("UIClick")
		local Board = controller("LeaderboardController")
		if Board and Board.open then
			menu.close()
			Board.open()
		end
	end)
end

local function buildRunView()
	runView = Widgets.frame(menu.body, "Run", UDim2.fromScale(1, 1))
	runView.Visible = false
	runTitle = Widgets.label(runView, "Zone", "", 28, UDim2.new(1, 0, 0, 40), nil, true)
	local holder = Instance.new("ScrollingFrame")
	holder.Name = "Rooms"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Size = UDim2.new(1, 0, 0, ROOM_TILE + 24)
	holder.Position = UDim2.fromOffset(0, 60)
	holder.CanvasSize = UDim2.new()
	holder.AutomaticCanvasSize = Enum.AutomaticSize.X
	holder.ScrollingDirection = Enum.ScrollingDirection.X
	holder.ScrollBarThickness = 6
	holder.Parent = runView
	roomRow = Widgets.frame(holder, "Row", UDim2.fromScale(1, 1))
	roomRow.AutomaticSize = Enum.AutomaticSize.X
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = roomRow
	runNote =
		Widgets.label(runView, "Note", "", 22, UDim2.new(1, 0, 0, 34), UDim2.fromOffset(0, ROOM_TILE + 100), false)
end

---------------------------------------------------------------------------------------------
-- Public API

function MapController.open()
	-- Hub or a run only: the prologue has no Map.
	if not ClientState.inHub() and ClientState.zone() == nil then
		return
	end
	if not ClientState.isUnlocked("map") then
		return
	end
	mode = if ClientState.inHub() then "hub" else "run"
	hubView.Visible = mode == "hub"
	runView.Visible = mode == "run"
	if not menu.open() then
		return
	end
	refreshButtons()
	fetch()
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = playToy.button
	end
end

-- Extension (contract gap): opens the Map straight on the Prism Climb crack (HUD / Lumi links).
function MapController.openClimb()
	MapController.open()
	if menu.isOpen() and ClientState.climb() and not ClientState.isKilled("climb") then
		climbData = climbData
			or {
				unlocked = true,
				bestFloor = (ClientState.climb() :: Types.ClimbSave).bestFloor,
				maxFloor = Climb.MaxFloor,
				bestTime = 0,
			}
		selectedFloor = highestFloor()
		setClimbMode(true)
		rebuildPins()
	end
end

function MapController.close()
	menu.close()
end

function MapController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function MapController.Init(reg: Types.Registry)
	registry = reg
	menu = Menu.new({
		name = "Map",
		title = "MAP",
		icon = "map",
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
	}, trove)
	buildHubView()
	buildRunView()
	trove:Add(menu.onClosed(function()
		endGlow()
		fetchToken += 1
	end))
end

function MapController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if not menu.isOpen() then
			return
		end
		if what == "world" or what == "level" or what == "climb" then
			scheduleFetch() -- a zone or Floor opened, or Power changed the ✓ / ! markers
		elseif what == "stats" and climbSelected then
			refreshClimb()
		elseif what == "party" then
			refreshButtons()
		elseif what == "live" and mode == "hub" then
			rebuildPins() -- a kill switch hides the crack pin / trophy / friends button
			refreshZones()
		end
	end))
	trove:Add(StateEvents.on(E.Room, function()
		if mode == "run" then
			scheduleFetch()
		end
	end))
	-- Travel or a new run: the screen is stale.
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
	trove:Add(StateEvents.on(E.ZoneStart, function()
		menu.close()
	end))
	trove:Add(StateEvents.on(E.Countdown, function(ev)
		if ev.reason == "party" and (tonumber(ev.seconds) or 0) > 0 then
			menu.close()
		end
	end))
	trove:Connect(Players.LocalPlayer.CharacterRemoving, function()
		busy = false
	end)
end

function MapController.Destroy()
	menu.close()
	trove:Clean()
end

return MapController
