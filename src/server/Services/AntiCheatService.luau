--!strict
-- The validation gate (ARCHITECTURE §3.2) plus movement checks and soft flags (06 §16.3, §20).
-- This is the ONLY module that listens to client->server remotes. Everything that reaches a
-- handler has passed the rate limit and the type/range/NaN checks, so handlers only check game
-- rules. Responses are soft: flags add to cheatScore and are logged; only absurd scores kick,
-- because kids on bad Wi-Fi must never be punished for lag.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local AntiCheat = require(Shared.Config.AntiCheat)
local Budgets = require(Shared.Config.Budgets)
local Combat = require(Shared.Config.Combat)
local Zones = require(Shared.Config.Zones)
local TokenBucket = require(Shared.Logic.TokenBucket)
local Shapes2D = require(Shared.Logic.Shapes2D)
local SnapshotCodec = require(Shared.Logic.SnapshotCodec)
local Trove = require(Shared.Util.Trove)

-- Not in Config yet (reported as contract gaps).
local TELEPORT_GRACE_SECONDS = 1.5 -- after allowTeleport, positions are trusted this long
local FLAG_LOG_COOLDOWN = 10 -- seconds between two warn() lines for the same player
local PERSIST_SCORE_EVERY = 30 -- seconds between cheatScore writes to the profile
local MAX_ID = 4294967295 -- u32 item ids
local KICK_MESSAGE = "Something went wrong with your connection. Please rejoin!"

type Bucket = TokenBucket.Bucket

type Burst = { studs: number, expiresAt: number }

type PlayerState = {
	buckets: { [string]: Bucket },
	allowance: number, -- studs per second the server currently expects
	bursts: { Burst },
	lastGood: CFrame?, -- last accepted root CFrame
	lastCheckAt: number,
	teleportUntil: number,
	score: number,
	scoreAt: number, -- os.clock() of the last decay
	lastLogAt: number,
	lastPersistAt: number,
	trove: Trove.Trove,
}

local AntiCheatService = {}

local registry: Types.Registry
local states: { [Player]: PlayerState } = {}

local skillHandler: ((Player, number, number, number) -> ())? = nil
local dodgeHandler: ((Player, number, number) -> ())? = nil
local intentHandlers: { [number]: (Player, any) -> () } = {}
local requestHandlers: { [number]: (Player, any) -> Types.RequestResult } = {}

-- Every valid enum value, for O(1) checks.
local knownIntent: { [number]: boolean } = {}
for _, v in Protocol.IntentAction do
	if type(v) == "number" then
		knownIntent[v] = true
	end
end
local knownRequest: { [number]: boolean } = {}
for _, v in Protocol.RequestKind do
	if type(v) == "number" then
		knownRequest[v] = true
	end
end

---------------------------------------------------------------------------------------------
-- Helpers

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isInteger(n: any, lo: number, hi: number): boolean
	return Shapes2D.isFiniteNumber(n) and n % 1 == 0 and n >= lo and n <= hi
end

local function isShortString(s: any): boolean
	return type(s) == "string" and #s <= AntiCheat.MaxStringLength
end

local function isFiniteVector2(v: any): boolean
	return typeof(v) == "Vector2" and Shapes2D.isFiniteNumber(v.X) and Shapes2D.isFiniteNumber(v.Y)
end

-- Bounds boxes are { cx, cz, sizeX, sizeZ }.
local function inBox(box: { number }, x: number, z: number): boolean
	return Shapes2D.pointInBox(x, z, box[1], box[2], box[3] / 2, box[4] / 2)
end

local function boundsFor(roomId: string): { number }?
	if roomId == Zones.HubStub.id then
		return Zones.HubStub.bounds
	end
	if roomId == Zones.ArenaReplay.id then
		roomId = Zones.ArenaReplay.room
	end
	local room = (Zones.Prologue.Rooms :: any)[roomId]
	return if room then room.bounds else nil
end

-- Movement uses the union of all rooms: room-change detection in ZoneService can lag a frame
-- behind the character, and the bounds overlap at every doorway, so the union never false-flags.
local function inAnyBounds(x: number, z: number): boolean
	if inBox(Zones.HubStub.bounds, x, z) then
		return true
	end
	for _, room in Zones.Prologue.Rooms :: any do
		if inBox(room.bounds, x, z) then
			return true
		end
	end
	return false
end

local function getState(player: Player): PlayerState?
	return states[player]
end

---------------------------------------------------------------------------------------------
-- Scores

local function decayScore(st: PlayerState, now: number)
	local dt = now - st.scoreAt
	if dt > 0 then
		st.score = math.max(0, st.score - AntiCheat.Score.decayPerMinute * dt / 60)
		st.scoreAt = now
	end
end

local function persistScore(player: Player, st: PlayerState, now: number, force: boolean)
	if not force and now - st.lastPersistAt < PERSIST_SCORE_EVERY then
		return
	end
	st.lastPersistAt = now
	local Data = registry.Services.DataService
	if Data == nil then
		return
	end
	local profile = Data.getProfile(player)
	if profile == nil then
		return
	end
	-- Keep the worst score seen this session so repeat offenders stand out across sessions.
	profile.flags.cheatScore = math.max(profile.flags.cheatScore or 0, math.floor(st.score))
	profile.flags.lastFlagAt = os.time()
	Data.markDirty(player, "cheatScore")
end

local function addScore(player: Player, reason: string, amount: number)
	local st = getState(player)
	if st == nil then
		return
	end
	local now = os.clock()
	decayScore(st, now)
	st.score += amount
	if st.score >= AntiCheat.Score.logAt and now - st.lastLogAt >= FLAG_LOG_COOLDOWN then
		st.lastLogAt = now
		warn(
			string.format(
				"[AntiCheat] %s (%d) score %.0f, last reason: %s",
				player.Name,
				player.UserId,
				st.score,
				reason
			)
		)
		persistScore(player, st, now, false)
	end
	if st.score >= AntiCheat.Score.kickAt then
		persistScore(player, st, now, true)
		player:Kick(KICK_MESSAGE)
	end
end

---------------------------------------------------------------------------------------------
-- Rate limit

local function takeToken(player: Player, remoteName: string): boolean
	local st = getState(player)
	if st == nil then
		return false
	end
	local bucket = st.buckets[remoteName]
	if bucket == nil or not TokenBucket.take(bucket, os.clock()) then
		addScore(player, "rateLimit:" .. remoteName, AntiCheat.Score.rateLimit)
		return false
	end
	return true
end

---------------------------------------------------------------------------------------------
-- Argument validation

local function validIntentArg(action: number, arg: any): boolean
	local kind = Protocol.IntentArg[action]
	if kind == "id" then
		return isInteger(arg, 1, MAX_ID)
	elseif kind == "string" then
		return isShortString(arg)
	elseif kind == "setting" then
		if type(arg) ~= "table" then
			return false
		end
		local key = arg.key
		if not isShortString(key) then
			return false
		end
		local expected = (Protocol.SettingKeys :: any)[key]
		if expected == nil then
			return false
		end
		local value = arg.value
		if expected == "number" then
			return Shapes2D.isFiniteNumber(value)
		elseif expected == "string" then
			return isShortString(value)
		elseif expected == "boolean" then
			return type(value) == "boolean"
		end
		return false
	elseif kind == "spark" then
		return type(arg) == "table" and isShortString(arg.slot) and (arg.pick == "A" or arg.pick == "B")
	end
	return false
end

-- Settings and sparks are rebuilt as fresh plain tables so handlers never see extra keys.
local function cleanIntentArg(action: number, arg: any): any
	local kind = Protocol.IntentArg[action]
	if kind == "setting" then
		return { key = arg.key, value = arg.value }
	elseif kind == "spark" then
		return { slot = arg.slot, pick = arg.pick }
	end
	return arg
end

---------------------------------------------------------------------------------------------
-- Remote listeners

local function onUseSkill(player: Player, slot: any, aim: any)
	if not takeToken(player, "UseSkill") then
		return
	end
	if not isInteger(slot, 1, #Protocol.SlotKey) or not isFiniteVector2(aim) then
		addScore(player, "badArgs:UseSkill", AntiCheat.Score.badArgs)
		return
	end
	local aimX, aimZ = (aim :: Vector2).X, (aim :: Vector2).Y
	if math.abs(aimX) > SnapshotCodec.MAX_COORD or math.abs(aimZ) > SnapshotCodec.MAX_COORD then
		addScore(player, "badArgs:UseSkill", AntiCheat.Score.badArgs)
		return
	end
	local fn = skillHandler
	if fn then
		fn(player, slot, aimX, aimZ)
	end
end

local function onDodge(player: Player, dir: any)
	if not takeToken(player, "Dodge") then
		return
	end
	if not isFiniteVector2(dir) then
		addScore(player, "badArgs:Dodge", AntiCheat.Score.badArgs)
		return
	end
	-- normalize returns (0, 0) for a zero vector, which means "use the hero's facing".
	local x, z = Shapes2D.normalize((dir :: Vector2).X, (dir :: Vector2).Y)
	local fn = dodgeHandler
	if fn then
		fn(player, x, z)
	end
end

local function onIntent(player: Player, action: any, arg: any)
	if not takeToken(player, "Intent") then
		return
	end
	if not isInteger(action, 1, 255) or not knownIntent[action] or not validIntentArg(action, arg) then
		addScore(player, "badArgs:Intent", AntiCheat.Score.badArgs)
		return
	end
	local fn = intentHandlers[action]
	if fn then
		fn(player, cleanIntentArg(action, arg))
	end
end

local function onRequest(player: Player, kind: any, arg: any): Types.RequestResult
	if not takeToken(player, "Request") then
		return { ok = false, err = "rateLimited" }
	end
	if not isInteger(kind, 1, 255) or not knownRequest[kind] then
		addScore(player, "badArgs:Request", AntiCheat.Score.badArgs)
		return { ok = false, err = "badArgs" }
	end
	-- Request args are nil or a short string in the MVP (StartZone zone id).
	if arg ~= nil and not isShortString(arg) then
		addScore(player, "badArgs:Request", AntiCheat.Score.badArgs)
		return { ok = false, err = "badArgs" }
	end
	local fn = requestHandlers[kind]
	if fn == nil then
		return { ok = false, err = "unavailable" }
	end
	-- A handler error must not surface as a client-side error; answer politely instead.
	local ok, result = pcall(fn, player, arg)
	if not ok then
		warn("[AntiCheat] Request handler", kind, "failed:", result)
		return { ok = false, err = "unavailable" }
	end
	if type(result) ~= "table" then
		return { ok = false, err = "unavailable" }
	end
	return result
end

---------------------------------------------------------------------------------------------
-- Movement checks

local function snapBack(root: BasePart, st: PlayerState)
	local good = st.lastGood
	if good == nil then
		return
	end
	local character = root.Parent
	if character and character:IsA("Model") then
		character:PivotTo(good)
	else
		root.CFrame = good
	end
	root.AssemblyLinearVelocity = Vector3.zero
end

local function sumBursts(st: PlayerState, now: number): number
	local total = 0
	local list = st.bursts
	for i = #list, 1, -1 do
		local b = list[i]
		if b.expiresAt < now then
			-- Swap-remove: order does not matter.
			list[i] = list[#list]
			list[#list] = nil
		else
			total += b.studs
		end
	end
	return total
end

local function checkPlayer(player: Player, st: PlayerState, now: number)
	local root = rootOf(player)
	if root == nil then
		st.lastGood = nil
		return
	end
	local cf = root.CFrame
	local pos = cf.Position
	local good = st.lastGood
	local elapsed = now - st.lastCheckAt
	st.lastCheckAt = now

	if good == nil or now < st.teleportUntil then
		st.lastGood = cf
		return
	end

	local gp = good.Position
	local dist = math.sqrt(Shapes2D.distSq(gp.X, gp.Z, pos.X, pos.Z))
	-- Bursts stay valid for BurstWindow, so a dodge right before a check still counts.
	local allowed = st.allowance * elapsed * AntiCheat.SpeedTolerance + sumBursts(st, now)
	if dist > allowed then
		snapBack(root, st)
		addScore(player, "speed", AntiCheat.Score.speed)
		return
	end
	if not inAnyBounds(pos.X, pos.Z) then
		snapBack(root, st)
		addScore(player, "bounds", AntiCheat.Score.bounds)
		return
	end
	-- XZ checks alone let a flyer cross over a closed door (ZoneService also gates room changes).
	if pos.Y > AntiCheat.MaxRootHeight then
		snapBack(root, st)
		addScore(player, "height", AntiCheat.Score.height)
		return
	end
	st.lastGood = cf
end

---------------------------------------------------------------------------------------------
-- Player lifecycle

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local now = os.clock()
	local buckets: { [string]: Bucket } = {}
	for name, rate in Budgets.RemoteRates :: any do
		buckets[name] = TokenBucket.new(rate.capacity, rate.rate, now)
	end
	local st: PlayerState = {
		buckets = buckets,
		allowance = Combat.MoveSpeed,
		bursts = {},
		lastGood = nil,
		lastCheckAt = now,
		teleportUntil = 0,
		score = 0,
		scoreAt = now,
		lastLogAt = -math.huge,
		lastPersistAt = -math.huge,
		trove = Trove.new(),
	}
	states[player] = st
	-- A fresh character spawns wherever Roblox puts it: trust its first position.
	st.trove:Connect(player.CharacterAdded, function()
		st.lastGood = nil
		st.teleportUntil = os.clock() + TELEPORT_GRACE_SECONDS
	end)
end

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st == nil then
		return
	end
	if st.score >= AntiCheat.Score.logAt then
		persistScore(player, st, os.clock(), true)
	end
	st.trove:Clean()
	states[player] = nil
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function AntiCheatService.Init(reg: Types.Registry)
	registry = reg
end

function AntiCheatService.Start()
	local remotes = Remotes.get()
	remotes.UseSkill.OnServerEvent:Connect(onUseSkill)
	remotes.Dodge.OnServerEvent:Connect(onDodge)
	remotes.Intent.OnServerEvent:Connect(onIntent)
	remotes.Request.OnServerInvoke = onRequest

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < AntiCheat.SpeedCheckInterval then
			return
		end
		acc = 0
		local now = os.clock()
		for player, st in states do
			checkPlayer(player, st, now)
		end
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function AntiCheatService.onUseSkill(fn: (Player, number, number, number) -> ())
	skillHandler = fn
end

function AntiCheatService.onDodge(fn: (Player, number, number) -> ())
	dodgeHandler = fn
end

function AntiCheatService.onIntent(action: number, fn: (Player, any) -> ())
	if intentHandlers[action] then
		warn("[AntiCheat] Intent handler replaced for action", action)
	end
	intentHandlers[action] = fn
end

function AntiCheatService.onRequest(kind: number, fn: (Player, any) -> Types.RequestResult)
	if requestHandlers[kind] then
		warn("[AntiCheat] Request handler replaced for kind", kind)
	end
	requestHandlers[kind] = fn
end

-- Inside the RoomBounds of the player's current room (ZoneService), for positional checks
-- such as pickups and fountains. Without ZoneService, any room counts.
function AntiCheatService.inRoomBounds(player: Player, x: number, z: number): boolean
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return false
	end
	local Zone = registry.Services.ZoneService
	local roomId = if Zone and Zone.getPlayerRoom then Zone.getPlayerRoom(player) else nil
	local box = if type(roomId) == "string" then boundsFor(roomId) else nil
	if box == nil then
		return inAnyBounds(x, z)
	end
	return inBox(box, x, z)
end

function AntiCheatService.grantBurst(player: Player, studs: number)
	local st = getState(player)
	if st == nil or not Shapes2D.isFiniteNumber(studs) or studs <= 0 then
		return
	end
	table.insert(st.bursts, { studs = studs, expiresAt = os.clock() + AntiCheat.BurstWindow })
end

function AntiCheatService.setMoveAllowance(player: Player, studsPerSecond: number)
	local st = getState(player)
	if st == nil or not Shapes2D.isFiniteNumber(studsPerSecond) then
		return
	end
	st.allowance = math.max(0, studsPerSecond)
end

function AntiCheatService.allowTeleport(player: Player)
	local st = getState(player)
	if st == nil then
		return
	end
	st.teleportUntil = os.clock() + TELEPORT_GRACE_SECONDS
	st.lastGood = nil
end

function AntiCheatService.flag(player: Player, reason: string, score: number)
	if not Shapes2D.isFiniteNumber(score) or score <= 0 then
		return
	end
	addScore(player, reason, score)
end

-- Extra (not in the contract): current decayed score, for QA in Studio.
function AntiCheatService.getScore(player: Player): number
	local st = getState(player)
	if st == nil then
		return 0
	end
	decayScore(st, os.clock())
	return st.score
end

return AntiCheatService
