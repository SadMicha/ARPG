--!strict
local TouchLayout = require("../../src/shared/Logic/TouchLayout")
local UI = require("../../src/shared/Config/UI")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("TouchLayout", function()
		it("keeps every square action button apart at every button size", function()
			local sizes = {
				attack = UI.TouchButtons.attack,
				skill = UI.TouchButtons.skill,
				dodge = UI.TouchButtons.dodge,
			}
			-- The Settings size scales the whole cluster (one UIScale), so gaps scale with it.
			for _, scale in UI.Settings.buttonScale :: { [string]: number } do
				local boxes = TouchLayout.boxes(sizes)
				local names: { string } = {}
				for name in boxes do
					table.insert(names, name)
				end
				table.sort(names)
				for i = 1, #names do
					for j = i + 1, #names do
						local g = TouchLayout.gap(boxes[names[i]], boxes[names[j]]) * scale
						expect(g >= TouchLayout.MIN_GAP * scale).toBe(true)
					end
				end
				-- The Star Count pips over Attack stay clear of the skills.
				local pipsBox = TouchLayout.starPipsBox(sizes.attack)
				for _, name in names do
					if name ~= "attack" then
						expect(TouchLayout.gap(pipsBox, boxes[name]) > 0).toBe(true)
					end
				end
			end
		end)

		it("reports overlap as a negative gap", function()
			local a = { x = 0, y = 0, w = 64, h = 64 }
			local b = { x = 40, y = 10, w = 64, h = 64 }
			expect(TouchLayout.gap(a, b) < 0).toBe(true)
			expect(TouchLayout.gap(a, { x = 100, y = 0, w = 64, h = 64 })).toBeCloseTo(36)
		end)
	end)
end
