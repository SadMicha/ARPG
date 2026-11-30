--!strict
-- Daily Goals (04 §6; docs/tech/ARCHITECTURE.md §5.18).
-- One sentence: from L10 every player gets 3 small goals per UTC day on the Board, gameplay hooks
-- move their counters, and finished goals are claimed at the Board for Gold + an item.
--
--   DailyService.report(player, key, amount)   Protocol.DailyKey counter; ignored before L10
--   DailyService.refresh(player)               UTC rollover check (load, L10, hub arrival, every minute)
--   DailyService.welcomeState(player)          [v3] Welcome Gifts view (nil before L11)
--
-- [v3] Welcome Gifts (07 §2.3): from L11 one gift per UTC day played, 7 in all, tomorrow's always
-- previewed; Request ClaimWelcomeGift in the hub. Double Goals (LiveConfig doubleGoals) multiplies
-- Daily Goal rewards. Kill switches: "daily" (Goal claims), "welcomeGifts".
--
-- Logic/DailyGoals does the day math and banking (3 days, max 9 waiting); this module only feeds
-- it, rewards claims and tells the client. Counters arrive from:
--   swarmerKill, eliteKill  EntityService.onDied (here: everyone of the run in the enemy's room)
--   forgeUpgrade            InventoryService.onUpgraded (here)
--   chestOpened             LootService.dropChest (calls report itself)
--   bossKill, bonusCleared  ZoneService (calls report itself)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Daily = require(Shared.Config.Daily)
local Enemies = require(Shared.Config.Enemies)
local Loot = require(Shared.Config.Loot)
local UIConfig = require(Shared.Config.UI)
local WelcomeGiftsCfg = require(Shared.Config.WelcomeGifts)
local DailyGoals = require(Shared.Logic.DailyGoals)
local WelcomeGifts = require(Shared.Logic.WelcomeGifts)
local LootRoll = require(Shared.Logic.LootRoll)
local Rng = require(Shared.Logic.Rng)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Trove = require(Shared.Util.Trove)

local SE = Protocol.StateEvent
local DailyKey = Protocol.DailyKey

-- Not in Config: how often every online player is checked for the 00:00 UTC rollover (contract:
-- "every minute") and the seed multiplier the contract fixes for a stable pick per (user, day).
local ROLLOVER_CHECK_SECONDS = 60
local PICK_SEED_MULT = 7919
local SWARMER_ARCHETYPE = "Swarmer"
local DAILY_KILL = "daily"
local WELCOME_KILL = "welcomeGifts"

local DailyService = {}

local registry: Types.Registry
local trove = Trove.new()
-- Whether this server already sent the full goal list to the player (ClientState needs one
-- DailyGoals event per session for bonusReady, even when nothing rolled over).
local sentOnce: { [Player]: boolean } = {}
-- [v3] The UTC day of the last WelcomeGift event per player: a new day means a new gift to show.
local welcomeSentDay: { [Player]: number } = {}

local RULES: DailyGoals.Rules = {
	perDay = Daily.GoalsPerDay,
	bankDays = Daily.BankDays,
	maxWaiting = Daily.MaxWaiting,
}

local VALID_KEYS: { [string]: boolean } = {}
for _, key in DailyKey :: { [string]: string } do
	VALID_KEYS[key] = true
end

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function getProfile(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player)
	local Data = svc("DataService")
	if Data then
		Data.markDirty(player, "daily")
	end
end

local function isUnlocked(player: Player): boolean
	local Prog = svc("ProgressionService")
	return Prog ~= nil and Prog.isUnlocked(player, Daily.UnlockId) == true
end

local function heroLevel(player: Player): number
	local Prog = svc("ProgressionService")
	return if Prog then math.max(1, Prog.getLevel(player)) else 1
end

local function toast(player: Player, key: string, text: string)
	StateEvents.send(player, SE.Toast, { key = key, text = text })
end

local function liveService(): any
	return svc("LiveConfigService")
end

local function isKilled(feature: string): boolean
	local Live = liveService()
	return Live ~= nil and Live.isKilled(feature) == true
end

-- Double Goals (LiveConfig doubleGoals): 1 when off.
local function rewardMult(): number
	local Live = liveService()
	local mult = if Live and Live.dailyRewardMult then Live.dailyRewardMult() else 1
	return if type(mult) == "number" and mult >= 1 then mult else 1
end

local function today(): number
	return DailyGoals.dayNumber(os.time(), Daily.SecondsPerDay)
end

local function goalsCfg(): { [string]: DailyGoals.GoalCfg }
	return Daily.Goals :: any
end

-- Seeded by (userId, day): a rejoin or another server issues exactly the same goals.
local function pickerFor(player: Player): (number) -> { string }
	local userId = math.abs(player.UserId)
	return function(day: number): { string }
		local rng = Rng.new(userId * PICK_SEED_MULT + day)
		return DailyGoals.pickForDay(rng :: any, Daily.Pool, Daily.GoalsPerDay)
	end
end

local function sendGoals(player: Player, daily: Types.DailySave)
	local goals: { Types.DailyGoalSave } = table.create(#daily.goals)
	for i, g in daily.goals do
		goals[i] = { id = g.id, progress = g.progress, claimed = g.claimed, issuedDay = g.issuedDay }
	end
	StateEvents.send(player, SE.DailyGoals, {
		day = daily.day,
		goals = goals,
		bonusReady = #DailyGoals.bonusReadyDays(daily :: any, Daily.GoalsPerDay),
	})
	sentOnce[player] = true
end

-- Rolls the day over if needed; returns the save only when the player has Daily Goals.
local function ensureFresh(player: Player): Types.DailySave?
	local profile = getProfile(player)
	if profile == nil or not isUnlocked(player) then
		return nil
	end
	local daily = profile.daily
	if DailyGoals.refresh(daily :: any, today(), RULES, pickerFor(player)) then
		markDirty(player)
		sendGoals(player, daily)
	end
	return daily
end

local function analytics(player: Player, name: string)
	local Analytics = svc("AnalyticsService")
	if Analytics and Analytics.event then
		Analytics.event(player, name)
	end
end

---------------------------------------------------------------------------------------------
-- Claims (Intent ClaimDaily, at the Board)

local function grant(player: Player, rarity: number, level: number): number?
	local LootSvc = svc("LootService")
	if LootSvc == nil or LootSvc.grantItem == nil then
		return nil
	end
	local item = LootSvc.grantItem(player, rarity, level, "daily")
	return if item then item.id else nil
end

local function addGold(player: Player, amount: number)
	local Inventory = svc("InventoryService")
	if Inventory and amount > 0 then
		Inventory.addGold(player, amount, "daily")
	end
end

local function claimGoal(player: Player, daily: Types.DailySave, index: number)
	if not DailyGoals.claim(daily :: any, index, goalsCfg()) then
		return
	end
	local level = heroLevel(player)
	local reward = Daily.Reward
	local mult = rewardMult()
	local gold = math.floor((reward.goldBase + reward.goldPerLevel * level) * mult)
	addGold(player, gold)
	local itemId = grant(player, reward.itemRarity, level)
	for _ = 2, math.floor(mult) do
		grant(player, reward.itemRarity, level) -- Double Goals: one more item per whole multiple
	end
	StateEvents.send(player, SE.DailyClaimed, { index = index, gold = gold, itemId = itemId })
	markDirty(player)
	sendGoals(player, daily)
	analytics(player, "dailyClaim")
end

local function claimBonus(player: Player, daily: Types.DailySave)
	local day = DailyGoals.claimBonus(daily :: any, Daily.GoalsPerDay)
	if day == nil then
		return
	end
	local level = heroLevel(player)
	local chest = Daily.BonusChest
	local mult = rewardMult()
	local firstItemId: number? = nil
	for _ = 1, chest.items * math.floor(mult) do
		local id = grant(player, chest.itemRarity, level)
		firstItemId = firstItemId or id
	end
	local pile = (Loot.Gold :: any)[chest.gold] or Loot.Gold.big
	local rng = Rng.new(math.abs(player.UserId) + os.time())
	local gold = math.floor(LootRoll.goldAmount(rng :: any, pile, level, Loot.GoldJitter) * mult)
	addGold(player, gold)
	StateEvents.send(player, SE.DailyClaimed, { index = 0, gold = gold, itemId = firstItemId })
	markDirty(player)
	sendGoals(player, daily)
	analytics(player, "dailyClaim")
end

local function onClaimIntent(player: Player, arg: any)
	if type(arg) ~= "number" or arg ~= math.floor(arg) or arg < 0 or arg > Daily.MaxWaiting then
		return
	end
	if not isUnlocked(player) then
		return
	end
	if isKilled(DAILY_KILL) then
		toast(player, "featureOff", UIConfig.Toasts.featureOff)
		return
	end
	local Hub = svc("HubService")
	if Hub == nil or not Hub.isAtStation(player, Protocol.StationId.Board) then
		toast(player, "hubOnly", UIConfig.Toasts.hubOnly)
		return
	end
	-- Claims after midnight act on the new day's list (indices the client saw may have moved;
	-- the fresh DailyGoals event fixes the client and the claim simply fails if it no longer fits).
	local daily = ensureFresh(player)
	if daily == nil then
		return
	end
	if arg == 0 then
		claimBonus(player, daily)
	else
		claimGoal(player, daily, arg)
	end
end

---------------------------------------------------------------------------------------------
-- [v3] Welcome Gifts (Request ClaimWelcomeGift, hub gift box)

local function welcomeToday(): number
	return WelcomeGifts.dayNumber(os.time(), WelcomeGiftsCfg.SecondsPerDay)
end

local function welcomeUnlocked(player: Player): boolean
	local Prog = svc("ProgressionService")
	return Prog ~= nil and Prog.isUnlocked(player, WelcomeGiftsCfg.UnlockId) == true
end

local function welcomeView(player: Player): WelcomeGifts.View?
	local profile = getProfile(player)
	if profile == nil or profile.welcome == nil or not welcomeUnlocked(player) then
		return nil
	end
	return WelcomeGifts.state(profile.welcome :: any, welcomeToday(), WelcomeGiftsCfg.Days)
end

local function sendWelcome(player: Player, gotIndex: number?)
	local view = welcomeView(player)
	if view == nil then
		return
	end
	StateEvents.send(player, SE.WelcomeGift, {
		claimed = view.claimed,
		canClaim = view.canClaim,
		today = view.today,
		tomorrow = view.tomorrow,
		done = view.done,
		gotIndex = gotIndex,
	})
	welcomeSentDay[player] = welcomeToday()
end

-- Gives gift `index`; returns false when a part could not be granted (logged, never retried: the
-- day is already counted, and a half gift beats a gift that can be claimed twice).
local function giveGift(player: Player, index: number): boolean
	local gift = WelcomeGiftsCfg.Gifts[index]
	if gift == nil then
		return false
	end
	local ok = true
	if gift.kind == "gold" then
		local Inventory = svc("InventoryService")
		if Inventory and gift.amount then
			Inventory.addGold(player, gift.amount, "gift")
		else
			ok = false
		end
	elseif gift.kind == "item" then
		local LootSvc = svc("LootService")
		local Inventory = svc("InventoryService")
		local slot = if Inventory and Inventory.weakestSlot then Inventory.weakestSlot(player) else nil
		local item = if LootSvc and LootSvc.grantItem
			then LootSvc.grantItem(player, gift.rarity or 3, heroLevel(player), "gift", slot)
			else nil
		ok = item ~= nil
	elseif gift.kind == "cosmetic" then
		local ShopSvc = svc("ShopService")
		local ids: { string } = gift.ids or {}
		for _, id in ids do
			if ShopSvc == nil or not ShopSvc.grantCosmetic(player, id, "gift") then
				ok = false
			end
		end
	end
	if not ok then
		warn("[DailyService] Welcome Gift", index, "partly failed for", player.UserId)
	end
	return ok
end

local function onClaimWelcome(player: Player, _arg: any): Types.RequestResult
	if isKilled(WELCOME_KILL) then
		return { ok = false, err = "featureOff" }
	end
	if not welcomeUnlocked(player) then
		return { ok = false, err = "locked" }
	end
	local Hub = svc("HubService")
	if Hub == nil or not Hub.isInHub(player) then
		return { ok = false, err = "notInHub" }
	end
	local profile = getProfile(player)
	local save = profile and profile.welcome
	if save == nil then
		return { ok = false, err = "unavailable" }
	end
	local index = WelcomeGifts.claim(save :: any, welcomeToday(), WelcomeGiftsCfg.Days)
	if index == nil then
		return { ok = false, err = "alreadyClaimed" }
	end
	giveGift(player, index)
	local Data = svc("DataService")
	if Data then
		Data.markDirty(player, "welcome")
	end
	sendWelcome(player, index)
	toast(player, "welcomeGift", UIConfig.Toasts.welcomeGift)
	analytics(player, "welcomeGift" .. index)
	return { ok = true, data = { index = index, gift = WelcomeGiftsCfg.Gifts[index] } }
end

-- Load, L11 and every rollover: one event per new UTC day (and the first one per session).
local function refreshWelcome(player: Player)
	if isKilled(WELCOME_KILL) then
		return
	end
	if welcomeSentDay[player] ~= welcomeToday() then
		sendWelcome(player, nil)
	end
end

---------------------------------------------------------------------------------------------
-- Gameplay hooks

local killers: { Player } = {}

local function onEnemyDied(record: Types.EnemyRecord, killer: Player?)
	if record.ownerUserId ~= nil then
		return -- a summon broke
	end
	local def = (Enemies :: any)[record.key]
	local swarmer = def ~= nil and def.archetype == SWARMER_ARCHETYPE
	if not swarmer and not record.elite then
		return
	end
	-- Everyone of the run standing in the enemy's room shares the kill ("party play only speeds
	-- goals up", 04 §6); a run's live room id never matches another run's room.
	table.clear(killers)
	local Entity = svc("EntityService")
	if Entity and Entity.audience then
		local ok, list = pcall(Entity.audience, record.roomId)
		if ok and type(list) == "table" then
			for _, p in list do
				table.insert(killers, p)
			end
		end
	end
	if killer and not table.find(killers, killer) then
		table.insert(killers, killer)
	end
	for _, p in killers do
		if swarmer then
			DailyService.report(p, DailyKey.SwarmerKill, 1)
		end
		if record.elite then
			DailyService.report(p, DailyKey.EliteKill, 1)
		end
	end
	table.clear(killers)
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function DailyService.Init(reg: Types.Registry)
	registry = reg
end

function DailyService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onIntent(Protocol.IntentAction.ClaimDaily, onClaimIntent)
		AntiCheat.onRequest(Protocol.RequestKind.ClaimWelcomeGift, onClaimWelcome)
	else
		warn("[DailyService] AntiCheatService missing: ClaimDaily / ClaimWelcomeGift not registered")
	end

	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		trove:Add(Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			task.defer(DailyService.refresh, player)
		end))
	end

	local Prog = svc("ProgressionService")
	if Prog and Prog.onLevelUp then
		trove:Add(Prog.onLevelUp(function(player: Player, _level: number, unlocks: { string })
			if
				type(unlocks) == "table"
				and (table.find(unlocks, Daily.UnlockId) or table.find(unlocks, WelcomeGiftsCfg.UnlockId))
			then
				task.defer(DailyService.refresh, player)
			end
		end))
	end

	local Entity = svc("EntityService")
	if Entity and Entity.onDied then
		trove:Add(Entity.onDied(onEnemyDied))
	end

	local Inventory = svc("InventoryService")
	if Inventory and Inventory.onUpgraded then
		trove:Add(Inventory.onUpgraded(function(player: Player, _item: Types.Item)
			DailyService.report(player, DailyKey.ForgeUpgrade, 1)
		end))
	end

	trove:Connect(Players.PlayerRemoving, function(player: Player)
		sentOnce[player] = nil
		welcomeSentDay[player] = nil
	end)

	-- A kill switch flipped back on: show the gift box again at once.
	local Live = liveService()
	if Live and Live.onChanged then
		trove:Add(Live.onChanged(function(_cfg: { [string]: any })
			if isKilled(WELCOME_KILL) then
				return
			end
			for _, p in Players:GetPlayers() do
				if welcomeSentDay[p] == nil then
					task.spawn(refreshWelcome, p)
				end
			end
		end))
	end

	-- 00:00 UTC rollover for players who stay online across midnight.
	local acc = 0
	trove:Connect(RunService.Heartbeat, function(dt: number)
		acc += dt
		if acc < ROLLOVER_CHECK_SECONDS then
			return
		end
		acc = 0
		for _, p in Players:GetPlayers() do
			task.spawn(DailyService.refresh, p)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function DailyService.refresh(player: Player)
	if player.Parent ~= Players then
		return
	end
	local daily = ensureFresh(player)
	if daily and not sentOnce[player] then
		sendGoals(player, daily)
	end
	refreshWelcome(player)
end

function DailyService.welcomeState(player: Player): { [string]: any }?
	local view = welcomeView(player)
	return view :: any
end

function DailyService.report(player: Player, key: string, amount: number)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
		return
	end
	if type(key) ~= "string" or not VALID_KEYS[key] then
		return
	end
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local daily = ensureFresh(player)
	if daily == nil then
		return -- before L10 (or no profile): nothing is counted
	end
	local cfg = goalsCfg()
	local moved = DailyGoals.report(daily :: any, key, math.floor(amount + 0.5), cfg)
	if #moved == 0 then
		return
	end
	markDirty(player)
	for _, index in moved do
		local g = daily.goals[index]
		local target = cfg[g.id].target
		StateEvents.send(player, SE.DailyProgress, { index = index, progress = g.progress, target = target })
		if g.progress >= target then
			-- report() only moves goals below target, so this fires once per goal.
			toast(player, "dailyDone", UIConfig.Toasts.dailyDone)
		end
	end
end

return DailyService
