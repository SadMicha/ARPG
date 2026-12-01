--!strict
-- The Beta pieces of the HUD (05 §4, 04 §8, GDD 3.1; ARCHITECTURE §6.8 [v3]), built here so
-- HUDController stays one readable file. HUDController owns the events and calls these:
--
--   * Beta label (UI.BetaLabel corner, Config/Beta.Label)
--   * Lumi's Lantern chip next to the Health bar while the Lantern is lit
--   * Prism Climb: the Twist banner (big icon + ≤ 4 words, then a small icon on the floor chip),
--     the Floor chip with a m:ss timer, and the FloorClear result card
--   * the wordless ending scene: letterbox bars + sound captions (05 §7 "Hearing"), HUD hidden
--   * a small speech bubble under the Bag button ("Bag full", "+3" after a Loot Sweep)
-- Pure view: no remotes, no state beyond what is on screen.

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
local IconText = require(script.Parent.IconText)
local Text = require(script.Parent.Text)
local Scale = require(script.Parent.Scale)

local BetaHud = {}

-- Local layout/feel constants (not in Config/UI; reported as contract gaps).
local EDGE = 16
local FLOOR_W = 190
local FLOOR_H = 40
local TWIST_SECONDS = 3.2 -- big banner time before it shrinks onto the floor chip
local CLEAR_SECONDS = 6 -- result card auto-close (a tap closes it sooner)
local LETTERBOX = 0.11 -- bar height as a share of the screen
local CAPTION_SECONDS = 3.5
local BUBBLE_SECONDS = 2.2
local ENDING_SAFETY = 4 -- extra seconds after the scene length before the HUD comes back anyway

-- Sound caption per Protocol.EndingBeat (Done has none: the Lumi line follows).
local ENDING_CAPTIONS: { [number]: string } = { "ending1", "ending2", "ending3", "ending4" }

export type BetaHud = {
	floorChip: Frame,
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

local function chip(parent: Instance, name: string, size: UDim2, position: UDim2?): Frame
	local f = Widgets.panel(parent, name, size, position)
	f.BackgroundColor3 = Theme.Parchment
	f.BackgroundTransparency = 0
	return f
end

local function parchmentLabel(parent: Instance, name: string, text: string, px: number, size: UDim2, pos: UDim2?)
	local l = Widgets.label(parent, name, text, px, size, pos, true)
	l.TextColor3 = Theme.TextOnParchment
	Widgets.noStroke(l)
	return l
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return Text.f("floorTime", s // 60, s % 60)
end

-- Glyphs.ActionIcon key for the Twist, and its Climb.Twists image (nil while that id is 0).
local function twistIcon(twistId: string): (string, string?)
	local def = (Climb.Twists :: any)[twistId]
	local image = def and AssetIds.content((AssetIds.Images :: any)[def.icon])
	return Glyphs.twistKey(twistId), image
end

-- `hud` is the HUD canvas (hidden during the ending), `overlay` the always-on overlay canvas.
function BetaHud.new(hud: Frame, overlay: Frame, trove: Trove.Trove, playSound: (string) -> ()): BetaHud
	-- Beta label: small, under the Settings gear (the row left of the gear holds the gift box on
	-- touch screens), never covers a button.
	local betaLabel = Widgets.label(
		hud,
		"BetaLabel",
		Text.tr(Beta.Label),
		UI.BetaLabel.textPx,
		UDim2.fromOffset(70, 20),
		UDim2.new(1, -EDGE - 72 - 16 - 56 / 2 - 35, 0, EDGE + 84),
		true
	)
	betaLabel.TextColor3 = Theme.Disabled
	betaLabel.TextXAlignment = Enum.TextXAlignment.Center
	Widgets.fit(betaLabel, UI.BetaLabel.textPx)
	betaLabel.Visible = Beta.IsBeta

	-- Lantern chip: next to the heart/Health bar so "you are stronger" reads where Health is.
	local lanternChip = chip(hud, "Lantern", UDim2.fromOffset(44, 44), UDim2.fromOffset(EDGE + 352, EDGE - 6))
	local lanternImage = AssetIds.content((AssetIds.Images :: any)[Lantern.Icon])
	if lanternImage then
		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = lanternImage
		img.Parent = lanternChip
	else
		Widgets.label(lanternChip, "Icon", Glyphs.ActionIcon.lantern, 26, UDim2.fromScale(1, 1), nil, true)
	end
	local lanternStop: (() -> ())? = nil
	lanternChip.Visible = false

	-- Floor chip + timer (top-center; the boss bar and prompt slot move down under it).
	local floorChip = chip(hud, "Floor", UDim2.fromOffset(FLOOR_W, FLOOR_H), UDim2.new(0.5, -FLOOR_W / 2, 0, EDGE - 6))
	local floorIcon = Widgets.label(floorChip, "Twist", "", 22, UDim2.fromOffset(34, FLOOR_H), UDim2.fromOffset(4, 0))
	local floorText = parchmentLabel(floorChip, "Text", "", 22, UDim2.new(0.55, -34, 1, 0), UDim2.fromOffset(38, 0))
	floorText.TextXAlignment = Enum.TextXAlignment.Left
	Widgets.fit(floorText, 22)
	local timerText = parchmentLabel(floorChip, "Timer", "", 20, UDim2.new(0.45, -8, 1, 0), UDim2.fromScale(0.55, 0))
	timerText.TextXAlignment = Enum.TextXAlignment.Right
	floorChip.Visible = false

	-- Twist banner: one big icon + its name (≤ 4 words), centered above the sacred middle.
	local twistBanner = chip(overlay, "Twist", UDim2.fromOffset(360, 190), UDim2.new(0.5, -180, 0.16, 0))
	local twistIconLabel =
		Widgets.label(twistBanner, "Icon", "", 72, UDim2.new(1, 0, 0, 96), UDim2.fromOffset(0, 6), true)
	local twistImage = Instance.new("ImageLabel")
	twistImage.BackgroundTransparency = 1
	twistImage.Size = UDim2.fromOffset(96, 96)
	twistImage.Position = UDim2.new(0.5, -48, 0, 6)
	twistImage.Visible = false
	twistImage.Parent = twistBanner
	local twistKicker = parchmentLabel(twistBanner, "Kicker", "", 18, UDim2.new(1, 0, 0, 22), UDim2.fromOffset(0, 104))
	local twistName = parchmentLabel(twistBanner, "Name", "", 34, UDim2.new(1, -20, 0, 44), UDim2.fromOffset(10, 128))
	Widgets.fit(twistName, 34)
	twistBanner.Visible = false

	-- FloorClear result card (tap to close).
	local clearCard = chip(overlay, "FloorClear", UDim2.fromOffset(380, 230), UDim2.new(0.5, -190, 0.22, 0))
	clearCard.Active = true
	local clearTitle = parchmentLabel(clearCard, "Title", "", 32, UDim2.new(1, -20, 0, 44), UDim2.fromOffset(10, 12))
	Widgets.fit(clearTitle, 32)
	local clearTime = parchmentLabel(clearCard, "Time", "", 24, UDim2.new(1, -20, 0, 32), UDim2.fromOffset(10, 62))
	local clearBest = Widgets.label(clearCard, "Best", "", 26, UDim2.new(1, -20, 0, 34), UDim2.fromOffset(10, 98), true)
	clearBest.TextColor3 = Theme.Gold
	local clearRank = parchmentLabel(clearCard, "Rank", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 136))
	local clearNext = parchmentLabel(clearCard, "Next", "", 20, UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 170))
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
	local bubble = chip(overlay, "BagBubble", UDim2.fromOffset(150, 34))
	bubble.AnchorPoint = Vector2.new(1, 0)
	local bubbleText = parchmentLabel(bubble, "Text", "", 20, UDim2.fromScale(1, 1))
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
		floorText.Text = Text.f("floor", floor)
	end

	local function stopFloor()
		timing = false
		floorChip.Visible = false
		Widgets.setIcon(floorIcon, "")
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
				lanternStop = Widgets.glow(lanternChip, Theme.Gold)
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
				icon = "crack"
				twistKicker.Text = ""
				twistName.Text = Text.f("floor", floor)
			end
			Widgets.setIcon(twistIconLabel, if image then "" else icon, 0.9)
			twistImage.Image = image or ""
			twistImage.Visible = image ~= nil
			Widgets.setIcon(floorIcon, if twistId then icon else "", 0.8)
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
			IconText.set(clearTime, "clock", Text.f("clearTime", formatTime(seconds)))
			IconText.set(
				clearBest,
				if ev.newBest == true then "star" else nil,
				if ev.newBest == true
					then Text.tr(UI.Toasts.newBest)
					else Text.f("bestFloor", tonumber(ev.bestFloor) or floor)
			)
			clearBest.TextColor3 = if ev.newBest == true then Theme.Gold else Theme.TextOnParchment
			IconText.set(
				clearRank,
				if ev.ranked == true then "trophy" else nil,
				if ev.ranked == true then Text.get("onBoard") else ""
			)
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
			local corner = Scale.toCanvas(overlay, anchor.AbsolutePosition + anchor.AbsoluteSize)
			bubble.Position = UDim2.fromOffset(corner.X, corner.Y + 6)
			bubbleText.Text = text
			bubbleText.TextColor3 = color or Theme.TextOnParchment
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
