--!strict
-- Device-aware glyphs for buttons, ghost hints and prompts (05 §1.8, §4.3, §4.4). The bindings
-- themselves live in InputController; these are only the labels players see.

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

-- Emoji fallbacks. Players see the image from ImageKey below (Widgets.setIcon / IconText.set);
-- the emoji only shows while an AssetIds.Images id is still 0.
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
	crack = "💠",
	star = "★",
	starEmpty = "☆",
	clock = "⏱",
	founder = "🌟",
	-- Emoji-replacement icons
	check = "✓",
	party = "👥",
	settings = "⚙️",
	medal1 = "🥇",
	medal2 = "🥈",
	medal3 = "🥉",
	fight = "⚔️",
	gem = "💎",
	treasure = "💰",
	sparkle = "✨",
	thumbsUp = "👍",
	arrowLeft = "◀",
	arrowRight = "▶",
	-- Gear slots (Glyphs.slotKey)
	slotWeapon = "🔨",
	slotHelmet = "⛑️",
	slotArmor = "🛡️",
	slotGloves = "🧤",
	slotBoots = "👢",
	slotCharm = "💎",
	-- Per-hero skills (Glyphs.skillKey) and hero portraits (Glyphs.heroKey)
	brannAttack = "🔨",
	brannSkill1 = "💥",
	brannSkill2 = "⚒️",
	brannSuper = "🌀",
	moxAttack = "🔧",
	moxSkill1 = "📡",
	moxSkill2 = "🧲",
	moxSuper = "🤖",
	velaAttack = "🏹",
	velaSkill1 = "🌧️",
	velaSkill2 = "🤸",
	velaSuper = "✨",
	heroBrann = "🔨",
	heroMox = "🔧",
	heroVela = "🏹",
	-- Prism Climb Twists (Glyphs.twistKey)
	twistBigOnes = "🐘",
	twistZoomies = "🏃",
	twistPopcorn = "🍿",
	-- Cosmetic categories (Config/Shop category bases)
	catSkin = "🧥",
	catGlow = "✨",
	catEmote = "💃",
	catNameplate = "🏷️",
	catTitle = "📜",
	catBack = "🪁",
	catFollower = "🧚",
	catSpotlight = "🔦",
	catFrame = "🖼️",
	catBadge = "🏅",
}
Glyphs.ActionIcon = ActionIcon

-- ActionIcon key -> AssetIds.Images key. Widgets.setIcon shows that image when its id is set
-- and falls back to the emoji above when it is 0. Source art: scripts/icons/recolor_pack.py.
local ImageKey: { [string]: string } = {
	bag = "IconBag",
	crown = "IconCrown",
	lock = "IconLock",
	gold = "IconGold",
	power = "IconPower",
	flag = "IconFlag",
	spark = "IconSpark",
	map = "IconMap",
	hero = "IconHero",
	stash = "IconStash",
	board = "IconBoard",
	forge = "IconForge",
	shop = "IconShop",
	daily = "IconDaily",
	info = "IconChat",
	lantern = "IconLantern",
	attack = "SkillHammer",
	skill1 = "SkillLeap",
	skill2 = "SkillAnvil",
	super = "SkillStorm",
	dodge = "SkillDodge",
	tap = "IconHand",
	equip = "IconSparkle",
	portal = "IconPortal",
	unlock = "IconUnlock",
	heart = "IconHeart",
	boss = "ChatBoss",
	lumi = "IconSparkle",
	trophy = "IconTrophy",
	gift = "IconGift",
	equipBest = "IconEquipBest",
	crack = "IconCrack",
	star = "ChatNice",
	clock = "ChatWait",
	founder = "IconFounder",
	check = "IconCheck",
	party = "IconParty",
	settings = "IconSettings",
	medal1 = "IconTrophy",
	medal2 = "IconMedal2",
	medal3 = "IconMedal3",
	fight = "IconSword",
	gem = "IconGem",
	treasure = "IconGold",
	sparkle = "IconSparkle",
	thumbsUp = "ChatNice",
	arrowLeft = "IconArrowLeft",
	arrowRight = "IconArrowRight",
	slotWeapon = "IconSword",
	slotHelmet = "IconHelmet",
	slotArmor = "IconArmor",
	slotGloves = "IconGloves",
	slotBoots = "IconBoots",
	slotCharm = "IconAmulet",
	brannAttack = "SkillHammer",
	brannSkill1 = "SkillLeap",
	brannSkill2 = "SkillAnvil",
	brannSuper = "SkillStorm",
	moxAttack = "SkillWrench",
	moxSkill1 = "SkillTurret",
	moxSkill2 = "SkillMine",
	moxSuper = "SkillGizmo",
	velaAttack = "SkillBow",
	velaSkill1 = "SkillRain",
	velaSkill2 = "SkillHop",
	velaSuper = "SkillStars",
	heroBrann = "SkillHammer",
	heroMox = "SkillWrench",
	heroVela = "SkillBow",
	twistBigOnes = "TwistBigOnes",
	twistZoomies = "TwistZoomies",
	twistPopcorn = "TwistPopcorn",
	catSkin = "CatOutfit",
	catGlow = "IconSparkle",
	catEmote = "CatEmote",
	catNameplate = "CatNameplate",
	catTitle = "CatTitle",
	catBack = "CatBack",
	catFollower = "CatFollower",
	catSpotlight = "CatSpotlight",
	catFrame = "CatFrame",
	catBadge = "CatBadge",
}
Glyphs.ImageKey = ImageKey

-- Emoji -> ActionIcon key, for callers that still pass an emoji (e.g. toast icons).
local keyByEmoji: { [string]: string } = {}
for key, emoji in ActionIcon do
	if keyByEmoji[emoji] == nil or ImageKey[keyByEmoji[emoji]] == nil then
		keyByEmoji[emoji] = key
	end
end

-- The ActionIcon key for `iconOrKey` (already a key, or one of the emoji above); nil when unknown.
function Glyphs.keyOf(iconOrKey: string?): string?
	if iconOrKey == nil or iconOrKey == "" then
		return nil
	elseif ActionIcon[iconOrKey] then
		return iconOrKey
	end
	return keyByEmoji[iconOrKey]
end

local function upperFirst(s: string): string
	return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

local SlotIcon: { [string]: string } = {
	Weapon = "🔨",
	Helmet = "⛑️",
	Armor = "🛡️",
	Gloves = "🧤",
	Boots = "👢",
	Charm = "💎",
}
Glyphs.SlotIcon = SlotIcon

-- ActionIcon key for a gear slot ("Weapon" -> "slotWeapon"); "bag" for an unknown slot.
function Glyphs.slotKey(slot: string?): string
	local key = if slot then "slot" .. slot else ""
	return if ActionIcon[key] then key else "bag"
end

-- Per-hero skill icons. Dodge is the same for all.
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

-- ActionIcon key for a hero's skill slot ("mox", "skill1" -> "moxSkill1"); the generic slot key
-- (dodge, or an unknown hero) otherwise.
function Glyphs.skillKey(heroId: string, slot: string): string
	local key = heroId .. upperFirst(slot)
	return if ActionIcon[key] then key else slot
end

-- ActionIcon key for a hero's portrait glyph ("vela" -> "heroVela"); "hero" when unknown.
function Glyphs.heroKey(heroId: string?): string
	local key = if heroId then "hero" .. upperFirst(heroId) else ""
	return if ActionIcon[key] then key else "hero"
end

-- Bonus room kinds (Protocol.BonusKind values).
Glyphs.BonusIcon = {
	treasure = "💰",
	crystalSmash = "💎",
	lanternGuard = "🏮",
} :: { [string]: string }

-- Bonus room kind -> ActionIcon key.
Glyphs.BonusKey = {
	treasure = "treasure",
	crystalSmash = "gem",
	lanternGuard = "lantern",
} :: { [string]: string }

-- [v3] Prism Climb Twists (Config/Climb.Twists ids): the big icon before a climb (04 §8.4).
Glyphs.TwistIcon = {
	bigOnes = "🐘",
	zoomies = "🏃",
	popcorn = "🍿",
} :: { [string]: string }

-- ActionIcon key for a Twist id ("bigOnes" -> "twistBigOnes"); "portal" when unknown.
function Glyphs.twistKey(twistId: string?): string
	local key = if twistId then "twist" .. upperFirst(twistId) else ""
	return if ActionIcon[key] then key else "portal"
end

-- Station icons for markers, prompts and the hero screen (Protocol.StationId keys).
Glyphs.StationIcon = {
	map = ActionIcon.map,
	hero = ActionIcon.hero,
	stash = ActionIcon.stash,
	board = ActionIcon.board,
	forge = ActionIcon.forge,
	shop = ActionIcon.shop,
} :: { [string]: string }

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
