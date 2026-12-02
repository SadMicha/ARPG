--!strict
-- ActionButton (UI_STYLE §4 v2, §5 runs): the HUD's square combat button. A chunky tile (4 px
-- corner) with Ink outline, gloss and lip (Widgets.toyButton), the skill icon centered, an optional
-- key chip above it (PC / gamepad), and the cooldown as a dark overlay that drains from the top
-- down with big stroked seconds. Attack = yellow, skills = blue, locked = grey with a lock and the
-- unlock reason. setCooldown is cheap and allocation-free while the shown second is unchanged, so
-- the HUD may call it every frame.
--
--   local attack = ActionButton.new(canvas, { name = "attack", icon = Glyphs.skillIcon(hero, "attack"),
--       size = 90, position = UDim2.new(1, -120, 1, -120), variant = "yellow", key = "LMB" })
--   attack.setCooldown(remaining, total)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Badge = require(script.Parent.Badge)

local A = UI.Arcade
local CFG = A.action

local ActionButton = {}

export type Options = {
	name: string,
	icon: string, -- Glyphs key or emoji (Glyphs.skillIcon for the hero's skills)
	size: number, -- square side in phone points (UI.TouchButtons: attack 90, skills 64)
	position: UDim2?,
	anchor: Vector2?,
	variant: string?, -- "yellow" (Attack) | "blue" (skills, default) | any Theme.variant
	key: string?, -- key chip text above the button ("Q", "RT"); nil = no chip (touch)
	-- Show the stroked seconds only while fewer than this many remain (the HUD passes
	-- UI.Cooldown.bigNumberBelow); nil = always while cooling. The drain always shows.
	bigNumberBelow: number?,
}

export type ActionButton = {
	toy: Widgets.ToyButton, -- face, base, stroke, setPressed (InputController presses it)
	button: TextButton,
	icon: Widgets.IconView,
	drain: Widgets.Sweep, -- the draining cooldown overlay
	cooldownLabel: TextLabel,
	keyChip: Frame,
	keyLabel: TextLabel,
	lock: Frame,
	lockText: TextLabel,
	badge: Badge.Badge, -- "!" (a Spark waits), hidden by default
	setCooldown: (remaining: number, total: number) -> (), -- remaining <= 0 hides the overlay
	-- reason such as "Lv 5" (from UI/Text). keepInteractable: show the lock look but keep taking
	-- presses (the HUD lets a tap on a locked skill explain itself); isLocked() is true either way.
	setLocked: (locked: boolean, reason: string?, keepInteractable: boolean?) -> (),
	-- Touch "Button look" opacity (Settings): fades every kit part, overlays and labels included.
	setOpacity: (alpha: number) -> (),
	setKey: (text: string?) -> (),
	setIcon: (icon: string) -> (),
	setVariant: (variant: string) -> (),
	isLocked: () -> boolean,
}

function ActionButton.new(parent: Instance?, opts: Options): ActionButton
	local side = math.max(A.minTouchPx, opts.size)
	local big = side >= 80
	local toy = Widgets.toyButton(
		parent,
		opts.name,
		UDim2.fromOffset(side, side),
		opts.position,
		Theme.White,
		"",
		A.button.textPx,
		true
	)
	toy.button.AnchorPoint = opts.anchor or Vector2.new(0, 0)
	local variant = opts.variant or "blue"
	toy.setVariant(variant)
	local face = toy.face

	local icon = Widgets.icon(face, "Icon", opts.icon, math.floor(side * 0.52), UDim2.fromScale(0.72, 0.72))
	icon.root.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.root.Position = UDim2.fromScale(0.5, 0.5)
	icon.root.ZIndex = 3
	icon.text.ZIndex = 3
	icon.image.ZIndex = 3

	local drain = Widgets.sweep(face, Theme.Arcade.Dim, CFG.drainTransparency)
	local cooldownLabel = Widgets.label(
		face,
		"Cooldown",
		"",
		if big then CFG.cooldownBigPx else CFG.cooldownPx,
		UDim2.fromScale(1, 1),
		nil,
		true
	)
	cooldownLabel.TextWrapped = false
	cooldownLabel.ZIndex = 7
	cooldownLabel.Visible = false

	local lock = Widgets.frame(face, "Lock", UDim2.fromScale(1, 1), nil, Theme.Arcade.Dim)
	lock.BackgroundTransparency = 0.35
	lock.ZIndex = 8
	Widgets.cornerPx(lock, A.corner.button)
	local lockIcon = Widgets.icon(lock, "Icon", "lock", CFG.lockPx + 4, UDim2.fromScale(1, 0.55))
	lockIcon.root.ZIndex = 9
	lockIcon.text.ZIndex = 9
	lockIcon.image.ZIndex = 9
	local lockText =
		Widgets.label(lock, "Reason", "", CFG.lockPx, UDim2.new(1, 8, 0.4, 0), UDim2.new(0, -4, 0.55, 0), true)
	lockText.TextWrapped = false
	lockText.ZIndex = 9
	Widgets.fit(lockText, lockText.TextSize)
	lock.Visible = false

	local keyChip, keyLabel = Widgets.keyChip(toy.button, "Key", "", CFG.keyPx)
	keyChip.AnchorPoint = Vector2.new(0.5, 1)
	keyChip.Position = UDim2.new(0.5, 0, 0, -4)
	keyChip.ZIndex = 10
	keyLabel.ZIndex = 11

	local badge = Badge.new(toy.button, { size = 26 })

	local locked = false
	local shownSeconds = -1
	local function setCooldown(remaining: number, total: number)
		if remaining <= 0 or total <= 0 or locked then
			if shownSeconds ~= 0 then
				shownSeconds = 0
				drain.set(0)
				cooldownLabel.Visible = false
			end
			return
		end
		drain.set(remaining / total)
		local below = opts.bigNumberBelow
		local secs = if below == nil or remaining < below then math.ceil(remaining) else 0
		if secs ~= shownSeconds then
			shownSeconds = secs
			cooldownLabel.Visible = secs > 0
			if secs > 0 then
				cooldownLabel.Text = tostring(secs)
			end
		end
	end

	local function setKey(text: string?)
		local shown = text ~= nil and text ~= ""
		keyChip.Visible = shown
		if text and shown then
			keyLabel.Text = text
			keyChip.Size = UDim2.fromOffset(math.max(CFG.keyPx + 12, #text * CFG.keyPx * 0.6 + 16), CFG.keyPx + 12)
		end
	end
	setKey(opts.key)

	local function setLocked(on: boolean, reason: string?, keepInteractable: boolean?)
		locked = on == true
		lock.Visible = locked
		lockText.Text = reason or ""
		lockText.Visible = reason ~= nil and reason ~= ""
		toy.setVariant(if locked then "grey" else variant)
		toy.button.Interactable = not locked or keepInteractable == true
		if locked then
			-- setCooldown ignores a locked button, so clear the overlay directly.
			shownSeconds = 0
			drain.set(0)
			cooldownLabel.Visible = false
		end
	end

	-- Base transparencies of the parts that are not fully opaque, captured once.
	local glossPart = face:FindFirstChild("Gloss")
	local gloss: Frame? = if glossPart and glossPart:IsA("Frame") then glossPart else nil
	local glossBase = if gloss then gloss.BackgroundTransparency else 1
	local drainBase = drain.frame:FindFirstChild("Drain") :: Frame?
	local drainAlpha = if drainBase then drainBase.BackgroundTransparency else 0
	local lockAlpha = lock.BackgroundTransparency
	local function fadeTo(base: number, fade: number): number
		return base + (1 - base) * fade
	end
	local function setOpacity(alpha: number)
		local fade = 1 - math.clamp(alpha, 0, 1)
		local soft = fade * 0.6 -- icons, outlines and text stay a little more visible
		face.BackgroundTransparency = fade
		toy.base.BackgroundTransparency = fade
		toy.stroke.Transparency = soft
		local baseStroke = toy.base:FindFirstChildOfClass("UIStroke")
		if baseStroke then
			baseStroke.Transparency = soft
		end
		if gloss then
			gloss.BackgroundTransparency = fadeTo(glossBase, fade)
		end
		icon.text.TextTransparency = soft
		icon.image.ImageTransparency = soft
		for _, label in { cooldownLabel, lockText } do
			label.TextTransparency = soft
			local stroke = label:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Transparency = soft
			end
		end
		if drainBase then
			drainBase.BackgroundTransparency = fadeTo(drainAlpha, fade)
		end
		lock.BackgroundTransparency = fadeTo(lockAlpha, fade)
		lockIcon.text.TextTransparency = soft
		lockIcon.image.ImageTransparency = soft
	end

	return {
		toy = toy,
		button = toy.button,
		icon = icon,
		drain = drain,
		cooldownLabel = cooldownLabel,
		keyChip = keyChip,
		keyLabel = keyLabel,
		lock = lock,
		lockText = lockText,
		badge = badge,
		setCooldown = setCooldown,
		setLocked = setLocked,
		setOpacity = setOpacity,
		setKey = setKey,
		setIcon = icon.set,
		setVariant = function(v: string)
			variant = v
			if not locked then
				toy.setVariant(v)
			end
		end,
		isLocked = function(): boolean
			return locked
		end,
	}
end

return ActionButton
