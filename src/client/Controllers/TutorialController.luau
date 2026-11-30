--!strict
-- Client half of the prologue script (05 §1-§3; ARCHITECTURE §6.8). The server decides which beat
-- is active (TutorialBeat / TutorialBeatDone); this controller only shows it: one ≤ 8-word prompt
-- with an icon in the HUD prompt slot, a device-specific ghost hint (finger / key / pad button)
-- pointing at the right control, a golden ground trail to the beat's target, one bigger re-hint
-- after 8 s, a "Still there?" bubble after 60 s idle, the hero card at the statues, unlock toasts
-- and the teleport screen. Nothing here can complete a beat by itself except the Intents the
-- player triggers (PickHero, and the Bag's "bagOpened" ack).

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
local Palette = require(Shared.Config.Palette)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)
local Pool = require(Shared.Util.Pool)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)
local Glyphs = require(UIFolder.Glyphs)
local HeroCard = require(UIFolder.HeroCard)

-- Local feel constants (not in Config; reported as contract gaps).
local TRAIL_SPACING = 3 -- studs between golden chevrons
local TRAIL_MAX = 16 -- chevrons
local TRAIL_HIDE_WITHIN = 4 -- studs from the target
local TRAIL_HZ = 10
local GHOST_BOB_PX = 10
local GHOST_BIG = 1.5 -- re-hint scale
local SKILL_LOOP_SECONDS = 2.5 -- hero card skill preview cadence
local DONE_FLASH_SECONDS = 0.6
local TOAST_DEFER_MAX = 10 -- seconds an unlock toast may wait for combat to end (05 §1.6)
local TELEPORT_HOLD = 1.5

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
local teleportScreen: Frame
local teleportText: TextLabel
local teleportCrystal: Frame
local trailFolder: Folder
local trailPool: Pool.Pool<Part>
local trailParts: { Part } = {}
local statueHighlight: Highlight? = nil

-- Active beat
local beat = 0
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

-- Ladder toast for an unlock id, if that step has one.
local function toastFor(id: string): string?
	for _, step in Progression.UnlockLadder do
		if table.find(step.system, id) or table.find(step.quiet, id) then
			return (step :: any).toast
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

	-- Touch "move" hint: a joystick ring the ghost thumb circles in.
	moveRing = Widgets.frame(canvas, "MoveRing", UDim2.fromOffset(130, 130))
	moveRing.AnchorPoint = Vector2.new(0.5, 0.5)
	moveRing.Position = UDim2.fromScale(0.16, 0.72)
	Widgets.corner(moveRing, 0.5)
	Widgets.stroke(moveRing, 4, Theme.White, 0.3)
	moveRing.Visible = false
end

local function buildBubble()
	bubble = Widgets.panel(canvas, "StillThere", UDim2.fromOffset(220, 56))
	bubble.AnchorPoint = Vector2.new(0.5, 1)
	bubble.Position = UDim2.fromScale(0.5, 0.42)
	bubble.BackgroundColor3 = Theme.Parchment
	bubble.BackgroundTransparency = 0
	local text = Widgets.label(bubble, "Text", "Still there? 👋", 24, UDim2.fromScale(1, 1), nil, true)
	text.TextColor3 = Theme.TextOnParchment
	local st = text:FindFirstChildOfClass("UIStroke")
	if st then
		st.Enabled = false
	end
	bubble.Visible = false
end

local function buildPrompt(anchor: GuiObject)
	promptChip = Widgets.panel(anchor, "Prompt", UDim2.fromScale(1, 1))
	promptChip.Visible = false
	promptIcon = Widgets.label(promptChip, "Icon", "", 34, UDim2.fromOffset(64, 64), UDim2.fromOffset(4, 0), true)
	promptText = Widgets.label(promptChip, "Text", "", 30, UDim2.new(1, -80, 1, 0), UDim2.fromOffset(68, 0), true)
	promptText.TextXAlignment = Enum.TextXAlignment.Left
end

local function buildTeleport()
	teleportScreen =
		Widgets.frame(canvas, "Teleport", UDim2.fromScale(1, 1), nil, Color.fromHex(Palette.LumenSquare.Dominant))
	teleportScreen.ZIndex = 40
	teleportScreen.Visible = false
	teleportCrystal =
		Widgets.frame(teleportScreen, "Crystal", UDim2.fromOffset(70, 70), UDim2.fromScale(0.5, 0.4), Theme.Cyan)
	teleportCrystal.AnchorPoint = Vector2.new(0.5, 0.5)
	teleportCrystal.Rotation = 45
	teleportCrystal.ZIndex = 41
	Widgets.corner(teleportCrystal, 0.15)
	Widgets.stroke(teleportCrystal, 4)
	teleportText =
		Widgets.label(teleportScreen, "Text", "", 40, UDim2.new(1, -40, 0, 60), UDim2.new(0, 20, 0.55, 0), true)
	teleportText.ZIndex = 41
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
-- Golden trail (pooled parts, refreshed at TRAIL_HZ)

local function clearTrail()
	for i = #trailParts, 1, -1 do
		trailPool:Release(trailParts[i])
		trailParts[i] = nil
	end
end

local function updateTrail()
	local root = heroRoot()
	if targetX == nil or targetZ == nil or root == nil then
		clearTrail()
		return
	end
	local tx, tz = targetX :: number, targetZ :: number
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
	local kind = beatGhost
	if kind == nil then
		return nil, nil
	end
	local HUD = controller("HUDController")
	local Bag = controller("BagController")
	if kind == "bag" then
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
	local kind = beatGhost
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
	local kind = beatGhost
	if kind == nil then
		ghost.Visible = false
		moveRing.Visible = false
		return
	end
	local bob = math.abs(math.sin((now - beatStartedAt) * 4)) * GHOST_BOB_PX
	if kind == "move" then
		local touch = inputKind() == "Touch"
		moveRing.Visible = touch
		-- Thumb circles inside the joystick ring; keys sit bottom-left on PC/pad.
		local a = (now - beatStartedAt) * 2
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
end

local function showPrompt(text: string, icon: string)
	promptToken += 1
	promptIcon.Text = icon
	promptIcon.TextColor3 = Theme.Text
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

local function onRender(dt: number)
	local now = os.clock()
	if beat ~= 0 then
		updateGhost(now)
		stepFailsafes(now)
		trailAccumulator += dt
		if trailAccumulator >= 1 / TRAIL_HZ then
			trailAccumulator = 0
			updateTrail()
		end
	end
	if teleportScreen.Visible then
		teleportCrystal.Rotation = (teleportCrystal.Rotation + dt * 180) % 360
	end
end

---------------------------------------------------------------------------------------------
-- Hero card, toasts, teleport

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

local function playTeleport(text: string, target: string)
	teleportText.Text = text
	local biome = if target == "hub" then Palette.LumenSquare else Palette.SunfallCove
	teleportScreen.BackgroundColor3 = Color.fromHex(biome.Dominant)
	teleportScreen.BackgroundTransparency = 1
	teleportText.TextTransparency = 1
	teleportScreen.Visible = true
	Widgets.tween(teleportScreen, 0.25, { BackgroundTransparency = 0 })
	Widgets.tween(teleportText, 0.25, { TextTransparency = 0 })
	task.delay(0.25 + TELEPORT_HOLD, function()
		Widgets.tween(teleportScreen, 0.4, { BackgroundTransparency = 1 })
		Widgets.tween(teleportText, 0.4, { TextTransparency = 1 })
		task.wait(0.4)
		teleportScreen.Visible = false
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function TutorialController.isGuiding(): boolean
	return beat ~= 0 and (beatPrompt ~= nil or beatGhost ~= nil)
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
		local level = tonumber(ev.level) or 0
		for _, step in Progression.UnlockLadder do
			local toast = (step :: any).toast
			if step.level == level and type(toast) == "string" then
				showUnlockToast(toast)
			end
		end
	end))
	trove:Add(StateEvents.on(E.Unlock, function(ev)
		local text = if type(ev.id) == "string" then toastFor(ev.id) else nil
		if text then
			showUnlockToast(text)
		end
	end))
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
			HUD.toast("Crown = strong enemy!", "crown")
		elseif type(ev.modifier) == "string" and ev.modifier ~= "" then
			HUD.toast(string.format("Elite: %s!", ev.modifier), "crown")
		end
	end))
	trove:Add(StateEvents.on(E.Teleport, function(ev)
		local text = if type(ev.text) == "string" then ev.text else Zones.TeleportText
		playTeleport(text, if type(ev.target) == "string" then ev.target else "hub")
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
	buildTeleport()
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
