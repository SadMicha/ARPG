--!strict
-- Client-only read-only mirror of the player's profile and hero stats, kept up to date from
-- StateEvents. One copy for every controller, so HUD, Bag, Input and Tutorial never disagree.
-- Starts itself on first use: fetches the profile with Request GetProfile, then applies deltas.
--
--   ClientState.get()                 -> ClientProfile? (nil until loaded)
--   ClientState.waitForProfile(10)    -> ClientProfile? (yields)
--   ClientState.hero()                -> HeroSave? of the active hero
--   ClientState.stats                 -> { level, xp, xpToNext, power, maxHealth, hp, moveSpeed }
--   ClientState.isUnlocked("skill1")  -> boolean (from level + Config/Progression.UnlockLadder)
--   ClientState.room()                -> current room id from StateEvent Room ("" until the first one)
--   ClientState.inHub()               -> boolean: combat off (room "hub")
--   ClientState.setSetting(key, value)   applies a setting locally at once and sends Intent SetSetting
--   ClientState.onChanged(fn)         -> disconnect fn; fn(what) with what in
--                                         "profile" | "stats" | "health" | "gold" | "bag" | "gear" | "level"
--                                         | "tutorial" | "settings" | "room"
--                                         Alpha: "stash" | "sparks" | "hero" | "daily" | "party" | "world" | "zone"
-- Alpha accessors:
--   ClientState.placeKind()           -> "Dev" | "Prologue" | "Hub" | "Run" (Util/PlaceKind)
--   ClientState.sparkOffer()          -> { string } Spark slots waiting for a pick (StateEvent SparkOffer)
--   ClientState.party()               -> Types.PartyView? (StateEvent PartyState)
--   ClientState.isLeader()            -> boolean
--   ClientState.daily()               -> Types.DailySave? ; ClientState.dailyBonusReady() -> number
--   ClientState.zone()                -> { zoneId, name, level }? while in a zone run (ZoneStart/ZoneEnd)
--   ClientState.badLuck()             -> (meter, pityAt)
--   ClientState.firstOpenDone(id)     -> boolean (tutorial.firstOpens[id])
-- The server owns the truth: never edit the returned tables.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = script.Parent.Parent
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Types = require(Shared.Types)
local Progression = require(Shared.Config.Progression)
local Unlocks = require(Shared.Logic.Unlocks)
local Loot = require(Shared.Config.Loot)
local PlaceKind = require(Shared.Util.PlaceKind)

type ClientProfile = Types.ClientProfile
type HeroSave = Types.HeroSave
type Item = Types.Item

local ClientState = {}

ClientState.stats = {
	level = 1,
	xp = 0,
	xpToNext = 160,
	power = 0,
	maxHealth = 1,
	hp = 1,
	moveSpeed = 18,
}

local profile: ClientProfile? = nil
local currentRoom = ""
local sparkOffer: { string } = {}
local currentParty: Types.PartyView? = nil
local dailyBonusReady = 0
local currentZone: { zoneId: string, name: string, level: number }? = nil
local badLuckPityAt = Loot.BadLuckPityAt
local listeners: { (string) -> () } = {}
local started = false
local loadedEvent = Instance.new("BindableEvent")

local function emit(what: string)
	for _, fn in table.clone(listeners) do
		xpcall(fn, function(err: unknown)
			warn("[ClientState] listener error:", err)
		end, what)
	end
end

local function activeHero(): HeroSave?
	if profile == nil then
		return nil
	end
	return profile.heroes[profile.activeHero]
end

local function removeFromList(list: { Item }, itemId: number): boolean
	for i, item in list do
		if item.id == itemId then
			table.remove(list, i)
			return true
		end
	end
	return false
end

-- Bag, Stash, then the gear of every hero (the Forge can upgrade any of them).
local function findItem(itemId: number): Item?
	local p = profile
	if p == nil then
		return nil
	end
	for _, item in p.bag do
		if item.id == itemId then
			return item
		end
	end
	for _, item in p.stash do
		if item.id == itemId then
			return item
		end
	end
	for _, hero in p.heroes do
		for _, item in hero.gear do
			if item.id == itemId then
				return item
			end
		end
	end
	return nil
end

local function setTutorialFlag(key: string)
	local p = profile
	if p == nil or (p.tutorial :: any)[key] == true then
		return
	end
	(p.tutorial :: any)[key] = true
	emit("tutorial")
	emit("profile")
end

local function setProfile(p: ClientProfile)
	profile = p
	local hero = activeHero()
	if hero then
		ClientState.stats.level = hero.level
		ClientState.stats.xp = hero.xp
	end
	emit("profile")
	loadedEvent:Fire()
end

local function start()
	if started then
		return
	end
	started = true
	assert(RunService:IsClient(), "ClientState is client-only")
	local E = Protocol.StateEvent

	StateEvents.on(E.Profile, function(ev)
		setProfile(ev.profile)
	end)
	StateEvents.on(E.HeroStats, function(ev)
		local s = ClientState.stats
		s.level, s.xp, s.xpToNext = ev.level, ev.xp, ev.xpToNext
		s.power, s.maxHealth, s.moveSpeed = ev.power, ev.maxHealth, ev.moveSpeed
		local hero = activeHero()
		if hero then
			hero.level, hero.xp = ev.level, ev.xp
		end
		emit("stats")
	end)
	StateEvents.on(E.LevelUp, function(ev)
		ClientState.stats.level = ev.level
		local hero = activeHero()
		if hero then
			hero.level = ev.level
		end
		emit("level")
	end)
	StateEvents.on(E.Health, function(ev)
		ClientState.stats.hp, ClientState.stats.maxHealth = ev.hp, ev.maxHp
		emit("health")
	end)
	StateEvents.on(E.Gold, function(ev)
		if profile then
			profile.gold = ev.gold
		end
		emit("gold")
	end)
	StateEvents.on(E.BagAdded, function(ev)
		if profile then
			removeFromList(profile.bag, ev.item.id) -- idempotent if the server repeats it
			table.insert(profile.bag, ev.item)
		end
		emit("bag")
	end)
	StateEvents.on(E.BagRemoved, function(ev)
		if profile then
			removeFromList(profile.bag, ev.itemId)
		end
		emit("bag")
	end)
	StateEvents.on(E.Equipped, function(ev)
		local hero = activeHero()
		if hero then
			hero.gear[ev.slot] = ev.item
		end
		emit("gear")
		-- The server sets tutorial.equipTaught on every equip (InventoryService.equip).
		setTutorialFlag("equipTaught")
	end)
	-- Tutorial flags the server flips after login; the full Profile is only sent at load.
	StateEvents.on(E.TutorialBeatDone, function(ev)
		if ev.beat == Protocol.TutorialBeat.PickHero then
			setTutorialFlag("heroPicked")
		end
	end)
	StateEvents.on(E.Teleport, function(ev)
		if ev.target == "hub" then
			setTutorialFlag("prologueDone")
		end
	end)
	StateEvents.on(E.Room, function(ev)
		if type(ev.roomId) == "string" and ev.roomId ~= currentRoom then
			currentRoom = ev.roomId
			emit("room")
		end
	end)
	StateEvents.on(E.ItemLocked, function(ev)
		local item = findItem(ev.itemId)
		if item then
			item.lk = if ev.locked then true else nil
		end
		emit("bag")
	end)

	-- Alpha ----------------------------------------------------------------------------------
	StateEvents.on(E.StashAdded, function(ev)
		if profile then
			removeFromList(profile.stash, ev.item.id)
			table.insert(profile.stash, ev.item)
		end
		emit("stash")
	end)
	StateEvents.on(E.StashRemoved, function(ev)
		if profile then
			removeFromList(profile.stash, ev.itemId)
		end
		emit("stash")
	end)
	StateEvents.on(E.ItemUpgraded, function(ev)
		local item = findItem(ev.item.id)
		if item then
			item.il, item.s = ev.item.il, ev.item.s
		end
		emit("bag")
		emit("stash")
		emit("gear")
	end)
	StateEvents.on(E.SparksChanged, function(ev)
		local hero = profile and profile.heroes[ev.heroId]
		if hero then
			hero.sparks = ev.sparks
		end
		emit("sparks")
	end)
	StateEvents.on(E.SparkOffer, function(ev)
		sparkOffer = if type(ev.slots) == "table" then ev.slots else {}
		emit("sparks")
	end)
	StateEvents.on(E.HeroSwitched, function(ev)
		local p = profile
		if p then
			p.heroes[ev.heroId] = ev.hero
			p.activeHero = ev.heroId
			ClientState.stats.level, ClientState.stats.xp = ev.hero.level, ev.hero.xp
		end
		emit("hero")
		emit("gear")
		emit("profile")
	end)
	StateEvents.on(E.TutorialFlag, function(ev)
		local p = profile
		if p == nil then
			return
		end
		if ev.key == "firstOpens" and type(ev.sub) == "string" then
			p.tutorial.firstOpens[ev.sub] = ev.value == true
		else
			(p.tutorial :: any)[ev.key] = ev.value
		end
		emit("tutorial")
	end)
	StateEvents.on(E.DailyGoals, function(ev)
		local p = profile
		if p then
			p.daily.day = ev.day
			p.daily.goals = ev.goals
		end
		dailyBonusReady = tonumber(ev.bonusReady) or 0
		emit("daily")
	end)
	StateEvents.on(E.DailyProgress, function(ev)
		local g = profile and profile.daily.goals[ev.index]
		if g then
			g.progress = ev.progress
		end
		emit("daily")
	end)
	StateEvents.on(E.PartyState, function(ev)
		currentParty = ev.party
		emit("party")
	end)
	StateEvents.on(E.BadLuck, function(ev)
		if profile then
			profile.world.badLuckMeter = ev.meter
		end
		badLuckPityAt = tonumber(ev.pityAt) or badLuckPityAt
		emit("world")
	end)
	StateEvents.on(E.LegendaryFound, function(ev)
		local p = profile
		if p and ev.userId == Players.LocalPlayer.UserId then
			p.world.legendariesFound += 1
			p.world.badLuckMeter = 0
			emit("world")
		end
	end)
	-- Unlock ids "zone:<zoneId>" open a Map zone (Config/Glimmerwood.Zones).
	StateEvents.on(E.Unlock, function(ev)
		local p = profile
		if p and type(ev.id) == "string" and string.sub(ev.id, 1, 5) == "zone:" then
			p.world.unlockedZones[string.sub(ev.id, 6)] = true
			emit("world")
		end
	end)
	StateEvents.on(E.ZoneStart, function(ev)
		currentZone = { zoneId = ev.zoneId, name = ev.name, level = ev.level }
		emit("zone")
	end)
	StateEvents.on(E.ZoneEnd, function(ev)
		local p = profile
		if p and ev.cleared then
			p.world.zonesCleared[ev.zoneId] = true
			if type(ev.nextZoneId) == "string" then
				p.world.unlockedZones[ev.nextZoneId] = true
			end
			emit("world")
		end
	end)
	StateEvents.on(E.Teleport, function(ev)
		if ev.target == "hub" and currentZone ~= nil then
			currentZone = nil
			emit("zone")
		end
	end)

	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.GetProfile, nil)
		end)
		if ok and type(result) == "table" and result.ok and result.data then
			-- A Profile event may already have arrived; the newest full copy wins either way.
			if profile == nil then
				setProfile(result.data)
			end
		else
			warn("[ClientState] GetProfile failed:", if ok then result and result.err else result)
		end
	end)
end

function ClientState.get(): ClientProfile?
	start()
	return profile
end

function ClientState.waitForProfile(timeout: number?): ClientProfile?
	start()
	if profile then
		return profile
	end
	local limit = timeout or 15
	local deadline = os.clock() + limit
	local done = false
	local conn = loadedEvent.Event:Connect(function()
		done = true
	end)
	while not done and os.clock() < deadline do
		task.wait(0.1)
	end
	conn:Disconnect()
	return profile
end

function ClientState.hero(): HeroSave?
	start()
	return activeHero()
end

function ClientState.findItem(itemId: number): Item?
	start()
	return findItem(itemId)
end

-- True when `unlockId` (Config/Progression.UnlockLadder system/quiet ids) is open: hero ids by the
-- active hero's level, account-wide systems by the highest hero level (the same rule as
-- ProgressionService.isUnlocked, via Logic/Unlocks). The server re-checks everything; UI only.
function ClientState.isUnlocked(unlockId: string): boolean
	start()
	local p = profile
	local highest = Unlocks.highestLevel(if p then p.heroes :: any else nil)
	local need = Unlocks.levelFor(Progression.UnlockLadder :: any, unlockId)
	return Unlocks.isUnlocked(need, unlockId, ClientState.stats.level, highest)
end

function ClientState.room(): string
	start()
	return currentRoom
end

-- Combat is off exactly in the hub; the server announces every room change (StateEvent Room).
function ClientState.inHub(): boolean
	start()
	return currentRoom == "hub"
end

-- Applies a Settings value to the local mirror right away (UI reacts without a round trip) and
-- asks the server to save it. The server validates; a rejected value is fixed on the next load.
function ClientState.setSetting(key: string, value: any)
	start()
	if (Protocol.SettingKeys :: any)[key] == nil then
		return
	end
	local p = profile
	if p then
		(p.settings :: any)[key] = value
	end
	emit("settings")
	Remotes.wait().Intent:FireServer(Protocol.IntentAction.SetSetting, { key = key, value = value })
end

function ClientState.placeKind(): string
	return PlaceKind.get()
end

function ClientState.sparkOffer(): { string }
	start()
	return sparkOffer
end

function ClientState.party(): Types.PartyView?
	start()
	return currentParty
end

function ClientState.isLeader(): boolean
	start()
	local party = currentParty
	return party ~= nil and party.leaderUserId == Players.LocalPlayer.UserId
end

function ClientState.daily(): Types.DailySave?
	start()
	return if profile then profile.daily else nil
end

function ClientState.dailyBonusReady(): number
	start()
	return dailyBonusReady
end

function ClientState.zone(): { zoneId: string, name: string, level: number }?
	start()
	return currentZone
end

function ClientState.badLuck(): (number, number)
	start()
	local meter = if profile then profile.world.badLuckMeter else 0
	return meter, badLuckPityAt
end

function ClientState.firstOpenDone(id: string): boolean
	start()
	return profile ~= nil and profile.tutorial.firstOpens[id] == true
end

function ClientState.onChanged(fn: (string) -> ()): () -> ()
	start()
	table.insert(listeners, fn)
	return function()
		local i = table.find(listeners, fn)
		if i then
			table.remove(listeners, i)
		end
	end
end

return ClientState
