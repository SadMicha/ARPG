--!strict
-- Where the touch action buttons sit around the Attack button (UI_STYLE §5). Pure math, no Roblox
-- types, so a test can prove that no two square buttons overlap at any Settings button size.
-- Offsets are phone points from the Attack button's center; +x = right, +y = down (GUI space).

local TouchLayout = {}

export type Sizes = { attack: number, skill: number, dodge: number }
-- A square (or a box) by its center and its side lengths.
export type Box = { x: number, y: number, w: number, h: number }

-- Skills sit on an arc around Attack. The radius and angles leave at least MIN_GAP between the
-- edges of the square tiles (the old values were tuned for circles and overlapped as squares).
TouchLayout.ARC_RADIUS = 128
TouchLayout.ARC_ANGLES = { skill1 = 170, skill2 = 125, super = 80 } :: { [string]: number } -- 0 = right, 90 = up
TouchLayout.DODGE_OFFSET = { x = -205, y = 14 }
TouchLayout.MIN_GAP = 10

-- Button centers and sides for the five action buttons, relative to the Attack center.
function TouchLayout.boxes(sizes: Sizes): { [string]: Box }
	local out: { [string]: Box } = {
		attack = { x = 0, y = 0, w = sizes.attack, h = sizes.attack },
		dodge = {
			x = TouchLayout.DODGE_OFFSET.x,
			y = TouchLayout.DODGE_OFFSET.y,
			w = sizes.dodge,
			h = sizes.dodge,
		},
	}
	for slot, deg in TouchLayout.ARC_ANGLES do
		local a = math.rad(deg)
		out[slot] = {
			x = math.cos(a) * TouchLayout.ARC_RADIUS,
			y = -math.sin(a) * TouchLayout.ARC_RADIUS,
			w = sizes.skill,
			h = sizes.skill,
		}
	end
	return out
end

-- The Star Count pips row that floats over the Attack button (HUDController): a keep-out box.
function TouchLayout.starPipsBox(attackSize: number): Box
	return { x = 0, y = -attackSize / 2 - 12, w = 86, h = 18 }
end

-- Clear space between two boxes along the axis that separates them; negative = they overlap.
function TouchLayout.gap(a: Box, b: Box): number
	local gx = math.abs(a.x - b.x) - (a.w + b.w) / 2
	local gy = math.abs(a.y - b.y) - (a.h + b.h) / 2
	return math.max(gx, gy)
end

return TouchLayout
