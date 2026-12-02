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
	gold = "💰", -- text fallback only: the icon is the painted coin (AssetIds.Icons.gold)
	heart = "♥",
	boss = "💀",
	info = "💬",
	spark = "✨",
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
	sparks = "✨",
	potion = "🧪",
	chest = "🧰",
	skull = "💀",
	floor = "🔺",
	room = "🚪",
	-- v2 kit: coin (drawn in code by Widgets.icon until an image exists) and the gear slots
	-- (ItemSlot.setEmpty), so illustrated slot icons can replace the emoji via AssetIds.Icons.
	coin = "💰",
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

-- Per-hero skill icons: the emoji stand-in (for plain text) and the painted AssetIds.Images key.
-- Dodge is the same for all.
local HeroSkillIcon: { [string]: { [string]: string } } = {
	brann = { attack = "🔨", skill1 = "💥", skill2 = "⚒️", super = "🌀" },
	mox = { attack = "🔧", skill1 = "📡", skill2 = "🧲", super = "🤖" },
	vela = { attack = "🏹", skill1 = "🌧️", skill2 = "🤸", super = "✨" },
}
local HeroSkillImage: { [string]: { [string]: string } } = {
	brann = { attack = "SkillHammer", skill1 = "SkillLeap", skill2 = "SkillAnvil", super = "SkillStorm" },
	mox = { attack = "SkillWrench", skill1 = "SkillTurret", skill2 = "SkillMine", super = "SkillGizmo" },
	vela = { attack = "SkillBow", skill1 = "SkillRain", skill2 = "SkillHop", super = "SkillStars" },
}
-- Image keys Glyphs.resolve accepts besides the ActionIcon keys, with their emoji fallback.
local ImageEmoji: { [string]: string } = {}
for heroId, set in HeroSkillImage do
	for slot, key in set do
		ImageEmoji[key] = HeroSkillIcon[heroId][slot]
	end
end

-- The skill's emoji, for plain text (a TextLabel cannot show an image).
function Glyphs.skillEmoji(heroId: string, slot: string): string
	local set = HeroSkillIcon[heroId]
	local icon = set and set[slot]
	return icon or ActionIcon[slot] or "?"
end

-- The skill's icon key for Widgets.icon / IconView.set: the painted skill image, emoji fallback.
function Glyphs.skillIcon(heroId: string, slot: string): string
	local set = HeroSkillImage[heroId]
	local key = set and set[slot]
	if key and (AssetIds.Images :: any)[key] ~= 0 then
		return key
	end
	local emoji = HeroSkillIcon[heroId] and HeroSkillIcon[heroId][slot]
	-- Dodge (and any slot without a hero icon) is an ActionIcon key, so AssetIds.Icons applies.
	return emoji or (if ActionIcon[slot] then slot else "?")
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
-- Icon keys (not emoji), so the 3D station signs show the same painted icons as the HUD dock.
Glyphs.StationIcon = {
	map = "map",
	hero = "hero",
	stash = "stash",
	board = "board",
	forge = "forge",
	shop = "shop",
} :: { [string]: string }

-- Icon for a kit slot: (image content or nil, emoji fallback). `key` is an ActionIcon key with a
-- slot in Assets/AssetIds.Icons (0 = use the emoji); anything else is shown as literal text, so
-- callers may pass an emoji directly.
function Glyphs.resolve(key: string): (string?, string)
	local imageEmoji = ImageEmoji[key]
	if imageEmoji then
		local imageId = (AssetIds.Images :: any)[key]
		return AssetIds.content(if type(imageId) == "number" then imageId else nil), imageEmoji
	end
	local imageId = (AssetIds.Images :: any)[key]
	if type(imageId) == "number" and imageId ~= 0 then
		-- Any uploaded image key ("OrbPrism", "IconGem") works as an icon; "✨" if it fails to load.
		return AssetIds.content(imageId), "✨"
	end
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
