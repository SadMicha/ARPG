--!strict
-- Client half of the prologue script (05 §1-§3; ARCHITECTURE §6.8). The server decides which beat
-- is active (TutorialBeat / TutorialBeatDone); this controller only shows it: one ≤ 8-word prompt
-- with an icon in the HUD prompt slot, a device-specific ghost hint (finger / key / pad button)
-- pointing at the right control, a golden ground trail to the beat's target, one bigger re-hint
-- after 8 s, a "Still there?" bubble after 60 s idle, the hero card at the statues and unlock
-- toasts. Nothing here can complete a beat by itself except the Intents the player triggers
-- (PickHero, and the Bag's "bagOpened" ack).
--
-- [v2] Unlock guide (05 §3.1 step 2): after the prologue, the newest unlocked system that was
-- never opened gets one ≤ 8-word prompt worded for the device (UI/UnlockHints), a golden trail and
-- a glow on its hub station, and the ghost hint on the right control. It ends for good with that
-- system's Simple Mode first open (tutorial.firstOpens). The travel screen moved to the HUD.
--
-- [v3] Vela's statue is playable (★★, no ribbon: data in Config/Heroes). The Queen Clatterclaw
-- ending scene is wordless: while it runs no prompt, ghost or trail shows. The Shop (L15) gets the
-- same one-line station guide as the other hub systems (UI/UnlockHints). Words come from UI/Text.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local Zones = require(Shared.Config.Zones)
local Progression = require(Shared.Config.Progression)
local Heroes = require(Shared.Config.Heroes)
local Hub = require(Shared.Config.Hub)
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)
local Pool = require(Shared.Util.Pool)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Glyphs = require(UIFolder.Glyphs)
local HeroCard = require(UIFolder.HeroCard)
local UnlockHints = require(UIFolder.UnlockHints)
local Text = require(UIFolder.Text)

-- Local feel constants (not in Config; reported as contract gaps).
local TRAIL_SPACING = 3 -- studs between golden chevrons
local TRAIL_MAX = 16 -- chevrons
local TRAIL_HIDE_WITHIN = 4 -- studs from the target
local TRAIL_HZ = 10
local GHOST_BOB_PX = 10
local GHOST_BIG = 1.5 -- re-hint scale
local PROMPT_DISC = 72 -- round icon disc over the prompt banner's left end
local SKILL_LOOP_SECONDS = 2.5 -- hero card skill preview cadence
local DONE_FLASH_SECONDS = 0.6
local TOAST_DEFER_MAX = 10 -- seconds an unlock toast may wait for combat to end (05 §1.6)
local GUIDE_GHOST_RANGE = 40 -- studs: the station ghost only shows when the station is this close
local GUIDE_ARRIVED = 9 -- studs: at the station the trail stops (the prompt stays until it is opened)
local SKILL_HINT_SECONDS = 8 -- a skill unlock outside the prologue is pointed at for this long
-- Menus that cover the world: while one is open the guide hides its ghost and trail.
local MENUS = {
	"BagController",
	"MapController",
	"ForgeController",
	"HeroPickerController",
	"SparkController",
	"PartyController",
	"DailyController",
}

local Beat = Protocol.TutorialBeat
local Failsafes = Zones.Prologue.Failsafes

local TutorialController = {}

local registry: Types.Registry
local trove = Trove.new()
local beatTrove = trove:Extend()
local localPlayer = Players.LocalPlayer

local canvas: Frame
local ghost: Frame
local ghostHand: TextLabel
local ghostChip: Frame
local ghostChipText: TextLabel
local ghostScale: UIScale
local moveRing: Frame
local bubble: Frame
local promptChip: Frame
local promptIcon: TextLabel
local promptText: TextLabel
local heroCard: HeroCard.View
local trailFolder: Folder
local trailPool: Pool.Pool<Part>
local trailParts: { Part } = {}
local statueHighlight: Highlight? = nil

-- Active beat
local beat = 0
local cinematicUntil = 0 -- the wordless ending scene runs until this os.clock()
local beatPrompt: string? = nil
local beatGhost: string? = nil
local targetX: number? = nil
local targetZ: number? = nil
local beatStartedAt = 0
local rehinted = false
local lastInputAt = 0
local trailAccumulator = 0
local eliteSeen = false
local promptToken = 0 -- bumps on every new prompt so a late "✓" fade never hides it

-- Unlock guide (only while no prologue beat is active)
local guide: UnlockHints.Hint? = nil
local guideStartedAt = 0
local guideRehinted = false
local guideGlow: Highlight? = nil
local skillHint: UnlockHints.Hint? = nil -- a skill unlocked outside the prologue (rare: L6 second hero)
local skillHintUntil = 0

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function playSound(key: string)
	local Audio = controller("AudioController")
	if Audio and Audio.play then
		Audio.play(key)
	end
end

local function inputKind(): string
	local Input = controller("InputController")
	return if Input and Input.getInputKind then Input.getInputKind() else "KeyboardMouse"
end

local function heroRoot(): BasePart?
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function clientFx(): Folder
	local existing = Workspace:FindFirstChild("ClientFx")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "ClientFx"
	f.Parent = Workspace
	return f
end

local function prologueDone(): boolean
	local p = ClientState.get()
	return p ~= nil and p.tutorial.prologueDone == true
end

local function heroPicked(): boolean
	local p = ClientState.get()
	return p ~= nil and p.tutorial.heroPicked == true
end

local function iconForBeat(b: number, ghostKind: string?): string
	if b == Beat.Elite then
		return Glyphs.ActionIcon.crown
	elseif b == Beat.Portal then
		return Glyphs.ActionIcon.portal
	elseif b == Beat.HubMap then
		return "🗺️"
	elseif b == Beat.PickHero then
		return "⭐"
	elseif b == Beat.Grab then
		return Glyphs.ActionIcon.bag
	end
	return if ghostKind then (Glyphs.ActionIcon :: any)[ghostKind] or Glyphs.ActionIcon.info else Glyphs.ActionIcon.info
end

-- A ladder step is "live" unless every system it adds is a reserved slot (Progression.NotYetLive):
-- Welcome Gifts and the Season bar get no toast and no glow yet (ARCHITECTURE §5.4).
local function stepIsLive(step: any): boolean
	if #step.system == 0 then
		return true
	end
	for _, id in step.system do
		if not (Progression.NotYetLive :: any)[id] then
			return true
		end
	end
	return false
end

-- Ladder toast for an unlock id, if that step has one.
local function toastFor(id: string): string?
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return if stepIsLive(step) then (step :: any).toast else nil
		end
	end
	return nil
end

-- In the prologue the beats already say "New skill!" etc.; do not say it twice.
local function coveredByBeat(text: string): boolean
	if prologueDone() then
		return false
	end
	for _, def in Zones.Beats do
		if (def :: any).prompt == text then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------------------------
-- Build

local function buildGhost()
	ghost = Widgets.frame(canvas, "Ghost", UDim2.fromOffset(80, 80))
	ghost.AnchorPoint = Vector2.new(0.5, 0)
	ghost.Visible = false
	ghost.ZIndex = 20
	ghostScale = Instance.new("UIScale")
	ghostScale.Parent = ghost
	ghostHand = Widgets.label(ghost, "Hand", "👆", 52, UDim2.fromOffset(80, 64), nil, true)
	ghostHand.ZIndex = 21
	ghostChip, ghostChipText = Widgets.keyChip(ghost, "Key", "", 22)
	ghostChip.AnchorPoint = Vector2.new(0.5, 0)
	ghostChip.Position = UDim2.new(0.5, 0, 0, 6)
	ghostChip.ZIndex = 21
	ghostChipText.ZIndex = 22

	-- Touch "move" hint: a joystick ring the ghost thumb circles in (a dark disc, white ring, Ink edge).
	moveRing = Widgets.frame(canvas, "MoveRing", UDim2.fromOffset(130, 130), nil, Theme.Arcade.Trough)
	moveRing.BackgroundTransparency = 0.6
	moveRing.AnchorPoint = Vector2.new(0.5, 0.5)
	moveRing.Position = UDim2.fromScale(0.16, 0.72)
	Widgets.corner(moveRing, 0.5)
	Widgets.outline(moveRing)
	local inner = Widgets.frame(moveRing, "Ring", UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5))
	Widgets.corner(inner, 0.5)
	Widgets.stroke(inner, 4, Theme.White, 0.15)
	moveRing.Visible = false
end

local function buildBubble()
	-- "Still there?": a slate chip with white stroked text (UI_STYLE §1).
	bubble = Widgets.panel(canvas, "StillThere", UDim2.fromOffset(240, 60))
	bubble.AnchorPoint = Vector2.new(0.5, 1)
	bubble.Position = UDim2.fromScale(0.5, 0.42)
	local text = Widgets.label(bubble, "Text", Text.get("stillThere"), 24, UDim2.fromScale(1, 1), nil, true)
	text.ZIndex = 3
	Widgets.fit(text, 24)
	bubble.Visible = false
end

-- The prompt (UI_STYLE §6 "Toasts and unlocks"): a slate striped banner with a big square blue
-- icon tile tilted over its left end and one white stroked line (≤ 8 words).
local function buildPrompt(anchor: GuiObject)
	promptChip = Widgets.panel(anchor, "Prompt", UDim2.fromScale(1, 1))
	promptChip.Visible = false
	local disc = Widgets.frame(
		promptChip,
		"IconDisc",
		UDim2.fromOffset(PROMPT_DISC, PROMPT_DISC),
		UDim2.new(0, -PROMPT_DISC / 4, 0.5, -PROMPT_DISC / 2),
		Color3.new(1, 1, 1)
	)
	disc.ZIndex = 4
	disc.Rotation = UI.Arcade.window.iconTilt
	Widgets.cornerPx(disc, UI.Arcade.corner.tile)
	Widgets.outline(disc)
	local fill = Widgets.fill(disc, Theme.variant("blue"))
	Widgets.onRepaint(disc, function()
		fill.Color = Theme.sequence(Theme.variant("blue"))
	end)
	promptIcon = Widgets.label(disc, "Icon", "", 36, UDim2.fromScale(1, 1), nil, true)
	promptIcon.ZIndex = 5
	local left = PROMPT_DISC * 3 / 4 + 10
	promptText =
		Widgets.label(promptChip, "Text", "", 30, UDim2.new(1, -left - 12, 1, 0), UDim2.fromOffset(left, 0), true)
	promptText.TextXAlignment = Enum.TextXAlignment.Left
	promptText.ZIndex = 3
	Widgets.fit(promptText, 30)
end

local function newTrailPart(): Part
	local p = Instance.new("Part")
	p.Name = "Trail"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = Theme.Gold
	p.Size = Vector3.new(0.9, 0.1, 1.4)
	p.Transparency = 0.15
	return p
end

---------------------------------------------------------------------------------------------
-- What is being guided right now: a prologue beat wins, then a skill hint, then the unlock guide

local function menuOpen(): boolean
	for _, name in MENUS do
		local c = controller(name)
		if c and c.isOpen and c.isOpen() then
			return true
		end
	end
	return false
end

local function activeHint(): UnlockHints.Hint?
	if beat ~= 0 or cinematicUntil > os.clock() then
		return nil
	end
	if skillHint and os.clock() < skillHintUntil then
		return skillHint
	end
	return guide
end

local function currentGhost(): string?
	if beat ~= 0 then
		return beatGhost
	end
	local hint = activeHint()
	if hint == nil or menuOpen() then
		return nil
	end
	return hint.ghost
end

local function ghostStartedAt(): number
	return if beat ~= 0 then beatStartedAt else guideStartedAt
end

-- The hub station the guide leads to (Config/Hub positions, so it works before streaming).
local function guidePoint(): (number?, number?)
	local hint = activeHint()
	local station = hint and hint.station
	local def = station and (Hub.Stations :: any)[station]
	if def == nil or not ClientState.inHub() then
		return nil, nil
	end
	return def.pos[1], def.pos[2]
end

local function trailTarget(): (number?, number?)
	if beat ~= 0 then
		return targetX, targetZ
	end
	if menuOpen() then
		return nil, nil
	end
	local gx, gz = guidePoint()
	local root = heroRoot()
	if gx == nil or gz == nil or root == nil then
		return nil, nil
	end
	local dx, dz = (gx :: number) - root.Position.X, (gz :: number) - root.Position.Z
	if dx * dx + dz * dz <= GUIDE_ARRIVED * GUIDE_ARRIVED then
		return nil, nil
	end
	return gx, gz
end

---------------------------------------------------------------------------------------------
-- Golden trail (pooled parts, refreshed at TRAIL_HZ)

local function clearTrail()
	for i = #trailParts, 1, -1 do
		trailPool:Release(trailParts[i])
		trailParts[i] = nil
	end
end

local function updateTrail()
	local root = heroRoot()
	local goalX, goalZ = trailTarget()
	if goalX == nil or goalZ == nil or root == nil then
		clearTrail()
		return
	end
	local tx, tz = goalX :: number, goalZ :: number
	local px, pz = root.Position.X, root.Position.Z
	local dx, dz = tx - px, tz - pz
	local dist = math.sqrt(dx * dx + dz * dz)
	local count = if dist <= TRAIL_HIDE_WITHIN then 0 else math.min(TRAIL_MAX, math.floor(dist / TRAIL_SPACING))
	while #trailParts < count do
		local part = trailPool:Get()
		part.Parent = trailFolder
		table.insert(trailParts, part)
	end
	while #trailParts > count do
		trailPool:Release(table.remove(trailParts) :: Part)
	end
	if count == 0 then
		return
	end
	local ux, uz = dx / dist, dz / dist
	local wave = os.clock() * 4
	for i, part in trailParts do
		local d = i * TRAIL_SPACING
		local x, z = px + ux * d, pz + uz * d
		part.CFrame = CFrame.lookAt(Vector3.new(x, 0.08, z), Vector3.new(x + ux, 0.08, z + uz))
		-- A brightness wave runs toward the target so the trail reads as "this way".
		part.Transparency = 0.15 + 0.5 * (0.5 + 0.5 * math.sin(wave - i * 0.6))
	end
end

---------------------------------------------------------------------------------------------
-- Ghost hint

-- What the ghost points at for the active beat: a GuiObject, a world point, or a fixed spot.
local function ghostTarget(): (GuiObject?, Vector3?)
	local kind = currentGhost()
	if kind == nil then
		return nil, nil
	end
	local HUD = controller("HUDController")
	local Bag = controller("BagController")
	if kind == "adventure" then
		local button = HUD and HUD.getAdventureButton and HUD.getAdventureButton()
		return button, nil
	elseif kind == "station" then
		local gx, gz = guidePoint()
		local root = heroRoot()
		if gx == nil or gz == nil or root == nil then
			return nil, nil
		end
		local dx, dz = (gx :: number) - root.Position.X, (gz :: number) - root.Position.Z
		if dx * dx + dz * dz > GUIDE_GHOST_RANGE * GUIDE_GHOST_RANGE then
			return nil, nil -- far away: the trail leads, the ghost waits at the station
		end
		return nil, Vector3.new(gx :: number, 4, gz :: number)
	elseif kind == "bag" then
		if Bag and Bag.isOpen and Bag.isOpen() then
			return nil, nil
		end
		return if HUD then HUD.getBagButton() else nil, nil
	elseif kind == "equip" then
		local equip = Bag and Bag.getEquipButton and Bag.getEquipButton()
		if equip then
			return equip, nil
		end
		-- Bag closed again: point back at the Bag button.
		if Bag and Bag.isOpen and not Bag.isOpen() and HUD then
			return HUD.getBagButton(), nil
		end
		return nil, nil
	elseif kind == "tap" then
		if beat == Beat.Grab then
			local Labels = controller("LootLabelController")
			local pos = Labels and Labels.getNearestPosition and Labels.getNearestPosition()
			if pos then
				return nil, pos
			end
		end
		if targetX and targetZ then
			return nil, Vector3.new(targetX :: number, 3, targetZ :: number)
		end
		return nil, nil
	elseif kind == "move" then
		return nil, nil
	end
	return if HUD and HUD.getSlotButton then HUD.getSlotButton(kind) else nil, nil
end

-- Glyph text for the ghost on this device; nil = show the finger.
local function ghostGlyph(kind: string, device: string): string?
	if device == "Touch" then
		return nil
	end
	if kind == "adventure" then
		return Glyphs.keyFor("map", device)
	elseif kind == "station" then
		return Glyphs.keyFor("interact", device)
	end
	if kind == "tap" then
		if beat == Beat.Grab then
			return Glyphs.keyFor("pickup", device)
		end
		-- Statues and the Map stand use ProximityPrompts: E on keyboard, X on a pad.
		return if device == "Gamepad" then "X" else "E"
	end
	return Glyphs.keyFor(kind, device)
end

local function refreshGhostLook()
	local kind = currentGhost()
	if kind == nil then
		return
	end
	local device = inputKind()
	local glyph = ghostGlyph(kind, device)
	ghostHand.Visible = glyph == nil
	ghostChip.Visible = glyph ~= nil
	if glyph then
		ghostChipText.Text = glyph
		ghostChip.Size = UDim2.fromOffset(math.max(44, #glyph * 14 + 20), 40)
	elseif kind == "move" then
		ghostHand.Text = "👍"
	else
		ghostHand.Text = "👆"
	end
end

local function updateGhost(now: number)
	local kind = currentGhost()
	if kind == nil then
		ghost.Visible = false
		moveRing.Visible = false
		return
	end
	local started = ghostStartedAt()
	-- Reduced Motion: the ghost holds still on its target (it still points; it just does not bob).
	local calm = Widgets.isReducedMotion()
	local bob = if calm then 0 else math.abs(math.sin((now - started) * 4)) * GHOST_BOB_PX
	if kind == "move" then
		local touch = inputKind() == "Touch"
		moveRing.Visible = touch
		-- Thumb circles inside the joystick ring; keys sit bottom-left on PC/pad.
		local a = if calm then math.pi / 2 else (now - started) * 2
		local center = moveRing.Position
		ghost.Position = center + UDim2.fromOffset(math.cos(a) * 28, math.sin(a) * 28 - 30)
		ghost.Visible = true
		return
	end
	moveRing.Visible = false
	local gui, world = ghostTarget()
	local screen: Vector2? = nil
	if gui and gui.Visible and gui.AbsoluteSize.X > 0 then
		screen = gui.AbsolutePosition + gui.AbsoluteSize / 2
	elseif world then
		local camera = Workspace.CurrentCamera
		if camera then
			local p, onScreen = camera:WorldToScreenPoint(world)
			if onScreen then
				screen = Vector2.new(p.X, p.Y)
			end
		end
	end
	if screen == nil then
		ghost.Visible = false
		return
	end
	local local2 = Scale.toCanvas(canvas, screen)
	-- The fingertip touches the target from below, bobbing like a tap.
	ghost.Position = UDim2.fromOffset(local2.X, local2.Y + 6 + bob)
	ghost.Visible = true
end

---------------------------------------------------------------------------------------------
-- Statue glow (05 §2: after 20 s idle, Brann's statue glows; never auto-pick)

local function findStatue(heroId: string): Instance?
	for _, inst in CollectionService:GetTagged(Protocol.Tag.Interactable) do
		if inst:GetAttribute(Protocol.Attr.HeroId) == heroId then
			local model = inst:FindFirstAncestorOfClass("Model")
			if model and model:GetAttribute(Protocol.Attr.HeroId) == heroId then
				return model
			end
			return inst
		end
	end
	local world = Workspace:FindFirstChild("World")
	if world then
		for _, d in world:GetDescendants() do
			if d:IsA("Model") and d:GetAttribute(Protocol.Attr.HeroId) == heroId then
				return d
			end
		end
	end
	return nil
end

local function setStatueGlow(on: boolean)
	if not on then
		if statueHighlight then
			statueHighlight:Destroy()
			statueHighlight = nil
		end
		return
	end
	if statueHighlight then
		return
	end
	local statue = findStatue(Heroes.Starting)
	if statue == nil then
		return
	end
	local h = Instance.new("Highlight")
	h.Name = "StatueGlow"
	h.Adornee = statue
	h.FillColor = Theme.Gold
	h.OutlineColor = Theme.White
	h.FillTransparency = 0.7
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Parent = clientFx()
	TweenService:Create(h, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		FillTransparency = 0.25,
	}):Play()
	statueHighlight = h
end

---------------------------------------------------------------------------------------------
-- Beats

local function hidePrompt(success: boolean)
	if not promptChip.Visible then
		return
	end
	if success then
		promptIcon.Text = "✓"
		promptIcon.TextColor3 = Theme.Better
		Widgets.pop(promptChip, 0.15)
		local token = promptToken
		task.delay(DONE_FLASH_SECONDS, function()
			-- A newer prompt may have taken the slot meanwhile.
			if promptToken == token then
				promptChip.Visible = false
			end
		end)
	else
		promptChip.Visible = false
	end
end

local function endBeat(success: boolean)
	beatTrove:Clean()
	hidePrompt(success)
	beat = 0
	beatPrompt, beatGhost = nil, nil
	targetX, targetZ = nil, nil
	ghost.Visible = false
	moveRing.Visible = false
	bubble.Visible = false
	ghostScale.Scale = 1
	rehinted = false
	clearTrail()
	setStatueGlow(false)
	guideStartedAt = os.clock()
end

local function showPrompt(text: string, icon: string)
	promptToken += 1
	promptIcon.Text = icon
	promptIcon.TextColor3 = Theme.White
	promptText.Text = text
	promptChip.Visible = true
	Widgets.pop(promptChip, 0.2)
end

local function startBeat(ev: any)
	local b = tonumber(ev.beat) or 0
	if beat ~= 0 then
		endBeat(false) -- replaced without a Done (only one beat is ever active)
	end
	if b == 0 or b == Beat.Done then
		return
	end
	beat = b
	beatPrompt = if type(ev.prompt) == "string" then ev.prompt else nil
	beatGhost = if type(ev.ghost) == "string" then ev.ghost else nil
	targetX, targetZ = tonumber(ev.targetX), tonumber(ev.targetZ)
	beatStartedAt = os.clock()
	lastInputAt = beatStartedAt
	rehinted = false
	if beatPrompt then
		showPrompt(beatPrompt, iconForBeat(b, beatGhost))
	end
	refreshGhostLook()
	if b == Beat.PickHero then
		-- Glow Brann's statue if nobody picked after statueGlowSeconds.
		local token = beatStartedAt
		beatTrove:Add(task.delay(Failsafes.statueGlowSeconds, function()
			if beat == Beat.PickHero and beatStartedAt == token and not heroPicked() then
				setStatueGlow(true)
			end
		end))
	end
	if b == Beat.Elite then
		eliteSeen = true
	end
end

local function stepFailsafes(now: number)
	if beat == 0 then
		return
	end
	-- Re-hint once with a bigger ghost and a soft ding (05 §2.3).
	if not rehinted and now - beatStartedAt >= Failsafes.rehintSeconds then
		rehinted = true
		if beatGhost then
			ghostScale.Scale = GHOST_BIG
			playSound("UIConfirm")
		end
		if promptChip.Visible then
			Widgets.pop(promptChip, 0.25)
		end
	end
	local idle = now - lastInputAt >= Failsafes.stillThereSeconds
	if idle ~= bubble.Visible then
		bubble.Visible = idle
		if idle then
			Widgets.pop(bubble, 0.2)
		end
	end
end

---------------------------------------------------------------------------------------------
-- Unlock guide (05 §3.1 step 2)

local function findStationModel(stationId: string): Instance?
	for _, inst in CollectionService:GetTagged(Protocol.Tag.Station) do
		if inst:GetAttribute(Protocol.Attr.StationId) == stationId then
			local model = inst:FindFirstAncestorOfClass("Model")
			return model or inst
		end
	end
	return nil
end

local function setGuideGlow(stationId: string?)
	if guideGlow then
		guideGlow:Destroy()
		guideGlow = nil
	end
	if stationId == nil or not ClientState.inHub() then
		return
	end
	local model = findStationModel(stationId)
	if model == nil then
		return -- not streamed in yet; refreshGuide runs again on the next change
	end
	local h = Instance.new("Highlight")
	h.Name = "UnlockGlow"
	h.Adornee = model
	h.FillColor = Theme.Gold
	h.OutlineColor = Theme.White
	h.FillTransparency = 0.75
	h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	h.Parent = clientFx()
	TweenService:Create(h, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		FillTransparency = 0.35,
	}):Play()
	guideGlow = h
end

local function hintDone(hint: UnlockHints.Hint): boolean
	return hint.firstOpen ~= nil and ClientState.firstOpenDone(hint.firstOpen :: string)
end

-- The newest unlocked system that was never opened, in the hub after the prologue.
local function pickGuide(): UnlockHints.Hint?
	if not prologueDone() or not ClientState.inHub() then
		return nil
	end
	for i = #UnlockHints.List, 1, -1 do
		local hint = UnlockHints.List[i]
		if
			hint.station
			and not (Progression.NotYetLive :: any)[hint.id]
			and ClientState.isUnlocked(hint.id)
			and not hintDone(hint)
		then
			return hint
		end
	end
	return nil
end

local function showHintPrompt()
	local hint = activeHint()
	if hint == nil then
		return
	end
	showPrompt(UnlockHints.text(hint, inputKind()), hint.icon)
	refreshGhostLook()
end

local function refreshGuide()
	local nextGuide = pickGuide()
	if nextGuide == guide then
		-- Same guide; the station may have streamed in since the last try.
		if guide and guideGlow == nil then
			setGuideGlow(guide.station)
		end
		return
	end
	local finished = guide ~= nil and hintDone(guide :: UnlockHints.Hint)
	guide = nextGuide
	guideStartedAt = os.clock()
	guideRehinted = false
	ghostScale.Scale = 1
	setGuideGlow(if nextGuide then nextGuide.station else nil)
	if beat ~= 0 then
		return -- the beat owns the prompt slot; the guide shows when it ends
	end
	if nextGuide then
		if finished then
			hidePrompt(true)
			task.delay(DONE_FLASH_SECONDS, function()
				if beat == 0 and guide == nextGuide then
					showHintPrompt()
				end
			end)
		else
			showHintPrompt()
		end
	else
		if not (skillHint and os.clock() < skillHintUntil) then
			hidePrompt(finished)
		end
		ghost.Visible = false
		clearTrail()
	end
end

-- A skill that unlocks outside the prologue (the beats cover L2-L6 there).
local function startSkillHint(id: string)
	local hint = UnlockHints.get(id)
	if hint == nil or not prologueDone() then
		return
	end
	skillHint = hint
	skillHintUntil = os.clock() + SKILL_HINT_SECONDS
	guideStartedAt = os.clock()
	if beat == 0 then
		showHintPrompt()
	end
	task.delay(SKILL_HINT_SECONDS, function()
		if skillHint == hint and os.clock() >= skillHintUntil then
			skillHint = nil
			if beat == 0 then
				if guide then
					showHintPrompt()
				else
					hidePrompt(false)
				end
			end
		end
	end)
end

local function stepGuide(now: number)
	if activeHint() == nil then
		return
	end
	updateGhost(now)
	-- The prompt hides behind menus and comes back after them.
	local covered = menuOpen()
	if covered and promptChip.Visible then
		promptChip.Visible = false
	elseif not covered and not promptChip.Visible then
		showHintPrompt()
	end
	if not guideRehinted and now - guideStartedAt >= Failsafes.rehintSeconds then
		guideRehinted = true
		ghostScale.Scale = GHOST_BIG
		if promptChip.Visible then
			Widgets.pop(promptChip, 0.25)
		end
	end
end

local function onRender(dt: number)
	local now = os.clock()
	local guiding = beat ~= 0 or activeHint() ~= nil
	if beat ~= 0 then
		updateGhost(now)
		stepFailsafes(now)
	elseif guiding then
		stepGuide(now)
	end
	if guiding then
		trailAccumulator += dt
		if trailAccumulator >= 1 / TRAIL_HZ then
			trailAccumulator = 0
			updateTrail()
		end
	end
end

---------------------------------------------------------------------------------------------
-- Hero card, toasts

local function statuePos(heroId: string): (number?, number?)
	local p = (Zones.Prologue.Rooms.start.statues :: any)[heroId]
	if p then
		return p[1], p[2]
	end
	return nil, nil
end

local function openHeroCard(heroId: string)
	heroCard.show(heroId, heroPicked())
	playSound("UIClick")
	-- A short skill preview at the statue while the card is open (05 §2: 3-5 s loop).
	local sx, sz = statuePos(heroId)
	local VFX = controller("VFXController")
	local def = (Heroes :: any)[heroId]
	if sx and sz and VFX and VFX.playSkill and def and def.playable == true then
		local x, z = sx :: number, sz :: number
		task.spawn(function()
			while heroCard.isOpen() and heroCard.heroId() == heroId do
				VFX.playSkill("skill1", x, z + 3, 0, 1)
				task.wait(SKILL_LOOP_SECONDS)
			end
		end)
	end
end

local function heroIdOf(inst: Instance?): string?
	local cur = inst
	while cur and cur ~= Workspace do
		local id = cur:GetAttribute(Protocol.Attr.HeroId)
		if type(id) == "string" then
			return id
		end
		cur = cur.Parent
	end
	return nil
end

local function showUnlockToast(text: string)
	if coveredByBeat(text) then
		return
	end
	-- Pop-ups never during combat (05 §1.6): wait for the fight to end, but not forever.
	task.spawn(function()
		local started = os.clock()
		local Renderer = controller("EntityRenderer")
		while Renderer and Renderer.getAggroCount and Renderer.getAggroCount() > 0 do
			if os.clock() - started > TOAST_DEFER_MAX then
				break
			end
			task.wait(0.5)
		end
		local HUD = controller("HUDController")
		if HUD and HUD.toast then
			HUD.toast(text, "unlock")
			playSound("Unlock")
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function TutorialController.isGuiding(): boolean
	if beat ~= 0 then
		return beatPrompt ~= nil or beatGhost ~= nil
	end
	return activeHint() ~= nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function listen()
	local E = Protocol.StateEvent
	trove:Add(StateEvents.on(E.TutorialBeat, startBeat))
	trove:Add(StateEvents.on(E.TutorialBeatDone, function(ev)
		local b = tonumber(ev.beat) or 0
		if b == beat and b ~= 0 then
			endBeat(true)
		end
	end))
	trove:Add(StateEvents.on(E.LevelUp, function(ev)
		-- Only what the server says is new: a second hero reaching L9 must not re-announce the
		-- account-wide Forge (ProgressionService leaves already-open systems out of unlocks).
		if type(ev.unlocks) == "table" then
			local shown: { [string]: boolean } = {}
			for _, id in ev.unlocks do
				local toast = if type(id) == "string" then toastFor(id) else nil
				if toast and not shown[toast] then
					shown[toast] = true
					showUnlockToast(toast)
				end
			end
		end
		if type(ev.unlocks) == "table" then
			for _, id in ev.unlocks do
				if type(id) == "string" and (id == "skill1" or id == "skill2" or id == "super") then
					startSkillHint(id)
				end
			end
		end
		refreshGuide()
	end))
	trove:Add(StateEvents.on(E.Unlock, function(ev)
		if type(ev.id) ~= "string" then
			return
		end
		if string.sub(ev.id, 1, 5) == "zone:" then
			showUnlockToast(UI.Toasts.zoneUnlocked)
			return
		end
		local text = toastFor(ev.id)
		if text then
			showUnlockToast(text)
		end
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "room" or what == "tutorial" or what == "profile" or what == "level" then
			refreshGuide()
		end
	end))
	-- Stations stream in after arrival: retry the glow once one appears.
	trove:Connect(CollectionService:GetInstanceAddedSignal(Protocol.Tag.Station), function()
		if guide and guideGlow == nil then
			setGuideGlow(guide.station)
		end
	end)
	trove:Add(StateEvents.on(E.EliteSpawned, function(ev)
		if beat == Beat.Elite then
			return -- the beat prompt already says it
		end
		local HUD = controller("HUDController")
		if HUD == nil then
			return
		end
		if not eliteSeen then
			eliteSeen = true
			HUD.toast(Text.get("crownStrong"), "crown")
		elseif type(ev.modifier) == "string" and ev.modifier ~= "" then
			HUD.toast(Text.f("eliteNamed", Text.tr(ev.modifier)), "crown")
		end
	end))
	trove:Add(StateEvents.on(E.EndingScene, function(ev)
		-- Wordless (04 §5): hide the prompt and trail until the Done beat.
		local beatId = tonumber(ev.beat) or 0
		if beatId == Protocol.EndingBeat.Done then
			cinematicUntil = 0
			refreshGuide()
			return
		end
		local seconds = tonumber(ev.seconds) or 15
		cinematicUntil = os.clock() + seconds + 2
		hidePrompt(false)
		ghost.Visible = false
		clearTrail()
	end))
	trove:Add(StateEvents.on(E.Teleport, function()
		cinematicUntil = 0
		-- The HUD shows the travel screen; the statue card must not stay up behind it.
		heroCard.hide()
	end))

	trove:Connect(ProximityPromptService.PromptTriggered, function(prompt: ProximityPrompt, player: Player)
		if player ~= localPlayer then
			return
		end
		local heroId = heroIdOf(prompt.Parent)
		if heroId then
			setStatueGlow(false)
			openHeroCard(heroId)
		end
	end)
	trove:Connect(heroCard.play.button.Activated, function()
		local heroId = heroCard.heroId()
		local def = (Heroes :: any)[heroId]
		if def == nil or def.playable ~= true or heroPicked() then
			playSound("UIInvalid")
			return
		end
		playSound("UIConfirm")
		Remotes.wait().Intent:FireServer(Protocol.IntentAction.PickHero, heroId)
		heroCard.hide()
	end)
	trove:Connect(heroCard.close.button.Activated, function()
		playSound("UIClick")
		heroCard.hide()
	end)

	trove:Connect(UserInputService.InputBegan, function()
		lastInputAt = os.clock()
	end)
	local Input = controller("InputController")
	if Input and Input.onInputKindChanged then
		trove:Add(Input.onInputKindChanged(function()
			refreshGhostLook()
			if beat == 0 and activeHint() and promptChip.Visible then
				showHintPrompt() -- the wording names the device's key
			end
		end))
	end
	trove:Connect(RunService.RenderStepped, onRender)
end

function TutorialController.Init(reg: Types.Registry)
	registry = reg
	local gui, c, stopScale = Widgets.screenGui("Tutorial", 20)
	canvas = c
	trove:Add(stopScale)
	trove:Add(gui)
	buildGhost()
	buildBubble()
	if RunService:IsStudio() then
		-- 05 §1: prompts are ≤ UI.Prompt.maxWords on every device; catch copy edits early.
		for _, hint in UnlockHints.List do
			for _, device in { "Touch", "KeyboardMouse", "Gamepad" } do
				local text = UnlockHints.text(hint, device)
				if UnlockHints.words(text) > UI.Prompt.maxWords then
					warn("[Tutorial] unlock prompt too long:", hint.id, device, text)
				end
			end
		end
	end
	heroCard = HeroCard.build(canvas)

	trailFolder = Instance.new("Folder")
	trailFolder.Name = "TutorialTrail"
	trailFolder.Parent = clientFx()
	trove:Add(trailFolder)
	trailPool = Pool.new(newTrailPart, function(p: Part)
		p.Parent = nil
	end, TRAIL_MAX)
	trove:Add(function()
		clearTrail()
		trailPool:Destroy()
		setStatueGlow(false)
		setGuideGlow(nil)
	end)
end

function TutorialController.Start()
	local HUD = controller("HUDController")
	local anchor: GuiObject? = if HUD and HUD.getPromptAnchor then HUD.getPromptAnchor() else nil
	if anchor == nil then
		-- HUD failed to boot: keep prompts working in our own layer.
		local fallback = Widgets.frame(canvas, "PromptAnchor", UDim2.fromOffset(620, 64), UDim2.new(0.5, -310, 0, 16))
		anchor = fallback
	end
	buildPrompt(anchor :: GuiObject)
	listen()
end

function TutorialController.Destroy()
	endBeat(false)
	trove:Clean()
end

return TutorialController
