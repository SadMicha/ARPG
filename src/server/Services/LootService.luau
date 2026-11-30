--!strict
-- Per-player instanced loot (03 §5, 06 §20.7/§20.11, docs/tech/ARCHITECTURE.md §5.3).
-- Every player rolls their own drops on the server; the client only ever sees labels.
-- Ground loot lives in a per-player table, so nobody can pick up (or even see) someone else's.
-- Scripted prologue drops are flagged in the profile the moment they drop, so rejoining can
-- never re-roll them; if the player leaves before grabbing one, it is put in their Bag instead
-- of being lost (the tutorial depends on it).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Items = require(Shared.Config.Items)
local Loot = require(Shared.Config.Loot)
local Enemies = require(Shared.Config.Enemies)
local LootRoll = require(Shared.Logic.LootRoll)
local Rng = require(Shared.Logic.Rng)
local Shapes2D = require(Shared.Logic.Shapes2D)

type Item = Types.Item
type Rolled = { b: number, r: number, il: number, s: { { number } } }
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
}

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

local function getState(player: Player): PlayerLoot?
	local state = states[player]
	if state == nil and getProfile(player) ~= nil then
		state = {
			rng = Rng.new(Random.new():NextInteger(1, 2 ^ 31 - 1)),
			ground = {},
			count = 0,
			locks = {},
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

local function zoneLevel(player: Player): number
	local Zone = services().ZoneService
	if Zone then
		return math.max(1, Zone.getZoneLevel(player))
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
		local ok, err = pcall(fn, player, item)
		if not ok then
			warn("[Loot] onPickedUp callback error:", err)
		end
	end
end

-- One gear roll for this player: smart slot (unlocked only) and weapon type (active hero).
local function rollGear(player: Player, state: PlayerLoot, rarity: number, itemLevel: number, slot: string?): Rolled?
	local profile = getProfile(player)
	if profile == nil then
		return nil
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
	local r = rarity
	if r >= Protocol.Rarity.Legendary and not Loot.LegendariesEnabled then
		r = Protocol.Rarity.Rare
	end
	return LootRoll.rollItem(rng, Items :: any, base, r, math.max(1, math.floor(itemLevel)))
end

-- Expires the oldest non-scripted drop when the server-side cap is hit.
local function enforceCap(player: Player, state: PlayerLoot)
	if state.count < Loot.MaxGroundPerPlayer then
		return
	end
	local oldestId: number? = nil
	local oldestAt = math.huge
	for id, g in state.ground do
		if g.scripted == nil and g.expiresAt < oldestAt then
			oldestId, oldestAt = id, g.expiresAt
		end
	end
	if oldestId then
		untrack(state, oldestId)
		sendRemoved(player, Protocol.StateEvent.LootExpired, oldestId)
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
	StateEvents.send(player, Protocol.StateEvent.LootDropped, {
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
	return { id = id, b = rolled.b, r = rolled.r, il = rolled.il, s = rolled.s }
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
	return track(player, state, item, lx, lz, x, z, scripted)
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
	sendRemoved(player, Protocol.StateEvent.LootPicked, itemId)
	state.locks[itemId] = nil
	firePicked(player, g.item)
	return true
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
	if state == nil or source == nil then
		return
	end
	if sourceKey == "normal" then
		local Zone = services().ZoneService
		if Zone and Zone.isPrologue(player) then
			source = PROLOGUE_NORMAL
		end
	end
	local rng = state.rng
	local count = LootRoll.rollSource(rng, source, Loot.RarityWeights, rarityScratch)
	for i = 1, count do
		local rolled = rollGear(player, state, rarityScratch[i], level, nil)
		if rolled then
			dropTracked(player, state, rolled, x, z, nil)
		end
	end
	if source.gold and rng:chance(source.goldChance) then
		local pile = (Loot.Gold :: any)[source.gold]
		local Inventory = services().InventoryService
		if pile and Inventory then
			Inventory.addGold(player, LootRoll.goldAmount(rng, pile, level, Loot.GoldJitter), "drop", x, z)
		end
	end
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
	local Data = services().DataService
	Data.markDirty(player, "scripted:" .. key)

	local rng = state.rng
	if def.stats then
		local s: { { number } } = {}
		for _, line in def.stats do
			table.insert(s, { line[1], line[2] })
		end
		dropTracked(player, state, { b = def.base, r = def.rarity, il = def.itemLevel, s = s }, x, z, key)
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
			sendRemoved(player, Protocol.StateEvent.LootExpired, id)
			if g.item.r >= Protocol.Rarity.Rare and Inventory then
				Inventory.addToStash(player, g.item, stashed > 0)
				stashed += 1
			end
		end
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
	local def = (Enemies :: any)[record.key]
	if type(def) ~= "table" then
		return
	end
	local sourceKey: string = if record.elite then Enemies.Elite.drop else def.drop

	-- Solo MVP: the player in the enemy's room. Replays may use a room id the bounds do not know,
	-- so fall back to whoever landed the hits.
	local recipients = 0
	for _, player in Players:GetPlayers() do
		if getState(player) and playerRoom(player) == record.roomId then
			recipients += 1
			LootService._dropFor(player, record, sourceKey)
		end
	end
	if recipients == 0 then
		local fallback = killer or Players:GetPlayerByUserId(record.lastHitUserId)
		if fallback and getState(fallback) then
			LootService._dropFor(fallback, record, sourceKey)
		end
	end
end

function LootService._dropFor(player: Player, record: Types.EnemyRecord, sourceKey: string)
	local x, z = record.x, record.z
	LootService.dropFromSource(player, sourceKey, zoneLevel(player), x, z)
	if record.scriptedDrop then
		LootService.dropScripted(player, record.scriptedDrop, x, z)
	end
	if record.boss then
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
		for _, id in expireScratch do
			if untrack(state, id) then
				sendRemoved(player, Protocol.StateEvent.LootExpired, id)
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

-- Profile is about to be saved for the last time: scripted drops still on the ground go to the
-- Bag so the prologue can continue after a rejoin.
function LootService._salvage(player: Player)
	local state = states[player]
	local Inventory = services().InventoryService
	if state == nil or Inventory == nil then
		return
	end
	for id, g in state.ground do
		if g.scripted and not state.locks[id] then
			state.locks[id] = true
			Inventory.addItem(player, g.item, nil, nil)
		end
	end
end

return LootService
