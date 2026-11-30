--!strict
-- LiveConfig merge (ROADMAP Beta 6): remote values (experience configs or the LiveConfig DataStore
-- key) are laid over Config/LiveConfig.Defaults. The defaults ARE the schema: a remote key that is
-- unknown, of the wrong type, or a non-finite number is dropped and reported; numbers are clamped
-- to `limits` (dot paths). Nothing a dashboard typo sends can crash or break a server. Pure.
--
--   LiveConfigMerge.merge(defaults, remote, limits?) -> (merged, rejected: { path })
--   LiveConfigMerge.isKilled(cfg, feature)           -> the feature's kill switch is on
--   LiveConfigMerge.clientView(cfg, keys)            -> copy of the keys clients may see

local LiveConfigMerge = {}

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, inner in v do
		out[k] = deepCopy(inner)
	end
	return out
end

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function mergeInto(
	defaults: { [string]: any },
	remote: any,
	limits: { [string]: { number } },
	prefix: string,
	rejected: { string }
): { [string]: any }
	local out: { [string]: any } = {}
	local source: { [any]: any } = if type(remote) == "table" then remote else {}
	for key, dv in defaults do
		local path = prefix .. key
		local rv = source[key]
		if rv == nil then
			out[key] = deepCopy(dv)
		elseif type(dv) == "table" then
			if type(rv) == "table" then
				out[key] = mergeInto(dv, rv, limits, path .. ".", rejected)
			else
				table.insert(rejected, path)
				out[key] = deepCopy(dv)
			end
		elseif type(dv) == "number" then
			if isFiniteNumber(rv) then
				local lim = limits[path]
				out[key] = if lim then math.clamp(rv, lim[1], lim[2]) else rv
			else
				table.insert(rejected, path)
				out[key] = dv
			end
		elseif type(rv) == type(dv) then
			out[key] = rv
		else
			table.insert(rejected, path)
			out[key] = dv
		end
	end
	for key in source do
		if type(key) ~= "string" or defaults[key] == nil then
			table.insert(rejected, prefix .. tostring(key))
		end
	end
	return out
end

function LiveConfigMerge.merge(
	defaults: { [string]: any },
	remote: any,
	limits: { [string]: { number } }?
): ({ [string]: any }, { string })
	local rejected: { string } = {}
	local merged = mergeInto(defaults, remote, limits or {}, "", rejected)
	table.sort(rejected)
	return merged, rejected
end

function LiveConfigMerge.isKilled(cfg: { [string]: any }, feature: string): boolean
	local kill = cfg.kill
	return type(kill) == "table" and kill[feature] == true
end

function LiveConfigMerge.clientView(cfg: { [string]: any }, keys: { string }): { [string]: any }
	local out: { [string]: any } = {}
	for _, key in keys do
		out[key] = deepCopy(cfg[key])
	end
	return out
end

return LiveConfigMerge
