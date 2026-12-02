--!strict
-- Every uploaded asset id lives here (06 §9.5); code never hard-codes ids elsewhere.
-- 0 = "not uploaded yet": callers must skip it gracefully (use AssetIds.content, which
-- returns nil for 0). Unset images fall back to text glyphs (client UI/Glyphs, Widgets.setIcon)
-- and unset sounds to silence. SFX come from Roblox-licensed libraries (source on each line);
-- icons are built by scripts/icons/recolor_pack.py from the dobo_ui Fantasy RPG UI pack (crown and
-- lantern: own art in assets/icons/_own). Music stays 0 until the original tracks exist (06 §11).

local AssetIds = {
	Sounds = {
		-- Hits (06 §12): impact + material layer
		HitCrystal = 9114596112, -- PSE "Glass Clinks 11"
		HitWood = 9120897139, -- PSE "Wood Impact 7"
		HitGoo = 9113663566, -- PSE "Cake Wet Splats 4"
		-- Brann (cast + impact per skill)
		HammerSwingCast = 9120728815, -- PSE "Whoosh Heavy Punches 1"
		HammerSwingImpact = 9113496956, -- PSE "Body Hit Comic 1"
		LeapSlamCast = 9114890978, -- PSE "Jump Swish 1"
		LeapSlamImpact = 9113535217, -- PSE "Body Slam Low End Thump 2"
		AnvilDropCast = 9113445305, -- PSE "Blacksmith Anvil Hammer Hits 1"
		AnvilDropImpact = 9125362690, -- PSE "Anvil Hits Ringing Metal Clinks Some Muted 3"
		SpinningStormCast = 9119705704, -- PSE "Swish Spin 1" (2.4 s)
		SpinningStormImpact = 9119072660, -- PSE "Shield Clang As Hit Metal Sword Hubcap 1"
		-- Mox
		BoltWrenchCast = 9118046636, -- PSE "Ratchet Wrench Gear Winding 5"
		BoltWrenchImpact = 9116896865, -- PSE "Metal Thunk 21"
		TurretPopCast = 9113537815, -- PSE "Boink Wet Suction Pop Blip Hollow 3"
		TurretShot = 9114277757, -- PSE "Electric Zaps 12"
		MagnetMinePull = 9120061266, -- PSE "Time Wave Ripple Slow 2"
		MagnetMineBoom = 9113263649, -- PSE "Balloon Pop 3"
		MegaGizmoCast = 9125822176, -- PSE "Robot Ratchet Metal Movement Transformation"
		MegaGizmoStomp = 9125819216, -- PSE "Robot Impact Miscellaneous Metal Clangs"
		GizmoBeep = 9118272119, -- PSE "Robot Kalimba Technical Beep And Borps 11"
		GizmoRebuild = 9125822328, -- PSE "Robot Ratchet Metal Movement Transformation" (short take)
		Dodge = 9119741493, -- PSE "Swoosh Pack High End Multiple Variations 8"
		PerfectDodge = 9116394545, -- PSE "Magic Glows Soft Clusters Of Chiming Hits 1"
		-- Enemy telegraphs (Danger group)
		TelegraphWhoom = 9126087850, -- PSE "Synth Whomp Boomy Pulsing Various Versions 1"
		TelegraphHiss = 9125805579, -- PSE "Rising Whoosh Hissing Build Up Ascending Swoosh"
		BossRoar = 9113636490, -- PSE "Bull Monster Groan 1"
		ChargeRumble = 9118748998, -- PSE "Rumble Deep Whomping Swells Light Crackle 2" (2.4 s); Charger / Old Thornhorn rush
		BomberFuse = 9119165650, -- PSE "Sizzle Short And Explosive Sear 4"
		SpawnerPulse = 9119879867, -- PSE "Synth Whomps 9"
		CrystalCrash = 9125869504, -- PSE "Rock Cracks Rock Hitting Rock Impact Debris"; Thornhorn hits a crystal rock (dizzy)
		-- Loot (one per rarity, rising)
		LootCommon = 9119802022, -- PSE "Synth Chime Single Synth Tone 2"
		LootMagic = 9126073001, -- PSE "Synth Sparkle Tone High Pitch Bell Tone Ding"
		LootRare = 9116394876, -- PSE "Magic Glows Soft Clusters Of Chiming Hits 2"
		LootLegendary = 9116384485, -- PSE "Magic Burst 1" (3.2 s)
		Coin = 9113849651, -- PSE "Coin Throws 3"
		Orb = 9112751731, -- PSE "Bubble Bloop High Pitched Cute 6"
		LegendaryMoment = 1840076509, -- APM sting "Through the Roof (sting)"
		ChestOpen = 9120873624, -- PSE "Wooden Chest Open Close Cedar Box 5" (2.1 s)
		CrystalSmash = 9114865628, -- PSE "Ice Hammer Hitting Large Chunks 10"
		-- UI
		UIClick = 15675032796, -- Roblox "Roblox_UI_Small_Click"
		UIConfirm = 17208204604, -- Roblox "Roblox GUI - Bubble"
		UIInvalid = 17208353912, -- Roblox "Roblox GUI - Negative"
		CooldownReady = 9119802009, -- PSE "Synth Chime Single Synth Tone 3"
		LevelUp = 1836462014, -- APM sting "Action Kids Sting"
		Unlock = 15675043410, -- Roblox "Roblox_UI_Tonal_Stinger"
		Heartbeat = 9113042060, -- PSE "Acoustic Whomps 6"
		SparkCardFlip = 9114035710, -- PSE "Deck Of Cards 9"
		ForgeUpgrade = 9113133597, -- PSE "Anvil Hits Ringing Metal Clinks Blacksmith 6"
		StashMove = 15675037413, -- Roblox "Roblox_UI_Paper_Swipe"
		PartyInvite = 17208361335, -- Roblox "Roblox GUI - Notification High"
		PartyReady = 17208396156, -- Roblox "Roblox GUI - Select"
		CountdownTick = 9114071134, -- PSE "Dial Switch Twisting Sharp Ticking 79"
		QuickChat = 17208399163, -- Roblox "Roblox GUI - Send"
		Revive = 9116421015, -- PSE "Magic Transformation 1"
		DailyDone = 9045807588, -- APM sting "Some Happy for Ya (sting a)"
		Portal = 9125646918, -- PSE "Magic Whooshes Pass Bys Metallic Shimmering"
		LumiChirp = 9114279576, -- PSE "Electronic Beeps Alien Birds Chirps 5"
		-- [v3] Vela
		QuickShotCast = 9113167619, -- PSE "Arrow Pass Bys 12"
		QuickShotImpact = 9113161857, -- PSE "Arrow In And Hit 19"
		StarBoltCast = 9126076030, -- PSE "Synth Sparkle Tone High Pitch Tone Burst"
		ArrowRainCast = 9125363711, -- PSE "Arrow Pass Bys Zooming Past Distant Landing" (2.3 s)
		ArrowRainTick = 9113162981, -- PSE "Arrow In And Hit 6"
		HopBackCast = 9113070119, -- PSE "Air Fingers Short Swooshing Bursts 2"
		ConstellationCast = 9125644410, -- PSE "Magic Twirling Small High Pitch Spinning Chime" (2.1 s)
		ConstellationBeam = 9120124213, -- PSE "Tonal Ring Whoosh Glassy Wavering Hum 5"
		-- [v3] Coralcrest, Prism Climb, Beta systems
		HitShell = 9113957594, -- PSE "Crab Claw Smaller Snaps Plasticky 1"
		TideWarn = 9120622233, -- PSE "Waves Small To Med 6" (2.2 s); Queen Clatterclaw's tide (Danger group)
		TideSplash = 9117823374, -- PSE "Pool Jumps Splashes Water Impact Swimming 4" (2.3 s)
		PoolSplash = 9125703162, -- PSE "Mud Puddle Splash Shallow Water Impacts"; stepping into a tide pool
		BubblePop = 9112872239, -- PSE "Small Bubbles Water Surface Float Up Pop 5"
		CrackOpen = 9118582938, -- PSE "Rock Crack Crackling Debris Splattering 1" (2.3 s); ending scene / climb crack
		TwistReveal = 9126072453, -- PSE "Synth Sparkle Tone High Pitch Bell Tone Burst"
		FloorClear = 9045807759, -- APM sting "Some Happy for Ya (sting b)"
		LanternOn = 9120191671, -- PSE "Torch Lighter 1"
		LootSweep = 15675046931, -- Roblox "Roblox_UI_Sweep"
		EquipBest = 17208323435, -- Roblox "Roblox GUI - Equip"
		GiftOpen = 9117220674, -- PSE "Paper Handling 2"
		ShopBuy = 17208380755, -- Roblox "Roblox GUI - Purchase"
		StageSpotlight = 9119717523, -- PSE "Switch Click On Or Off Toggle Button 2"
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
		-- [v3]
		CoralcrestExplore = 0,
		CoralcrestFight = 0,
	},
	Ambience = {
		SunfallCove = 0,
		LumenSquare = 0,
		Glimmerwood = 0,
		Coralcrest = 0, -- [v3] waves + gulls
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
		-- [v3]
		VelaIdle = 0,
		VelaWalk = 0,
		VelaShoot = 0,
		VelaHop = 0,
		EmoteWave = 0,
		EmoteSpin = 0,
	},
	-- Skinned enemy meshes, keyed by Config/Enemies key (scripts/models -> FBX -> Open Cloud). Loaded
	-- by the server (ModelService) into ReplicatedStorage.EnemyModels; enemies without one keep
	-- their code-built rig (EntityRenderer).
	Models = {
		acornBeetle = 119883556210716, -- ENM_Swarmer_Glimmerwood (Swarmer rig, 11 bones)
	},
	-- Biome prop kits (scripts/models/<biome>_kit.py -> export_kit.py): one Model of PRP_* meshes
	-- sharing one palette texture. ModelService loads them into ServerStorage.WorldKits.
	Kits = {
		Glimmerwood = 96136793520841, -- KIT_Glimmerwood (16 props)
	},
	Images = {
		TexGrass = 98519056278443, -- scripts/ui/tex_grass.html: seamless grass overlay for floors
		LoadingScreen = 0,
		ParticleDot = 0,
		ParticleStar = 0,
		ParticleShard = 0,
		ParticleRing = 0,
		IconBag = 127165265258117,
		IconCrown = 102034174965216,
		IconLock = 95918496810689,
		IconGold = 138397556468710,
		IconPower = 98566064028092,
		-- Alpha
		LumiPortrait = 0,
		IconFlag = 104913591350151, -- party leader
		IconSpark = 93647600261181, -- spark badge on skill buttons
		IconMap = 116706161319460,
		IconHero = 71927012955719,
		IconStash = 88625034339203,
		IconBoard = 129142296524765,
		IconForge = 130155178619564,
		IconShop = 101297635067540,
		IconDaily = 74028303751725, -- Daily Goals quest banner
		IconChat = 112309908867849,
		ChatHelp = 123925621295139,
		ChatGo = 111428181043044,
		ChatWait = 132743282109892,
		ChatNice = 127948396715659,
		ChatThanks = 95558077473813,
		ChatBoss = 98436207787553,
		-- Emoji replacements (UI/Glyphs.ImageKey; art: scripts/icons/recolor_pack.py)
		IconMedal2 = 122774350577689,
		IconMedal3 = 107625051388444,
		IconCheck = 99638608875731,
		IconUnlock = 98361143590058,
		IconHeart = 126488844428416,
		IconPortal = 106091128905059,
		IconSparkle = 127522941323901,
		IconParty = 85644388085427,
		IconSettings = 139388890999993,
		IconSword = 91745008441567,
		IconGem = 79966327591551,
		IconHand = 117304191114511,
		IconArrowLeft = 83721167974052,
		IconArrowRight = 118655769009450,
		IconHelmet = 134946053768953,
		IconArmor = 130991742487199,
		IconGloves = 113566126297437,
		IconBoots = 117340990907301,
		IconAmulet = 131171397466405,
		CatOutfit = 94389497698188,
		CatEmote = 83030051117206,
		CatNameplate = 129529748502270,
		CatTitle = 98008821146655,
		CatBack = 104036511411723,
		CatFrame = 115715784047181,
		CatFollower = 98369969341912,
		CatSpotlight = 71685753167337,
		CatBadge = 107325424947722,
		SkillHammer = 74819824348674,
		SkillLeap = 80370427886097,
		SkillAnvil = 87088008718849,
		SkillStorm = 80925908773299,
		SkillWrench = 110059507745284,
		SkillTurret = 90660944466988,
		SkillMine = 70907623313942,
		SkillGizmo = 134813111377841,
		SkillBow = 121803891660092,
		SkillRain = 133694545466089,
		SkillHop = 103005732509755,
		SkillStars = 73628015931414,
		SkillDodge = 80292763339622,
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
		-- [v3] Vela Spark cards
		SparkSplitShot = 0,
		SparkThroughShot = 0,
		SparkLongRain = 0,
		SparkStickyRain = 0,
		SparkDecoy = 0,
		SparkDoubleHop = 0,
		SparkBigSky = 0,
		SparkHuntersMark = 0,
		SparkFasterCount = 0,
		SparkStarBurst = 0,
		-- [v3] Beta UI
		BiomeCoralcrest = 0,
		BiomePrismClimb = 0,
		IconLantern = 110380154342012,
		IconGift = 77128515444225,
		IconTrophy = 93923536285194, -- leaderboard, 1st place
		IconCrack = 95201688719633, -- Prism Climb pin on the Map
		IconEquipBest = 70997534092873,
		IconRobux = 0,
		OrbStar = 117669493609725, -- [v4] Gemini set sheet A (docs/art/icon-prompts.md)
		RiftShard = 137688934933480, -- [v4] Gemini set sheet A (docs/art/icon-prompts.md)
		OrbSwirl = 129797730825805, -- [v4] Gemini set sheet A (docs/art/icon-prompts.md)
		OrbPrism = 87154303468444, -- [v4] Gemini set sheet A (docs/art/icon-prompts.md)
		OrbBloom = 71282836247135, -- [v4] Gemini set sheet A (docs/art/icon-prompts.md)
		IconFounder = 86200436835135,
		IconBeta = 0,
		TwistBigOnes = 83251084647986,
		TwistZoomies = 118303485400402,
		TwistPopcorn = 123455594369347,
		GiftGold = 0,
		GiftItem = 0,
		-- [v3] cosmetic icons (Config/Shop.Cosmetics *.icon)
		CosSkinBrann = 0,
		CosSkinMox = 0,
		CosSkinVela = 0,
		CosGlowStarlight = 0,
		CosGlowSeafoam = 0,
		CosGlowSunbeam = 0,
		CosEmoteWave = 0,
		CosEmoteSpin = 0,
		CosNameplate = 0,
		CosKite = 0,
		CosTitle = 0,
		CosFrame = 0,
		CosSprite = 0,
		CosSpotlight = 0,
		CosBadge = 0,
		-- UI 9-slice / tile pieces (scripts/ui/slices.js -> render.py --slices; layout in UI/Slices)
		UiToyTint = 78763850692264,
		UiToyTop = 135730221511882,
		UiToyBase = 117063734425735,
		UiWinFrame = 139025268878230,
		UiWinBody = 114426447931103,
		UiWinBand = 93069014205977,
		UiWinTop = 137068719538225,
		UiTileTint = 91569107339122,
		UiTileTop = 113616666782737,
		UiWell = 125929426416886,
		UiStripes = 118689342451963,
		UiChecker = 114564416056133,
		UiStitch = 73435880742589,
		UiCloseX = 133404756623885,
	},
	-- [Arcade UI] Icon slots for the kit (UI_STYLE §4): one per Glyphs.ActionIcon key. 0 = show the
	-- emoji from client UI/Glyphs; an uploaded illustrated icon replaces it with no code change.
	-- Filled from the Gemini icon set (docs/art/icon-prompts.md) to match the painted reference icons.
	Icons = {
		attack = 0,
		skill1 = 0,
		skill2 = 0,
		super = 0,
		dodge = 80292763339622, -- Images.SkillDodge
		bag = 127165265258117, -- Images.IconBag
		move = 0,
		tap = 0,
		equip = 127522941323901, -- Images.IconSparkle
		crown = 102034174965216, -- Images.IconCrown
		portal = 106091128905059, -- Images.IconPortal
		unlock = 98361143590058, -- Images.IconUnlock
		lock = 95918496810689, -- Images.IconLock
		power = 98566064028092, -- Images.IconPower
		gold = 138397556468710, -- Images.IconGold
		heart = 126488844428416, -- Images.IconHeart
		boss = 0,
		info = 112309908867849, -- Images.IconChat
		spark = 93647600261181, -- Images.IconSpark
		flag = 104913591350151, -- Images.IconFlag
		ring = 0,
		map = 116706161319460, -- Images.IconMap
		hero = 71927012955719, -- Images.IconHero
		forge = 130155178619564, -- Images.IconForge
		stash = 88625034339203, -- Images.IconStash
		board = 129142296524765, -- Images.IconBoard
		shop = 101297635067540, -- Images.IconShop
		daily = 74028303751725, -- Images.IconDaily
		lumi = 127522941323901, -- Images.IconSparkle
		lantern = 110380154342012, -- Images.IconLantern
		trophy = 93923536285194, -- Images.IconTrophy
		gift = 77128515444225, -- Images.IconGift
		equipBest = 70997534092873, -- Images.IconEquipBest
		crack = 95201688719633, -- Images.IconCrack
		star = 0,
		starEmpty = 0,
		clock = 0,
		founder = 86200436835135, -- Images.IconFounder
		close = 0,
		check = 99638608875731, -- Images.IconCheck
		question = 0,
		alert = 0,
		hourglass = 0,
		quests = 129142296524765, -- Images.IconBoard
		party = 85644388085427, -- Images.IconParty
		leaderboard = 93923536285194, -- Images.IconTrophy
		settings = 139388890999993, -- Images.IconSettings
		adventure = 91745008441567, -- Images.IconSword
		sparks = 93647600261181, -- Images.IconSpark
		potion = 0,
		chest = 88625034339203, -- Images.IconStash
		skull = 0,
		floor = 0,
		room = 0,
		-- v2 kit (UI_STYLE §4): coin and gear slot icons
		coin = 138397556468710, -- Images.IconGold
		weapon = 91745008441567, -- Images.IconSword
		helmet = 134946053768953, -- Images.IconHelmet
		armor = 130991742487199, -- Images.IconArmor
		gloves = 113566126297437, -- Images.IconGloves
		boots = 117340990907301, -- Images.IconBoots
		charm = 131171397466405, -- Images.IconAmulet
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
