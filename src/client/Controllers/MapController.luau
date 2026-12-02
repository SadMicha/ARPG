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
local Glyphs = require(UIFolder.Glyphs)
local Menu = require(UIFolder.Menu)
local Text = require(UIFolder.Text)
local ArcadeButton = require(UIFolder.ArcadeButton)
local RewardCard = require(UIFolder.RewardCard)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local Tabs = require(UIFolder.Tabs)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 820
local MENU_H = 580
local PIN_H = UI.Arcade.tabs.height
local ZONE_H = 210
local INFO_H = 86
local BOTTOM_H = 76
local GAP = 10
local REFETCH_DEBOUNCE = 0.6 -- Request is limited to 2/s for the whole client
local UNKNOWN_PINS = 2 -- "?" pins after the real islands (05 §5.3 wireframe)
local ROOM_TILE = 96
local ROOM_H = 118
local CLIMB_H = 190
local ARROW_W = 72
local TROPHY_W = 74
local CRACK_GLYPH = "💠"
local TWIST_GLYPH = "🌀"

-- Room kind → glyph for the run's room map (crowns are Elite-only, so the Elite room wears one).
local ROOM_ICON: { [string]: string } = {
	fight = "⚔️",
	bonus = "🎁",
	elite = Glyphs.ActionIcon.crown,
	arena = Glyphs.ActionIcon.boss,
}
local BONUS_ICON: { [string]: string } = {
	treasure = "🎁",
	crystalSmash = "💎",
	lanternGuard = "🏮",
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
type ZoneView = { card: RewardCard.RewardCard, mark: TextLabel? }
type RoomView = { card: RewardCard.RewardCard, link: TextLabel }
type ClimbData = { unlocked: boolean, bestFloor: number, maxFloor: number, bestTime: number }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu

-- Hub view
local hubView: Frame
local pinRow: Frame
local pinTabs: Tabs.Tabs? = nil
local pinActions: { [string]: () -> () } = {}
local islandTitle: TextLabel
local zoneRow: Frame
local zoneViews: { ZoneView } = {}
local infoName: TextLabel
local infoLine: TextLabel
local infoNote: TextLabel
local playBtn: ArcadeButton.ArcadeButton
local friendsBtn: ArcadeButton.ArcadeButton
local loadingLabel: TextLabel
local trophyBtn: ArcadeButton.ArcadeButton
local infoFrame: Frame

-- Climb view (the crack pin)
local climbFrame: Frame
local climbBest: TextLabel
local floorLabel: TextLabel
local floorPower: TextLabel
local twistLabel: TextLabel
local downBtn: ArcadeButton.ArcadeButton
local upBtn: ArcadeButton.ArcadeButton

-- Run view
local runView: Frame
local runTitle: TextLabel
local roomRow: Frame
local runNote: TextLabel
local roomViews: { RoomView } = {}

local mode: "hub" | "run" = "hub"
local islands: { IslandData } = {}
local selectedIsland = 1
local selectedZone: string? = nil
local busy = false
local fetchToken = 0
local lastFetchAt = -math.huge
local stopGlow: (() -> ())? = nil
local firstOpenSent = false
local pinTrove = trove:Extend()
local climbData: ClimbData? = nil
local climbSelected = false
local selectedFloor = 1
local climbAckSent = false
local coralcrestLineShown = false

local crackColor = Color.fromHex(Palette.PrismClimb.Dominant)
local CRACK_TAB = "crack"
local UNKNOWN_TAB = "unknown"

---------------------------------------------------------------------------------------------
-- Measured looks (UI_STYLE §6; values in UI.MenuScreens / Palette.MenuScreens, sampled pixel by
-- pixel from the references). The kit's RewardCard has no rim, band or measured face and the kit
-- has no list row, so these pieces live here until the kit grows them (reported as a kit gap).

local MS = UI.MenuScreens
local MP = Palette.MenuScreens :: any
local Look = {}

-- A vertical ColorSequence from stop positions and hex colors.
function Look.sequence(stops: { number }, hexes: { string }): ColorSequence
	local points = {}
	for i, t in stops do
		points[i] = ColorSequenceKeypoint.new(t, Color.fromHex(hexes[i]))
	end
	return ColorSequence.new(points)
end

-- The Palette.MenuScreens card key for a RewardCard variant ("green" turns teal under the
-- red-green color-blind presets, like Theme.card("green")).
function Look.cardKey(variant: string): string
	local key = string.upper(string.sub(variant, 1, 1)) .. string.sub(variant, 2)
	if MP["Card" .. key .. "Rim"] == nil then
		return "Slate"
	end
	local swaps = (Palette.ColorBlind :: any)[Theme.colorBlind()]
	if key == "Green" and swaps and swaps.ArcadeCardGreenTop then
		return "GreenTeal"
	end
	return key
end

-- daily-rewards.png card anatomy on a card-like frame (Ink outline already on it): the measured
-- 5-stop face, the reference's stripe strength, a darker bottom band and a solid 3 pt light rim
-- inside the outline. Returns paint(variant); a color-blind change repaints after the kit's own
-- repaint (deferred), so the measured face always wins.
function Look.face(root: GuiObject, variant: string): (string) -> ()
	local shade = root:FindFirstChild("Shade")
	local gradient = if shade and shade:IsA("UIGradient") then shade else Widgets.fill(root, Theme.card(variant))
	local old = root:FindFirstChild("Stripes")
	if old then
		old:Destroy()
	end
	Widgets.stripes(root, MS.cardStripeTransparency)
	local band =
		Widgets.frame(root, "BottomBand", UDim2.fromScale(1, MS.cardBandRatio), UDim2.fromScale(0, 1), Color3.new())
	band.AnchorPoint = Vector2.new(0, 1)
	band.ZIndex = 1
	local r = MS.cardRimPx
	local rim = Widgets.frame(root, "Rim", UDim2.new(1, -2 * r, 1, -2 * r), UDim2.fromOffset(r, r))
	rim.ZIndex = 2
	local rimStroke = Widgets.stroke(rim, r, Color3.new(1, 1, 1), 0)
	rimStroke.LineJoinMode = Enum.LineJoinMode.Miter
	local current = variant
	local function apply()
		local key = Look.cardKey(current)
		gradient.Color = Look.sequence(MS.cardStops, MP["Card" .. key .. "Stops"])
		rimStroke.Color = Color.fromHex(MP["Card" .. key .. "Rim"])
		band.BackgroundColor3 = Color.fromHex(MP["Card" .. key .. "Band"])
	end
	apply()
	Widgets.onRepaint(root, function()
		task.defer(apply)
	end)
	return function(v: string)
		current = v
		apply()
	end
end

-- Dresses a kit RewardCard with Look.face; its setVariant keeps working and repaints both.
function Look.card(card: RewardCard.RewardCard, variant: string)
	local paint = Look.face(card.root, variant)
	local kitSetVariant = card.setVariant
	card.setVariant = function(v: string)
		kitSetVariant(v)
		paint(v)
	end
	card.setVariant(variant)
end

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

-- ✓ (green) / ! (orange) / 🔒. Colors are read live so a color-blind preset applies on refresh.
local function statusMarker(status: string): (string, Color3)
	if status == "locked" then
		return Glyphs.ActionIcon.lock, Theme.Text
	elseif status == "hard" then
		return "!", Theme.rarityColor(Protocol.Rarity.Legendary)
	end
	return "✓", Theme.variant("green").top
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

-- Banner status line: your ⚡ Power, so every card's number has something to compare against.
local function refreshStatus()
	if mode == "hub" then
		menu.setStatus(Glyphs.ActionIcon.power, Widgets.formatShort(ClientState.stats.power))
	else
		menu.setStatus(nil)
	end
end

local function refreshButtons()
	local z = findZone(selectedZone)
	local canPlay = if climbSelected then climbShown() else z ~= nil and z.unlocked
	local waiting = inParty() and not ClientState.isLeader()
	local word = if climbSelected then "CLIMB!" else string.upper(Text.get("adventure"))
	-- The one yellow button (UI_STYLE §1.5); grey while it cannot start (taps still explain why).
	if waiting then
		playBtn.setText("Waiting for the leader")
		playBtn.setVariant("grey")
		playBtn.setIcon(nil)
	elseif not canPlay then
		playBtn.setText(word)
		playBtn.setVariant("grey")
		playBtn.setIcon(Glyphs.ActionIcon.lock)
	elseif climbSelected and inParty() and not partyAllReady() then
		playBtn.setText("Everyone Ready?")
		playBtn.setVariant("yellow")
		playBtn.setIcon(Glyphs.ActionIcon.flag)
	else
		playBtn.setText(if busy then "…" else word)
		playBtn.setVariant("yellow")
		playBtn.setIcon(if climbSelected then CRACK_GLYPH else Glyphs.ActionIcon.adventure)
	end
	friendsBtn.button.Visible = ClientState.isUnlocked("playWithFriends") and not ClientState.isKilled("party")
	friendsBtn.setVariant(if canPlay then "blue" else "grey")
	trophyBtn.button.Visible = climbSelected and not ClientState.isKilled("leaderboard")
	-- ADVENTURE! / CLIMB! takes whatever width the friends and trophy buttons leave.
	local trophyW = if trophyBtn.button.Visible then TROPHY_W + GAP else 0
	if friendsBtn.button.Visible then
		playBtn.button.Size = UDim2.new(0.55, -GAP / 2 - trophyW * 0.55, 1, 0)
		friendsBtn.button.Size = UDim2.new(0.45, -GAP / 2 - trophyW * 0.45, 1, 0)
		friendsBtn.button.Position = UDim2.new(0.55, GAP / 2 - trophyW * 0.55, 0, 0)
	else
		playBtn.button.Size = UDim2.new(1, -trophyW, 1, 0)
	end
end

local function refreshClimb()
	local c = climbData
	local top = highestFloor()
	selectedFloor = math.clamp(selectedFloor, Climb.MinFloor, top)
	if c and c.bestFloor > 0 then
		climbBest.Text = string.format(
			"%s Best: Floor %d%s",
			"🏆",
			c.bestFloor,
			if c.bestTime > 0 then "  ·  " .. formatTime(c.bestTime) else ""
		)
	else
		climbBest.Text = "Climb numbered Floors. Each one is harder!"
	end
	floorLabel.Text = string.format("Floor %d", selectedFloor)
	local rec, status = floorStatus(selectedFloor)
	local marker, color = statusMarker(status)
	floorPower.Text = string.format("%s%d %s", Glyphs.ActionIcon.power, rec, marker)
	floorPower.TextColor3 = color
	if selectedFloor >= Climb.TwistFromFloor then
		twistLabel.Text = TWIST_GLYPH .. " Twist! One rule changes."
		twistLabel.TextColor3 = Theme.Arcade.GoldText
	else
		twistLabel.Text = string.format("Twists start at Floor %d.", Climb.TwistFromFloor)
		twistLabel.TextColor3 = Theme.Text
	end
	-- Grey arrows at the ends (taps still answer with a sound or the "locked" toast).
	downBtn.setVariant(if selectedFloor > Climb.MinFloor then "blue" else "grey")
	upBtn.setVariant(if selectedFloor < top then "blue" else "grey")
end

local function setClimbMode(on: boolean)
	climbSelected = on
	zoneRow.Visible = not on
	infoFrame.Visible = not on
	climbFrame.Visible = on
	if on then
		islandTitle.Text = CRACK_GLYPH .. " PRISM CLIMB"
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
	infoLine.Text = string.format(
		"%s%d %s     %s: %s %s",
		Glyphs.ActionIcon.power,
		z.recommendedPower,
		marker,
		bossWord,
		Glyphs.ActionIcon.boss,
		bossName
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

-- Zone cards (UI_STYLE §6: RewardCard grid): green = open, red = might be hard, slate = locked.
-- The corner chip carries the only difficulty marker (✓ / ! / 🔒), the gold line the ⚡ Power.
local function refreshZones()
	if climbSelected then
		refreshClimb()
		refreshButtons()
		return
	end
	local island = islands[selectedIsland]
	local zones = if island then island.zones else {}
	islandTitle.Text = if island then string.upper(island.name) else ""
	for i, view in zoneViews do
		local z = zones[i]
		local card = view.card
		card.root.Visible = z ~= nil
		if z == nil then
			continue
		end
		local marker, markerColor = statusMarker(z.status)
		card.setLabel(z.name)
		card.setCornerChip(marker)
		if view.mark then
			view.mark.TextColor3 = markerColor
		end
		card.setHighlight(z.id == selectedZone)
		if z.unlocked then
			card.setVariant(if z.status == "hard" then "red" else "green")
			card.setIcon(if isMiniBoss(z.boss) then Glyphs.ActionIcon.crown else Glyphs.ActionIcon.boss)
			card.setSubtitle(string.format("%s %s", Glyphs.ActionIcon.power, Widgets.formatShort(z.recommendedPower)))
			card.setFooter("label", (if z.cleared then "🏁 " else "") .. zoneLabel(z.id))
		else
			card.setVariant("slate")
			card.setIcon(Glyphs.ActionIcon.lock)
			card.setSubtitle(nil)
			card.setFooter("label", zoneLabel(z.id))
		end
	end
	refreshInfo()
	refreshButtons()
end

local function selectZone(zoneId: string)
	selectedZone = zoneId
	refreshZones()
end

-- The island Tabs (UI_STYLE §4 Tabs): one tab per island, the crack once the story is done, then
-- "?" tabs. Rebuilt only when the data changes; a tap on a locked tab answers and snaps back.
local function rebuildPins()
	pinTrove:Clean()
	pinTabs = nil
	table.clear(pinActions)
	local crack = climbShown()
	local unknown = if crack then UNKNOWN_PINS - 1 else UNKNOWN_PINS
	local defs: { Tabs.TabDef } = {}
	for i, island in islands do
		local all = #island.zones > 0
		for _, z in island.zones do
			all = all and z.cleared
		end
		local id = "island_" .. island.id
		table.insert(defs, {
			id = id,
			text = island.name .. (if island.unlocked and all then " ✓" else ""),
			icon = if island.unlocked then nil else Glyphs.ActionIcon.lock,
		})
		pinActions[id] = function()
			if not island.unlocked then
				toast("Coming soon!", "lock")
				return
			end
			selectedIsland = i
			local lit = litZone(island)
			selectedZone = if lit then lit.id else nil
			setClimbMode(false)
			refreshZones()
		end
	end
	if crack then
		table.insert(defs, { id = CRACK_TAB, text = "Prism Climb", icon = CRACK_GLYPH })
		pinActions[CRACK_TAB] = function()
			playSound("CrackOpen")
			endGlow()
			selectedFloor = highestFloor()
			setClimbMode(true)
			rebuildPins() -- drops the first-open glow and badge on the crack tab
		end
	elseif climbSelected then
		setClimbMode(false)
	end
	for j = 1, unknown do
		local id = UNKNOWN_TAB .. j
		table.insert(defs, { id = id, text = "?" })
		pinActions[id] = function()
			toast("Coming soon!", "lock")
		end
	end
	local selectedId = if climbSelected
		then CRACK_TAB
		else (if islands[selectedIsland] then "island_" .. islands[selectedIsland].id else nil)
	local tabs = Tabs.new(pinRow, {
		name = "IslandTabs",
		tabs = defs,
		selected = selectedId,
		size = UDim2.fromScale(1, 1),
	})
	pinTrove:Add(tabs.root)
	pinTabs = tabs
	if crack and not climbSelected and not ClientState.firstOpenDone(Protocol.FirstOpen.Climb) then
		local crackBtn = tabs.buttons[CRACK_TAB]
		if crackBtn then
			-- The crack glows until it is first opened (a red ! too: something new).
			pinTrove:Add(Widgets.glow(crackBtn.toy.face, crackColor))
			tabs.setBadge(CRACK_TAB, true)
		end
	end
	local previous = selectedId
	pinTrove:Add(tabs.onChanged(function(id: string)
		if pinTabs ~= tabs then
			return
		end
		playSound("UIClick")
		local action = pinActions[id]
		if action then
			action()
		end
		-- Locked and "?" tabs never stay selected.
		local island = string.sub(id, 1, 7) == "island_"
		local stays = id == CRACK_TAB
		if island then
			for _, isl in islands do
				if "island_" .. isl.id == id then
					stays = isl.unlocked
				end
			end
		end
		if stays then
			previous = id
		elseif previous then
			tabs.select(previous)
		end
	end))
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
				stopGlow = Widgets.glow(zoneViews[i].card.root)
			end
		end
	end
	Remotes.wait().Intent
		:FireServer(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Map)
end

---------------------------------------------------------------------------------------------
-- Run view: the room map

-- One pooled card + arrow per room (built on first need, re-set on every fetch).
local function roomView(i: number): RoomView
	local view = roomViews[i]
	if view then
		return view
	end
	local card = RewardCard.new(roomRow, {
		name = "Room" .. i,
		size = UDim2.fromOffset(ROOM_TILE, ROOM_H),
		iconScale = 0.5,
	})
	Look.card(card, "slate")
	card.root.LayoutOrder = i * 2
	card.hit.Active = false
	card.hit.Selectable = false
	local link = Widgets.label(roomRow, "Link" .. i, "➜", 26, UDim2.fromOffset(24, ROOM_H), nil, true)
	link.LayoutOrder = i * 2 + 1
	link.TextColor3 = Color.fromHex(Palette.GoldenTrail)
	local made: RoomView = { card = card, link = link }
	roomViews[i] = made
	return made
end

local function applyRunData(data: any)
	if type(data) ~= "table" then
		runTitle.Text = "Map"
		for _, view in roomViews do
			view.card.root.Visible = false
			view.link.Visible = false
		end
		return
	end
	local level = tonumber(data.level)
	local name = if type(data.name) == "string" then data.name else zoneLabel(tostring(data.zoneId))
	runTitle.Text = if level then string.format("%s  ·  Lv %d", name, level) else name
	local rooms = if type(data.rooms) == "table" then data.rooms else {}
	local n = #rooms
	local currentKind = ""
	for i, room in rooms do
		local view = roomView(i)
		local card = view.card
		local valid = type(room) == "table"
		card.root.Visible = valid
		view.link.Visible = valid and i < n
		if not valid then
			continue
		end
		local kind = if type(room.kind) == "string" then room.kind else "fight"
		local icon = ROOM_ICON[kind] or "⚔️"
		if kind == "bonus" and type(room.bonusKind) == "string" then
			icon = BONUS_ICON[room.bonusKind] or icon
		end
		local current = room.current == true
		local cleared = room.cleared == true
		if current then
			currentKind = kind
		end
		-- Red = boss or Elite, purple = bonus loot, slate = plain; the room you are in wears the
		-- yellow frame, cleared rooms a ✓ chip and the dim overlay.
		card.setVariant(
			if kind == "arena" or kind == "elite" then "red" elseif kind == "bonus" then "purple" else "slate"
		)
		card.setIcon(icon)
		card.setLabel(if current then "You" else tostring(i))
		card.setHighlight(current)
		card.setCornerChip(if cleared then "✓" else nil)
		card.setFooter(if cleared and not current then "claimed" else "none", "")
	end
	for i = n + 1, #roomViews do
		roomViews[i].card.root.Visible = false
		roomViews[i].link.Visible = false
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
		menu.title.Text = if mode == "run" then Text.get("roomMap") else Text.get("actMap")
		refreshStatus()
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
	local zoneCount = #Glimmerwood.ZoneOrder
	for i = 1, zoneCount do
		local card = RewardCard.new(zoneRow, {
			name = "Zone" .. i,
			size = UDim2.new(1 / zoneCount, -GAP, 1, -10),
			variant = "slate",
			iconScale = 0.42,
		})
		Look.card(card, "slate")
		card.root.LayoutOrder = i
		-- The kit chip is a dark square; its mark is recolored per status (✓ green, ! orange).
		local chip = card.root:FindFirstChild("Corner")
		local mark = chip and chip:FindFirstChild("Mark")
		zoneViews[i] = { card = card, mark = if mark and mark:IsA("TextLabel") then mark else nil }
		trove:Connect(card.hit.Activated, function()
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
	zoneList.VerticalAlignment = Enum.VerticalAlignment.Center
	local zonePad = Instance.new("UIPadding")
	zonePad.PaddingLeft = UDim.new(0, 6)
	zonePad.Parent = zoneRow

	-- Info strip: an inner info panel like prestige.png's ("+2 Trinkets": grey rim, dark face) with
	-- the chosen zone's name, ⚡ + marker, boss and one note.
	local info = ConfirmDialog.infoBox(scroll, "Info", UDim2.new(1, -8, 0, INFO_H))
	infoFrame = info
	info.LayoutOrder = 4
	local inset = UI.DialogPanels.infoRimPx + 9
	infoName = Widgets.label(info, "Name", "", 26, UDim2.new(1, -2 * inset, 0, 32), UDim2.fromOffset(inset, 4), true)
	infoName.TextXAlignment = Enum.TextXAlignment.Left
	infoLine = Widgets.label(info, "Line", "", 20, UDim2.new(1, -2 * inset, 0, 24), UDim2.fromOffset(inset, 36), false)
	infoLine.TextXAlignment = Enum.TextXAlignment.Left
	infoNote = Widgets.label(info, "Note", "", 18, UDim2.new(1, -2 * inset, 0, 22), UDim2.fromOffset(inset, 60), false)
	infoNote.TextXAlignment = Enum.TextXAlignment.Left
	infoNote.TextColor3 = Theme.Arcade.GoldText
	for _, l in { infoName, infoLine, infoNote } do
		l.ZIndex = 3
	end

	-- The crack's Floor picker replaces the zone row and info while the crack pin is selected.
	climbFrame = Widgets.frame(scroll, "Climb", UDim2.new(1, -8, 0, CLIMB_H), nil, Color3.new(1, 1, 1))
	climbFrame.LayoutOrder = 3
	climbFrame.Visible = false
	Widgets.outline(climbFrame)
	-- A purple reward card (playtime-rewards.png potion cards): measured face, rim and band.
	Widgets.fill(climbFrame, Theme.card("purple"))
	Look.face(climbFrame, "purple")
	climbBest = Widgets.label(climbFrame, "Best", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 6), false)
	climbBest.TextXAlignment = Enum.TextXAlignment.Left
	local picker = Widgets.frame(climbFrame, "Picker", UDim2.new(1, -20, 0, 72), UDim2.fromOffset(10, 40))
	downBtn = ArcadeButton.new(picker, {
		name = "Down",
		size = UDim2.new(0, ARROW_W, 1, 0),
		variant = "blue",
		text = "◀",
		textPx = 30,
	})
	upBtn = ArcadeButton.new(picker, {
		name = "Up",
		size = UDim2.new(0, ARROW_W, 1, 0),
		position = UDim2.new(1, -ARROW_W, 0, 0),
		variant = "blue",
		text = "▶",
		textPx = 30,
	})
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
	for _, l in { climbBest, floorLabel, floorPower, twistLabel } do
		l.ZIndex = 3
	end
	trove:Connect(downBtn.button.Activated, function()
		stepFloor(-1)
	end)
	trove:Connect(upBtn.button.Activated, function()
		stepFloor(1)
	end)

	loadingLabel = Widgets.label(hubView, "Loading", "…", 40, UDim2.fromScale(1, 0.5), nil, true)
	loadingLabel.Visible = false

	local bottom = Widgets.frame(hubView, "Bottom", UDim2.new(1, 0, 0, BOTTOM_H), UDim2.new(0, 0, 1, -BOTTOM_H))
	playBtn = ArcadeButton.new(bottom, {
		name = "Play",
		size = UDim2.new(0.55, -GAP / 2, 1, 0),
		variant = "yellow",
		text = string.upper(Text.get("adventure")),
		textPx = 32,
		icon = Glyphs.ActionIcon.adventure,
	})
	friendsBtn = ArcadeButton.new(bottom, {
		name = "PlayWithFriends",
		size = UDim2.new(0.45, -GAP / 2, 1, 0),
		position = UDim2.new(0.55, GAP / 2, 0, 0),
		variant = "blue",
		text = "PLAY WITH FRIENDS",
		textPx = 22,
		icon = Glyphs.ActionIcon.party,
	})
	trophyBtn = ArcadeButton.new(bottom, {
		name = "Leaderboard",
		size = UDim2.new(0, TROPHY_W, 1, 0),
		position = UDim2.new(1, -TROPHY_W, 0, 0),
		variant = "grey",
		text = "",
		icon = Glyphs.ActionIcon.trophy,
		textPx = 34,
	})
	trophyBtn.button.Visible = false
	trove:Connect(playBtn.button.Activated, onPlay)
	trove:Connect(friendsBtn.button.Activated, onFriends)
	trove:Connect(trophyBtn.button.Activated, function()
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
	holder.Size = UDim2.new(1, 0, 0, ROOM_H + 28)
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
	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingLeft, rowPad.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
	rowPad.Parent = roomRow
	runNote = Widgets.label(runView, "Note", "", 22, UDim2.new(1, 0, 0, 34), UDim2.fromOffset(0, ROOM_H + 100), false)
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
	refreshStatus()
	fetch()
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = playBtn.button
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
		title = Text.get("actMap"),
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "map",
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
		elseif what == "stats" then
			refreshStatus()
			if climbSelected then
				refreshClimb()
			end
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
