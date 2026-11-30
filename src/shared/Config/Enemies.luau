--!strict
-- Enemy archetypes for the MVP (01 §11, §13; 05 §2): Swarmer (Crystal Crab), Brute (Bristle
-- Boar), the Elite rule, and the prologue boss Old Crackshell. typeId goes over the network in
-- snapshots (u8): never renumber. Zero requires.
--
-- Level scaling: hp × (1 + HpPerLevel × (L − 1)), damage × (1 + DamagePerLevel × (L − 1)),
-- where L is the zone level. Bosses with fixedStats = true do not scale.

local Enemies = {
	HpPerLevel = 0.2,
	DamagePerLevel = 0.15,

	-- Party scaling (04 §7.3). Unused solo, kept so the formula has one home.
	PartyHpPerExtra = 0.7,
	BossPartyHpPerExtra = 0.8,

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

	TypeIdToKey = { [1] = "crab", [2] = "brute", [3] = "crackshell" },

	crab = {
		key = "crab",
		typeId = 1,
		archetype = "Swarmer",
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

	-- Elite = archetype + 1 visible modifier, purple crown nameplate, 3-4× Health (01 §11).
	Elite = {
		hpMult = 3.5,
		xpMult = 3,
		orbs = 3,
		drop = "elite",
		knockbackMult = 0.5,
		-- variant index in snapshots = position in this list
		Modifiers = {
			{
				id = "Big",
				name = "Big",
				description = "This enemy is extra big and tough.",
				scale = 1.3,
				hpMult = 1.0,
			},
		},
	},

	crackshell = {
		key = "crackshell",
		typeId = 3,
		archetype = "Boss",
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
}

return Enemies
