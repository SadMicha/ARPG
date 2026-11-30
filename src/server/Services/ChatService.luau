--!strict
-- Quick Chat (07 §3.2; docs/tech/ARCHITECTURE.md §5.19).
-- One sentence: a player picks one of the 6 pre-written Config lines (or drops a map ping) and the
-- server shows it to their run or party; there is no typed text anywhere, so nothing needs filtering.
--
--   ChatService.sendLine(player, line)   Intent QuickChat (index 1..#Social.QuickChat.Lines)
--   ChatService.sendPing(player, x, z)   Intent QuickPing ({ x, z } world point)
--
-- Clients draw the bubble over the sender's hero (QuickChatController) and the ping on the minimap.
-- The wire carries only the line index, never text: the client looks the text up in the same Config.
-- [v3] The "quickChat" LiveConfig kill switch drops every bubble and ping (the client hides the
-- wheel); the Climb and Lantern moments reuse the same 6 lines (no new lines in the Beta contract).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local StateEvents = require(Shared.Net.StateEvents)
local Social = require(Shared.Config.Social)
local Shapes2D = require(Shared.Logic.Shapes2D)
local Trove = require(Shared.Util.Trove)

local QuickChat = Social.QuickChat
local SE = Protocol.StateEvent

local ChatService = {}

local registry: Types.Registry
local trove = Trove.new()
-- os.clock() of the last accepted bubble or ping; bubbles and pings share one budget (07 §3.2).
local lastSentAt: { [Player]: number } = {}

local function svc(name: string): any
	return registry and registry.Services[name]
end

local function killed(): boolean
	local Live = svc("LiveConfigService")
	return Live ~= nil and Live.isKilled ~= nil and Live.isKilled("quickChat") == true
end

-- Silently drops anything faster than one message per CooldownSeconds (spam never shows).
local function takeSlot(player: Player): boolean
	local now = os.clock()
	local last = lastSentAt[player]
	if last and now - last < QuickChat.CooldownSeconds then
		return false
	end
	lastSentAt[player] = now
	return true
end

-- Run players in a run, party members in the hub; always including the sender.
local function recipients(player: Player): { Player }
	local out: { Player } = {}
	local Zone = svc("ZoneService")
	if Zone and Zone.getRun and Zone.getRun(player) ~= nil and Zone.getRunPlayers then
		local ok, list = pcall(Zone.getRunPlayers, player)
		if ok and type(list) == "table" then
			out = list
		end
	end
	if #out == 0 then
		local Party = svc("PartyService")
		if Party and Party.getMembers then
			local ok, list = pcall(Party.getMembers, player)
			if ok and type(list) == "table" then
				out = list
			end
		end
	end
	local result: { Player } = {}
	for _, p in out do
		if typeof(p) == "Instance" and p:IsA("Player") and p.Parent == Players and not table.find(result, p) then
			table.insert(result, p)
		end
	end
	if not table.find(result, player) then
		table.insert(result, player)
	end
	return result
end

local function deliver(player: Player, payload: { [string]: any })
	for _, p in recipients(player) do
		StateEvents.send(p, SE.QuickChat, payload)
	end
end

local function heroPosition(player: Player): (number?, number?)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position.X, root.Position.Z
	end
	return nil, nil
end

local function pingInReach(player: Player, x: number, z: number): boolean
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat and AntiCheat.nearPoint then
		if not AntiCheat.nearPoint(player, x, z, QuickChat.PingMaxDistance) then
			return false
		end
	else
		local hx, hz = heroPosition(player)
		if hx == nil or hz == nil then
			return false
		end
		local reach = QuickChat.PingMaxDistance
		if Shapes2D.distSq(hx, hz, x, z) > reach * reach then
			return false
		end
	end
	if AntiCheat and AntiCheat.inRoomBounds then
		return AntiCheat.inRoomBounds(player, x, z) == true
	end
	return true
end

---------------------------------------------------------------------------------------------
-- Lifecycle

function ChatService.Init(reg: Types.Registry)
	registry = reg
end

function ChatService.Start()
	local AntiCheat = svc("AntiCheatService")
	if AntiCheat then
		AntiCheat.onIntent(Protocol.IntentAction.QuickChat, function(player: Player, arg: any)
			if type(arg) == "number" then
				ChatService.sendLine(player, arg)
			end
		end)
		AntiCheat.onIntent(Protocol.IntentAction.QuickPing, function(player: Player, arg: any)
			if type(arg) == "table" and type(arg.x) == "number" and type(arg.z) == "number" then
				ChatService.sendPing(player, arg.x, arg.z)
			end
		end)
	else
		warn("[ChatService] AntiCheatService missing: Quick Chat intents not registered")
	end

	trove:Connect(Players.PlayerRemoving, function(player: Player)
		lastSentAt[player] = nil
	end)
end

---------------------------------------------------------------------------------------------
-- Public API

function ChatService.sendLine(player: Player, line: number)
	if type(line) ~= "number" or line ~= math.floor(line) or line < 1 or line > #QuickChat.Lines then
		return
	end
	if player.Parent ~= Players or killed() or not takeSlot(player) then
		return
	end
	deliver(player, { userId = player.UserId, line = line })
end

function ChatService.sendPing(player: Player, x: number, z: number)
	if not (Shapes2D.isFiniteNumber(x) and Shapes2D.isFiniteNumber(z)) then
		return
	end
	if player.Parent ~= Players or killed() then
		return
	end
	-- Range first: an out-of-reach ping must not burn the player's cooldown.
	if not pingInReach(player, x, z) or not takeSlot(player) then
		return
	end
	-- Rounded to a tenth of a stud: plenty for a minimap marker, smaller payload.
	deliver(player, { userId = player.UserId, x = math.floor(x * 10 + 0.5) / 10, z = math.floor(z * 10 + 0.5) / 10 })
end

return ChatService
