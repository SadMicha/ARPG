--!strict
-- Bag (30, account-wide), equip, sell, lock, Gold, stat totals and Power
-- (03 §5-§7, docs/tech/ARCHITECTURE.md §5.2). The profile is the only truth; every change is
-- pushed to the owner as a small StateEvent delta and marked "save soon".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Items = require(Shared.Config.Items)
local Heroes = require(Shared.Config.Heroes)
local Progression = require(Shared.Config.Progression)
local UIConfig = require(Shared.Config.UI)
local Power = require(Shared.Logic.Power)
local LootRoll = require(Shared.Logic.LootRoll)
local Shapes2D = require(Shared.Logic.Shapes2D)

type Item = Types.Item
type Profile = Types.Profile
type PlayerFn = (Player) -> ()
type EquippedFn = (Player, string, Item) -> ()

-- Toast copy lives in Config/UI.Toasts (<= 8 words each).
local Toasts = UIConfig.Toasts
local MAX_GOLD = 1e12 -- far above any honest total; stops a bug from producing inf/NaN Gold

local InventoryService = {}
local registry: Types.Registry

local STAT_COUNT = #Items.Stats

type Cache = { valid: boolean, totals: { number }, gearPower: number }
local caches: { [Player]: Cache } = {}

local equippedCallbacks: { EquippedFn } = {}
local statsCallbacks: { PlayerFn } = {}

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

local function invalidate(player: Player)
	local cache = caches[player]
	if cache then
		cache.valid = false
	end
end

local function getCache(player: Player): Cache
	local cache = caches[player]
	if cache == nil then
		cache = { valid = false, totals = table.create(STAT_COUNT, 0), gearPower = 0 }
		caches[player] = cache
	end
	assert(cache ~= nil, "unreachable")
	if not cache.valid then
		local profile = getProfile(player)
		local hero = profile and profile.heroes[profile.activeHero]
		if hero then
			Power.sumStats(hero.gear, STAT_COUNT, cache.totals)
			-- Gear part only: the level part is added live, so a level-up never reads a stale value.
			cache.gearPower = Power.heroPower(0, 0, hero.gear, Items.PowerWeights, Items.LegendaryPowerBonus)
		else
			for i = 1, STAT_COUNT do
				cache.totals[i] = 0
			end
			cache.gearPower = 0
		end
		-- Only cache real data; before the profile loads every read recomputes.
		cache.valid = hero ~= nil
	end
	return cache
end

local function fireStatsChanged(player: Player)
	for _, fn in table.clone(statsCallbacks) do
		local ok, err = pcall(fn, player)
		if not ok then
			warn("[Inventory] onStatsChanged callback error:", err)
		end
	end
end

local function fireEquipped(player: Player, slot: string, item: Item)
	for _, fn in table.clone(equippedCallbacks) do
		local ok, err = pcall(fn, player, slot, item)
		if not ok then
			warn("[Inventory] onEquipped callback error:", err)
		end
	end
end

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, Protocol.StateEvent.Toast, { key = key, text = text })
end

local function sendGold(player: Player, profile: Profile, delta: number, x: number?, z: number?)
	StateEvents.send(player, Protocol.StateEvent.Gold, { gold = profile.gold, delta = delta, x = x, z = z })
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
		-- Forge Upgrade and Sparks are post-MVP: registered so the intent is consumed, then ignored.
		AntiCheat.onIntent(A.Upgrade, function(_player: Player, _arg: any) end)
		AntiCheat.onIntent(A.ChooseSpark, function(_player: Player, _arg: any) end)
	end

	if s.DataService then
		s.DataService.onProfileLoaded(function(player: Player, _profile: Profile)
			invalidate(player)
		end)
	end
	if s.ProgressionService then
		-- New slots may unlock: isUpgrade answers change, and stat consumers should refresh.
		s.ProgressionService.onLevelUp(function(player: Player, _level: number, _unlocks: { string })
			invalidate(player)
		end)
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

function InventoryService.isUpgrade(player: Player, item: Item): (boolean, number)
	local profile = getProfile(player)
	local base = baseOf(item)
	if profile == nil or base == nil then
		return false, 0
	end
	local hero = profile.heroes[profile.activeHero]
	local worn = hero and hero.gear[base.slot]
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

-- ---------------------------------------------------------------------------------------------
-- Mutations

function InventoryService.addGold(player: Player, amount: number, reason: string, x: number?, z: number?)
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local profile = getProfile(player)
	if profile == nil then
		return
	end
	local delta = math.floor(amount)
	if delta <= 0 then
		return
	end
	creditGold(profile, delta)
	sendGold(player, profile, delta, x, z)
	markDirty(player, "gold:" .. reason)
end

function InventoryService.addItem(player: Player, item: Item, x: number?, z: number?): string
	local profile = getProfile(player)
	if profile == nil or not isValidItem(item) then
		return "sell"
	end
	local isUp, delta = InventoryService.isUpgrade(player, item)
	local bagFull = #profile.bag >= Items.BagSize
	local stashFull = #profile.stash >= Items.StashSize
	local where = LootRoll.placement(item.r, isUp, profile.settings.autoSell, bagFull, stashFull)

	if where == "bag" then
		table.insert(profile.bag, item)
		StateEvents.send(player, Protocol.StateEvent.BagAdded, { item = item, isUpgrade = isUp, delta = delta })
	elseif where == "stash" then
		table.insert(profile.stash, item)
		toast(player, "bagFull", Toasts.bagFull)
	else
		local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
		creditGold(profile, price)
		sendGold(player, profile, price, x, z)
		if bagFull and stashFull and (item.r >= Protocol.Rarity.Rare or isUp) then
			toast(player, "stashFull", Toasts.stashFull)
		end
	end
	markDirty(player, "addItem")
	return where
end

-- Straight to the Stash (Rare+ left behind in a room, 03 §6). Full Stash: sold.
-- `quiet` lets a caller moving several items show the toast once.
function InventoryService.addToStash(player: Player, item: Item, quiet: boolean?): string
	local profile = getProfile(player)
	if profile == nil or not isValidItem(item) then
		return "sell"
	end
	if #profile.stash < Items.StashSize then
		table.insert(profile.stash, item)
		if not quiet then
			toast(player, "leftBehind", Toasts.leftBehind)
		end
		markDirty(player, "stash")
		return "stash"
	end
	local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
	creditGold(profile, price)
	sendGold(player, profile, price, nil, nil)
	toast(player, "stashFull", Toasts.stashFull)
	markDirty(player, "stash")
	return "sell"
end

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

	StateEvents.send(player, Protocol.StateEvent.BagRemoved, { itemId = item.id, reason = "equip" })
	StateEvents.send(player, Protocol.StateEvent.Equipped, {
		slot = slot,
		item = item,
		unequippedId = if old then old.id else nil,
	})
	if old then
		local isUp, delta = InventoryService.isUpgrade(player, old)
		StateEvents.send(player, Protocol.StateEvent.BagAdded, { item = old, isUpgrade = isUp, delta = delta })
	end

	if not profile.tutorial.equipTaught then
		profile.tutorial.equipTaught = true
		local Analytics = services().AnalyticsService
		if Analytics then
			Analytics.funnel(player, Protocol.Funnel.FirstEquip)
		end
	end
	markDirty(player, "equip")

	fireEquipped(player, slot, item)
	fireStatsChanged(player)
	return true, nil
end

function InventoryService.sell(player: Player, itemId: number): (boolean, number)
	local profile = getProfile(player)
	if profile == nil then
		return false, 0
	end
	local Progress = services().ProgressionService
	if Progress == nil or not Progress.isUnlocked(player, "sellJunk") then
		return false, 0
	end
	local index = indexOf(profile.bag, itemId)
	if index == nil then
		return false, 0
	end
	local item = profile.bag[index]
	if item.lk then
		return false, 0
	end
	table.remove(profile.bag, index)
	local price = LootRoll.sellPrice(item.r, item.il, Items.SellPrice)
	creditGold(profile, price)
	StateEvents.send(player, Protocol.StateEvent.BagRemoved, { itemId = itemId, reason = "sell" })
	sendGold(player, profile, price, nil, nil)
	markDirty(player, "sell")
	return true, price
end

function InventoryService.toggleLock(player: Player, itemId: number): boolean
	local profile = getProfile(player)
	if profile == nil then
		return false
	end
	local item: Item? = nil
	local i = indexOf(profile.bag, itemId)
	if i then
		item = profile.bag[i]
	else
		i = indexOf(profile.stash, itemId)
		if i then
			item = profile.stash[i]
		else
			local hero = profile.heroes[profile.activeHero]
			if hero then
				for _, worn in hero.gear do
					if worn.id == itemId then
						item = worn
						break
					end
				end
			end
		end
	end
	if item == nil then
		return false
	end
	local locked = not item.lk
	-- nil instead of false keeps saved items small.
	item.lk = if locked then true else nil
	StateEvents.send(player, Protocol.StateEvent.ItemLocked, { itemId = itemId, locked = locked })
	markDirty(player, "lock")
	return locked
end

-- ---------------------------------------------------------------------------------------------
-- Callbacks

function InventoryService.onEquipped(fn: EquippedFn): () -> ()
	table.insert(equippedCallbacks, fn)
	return function()
		local i = table.find(equippedCallbacks, fn)
		if i then
			table.remove(equippedCallbacks, i)
		end
	end
end

function InventoryService.onStatsChanged(fn: PlayerFn): () -> ()
	table.insert(statsCallbacks, fn)
	return function()
		local i = table.find(statsCallbacks, fn)
		if i then
			table.remove(statsCallbacks, i)
		end
	end
end

return InventoryService
