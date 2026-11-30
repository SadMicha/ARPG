--!strict
-- Every uploaded asset id lives here (06 §9.5); code never hard-codes ids elsewhere.
-- 0 = "not uploaded yet": callers must skip it gracefully (use AssetIds.content, which
-- returns nil for 0). No external assets exist yet, so everything is 0; UI falls back to text
-- glyphs (client UI/Glyphs) and audio to silence.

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
		-- Mox
		BoltWrenchCast = 0,
		BoltWrenchImpact = 0,
		TurretPopCast = 0,
		TurretShot = 0,
		MagnetMinePull = 0,
		MagnetMineBoom = 0,
		MegaGizmoCast = 0,
		MegaGizmoStomp = 0,
		GizmoBeep = 0,
		GizmoRebuild = 0,
		Dodge = 0,
		PerfectDodge = 0,
		-- Enemy telegraphs (Danger group)
		TelegraphWhoom = 0,
		TelegraphHiss = 0,
		BossRoar = 0,
		ChargeRumble = 0, -- Charger / Old Thornhorn rush
		BomberFuse = 0,
		SpawnerPulse = 0,
		CrystalCrash = 0, -- Thornhorn hits a crystal rock (dizzy)
		-- Loot (one per rarity, rising)
		LootCommon = 0,
		LootMagic = 0,
		LootRare = 0,
		LootLegendary = 0,
		Coin = 0,
		Orb = 0,
		LegendaryMoment = 0,
		ChestOpen = 0,
		CrystalSmash = 0,
		-- UI
		UIClick = 0,
		UIConfirm = 0,
		UIInvalid = 0,
		CooldownReady = 0,
		LevelUp = 0,
		Unlock = 0,
		Heartbeat = 0,
		SparkCardFlip = 0,
		ForgeUpgrade = 0,
		StashMove = 0,
		PartyInvite = 0,
		PartyReady = 0,
		CountdownTick = 0,
		QuickChat = 0,
		Revive = 0,
		DailyDone = 0,
		Portal = 0,
		LumiChirp = 0,
		-- Barks
		BarkHuh = 0,
		BarkHup = 0,
		BarkTada = 0,
	},
	Music = {
		SunfallCoveExplore = 0,
		SunfallCoveFight = 0,
		LumenSquareExplore = 0,
		GlimmerwoodExplore = 0,
		GlimmerwoodFight = 0,
		BossTheme = 0,
	},
	Ambience = {
		SunfallCove = 0,
		LumenSquare = 0,
		Glimmerwood = 0,
	},
	-- Brann animations (R6 joint names). 0 = not uploaded: HeroAnimator falls back to a procedural
	-- limb swing and bob driven by Humanoid.MoveDirection.
	Animations = {
		BrannIdle = 0,
		BrannWalk = 0,
		BrannSwing = 0,
		MoxIdle = 0,
		MoxWalk = 0,
		MoxThrow = 0,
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
		-- Alpha
		LumiPortrait = 0,
		IconFlag = 0, -- party leader
		IconSpark = 0, -- spark badge on skill buttons
		IconMap = 0,
		IconHero = 0,
		IconStash = 0,
		IconBoard = 0,
		IconForge = 0,
		IconShop = 0,
		IconDaily = 0,
		IconChat = 0,
		ChatHelp = 0,
		ChatGo = 0,
		ChatWait = 0,
		ChatNice = 0,
		ChatThanks = 0,
		ChatBoss = 0,
		BiomeGlimmerwood = 0, -- teleport screen image
		-- Spark card icons (Config/Sparks *.icon)
		SparkFullSpin = 0,
		SparkHeavyThird = 0,
		SparkDoubleLeap = 0,
		SparkBigCrater = 0,
		SparkTripleDrop = 0,
		SparkAnvilWall = 0,
		SparkLongSpin = 0,
		SparkBigFinish = 0,
		SparkThorny = 0,
		SparkSecondWind = 0,
		SparkSuperBounce = 0,
		SparkBoomerang = 0,
		SparkTurretParty = 0,
		SparkZapTurret = 0,
		SparkTwoMines = 0,
		SparkSuperMagnet = 0,
		SparkLongMega = 0,
		SparkStunStomp = 0,
		SparkBodyguard = 0,
		SparkFixItBeam = 0,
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
