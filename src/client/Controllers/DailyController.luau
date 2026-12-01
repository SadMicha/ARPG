--!strict
-- Daily Goals, the Board's second tab from L10 (04 §6, ARCHITECTURE §6.18). Three small goals a day
-- for bonus loot, shown as "N new" and never with a timer. Each goal: its counter text, a progress
-- bar, and Claim when finished (Intent ClaimDaily index, at the Board). When every goal of a day is
-- claimed, a bonus chest waits (ClientState.dailyBonusReady() > 0 → ClaimDaily 0). Goals from
-- earlier days keep waiting (Config/Daily.BankDays) under "Still waiting".
-- The server toasts "Goal done!" itself (DailyService), so this screen only marks the Board.
-- [v3] A "×2" badge on rewards while LiveConfig's Double Goals is on; hidden by the "daily" kill switch.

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
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local IconText = require(UIFolder.IconText)
local Menu = require(UIFolder.Menu)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 760
local MENU_H = 560
local TAB_H = 46
local ROW_H = 84
local GAP = 10
local CLAIM_TIMEOUT = 3 -- seconds before a Claim button unlocks again if the server stayed silent
local BOARD_SLACK = 2 -- studs, like the server's station range slack

local DailyController = {}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local localPlayer = Players.LocalPlayer

local tabParty: Widgets.ToyButton
local tabDaily: Widgets.ToyButton
local header: TextLabel
local list: Frame
local rowsTrove = trove:Extend()
local claiming: { [number]: number } = {} -- index -> os.clock() of the claim tap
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

local function goalDef(id: string): { text: string, target: number }?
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
	local r = AntiCheat.StationRange + BOARD_SLACK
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

-- Double Goals (LiveConfig) multiplies the rewards on the server; the badge only says so.
local function doubleMult(): number?
	local dg = ClientState.liveConfig().doubleGoals
	if type(dg) == "table" and dg.on == true then
		return tonumber(dg.rewardMult) or 2
	end
	return nil
end

local function rewardText(): string
	local level = ClientState.stats.level
	local gold = Daily.Reward.goldBase + Daily.Reward.goldPerLevel * level
	local mult = doubleMult()
	local text = string.format("%d + item", gold) -- the gold icon sits before it (IconText)
	return if mult then string.format("×%g  %s", mult, text) else text
end

local function isClaiming(index: number): boolean
	local at = claiming[index]
	return at ~= nil and os.clock() - at < CLAIM_TIMEOUT
end

---------------------------------------------------------------------------------------------
-- Drawing

local refresh: () -> ()

local function claim(index: number)
	if isClaiming(index) then
		return
	end
	if not nearBoard() then
		toast("Claim it at the Board!", "board")
		return
	end
	claiming[index] = os.clock()
	playSound("UIClick")
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.ClaimDaily, index)
	refresh()
	task.delay(CLAIM_TIMEOUT, function()
		if claiming[index] and os.clock() - claiming[index] >= CLAIM_TIMEOUT then
			claiming[index] = nil
			refresh()
		end
	end)
end

local function sectionTitle(text: string, order: number)
	local l = Widgets.label(list, "Section" .. order, text, 22, UDim2.new(1, -8, 0, 28), nil, true)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	rowsTrove:Add(l)
end

local function goalRow(index: number, goal: Types.DailyGoalSave, order: number)
	local def = goalDef(goal.id)
	if def == nil then
		return
	end
	local done = isDone(goal)
	local row = Widgets.frame(list, "Goal" .. index, UDim2.new(1, -8, 0, ROW_H), nil, Theme.Ink)
	row.BackgroundTransparency = 0.45
	row.LayoutOrder = order
	Widgets.corner(row, 0.15)
	local stroke = Widgets.stroke(row, if done and not goal.claimed then 4 else 2)
	if done and not goal.claimed then
		stroke.Color = Theme.Gold
	end
	rowsTrove:Add(row)

	local text = Widgets.label(row, "Text", def.text, 22, UDim2.new(1, -190, 0, 34), UDim2.fromOffset(14, 6), true)
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextTruncate = Enum.TextTruncate.AtEnd
	text.TextWrapped = false
	local shown = math.min(goal.progress, def.target)
	local bar = Widgets.bar(
		row,
		"Progress",
		UDim2.new(1, -190, 0, 22),
		UDim2.fromOffset(14, 48),
		if done then Theme.Better else Theme.Gold,
		16
	)
	bar.set(shown / math.max(1, def.target), string.format("%d / %d", shown, def.target))

	local toy: Widgets.ToyButton
	if goal.claimed then
		toy = Widgets.toyButton(
			row,
			"Claim",
			UDim2.fromOffset(160, ROW_H - 20),
			UDim2.new(1, -170, 0, 8),
			Theme.Disabled,
			"Claimed",
			20,
			nil,
			true
		)
		IconText.set(toy.label, "check", "Claimed")
	elseif done then
		local waiting = isClaiming(index)
		toy = Widgets.toyButton(
			row,
			"Claim",
			UDim2.fromOffset(160, ROW_H - 20),
			UDim2.new(1, -170, 0, 8),
			if waiting then Theme.Disabled else Theme.Better,
			if waiting then "…" else "Claim!",
			24,
			nil,
			true
		)
		toy.label.TextColor3 = Theme.Ink
		Widgets.noStroke(toy.label)
		rowsTrove:Connect(toy.button.Activated, function()
			claim(index)
		end)
		if not waiting then
			rowsTrove:Add(Widgets.glow(toy.face, Theme.Gold))
		end
	else
		toy = Widgets.toyButton(
			row,
			"Reward",
			UDim2.fromOffset(160, ROW_H - 20),
			UDim2.new(1, -170, 0, 8),
			Theme.Parchment,
			rewardText(),
			18
		)
		IconText.set(toy.label, "gold", rewardText())
		toy.label.TextColor3 = Theme.Ink
		Widgets.noStroke(toy.label)
		toy.button.Active = false
	end
end

local function bonusRow(order: number, count: number)
	local row = Widgets.frame(list, "Bonus", UDim2.new(1, -8, 0, ROW_H), nil, Theme.Parchment)
	row.LayoutOrder = order
	Widgets.corner(row, 0.15)
	Widgets.stroke(row, 4, Theme.Gold)
	rowsTrove:Add(row)
	local text = Widgets.label(row, "Text", "", 26, UDim2.new(1, -190, 1, 0), UDim2.fromOffset(14, 0), true)
	text.TextXAlignment = Enum.TextXAlignment.Left
	IconText.set(text, "gift", if count > 1 then string.format("Bonus chest ×%d!", count) else "Bonus chest!")
	text.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(text)
	local waiting = isClaiming(0)
	local toy = Widgets.toyButton(
		row,
		"Open",
		UDim2.fromOffset(160, ROW_H - 20),
		UDim2.new(1, -170, 0, 8),
		if waiting then Theme.Disabled else Theme.Gold,
		if waiting then "…" else "Open!",
		24,
		nil,
		true
	)
	toy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(toy.label)
	rowsTrove:Connect(toy.button.Activated, function()
		claim(0)
	end)
	if not waiting then
		rowsTrove:Add(Widgets.glow(toy.face, Theme.Gold))
	end
end

refresh = function()
	if not menu.isOpen() then
		return
	end
	rowsTrove:Clean()
	local daily = ClientState.daily()
	local goals: { Types.DailyGoalSave } = if daily then daily.goals else {}
	local today = if daily then daily.day else 0

	-- "3 new" = unclaimed goals issued on the latest refresh day (never a countdown, 04 §6).
	local newCount = 0
	for _, g in goals do
		if g.issuedDay == today and not g.claimed then
			newCount += 1
		end
	end
	header.Text = if #goals == 0
		then "New goals come every day!"
		elseif newCount > 0 then string.format("%d new", newCount)
		else "All done for today. Great job!"
	local mult = doubleMult()
	if mult then
		header.Text ..= string.format("   ×%g rewards today!", mult)
	end

	local order = 0
	local bonus = ClientState.dailyBonusReady()
	if bonus > 0 then
		order += 1
		bonusRow(order, bonus)
	end
	local anyOld = false
	for _, g in goals do
		if g.issuedDay ~= today then
			anyOld = true
		end
	end
	order += 1
	sectionTitle("Today", order)
	for i, g in goals do
		if g.issuedDay == today then
			order += 1
			goalRow(i, g, order)
		end
	end
	if anyOld then
		order += 1
		sectionTitle("Still waiting", order)
		for i, g in goals do
			if g.issuedDay ~= today then
				order += 1
				goalRow(i, g, order)
			end
		end
	end
	tabParty.button.Visible = ClientState.isUnlocked("party")
end

---------------------------------------------------------------------------------------------
-- Build

local function build()
	menu = Menu.new({
		name = "Daily",
		title = "BOARD",
		icon = "board",
		displayOrder = 13,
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
	tabParty = Widgets.toyButton(
		tabs,
		"PartyTab",
		UDim2.fromOffset(170, TAB_H - 4),
		nil,
		Theme.Disabled,
		"Party",
		22,
		nil,
		true
	)
	tabParty.button.LayoutOrder = 1
	tabDaily = Widgets.toyButton(
		tabs,
		"DailyTab",
		UDim2.fromOffset(200, TAB_H - 4),
		nil,
		Theme.Cyan,
		"Daily Goals",
		22,
		nil,
		true
	)
	tabDaily.button.LayoutOrder = 2
	IconText.set(tabDaily.label, "daily", "Daily Goals")
	tabDaily.label.TextColor3 = Theme.Ink
	Widgets.noStroke(tabDaily.label)
	trove:Connect(tabParty.button.Activated, function()
		local Party = controller("PartyController")
		if Party and Party.open then
			playSound("UIClick")
			menu.close()
			Party.open()
		end
	end)

	header = Widgets.label(menu.body, "Header", "", 26, UDim2.new(1, 0, 0, 34), UDim2.fromOffset(0, TAB_H + GAP), true)
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.TextColor3 = Theme.Gold

	local top = TAB_H + GAP + 34 + GAP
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
	scroll.Parent = menu.body
	list = Widgets.frame(scroll, "List", UDim2.fromScale(1, 0))
	list.AutomaticSize = Enum.AutomaticSize.Y
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, GAP)
	layout.Parent = list

	trove:Add(menu.onClosed(function()
		rowsTrove:Clean()
	end))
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
	refresh()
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
			toast(string.format("+%d Gold!", gold), "gold")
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
