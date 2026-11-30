--!strict
-- Hex string -> Color3 for Config/Palette values ("#RRGGBB" or "RRGGBB"). Results are cached,
-- so hot paths can call fromHex every frame without allocating.

local Color = {}

local cache: { [string]: Color3 } = {}

function Color.fromHex(hex: string): Color3
	local cached = cache[hex]
	if cached then
		return cached
	end
	local clean = string.gsub(hex, "^#", "")
	assert(#clean == 6, "Color.fromHex expects #RRGGBB, got " .. hex)
	local r = tonumber(string.sub(clean, 1, 2), 16)
	local g = tonumber(string.sub(clean, 3, 4), 16)
	local b = tonumber(string.sub(clean, 5, 6), 16)
	assert(r and g and b, "Color.fromHex: invalid hex " .. hex)
	local c = Color3.fromRGB(r, g, b)
	cache[hex] = c
	return c
end

-- Blend toward another color (0 = a, 1 = b). Used for shadow tints at 40%/60% strength.
function Color.lerpHex(a: string, b: string, t: number): Color3
	return Color.fromHex(a):Lerp(Color.fromHex(b), t)
end

-- Slightly darker shade for the toy-like button base and bevel faces.
function Color.darken(c: Color3, amount: number): Color3
	local h, s, v = c:ToHSV()
	return Color3.fromHSV(h, s, math.clamp(v * (1 - amount), 0, 1))
end

return Color
