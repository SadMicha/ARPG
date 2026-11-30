--!strict
-- Lumi, the only named guide (04 §5). One line per moment, <= 12 words, skippable by moving.
-- Hub prompts that are onboarding beats stay <= 8 words (05 §2). Boss name cards are 2 s with a
-- funny subtitle. StateEvent LumiLine { key, text } carries these. Zero requires.

local Lumi = {
	Name = "Lumi",
	PortraitImage = "LumiPortrait", -- Assets/AssetIds.Images key
	ChirpSound = "LumiChirp", -- Assets/AssetIds.Sounds key
	MaxWords = 12,
	PromptMaxWords = 8,

	-- Before each zone (shown on ZoneStart).
	Zones = {
		gw1 = "The forest lanterns went dark. Let's light them up!",
		gw2 = "Grumpy mushrooms are puffing spores everywhere. Pop them!",
		gw3 = "Old Thornhorn is stomping the glade. Calm him down!",
		-- [v3] Coralcrest Shores
		cc1 = "The crabs are grumpy. Find out why!",
		cc2 = "Something big is puffing in the caves. Careful!",
		cc3 = "The Queen rules the lagoon. Watch the tide!",
	},
	-- [v3] Before every Prism Climb Floor (ZoneStart on a climb run). The unlock line is
	-- Hub.climbOpen and plays once, after the ending scene.
	ClimbFloor = "Higher! Watch the Twist.",

	-- Hub moments (05 §3, 04 §10). Keys are stable; texts may change.
	Hub = {
		firstArrival = "Tap the Map to adventure!",
		firstMap = "Tap the glowing zone!",
		followPath = "Follow the golden path!",
		partyUnlocked = "Play with friends here!",
		dailyUnlocked = "Daily Goals = bonus loot!",
		forgeUnlocked = "Forge unlocked! Make gear stronger.",
		sparkReady = "Pick one upgrade!",
		secondHero = "Try another hero at the Hero station!",
		islandHealed = "Glimmerwood glows again! The Prism shines brighter!",
		welcomeBack = "Welcome back, Shardbearer!",
		-- [v3]
		coralcrestOpen = "A new island! Coralcrest Shores is waiting.",
		storyEnd = "The Prism shines again... but look at that crack!",
		climbOpen = "The crack is open. Climb!",
		lantern = "Take my lantern. You can do it!",
		giftReady = "A gift for you! Tap the box.",
		shopOpen = "Fresh looks at the Shop!",
		equipBest = "Tap Equip Best to wear your best gear!",
	},

	-- Boss name cards: 2 s, name + subtitle (04 §5).
	BossCards = {
		bristleback = "Very Bristly, Very Grumpy",
		puffcapMother = "Queen of Sneezy Spores",
		thornhorn = "Grumpiest Antlers in the Woods",
		crackshell = "Crabbiest Crab on the Beach",
		-- [v3]
		sirPinchington = "Knight of the Pointiest Pinch",
		grandPuffer = "Very Puffy, Very Grumpy",
		queenClatterclaw = "Ruler of Very Loud Shells",
		keeperThornhorn = "Cracked and Extra Cranky",
		keeperClatterclaw = "Cracked and Extra Loud",
	},
	NameCardSeconds = 2,
}

return Lumi
