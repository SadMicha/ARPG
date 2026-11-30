--!strict
-- What to say (and where to point) when a ladder system unlocks (05 §3, §3.1 step 2): one ≤ 8-word
-- prompt per device, the station to glow and the Simple Mode first-open id that ends the hint.
-- Copy only; TutorialController shows it. The skills taught by prologue beats, Sparks (their own
-- guided card) and systems that are not live yet (Progression.NotYetLive / Placeholder) have no
-- entry on purpose.

local Glyphs = require(script.Parent.Glyphs)
local Text = require(script.Parent.Text)

export type Hint = {
	id: string, -- Config/Progression.UnlockLadder system id
	station: string?, -- Protocol.StationId to glow + trail to (hub only)
	firstOpen: string?, -- Protocol.FirstOpen id; done = the hint is over for good
	ghost: string, -- "adventure" (HUD button) | "station" (world point) | a HUD slot key
	icon: string,
	touch: string, -- ≤ 8 words each (05 §1, UI.Prompt.maxWords)
	keyboard: string, -- may hold one %s for the device key
	gamepad: string,
	key: string?, -- Glyphs.keyFor action for the %s
}

local UnlockHints = {}

local LIST: { Hint } = {
	{
		id = "skill1",
		ghost = "skill1",
		icon = Glyphs.ActionIcon.skill1,
		touch = "New skill! Tap the glowing button.",
		keyboard = "New skill! Press %s.",
		gamepad = "New skill! Press %s.",
		key = "skill1",
	},
	{
		id = "skill2",
		ghost = "skill2",
		icon = Glyphs.ActionIcon.skill2,
		touch = "New skill! Tap the glowing button.",
		keyboard = "New skill! Press %s.",
		gamepad = "New skill! Press %s.",
		key = "skill2",
	},
	{
		id = "super",
		ghost = "super",
		icon = Glyphs.ActionIcon.super,
		touch = "Your Super is ready! Tap it.",
		keyboard = "Your Super is ready! Press %s.",
		gamepad = "Your Super is ready! Press %s.",
		key = "super",
	},
	{
		id = "map",
		station = "map",
		firstOpen = "map",
		ghost = "adventure",
		icon = Glyphs.ActionIcon.map,
		touch = "Tap Adventure! to pick a zone.",
		keyboard = "Press %s to open the Map.",
		gamepad = "Press %s to open the Map.",
		key = "map",
	},
	{
		id = "party",
		station = "board",
		firstOpen = "board",
		ghost = "station",
		icon = Glyphs.ActionIcon.board,
		touch = "Walk to the Board, then tap it.",
		keyboard = "Walk to the Board and press %s.",
		gamepad = "Walk to the Board and press %s.",
		key = "interact",
	},
	{
		id = "forge",
		station = "forge",
		firstOpen = "forge",
		ghost = "station",
		icon = Glyphs.ActionIcon.forge,
		touch = "Walk to the Forge, then tap it.",
		keyboard = "Walk to the Forge and press %s.",
		gamepad = "Walk to the Forge and press %s.",
		key = "interact",
	},
	{
		id = "dailyGoals",
		station = "board",
		firstOpen = "daily",
		ghost = "station",
		icon = Glyphs.ActionIcon.daily,
		touch = "Daily Goals wait at the Board!",
		keyboard = "Daily Goals! Visit the Board, press %s.",
		gamepad = "Daily Goals! Visit the Board, press %s.",
		key = "interact",
	},
	-- [v3] L15: the Shop station opens (looks only; the guide never prompts a purchase).
	{
		id = "shop",
		station = "shop",
		firstOpen = "shop",
		ghost = "station",
		icon = Glyphs.ActionIcon.shop,
		touch = "New looks! Walk to the Shop.",
		keyboard = "New looks! Visit the Shop, press %s.",
		gamepad = "New looks! Visit the Shop, press %s.",
		key = "interact",
	},
}

local BY_ID: { [string]: Hint } = {}
for _, hint in LIST do
	BY_ID[hint.id] = hint
end

-- Ladder order (lowest level first); TutorialController guides to the newest pending one.
UnlockHints.List = LIST

function UnlockHints.get(id: string): Hint?
	return BY_ID[id]
end

-- The prompt line for this device ("Touch" | "KeyboardMouse" | "Gamepad").
function UnlockHints.text(hint: Hint, device: string): string
	if device == "Touch" then
		return Text.tr(hint.touch)
	end
	local template = Text.tr(if device == "Gamepad" then hint.gamepad else hint.keyboard)
	if hint.key and string.find(template, "%s", 1, true) then
		local key = Glyphs.keyFor(hint.key, device) or "?"
		return string.format(template, key)
	end
	return template
end

-- Words in a prompt; TutorialController warns in Studio if a line breaks the ≤ 8-word rule.
function UnlockHints.words(text: string): number
	local n = 0
	for _ in string.gmatch(text, "%S+") do
		n += 1
	end
	return n
end

return UnlockHints
