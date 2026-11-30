--!strict
-- XP, levels, the unlock ladder, Sparks, Respec and hero switching (02 §1-§5, 05 §3,
-- docs/tech/ARCHITECTURE.md §5.4).
--
-- Levels gate everything new. The ladder in Config/Progression is the single source; isUnlocked
-- here is the server's truth and ClientState mirrors it for UI. Two scopes:
--   * hero ids (skills, gear slots, Spark cards) follow the ACTIVE hero's level: each hero is its
--     own character (02 §1.2);
--   * every other id (hub, map, party, forge, daily ...) follows the account's highest hero, so
--     switching to a fresh second hero never closes the Forge or the party (Gold, Bag, Stash and
--     zones are shared too).
-- During the prologue ZoneService sets a per-player level ceiling so kill XP can never run ahead
-- of the scripted levels (the bar stops one point short of full at the ceiling).
--
-- [v3] Beta: the ladder to the cap 25 is live (Welcome Gifts L11, Shop L15, free Stash tab L20,
-- Hero Badge L25). Past the cap each full XP bar pays a Gold Cache instead of a level. Story
-- unlocks (Prism Climb after Queen Clatterclaw) come from grantStoryUnlock, not from a level.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Progression = require(Shared.Config.Progression)
local Enemies = require(Shared.Config.Enemies)
local Heroes = require(Shared.Config.Heroes)
local Items = require(Shared.Config.Items)
local SparksConfig = require(Shared.Config.Sparks)
local CombatConfig = require(Shared.Config.Combat)
local UIConfig = require(Shared.Config.UI)
local Xp = require(Shared.Logic.Xp)
local Damage = require(Shared.Logic.Damage)
local Power = require(Shared.Logic.Power)
local Sparks = require(Shared.Logic.Sparks)
local PartyScaling = require(Shared.Logic.PartyScaling)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Unlocks = require(Shared.Logic.Unlocks)
local Loot = require(Shared.Config.Loot)
local Shop = require(Shared.Config.Shop)

type LevelUpFn = (Player, number, { string }) -> ()
type PlayerFn = (Player) -> ()
type HeroFn = (Player, string) -> ()

local SE = Protocol.StateEvent
local Toasts = UIConfig.Toasts

-- Beta = launch content: the whole ladder up to the cap (Progression.BetaMaxLevel = MaxLevel = 25).
local LEVEL_CAP = math.min(Progression.MaxLevel, Progression.BetaMaxLevel)
local AUTO_SELL_NOTICE_ID = "autoSellNotice"

local ProgressionService = {}
local registry: Types.Registry

local unlockLevel: { [string]: number } = {} -- unlock id -> level it unlocks at
local idsByLevel: { [number]: { string } } = {} -- level -> system + quiet ids
local systemIds: { [string]: boolean } = {} -- ids that get a toast/glow (the ladder's `system`)
local ceilings: { [Player]: number } = {}
local levelUpCallbacks: { LevelUpFn } = {}
local sparksCallbacks: { PlayerFn } = {}
local heroCallbacks: { HeroFn } = {}
local fallbackTotals: { number } = {}
local NO_IDS: { string } = {}

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function services(): { [string]: any }
	return registry.Services
end

local function getProfile(player: Player): Types.Profile?
	local Data = services().DataService
	return if Data then Data.getProfile(player) else nil
end

local function getHero(player: Player): Types.HeroSave?
	local Data = services().DataService
	return if Data then Data.getActiveHero(player) else nil
end

local function markDirty(player: Player, reason: string)
	local Data = services().DataService
	if Data then
		Data.markDirty(player, reason)
	end
end

local function ceilingOf(player: Player): number
	return ceilings[player] or LEVEL_CAP
end

-- Hero-scoped vs account-wide ids: one rule shared with ClientState (Logic/Unlocks).
local isHeroId = Unlocks.isHeroId

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, SE.Toast, { key = key, text = text })
end

local function fire<A...>(list: { (A...) -> () }, label: string, ...: A...)
	for _, fn in table.clone(list) do
		xpcall(fn, function(err: unknown)
			warn("[Progression] " .. label .. " callback error:", err)
		end, ...)
	end
end

local function subscribe<T>(list: { T }, fn: T): () -> ()
	table.insert(list, fn)
	return function()
		local i = table.find(list, fn)
		if i then
			table.remove(list, i)
		end
	end
end

local function analyticsEvent(player: Player, name: string, value: number?)
	local Analytics = services().AnalyticsService
	if Analytics then
		Analytics.event(player, name, value)
	end
end

local function milestone(player: Player, key: string)
	local Analytics = services().AnalyticsService
	if Analytics and Analytics.milestone then
		Analytics.milestone(player, key)
	end
end

local function inHub(player: Player): boolean
	local Hub = services().HubService
	if Hub and Hub.isInHub then
		return Hub.isInHub(player) == true
	end
	local Zone = services().ZoneService
	return Zone ~= nil and Zone.isHub ~= nil and Zone.isHub(player) == true
end

local function heroSparkDefs(heroId: string): { [string]: any }?
	local defs = (SparksConfig :: any)[heroId]
	return if type(defs) == "table" then defs else nil
end

local function highestOf(profile: Types.Profile): number
	local best = 1
	for _, hero in profile.heroes do
		if hero.level > best then
			best = hero.level
		end
	end
	return best
end

-- [v3] Story unlocks live in the save, not the ladder.
local function isStoryUnlocked(profile: Types.Profile, id: string): boolean
	if id == "climb" then
		local climb = profile.climb
		return climb ~= nil and climb.unlocked == true
	end
	return false
end

-- Ladder looks (Progression.LevelCosmetics, e.g. the L25 Hero Badge). ShopService owns cosmetics;
-- without it (a place that does not load it) the look is still recorded so it is never lost.
local function grantLevelCosmetic(player: Player, profile: Types.Profile, id: string)
	if profile.cosmetics.owned[id] then
		return
	end
	local ShopService = services().ShopService
	if ShopService and ShopService.grantCosmetic then
		ShopService.grantCosmetic(player, id, "level")
		return
	end
	if (Shop.Cosmetics :: any)[id] == nil then
		return
	end
	profile.cosmetics.owned[id] = true
	StateEvents.send(player, SE.CosmeticsChanged, {
		owned = table.clone(profile.cosmetics.owned),
		equipped = table.clone(profile.cosmetics.equipped),
	})
	toast(player, "milestone", Toasts.milestone)
	markDirty(player, "cosmetic")
end

-- Every ladder look up to `level` (catch-up on load covers heroes that got there earlier).
local function grantLevelCosmetics(player: Player, profile: Types.Profile, level: number)
	for need, id in Progression.LevelCosmetics :: { [number]: string } do
		if level >= need then
			grantLevelCosmetic(player, profile, id)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle

function ProgressionService.Init(reg: Types.Registry)
	registry = reg
	for _, step in Progression.UnlockLadder do
		local ids: { string } = {}
		for _, id in step.system do
			table.insert(ids, id)
			systemIds[id] = true
		end
		for _, id in step.quiet do
			table.insert(ids, id)
		end
		for _, id in ids do
			if unlockLevel[id] == nil then
				unlockLevel[id] = step.level
			end
		end
		idsByLevel[step.level] = ids
	end
end

function ProgressionService.Start()
	local s = services()
	local Data = s.DataService
	local Entity = s.EntityService
	local Inventory = s.InventoryService
	local AntiCheat = s.AntiCheatService
	local Zone = s.ZoneService

	if Entity then
		Entity.onDied(function(record: Types.EnemyRecord, killer: Player?)
			ProgressionService._onEnemyDied(record, killer)
		end)
	end
	if Inventory then
		Inventory.onStatsChanged(function(player: Player)
			-- Our callback may run before CombatService's: refresh first so maxHealth is current.
			local Combat = services().CombatService
			if Combat then
				Combat.refreshStats(player)
			end
			ProgressionService.pushStats(player)
		end)
	end
	if Data then
		Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			-- Deferred so CombatService (later in the boot order) has had its own load callback.
			task.defer(function()
				ProgressionService.pushStats(player)
				ProgressionService._catchUpUnlocks(player)
			end)
		end)
	end
	if Zone and Zone.onRoomCleared then
		-- Cards appear after a room clear, never mid-fight (02 §3).
		Zone.onRoomCleared(function(players: { Player }, _liveRoomId: string, _kind: string)
			for _, p in players do
				ProgressionService.offerSparks(p)
			end
		end)
	end
	if AntiCheat then
		local A = Protocol.IntentAction
		AntiCheat.onIntent(A.ChooseSpark, function(player: Player, arg: any)
			if type(arg) == "table" and type(arg.slot) == "string" and type(arg.pick) == "string" then
				local ok, err = ProgressionService.chooseSpark(player, arg.slot, arg.pick)
				if not ok and err == "notInHub" then
					toast(player, "sparkHubOnly", Toasts.sparkHubOnly)
				end
			end
		end)
		AntiCheat.onIntent(A.Respec, function(player: Player, arg: any)
			if type(arg) == "string" and not ProgressionService.respec(player, arg) and not inHub(player) then
				toast(player, "sparkHubOnly", Toasts.sparkHubOnly)
			end
		end)
		AntiCheat.onIntent(A.SwitchHero, function(player: Player, arg: any)
			if type(arg) ~= "string" then
				return
			end
			local ok, err = ProgressionService.switchHero(player, arg)
			if not ok and err then
				local text = (UIConfig.Errors :: any)[err]
				if type(text) == "string" then
					toast(player, "switchHero", text)
				end
			end
		end)
	else
		warn("[Progression] AntiCheatService missing: Spark/Respec/SwitchHero intents are not registered")
	end

	Players.PlayerRemoving:Connect(function(player)
		ceilings[player] = nil
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Levels and unlocks

function ProgressionService.getLevel(player: Player): number
	local hero = getHero(player)
	return if hero then hero.level else 1
end

function ProgressionService.highestHeroLevel(player: Player): number
	local profile = getProfile(player)
	return if profile then highestOf(profile) else 1
end

function ProgressionService.isUnlocked(player: Player, unlockId: string): boolean
	if (Progression.StoryUnlocks :: any)[unlockId] ~= nil then
		local profile = getProfile(player)
		return profile ~= nil and isStoryUnlocked(profile, unlockId)
	end
	local need = unlockLevel[unlockId]
	if need == nil then
		return false
	end
	return Unlocks.isUnlocked(
		need,
		unlockId,
		ProgressionService.getLevel(player),
		ProgressionService.highestHeroLevel(player)
	)
end

function ProgressionService.setLevelCeiling(player: Player, level: number)
	if not Shapes2D.isFiniteNumber(level) then
		return
	end
	ceilings[player] = math.clamp(math.floor(level), 1, LEVEL_CAP)
end

function ProgressionService.onLevelUp(fn: LevelUpFn): () -> ()
	return subscribe(levelUpCallbacks, fn)
end

function ProgressionService.pushStats(player: Player)
	local hero = getHero(player)
	if hero == nil or player.Parent ~= Players then
		return
	end
	local s = services()
	local profile = getProfile(player)
	local power: number
	if s.InventoryService then
		power = s.InventoryService.getPower(player)
	else
		power = Power.heroPower(
			hero.level,
			Progression.PowerPerLevel,
			hero.gear,
			Items.PowerWeights,
			Items.LegendaryPowerBonus
		)
	end

	local state = if s.CombatService then s.CombatService.getPlayerState(player) else nil
	local maxHealth: number
	local moveSpeed: number
	if state then
		maxHealth, moveSpeed = state.maxHp, state.moveSpeed
	else
		-- Before the character exists: same formula CombatService uses, from gear totals.
		local def = profile and (Heroes :: any)[profile.activeHero]
		local totals = if s.InventoryService
			then s.InventoryService.getStatTotals(player)
			else Power.sumStats(hero.gear, #Items.Stats, fallbackTotals)
		local startHealth = if def and def.startHealth then def.startHealth else 1
		local itemHealth = totals[Protocol.Stat.Health] or 0
		maxHealth = Damage.maxHealth(startHealth, hero.level, CombatConfig.HealthPerLevel, itemHealth)
		moveSpeed = CombatConfig.MoveSpeed
	end

	local highest = if profile then highestOf(profile) else hero.level
	StateEvents.send(player, SE.HeroStats, {
		level = hero.level,
		xp = hero.xp,
		xpToNext = Xp.toNext(hero.level, Progression.XpCurve),
		power = power,
		maxHealth = maxHealth,
		moveSpeed = moveSpeed,
		-- Extra field: the XP bar's "×2" catch-up icon (02 §4.2).
		catchUp = PartyScaling.catchUpMult(hero.level, highest, Progression.CatchUpLevels, Progression.CatchUpMult) > 1,
	})
end

-- Sends one LevelUp per level gained (each with its own unlock list, so every toast shows), then
-- refreshes stats once and tells listeners. `prevHighest` = the account's highest hero level
-- before this gain: account-wide ids that were already open are not announced again.
local function applyLevels(player: Player, fromLevel: number, toLevel: number, prevHighest: number, reason: string)
	local s = services()
	local profile = getProfile(player)
	local gained: { { level: number, unlocks: { string } } } = {}

	for level = fromLevel + 1, toLevel do
		local unlocks: { string } = {}
		for _, id in idsByLevel[level] or NO_IDS do
			local fresh = isHeroId(id) or level > prevHighest
			-- Not-yet-live systems keep their ladder level but never glow or toast (Config NotYetLive).
			if fresh and not (Progression.NotYetLive :: any)[id] then
				table.insert(unlocks, id)
			end
		end
		if profile then
			local seen = profile.tutorial.unlocksSeen
			if table.find(unlocks, AUTO_SELL_NOTICE_ID) and not seen[AUTO_SELL_NOTICE_ID] then
				-- The L5 ladder step has no toast of its own; this one line explains auto-sell.
				toast(player, AUTO_SELL_NOTICE_ID, Progression.AutoSellNotice)
			end
			for _, id in idsByLevel[level] or NO_IDS do
				seen[id] = true
			end
		end
		StateEvents.send(player, SE.LevelUp, { level = level, unlocks = unlocks })
		table.insert(gained, { level = level, unlocks = unlocks })
	end

	if s.CombatService then
		s.CombatService.refreshStats(player)
		if s.CombatService.refreshLoadout then
			-- Skill damage scales with level; Spark cards may have opened.
			s.CombatService.refreshLoadout(player)
		end
	end
	ProgressionService.pushStats(player)

	for _, entry in gained do
		fire(levelUpCallbacks, "onLevelUp", player, entry.level, entry.unlocks)
	end
	if profile then
		grantLevelCosmetics(player, profile, toLevel)
	end
	markDirty(player, "levelUp:" .. reason)
	local Analytics = s.AnalyticsService
	if Analytics then
		Analytics.event(player, "levelUp:" .. tostring(toLevel))
	end

	-- A level-up in the hub (Daily rewards, a debug grant) may open a card: offer it right away.
	-- In a run the next room clear offers it (never mid-fight).
	if inHub(player) then
		ProgressionService.offerSparks(player)
	end
end

function ProgressionService.addXp(player: Player, amount: number, reason: string)
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local profile = getProfile(player)
	local hero = getHero(player)
	if profile == nil or hero == nil then
		return
	end
	local whole = math.floor(amount)
	if hero.level >= LEVEL_CAP and ceilingOf(player) >= LEVEL_CAP then
		ProgressionService._addCapXp(player, hero, whole)
		return
	end
	local prevHighest = highestOf(profile)
	local oldLevel = hero.level
	local level, xp, gained = Xp.add(hero.level, hero.xp, whole, ceilingOf(player), Progression.XpCurve)
	hero.xp = xp
	if gained > 0 then
		hero.level = level
		applyLevels(player, oldLevel, level, prevHighest, reason)
	else
		ProgressionService.pushStats(player)
		markDirty(player, "xp")
	end
end

-- After the cap (02 §4.1): the bar keeps filling and every full bar pays a Gold Cache (no power).
function ProgressionService._addCapXp(player: Player, hero: Types.HeroSave, amount: number)
	local need = Xp.toNext(LEVEL_CAP, Progression.XpCurve)
	local xp = hero.xp + amount
	if xp ~= xp or xp == math.huge then
		xp = 0 -- never trust a non-finite bar; one lost cache beats a frozen server
	end
	-- Divide instead of looping: a huge amount must not spin the thread.
	local caches = math.max(0, math.floor(xp / need))
	xp -= caches * need
	hero.xp = xp
	if caches > 0 then
		local pile = (Loot.Gold :: any)[Progression.CapGoldCache]
		local Inventory = services().InventoryService
		if pile and Inventory then
			-- The mean pile, no jitter: a cache is a promise, not a roll.
			local gold = caches * math.max(1, math.floor(pile.base + pile.perLevel * LEVEL_CAP))
			local x, z = nil, nil
			local Combat = services().CombatService
			local state = Combat and Combat.getPlayerState(player)
			if state then
				x, z = state.x, state.z
			end
			Inventory.addGold(player, gold, "capCache", x, z)
		end
	end
	ProgressionService.pushStats(player)
	markDirty(player, "xp")
end

function ProgressionService.ensureLevel(player: Player, level: number, reason: string)
	if not Shapes2D.isFiniteNumber(level) then
		return
	end
	local profile = getProfile(player)
	local hero = getHero(player)
	if profile == nil or hero == nil then
		return
	end
	local target = math.clamp(math.floor(level), 1, LEVEL_CAP)
	if hero.level >= target then
		return
	end
	-- A scripted level must never sit above the ceiling, or the next kill would clamp oddly.
	if ceilingOf(player) < target then
		ceilings[player] = target
	end
	local prevHighest = highestOf(profile)
	local oldLevel = hero.level
	hero.level = target
	hero.xp = 0
	applyLevels(player, oldLevel, target, prevHighest, reason)
end

-- On load: system unlocks the account reached but whose toast was never delivered (left in the
-- same frame as the level-up, or opened while playing another hero) are announced once now.
-- The prologue is skipped: its beats teach everything there.
function ProgressionService._catchUpUnlocks(player: Player)
	local profile = getProfile(player)
	if profile == nil or not profile.tutorial.prologueDone then
		return
	end
	local seen = profile.tutorial.unlocksSeen
	local changed = false
	for id, need in unlockLevel do
		if not seen[id] and ProgressionService.isUnlocked(player, id) then
			seen[id] = true
			changed = true
			-- Prologue levels (<= MvpMaxLevel) are taught by its beats; only later systems toast.
			if systemIds[id] and not (Progression.NotYetLive :: any)[id] and need > Progression.MvpMaxLevel then
				StateEvents.send(player, SE.Unlock, { id = id })
			end
		end
	end
	if changed then
		markDirty(player, "unlocksSeen")
	end
	grantLevelCosmetics(player, profile, highestOf(profile))
end

-- ---------------------------------------------------------------------------------------------
-- [v3] Story unlocks (05 §3 "Story complete"): Progression.StoryUnlocks ids, granted by the story,
-- never by a level. "climb" opens Prism Climb on the Map.

function ProgressionService.grantStoryUnlock(player: Player, id: string)
	local def = (Progression.StoryUnlocks :: any)[id]
	local profile = getProfile(player)
	if def == nil or profile == nil or isStoryUnlocked(profile, id) then
		return
	end
	if id == "climb" then
		local climb = profile.climb :: Types.ClimbSave
		climb.unlocked = true
		StateEvents.send(player, SE.Unlock, { id = id })
		StateEvents.send(player, SE.ClimbState, {
			unlocked = true,
			bestFloor = climb.bestFloor,
			bestTime = climb.bestTime,
		})
		toast(player, "climbUnlocked", def.toast)
		markDirty(player, "climb")
		local Analytics = services().AnalyticsService
		if Analytics then
			Analytics.funnel(player, Protocol.Funnel.StoryComplete)
			Analytics.event(player, "storyUnlock:" .. id)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Sparks (02 §3, §5)

function ProgressionService.getSparks(player: Player): { [string]: string }
	local hero = getHero(player)
	return if hero then table.clone(hero.sparks) else {}
end

function ProgressionService.onSparksChanged(fn: PlayerFn): () -> ()
	return subscribe(sparksCallbacks, fn)
end

-- Cards wait until the fight is over: hub, or a room with nothing left alive (02 §3).
local function outOfCombat(player: Player): boolean
	if inHub(player) then
		return true
	end
	local s = services()
	local Zone, Entity = s.ZoneService, s.EntityService
	if Zone == nil or Entity == nil then
		return false
	end
	local room = Zone.getPlayerRoom(player)
	if type(room) ~= "string" or room == "" then
		return false
	end
	local pending = if Entity.pendingCount then Entity.pendingCount(room) else 0
	return Entity.countAlive(room) == 0 and pending == 0
end

local function sparksChanged(player: Player, profile: Types.Profile, hero: Types.HeroSave)
	StateEvents.send(player, SE.SparksChanged, { heroId = profile.activeHero, sparks = table.clone(hero.sparks) })
	fire(sparksCallbacks, "onSparksChanged", player)
	markDirty(player, "spark")
end

function ProgressionService.offerSparks(player: Player)
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	if profile == nil or hero == nil then
		return
	end
	local slots = Sparks.pending(hero.level, hero.sparks, heroSparkDefs(profile.activeHero), Protocol.SparkSlots)
	StateEvents.send(player, SE.SparkOffer, { slots = slots })
end

function ProgressionService.chooseSpark(player: Player, slot: string, pick: string): (boolean, string?)
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	if profile == nil or hero == nil or type(slot) ~= "string" or type(pick) ~= "string" then
		return false, "unavailable"
	end
	local defs = heroSparkDefs(profile.activeHero)
	if not Sparks.validPick(hero.level, defs, slot, pick) then
		return false, "locked"
	end
	local current = hero.sparks[slot]
	if current == pick then
		return true, nil
	end
	-- Changing an existing pick is a Respec: hub only (02 §5). A first pick waits for a calm moment.
	if current ~= nil and not inHub(player) then
		return false, "notInHub"
	end
	if not outOfCombat(player) then
		return false, "busy"
	end
	hero.sparks[slot] = pick
	sparksChanged(player, profile, hero)

	local def = defs and defs[slot]
	local option = def and def[pick]
	analyticsEvent(player, "sparkPick:" .. (if option and type(option.id) == "string" then option.id else slot .. pick))
	milestone(player, "firstSpark")
	ProgressionService.offerSparks(player) -- the remaining waiting cards (maybe none)
	return true, nil
end

-- Clears one pick (`slot`) or all of them ("all"). Free, hub only (02 §5).
function ProgressionService.respec(player: Player, slot: string): boolean
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	if profile == nil or hero == nil or type(slot) ~= "string" then
		return false
	end
	local Hub = services().HubService
	local allowed = if Hub and Hub.canRespec then Hub.canRespec(player) else inHub(player)
	if not allowed then
		return false
	end
	if slot == "all" then
		table.clear(hero.sparks)
	elseif table.find(Protocol.SparkSlots, slot) then
		hero.sparks[slot] = nil
	else
		return false
	end
	sparksChanged(player, profile, hero)
	ProgressionService.offerSparks(player)
	return true
end

-- ---------------------------------------------------------------------------------------------
-- Heroes (02 §1.2)

function ProgressionService.onHeroSwitched(fn: HeroFn): () -> ()
	return subscribe(heroCallbacks, fn)
end

function ProgressionService.switchHero(player: Player, heroId: string): (boolean, string?)
	local profile = getProfile(player)
	if profile == nil or type(heroId) ~= "string" then
		return false, "unavailable"
	end
	local def = (Heroes :: any)[heroId]
	if table.find(Heroes.Playable, heroId) == nil or type(def) ~= "table" or not def.playable then
		return false, "locked"
	end
	local Hub = services().HubService
	if Hub == nil then
		return false, "unavailable"
	end
	if Hub.canSwitchHero then
		local ok, err = Hub.canSwitchHero(player)
		if not ok then
			return false, err or "notInHub"
		end
	elseif not Hub.isAtStation(player, Protocol.StationId.Hero) then
		return false, "notInHub"
	end
	if profile.activeHero == heroId then
		return true, nil
	end

	local created = false
	if profile.heroes[heroId] == nil then
		if not ProgressionService.isUnlocked(player, "secondHero") then
			return false, "locked"
		end
		local Data = services().DataService
		local hero = Data and Data.createHero(player, heroId, Heroes.SecondHeroStartLevel)
		if hero == nil then
			return false, "unavailable"
		end
		created = true
	end
	local hero = profile.heroes[heroId]
	profile.activeHero = heroId
	ceilings[player] = nil -- prologue ceilings never apply to a hub switch

	StateEvents.send(player, SE.HeroSwitched, { heroId = heroId, hero = hero })
	local Combat = services().CombatService
	if Combat then
		Combat.refreshStats(player)
	end
	-- Listeners: InventoryService (stats/Power/Legendaries), HeroRigService (rig), CombatService (loadout).
	fire(heroCallbacks, "onHeroSwitched", player, heroId)
	ProgressionService.pushStats(player)
	if created then
		toast(player, "heroCreated", string.format(Toasts.heroCreated, hero.level))
	end
	ProgressionService.offerSparks(player)
	markDirty(player, "hero")
	analyticsEvent(player, "heroSwitch:" .. heroId)
	return true, nil
end

-- ---------------------------------------------------------------------------------------------
-- Kill XP (02 §4.2): every living hero near the kill gets the full amount, × the party bonus and
-- × catch-up for a hero far below the account's best. Granted at each player's own level.

local function partySizeOf(player: Player): number
	local Zone = services().ZoneService
	if Zone and Zone.getPartySize then
		return Zone.getPartySize(player)
	end
	return 1
end

function ProgressionService._xpFor(player: Player, baseXp: number): number
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	if profile == nil or hero == nil then
		return 0
	end
	local party = PartyScaling.xpMult(partySizeOf(player), Progression.PartyXpPerMember, Progression.PartyXpMax)
	local catchUp =
		PartyScaling.catchUpMult(hero.level, highestOf(profile), Progression.CatchUpLevels, Progression.CatchUpMult)
	return baseXp * party * catchUp
end

function ProgressionService._onEnemyDied(record: Types.EnemyRecord, killer: Player?)
	if record.ownerUserId ~= nil then
		return -- a summon broke: no XP
	end
	local def = (Enemies :: any)[record.key]
	if type(def) ~= "table" or type(def.xp) ~= "number" then
		return
	end
	local amount = def.xp * (if record.elite then Enemies.Elite.xpMult else 1)
	local Combat = services().CombatService
	if Combat == nil then
		if killer then
			ProgressionService.addXp(killer, ProgressionService._xpFor(killer, amount), "kill")
		end
		return
	end
	local radiusSq = Progression.PartyXpRadius * Progression.PartyXpRadius
	for _, state in Combat.getPlayerStates() do
		local nearby = Shapes2D.distSq(state.x, state.z, record.x, record.z) <= radiusSq
		-- combatEnabled is false in the hub: a hub player standing next to a run slot (Dev place)
		-- must not collect XP from it.
		if state.alive and nearby and state.combatEnabled ~= false then
			ProgressionService.addXp(state.player, ProgressionService._xpFor(state.player, amount), "kill")
		end
	end
end

return ProgressionService
