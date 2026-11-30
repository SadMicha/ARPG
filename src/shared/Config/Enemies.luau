--!strict
-- Enemy archetypes (01 §11, §13; 04 §3.3; 05 §2). Prologue: Swarmer (Crystal Crab), Brute, Old
-- Crackshell. Alpha: all 7 archetypes in Glimmerwood skins on the 7 shared rigs (`rig`), Elite
-- modifiers, the mini-bosses Bristleback and Puffcap Mother and the boss Old Thornhorn.
-- Beta [v3]: the 7 Coralcrest Shores skins (Shellfolk) on the same rigs, mini-bosses Sir Pinchington
-- and Grand Puffer, the boss Queen Clatterclaw, and the 2 Prism Climb Crack Keepers (remixed bosses).
-- typeId goes over the network in snapshots (u8): never renumber. 1-19 and 30+ are enemies,
-- 20-29 are Config/Summons. Zero requires.
--
-- Attack fields: shape "circle" | "cone" | "line" | "projectile" | "explode" | "shield" | "spawn";
-- range = start the attack within this many studs; telegraph = red wind-up (>= 0.5 s for anything
-- over 10% of a hero's Health, bosses >= 1 s); damage scales with the zone level.
--
-- Level scaling: hp × (1 + HpPerLevel × (L − 1)), damage × (1 + DamagePerLevel × (L − 1)),
-- where L is the zone level. Bosses with fixedStats = true do not scale.

local Enemies = {
	HpPerLevel = 0.2,
	DamagePerLevel = 0.15,

	-- Party scaling (04 §7.3), applied by Logic/PartyScaling.
	PartyHpPerExtra = 0.7,
	BossPartyHpPerExtra = 0.8, -- mini-bosses and bosses
	PartyEnemiesPerExtra = 0.15, -- +15% enemies per extra player, still capped by Budgets.MaxActiveEnemies

	-- The 7 shared rigs (06 §3.2). EntityRenderer builds one pooled placeholder model per rig + skin.
	Rigs = { "Swarmer", "Brute", "Shooter", "Charger", "Bomber", "Support", "Spawner" },

	-- AIService tuning shared by every archetype.
	AI = {
		playerRadius = 1.5, -- hero body radius for enemy hit tests and stand-off distances
		noticeSeconds = 0.4, -- "!" moment before an enemy starts walking
		attackSeconds = 0.25, -- attack animation between telegraph resolve and recovery
		minTelegraph = 0.5, -- 01 §11: every attack > 10% Health has >= 0.5 s of red
		minBossTelegraph = 1.0, -- 01 §13: boss telegraphs >= 1 s
		leashMult = 1.5, -- an engaged enemy keeps chasing up to noticeRange × this
		addRingRadius = 10, -- studs from the boss where phase-2 adds appear
		standFraction = 0.6, -- enemies stop at this fraction of their attack reach
	},

	-- EntityService simulation.
	Sim = {
		spawnSeconds = 0.5, -- sim seconds in the Spawning state (rise-from-sand animation)
		hitFlashSeconds = 0.1, -- real seconds the HitFlash snapshot flag stays on (≈ 1 snapshot)
		arriveEpsilon = 0.15, -- studs: close enough to the steering target to stop
		separationStrength = 6, -- studs/s of push when two pack members fully overlap
	},

	TypeIdToKey = {
		[1] = "crab",
		[2] = "brute",
		[3] = "crackshell",
		[4] = "acornBeetle",
		[5] = "stumpGolem",
		[6] = "seedSpitter",
		[7] = "bristleBoar",
		[8] = "popPod",
		[9] = "lanternKeeper",
		[10] = "logNest",
		[11] = "bristleback",
		[12] = "puffcapMother",
		[13] = "thornhorn",
		-- Beta: Coralcrest Shores (30-39) and the Crack Keepers (40-41)
		[30] = "hermitCrab",
		[31] = "crabKnight",
		[32] = "coralPolyp",
		[33] = "shellTortoise",
		[34] = "pufferUrchin",
		[35] = "jellyLantern",
		[36] = "coralNest",
		[37] = "sirPinchington",
		[38] = "grandPuffer",
		[39] = "queenClatterclaw",
		[40] = "keeperThornhorn",
		[41] = "keeperClatterclaw",
	},

	crab = {
		key = "crab",
		typeId = 1,
		archetype = "Swarmer",
		rig = "Swarmer",
		name = "Crystal Crab",
		hp = 40,
		speed = 14,
		radius = 1.2,
		noticeRange = 30,
		attack = {
			shape = "circle", -- small bite in front of it
			range = 2.5, -- starts the bite when the target is this close
			radius = 2,
			telegraph = 0.5, -- small red flash under the bite (chip damage, 01 §11)
			damage = 6,
			recover = 0.6,
			cooldown = 1.2,
		},
		xp = 10,
		drop = "normal", -- Config/Loot.Sources key
		separation = 2.2, -- steering keeps pack members apart
	},

	brute = {
		key = "brute",
		typeId = 2,
		archetype = "Brute",
		rig = "Brute",
		name = "Bristle Boar",
		hp = 260,
		speed = 8,
		radius = 2.5,
		noticeRange = 30,
		attack = {
			shape = "circle", -- overhead smash: red circle grows under the target
			range = 6,
			radius = 5,
			telegraph = 0.9,
			damage = 60,
			recover = 1.2, -- hit its back during recovery
			cooldown = 2.5,
		},
		xp = 40,
		drop = "normal",
		separation = 4,
	},

	-- Elite = archetype + exactly 1 visible modifier (max 1 at launch), purple crown nameplate,
	-- 3-4× Health (01 §11). Mini-bosses use the same modifier list.
	Elite = {
		hpMult = 3.5,
		xpMult = 3,
		orbs = 3,
		drop = "elite",
		knockbackMult = 0.5,
		ModifiersPerElite = 1,
		-- variant index in snapshots = position in this list (APPEND ONLY)
		Modifiers = {
			{
				id = "Big",
				name = "Big",
				description = "This enemy is extra big and tough.",
				scale = 1.3,
				hpMult = 1.0,
			},
			{
				id = "Fast",
				name = "Fast",
				description = "This enemy moves and attacks faster.",
				scale = 1.0,
				hpMult = 1.0,
				speedMult = 1.4,
				attackCooldownMult = 0.75,
			},
			{
				id = "FastSpawns",
				name = "Fast spawns",
				description = "This nest makes critters twice as fast.",
				scale = 1.1,
				hpMult = 1.0,
				spawnIntervalMult = 0.5,
				archetypes = { "Spawner" }, -- only rolled for these
			},
			-- [v3] Mini-boss-only modifiers (Coralcrest): never rolled for a normal Elite.
			{
				id = "Shielded",
				name = "Shielded",
				description = "This enemy hides behind a shell shield.",
				scale = 1.1,
				hpMult = 1.0,
				shieldOfMaxHp = 0.2, -- EntityService.addShield, renewed every shieldEverySeconds
				shieldEverySeconds = 12,
				archetypes = { "Brute" },
				miniBossOnly = true,
			},
			{
				id = "Splits",
				name = "Splits",
				description = "This enemy splits into small ones when beaten.",
				scale = 1.2,
				hpMult = 1.0,
				splitInto = { enemy = "pufferUrchin", count = 3 },
				archetypes = { "Bomber" },
				miniBossOnly = true,
			},
		},
		-- Modifiers a normal Elite may roll (index into Modifiers); mini-bosses name theirs.
		RandomPool = { 1, 2 },
	},

	crackshell = {
		key = "crackshell",
		typeId = 3,
		archetype = "Boss",
		rig = "Boss",
		name = "Old Crackshell",
		boss = true,
		fixedStats = true,
		level = 5,
		hp = 6000, -- tuned for 90-120 s with Attack + 2 Skills + Dodge (05 §2)
		speed = 9,
		radius = 5,
		noticeRange = 70,
		attackGap = 1.5, -- seconds between attacks
		attacks = {
			ClawSweep = {
				shape = "cone",
				range = 14,
				halfAngleDeg = 50,
				telegraph = 1.2,
				damage = 70,
				recover = 0.8,
			},
			ShellDrop = {
				shape = "circle",
				radius = 7,
				follow = 1.0, -- the red circle follows the target for 1 s ...
				lock = 0.6, -- ... then locks in place before the hit
				damage = 90,
				recover = 2.5, -- the "tired" opening after the drop (01 §13)
			},
		},
		phases = { 1.0, 0.5 }, -- 2 phases split at 50% (tutorial exception, 01 §13)
		Phase2 = {
			roar = 2, -- invulnerable roar
			orbs = 4,
			speedMult = 1.35,
			attackGapMult = 0.7,
			adds = { enemy = "crab", count = 4 },
		},
		Assist = {
			deathsBeforeAssist = 2,
			damageTakenMult = 1.25, -- invisible prologue-only help
		},
		xp = 400,
		drop = "boss",
		weakSpotHex = "#E04CFF",
	},

	-- Glimmerwood: Bramblekin (04 §3.3) ------------------------------------------------------

	acornBeetle = {
		key = "acornBeetle",
		typeId = 4,
		archetype = "Swarmer",
		rig = "Swarmer",
		biome = "Glimmerwood",
		name = "Acorn Beetle",
		hp = 45,
		speed = 15,
		radius = 1.2,
		noticeRange = 30,
		attack = {
			shape = "circle",
			range = 2.5,
			radius = 2,
			telegraph = 0.5,
			damage = 7,
			recover = 0.6,
			cooldown = 1.2,
		},
		xp = 12,
		drop = "normal",
		separation = 2.2,
		skin = { body = "#2E3B3A", accent = "#E8B84A" },
		dailyKey = "swarmerKill",
	},

	stumpGolem = {
		key = "stumpGolem",
		typeId = 5,
		archetype = "Brute",
		rig = "Brute",
		biome = "Glimmerwood",
		name = "Stump Golem",
		hp = 300,
		speed = 7.5,
		radius = 2.6,
		noticeRange = 30,
		attack = {
			shape = "circle",
			range = 6,
			radius = 5,
			telegraph = 0.9,
			damage = 60,
			recover = 1.2,
			cooldown = 2.6,
		},
		xp = 45,
		drop = "normal",
		separation = 4,
		skin = { body = "#2E3B3A", accent = "#7DB88A" },
	},

	seedSpitter = {
		key = "seedSpitter",
		typeId = 6,
		archetype = "Shooter",
		rig = "Shooter",
		biome = "Glimmerwood",
		name = "Seed Spitter",
		hp = 90,
		speed = 6,
		radius = 1.5,
		noticeRange = 32,
		keepAway = { 10, 14 }, -- studs it tries to stay from its target
		attack = {
			shape = "projectile",
			range = 26,
			width = 1.2, -- red aim line half width
			telegraph = 0.6, -- red aim line, then a slow glowing bolt
			projectileSpeed = 18,
			damage = 30,
			recover = 0.8,
			cooldown = 2.4,
		},
		xp = 20,
		drop = "normal",
		separation = 3,
		skin = { body = "#2E3B3A", accent = "#E04CFF" },
	},

	bristleBoar = {
		key = "bristleBoar",
		typeId = 7,
		archetype = "Charger",
		rig = "Charger",
		biome = "Glimmerwood",
		name = "Bristle Boar",
		hp = 160,
		speed = 10,
		radius = 2,
		noticeRange = 32,
		attack = {
			shape = "line", -- red lane, then a straight rush
			range = 18,
			length = 18,
			width = 3,
			telegraph = 0.8,
			rushSpeed = 40,
			damage = 45,
			missStun = 1.5, -- stunned after a miss (01 §11)
			recover = 0.6,
			cooldown = 3,
		},
		xp = 30,
		drop = "normal",
		separation = 3.5,
		skin = { body = "#2E3B3A", accent = "#E8B84A" },
	},

	popPod = {
		key = "popPod",
		typeId = 8,
		archetype = "Bomber",
		rig = "Bomber",
		biome = "Glimmerwood",
		name = "Pop-pod Beetle",
		hp = 50,
		speed = 13,
		radius = 1.4,
		noticeRange = 30,
		attack = {
			shape = "explode", -- body blinks red + red circle, then it pops (and dies)
			range = 3,
			radius = 5,
			telegraph = 1.0,
			damage = 50,
			recover = 0,
			cooldown = 0,
		},
		popsOnDeath = true, -- killed early: the same telegraphed pop where it died
		xp = 15,
		drop = "normal",
		separation = 2.5,
		skin = { body = "#2E3B3A", accent = "#E04CFF" },
	},

	lanternKeeper = {
		key = "lanternKeeper",
		typeId = 9,
		archetype = "Support",
		rig = "Support",
		biome = "Glimmerwood",
		name = "Lantern Keeper",
		hp = 70, -- low Health: kill it first
		speed = 9,
		radius = 1.4,
		noticeRange = 30,
		keepAway = { 12, 16 },
		attack = {
			shape = "shield", -- gold link beam (StateEvent LinkBeam) to the ally with the most Health
			range = 20,
			shieldOfMaxHp = 0.3, -- shield = 30% of the ally's max Health
			damage = 0,
			telegraph = 0,
			recover = 1,
			cooldown = 6,
		},
		xp = 25,
		drop = "normal",
		separation = 3,
		skin = { body = "#2E3B3A", accent = "#E8B84A" },
	},

	logNest = {
		key = "logNest",
		typeId = 10,
		archetype = "Spawner",
		rig = "Spawner",
		biome = "Glimmerwood",
		name = "Hollow Log Nest",
		hp = 400,
		speed = 0,
		radius = 3,
		noticeRange = 34,
		attack = {
			shape = "spawn", -- pulses, then one critter pops out
			enemy = "acornBeetle",
			interval = 4,
			maxAlive = 6,
			telegraph = 0.6, -- the pulse (no damage)
			damage = 0,
			recover = 0,
			cooldown = 4,
		},
		xp = 60,
		drop = "normal",
		separation = 0,
		skin = { body = "#2E3B3A", accent = "#7DB88A" },
	},

	-- Mini-bosses (04 §3.2): a biome enemy scaled up, a name, 1 modifier, 3 attacks, 45-60 s fights
	-- in the biome arena. Name card subtitles live in Config/Lumi.BossCards.

	bristleback = {
		key = "bristleback",
		typeId = 11,
		archetype = "Charger",
		rig = "Charger",
		biome = "Glimmerwood",
		name = "Bristleback",
		miniBoss = true,
		modifier = 1, -- Big
		hp = 5000,
		speed = 11,
		radius = 3.5,
		noticeRange = 70,
		attackGap = 1.4,
		attacks = {
			Rush = {
				shape = "line",
				length = 30,
				width = 4,
				telegraph = 1.2,
				rushSpeed = 45,
				damage = 70,
				missStun = 2.5,
				recover = 0.5,
			},
			TuskSweep = { shape = "cone", range = 10, halfAngleDeg = 60, telegraph = 1.0, damage = 55, recover = 0.8 },
			Stomp = { shape = "circle", radius = 8, telegraph = 1.2, damage = 60, recover = 1.0 },
		},
		phases = { 1.0 },
		xp = 500,
		drop = "miniboss",
		weakSpotHex = "#E04CFF",
		lantern = true, -- story boss: Lumi's Lantern can help (Config/Lantern)
	},

	puffcapMother = {
		key = "puffcapMother",
		typeId = 12,
		archetype = "Spawner",
		rig = "Spawner",
		biome = "Glimmerwood",
		name = "Puffcap Mother",
		miniBoss = true,
		modifier = 3, -- Fast spawns
		hp = 6000,
		speed = 0,
		radius = 4,
		noticeRange = 70,
		attackGap = 1.6,
		attacks = {
			SporeBurst = { shape = "circle", radius = 9, centered = true, telegraph = 1.2, damage = 60, recover = 1.0 },
			SporeRain = { shape = "circle", radius = 5, count = 3, telegraph = 1.4, damage = 55, recover = 0.8 },
			Sprouts = { shape = "spawn", enemy = "popPod", count = 3, telegraph = 1.0, damage = 0, recover = 0.6 },
		},
		spawn = { enemy = "acornBeetle", interval = 4, maxAlive = 6 }, -- × modifier spawnIntervalMult
		phases = { 1.0 },
		xp = 600,
		drop = "miniboss",
		weakSpotHex = "#E04CFF",
		lantern = true,
	},

	-- Old Thornhorn (04 §4): "Dodge its charge so it crashes into a crystal rock and gets dizzy."
	-- 3 phases at 66% / 33%; each transition: 2 s invulnerable roar, orbs, exactly one new attack.
	thornhorn = {
		key = "thornhorn",
		typeId = 13,
		archetype = "Boss",
		rig = "Boss",
		biome = "Glimmerwood",
		name = "Old Thornhorn",
		boss = true,
		hp = 16000, -- scales with the zone level and party size (fixedStats = false)
		speed = 9,
		radius = 5,
		noticeRange = 70,
		attackGap = 1.6,
		attacks = {
			AntlerSweep = { shape = "cone", range = 14, halfAngleDeg = 55, telegraph = 1.2, damage = 70, recover = 0.8 },
			-- The gimmick: a missed charge that ends in a CrystalRock leaves him dizzy (StateEvent Dizzy).
			Charge = {
				shape = "line",
				length = 60,
				width = 5,
				telegraph = 1.5,
				rushSpeed = 50,
				damage = 90,
				recover = 0.6,
				dizzySeconds = 3, -- the opening (01 §13: stuck/tired 2-3 s)
				rockRadius = 4, -- studs from a rock centre that count as a crash
			},
			RootStomp = { shape = "circle", radius = 8, count = 3, telegraph = 1.5, damage = 80, recover = 1.0 },
			ThornVolley = {
				shape = "projectile",
				count = 5,
				spreadDeg = 60,
				projectileSpeed = 20,
				width = 1.2,
				telegraph = 1.2,
				damage = 40,
				recover = 1.0,
			},
		},
		-- Attacks unlocked per phase: each phase adds exactly one.
		phaseAttacks = { { "AntlerSweep", "Charge" }, { "RootStomp" }, { "ThornVolley" } },
		phases = { 1.0, 0.66, 0.33 },
		Phase = { roar = 2, orbs = 4, adds = { enemy = "acornBeetle", count = 4 } },
		xp = 1500,
		drop = "boss",
		weakSpotHex = "#E04CFF",
		firstKillLegendary = true, -- guaranteed first Legendary (03 §4.2, Logic/BadLuck)
		lantern = true,
	},

	-- Coralcrest Shores: Shellfolk (04 §3.3) [v3] -----------------------------------------------
	-- Same rigs and body plans as Glimmerwood; dark desaturated bodies, coral/sand accents, magenta
	-- weak spots (06 §2.3). Zone levels 15-25 do the scaling.

	hermitCrab = {
		key = "hermitCrab",
		typeId = 30,
		archetype = "Swarmer",
		rig = "Swarmer",
		biome = "Coralcrest",
		name = "Hermit Crab",
		hp = 50,
		speed = 15,
		radius = 1.2,
		noticeRange = 30,
		attack = {
			shape = "circle",
			range = 2.5,
			radius = 2,
			telegraph = 0.5,
			damage = 8,
			recover = 0.6,
			cooldown = 1.2,
		},
		xp = 13,
		drop = "normal",
		separation = 2.2,
		skin = { body = "#3D3A5C", accent = "#F28AA0" },
		dailyKey = "swarmerKill",
	},

	crabKnight = {
		key = "crabKnight",
		typeId = 31,
		archetype = "Brute",
		rig = "Brute",
		biome = "Coralcrest",
		name = "Crab Knight",
		hp = 320,
		speed = 7.5,
		radius = 2.6,
		noticeRange = 30,
		attack = {
			shape = "circle",
			range = 6,
			radius = 5,
			telegraph = 0.9,
			damage = 62,
			recover = 1.2,
			cooldown = 2.6,
		},
		xp = 48,
		drop = "normal",
		separation = 4,
		skin = { body = "#3D3A5C", accent = "#F6DDA5" },
	},

	coralPolyp = {
		key = "coralPolyp",
		typeId = 32,
		archetype = "Shooter",
		rig = "Shooter",
		biome = "Coralcrest",
		name = "Coral Cannon",
		hp = 95,
		speed = 6,
		radius = 1.5,
		noticeRange = 32,
		keepAway = { 10, 14 },
		attack = {
			shape = "projectile",
			range = 26,
			width = 1.2,
			telegraph = 0.6,
			projectileSpeed = 18,
			damage = 32,
			recover = 0.8,
			cooldown = 2.4,
		},
		xp = 22,
		drop = "normal",
		separation = 3,
		skin = { body = "#3D3A5C", accent = "#E04CFF" },
	},

	shellTortoise = {
		key = "shellTortoise",
		typeId = 33,
		archetype = "Charger",
		rig = "Charger",
		biome = "Coralcrest",
		name = "Sand-shell Tortoise",
		hp = 190,
		speed = 9,
		radius = 2.1,
		noticeRange = 32,
		attack = {
			shape = "line",
			range = 18,
			length = 18,
			width = 3,
			telegraph = 0.8,
			rushSpeed = 38,
			damage = 48,
			missStun = 1.5,
			recover = 0.6,
			cooldown = 3,
		},
		xp = 32,
		drop = "normal",
		separation = 3.5,
		skin = { body = "#3D3A5C", accent = "#F6DDA5" },
	},

	pufferUrchin = {
		key = "pufferUrchin",
		typeId = 34,
		archetype = "Bomber",
		rig = "Bomber",
		biome = "Coralcrest",
		name = "Puffer Urchin",
		hp = 55,
		speed = 13,
		radius = 1.4,
		noticeRange = 30,
		attack = {
			shape = "explode",
			range = 3,
			radius = 5,
			telegraph = 1.0,
			damage = 52,
			recover = 0,
			cooldown = 0,
		},
		popsOnDeath = true,
		xp = 16,
		drop = "normal",
		separation = 2.5,
		skin = { body = "#3D3A5C", accent = "#E04CFF" },
	},

	jellyLantern = {
		key = "jellyLantern",
		typeId = 35,
		archetype = "Support",
		rig = "Support",
		biome = "Coralcrest",
		name = "Jelly Lantern",
		hp = 75,
		speed = 9,
		radius = 1.4,
		noticeRange = 30,
		keepAway = { 12, 16 },
		attack = {
			shape = "shield",
			range = 20,
			shieldOfMaxHp = 0.3,
			damage = 0,
			telegraph = 0,
			recover = 1,
			cooldown = 6,
		},
		xp = 26,
		drop = "normal",
		separation = 3,
		skin = { body = "#3D3A5C", accent = "#F6DDA5" },
	},

	coralNest = {
		key = "coralNest",
		typeId = 36,
		archetype = "Spawner",
		rig = "Spawner",
		biome = "Coralcrest",
		name = "Coral Nest",
		hp = 420,
		speed = 0,
		radius = 3,
		noticeRange = 34,
		attack = {
			shape = "spawn",
			enemy = "hermitCrab",
			interval = 4,
			maxAlive = 6,
			telegraph = 0.6,
			damage = 0,
			recover = 0,
			cooldown = 4,
		},
		xp = 62,
		drop = "normal",
		separation = 0,
		skin = { body = "#3D3A5C", accent = "#F28AA0" },
	},

	-- Coralcrest mini-bosses (04 §3.2): ×2 scale, a name, 1 modifier, 3 attacks, 45-60 s.

	sirPinchington = {
		key = "sirPinchington",
		typeId = 37,
		archetype = "Brute",
		rig = "Brute",
		biome = "Coralcrest",
		name = "Sir Pinchington",
		miniBoss = true,
		modifier = 4, -- Shielded
		hp = 6500,
		speed = 8,
		radius = 3.5,
		noticeRange = 70,
		attackGap = 1.4,
		attacks = {
			ClawSlam = { shape = "circle", radius = 8, telegraph = 1.2, damage = 70, recover = 1.0 },
			PincerSweep = { shape = "cone", range = 11, halfAngleDeg = 60, telegraph = 1.0, damage = 60, recover = 0.8 },
			ShellBash = {
				shape = "line",
				length = 22,
				width = 4,
				telegraph = 1.2,
				rushSpeed = 36,
				damage = 65,
				missStun = 2.0,
				recover = 0.5,
			},
		},
		phases = { 1.0 },
		xp = 700,
		drop = "miniboss",
		weakSpotHex = "#E04CFF",
		lantern = true, -- story boss: Lumi's Lantern can help (Config/Lantern)
	},

	grandPuffer = {
		key = "grandPuffer",
		typeId = 38,
		archetype = "Bomber",
		rig = "Bomber",
		biome = "Coralcrest",
		name = "Grand Puffer",
		miniBoss = true,
		modifier = 5, -- Splits (3 Puffer Urchins when beaten)
		hp = 6200,
		speed = 9,
		radius = 4,
		noticeRange = 70,
		attackGap = 1.5,
		attacks = {
			PuffSlam = { shape = "circle", radius = 9, centered = true, telegraph = 1.3, damage = 65, recover = 1.0 },
			SpikeRing = {
				shape = "projectile",
				count = 6,
				spreadDeg = 360,
				projectileSpeed = 18,
				width = 1.2,
				telegraph = 1.2,
				damage = 40,
				recover = 0.8,
			},
			Roll = {
				shape = "line",
				length = 30,
				width = 4,
				telegraph = 1.2,
				rushSpeed = 40,
				damage = 70,
				missStun = 2.0,
				recover = 0.5,
			},
		},
		phases = { 1.0 },
		xp = 800,
		drop = "miniboss",
		weakSpotHex = "#E04CFF",
		lantern = true,
	},

	-- Queen Clatterclaw (04 §4): "When the tide rises, stand on the sandbars." Tide timings and the
	-- sandbar spots live in Config/Coralcrest.Tide / Arena.sandbars. Beating her ends the launch
	-- story: the ending scene (Coralcrest.Ending) and Prism Climb (Progression.StoryUnlocks.climb).
	queenClatterclaw = {
		key = "queenClatterclaw",
		typeId = 39,
		archetype = "Boss",
		rig = "Boss",
		biome = "Coralcrest",
		name = "Queen Clatterclaw",
		boss = true,
		hp = 22000,
		speed = 8,
		radius = 5.5,
		noticeRange = 70,
		attackGap = 1.6,
		attacks = {
			ClawSlam = { shape = "cone", range = 15, halfAngleDeg = 55, telegraph = 1.2, damage = 75, recover = 0.8 },
			-- The gimmick: the whole arena floods except the sandbar outlines (shape + color cue).
			-- damage is per tick while standing in the water (Coralcrest.Tide.tickSeconds).
			TideRise = { shape = "tide", telegraph = 2.0, damage = 30, recover = 1.0 },
			BubbleBarrage = {
				shape = "projectile",
				count = 5,
				spreadDeg = 70,
				projectileSpeed = 20,
				width = 1.2,
				telegraph = 1.2,
				damage = 40,
				recover = 1.0,
			},
			ShellSpin = { shape = "circle", radius = 10, centered = true, telegraph = 1.3, damage = 80, recover = 1.2 },
		},
		phaseAttacks = { { "ClawSlam", "TideRise" }, { "BubbleBarrage" }, { "ShellSpin" } },
		phases = { 1.0, 0.66, 0.33 },
		Phase = { roar = 2, orbs = 4, adds = { enemy = "hermitCrab", count = 4 } },
		xp = 2500,
		drop = "boss",
		weakSpotHex = "#E04CFF",
		storyEnd = true, -- ending scene + Prism Climb unlock
		lantern = true,
	},
}

-- Prism Climb Crack Keepers (04 §8.2): a launch boss remixed with +1 attack and a violet crack
-- tint, faster after Climb.KeeperEnrageSeconds. Built from the boss records so a boss tweak carries
-- over; the copy is deep so tuning a keeper never changes the story boss.
local function deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

local CRACK_BURST = { shape = "circle", radius = 6, count = 4, telegraph = 1.3, damage = 70, recover = 1.0 }

local function keeper(base: any, key: string, typeId: number, name: string): any
	local k = deepCopy(base)
	k.key, k.typeId, k.name = key, typeId, name
	k.keeper = true
	k.lantern = nil -- never in Prism Climb (GDD 3.1)
	k.storyEnd = nil
	k.firstKillLegendary = nil
	k.biome = "Climb"
	k.drop = "keeper"
	k.tintHex = "#5B3FA8" -- Prism Heart violet: "cracked"
	k.attacks.CrackBurst = deepCopy(CRACK_BURST)
	-- +1 attack in the first phase keeps "each phase adds exactly one" true.
	table.insert(k.phaseAttacks[1], "CrackBurst")
	k.enrage = { speedMult = 1.3, attackGapMult = 0.75 } -- after Config/Climb.KeeperEnrageSeconds
	return k
end

-- Added after the literal (they copy two bosses above), hence the `any` cast: read them like every
-- other key, through Enemies.TypeIdToKey / (Enemies :: any)[key].
local all = Enemies :: any
all.keeperThornhorn = keeper(Enemies.thornhorn, "keeperThornhorn", 40, "Cracked Thornhorn")
all.keeperClatterclaw = keeper(Enemies.queenClatterclaw, "keeperClatterclaw", 41, "Cracked Clatterclaw")

return Enemies
