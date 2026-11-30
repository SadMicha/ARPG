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
-- The server owns the truth: never edit the returned tables.

local RunService = game:GetService("RunService")

local Shared = script.Parent.Parent
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local Types = require(Shared.Types)
local Progression = require(Shared.Config.Progression)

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
local listeners: { (string) -> () } = {}
local started = false
local loadedEvent = Instance.new("BindableEvent")

local function emit(what: string)
	for _, fn in table.clone(listeners) do
		local ok, err = pcall(fn, what)
		if not ok then
			warn("[ClientState] listener error:", err)
		end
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
	local hero = activeHero()
	if hero then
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

-- True when `unlockId` (Config/Progression.UnlockLadder system/quiet ids) is reached at the
-- current level. The server re-checks everything; this only drives UI.
function ClientState.isUnlocked(unlockId: string): boolean
	start()
	local level = ClientState.stats.level
	for _, step in Progression.UnlockLadder do
		if step.level > level then
			return false
		end
		if table.find(step.system, unlockId) or table.find(step.quiet, unlockId) then
			return true
		end
	end
	return false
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
