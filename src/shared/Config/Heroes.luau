--!strict
-- Heroes (02 §1, §7). Alpha: Brann and Mox are playable; Vela stays a "coming soon" statue (Beta).
-- Skill data lives in Config/Skills, Spark cards in Config/Sparks, summons in Config/Summons.
-- Pure data, zero requires: the tests load this file in a plain Luau VM.

local Heroes = {
	Order = { "brann", "vela", "mox" }, -- statue order, left to right

	Starting = "brann", -- default for new profiles
	Playable = { "brann", "mox" }, -- hero picker order (prologue statues + hub Hero station)
	-- A second/third hero starts at this level in the hub with all 4 buttons (02 §1.2); its save is
	-- created on the first SwitchHero. The prologue is never replayed.
	SecondHeroStartLevel = 6,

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
		playable = true,
		fantasy = "My robot buddy and I build a tiny army.",
		difficulty = 1,
		ribbon = "Good first pick",
		startHealth = 200, -- 02 §4.3
		baseDamage = 10, -- a little below Brann: Gizmo and turrets carry the rest
		weaponType = "wrench",
		accentHex = "#2EE6D6", -- electric teal (06 §7.1)
		skills = {
			attack = "BoltWrench",
			skill1 = "TurretPop",
			skill2 = "MagnetMine",
			super = "MegaGizmo",
		},
		special = {
			id = "BuddyBot",
			name = "Buddy Bot",
			description = "Gizmo fights beside you and rebuilds after breaking.",
			summon = "gizmo", -- Config/Summons key; counts as 1 of the 4 summons (02 §2.1)
			rebuildSeconds = 5,
		},
		-- Same ▲ +40 first-drop lesson as Brann (Loot.Scripted.firstWeapon.baseByHero).
		starterGear = {
			Weapon = { b = 15, r = 1, il = 1, s = { { 1, 20 } } },
		},
	},

	ComingSoonText = "Coming soon!",
}

return Heroes
