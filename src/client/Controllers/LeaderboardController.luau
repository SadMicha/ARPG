--!strict
-- The Prism Climb leaderboard (04 §8.5, ARCHITECTURE §6.24): one board keyed by player, best Floor
-- cleared with the clear time as the tie-break. Two tabs: **Top** (top 100) and **Friends** (online
-- friends here and party members). Rows: rank, name, Floor, time (m:ss); your own row is pinned at
-- the bottom with a yellow frame. Drawn in the Arcade look (UI_STYLE §6): kit Tabs, striped card
-- rows with 🥇🥈🥉 medals for the top three and "#12" chips below. The server caches both tabs (Climb.Leaderboard), so the client caches them too and
-- the ↻ button only asks again once the server's cache could have changed. Never touched by money.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Climb = require(Shared.Config.Climb)
local UI = require(Shared.Config.UI)
local Palette = require(Shared.Config.Palette)
local Trove = require(Shared.Util.Trove)
local Color = require(Shared.Util.Color)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Text = require(UIFolder.Text)
local Menu = require(UIFolder.Menu)
local Tabs = require(UIFolder.Tabs)
local ArcadeButton = require(UIFolder.ArcadeButton)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local L = {
	MENU_W = 700,
	MENU_H = 580,
	ROW_H = 60,
	ME_H = 66,
	HEAD_H = 26,
	REFRESH_W = 150,
	GAP = 10,
	ROW_GAP = 16, -- 8 pt between two rows' 4 pt Ink outlines (quests.png: 12 px)
}

local MEDAL = { "🥇", "🥈", "🥉" }
local SC = UI.ScreenCards
local PC = Palette.ScreenCards

local LeaderboardController = {}

type RowView = {
	frame: Frame,
	gradient: UIGradient,
	rim: UIStroke,
	variant: string,
	chip: Frame,
	rank: TextLabel,
	medal: Widgets.IconView,
	name: TextLabel,
	floor: TextLabel,
	time: TextLabel,
}
type TabCache = { rows: { Types.LeaderboardRow }, me: Types.LeaderboardRow?, fetchedAt: number }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local tabs: Tabs.Tabs
local refreshButton: ArcadeButton.ArcadeButton
local listScroll: ScrollingFrame
local emptyLabel: TextLabel
local meRow: RowView
local rowPool: { RowView } = {}

local currentTab = Protocol.LeaderboardTab.Top
local cache: { [string]: TabCache } = {}
local fetching: { [string]: boolean } = {}
local firstOpenSent = false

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

local function cacheSeconds(tab: string): number
	return if tab == Protocol.LeaderboardTab.Friends
		then Climb.Leaderboard.friendsCacheSeconds
		else Climb.Leaderboard.topCacheSeconds
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function cleanRow(raw: any): Types.LeaderboardRow?
	if type(raw) ~= "table" then
		return nil
	end
	return {
		rank = tonumber(raw.rank) or 0,
		userId = tonumber(raw.userId) or 0,
		name = if type(raw.name) == "string" then raw.name else "?",
		floor = tonumber(raw.floor) or 0,
		seconds = tonumber(raw.seconds) or 0,
	}
end

---------------------------------------------------------------------------------------------
-- Rows (pooled: up to Climb.Leaderboard.top frames, reused across tabs and refreshes)

-- Row colors (UI_STYLE §2, §6): your row green, the top three purple, the rest the blue-slate list
-- row of the Quests reference. Faces and rims are the sampled ones (Palette.ScreenCards: quests.png
-- rows, playtime-rewards.png green and purple cards); the kit has no rimmed row (a kit gap).
local function rowVariant(row: Types.LeaderboardRow): string
	if row.userId == localPlayer.UserId then
		return "green"
	end
	return if row.rank >= 1 and row.rank <= #MEDAL then "purple" else "row"
end

local function rowKey(variant: string): string
	local swaps = (Palette.ColorBlind :: any)[Theme.colorBlind()]
	if variant == "green" and swaps ~= nil and swaps.ArcadeCardGreenTop ~= nil then
		return "greenCB"
	end
	return variant
end

local function paintRow(view: RowView)
	local key = rowKey(view.variant)
	local isRow = key == "row"
	local stops: { string } = if isRow then PC.RowStops else (PC.CardStops :: any)[key]
	local at: { number } = if isRow then SC.rowStopAt else SC.cardStopAt
	local points = {}
	for i, hex in stops do
		table.insert(points, ColorSequenceKeypoint.new(at[i], Color.fromHex(hex)))
	end
	view.gradient.Color = ColorSequence.new(points)
	view.rim.Color = Color.fromHex((PC.CardRims :: any)[key])
end

local function solidStroke(parent: Instance, px: number, color: Color3?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = px
	stroke.Color = color or Color3.new(1, 1, 1)
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- The rank chip as the references' value box (prestige.png "146 Souls"): a flat dark face, a 1 pt
-- gap, a 3 pt rim lit from the top, inside the Ink outline.
local function valueBox(box: Frame, height: number)
	box.BackgroundColor3 = Color.fromHex(PC.ValueFace)
	Widgets.outline(box, true)
	local o = SC.valueGapPx + SC.valueRimPx
	local rimFrame = Widgets.frame(box, "Rim", UDim2.new(1, -2 * o, 1, -2 * o), UDim2.fromOffset(o, o))
	rimFrame.Active = false
	local stroke = solidStroke(rimFrame, SC.valueRimPx)
	local e = SC.valueRimPx / math.max(1, height - 2 * SC.valueGapPx)
	local top, side, bottom =
		Color.fromHex(PC.ValueRimTop), Color.fromHex(PC.ValueRimSide), Color.fromHex(PC.ValueRimBottom)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, top),
		ColorSequenceKeypoint.new(e - 0.002, top),
		ColorSequenceKeypoint.new(e, side),
		ColorSequenceKeypoint.new(1 - e, side),
		ColorSequenceKeypoint.new(1 - e + 0.002, bottom),
		ColorSequenceKeypoint.new(1, bottom),
	})
	g.Parent = stroke
end

local function makeRow(parent: Instance, name: string, height: number): RowView
	local frame = Widgets.frame(parent, name, UDim2.new(1, -12, 0, height), nil, Color3.new(1, 1, 1))
	Widgets.outline(frame)
	local gradient = Widgets.fill(frame, Theme.card("row"))
	Widgets.stripes(frame, SC.rowStripeTransparency)
	-- The light rim inside the Ink outline and the darker band along the bottom (quests.png rows).
	local rimFrame =
		Widgets.frame(frame, "Rim", UDim2.new(1, -2 * SC.rimPx, 1, -2 * SC.rimPx), UDim2.fromOffset(SC.rimPx, SC.rimPx))
	rimFrame.Active = false
	rimFrame.ZIndex = 2
	local rim = solidStroke(rimFrame, SC.rimPx)
	local shade = Widgets.frame(
		frame,
		"BottomShade",
		UDim2.new(1, -2 * SC.rimPx, 0, SC.rowShadePx),
		UDim2.new(0, SC.rimPx, 1, -SC.rimPx),
		Color3.new(0, 0, 0)
	)
	shade.AnchorPoint = Vector2.new(0, 1)
	shade.BackgroundTransparency = SC.shadeTransparency
	shade.Active = false

	-- Rank: a medal (top three) or "#12" on a dark chip, in a fixed slot on the left.
	local slot = height - 20
	local chip = Widgets.frame(
		frame,
		"RankChip",
		UDim2.fromOffset(slot + 18, slot),
		UDim2.fromOffset(10, 10),
		Theme.Arcade.Trough
	)
	chip.ZIndex = 3
	valueBox(chip, slot)
	local rank = Widgets.label(frame, "Rank", "", 20, UDim2.fromOffset(slot + 18, slot), UDim2.fromOffset(10, 10), true)
	rank.ZIndex = 4
	rank.TextWrapped = false
	Widgets.fit(rank, rank.TextSize)
	local medal = Widgets.icon(frame, "Medal", "", slot, UDim2.fromOffset(slot + 18, slot), UDim2.fromOffset(10, 10))
	medal.root.ZIndex = 4
	medal.text.ZIndex = 4
	medal.image.ZIndex = 4

	local left = slot + 34
	local who = Widgets.label(frame, "Name", "", 22, UDim2.new(1, -left - 220, 1, 0), UDim2.fromOffset(left, 0), true)
	who.TextXAlignment = Enum.TextXAlignment.Left
	who.TextTruncate = Enum.TextTruncate.AtEnd
	who.TextWrapped = false
	who.ZIndex = 3
	local floor = Widgets.label(frame, "Floor", "", 22, UDim2.fromOffset(130, height), UDim2.new(1, -220, 0, 0), true)
	floor.TextColor3 = Theme.Arcade.GoldText
	floor.TextWrapped = false
	floor.ZIndex = 3
	Widgets.fit(floor, floor.TextSize)
	local time = Widgets.label(frame, "Time", "", 20, UDim2.fromOffset(80, height), UDim2.new(1, -88, 0, 0), true)
	time.ZIndex = 3
	local view: RowView = {
		frame = frame,
		gradient = gradient,
		rim = rim,
		variant = "row",
		chip = chip,
		rank = rank,
		medal = medal,
		name = who,
		floor = floor,
		time = time,
	}
	paintRow(view)
	Widgets.onRepaint(frame, function()
		paintRow(view)
	end)
	return view
end

local function fillRow(view: RowView, row: Types.LeaderboardRow)
	local isMedal = row.rank >= 1 and row.rank <= #MEDAL
	view.medal.root.Visible = isMedal
	view.chip.Visible = not isMedal
	view.rank.Visible = not isMedal
	if isMedal then
		view.medal.set(MEDAL[row.rank])
	else
		view.rank.Text = if row.rank > 0 then "#" .. row.rank else "–"
	end
	view.name.Text = row.name
	view.floor.Text = if row.floor > 0 then Text.f("floor", row.floor) else "–"
	view.time.Text = if row.floor > 0 then formatTime(row.seconds) else ""
	local variant = rowVariant(row)
	if variant ~= view.variant then
		view.variant = variant
		paintRow(view)
	end
end

local function rowAt(i: number): RowView
	local view = rowPool[i]
	if view == nil then
		view = makeRow(listScroll, "Row" .. i, L.ROW_H)
		rowPool[i] = view
	end
	view.frame.LayoutOrder = i
	return view
end

local function draw()
	local data = cache[currentTab]
	local rows: { Types.LeaderboardRow } = if data then data.rows else {}
	for i, row in rows do
		local view = rowAt(i)
		fillRow(view, row)
		view.frame.Visible = true
	end
	for i = #rows + 1, #rowPool do
		rowPool[i].frame.Visible = false
	end
	if data == nil then
		emptyLabel.Text = if fetching[currentTab] then "…" else Text.get("tryAgain")
	elseif #rows == 0 then
		emptyLabel.Text = Text.tr(
			if currentTab == Protocol.LeaderboardTab.Friends
				then "No friends here yet. Invite some!"
				else "Be the first to climb!"
		)
	else
		emptyLabel.Text = ""
	end
	emptyLabel.Visible = emptyLabel.Text ~= ""
	-- Your own row is pinned under the list ("Not ranked yet" until a ranked clear).
	local me: Types.LeaderboardRow = if data and data.me
		then data.me
		else { rank = 0, userId = localPlayer.UserId, name = localPlayer.DisplayName, floor = 0, seconds = 0 }
	fillRow(meRow, me)
	if me.floor <= 0 then
		meRow.floor.Text = Text.get("notRanked")
	end
	local ready = data == nil or os.clock() - data.fetchedAt >= cacheSeconds(currentTab)
	refreshButton.setVariant(if ready then "blue" else "grey")
end

---------------------------------------------------------------------------------------------
-- Fetching

local function fetch(tab: string, force: boolean)
	local data = cache[tab]
	if fetching[tab] or (data and not force) then
		return
	end
	if data and os.clock() - data.fetchedAt < cacheSeconds(tab) then
		return -- the server would answer from the same cache
	end
	fetching[tab] = true
	draw()
	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.LeaderboardFetch, tab)
		end)
		fetching[tab] = false
		if ok and type(result) == "table" and result.ok and type(result.data) == "table" then
			local rows: { Types.LeaderboardRow } = {}
			if type(result.data.rows) == "table" then
				for _, raw in result.data.rows do
					local row = cleanRow(raw)
					if row then
						table.insert(rows, row)
					end
					if #rows >= Climb.Leaderboard.top then
						break
					end
				end
			end
			cache[tab] = { rows = rows, me = cleanRow(result.data.me), fetchedAt = os.clock() }
		elseif ok and type(result) == "table" and result.err ~= "rateLimited" then
			toast((UI.Errors :: any)[result.err] or "Try again")
		end
		if menu.isOpen() then
			draw()
		end
	end)
end

local function showTab(tab: string)
	currentTab = tab
	listScroll.CanvasPosition = Vector2.zero
	draw()
	fetch(tab, false)
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	menu = Menu.new({
		name = "Leaderboard",
		title = Text.get("prismClimb"),
		displayOrder = 14,
		width = L.MENU_W,
		height = L.MENU_H,
		controller = controller,
		icon = "leaderboard",
	}, trove)

	local tabH = UI.Arcade.tabs.height
	tabs = Tabs.new(menu.body, {
		name = "Tabs",
		tabs = {
			{ id = Protocol.LeaderboardTab.Top, text = Text.get("top100"), icon = "trophy" },
			{ id = Protocol.LeaderboardTab.Friends, text = Text.get("friends"), icon = "party" },
		},
		selected = currentTab,
		size = UDim2.new(1, -L.REFRESH_W - L.GAP, 0, tabH),
	})
	trove:Add(tabs.onChanged(function(id: string)
		playSound("UIClick")
		showTab(id)
	end))
	refreshButton = ArcadeButton.new(menu.body, {
		name = "Refresh",
		size = UDim2.fromOffset(L.REFRESH_W, tabH),
		position = UDim2.new(1, -L.REFRESH_W, 0, 0),
		variant = "blue",
		text = Text.get("refresh"),
		textPx = 20,
		icon = "↻",
	})
	trove:Connect(refreshButton.button.Activated, function()
		playSound("UIClick")
		fetch(currentTab, true)
	end)

	local header = Widgets.frame(menu.body, "Header", UDim2.new(1, -12, 0, L.HEAD_H), UDim2.fromOffset(0, tabH + L.GAP))
	local slot = L.ROW_H - 20
	local function head(text: string, size: UDim2, pos: UDim2)
		local l = Widgets.label(header, "H_" .. text, Text.tr(text), 18, size, pos, false)
		l.TextTransparency = 0.25
	end
	head("Rank", UDim2.fromOffset(slot + 18, L.HEAD_H), UDim2.fromOffset(10, 0))
	head("Player", UDim2.fromOffset(120, L.HEAD_H), UDim2.fromOffset(slot + 34, 0))
	head("Best", UDim2.fromOffset(130, L.HEAD_H), UDim2.new(1, -220, 0, 0))
	head("Time", UDim2.fromOffset(80, L.HEAD_H), UDim2.new(1, -88, 0, 0))

	local top = tabH + L.GAP + L.HEAD_H + 4
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Rows"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 1, -top - L.ME_H - L.GAP)
	scroll.Position = UDim2.fromOffset(0, top)
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = Theme.Arcade.SlateTop
	scroll.Selectable = true -- gamepads scroll it with the thumbstick
	scroll.Parent = menu.body
	listScroll = scroll
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 4)
	pad.Parent = scroll
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, L.ROW_GAP)
	list.Parent = scroll

	emptyLabel = Widgets.label(scroll, "Empty", "", 22, UDim2.new(1, -12, 0, 60), nil, true)
	emptyLabel.LayoutOrder = 0

	-- Your own row, pinned at the bottom with the yellow "you" frame.
	meRow = makeRow(menu.body, "Me", L.ME_H)
	meRow.frame.Position = UDim2.new(0, 4, 1, -L.ME_H - 4)
	meRow.frame.Size = UDim2.new(1, -8, 0, L.ME_H)
	-- Drawn on the row's outline, like RewardCard's highlight (no gap around the row).
	local ring = Widgets.frame(meRow.frame, "Highlight", UDim2.fromScale(1, 1))
	Widgets.stroke(ring, math.max(UI.Arcade.card.highlightPx, UI.Arcade.outlinePx), Color.fromHex(PC.Highlight))
	ring.ZIndex = 12
end

---------------------------------------------------------------------------------------------
-- Public API

function LeaderboardController.open()
	if ClientState.isKilled("leaderboard") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not menu.open() then
		return
	end
	-- The Map closes first so the board sits on top alone.
	local Map = controller("MapController")
	if Map and Map.isOpen and Map.isOpen() then
		Map.close()
	end
	showTab(currentTab)
	local Input = controller("InputController")
	if Input and Input.getInputKind and Input.getInputKind() == "Gamepad" then
		GuiService.SelectedObject = tabs.buttons[currentTab].button
	end
	if not firstOpenSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Leaderboard) then
		firstOpenSent = true
		Remotes.wait().Intent:FireServer(
			Protocol.IntentAction.TutorialAck,
			Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Leaderboard
		)
	end
end

function LeaderboardController.close()
	menu.close()
end

function LeaderboardController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function LeaderboardController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function LeaderboardController.Start()
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "live" and ClientState.isKilled("leaderboard") then
			menu.close()
		elseif what == "climb" then
			-- A new best Floor: the cached boards are stale for your row.
			table.clear(cache)
			if menu.isOpen() then
				showTab(currentTab)
			end
		end
	end))
	trove:Add(StateEvents.on(Protocol.StateEvent.Teleport, function()
		menu.close()
	end))
end

function LeaderboardController.Destroy()
	menu.close()
	trove:Clean()
end

return LeaderboardController
