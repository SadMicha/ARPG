--!strict
-- Same-server parties of 1-4 (04 §7; docs/tech/ARCHITECTURE.md §5.17).
-- One sentence: players group up on their hub server (invite or the Party Board), the leader picks
-- a zone, everyone taps Ready (or a 10 s countdown runs out) and the whole party travels together.
--
--   PartyService.getParty(player)            PartyService.getMembers(player)  (solo: { player })
--   PartyService.getPartySize(player)        PartyService.isLeader(player)
--   PartyService.startZone(player, zoneId)   Request StartZone (solo: travel now; leader: countdown)
--   PartyService.adoptFromHandoff(handoff)   Run place: rebuild the party, everyone ready
--   PartyService.onPartyChanged(fn)
--   PartyService.startClimb(player, floor)   [v3] Request StartClimb (same Ready countdown)
--   extras (not in the contract): getScaling(player), getPartyById(id)
--
-- Requests PartyCreate/Invite/Accept/Leave/Kick/GetPartyBoard/SetPartyOpen, [v3] StartClimb and
-- Intent PartyReady are registered here.
--
-- [v3] Kill switches (LiveConfig): "party" stops NEW grouping (create, invite, join, Board) but
-- never breaks a party that already exists; "climb" refuses StartClimb and is checked again when
-- the countdown ends (TravelService.toClimb checks it too). A climb needs EVERY member to have
-- opened the crack (Queen Clatterclaw beaten); zones only need the leader to have the zone. Friend invites from outside the server are SocialService:PromptGameInvite
-- on the client; nothing reaches the server for those.
--
-- Hand-offs: TravelService builds the run hand-off from the member list we pass (leader first) and
-- the party id; ZoneService turns the party size into enemy Health/count and the combat level
-- (Logic/PartyScaling, CombatService.setCombatLevel). Coming back: the Run place keeps a short-lived
-- MemoryStore note per member ("PartyReturn"); a hub server regroups members that arrive with the
-- same party id, so the one-TeleportAsync group return lands as a party again (04 §7.1).

local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Social = require(Shared.Config.Social)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local Enemies = require(Shared.Config.Enemies)
local Progression = require(Shared.Config.Progression)
local UIConfig = require(Shared.Config.UI)
local PartyScaling = require(Shared.Logic.PartyScaling)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local PlaceKind = require(Shared.Util.PlaceKind)
local Trove = require(Shared.Util.Trove)

local PartyCfg = Social.Party
local SE = Protocol.StateEvent
local RK = Protocol.RequestKind

-- Not in Config (reported as contract gaps):
local TICK_SECONDS = 0.25 -- countdown / invite / board loop
local DEFAULT_OPEN = true -- new parties are listed on the Party Board until the leader hides them
local MAX_PENDING_INVITES = 6 -- per party, so one leader cannot spam the whole server
local MAX_PARTY_ID_LENGTH = 64
-- Run -> Hub regroup note (one key per member). The Places.MemoryStore table has no entry for it.
local RETURN_STORE = { name = "PartyReturn", ttlSeconds = 3 * 3600 }
local RETURN_GATHER_SECONDS = 120 -- a hub waits this long for a second member before giving up
local RETURN_MIN_MEMBERS = 2 -- a lone returner never gets a surprise party of one
local MEMORY_RETRIES = 3
-- [v3] Toast for a climb a member cannot join yet (no Config/UI string; reported).
local CLIMB_MEMBER_LOCKED = "%s needs to beat Queen Clatterclaw first!"

type Party = Types.Party
type Result = Types.RequestResult
type PendingReturn = { players: { Player }, leaderUserId: number, expiresAt: number }

local PartyService = {}

local registry: Types.Registry
local trove = Trove.new()
local parties: { [string]: Party } = {}
local partyOfUser: { [number]: string } = {}
local dirtyParties: { [string]: boolean } = {} -- stat changes: re-sent on the next tick
local changedListeners: { (Party) -> () } = {}
local pendingReturns: { [string]: PendingReturn } = {}
local boardDirty = false
local lastBoardPush = -math.huge
local returnMap: MemoryStoreSortedMap? = nil

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function present(player: Player?): boolean
	return player ~= nil and player.Parent == Players
end

local function err(key: string): Result
	return { ok = false, err = key }
end

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, SE.Toast, { key = key, text = text })
end

local function newPartyId(): string
	-- 32 hex chars: the dashes go so the id fits the gate's 32-char string limit (PartyAccept).
	local id = string.gsub(HttpService:GenerateGUID(false), "-", "")
	return id
end

local function isUnlocked(player: Player): boolean
	local Prog = svc("ProgressionService")
	return Prog ~= nil and Prog.isUnlocked(player, PartyCfg.UnlockId) == true
end

local function killed(feature: string): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled ~= nil and Live.isKilled(feature) == true
end

local function zoneDef(zoneId: any): any
	if type(zoneId) ~= "string" then
		return nil
	end
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

local function inHub(player: Player): boolean
	local Hub = svc("HubService")
	return Hub ~= nil and Hub.isInHub(player) == true
end

local function isTravelling(player: Player): boolean
	local Travel = svc("TravelService")
	return Travel ~= nil and Travel.isTravelling ~= nil and Travel.isTravelling(player) == true
end

local function getProfile(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

-- One rule with the Map (HubService.isZoneUnlocked); the save field alone if HubService is missing.
local function zoneUnlocked(player: Player, profile: Types.Profile, zoneId: string): boolean
	local Hub = svc("HubService")
	if Hub and Hub.isZoneUnlocked then
		return Hub.isZoneUnlocked(player, zoneId) == true
	end
	return profile.world.unlockedZones[zoneId] == true
end

local function climbUnlocked(player: Player): boolean
	local Hub = svc("HubService")
	if Hub and Hub.isClimbUnlocked then
		return Hub.isClimbUnlocked(player) == true
	end
	local profile = getProfile(player)
	local climb = profile and profile.climb
	return climb ~= nil and climb.unlocked == true
end

local function bestFloorOf(profile: Types.Profile): number
	local climb = profile.climb
	local best = if climb then climb.bestFloor else profile.world.highestFloor
	return if type(best) == "number" then best else 0
end

local function safeNumber(fn: any, player: Player, fallback: number): number
	if fn == nil then
		return fallback
	end
	local ok, value = pcall(fn, player)
	return if ok and type(value) == "number" then value else fallback
end

---------------------------------------------------------------------------------------------
-- Views

-- Online members, leader first (members[] keeps that order).
local function onlineMembers(party: Party): { Player }
	local out: { Player } = {}
	for _, userId in party.members do
		local p = Players:GetPlayerByUserId(userId)
		if present(p) then
			table.insert(out, p :: Player)
		end
	end
	return out
end

local function countdownLeft(party: Party): number?
	local endsAt = party.countdownEndsAt
	if endsAt == nil then
		return nil
	end
	return math.max(0, math.ceil(endsAt - os.clock()))
end

local function memberView(party: Party, member: Player, colorIndex: number): Types.PartyMemberView
	local profile = getProfile(member)
	local Prog = svc("ProgressionService")
	local Inventory = svc("InventoryService")
	return {
		userId = member.UserId,
		name = member.DisplayName,
		heroId = if profile then profile.activeHero else "",
		level = safeNumber(Prog and Prog.getLevel, member, 1),
		power = safeNumber(Inventory and Inventory.getPower, member, 0),
		-- The leader picked the zone, so they count as Ready.
		ready = party.ready[member.UserId] == true or party.leaderUserId == member.UserId,
		colorIndex = colorIndex,
	}
end

-- Per viewer: you are 0 (cyan), allies get 1..3 in join order, so 3 ally colors always suffice.
local function viewFor(party: Party, viewer: Player?): Types.PartyView
	local members: { Types.PartyMemberView } = {}
	local nextColor = 1
	for _, member in onlineMembers(party) do
		local color = 0
		if member ~= viewer then
			color = nextColor
			nextColor += 1
		end
		table.insert(members, memberView(party, member, color))
	end
	return {
		id = party.id,
		leaderUserId = party.leaderUserId,
		members = members,
		open = party.open,
		zoneId = party.zoneId,
		floor = party.floor,
		countdown = countdownLeft(party),
	}
end

local function setAttributes(player: Player, party: Party?)
	-- Replicated to everyone: hub nameplates can show the leader flag (Social.Party.LeaderIcon)
	-- for players outside the viewer's own party too.
	player:SetAttribute(Protocol.PlayerAttr.PartyId, if party then party.id else nil)
	player:SetAttribute(Protocol.PlayerAttr.PartyLeader, if party then party.leaderUserId == player.UserId else nil)
end

local function fireChanged(party: Party)
	for _, fn in table.clone(changedListeners) do
		local ok, e = pcall(fn :: any, party)
		if not ok then
			warn("[PartyService] onPartyChanged listener error:", e)
		end
	end
end

local function broadcast(party: Party)
	dirtyParties[party.id] = nil
	for _, member in onlineMembers(party) do
		setAttributes(member, party)
		StateEvents.send(member, SE.PartyState, { party = viewFor(party, member) })
	end
	boardDirty = true
	fireChanged(party)
end

local function sendNoParty(player: Player, reason: string)
	setAttributes(player, nil)
	StateEvents.send(player, SE.PartyState, { party = nil, reason = reason })
end

---------------------------------------------------------------------------------------------
-- Run -> Hub regroup notes (MemoryStore, Run and Hub places only; never in Studio/Dev)

local function getReturnMap(): MemoryStoreSortedMap?
	if returnMap == nil then
		local ok, map = pcall(function()
			return MemoryStoreService:GetSortedMap(RETURN_STORE.name)
		end)
		if ok then
			returnMap = map
		end
	end
	return returnMap
end

local function withRetries(what: string, fn: () -> any): (boolean, any)
	for attempt = 1, MEMORY_RETRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(string.format("[PartyService] %s attempt %d failed: %s", what, attempt, tostring(result)))
		if attempt < MEMORY_RETRIES then
			task.wait(0.5 * attempt)
		end
	end
	return false, nil
end

local function returnKey(userId: number): string
	return "u" .. tostring(userId)
end

-- Run place: every member's note says which party to rejoin in the hub. Async, best effort: a
-- failed write only means the party regroups by hand.
local function writeReturnNotes(party: Party)
	if PlaceKind.get() ~= "Run" or not PlaceKind.canTeleport("Hub") then
		return
	end
	local note = {
		partyId = party.id,
		leaderUserId = party.leaderUserId,
		members = table.clone(party.members),
		at = os.time(),
	}
	task.spawn(function()
		local map = getReturnMap()
		if map == nil then
			return
		end
		for _, userId in note.members do
			withRetries("return note write", function()
				map:SetAsync(returnKey(userId), note, RETURN_STORE.ttlSeconds)
				return true
			end)
		end
	end)
end

local function readReturnNote(player: Player): { partyId: string, leaderUserId: number }?
	local map = getReturnMap()
	if map == nil then
		return nil
	end
	local key = returnKey(player.UserId)
	local ok, raw = withRetries("return note read", function()
		return map:GetAsync(key)
	end)
	if not ok or type(raw) ~= "table" then
		return nil
	end
	-- Consumed once: the next hub visit must not regroup an old party.
	withRetries("return note remove", function()
		map:RemoveAsync(key)
		return true
	end)
	local partyId = raw.partyId
	if type(partyId) ~= "string" or #partyId == 0 or #partyId > MAX_PARTY_ID_LENGTH then
		return nil
	end
	if type(raw.at) ~= "number" or os.time() - raw.at > RETURN_STORE.ttlSeconds then
		return nil
	end
	if type(raw.members) ~= "table" or not table.find(raw.members, player.UserId) then
		return nil
	end
	local leader = if type(raw.leaderUserId) == "number" then raw.leaderUserId else player.UserId
	return { partyId = partyId, leaderUserId = leader }
end

---------------------------------------------------------------------------------------------
-- Membership

local function getPartyOf(player: Player): Party?
	local id = partyOfUser[player.UserId]
	return if id then parties[id] else nil
end

local function newParty(id: string, leader: Player): Party
	local party: Party = {
		id = id,
		leaderUserId = leader.UserId,
		members = { leader.UserId },
		ready = {},
		open = DEFAULT_OPEN,
		zoneId = nil,
		countdownEndsAt = nil,
		floor = nil,
		invites = {},
		createdAt = os.clock(),
	}
	parties[id] = party
	partyOfUser[leader.UserId] = id
	return party
end

-- `floor` = the Prism Climb Floor the countdown is for (nil = a zone, or a cancel).
local function sendCountdown(players: { Player }, seconds: number, floor: number?)
	for _, p in players do
		StateEvents.send(p, SE.Countdown, { seconds = seconds, reason = "party", floor = floor })
	end
end

local function cancelCountdown(party: Party)
	if party.countdownEndsAt == nil then
		return
	end
	party.countdownEndsAt = nil
	party.zoneId = nil
	party.floor = nil
	sendCountdown(onlineMembers(party), 0)
end

local function setLeader(party: Party, userId: number)
	local i = table.find(party.members, userId)
	if i == nil or party.leaderUserId == userId then
		return
	end
	table.remove(party.members, i)
	table.insert(party.members, 1, userId)
	party.leaderUserId = userId
	-- A new leader picks their own zone; the old countdown was not theirs to start.
	cancelCountdown(party)
end

local function addMember(party: Party, player: Player): boolean
	if table.find(party.members, player.UserId) then
		return true
	end
	if #party.members >= PartyCfg.MaxSize then
		return false
	end
	table.insert(party.members, player.UserId)
	party.ready[player.UserId] = false
	party.invites[player.UserId] = nil
	partyOfUser[player.UserId] = party.id
	local left = countdownLeft(party)
	if left and left > 0 then
		sendCountdown({ player }, left, party.floor)
	end
	return true
end

-- Removes a member; hands the lead to the next member, deletes the party when it empties.
local function removeMember(party: Party, userId: number)
	local i = table.find(party.members, userId)
	if i == nil then
		return
	end
	table.remove(party.members, i)
	party.ready[userId] = nil
	if partyOfUser[userId] == party.id then
		partyOfUser[userId] = nil
	end
	if #party.members == 0 then
		parties[party.id] = nil
		dirtyParties[party.id] = nil
		boardDirty = true
		fireChanged(party)
		return
	end
	if party.leaderUserId == userId then
		party.leaderUserId = party.members[1]
		party.ready[party.leaderUserId] = nil
		cancelCountdown(party)
	end
	broadcast(party)
	writeReturnNotes(party)
end

local function leaveCurrent(player: Player, reason: string)
	local party = getPartyOf(player)
	if party then
		removeMember(party, player.UserId)
		if present(player) then
			sendNoParty(player, reason)
		end
	end
end

local function pruneInvites(party: Party, now: number)
	for userId, expiresAt in party.invites do
		if expiresAt <= now or not present(Players:GetPlayerByUserId(userId)) then
			party.invites[userId] = nil
		end
	end
end

local function pendingInviteCount(party: Party): number
	local n = 0
	for _ in party.invites do
		n += 1
	end
	return n
end

---------------------------------------------------------------------------------------------
-- Ready, countdown and travel

-- Who actually goes: online members waiting in the hub, leader first.
local function travellers(party: Party): { Player }
	local out: { Player } = {}
	for _, member in onlineMembers(party) do
		if inHub(member) and not isTravelling(member) then
			table.insert(out, member)
		end
	end
	return out
end

local function allReady(party: Party): boolean
	for _, member in travellers(party) do
		if member.UserId ~= party.leaderUserId and party.ready[member.UserId] ~= true then
			return false
		end
	end
	return true
end

-- A climb takes only members who opened the crack; anyone else stays in the hub with a toast
-- (they could only have joined after the leader's checks, mid-countdown).
local function climbGroup(group: { Player }): { Player }
	local out: { Player } = {}
	for _, p in group do
		if climbUnlocked(p) then
			table.insert(out, p)
		else
			sendCountdown({ p }, 0)
			toast(p, "locked", string.format(CLIMB_MEMBER_LOCKED, p.DisplayName))
		end
	end
	return out
end

local function go(party: Party)
	local zoneId = party.zoneId
	local floor = party.floor
	party.countdownEndsAt = nil
	party.zoneId = nil
	party.floor = nil
	table.clear(party.ready)
	local group = travellers(party)
	local leader = Players:GetPlayerByUserId(party.leaderUserId)
	if zoneId == nil or leader == nil or group[1] ~= leader then
		-- The leader is not in the hub any more: nobody leaves without them.
		sendCountdown(onlineMembers(party), 0)
		broadcast(party)
		return
	end
	local Travel = svc("TravelService")
	local ok, why = false, "unavailable"
	if zoneId == Climb.ZoneId then
		group = climbGroup(group)
		if killed("climb") then
			ok, why = false, "featureOff"
		elseif floor == nil or group[1] ~= leader then
			ok, why = false, "floorLocked"
		elseif Travel and Travel.toClimb then
			ok, why = Travel.toClimb(group, floor, party.id)
		end
	elseif Travel then
		ok, why = Travel.toRun(group, zoneId, party.id)
	end
	if not ok then
		sendCountdown(group, 0)
		local key = why or "unavailable"
		for _, p in group do
			toast(p, key, (UIConfig.Errors :: any)[key] or UIConfig.Toasts.teleportFail)
		end
	end
	broadcast(party)
end

local function tryGo(party: Party)
	if party.countdownEndsAt ~= nil and party.zoneId ~= nil and allReady(party) then
		go(party)
	end
end

local function startCountdown(party: Party, zoneId: string, floor: number?)
	party.zoneId = zoneId
	party.floor = floor -- nil clears it (a zone countdown)
	party.countdownEndsAt = os.clock() + PartyCfg.ReadyCountdownSeconds
	sendCountdown(onlineMembers(party), PartyCfg.ReadyCountdownSeconds, floor)
	broadcast(party)
	tryGo(party)
end

---------------------------------------------------------------------------------------------
-- Party Board

local function boardRows(viewer: Player?): { Types.PartySummary }
	local list: { Party } = {}
	local own = if viewer then partyOfUser[viewer.UserId] else nil
	for id, party in parties do
		if party.open and id ~= own and #party.members < PartyCfg.MaxSize then
			table.insert(list, party)
		end
	end
	table.sort(list, function(a: Party, b: Party): boolean
		return a.createdAt > b.createdAt -- newest first: fresh parties are the ones still looking
	end)
	local Inventory = svc("InventoryService")
	local rows: { Types.PartySummary } = {}
	for i = 1, math.min(#list, PartyCfg.BoardRows) do
		local party = list[i]
		local leader = Players:GetPlayerByUserId(party.leaderUserId)
		if leader then
			table.insert(rows, {
				id = party.id,
				leaderName = leader.DisplayName,
				zoneId = party.zoneId,
				size = #party.members,
				power = safeNumber(Inventory and Inventory.getPower, leader, 0),
			})
		end
	end
	return rows
end

local function pushBoard()
	boardDirty = false
	lastBoardPush = os.clock()
	if not PlaceKind.hosts("hub") then
		return
	end
	local Hub = svc("HubService")
	if Hub == nil then
		return
	end
	for _, p in Players:GetPlayers() do
		if Hub.isAtStation(p, Protocol.StationId.Board) then
			StateEvents.send(p, SE.PartyBoard, { parties = boardRows(p) })
		end
	end
end

---------------------------------------------------------------------------------------------
-- Hub arrival from a run: regroup members carrying the same party id

local function regroup(player: Player, note: { partyId: string, leaderUserId: number })
	if not present(player) or getPartyOf(player) ~= nil then
		return
	end
	local party = parties[note.partyId]
	if party then
		if addMember(party, player) then
			if player.UserId == note.leaderUserId then
				setLeader(party, player.UserId)
			end
			broadcast(party)
		end
		return
	end
	local pending = pendingReturns[note.partyId]
	if pending == nil then
		pending = { players = {}, leaderUserId = note.leaderUserId, expiresAt = os.clock() + RETURN_GATHER_SECONDS }
		pendingReturns[note.partyId] = pending
	end
	if not table.find(pending.players, player) then
		table.insert(pending.players, player)
	end
	local here: { Player } = {}
	for _, p in pending.players do
		if present(p) and getPartyOf(p) == nil then
			table.insert(here, p)
		end
	end
	if #here < RETURN_MIN_MEMBERS then
		return
	end
	pendingReturns[note.partyId] = nil
	local leader = here[1]
	for _, p in here do
		if p.UserId == pending.leaderUserId then
			leader = p
		end
	end
	local formed = newParty(note.partyId, leader)
	for _, p in here do
		addMember(formed, p)
	end
	broadcast(formed)
end

local function onHubProfileLoaded(player: Player)
	if PlaceKind.get() ~= "Hub" then
		return
	end
	task.spawn(function()
		local note = readReturnNote(player)
		if note then
			regroup(player, note)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Request / Intent handlers

local function hubGate(player: Player): Result?
	if killed("party") then
		return err("featureOff")
	end
	if not inHub(player) then
		return err("notInHub")
	end
	if not isUnlocked(player) then
		return err("locked")
	end
	return nil
end

local function onCreate(player: Player, _arg: any): Result
	local existing = getPartyOf(player)
	if existing then
		return { ok = true, data = viewFor(existing, player) }
	end
	local blocked = hubGate(player)
	if blocked then
		return blocked
	end
	local party = newParty(newPartyId(), player)
	broadcast(party)
	return { ok = true, data = viewFor(party, player) }
end

local function onInvite(player: Player, userId: any): Result
	local blocked = hubGate(player)
	if blocked then
		return blocked
	end
	if type(userId) ~= "number" then
		return err("badArgs")
	end
	local target = Players:GetPlayerByUserId(userId)
	if target == nil or target == player or not present(target) then
		return err("unavailable")
	end
	if partyOfUser[target.UserId] ~= nil or not inHub(target) then
		return err("busy")
	end
	local p: Party
	local existing = getPartyOf(player)
	if existing then
		p = existing
	else
		-- One tap: inviting while solo creates the party.
		p = newParty(newPartyId(), player)
		broadcast(p)
	end
	if #p.members >= PartyCfg.MaxSize then
		return err("partyFull")
	end
	local now = os.clock()
	pruneInvites(p, now)
	if p.invites[target.UserId] == nil and pendingInviteCount(p) >= MAX_PENDING_INVITES then
		return err("busy")
	end
	p.invites[target.UserId] = now + PartyCfg.InviteSeconds
	StateEvents.send(target, SE.PartyInvite, {
		partyId = p.id,
		fromUserId = player.UserId,
		fromName = player.DisplayName,
		expiresIn = PartyCfg.InviteSeconds,
	})
	return { ok = true, data = viewFor(p, player) }
end

local function onAccept(player: Player, partyId: any): Result
	if type(partyId) ~= "string" then
		return err("badArgs")
	end
	local party = parties[partyId]
	if party == nil then
		return err("unavailable")
	end
	if table.find(party.members, player.UserId) then
		return { ok = true, data = viewFor(party, player) }
	end
	if not inHub(player) then
		return err("notInHub")
	end
	if killed("party") then
		return err("featureOff")
	end
	local expiresAt = party.invites[player.UserId]
	local invited = expiresAt ~= nil and expiresAt > os.clock()
	if not invited then
		-- Board joins need the Party unlock; an explicit invite is enough on its own.
		if not party.open then
			return err("unavailable")
		end
		if not isUnlocked(player) then
			return err("locked")
		end
	end
	if #party.members >= PartyCfg.MaxSize then
		return err("partyFull")
	end
	if isTravelling(player) then
		return err("busy")
	end
	leaveCurrent(player, "left")
	-- leaveCurrent may have emptied and deleted a party, never this one (player was not in it).
	if not addMember(party, player) then
		return err("partyFull")
	end
	broadcast(party)
	return { ok = true, data = viewFor(party, player) }
end

local function onLeave(player: Player, _arg: any): Result
	leaveCurrent(player, "left")
	return { ok = true }
end

local function onKick(player: Player, userId: any): Result
	local party = getPartyOf(player)
	if party == nil then
		return err("unavailable")
	end
	if party.leaderUserId ~= player.UserId then
		return err("notLeader")
	end
	if type(userId) ~= "number" or userId == player.UserId or not table.find(party.members, userId) then
		return err("badArgs")
	end
	removeMember(party, userId)
	local kicked = Players:GetPlayerByUserId(userId)
	if kicked and present(kicked) then
		sendNoParty(kicked, "kicked")
		toast(kicked, "partyKicked", UIConfig.Toasts.partyKicked)
	end
	return { ok = true, data = viewFor(party, player) }
end

local function onBoard(player: Player, _arg: any): Result
	if killed("party") then
		return err("featureOff")
	end
	return { ok = true, data = boardRows(player) }
end

local function onSetOpen(player: Player, _arg: any): Result
	local party = getPartyOf(player)
	if party == nil then
		return err("unavailable")
	end
	if party.leaderUserId ~= player.UserId then
		return err("notLeader")
	end
	party.open = not party.open
	broadcast(party)
	return { ok = true, data = viewFor(party, player) }
end

local function onReady(player: Player, arg: any)
	if type(arg) ~= "boolean" then
		return
	end
	local party = getPartyOf(player)
	if party == nil or party.ready[player.UserId] == arg then
		return
	end
	party.ready[player.UserId] = arg
	broadcast(party)
	tryGo(party)
end

local function onStartZone(player: Player, zoneId: any): Result
	if type(zoneId) ~= "string" then
		return err("badArgs")
	end
	local ok, why = PartyService.startZone(player, zoneId)
	return if ok then { ok = true } else err(why or "unavailable")
end

local function onStartClimb(player: Player, floor: any): Result
	if type(floor) ~= "number" then
		return err("badArgs")
	end
	local ok, why = PartyService.startClimb(player, floor)
	return if ok then { ok = true } else err(why or "unavailable")
end

---------------------------------------------------------------------------------------------
-- Loop: countdowns, invite expiry, stat refresh, Board pushes

local function tick()
	local now = os.clock()
	for _, party in parties do
		local endsAt = party.countdownEndsAt
		if endsAt and now >= endsAt then
			go(party)
		end
	end
	for id in dirtyParties do
		local party = parties[id]
		if party then
			broadcast(party)
		end
	end
	table.clear(dirtyParties)
	for id, pending in pendingReturns do
		if now >= pending.expiresAt then
			pendingReturns[id] = nil
		end
	end
	if boardDirty and now - lastBoardPush >= PartyCfg.BoardPushSeconds and not killed("party") then
		pushBoard()
	end
end

-- A member's level, Power or hero changed: their portrait goes stale, re-send on the next tick.
local function markStale(player: Player)
	local id = partyOfUser[player.UserId]
	if id then
		dirtyParties[id] = true
	end
end

local function onPlayerRemoving(player: Player)
	local party = getPartyOf(player)
	if party then
		removeMember(party, player.UserId)
	end
	for _, p in parties do
		p.invites[player.UserId] = nil
	end
	for _, pending in pendingReturns do
		local i = table.find(pending.players, player)
		if i then
			table.remove(pending.players, i)
		end
	end
end

-- Run place: a member who arrived after the party was adopted joins it (same hand-off party).
local function onArrived(player: Player, area: string)
	if area ~= "run" or getPartyOf(player) ~= nil then
		return
	end
	local Travel = svc("TravelService")
	local handoff = Travel and Travel.getHandoff and Travel.getHandoff(player)
	if handoff == nil or handoff.partyId == "" then
		return
	end
	local party = parties[handoff.partyId]
	if party and addMember(party, player) then
		broadcast(party)
		writeReturnNotes(party)
	end
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function PartyService.Init(reg: Types.Registry)
	registry = reg
end

function PartyService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onRequest(RK.StartZone, onStartZone)
		AntiCheat.onRequest(RK.StartClimb, onStartClimb)
		AntiCheat.onRequest(RK.PartyCreate, onCreate)
		AntiCheat.onRequest(RK.PartyInvite, onInvite)
		AntiCheat.onRequest(RK.PartyAccept, onAccept)
		AntiCheat.onRequest(RK.PartyLeave, onLeave)
		AntiCheat.onRequest(RK.PartyKick, onKick)
		AntiCheat.onRequest(RK.GetPartyBoard, onBoard)
		AntiCheat.onRequest(RK.SetPartyOpen, onSetOpen)
		AntiCheat.onIntent(Protocol.IntentAction.PartyReady, onReady)
	else
		warn("[PartyService] AntiCheatService missing: party requests not registered")
	end

	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		trove:Add(Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			onHubProfileLoaded(player)
		end))
	end

	local Travel = svc("TravelService")
	if Travel and Travel.onArrived then
		trove:Add(Travel.onArrived(onArrived))
	end

	local Prog = svc("ProgressionService")
	if Prog then
		if Prog.onLevelUp then
			trove:Add(Prog.onLevelUp(function(player: Player)
				markStale(player)
			end))
		end
		if Prog.onHeroSwitched then
			trove:Add(Prog.onHeroSwitched(function(player: Player)
				markStale(player)
			end))
		end
	end
	local Inventory = svc("InventoryService")
	if Inventory and Inventory.onStatsChanged then
		trove:Add(Inventory.onStatsChanged(markStale))
	end

	trove:Connect(Players.PlayerRemoving, onPlayerRemoving)

	local acc = 0
	trove:Connect(RunService.Heartbeat, function(dt: number)
		acc += dt
		if acc < TICK_SECONDS then
			return
		end
		acc = 0
		local ok, e = pcall(tick :: any)
		if not ok then
			warn("[PartyService] tick error:", e)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function PartyService.getParty(player: Player): Types.Party?
	return getPartyOf(player)
end

function PartyService.getPartyById(id: string): Types.Party?
	return parties[id]
end

function PartyService.getMembers(player: Player): { Player }
	local party = getPartyOf(player)
	if party == nil then
		return { player }
	end
	local members = onlineMembers(party)
	if #members == 0 then
		return { player }
	end
	return members
end

function PartyService.getPartySize(player: Player): number
	return #PartyService.getMembers(player)
end

function PartyService.isLeader(player: Player): boolean
	local party = getPartyOf(player)
	return party ~= nil and party.leaderUserId == player.UserId
end

-- Party scaling for the current group (04 §7.3): in a run the run's player count, else the party.
function PartyService.getScaling(player: Player): {
	size: number,
	enemyHealthMult: number,
	bossHealthMult: number,
	xpMult: number,
}
	local n = PartyService.getPartySize(player)
	local Zone = svc("ZoneService")
	if Zone and Zone.getRun and Zone.getRun(player) ~= nil then
		n = safeNumber(Zone.getPartySize, player, n)
	end
	return {
		size = n,
		enemyHealthMult = PartyScaling.healthMult(n, Enemies.PartyHpPerExtra),
		bossHealthMult = PartyScaling.healthMult(n, Enemies.BossPartyHpPerExtra),
		xpMult = PartyScaling.xpMult(n, Progression.PartyXpPerMember, Progression.PartyXpMax),
	}
end

function PartyService.startZone(player: Player, zoneId: string): (boolean, string?)
	if zoneDef(zoneId) == nil then
		return false, "zoneLocked"
	end
	local profile = getProfile(player)
	if profile == nil then
		return false, "unavailable"
	end
	if not inHub(player) then
		return false, "notInHub"
	end
	if isTravelling(player) then
		return false, "busy"
	end
	local party = getPartyOf(player)
	if party ~= nil and party.leaderUserId ~= player.UserId then
		return false, "notLeader"
	end
	-- Only the one who picks needs the zone; members ride along (04 §3.4 raises their level).
	if not zoneUnlocked(player, profile, zoneId) then
		return false, "zoneLocked"
	end
	if party == nil then
		local Travel = svc("TravelService")
		if Travel == nil then
			return false, "unavailable"
		end
		return Travel.toRun({ player }, zoneId, nil)
	end
	startCountdown(party, zoneId)
	return true, nil
end

-- [v3] Request StartClimb (04 §8): solo travels now; a party leader starts the same Ready
-- countdown as a zone. Every member waiting in the hub must have opened the crack.
function PartyService.startClimb(player: Player, floor: number): (boolean, string?)
	if killed("climb") then
		return false, "featureOff"
	end
	local profile = getProfile(player)
	if profile == nil then
		return false, "unavailable"
	end
	if not inHub(player) then
		return false, "notInHub"
	end
	if isTravelling(player) then
		return false, "busy"
	end
	local party = getPartyOf(player)
	if party ~= nil and party.leaderUserId ~= player.UserId then
		return false, "notLeader"
	end
	if not climbUnlocked(player) then
		return false, "locked"
	end
	if not ClimbScaling.isValidFloor(floor, bestFloorOf(profile), Climb.MinFloor, Climb.MaxFloor) then
		return false, "floorLocked"
	end
	if party == nil then
		local Travel = svc("TravelService")
		if Travel == nil or Travel.toClimb == nil then
			return false, "unavailable"
		end
		return Travel.toClimb({ player }, floor, nil)
	end
	for _, member in travellers(party) do
		if not climbUnlocked(member) then
			toast(player, "locked", string.format(CLIMB_MEMBER_LOCKED, member.DisplayName))
			return false, "locked"
		end
	end
	startCountdown(party, Climb.ZoneId, floor)
	return true, nil
end

function PartyService.adoptFromHandoff(handoff: Types.PartyHandoff)
	if type(handoff) ~= "table" or type(handoff.partyId) ~= "string" then
		return
	end
	local partyId = handoff.partyId
	if #partyId == 0 or #partyId > MAX_PARTY_ID_LENGTH then
		return -- a solo trip: nothing to rebuild
	end
	local here: { Player } = {}
	for _, userId in handoff.members do
		local p = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
		if p and present(p) and not table.find(here, p) and #here < PartyCfg.MaxSize then
			table.insert(here, p)
		end
	end
	if #here == 0 then
		return
	end
	for _, p in here do
		local old = getPartyOf(p)
		if old and old.id ~= partyId then
			removeMember(old, p.UserId)
		end
	end
	local leader = here[1]
	for _, p in here do
		if p.UserId == handoff.leaderUserId then
			leader = p
		end
	end
	local party = parties[partyId] or newParty(partyId, leader)
	for _, p in here do
		addMember(party, p)
		party.ready[p.UserId] = true -- they already chose to come
	end
	setLeader(party, leader.UserId)
	party.zoneId = nil
	party.countdownEndsAt = nil
	party.floor = nil
	party.open = false -- a run is private; joining a run in progress is not a thing (04 §7.1)
	broadcast(party)
	writeReturnNotes(party)
end

function PartyService.onPartyChanged(fn: (party: Types.Party) -> ()): () -> ()
	table.insert(changedListeners, fn)
	return function()
		local i = table.find(changedListeners, fn)
		if i then
			table.remove(changedListeners, i)
		end
	end
end

return PartyService
