--!strict
-- XP, levels and the unlock ladder (02 §4, 05 §3, docs/tech/ARCHITECTURE.md §5.4).
-- Levels gate everything new: skills, gear slots, systems. The ladder in Config/Progression is
-- the single source; isUnlocked here is the server's truth and ClientState mirrors it for UI.
-- During the prologue ZoneService sets a per-player level ceiling so kill XP can never run ahead
-- of the scripted levels (the bar stops one point short of full at the ceiling).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Progression = require(Shared.Config.Progression)
local Enemies = require(Shared.Config.Enemies)
local Heroes = require(Shared.Config.Heroes)
local Items = require(Shared.Config.Items)
local CombatConfig = require(Shared.Config.Combat)
local Xp = require(Shared.Logic.Xp)
local Damage = require(Shared.Logic.Damage)
local Power = require(Shared.Logic.Power)
local Shapes2D = require(Shared.Logic.Shapes2D)

type LevelUpFn = (Player, number, { string }) -> ()

-- The MVP has content up to L6 only; levels past it would announce systems that do not exist yet
-- (party, Sparks, Forge). Raise to Progression.MaxLevel when that content ships.
local LEVEL_CAP = math.min(Progression.MaxLevel, Progression.MvpMaxLevel)
local AUTO_SELL_NOTICE_ID = "autoSellNotice"

local ProgressionService = {}
local registry: Types.Registry

local unlockLevel: { [string]: number } = {} -- unlock id -> level it unlocks at
local idsByLevel: { [number]: { string } } = {} -- level -> system + quiet ids
local ceilings: { [Player]: number } = {}
local levelUpCallbacks: { LevelUpFn } = {}
local fallbackTotals: { number } = {}

local function services(): { [string]: any }
	return registry.Services
end

local function getHero(player: Player): Types.HeroSave?
	local Data = services().DataService
	return if Data then Data.getActiveHero(player) else nil
end

local function ceilingOf(player: Player): number
	return ceilings[player] or LEVEL_CAP
end

function ProgressionService.Init(reg: Types.Registry)
	registry = reg
	for _, step in Progression.UnlockLadder do
		local ids: { string } = {}
		for _, id in step.system do
			table.insert(ids, id)
		end
		for _, id in step.quiet do
			table.insert(ids, id)
		end
		for _, id in ids do
			if unlockLevel[id] == nil then
				unlockLevel[id] = step.level
			end
		end
		idsByLevel[step.level] = ids
	end
end

function ProgressionService.Start()
	local s = services()
	local Data = s.DataService
	local Entity = s.EntityService
	local Inventory = s.InventoryService

	if Entity then
		Entity.onDied(function(record: Types.EnemyRecord, killer: Player?)
			ProgressionService._onEnemyDied(record, killer)
		end)
	end
	if Inventory then
		Inventory.onStatsChanged(function(player: Player)
			-- Our callback may run before CombatService's: refresh first so maxHealth is current.
			local Combat = services().CombatService
			if Combat then
				Combat.refreshStats(player)
			end
			ProgressionService.pushStats(player)
		end)
	end
	if Data then
		Data.onProfileLoaded(function(player: Player, _profile: Types.Profile)
			-- Deferred so CombatService (later in the boot order) has had its own load callback.
			task.defer(ProgressionService.pushStats, player)
		end)
	end

	Players.PlayerRemoving:Connect(function(player)
		ceilings[player] = nil
	end)
end

-- ---------------------------------------------------------------------------------------------

function ProgressionService.getLevel(player: Player): number
	local hero = getHero(player)
	return if hero then hero.level else 1
end

function ProgressionService.isUnlocked(player: Player, unlockId: string): boolean
	local level = unlockLevel[unlockId]
	return level ~= nil and ProgressionService.getLevel(player) >= level
end

function ProgressionService.setLevelCeiling(player: Player, level: number)
	if not Shapes2D.isFiniteNumber(level) then
		return
	end
	ceilings[player] = math.clamp(math.floor(level), 1, LEVEL_CAP)
end

function ProgressionService.onLevelUp(fn: LevelUpFn): () -> ()
	table.insert(levelUpCallbacks, fn)
	return function()
		local i = table.find(levelUpCallbacks, fn)
		if i then
			table.remove(levelUpCallbacks, i)
		end
	end
end

function ProgressionService.pushStats(player: Player)
	local hero = getHero(player)
	if hero == nil or player.Parent ~= Players then
		return
	end
	local s = services()
	local power: number
	if s.InventoryService then
		power = s.InventoryService.getPower(player)
	else
		power = Power.heroPower(
			hero.level,
			Progression.PowerPerLevel,
			hero.gear,
			Items.PowerWeights,
			Items.LegendaryPowerBonus
		)
	end

	local state = if s.CombatService then s.CombatService.getPlayerState(player) else nil
	local maxHealth: number
	local moveSpeed: number
	if state then
		maxHealth, moveSpeed = state.maxHp, state.moveSpeed
	else
		-- Before the character exists: same formula CombatService uses, from gear totals.
		local Data = s.DataService
		local profile = Data and Data.getProfile(player)
		local def = profile and (Heroes :: any)[profile.activeHero]
		local totals = if s.InventoryService
			then s.InventoryService.getStatTotals(player)
			else Power.sumStats(hero.gear, #Items.Stats, fallbackTotals)
		local startHealth = if def and def.startHealth then def.startHealth else 1
		local itemHealth = totals[Protocol.Stat.Health] or 0
		maxHealth = Damage.maxHealth(startHealth, hero.level, CombatConfig.HealthPerLevel, itemHealth)
		moveSpeed = CombatConfig.MoveSpeed
	end

	StateEvents.send(player, Protocol.StateEvent.HeroStats, {
		level = hero.level,
		xp = hero.xp,
		xpToNext = Xp.toNext(hero.level, Progression.XpCurve),
		power = power,
		maxHealth = maxHealth,
		moveSpeed = moveSpeed,
	})
end

-- Sends one LevelUp per level gained (each with its own unlock list, so every toast shows), then
-- refreshes stats once and tells listeners.
local function applyLevels(player: Player, fromLevel: number, toLevel: number, reason: string)
	local s = services()
	local profile: Types.Profile? = s.DataService and s.DataService.getProfile(player)
	local gained: { { level: number, unlocks: { string } } } = {}

	for level = fromLevel + 1, toLevel do
		local unlocks = table.clone(idsByLevel[level] or {})
		if profile then
			local seen = profile.tutorial.unlocksSeen
			if table.find(unlocks, AUTO_SELL_NOTICE_ID) and not seen[AUTO_SELL_NOTICE_ID] then
				-- The L5 ladder step has no toast of its own; this one line explains auto-sell.
				StateEvents.send(player, Protocol.StateEvent.Toast, {
					key = AUTO_SELL_NOTICE_ID,
					text = Progression.AutoSellNotice,
				})
			end
			for _, id in unlocks do
				seen[id] = true
			end
		end
		StateEvents.send(player, Protocol.StateEvent.LevelUp, { level = level, unlocks = unlocks })
		table.insert(gained, { level = level, unlocks = unlocks })
	end

	if s.CombatService then
		s.CombatService.refreshStats(player)
	end
	ProgressionService.pushStats(player)

	for _, entry in gained do
		for _, fn in table.clone(levelUpCallbacks) do
			local ok, err = pcall(fn, player, entry.level, entry.unlocks)
			if not ok then
				warn("[Progression] onLevelUp callback error:", err)
			end
		end
	end
	if s.DataService then
		s.DataService.markDirty(player, "levelUp:" .. reason)
	end
end

function ProgressionService.addXp(player: Player, amount: number, reason: string)
	if not Shapes2D.isFiniteNumber(amount) or amount <= 0 then
		return
	end
	local hero = getHero(player)
	if hero == nil then
		return
	end
	local oldLevel = hero.level
	local level, xp, gained = Xp.add(hero.level, hero.xp, math.floor(amount), ceilingOf(player), Progression.XpCurve)
	hero.xp = xp
	if gained > 0 then
		hero.level = level
		applyLevels(player, oldLevel, level, reason)
	else
		ProgressionService.pushStats(player)
		local Data = services().DataService
		if Data then
			Data.markDirty(player, "xp")
		end
	end
end

function ProgressionService.ensureLevel(player: Player, level: number, reason: string)
	if not Shapes2D.isFiniteNumber(level) then
		return
	end
	local hero = getHero(player)
	if hero == nil then
		return
	end
	local target = math.clamp(math.floor(level), 1, LEVEL_CAP)
	if hero.level >= target then
		return
	end
	-- A scripted level must never sit above the ceiling, or the next kill would clamp oddly.
	if ceilingOf(player) < target then
		ceilings[player] = target
	end
	local oldLevel = hero.level
	hero.level = target
	hero.xp = 0
	applyLevels(player, oldLevel, target, reason)
end

-- Kill XP: every living hero near the kill gets the full amount (02 §4.2; party bonus post-MVP).
function ProgressionService._onEnemyDied(record: Types.EnemyRecord, killer: Player?)
	local def = (Enemies :: any)[record.key]
	if type(def) ~= "table" or type(def.xp) ~= "number" then
		return
	end
	local amount = def.xp * (if record.elite then Enemies.Elite.xpMult else 1)
	local Combat = services().CombatService
	if Combat == nil then
		if killer then
			ProgressionService.addXp(killer, amount, "kill")
		end
		return
	end
	local radiusSq = Progression.PartyXpRadius * Progression.PartyXpRadius
	for _, state in Combat.getPlayerStates() do
		if state.alive and Shapes2D.distSq(state.x, state.z, record.x, record.z) <= radiusSq then
			ProgressionService.addXp(state.player, amount, "kill")
		end
	end
end

return ProgressionService
