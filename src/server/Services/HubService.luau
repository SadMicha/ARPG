--!strict
-- Lumen Square's rules (docs/tech/ARCHITECTURE.md §5.15; 04 §2; 05 §3.1, §4.5; 07 §3.3).
-- One sentence: who is in the hub, who stands at which station, which stations they have unlocked,
-- and what Lumi says when they arrive.
--
-- [v3] Beta additions, each behind its LiveConfig kill switch:
--   Show-off Stage (kill "showoff"): stand on the stage -> PlayerAttr.OnStage, a ShowoffCard for
--     everyone in the hub, the shared spotlight (gold for a Supporter) and your nameplate seen
--     hub-wide. Request ShowoffStage returns the cards on stage now.
--   Inspect (kill "inspect"): Request Inspect(userId) -> a read-only copy of that player's gear,
--     looks and Power; both in the hub and close, one look per INSPECT_COOLDOWN.
--   Map data: Coralcrest is lit once any cc zone is open (Glimmerwood done), plus the Prism Climb
--     crack pin; the hub's crack itself opens while someone here has finished the story.
--   Nameplate tags: Founder / Supporter / Premium (and an equipped title) under every hero's name.
--
-- Station prompts only INFORM: the server re-checks range (StationRange), hub membership and the
-- unlock ladder, then tells the client which UI to open; every state-changing station action
-- (Forge Upgrade, StashMove, ClaimDaily, SwitchHero, Respec) re-checks isAtStation / isInHub in its
-- owner service. Lit/dim/padlock markers are drawn on the client; the server publishes the "glow"
-- station (newest unlocked, never opened) as a player attribute so every client agrees.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Hub = require(Shared.Config.Hub)
local Lumi = require(Shared.Config.Lumi)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local Enemies = require(Shared.Config.Enemies)
local Progression = require(Shared.Config.Progression)
local Heroes = require(Shared.Config.Heroes)
local Items = require(Shared.Config.Items)
local Legendaries = require(Shared.Config.Legendaries)
local Palette = require(Shared.Config.Palette)
local Shop = require(Shared.Config.Shop)
local Social = require(Shared.Config.Social)
local UIConfig = require(Shared.Config.UI)
local AntiCheatConfig = require(Shared.Config.AntiCheat)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local Power = require(Shared.Logic.Power)
local Color = require(Shared.Util.Color)
local Trove = require(Shared.Util.Trove)
local PlaceKind = require(Shared.Util.PlaceKind)

local SE = Protocol.StateEvent
local PA = Protocol.PlayerAttr
local Showoff = Social.Showoff

-- Player attributes the client reads (replicated, cheap, no new remote).
local ATTR_GLOW_STATION = Protocol.PlayerAttr.HubGlowStation
local ATTR_PRISM_GLOW = Protocol.PlayerAttr.PrismGlow
local ATTR_IN_HUB = Protocol.PlayerAttr.InHub
-- A prompt spammer gets one answer per this many seconds (the remote gate does not see prompts).
local PROMPT_COOLDOWN = 0.3
-- Prompt range is measured by the client from the anchor's surface; allow a little slack.
local RANGE_SLACK = 2
-- A repeat arrive() inside this window (Travel + Zone both reacting to one event) is ignored.
local ARRIVE_DEBOUNCE = 2
local STREAM_TIMEOUT = 2
-- [v3] Not in Config (reported as contract gaps):
local INSPECT_COOLDOWN = 1 -- seconds between two Inspects by one player (the gate allows 2 req/s)
local STAGE_MAX_HEIGHT = 8 -- a hero more than this above the stage top is jumping/flying, not standing
local TAG_GUI_NAME = "NameTag"
local TAG_OFFSET_Y = 2.4 -- same height as HeroRigService's nameplate; SizeOffset lifts the tag above it
local TAG_MAX_DISTANCE = 120
local TAG_TEXT = { founder = "Founder", supporter = "Supporter", premium = "Premium" }
-- Equipped nameplate cosmetic -> which tag it shows (Config/Shop.Cosmetics ids).
local NAMEPLATE_TAG: { [string]: string } = {
	nameplateFounder = "founder",
	nameplateSupporter = "supporter",
	nameplatePremium = "premium",
}

local HubService = {}

type PlayerState = {
	trove: Trove.Trove,
	inHub: boolean,
	arrivedAt: number,
	arrivals: number, -- this session
	lastPromptAt: number,
	opened: { [string]: boolean }, -- stations triggered this session (glow off before the ack lands)
	lastLumiKey: string?,
	bossesAtDepart: { [string]: boolean }?, -- for the "island healed" line after an in-place return
	saidOnce: { [string]: boolean }, -- [v3] once-per-session Lumi lines (coralcrestOpen)
	lastInspectAt: number,
	stageSince: number?, -- os.clock() they stepped on the stage (nil = not on it)
}

local registry: Types.Registry
local states: { [Player]: PlayerState } = {}
local tagTroves: { [Player]: Trove.Trove } = {} -- [v3] nameplate tags live in every place
local stationListeners: { (Player, string) -> () } = {}
local unlockLevel: { [string]: number } = {} -- unlock id -> ladder level
local biomeBossKey: string? = nil -- Glimmerwood's island boss (the "island healed" line)
local biomeBossKeys: { string } = {} -- [v3] every island's last boss: each one brightens the Prism
local stageOrder: { Player } = {} -- [v3] on the stage now, longest-standing first
local shownOnStage: { [Player]: boolean } = {} -- the first Showoff.maxOnStage of stageOrder

-- Which Simple Mode first open retires a station's glow (05 §3.1 step 3).
local FIRST_OPEN: { [string]: string } = {
	map = Protocol.FirstOpen.Map,
	hero = Protocol.FirstOpen.Hero,
	stash = Protocol.FirstOpen.Stash,
	board = Protocol.FirstOpen.Board,
	forge = Protocol.FirstOpen.Forge,
	shop = Protocol.FirstOpen.Shop,
	climb = Protocol.FirstOpen.Climb, -- not a station: the Map's crack pin
}

-- Level-up unlocks that are hub moments: Lumi says one line (05 §3.1 step 1-2).
local UNLOCK_LINE: { [string]: string } = {
	party = "partyUnlocked",
	forge = "forgeUnlocked",
	dailyGoals = "dailyUnlocked",
	secondHero = "secondHero",
	welcomeGifts = "giftReady",
	shop = "shopOpen",
}

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function inHubBounds(x: number, z: number): boolean
	local b = Hub.bounds
	return math.abs(x - b[1]) <= b[3] / 2 and math.abs(z - b[2]) <= b[4] / 2
end

local function getState(player: Player): PlayerState?
	return states[player]
end

local function ensureState(player: Player): PlayerState
	local st = states[player]
	if st == nil then
		local created: PlayerState = {
			trove = Trove.new(),
			inHub = false,
			arrivedAt = -math.huge,
			arrivals = 0,
			lastPromptAt = -math.huge,
			opened = {},
			lastLumiKey = nil,
			bossesAtDepart = nil,
			saidOnce = {},
			lastInspectAt = -math.huge,
			stageSince = nil,
		}
		states[player] = created
		st = created
	end
	assert(st ~= nil, "unreachable")
	return st
end

local function profileOf(player: Player): Types.Profile?
	local Data = svc("DataService")
	return if Data then Data.getProfile(player) else nil
end

local function isUnlocked(player: Player, unlockId: string): boolean
	local Prog = svc("ProgressionService")
	if Prog == nil then
		return false
	end
	return Prog.isUnlocked(player, unlockId) == true
end

local function stationDef(stationId: string): any
	return (Hub.Stations :: any)[stationId]
end

-- [v3] Every Beta feature asks LiveConfigService first (contract §0); no service = nothing killed.
local function killed(feature: string): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled ~= nil and Live.isKilled(feature) == true
end

---------------------------------------------------------------------------------------------
-- [v3] Island and climb rules (read-only views of the save)

local function zoneDef(zoneId: string): any
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

local function zoneCleared(profile: Types.Profile, zoneId: string): boolean
	if profile.world.zonesCleared ~= nil and profile.world.zonesCleared[zoneId] == true then
		return true
	end
	local z = zoneDef(zoneId)
	return z ~= nil and z.boss ~= nil and profile.world.bossesBeaten[z.boss] == true
end

-- ZoneService opens cc1 when gw3 is cleared; a save that cleared gw3 before that rule existed
-- still sees Coralcrest open (the same rule, read here instead of rewriting the save).
local function zoneUnlocked(profile: Types.Profile, zoneId: string): boolean
	if profile.world.unlockedZones[zoneId] == true then
		return true
	end
	return zoneId == Coralcrest.ZoneOrder[1] and zoneCleared(profile, Coralcrest.UnlockedBy)
end

local function climbUnlocked(profile: Types.Profile?): boolean
	if profile == nil then
		return false
	end
	local climb = profile.climb
	if climb ~= nil and climb.unlocked == true then
		return true
	end
	-- Same rule as SaveMigration: the Queen beaten = the crack is open.
	return profile.world.bossesBeaten[Climb.UnlockBoss] == true
end

local function bestFloorOf(profile: Types.Profile): number
	local climb = profile.climb
	local best = if climb then climb.bestFloor else profile.world.highestFloor
	return if type(best) == "number" then best else 0
end

local function firstOpenDone(profile: Types.Profile?, stationId: string): boolean
	local key = FIRST_OPEN[stationId]
	if key == nil or profile == nil then
		return true -- no Simple Mode for this station: it never glows
	end
	local opens = profile.tutorial.firstOpens
	return opens ~= nil and opens[key] == true
end

---------------------------------------------------------------------------------------------
-- Glow + Prism attributes

local function biomeBossesBeaten(profile: Types.Profile?): number
	if profile == nil then
		return 0
	end
	local n = 0
	for _, key in biomeBossKeys do
		if profile.world.bossesBeaten[key] then
			n += 1
		end
	end
	return n
end

local function refreshAttributes(player: Player)
	local st = getState(player)
	if st == nil or player.Parent ~= Players then
		return
	end
	local profile = profileOf(player)
	local best: string? = nil
	local bestLevel = -1
	for _, id in Hub.StationOrder do
		local def = stationDef(id)
		if def.placeholder ~= true and isUnlocked(player, def.unlock) then
			local level = unlockLevel[def.unlock] or 0
			if not firstOpenDone(profile, id) and not st.opened[id] and level > bestLevel then
				best, bestLevel = id, level
			end
		end
	end
	player:SetAttribute(ATTR_GLOW_STATION, best or "")
	player:SetAttribute(ATTR_PRISM_GLOW, math.clamp(biomeBossesBeaten(profile) * Hub.Prism.glowPerBiome, 0, 1))
	player:SetAttribute(ATTR_IN_HUB, st.inHub)
end

---------------------------------------------------------------------------------------------
-- Lumi

local function sendLumi(player: Player, key: string)
	local text = (Lumi.Hub :: any)[key]
	if type(text) ~= "string" then
		return
	end
	local st = getState(player)
	if st then
		st.lastLumiKey = key
	end
	StateEvents.send(player, SE.LumiLine, { key = key, text = text })
end

-- The one line for this arrival: the newest thing to do, else a hello (04 §10, 05 §3).
local function arrivalLine(player: Player, st: PlayerState, fromRun: boolean): string?
	local profile = profileOf(player)
	if profile == nil then
		return nil
	end
	if not firstOpenDone(profile, "map") then
		return "firstArrival"
	end
	-- Biome boss beaten during the run we just came back from (in-place travel only: a teleport
	-- starts a fresh server and has no "before" picture, so the line is skipped there).
	local before = st.bossesAtDepart
	st.bossesAtDepart = nil
	local beaten = profile.world.bossesBeaten
	if fromRun and before and not before[Climb.UnlockBoss] and beaten[Climb.UnlockBoss] then
		return "storyEnd" -- the Queen fell: the Prism shines, and there is a crack in it
	end
	if fromRun and before and biomeBossKey and not before[biomeBossKey] and beaten[biomeBossKey] then
		return "islandHealed"
	end
	if climbUnlocked(profile) and not firstOpenDone(profile, "climb") and not killed("climb") then
		return "climbOpen"
	end
	local firstCoral = Coralcrest.ZoneOrder[1]
	if
		not st.saidOnce.coralcrestOpen
		and zoneUnlocked(profile, firstCoral)
		and not zoneCleared(profile, firstCoral)
	then
		st.saidOnce.coralcrestOpen = true
		return "coralcrestOpen"
	end
	if isUnlocked(player, "welcomeGifts") and not killed("welcomeGifts") then
		local Daily = svc("DailyService")
		local ok, view = false, nil
		if Daily and Daily.welcomeState then
			ok, view = pcall(Daily.welcomeState, player)
		end
		if ok and type(view) == "table" and view.canClaim == true then
			return "giftReady"
		end
	end
	if isUnlocked(player, "shop") and not firstOpenDone(profile, "shop") and not killed("shop") then
		return "shopOpen"
	end
	if isUnlocked(player, "forge") and not firstOpenDone(profile, "forge") then
		return "forgeUnlocked"
	end
	if isUnlocked(player, "dailyGoals") and not firstOpenDone(profile, "board") then
		return "dailyUnlocked"
	end
	if isUnlocked(player, "party") and not firstOpenDone(profile, "board") then
		return "partyUnlocked"
	end
	if isUnlocked(player, "secondHero") and not firstOpenDone(profile, "hero") then
		local count = 0
		for _ in profile.heroes do
			count += 1
		end
		if count < #Heroes.Playable then
			return "secondHero"
		end
	end
	if st.arrivals == 1 and not fromRun then
		return "welcomeBack"
	end
	return nil
end

---------------------------------------------------------------------------------------------
-- Moving heroes

local function placeAtSpawn(player: Player)
	local root = rootOf(player)
	local character = player.Character
	if root == nil or character == nil then
		return -- CharacterAdded places them
	end
	local Builder = svc("HubBuilder")
	local cf: CFrame = if Builder then Builder.getSpawnCFrame() else CFrame.new(Hub.spawn[1], 3.5, Hub.spawn[2])
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.allowTeleport(player, cf)
	end
	-- Stream the plaza in first (06 §18) so the hero never lands on a missing floor.
	pcall(function()
		player:RequestStreamAroundAsync(cf.Position, STREAM_TIMEOUT)
	end)
	if player.Character ~= character then
		return
	end
	root.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(cf)
end

local function applyHubMode(player: Player)
	local Combat = svc("CombatService")
	if Combat then
		Combat.setHubMode(player, true)
	end
	local Rig = svc("HeroRigService")
	if Rig and Rig.setJumpEnabled then
		Rig.setJumpEnabled(player, true) -- the hub is the one place with jumping (05 §4.5)
	end
end

local function applyLighting(player: Player)
	local World = svc("WorldBuilder")
	if World == nil then
		return
	end
	if World.applyLightingFor then
		World.applyLightingFor(player, Hub.lighting)
	elseif World.applyLightingPreset then
		World.applyLightingPreset(Hub.lighting)
	end
end

local function onCharacterAdded(player: Player, character: Model)
	local st = getState(player)
	if st == nil or not st.inHub then
		return
	end
	-- A rebuilt rig (hero switch) keeps its spot; only a character outside the plaza is moved.
	task.defer(function()
		if player.Character ~= character then
			return
		end
		local root = character:FindFirstChild("HumanoidRootPart")
		if root == nil then
			root = character:WaitForChild("HumanoidRootPart", 5)
		end
		if root == nil or not root:IsA("BasePart") or player.Character ~= character then
			return
		end
		if not inHubBounds(root.Position.X, root.Position.Z) then
			placeAtSpawn(player)
		end
		applyHubMode(player)
	end)
end

---------------------------------------------------------------------------------------------
-- [v3] Nameplate tags: Founder / Supporter / Premium and an equipped title, on every hero.
-- HeroRigService owns the name itself ("Nameplate" under the Head); this is a second, smaller
-- BillboardGui lifted just above it, so neither module ever edits the other's labels.

local function tagKind(player: Player): string?
	local equipped = player:GetAttribute(PA.Nameplate)
	if type(equipped) == "string" and NAMEPLATE_TAG[equipped] then
		return NAMEPLATE_TAG[equipped]
	end
	-- Nothing equipped: the proudest thing they have, Supporter > Founder > Premium.
	if player:GetAttribute(PA.Supporter) == true then
		return "supporter"
	elseif player:GetAttribute(PA.Founder) == true then
		return "founder"
	elseif player.MembershipType == Enum.MembershipType.Premium then
		return "premium"
	end
	return nil
end

local function titleText(player: Player): string?
	local id = player:GetAttribute(PA.Title)
	if type(id) ~= "string" or id == "" then
		return nil
	end
	local def = (Shop.Cosmetics :: any)[id]
	return if def and type(def.name) == "string" then def.name else nil
end

local function headOf(player: Player): BasePart?
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	return if head and head:IsA("BasePart") then head else nil
end

local function refreshTag(player: Player)
	local head = headOf(player)
	if head == nil then
		return -- CharacterAdded draws it
	end
	local kind = tagKind(player)
	local title = titleText(player)
	local existing = head:FindFirstChild(TAG_GUI_NAME)
	if kind == nil and title == nil then
		if existing then
			existing:Destroy()
		end
		return
	end
	local gui: BillboardGui
	local label: TextLabel
	if existing and existing:IsA("BillboardGui") and existing:FindFirstChild("Tag") then
		gui = existing
		label = existing:FindFirstChild("Tag") :: TextLabel
	else
		if existing then
			existing:Destroy()
		end
		gui = Instance.new("BillboardGui")
		gui.Name = TAG_GUI_NAME
		gui.Size = UDim2.fromOffset(180, 22)
		gui.StudsOffsetWorldSpace = Vector3.new(0, TAG_OFFSET_Y, 0)
		gui.SizeOffset = Vector2.new(0, 1.6) -- one tag height above the 36 px name
		gui.MaxDistance = TAG_MAX_DISTANCE
		gui.LightInfluence = 0
		label = Instance.new("TextLabel")
		label.Name = "Tag"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextScaled = true
		label.Font = ((Enum.Font :: any)[UIConfig.Fonts.title] or Enum.Font.FredokaOne) :: Enum.Font
		label.TextStrokeColor3 = Color.fromHex(Palette.Ink)
		label.TextStrokeTransparency = 0
		label.Parent = gui
		gui.Adornee = head
		gui.Parent = head
	end
	local parts: { string } = {}
	if kind then
		table.insert(parts, (TAG_TEXT :: any)[kind])
	end
	if title then
		table.insert(parts, title)
	end
	label.Text = table.concat(parts, " · ")
	label.TextColor3 = Color.fromHex(if kind then (Palette.Nameplate :: any)[kind] else Palette.Parchment)
	local st = getState(player)
	-- On stage the tag is seen hub-wide together with the name.
	gui.MaxDistance = if st
			and st.stageSince
			and shownOnStage[player]
		then Showoff.nameplateDistance
		else TAG_MAX_DISTANCE
end

---------------------------------------------------------------------------------------------
-- [v3] Show-off Stage (07 §3.3)

local function hubPlayers(): { Player }
	local out: { Player } = {}
	for player, st in states do
		if st.inHub and player.Parent == Players then
			table.insert(out, player)
		end
	end
	return out
end

local function bestLegendary(gear: { [string]: Types.Item }): string?
	local bestName: string? = nil
	local bestPower = -math.huge
	for _, item in gear do
		if item.r == 4 and item.lp then
			local def = (Legendaries.List :: any)[item.lp]
			local p = Power.itemPower(item :: any, Items.PowerWeights, Items.LegendaryPowerBonus)
			if def and p > bestPower then
				bestName, bestPower = def.name, p
			end
		end
	end
	return bestName
end

local function levelOf(player: Player, profile: Types.Profile): number
	local Prog = svc("ProgressionService")
	if Prog and Prog.getLevel then
		local ok, level = pcall(Prog.getLevel, player)
		if ok and type(level) == "number" then
			return level
		end
	end
	local hero = profile.heroes[profile.activeHero]
	return if hero then hero.level else 1
end

local function powerOf(player: Player): number
	local Inventory = svc("InventoryService")
	if Inventory and Inventory.getPower then
		local ok, power = pcall(Inventory.getPower, player)
		if ok and type(power) == "number" then
			return power
		end
	end
	return 0
end

local function isSupporter(player: Player, profile: Types.Profile): boolean
	return profile.purchases.supporter == true or player:GetAttribute(PA.Supporter) == true
end

local function buildCard(player: Player): Types.ShowoffCard?
	local profile = profileOf(player)
	if profile == nil then
		return nil
	end
	local hero = profile.heroes[profile.activeHero]
	local emote = profile.cosmetics.equipped.emote
	return {
		userId = player.UserId,
		name = player.DisplayName,
		heroId = profile.activeHero,
		level = levelOf(player, profile),
		power = powerOf(player),
		legendary = if hero then bestLegendary(hero.gear) else nil,
		emote = if type(emote) == "string" and emote ~= "" then emote else nil,
		supporter = isSupporter(player, profile),
		founder = profile.founder == true,
	}
end

local function sendCard(to: { Player }, userId: number, card: Types.ShowoffCard?)
	for _, p in to do
		StateEvents.send(p, SE.ShowoffCard, { userId = userId, card = card })
	end
end

local function refreshSpotlight()
	local Builder = svc("HubBuilder")
	if Builder == nil or Builder.setStageSpotlight == nil then
		return
	end
	local any, gold = false, false
	for player in shownOnStage do
		any = true
		if player:GetAttribute(PA.Supporter) == true then
			gold = true
		else
			local profile = profileOf(player)
			gold = gold or (profile ~= nil and profile.purchases.supporter == true)
		end
	end
	Builder.setStageSpotlight(any, gold)
end

-- Re-decides who shows (the first maxOnStage standing) and tells the hub about every change.
local function syncShown()
	local want: { [Player]: boolean } = {}
	for i, player in stageOrder do
		if i > Showoff.maxOnStage then
			break
		end
		want[player] = true
	end
	local everyone = hubPlayers()
	for player in table.clone(shownOnStage) do
		if not want[player] then
			shownOnStage[player] = nil
			refreshTag(player) -- the tag's hub-wide reach follows; the name's is HeroRigService's (OnStage)
			sendCard(everyone, player.UserId, nil)
		end
	end
	for player in want do
		if not shownOnStage[player] then
			local card = buildCard(player)
			if card then
				shownOnStage[player] = true
				refreshTag(player)
				sendCard(everyone, player.UserId, card)
			end
		end
	end
	refreshSpotlight()
end

local function leaveStage(player: Player)
	local st = getState(player)
	if st then
		st.stageSince = nil
	end
	local i = table.find(stageOrder, player)
	if i then
		table.remove(stageOrder, i)
	end
	if player.Parent == Players then
		player:SetAttribute(PA.OnStage, false)
	end
end

local function isStandingOnStage(player: Player): boolean
	local root = rootOf(player)
	if root == nil then
		return false
	end
	local p = root.Position
	local sx, sz = Hub.Stage.pos[1], Hub.Stage.pos[2]
	local r = Hub.Stage.radius + Showoff.margin
	local dx, dz = p.X - sx, p.Z - sz
	return dx * dx + dz * dz <= r * r and p.Y <= Hub.Stage.height + STAGE_MAX_HEIGHT
end

local function stageTick()
	local off = killed("showoff")
	for player, st in states do
		local on = not off and st.inHub and player.Parent == Players and isStandingOnStage(player)
		if on and st.stageSince == nil then
			st.stageSince = os.clock()
			table.insert(stageOrder, player)
			player:SetAttribute(PA.OnStage, true)
		elseif not on and st.stageSince ~= nil then
			leaveStage(player)
		end
	end
	syncShown()
end

-- A shown player's gear, level, hero or emote changed: everyone gets the fresh card.
local function refreshCard(player: Player)
	if not shownOnStage[player] then
		return
	end
	local card = buildCard(player)
	if card then
		sendCard(hubPlayers(), player.UserId, card)
	end
	refreshSpotlight()
end

local function currentCards(): { Types.ShowoffCard }
	local cards: { Types.ShowoffCard } = {}
	for _, player in stageOrder do
		if shownOnStage[player] then
			local card = buildCard(player)
			if card then
				table.insert(cards, card)
			end
		end
	end
	return cards
end

local function onShowoffRequest(player: Player, _arg: any): Types.RequestResult
	if killed("showoff") then
		return { ok = false, err = "featureOff" }
	end
	if not HubService.isInHub(player) then
		return { ok = false, err = "notInHub" }
	end
	return { ok = true, data = { cards = currentCards() } }
end

---------------------------------------------------------------------------------------------
-- [v3] Inspect (07 §3.3): read-only, so a deep copy; nothing here can change the target.

local function copyItem(item: Types.Item): Types.Item
	local lines: { { number } } = {}
	for i, line in item.s do
		lines[i] = table.clone(line)
	end
	local out = table.clone(item)
	out.s = lines
	return out
end

local function onInspect(player: Player, userId: any): Types.RequestResult
	if killed("inspect") then
		return { ok = false, err = "featureOff" }
	end
	if not HubService.isInHub(player) then
		return { ok = false, err = "notInHub" }
	end
	local st = getState(player)
	local now = os.clock()
	if st == nil or now - st.lastInspectAt < INSPECT_COOLDOWN then
		return { ok = false, err = "rateLimited" }
	end
	st.lastInspectAt = now
	if type(userId) ~= "number" then
		return { ok = false, err = "badArgs" }
	end
	local target = Players:GetPlayerByUserId(userId)
	if target == nil or target.Parent ~= Players or not HubService.isInHub(target) then
		return { ok = false, err = "notFound" }
	end
	local profile = profileOf(target)
	local a, b = rootOf(player), rootOf(target)
	if profile == nil or a == nil or b == nil then
		return { ok = false, err = "notFound" }
	end
	local d = Social.Inspect.maxDistance
	local dx, dz = a.Position.X - b.Position.X, a.Position.Z - b.Position.Z
	if dx * dx + dz * dz > d * d then
		return { ok = false, err = "tooFar" }
	end
	local gear: { [string]: Types.Item } = {}
	local hero = profile.heroes[profile.activeHero]
	if hero then
		for slot, item in hero.gear do
			gear[slot] = copyItem(item)
		end
	end
	local view: Types.InspectView = {
		userId = target.UserId,
		name = target.DisplayName,
		heroId = profile.activeHero,
		level = levelOf(target, profile),
		power = powerOf(target),
		gear = gear,
		equipped = table.clone(profile.cosmetics.equipped),
		founder = profile.founder == true,
		supporter = isSupporter(target, profile),
	}
	return { ok = true, data = view }
end

---------------------------------------------------------------------------------------------
-- [v3] The Prism crack in the plaza: open while anyone in this hub has finished the story.

local function refreshCrack()
	local Builder = svc("HubBuilder")
	if Builder == nil or Builder.setCrackOpen == nil then
		return
	end
	local open = false
	if not killed("climb") then
		for _, player in hubPlayers() do
			if climbUnlocked(profileOf(player)) then
				open = true
				break
			end
		end
	end
	Builder.setCrackOpen(open)
end

---------------------------------------------------------------------------------------------
-- Stations

local function fireStation(player: Player, stationId: string)
	for _, fn in table.clone(stationListeners) do
		local ok, err = pcall(fn :: any, player, stationId)
		if not ok then
			warn("[HubService] onStationTriggered listener error:", err)
		end
	end
end

local function onPromptTriggered(prompt: ProximityPrompt, player: Player)
	local anchor = prompt.Parent
	if anchor == nil or not anchor:IsA("BasePart") then
		return
	end
	local interactId = anchor:GetAttribute(Protocol.Attr.InteractId)
	if interactId == Protocol.InteractId.Lumi then
		if HubService.isInHub(player) then
			local st = getState(player)
			local key = (st and arrivalLine(player, st, false)) or "followPath"
			sendLumi(player, key)
		end
		return
	end
	local stationId = anchor:GetAttribute(Protocol.Attr.StationId)
	if type(stationId) ~= "string" or stationDef(stationId) == nil then
		return
	end
	local st = getState(player)
	if st == nil then
		return
	end
	local now = os.clock()
	if now - st.lastPromptAt < PROMPT_COOLDOWN then
		return
	end
	st.lastPromptAt = now
	if not HubService.isAtStation(player, stationId) then
		return -- out of range or not in the hub: the prompt was spoofed or stale
	end
	local def = stationDef(stationId)
	local unlocked = HubService.isStationUnlocked(player, stationId)
	-- The client opens the station UI from its own prompt hook (HubController, contract §5.15);
	-- this side only records the visit and re-checks range and unlock for the Board refresh.
	if not unlocked or def.placeholder == true then
		return
	end
	if stationId == Protocol.StationId.Shop and killed("shop") then
		return -- the client hides the Shop while it is switched off
	end
	st.opened[stationId] = true
	refreshAttributes(player)
	if stationId == Protocol.StationId.Board then
		local Daily = svc("DailyService")
		if Daily and Daily.refresh then
			task.spawn(Daily.refresh, player)
		end
	end
	fireStation(player, stationId)
end

---------------------------------------------------------------------------------------------
-- Map data (Protocol GetMapData "hub" shape)

local function zoneEntry(zoneId: string, profile: Types.Profile, power: number): { [string]: any }
	local z = zoneDef(zoneId)
	local unlocked = zoneUnlocked(profile, zoneId)
	local cleared = zoneCleared(profile, zoneId)
	local status = "ok"
	if not unlocked then
		status = "locked"
	elseif power < z.recommendedPower then
		status = "hard"
	end
	local boss = (Enemies :: any)[z.boss]
	return {
		id = zoneId,
		name = z.name,
		unlocked = unlocked,
		cleared = cleared,
		recommendedPower = z.recommendedPower,
		status = status,
		boss = z.boss,
		bossName = if boss then boss.name else nil,
		baseLevel = z.baseLevel,
		label = z.label,
	}
end

local function islandEntry(biome: any, profile: Types.Profile, power: number): { [string]: any }
	local zones = {}
	local anyUnlocked = false
	for _, zoneId in biome.ZoneOrder do
		local entry = zoneEntry(zoneId, profile, power)
		anyUnlocked = anyUnlocked or entry.unlocked
		table.insert(zones, entry)
	end
	return { id = biome.Biome.id, name = biome.Biome.name, unlocked = anyUnlocked, zones = zones }
end

-- The crack pin (Protocol MapData [v3]): status by the hardest Floor you can start now.
local function climbEntry(profile: Types.Profile, power: number): { [string]: any }
	local unlocked = climbUnlocked(profile) and not killed("climb")
	local best = bestFloorOf(profile)
	local next = ClimbScaling.highestStartable(best, Climb.MinFloor, Climb.MaxFloor)
	local recommended =
		ClimbScaling.recommendedPower(next, Climb.RecommendedPowerFloor1, Climb.RecommendedPowerPerFloor)
	local status = "ok"
	if not unlocked then
		status = "locked"
	elseif power < recommended then
		status = "hard"
	end
	return {
		unlocked = unlocked,
		bestFloor = best,
		maxFloor = Climb.MaxFloor,
		nextFloor = next,
		recommendedPower = recommended,
		status = status,
	}
end

local function onGetMapData(player: Player, _arg: any): Types.RequestResult
	local Zone = svc("ZoneService")
	if Zone and Zone.getRun and Zone.getRun(player) ~= nil then
		local data = if Zone.getRoomMap then Zone.getRoomMap(player) else nil
		if data == nil then
			return { ok = false, err = "unavailable" }
		end
		return { ok = true, data = data }
	end
	if not HubService.isInHub(player) then
		return { ok = false, err = "notInHub" }
	end
	return { ok = true, data = HubService.getMapData(player) }
end

---------------------------------------------------------------------------------------------
-- Lifecycle

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st then
		if st.stageSince ~= nil then
			leaveStage(player)
		end
		st.trove:Clean()
		states[player] = nil
	end
	if shownOnStage[player] then
		shownOnStage[player] = nil
		sendCard(hubPlayers(), player.UserId, nil)
	end
	syncShown()
	refreshCrack()
end

-- Tags in every place (runs show Founders too): redraw on a new rig or a changed look.
local function watchTags(player: Player)
	if tagTroves[player] then
		return
	end
	local trove = Trove.new()
	tagTroves[player] = trove
	trove:Connect(player.CharacterAdded, function(character: Model)
		task.spawn(function()
			character:WaitForChild("Head", 5)
			if player.Character == character then
				refreshTag(player)
			end
		end)
	end)
	for _, attr in { PA.Founder, PA.Supporter, PA.Nameplate, PA.Title } do
		trove:Connect(player:GetAttributeChangedSignal(attr), function()
			refreshTag(player)
			refreshCard(player)
		end)
	end
	trove:Connect(player:GetAttributeChangedSignal(PA.Emote), function()
		refreshCard(player)
	end)
	if player.Character then
		refreshTag(player)
	end
end

local function unwatchTags(player: Player)
	local trove = tagTroves[player]
	if trove then
		trove:Clean()
		tagTroves[player] = nil
	end
end

local function onPlayerAdded(player: Player)
	local st = ensureState(player)
	-- In the Hub place everyone is in the hub from the first frame (TravelService.arrive follows
	-- once the profile loads); in the Dev place only after arrive().
	if PlaceKind.get() == "Hub" then
		st.inHub = true
	end
	st.trove:Connect(player.CharacterAdded, function(character: Model)
		onCharacterAdded(player, character)
	end)
end

local function buildUnlockLevels()
	for _, step in Progression.UnlockLadder do
		for _, id in step.system do
			unlockLevel[id] = unlockLevel[id] or step.level
		end
		for _, id in step.quiet do
			unlockLevel[id] = unlockLevel[id] or step.level
		end
	end
	-- The biome boss = the boss of the zone with no "next" (Old Thornhorn for Glimmerwood,
	-- Queen Clatterclaw for Coralcrest). Each one beaten brightens the Prism.
	for _, biome in { Glimmerwood :: any, Coralcrest :: any } do
		for _, zoneId in biome.ZoneOrder do
			local z = biome.Zones[zoneId]
			if z.next == nil then
				table.insert(biomeBossKeys, z.boss)
				if biome == Glimmerwood then
					biomeBossKey = z.boss
				end
			end
		end
	end
end

function HubService.Init(reg: Types.Registry)
	registry = reg
	buildUnlockLevels()
end

function HubService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		-- Registered everywhere: in a run the same request returns the room map (§3.3); the hub
		-- ones answer "notInHub" outside the hub instead of "unavailable".
		AntiCheat.onRequest(Protocol.RequestKind.GetMapData, onGetMapData)
		AntiCheat.onRequest(Protocol.RequestKind.Inspect, onInspect)
		AntiCheat.onRequest(Protocol.RequestKind.ShowoffStage, onShowoffRequest)
	else
		warn("[HubService] AntiCheatService missing: GetMapData not registered")
	end

	Players.PlayerAdded:Connect(watchTags)
	Players.PlayerRemoving:Connect(unwatchTags)
	Players.PlayerMembershipChanged:Connect(refreshTag)
	for _, player in Players:GetPlayers() do
		watchTags(player)
	end

	if not PlaceKind.hosts("hub") then
		return
	end

	ProximityPromptService.PromptTriggered:Connect(onPromptTriggered)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local Prog = svc("ProgressionService")
	if Prog and Prog.onLevelUp then
		Prog.onLevelUp(function(player: Player, _level: number, unlocks: { string })
			if not HubService.isInHub(player) then
				return -- the line waits for the next hub arrival (arrivalLine)
			end
			for _, id in unlocks do
				local key = UNLOCK_LINE[id]
				if key and not (Progression.NotYetLive :: any)[id] then
					sendLumi(player, key)
					break -- one new thing per level (04 §2.2)
				end
			end
			refreshAttributes(player)
		end)
	end
	local Data = svc("DataService")
	if Data and Data.onProfileLoaded then
		Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			ensureState(player)
			refreshAttributes(player)
			refreshCrack()
		end)
	end

	-- [v3] A shown card follows its owner's gear, level and hero.
	local Inventory = svc("InventoryService")
	if Inventory and Inventory.onStatsChanged then
		Inventory.onStatsChanged(refreshCard)
	end
	if Prog then
		if Prog.onHeroSwitched then
			Prog.onHeroSwitched(function(player: Player)
				refreshCard(player)
			end)
		end
		if Prog.onLevelUp then
			Prog.onLevelUp(function(player: Player)
				refreshCard(player)
			end)
		end
	end
	local Live = svc("LiveConfigService")
	if Live and Live.onChanged then
		Live.onChanged(function()
			refreshCrack()
			stageTick() -- a "showoff" kill clears the stage at once
		end)
	end

	-- Stage check at Showoff.checkSeconds (cheap: one distance test per hub player).
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < Showoff.checkSeconds then
			return
		end
		acc = 0
		local ok, e = pcall(stageTick :: any)
		if not ok then
			warn("[HubService] stage tick error:", e)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

-- Place the player in Lumen Square and switch everything to hub mode. Yields briefly (streaming).
function HubService.arrive(player: Player, opts: { fromRun: boolean? }?)
	if not PlaceKind.hosts("hub") then
		warn("[HubService] arrive called in a place without the hub")
		return
	end
	if player.Parent ~= Players then
		return
	end
	local st = ensureState(player)
	local now = os.clock()
	if st.inHub and now - st.arrivedAt < ARRIVE_DEBOUNCE then
		return
	end
	local fromRun = opts ~= nil and opts.fromRun == true
	st.inHub = true
	st.arrivedAt = now
	st.arrivals += 1

	applyHubMode(player)
	placeAtSpawn(player)
	if player.Parent ~= Players then
		return
	end
	StateEvents.send(player, SE.Room, { roomId = Hub.id, state = "cleared" })
	applyLighting(player)
	refreshAttributes(player)

	local key = arrivalLine(player, st, fromRun)
	if key then
		sendLumi(player, key)
	end
	-- [v3] Joiners see who is showing off right now, and the crack if someone here opened it.
	if not killed("showoff") then
		for _, card in currentCards() do
			StateEvents.send(player, SE.ShowoffCard, { userId = card.userId, card = card })
		end
	end
	refreshCrack()
	local Prog = svc("ProgressionService")
	if Prog and Prog.offerSparks then
		Prog.offerSparks(player)
	end
	local Daily = svc("DailyService")
	if Daily and Daily.refresh then
		task.spawn(Daily.refresh, player)
	end
	local Analytics = svc("AnalyticsService")
	if Analytics then
		Analytics.funnel(player, Protocol.Funnel.HubReached)
	end
end

-- Extra (not in the contract; used by TravelService): the player leaves the hub for a run in the
-- same place. Remembers the bosses beaten so far for the "island healed" line on the way back.
function HubService.depart(player: Player)
	local st = getState(player)
	if st == nil then
		return
	end
	st.inHub = false
	local profile = profileOf(player)
	st.bossesAtDepart = if profile then table.clone(profile.world.bossesBeaten) else nil
	player:SetAttribute(ATTR_IN_HUB, false)
	if st.stageSince ~= nil then
		leaveStage(player)
		syncShown()
	end
	refreshCrack()
end

function HubService.isInHub(player: Player): boolean
	if not PlaceKind.hosts("hub") then
		return false
	end
	local st = getState(player)
	return st ~= nil and st.inHub
end

function HubService.isAtStation(player: Player, stationId: string): boolean
	if not HubService.isInHub(player) then
		return false
	end
	local def = stationDef(stationId)
	if def == nil then
		return false
	end
	local x, z = def.pos[1], def.pos[2]
	local Builder = svc("HubBuilder")
	local anchor = Builder and Builder.getStationAnchor(stationId)
	if anchor then
		x, z = anchor.Position.X, anchor.Position.Z
	end
	local range = AntiCheatConfig.StationRange + RANGE_SLACK
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat and AntiCheat.nearPoint then
		return AntiCheat.nearPoint(player, x, z, range) == true
	end
	-- Fallback until AntiCheatService.nearPoint lands: same rule (06 §20.2-3), done here.
	local root = rootOf(player)
	if root == nil then
		return false
	end
	local p = root.Position
	if not inHubBounds(p.X, p.Z) then
		return false
	end
	local dx, dz = p.X - x, p.Z - z
	return dx * dx + dz * dz <= range * range
end

function HubService.isStationUnlocked(player: Player, stationId: string): boolean
	local def = stationDef(stationId)
	return def ~= nil and isUnlocked(player, def.unlock)
end

-- Extras (not in the contract; for ProgressionService's SwitchHero / Respec gates, 02 §1.2 / §5).
function HubService.canSwitchHero(player: Player): (boolean, string?)
	if not HubService.isInHub(player) then
		return false, "notInHub"
	end
	if not HubService.isStationUnlocked(player, Protocol.StationId.Hero) then
		return false, "locked"
	end
	if not HubService.isAtStation(player, Protocol.StationId.Hero) then
		return false, "notInHub"
	end
	return true, nil
end

function HubService.canRespec(player: Player): (boolean, string?)
	if not HubService.isInHub(player) then
		return false, "notInHub"
	end
	return true, nil
end

function HubService.getMapData(player: Player): { [string]: any }
	local profile = profileOf(player)
	if profile == nil then
		return { islands = {} }
	end
	local power = powerOf(player)
	return {
		islands = {
			islandEntry(Glimmerwood, profile, power),
			-- Lit once Glimmerwood is done (cc1 unlocked); a dark silhouette until then (05 §5.3).
			islandEntry(Coralcrest, profile, power),
		},
		climb = climbEntry(profile, power),
	}
end

-- [v3] Extras (not in the contract; PartyService uses them so the Map and StartZone/StartClimb
-- agree on one rule).
function HubService.isZoneUnlocked(player: Player, zoneId: string): boolean
	local profile = profileOf(player)
	return profile ~= nil and zoneDef(zoneId) ~= nil and zoneUnlocked(profile, zoneId)
end

function HubService.isClimbUnlocked(player: Player): boolean
	return climbUnlocked(profileOf(player))
end

-- The cards on the Show-off Stage now (same data as Request ShowoffStage).
function HubService.getShowoffCards(): { Types.ShowoffCard }
	return currentCards()
end

function HubService.lumi(player: Player, key: string)
	sendLumi(player, key)
end

function HubService.onStationTriggered(fn: (Player, string) -> ()): () -> ()
	table.insert(stationListeners, fn)
	return function()
		local i = table.find(stationListeners, fn)
		if i then
			table.remove(stationListeners, i)
		end
	end
end

return HubService
