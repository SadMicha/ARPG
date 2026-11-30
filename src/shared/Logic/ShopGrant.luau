--!strict
-- What a Shop purchase gives, granted exactly once (07 §4.6, 06 §19.3). ShopService calls grant()
-- from ProcessReceipt / PromptGamePassPurchaseFinished / a Gold purchase, then force-saves and only
-- then answers PurchaseGranted. A duplicate receipt is "duplicate" (answer PurchaseGranted again,
-- change nothing). It only ever grants cosmetics, Stash tabs or the Supporter flag: an item with any
-- key outside the allow-list (e.g. Power, Gold, XP, items, drop rates) is refused. Pure.
--
--   ShopGrant.isSafe(item, allowedKeys, kinds)          -> the item only touches looks/storage/thanks
--   ShopGrant.stashTabs(baseTabs, freeTab, bought)      -> total Stash tabs
--   ShopGrant.canBuy(state, item, maxStashTabs)         -> (ok, err?) "owned" | "maxReached" | "notForSale"
--   ShopGrant.grant(state, item, purchaseId?, rules)    -> (status, result)
--   ShopGrant.equip(cosmetics, id, category, owned)     -> (ok, equippedId?) toggle in its category

local ShopGrant = {}

export type State = {
	cosmetics: { owned: { [string]: boolean }, equipped: { [string]: string } },
	purchases: { stashTabs: number, receiptIds: { string }, supporter: boolean? },
}

export type Rules = {
	maxReceipts: number, -- Config/Shop.MaxReceiptIds
	maxStashTabs: number, -- Config/Shop.Items.stashTab.max
	allowedKeys: { string }, -- Config/Shop.AllowedKeys
	kinds: { string }, -- Config/Shop.Kinds
}

export type Result = {
	cosmetics: { string }, -- newly owned ids
	stashTabs: number, -- bought tabs after the grant
	overMax: boolean, -- a stash-tab receipt arrived at the cap (logged; nothing extra granted)
}

function ShopGrant.isSafe(item: { [string]: any }, allowedKeys: { string }, kinds: { string }): boolean
	for key in item do
		if type(key) ~= "string" or not table.find(allowedKeys, key) then
			return false
		end
	end
	if not table.find(kinds, item.kind) then
		return false
	end
	if item.cosmetics ~= nil then
		if type(item.cosmetics) ~= "table" then
			return false
		end
		for _, id in item.cosmetics do
			if type(id) ~= "string" then
				return false
			end
		end
	end
	return true
end

function ShopGrant.stashTabs(baseTabs: number, freeTab: boolean, bought: number): number
	return baseTabs + (if freeTab then 1 else 0) + math.max(0, math.floor(bought))
end

local function ownsAll(state: State, ids: { string }?): boolean
	if ids == nil or #ids == 0 then
		return false
	end
	for _, id in ids do
		if state.cosmetics.owned[id] ~= true then
			return false
		end
	end
	return true
end

-- Robux items with a 0 id are "not for sale" (not created yet); Gold items need a positive price.
function ShopGrant.canBuy(state: State, item: { [string]: any }, maxStashTabs: number): (boolean, string?)
	local robuxId = item.passId or item.productId
	local sellsForRobux = type(item.robux) == "number" and type(robuxId) == "number" and robuxId ~= 0
	local sellsForGold = type(item.priceGold) == "number" and item.priceGold > 0
	if not sellsForRobux and not sellsForGold then
		return false, "notForSale"
	end
	if item.kind == "pass" then
		if state.purchases.supporter == true then
			return false, "owned"
		end
	elseif item.kind == "stashTab" then
		if state.purchases.stashTabs >= maxStashTabs then
			return false, "maxReached"
		end
	elseif ownsAll(state, item.cosmetics) then
		return false, "owned"
	end
	return true, nil
end

-- status: "granted" | "duplicate" | "refused". purchaseId = Roblox PurchaseId (nil for a Gold buy or
-- a pass grant, which are idempotent by ownership instead).
function ShopGrant.grant(state: State, item: { [string]: any }, purchaseId: string?, rules: Rules): (string, Result)
	local result: Result = { cosmetics = {}, stashTabs = state.purchases.stashTabs, overMax = false }
	local receipts = state.purchases.receiptIds
	if purchaseId ~= nil and table.find(receipts, purchaseId) then
		return "duplicate", result
	end
	if not ShopGrant.isSafe(item, rules.allowedKeys, rules.kinds) then
		return "refused", result
	end

	if item.kind == "pass" then
		state.purchases.supporter = true
	elseif item.kind == "stashTab" then
		if state.purchases.stashTabs < rules.maxStashTabs then
			state.purchases.stashTabs += 1
		else
			result.overMax = true
		end
		result.stashTabs = state.purchases.stashTabs
	end
	for _, id in item.cosmetics or {} do
		if state.cosmetics.owned[id] ~= true then
			state.cosmetics.owned[id] = true
			table.insert(result.cosmetics, id)
		end
	end

	if purchaseId ~= nil then
		table.insert(receipts, purchaseId)
		while #receipts > rules.maxReceipts do
			table.remove(receipts, 1)
		end
	end
	return "granted", result
end

-- Equipping the id already worn in that category takes it off. Returns the id now equipped there.
function ShopGrant.equip(
	cosmetics: { owned: { [string]: boolean }, equipped: { [string]: string } },
	id: string,
	category: string
): (boolean, string?)
	if cosmetics.owned[id] ~= true then
		return false, cosmetics.equipped[category]
	end
	if cosmetics.equipped[category] == id then
		cosmetics.equipped[category] = nil
		return true, nil
	end
	cosmetics.equipped[category] = id
	return true, id
end

return ShopGrant
