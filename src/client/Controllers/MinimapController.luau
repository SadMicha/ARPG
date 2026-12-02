--!strict
-- Minimap (05 §4, ARCHITECTURE §6.20): a north-up square in the top-right corner during zone runs,
-- framed like the rest of the "Chunky Arcade" HUD (dark trough, Ink outline, soft stripes).
-- It is centred on your hero and shows the current and next room outlines (ZoneStart rooms +
-- Room), the golden trail to the next door (GoldenTrail), you (cyan), allies (party colors),
-- enemies as small dots (EntityRenderer.getAll), Legendary stars and Quick Chat pings
-- (addMarker), and the bad-luck meter as orange segments under it. Hidden in the hub and the
-- prologue. A long-press on the map reports a world point (onLongPress) so Quick Chat can ping.
--
-- [v3] Coralcrest tide pools show as pale rings (TidePool-tagged parts, PoolRadius) and a Prism Climb
-- run shows its Floor (and the Twist glyph) in a chip in the map's corner.
--
-- Everything drawn here is pooled: dots and outlines are created once and only moved, so the
-- 20 Hz refresh allocates nothing.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)
local Climb = require(Shared.Config.Climb)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local EDGE = 16 -- same safe-area margin as the HUD
local TOP_OFFSET = 72 + 12 -- below the top-right icon row (the Settings gear and Quick Chat line up there)
local REFRESH = 1 / 20 -- seconds between redraws (dots move smoothly enough, no per-frame work)
local MAX_ENEMY_DOTS = 60
local MAX_ALLY_DOTS = 3
local MAX_TRAIL_DOTS = 24
local TRAIL_DOT_SPACING = 4 -- studs between trail dots on the map
local MAX_MARKERS = 12
local LONG_PRESS = 0.45 -- seconds a press must last to count as a ping
local LONG_PRESS_SLOP = 12 -- px of movement that cancels a long-press
local METER_H = 12
local DOT_ENEMY = 5
local DOT_ELITE = 7
local DOT_BOSS = 11
local DOT_SELF = 10
local DOT_ALLY = 9
local MARKER_PX = 20
local MAX_POOL_RINGS = 16
local FLOOR_CHIP_W = 96
local FLOOR_CHIP_H = 26
local TWIST_GLYPH: { [string]: string } = { bigOnes = "🐘", zoomies = "💨", popcorn = "🍿" }

local MinimapController = {}

type Room = { id: string, index: number, cx: number, cz: number, sizeX: number, sizeZ: number, kind: string }
type Marker = { x: number, z: number, kind: string, expiresAt: number?, label: TextLabel }
type Entity = { id: number, x: number, z: number, kind: string }

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

local gui: ScreenGui
local root: Frame -- whole widget (map + meter)
local mapFrame: Frame -- the clipped square
local selfDot: Frame
local selfArrow: TextLabel
local outlineCurrent: Frame
local outlineNext: Frame
local meterFrame: Frame
local meterSegments: { Frame } = {}

local enemyDots: { Frame } = {}
local allyDots: { Frame } = {}
local trailDots: { Frame } = {}
local markerPool: { TextLabel } = {}
local poolRings: { Frame } = {}
local floorChip: TextLabel

local rooms: { Room } = {}
local currentRoomIndex = 0
local trailPoints: { number } = {} -- flat x1, z1, x2, z2 ... (world)
local markers: { [string]: Marker } = {}
local entities: { Entity } = {}
local tidePools: { [Instance]: { number } } = {} -- part -> { x, z, radius } (anchored: read once)
local longPressListeners: { (number, number) -> () } = {}
local accumulator = 0
local inRun = false
local built = false

local enemyColor = Color.fromHex(Palette.DangerRed)
local eliteColor = Color.fromHex(Palette.ElitePurple)
local bossColor = Color.fromHex(Palette.WeakSpotMagenta)
local trailColor = Color.fromHex(Palette.GoldenTrail)
local legendColor = Theme.rarityColor(Protocol.Rarity.Legendary)
local partyColors: { Color3 } = {}
for i, hex in Palette.Party do
	partyColors[i] = Color.fromHex(hex)
end

---------------------------------------------------------------------------------------------
-- Helpers

local function mapSize(): number
	return UI.Minimap.sizePx
end

-- Pixels per stud.
local function zoom(): number
	return UI.Minimap.sizePx / UI.Minimap.studsAcross
end

local function heroXZ(): (number?, number?)
	local character = localPlayer.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp.Position.X, hrp.Position.Z
	end
	return nil, nil
end

local function dot(name: string, px: number, color: Color3, z: number): Frame
	local f = Widgets.frame(mapFrame, name, UDim2.fromOffset(px, px), nil, color)
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.ZIndex = z
	f.Visible = false
	Widgets.corner(f, 0.5)
	return f
end

local function outline(name: string, transparency: number, thickness: number): Frame
	local f = Widgets.frame(mapFrame, name, UDim2.fromOffset(10, 10), nil, Theme.White)
	f.BackgroundTransparency = 0.88
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.ZIndex = 2
	f.Visible = false
	Widgets.corner(f, 0.08)
	Widgets.stroke(f, thickness, Theme.White, transparency)
	return f
end

-- Places `obj` at world (x, z) relative to the hero at (hx, hz). Returns false when off the map.
local function place(obj: GuiObject, x: number, z: number, hx: number, hz: number, clampToEdge: boolean): boolean
	local half = mapSize() / 2
	local k = zoom()
	local ox = (x - hx) * k
	local oy = (z - hz) * k -- north-up: world -Z is up on the map
	local inside = math.abs(ox) <= half and math.abs(oy) <= half
	if not inside and clampToEdge then
		local m = half - 6
		ox, oy = math.clamp(ox, -m, m), math.clamp(oy, -m, m)
		inside = true
	end
	obj.Position = UDim2.fromOffset(half + ox, half + oy)
	return inside
end

local function placeRoom(obj: Frame, room: Room?, hx: number, hz: number)
	if room == nil then
		obj.Visible = false
		return
	end
	local k = zoom()
	obj.Size = UDim2.fromOffset(room.sizeX * k, room.sizeZ * k)
	place(obj, room.cx, room.cz, hx, hz, false)
	obj.Visible = true
end

local function isRun(): boolean
	-- A run is any place where a zone started and the room is not the hub.
	return ClientState.zone() ~= nil and not ClientState.inHub()
end

---------------------------------------------------------------------------------------------
-- Bad-luck meter (03 §5): orange segments, filled = empty boss kills since the last Legendary.

local function refreshMeter()
	local meter, pityAt = ClientState.badLuck()
	local count = math.clamp(math.floor(pityAt), 0, 20)
	for i = #meterSegments + 1, count do
		local seg = Widgets.frame(meterFrame, "Seg" .. i, UDim2.fromOffset(10, METER_H), nil, legendColor)
		Widgets.corner(seg, 0.3)
		Widgets.stroke(seg, 1)
		meterSegments[i] = seg
	end
	local gap = 2
	local width = if count > 0 then (mapSize() - gap * (count - 1)) / count else 0
	for i, seg in meterSegments do
		seg.Visible = i <= count
		seg.Size = UDim2.fromOffset(width, METER_H)
		seg.Position = UDim2.fromOffset((i - 1) * (width + gap), 0)
		seg.BackgroundColor3 = legendColor
		seg.BackgroundTransparency = if i <= meter then 0 else 0.75
	end
	meterFrame.Visible = UI.Minimap.badLuckMeterUnder and count > 0
end

---------------------------------------------------------------------------------------------
-- Markers (Legendary stars, pings)

local function markerGlyph(kind: string): (string, Color3)
	if kind == "legendary" then
		return "★", legendColor
	elseif kind == "ping" then
		return "◎", Theme.Cyan
	elseif kind == "boss" then
		return "💀", bossColor
	end
	return "●", Theme.White
end

local function takeMarkerLabel(): TextLabel
	local label = table.remove(markerPool)
	if label == nil then
		local l = Widgets.label(mapFrame, "Marker", "", MARKER_PX, UDim2.fromOffset(MARKER_PX, MARKER_PX), nil, true)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.ZIndex = 8
		label = l
	end
	assert(label ~= nil, "unreachable")
	label.Visible = true
	return label
end

local function releaseMarker(id: string)
	local m = markers[id]
	if m == nil then
		return
	end
	markers[id] = nil
	m.label.Visible = false
	if #markerPool < MAX_MARKERS then
		table.insert(markerPool, m.label)
	else
		m.label:Destroy()
	end
end

---------------------------------------------------------------------------------------------
-- Drawing

local function hideAll()
	for _, d in enemyDots do
		d.Visible = false
	end
	for _, d in allyDots do
		d.Visible = false
	end
	for _, d in trailDots do
		d.Visible = false
	end
	for _, d in poolRings do
		d.Visible = false
	end
end

local function drawTrail(hx: number, hz: number)
	local used = 0
	local n = #trailPoints
	local i = 1
	-- Walk the polyline and drop a dot every TRAIL_DOT_SPACING studs.
	while i + 3 <= n and used < MAX_TRAIL_DOTS do
		local ax, az, bx, bz = trailPoints[i], trailPoints[i + 1], trailPoints[i + 2], trailPoints[i + 3]
		local dx, dz = bx - ax, bz - az
		local len = math.sqrt(dx * dx + dz * dz)
		local steps = math.max(1, math.floor(len / TRAIL_DOT_SPACING))
		for s = 0, steps - 1 do
			if used >= MAX_TRAIL_DOTS then
				break
			end
			local t = s / steps
			used += 1
			local d = trailDots[used]
			d.Visible = place(d, ax + dx * t, az + dz * t, hx, hz, false)
		end
		i += 2
	end
	for j = used + 1, #trailDots do
		trailDots[j].Visible = false
	end
end

local function drawAllies(hx: number, hz: number)
	local used = 0
	local party = ClientState.party()
	if party then
		for _, member in party.members do
			if used >= MAX_ALLY_DOTS then
				break
			end
			if member.userId == localPlayer.UserId then
				continue
			end
			local player = Players:GetPlayerByUserId(member.userId)
			local character = player and player.Character
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if hrp and hrp:IsA("BasePart") then
				used += 1
				local d = allyDots[used]
				d.BackgroundColor3 = partyColors[member.colorIndex] or partyColors[1] or Theme.White
				d.Visible = true
				place(d, hrp.Position.X, hrp.Position.Z, hx, hz, true)
			end
		end
	end
	for j = used + 1, #allyDots do
		allyDots[j].Visible = false
	end
end

local function drawEnemies(hx: number, hz: number)
	local Renderer = registry and registry.Controllers.EntityRenderer
	local n = 0
	if Renderer and Renderer.getAll then
		n = Renderer.getAll(entities)
	end
	local used = 0
	for i = 1, n do
		if used >= MAX_ENEMY_DOTS then
			break
		end
		local e = entities[i]
		if e.kind == "summon" then
			continue -- allies' helpers would only add noise; the ally dot is enough
		end
		used += 1
		local d = enemyDots[used]
		local px = DOT_ENEMY
		local color = enemyColor
		if e.kind == "boss" then
			px, color = DOT_BOSS, bossColor
		elseif e.kind == "elite" then
			px, color = DOT_ELITE, eliteColor
		end
		d.Size = UDim2.fromOffset(px, px)
		d.BackgroundColor3 = color
		d.Visible = place(d, e.x, e.z, hx, hz, false)
	end
	for j = used + 1, #enemyDots do
		enemyDots[j].Visible = false
	end
end

local function drawPools(hx: number, hz: number)
	local used = 0
	local k = zoom()
	for _, pool in tidePools do
		if used >= MAX_POOL_RINGS then
			break
		end
		used += 1
		local ring = poolRings[used]
		local px = pool[3] * 2 * k
		ring.Size = UDim2.fromOffset(px, px)
		ring.Visible = place(ring, pool[1], pool[2], hx, hz, false)
	end
	for j = used + 1, #poolRings do
		poolRings[j].Visible = false
	end
end

local function trackPool(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	local r = part:GetAttribute(Protocol.Attr.PoolRadius)
	local radius = if type(r) == "number" and r == r then r else part.Size.X / 2
	tidePools[part] = { part.Position.X, part.Position.Z, radius }
end

local function refreshFloorChip()
	local zone = ClientState.zone()
	local twist = ClientState.twist()
	local floor = twist and tonumber(twist.floor)
	if zone == nil or zone.zoneId ~= Climb.ZoneId or floor == nil then
		floorChip.Visible = false
		return
	end
	local id = twist and twist.twistId
	local glyph = if type(id) == "string" then (TWIST_GLYPH[id] or "🌀") .. " " else ""
	floorChip.Text = string.format("%sFloor %d", glyph, floor)
	floorChip.Visible = true
end

local function drawMarkers(hx: number, hz: number, now: number)
	for id, m in markers do
		if m.expiresAt and now >= m.expiresAt then
			releaseMarker(id)
		else
			place(m.label, m.x, m.z, hx, hz, true)
		end
	end
end

local function redraw()
	local hx, hz = heroXZ()
	if hx == nil or hz == nil then
		return
	end
	placeRoom(outlineCurrent, rooms[currentRoomIndex], hx, hz)
	placeRoom(outlineNext, rooms[currentRoomIndex + 1], hx, hz)
	drawPools(hx, hz)
	drawTrail(hx, hz)
	drawAllies(hx, hz)
	drawEnemies(hx, hz)
	drawMarkers(hx, hz, os.clock())
	local Input = registry and registry.Controllers.InputController
	if Input and Input.getFacing then
		local fx, fz = Input.getFacing()
		if fx ~= 0 or fz ~= 0 then
			-- Rotation 0 = arrow up = world -Z; atan2 gives the clockwise screen angle.
			selfArrow.Rotation = math.deg(math.atan2(fx, -fz))
		end
	end
end

local function setVisible(on: boolean)
	inRun = on
	gui.Enabled = on
	if not on then
		hideAll()
	end
end

local function refreshVisibility()
	setVisible(isRun())
end

---------------------------------------------------------------------------------------------
-- Long-press → ping point

local function emitLongPress(screen: Vector2)
	local hx, hz = heroXZ()
	if hx == nil or hz == nil then
		return
	end
	-- Convert from screen pixels to map pixels (the map lives on a scaled canvas).
	local abs = mapFrame.AbsolutePosition
	local s = mapFrame.AbsoluteSize
	if s.X <= 0 then
		return
	end
	local fx = (screen.X - abs.X) / s.X - 0.5
	local fz = (screen.Y - abs.Y) / s.Y - 0.5
	local studs = UI.Minimap.studsAcross
	local x, z = hx + fx * studs, hz + fz * studs
	for _, fn in table.clone(longPressListeners) do
		task.spawn(fn, x, z)
	end
end

local function hookLongPress(button: TextButton)
	local token = 0
	local startPos = Vector2.zero
	trove:Connect(button.InputBegan, function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton2 then
			-- Right-click on PC is the instant ping (no need to hold).
			if inRun then
				emitLongPress(Vector2.new(input.Position.X, input.Position.Y))
			end
			return
		end
		if t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton1 then
			return
		end
		token += 1
		local my = token
		startPos = Vector2.new(input.Position.X, input.Position.Y)
		task.delay(LONG_PRESS, function()
			if my == token and inRun then
				token += 1
				Widgets.pop(mapFrame, 0.06)
				emitLongPress(startPos)
			end
		end)
	end)
	trove:Connect(button.InputChanged, function(input: InputObject)
		local p = Vector2.new(input.Position.X, input.Position.Y)
		if (p - startPos).Magnitude > LONG_PRESS_SLOP then
			token += 1
		end
	end)
	trove:Connect(button.InputEnded, function()
		token += 1
	end)
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	local g, canvas, stopScale = Widgets.screenGui("Minimap", 6)
	gui = g
	gui.Enabled = false
	trove:Add(stopScale)
	trove:Add(gui)

	local size = mapSize()
	root = Widgets.frame(canvas, "Minimap", UDim2.fromOffset(size, size + METER_H + 8))
	root.Position = UDim2.new(1, -EDGE - size, 0, EDGE + TOP_OFFSET)

	-- "Chunky Arcade" frame (UI_STYLE §1): a dark trough with the 4 px Ink outline, the window
	-- corner and soft stripes; the room outlines and dots draw over it.
	mapFrame = Widgets.frame(root, "Map", UDim2.fromOffset(size, size), nil, Theme.Arcade.Trough)
	mapFrame.BackgroundTransparency = 0.2
	mapFrame.ClipsDescendants = true
	Widgets.cornerPx(mapFrame, UI.Arcade.corner.window)
	Widgets.outline(mapFrame)
	Widgets.stripes(mapFrame)

	outlineNext = outline("NextRoom", 0.6, 1)
	outlineCurrent = outline("CurrentRoom", 0.1, 2)

	for i = 1, MAX_POOL_RINGS do
		local ring = dot("Pool" .. i, 8, Theme.White, 2)
		ring.BackgroundTransparency = 1
		Widgets.stroke(ring, 1.5, Color.fromHex(Palette.FrostBlue), 0.35)
		poolRings[i] = ring
	end
	for i = 1, MAX_TRAIL_DOTS do
		trailDots[i] = dot("Trail" .. i, 4, trailColor, 3)
	end
	for i = 1, MAX_ENEMY_DOTS do
		enemyDots[i] = dot("Enemy" .. i, DOT_ENEMY, enemyColor, 4)
	end
	for i = 1, MAX_ALLY_DOTS do
		local d = dot("Ally" .. i, DOT_ALLY, partyColors[i] or Theme.White, 6)
		Widgets.stroke(d, 2)
		allyDots[i] = d
	end

	selfDot = Widgets.frame(mapFrame, "You", UDim2.fromOffset(DOT_SELF, DOT_SELF), nil, Theme.Cyan)
	selfDot.AnchorPoint = Vector2.new(0.5, 0.5)
	selfDot.Position = UDim2.fromScale(0.5, 0.5)
	selfDot.ZIndex = 7
	Widgets.corner(selfDot, 0.5)
	Widgets.stroke(selfDot, 2, Theme.Arcade.Ink)
	selfArrow = Widgets.label(mapFrame, "Facing", "▲", 14, UDim2.fromOffset(26, 26), nil, true)
	selfArrow.AnchorPoint = Vector2.new(0.5, 0.5)
	selfArrow.Position = UDim2.fromScale(0.5, 0.5)
	selfArrow.TextColor3 = Theme.Cyan
	selfArrow.TextTransparency = 0.3
	selfArrow.ZIndex = 6

	floorChip = Widgets.label(
		mapFrame,
		"Floor",
		"",
		16,
		UDim2.fromOffset(FLOOR_CHIP_W, FLOOR_CHIP_H),
		UDim2.fromOffset(4, 4),
		true
	)
	floorChip.BackgroundColor3 = Color.fromHex(Palette.PrismClimb.Dominant)
	floorChip.BackgroundTransparency = 0.05
	floorChip.ZIndex = 10
	floorChip.Visible = false
	Widgets.cornerPx(floorChip, UI.Arcade.corner.chip)
	Widgets.stroke(floorChip, 2, Theme.Arcade.Ink)

	-- Transparent hit area over the map for the long-press ping.
	local hit = Instance.new("TextButton")
	hit.Name = "PingArea"
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = 9
	hit.Parent = mapFrame
	hookLongPress(hit)

	meterFrame = Widgets.frame(root, "BadLuck", UDim2.fromOffset(size, METER_H), UDim2.fromOffset(0, size + 6))
	refreshMeter()
	built = true
end

---------------------------------------------------------------------------------------------
-- Public API

-- Adds or moves a marker (Legendary star, ping). `seconds` nil = stays until removeMarker.
function MinimapController.addMarker(id: string, x: number, z: number, kind: string, seconds: number?)
	if type(id) ~= "string" or type(x) ~= "number" or type(z) ~= "number" then
		return
	end
	if x ~= x or z ~= z or not built then
		return
	end
	local m = markers[id]
	if m == nil then
		local count = 0
		for _ in markers do
			count += 1
		end
		if count >= MAX_MARKERS then
			return -- a flood of markers would hide the map itself
		end
		m = { x = x, z = z, kind = kind, expiresAt = nil, label = takeMarkerLabel() }
		markers[id] = m
	end
	assert(m ~= nil, "unreachable")
	m.x, m.z, m.kind = x, z, kind
	m.expiresAt = if seconds and seconds > 0 then os.clock() + seconds else nil
	local glyph, color = markerGlyph(kind)
	m.label.Text = glyph
	m.label.TextColor3 = color
	Widgets.pop(m.label, 0.4)
	if inRun then
		local hx, hz = heroXZ()
		if hx and hz then
			place(m.label, x, z, hx, hz, true)
		end
	end
end

function MinimapController.removeMarker(id: string)
	releaseMarker(id)
end

-- Extension (contract gap): fn(worldX, worldZ) on a long-press (touch) / right-click (PC) on the
-- map. QuickChatController turns it into Intent QuickPing. Returns a disconnect function.
function MinimapController.onLongPress(fn: (number, number) -> ()): () -> ()
	table.insert(longPressListeners, fn)
	return function()
		local i = table.find(longPressListeners, fn)
		if i then
			table.remove(longPressListeners, i)
		end
	end
end

-- Extension (contract gap): the map frame (QuickChatController anchors its button under it).
function MinimapController.getFrame(): GuiObject?
	return root
end

function MinimapController.isVisible(): boolean
	return inRun
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function MinimapController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function MinimapController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.ZoneStart, function(ev)
		table.clear(rooms)
		table.clear(trailPoints)
		currentRoomIndex = 1
		if type(ev.rooms) == "table" then
			for i, r in ev.rooms do
				if type(r) == "table" and type(r.cx) == "number" and type(r.sizeX) == "number" then
					table.insert(rooms, {
						id = if type(r.id) == "string" then r.id else "",
						index = tonumber(r.index) or i,
						cx = r.cx,
						cz = tonumber(r.cz) or 0,
						sizeX = r.sizeX,
						sizeZ = tonumber(r.sizeZ) or r.sizeX,
						kind = if type(r.kind) == "string" then r.kind else "fight",
					})
				end
			end
		end
		for id in markers do
			if string.sub(id, 1, 5) == "ping:" then
				releaseMarker(id)
			end
		end
		-- Pools stream in with their rooms; take what is here and listen for the rest.
		table.clear(tidePools)
		for _, part in CollectionService:GetTagged(Protocol.Tag.TidePool) do
			trackPool(part)
		end
		refreshMeter()
		refreshVisibility()
		refreshFloorChip()
	end))
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.TidePool), trackPool)
	trove:Connect(CollectionService:GetInstanceRemovedSignal(Protocol.Tag.TidePool), function(part: Instance)
		tidePools[part] = nil
	end)
	trove:Add(StateEvents.on(E.Room, function(ev)
		if type(ev.roomId) ~= "string" then
			return
		end
		for i, r in rooms do
			if r.id == ev.roomId then
				currentRoomIndex = i
				break
			end
		end
		refreshVisibility()
	end))
	trove:Add(StateEvents.on(E.GoldenTrail, function(ev)
		table.clear(trailPoints)
		if type(ev.points) == "table" then
			for _, v in ev.points do
				if type(v) == "number" and v == v then
					table.insert(trailPoints, v)
				end
			end
		end
	end))
	trove:Add(StateEvents.on(E.BadLuck, function()
		refreshMeter()
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		-- Leaving the run: drop run-only markers so the next run starts clean.
		for id in markers do
			releaseMarker(id)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "zone" or what == "room" then
			refreshVisibility()
			refreshFloorChip()
		elseif what == "twist" then
			refreshFloorChip()
		elseif what == "world" or what == "profile" then
			refreshMeter()
		end
	end))
	trove:Add(Scale.onChanged(function()
		refreshMeter()
	end))
	trove:Connect(RunService.Heartbeat, function(dt: number)
		if not inRun then
			return
		end
		accumulator += dt
		if accumulator < REFRESH then
			return
		end
		accumulator = 0
		redraw()
	end)
	refreshVisibility()
end

function MinimapController.Destroy()
	trove:Clean()
end

return MinimapController
