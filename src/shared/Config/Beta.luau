--!strict
-- Beta flags (ROADMAP §3, DECISIONS C1) [v3]. Public open Beta with a "Beta" label; every Beta player
-- keeps a Founder nameplate after the launch wipe. Zero requires.

local Beta = {
	IsBeta = true, -- shows Label on the HUD corner and the loading screen
	Label = "Beta",
	FounderGrant = true, -- DataService: any Beta login sets profile.founder + owns FounderCosmetic
	FounderCosmetic = "nameplateFounder", -- Config/Shop.Cosmetics id
	-- The launch wipe starts a new PlayerData store; this separate store remembers Founders so the
	-- launch build can grant the nameplate again (DataService writes userId -> true once).
	FounderStoreName = "Founders_v1",
	WipeAtLaunch = true,
	FounderToast = "Founder nameplate unlocked!",
}

return Beta
