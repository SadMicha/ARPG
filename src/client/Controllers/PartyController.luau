--!strict
-- The Party panel on the hub Board (04 §7, 05 §5.4, ARCHITECTURE §6.17): your party (≤ 4 portraits
-- with the leader flag and Ready ticks), Invite friends (SocialService:PromptGameInvite), invite
-- players on this server (Request PartyInvite), Open parties on this server (GetPartyBoard /
-- PartyBoard, ≤ 6 rows: host, zone, ⚡, Join → PartyAccept), Ready (Intent PartyReady), Leave and
-- Kick (leader). The leader's GO starts the zone the Map handed over (Request StartZone) and the
-- server's Ready countdown shows here as "Starting in N…" (the HUD shows the big number).
-- Incoming invites pop a small accept card anywhere; party leaders wear a 🚩 over their heads.
-- From L10 a "Daily Goals" tab switches to DailyController (same panel size, so it reads as tabs).
-- [v3] Prism Climb: the Map hands over a Floor (setClimb). A climb only starts when every member is
-- Ready (the leader's CLIMB stays grey until then), then Request StartClimb runs the same countdown,
-- shown here as "Floor N".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Social = require(Shared.Config.Social)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Glyphs = require(UIFolder.Glyphs)
local IconText = require(UIFolder.IconText)
local Menu = require(UIFolder.Menu)
local ConfirmDialog = require(UIFolder.ConfirmDialog)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 760
local MENU_H = 560
local TAB_H = 46
local CARD_H = 138
local ROW_H = 52
local BUTTON_H = 60
local GAP = 10
local MAX_SERVER_ROWS = 8 -- "players here" rows (the hub holds 24; most are already in parties)
local INVITE_CARD_W = 360
local INVITE_CARD_H = 150
local FLAG_OFFSET = Vector3.new(0, 5.2, 0)
local BOARD_REFRESH = 3 -- seconds between GetPartyBoard pulls while the panel is open

-- Hero portrait glyphs until hero icons exist (AssetIds.Images are 0).

local PartyController = {}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local confirm: ConfirmDialog.Dialog
local localPlayer = Players.LocalPlayer

local tabParty: Widgets.ToyButton
local tabDaily: Widgets.ToyButton
local cardRow: Frame
local statusLabel: TextLabel
local makeToy: Widgets.ToyButton
local readyToy: Widgets.ToyButton
local inviteFriendsToy: Widgets.ToyButton
local openToy: Widgets.ToyButton
local leaveToy: Widgets.ToyButton
local playersList: Frame
local boardList: Frame

local cardsTrove = trove:Extend()
local playersTrove = trove:Extend()
local boardTrove = trove:Extend()
local flagsTrove = trove:Extend()

local pendingZone: string? = nil -- zone the Map handed over (leader's GO uses it)
local pendingFloor: number? = nil -- [v3] Prism Climb Floor the Map handed over (instead of a zone)
local crackColor = Color.fromHex(Palette.PrismClimb.Dominant)
local boardRows: { Types.PartySummary } = {}
local countdownEndsAt = 0
local busy = false
local firstOpenSent = false
local lastBoardPull = -math.huge
local inviteToken = 0
local inviteGui: ScreenGui
local inviteCard: Frame
local inviteText: TextLabel
local invitePartyId: string? = nil
local flagGuis: { [Player]: BillboardGui } = {}
local playerTroves: { [Player]: Trove.Trove } = {}

local partyColors: { Color3 } = {}
for i, hex in Palette.Party do
	partyColors[i] = Color.fromHex(hex)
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

local function fireIntent(action: number, arg: any)
	Remotes.wait().Intent:FireServer(action, arg)
end

local function zoneDef(zoneId: string?): any
	if zoneId == nil then
		return nil
	end
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

local function zoneText(zoneId: string?): string
	if zoneId == Climb.ZoneId then
		-- The leader's own pick first; everyone else reads the Floor the server put in the party.
		local party = ClientState.party()
		local floor = pendingFloor or (if party then party.floor else nil)
		return if floor then string.format("Prism Climb Floor %d", floor) else "Prism Climb"
	end
	local z = zoneDef(zoneId)
	if z == nil then
		return "?"
	end
	return string.format("%s %s", z.label or zoneId, z.name)
end

local function zoneShort(zoneId: string?): string
	if zoneId == Climb.ZoneId then
		return "Climb"
	end
	local z = zoneDef(zoneId)
	return if z then (z.label or zoneId) else "–"
end

-- What the party is about to play: the Map's Floor wins over a zone (it was picked last).
local function plannedTarget(party: Types.PartyView?): string?
	if pendingFloor then
		return Climb.ZoneId
	end
	return (party and party.zoneId) or pendingZone
end

-- (ready, total) for everyone but the leader; a climb needs all of them (Beta rule).
local function readyCount(party: Types.PartyView): (number, number)
	local ready, total = 0, 0
	for _, m in party.members do
		if m.userId ~= party.leaderUserId then
			total += 1
			if m.ready then
				ready += 1
			end
		end
	end
	return ready, total
end

local function myMember(party: Types.PartyView?): Types.PartyMemberView?
	if party == nil then
		return nil
	end
	for _, m in party.members do
		if m.userId == localPlayer.UserId then
			return m
		end
	end
	return nil
end

local function memberColor(m: Types.PartyMemberView): Color3
	if m.userId == localPlayer.UserId or m.colorIndex == 0 then
		return Theme.Cyan
	end
	return partyColors[m.colorIndex] or Theme.White
end

local function sectionTitle(parent: Instance, name: string, text: string, order: number): TextLabel
	local l = Widgets.label(parent, name, text, 22, UDim2.new(1, -8, 0, 28), nil, true)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	return l
end

local function vlist(parent: Instance, padding: number)
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.Parent = parent
end

local function hlist(parent: Instance, padding: number)
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.Parent = parent
end

-- One "name · info [Button]" row; returns the row and its button.
local function listRow(
	parent: Instance,
	t: Trove.Trove,
	order: number,
	text: string,
	buttonText: string?,
	buttonColor: Color3?
): (Frame, Widgets.ToyButton?)
	local row = Widgets.frame(parent, "Row" .. order, UDim2.new(1, -8, 0, ROW_H), nil, Theme.Ink)
	row.BackgroundTransparency = 0.5
	row.LayoutOrder = order
	Widgets.corner(row, 0.2)
	t:Add(row)
	local hasButton = buttonText ~= nil
	local label = Widgets.label(
		row,
		"Text",
		text,
		20,
		UDim2.new(1, if hasButton then -150 else -20, 1, 0),
		UDim2.fromOffset(12, 0),
		false
	)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextWrapped = false
	if buttonText == nil then
		return row, nil
	end
	local toy = Widgets.toyButton(
		row,
		"Action",
		UDim2.fromOffset(128, ROW_H - 10),
		UDim2.new(1, -134, 0, 5),
		buttonColor or Theme.Cyan,
		buttonText,
		20
	)
	toy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(toy.label)
	return row, toy
end

---------------------------------------------------------------------------------------------
-- Requests

local function run(kind: number, arg: any, okText: string?): boolean
	if busy then
		return false
	end
	busy = true
	local result = request(kind, arg)
	busy = false
	if result.ok then
		if okText then
			toast(okText, "flag")
		end
		return true
	end
	toast(errText(result.err))
	return false
end

local function startZone(zoneId: string)
	local HUD = controller("HUDController")
	if HUD and HUD.setTravelRetry then
		HUD.setTravelRetry(function()
			request(Protocol.RequestKind.StartZone, zoneId)
		end)
	end
	if run(Protocol.RequestKind.StartZone, zoneId) then
		playSound("UIConfirm")
	end
end

local function startClimb(floor: number)
	local HUD = controller("HUDController")
	if HUD and HUD.setTravelRetry then
		HUD.setTravelRetry(function()
			request(Protocol.RequestKind.StartClimb, floor)
		end)
	end
	if run(Protocol.RequestKind.StartClimb, floor) then
		playSound("CrackOpen")
	end
end

local function inviteFriends()
	-- Friends outside this server come through Roblox's own invite prompt (no server call).
	task.spawn(function()
		local ok, can = pcall(function()
			return SocialService:CanSendGameInviteAsync(localPlayer)
		end)
		if ok and can then
			pcall(function()
				SocialService:PromptGameInvite(localPlayer)
			end)
		else
			toast("Invites are not available right now.")
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Drawing

local refresh: () -> ()

local function memberCard(m: Types.PartyMemberView?, order: number, iAmLeader: boolean, leaderId: number)
	local card = Widgets.frame(cardRow, "Member" .. order, UDim2.new(0.25, -GAP, 1, 0), nil, Theme.Ink)
	card.LayoutOrder = order
	card.BackgroundTransparency = 0.35
	Widgets.corner(card, 0.15)
	local stroke = Widgets.stroke(card, 3)
	cardsTrove:Add(card)
	if m == nil then
		stroke.Transparency = 0.6
		local plus = Widgets.label(card, "Empty", "+", 40, UDim2.fromScale(1, 0.6), nil, true)
		plus.TextTransparency = 0.5
		local hint = Widgets.label(card, "Hint", "Invite", 18, UDim2.fromScale(1, 0.3), UDim2.fromScale(0, 0.6), false)
		hint.TextTransparency = 0.4
		return
	end
	stroke.Color = memberColor(m)
	local glyph = Widgets.label(card, "Hero", "", 40, UDim2.new(1, 0, 0, 52))
	glyph.Position = UDim2.fromOffset(0, 6)
	Widgets.setIcon(glyph, Glyphs.heroKey(m.heroId), 0.9)
	local name = Widgets.label(card, "Name", m.name, 20, UDim2.new(1, -8, 0, 26), UDim2.fromOffset(4, 58), true)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.TextWrapped = false
	name.TextColor3 = memberColor(m)
	IconText.set(
		Widgets.label(card, "Stats", "", 18, UDim2.new(1, -8, 0, 22), UDim2.fromOffset(4, 84), false),
		"power",
		string.format("%d  ·  Lv %d", m.power, m.level)
	)
	if m.userId == leaderId then
		local flag =
			Widgets.label(card, "Leader", Glyphs.ActionIcon.flag, 24, UDim2.fromOffset(30, 30), UDim2.fromOffset(4, 2))
		flag.ZIndex = 3
		Widgets.setIcon(flag, "flag")
	end
	local tick = Widgets.label(card, "Ready", "…", 24, UDim2.fromOffset(30, 30), UDim2.new(1, -32, 0, 2), true)
	if m.ready then
		Widgets.setIcon(tick, "check")
	end
	tick.TextColor3 = if m.ready then Theme.Better else Theme.Disabled
	tick.ZIndex = 3
	if iAmLeader and m.userId ~= localPlayer.UserId then
		local kick = Widgets.toyButton(
			card,
			"Kick",
			UDim2.new(1, -16, 0, 26),
			UDim2.new(0, 8, 1, -30),
			Theme.Danger,
			"Kick",
			16,
			nil,
			true
		)
		local userId, display = m.userId, m.name
		cardsTrove:Connect(kick.button.Activated, function()
			playSound("UIClick")
			confirm.show({
				text = string.format("Remove %s from the party?", display),
				yes = "Kick",
				no = "Keep",
				yesColor = Theme.Danger,
			}, function()
				task.spawn(run, Protocol.RequestKind.PartyKick, userId)
			end)
		end)
	end
end

local function drawCards(party: Types.PartyView?)
	cardsTrove:Clean()
	local iAmLeader = ClientState.isLeader()
	if party == nil then
		-- Solo: you, then three empty seats.
		local p = ClientState.get()
		local hero = ClientState.hero()
		memberCard({
			userId = localPlayer.UserId,
			name = localPlayer.DisplayName,
			heroId = if p then p.activeHero else "brann",
			level = if hero then hero.level else ClientState.stats.level,
			power = ClientState.stats.power,
			ready = false,
			colorIndex = 0,
		}, 1, false, 0)
		for i = 2, Social.Party.MaxSize do
			memberCard(nil, i, false, 0)
		end
		return
	end
	for i = 1, Social.Party.MaxSize do
		memberCard(party.members[i], i, iAmLeader, party.leaderUserId)
	end
end

local function countdownLeft(): number
	return math.max(0, math.ceil(countdownEndsAt - os.clock()))
end

local function refreshStatus()
	local party = ClientState.party()
	local left = countdownLeft()
	local target = plannedTarget(party)
	if party == nil then
		statusLabel.Text = if target
			then string.format("Make a party, then play %s together!", zoneText(target))
			else "Make a party to play with friends!"
	elseif left > 0 then
		statusLabel.Text = string.format("Starting %s in %d…", zoneText(target), left)
	elseif target == Climb.ZoneId then
		local ready, total = readyCount(party)
		statusLabel.Text = if ready < total
			then string.format("%s: everyone Ready? (%d/%d)", zoneText(target), ready, total)
			else zoneText(target) .. ": all Ready!"
	elseif target then
		statusLabel.Text = "Zone: " .. zoneText(target)
	elseif ClientState.isLeader() then
		statusLabel.Text = "Pick a zone on the Map, then tap GO!"
	else
		statusLabel.Text = "The leader picks the zone."
	end
end

local function refreshButtons()
	local party = ClientState.party()
	local leader = ClientState.isLeader()
	makeToy.button.Visible = party == nil
	readyToy.button.Visible = party ~= nil
	openToy.button.Visible = party ~= nil and leader
	leaveToy.button.Visible = party ~= nil
	if party == nil then
		return
	end
	if leader and pendingFloor then
		local ready, total = readyCount(party)
		local allReady = ready >= total
		IconText.clear(
			readyToy.label,
			if allReady then string.format("CLIMB! F%d", pendingFloor) else string.format("Ready %d/%d", ready, total)
		)
		readyToy.setColor(if allReady then crackColor else Theme.Disabled)
	elseif leader then
		local zone = party.zoneId or pendingZone
		IconText.clear(readyToy.label, if zone then "GO! " .. zoneShort(zone) else "Pick a zone")
		readyToy.setColor(if zone then Theme.Cyan else Theme.Gold)
	else
		local me = myMember(party)
		local ready = me ~= nil and me.ready
		IconText.set(readyToy.label, if ready then "check" else nil, if ready then "Ready" else "Ready?")
		readyToy.setColor(if ready then Theme.Better else Theme.Gold)
	end
	readyToy.label.TextColor3 = Theme.Ink
	openToy.setText(if party.open then "Open: on" else "Open: off")
	openToy.setColor(if party.open then Theme.Better else Theme.Disabled)
	openToy.label.TextColor3 = Theme.Ink
end

local function drawPlayers()
	playersTrove:Clean()
	if not ClientState.inHub() then
		listRow(playersList, playersTrove, 1, "Invite players from the hub.")
		return
	end
	local party = ClientState.party()
	local inMine: { [number]: boolean } = {}
	if party then
		for _, m in party.members do
			inMine[m.userId] = true
		end
	end
	local count = 0
	for _, p in Players:GetPlayers() do
		if p == localPlayer or inMine[p.UserId] then
			continue
		end
		if count >= MAX_SERVER_ROWS then
			break
		end
		-- HubService marks hub players; PartyService marks party members (replicated attributes).
		local inHub = p:GetAttribute(Protocol.PlayerAttr.InHub)
		if inHub == false then
			continue
		end
		count += 1
		local busyElsewhere = p:GetAttribute(Protocol.PlayerAttr.PartyId) ~= nil
		local _, toy = listRow(
			playersList,
			playersTrove,
			count,
			p.DisplayName,
			if busyElsewhere then "In a party" else "Invite",
			if busyElsewhere then Theme.Disabled else Theme.Cyan
		)
		if toy and not busyElsewhere then
			local userId = p.UserId
			playersTrove:Connect(toy.button.Activated, function()
				playSound("UIClick")
				toy.setText("Sent!")
				toy.setColor(Theme.Better)
				task.spawn(run, Protocol.RequestKind.PartyInvite, userId)
			end)
		end
	end
	if count == 0 then
		listRow(playersList, playersTrove, 1, "Nobody else here yet.")
	end
end

local function drawBoard()
	boardTrove:Clean()
	if not ClientState.inHub() then
		listRow(boardList, boardTrove, 1, "Open parties show up in the hub.")
		return
	end
	local party = ClientState.party()
	local shown = 0
	for i, row in boardRows do
		if party and row.id == party.id then
			continue
		end
		shown += 1
		local text = string.format(
			"%s  ·  %s  ·  %d/%d  ·  Power %d",
			row.leaderName,
			zoneShort(row.zoneId),
			row.size,
			Social.Party.MaxSize,
			row.power
		)
		local full = row.size >= Social.Party.MaxSize
		local boardRow, toy = listRow(
			boardList,
			boardTrove,
			i,
			text,
			if full then "Full" else "Join",
			if full then Theme.Disabled else Theme.Better
		)
		local rowText = boardRow:FindFirstChild("Text")
		if rowText and rowText:IsA("TextLabel") then
			IconText.set(rowText, "flag", text)
		end
		if toy and not full then
			local id = row.id
			boardTrove:Connect(toy.button.Activated, function()
				playSound("UIClick")
				task.spawn(run, Protocol.RequestKind.PartyAccept, id)
			end)
		end
	end
	if shown == 0 then
		listRow(boardList, boardTrove, 1, "No open parties right now.")
	end
end

local function applyBoard(rows: any)
	table.clear(boardRows)
	if type(rows) ~= "table" then
		return
	end
	for _, r in rows do
		if type(r) == "table" and type(r.id) == "string" then
			table.insert(boardRows, {
				id = r.id,
				leaderName = if type(r.leaderName) == "string" then r.leaderName else "?",
				zoneId = if type(r.zoneId) == "string" then r.zoneId else nil,
				size = tonumber(r.size) or 1,
				power = tonumber(r.power) or 0,
			})
		end
		if #boardRows >= Social.Party.BoardRows then
			break
		end
	end
end

local function pullBoard()
	if not ClientState.inHub() then
		return
	end
	lastBoardPull = os.clock()
	task.spawn(function()
		local result = request(Protocol.RequestKind.GetPartyBoard, nil)
		if result.ok and menu.isOpen() then
			applyBoard(result.data)
			drawBoard()
		end
	end)
end

refresh = function()
	if not menu.isOpen() then
		return
	end
	local party = ClientState.party()
	drawCards(party)
	refreshStatus()
	refreshButtons()
	drawPlayers()
	drawBoard()
	tabDaily.button.Visible = ClientState.isUnlocked("dailyGoals")
end

---------------------------------------------------------------------------------------------
-- Actions

local function onReadyOrGo()
	playSound("UIClick")
	local party = ClientState.party()
	if party == nil then
		return
	end
	if ClientState.isLeader() and pendingFloor then
		local ready, total = readyCount(party)
		if ready < total then
			toast("Everyone needs to be Ready!", "flag")
			return
		end
		task.spawn(startClimb, pendingFloor)
		return
	end
	if ClientState.isLeader() then
		local zone = party.zoneId or pendingZone
		if zone == nil then
			-- No zone yet: the Map is where zones are picked.
			menu.close()
			local Map = controller("MapController")
			if Map and Map.open then
				Map.open()
			end
			return
		end
		task.spawn(startZone, zone)
	else
		local me = myMember(party)
		fireIntent(Protocol.IntentAction.PartyReady, not (me ~= nil and me.ready))
	end
end

local function onLeave()
	playSound("UIClick")
	confirm.show({ text = "Leave your party?", yes = "Leave", no = "Stay", yesColor = Theme.Danger }, function()
		task.spawn(function()
			if run(Protocol.RequestKind.PartyLeave, nil) then
				pendingZone = nil
				pendingFloor = nil
			end
		end)
	end)
end

---------------------------------------------------------------------------------------------
-- Invite card (works with every menu closed)

local function hideInvite()
	inviteToken += 1
	invitePartyId = nil
	inviteGui.Enabled = false
end

local function showInvite(ev: { [string]: any })
	if type(ev.partyId) ~= "string" then
		return
	end
	local party = ClientState.party()
	if party and party.id == ev.partyId then
		return
	end
	inviteToken += 1
	local token = inviteToken
	invitePartyId = ev.partyId
	local from = if type(ev.fromName) == "string" then ev.fromName else "A friend"
	inviteText.Text = string.format(UI.Toasts.partyInvite, from)
	inviteGui.Enabled = true
	Widgets.pop(inviteCard, 0.15)
	local seconds = tonumber(ev.expiresIn) or Social.Party.InviteSeconds
	task.delay(seconds, function()
		if token == inviteToken then
			hideInvite()
		end
	end)
end

local function buildInviteCard()
	local g, canvas, stopScale = Widgets.screenGui("PartyInvite", 16)
	inviteGui = g
	inviteGui.Enabled = false
	trove:Add(stopScale)
	trove:Add(inviteGui)
	inviteCard = Widgets.panel(canvas, "Invite", UDim2.fromOffset(INVITE_CARD_W, INVITE_CARD_H))
	inviteCard.AnchorPoint = Vector2.new(0.5, 0)
	inviteCard.Position = UDim2.new(0.5, 0, 0, 90)
	inviteCard.BackgroundColor3 = Theme.Parchment
	inviteCard.BackgroundTransparency = 0
	inviteText = Widgets.label(inviteCard, "Text", "", 22, UDim2.new(1, -24, 0, 60), UDim2.fromOffset(12, 8), true)
	inviteText.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(inviteText)
	local yes = Widgets.toyButton(
		inviteCard,
		"Join",
		UDim2.new(0.5, -18, 0, 58),
		UDim2.new(0, 12, 1, -70),
		Theme.Better,
		"Join!",
		24,
		nil,
		true
	)
	yes.label.TextColor3 = Theme.Ink
	Widgets.noStroke(yes.label)
	local no = Widgets.toyButton(
		inviteCard,
		"No",
		UDim2.new(0.5, -18, 0, 58),
		UDim2.new(0.5, 6, 1, -70),
		Theme.Disabled,
		"Not now",
		22,
		nil,
		true
	)
	trove:Connect(yes.button.Activated, function()
		local id = invitePartyId
		hideInvite()
		if id then
			playSound("UIConfirm")
			task.spawn(run, Protocol.RequestKind.PartyAccept, id)
		end
	end)
	trove:Connect(no.button.Activated, function()
		playSound("UIClick")
		hideInvite()
	end)
end

---------------------------------------------------------------------------------------------
-- Leader flags over heads (PartyService's replicated PartyLeader attribute)

local function updateFlag(player: Player)
	local isLeader = player:GetAttribute(Protocol.PlayerAttr.PartyLeader) == true
	local character = player.Character
	local head = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
	local bb: BillboardGui? = flagGuis[player]
	if not isLeader or head == nil or not head:IsA("BasePart") then
		if bb then
			bb.Enabled = false
		end
		return
	end
	if bb == nil then
		local fresh = Instance.new("BillboardGui")
		fresh.Name = "LeaderFlag_" .. player.UserId
		fresh.Size = UDim2.fromOffset(40, 40)
		fresh.StudsOffsetWorldSpace = FLAG_OFFSET
		fresh.AlwaysOnTop = false
		fresh.MaxDistance = 120
		fresh.ResetOnSpawn = false
		Widgets.setIcon(
			Widgets.label(fresh, "Flag", Glyphs.ActionIcon.flag, 30, UDim2.fromScale(1, 1), nil, true),
			"flag"
		)
		fresh.Parent = localPlayer:WaitForChild("PlayerGui")
		flagsTrove:Add(fresh)
		flagGuis[player] = fresh
		bb = fresh
	end
	assert(bb ~= nil, "unreachable")
	bb.Adornee = head
	bb.Enabled = true
end

local function watchPlayer(player: Player)
	if playerTroves[player] then
		return
	end
	local t = flagsTrove:Extend()
	playerTroves[player] = t
	t:Connect(player:GetAttributeChangedSignal(Protocol.PlayerAttr.PartyLeader), function()
		updateFlag(player)
	end)
	t:Connect(player.CharacterAdded, function(character: Model)
		character:WaitForChild("HumanoidRootPart", 5)
		updateFlag(player)
	end)
	updateFlag(player)
end

---------------------------------------------------------------------------------------------
-- Build

local function buildPanel()
	menu = Menu.new({
		name = "Party",
		title = "BOARD",
		icon = "board",
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
	}, trove)
	confirm = ConfirmDialog.new(menu.canvas, trove)

	local tabs = Widgets.frame(menu.body, "Tabs", UDim2.new(1, 0, 0, TAB_H))
	hlist(tabs, GAP)
	tabParty =
		Widgets.toyButton(tabs, "PartyTab", UDim2.fromOffset(170, TAB_H - 4), nil, Theme.Cyan, "Party", 22, nil, true)
	tabParty.button.LayoutOrder = 1
	tabParty.label.TextColor3 = Theme.Ink
	Widgets.noStroke(tabParty.label)
	tabDaily = Widgets.toyButton(
		tabs,
		"DailyTab",
		UDim2.fromOffset(200, TAB_H - 4),
		nil,
		Theme.Disabled,
		"Daily Goals",
		22,
		nil,
		true
	)
	IconText.set(tabDaily.label, "daily", "Daily Goals")
	tabDaily.button.LayoutOrder = 2
	trove:Connect(tabDaily.button.Activated, function()
		local Daily = controller("DailyController")
		if Daily and Daily.open then
			playSound("UIClick")
			menu.close()
			Daily.open()
		end
	end)

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Content"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 1, -TAB_H - GAP)
	scroll.Position = UDim2.fromOffset(0, TAB_H + GAP)
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 6
	scroll.Parent = menu.body
	vlist(scroll, GAP)

	sectionTitle(scroll, "PartyTitle", "Your party", 1)
	cardRow = Widgets.frame(scroll, "Members", UDim2.new(1, -8, 0, CARD_H))
	cardRow.LayoutOrder = 2
	hlist(cardRow, GAP)

	statusLabel = Widgets.label(scroll, "Status", "", 22, UDim2.new(1, -8, 0, 30), nil, false)
	statusLabel.LayoutOrder = 3
	statusLabel.TextColor3 = Theme.Gold

	local actions = Widgets.frame(scroll, "Actions", UDim2.new(1, -8, 0, BUTTON_H))
	actions.LayoutOrder = 4
	hlist(actions, GAP)
	local quarter = UDim2.new(0.25, -GAP, 1, 0)
	makeToy =
		Widgets.toyButton(actions, "Make", UDim2.new(0.5, -GAP, 1, 0), nil, Theme.Cyan, "MAKE A PARTY", 22, nil, true)
	makeToy.button.LayoutOrder = 1
	makeToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(makeToy.label)
	readyToy = Widgets.toyButton(actions, "Ready", quarter, nil, Theme.Gold, "Ready?", 22, nil, true)
	readyToy.button.LayoutOrder = 2
	Widgets.noStroke(readyToy.label)
	inviteFriendsToy =
		Widgets.toyButton(actions, "InviteFriends", quarter, nil, Theme.Parchment, "Invite friends", 20, nil, true)
	inviteFriendsToy.button.LayoutOrder = 3
	inviteFriendsToy.label.TextColor3 = Theme.Ink
	Widgets.noStroke(inviteFriendsToy.label)
	openToy =
		Widgets.toyButton(actions, "Open", UDim2.new(0.2, -GAP, 1, 0), nil, Theme.Better, "Open: on", 18, nil, true)
	openToy.button.LayoutOrder = 4
	Widgets.noStroke(openToy.label)
	leaveToy =
		Widgets.toyButton(actions, "Leave", UDim2.new(0.2, -GAP, 1, 0), nil, Theme.Danger, "Leave", 20, nil, true)
	leaveToy.button.LayoutOrder = 5

	trove:Connect(makeToy.button.Activated, function()
		playSound("UIClick")
		task.spawn(run, Protocol.RequestKind.PartyCreate, nil)
	end)
	trove:Connect(readyToy.button.Activated, onReadyOrGo)
	trove:Connect(inviteFriendsToy.button.Activated, function()
		playSound("UIClick")
		inviteFriends()
	end)
	trove:Connect(openToy.button.Activated, function()
		playSound("UIClick")
		task.spawn(run, Protocol.RequestKind.SetPartyOpen, nil)
	end)
	trove:Connect(leaveToy.button.Activated, onLeave)

	sectionTitle(scroll, "PlayersTitle", "Players here", 5)
	playersList = Widgets.frame(scroll, "Players", UDim2.fromScale(1, 0))
	playersList.AutomaticSize = Enum.AutomaticSize.Y
	playersList.LayoutOrder = 6
	vlist(playersList, 6)

	sectionTitle(scroll, "BoardTitle", "Open parties on this server", 7)
	boardList = Widgets.frame(scroll, "Board", UDim2.fromScale(1, 0))
	boardList.AutomaticSize = Enum.AutomaticSize.Y
	boardList.LayoutOrder = 8
	vlist(boardList, 6)

	trove:Add(menu.onClosed(function()
		confirm.hide()
	end))
end

---------------------------------------------------------------------------------------------
-- Public API

function PartyController.open()
	if not ClientState.isUnlocked(Social.Party.UnlockId) then
		return
	end
	if ClientState.isKilled("party") then
		toast(UI.Toasts.featureOff)
		return
	end
	if not menu.open() then
		return
	end
	refresh()
	pullBoard()
	-- Countdown text and a slow Board pull while the panel stays open.
	menu.openTrove:Add(task.spawn(function()
		while menu.isOpen() do
			task.wait(0.25)
			refreshStatus()
			if os.clock() - lastBoardPull >= BOARD_REFRESH then
				pullBoard()
			end
		end
	end))
	if not firstOpenSent and not ClientState.firstOpenDone(Protocol.FirstOpen.Board) then
		firstOpenSent = true
		fireIntent(Protocol.IntentAction.TutorialAck, Protocol.TutorialAck.FirstOpenPrefix .. Protocol.FirstOpen.Board)
	end
end

function PartyController.close()
	menu.close()
end

function PartyController.isOpen(): boolean
	return menu ~= nil and menu.isOpen()
end

-- Extension (contract gap): the zone the Map's PLAY WITH FRIENDS chose; the leader's GO plays it.
function PartyController.setZone(zoneId: string?)
	if zoneId == nil or zoneDef(zoneId) ~= nil then
		pendingZone = zoneId
		pendingFloor = nil
		if menu and menu.isOpen() then
			refreshStatus()
			refreshButtons()
		end
	end
end

-- Extension (contract gap): the Prism Climb Floor the Map's crack chose; the leader's CLIMB plays it
-- once every member is Ready. nil clears it.
function PartyController.setClimb(floor: number?)
	if floor == nil or (floor == math.floor(floor) and floor >= Climb.MinFloor and floor <= Climb.MaxFloor) then
		pendingFloor = floor
		if floor then
			pendingZone = nil
		end
		if menu and menu.isOpen() then
			refreshStatus()
			refreshButtons()
		end
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function PartyController.Init(reg: Types.Registry)
	registry = reg
	buildPanel()
	buildInviteCard()
end

function PartyController.Start()
	local E = Protocol.StateEvent
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "party" then
			local party = ClientState.party()
			if party == nil then
				countdownEndsAt = 0
			elseif party.countdown then
				countdownEndsAt = os.clock() + party.countdown
			end
			if party and invitePartyId == party.id then
				hideInvite()
			end
			refresh()
		elseif what == "live" and ClientState.isKilled("party") then
			menu.close()
		elseif what == "level" or what == "stats" then
			if menu.isOpen() and ClientState.party() == nil then
				drawCards(nil)
			end
		end
	end))
	trove:Add(StateEvents.on(E.PartyState, function(ev)
		if ev.party == nil and ev.reason == "kicked" then
			pendingZone = nil
			pendingFloor = nil
		end
	end))
	trove:Add(StateEvents.on(E.PartyInvite, showInvite))
	trove:Add(StateEvents.on(E.PartyBoard, function(ev)
		applyBoard(ev.parties)
		if menu.isOpen() then
			drawBoard()
		end
	end))
	trove:Add(StateEvents.on(E.Countdown, function(ev)
		if ev.reason ~= "party" then
			return
		end
		local seconds = tonumber(ev.seconds) or 0
		countdownEndsAt = if seconds > 0 then os.clock() + seconds else 0
		refreshStatus()
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		menu.close()
		hideInvite()
		countdownEndsAt = 0
		pendingFloor = nil -- the climb started; the next one is picked on the Map again
	end))
	trove:Connect(Players.PlayerAdded, function(player: Player)
		watchPlayer(player)
		if menu.isOpen() then
			drawPlayers()
		end
	end)
	trove:Connect(Players.PlayerRemoving, function(player: Player)
		local bb: BillboardGui? = flagGuis[player]
		if bb then
			flagGuis[player] = nil
			flagsTrove:Remove(bb)
		end
		local t = playerTroves[player]
		if t then
			playerTroves[player] = nil
			flagsTrove:Remove(t)
		end
		if menu.isOpen() then
			drawPlayers()
		end
	end)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
end

function PartyController.Destroy()
	menu.close()
	trove:Clean()
end

return PartyController
