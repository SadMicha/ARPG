--!strict
-- Heroes (02 §1, §7). Beta: all 3 launch heroes are playable (Brann, Mox, Vela).
-- Skill data lives in Config/Skills, Spark cards in Config/Sparks, summons in Config/Summons.
-- Pure data, zero requires: the tests load this file in a plain Luau VM.

local Heroes = {
	Order = { "brann", "vela", "mox" }, -- statue order, left to right

	Starting = "brann", -- default for new profiles
	Playable = { "brann", "mox", "vela" }, -- hero picker order (prologue statues + hub Hero station)
	-- A second/third hero starts at this level in the hub with all 4 buttons (02 §1.2); its save is
	-- created on the first SwitchHero. The prologue is never replayed.
	SecondHeroStartLevel = 6,
	-- A hero that starts above level 1 (the second/third hero, 02 §1.2) skipped the prologue drops, so
	-- they get a full Magic kit at their start level instead of the L1 Common weapon; without it a
	-- new Vela at L6 has ~280 Health against Brann's ~900 (playtest 2026-12-01).
	-- Each line: { stat id, share of that stat's scaled value }
	-- (scaled = Items.Stats[id].base × (1 + Items.StatPerItemLevel × level), like a drop).
	CatchUpKit = {
		rarity = 2, -- Magic: two lines, clearly better than the Common starter
		Weapon = { b = 0, s = { { 1, 1.0 }, { 3, 1.0 } } }, -- b = 0: the hero's catchUpWeapon base
		Helmet = { b = 5, s = { { 2, 1.0 }, { 1, 0.4 } } },
		Armor = { b = 7, s = { { 2, 1.0 }, { 4, 1.0 } } },
		Gloves = { b = 9, s = { { 1, 1.0 }, { 3, 1.0 } } },
		Boots = { b = 11, s = { { 2, 1.0 }, { 5, 1.0 } } },
		Charm = { b = 13, s = { { 1, 1.0 }, { 2, 0.6 } } },
	},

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
		catchUpWeapon = 2, -- CatchUpKit weapon base
	},

	-- Vela, the Starshot (02 §7.2): ranged, low Health, high damage, the projectile hero.
	vela = {
		id = "vela",
		name = "Vela",
		title = "The Starshot",
		playable = true,
		fantasy = "I never miss, and I'm never where you hit.",
		difficulty = 2, -- ★★ Medium: no "Good first pick" ribbon
		startHealth = 160, -- 02 §4.3
		baseDamage = 14, -- the highest: she lives by hitting from far away
		weaponType = "crossbow",
		accentHex = "#FFF0B3", -- pale star glints (06 §7.1)
		skills = {
			attack = "QuickShot",
			skill1 = "ArrowRain",
			skill2 = "HopBack",
			super = "Constellation",
		},
		special = {
			id = "StarCount",
			name = "Star Count",
			description = "Every fifth Attack shot is a big Star Bolt that goes through.",
			every = 5, -- 5-pip counter under her ring; the Faster Count Spark sets 4
			coefMult = 3, -- Star Bolt = 3 × Quick Shot damage
			pierce = true,
			width = 1.6, -- Star Bolt half width (a fat bolt is easy to read)
			projectileSpeed = 100,
			projectileKind = "StarBolt", -- Protocol.ProjectileKind key
		},
		-- Same ▲ +40 first-drop lesson (Loot.Scripted.firstWeapon.baseByHero.vela).
		starterGear = {
			Weapon = { b = 24, r = 1, il = 1, s = { { 1, 20 } } },
		},
		catchUpWeapon = 25, -- CatchUpKit weapon base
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
		catchUpWeapon = 16, -- CatchUpKit weapon base
	},

	ComingSoonText = "Coming soon!",
}

return Heroes
