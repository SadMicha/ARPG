--!strict
-- Device-aware glyphs for buttons, ghost hints and prompts (05 §1.8, §4.3, §4.4). The bindings
-- themselves live in InputController; these are only the labels players see.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AssetIds = require(ReplicatedStorage:WaitForChild("Shared").Assets.AssetIds)

local Glyphs = {}

-- Slot keys used by HUD and the tutorial ghosts.
Glyphs.ActionOrder = { "attack", "skill1", "skill2", "super", "dodge" }

local KEYBOARD: { [string]: string } = {
	attack = "LMB",
	skill1 = "Q",
	skill2 = "E",
	super = "R",
	dodge = "Space",
	bag = "B",
	move = "WASD",
	tap = "Click",
	equip = "Click",
	pickup = "Click",
	map = "M",
	hero = "H",
	interact = "E", -- ProximityPrompt default key (stations, Lumi)
	lock = "Right-click",
}

local GAMEPAD: { [string]: string } = {
	attack = "RT",
	skill1 = "X",
	skill2 = "Y",
	super = "B",
	dodge = "A",
	bag = "D-pad ↑",
	move = "L-Stick",
	tap = "A",
	equip = "A",
	pickup = "LB",
	map = "D-pad →",
	hero = "D-pad ←",
	interact = "X",
	lock = "Y",
}

-- Emoji stand-ins until icon sheets exist (AssetIds.Images are all 0).
local ActionIcon: { [string]: string } = {
	attack = "🔨",
	skill1 = "💥",
	skill2 = "⚒️",
	super = "🌀",
	dodge = "💨",
	bag = "🎒",
	move = "👣",
	tap = "👆",
	equip = "✨",
	crown = "👑",
	portal = "🌀",
	unlock = "🔓",
	lock = "🔒",
	power = "⚡",
	gold = "🪙",
	heart = "♥",
	boss = "💀",
	info = "💬",
	spark = "✦",
	flag = "🚩", -- party leader (crowns are only for Elites)
	ring = "◎", -- a fallen ally waits in a revive ring
	map = "🗺️",
	hero = "🧑",
	forge = "🔥",
	stash = "📦",
	board = "📋",
	shop = "🛍️",
	daily = "📅",
	lumi = "✨",
	-- [v3]
	lantern = "🏮",
	trophy = "🏆",
	gift = "🎁",
	equipBest = "⬆️",
	crack = "⚡",
	star = "★",
	starEmpty = "☆",
	clock = "⏱",
	founder = "🌟",
	-- Chunky Arcade kit (UI_STYLE §4)
	close = "X",
	check = "✓",
	question = "?",
	alert = "!",
	hourglass = "⏳",
	quests = "📜",
	party = "👥",
	leaderboard = "🏆",
	settings = "⚙️",
	adventure = "⚔️",
	sparks = "✦",
	potion = "🧪",
	chest = "🧰",
	skull = "💀",
	floor = "🔺",
	room = "🚪",
	-- v2 kit: coin (drawn in code by Widgets.icon until an image exists) and the gear slots
	-- (ItemSlot.setEmpty), so illustrated slot icons can replace the emoji via AssetIds.Icons.
	coin = "🪙",
	weapon = "🔨",
	helmet = "⛑️",
	armor = "🛡️",
	gloves = "🧤",
	boots = "👢",
	charm = "💎",
}
Glyphs.ActionIcon = ActionIcon

local SlotIcon: { [string]: string } = {
	Weapon = ActionIcon.weapon,
	Helmet = ActionIcon.helmet,
	Armor = ActionIcon.armor,
	Gloves = ActionIcon.gloves,
	Boots = ActionIcon.boots,
	Charm = ActionIcon.charm,
}
Glyphs.SlotIcon = SlotIcon

-- Icon key for a gear slot ("Weapon" -> "weapon"): pass it to ItemSlot.setEmpty / Widgets.icon so
-- an uploaded slot image (AssetIds.Icons.weapon, ...) shows instead of the emoji.
function Glyphs.slotKey(slot: string): string
	local key = string.lower(slot)
	return if ActionIcon[key] then key else (SlotIcon[slot] or "?")
end

-- Per-hero skill icons (emoji stand-ins until AssetIds.Images exist). Dodge is the same for all.
local HeroSkillIcon: { [string]: { [string]: string } } = {
	brann = { attack = "🔨", skill1 = "💥", skill2 = "⚒️", super = "🌀" },
	mox = { attack = "🔧", skill1 = "📡", skill2 = "🧲", super = "🤖" },
	vela = { attack = "🏹", skill1 = "🌧️", skill2 = "🤸", super = "✨" },
}

function Glyphs.skillIcon(heroId: string, slot: string): string
	local set = HeroSkillIcon[heroId]
	local icon = set and set[slot]
	return icon or ActionIcon[slot] or "?"
end

-- Bonus room kinds (Protocol.BonusKind values).
Glyphs.BonusIcon = {
	treasure = "💰",
	crystalSmash = "💎",
	lanternGuard = "🏮",
} :: { [string]: string }

-- [v3] Prism Climb Twists (Config/Climb.Twists ids): the big icon before a climb (04 §8.4).
Glyphs.TwistIcon = {
	bigOnes = "🐘",
	zoomies = "🏃",
	popcorn = "🍿",
} :: { [string]: string }

-- Station icons for markers, prompts and the hero screen (Protocol.StationId keys).
Glyphs.StationIcon = {
	map = ActionIcon.map,
	hero = ActionIcon.hero,
	stash = ActionIcon.stash,
	board = ActionIcon.board,
	forge = ActionIcon.forge,
	shop = ActionIcon.shop,
} :: { [string]: string }

-- Icon for a kit slot: (image content or nil, emoji fallback). `key` is an ActionIcon key with a
-- slot in Assets/AssetIds.Icons (0 = use the emoji); anything else is shown as literal text, so
-- callers may pass an emoji directly.
function Glyphs.resolve(key: string): (string?, string)
	local emoji = ActionIcon[key] or key
	local id = (AssetIds.Icons :: any)[key]
	if type(id) == "number" then
		return AssetIds.content(id), emoji
	end
	return nil, emoji
end

-- Text for the key/button that triggers `action` on this device ("Touch" has none: use a finger).
function Glyphs.keyFor(action: string, inputKind: string): string?
	if inputKind == "Gamepad" then
		return GAMEPAD[action]
	elseif inputKind == "KeyboardMouse" then
		return KEYBOARD[action]
	end
	return nil
end

return Glyphs
