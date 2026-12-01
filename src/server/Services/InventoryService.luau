--!strict
-- Bag (30, account-wide), Stash (60), per-hero gear, equip, sell, sell junk, lock, the Forge
-- Upgrade, Gold, stat totals and Power (03 §5-§7, docs/tech/ARCHITECTURE.md §5.2).
-- The profile is the only truth; every change is pushed to the owner as a small StateEvent delta
-- and marked "save soon". Gold and the Bag/Stash are shared by every hero; gear belongs to one
-- hero (HeroSave.gear), and the stat/Power caches always describe the ACTIVE hero.
--
-- [v3] Beta: Equip Best (Logic/EquipBest through the normal equip path), Stash tabs (the free L20
-- tab + tabs bought in the Shop, Logic/ShopGrant.stashTabs), Gold Rush on drops, the Forge kill
-- switch, and every Gold source/sink reported to AnalyticsService's economy log.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Progression = require(Shared.Config.Progression)
local ForgeConfig = require(Shared.Config.Forge)
local UIConfig = require(Shared.Config.UI)
local Save = require(Shared.Config.Save)
local Power = require(Shared.Logic.Power)
local LootRoll = require(Shared.Logic.LootRoll)
local Forge = require(Shared.Logic.Forge)
local Craft = require(Shared.Logic.Craft)
local Rng = require(Shared.Logic.Rng)
local Orbs = require(Shared.Config.Orbs)
local Shapes2D = require(Shared.Logic.Shapes2D)
local EquipBest = require(Shared.Logic.EquipBest)
local ShopGrant = require(Shared.Logic.ShopGrant)

type Item = Types.Item
type Profile = Types.Profile
type HeroSave = Types.HeroSave
type PlayerFn = (Player) -> ()
type EquippedFn = (Player, string, Item) -> ()
type ItemFn = (Player, Item) -> ()

-- Toast copy lives in Config/UI.Toasts (<= 8 words each).
local Toasts = UIConfig.Toasts
local SE = Protocol.StateEvent
local MAX_GOLD = Save.MaxGold
-- Gold Rush (LiveConfig goldRush) multiplies only Gold that drops in the world, never sells,
-- gifts or rewards.
local GOLD_RUSH_REASONS: { [string]: boolean } = { drop = true, chest = true }

local InventoryService = {}
local registry: Types.Registry

local STAT_COUNT = #Items.Stats

-- Per player, for the active hero only (invalidated on equip, upgrade, level-up, hero switch).
type Cache = {
	valid: boolean,
	totals: { number },
	gearPower: number,
	lps: { number }, -- lp of every worn Legendary (sorted, for change detection)
}
local caches: { [Player]: Cache } = {}

local equippedCallbacks: { EquippedFn } = {}
local statsCallbacks: { PlayerFn } = {}
local upgradedCallbacks: { ItemFn } = {}
local legendaryCallbacks: { PlayerFn } = {}

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function services(): { [string]: any }
	return registry.Services
end

local function getProfile(player: Player): Profile?
	local Data = services().DataService
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player, reason: string)
	local Data = services().DataService
	if Data then
		Data.markDirty(player, reason)
	end
end

local function analytics(player: Player, name: string, value: number?)
	local Analytics = services().AnalyticsService
	if Analytics then
		Analytics.event(player, name, value)
	end
end

-- Economy log (Creator Hub economy dashboard): delta > 0 = source, < 0 = sink.
local function logGold(player: Player, profile: Profile, delta: number, reason: string)
	local Analytics = services().AnalyticsService
	if Analytics and Analytics.gold and delta ~= 0 then
		Analytics.gold(player, delta, profile.gold, reason)
	end
end

local function isKilled(feature: string): boolean
	local Live = services().LiveConfigService
	return Live ~= nil and Live.isKilled(feature) == true
end

local function baseOf(item: Item): any
	return Items.Bases[item.b]
end

local function itemPower(item: Item): number
	return Power.itemPower(item, Items.PowerWeights, Items.LegendaryPowerBonus)
end

local function indexOf(list: { Item }, itemId: number): number?
	for i, item in list do
		if item.id == itemId then
			return i
		end
	end
	return nil
end

local function isUnlocked(player: Player, unlockId: string): boolean
	local Progress = services().ProgressionService
	return Progress ~= nil and Progress.isUnlocked(player, unlockId) == true
end

local function isSlotUnlocked(player: Player, slot: string): boolean
	local Progress = services().ProgressionService
	if Progress then
		return Progress.isUnlocked(player, "slot:" .. slot)
	end
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	local need = (Items.SlotUnlockLevel :: any)[slot]
	return hero ~= nil and need ~= nil and hero.level >= need
end

local function heroWeaponType(profile: Profile): string?
	local def = (Heroes :: any)[profile.activeHero]
	return if type(def) == "table" then def.weaponType else nil
end

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, SE.Toast, { key = key, text = text })
end

local function sendGold(player: Player, profile: Profile, delta: number, x: number?, z: number?)
	StateEvents.send(player, SE.Gold, { gold = profile.gold, delta = delta, x = x, z = z })
end

local function creditGold(profile: Profile, amount: number)
	profile.gold = math.min(profile.gold + amount, MAX_GOLD)
end

local function isValidItem(item: any): boolean
	return type(item) == "table"
		and type(item.id) == "number"
		and type(item.b) == "number"
		and Items.Bases[item.b] ~= nil
		and type(item.r) == "number"
		and type(item.s) == "table"
end

local function sellPrice(item: Item): number
	return LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
end

-- Where an item lives right now. `heroId` is set for worn gear (any hero, not only the active one).
type Location = { where: string, index: number?, slot: string?, heroId: string?, item: Item }

local function locate(profile: Profile, itemId: number): Location?
	local i = indexOf(profile.bag, itemId)
	if i then
		return { where = "bag", index = i, item = profile.bag[i] }
	end
	i = indexOf(profile.stash, itemId)
	if i then
		return { where = "stash", index = i, item = profile.stash[i] }
	end
	-- Active hero first: the common case for the Forge.
	local active = profile.heroes[profile.activeHero]
	if active then
		for slot, worn in active.gear do
			if worn.id == itemId then
				return { where = "gear", slot = slot, heroId = profile.activeHero, item = worn }
			end
		end
	end
	for heroId, hero in profile.heroes do
		if heroId ~= profile.activeHero then
			for slot, worn in hero.gear do
				if worn.id == itemId then
					return { where = "gear", slot = slot, heroId = heroId, item = worn }
				end
			end
		end
	end
	return nil
end

local function stashTabs(profile: Profile): number
	local purchases = profile.purchases
	local bought = math.clamp(purchases.stashTabs, 0, Items.MaxBoughtStashTabs)
	return ShopGrant.stashTabs(Items.StashBaseTabs, purchases.freeStashTab == true, bought)
end

-- 60 by default (2 tabs × 30); the free tab at L20 and bought tabs (Beta) add a tab each.
local function stashCapacity(_player: Player, profile: Profile): number
	return math.max(Items.StashSize, stashTabs(profile) * Items.StashTabSize)
end

local function invalidate(player: Player)
	local cache = caches[player]
	if cache then
		cache.valid = false
	end
end

local function fillLps(gear: { [string]: Item }, out: { number })
	table.clear(out)
	for _, item in gear do
		if item.lp ~= nil and item.r == Protocol.Rarity.Legendary then
			table.insert(out, item.lp)
		end
	end
	table.sort(out)
end

local function getCache(player: Player): Cache
	local cache = caches[player]
	if cache == nil then
		cache = { valid = false, totals = table.create(STAT_COUNT, 0), gearPower = 0, lps = {} }
		-- Only store it for a live session: a late call for a leaving player gets a throwaway
		-- cache instead of an entry PlayerRemoving already cleaned (it would leak the Player).
		local Data = services().DataService
		local active = if Data and Data.isActive then Data.isActive(player) else player.Parent == Players
		if active then
			caches[player] = cache
		end
	end
	assert(cache ~= nil, "unreachable")
	if not cache.valid then
		local profile = getProfile(player)
		local hero = profile and profile.heroes[profile.activeHero]
		if hero then
			Power.sumStats(hero.gear, STAT_COUNT, cache.totals)
			-- Gear part only: the level part is added live, so a level-up never reads a stale value.
			cache.gearPower = Power.heroPower(0, 0, hero.gear, Items.PowerWeights, Items.LegendaryPowerBonus)
			fillLps(hero.gear, cache.lps)
		else
			for i = 1, STAT_COUNT do
				cache.totals[i] = 0
			end
			cache.gearPower = 0
			table.clear(cache.lps)
		end
		-- Only cache real data; before the profile loads every read recomputes.
		cache.valid = hero ~= nil
	end
	return cache
end

local function fire<A...>(list: { (A...) -> () }, label: string, ...: A...)
	for _, fn in table.clone(list) do
		xpcall(fn, function(err: unknown)
			warn("[Inventory] " .. label .. " callback error:", err)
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

local function sameList(a: { number }, b: { number }): boolean
	if #a ~= #b then
		return false
	end
	for i, v in a do
		if b[i] ~= v then
			return false
		end
	end
	return true
end

-- Rebuilds the active hero's cache and tells listeners what changed. Called after anything that
-- changes worn gear (equip, upgrade of a worn item, hero switch).
local function gearChanged(player: Player)
	local before = table.clone(getCache(player).lps)
	invalidate(player)
	local after = getCache(player).lps
	fire(statsCallbacks, "onStatsChanged", player)
	if not sameList(before, after) then
		fire(legendaryCallbacks, "onLegendaryEquipped", player)
	end
end

local function sendBagAdded(player: Player, item: Item)
	local isUp, delta = InventoryService.isUpgrade(player, item)
	StateEvents.send(player, SE.BagAdded, { item = item, isUpgrade = isUp, delta = delta })
end

-- Station actions re-check the station themselves (HubService only informs). Without HubService
-- (a place that does not host the hub) the action is simply not available.
local function atStation(player: Player, stationId: string): boolean
	local Hub = services().HubService
	return Hub ~= nil and Hub.isAtStation(player, stationId) == true
end

local function inHub(player: Player): boolean
	local Hub = services().HubService
	return Hub ~= nil and Hub.isInHub(player) == true
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle

function InventoryService.Init(reg: Types.Registry)
	registry = reg
end

function InventoryService.Start()
	local s = services()
	local AntiCheat = s.AntiCheatService
	if AntiCheat then
		local A = Protocol.IntentAction
		AntiCheat.onIntent(A.Equip, function(player: Player, itemId: any)
			InventoryService.equip(player, itemId)
		end)
		AntiCheat.onIntent(A.Sell, function(player: Player, itemId: any)
			InventoryService.sell(player, itemId)
		end)
		AntiCheat.onIntent(A.Lock, function(player: Player, itemId: any)
			InventoryService.toggleLock(player, itemId)
		end)
		AntiCheat.onIntent(A.Upgrade, function(player: Player, itemId: any)
			local ok, err = InventoryService.upgrade(player, itemId)
			if not ok then
				InventoryService._explain(player, err)
			end
		end)
		AntiCheat.onIntent(A.Craft, function(player: Player, arg: any)
			local ok, err = InventoryService.craft(player, arg.itemId, arg.orb)
			if not ok then
				InventoryService._explain(player, err)
			end
		end)
		AntiCheat.onIntent(A.SellJunk, function(player: Player, _arg: any)
			InventoryService.sellJunk(player)
		end)
		AntiCheat.onIntent(A.StashMove, function(player: Player, arg: any)
			if type(arg) ~= "table" or type(arg.itemId) ~= "number" then
				return
			end
			if arg.to == "stash" then
				InventoryService.moveToStash(player, arg.itemId)
			elseif arg.to == "bag" then
				InventoryService.moveToBag(player, arg.itemId)
			end
		end)
		AntiCheat.onRequest(Protocol.RequestKind.EquipBest, function(player: Player, _arg: any): Types.RequestResult
			return InventoryService._equipBestRequest(player)
		end)
	else
		warn("[Inventory] AntiCheatService missing: Bag intents are not registered")
	end

	if s.DataService then
		s.DataService.onProfileLoaded(function(player: Player, _profile: Profile)
			invalidate(player)
			-- A hero that reached the level on another server before the tab existed (Alpha save).
			task.defer(InventoryService._checkFreeStashTab, player)
		end)
	end
	local Progress = s.ProgressionService
	if Progress then
		-- New slots may unlock: isUpgrade answers change, and stat consumers should refresh.
		Progress.onLevelUp(function(player: Player, _level: number, _unlocks: { string })
			invalidate(player)
			InventoryService._checkFreeStashTab(player)
		end)
		if Progress.onHeroSwitched then
			-- Another hero's gear is worn now: stats, Power and Legendary powers all change.
			Progress.onHeroSwitched(function(player: Player, _heroId: string)
				gearChanged(player)
			end)
		end
	end

	Players.PlayerRemoving:Connect(function(player)
		-- Deferred: DataService's releasing callbacks (e.g. LootService salvage) still add items.
		task.defer(function()
			caches[player] = nil
		end)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Queries

function InventoryService.getStatTotals(player: Player): { number }
	return getCache(player).totals
end

function InventoryService.getPower(player: Player): number
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	local level = if hero then hero.level else 1
	return Progression.PowerPerLevel * level + getCache(player).gearPower
end

-- Extra (not in the contract): Power of any of the player's heroes (Hero station cards, 02 §4.4).
-- 0 when the hero has no save yet.
function InventoryService.getHeroPower(player: Player, heroId: string): number
	local profile = getProfile(player)
	if profile == nil then
		return 0
	end
	if heroId == profile.activeHero then
		return InventoryService.getPower(player)
	end
	local hero = profile.heroes[heroId]
	if hero == nil then
		return 0
	end
	return Power.heroPower(
		hero.level,
		Progression.PowerPerLevel,
		hero.gear,
		Items.PowerWeights,
		Items.LegendaryPowerBonus
	)
end

function InventoryService.isUpgrade(player: Player, item: Item): (boolean, number)
	local profile = getProfile(player)
	local base = baseOf(item)
	if profile == nil or base == nil then
		return false, 0
	end
	local hero = profile.heroes[profile.activeHero]
	local worn = hero and hero.gear[base.slot]
	if worn and worn.id == item.id then
		return false, 0 -- the worn item itself (Forge list) is never "better than itself"
	end
	local delta = itemPower(item) - (if worn then itemPower(worn) else 0)
	local wearable = isSlotUnlocked(player, base.slot)
		and (base.weaponType == nil or base.weaponType == heroWeaponType(profile))
	return wearable and delta > 0, delta
end

function InventoryService.weakestSlot(player: Player): string
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	local best: string? = nil
	local bestPower = math.huge
	for _, slot in Items.Slots do
		if isSlotUnlocked(player, slot) then
			local worn = hero and hero.gear[slot]
			local p = if worn then itemPower(worn) else -1 -- empty slots first
			if p < bestPower then
				best, bestPower = slot, p
			end
		end
	end
	return best or Items.Slots[1]
end

function InventoryService.wornLegendaries(player: Player): { number }
	return getCache(player).lps
end

-- The Stash size for this player: total tabs × Items.StashTabSize.
function InventoryService.stashCapacity(player: Player): number
	local profile = getProfile(player)
	return if profile then stashCapacity(player, profile) else Items.StashSize
end

-- [v3] A Stash tab landed. "free": the L20 tab, granted here once (purchases.freeStashTab).
-- "bought": ShopService already counted it through ShopGrant.grant; this only tells the client.
-- Returns the total tabs.
function InventoryService.addStashTab(player: Player, reason: string): number
	local profile = getProfile(player)
	if profile == nil then
		return Items.StashBaseTabs
	end
	if reason == "free" then
		if profile.purchases.freeStashTab == true then
			return stashTabs(profile)
		end
		profile.purchases.freeStashTab = true
		markDirty(player, "stash")
	elseif reason ~= "bought" then
		return stashTabs(profile)
	end
	local tabs = stashTabs(profile)
	StateEvents.send(player, SE.StashTabs, { tabs = tabs })
	toast(player, "stashTabAdded", Toasts.stashTabAdded)
	analytics(player, "stashTab:" .. reason, tabs)
	return tabs
end

-- The free tab follows the account's highest hero (Gold, Bag and Stash are shared).
function InventoryService._checkFreeStashTab(player: Player)
	local profile = getProfile(player)
	if profile == nil or profile.purchases.freeStashTab == true then
		return
	end
	local highest = 1
	for _, hero in profile.heroes do
		highest = math.max(highest, hero.level)
	end
	if highest >= Items.FreeStashTabLevel then
		InventoryService.addStashTab(player, "free")
	end
end

-- ---------------------------------------------------------------------------------------------
-- Gold

function InventoryService.addGold(player: Player, amount: number, reason: string, x: number?, z: number?)
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local profile = getProfile(player)
	if profile == nil then
		return
	end
	local mult = 1
	local Live = services().LiveConfigService
	if GOLD_RUSH_REASONS[reason] and Live and Live.goldMult then
		local m = Live.goldMult()
		mult = if Shapes2D.isFiniteNumber(m) and m > 0 then m else 1
	end
	local delta = math.floor(amount * mult)
	if delta <= 0 then
		return
	end
	local before = profile.gold
	creditGold(profile, delta)
	sendGold(player, profile, delta, x, z)
	logGold(player, profile, profile.gold - before, reason)
	markDirty(player, "gold:" .. reason)
end

function InventoryService.spendGold(player: Player, amount: number, reason: string): boolean
	if not Shapes2D.isFiniteNumber(amount) or amount < 0 then
		return false
	end
	local profile = getProfile(player)
	if profile == nil then
		return false
	end
	local cost = math.ceil(amount)
	if cost == 0 then
		return true
	end
	if profile.gold < cost then
		return false
	end
	profile.gold -= cost
	sendGold(player, profile, -cost, nil, nil)
	logGold(player, profile, -cost, reason)
	markDirty(player, "spend:" .. reason)
	return true
end

-- ---------------------------------------------------------------------------------------------
-- Adding items

function InventoryService.addItem(player: Player, item: Item, x: number?, z: number?): string
	local profile = getProfile(player)
	if profile == nil or not isValidItem(item) then
		return "sell"
	end
	local isUp, delta = InventoryService.isUpgrade(player, item)
	local bagFull = #profile.bag >= Items.BagSize
	local stashFull = #profile.stash >= stashCapacity(player, profile)
	local where = LootRoll.placement(item.r, isUp, profile.settings.autoSell, bagFull, stashFull)

	if where == "bag" then
		table.insert(profile.bag, item)
		StateEvents.send(player, SE.BagAdded, { item = item, isUpgrade = isUp, delta = delta })
	elseif where == "stash" then
		-- Bag full: Rare+ and upgrades skip the Bag (03 §6). Nothing waits in a hidden pouch.
		table.insert(profile.stash, item)
		StateEvents.send(player, SE.StashAdded, { item = item, reason = "bagFull" })
		toast(player, "bagFull", Toasts.bagFull)
	else
		local price = sellPrice(item)
		creditGold(profile, price)
		sendGold(player, profile, price, x, z)
		logGold(player, profile, price, "autoSell")
		if bagFull and stashFull and (item.r >= Protocol.Rarity.Rare or isUp) then
			toast(player, "stashFull", Toasts.stashFull)
		end
	end
	markDirty(player, if item.r >= Protocol.Rarity.Legendary then "legendary" else "addItem")
	return where
end

-- Straight to the Stash (Rare+ left behind in a room, 03 §6). Full Stash: sold.
-- `quiet` lets a caller moving several items show the toast once.
function InventoryService.addToStash(player: Player, item: Item, quiet: boolean?): string
	local profile = getProfile(player)
	if profile == nil or not isValidItem(item) then
		return "sell"
	end
	if #profile.stash < stashCapacity(player, profile) then
		table.insert(profile.stash, item)
		StateEvents.send(player, SE.StashAdded, { item = item, reason = "leftBehind" })
		if not quiet then
			toast(player, "leftBehind", Toasts.leftBehind)
		end
		markDirty(player, "stash")
		return "stash"
	end
	local price = sellPrice(item)
	creditGold(profile, price)
	sendGold(player, profile, price, nil, nil)
	logGold(player, profile, price, "autoSell")
	toast(player, "stashFull", Toasts.stashFull)
	markDirty(player, "stash")
	return "sell"
end

-- ---------------------------------------------------------------------------------------------
-- Equip (Bag -> the active hero's gear; the old item goes back to the shared Bag)

function InventoryService.equip(player: Player, itemId: number): (boolean, string?)
	local profile = getProfile(player)
	if profile == nil then
		return false, "noProfile"
	end
	local index = indexOf(profile.bag, itemId)
	if index == nil then
		return false, "notInBag"
	end
	local item = profile.bag[index]
	local base = baseOf(item)
	if base == nil then
		return false, "badItem"
	end
	local slot: string = base.slot
	if not isSlotUnlocked(player, slot) then
		local need = (Items.SlotUnlockLevel :: any)[slot]
		if need then
			toast(player, "slotLocked", string.format(Toasts.slotLocked, need))
		end
		return false, "slotLocked"
	end
	if base.weaponType ~= nil and base.weaponType ~= heroWeaponType(profile) then
		return false, "wrongHero"
	end
	local hero = profile.heroes[profile.activeHero]
	if hero == nil then
		return false, "noHero"
	end

	-- Swap: the bag loses one item before it gains the old one, so it can never overflow.
	table.remove(profile.bag, index)
	local old = hero.gear[slot]
	hero.gear[slot] = item
	if old then
		table.insert(profile.bag, old)
	end
	invalidate(player)

	StateEvents.send(player, SE.BagRemoved, { itemId = item.id, reason = "equip" })
	StateEvents.send(player, SE.Equipped, {
		slot = slot,
		item = item,
		unequippedId = if old then old.id else nil,
	})
	if old then
		sendBagAdded(player, old)
	end

	if not profile.tutorial.equipTaught then
		profile.tutorial.equipTaught = true
		local Analytics = services().AnalyticsService
		if Analytics then
			Analytics.funnel(player, Protocol.Funnel.FirstEquip)
		end
	end
	markDirty(player, "equip")

	fire(equippedCallbacks, "onEquipped", player, slot, item)
	gearChanged(player)
	return true, nil
end

-- ---------------------------------------------------------------------------------------------
-- Selling

-- Bag anywhere; Stash only in the hub (the Stash is a hub chest, 03 §6). Worn gear is never sold.
function InventoryService.sell(player: Player, itemId: number): (boolean, number)
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" then
		return false, 0
	end
	if not isUnlocked(player, "sellJunk") then
		return false, 0
	end
	local bagIndex = indexOf(profile.bag, itemId)
	local stashIndex = if bagIndex == nil then indexOf(profile.stash, itemId) else nil
	local fromBag = bagIndex ~= nil
	local index = bagIndex or stashIndex
	if index == nil then
		return false, 0
	end
	if not fromBag and Items.StashHubOnly and not inHub(player) then
		toast(player, "hubOnly", Toasts.hubOnly)
		return false, 0
	end
	local list = if fromBag then profile.bag else profile.stash
	local item = list[index]
	if item.lk then
		return false, 0
	end
	table.remove(list, index)
	local price = sellPrice(item)
	creditGold(profile, price)
	if fromBag then
		StateEvents.send(player, SE.BagRemoved, { itemId = itemId, reason = "sell" })
	else
		StateEvents.send(player, SE.StashRemoved, { itemId = itemId, reason = "sell" })
	end
	sendGold(player, profile, price, nil, nil)
	logGold(player, profile, price, "sell")
	markDirty(player, "sell")
	return true, price
end

-- Sells every Bag item that is not an upgrade, not Rare+ and not locked (03 §6). Returns count, gold.
function InventoryService.sellJunk(player: Player): (number, number)
	local profile = getProfile(player)
	if profile == nil or not isUnlocked(player, "sellJunk") then
		return 0, 0
	end
	-- (cast: Logic's ItemLike is a structural subset; Luau table element types must match exactly)
	local ids, gold = Forge.junkTotal(profile.bag :: any, function(item: any): boolean
		return (InventoryService.isUpgrade(player, item :: Item))
	end, Items.SellPrice, ForgeConfig.JunkMaxRarity)
	if #ids == 0 then
		StateEvents.send(player, SE.SoldJunk, { count = 0, gold = 0 })
		return 0, 0
	end
	local sell: { [number]: boolean } = {}
	for _, id in ids do
		sell[id] = true
	end
	-- One pass that keeps the Bag order and removes all junk at once.
	local kept: { Item } = {}
	for _, item in profile.bag do
		if sell[item.id] then
			StateEvents.send(player, SE.BagRemoved, { itemId = item.id, reason = "sell" })
		else
			table.insert(kept, item)
		end
	end
	table.clear(profile.bag)
	table.move(kept, 1, #kept, 1, profile.bag)
	creditGold(profile, gold)
	sendGold(player, profile, gold, nil, nil)
	logGold(player, profile, gold, "sellJunk")
	StateEvents.send(player, SE.SoldJunk, { count = #ids, gold = gold })
	toast(player, "soldJunk", string.format(Toasts.soldJunk, gold))
	markDirty(player, "sellJunk")
	return #ids, gold
end

-- ---------------------------------------------------------------------------------------------
-- Lock (Bag, Stash or any hero's gear)

function InventoryService.toggleLock(player: Player, itemId: number): boolean
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" then
		return false
	end
	local loc = locate(profile, itemId)
	if loc == nil then
		return false
	end
	local item = loc.item
	local locked = not item.lk
	-- nil instead of false keeps saved items small.
	item.lk = if locked then true else nil
	StateEvents.send(player, SE.ItemLocked, { itemId = itemId, locked = locked })
	markDirty(player, "lock")
	return locked
end

-- ---------------------------------------------------------------------------------------------
-- Stash moves (hub, near the Stash)

local function canUseStash(player: Player): boolean
	if not isUnlocked(player, "stash") then
		return false
	end
	if Items.StashHubOnly and not atStation(player, Protocol.StationId.Stash) then
		return false
	end
	return true
end

function InventoryService.moveToStash(player: Player, itemId: number): boolean
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" or not canUseStash(player) then
		return false
	end
	local index = indexOf(profile.bag, itemId)
	if index == nil or #profile.stash >= stashCapacity(player, profile) then
		return false
	end
	local item = table.remove(profile.bag, index) :: Item
	table.insert(profile.stash, item)
	StateEvents.send(player, SE.BagRemoved, { itemId = itemId, reason = "stash" })
	StateEvents.send(player, SE.StashAdded, { item = item, reason = "move" })
	markDirty(player, "stash")
	return true
end

function InventoryService.moveToBag(player: Player, itemId: number): boolean
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" or not canUseStash(player) then
		return false
	end
	local index = indexOf(profile.stash, itemId)
	if index == nil or #profile.bag >= Items.BagSize then
		return false
	end
	local item = table.remove(profile.stash, index) :: Item
	table.insert(profile.bag, item)
	StateEvents.send(player, SE.StashRemoved, { itemId = itemId, reason = "move" })
	sendBagAdded(player, item)
	markDirty(player, "stash")
	return true
end

-- ---------------------------------------------------------------------------------------------
-- Forge Upgrade (03 §7): item level + 1 up to the hero's level, 20 × item level Gold, first free.

function InventoryService.upgrade(player: Player, itemId: number): (boolean, string?)
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" then
		return false, "unavailable"
	end
	if isKilled("forge") then
		return false, "featureOff"
	end
	if not isUnlocked(player, "forge") then
		return false, "locked"
	end
	if ForgeConfig.HubOnly and not atStation(player, Protocol.StationId.Forge) then
		return false, "notInHub"
	end
	local loc = locate(profile, itemId)
	if loc == nil then
		return false, "unavailable"
	end
	local item = loc.item
	-- Worn gear grows up to its wearer's level; Bag/Stash items up to the hero holding the hammer.
	local ownerHero: HeroSave? = profile.heroes[loc.heroId or profile.activeHero]
	local heroLevel = if ownerHero then ownerHero.level else 1
	if not Forge.canUpgrade(item.il, heroLevel) then
		return false, "maxLevel"
	end
	local free = ForgeConfig.FirstUpgradeFree and not profile.tutorial.freeUpgradeUsed
	local cost = Forge.upgradeCost(item.il, ForgeConfig.UpgradeCostPerItemLevel, free)
	if profile.gold < cost then
		return false, "gold"
	end

	if cost > 0 then
		profile.gold -= cost
	end
	item.s = Forge.upgradedLines(item.s, item.il, Items.StatPerItemLevel)
	item.il += 1
	if not profile.tutorial.freeUpgradeUsed then
		profile.tutorial.freeUpgradeUsed = true
		StateEvents.send(player, SE.TutorialFlag, { key = "freeUpgradeUsed", value = true })
	end

	StateEvents.send(player, SE.ItemUpgraded, { item = item, cost = cost, free = free })
	if cost > 0 then
		sendGold(player, profile, -cost, nil, nil)
		logGold(player, profile, -cost, "forge")
	end
	if loc.where == "gear" and loc.heroId == profile.activeHero then
		gearChanged(player)
	end
	markDirty(player, "upgrade")
	fire(upgradedCallbacks, "onUpgraded", player, item)

	analytics(player, "forgeUpgrade", item.il)
	local Analytics = services().AnalyticsService
	if Analytics and Analytics.milestone then
		Analytics.milestone(player, "firstForge")
	end
	return true, nil
end

-- ---------------------------------------------------------------------------------------------
-- [v4] Orbs (10 §3): a purse of crafting orbs. Drops add them; the Forge Craft tab spends them.

local ORB_KEYS: { [string]: boolean } = {}
for _, def in Orbs.List do
	ORB_KEYS[def.key] = true
end
local craftRng = Rng.new(Random.new():NextInteger(1, 2 ^ 31 - 1))

local function sendOrbs(player: Player, profile: Profile, key: string?, delta: number?, x: number?, z: number?)
	StateEvents.send(
		player,
		SE.Orbs,
		{ orbs = table.clone(profile.orbs or {}), key = key, delta = delta, x = x, z = z }
	)
end

function InventoryService.orbCount(player: Player, key: string): number
	local profile = getProfile(player)
	return if profile and profile.orbs then profile.orbs[key] or 0 else 0
end

-- Server-only: LootService drops, rewards. Never callable from a client intent.
function InventoryService.addOrbs(player: Player, key: string, amount: number, reason: string, x: number?, z: number?)
	local profile = getProfile(player)
	if profile == nil or not ORB_KEYS[key] or not Shapes2D.isFiniteNumber(amount) or amount < 1 then
		return
	end
	local purse: { [string]: number } = profile.orbs or {}
	profile.orbs = purse
	local before = purse[key] or 0
	purse[key] = math.min(before + math.floor(amount), Orbs.MaxStack)
	local delta = purse[key] - before
	if delta <= 0 then
		return
	end
	sendOrbs(player, profile, key, delta, x, z)
	markDirty(player, "orbs:" .. reason)
	analytics(player, "orbGained:" .. key, delta)
end

-- Forge Craft: spend one orb on one item (Bag, Stash or worn). Same station rules as Upgrade.
function InventoryService.craft(player: Player, itemId: number, orbKey: string): (boolean, string?)
	local profile = getProfile(player)
	if profile == nil or type(itemId) ~= "number" or type(orbKey) ~= "string" or not ORB_KEYS[orbKey] then
		return false, "unavailable"
	end
	if isKilled("forge") or isKilled("craft") then
		return false, "featureOff"
	end
	if not isUnlocked(player, Orbs.UnlockId) then
		return false, "locked"
	end
	if Orbs.HubOnly and not atStation(player, Protocol.StationId.Forge) then
		return false, "notInHub"
	end
	local purse: { [string]: number } = profile.orbs or {}
	if (purse[orbKey] or 0) < 1 then
		return false, "noOrb"
	end
	local loc = locate(profile, itemId)
	if loc == nil then
		return false, "unavailable"
	end
	local item = loc.item
	-- Work on a copy: the item only changes when the craft succeeds.
	local copy = { b = item.b, r = item.r, il = item.il, s = table.clone(item.s), lp = item.lp }
	local ok, reason = Craft.apply(orbKey, copy, craftRng :: any, Items :: any)
	if not ok then
		return false, if reason == "perfect" then "craftPerfect" else "craftRarity"
	end
	purse[orbKey] -= 1
	if purse[orbKey] <= 0 then
		purse[orbKey] = nil
	end
	profile.orbs = purse
	item.r, item.s = copy.r, copy.s

	StateEvents.send(player, SE.ItemUpgraded, { item = item, cost = 0, free = false, orb = orbKey })
	sendOrbs(player, profile, orbKey, -1, nil, nil)
	if loc.where == "gear" and loc.heroId == profile.activeHero then
		gearChanged(player)
	end
	markDirty(player, "craft")
	analytics(player, "orbCraft:" .. orbKey, item.r)
	return true, nil
end

-- One short toast for an Upgrade that did not happen (Intents have no reply channel).
function InventoryService._explain(player: Player, err: string?)
	if err == "gold" then
		toast(player, "notEnoughGold", Toasts.notEnoughGold)
	elseif err == "maxLevel" then
		toast(player, "maxItemLevel", Toasts.maxItemLevel)
	elseif err == "notInHub" then
		toast(player, "hubOnly", Toasts.hubOnly)
	elseif err == "locked" then
		toast(player, "locked", UIConfig.Errors.locked)
	elseif err == "featureOff" then
		toast(player, "featureOff", Toasts.featureOff)
	elseif err == "noOrb" then
		toast(player, "noOrb", Toasts.noOrb)
	elseif err == "craftRarity" then
		toast(player, "craftRarity", Toasts.craftRarity)
	elseif err == "craftPerfect" then
		toast(player, "craftPerfect", Toasts.craftPerfect)
	end
end

-- ---------------------------------------------------------------------------------------------
-- [v3] Equip Best (GDD 3.1): "One tap wears your best gear."

-- Returns the equipped item ids (empty = nothing better), or nil + an error key.
function InventoryService.equipBest(player: Player): ({ number }?, string?)
	if isKilled("equipBest") then
		return nil, "featureOff"
	end
	local profile = getProfile(player)
	local hero = profile and profile.heroes[profile.activeHero]
	if profile == nil or hero == nil then
		return nil, "unavailable"
	end
	-- The button appears only after the first manual equip (the prologue teaches equipping).
	if not profile.tutorial.equipTaught then
		return nil, "locked"
	end
	local weaponType = heroWeaponType(profile)
	local worn: { [string]: EquipBest.Worn } = {}
	for slot, item in hero.gear do
		worn[slot] = { id = item.id, power = itemPower(item), legendary = item.r >= Protocol.Rarity.Legendary }
	end
	local bag: { EquipBest.Candidate } = {}
	for _, item in profile.bag do
		local base = baseOf(item)
		if base then
			table.insert(bag, {
				id = item.id,
				slot = base.slot,
				power = itemPower(item),
				fits = base.weaponType == nil or base.weaponType == weaponType,
			})
		end
	end
	local unlocked: { [string]: boolean } = {}
	for _, slot in Items.Slots do
		unlocked[slot] = isSlotUnlocked(player, slot)
	end
	local cfg = Items.EquipBest
	local picks = EquipBest.pick(worn, bag, unlocked, Protocol.GearSlots, cfg.minDelta, cfg.keepLegendary)
	local equipped: { number } = {}
	for _, pick in picks do
		-- The normal path: same validation, same events, same callbacks.
		if InventoryService.equip(player, pick.id) then
			table.insert(equipped, pick.id)
		end
	end
	if #equipped == 0 then
		toast(player, "equipBestNone", Toasts.equipBestNone)
	else
		toast(player, "equipBest", Toasts.equipBest)
		markDirty(player, "equipBest")
	end
	analytics(player, "equipBest", #equipped)
	return equipped, nil
end

function InventoryService._equipBestRequest(player: Player): Types.RequestResult
	local ids, err = InventoryService.equipBest(player)
	if ids == nil then
		return { ok = false, err = err }
	end
	return { ok = true, data = { itemIds = ids } }
end

-- ---------------------------------------------------------------------------------------------
-- Callbacks

function InventoryService.onEquipped(fn: EquippedFn): () -> ()
	return subscribe(equippedCallbacks, fn)
end

function InventoryService.onStatsChanged(fn: PlayerFn): () -> ()
	return subscribe(statsCallbacks, fn)
end

function InventoryService.onUpgraded(fn: ItemFn): () -> ()
	return subscribe(upgradedCallbacks, fn)
end

function InventoryService.onLegendaryEquipped(fn: PlayerFn): () -> ()
	return subscribe(legendaryCallbacks, fn)
end

return InventoryService
