--!strict
-- HUD, menus, prompts and feedback numbers (05 §1, §4, §5, §8; 01 §8, §10; 06 §8). Sizes are
-- in pixels at 1080p-equivalent scale; UIScale adapts them. Zero requires.

local UI = {
	-- title/body are Enum.Font names for the server-built world signs. The 2D UI and the client's
	-- world text (nameplates, damage numbers) use the Montserrat family (UI_STYLE §3 v2): Black for
	-- titles, buttons and numbers, Bold for body text.
	Fonts = {
		title = "FredokaOne",
		body = "BuilderSans",
		uiFamily = "rbxasset://fonts/families/Montserrat.json",
	},
	MinTextPx = { phone = 18, tv = 24 },
	ScaleRange = { 0.8, 1.3 },

	TouchButtons = {
		attack = 90,
		skill = 64,
		dodge = 64,
		minHit = 48,
		spacing = 12,
		joystickArea = 0.4, -- left 40% of the screen
	},
	ButtonCorner = 0, -- square corners (UI_STYLE v3); kept for old callers of Widgets.corner
	ButtonStrokePx = 4, -- chunky Ink outline (the reference buttons: 4 px)

	-- Viewport height (px) where the UI scale is 1 on PC/console, and the extra TV boost (Scale).
	ScaleTuning = { referenceHeight = 720, tenFootBoost = 1.15 },

	-- "Chunky Arcade" kit metrics (docs/tech/UI_STYLE.md, docs/tech/UI_KIT.md). Pixels are phone points.
	Arcade = {
		-- Outlines as light as the references' (owner review v3.1): about 3 px on panels and windows
		-- (the banner and its X share it), 2.5 px on small parts.
		outlinePx = 4, -- panels, windows, cards, tiles, bars (the references' heavy outline)
		outlineSmallPx = 3, -- buttons, chips, badges
		-- Square (UI_STYLE §2 v3): no UICorner on windows, cards, buttons, tiles or chips. Only badges,
		-- coins, the level disc and tiny status dots are round.
		corner = { window = 0, card = 0, button = 0, tile = 0, chip = 0 },
		stripeTransparency = 0.965, -- white stripes over window bodies and slate: very faint
		stripeTransparencyBright = 0.86, -- white stripes over banners, cards and rows
		stripePitchPx = 22, -- 45° stripes: a thin line + a wide gap, measured across them (UI scale 1)
		stripeDuty = 0.28, -- share of each pitch that is the stripe line (the references: thin lines, wide gaps)
		stripeTileBudget = 256, -- stripe tiles per overlay; a bigger area widens the pitch instead
		textStrokeRatio = 0.085, -- title stroke = 8.5% of the text size (the references' ExtraBold)...
		textStrokeMinPx = 2, -- ...never thinner than this
		bodyStrokePx = 1.75, -- body / small labels (1.5–2 px)
		-- Flat faces (UI_STYLE §1.3 v3): no lip, shadow or gloss. A press darkens the face and
		-- scales it to pressScale for a moment; PC hover brightens it slightly.
		pressScale = 0.96,
		pressDarken = 0.72, -- transparency of the black press tint (lower = darker)
		hoverBrighten = 0.86, -- transparency of the white hover tint (lower = brighter)
		pressFlashSeconds = 0.08, -- a press without a pointer (gamepad, keyboard) shows this long
		-- Bottom band (UI_STYLE §1.3 v3.2, banner-closeup.jpg) on every button, tab, window banner
		-- and the X: painted inside the face, a darker band of the same hue bandRatio of the height,
		-- with a bandLinePx lighter line on its top edge. No outline of its own, no outer shadow.
		bandRatio = 0.15,
		bandLinePx = 2,
		-- Width of the light inner frame (bevel) of buttons and tabs (reference buttons: about 4% of
		-- the button height, the same as the outline).
		bevelPx = 3,
		-- Window banner and X (banner-closeup.jpg): the dark band is 12% of the height and carries
		-- a 4 pt light line on its top edge.
		headerBandRatio = 0.12,
		headerBandLinePx = 4,
		headerRimPx = 3, -- the X rim and the banner's top strip (about 4% of the tile)
		dimTransparency = 0.45, -- claimed / locked overlays on cards
		minTouchPx = 56, -- touch targets (05 §7)

		window = {
			bannerPx = 76, -- title banner height (the red X is a square of this size)
			bannerCompactPx = 60, -- phones (full-screen windows) keep more room for content
			iconPx = 104, -- big icon overlapping the banner's left end
			iconTilt = -8, -- degrees
			titlePx = 52, -- about 1.6x the v1 title (UI_STYLE §3)
			titleCompactPx = 40,
			statusPx = 24,
			pad = 14,
			bodyGap = 12,
			phoneMargin = 0, -- phones: full-screen windows (05 §5)
		},
		button = { textPx = 26, pricePx = 20, priceRowPx = 22 },
		card = { labelPx = 20, footerPx = 24, footerH = 56, highlightPx = 3, chipPx = 30 },
		tile = { size = 92, labelPx = 18, timerPx = 16, hudTransparency = 0.18 },
		badge = { size = 28, textPx = 20, bobPx = 3, bobSeconds = 0.6 },
		tabs = { height = 48, textPx = 22, gap = 8, minWidth = 120 },
		progress = { height = 30, textPx = 20 },
		chip = { size = 64, amountPx = 18 },
		-- CurrencyBar (was the pill): coin about 1.3x the bar height, no outline, fading bar.
		pill = { height = 48, coinPx = 64, textPx = 38, minWidth = 220, fadeFrom = 0.35 },
		-- rarityPx: the drawn rarity shape (dot / dots / diamond) on the slot's top-left border corner.
		-- ItemSlot like the Backpack reference (owner review v3.1): the rarity border is about 7% of
		-- the slot's side (5 pt on a 76 pt cell, never under borderMinPx) inside a slightly heavier
		-- Ink edge; the face is a dark vertical gradient (SlotFill × faceShade at the bottom); the
		-- caption sits inside the face above the bottom border; the "x2" marker is big.
		slot = {
			size = 96,
			borderRatio = 0.07,
			borderMinPx = 4,
			inkPx = 3.5,
			faceShade = 0.5, -- the face's bottom brightness as a fraction of its top
			captionPx = 18,
			markerPx = 24,
			rarityPx = 8,
			selectedPx = 3,
			emptyIconAlpha = 0.6,
		},
		action = { keyPx = 16, cooldownPx = 34, cooldownBigPx = 44, lockPx = 18, drainTransparency = 0.35 },
		coin = { rimPx = 3, innerRatio = 0.68 },
		stageTrack = { smallNode = 46, bigNode = 72, dots = 3, numberPx = 22, bigNumberPx = 34, gap = 10 },
		bossBar = { width = 440, height = 40, portraitPx = 60, textPx = 20, titlePx = 28 },
	},

	Cooldown = { bigNumberBelow = 3 }, -- show a big number for the last 3 s

	Prompt = {
		maxWords = 8,
		rehintSeconds = 8,
	},
	Toast = { maxVisible = 1, maxQueued = 3, seconds = 2.5 },
	CountUpSeconds = 0.4,
	PowerFlashSeconds = 2,

	DamageNumbers = {
		floatSeconds = 0.6,
		critScale = 1.6,
		mergeWindow = 0.2,
		-- Caps live in Budgets.DamageNumbers.
	},

	Bag = {
		columns = 6,
		rows = 5,
		closeAfterFirstEquip = 1, -- seconds
	},

	LootLabels = {
		hideLowestFirst = true,
		-- Cap lives in Budgets.LootLabels.
	},

	-- Player-facing toast copy (StateEvent Toast { key, text }). Keys are stable; texts may change.
	Toasts = {
		bagFull = "Bag full! Sent to Stash.",
		stashFull = "Stash full! Sold for Gold.",
		leftBehind = "Loot left behind went to your Stash.",
		slotLocked = "Unlocks at level %d!",
		teleportFail = "Try again",
		-- Alpha
		freeUpgrade = "Your first upgrade is free!",
		notEnoughGold = "Not enough Gold yet.",
		maxItemLevel = "Level up to upgrade this more.",
		hubOnly = "Do this in the hub.",
		sparkHubOnly = "Change Sparks in the hub.",
		soldJunk = "Sold junk for %d Gold.",
		stashMoved = "Moved to your Stash.",
		bagMoved = "Moved to your Bag.",
		legendaryFirst = "Legendary! It has a special power.",
		legendaryParty = "%s found a Legendary!",
		partyFull = "This party is full.",
		partyInvite = "%s invited you to play!",
		partyKicked = "You left the party.",
		zoneLocked = "Beat the zone before first!",
		zoneUnlocked = "New zone unlocked!",
		dailyDone = "Goal done! Claim it at the Board.",
		stillThere = "Still there?",
		heroCreated = "New hero ready at level %d!",
		travelling = "Off we go!",
		-- [v3] Beta
		welcomeGift = "A gift for you!",
		giftTomorrow = "Come back tomorrow for another gift!",
		equipBest = "Wearing your best gear!",
		equipBestNone = "You already wear your best!",
		lanternOn = "Lumi's Lantern makes you stronger!",
		shopGranted = "Thanks! It's yours.",
		stashTabAdded = "New Stash tab!",
		climbUnlocked = "The crack is open. Climb!",
		floorCleared = "Floor %d cleared!",
		newBest = "New best!",
		founder = "Founder nameplate unlocked!",
		featureOff = "Back soon!",
		cosmeticEquipped = "Looking good!",
		milestone = "New look unlocked!",
		coralcrestUnlocked = "New island unlocked!",
	},
	-- Request error keys (RequestResult.err) -> player text. Unknown keys show "Try again".
	Errors = {
		rateLimited = "Slow down a little!",
		badArgs = "Try again",
		unavailable = "Try again",
		locked = "Not unlocked yet.",
		notLeader = "Only the party leader can do that.",
		partyFull = "This party is full.",
		notInHub = "Do this in the hub.",
		zoneLocked = "Beat the zone before first!",
		busy = "One moment…",
		-- [v3]
		featureOff = "Back soon!",
		owned = "You already have this.",
		maxReached = "You have the most already.",
		notEnoughGold = "Not enough Gold yet.",
		floorLocked = "Clear the floor below first!",
		notForSale = "Not for sale yet.",
		notFound = "That player left.",
		alreadyClaimed = "Come back tomorrow!",
		tooFar = "Get closer to inspect.",
	},

	-- Bonus room banner (04 §3.5): top-centre goal, progress and timer; one short line at the end.
	BonusRoom = {
		titles = {
			treasure = "Treasure room!",
			crystalSmash = "Smash the crystals!",
			lanternGuard = "Guard the lantern!",
		},
		progress = "%d / %d", -- progress / goal (Lantern Guard: seconds stood / seconds needed)
		seconds = "%ds",
		done = "Bonus cleared!",
		failed = "Out of time!",
		endSeconds = 2, -- the done/failed flash stays this long
	},

	-- Spark card view (05 §5.2): two big cards, >= 40% width each on phones.
	SparkCards = { minWidthPhone = 0.4, flipSeconds = 0.35 },
	-- Party panel (05 §5.4)
	PartyPanel = { boardRows = 6 },
	Countdown = { tickSeconds = 1 },
	Minimap = { sizePx = 180, studsAcross = 120, legendaryStar = true, badLuckMeterUnder = true },

	-- Settings panel (05 §7). Each row is one big button that cycles through its choices.
	Settings = {
		volumeSteps = { 0, 0.25, 0.5, 0.75, 1 },
		uiScaleSteps = { 0.9, 1, 1.15, 1.3 }, -- multiplier on the automatic scale
		uiScaleRange = { 0.85, 1.3 }, -- server clamp for Intent SetSetting uiScale
		-- [v3] Complete Settings (05 §5.5): max 4 tabs.
		Tabs = { "Controls", "Display", "Accessibility", "Loot" },
		-- Allowed string values per key (DataService rejects anything else).
		Choices = {
			shake = { "off", "low", "full" },
			numbers = { "all", "mine", "off" },
			colorBlind = { "off", "protanopia", "deuteranopia", "tritanopia" },
			buttonSize = { "S", "M", "L" },
		},
		-- Numeric clamps per key (volumes and uiScale keep their rules above).
		Ranges = {
			music = { 0, 1 },
			sfx = { 0, 1 },
			ui = { 0, 1 },
			uiScale = { 0.85, 1.3 },
			buttonOpacity = { 0.3, 1 },
			allyVfx = { 0, 1 },
		},
		opacitySteps = { 0.4, 0.6, 0.8, 1 },
		buttonScale = { S = 0.85, M = 1, L = 1.2 }, -- touch button size multiplier
		-- New-profile values and what SaveMigration v2 -> v3 fills for missing keys.
		-- batterySaver stays nil = decide from the device (06 §5.3).
		Defaults = {
			shake = "full",
			numbers = "mine",
			autoSell = true,
			slowMotion = true,
			music = 0.5,
			sfx = 0.8,
			ui = 0.6,
			uiScale = 1,
			colorBlind = "off",
			reduceFlashes = false,
			buttonSize = "M",
			buttonOpacity = 1,
			leftHanded = false,
			autoAttack = false,
			allyVfx = 1,
			lootSweep = true,
		},
	},

	-- [v3] Glossary (GDD §8): every player-facing word, shown behind the ⓘ in Settings > Accessibility.
	-- Each line <= 15 words.
	Glossary = {
		{ word = "Attack", text = "Your main button. Hold it to keep hitting." },
		{ word = "Skill", text = "One of your two cooldown buttons." },
		{ word = "Super", text = "Your biggest move; it glows when ready." },
		{ word = "Dodge", text = "Roll away; you can't be hit while rolling." },
		{ word = "Special", text = "Your hero's own trick that is always on." },
		{ word = "Spark", text = "An upgrade card: pick 1 of 2. Change it free in the hub." },
		{ word = "Level / XP", text = "Fill the XP bar by beating monsters to get stronger." },
		{ word = "Power", text = "One number for how strong you or an item is." },
		{ word = "▲ / ▼", text = "Green ▲ is better than what you wear. Red ▼ is worse." },
		{ word = "Rarity", text = "White, blue, yellow, orange. Brighter is better." },
		{ word = "Legendary power", text = "The special orange line on a Legendary item." },
		{ word = "Gold", text = "The only money in the game." },
		{ word = "Bag", text = "Your 30 item slots, shared by all your heroes." },
		{ word = "Stash", text = "The big chest in the hub for extra items." },
		{ word = "Equip Best", text = "One tap wears your best gear." },
		{ word = "Lock", text = "Keeps an item safe from selling." },
		{ word = "Sell junk", text = "Turns weak items into Gold." },
		{ word = "Forge", text = "Spend Gold to make one item stronger." },
		{ word = "Elite", text = "A stronger enemy with a purple name and a crown." },
		{ word = "Lantern", text = "Lumi's help after two tries against a boss." },
		{ word = "Party", text = "Up to 4 players together." },
		{ word = "Daily Goals", text = "3 small goals a day for bonus loot." },
		{ word = "Welcome Gifts", text = "A free gift on each of your first 7 play days." },
		{ word = "Show-off Stage", text = "Stand on the stage so everyone sees your hero." },
		{ word = "Prism Climb / Floor", text = "The endgame: climb numbered floors." },
		{ word = "Twist", text = "One rule change for a climb, shown as a big icon." },
		{ word = "Crack Keeper", text = "The boss at the top of each Prism Climb floor." },
		{ word = "Shop", text = "Looks for Gold or Robux. Never strength." },
	},

	-- [v3] Beta label in the HUD corner (Config/Beta.Label).
	BetaLabel = { corner = "topRight", textPx = 14 },

	MenuCloseButton = 56,
	EnemyNearWarning = 20, -- studs: red menu edge in zones

	-- Dialog and info panels (ConfirmDialog, Forge, Inspect, hub markers / Lumi / Stage, Quick Chat),
	-- measured on prestige.png and backpack.png. Rims are reference pixels 1:1 like outlinePx;
	-- spacing is reference pixels / 2 (the window pad: 28 px there, UI.Arcade.window.pad here).
	DialogPanels = {
		bodyRimPx = 4, -- window body rim
		infoRimPx = 3, -- info panel rim ("Prestige resets ...")
		infoStopAt = 0.32, -- where the info face's fast top drop ends
		valueRimPx = 3, -- value box rim...
		valueGapPx = 1, -- ...after a 1 px gap of face color
		plateRimPx = 4, -- name plate top rim
		rowRimPx = 3, -- quests.png row rim
		pad = 14, -- window edge to panels (28 px)
		gap = 12, -- between panels and between buttons (24 px)
		bottomPad = 10, -- last button row to the window bottom (18 px)
		buttonH = 64, -- the reference row is 100 px (50 pt); kept at the 56 pt touch floor and up
		titlePx = 22, -- an info panel's title ("+2 Trinkets": cap 30 px)
		textPx = 18, -- its body line ("Prestige resets ...": cap 25 px)
		valueTextRatio = 0.5, -- value box text size / box height (cap 40 px in a 108 px box)
		plateNameRatio = 0.44, -- name plate: the name's text size / plate height (cap 23 px in 73)
		plateCaptionRatio = 0.27, -- the caption's ("LEADER": cap 14 px)
	},

	-- Map, Party, Settings, Hero and Sparks screens (UI_STYLE §6), measured pixel by pixel on
	-- daily-rewards.png / playtime-rewards.png (cards), quests.png (rows) and backpack.png (the hero
	-- panel). Rims are reference pixels 1:1 like outlinePx; bands are ratios of the box height.
	-- Colors live in Palette.MenuScreens. Info panels and plates reuse UI.DialogPanels.
	MenuScreens = {
		-- Reward cards: a solid 3 px light rim inside the Ink outline, a 5-stop face (lighter at
		-- a fifth of the height, near black at the bottom), a darker bottom band (8 px of a 364 px
		-- card) and stripes about +16 levels over the face at the top (#343E49 -> #444E5B).
		cardRimPx = 3,
		cardStops = { 0, 0.2, 0.5, 0.7, 1 },
		cardBandRatio = 0.022,
		cardStripeTransparency = 0.92,
		-- quests.png rows: a 3 px light-blue rim (UI.DialogPanels.rowRimPx), a 5-stop face, a
		-- 3 px darker band of the 127 px face, darker ends (black shade, transparency at the left
		-- end / centre / right end) and faint stripes (+14 levels on #2F3F6F).
		rowStops = { 0, 0.25, 0.5, 0.75, 1 },
		rowBandRatio = 0.024,
		rowEdgeShade = { 0.6, 1, 0.5 },
		rowStripeTransparency = 0.93,
		rowTitleRatio = 0.34, -- row text size / row height (cap 30 px in a 127 px row)
		-- backpack.png gear panel (the Hero screen's stage): a 3 px blue-grey rim, a 4 px light
		-- strip under its top edge, a 6-stop face (lighter in the middle, behind the hero), no
		-- stripes. The name plate under the hero is UI.DialogPanels' plate.
		heroRimPx = 3,
		heroStripPx = 4,
		heroStops = { 0, 0.2, 0.45, 0.65, 0.8, 1 },
		heroPlateH = 64, -- the "LEADER / Necromancer" plate (73 px, under the 56 pt floor kept)
		heroPlatePad = 10,
		-- Settings step tracks: square button-anatomy blocks (green lit, grey unlit), one gap.
		stepGap = 6,
	},
	-- Welcome Gifts, Daily Goals, Shop and Leaderboard (Palette.ScreenCards), measured on
	-- daily-rewards.png, playtime-rewards.png, quests.png and prestige.png. Rims, shades and
	-- outlines are reference pixels 1:1 like Arcade.outlinePx; sizes are ratios of their box.
	ScreenCards = {
		cardStopAt = { 0, 0.3, 0.45, 0.6, 0.7, 0.8, 1 }, -- CardStops positions (the top one estimated)
		rowStopAt = { 0, 0.2, 0.5, 0.8, 1 }, -- RowStops positions
		rimPx = 3, -- light rim inside the Ink outline (cards and rows)
		cardShadePx = 7, -- dark band along a card's bottom, inside the rim (7-8 px on 188-364 px cards)
		rowShadePx = 3, -- the same band on a list row
		shadeTransparency = 0.73, -- black at this transparency: the band is 0.73 x the face
		cardDimTransparency = 0.63, -- claimed card: the rim drops to 0.63 x (#8A9BB3 -> #576270)
		rowDimTransparency = 0.57, -- claimed row: the rim drops to 0.57 x (#5F78BF -> #36446B)
		rowStripeTransparency = 0.96, -- row stripes: +4% white (cards keep the kit's)
		-- Card sides are darker than the middle (edge / middle about 0.6 down to 80% of the height):
		-- black laid over the face with a horizontal opacity curve (edgeX: 1 at the sides, 0 across
		-- the middle) scaled by each band's peak. edgeBands = { from, to, peak opacity } down the card.
		edgeX = {
			{ 0, 1 },
			{ 0.12, 0.55 },
			{ 0.24, 0.18 },
			{ 0.35, 0 },
			{ 0.65, 0 },
			{ 0.76, 0.18 },
			{ 0.88, 0.55 },
			{ 1, 1 },
		},
		edgeBands = { { 0, 0.66, 0.4 }, { 0.66, 0.76, 0.3 }, { 0.76, 0.86, 0.18 }, { 0.86, 1, 0.08 } },
		cornerChipRatio = 0.21, -- the "?" chip: a grey mini button, 67 px on a 316 px card
		cornerChipTextRatio = 0.6, -- its "?" glyph: 28 px tall in a 67 px chip
		cornerChipBandRatio = 0.22, -- its dark band (13 of 59 px)
		cornerChipInsetPx = 10, -- from the card's edge (inside the outline)
		chipInkRatio = 0.048, -- reward chip: 5.5 px Ink on a 115 px chip...
		chipFrameRatio = 0.039, -- ...then the 4.5 px colored frame and a 1 px Ink line
		chipGlowPx = { 4, 8 }, -- glow strokes outside the chip...
		chipGlowTransparency = { 0.45, 0.82 }, -- ...about 64% at the Ink, gone 8 px out
		barOutlinePx = 4, -- progress bar Ink (quests.png)
		barLinePx = 3, -- its light top line
		barBandRatio = 0.16, -- its dark bottom band (8 of 50 px)
		infoRimPx = 6, -- tall info panel rim ("+2 Trinkets")
		infoStopAt = { 0, 0.24, 0.47, 1 },
		valueRimPx = 3, -- value box rim after valueGapPx of face
		valueGapPx = 1,
	},
}

return UI
