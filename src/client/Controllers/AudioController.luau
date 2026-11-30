--!strict
-- Sound and music (06 §11-§13, ARCHITECTURE §6.5). Five SoundGroups, pooled Sounds capped by the
-- device budget with a priority order, hit/loot/coin rate caps, and two-stem music (Explore always,
-- Fight fades in while enough enemies are aggroed). Every id comes from Assets/AssetIds; id 0 means
-- "not uploaded yet" and is skipped silently, so the game stays fully playable muted (06 §13).
--
-- [v2] Tracks come from Config/Audio.Tracks (SunfallCove, LumenSquare, Glimmerwood, Boss), each with
-- an Explore stem and an optional Fight stem. The area decides the track: StateEvent Room "hub" ->
-- LumenSquare, ZoneStart / run rooms -> Glimmerwood, prologue rooms -> SunfallCove; BossStart (boss
-- or mini-boss) -> Boss, BossEnd -> back to the area track. New one-shots: Mox skills, Lumi chirps,
-- party / forge / stash / daily / revive / portal / legendary sounds, per-archetype telegraphs.
--
-- [v3] The run track follows the zone's biome: Glimmerwood (gw*), Coralcrest (cc*) and, in Prism
-- Climb, the floor's biome (ZoneStart.biome when the server sends it, else the first enemy biome we
-- see); Keepers start the boss theme through BossStart. The ending scene ducks the music. New
-- one-shots: Vela skills (cast sounds come from the skill ids), tide warning / splash, tide pools,
-- bubbles, the sky crack, Twist reveal, floor clear, Lantern, Loot Sweep, gifts, shop, stage.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local ClientState = require(Shared.Net.ClientState)
local AssetIds = require(Shared.Assets.AssetIds)
local Audio = require(Shared.Config.Audio)
local Budgets = require(Shared.Config.Budgets)
local Combat = require(Shared.Config.Combat)
local Enemies = require(Shared.Config.Enemies)
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)

-- Local constants (not in Config/Audio; reported as gaps).
local PITCH_SPREAD = 0.06 -- ± playback speed across the 3 pitch variants
local MUSIC_SWITCH_FADE = 1.0 -- seconds to crossfade between tracks
local HEARTBEAT_INTERVAL = 1.0 -- low-Health heartbeat cadence
local DUCK_FADE = 0.25
local RUN_ROOM_SEPARATOR = ":" -- live run room ids look like "1:r3" (ARCHITECTURE §4)
-- [v3]
local ENDING_DUCK = 0.4 -- music level during the wordless ending (it is the moment, not the song)
-- AIService marks the tide's sandbar circles with `tide = true` (not in Protocol: contract gap); a
-- dedicated shape id or "tide" is accepted too, like in VFXController.
local TIDE_SHAPE = 4
local TIDE_WARN_DEDUPE = 0.5
local BIOME_PROBE_INTERVAL = 1 -- climb without a biome in ZoneStart: look at enemies once a second
local ZONE_PREFIX_TRACK: { [string]: string } = { gw = "Glimmerwood", cc = "Coralcrest" }

local AudioController = {}

local registry: Types.Registry
local trove = Trove.new()
local localPlayer = Players.LocalPlayer

-- Which group and priority each sound key uses. Priority order is Config/Audio.Priority
-- (index 1 = most important).
local KEY_CATEGORY: { [string]: string } = {
	TelegraphWhoom = "Danger",
	TelegraphHiss = "Danger",
	BossRoar = "Danger",
	ChargeRumble = "Danger",
	BomberFuse = "Danger",
	SpawnerPulse = "Danger",
	LootRare = "LootRare",
	LootLegendary = "LootRare",
	LegendaryMoment = "LootRare",
	HitCrystal = "Hit",
	HitWood = "Hit",
	HitGoo = "Hit",
	TurretShot = "Hit", -- turrets fire twice a second each: same rate cap as hits
	BarkHuh = "AllySkill",
	BarkHup = "AllySkill",
	BarkTada = "AllySkill",
	-- [v3]
	TideWarn = "Danger",
	HitShell = "Hit",
	BubblePop = "Hit",
	ArrowRainTick = "Hit", -- 8 ticks/s: the hit rate cap keeps it from drowning everything
	ConstellationBeam = "Hit",
}
local CATEGORY_GROUP: { [string]: string } = {
	Danger = "Danger",
	LootRare = "SFX",
	OwnSkill = "SFX",
	Hit = "SFX",
	AllySkill = "SFX",
	Ambience = "Ambience",
	UI = "UI",
}
local UI_KEYS: { [string]: boolean } = {
	UIClick = true,
	UIConfirm = true,
	UIInvalid = true,
	CooldownReady = true,
	LevelUp = true,
	Unlock = true,
	Heartbeat = true,
	SparkCardFlip = true,
	ForgeUpgrade = true,
	StashMove = true,
	PartyInvite = true,
	PartyReady = true,
	CountdownTick = true,
	QuickChat = true,
	Revive = true,
	DailyDone = true,
	Portal = true,
	LumiChirp = true,
	ChestOpen = true,
	-- [v3]
	TwistReveal = true,
	FloorClear = true,
	LanternOn = true,
	LootSweep = true,
	EquipBest = true,
	GiftOpen = true,
	ShopBuy = true,
	StageSpotlight = true,
}
local LOOT_BY_RARITY = { "LootCommon", "LootMagic", "LootRare", "LootLegendary" }

-- Skills whose cast sound is not "<SkillId>Cast" (Magnet Mine hums while it pulls).
local CAST_SOUND: { [string]: string } = {
	MagnetMine = "MagnetMinePull",
}

-- Telegraph sounds per enemy archetype (06 §12: one per archetype); others hiss, bosses whoom.
local TELEGRAPH_SOUND: { [string]: string } = {
	Charger = "ChargeRumble",
	Bomber = "BomberFuse",
	Spawner = "SpawnerPulse",
}

-- Ambience loop per area track (AssetIds.Ambience keys). Boss keeps whatever area it is in.
local TRACK_AMBIENCE: { [string]: string } = {
	SunfallCove = "SunfallCove",
	LumenSquare = "LumenSquare",
	Glimmerwood = "Glimmerwood",
	Coralcrest = "Coralcrest",
}

-- trackKey -> { explore, fight? } AssetIds.Music keys (Config/Audio.Tracks)
local TRACKS: { [string]: { explore: string, fight: string? } } = Audio.Tracks :: any

local groups: { [string]: SoundGroup } = {}
local volumes = { music = Audio.Groups.Music, sfx = Audio.Groups.SFX, ui = Audio.Groups.UI }

-- Pooled one-shot sounds.
type Voice = { sound: Sound, attach: Attachment, priority: number, conn: RBXScriptConnection? }
local voicePool: Pool.Pool<Voice>
local activeVoices: { Voice } = {}
local anchor: Part
local maxVoices = Budgets.Sounds.desktop
local pitchIndex = 0

-- Rate caps: ring buffers of recent play times per family.
type RateCap = { window: number, max: number, times: { number }, head: number }
local function newCap(max: number, window: number): RateCap
	local times = table.create(max, -math.huge)
	return { window = window, max = max, times = times, head = 1 }
end
local hitCap = newCap(Budgets.HitSoundsPer100ms, 0.1)
local lootCap = newCap(Budgets.LootSoundsPer500ms, 0.5)
local coinCap = newCap(Budgets.CoinSoundsPer200ms, 0.2)

local function allow(cap: RateCap, now: number): boolean
	-- The oldest slot in the ring must have left the window.
	if now - cap.times[cap.head] < cap.window then
		return false
	end
	cap.times[cap.head] = now
	cap.head = cap.head % cap.max + 1
	return true
end

-- Music state: one Sound per stem, volumes eased every frame.
type Stem = { sound: Sound, target: number }
local stems: { [string]: Stem } = {}
local currentTrack: string? = nil
local zoneTrack = "SunfallCove" -- what to return to after a boss
local currentAmbience: string? = nil
local bossActive = false
local countdownEndsAt = 0
local nextCountdownTick = 0
local fightActive = false
local fightBelowSince = 0
local duckTids: { [number]: boolean } = {}
local duckCount = 0
local duckLevel = 1
local lastHeartbeatAt = 0
-- [v3]
local runTrack = "Glimmerwood" -- the current run's biome track (ZoneStart)
local probeBiome = false -- Prism Climb without a biome hint: learn it from the first enemy
local probeAccumulator = 0
local endingDucked = false
local lastTideWarnAt = -math.huge

---------------------------------------------------------------------------------------------
-- Helpers

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function priorityOf(category: string): number
	return table.find(Audio.Priority, category) or #Audio.Priority
end

local function categoryOf(key: string): string
	local c = KEY_CATEGORY[key]
	if c then
		return c
	end
	if UI_KEYS[key] then
		return "UI"
	end
	return "OwnSkill"
end

local function newVoice(): Voice
	local attach = Instance.new("Attachment")
	attach.Parent = anchor
	local sound = Instance.new("Sound")
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMaxDistance = Audio.Rolloff.maxDistance
	sound.RollOffMinDistance = 8
	sound.Parent = attach
	return { sound = sound, attach = attach, priority = 0, conn = nil }
end

local function resetVoice(v: Voice)
	if v.conn then
		v.conn:Disconnect()
		v.conn = nil
	end
	v.sound:Stop()
	v.sound.SoundId = ""
	-- 2D voices are parented to SoundService; move back under the anchor for reuse.
	v.sound.Parent = v.attach
end

local function releaseVoice(v: Voice)
	local idx = table.find(activeVoices, v)
	if idx then
		table.remove(activeVoices, idx)
	end
	voicePool:Release(v)
end

-- Frees a slot for a sound of `priority`; returns false when everything playing matters more.
local function makeRoom(priority: number): boolean
	if #activeVoices < maxVoices then
		return true
	end
	local worstIdx, worst = 0, priority
	for i, v in activeVoices do
		if v.priority >= worst then -- higher number = less important; newest equal one goes
			worstIdx, worst = i, v.priority
		end
	end
	if worstIdx == 0 then
		return false
	end
	releaseVoice(activeVoices[worstIdx])
	return true
end

local function updateGroupVolumes()
	local function set(name: string, value: number)
		local g = groups[name]
		if g then
			g.Volume = value
		end
	end
	set("Music", volumes.music * duckLevel) -- settings sliders are the group volumes
	set("SFX", volumes.sfx)
	set("Danger", Audio.Groups.Danger / Audio.Groups.SFX * volumes.sfx)
	set("UI", volumes.ui)
	set("Ambience", Audio.Groups.Ambience / Audio.Groups.SFX * volumes.sfx)
end

---------------------------------------------------------------------------------------------
-- Music

local function stemFor(assetKey: string, group: string, isMusic: boolean): Stem?
	local existing = stems[assetKey]
	if existing then
		return existing
	end
	local id = if isMusic then (AssetIds.Music :: any)[assetKey] else (AssetIds.Ambience :: any)[assetKey]
	local content = AssetIds.content(id)
	if content == nil then
		return nil -- not uploaded yet: silence
	end
	local sound = Instance.new("Sound")
	sound.Name = assetKey
	sound.SoundId = content
	sound.Looped = true
	sound.Volume = 0
	sound.SoundGroup = groups[group]
	sound.Parent = SoundService
	trove:Add(sound)
	local stem: Stem = { sound = sound, target = 0 }
	stems[assetKey] = stem
	return stem
end

local function setStemTarget(stem: Stem?, target: number)
	if stem == nil then
		return
	end
	stem.target = target
	if target > 0 and not stem.sound.IsPlaying then
		stem.sound:Play()
	end
end

local function updateMusic(dt: number, now: number)
	local track = currentTrack and TRACKS[currentTrack]
	if track and track.fight then
		local Renderer = controller("EntityRenderer")
		local aggro = if Renderer and Renderer.getAggroCount then Renderer.getAggroCount() else 0
		if aggro >= Audio.Music.fightStemEnemies then
			fightActive = true
			fightBelowSince = now
		elseif fightActive and now - fightBelowSince >= Audio.Music.fadeOutAfterClear then
			fightActive = false
		end
		setStemTarget(stems[track.fight], if fightActive then 1 else 0)
	end
	for _, stem in stems do
		local v = stem.sound.Volume
		if v ~= stem.target then
			local rate = dt / math.max(if stem.target > v then Audio.Music.fadeIn else MUSIC_SWITCH_FADE, 1e-3)
			if stem.target > v then
				v = math.min(stem.target, v + rate)
			else
				v = math.max(stem.target, v - rate)
			end
			stem.sound.Volume = v
			if v <= 0 and stem.target <= 0 and stem.sound.IsPlaying then
				stem.sound:Stop()
			end
		end
	end
	-- Danger ducks Music during boss wind-ups (06 §13).
	local wantDuck = if duckCount > 0 then 1 - Audio.DangerDucksMusic else 1
	if endingDucked then
		wantDuck = math.min(wantDuck, ENDING_DUCK)
	end
	if duckLevel ~= wantDuck then
		local step = dt / DUCK_FADE
		duckLevel = if wantDuck < duckLevel
			then math.max(wantDuck, duckLevel - step)
			else math.min(wantDuck, duckLevel + step)
		updateGroupVolumes()
	end
end

-- One soft tick per whole second of a party/travel countdown (StateEvent Countdown).
local function updateCountdown(now: number)
	if countdownEndsAt <= now then
		return
	end
	if now >= nextCountdownTick then
		nextCountdownTick = now + 1
		AudioController.play("CountdownTick")
	end
end

local function updateHeartbeatSound(now: number)
	local s = ClientState.stats
	if s.maxHealth > 0 and s.hp > 0 and s.hp / s.maxHealth < Combat.LowHealth then
		if now - lastHeartbeatAt >= HEARTBEAT_INTERVAL then
			lastHeartbeatAt = now
			AudioController.play("Heartbeat")
		end
	end
end

---------------------------------------------------------------------------------------------
-- Public API

-- key in AssetIds.Sounds; id 0 = silent no-op. position nil = 2D (UI, own feedback).
function AudioController.play(soundKey: string, position: Vector3?)
	local id = (AssetIds.Sounds :: any)[soundKey]
	local content = AssetIds.content(if type(id) == "number" then id else nil)
	if content == nil then
		return
	end
	local now = os.clock()
	local category = categoryOf(soundKey)
	if category == "Hit" and not allow(hitCap, now) then
		return
	elseif string.sub(soundKey, 1, 4) == "Loot" and not allow(lootCap, now) then
		return
	elseif soundKey == "Coin" and not allow(coinCap, now) then
		return
	end
	local priority = priorityOf(category)
	if not makeRoom(priority) then
		return
	end
	local v = voicePool:Get()
	v.priority = priority
	local sound = v.sound
	sound.SoundId = content
	sound.SoundGroup = groups[CATEGORY_GROUP[category] or "SFX"]
	sound.Volume = 1
	if category == "Hit" then
		pitchIndex = (pitchIndex + 1) % Audio.PitchVariants
		sound.PlaybackSpeed = 1 + (pitchIndex - (Audio.PitchVariants - 1) / 2) * PITCH_SPREAD
	else
		sound.PlaybackSpeed = 1
	end
	if position then
		v.attach.WorldPosition = position
		sound.Parent = v.attach
	else
		sound.Parent = SoundService -- non-positional
	end
	v.conn = sound.Ended:Connect(function()
		releaseVoice(v)
	end)
	table.insert(activeVoices, v)
	sound:Play()
end

-- Config/Audio.Tracks keys: "SunfallCove" | "LumenSquare" | "Glimmerwood" | "Boss"
function AudioController.playMusic(trackKey: string)
	local track = TRACKS[trackKey]
	if track == nil or currentTrack == trackKey then
		return
	end
	currentTrack = trackKey
	if trackKey ~= "Boss" then
		zoneTrack = trackKey
	end
	fightActive = false
	for key, stem in stems do
		-- The area's ambience keeps playing under a boss fight; everything else fades out.
		if key ~= currentAmbience then
			stem.target = 0
		end
	end
	setStemTarget(stemFor(track.explore, "Music", true), 1)
	if track.fight then
		stemFor(track.fight, "Music", true) -- created silent; the aggro rule fades it in
	end
	local ambience = TRACK_AMBIENCE[trackKey]
	if ambience and ambience ~= currentAmbience then
		if currentAmbience then
			setStemTarget(stems[currentAmbience], 0)
		end
		currentAmbience = ambience
		setStemTarget(stemFor(ambience, "Ambience", false), 1)
	end
end

-- Extension (contract gap): the area track that plays outside boss fights.
function AudioController.getAreaTrack(): string
	return zoneTrack
end

function AudioController.setVolumes(music: number, sfx: number, ui: number)
	volumes.music = math.clamp(tonumber(music) or volumes.music, 0, 1)
	volumes.sfx = math.clamp(tonumber(sfx) or volumes.sfx, 0, 1)
	volumes.ui = math.clamp(tonumber(ui) or volumes.ui, 0, 1)
	updateGroupVolumes()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

-- The area track for a room id (StateEvent Room / ClientState.room()).
local function trackForRoom(roomId: string): string?
	if roomId == "" then
		return nil
	elseif roomId == "hub" then
		return "LumenSquare"
	elseif string.find(roomId, RUN_ROOM_SEPARATOR, 1, true) then
		return runTrack
	end
	return "SunfallCove"
end

-- Before the first Room event: guess from the place (Dev decides by the prologue flag).
local function initialTrack(profile: Types.ClientProfile?): string
	local fromRoom = trackForRoom(ClientState.room())
	if fromRoom then
		return fromRoom
	end
	local kind = ClientState.placeKind()
	if kind == "Hub" then
		return "LumenSquare"
	elseif kind == "Run" then
		return runTrack
	elseif kind == "Prologue" then
		return "SunfallCove"
	end
	return if profile and profile.tutorial and profile.tutorial.prologueDone then "LumenSquare" else "SunfallCove"
end

-- An area change: switch now unless a boss fight owns the music (BossEnd returns to zoneTrack).
local function setAreaTrack(trackKey: string)
	if bossActive then
		zoneTrack = trackKey
	else
		AudioController.playMusic(trackKey)
	end
end

local function syncFromProfile()
	local profile = ClientState.get()
	if profile == nil then
		return
	end
	local s = profile.settings
	if s then
		AudioController.setVolumes(s.music, s.sfx, s.ui)
	end
	if currentTrack == nil then
		AudioController.playMusic(initialTrack(profile))
	end
end

-- [v3] The run track for a ZoneStart: its biome hint, else the zone id prefix (gw / cc).
local function trackForZone(ev: { [string]: any }): string?
	local biome = ev.biome
	if type(biome) == "string" and TRACKS[biome] then
		return biome
	end
	local zoneId = ev.zoneId
	return if type(zoneId) == "string" then ZONE_PREFIX_TRACK[string.sub(zoneId, 1, 2)] else nil
end

-- [v3] Prism Climb without a biome hint: the first biome enemy on the floor names the track.
local probeEntries: { { id: number, x: number, z: number, kind: string } } = {}
local function probeClimbBiome(dt: number)
	if not probeBiome then
		return
	end
	probeAccumulator += dt
	if probeAccumulator < BIOME_PROBE_INTERVAL then
		return
	end
	probeAccumulator = 0
	local Renderer = controller("EntityRenderer")
	if Renderer == nil or Renderer.getAll == nil or Renderer.getTypeId == nil then
		return
	end
	local n = Renderer.getAll(probeEntries)
	for i = 1, n do
		local key = Enemies.TypeIdToKey[Renderer.getTypeId(probeEntries[i].id)]
		local def = if key then (Enemies :: any)[key] else nil
		local biome = def and def.biome
		if type(biome) == "string" and TRACKS[biome] then
			probeBiome = false
			runTrack = biome
			setAreaTrack(biome)
			return
		end
	end
end

local function telegraphSound(entityId: number, isBoss: boolean): string
	if isBoss then
		return "TelegraphWhoom"
	end
	local Renderer = controller("EntityRenderer")
	local typeId = if Renderer and Renderer.getTypeId then Renderer.getTypeId(entityId) else 0
	local key = Enemies.TypeIdToKey[typeId]
	local def = if key then (Enemies :: any)[key] else nil
	return (def and TELEGRAPH_SOUND[def.archetype]) or "TelegraphHiss"
end

local function at(ev: { [string]: any }): Vector3?
	local x, z = tonumber(ev.x), tonumber(ev.z)
	return if x and z then Vector3.new(x, 1, z) else nil
end

function AudioController.Init(reg: Types.Registry)
	registry = reg
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		maxVoices = Budgets.Sounds.mobile
	end
	for name, volume in Audio.Groups do
		if type(name) ~= "string" or type(volume) ~= "number" then
			continue
		end
		local existing = SoundService:FindFirstChild(name)
		local group: SoundGroup
		if existing and existing:IsA("SoundGroup") then
			group = existing
		else
			group = Instance.new("SoundGroup")
			group.Name = name
			group.Parent = SoundService
			trove:Add(group)
		end
		group.Volume = volume
		groups[name] = group
	end

	local fx = Workspace:FindFirstChild("ClientFx")
	if fx == nil then
		local folder = Instance.new("Folder")
		folder.Name = "ClientFx"
		folder.Parent = Workspace
		fx = folder
	end
	local a = Instance.new("Part")
	a.Name = "AudioAnchor"
	a.Anchored = true
	a.CanCollide = false
	a.CanQuery = false
	a.CanTouch = false
	a.Transparency = 1
	a.Size = Vector3.new(0.1, 0.1, 0.1)
	a.CFrame = CFrame.identity
	a.Parent = fx
	anchor = a
	trove:Add(a)

	voicePool = Pool.new(newVoice, resetVoice, maxVoices)
end

function AudioController.Start()
	local E = Protocol.StateEvent

	trove:Connect(RunService.Heartbeat, function(dt: number)
		local now = os.clock()
		updateMusic(dt, now)
		updateHeartbeatSound(now)
		updateCountdown(now)
		probeClimbBiome(dt)
	end)

	trove:Add(StateEvents.on(E.LootDropped, function(ev)
		local item = ev.item
		local rarity = if type(item) == "table" then tonumber(item.r) else nil
		local key = LOOT_BY_RARITY[rarity or 1] or LOOT_BY_RARITY[1]
		local x, z = tonumber(ev.x), tonumber(ev.z)
		AudioController.play(key, if x and z then Vector3.new(x, 1, z) else nil)
	end))
	trove:Add(StateEvents.on(E.LevelUp, function()
		AudioController.play("LevelUp")
	end))
	trove:Add(StateEvents.on(E.Unlock, function()
		AudioController.play("Unlock")
	end))
	trove:Add(StateEvents.on(E.Gold, function(ev)
		if (tonumber(ev.delta) or 0) > 0 then
			AudioController.play("Coin")
		end
	end))
	trove:Add(StateEvents.on(E.OrbTaken, function(ev)
		-- Expired orbs come as OrbExpired; this guard also covers an older server sending heal = 0.
		if (tonumber(ev.heal) or 0) > 0 then
			AudioController.play("Orb")
		end
	end))
	trove:Add(StateEvents.on(E.Telegraph, function(ev)
		local Renderer = controller("EntityRenderer")
		local entityId = tonumber(ev.entityId) or 0
		local isBoss = Renderer and Renderer.isBoss and Renderer.isBoss(entityId)
		local tide = ev.shape == TIDE_SHAPE or ev.shape == "tide" or ev.tide == true
		if tide then
			-- One event per sandbar arrives together: one warning sound is enough.
			local now = os.clock()
			if now - lastTideWarnAt > TIDE_WARN_DEDUPE then
				lastTideWarnAt = now
				AudioController.play("TideWarn", at(ev))
			end
		else
			AudioController.play(telegraphSound(entityId, isBoss == true), at(ev))
		end
		if isBoss and type(ev.tid) == "number" and not duckTids[ev.tid] then
			duckTids[ev.tid] = true
			duckCount += 1
		end
	end))
	trove:Add(StateEvents.on(E.TelegraphEnd, function(ev)
		if type(ev.tid) == "number" and duckTids[ev.tid] then
			duckTids[ev.tid] = nil
			duckCount -= 1
		end
	end))
	trove:Add(StateEvents.on(E.BossStart, function()
		bossActive = true
		AudioController.playMusic("Boss")
		AudioController.play("BossRoar")
	end))
	trove:Add(StateEvents.on(E.BossPhase, function()
		AudioController.play("BossRoar")
	end))
	trove:Add(StateEvents.on(E.BossEnd, function()
		table.clear(duckTids)
		duckCount = 0
		bossActive = false
		AudioController.playMusic(zoneTrack)
	end))
	trove:Add(StateEvents.on(E.Teleport, function(ev)
		table.clear(duckTids)
		duckCount = 0
		bossActive = false
		endingDucked = false
		probeBiome = false
		AudioController.play("Portal")
		if ev.target == "hub" then
			AudioController.playMusic("LumenSquare")
		elseif ev.target == "prologue" then
			AudioController.playMusic("SunfallCove")
		end
		-- "run": the Glimmerwood track starts with ZoneStart / the first run room.
	end))
	trove:Add(StateEvents.on(E.ZoneStart, function(ev)
		local track = trackForZone(ev)
		probeBiome = track == nil
		probeAccumulator = 0
		runTrack = track or runTrack
		setAreaTrack(runTrack)
	end))
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "room" then
			local track = trackForRoom(ClientState.room())
			if track then
				setAreaTrack(track)
			end
		end
	end))

	-- [v2] one-shots ---------------------------------------------------------------------------
	trove:Add(StateEvents.on(E.LumiLine, function()
		AudioController.play("LumiChirp")
	end))
	trove:Add(StateEvents.on(E.ItemUpgraded, function()
		AudioController.play("ForgeUpgrade")
	end))
	trove:Add(StateEvents.on(E.StashAdded, function(ev)
		if ev.reason == "move" then
			AudioController.play("StashMove")
		end
	end))
	trove:Add(StateEvents.on(E.StashRemoved, function(ev)
		if ev.reason == "move" then
			AudioController.play("StashMove")
		end
	end))
	trove:Add(StateEvents.on(E.PartyInvite, function()
		AudioController.play("PartyInvite")
	end))
	local readyCount = 0
	trove:Add(StateEvents.on(E.PartyState, function(ev)
		local party = ev.party
		local n = 0
		if type(party) == "table" and type(party.members) == "table" then
			for _, m in party.members do
				if type(m) == "table" and m.ready == true then
					n += 1
				end
			end
		end
		if n > readyCount then
			AudioController.play("PartyReady")
		end
		readyCount = n
	end))
	trove:Add(StateEvents.on(E.Countdown, function(ev)
		local seconds = tonumber(ev.seconds) or 0
		local now = os.clock()
		countdownEndsAt = if seconds > 0 then now + seconds else 0
		nextCountdownTick = now
	end))
	trove:Add(StateEvents.on(E.QuickChat, function()
		AudioController.play("QuickChat")
	end))
	trove:Add(StateEvents.on(E.Revived, function(ev)
		AudioController.play("Revive")
		if ev.userId == localPlayer.UserId then
			AudioController.play("BarkHup")
		end
	end))
	trove:Add(StateEvents.on(E.PortalsOpen, function(ev)
		local x, z = tonumber(ev.hubX), tonumber(ev.hubZ)
		AudioController.play("Portal", if x and z then Vector3.new(x, 2, z) else nil)
	end))
	trove:Add(StateEvents.on(E.LegendaryFound, function(ev)
		if ev.userId == localPlayer.UserId then
			AudioController.play("LegendaryMoment")
		end
	end))
	trove:Add(StateEvents.on(E.DailyProgress, function(ev)
		local progress, target = tonumber(ev.progress), tonumber(ev.target)
		if progress and target and progress >= target then
			AudioController.play("DailyDone")
		end
	end))
	trove:Add(StateEvents.on(E.DailyClaimed, function()
		AudioController.play("UIConfirm")
	end))
	trove:Add(StateEvents.on(E.Dizzy, function()
		AudioController.play("CrystalCrash")
	end))
	trove:Add(StateEvents.on(E.BonusRoom, function(ev)
		if ev.kind == Protocol.BonusKind.CrystalSmash and ev.state == "progress" then
			AudioController.play("CrystalSmash")
		elseif ev.state == "done" then
			AudioController.play("ChestOpen")
		end
	end))
	local lastBarkAt = -math.huge
	trove:Add(StateEvents.on(E.ZoneEnd, function(ev)
		-- Non-word barks at most once per Audio.BarkCooldown (06 §12).
		local now = os.clock()
		if ev.cleared == true and now - lastBarkAt >= Audio.BarkCooldown then
			lastBarkAt = now
			AudioController.play("BarkTada")
		end
	end))
	trove:Add(StateEvents.on(E.SummonSpawned, function(ev)
		if ev.ownerUserId == localPlayer.UserId and ev.kind == "gizmo" then
			AudioController.play("GizmoRebuild")
		end
	end))

	-- [v3] one-shots ---------------------------------------------------------------------------
	trove:Add(StateEvents.on(E.Twist, function(ev)
		if type(ev.twistId) == "string" then
			AudioController.play("TwistReveal")
		end
	end))
	trove:Add(StateEvents.on(E.FloorClear, function()
		AudioController.play("FloorClear")
	end))
	trove:Add(StateEvents.on(E.Lantern, function(ev)
		if ev.on == true then
			AudioController.play("LanternOn")
		end
	end))
	trove:Add(StateEvents.on(E.LootSweep, function(ev)
		if type(ev.itemIds) == "table" and #ev.itemIds > 0 then
			AudioController.play("LootSweep")
		end
	end))
	trove:Add(StateEvents.on(E.WelcomeGift, function(ev)
		if type(ev.gotIndex) == "number" then
			AudioController.play("GiftOpen")
		end
	end))
	trove:Add(StateEvents.on(E.ShopGranted, function()
		AudioController.play("ShopBuy")
	end))
	trove:Add(StateEvents.on(E.ShowoffCard, function(ev)
		if ev.userId == localPlayer.UserId and ev.card ~= nil then
			AudioController.play("StageSpotlight")
		end
	end))
	trove:Add(StateEvents.on(E.EndingScene, function(ev)
		local B = Protocol.EndingBeat
		local beat = tonumber(ev.beat)
		if beat == B.Done then
			endingDucked = false
		elseif beat ~= nil then
			endingDucked = true
			if beat == B.SkyCrack or beat == B.CrackOpens then
				AudioController.play("CrackOpen")
			end
		end
	end))

	-- Own actions: cast sounds and the "bonk" on a rejected press.
	local Input = controller("InputController")
	if Input and Input.onAction then
		trove:Add(Input.onAction(function(slotKey: string, phase: string)
			if phase == "cast" then
				if slotKey == "dodge" then
					AudioController.play("Dodge")
				else
					local skillId = if Input.getSkillId then Input.getSkillId(slotKey) else nil
					if skillId then
						AudioController.play(CAST_SOUND[skillId] or (skillId .. "Cast"))
					end
				end
			elseif phase == "rejected" then
				AudioController.play("UIInvalid")
			end
		end))
	end

	trove:Add(ClientState.onChanged(function(what)
		if what == "profile" then
			syncFromProfile()
		end
	end))
	syncFromProfile()

	trove:Connect(localPlayer.CharacterAdded, function()
		lastHeartbeatAt = 0
	end)
	trove:Add(function()
		for i = #activeVoices, 1, -1 do
			releaseVoice(activeVoices[i])
		end
		voicePool:Destroy()
		table.clear(stems)
	end)
end

function AudioController.Destroy()
	trove:Clean()
end

return AudioController
