--!strict
-- Daily Goals, the Board's second tab from L10 (04 §6, ARCHITECTURE §6.18), drawn like the Quests
-- window of UI_STYLE §6. Three small goals a day for bonus loot. Each row: an icon, the goal text, a
-- ProgressBar, the reward chips (Gold + a Magic item) and a CLAIM! button when finished (Intent
-- ClaimDaily index, at the Board); claimed rows are dimmed with "✓ CLAIMED!". When every goal of a
-- day is claimed, a bonus chest row waits with the one yellow OPEN! button (ClaimDaily 0). Goals from
-- earlier days keep waiting (Config/Daily.BankDays) under "Still waiting". The banner status line
-- says "New goals in 18h 26m" (the 00:00 UTC refresh). Rows are pooled and re-set, never rebuilt.
-- The server toasts "Goal done!" itself (DailyService), so this screen only marks the Board.
-- [v3] A "×2" line while LiveConfig's Double Goals is on; hidden by the "daily" kill switch.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Daily = require(Shared.Config.Daily)
local Hub = require(Shared.Config.Hub)
local AntiCheat = require(Shared.Config.AntiCheat)
local UI = require(Shared.Config.UI)
local Progression = require(Shared.Config.Progression)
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
local ProgressBar = require(UIFolder.ProgressBar)
local RewardChip = require(UIFolder.RewardChip)

-- Local layout/feel constants (not in Config; reported as contract gaps). The row layout is the
-- quests.png row (142 px tall) scaled to ROW_H: icon box 116 px with a 3 px Ink edge, 9 px from
-- the row's edge; title cap 27 px; bar 58 px tall from 67 px down; chips 115 px, 15 px apart;
-- CLAIM 248 × 109 px, 14 px from the right; 32 px between bar, chips and button.
local L = {
	MENU_W = 820,
	MENU_H = 580,
	TAB_W = 220, -- per tab
	ROW_H = 96,
	ICON = 74, -- inside its 3 pt Ink edge
	ICON_X = 9,
	TEXT_X = 102, -- title and bar
	TITLE_PX = 26,
	TITLE_Y = 8,
	BAR_Y = 47,
	BAR_H = 34, -- inside its 4 pt Ink outline (42 pt outer)
	BAR_PX = 22,
	CHIP = 78,
	CHIP_GAP = 10,
	BUTTON_W = 160, -- inside its 4 pt Ink outline (168 × 74 pt outer)
	BUTTON_H = 66,
	RIGHT_PAD = 14, -- row edge to the button's face
	BLOCK_GAP = 22, -- bar → chips → button
	CLAIMED_PX = 20,
	GAP = 10,
	ROW_GAP = 16, -- 8 pt between two rows' 4 pt Ink outlines (quests.png: 12 px)
	SECTION_H = 30,
	CLAIM_TIMEOUT = 3, -- seconds before a Claim button unlocks again if the server stayed silent
	BOARD_SLACK = 2, -- studs, like the server's station range slack
	STATUS_TICK = 1, -- seconds between "New goals in" updates while open
}
local CHIPS_W = L.CHIP * 2 + L.CHIP_GAP
local RIGHT_W = L.RIGHT_PAD + L.BUTTON_W + L.BLOCK_GAP + CHIPS_W + L.BLOCK_GAP
local SC = UI.ScreenCards
local PC = Palette.ScreenCards

-- A goal icon per counter key (Glyphs keys or emoji).
local GOAL_ICON: { [string]: string } = {
	bossKill = "boss",
	swarmerKill = "⚔️",
	chestOpened = "chest",
	bonusCleared = "💰",
	forgeUpgrade = "forge",
	eliteKill = "crown",
}

local DailyController = {}

-- One pooled row: a goal (index ≥ 1) or the bonus chest (index 0).
type RowView = {
	root: Frame,
	icon: Widgets.IconView,
	title: TextLabel,
	bar: ProgressBar.ProgressBar,
	gold: RewardChip.RewardChip,
	item: RewardChip.RewardChip,
	button: ArcadeButton.ArcadeButton,
	claimed: TextLabel,
	dim: Frame,
	index: number,
}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local tabs: Tabs.Tabs
local note: TextLabel
local list: Frame
local emptyLabel: TextLabel
local sectionToday: TextLabel
local sectionOld: TextLabel
local rowPool: { RowView } = {}
local claiming: { [number]: number } = {} -- index -> os.clock() of the claim tap
local firstOpenSent = false
local lastStatus = ""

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

local function goalDef(id: string): { text: string, target: number, key: string }?
	return (Daily.Goals :: any)[id]
end

local function isDone(goal: Types.DailyGoalSave): boolean
	local def = goalDef(goal.id)
	return def ~= nil and goal.progress >= def.target
end

-- The server only accepts claims near the Board (DailyService); say so instead of a dead tap.
local function nearBoard(): boolean
	if not ClientState.inHub() then
		return false
	end
	local character = localPlayer.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp == nil or not hrp:IsA("BasePart") then
		return false
	end
	local pos = Hub.Stations.board.pos
	local dx, dz = hrp.Position.X - pos[1], hrp.Position.Z - pos[2]
	local r = AntiCheat.StationRange + L.BOARD_SLACK
	return dx * dx + dz * dz <= r * r
end

local function unlockLevel(id: string): number
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return step.level
		end
	end
	return 0
end

-- Double Goals (LiveConfig) multiplies the rewards on the server; the note only says so.
local function doubleMult(): number?
	local dg = ClientState.liveConfig().doubleGoals
	if type(dg) == "table" and dg.on == true then
		return tonumber(dg.rewardMult) or 2
	end
	return nil
end

local function goalGold(): number
	return Daily.Reward.goldBase + Daily.Reward.goldPerLevel * ClientState.stats.level
end

local function isClaiming(index: number): boolean
	local at = claiming[index]
	return at ~= nil and os.clock() - at < L.CLAIM_TIMEOUT
end

-- Seconds to the next 00:00 UTC refresh.
---------------------------------------------------------------------------------------------
-- Actions

local refresh: () -> ()

local function claim(index: number)
	if isClaiming(index) then
		return
	end
	if not nearBoard() then
		toast(Text.get("claimAtBoard"), "board")
		return
	end
	claiming[index] = os.clock()
	playSound("UIClick")
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.ClaimDaily, index)
	refresh()
	task.delay(L.CLAIM_TIMEOUT, function()
		if claiming[index] and os.clock() - claiming[index] >= L.CLAIM_TIMEOUT then
			claiming[index] = nil
			refresh()
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Rows (pooled: built once, re-set on every refresh)

-- Measured skins (UI_STYLE §6, quests.png). The kit's rows, chips and bars are close but not the
-- reference (kit gaps): rows get the sampled 5-stop face, a light rim and a dark bottom band;
-- chips an Ink / colored frame / Ink build with a soft glow; the bar a light top line, an even
-- fill with a dark bottom band and no stripes, over a trough that lightens downward.

local function greenSwapped(): boolean
	local swaps = (Palette.ColorBlind :: any)[Theme.colorBlind()]
	return swaps ~= nil and swaps.ArcadeGreenTop ~= nil
end

local function stopSequence(hexes: { string }, at: { number }?): ColorSequence
	local points = {}
	for i, hex in hexes do
		local t = if at then at[i] else (i - 1) / math.max(1, #hexes - 1)
		table.insert(points, ColorSequenceKeypoint.new(t, Color.fromHex(hex)))
	end
	return ColorSequence.new(points)
end

local function solidStroke(parent: Instance, px: number, color: Color3, transparency: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = px
	stroke.Color = color
	stroke.Transparency = transparency or 0
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- Reward chip (quests.png "183ac", "x10"): Ink, a colored frame lit top to bottom, a 1 px Ink
-- line, a flat dark face, and a soft glow of the frame color just outside.
local function skinChip(chip: RewardChip.RewardChip, kind: string)
	local root, side = chip.root, L.CHIP
	local ink = math.floor(side * SC.chipInkRatio + 0.5)
	local framePx = math.max(2, math.floor(side * SC.chipFrameRatio + 0.5))
	local inner = root:FindFirstChild("Inner")
	if inner == nil or not inner:IsA("Frame") then
		return
	end
	local kitStroke = inner:FindFirstChildOfClass("UIStroke")
	if kitStroke then
		kitStroke.Enabled = false
	end
	local kitFill = inner:FindFirstChild("Shade")
	if kitFill then
		kitFill:Destroy()
	end
	local o = ink + framePx + 1
	inner.Position = UDim2.fromOffset(o, o)
	inner.Size = UDim2.new(1, -2 * o, 1, -2 * o)
	inner.BackgroundColor3 = Color.fromHex(if kind == "item" then PC.ChipItemFace else PC.ChipGoldFace)
	local frame =
		Widgets.frame(root, "Frame", UDim2.new(1, -2 * (o - 1), 1, -2 * (o - 1)), UDim2.fromOffset(o - 1, o - 1))
	frame.Active = false
	local frameStroke = solidStroke(frame, framePx, Color3.new(1, 1, 1))
	local frameGradient = Instance.new("UIGradient")
	frameGradient.Rotation = 90
	frameGradient.Color = stopSequence(if kind == "item" then PC.ChipItemFrame else PC.ChipGoldFrame)
	frameGradient.Parent = frameStroke
	local glowColor = Color.fromHex(if kind == "item" then PC.ChipItemFrame[1] else PC.ChipGoldFrame[1])
	solidStroke(root, SC.chipGlowPx[1], glowColor, SC.chipGlowTransparency[1])
	local outer = Widgets.frame(root, "Glow", UDim2.fromScale(1, 1))
	outer.Active = false
	solidStroke(outer, SC.chipGlowPx[2], glowColor, SC.chipGlowTransparency[2])
end

-- Progress bar (quests.png): 4 pt Ink, a 3 pt light line along the fill's top, an even green
-- fill, a dark band along its bottom (16%), no stripes; the trough lightens downward.
local function skinBar(bar: ProgressBar.ProgressBar)
	local root, fill = bar.root, bar.fill
	local outline = root:FindFirstChildOfClass("UIStroke")
	if outline then
		outline.Thickness = SC.barOutlinePx
	end
	root.BackgroundColor3 = Color3.new(1, 1, 1)
	local trough = Instance.new("UIGradient")
	trough.Rotation = 90
	trough.Color = ColorSequence.new(Color.fromHex(PC.TroughTop), Color.fromHex(PC.TroughBottom))
	trough.Parent = root
	local stripes = fill:FindFirstChild("Stripes")
	if stripes then
		stripes:Destroy()
	end
	local face = fill:FindFirstChild("Shade")
	local line = Widgets.frame(fill, "Line", UDim2.new(1, 0, 0, SC.barLinePx), nil, Color3.new(1, 1, 1))
	line.Active = false
	local band = Widgets.frame(fill, "Band", UDim2.fromScale(1, SC.barBandRatio), nil, Color3.new(1, 1, 1))
	band.AnchorPoint = Vector2.new(0, 1)
	band.Position = UDim2.fromScale(0, 1)
	band.Active = false
	local bandGradient = Instance.new("UIGradient")
	bandGradient.Rotation = 90
	bandGradient.Parent = band
	local function paint()
		local cb = greenSwapped()
		local inside = SC.barLinePx / math.max(1, L.BAR_H)
		local stops: { string } = if cb then PC.BarStopsCB else PC.BarStops
		local points = { ColorSequenceKeypoint.new(0, Color.fromHex(stops[1])) }
		for i, hex in stops do
			local t = inside + (1 - inside - SC.barBandRatio) * (i - 1) / (#stops - 1)
			table.insert(points, ColorSequenceKeypoint.new(t, Color.fromHex(hex)))
		end
		table.insert(points, ColorSequenceKeypoint.new(1, Color.fromHex(stops[#stops])))
		if face and face:IsA("UIGradient") then
			face.Color = ColorSequence.new(points)
		end
		line.BackgroundColor3 = Color.fromHex(if cb then PC.BarLineCB else PC.BarLine)
		bandGradient.Color = stopSequence(if cb then PC.BarBandCB else PC.BarBand)
	end
	paint()
	-- Registered after the bar's own repaint, so the measured fill wins after a color-blind change.
	Widgets.onRepaint(root, paint)
end

local function makeRow(i: number): RowView
	local root = Widgets.frame(list, "Row" .. i, UDim2.new(1, -8, 0, L.ROW_H), nil, Color3.new(1, 1, 1))
	Widgets.outline(root)
	-- Blue-slate rows like the Quests reference (UI_STYLE §6 Daily Goals), sampled: 5-stop face,
	-- faint stripes, a 3 pt light rim and a 3 pt darker band along the bottom.
	local gradient = Widgets.fill(root, Theme.card("row"))
	gradient.Color = stopSequence(PC.CardStops.row, SC.stopAt)
	Widgets.stripes(root, SC.rowStripeTransparency)
	local rimFrame =
		Widgets.frame(root, "Rim", UDim2.new(1, -2 * SC.rimPx, 1, -2 * SC.rimPx), UDim2.fromOffset(SC.rimPx, SC.rimPx))
	rimFrame.Active = false
	rimFrame.ZIndex = 2
	solidStroke(rimFrame, SC.rimPx, Color.fromHex(PC.CardRims.row))
	local shade = Widgets.frame(
		root,
		"BottomShade",
		UDim2.new(1, -2 * SC.rimPx, 0, SC.rowShadePx),
		UDim2.new(0, SC.rimPx, 1, -SC.rimPx),
		Color3.new(0, 0, 0)
	)
	shade.AnchorPoint = Vector2.new(0, 1)
	shade.BackgroundTransparency = SC.shadeTransparency
	shade.Active = false

	-- Icon in a framed square on the left (3 pt Ink edge, like the reference's art box).
	local iconBox = Widgets.frame(
		root,
		"IconBox",
		UDim2.fromOffset(L.ICON, L.ICON),
		UDim2.new(0, L.ICON_X + UI.Arcade.outlineSmallPx, 0.5, -L.ICON / 2),
		Theme.Arcade.Trough
	)
	iconBox.ZIndex = 3
	Widgets.outline(iconBox, true)
	local icon = Widgets.icon(iconBox, "Icon", "", 44, UDim2.fromScale(1, 1))
	icon.root.ZIndex = 4
	icon.text.ZIndex = 4
	icon.image.ZIndex = 4

	local left = L.TEXT_X
	local title = Widgets.label(
		root,
		"Title",
		"",
		L.TITLE_PX,
		UDim2.new(1, -left - RIGHT_W, 0, L.TITLE_PX + 10),
		UDim2.fromOffset(left, L.TITLE_Y),
		true
	)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextWrapped = false
	title.ZIndex = 3
	Widgets.fit(title, title.TextSize)

	local bar = ProgressBar.new(root, {
		name = "Progress",
		size = UDim2.new(1, -left - RIGHT_W - SC.barOutlinePx, 0, L.BAR_H),
		position = UDim2.fromOffset(left, L.BAR_Y),
		textPx = L.BAR_PX,
	})
	bar.root.ZIndex = 3
	skinBar(bar)

	local chips = Widgets.frame(
		root,
		"Rewards",
		UDim2.fromOffset(CHIPS_W, L.CHIP),
		UDim2.new(1, -RIGHT_W + L.BLOCK_GAP, 0.5, -L.CHIP / 2)
	)
	chips.ZIndex = 3
	local chipList = Instance.new("UIListLayout")
	chipList.FillDirection = Enum.FillDirection.Horizontal
	chipList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	chipList.SortOrder = Enum.SortOrder.LayoutOrder
	chipList.Padding = UDim.new(0, L.CHIP_GAP)
	chipList.Parent = chips
	local item = RewardChip.new(chips, { name = "Item", kind = "item", icon = "✨", size = L.CHIP, layoutOrder = 1 })
	local gold = RewardChip.new(chips, { name = "Gold", kind = "gold", icon = "gold", size = L.CHIP, layoutOrder = 2 })
	skinChip(item, "item")
	skinChip(gold, "gold")

	local buttonSize = UDim2.fromOffset(L.BUTTON_W, L.BUTTON_H)
	local buttonPos = UDim2.new(1, -L.BUTTON_W - L.RIGHT_PAD, 0.5, -L.BUTTON_H / 2)
	local button = ArcadeButton.new(root, {
		name = "Claim",
		size = buttonSize,
		position = buttonPos,
		variant = "green",
		text = "",
	})
	button.button.ZIndex = 3

	-- Claimed rows dim everything (rim and art too) to the measured 0.57 and keep a white
	-- "✓ CLAIMED!" where the button was.
	local dim = Widgets.frame(root, "Dim", UDim2.fromScale(1, 1), nil, Theme.Arcade.Dim)
	dim.BackgroundTransparency = SC.rowDimTransparency
	dim.ZIndex = 10
	local claimed = Widgets.label(root, "Claimed", "", L.CLAIMED_PX, buttonSize, buttonPos, true)
	claimed.ZIndex = 11
	claimed.TextWrapped = false
	Widgets.fit(claimed, claimed.TextSize)

	local view: RowView = {
		root = root,
		icon = icon,
		title = title,
		bar = bar,
		gold = gold,
		item = item,
		button = button,
		claimed = claimed,
		dim = dim,
		index = -1,
	}
	trove:Connect(button.button.Activated, function()
		if view.index >= 0 then
			claim(view.index)
		end
	end)
	return view
end

local function rowAt(slot: number): RowView
	local view = rowPool[slot]
	if view == nil then
		view = makeRow(slot)
		rowPool[slot] = view
	end
	view.root.Visible = true
	return view
end

local function fillGoal(view: RowView, index: number, goal: Types.DailyGoalSave, order: number): boolean
	local def = goalDef(goal.id)
	if def == nil then
		return false
	end
	view.index = index
	view.root.LayoutOrder = order
	local done = isDone(goal)
	view.icon.set(GOAL_ICON[def.key] or "board")
	view.title.Text = Text.tr(def.text)
	view.bar.root.Visible = true
	view.bar.set(math.min(goal.progress, def.target), def.target)
	view.item.root.Visible = true
	view.item.set("✨", "x1")
	view.gold.set("gold", Widgets.formatShort(goalGold()))
	view.dim.Visible = goal.claimed
	view.claimed.Visible = goal.claimed
	view.claimed.Text = "✓ " .. Text.get("claimed")
	view.button.button.Visible = not goal.claimed
	view.button.badge.set(false)
	if not goal.claimed then
		local waiting = isClaiming(index)
		view.button.setVariant("green")
		view.button.setText(if waiting then "…" else Text.get("claim"))
		-- Grey and inactive until the goal is finished (UI_STYLE §1.5: grey = locked).
		view.button.setEnabled(done and not waiting)
	end
	return true
end

local function fillBonus(view: RowView, count: number, order: number)
	view.index = 0
	view.root.LayoutOrder = order
	view.icon.set("chest")
	view.title.Text = if count > 1 then Text.f("bonusChestN", count) else Text.get("bonusChest")
	view.bar.root.Visible = false
	view.item.root.Visible = true
	view.item.set("✨", "x" .. tostring(Daily.BonusChest.items * math.max(1, count)))
	view.gold.set("gold", nil)
	view.dim.Visible = false
	view.claimed.Visible = false
	view.button.button.Visible = true
	local waiting = isClaiming(0)
	view.button.setVariant("yellow") -- the one big main action on this screen
	view.button.setText(if waiting then "…" else Text.get("open"))
	view.button.setEnabled(not waiting)
	view.button.badge.set(not waiting)
end

local function refreshStatus()
	if not menu.isOpen() then
		return
	end
	-- No "New goals in ..." countdown (owner decision 2026-12-02, GDD "no timers, no push").
	if lastStatus ~= "none" then
		lastStatus = "none"
		menu.setStatus(nil)
	end
end

refresh = function()
	if not menu.isOpen() then
		return
	end
	local daily = ClientState.daily()
	local goals: { Types.DailyGoalSave } = if daily then daily.goals else {}
	local today = if daily then daily.day else 0

	local mult = doubleMult()
	note.Text = if mult then Text.tr(string.format("x%g rewards today!", mult)) else ""
	note.Visible = mult ~= nil

	local order = 0
	local slot = 0
	local bonus = ClientState.dailyBonusReady()
	if bonus > 0 then
		order += 1
		slot += 1
		fillBonus(rowAt(slot), bonus, order)
	end
	local anyToday, anyOld = false, false
	for _, g in goals do
		if g.issuedDay == today then
			anyToday = true
		else
			anyOld = true
		end
	end
	order += 1
	sectionToday.LayoutOrder = order
	sectionToday.Visible = anyToday and anyOld
	for i, g in goals do
		if g.issuedDay == today then
			order += 1
			slot += 1
			if not fillGoal(rowAt(slot), i, g, order) then
				rowPool[slot].root.Visible = false
			end
		end
	end
	order += 1
	sectionOld.LayoutOrder = order
	sectionOld.Visible = anyOld
	for i, g in goals do
		if g.issuedDay ~= today then
			order += 1
			slot += 1
			if not fillGoal(rowAt(slot), i, g, order) then
				rowPool[slot].root.Visible = false
			end
		end
	end
	for i = slot + 1, #rowPool do
		rowPool[i].root.Visible = false
		rowPool[i].index = -1
	end
	emptyLabel.Visible = #goals == 0 and bonus <= 0
	tabs.buttons.party.button.Visible = ClientState.isUnlocked("party")
	refreshStatus()
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	menu = Menu.new({
		name = "Daily",
		title = Text.get("dailyGoals"),
		displayOrder = 13,
		width = L.MENU_W,
		height = L.MENU_H,
		controller = controller,
		icon = "quests",
	}, trove)

	local tabH = UI.Arcade.tabs.height
	tabs = Tabs.new(menu.body, {
		name = "Tabs",
		tabs = {
			{ id = "daily", text = Text.get("dailyGoals"), icon = "daily" },
			{ id = "party", text = Text.get("party"), icon = "party" },
		},
		selected = "daily",
		size = UDim2.fromOffset(L.TAB_W * 2, tabH),
	})
	trove:Add(tabs.onChanged(function(id: string)
		if id ~= "party" then
			return
		end
		tabs.select("daily")
		local Party = controller("PartyController")
		if Party and Party.open then
			playSound("UIClick")
			menu.close()
			Party.open()
		end
	end))

	-- "×2 rewards today!" (Double Goals), right of the tabs.
	note = Widgets.label(
		menu.body,
		"Note",
		"",
		22,
		UDim2.new(1, -L.TAB_W * 2 - L.GAP, 0, tabH),
		UDim2.fromOffset(L.TAB_W * 2 + L.GAP, 0),
		true
	)
	note.TextXAlignment = Enum.TextXAlignment.Right
	note.TextColor3 = Theme.Arcade.GoldText
	note.Visible = false

	local top = tabH + L.GAP
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Goals"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 1, -top)
	scroll.Position = UDim2.fromOffset(0, top)
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = Theme.Arcade.SlateTop
	scroll.Parent = menu.body
	list = Widgets.frame(scroll, "List", UDim2.fromScale(1, 0))
	list.AutomaticSize = Enum.AutomaticSize.Y
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 4)
	pad.Parent = list
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, L.ROW_GAP)
	layout.Parent = list

	local function section(name: string, text: string): TextLabel
		local l = Widgets.label(list, name, text, 22, UDim2.new(1, -8, 0, L.SECTION_H), nil, true)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Visible = false
		return l
	end
	sectionToday = section("Today", Text.get("today"))
	sectionOld = section("StillWaiting", Text.get("stillWaiting"))
	emptyLabel = section("Empty", Text.get("goalsEveryDay"))
	emptyLabel.TextXAlignment = Enum.TextXAlignment.Center
	emptyLabel.LayoutOrder = 999

	-- Three goals a day plus the bonus row cover the usual case without building on first open.
	for i = 1, Daily.GoalsPerDay + 1 do
		rowAt(i).root.Visible = false
	end
end

---------------------------------------------------------------------------------------------
-- Public API

function DailyController.open()
	if ClientState.isKilled("daily") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not ClientState.isUnlocked(Daily.UnlockId) then
		toast(string.format(UI.Toasts.slotLocked, unlockLevel(Daily.UnlockId)), "lock")
		return
	end
	if not menu.open() then
		return
	end
	lastStatus = ""
	refresh()
	menu.openTrove:Add(task.spawn(function()
		while true do
			task.wait(L.STATUS_TICK)
			refreshStatus()
		end
	end))
	if not firstOpenSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Daily) then
		firstOpenSent = true
		Remotes.wait().Intent
			:FireServer(
				Protocol.IntentAction.TutorialAck,
				Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Daily
			)
	end
end

function DailyController.close()
	menu.close()
end

function DailyController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

-- Extension (contract gap): true when a finished goal or a bonus chest waits for a claim
-- (HubController puts a "!" on the Board marker with it).
function DailyController.hasClaimable(): boolean
	if not ClientState.isUnlocked(Daily.UnlockId) or ClientState.isKilled("daily") then
		return false
	end
	if ClientState.dailyBonusReady() > 0 then
		return true
	end
	local daily = ClientState.daily()
	if daily == nil then
		return false
	end
	for _, g in daily.goals do
		if not g.claimed and isDone(g) then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function DailyController.Init(reg: Types.Registry)
	registry = reg
	build()
end

function DailyController.Start()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.DailyClaimed, function(ev)
		local index = tonumber(ev.index)
		if index then
			claiming[index] = nil
		end
		local gold = tonumber(ev.gold) or 0
		playSound("UIConfirm")
		if gold > 0 then
			toast(Text.f("goldGain", Widgets.formatGrouped(gold)), "gold")
		end
		refresh()
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "live" and ClientState.isKilled("daily") then
			menu.close()
		elseif what == "daily" or what == "level" or what == "profile" or what == "live" then
			refresh()
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
	end))
end

function DailyController.Destroy()
	menu.close()
	trove:Clean()
end

return DailyController
