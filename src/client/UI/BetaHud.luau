--!strict
-- The Beta pieces of the HUD (05 §4, 04 §8, GDD 3.1; ARCHITECTURE §6.8 [v3]), built here so
-- HUDController stays one readable file. HUDController owns the events and calls these:
--
--   * Beta label (UI.BetaLabel corner, Config/Beta.Label)
--   * Lumi's Lantern chip next to the Health bar while the Lantern is lit
--   * Prism Climb: the Twist banner (big icon + ≤ 4 words, then a small icon on the timer chip),
--     the timer chip under the HUD's StageTrack (which shows the Floor number), and the FloorClear
--     result card
--   * the wordless ending scene: letterbox bars + sound captions (05 §7 "Hearing"), HUD hidden
--   * a small speech bubble under the Bag button ("Bag full", "+3" after a Loot Sweep)
-- Pure view: no remotes, no state beyond what is on screen. "Chunky Arcade" look (UI_STYLE): slate
-- striped chips with Ink outlines, white stroked text, blue banners with a tilted icon.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UI = require(Shared.Config.UI)
local Beta = require(Shared.Config.Beta)
local Climb = require(Shared.Config.Climb)
local Lantern = require(Shared.Config.Lantern)
local AssetIds = require(Shared.Assets.AssetIds)
local Trove = require(Shared.Util.Trove)

local Theme = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)
local Glyphs = require(script.Parent.Glyphs)
local Text = require(script.Parent.Text)
local Scale = require(script.Parent.Scale)

local BetaHud = {}

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local EDGE = 16
local FLOOR_W = 150
local FLOOR_H = 40
local BANNER_H = 56 -- blue title banner on the Twist banner and the result card
local ICON_TILT = UI.Arcade.window.iconTilt
local TWIST_SECONDS = 3.2 -- big banner time before it shrinks onto the floor chip
local CLEAR_SECONDS = 6 -- result card auto-close (a tap closes it sooner)
local LETTERBOX = 0.11 -- bar height as a share of the screen
local CAPTION_SECONDS = 3.5
local BUBBLE_SECONDS = 2.2
local ENDING_SAFETY = 4 -- extra seconds after the scene length before the HUD comes back anyway

-- Sound caption per Protocol.EndingBeat (Done has none: the Lumi line follows).
local ENDING_CAPTIONS: { [number]: string } = { "ending1", "ending2", "ending3", "ending4" }

export type BetaHud = {
	floorChip: Frame, -- the Prism Climb timer chip; the HUD positions it (anchored at its top center)
	placeLantern: (position: UDim2) -> (),
	setLantern: (on: boolean) -> (),
	showTwist: (twistId: string?, floor: number) -> (),
	startFloor: (floor: number) -> (),
	setFloor: (floor: number) -> (),
	stopFloor: () -> (),
	inClimb: () -> boolean,
	showFloorClear: (ev: { [string]: any }) -> (),
	endingBeat: (beat: number, sceneSeconds: number) -> (),
	endEnding: () -> (),
	inEnding: () -> boolean,
	bagBubble: (anchor: GuiObject, text: string, color: Color3?) -> (),
	step: () -> (),
}

-- A slate striped chip (Widgets.panel: slate gradient, stripes, Ink outline).
local function chip(parent: Instance, name: string, size: UDim2, position: UDim2?): Frame
	return Widgets.panel(parent, name, size, position)
end

-- White stroked text above the chip's stripes.
local function chipLabel(parent: Instance, name: string, text: string, px: number, size: UDim2, pos: UDim2?)
	local l = Widgets.label(parent, name, text, px, size, pos, true)
	l.ZIndex = 3
	return l
end

-- Blue striped title banner across the top of a card (the Window look, UI_STYLE §1.4). Its color
-- follows the color-blind preset.
local function banner(card: Frame, height: number): Frame
	local b = Widgets.frame(card, "Banner", UDim2.new(1, 0, 0, height), nil, Color3.new(1, 1, 1))
	b.ZIndex = 2
	Widgets.cornerPx(b, UI.Arcade.corner.window)
	Widgets.outline(b)
	local fill = Widgets.fill(b, Theme.variant("blue"))
	Widgets.onRepaint(b, function()
		fill.Color = Theme.sequence(Theme.variant("blue"))
	end)
	local stripes = Widgets.stripes(b, UI.Arcade.stripeTransparencyBright)
	stripes.ZIndex = 2
	return b
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return Text.f("floorTime", s // 60, s % 60)
end

local function twistIcon(twistId: string): (string, string?)
	local def = (Climb.Twists :: any)[twistId]
	local image = def and AssetIds.content((AssetIds.Images :: any)[def.icon])
	return Glyphs.TwistIcon[twistId] or "?", image
end

-- `hud` is the HUD canvas (hidden during the ending), `overlay` the always-on overlay canvas.
function BetaHud.new(hud: Frame, overlay: Frame, trove: Trove.Trove, playSound: (string) -> ()): BetaHud
	-- Beta label: small, top-right, left of the icon row; never covers a button.
	local betaLabel = Widgets.label(
		hud,
		"BetaLabel",
		Text.tr(Beta.Label),
		UI.BetaLabel.textPx,
		UDim2.fromOffset(70, 24),
		-- left of the hub's top-right row (Ranks · gear · Gift), clear of the run minimap below it
		UDim2.new(1, -EDGE - 216 - 12 - 70, 0, EDGE + 24),
		true
	)
	betaLabel.TextColor3 = Theme.Arcade.GoldText
	betaLabel.TextXAlignment = Enum.TextXAlignment.Right
	Widgets.fit(betaLabel, UI.BetaLabel.textPx)
	betaLabel.Visible = Beta.IsBeta

	-- Lantern chip: on the level/XP line next to the Health bar so "you are stronger" reads where
	-- Health is (the HUD places it with placeLantern).
	local lanternChip = chip(hud, "Lantern", UDim2.fromOffset(44, 44), UDim2.fromOffset(EDGE + 352, EDGE - 6))
	-- Round chip: the panel and its stripe overlay both get a full corner.
	for _, corner in lanternChip:GetDescendants() do
		if corner:IsA("UICorner") then
			corner.CornerRadius = UDim.new(0.5, 0)
		end
	end
	local lanternImage = AssetIds.content((AssetIds.Images :: any)[Lantern.Icon])
	if lanternImage then
		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = lanternImage
		img.ZIndex = 3
		img.Parent = lanternChip
	else
		chipLabel(lanternChip, "Icon", Glyphs.ActionIcon.lantern, 26, UDim2.fromScale(1, 1))
	end
	local lanternStop: (() -> ())? = nil
	lanternChip.Visible = false

	-- Timer chip (top-center under the HUD's StageTrack, which shows the Floor number): the Twist
	-- icon and a m:ss timer. The HUD places it; the prompt slot moves down under it.
	local floorChip = chip(hud, "Floor", UDim2.fromOffset(FLOOR_W, FLOOR_H), UDim2.new(0.5, 0, 0, EDGE + 104))
	floorChip.AnchorPoint = Vector2.new(0.5, 0)
	local floorIcon = chipLabel(floorChip, "Twist", "", 24, UDim2.fromOffset(36, FLOOR_H), UDim2.fromOffset(4, 0))
	local clockIcon = chipLabel(
		floorChip,
		"Clock",
		Glyphs.ActionIcon.clock,
		20,
		UDim2.fromOffset(28, FLOOR_H),
		UDim2.fromOffset(40, 0)
	)
	clockIcon.TextColor3 = Theme.Arcade.GoldText
	local timerText = chipLabel(floorChip, "Timer", "", 24, UDim2.new(1, -76, 1, 0), UDim2.fromOffset(68, 0))
	timerText.TextXAlignment = Enum.TextXAlignment.Left
	timerText.TextColor3 = Theme.Arcade.GoldText
	floorChip.Visible = false

	-- Twist banner: a blue banner with the kicker, one big tilted icon + its name (≤ 4 words),
	-- centered above the sacred middle.
	local twistBanner = chip(overlay, "Twist", UDim2.fromOffset(360, 196), UDim2.new(0.5, -180, 0.16, 0))
	local twistTop = banner(twistBanner, 44)
	local twistKicker = chipLabel(twistTop, "Kicker", "", 26, UDim2.fromScale(1, 1))
	twistKicker.ZIndex = 4
	local twistIconLabel = chipLabel(twistBanner, "Icon", "", 72, UDim2.new(1, 0, 0, 92), UDim2.fromOffset(0, 46))
	twistIconLabel.Rotation = ICON_TILT
	local twistImage = Instance.new("ImageLabel")
	twistImage.BackgroundTransparency = 1
	twistImage.Size = UDim2.fromOffset(88, 88)
	twistImage.Position = UDim2.new(0.5, -44, 0, 48)
	twistImage.Rotation = ICON_TILT
	twistImage.ZIndex = 3
	twistImage.Visible = false
	twistImage.Parent = twistBanner
	local twistName = chipLabel(twistBanner, "Name", "", 34, UDim2.new(1, -20, 0, 48), UDim2.fromOffset(10, 140))
	twistName.TextColor3 = Theme.Arcade.GoldText
	Widgets.fit(twistName, 34)
	twistBanner.Visible = false

	-- FloorClear result card (tap to close).
	local clearCard = chip(overlay, "FloorClear", UDim2.fromOffset(380, 240), UDim2.new(0.5, -190, 0.22, 0))
	clearCard.Active = true
	local clearTop = banner(clearCard, BANNER_H)
	local clearTitle = chipLabel(clearTop, "Title", "", 32, UDim2.new(1, -20, 1, 0), UDim2.fromOffset(10, 0))
	clearTitle.ZIndex = 4
	Widgets.fit(clearTitle, 32)
	local clearTime = chipLabel(clearCard, "Time", "", 24, UDim2.new(1, -20, 0, 32), UDim2.fromOffset(10, BANNER_H + 8))
	local clearBest =
		chipLabel(clearCard, "Best", "", 28, UDim2.new(1, -20, 0, 36), UDim2.fromOffset(10, BANNER_H + 42))
	clearBest.TextColor3 = Theme.Arcade.GoldText
	local clearRank =
		chipLabel(clearCard, "Rank", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, BANNER_H + 82))
	local clearNext =
		chipLabel(clearCard, "Next", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, BANNER_H + 114))
	local clearTap = Instance.new("TextButton")
	clearTap.Name = "Tap"
	clearTap.BackgroundTransparency = 1
	clearTap.Text = ""
	clearTap.Size = UDim2.fromScale(1, 1)
	clearTap.ZIndex = 5
	clearTap.Parent = clearCard
	clearCard.Visible = false

	-- Ending scene: letterbox bars + one caption line above the lower bar.
	local barTop = Widgets.frame(overlay, "LetterTop", UDim2.fromScale(1, 0), nil, Theme.Ink)
	local barBottom = Widgets.frame(overlay, "LetterBottom", UDim2.fromScale(1, 0), UDim2.fromScale(0, 1), Theme.Ink)
	barBottom.AnchorPoint = Vector2.new(0, 1)
	barTop.ZIndex, barBottom.ZIndex = 30, 30
	barTop.Visible, barBottom.Visible = false, false
	local caption = Widgets.label(
		overlay,
		"Caption",
		"",
		24,
		UDim2.new(0.8, 0, 0, 36),
		UDim2.new(0.1, 0, 1 - LETTERBOX, -44),
		false
	)
	caption.ZIndex = 31
	caption.Visible = false

	-- Bag bubble (one at a time; a new text replaces the old one).
	local bubble = chip(overlay, "BagBubble", UDim2.fromOffset(150, 36))
	bubble.AnchorPoint = Vector2.new(0.5, 0)
	local bubbleText = chipLabel(bubble, "Text", "", 20, UDim2.fromScale(1, 1))
	Widgets.fit(bubbleText, 20)
	bubble.Visible = false

	local climbFloor = 0
	local climbStartedAt = 0
	local timing = false
	local shownSecond = -1
	local twistToken, clearToken, captionToken, bubbleToken, endingToken = 0, 0, 0, 0, 0
	local ending = false

	local function setFloor(floor: number)
		climbFloor = floor
	end

	local function stopFloor()
		timing = false
		floorChip.Visible = false
		floorIcon.Text = ""
		climbFloor = 0
	end

	local function hideClear()
		clearToken += 1
		clearCard.Visible = false
	end

	local function endEnding()
		if not ending then
			return
		end
		ending = false
		endingToken += 1
		captionToken += 1
		caption.Visible = false
		hud.Visible = true
		if Widgets.isReducedMotion() then
			barTop.Visible, barBottom.Visible = false, false
			return
		end
		Widgets.tween(barTop, 0.4, { Size = UDim2.fromScale(1, 0) })
		Widgets.tween(barBottom, 0.4, { Size = UDim2.fromScale(1, 0) })
		local token = endingToken
		task.delay(0.4, function()
			if token == endingToken then
				barTop.Visible, barBottom.Visible = false, false
			end
		end)
	end

	trove:Connect(clearTap.Activated, function()
		playSound("UIClick")
		hideClear()
	end)

	local api: BetaHud = {
		floorChip = floorChip,
		placeLantern = function(position: UDim2)
			lanternChip.Position = position
		end,
		setLantern = function(on: boolean)
			if on == lanternChip.Visible then
				return
			end
			lanternChip.Visible = on
			if lanternStop then
				lanternStop()
				lanternStop = nil
			end
			if on then
				Widgets.pop(lanternChip, 0.4)
				lanternStop = Widgets.glow(lanternChip, Theme.Arcade.GoldText)
				playSound("LanternOn")
			end
		end,
		showTwist = function(twistId: string?, floor: number)
			setFloor(floor)
			twistToken += 1
			local token = twistToken
			local icon, image = "", nil
			if twistId then
				icon, image = twistIcon(twistId)
				local def = (Climb.Twists :: any)[twistId]
				twistKicker.Text = Text.get("twist")
				twistName.Text = Text.tr(if def then def.name else twistId)
			else
				-- Below Climb.TwistFromFloor there is no Twist: the banner just says the floor.
				icon = Glyphs.ActionIcon.crack
				twistKicker.Text = ""
				twistName.Text = Text.f("floor", floor)
			end
			twistIconLabel.Text = if image then "" else icon
			twistImage.Image = image or ""
			twistImage.Visible = image ~= nil
			floorIcon.Text = if twistId then icon else ""
			twistBanner.Visible = true
			Widgets.pop(twistBanner, 0.25)
			if twistId then
				playSound("TwistReveal")
			end
			task.delay(TWIST_SECONDS, function()
				if token == twistToken then
					twistBanner.Visible = false
					if floorChip.Visible and twistId then
						Widgets.pop(floorIcon, 0.5) -- "it went here"
					end
				end
			end)
		end,
		startFloor = function(floor: number)
			setFloor(floor)
			climbStartedAt = os.clock()
			timing = true
			shownSecond = -1
			floorChip.Visible = true
			hideClear()
		end,
		setFloor = setFloor,
		stopFloor = stopFloor,
		inClimb = function(): boolean
			return floorChip.Visible
		end,
		showFloorClear = function(ev: { [string]: any })
			timing = false
			local floor = tonumber(ev.floor) or climbFloor
			local seconds = tonumber(ev.seconds) or (os.clock() - climbStartedAt)
			timerText.Text = formatTime(seconds)
			clearTitle.Text = Text.f("floorCleared", floor)
			clearTime.Text = Glyphs.ActionIcon.clock .. " " .. Text.f("clearTime", formatTime(seconds))
			clearBest.Text = if ev.newBest == true
				then Glyphs.ActionIcon.star .. " " .. Text.tr(UI.Toasts.newBest)
				else Text.f("bestFloor", tonumber(ev.bestFloor) or floor)
			clearBest.TextColor3 = if ev.newBest == true then Theme.Arcade.GoldText else Theme.Text
			clearRank.Text = if ev.ranked == true then Glyphs.ActionIcon.trophy .. " " .. Text.get("onBoard") else ""
			local nextFloor = tonumber(ev.nextFloor)
			clearNext.Text = if nextFloor then Text.f("nextFloor", nextFloor) else ""
			clearToken += 1
			local token = clearToken
			clearCard.Visible = true
			Widgets.pop(clearCard, 0.2)
			playSound("FloorClear")
			task.delay(CLEAR_SECONDS, function()
				if token == clearToken then
					clearCard.Visible = false
				end
			end)
		end,
		endingBeat = function(beat: number, sceneSeconds: number)
			if beat >= #ENDING_CAPTIONS + 1 then
				endEnding()
				return
			end
			if not ending then
				ending = true
				endingToken += 1
				hud.Visible = false
				barTop.Visible, barBottom.Visible = true, true
				local target = UDim2.fromScale(1, LETTERBOX)
				if Widgets.isReducedMotion() then
					barTop.Size, barBottom.Size = target, target
				else
					Widgets.tween(barTop, 0.6, { Size = target })
					Widgets.tween(barBottom, 0.6, { Size = target })
				end
				-- Never strand the player without a HUD if the Done beat is lost.
				local token = endingToken
				task.delay(sceneSeconds + ENDING_SAFETY, function()
					if token == endingToken then
						endEnding()
					end
				end)
			end
			local key = ENDING_CAPTIONS[beat]
			if key == nil then
				return
			end
			captionToken += 1
			local token = captionToken
			caption.Text = Text.get(key)
			caption.Visible = true
			caption.TextTransparency = 0
			task.delay(CAPTION_SECONDS, function()
				if token == captionToken then
					caption.Visible = false
				end
			end)
		end,
		endEnding = endEnding,
		inEnding = function(): boolean
			return ending
		end,
		bagBubble = function(anchor: GuiObject, text: string, color: Color3?)
			-- Centered under the Bag tile (its label sits on the tile's bottom edge).
			local bottom = Scale.toCanvas(
				overlay,
				anchor.AbsolutePosition + Vector2.new(anchor.AbsoluteSize.X / 2, anchor.AbsoluteSize.Y)
			)
			bubble.Position = UDim2.fromOffset(bottom.X, bottom.Y + 8)
			bubbleText.Text = text
			bubbleText.TextColor3 = color or Theme.Text
			bubbleToken += 1
			local token = bubbleToken
			bubble.Visible = anchor.Visible
			Widgets.pop(bubble, 0.2)
			task.delay(BUBBLE_SECONDS, function()
				if token == bubbleToken then
					bubble.Visible = false
				end
			end)
		end,
		step = function()
			if not timing then
				return
			end
			local elapsed = math.floor(os.clock() - climbStartedAt)
			if elapsed ~= shownSecond then
				shownSecond = elapsed
				timerText.Text = formatTime(elapsed)
			end
		end,
	}
	return api
end

return BetaHud
