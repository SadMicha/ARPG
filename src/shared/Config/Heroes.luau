--!strict
-- Heroes (02 §1, §7). Only Brann is playable in the MVP; Vela and Mox are "coming soon" statues.
-- Pure data, zero requires: the tests load this file in a plain Luau VM.

local Heroes = {
	Order = { "brann", "vela", "mox" }, -- statue order, left to right

	Starting = "brann", -- default for new profiles

	brann = {
		id = "brann",
		name = "Brann",
		title = "The Anvil",
		playable = true,
		fantasy = "I'm a walking earthquake.",
		difficulty = 1, -- stars
		ribbon = "Good first pick",
		startHealth = 240, -- L1 Health before items (02 §4.3)
		baseDamage = 12, -- added to item Damage before skill coefficients
		weaponType = "hammer",
		accentHex = "#FFF3E0", -- warm white sparks (06 §7.1)
		skills = {
			attack = "HammerSwing",
			skill1 = "LeapSlam",
			skill2 = "AnvilDrop",
			super = "SpinningStorm",
		},
		special = {
			id = "CrowdBrace",
			name = "Crowd Brace",
			description = "Take less damage near 3+ enemies.",
			radius = 8, -- studs counted as "near"
			minEnemies = 3,
			damageTakenMult = 0.8, -- −20%
		},
		-- The Common weapon every new Brann wears, so the first drop can show "▲ +40".
		starterGear = {
			Weapon = { b = 1, r = 1, il = 1, s = { { 1, 20 } } },
		},
	},

	vela = {
		id = "vela",
		name = "Vela",
		title = "The Starshot",
		playable = false,
		fantasy = "I never miss, and I'm never where you hit.",
		difficulty = 2,
		accentHex = "#FFF0B3",
	},

	mox = {
		id = "mox",
		name = "Mox",
		title = "The Glowsmith",
		playable = false,
		fantasy = "My robot buddy and I build a tiny army.",
		difficulty = 1,
		accentHex = "#2EE6D6",
	},

	ComingSoonText = "Coming soon!",
}

return Heroes
