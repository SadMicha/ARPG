--!strict
local ShopGrant = require("../../src/shared/Logic/ShopGrant")
local Shop = require("../../src/shared/Config/Shop")
local Items = require("../../src/shared/Config/Items")

local rules = {
	maxReceipts = Shop.MaxReceiptIds,
	maxStashTabs = Shop.Items.stashTab.max,
	allowedKeys = Shop.AllowedKeys,
	kinds = Shop.Kinds,
}

local function newState(): any
	return {
		cosmetics = { owned = {}, equipped = {} },
		purchases = { stashTabs = 0, receiptIds = {}, supporter = false },
	}
end

-- Shop items as they would be once their Robux ids exist.
local function forSale(item: any): any
	local copy = table.clone(item)
	if copy.productId == 0 then
		copy.productId = 123
	end
	if copy.passId == 0 then
		copy.passId = 456
	end
	return copy
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local items = Shop.Items :: any

	describe("ShopGrant", function()
		it("grants a receipt exactly once", function()
			local state = newState()
			local status, result = ShopGrant.grant(state, items.skinBrannSunforged, "P-1", rules)
			expect(status).toBe("granted")
			expect(result.cosmetics).toEqual({ "skinBrannSunforged" })
			expect(state.cosmetics.owned.skinBrannSunforged).toBe(true)
			local again = ShopGrant.grant(state, items.skinBrannSunforged, "P-1", rules)
			expect(again).toBe("duplicate")
			expect(#state.purchases.receiptIds).toBe(1)
		end)

		it("stacks Stash tabs up to the max and counts the free tab", function()
			local state = newState()
			for i = 1, 5 do
				local _, result = ShopGrant.grant(state, items.stashTab, "T-" .. i, rules)
				expect(result.overMax).toBe(i > rules.maxStashTabs)
			end
			expect(state.purchases.stashTabs).toBe(rules.maxStashTabs)
			expect(ShopGrant.stashTabs(Items.StashBaseTabs, true, state.purchases.stashTabs)).toBe(7)
			expect(ShopGrant.stashTabs(Items.StashBaseTabs, false, 0)).toBe(2)
			expect(select(2, ShopGrant.canBuy(state, forSale(items.stashTab), rules.maxStashTabs))).toBe("maxReached")
		end)

		it("grants the Supporter pass looks and flag", function()
			local state = newState()
			expect(ShopGrant.grant(state, items.supporter, nil, rules)).toBe("granted")
			expect(state.purchases.supporter).toBe(true)
			expect(state.cosmetics.owned.spotlightGold).toBe(true)
			expect(select(2, ShopGrant.canBuy(state, forSale(items.supporter), 4))).toBe("owned")
		end)

		it("refuses anything that is not a look, storage or the pass", function()
			local state = newState()
			local evil = { id = "x", kind = "cosmetic", name = "Power Up", power = 500, order = 1 }
			expect(ShopGrant.isSafe(evil, Shop.AllowedKeys, Shop.Kinds)).toBe(false)
			expect(ShopGrant.grant(state, evil, "P-9", rules)).toBe("refused")
			expect(#state.purchases.receiptIds).toBe(0)
			local gold = { id = "g", kind = "gold", name = "Gold pile", order = 1 }
			expect(ShopGrant.isSafe(gold, Shop.AllowedKeys, Shop.Kinds)).toBe(false)
		end)

		it("keeps only the last MaxReceiptIds receipts", function()
			local state = newState()
			for i = 1, rules.maxReceipts + 5 do
				ShopGrant.grant(state, items.emoteWave, "R-" .. i, rules)
			end
			expect(#state.purchases.receiptIds).toBe(rules.maxReceipts)
			expect(state.purchases.receiptIds[1]).toBe("R-6")
		end)

		it("does not sell items whose Robux id is still 0", function()
			local state = newState()
			expect(select(2, ShopGrant.canBuy(state, items.skinMoxClockwork, 4))).toBe("notForSale")
			expect((ShopGrant.canBuy(state, forSale(items.skinMoxClockwork), 4))).toBe(true)
			expect((ShopGrant.canBuy(state, items.glowSeafoam, 4))).toBe(true) -- Gold price
		end)

		it("equips owned looks into their category and toggles them off", function()
			local c = { owned = { glowStarlight = true }, equipped = {} }
			expect((ShopGrant.equip(c, "glowSeafoam", "glow"))).toBe(false)
			local ok, now = ShopGrant.equip(c, "glowStarlight", "glow")
			expect(ok).toBe(true)
			expect(now).toBe("glowStarlight")
			local ok2, off = ShopGrant.equip(c, "glowStarlight", "glow")
			expect(ok2).toBe(true)
			expect(off).toBe(nil)
			expect(c.equipped.glow).toBe(nil)
		end)
	end)
end
