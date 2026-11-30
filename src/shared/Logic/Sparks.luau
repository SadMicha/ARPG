--!strict
-- Spark cards (02 §3). Pure: Config tables are passed in.
--   Sparks.apply(def, option)          -> a NEW table: `set` replaces, `mul` multiplies, `add` adds
--   Sparks.applyPick(def, sparkDef, p) -> apply the "A"/"B" option of one Spark (nil pick = copy)
--   Sparks.isUnlocked(level, sparkDef) -> the card's level is reached
--   Sparks.pending(level, picks, heroSparks, slots) -> unlocked slots without a pick, in `slots` order
--   Sparks.validPick(level, heroSparks, slot, pick)  -> false for unknown slots, locked cards, bad picks
-- Never mutates Config: CombatService caches the result per player and rebuilds it on change.

local Sparks = {}

export type Option = {
	set: { [string]: any }?,
	mul: { [string]: number }?,
	add: { [string]: number }?,
}

export type SparkDef = {
	level: number,
	A: Option,
	B: Option,
}

-- Shallow copy; list fields (e.g. tags) are copied too so a `set` never aliases Config.
local function copy(def: { [string]: any }): { [string]: any }
	local out: { [string]: any } = {}
	for k, v in def do
		out[k] = if type(v) == "table" then table.clone(v) else v
	end
	return out
end

function Sparks.apply(def: { [string]: any }, option: Option?): { [string]: any }
	local out = copy(def)
	if option == nil then
		return out
	end
	local set, mul, add = option.set, option.mul, option.add
	if set then
		for k, v in set do
			out[k] = if type(v) == "table" then table.clone(v) else v
		end
	end
	if mul then
		for k, m in mul do
			local v = out[k]
			if type(v) == "number" then
				out[k] = v * m
			end
		end
	end
	if add then
		for k, a in add do
			local v = out[k]
			out[k] = (if type(v) == "number" then v else 0) + a
		end
	end
	return out
end

function Sparks.applyPick(def: { [string]: any }, sparkDef: SparkDef?, pick: string?): { [string]: any }
	if sparkDef == nil or (pick ~= "A" and pick ~= "B") then
		return Sparks.apply(def, nil)
	end
	return Sparks.apply(def, if pick == "A" then sparkDef.A else sparkDef.B)
end

function Sparks.isUnlocked(level: number, sparkDef: SparkDef?): boolean
	return sparkDef ~= nil and level >= sparkDef.level
end

-- heroSparks = Config/Sparks[heroId] (slot -> SparkDef); picks = HeroSave.sparks.
function Sparks.pending(
	level: number,
	picks: { [string]: string },
	heroSparks: { [string]: SparkDef }?,
	slots: { string }
): { string }
	local out: { string } = {}
	if heroSparks == nil then
		return out
	end
	for _, slot in slots do
		local def = heroSparks[slot]
		if def and level >= def.level and picks[slot] ~= "A" and picks[slot] ~= "B" then
			table.insert(out, slot)
		end
	end
	return out
end

function Sparks.validPick(level: number, heroSparks: { [string]: SparkDef }?, slot: string, pick: string): boolean
	if heroSparks == nil or (pick ~= "A" and pick ~= "B") then
		return false
	end
	local def = heroSparks[slot]
	return def ~= nil and level >= def.level
end

-- Card text rule (02 §3): <= maxWords words, no digits, no "%", none of the banned jargon words.
function Sparks.cardTextOk(text: string, maxWords: number, banned: { string }): boolean
	local words = 0
	for word in string.gmatch(text, "%S+") do
		words += 1
		local bare = string.lower((string.gsub(word, "[^%a]", "")))
		if table.find(banned, bare) then
			return false
		end
	end
	if words > maxWords then
		return false
	end
	return string.find(text, "[%d%%]") == nil
end

return Sparks
