--!strict
-- Sound and music (06 §11-§13, ARCHITECTURE §6.5). Five SoundGroups, pooled Sounds capped by the
-- device budget with a priority order, hit/loot/coin rate caps, and two-stem music (Explore always,
-- Fight fades in while enough enemies are aggroed). Every id comes from Assets/AssetIds; id 0 means
-- "not uploaded yet" and is skipped silently, so the game stays fully playable muted (06 §13).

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
local Pool = require(Shared.Util.Pool)
local Trove = require(Shared.Util.Trove)

-- Local constants (not in Config/Audio; reported as gaps).
local PITCH_SPREAD = 0.06 -- ± playback speed across the 3 pitch variants
local MUSIC_SWITCH_FADE = 1.0 -- seconds to crossfade between tracks
local HEARTBEAT_INTERVAL = 1.0 -- low-Health heartbeat cadence
local DUCK_FADE = 0.25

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
	LootRare = "LootRare",
	LootLegendary = "LootRare",
	HitCrystal = "Hit",
	HitWood = "Hit",
	HitGoo = "Hit",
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
}
local LOOT_BY_RARITY = { "LootCommon", "LootMagic", "LootRare", "LootLegendary" }

-- trackKey -> { explore, fight?, ambience? } AssetIds keys
local TRACKS: { [string]: { explore: string, fight: string?, ambience: string? } } = {
	SunfallCove = { explore = "SunfallCoveExplore", fight = "SunfallCoveFight", ambience = "SunfallCove" },
	LumenSquare = { explore = "LumenSquareExplore", fight = nil, ambience = "LumenSquare" },
	Boss = { explore = "BossTheme", fight = nil, ambience = "SunfallCove" },
}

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
local fightActive = false
local fightBelowSince = 0
local duckTids: { [number]: boolean } = {}
local duckCount = 0
local duckLevel = 1
local lastHeartbeatAt = 0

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
	if duckLevel ~= wantDuck then
		local step = dt / DUCK_FADE
		duckLevel = if wantDuck < duckLevel
			then math.max(wantDuck, duckLevel - step)
			else math.min(wantDuck, duckLevel + step)
		updateGroupVolumes()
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

-- "SunfallCove" | "LumenSquare" | "Boss"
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
	for _, stem in stems do
		stem.target = 0
	end
	setStemTarget(stemFor(track.explore, "Music", true), 1)
	if track.fight then
		stemFor(track.fight, "Music", true) -- created silent; the aggro rule fades it in
	end
	if track.ambience then
		setStemTarget(stemFor(track.ambience, "Ambience", false), 1)
	end
end

function AudioController.setVolumes(music: number, sfx: number, ui: number)
	volumes.music = math.clamp(tonumber(music) or volumes.music, 0, 1)
	volumes.sfx = math.clamp(tonumber(sfx) or volumes.sfx, 0, 1)
	volumes.ui = math.clamp(tonumber(ui) or volumes.ui, 0, 1)
	updateGroupVolumes()
end

---------------------------------------------------------------------------------------------
-- Lifecycle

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
		AudioController.playMusic(
			if profile.tutorial and profile.tutorial.prologueDone then "LumenSquare" else "SunfallCove"
		)
	end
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
		local x, z = tonumber(ev.x), tonumber(ev.z)
		AudioController.play(
			if isBoss then "TelegraphWhoom" else "TelegraphHiss",
			if x and z then Vector3.new(x, 1, z) else nil
		)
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
		AudioController.playMusic("Boss")
		AudioController.play("BossRoar")
	end))
	trove:Add(StateEvents.on(E.BossPhase, function()
		AudioController.play("BossRoar")
	end))
	trove:Add(StateEvents.on(E.BossEnd, function()
		table.clear(duckTids)
		duckCount = 0
		AudioController.playMusic(zoneTrack)
	end))
	trove:Add(StateEvents.on(E.Teleport, function(ev)
		table.clear(duckTids)
		duckCount = 0
		if ev.target == "hub" then
			AudioController.playMusic("LumenSquare")
		else
			AudioController.playMusic("SunfallCove")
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
						AudioController.play(skillId .. "Cast")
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
