--!strict
-- Coralcrest Shores, island 2 (04 §3) [v3]: 3 zones, 5 hand-made room layouts, the tide-pool hazard,
-- 3 bonus room kinds, the boss arena with sandbars (Queen Clatterclaw's tide) and the wordless launch
-- ending scene. SAME SHAPE as Config/Glimmerwood, so Logic/RoomPlan.plan(rng, Coralcrest, ...) works
-- unchanged and CoralcrestBuilder can follow GlimmerwoodBuilder. Zero requires, plain numbers.
--
-- Coordinates in Layouts/Bonus/Arena are LOCAL to the room centre (0, 0); rooms are entered on +Z and
-- left on -Z; mirroring flips X only. Props are blockers built from Parts (kind = "palm" | "shell" |
-- "rock" | "driftwood" | "coral"); they never sit on a trail, a pack spot, an entrance or an exit.
-- Pools are walkable tide pools { x, z, radius }: standing in one Slows heroes (TidePools). They never
-- cover a trail, a pack spot, a prop, the entrance or the exit (tests/specs/BetaConfig).

type Prop = { kind: string, x: number, z: number, sizeX: number, sizeZ: number, height: number }
type Layout = {
	id: string,
	size: { number },
	entrance: { number },
	exit: { number },
	trail: { { number } },
	packSpots: { { number } },
	props: { Prop },
	pools: { { number } },
}

local Layouts: { Layout } = {
	{
		id = "shellCove",
		size = { 60, 60 },
		entrance = { 0, 28 },
		exit = { 0, -30 },
		trail = { { 0, 28 }, { 0, -30 } },
		packSpots = { { -16, 10 }, { 16, 10 }, { -14, -12 }, { 14, -12 }, { 0, 2 } },
		props = {
			{ kind = "palm", x = -24, z = 20, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "palm", x = 24, z = -20, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "shell", x = -22, z = -22, sizeX = 3, sizeZ = 3, height = 3 },
			{ kind = "shell", x = 22, z = 22, sizeX = 3, sizeZ = 3, height = 3 },
			{ kind = "rock", x = 9, z = 20, sizeX = 4, sizeZ = 3, height = 3 },
		},
		pools = { { -14, 22, 4 }, { 14, -24, 4 } },
	},
	{
		id = "tidepoolBend",
		size = { 64, 56 },
		entrance = { -20, 26 },
		exit = { 20, -28 },
		trail = { { -20, 26 }, { -20, 4 }, { 20, -4 }, { 20, -28 } },
		packSpots = { { -6, 14 }, { 14, 16 }, { -18, -12 }, { 4, -14 }, { 22, 8 } },
		props = {
			{ kind = "palm", x = -28, z = -22, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "palm", x = 28, z = 22, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "driftwood", x = -4, z = -22, sizeX = 14, sizeZ = 3, height = 2.5 },
			{ kind = "shell", x = 0, z = 22, sizeX = 3, sizeZ = 3, height = 3 },
		},
		pools = { { 4, 6, 2.5 }, { -8, -12, 3 } },
	},
	{
		id = "reefRing",
		size = { 66, 66 },
		entrance = { 0, 31 },
		exit = { 0, -33 },
		trail = { { 0, 31 }, { -18, 14 }, { -18, -14 }, { 0, -33 } },
		packSpots = { { 16, 14 }, { 18, -10 }, { -26, 0 }, { 8, -22 }, { -6, 24 } },
		props = {
			{ kind = "palm", x = 26, z = 26, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "palm", x = -27, z = -27, sizeX = 4, sizeZ = 4, height = 12 },
			{ kind = "coral", x = 26, z = -26, sizeX = 3, sizeZ = 3, height = 4 },
		},
		pools = { { 0, 0, 8 } }, -- the big lagoon pool in the middle (the trail walks around it)
	},
	{
		id = "kelpCorridor",
		size = { 48, 70 },
		entrance = { 0, 33 },
		exit = { 0, -35 },
		trail = { { 0, 33 }, { 8, 10 }, { -8, -10 }, { 0, -35 } },
		packSpots = { { -12, 20 }, { 12, 22 }, { 14, -2 }, { -14, 2 }, { 0, -22 } },
		props = {
			{ kind = "driftwood", x = -21, z = 0, sizeX = 3, sizeZ = 40, height = 2.5 },
			{ kind = "driftwood", x = 21, z = 0, sizeX = 3, sizeZ = 40, height = 2.5 },
			{ kind = "shell", x = -18, z = -28, sizeX = 3, sizeZ = 3, height = 3 },
			{ kind = "shell", x = 18, z = 28, sizeX = 3, sizeZ = 3, height = 3 },
		},
		pools = { { -12, -24, 3 } },
	},
	{
		id = "sandbarField",
		size = { 70, 60 },
		entrance = { 24, 28 },
		exit = { -24, -30 },
		trail = { { 24, 28 }, { 24, 6 }, { -24, -6 }, { -24, -30 } },
		packSpots = { { -10, 16 }, { 8, -14 }, { -27, 10 }, { 27, -14 }, { 0, 2 } },
		props = {
			{ kind = "coral", x = 12, z = 18, sizeX = 4, sizeZ = 4, height = 4 },
			{ kind = "coral", x = -8, z = -20, sizeX = 4, sizeZ = 4, height = 4 },
			{ kind = "rock", x = 30, z = -25, sizeX = 5, sizeZ = 4, height = 3 },
			{ kind = "palm", x = -30, z = 24, sizeX = 4, sizeZ = 4, height = 12 },
		},
		pools = { { -20, 21, 3 }, { 16, -24, 3.5 } },
	},
}

local Coralcrest = {
	Biome = {
		id = "Coralcrest",
		name = "Coralcrest Shores",
		minLevel = 15,
		levelCap = 25, -- zone level never goes above this (04 §3.4)
		music = "Coralcrest", -- Config/Audio.Tracks key
		lighting = "Coralcrest", -- Config/Lighting.Presets key
		palette = "Coralcrest", -- Config/Palette key
	},
	-- Clearing this Glimmerwood zone opens Coralcrest 2-1 (ZoneService: world.unlockedZones[cc1]).
	UnlockedBy = "gw3",

	ZoneOrder = { "cc1", "cc2", "cc3" },
	Zones = {
		cc1 = {
			id = "cc1",
			label = "2-1",
			name = "Pebblewash Beach",
			baseLevel = 17,
			recommendedPower = 700,
			boss = "sirPinchington",
			next = "cc2",
			packs = {
				{ enemy = "hermitCrab", count = 5 },
				{ enemy = "hermitCrab", count = 4 },
				{ enemy = "coralPolyp", count = 2, extra = { enemy = "hermitCrab", count = 2 } },
				{ enemy = "shellTortoise", count = 3 },
				{ enemy = "crabKnight", count = 1, extra = { enemy = "hermitCrab", count = 2 } },
				{ enemy = "hermitCrab", count = 3, extra = { enemy = "coralPolyp", count = 1 } },
				{ enemy = "coralPolyp", count = 3 },
			},
			elites = { "crabKnight", "shellTortoise" },
		},
		cc2 = {
			id = "cc2",
			label = "2-2",
			name = "Bubblereef Caves",
			baseLevel = 21,
			recommendedPower = 850,
			boss = "grandPuffer",
			next = "cc3",
			packs = {
				{ enemy = "hermitCrab", count = 5 },
				{ enemy = "pufferUrchin", count = 3 },
				{ enemy = "crabKnight", count = 2, extra = { enemy = "jellyLantern", count = 1 } },
				{ enemy = "shellTortoise", count = 3 },
				{ enemy = "coralPolyp", count = 3 },
				{ enemy = "pufferUrchin", count = 3, extra = { enemy = "hermitCrab", count = 2 } },
				{ enemy = "hermitCrab", count = 4 },
			},
			elites = { "crabKnight", "shellTortoise", "pufferUrchin" },
		},
		cc3 = {
			id = "cc3",
			label = "2-3",
			name = "Clatterclaw Lagoon",
			baseLevel = 24,
			recommendedPower = 1000,
			boss = "queenClatterclaw",
			next = nil, -- the story ends here: ending scene + Prism Climb (Progression.StoryUnlocks)
			packs = {
				{ enemy = "hermitCrab", count = 5 },
				{ enemy = "coralNest", count = 1, extra = { enemy = "hermitCrab", count = 3 } },
				{ enemy = "crabKnight", count = 2, extra = { enemy = "jellyLantern", count = 1 } },
				{ enemy = "pufferUrchin", count = 3 },
				{ enemy = "shellTortoise", count = 3 },
				{ enemy = "coralPolyp", count = 3, extra = { enemy = "hermitCrab", count = 2 } },
				{ enemy = "hermitCrab", count = 4 },
			},
			elites = { "crabKnight", "shellTortoise", "coralNest" },
		},
	},

	-- Same run structure as Glimmerwood (04 §3.5).
	Run = {
		sequence = { "fight", "fight", "bonus", "elite", "arena" },
		bonusChance = 0.5,
		mirrorChance = 0.5,
		wavesPerFightRoom = { 2, 3 },
		fightRoomEnemies = { 15, 25 },
		eliteCount = { 1, 2 },
		eliteRoomPacks = 1,
		corridorLength = 16,
		corridorWidth = 12,
		doorWidth = 12,
		trailSpacing = 4,
		roomIds = { "r1", "r2", "r3", "r4", "r5" },
		liveRoomIdFormat = "%d:%s",
	},

	Layouts = Layouts,

	-- The hazard (04 §3.1): "Tide pools: Slow while you stand in them". Heroes only (enemies never
	-- move players and hazards never move anyone). Server checks positions at checkSeconds.
	TidePools = {
		slowMult = 0.6, -- = Combat.Status.slowMult (one Slow rule everywhere)
		checkSeconds = 0.25,
		lingerSeconds = 0.5, -- the Slow stays this long after stepping out (no flicker on edges)
		colorHex = "#8FD3FF", -- Frost Blue ripple: the Slow color, plus a ring outline (shape cue)
		depth = 0.3, -- visual only: the pool surface sits this far under the floor top
	},

	Bonus = {
		size = { 44, 44 },
		entrance = { 0, 20 },
		exit = { 0, -22 },
		trail = { { 0, 20 }, { 0, -22 } },
		Kinds = { "treasure", "crystalSmash", "lanternGuard" }, -- Protocol.BonusKind values
		treasure = {
			chest = { 0, 0 },
			drop = "chest",
		},
		crystalSmash = {
			crystals = { { -12, 6 }, { 12, 6 }, { 0, -10 } },
			crystalHp = 300,
			seconds = 20,
			goldPerCrystal = "medium",
			goldAllBonus = "big",
		},
		lanternGuard = {
			circle = { 0, 0 },
			radius = 8,
			seconds = 20,
			spawnPoints = { { -18, 0 }, { 18, 0 }, { 0, -18 } },
			waveEverySeconds = 5,
			wavePack = { enemy = "hermitCrab", count = 4 },
			drop = "chest",
		},
	},

	-- The biome arena (fixed, never mirrored). Mini-bosses use it re-dressed. Sandbars are raised,
	-- outlined sand circles: when Queen Clatterclaw's tide rises, everything else floods.
	Arena = {
		size = { 64, 64 },
		entrance = { 0, 30 },
		fountain = { 0, 25 },
		bossSpawn = { 0, -8 },
		sandbars = { { -18, -12, 6 }, { 18, -12, 6 }, { 0, 14, 6 } }, -- { x, z, radius }
		lootFountain = { 0, -4 },
		portals = { hub = { -10, -26 }, next = { 10, -26 } },
		portalRadius = 4,
	},

	-- Queen Clatterclaw's TideRise (Enemies.queenClatterclaw.attacks.TideRise): the red warning fill
	-- covers the floor minus the sandbar outlines for warnSeconds (= the attack telegraph), then the
	-- water stays floodSeconds and hurts every tickSeconds anyone not on a sandbar.
	Tide = {
		warnSeconds = 2.0,
		floodSeconds = 4,
		tickSeconds = 0.5,
		recedeSeconds = 1,
		sandbarMargin = 0.5, -- studs of forgiveness at the sandbar edge (phones, lag)
		waterHex = "#8FD3FF",
	},

	FirstClear = { rarity = 3, gold = "big" },

	-- Launch ending (04 §5): a 15-second wordless scene after Queen Clatterclaw. Beats are
	-- Protocol.EndingBeat ids (StateEvent EndingScene). Moving does NOT skip it (it is short and the
	-- payoff), but every player can still be hit by nothing: combat is off during it.
	Ending = {
		seconds = 15,
		beats = {
			{ beat = 1, at = 0 }, -- PrismGlow: the hub Prism (seen from the arena sky) glows brighter
			{ beat = 2, at = 5 }, -- SkyCrack: a dark crack splits the sky
			{ beat = 3, at = 9 }, -- CrackOpens: violet light pours out
			{ beat = 4, at = 12 }, -- MapCrack: the crack appears on the Map as Prism Climb
			{ beat = 5, at = 15 }, -- Done: portals open, Lumi line Climb.LumiLine
		},
		cameraPreset = "far",
	},
}

return Coralcrest
