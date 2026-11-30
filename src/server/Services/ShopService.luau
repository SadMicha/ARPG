--!strict
-- Shop, Supporter pass and cosmetics (07 §4; docs/tech/ARCHITECTURE.md §5.20).
-- One sentence: Robux and Gold buy looks, Stash tabs and a thank-you pass, never strength; every
-- grant goes through Logic/ShopGrant (idempotent by PurchaseId or ownership) and a Robux grant is
-- only confirmed to Roblox after the save that holds it succeeded.
--
--   ShopService.ownsCosmetic(player, id)            -> boolean
--   ShopService.grantCosmetic(player, id, reason)   -> boolean (gifts, milestones, badge, premium)
--   ShopService.isSupporter(player)                 -> boolean
--   ShopService.onGranted(fn(player, itemId))       -> disconnect fn (shop items only)
--   ShopService.robuxAllowed(player)                -> boolean (PolicyService; [gap] not in contract)
--
-- The only module that touches MarketplaceService. Prompts come from the SERVER and only while the
-- player stands in the hub (never in a run, a Floor or a boss). Ids 0 = not created yet: the item
-- is "not for sale" and MarketplaceService is never called with it.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Shop = require(Shared.Config.Shop)
local UIConfig = require(Shared.Config.UI)
local ShopGrant = require(Shared.Logic.ShopGrant)
local Trove = require(Shared.Util.Trove)

local SE = Protocol.StateEvent
local RK = Protocol.RequestKind
local Attr = Protocol.PlayerAttr
local KILL_KEY = "shop"

-- Not in Config: how long a receipt waits for the buyer's profile (Roblox retries later anyway),
-- ownership-check retries and the per-player prompt cooldown (double taps open one prompt).
local RECEIPT_PROFILE_WAIT_SECONDS = 20
local OWNERSHIP_RETRIES = 3
local PROMPT_COOLDOWN_SECONDS = 2

type Item = { [string]: any }

local ShopService = {}

local registry: Types.Registry
local trove = Trove.new()

local RULES: ShopGrant.Rules = {
	maxReceipts = Shop.MaxReceiptIds,
	maxStashTabs = Shop.Items.stashTab.max,
	allowedKeys = Shop.AllowedKeys,
	kinds = Shop.Kinds,
}

local items: { [string]: Item } = Shop.Items :: any
local cosmeticsDef: { [string]: { [string]: any } } = Shop.Cosmetics :: any
local byProductId: { [number]: Item } = {}
local supporterItem: Item = items.supporter

-- Per session (never saved): pass ownership checks, policy, prompt pacing.
local passOwned: { [Player]: boolean } = {}
local robuxOk: { [Player]: boolean } = {}
local lastPrompt: { [Player]: number } = {}
-- Receipts granted in memory whose save has not succeeded yet (per buyer, PurchaseId -> true). A
-- retry of one of these must save first; answering PurchaseGranted for it early could lose a paid
-- item. Keyed by player so PlayerRemoving clears it (a re-delivery elsewhere starts fresh).
local unsavedReceipts: { [Player]: { [string]: boolean } } = {}
local grantedListeners: { [number]: (Player, string) -> () } = {}
local nextListenerId = 0

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function getProfile(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player, reason: string)
	local Data = svc("DataService")
	if Data then
		Data.markDirty(player, reason)
	end
end

local function forceSave(player: Player): boolean
	local Data = svc("DataService")
	if Data == nil then
		return false
	end
	local ok, saved = pcall(Data.forceSave, player, "purchase")
	return ok and saved == true
end

local function isKilled(): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled(KILL_KEY) == true
end

local function stateOf(profile: Types.Profile): ShopGrant.State
	return { cosmetics = profile.cosmetics, purchases = profile.purchases } :: any
end

local function toast(player: Player, key: string)
	local text = (UIConfig.Toasts :: any)[key]
	if text then
		StateEvents.send(player, SE.Toast, { key = key, text = text })
	end
end

local function analytics(player: Player, name: string, value: number?)
	local Analytics = svc("AnalyticsService")
	if Analytics and Analytics.event then
		Analytics.event(player, name, value)
	end
end

local function robuxIdOf(item: Item): number
	local id = item.passId or item.productId
	return if type(id) == "number" then id else 0
end

local function isRobuxItem(item: Item): boolean
	return type(item.robux) == "number" and not (type(item.priceGold) == "number" and item.priceGold > 0)
end

---------------------------------------------------------------------------------------------
-- What other players see

local function setAttrs(player: Player)
	local profile = getProfile(player)
	if profile == nil then
		return
	end
	local eq = profile.cosmetics.equipped
	player:SetAttribute(Attr.Supporter, profile.purchases.supporter == true)
	player:SetAttribute(Attr.Nameplate, eq.nameplate or "")
	player:SetAttribute(Attr.Title, eq.title or "")
	player:SetAttribute(Attr.Skin, eq["skin:" .. profile.activeHero] or "")
	player:SetAttribute(Attr.Glow, eq.glow or "")
	player:SetAttribute(Attr.Back, eq.back or "")
	player:SetAttribute(Attr.Follower, eq.follower or "")
	player:SetAttribute(Attr.Emote, eq.emote or "")
end

local function sendCosmetics(player: Player, profile: Types.Profile)
	StateEvents.send(player, SE.CosmeticsChanged, {
		owned = table.clone(profile.cosmetics.owned),
		equipped = table.clone(profile.cosmetics.equipped),
		-- The Supporter pass changes this flag (buy or refund): the client mirror needs it too.
		supporter = profile.purchases.supporter == true,
	})
end

local function fireGranted(player: Player, itemId: string)
	for _, fn in grantedListeners do
		xpcall(fn, function(err: unknown)
			warn("[ShopService] onGranted callback error:", err, debug.traceback())
		end, player, itemId)
	end
end

-- After a grant has landed (and, for Robux, been saved): tell the player and peers.
local function announce(player: Player, profile: Types.Profile, item: Item, result: ShopGrant.Result)
	StateEvents.send(player, SE.ShopGranted, {
		itemId = item.id,
		cosmetics = result.cosmetics,
		stashTabs = if item.kind == "stashTab" then result.stashTabs else nil,
	})
	sendCosmetics(player, profile)
	setAttrs(player)
	if item.kind == "stashTab" then
		local Inventory = svc("InventoryService")
		if Inventory and Inventory.addStashTab then
			-- purchases.stashTabs is already bumped by ShopGrant; this sends StashTabs + the toast.
			Inventory.addStashTab(player, "bought")
		end
	else
		toast(player, "shopGranted")
	end
	fireGranted(player, item.id)
end

---------------------------------------------------------------------------------------------
-- PolicyService: Robux items stay hidden where paid items are not allowed

local function checkPolicy(player: Player): boolean
	local cached = robuxOk[player]
	if cached ~= nil then
		return cached
	end
	local ok, info = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
	if not ok or type(info) ~= "table" then
		-- Unknown = hidden for now (fail closed); the next shop request asks again.
		player:SetAttribute(Attr.ShopRobux, false)
		return false
	end
	-- Our items are fixed looks, never random, so ArePaidRandomItemsRestricted does not apply. Players
	-- under China policies get no Robux catalog (Gold looks stay).
	local allowed = (info :: any).IsSubjectToChinaPolicies ~= true
	robuxOk[player] = allowed
	player:SetAttribute(Attr.ShopRobux, allowed)
	return allowed
end

---------------------------------------------------------------------------------------------
-- Supporter of the Light (Game Pass) and the Premium nameplate

local function ownsPassAsync(player: Player, passId: number): boolean?
	for attempt = 1, OWNERSHIP_RETRIES do
		local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, passId)
		if ok then
			return owns == true
		end
		if attempt < OWNERSHIP_RETRIES then
			task.wait(attempt)
		end
	end
	return nil -- could not tell
end

local function grantSupporter(player: Player, save: boolean)
	local profile = getProfile(player)
	if profile == nil then
		return
	end
	local status, result = ShopGrant.grant(stateOf(profile), supporterItem, nil, RULES)
	if status ~= "granted" then
		warn("[ShopService] supporter grant", status)
		return
	end
	markDirty(player, "purchase")
	if save then
		forceSave(player)
	end
	-- An already-supporter re-check grants nothing new: stay quiet then.
	if #result.cosmetics > 0 then
		announce(player, profile, supporterItem, result)
		analytics(player, "supporter")
	else
		setAttrs(player)
	end
end

-- A refunded pass loses ownership on Roblox's side; the thank-you goes with it.
local function revokeSupporter(player: Player, profile: Types.Profile)
	profile.purchases.supporter = false
	for _, id in supporterItem.cosmetics :: { string } do
		profile.cosmetics.owned[id] = nil
		local def = cosmeticsDef[id]
		if def and profile.cosmetics.equipped[def.category] == id then
			profile.cosmetics.equipped[def.category] = nil
		end
	end
	markDirty(player, "purchase")
	sendCosmetics(player, profile)
	setAttrs(player)
end

local function checkPass(player: Player)
	local passId = robuxIdOf(supporterItem)
	if passId == 0 then
		return
	end
	local owns = ownsPassAsync(player, passId)
	if owns == nil or player.Parent ~= Players then
		return
	end
	passOwned[player] = owns
	local profile = getProfile(player)
	if profile == nil then
		return
	end
	if owns then
		grantSupporter(player, false)
	elseif profile.purchases.supporter == true then
		revokeSupporter(player, profile)
	end
end

local function onPassPromptFinished(player: Player, passId: number, purchased: boolean)
	if not purchased or passId == 0 or passId ~= robuxIdOf(supporterItem) then
		return
	end
	-- Verify with Roblox; this server-side event cannot be faked by the client, so a check that
	-- merely errors still honors the purchase.
	local owns = ownsPassAsync(player, passId)
	if owns == false then
		warn("[ShopService] pass purchase reported but not owned:", player.UserId)
		return
	end
	passOwned[player] = true
	grantSupporter(player, true)
end

local function checkPremium(player: Player)
	local profile = getProfile(player)
	if profile == nil or player.MembershipType ~= Enum.MembershipType.Premium then
		return
	end
	if profile.purchases.premiumPerk ~= true then
		profile.purchases.premiumPerk = true
		ShopService.grantCosmetic(player, Shop.PremiumPerk, "premium")
		markDirty(player, "cosmetic")
	end
end

---------------------------------------------------------------------------------------------
-- Developer products (ProcessReceipt)

local function processReceipt(receipt: { [string]: any }): Enum.ProductPurchaseDecision
	local item = byProductId[receipt.ProductId]
	local purchaseId = tostring(receipt.PurchaseId)
	if item == nil then
		warn("[ShopService] receipt for an unknown product:", receipt.ProductId)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if player == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- granted on their next visit
	end
	local Data = svc("DataService")
	local profile: Types.Profile? = if Data and Data.waitForProfile
		then Data.waitForProfile(player, RECEIPT_PROFILE_WAIT_SECONDS)
		else getProfile(player)
	if profile == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	-- After a teleport hand-off nothing more is saved here: leave the receipt for the destination
	-- server and never touch the in-memory profile (it would be granted but never written).
	if Data and Data.isHandedOff and Data.isHandedOff(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local unsaved = unsavedReceipts[player]
	if unsaved == nil then
		unsaved = {}
		unsavedReceipts[player] = unsaved
	end
	local status, result = ShopGrant.grant(stateOf(profile), item, purchaseId, RULES)
	if status == "refused" then
		warn("[ShopService] refused unsafe item", item.id)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if status == "duplicate" then
		if not unsaved[purchaseId] then
			return Enum.ProductPurchaseDecision.PurchaseGranted -- saved earlier: nothing to do
		end
		-- Granted in this session but the save failed: try the save again before confirming.
		if not forceSave(player) then
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		unsaved[purchaseId] = nil
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	if result.overMax then
		warn("[ShopService] stash tab receipt at the cap:", player.UserId, purchaseId)
	end
	unsaved[purchaseId] = true
	markDirty(player, "purchase")
	if not forceSave(player) then
		-- The grant stays in memory; Roblox retries and the retry saves (see "duplicate").
		warn("[ShopService] purchase save failed; will retry:", purchaseId)
		announce(player, profile, item, result)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	unsaved[purchaseId] = nil
	announce(player, profile, item, result)
	analytics(player, "purchase:" .. tostring(item.id), receipt.CurrencySpent)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

---------------------------------------------------------------------------------------------
-- Requests

local function inHub(player: Player): boolean
	local Hub = svc("HubService")
	return Hub ~= nil and Hub.isInHub(player) == true
end

local function isUnlocked(player: Player): boolean
	local Prog = svc("ProgressionService")
	return Prog ~= nil and Prog.isUnlocked(player, Shop.UnlockId) == true
end

local function buyWithGold(player: Player, profile: Types.Profile, item: Item): Types.RequestResult
	if not ShopGrant.isSafe(item, RULES.allowedKeys, RULES.kinds) then
		return { ok = false, err = "notForSale" }
	end
	local Inventory = svc("InventoryService")
	if Inventory == nil or not Inventory.spendGold(player, item.priceGold, "shop") then
		return { ok = false, err = "notEnoughGold" }
	end
	local status, result = ShopGrant.grant(stateOf(profile), item, nil, RULES)
	if status ~= "granted" then
		Inventory.addGold(player, item.priceGold, "refund")
		return { ok = false, err = "unavailable" }
	end
	markDirty(player, "purchase")
	announce(player, profile, item, result)
	analytics(player, "goldLook:" .. tostring(item.id), item.priceGold)
	return { ok = true, data = { prompted = false } }
end

local function promptRobux(player: Player, item: Item): Types.RequestResult
	if not checkPolicy(player) then
		return { ok = false, err = "notForSale" }
	end
	local now = os.clock()
	if now - (lastPrompt[player] or -math.huge) < PROMPT_COOLDOWN_SECONDS then
		return { ok = false, err = "busy" }
	end
	lastPrompt[player] = now
	local id = robuxIdOf(item)
	if item.kind == "pass" then
		if passOwned[player] == true then
			-- Owned on Roblox but the flag is missing here (bought elsewhere): grant, no prompt.
			task.spawn(grantSupporter, player, true)
			return { ok = true, data = { prompted = false } }
		end
		local ok, err = pcall(MarketplaceService.PromptGamePassPurchase, MarketplaceService, player, id)
		if not ok then
			warn("[ShopService] pass prompt failed:", err)
			return { ok = false, err = "unavailable" }
		end
	else
		local ok, err = pcall(MarketplaceService.PromptProductPurchase, MarketplaceService, player, id)
		if not ok then
			warn("[ShopService] product prompt failed:", err)
			return { ok = false, err = "unavailable" }
		end
	end
	return { ok = true, data = { prompted = true } }
end

local function onBuy(player: Player, arg: any): Types.RequestResult
	if isKilled() then
		return { ok = false, err = "featureOff" }
	end
	if type(arg) ~= "string" then
		return { ok = false, err = "badArgs" }
	end
	local item = items[arg]
	if item == nil then
		return { ok = false, err = "notForSale" }
	end
	if not isUnlocked(player) then
		return { ok = false, err = "locked" }
	end
	if not inHub(player) then
		return { ok = false, err = "notInHub" }
	end
	local profile = getProfile(player)
	if profile == nil then
		return { ok = false, err = "unavailable" }
	end
	local ok, err = ShopGrant.canBuy(stateOf(profile), item, RULES.maxStashTabs)
	if not ok then
		return { ok = false, err = err }
	end
	if isRobuxItem(item) then
		return promptRobux(player, item)
	end
	return buyWithGold(player, profile, item)
end

local function onEquip(player: Player, arg: any): Types.RequestResult
	if isKilled() then
		return { ok = false, err = "featureOff" }
	end
	if type(arg) ~= "string" then
		return { ok = false, err = "badArgs" }
	end
	local def = cosmeticsDef[arg]
	if def == nil then
		return { ok = false, err = "badArgs" }
	end
	if not inHub(player) then
		return { ok = false, err = "notInHub" }
	end
	local profile = getProfile(player)
	if profile == nil then
		return { ok = false, err = "unavailable" }
	end
	local ok, equipped = ShopGrant.equip(profile.cosmetics :: any, arg, def.category)
	if not ok then
		return { ok = false, err = "locked" }
	end
	markDirty(player, "cosmetic")
	sendCosmetics(player, profile)
	setAttrs(player)
	if equipped ~= nil then
		toast(player, "cosmeticEquipped")
	end
	return { ok = true, data = { category = def.category, equipped = equipped } }
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ShopService.Init(reg: Types.Registry)
	registry = reg
	for id, item in items do
		if not ShopGrant.isSafe(item, Shop.AllowedKeys, Shop.Kinds) then
			warn("[ShopService] unsafe Shop item (never sold):", id)
		elseif item.kind ~= "pass" and type(item.productId) == "number" and item.productId ~= 0 then
			byProductId[item.productId] = item
		end
	end
end

local function onProfileLoaded(player: Player, _profile: Types.Profile)
	setAttrs(player)
	task.spawn(function()
		checkPremium(player)
		checkPass(player)
		checkPolicy(player)
	end)
end

function ShopService.Start()
	-- Set once, here only (ARCHITECTURE §0: the only MarketplaceService user).
	MarketplaceService.ProcessReceipt = processReceipt :: any
	trove:Connect(MarketplaceService.PromptGamePassPurchaseFinished, onPassPromptFinished)

	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onRequest(RK.BuyCosmetic, onBuy)
		AntiCheat.onRequest(RK.EquipCosmetic, onEquip)
	else
		warn("[ShopService] AntiCheatService missing: shop requests not registered")
	end

	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		trove:Add(Data.onProfileLoaded(onProfileLoaded))
	end

	local Prog = svc("ProgressionService")
	if Prog and Prog.onHeroSwitched then
		trove:Add(Prog.onHeroSwitched(function(player: Player, _heroId: string)
			setAttrs(player)
		end))
	end

	trove:Connect(Players.PlayerMembershipChanged, function(player: Player)
		task.spawn(checkPremium, player)
	end)

	trove:Connect(Players.PlayerRemoving, function(player: Player)
		passOwned[player] = nil
		robuxOk[player] = nil
		lastPrompt[player] = nil
		unsavedReceipts[player] = nil
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function ShopService.ownsCosmetic(player: Player, id: string): boolean
	local profile = getProfile(player)
	return profile ~= nil and profile.cosmetics.owned[id] == true
end

-- Free looks (gifts, milestones, the level badge, Premium, Founder). Idempotent: owning it already
-- returns true and sends nothing.
function ShopService.grantCosmetic(player: Player, id: string, reason: string): boolean
	if type(id) ~= "string" or cosmeticsDef[id] == nil then
		warn("[ShopService] grantCosmetic: unknown cosmetic", id, reason)
		return false
	end
	local profile = getProfile(player)
	if profile == nil then
		return false
	end
	if profile.cosmetics.owned[id] == true then
		return true
	end
	local look: Item = { id = id, kind = "cosmetic", cosmetics = { id } }
	local status = ShopGrant.grant(stateOf(profile), look, nil, RULES)
	if status ~= "granted" then
		return false
	end
	markDirty(player, "cosmetic")
	sendCosmetics(player, profile)
	analytics(player, "cosmetic:" .. tostring(reason))
	return true
end

function ShopService.isSupporter(player: Player): boolean
	local profile = getProfile(player)
	return profile ~= nil and profile.purchases.supporter == true
end

function ShopService.robuxAllowed(player: Player): boolean
	return robuxOk[player] == true
end

function ShopService.onGranted(fn: (Player, string) -> ()): () -> ()
	nextListenerId += 1
	local id = nextListenerId
	grantedListeners[id] = fn
	return function()
		grantedListeners[id] = nil
	end
end

return ShopService
