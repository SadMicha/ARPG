--!strict
-- Per-player instanced loot (03 §4-§5, 04 §3.4/§7.2, 06 §20.7/§20.11, docs/tech/ARCHITECTURE.md §5.3).
-- Every player rolls their own drops on the server; the client only ever sees labels.
-- Ground loot lives in a per-player table, so nobody can pick up (or even see) someone else's.
-- In a party every player in the dead enemy's room rolls their own loot at their own level.
-- Scripted prologue drops are flagged in the profile the moment they drop, so rejoining can
-- never re-roll them; if the player leaves before grabbing one, it is put in their Bag instead
-- of being lost (the tutorial depends on it).
--
-- [v2] Legendaries (Config/Legendaries): any rolled rarity 4 gets a power that fits the active
-- hero; boss kills in a run roll the 10% chance with bad-luck protection (Logic/BadLuck), and the
-- first Old Thornhorn kill guarantees the first one. Every Legendary is "the Legendary moment":
-- LegendaryFound to the finder and their party, the meter empties, the save is marked soon.
--
-- [v3] Beta: all 12 Legendaries drop (hero-specific ones only for that active hero, via
-- Legendary.pickDrop), Coralcrest bosses and first clears, Crack Keeper fountains (dropKeeper:
-- more items and a higher Legendary chance per Floor), Twists' loot bonus on climb chests, Loot
-- Sweep on every room clear (sweepRoom), and Welcome Gift items into the weakest slot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Items = require(Shared.Config.Items)
local Loot = require(Shared.Config.Loot)
local Orbs = require(Shared.Config.Orbs)
local Enemies = require(Shared.Config.Enemies)
local Legendaries = require(Shared.Config.Legendaries)
local Glimmerwood = require(Shared.Config.Glimmerwood)
local Coralcrest = require(Shared.Config.Coralcrest)
local Climb = require(Shared.Config.Climb)
local LootRoll = require(Shared.Logic.LootRoll)
local Legendary = require(Shared.Logic.Legendary)
local BadLuck = require(Shared.Logic.BadLuck)
local Rng = require(Shared.Logic.Rng)
local Shapes2D = require(Shared.Logic.Shapes2D)
local ClimbScaling = require(Shared.Logic.ClimbScaling)
local Twists = require(Shared.Logic.Twists)
local LootSweep = require(Shared.Logic.LootSweep)

type Item = Types.Item
type Rolled = { b: number, r: number, il: number, s: { { number } }, lp: number? }
type PickedFn = (Player, Item) -> ()

type Ground = {
	item: Item,
	x: number,
	z: number,
	expiresAt: number, -- os.clock()
	pickableAt: number, -- walk-over only; a tap works at once
	roomId: string,
	scripted: string?, -- Config/Loot.Scripted key: never expires, salvaged to the Bag on leave
}

type PlayerLoot = {
	rng: any, -- Logic/Rng instance (structural RngLike for LootRoll)
	ground: { [number]: Ground },
	count: number,
	locks: { [number]: boolean }, -- pickup lock: an item id is granted at most once
	lastBossKey: string?, -- Config/Enemies key of the last boss/mini-boss that died in this run
	firstClears: { [string]: boolean }, -- zones whose first-clear bonus was given this session
}

local SE = Protocol.StateEvent
local LEGENDARY = Protocol.Rarity.Legendary
local RARE = Protocol.Rarity.Rare
-- Logic/Legendary takes a structural subset; Luau needs identical element types, hence the cast.
local LEGENDARY_LIST: any = Legendaries.List

local LootService = {}
local registry: Types.Registry

local states: { [Player]: PlayerLoot } = {}
local pickedCallbacks: { PickedFn } = {}

-- Reused scratch tables (the 5 Hz loop and rolls must not allocate per call).
local unlockedScratch: { [string]: boolean } = {}
local rarityScratch: { number } = {}
local pickScratch: { number } = {}
local expireScratch: { number } = {}

local PROLOGUE_NORMAL = table.clone(Loot.Sources.normal)
PROLOGUE_NORMAL.itemChance = Loot.PrologueNormalItemChance

local WALK_RADIUS_SQ = Items.WalkOverPickupRadius * Items.WalkOverPickupRadius
local PICKUP_RANGE_SQ = Items.PickupRange * Items.PickupRange

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function services(): { [string]: any }
	return registry.Services
end

local function getProfile(player: Player): Types.Profile?
	local Data = services().DataService
	return if Data then Data.getProfile(player) else nil
end

local function markDirty(player: Player, reason: string)
	local Data = services().DataService
	if Data then
		Data.markDirty(player, reason)
	end
end

-- A live, saving session: lazy state is only created for these, so a late call for a leaving
-- player cannot recreate an entry after PlayerRemoving cleaned it up (it would never be freed).
local function isActive(player: Player): boolean
	local Data = services().DataService
	if Data and Data.isActive then
		return Data.isActive(player)
	end
	return player.Parent == Players and getProfile(player) ~= nil
end

local function getState(player: Player): PlayerLoot?
	local state = states[player]
	if state == nil and isActive(player) then
		state = {
			rng = Rng.new(Random.new():NextInteger(1, 2 ^ 31 - 1)),
			ground = {},
			count = 0,
			locks = {},
			lastBossKey = nil,
			firstClears = {},
		}
		states[player] = state
	end
	return state
end

-- Hero position from CombatService (refreshed every Heartbeat), else the character root.
local function heroXZ(player: Player): (number?, number?)
	local Combat = services().CombatService
	local state = Combat and Combat.getPlayerState(player)
	if state then
		return state.x, state.z
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position.X, root.Position.Z
	end
	return nil, nil
end

local function inRoomBounds(player: Player, x: number, z: number): boolean
	local AntiCheat = services().AntiCheatService
	return AntiCheat == nil or AntiCheat.inRoomBounds(player, x, z)
end

local function playerRoom(player: Player): string
	local Zone = services().ZoneService
	return if Zone then Zone.getPlayerRoom(player) else "start"
end

local function isPrologue(player: Player): boolean
	local Zone = services().ZoneService
	return Zone ~= nil and Zone.isPrologue(player) == true
end

local function inRun(player: Player): boolean
	local Zone = services().ZoneService
	return Zone ~= nil and Zone.getRun ~= nil and Zone.getRun(player) ~= nil
end

-- Kill loot uses the hero's own level clamped to the zone (04 §3.4).
local function lootLevel(player: Player): number
	local Zone = services().ZoneService
	if Zone then
		local level = if Zone.getLootLevel then Zone.getLootLevel(player) else Zone.getZoneLevel(player)
		return math.max(1, level)
	end
	local Data = services().DataService
	local hero = Data and Data.getActiveHero(player)
	return if hero then hero.level else 1
end

local function unlockedSlots(player: Player): { [string]: boolean }
	local Progress = services().ProgressionService
	for _, slot in Items.Slots do
		unlockedScratch[slot] = if Progress then Progress.isUnlocked(player, "slot:" .. slot) else slot == "Weapon"
	end
	return unlockedScratch
end

local function sendRemoved(player: Player, kind: number, itemId: number)
	StateEvents.send(player, kind, { itemId = itemId })
end

local function untrack(state: PlayerLoot, itemId: number): Ground?
	local g = state.ground[itemId]
	if g then
		state.ground[itemId] = nil
		state.count -= 1
	end
	return g
end

local function firePicked(player: Player, item: Item)
	for _, fn in table.clone(pickedCallbacks) do
		xpcall(fn, function(err: unknown)
			warn("[Loot] onPickedUp callback error:", err)
		end, player, item)
	end
end

local function dailyReport(player: Player, key: string)
	local Daily = services().DailyService
	if Daily and Daily.report then
		Daily.report(player, key, 1)
	end
end

-- Finder + their party + their run (a run can hold players whose party changed mid-run).
local function legendaryAudience(player: Player): { Player }
	local out: { Player } = { player }
	local function addAll(list: any)
		if type(list) ~= "table" then
			return
		end
		for _, p in list do
			if typeof(p) == "Instance" and p:IsA("Player") and not table.find(out, p) then
				table.insert(out, p)
			end
		end
	end
	local Party = services().PartyService
	if Party and Party.getMembers then
		addAll(Party.getMembers(player))
	end
	local Zone = services().ZoneService
	if Zone and Zone.getRunPlayers then
		addAll(Zone.getRunPlayers(player))
	end
	return out
end

local function sendBadLuck(player: Player, profile: Types.Profile)
	StateEvents.send(player, SE.BadLuck, { meter = profile.world.badLuckMeter, pityAt = Loot.BadLuckPityAt })
end

-- The Legendary moment (03 §5): counted when it drops (the beam, banner and party line play
-- then), empties the bad-luck meter, teaches "it has a special power" once.
local function onLegendaryFound(player: Player, item: Item)
	local profile = getProfile(player)
	local lp = item.lp
	local def = if lp then Legendaries.List[lp] else nil
	if profile == nil or def == nil then
		return
	end
	local world = profile.world
	world.legendariesFound += 1
	world.badLuckMeter = BadLuck.onLegendaryFound(world.badLuckMeter)
	markDirty(player, "legendary")

	local payload = {
		itemId = item.id,
		legendaryId = def.id,
		name = def.name,
		userId = player.UserId,
		playerName = player.DisplayName,
	}
	for _, p in legendaryAudience(player) do
		StateEvents.send(p, SE.LegendaryFound, payload)
	end
	sendBadLuck(player, profile)

	if not profile.tutorial.legendaryTaught then
		profile.tutorial.legendaryTaught = true
		StateEvents.send(player, SE.TutorialFlag, { key = "legendaryTaught", value = true })
		StateEvents.send(
			player,
			SE.Toast,
			{ key = "legendaryFirst", text = Legendaries.FirstToast, icon = "Legendary" }
		)
	end

	local Analytics = services().AnalyticsService
	if Analytics then
		Analytics.event(player, "legendary:" .. def.id)
		if Analytics.milestone then
			Analytics.milestone(player, "firstLegendary")
		end
	end
end

-- A Legendary roll: the power first (it decides the slot), then a normal item of that slot at
-- r = 4. `slot` forces the slot (weakest-slot drops); nil = any power whose slot is unlocked.
-- Returns nil when no power fits (the caller falls back to Rare).
local function rollLegendaryGear(player: Player, state: PlayerLoot, itemLevel: number, slot: string?): Rolled?
	local profile = getProfile(player)
	if profile == nil then
		return nil
	end
	local rng = state.rng
	local heroId = profile.activeHero
	local unlocked = unlockedSlots(player)
	local lp = Legendary.pickDrop(rng, heroId, slot, LEGENDARY_LIST)
	if lp ~= 0 and not unlocked[Legendaries.List[lp].slot] then
		lp = 0
	end
	if lp == 0 and slot == nil then
		-- The pick landed on a slot this hero cannot wear yet: retry limited to a rolled slot.
		local rolledSlot = LootRoll.rollSlot(rng, Items.Slots, unlocked)
		lp = if rolledSlot then Legendary.pickDrop(rng, heroId, rolledSlot, LEGENDARY_LIST) else 0
	end
	if lp == 0 then
		return nil
	end
	local legSlot = Legendaries.List[lp].slot
	local weaponType = if legSlot == "Weapon" then (Items.WeaponTypeByHero :: any)[heroId] else nil
	local base = LootRoll.pickBase(rng, Items :: any, legSlot, weaponType)
	if base == 0 then
		return nil
	end
	local rolled = LootRoll.rollItem(rng, Items :: any, base, LEGENDARY, math.max(1, math.floor(itemLevel)))
	return { b = rolled.b, r = rolled.r, il = rolled.il, s = rolled.s, lp = lp }
end

-- One gear roll for this player: smart slot (unlocked only) and weapon type (active hero).
local function rollGear(player: Player, state: PlayerLoot, rarity: number, itemLevel: number, slot: string?): Rolled?
	local profile = getProfile(player)
	if profile == nil then
		return nil
	end
	local r = rarity
	if r >= LEGENDARY then
		-- The prologue promises a Rare, not a Legendary (03 §4.2): the first one is Thornhorn's.
		local allowed = Loot.LegendariesEnabled and Loot.LegendaryFromAnySource and not isPrologue(player)
		if allowed then
			local legendary = rollLegendaryGear(player, state, itemLevel, slot)
			if legendary then
				return legendary
			end
		end
		r = RARE
	end
	local rng = state.rng
	local pickedSlot = slot or LootRoll.rollSlot(rng, Items.Slots, unlockedSlots(player))
	if pickedSlot == nil then
		return nil
	end
	local weaponType = if pickedSlot == "Weapon" then (Items.WeaponTypeByHero :: any)[profile.activeHero] else nil
	local base = LootRoll.pickBase(rng, Items :: any, pickedSlot, weaponType)
	if base == 0 then
		return nil
	end
	local rolled = LootRoll.rollItem(rng, Items :: any, base, r, math.max(1, math.floor(itemLevel)))
	return { b = rolled.b, r = rolled.r, il = rolled.il, s = rolled.s, lp = nil }
end

-- Expires the oldest non-scripted, non-Legendary drop when the server-side cap is hit.
local function enforceCap(player: Player, state: PlayerLoot)
	if state.count < Loot.MaxGroundPerPlayer then
		return
	end
	local oldestId: number? = nil
	local oldestAt = math.huge
	for id, g in state.ground do
		if g.scripted == nil and g.item.r < LEGENDARY and g.expiresAt < oldestAt then
			oldestId, oldestAt = id, g.expiresAt
		end
	end
	if oldestId then
		untrack(state, oldestId)
		sendRemoved(player, SE.LootExpired, oldestId)
	end
end

local function track(
	player: Player,
	state: PlayerLoot,
	item: Item,
	x: number,
	z: number,
	fromX: number,
	fromZ: number,
	scripted: string?
): number
	enforceCap(player, state)
	local now = os.clock()
	state.ground[item.id] = {
		item = item,
		x = x,
		z = z,
		expiresAt = now + Items.GroundLootLifetime,
		pickableAt = now + Loot.PopSeconds,
		roomId = playerRoom(player),
		scripted = scripted,
	}
	state.count += 1

	local isUp, delta = false, 0
	local Inventory = services().InventoryService
	if Inventory then
		isUp, delta = Inventory.isUpgrade(player, item)
	end
	StateEvents.send(player, SE.LootDropped, {
		itemId = item.id,
		item = item,
		x = x,
		z = z,
		isUpgrade = isUp,
		delta = delta,
		fromX = fromX,
		fromZ = fromZ,
	})
	return item.id
end

local function makeItem(player: Player, rolled: Rolled): Item?
	local Data = services().DataService
	local id = if Data then Data.nextItemId(player) else 0
	if id == 0 then
		return nil
	end
	local lp = rolled.lp
	local valid = lp ~= nil and rolled.r == LEGENDARY and Legendaries.List[lp] ~= nil
	return { id = id, b = rolled.b, r = rolled.r, il = rolled.il, s = rolled.s, lp = if valid then lp else nil }
end

-- Landing point within Loot.ScatterRadius of the kill, kept inside the player's room.
local function scatter(player: Player, state: PlayerLoot, x: number, z: number): (number, number)
	local rng = state.rng
	local angle = rng:range(0, 2 * math.pi)
	local dist = Loot.ScatterRadius * math.sqrt(rng:next()) -- sqrt: even spread over the disc
	local lx, lz = x + math.cos(angle) * dist, z + math.sin(angle) * dist
	if inRoomBounds(player, lx, lz) then
		return lx, lz
	end
	return x, z
end

local function dropTracked(
	player: Player,
	state: PlayerLoot,
	rolled: Rolled,
	x: number,
	z: number,
	scripted: string?
): number
	local item = makeItem(player, rolled)
	if item == nil then
		return 0
	end
	local lx, lz = scatter(player, state, x, z)
	local id = track(player, state, item, lx, lz, x, z, scripted)
	if item.lp ~= nil then
		onLegendaryFound(player, item)
	end
	return id
end

-- Grants a tracked ground item. The lock makes a double grant impossible even if a tap and the
-- walk-over loop race, or a callback re-enters.
local function grant(player: Player, state: PlayerLoot, itemId: number, g: Ground): boolean
	if state.locks[itemId] then
		return false
	end
	state.locks[itemId] = true
	untrack(state, itemId)
	local Inventory = services().InventoryService
	local ok, err = pcall(function()
		Inventory.addItem(player, g.item, g.x, g.z)
	end)
	if not ok then
		warn("[Loot] addItem failed, item stays on the ground:", err)
		state.ground[itemId] = g
		state.count += 1
		state.locks[itemId] = nil
		return false
	end
	sendRemoved(player, SE.LootPicked, itemId)
	state.locks[itemId] = nil
	firePicked(player, g.item)
	return true
end

local function dropGold(
	player: Player,
	state: PlayerLoot,
	pileKey: string?,
	chance: number,
	level: number,
	x: number,
	z: number
)
	if pileKey == nil or not state.rng:chance(chance) then
		return
	end
	local pile = (Loot.Gold :: any)[pileKey]
	local Inventory = services().InventoryService
	if pile and Inventory then
		Inventory.addGold(player, LootRoll.goldAmount(state.rng, pile, level, Loot.GoldJitter), "drop", x, z)
	end
end

-- [v4] Orbs (10 §3): crafting orbs fly straight into the purse (no pickup), once "orbs" is
-- unlocked (L13), never in the prologue. Per source: Orbs.Drops chance, then min..max orbs.
local function dropOrbs(player: Player, state: PlayerLoot, sourceKey: string, x: number, z: number)
	local rule = Orbs.Drops[sourceKey]
	if rule == nil or isPrologue(player) or not state.rng:chance(rule.chance) then
		return
	end
	local Progress = services().ProgressionService
	local Inventory = services().InventoryService
	if Inventory == nil or Progress == nil or not Progress.isUnlocked(player, Orbs.UnlockId) then
		return
	end
	for _ = 1, state.rng:int(rule.min, rule.max) do
		local i = state.rng:weighted(Orbs.Weights)
		local def = Orbs.List[if i > 0 then i else 1]
		Inventory.addOrbs(player, def.key, 1, "drop", x, z)
	end
end

-- Zone config by id across both islands (nil for the climb and unknown ids).
local function zoneDef(zoneId: string?): any
	if zoneId == nil then
		return nil
	end
	return (Glimmerwood.Zones :: any)[zoneId] or (Coralcrest.Zones :: any)[zoneId]
end

local function runZoneId(player: Player): string?
	local Zone = services().ZoneService
	local run = Zone and Zone.getRun and Zone.getRun(player)
	return if run and run.plan then run.plan.zoneId else nil
end

-- The boss whose loot this is: the one that just died in this player's run, else the zone's boss.
local function bossKeyFor(player: Player, state: PlayerLoot): string?
	if state.lastBossKey then
		return state.lastBossKey
	end
	local zone = zoneDef(runZoneId(player))
	return if zone then zone.boss else nil
end

-- The Twist of this player's climb (nil outside a climb or below Climb.TwistFromFloor).
local function currentTwist(player: Player): Twists.Twist?
	local Zone = services().ZoneService
	if Zone == nil or Zone.isClimb == nil or not Zone.isClimb(player) then
		return nil
	end
	local id = if Zone.getTwist then Zone.getTwist(player) else nil
	return if type(id) == "string" then (Climb.Twists :: any)[id] else nil
end

-- count × mult with the fraction as a chance, so +15% loot is +15% on average, never rounded away.
local function scaleCount(rng: any, count: number, mult: number): number
	if mult <= 1 or count <= 0 then
		return count
	end
	local exact = count * mult
	local whole = math.floor(exact)
	return whole + (if rng:chance(exact - whole) then 1 else 0)
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle

function LootService.Init(reg: Types.Registry)
	registry = reg
end

function LootService.Start()
	local s = services()
	if s.AntiCheatService then
		s.AntiCheatService.onIntent(Protocol.IntentAction.Pickup, function(player: Player, itemId: any)
			LootService.pickup(player, itemId)
		end)
	end
	if s.EntityService then
		s.EntityService.onDied(function(record: Types.EnemyRecord, killer: Player?)
			LootService._onEnemyDied(record, killer)
		end)
	end
	if s.DataService then
		s.DataService.onProfileLoaded(function(player: Player, profile: Types.Profile)
			-- The meter under the minimap is visible from the first boss on (03 §5).
			if next(profile.world.bossesBeaten) ~= nil then
				sendBadLuck(player, profile)
			end
		end)
		s.DataService.onProfileReleasing(function(player: Player, _profile: Types.Profile)
			LootService._salvage(player)
			states[player] = nil
		end)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- After DataService's releasing callbacks have run (they salvage first).
		task.defer(function()
			states[player] = nil
		end)
	end)

	task.spawn(function()
		local interval = 1 / Loot.WalkOverHz
		while true do
			task.wait(interval)
			LootService._tick()
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Public API

function LootService.dropItem(player: Player, rolled: Rolled, x: number, z: number): number
	local state = getState(player)
	if state == nil or not Shapes2D.isFiniteNumber(x) or not Shapes2D.isFiniteNumber(z) then
		return 0
	end
	return dropTracked(player, state, rolled, x, z, nil)
end

function LootService.dropFromSource(player: Player, sourceKey: string, level: number, x: number, z: number)
	local state = getState(player)
	local source = (Loot.Sources :: any)[sourceKey]
	if state == nil or source == nil or not Shapes2D.isFiniteNumber(x) or not Shapes2D.isFiniteNumber(z) then
		return
	end
	if sourceKey == "normal" and isPrologue(player) then
		source = PROLOGUE_NORMAL
	end
	local count = LootRoll.rollSource(state.rng, source, Loot.RarityWeights, rarityScratch)
	for i = 1, count do
		local rolled = rollGear(player, state, rarityScratch[i], level, nil)
		if rolled then
			dropTracked(player, state, rolled, x, z, nil)
		end
	end
	dropGold(player, state, source.gold, source.goldChance, level, x, z)
	dropOrbs(player, state, sourceKey, x, z)
end

-- Room chest, Treasure room, Lantern Guard reward and the end-of-zone loot fountain (one per
-- player). Boss sources (Loot.BossSources) roll the Legendary chance with bad-luck protection.
function LootService.dropChest(player: Player, sourceKey: string, level: number, x: number, z: number)
	local state = getState(player)
	local profile = getProfile(player)
	local source = (Loot.Sources :: any)[sourceKey]
	if state == nil or profile == nil or source == nil then
		return
	end
	if not Shapes2D.isFiniteNumber(x) or not Shapes2D.isFiniteNumber(z) or not Shapes2D.isFiniteNumber(level) then
		return
	end
	local rng = state.rng
	local count = LootRoll.rollSource(rng, source, Loot.RarityWeights, rarityScratch)
	-- Twists pay a little extra in the climb (04 §8.4); extra items roll like the source's first.
	local scaled = scaleCount(rng, count, Twists.lootMult(currentTwist(player)))
	for i = count + 1, scaled do
		rarityScratch[i] = LootRoll.rollRarity(rng, Loot.RarityWeights, source.minRarity or 1)
	end
	count = scaled
	local isBoss = (Loot.BossSources :: any)[sourceKey] == true and Loot.LegendariesEnabled and not isPrologue(player)
	if isBoss then
		local world = profile.world
		local bossKey = bossKeyFor(player, state) or ""
		local guaranteed = BadLuck.firstGuaranteed(bossKey, Loot.FirstLegendaryBoss, world.legendariesFound)
		local hit, meter =
			BadLuck.rollBoss(rng, Loot.BossLegendaryChance, world.badLuckMeter, Loot.BadLuckPityAt, guaranteed)
		world.badLuckMeter = meter
		if hit then
			-- The Legendary replaces the last boss item, so the boss still drops its usual count.
			if count == 0 then
				count = 1
			end
			rarityScratch[count] = LEGENDARY
		end
		markDirty(player, "bossKill")
	end
	-- Copy: rolling Legendary gear re-enters unlockedSlots, not rarityScratch, but a callback
	-- (LegendaryFound -> PartyService) must never see a half-used scratch table.
	local rarities = table.clone(rarityScratch)
	for i = 1, count do
		local rolled = rollGear(player, state, rarities[i], level, nil)
		if rolled then
			dropTracked(player, state, rolled, x, z, nil)
		end
	end
	dropGold(player, state, source.gold, source.goldChance, level, x, z)
	dropOrbs(player, state, sourceKey, x, z)
	if isBoss then
		-- After the drops: a Legendary above already emptied the meter.
		sendBadLuck(player, profile)
	end
	if sourceKey ~= "chest" then
		state.lastBossKey = nil -- this boss's fountain is done
	end
	dailyReport(player, Protocol.DailyKey.ChestOpened)
end

-- First clear of a zone: +1 guaranteed Rare + a bonus pile (04 §5), once per zone per profile.
function LootService.dropFirstClear(player: Player, zoneId: string, level: number, x: number, z: number)
	local state = getState(player)
	local profile = getProfile(player)
	if state == nil or profile == nil or type(zoneId) ~= "string" then
		return
	end
	if profile.world.zonesCleared[zoneId] or state.firstClears[zoneId] then
		return
	end
	state.firstClears[zoneId] = true
	local cfg = if (Coralcrest.Zones :: any)[zoneId] then Coralcrest.FirstClear else Glimmerwood.FirstClear
	local rolled = rollGear(player, state, cfg.rarity, level, nil)
	if rolled then
		dropTracked(player, state, rolled, x, z, nil)
	end
	dropGold(player, state, cfg.gold, 1, level, x, z)
	markDirty(player, "firstClear")
end

-- Straight into the inventory (Daily rewards): random unlocked slot, active hero's weapon type.
-- `slot` (optional) forces the gear slot; a Welcome Gift without one takes the weakest slot.
function LootService.grantItem(player: Player, rarity: number, level: number, reason: string, slot: string?): Item?
	local state = getState(player)
	local Inventory = services().InventoryService
	if
		state == nil
		or Inventory == nil
		or not Shapes2D.isFiniteNumber(rarity)
		or not Shapes2D.isFiniteNumber(level)
	then
		return nil
	end
	local r = math.clamp(math.floor(rarity), 1, LEGENDARY)
	-- Welcome Gift items fill the weakest slot so the gift is felt at once (07 §2.3).
	local forced: string? = if type(slot) == "string" and table.find(Items.Slots, slot) then slot else nil
	if forced == nil and reason == "gift" then
		forced = Inventory.weakestSlot(player)
	end
	local rolled = rollGear(player, state, r, level, forced)
	local item = if rolled then makeItem(player, rolled) else nil
	if item == nil then
		return nil
	end
	Inventory.addItem(player, item, nil, nil)
	if item.lp ~= nil then
		onLegendaryFound(player, item)
	end
	markDirty(player, "grant:" .. tostring(reason))
	return item
end

-- A Legendary item (r = 4 + lp) for this player, NOT dropped or granted yet; the caller does that
-- (dropping it through dropItem / granting it counts it as found). nil when no power fits.
function LootService.rollLegendary(player: Player, level: number, slot: string?): Item?
	local state = getState(player)
	if state == nil or not Shapes2D.isFiniteNumber(level) then
		return nil
	end
	local rolled = rollLegendaryGear(player, state, level, slot)
	return if rolled then makeItem(player, rolled) else nil
end

function LootService.dropScripted(player: Player, key: string, x: number, z: number): boolean
	local def = (Loot.Scripted :: any)[key]
	local profile = getProfile(player)
	local state = getState(player)
	if def == nil or profile == nil or state == nil then
		return false
	end
	local granted = profile.tutorial.scriptedLootGranted
	if granted[key] then
		return false
	end
	-- Flag first: whatever happens next, this drop is never rolled again (06 §20.11).
	granted[key] = true
	markDirty(player, "scripted:" .. key)

	local rng = state.rng
	if def.stats then
		local s: { { number } } = {}
		for _, line in def.stats do
			table.insert(s, { line[1], line[2] })
		end
		-- The first weapon matches the hero picked at the statue (Mox gets a wrench).
		local base = def.base
		if type(def.baseByHero) == "table" and def.baseByHero[profile.activeHero] then
			base = def.baseByHero[profile.activeHero]
		end
		dropTracked(player, state, { b = base, r = def.rarity, il = def.itemLevel, s = s }, x, z, key)
	elseif def.minItems then
		-- The boss shower: several rolled items that behave like normal drops once on the ground.
		local count = rng:int(def.minItems, def.maxItems)
		for _ = 1, count do
			local rarity = LootRoll.rollRarity(rng, Loot.RarityWeights, def.minRarity or 1)
			local rolled = rollGear(player, state, rarity, def.itemLevel, nil)
			if rolled then
				dropTracked(player, state, rolled, x, z, nil)
			end
		end
	else
		local slot: string? = nil
		if def.weakestSlot then
			local Inventory = services().InventoryService
			slot = if Inventory then Inventory.weakestSlot(player) else nil
		end
		local rolled = rollGear(player, state, def.rarity, def.itemLevel, slot)
		if rolled then
			dropTracked(player, state, rolled, x, z, key)
		end
	end
	return true
end

function LootService.pickup(player: Player, itemId: number): boolean
	local state = states[player]
	if state == nil or type(itemId) ~= "number" then
		return false
	end
	local g = state.ground[itemId]
	if g == nil or state.locks[itemId] then
		return false
	end
	local hx, hz = heroXZ(player)
	if hx == nil or hz == nil then
		return false
	end
	if Shapes2D.distSq(hx, hz, g.x, g.z) > PICKUP_RANGE_SQ then
		return false
	end
	if not inRoomBounds(player, g.x, g.z) then
		return false
	end
	return grant(player, state, itemId, g)
end

function LootService.leaveRoom(player: Player, roomId: string)
	local state = states[player]
	if state == nil then
		return
	end
	table.clear(expireScratch)
	for id, g in state.ground do
		if g.roomId == roomId then
			table.insert(expireScratch, id)
		end
	end
	local Inventory = services().InventoryService
	local stashed = 0
	for _, id in expireScratch do
		local g = state.ground[id]
		if g == nil or state.locks[id] then
			continue
		end
		if g.scripted then
			-- The tutorial needs scripted items in hand: treat leaving as picking up.
			grant(player, state, id, g)
		else
			untrack(state, id)
			sendRemoved(player, SE.LootExpired, id)
			if g.item.r >= RARE and Inventory then
				Inventory.addToStash(player, g.item, stashed > 0)
				stashed += 1
			end
		end
	end
end

-- [v3] Crack Keeper fountain (04 §8.3): ClimbScaling.lootItems items (× the Twist bonus) at
-- Climb.Loot.itemLevel, one guaranteed Rare, and the Floor's Legendary chance on top of the
-- bad-luck meter (Keepers count as boss kills).
function LootService.dropKeeper(player: Player, floor: number, twistId: string?, x: number, z: number)
	local state = getState(player)
	local profile = getProfile(player)
	if state == nil or profile == nil then
		return
	end
	if not Shapes2D.isFiniteNumber(floor) or not Shapes2D.isFiniteNumber(x) or not Shapes2D.isFiniteNumber(z) then
		return
	end
	local cfg = Climb.Loot
	local source = (Loot.Sources :: any)[cfg.source] or Loot.Sources.keeper
	local f = math.clamp(math.floor(floor), 1, Climb.MaxFloor)
	local twist: Twists.Twist? = if type(twistId) == "string" then (Climb.Twists :: any)[twistId] else nil
	local rng = state.rng
	local count =
		scaleCount(rng, ClimbScaling.lootItems(f, cfg.baseItems, cfg.floorsPerExtraItem), Twists.lootMult(twist))
	local rarities: { number } = table.create(count, 1)
	for i = 1, count do
		rarities[i] = LootRoll.rollRarity(rng, Loot.RarityWeights, source.minRarity or 1)
	end
	if source.guaranteeRarity and count > 0 then
		rarities[1] = math.max(rarities[1], source.guaranteeRarity)
	end
	if Loot.LegendariesEnabled and count > 0 then
		local world = profile.world
		local chance = ClimbScaling.legendaryChance(f, cfg.legendaryBase, cfg.legendaryPerFloor)
		local hit, meter = BadLuck.rollBoss(rng, chance, world.badLuckMeter, Loot.BadLuckPityAt, false)
		world.badLuckMeter = meter
		if hit then
			rarities[count] = LEGENDARY
		end
	end
	local level = cfg.itemLevel
	for i = 1, count do
		local rolled = rollGear(player, state, rarities[i], level, nil)
		if rolled then
			dropTracked(player, state, rolled, x, z, nil)
		end
	end
	dropGold(player, state, source.gold, source.goldChance or 1, level, x, z)
	sendBadLuck(player, profile)
	state.lastBossKey = nil
	markDirty(player, "bossKill")
	dailyReport(player, Protocol.DailyKey.ChestOpened)
end

-- [v3] Loot Sweep (GDD 3.1): this player's loot still lying in the cleared room flies to the Bag
-- (junk auto-sells as usual); with the Bag full it stays on the ground with the "Bag full" bubble.
function LootService.sweepRoom(player: Player, roomId: string)
	local state = states[player]
	local profile = getProfile(player)
	if state == nil or profile == nil or type(roomId) ~= "string" or state.count == 0 then
		return
	end
	local Live = services().LiveConfigService
	local killed = not Loot.Sweep.enabled or (Live ~= nil and Live.isKilled("lootSweep") == true)
	local settingOn = profile.settings.lootSweep ~= false
	if not LootSweep.allowed(isPrologue(player), profile.tutorial.equipTaught, settingOn, killed) then
		return
	end
	local Inventory = services().InventoryService
	if Inventory == nil then
		return
	end
	local rows: { LootSweep.Drop } = {}
	for id, g in state.ground do
		if g.roomId == roomId and not state.locks[id] then
			local isUp = (Inventory.isUpgrade(player, g.item))
			table.insert(rows, {
				itemId = id,
				ownerUserId = player.UserId,
				roomId = roomId,
				rarity = g.item.r,
				junk = profile.settings.autoSell and g.item.r == Protocol.Rarity.Common and not isUp,
			})
		end
	end
	if #rows == 0 then
		return
	end
	local plan = LootSweep.sweep(rows, player.UserId, roomId, Items.BagSize - #profile.bag)
	local flown: { number } = {}
	local function take(ids: { number })
		for _, id in ids do
			local g = state.ground[id]
			if g and grant(player, state, id, g) then
				table.insert(flown, id)
			end
		end
	end
	take(plan.toBag)
	take(plan.sold)
	StateEvents.send(player, SE.LootSweep, { roomId = roomId, itemIds = flown, leftIds = plan.left })
	local Analytics = services().AnalyticsService
	if Analytics and #flown > 0 then
		Analytics.event(player, "lootSweep", #flown)
	end
end

function LootService.onPickedUp(fn: PickedFn): () -> ()
	table.insert(pickedCallbacks, fn)
	return function()
		local i = table.find(pickedCallbacks, fn)
		if i then
			table.remove(pickedCallbacks, i)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Internals (called by this module's own connections)

function LootService._onEnemyDied(record: Types.EnemyRecord, killer: Player?)
	if record.ownerUserId ~= nil then
		return -- a summon broke
	end
	local def = (Enemies :: any)[record.key]
	if type(def) ~= "table" then
		return
	end
	local sourceKey: string = if record.elite then Enemies.Elite.drop else def.drop
	local isBossKind = record.boss or record.miniBoss == true or def.miniBoss == true

	-- Everyone in the enemy's room rolls their own drop (04 §7.2). Replays may use a room id the
	-- bounds do not know, so fall back to whoever landed the hits.
	local recipients: { Player } = {}
	for _, player in Players:GetPlayers() do
		if getState(player) and playerRoom(player) == record.roomId then
			table.insert(recipients, player)
		end
	end
	if #recipients == 0 then
		local fallback = killer or Players:GetPlayerByUserId(record.lastHitUserId)
		if fallback and getState(fallback) then
			table.insert(recipients, fallback)
		end
	end
	for _, player in recipients do
		local state = states[player]
		if isBossKind and state and inRun(player) then
			-- Run bosses drop through ZoneService's loot fountain (dropChest per player); remember
			-- which boss it was for the first-Legendary guarantee.
			state.lastBossKey = record.key
		else
			LootService._dropFor(player, record, sourceKey)
		end
	end
end

function LootService._dropFor(player: Player, record: Types.EnemyRecord, sourceKey: string)
	local x, z = record.x, record.z
	LootService.dropFromSource(player, sourceKey, lootLevel(player), x, z)
	if record.scriptedDrop then
		LootService.dropScripted(player, record.scriptedDrop, x, z)
	end
	if record.boss and isPrologue(player) then
		-- Both are once-per-profile; repeating them here is safe even if ZoneService also set
		-- scriptedDrop = "bossRare" on the boss.
		LootService.dropScripted(player, Loot.Scripted.bossRare.key, x, z)
		LootService.dropScripted(player, Loot.Scripted.bossShower.key, x, z)
	end
end

-- 5 Hz: walk-over pickups and expiry. Ids are collected first because granting fires callbacks
-- that may drop new loot into the same table.
function LootService._tick()
	local now = os.clock()
	for player, state in states do
		if state.count == 0 then
			continue
		end
		table.clear(pickScratch)
		table.clear(expireScratch)
		local hx, hz = heroXZ(player)
		for id, g in state.ground do
			if g.scripted == nil and now >= g.expiresAt then
				table.insert(expireScratch, id)
			elseif hx and hz and now >= g.pickableAt and Shapes2D.distSq(hx, hz, g.x, g.z) <= WALK_RADIUS_SQ then
				table.insert(pickScratch, id)
			end
		end
		local Inventory = services().InventoryService
		for _, id in expireScratch do
			local g = untrack(state, id)
			if g then
				sendRemoved(player, SE.LootExpired, id)
				-- A Legendary is never lost to the timer: it waits in the Stash (03 §6 spirit).
				if g.item.r >= LEGENDARY and Inventory then
					Inventory.addToStash(player, g.item, false)
				end
			end
		end
		for _, id in pickScratch do
			local g = state.ground[id]
			if g and inRoomBounds(player, g.x, g.z) then
				grant(player, state, id, g)
			end
		end
	end
end

-- The profile is about to be saved for the last time on this server (leaving, or a teleport
-- hand-off): scripted drops go to the Bag so the prologue can continue after a rejoin, and Rare+
-- left on the ground goes to the Stash like leaving a room does.
function LootService._salvage(player: Player)
	local state = states[player]
	local Inventory = services().InventoryService
	if state == nil or Inventory == nil then
		return
	end
	local stashed = 0
	for id, g in state.ground do
		if state.locks[id] then
			continue
		end
		if g.scripted then
			state.locks[id] = true
			Inventory.addItem(player, g.item, nil, nil)
		elseif g.item.r >= RARE then
			state.locks[id] = true
			Inventory.addToStash(player, g.item, stashed > 0)
			stashed += 1
		end
	end
end

return LootService
