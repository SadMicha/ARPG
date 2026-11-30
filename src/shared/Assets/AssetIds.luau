--!strict
-- Every uploaded asset id lives here (06 §9.5); code never hard-codes ids elsewhere.
-- 0 = "not uploaded yet": callers must skip it gracefully (use AssetIds.content, which
-- returns nil for 0). No external assets exist yet, so everything is 0 for the MVP.

local AssetIds = {
	Sounds = {
		-- Hits (06 §12): impact + material layer
		HitCrystal = 0,
		HitWood = 0,
		HitGoo = 0,
		-- Brann (cast + impact per skill)
		HammerSwingCast = 0,
		HammerSwingImpact = 0,
		LeapSlamCast = 0,
		LeapSlamImpact = 0,
		AnvilDropCast = 0,
		AnvilDropImpact = 0,
		SpinningStormCast = 0,
		SpinningStormImpact = 0,
		Dodge = 0,
		PerfectDodge = 0,
		-- Enemy telegraphs (Danger group)
		TelegraphWhoom = 0,
		TelegraphHiss = 0,
		BossRoar = 0,
		-- Loot (one per rarity, rising)
		LootCommon = 0,
		LootMagic = 0,
		LootRare = 0,
		LootLegendary = 0,
		Coin = 0,
		Orb = 0,
		-- UI
		UIClick = 0,
		UIConfirm = 0,
		UIInvalid = 0,
		CooldownReady = 0,
		LevelUp = 0,
		Unlock = 0,
		Heartbeat = 0,
		-- Barks
		BarkHuh = 0,
		BarkHup = 0,
		BarkTada = 0,
	},
	Music = {
		SunfallCoveExplore = 0,
		SunfallCoveFight = 0,
		LumenSquareExplore = 0,
		BossTheme = 0,
	},
	Ambience = {
		SunfallCove = 0,
		LumenSquare = 0,
	},
	-- Brann animations (R6 joint names). 0 = not uploaded: HeroAnimator falls back to a procedural
	-- limb swing and bob driven by Humanoid.MoveDirection.
	Animations = {
		BrannIdle = 0,
		BrannWalk = 0,
		BrannSwing = 0,
	},
	Images = {
		LoadingScreen = 0,
		ParticleDot = 0,
		ParticleStar = 0,
		ParticleShard = 0,
		ParticleRing = 0,
		IconBag = 0,
		IconCrown = 0,
		IconLock = 0,
		IconGold = 0,
		IconPower = 0,
	},
}

-- "rbxassetid://<id>" or nil when the id is 0 / missing.
function AssetIds.content(id: number?): string?
	if id == nil or id == 0 then
		return nil
	end
	return "rbxassetid://" .. tostring(id)
end

return AssetIds
