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
}
Glyphs.ActionIcon = ActionIcon

local SlotIcon: { [string]: string } = {
	Weapon = "🔨",
	Helmet = "⛑️",
	Armor = "🛡️",
	Gloves = "🧤",
	Boots = "👢",
	Charm = "💎",
}
Glyphs.SlotIcon = SlotIcon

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
