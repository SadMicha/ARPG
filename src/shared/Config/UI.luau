--!strict
-- HUD, menus, prompts and feedback numbers (05 §1, §4, §5, §8; 01 §8, §10; 06 §8). Sizes are
-- in pixels at 1080p-equivalent scale; UIScale adapts them. Zero requires.

local UI = {
	Fonts = { title = "FredokaOne", body = "BuilderSans" },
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
	ButtonCorner = 0.25,
	ButtonStrokePx = 2,
	ButtonBasePx = 4,
	PressDropPx = 3,
	PressBounce = 0.1,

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
	},

	-- Settings panel (05 §7). Each row is one big button that cycles through its choices.
	Settings = {
		volumeSteps = { 0, 0.25, 0.5, 0.75, 1 },
		uiScaleSteps = { 0.9, 1, 1.15, 1.3 }, -- multiplier on the automatic scale
		uiScaleRange = { 0.85, 1.3 }, -- server clamp for Intent SetSetting uiScale
	},

	MenuCloseButton = 56,
	EnemyNearWarning = 20, -- studs: red menu edge in zones
}

return UI
