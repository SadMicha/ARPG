--!strict
-- Glimmerwood, island 1 (04 §3): 3 zones, 5 hand-made room layouts with mirroring + pack shuffle,
-- 3 bonus room kinds, one boss arena re-dressed for the mini-bosses, and the golden trail.
-- Logic/RoomPlan turns this data plus a seed into a Types.ZoneRunPlan; GlimmerwoodBuilder builds it.
-- Zero requires, plain numbers.
--
-- Coordinates in Layouts/Bonus/Arena are LOCAL to the room centre (0, 0). Every room is entered on
-- its +Z edge and left on its -Z edge, so a run advances toward -Z. Mirroring flips X only.
-- Props are { kind, x, z, sizeX, sizeZ, height }: low-poly blockers built from Parts (kind = "tree" |
-- "mushroom" | "rock" | "log" | "pond" | "stump"); they never sit on a trail, a pack spot, an entrance or an
-- exit (tests/specs/AlphaConfig checks this).

type Prop = { kind: string, x: number, z: number, sizeX: number, sizeZ: number, height: number }
type Layout = {
	id: string,
	size: { number },
	entrance: { number },
	exit: { number },
	trail: { { number } },
	packSpots: { { number } },
	props: { Prop },
}

local Layouts: { Layout } = {
	{
		id = "lanternGlade",
		size = { 60, 60 },
		entrance = { 0, 28 },
		exit = { 0, -30 },
		trail = { { 0, 28 }, { 0, -30 } },
		packSpots = { { -16, 10 }, { 16, 10 }, { -14, -12 }, { 14, -12 }, { 0, 2 } },
		props = {
			{ kind = "tree", x = -24, z = 20, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "tree", x = 24, z = -20, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "mushroom", x = -22, z = -22, sizeX = 3, sizeZ = 3, height = 4 },
			{ kind = "mushroom", x = 22, z = 22, sizeX = 3, sizeZ = 3, height = 4 },
			{ kind = "rock", x = 9, z = 20, sizeX = 4, sizeZ = 3, height = 3 },
		},
	},
	{
		id = "rootBend",
		size = { 64, 56 },
		entrance = { -20, 26 },
		exit = { 20, -28 },
		trail = { { -20, 26 }, { -20, 4 }, { 20, -4 }, { 20, -28 } },
		packSpots = { { -6, 14 }, { 14, 16 }, { -18, -12 }, { 4, -14 }, { 22, 8 } },
		props = {
			{ kind = "tree", x = -28, z = -22, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "tree", x = 28, z = 22, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "log", x = -4, z = -22, sizeX = 14, sizeZ = 3, height = 3 },
			{ kind = "mushroom", x = 0, z = 22, sizeX = 3, sizeZ = 3, height = 4 },
		},
	},
	{
		id = "mossRing",
		size = { 66, 66 },
		entrance = { 0, 31 },
		exit = { 0, -33 },
		trail = { { 0, 31 }, { -18, 14 }, { -18, -14 }, { 0, -33 } },
		packSpots = { { 16, 14 }, { 18, -10 }, { -26, 0 }, { 8, -22 }, { -6, 24 } },
		props = {
			{ kind = "pond", x = 0, z = 0, sizeX = 16, sizeZ = 16, height = 0.4 },
			{ kind = "tree", x = 26, z = 26, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "tree", x = -27, z = -27, sizeX = 4, sizeZ = 4, height = 10 },
			{ kind = "mushroom", x = 26, z = -26, sizeX = 3, sizeZ = 3, height = 4 },
		},
	},
	{
		id = "logCorridor",
		size = { 48, 70 },
		entrance = { 0, 33 },
		exit = { 0, -35 },
		trail = { { 0, 33 }, { 8, 10 }, { -8, -10 }, { 0, -35 } },
		packSpots = { { -12, 20 }, { 12, 22 }, { 14, -2 }, { -14, 2 }, { 0, -22 } },
		props = {
			{ kind = "log", x = -21, z = 0, sizeX = 3, sizeZ = 40, height = 3 },
			{ kind = "log", x = 21, z = 0, sizeX = 3, sizeZ = 40, height = 3 },
			{ kind = "mushroom", x = -18, z = -28, sizeX = 3, sizeZ = 3, height = 4 },
			{ kind = "mushroom", x = 18, z = 28, sizeX = 3, sizeZ = 3, height = 4 },
		},
	},
	{
		id = "stumpField",
		size = { 70, 60 },
		entrance = { 24, 28 },
		exit = { -24, -30 },
		trail = { { 24, 28 }, { 24, 6 }, { -24, -6 }, { -24, -30 } },
		packSpots = { { -10, 16 }, { 8, -14 }, { -27, 10 }, { 27, -14 }, { 0, 2 } },
		props = {
			{ kind = "stump", x = 12, z = 18, sizeX = 4, sizeZ = 4, height = 3 },
			{ kind = "stump", x = -8, z = -20, sizeX = 4, sizeZ = 4, height = 3 },
			{ kind = "rock", x = 30, z = -25, sizeX = 5, sizeZ = 4, height = 3 },
			{ kind = "tree", x = -30, z = 24, sizeX = 4, sizeZ = 4, height = 10 },
		},
	},
}

local Glimmerwood = {
	Biome = {
		id = "Glimmerwood",
		name = "Glimmerwood",
		minLevel = 6,
		levelCap = 16, -- zone level never goes above this (04 §3.4)
		music = "Glimmerwood", -- Config/Audio.Tracks key
		lighting = "Glimmerwood", -- Config/Lighting.Presets key
		palette = "Glimmerwood", -- Config/Palette key
	},

	-- Zones in unlock order (04 §3.2). Beating a zone's last fight unlocks `next`.
	ZoneOrder = { "gw1", "gw2", "gw3" },
	Zones = {
		gw1 = {
			id = "gw1",
			label = "1-1",
			name = "Lanternroot Path",
			baseLevel = 6,
			recommendedPower = 250,
			boss = "bristleback", -- Config/Enemies key (mini-boss)
			next = "gw2",
			-- Fight-room packs: shuffled per room, one per pack spot (Logic/RoomPlan). `extra` adds a
			-- second enemy type at the same spot. Any 5 of them total 15-25 enemies (04 §3.5).
			packs = {
				{ enemy = "acornBeetle", count = 5 },
				{ enemy = "acornBeetle", count = 4 },
				{ enemy = "seedSpitter", count = 2, extra = { enemy = "acornBeetle", count = 2 } },
				{ enemy = "bristleBoar", count = 3 },
				{ enemy = "stumpGolem", count = 1, extra = { enemy = "acornBeetle", count = 2 } },
				{ enemy = "acornBeetle", count = 3, extra = { enemy = "seedSpitter", count = 1 } },
				{ enemy = "seedSpitter", count = 3 },
			},
			elites = { "stumpGolem", "bristleBoar" },
		},
		gw2 = {
			id = "gw2",
			label = "1-2",
			name = "Mosslight Hollow",
			baseLevel = 10,
			recommendedPower = 400,
			boss = "puffcapMother",
			next = "gw3",
			packs = {
				{ enemy = "acornBeetle", count = 5 },
				{ enemy = "popPod", count = 3 },
				{ enemy = "stumpGolem", count = 2, extra = { enemy = "lanternKeeper", count = 1 } },
				{ enemy = "bristleBoar", count = 3 },
				{ enemy = "seedSpitter", count = 3 },
				{ enemy = "popPod", count = 3, extra = { enemy = "acornBeetle", count = 2 } },
				{ enemy = "acornBeetle", count = 4 },
			},
			elites = { "stumpGolem", "bristleBoar", "popPod" },
		},
		gw3 = {
			id = "gw3",
			label = "1-3",
			name = "Thornhorn Glade",
			baseLevel = 14,
			recommendedPower = 550,
			boss = "thornhorn",
			next = nil, -- Coralcrest Shores (Beta)
			packs = {
				{ enemy = "acornBeetle", count = 5 },
				{ enemy = "logNest", count = 1, extra = { enemy = "acornBeetle", count = 3 } },
				{ enemy = "stumpGolem", count = 2, extra = { enemy = "lanternKeeper", count = 1 } },
				{ enemy = "popPod", count = 3 },
				{ enemy = "bristleBoar", count = 3 },
				{ enemy = "seedSpitter", count = 3, extra = { enemy = "acornBeetle", count = 2 } },
				{ enemy = "acornBeetle", count = 4 },
			},
			elites = { "stumpGolem", "bristleBoar", "logNest" },
		},
	},

	-- Run structure (04 §3.5): Fight -> Fight -> [Bonus 50%] -> Elite -> Mini-boss/Boss arena.
	-- The Healing Fountain stands at the first room's entrance and at the arena door.
	Run = {
		sequence = { "fight", "fight", "bonus", "elite", "arena" },
		bonusChance = 0.5,
		mirrorChance = 0.5,
		wavesPerFightRoom = { 2, 3 },
		fightRoomEnemies = { 15, 25 }, -- solo total per fight room (checked by tests, 04 §3.5)
		eliteCount = { 1, 2 }, -- Elites in the Elite room, plus one normal pack
		eliteRoomPacks = 1,
		corridorLength = 16, -- studs between one room's exit and the next room's +Z edge
		corridorWidth = 12,
		doorWidth = 12,
		trailSpacing = 4, -- studs between golden trail dots
		roomIds = { "r1", "r2", "r3", "r4", "r5" }, -- RoomPlan ids in run order
		-- Live room id (getPlayerRoom, RoomBounds RoomId, EnemyRecord.roomId) = string.format(fmt, slot,
		-- planId), e.g. "1:r3". The slot keeps parallel Dev-place runs apart; the Run place uses slot 1.
		liveRoomIdFormat = "%d:%s",
	},

	Layouts = Layouts,

	-- Bonus rooms: one is rolled per run with Run.bonusChance (04 §3.5).
	Bonus = {
		size = { 44, 44 },
		entrance = { 0, 20 },
		exit = { 0, -22 },
		trail = { { 0, 20 }, { 0, -22 } },
		Kinds = { "treasure", "crystalSmash", "lanternGuard" }, -- Protocol.BonusKind values
		treasure = {
			chest = { 0, 0 },
			drop = "chest", -- Config/Loot.Sources key
		},
		crystalSmash = {
			crystals = { { -12, 6 }, { 12, 6 }, { 0, -10 } },
			crystalHp = 300, -- × (1 + Enemies.HpPerLevel × (zone level − 1)), not party-scaled
			seconds = 20,
			goldPerCrystal = "medium", -- Config/Loot.Gold key
			goldAllBonus = "big", -- all 3 in time
		},
		lanternGuard = {
			circle = { 0, 0 },
			radius = 8,
			seconds = 20, -- time standing inside (pauses while nobody is in it)
			spawnPoints = { { -18, 0 }, { 18, 0 }, { 0, -18 } },
			waveEverySeconds = 5,
			wavePack = { enemy = "acornBeetle", count = 4 },
			drop = "chest",
		},
	},

	-- The biome's boss arena (fixed, never mirrored). Mini-bosses use it re-dressed (04 §3.2).
	Arena = {
		size = { 64, 64 }, -- 50-70 studs, flat, no pillars (01 §13)
		entrance = { 0, 30 }, -- also the respawn point; the door stays open
		fountain = { 0, 25 }, -- Healing Fountain at the door
		bossSpawn = { 0, -8 },
		-- Old Thornhorn only: low crystal rocks he can crash into (never hide telegraphs).
		crystalRocks = { { -20, -14 }, { 20, -14 }, { -22, 12 }, { 22, 12 } },
		lootFountain = { 0, -4 },
		portals = { hub = { -10, -26 }, next = { 10, -26 } },
		portalRadius = 4,
	},

	-- First clear of any zone: +1 guaranteed Rare and a bonus Gold pile (03 §5).
	FirstClear = { rarity = 3, gold = "big" },
}

return Glimmerwood
