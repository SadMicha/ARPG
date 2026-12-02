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
local Menu = require(UIFolder.Menu)
local ConfirmDialog = require(UIFolder.ConfirmDialog)
local ArcadeButton = require(UIFolder.ArcadeButton)
local RewardCard = require(UIFolder.RewardCard)
local Tabs = require(UIFolder.Tabs)
local Text = require(UIFolder.Text)

-- Local layout/feel constants (not in Config; reported as contract gaps).
local MENU_W = 820
local MENU_H = 600
local TAB_H = UI.Arcade.tabs.height
local CARD_H = 200
local ROW_H = 72 -- quests.png rows: the CLAIM button is about 70% of the row (56 pt here)
local ROW_INSET = 8 -- row edge to its button (13 px inside the reference row)
local ROW_BUTTON_W = 140
local BUTTON_H = 64
local GAP = 10
local MAX_SERVER_ROWS = 8 -- "players here" rows (the hub holds 24; most are already in parties)
local INVITE_CARD_W = 380
local INVITE_CARD_H = 160
local FLAG_OFFSET = Vector3.new(0, 5.2, 0)
local BOARD_REFRESH = 3 -- seconds between GetPartyBoard pulls while the panel is open

-- Hero portrait glyphs until hero icons exist (AssetIds.Images are 0).
local HERO_GLYPH: { [string]: string } = { brann = "🔨", mox = "🔧", vela = "🏹" }

local PartyController = {}

local registry: Types.Registry
local trove = Trove.new()
local menu: Menu.Menu
local confirm: ConfirmDialog.Dialog
local localPlayer = Players.LocalPlayer

-- One pooled member card per seat (Social.Party.MaxSize), re-set on every refresh.
type MemberView = {
	card: RewardCard.RewardCard,
	flag: TextLabel,
	kickUserId: number?,
	kickName: string,
}
-- One pooled "name · info [Button]" row; `tap` is swapped per draw, the connection is made once.
type RowView = {
	row: Frame,
	label: TextLabel,
	action: ArcadeButton.ArcadeButton,
	tap: (() -> ())?,
}

local tabs: Tabs.Tabs
local cardRow: Frame
local memberViews: { MemberView } = {}
local statusLabel: TextLabel
local makeBtn: ArcadeButton.ArcadeButton
local readyBtn: ArcadeButton.ArcadeButton
local inviteFriendsBtn: ArcadeButton.ArcadeButton
local openBtn: ArcadeButton.ArcadeButton
local leaveBtn: ArcadeButton.ArcadeButton
local playersList: Frame
local boardList: Frame
local playerRows: { RowView } = {}
local boardRowViews: { RowView } = {}

local flagsTrove = trove:Extend()

local pendingZone: string? = nil -- zone the Map handed over (leader's GO uses it)
local pendingFloor: number? = nil -- [v3] Prism Climb Floor the Map handed over (instead of a zone)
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

-- A quests.png list row on a plain frame: Ink outline, the measured 5-stop blue face with darker
-- ends, faint stripes, a darker bottom band and the light-blue rim (ConfirmDialog.rowRim, ZIndex
-- 2). Row content goes at ZIndex 3+.
function Look.row(frame: Frame)
	local gradient = Widgets.fill(frame, Theme.card("row"))
	gradient.Color = Look.sequence(MS.rowStops, MP.RowStops)
	if frame:FindFirstChildOfClass("UIStroke") == nil then
		Widgets.outline(frame)
	end
	Widgets.stripes(frame, MS.rowStripeTransparency)
	local edges = Widgets.frame(frame, "Edges", UDim2.fromScale(1, 1), nil, Color3.new())
	edges.ZIndex = 1
	local shade = Instance.new("UIGradient")
	shade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, MS.rowEdgeShade[1]),
		NumberSequenceKeypoint.new(0.5, MS.rowEdgeShade[2]),
		NumberSequenceKeypoint.new(1, MS.rowEdgeShade[3]),
	})
	shade.Parent = edges
	local band = Widgets.frame(
		frame,
		"BottomBand",
		UDim2.fromScale(1, MS.rowBandRatio),
		UDim2.fromScale(0, 1),
		Color.fromHex(MP.RowBand)
	)
	band.AnchorPoint = Vector2.new(0, 1)
	band.ZIndex = 1
	ConfirmDialog.rowRim(frame)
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

-- A pooled row (dark trough strip, Ink outline): built once per slot, then only re-set.
local function rowView(pool: { RowView }, parent: Instance, i: number): RowView
	local existing = pool[i]
	if existing then
		return existing
	end
	-- A quests.png row: measured blue face, light-blue rim, the button inside the rim.
	local row = Widgets.frame(parent, "Row" .. i, UDim2.new(1, -8, 0, ROW_H))
	row.LayoutOrder = i
	Look.row(row)
	local textPx = math.floor(ROW_H * MS.rowTitleRatio + 0.5)
	local label =
		Widgets.label(row, "Text", "", textPx, UDim2.new(1, -20, 1, 0), UDim2.fromOffset(ROW_INSET + 6, 0), true)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextWrapped = false
	label.ZIndex = 3
	local action = ArcadeButton.new(row, {
		name = "Action",
		size = UDim2.fromOffset(ROW_BUTTON_W, ROW_H - 2 * ROW_INSET),
		position = UDim2.new(1, -ROW_BUTTON_W - ROW_INSET, 0, ROW_INSET),
		variant = "green",
		text = "",
		textPx = 20,
	})
	action.button.ZIndex = 3
	local view: RowView = { row = row, label = label, action = action, tap = nil }
	trove:Connect(action.button.Activated, function()
		local fn = view.tap
		if fn then
			fn()
		end
	end)
	pool[i] = view
	return view
end

-- Shows row i with `text` and an optional button (variant + tap); returns the row.
local function setRow(
	pool: { RowView },
	parent: Instance,
	i: number,
	text: string,
	buttonText: string?,
	variant: string?,
	tap: (() -> ())?
): RowView
	local view = rowView(pool, parent, i)
	view.row.Visible = true
	view.label.Text = text
	local hasButton = buttonText ~= nil
	view.label.Size = UDim2.new(1, if hasButton then -ROW_BUTTON_W - 3 * ROW_INSET - 6 else -2 * ROW_INSET - 6, 1, 0)
	view.action.button.Visible = hasButton
	view.action.setText(buttonText or "")
	view.action.setVariant(variant or "green")
	view.tap = tap
	return view
end

local function hideRowsFrom(pool: { RowView }, first: number)
	for i = first, #pool do
		pool[i].row.Visible = false
		pool[i].tap = nil
	end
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

-- Member cards (UI_STYLE §6): green = Ready, slate = not yet, your own card wears the yellow
-- frame. The name is in your party color, the 🚩 marks the leader, the corner chip says ✓ / …,
-- and the leader sees a red Kick button in the footer of everyone else's card.
local function memberView(i: number): MemberView
	local existing = memberViews[i]
	if existing then
		return existing
	end
	local card = RewardCard.new(cardRow, {
		name = "Member" .. i,
		size = UDim2.new(1 / Social.Party.MaxSize, -GAP, 1, -10),
		iconScale = 0.4,
	})
	Look.card(card, "slate")
	card.root.LayoutOrder = i
	card.claim.setVariant("red")
	card.hit.Selectable = false
	local flag = Widgets.label(card.root, "Leader", Glyphs.ActionIcon.flag, 26, UDim2.fromOffset(34, 34), nil, true)
	flag.AnchorPoint = Vector2.new(0.3, 0.3)
	flag.Rotation = UI.Arcade.window.iconTilt
	flag.ZIndex = 14
	local view: MemberView = { card = card, flag = flag, kickUserId = nil, kickName = "" }
	trove:Connect(card.claim.button.Activated, function()
		local userId, display = view.kickUserId, view.kickName
		if userId == nil then
			return
		end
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
	memberViews[i] = view
	return view
end

local function setMember(i: number, m: Types.PartyMemberView?, iAmLeader: boolean, leaderId: number, solo: boolean)
	local view = memberView(i)
	local card = view.card
	view.kickUserId = nil
	if m == nil then
		card.setVariant("slate")
		card.setLabel("Invite")
		card.label.TextColor3 = Theme.Text
		card.setIcon("+")
		card.setSubtitle(nil)
		card.setCornerChip(nil)
		card.setHighlight(false)
		card.setFooter("none")
		card.icon.root.Visible = true
		view.flag.Visible = false
		return
	end
	local isMe = m.userId == localPlayer.UserId
	card.setVariant(if m.ready or solo then "green" else "slate")
	card.setLabel(m.name)
	card.label.TextColor3 = memberColor(m)
	card.setIcon(HERO_GLYPH[m.heroId] or Glyphs.ActionIcon.hero)
	card.setSubtitle(string.format("Lv %d  %s%s", m.level, Glyphs.ActionIcon.power, Widgets.formatShort(m.power)))
	card.setHighlight(isMe)
	view.flag.Visible = m.userId == leaderId
	if solo or m.userId == leaderId then
		card.setCornerChip(nil)
	else
		card.setCornerChip(if m.ready then "✓" else "…")
	end
	if iAmLeader and not isMe then
		view.kickUserId = m.userId
		view.kickName = m.name
		card.setFooter("claim", "Kick")
	elseif solo or m.userId == leaderId then
		card.setFooter("none")
	else
		card.setFooter("label", if m.ready then "Ready!" else "…")
	end
end

local function drawCards(party: Types.PartyView?)
	if party == nil then
		-- Solo: you, then three empty seats.
		local p = ClientState.get()
		local hero = ClientState.hero()
		setMember(1, {
			userId = localPlayer.UserId,
			name = localPlayer.DisplayName,
			heroId = if p then p.activeHero else "brann",
			level = if hero then hero.level else ClientState.stats.level,
			power = ClientState.stats.power,
			ready = false,
			colorIndex = 0,
		}, false, 0, true)
		for i = 2, Social.Party.MaxSize do
			setMember(i, nil, false, 0, true)
		end
		return
	end
	local iAmLeader = ClientState.isLeader()
	for i = 1, Social.Party.MaxSize do
		setMember(i, party.members[i], iAmLeader, party.leaderUserId, false)
	end
end

local function countdownLeft(): number
	return math.max(0, math.ceil(countdownEndsAt - os.clock()))
end

local function refreshStatus()
	local party = ClientState.party()
	local left = countdownLeft()
	local target = plannedTarget(party)
	if left <= 0 then
		menu.setStatus(nil)
	end
	if party == nil then
		statusLabel.Text = if target
			then string.format("Make a party, then play %s together!", zoneText(target))
			else "Make a party to play with friends!"
	elseif left > 0 then
		statusLabel.Text = string.format("Starting %s in %d…", zoneText(target), left)
		menu.setStatus(Glyphs.ActionIcon.clock, tostring(left))
		return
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

-- Ready is the green button; the leader's GO / CLIMB! is the screen's one yellow button.
local function refreshButtons()
	local party = ClientState.party()
	local leader = ClientState.isLeader()
	makeBtn.button.Visible = party == nil
	readyBtn.button.Visible = party ~= nil
	openBtn.button.Visible = party ~= nil and leader
	leaveBtn.button.Visible = party ~= nil
	readyBtn.badge.set(false)
	if party == nil then
		return
	end
	if leader and pendingFloor then
		local ready, total = readyCount(party)
		local allReady = ready >= total
		readyBtn.setText(
			if allReady then string.format("CLIMB! F%d", pendingFloor) else string.format("Ready %d/%d", ready, total)
		)
		readyBtn.setVariant(if allReady then "yellow" else "grey")
	elseif leader then
		local zone = party.zoneId or pendingZone
		readyBtn.setText(if zone then "GO! " .. zoneShort(zone) else "Pick a zone")
		readyBtn.setVariant(if zone then "yellow" else "blue")
	else
		local me = myMember(party)
		local ready = me ~= nil and me.ready
		readyBtn.setText(if ready then "Ready ✓" else "Ready?")
		readyBtn.setVariant("green")
		readyBtn.badge.set(not ready) -- "!" until you tap it
	end
	openBtn.setText(if party.open then "Open: on" else "Open: off")
	openBtn.setVariant(if party.open then "green" else "grey")
end

local function drawPlayers()
	if not ClientState.inHub() then
		setRow(playerRows, playersList, 1, "Invite players from the hub.")
		hideRowsFrom(playerRows, 2)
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
		local userId = p.UserId
		local view: RowView
		view = setRow(
			playerRows,
			playersList,
			count,
			p.DisplayName,
			if busyElsewhere then "In a party" else "Invite",
			if busyElsewhere then "grey" else "blue",
			if busyElsewhere
				then nil
				else function()
					playSound("UIClick")
					view.action.setText("Sent!")
					view.action.setVariant("green")
					view.tap = nil
					task.spawn(run, Protocol.RequestKind.PartyInvite, userId)
				end
		)
	end
	if count == 0 then
		setRow(playerRows, playersList, 1, "Nobody else here yet.")
		count = 1
	end
	hideRowsFrom(playerRows, count + 1)
end

local function drawBoard()
	if not ClientState.inHub() then
		setRow(boardRowViews, boardList, 1, "Open parties show up in the hub.")
		hideRowsFrom(boardRowViews, 2)
		return
	end
	local party = ClientState.party()
	local shown = 0
	for _, row in boardRows do
		if party and row.id == party.id then
			continue
		end
		shown += 1
		local text = string.format(
			"%s %s  ·  %s  ·  %d/%d  ·  %s%d",
			Glyphs.ActionIcon.flag,
			row.leaderName,
			zoneShort(row.zoneId),
			row.size,
			Social.Party.MaxSize,
			Glyphs.ActionIcon.power,
			row.power
		)
		local full = row.size >= Social.Party.MaxSize
		local id = row.id
		setRow(
			boardRowViews,
			boardList,
			shown,
			text,
			if full then "Full" else "Join",
			if full then "grey" else "green",
			if full
				then nil
				else function()
					playSound("UIClick")
					task.spawn(run, Protocol.RequestKind.PartyAccept, id)
				end
		)
	end
	if shown == 0 then
		setRow(boardRowViews, boardList, 1, "No open parties right now.")
		shown = 1
	end
	hideRowsFrom(boardRowViews, shown + 1)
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
	tabs.buttons.daily.button.Visible = ClientState.isUnlocked("dailyGoals")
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
	local ask = { text = Text.get("partyLeaveAsk"), yes = Text.get("leave"), no = Text.get("stay"), yesVariant = "red" }
	confirm.show(ask, function()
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
	-- A small window card: the measured window body (prestige.png: grey rim, dark face), a tilted 🚩
	-- over its corner, green Join! and grey Not now.
	inviteCard = Widgets.frame(canvas, "Invite", UDim2.fromOffset(INVITE_CARD_W, INVITE_CARD_H))
	inviteCard.AnchorPoint = Vector2.new(0.5, 0)
	inviteCard.Position = UDim2.new(0.5, 0, 0, 90)
	ConfirmDialog.body(inviteCard)
	local icon = Widgets.icon(inviteCard, "Icon", Glyphs.ActionIcon.flag, 44, UDim2.fromOffset(56, 56))
	icon.root.Position = UDim2.fromOffset(-14, -18)
	icon.root.Rotation = UI.Arcade.window.iconTilt
	icon.root.ZIndex = 5
	icon.text.ZIndex = 5
	icon.image.ZIndex = 5
	inviteText = Widgets.label(inviteCard, "Text", "", 24, UDim2.new(1, -60, 0, 62), UDim2.fromOffset(46, 8), true)
	inviteText.ZIndex = 3
	local yes = ArcadeButton.new(inviteCard, {
		name = "Join",
		size = UDim2.new(0.5, -18, 0, 64),
		position = UDim2.new(0, 12, 1, -76),
		variant = "green",
		text = "Join!",
		textPx = 26,
	})
	local no = ArcadeButton.new(inviteCard, {
		name = "No",
		size = UDim2.new(0.5, -18, 0, 64),
		position = UDim2.new(0.5, 6, 1, -76),
		variant = "grey",
		text = "Not now",
		textPx = 22,
	})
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
		Widgets.label(fresh, "Flag", Glyphs.ActionIcon.flag, 30, UDim2.fromScale(1, 1), nil, true)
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
		title = Text.get("party"),
		displayOrder = 13,
		width = MENU_W,
		height = MENU_H,
		controller = controller,
		icon = "party",
	}, trove)
	confirm = ConfirmDialog.new(menu.canvas, trove)

	-- Party | Daily Goals tabs (Daily Goals lives in its own window; the tab hands over to it).
	tabs = Tabs.new(menu.body, {
		name = "Tabs",
		tabs = {
			{ id = "party", text = Text.get("party"), icon = Glyphs.ActionIcon.party },
			{ id = "daily", text = Text.get("dailyGoals"), icon = Glyphs.ActionIcon.daily },
		},
		selected = "party",
		size = UDim2.new(1, 0, 0, TAB_H),
	})
	trove:Add(tabs.onChanged(function(id: string)
		if id ~= "daily" then
			return
		end
		tabs.select("party")
		local Daily = controller("DailyController")
		if Daily and Daily.open then
			playSound("UIClick")
			menu.close()
			Daily.open()
		end
	end))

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
	local cardPad = Instance.new("UIPadding")
	cardPad.PaddingLeft, cardPad.PaddingTop = UDim.new(0, 6), UDim.new(0, 6)
	cardPad.Parent = cardRow
	for i = 1, Social.Party.MaxSize do
		memberView(i)
	end

	statusLabel = Widgets.label(scroll, "Status", "", 22, UDim2.new(1, -8, 0, 30), nil, false)
	statusLabel.LayoutOrder = 3
	statusLabel.TextColor3 = Theme.Arcade.GoldText

	local actions = Widgets.frame(scroll, "Actions", UDim2.new(1, -8, 0, BUTTON_H))
	actions.LayoutOrder = 4
	hlist(actions, GAP)
	local quarter = UDim2.new(0.25, -GAP, 1, 0)
	local fifth = UDim2.new(0.2, -GAP, 1, 0)
	makeBtn = ArcadeButton.new(actions, {
		name = "Make",
		size = UDim2.new(0.5, -GAP, 1, 0),
		variant = "yellow",
		text = "MAKE A PARTY",
		textPx = 24,
		icon = Glyphs.ActionIcon.party,
	})
	makeBtn.button.LayoutOrder = 1
	readyBtn = ArcadeButton.new(actions, { name = "Ready", size = quarter, variant = "green", text = "Ready?" })
	readyBtn.button.LayoutOrder = 2
	inviteFriendsBtn = ArcadeButton.new(
		actions,
		{ name = "InviteFriends", size = quarter, variant = "blue", text = "Invite friends", textPx = 20 }
	)
	inviteFriendsBtn.button.LayoutOrder = 3
	openBtn =
		ArcadeButton.new(actions, { name = "Open", size = fifth, variant = "green", text = "Open: on", textPx = 20 })
	openBtn.button.LayoutOrder = 4
	leaveBtn = ArcadeButton.new(actions, { name = "Leave", size = fifth, variant = "red", text = "Leave", textPx = 22 })
	leaveBtn.button.LayoutOrder = 5

	trove:Connect(makeBtn.button.Activated, function()
		playSound("UIClick")
		task.spawn(run, Protocol.RequestKind.PartyCreate, nil)
	end)
	trove:Connect(readyBtn.button.Activated, onReadyOrGo)
	trove:Connect(inviteFriendsBtn.button.Activated, function()
		playSound("UIClick")
		inviteFriends()
	end)
	trove:Connect(openBtn.button.Activated, function()
		playSound("UIClick")
		task.spawn(run, Protocol.RequestKind.SetPartyOpen, nil)
	end)
	trove:Connect(leaveBtn.button.Activated, onLeave)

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
