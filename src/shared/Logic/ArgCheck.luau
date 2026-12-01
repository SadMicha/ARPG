--!strict
-- Remote argument checks for the AntiCheatService gate (06 §16.2, §20.2). Pure: type, range,
-- NaN/inf and size only; game rules (ownership, distance, cooldowns) stay in the handlers.
--
--   ArgCheck.check(kind, arg, limits) -> (ok: boolean, clean: any)
-- kind = Protocol.IntentArg[action] or Protocol.RequestArg[kind]. `clean` is a fresh plain value
-- (tables rebuilt with only the expected keys) to hand to the handler.

local ArgCheck = {}

local USER_ID_MAX = 2 ^ 53 -- largest integer a double holds exactly

export type Limits = {
	maxString: number, -- AntiCheat.MaxStringLength
	maxId: number, -- Save.MaxItemId (u32)
	maxCoord: number, -- SnapshotCodec.MAX_COORD
	settingKeys: { [string]: string }, -- Protocol.SettingKeys
}

function ArgCheck.isFinite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function ArgCheck.isInteger(n: any, lo: number, hi: number): boolean
	return ArgCheck.isFinite(n) and n == math.floor(n) and n >= lo and n <= hi
end

function ArgCheck.isShortString(s: any, maxLen: number): boolean
	return type(s) == "string" and #s > 0 and #s <= maxLen
end

function ArgCheck.check(kind: string?, arg: any, limits: Limits): (boolean, any)
	if kind == "none" then
		return arg == nil, nil
	elseif kind == "id" then
		return ArgCheck.isInteger(arg, 1, limits.maxId), arg
	elseif kind == "userId" then
		-- Roblox UserIds exceed u32 for newer accounts, and Studio test players are negative.
		return ArgCheck.isInteger(arg, -USER_ID_MAX, USER_ID_MAX) and arg ~= 0, arg
	elseif kind == "index" then
		return ArgCheck.isInteger(arg, 0, 255), arg
	elseif kind == "string" then
		return ArgCheck.isShortString(arg, limits.maxString), arg
	elseif kind == "boolean" then
		return type(arg) == "boolean", arg
	elseif kind == "setting" then
		if type(arg) ~= "table" or not ArgCheck.isShortString(arg.key, limits.maxString) then
			return false, nil
		end
		local expected = limits.settingKeys[arg.key]
		local value = arg.value
		local ok = (expected == "number" and ArgCheck.isFinite(value))
			or (expected == "string" and ArgCheck.isShortString(value, limits.maxString))
			or (expected == "boolean" and type(value) == "boolean")
		return ok, if ok then { key = arg.key, value = value } else nil
	elseif kind == "spark" then
		local ok = type(arg) == "table"
			and ArgCheck.isShortString(arg.slot, limits.maxString)
			and (arg.pick == "A" or arg.pick == "B")
		return ok, if ok then { slot = arg.slot, pick = arg.pick } else nil
	elseif kind == "stashMove" then
		local ok = type(arg) == "table"
			and ArgCheck.isInteger(arg.itemId, 1, limits.maxId)
			and (arg.to == "bag" or arg.to == "stash")
		return ok, if ok then { itemId = arg.itemId, to = arg.to } else nil
	elseif kind == "craft" then
		local ok = type(arg) == "table"
			and ArgCheck.isInteger(arg.itemId, 1, limits.maxId)
			and ArgCheck.isShortString(arg.orb, limits.maxString)
		return ok, if ok then { itemId = arg.itemId, orb = arg.orb } else nil
	elseif kind == "point" then
		local ok = type(arg) == "table"
			and ArgCheck.isFinite(arg.x)
			and ArgCheck.isFinite(arg.z)
			and math.abs(arg.x) <= limits.maxCoord
			and math.abs(arg.z) <= limits.maxCoord
		return ok, if ok then { x = arg.x, z = arg.z } else nil
	end
	return false, nil
end

return ArgCheck
