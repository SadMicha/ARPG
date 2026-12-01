--!strict
-- The Prism Climb leaderboard (04 §8.5, ARCHITECTURE §6.24): one board keyed by player, best Floor
-- cleared with the clear time as the tie-break. Two tabs: **Top** (top 100) and **Friends** (online
-- friends here and party members). Rows: rank, name, Floor, time (m:ss); your own row is pinned at
-- the bottom. The server caches both tabs (Climb.Leaderboard), so the client caches them too and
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
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Menu = require(UIFolder.Menu)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 640
local MENU_H = 560
local TAB_H = 48
local ROW_H = 46
local ME_H = 54
local GAP = 8

local MEDAL = { "medal1", "medal2", "medal3" } -- Glyphs.ActionIcon keys

local LeaderboardController = {}

type RowView = { frame: Frame, rank: TextLabel, name: TextLabel, floor: TextLabel, time: TextLabel }
type TabCache = { rows: { Types.LeaderboardRow }, me: Types.LeaderboardRow?, fetchedAt: number }

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local tabToys: { [string]: Widgets.ToyButton } = {}
local refreshToy: Widgets.ToyButton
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

local function makeRow(parent: Instance, name: string, height: number): RowView
	local frame = Widgets.frame(parent, name, UDim2.new(1, -10, 0, height), nil, Theme.Ink)
	frame.BackgroundTransparency = 0.5
	Widgets.corner(frame, 0.2)
	local rank = Widgets.label(frame, "Rank", "", 20, UDim2.fromOffset(64, height), UDim2.fromOffset(4, 0), true)
	local who = Widgets.label(frame, "Name", "", 20, UDim2.new(1, -270, 1, 0), UDim2.fromOffset(72, 0), false)
	who.TextXAlignment = Enum.TextXAlignment.Left
	who.TextTruncate = Enum.TextTruncate.AtEnd
	who.TextWrapped = false
	local floor = Widgets.label(frame, "Floor", "", 20, UDim2.fromOffset(110, height), UDim2.new(1, -196, 0, 0), true)
	local time = Widgets.label(frame, "Time", "", 18, UDim2.fromOffset(80, height), UDim2.new(1, -84, 0, 0), false)
	return { frame = frame, rank = rank, name = who, floor = floor, time = time }
end

local function fillRow(view: RowView, row: Types.LeaderboardRow)
	local mine = row.userId == localPlayer.UserId
	-- setIcon shows a medal image for the top 3; any other text ("#4", "–") falls through as text.
	Widgets.setIcon(
		view.rank,
		if row.rank >= 1 and row.rank <= #MEDAL then MEDAL[row.rank] elseif row.rank > 0 then "#" .. row.rank else "–",
		0.9
	)
	view.name.Text = row.name
	view.name.TextColor3 = if mine then Theme.Cyan else Theme.Text
	view.floor.Text = if row.floor > 0 then string.format("Floor %d", row.floor) else "–"
	view.time.Text = if row.floor > 0 then formatTime(row.seconds) else ""
	view.frame.BackgroundColor3 = if mine then Theme.darken(Theme.Cyan, 0.6) else Theme.Ink
end

local function rowAt(i: number): RowView
	local view = rowPool[i]
	if view == nil then
		view = makeRow(listScroll, "Row" .. i, ROW_H)
		rowPool[i] = view
	end
	view.frame.LayoutOrder = i
	return view
end

local function draw()
	for name, toy in tabToys do
		local on = name == currentTab
		toy.setColor(if on then Theme.Cyan else Theme.Disabled)
		toy.label.TextColor3 = if on then Theme.Ink else Theme.Text
	end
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
		emptyLabel.Text = if fetching[currentTab] then "…" else "Try again"
	elseif #rows == 0 then
		emptyLabel.Text = if currentTab == Protocol.LeaderboardTab.Friends
			then "No friends here yet. Invite some!"
			else "Be the first to climb!"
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
		meRow.floor.Text = "Not ranked yet"
	end
	local ready = data == nil or os.clock() - data.fetchedAt >= cacheSeconds(currentTab)
	refreshToy.setColor(if ready then Theme.Parchment else Theme.Disabled)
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
		title = "PRISM CLIMB",
		icon = "trophy",
		displayOrder = 14,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
	}, trove)

	local tabs = Widgets.frame(menu.body, "Tabs", UDim2.new(1, 0, 0, TAB_H))
	local tabList = Instance.new("UIListLayout")
	tabList.FillDirection = Enum.FillDirection.Horizontal
	tabList.SortOrder = Enum.SortOrder.LayoutOrder
	tabList.Padding = UDim.new(0, GAP)
	tabList.Parent = tabs
	local tabDefs = {
		{ id = Protocol.LeaderboardTab.Top, text = "Top 100" },
		{ id = Protocol.LeaderboardTab.Friends, text = "Friends" },
	}
	for i, def in tabDefs do
		local toy = Widgets.toyButton(
			tabs,
			"Tab_" .. def.id,
			UDim2.fromOffset(170, TAB_H - 4),
			nil,
			Theme.Disabled,
			def.text,
			22
		)
		toy.button.LayoutOrder = i
		Widgets.noStroke(toy.label)
		tabToys[def.id] = toy
		local id = def.id
		trove:Connect(toy.button.Activated, function()
			playSound("UIClick")
			showTab(id)
		end)
	end
	refreshToy = Widgets.toyButton(
		tabs,
		"Refresh",
		UDim2.fromOffset(104, TAB_H - 4),
		nil,
		Theme.Parchment,
		"Refresh",
		16,
		nil,
		true
	)
	refreshToy.button.LayoutOrder = 3
	refreshToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(refreshToy.label)
	trove:Connect(refreshToy.button.Activated, function()
		playSound("UIClick")
		fetch(currentTab, true)
	end)

	local header = Widgets.frame(menu.body, "Header", UDim2.new(1, 0, 0, 24), UDim2.fromOffset(0, TAB_H + GAP))
	local function head(text: string, size: UDim2, pos: UDim2)
		local l = Widgets.label(header, "H_" .. text, text, 16, size, pos, false)
		l.TextTransparency = 0.3
	end
	head("Rank", UDim2.fromOffset(64, 24), UDim2.fromOffset(4, 0))
	head("Player", UDim2.fromOffset(120, 24), UDim2.fromOffset(72, 0))
	head("Best", UDim2.fromOffset(110, 24), UDim2.new(1, -196, 0, 0))
	head("Time", UDim2.fromOffset(80, 24), UDim2.new(1, -84, 0, 0))

	local top = TAB_H + GAP + 24 + 4
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Rows"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 1, -top - ME_H - GAP)
	scroll.Position = UDim2.fromOffset(0, top)
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.Selectable = true -- gamepads scroll it with the thumbstick
	scroll.Parent = menu.body
	listScroll = scroll
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = scroll

	emptyLabel = Widgets.label(scroll, "Empty", "", 22, UDim2.new(1, -10, 0, 60), nil, true)
	emptyLabel.LayoutOrder = 0

	meRow = makeRow(menu.body, "Me", ME_H)
	meRow.frame.Position = UDim2.new(0, 0, 1, -ME_H)
	meRow.frame.Size = UDim2.new(1, 0, 0, ME_H)
	Widgets.stroke(meRow.frame, 3, Theme.Cyan)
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
		GuiService.SelectedObject = tabToys[currentTab].button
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
