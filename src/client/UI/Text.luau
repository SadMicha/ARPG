--!strict
-- The one table of player-facing UI words for the client-ui screens (05 §7 "Language": every string
-- short, literal and translatable). The base text is English; Roblox auto-translation is on and
-- translates it for other languages (owner decision 2026-12-02). Static labels keep AutoLocalize on, so Roblox auto-translation
-- swaps them in place; formatted lines ("Floor 7") translate their template first through the
-- player's Translator, then fill in the numbers, so "Floor %d" needs one table entry, not ten.
--
--   Text.get("equipBest")          -> "Equip Best" (translated when a Translator entry exists)
--   Text.f("floor", 7)             -> "Floor 7"
--   Text.tr(Config string)         -> same rule for copy that lives in Config (toasts, Lumi lines)
--
-- Length rule: translations of the English base text can run about 35% longer.
-- Keys in FIT are drawn in fixed-size buttons/chips; Text.check() warns in Studio when the English
-- text × LONGEST_RATIO no longer fits, and Widgets.fit / toyButton shrink text (TextScaled with a
-- size cap) instead of clipping it.

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local LONGEST_RATIO = 1.35 -- the longest common translations run about 35% over English

local S: { [string]: string } = {
	-- Common
	on = "On",
	off = "Off",
	auto = "Auto",
	back = "Back",
	yes = "Yes",
	keep = "Keep",
	sell = "Sell",
	lvN = "Lv %d",
	item = "Item",
	mysteryItem = "Mystery Item",
	wrongHero = "Wrong hero",
	boss = "Boss",

	-- Settings (05 §5.5)
	settings = "Settings",
	tabControls = "Controls",
	tabDisplay = "Display",
	tabAccessibility = "Easy Play",
	tabLoot = "Loot",
	rowButtonSize = "Button size",
	rowButtonOpacity = "Button look",
	rowLeftHanded = "Left-handed",
	rowAutoAttack = "Auto-Attack",
	rowUiScale = "UI size",
	rowNumbers = "Damage numbers",
	rowShake = "Shake",
	rowBatterySaver = "Battery Saver",
	rowAllyVfx = "Friends' effects",
	rowMusic = "Music",
	rowSfx = "Sounds",
	rowUiSounds = "Menu sounds",
	rowColorBlind = "Color help",
	rowReduceFlashes = "Fewer flashes",
	rowSlowMotion = "Slow-mo",
	rowTextSize = "Text size",
	rowAutoSell = "Auto-sell junk",
	rowLootSweep = "Loot Sweep",
	rowGlossary = "ⓘ Word list",
	rowKeys = "Keys",
	valueFull = "Full",
	valueLow = "Low",
	valueAll = "All",
	valueMine = "Mine",
	valueSmall = "Small",
	valueMedium = "Medium",
	valueLarge = "Large",
	valueProtanopia = "Red weak",
	valueDeuteranopia = "Green weak",
	valueTritanopia = "Blue weak",
	rowValue = "%s: %s",
	keysHeader = "Keyboard · Gamepad",
	keyRow = "%s: %s · %s",
	actAttack = "Attack",
	actSkill1 = "Skill 1",
	actSkill2 = "Skill 2",
	actSuper = "Super",
	actDodge = "Dodge",
	actBag = "Bag",
	actMap = "Map",
	roomMap = "Room Map",
	actHero = "Hero",
	footerVersion = "%s · v%d",
	leave = "Leave",

	-- HUD (05 §4)
	adventure = "Adventure!",
	storyHeal = "Story: Heal %s (%d/%d)",
	storyClimb = "Climb the crack! Best: Floor %d",
	storyClimbNew = "Climb the crack!",
	reviveSelf = "Hold on! A friend can help.",
	reviveAlly = "Stand in the cyan ring to help!",
	backIn = "Back in %d…",
	backSoon = "Back in a moment…",
	floor = "Floor %d",
	floorTime = "%d:%02d",
	twist = "Twist!",
	floorCleared = "Floor %d cleared!",
	clearTime = "Time %s",
	bestFloor = "Best: Floor %d",
	onBoard = "On the board!",
	tooFast = "Too fast for the board",
	nextFloor = "Next: Floor %d",
	lantern = "Lantern",
	bagFullBubble = "Bag full",
	sweepCount = "+%d",
	starCount = "Star Count",
	-- Ending scene captions: wordless scene, these are the sound captions (05 §7 "Hearing").
	ending1 = "[The Prism hums]",
	ending2 = "[The sky cracks]",
	ending3 = "[Light pours out]",
	ending4 = "[A new path appears]",
	tip1 = "Green ▲ means better gear!",
	tip2 = "Dodge through red to stay safe.",
	tip3 = "Follow the golden path to the door.",
	tip4 = "Stand in a friend's ring to help them.",
	tip5 = "Lock your favorite items so they stay.",
	tip6 = "Change Sparks anytime in the hub.",
	tip7 = "Equip Best wears your best gear.",
	tip8 = "Lost twice? Lumi lends you a lantern.",

	-- Chunky Arcade screens and HUD tiles (UI_STYLE §5-6, UI_KIT §14)
	claim = "CLAIM!",
	claimAll = "CLAIM ALL",
	claimed = "CLAIMED!",
	open = "OPEN!",
	ready = "Ready!",
	bossFight = "BOSS FIGHT!",
	dayN = "Day %d",
	goldAmount = "%s Gold",
	rarityItem = "%s item",
	goldGain = "+%s Gold!",
	tryAgain = "Try again",
	forge = "Forge",
	goals = "Goals",
	party = "Party",
	shop = "Shop",
	gifts = "Gifts",
	ranks = "Ranks",
	welcomeGifts = "Welcome Gifts",
	dailyGoals = "Daily Goals",
	claimAtBoard = "Claim it at the Board!",
	bonusChest = "Bonus chest!",
	bonusChestN = "Bonus chest x%d!",
	today = "Today",
	stillWaiting = "Still waiting",
	goalsEveryDay = "New goals come every day!",
	buy = "BUY",
	wear = "Wear",
	takeOff = "Take off",
	yoursToWear = "Yours to wear!",
	owned = "Owned ✓",
	soon = "Soon",
	yourLooks = "Your looks",
	prismClimb = "Prism Climb",
	top100 = "Top 100",
	friends = "Friends",
	refresh = "Refresh",
	notRanked = "Not ranked yet",
	leaveConfirm = "Leave this run? You keep your loot.",
	stay = "Stay",

	-- Bag (05 §5.1)
	bagTitle = "Bag",
	stashTitle = "%s Stash %d/%d",
	stashCount = "%s %d/%d",
	bagEmpty = "Your Bag is empty.",
	stashEmpty = "Your Stash is empty.",
	stashFull = "Stash full!",
	bagFull = "Bag full!",
	equip = "Equip",
	equipBest = "Equip Best",
	sellJunk = "Sell junk",
	worn = "Worn",
	wornLine = "Worn: %s  %s %d\n%s",
	wornShort = "Worn: %s  %s %d",
	wornEmpty = "Worn: empty slot",
	lockItem = "Lock",
	unlockItem = "Unlock",
	sure = "Sure?",
	sellFor = "Sell +%s",
	sellConfirm = "Sell %s for %s Gold?",
	sellJunkConfirm = "Sell %d junk items for %s Gold?",
	noJunk = "No junk to sell!",
	hintTouchSimple = "Tap an item to move it.",
	hintTouch = "Tap to move. Hold to lock.",
	hintPadSimple = "Press A to move an item.",
	hintPad = "A moves. Y locks.",
	hintMouseSimple = "Click an item to move it.",
	hintMouse = "Click to move. Right-click to lock.",
	stashTab = "%d",

	-- Hero screen (05 §5.2)
	heroTitle = "%s · Lv %d", -- the window title; Power sits in the status line
	yourButtons = "YOUR BUTTONS",
	switchHero = "SWITCH HERO",
	sparkWaiting = "! Spark",
	changeSparks = "Change Sparks",
	freeInHub = "Free, anytime in the hub.",
	specialLine = "SPECIAL: %s — %s",
	playingLv = "Playing · Lv %d",
	tapToPlay = "Lv %d · Tap to play",
	reachLevel = "Reach level %d to unlock",
	startsAt = "Starts at level %d",
	cooldownSeconds = "  ⏱ %d s",
	play = "Play",
	yourHero = "Your hero!",

	-- Forge (03 §6)
	forgeTitle = "Forge",
	forgeEmpty = "Nothing to upgrade yet.",
	upgrade = "Upgrade",
	upgradeFree = "Upgrade · Free!",
	upgradeCost = "Upgrade  %s %s",
	lockedNeverSold = "Locked items are never sold.",
	-- [v4] Craft with Orbs (10 §3)
	useOrb = "Use %s",
	orbGained = "+%d %s",
	pickOrb = "Tap an Orb to craft.",

	-- Kit words used across screens (UI_STYLE v2 review)
	locked = "Locked",
	tabBag = "Bag",
	tabStash = "Stash",
	emptySlot = "Empty",
	founder = "Founder",
	supporter = "Supporter",
	partyLeaveAsk = "Leave your party?",
	legendaryMoment = "Legendary!",

	-- Tutorial (05 §2)
	stillThere = "Still there? 👋",
	crownStrong = "Crown = strong enemy!",
	eliteNamed = "Elite: %s!",
}
local Text = {}
Text.S = S

-- Fixed-size spots: the most characters that fit at the designed size. TextScaled shrinks past it.
local FIT: { [string]: number } = {
	tabControls = 14,
	tabDisplay = 14,
	tabAccessibility = 14,
	tabLoot = 14,
	equipBest = 14,
	sellJunk = 14,
	equip = 12,
	sparkWaiting = 10,
	changeSparks = 18,
	floor = 12,
	twist = 10,
	lantern = 10,
	bagFullBubble = 12,
	leave = 10,
	lockItem = 10,
	unlockItem = 10,
	sure = 10,
	play = 10,
	yourHero = 14,
	claim = 10,
	claimed = 12,
	ready = 10,
	forge = 10,
	goals = 10,
	party = 10,
	shop = 10,
	gifts = 10,
	ranks = 10,
	buy = 10,
	wear = 10,
	stay = 10,
	tabBag = 10,
	tabStash = 10,
}
Text.FIT = FIT

local translator: Translator? = nil
local requested = false

-- The player's Translator arrives asynchronously; until then (and in tests) English is used.
local function ensureTranslator()
	if requested or not RunService:IsClient() then
		return
	end
	requested = true
	task.spawn(function()
		local ok, result = pcall(function()
			return LocalizationService:GetTranslatorForPlayerAsync(Players.LocalPlayer)
		end)
		if ok then
			translator = result
		end
	end)
end

-- Translates any English source line (Config copy included); unknown lines come back unchanged.
function Text.tr(source: string): string
	ensureTranslator()
	local t = translator
	if t == nil or source == "" then
		return source
	end
	local ok, out = pcall(function()
		return t:Translate(game, source)
	end)
	return if ok and type(out) == "string" and out ~= "" then out else source
end

function Text.get(key: string): string
	local source = S[key]
	if source == nil then
		warn("[Text] missing key", key)
		return key
	end
	return Text.tr(source)
end

-- Translates the template, then formats. A translation that broke the format falls back to English.
function Text.f(key: string, ...: any): string
	local template = Text.get(key)
	local ok, out = pcall(string.format, template, ...)
	if ok then
		return out
	end
	local source = S[key] or key
	local ok2, english = pcall(string.format, source, ...)
	return if ok2 then english else source
end

-- Studio-only: warns about fixed-size labels whose longest expected translation would not fit.
function Text.check(): { string }
	local problems: { string } = {}
	for key, maxChars in FIT do
		local source = S[key]
		if source == nil then
			table.insert(problems, "missing " .. key)
		else
			local n = utf8.len(source) or #source
			if math.ceil(n * LONGEST_RATIO) > maxChars then
				table.insert(problems, string.format("%s (%q ×%.2f > %d)", key, source, LONGEST_RATIO, maxChars))
			end
		end
	end
	return problems
end

return Text
