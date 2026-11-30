--!strict
-- World layout and the prologue script (05 §2, 04 §3, 06 §14). The MVP is one place: the
-- Sunfall Cove prologue and the hub stub live side by side; "teleporting" to the hub moves the
-- player inside the place. Zero requires, plain numbers (studs on the XZ plane, floor top at Y = 0).
--
-- Rooms: `floor` is the walkable area WorldBuilder builds; `bounds` is the invisible RoomBounds
-- part (floor + the corridor leading in) used by AntiCheat room-bounds checks.
-- Every box is { cx, cz, sizeX, sizeZ }. Points are { x, z }.

type Spawn = { enemy: string, count: number, at: { number }, spread: number, elite: boolean?, modifier: number? }
type Wave = {
	id: string,
	trigger: string?,
	beat: string?,
	lesson: string?,
	spawns: { Spawn },
	scriptedDropOnLast: string?,
	levelOnClear: number?,
}
type Beat = { key: string, prompt: string?, ghost: string? }

-- Waves per room, in order (see Prologue.Waves below).
local PrologueWaves: { [string]: { Wave } } = {
	room1 = {
		{
			id = "firstCrabs",
			trigger = "moveTargetReached",
			beat = "Attack",
			spawns = { { enemy = "crab", count = 3, at = { 0, -60 }, spread = 5 } },
			scriptedDropOnLast = "firstWeapon",
		},
	},
	room2 = {
		{
			id = "dodgeLesson",
			trigger = "roomEntered",
			lesson = "dodge", -- harmless smash + slow motion until the player rolls
			spawns = { { enemy = "brute", count = 1, at = { 0, -114 }, spread = 0 } },
		},
		{
			id = "firstSkillClump",
			beat = "FirstSkill",
			spawns = { { enemy = "crab", count = 6, at = { 0, -126 }, spread = 4 } },
			levelOnClear = 3,
		},
		{
			id = "crowd1",
			beat = "Crowd",
			spawns = {
				{ enemy = "crab", count = 5, at = { -14, -134 }, spread = 5 },
				{ enemy = "crab", count = 3, at = { 14, -128 }, spread = 4 },
			},
		},
		{
			id = "crowd2",
			spawns = {
				{ enemy = "crab", count = 5, at = { 12, -140 }, spread = 5 },
				{ enemy = "brute", count = 1, at = { -10, -142 }, spread = 0 },
			},
			levelOnClear = 4,
		},
		{
			id = "elite",
			beat = "Elite",
			spawns = {
				{ enemy = "brute", count = 1, at = { 0, -146 }, spread = 0, elite = true, modifier = 1 },
			},
			scriptedDropOnLast = "eliteRare",
			levelOnClear = 5,
		},
	},
	arena = {
		{
			id = "boss",
			trigger = "roomEntered",
			beat = "BossIntro",
			spawns = { { enemy = "crackshell", count = 1, at = { 0, -215 }, spread = 0 } },
			scriptedDropOnLast = "bossRare",
			levelOnClear = 6,
		},
	},
	}

-- Tutorial beats (see Zones.Beats below).
local Beats: { Beat } = {
	{ key = "PickHero", prompt = "Pick your hero!", ghost = "tap" },
	{ key = "Move", prompt = "Move here!", ghost = "move" },
	{ key = "Attack", prompt = "Hold to attack!", ghost = "attack" },
	{ key = "Grab", prompt = "Grab it!", ghost = "tap" },
	{ key = "OpenBag", prompt = "Tap your bag.", ghost = "bag" },
	{ key = "Equip", prompt = "Equip it!", ghost = "equip" },
	{ key = "Dodge", prompt = "Red means move! Tap Dodge!", ghost = "dodge" },
	{ key = "FirstSkill", prompt = "New skill! Tap the glowing button.", ghost = "skill1" },
	{ key = "Crowd" },
	{ key = "SecondSkill", prompt = "New skill unlocked!", ghost = "skill2" },
	{ key = "Elite", prompt = "Crown = strong enemy!" },
	{ key = "Fountain" },
	{ key = "BossIntro" },
	{ key = "BossPhase2" },
	{ key = "Super", prompt = "Your Super is ready!", ghost = "super" },
	{ key = "Portal", prompt = "Step in to go home!" },
	{ key = "HubMap", prompt = "Tap the Map to adventure!", ghost = "tap" },
	{ key = "Done" },
}

local Zones = {
	Prologue = {
		id = "prologue",
		name = "Sunfall Cove",
		biome = "SunfallCove",
		music = "SunfallCove",
		minLevel = 1,
		maxLevel = 6, -- zone level = hero level clamped to this range (item level of drops)

		RoomOrder = { "start", "room1", "room2", "arena" },

		Rooms = {
			start = {
				id = "start",
				name = "Sunfall Cove",
				floor = { 0, 0, 48, 40 },
				bounds = { 0, 0, 52, 44 },
				entrance = { 0, 10 },
				-- Hero statues (05 §2: 3 statues; Brann playable, others "coming soon").
				statues = {
					brann = { -10, -8 },
					vela = { 0, -11 },
					mox = { 10, -8 },
				},
				exitDoor = "doorStart",
			},
			room1 = {
				id = "room1",
				name = "The Beach",
				floor = { 0, -55, 56, 50 },
				bounds = { 0, -50, 60, 64 }, -- includes the path from the start area
				entrance = { 0, -32 },
				moveTarget = { 0, -44 }, -- "Move here!" golden trail end
				exitDoor = "door1",
			},
			room2 = {
				id = "room2",
				name = "Broken Bridge",
				floor = { 0, -130, 64, 64 },
				bounds = { 0, -121, 68, 86 }, -- includes the bridge from room 1
				entrance = { 0, -100 },
				fountain = { 0, -152 }, -- Healing Fountain before the boss door
				exitDoor = "doorBoss",
			},
			arena = {
				id = "arena",
				name = "Crackshell's Nest",
				floor = { 0, -210, 64, 64 }, -- 50-70 studs across, flat, no pillars (01 §13)
				bounds = { 0, -202, 68, 84 },
				entrance = { 0, -182 }, -- also the respawn point (arena door stays open)
				bossSpawn = { 0, -215 },
				portal = { 0, -228 }, -- opens after the boss: "Step in to go home!"
			},
		},

		-- Doors close a room until it is cleared. pos = door center, width across the opening.
		Doors = {
			doorStart = { pos = { 0, -24 }, width = 12, opensWhen = "heroPicked" },
			door1 = { pos = { 0, -82 }, width = 12, opensWhen = "room1Cleared" },
			doorBoss = { pos = { 0, -164 }, width = 14, opensWhen = "playerNear" }, -- red frame, opens on approach
		},

		-- Waves per room, in order. A wave starts when the previous one is cleared (or by `trigger`).
		-- spawns: enemy key, count, center, spread radius. `elite`/`modifier` make an Elite.
		-- `scriptedDropOnLast` gives the last enemy of the wave a Config/Loot.Scripted drop.
		-- `levelOnClear` = scripted level (ProgressionService.ensureLevel) when the wave is cleared.
		Waves = PrologueWaves,

		-- Dodge lesson (05 §2 1:30)
		DodgeLesson = {
			timeScale = 0.2, -- server slows to 20% until the player rolls
			maxSlowSeconds = 6, -- then the circle fades harmlessly
			repeatOnFail = 1,
			stunAfter = 2, -- prologue-only reward window
		},

		-- XP during the prologue is scripted: kill XP can never pass the next scripted level.
		LevelCeilings = { start = 1, room1 = 2, room2 = 5, arena = 6 },
		LevelOnEquip = 2, -- "L2 after the first equip"

		Failsafes = {
			rehintSeconds = 8, -- idle on a prompt: repeat once with a bigger ghost hand
			stillThereSeconds = 60, -- friendly bubble, never a kick
			statueGlowSeconds = 20, -- Brann's statue glows and bounces; never auto-pick
			teleportRetries = 2,
			teleportRetryBackoff = 2,
		},

		-- ZoneService flow timings and distances.
		Flow = {
			tickSeconds = 0.25, -- 4 Hz room / proximity poll (the fountain is specified at 4 Hz)
			pickRange = 12, -- PickHero only within this many studs of the statue
			moveTargetRadius = 6, -- "Move here!" counts as reached inside this radius
			portalRadius = 4, -- hero within this many studs of the portal steps in
			doorNearRadius = 14, -- the boss door opens when the hero walks up (05 §2 4:15)
			doorLockMargin = 6, -- only lock a door behind a hero who is this far past it
			doorPastMargin = 2, -- server door gating: studs past a closed door that count as a crossing
			waveGapSeconds = 1.5, -- breath between waves
			skillBeatGateSeconds = 10, -- "New skill unlocked!" holds the next wave at most this long
			superBeatGateSeconds = 8, -- after the boss: Super prompt, then the portal prompt
			grabFailsafeExtraSeconds = 2, -- first weapon expired un-grabbed: lifetime + this
			equipFlowFailsafeSeconds = 180, -- never trap a player in room 1 behind a closed door
			teleportScreenSeconds = 1.2, -- let the client's teleport screen fade in before the move
			characterWaitSeconds = 10,
			placeRetries = 3, -- moveHero attempts until the root really stands at the target
			placeTolerance = 6, -- studs from the target that count as "placed"
		},

		IntroFlySeconds = 4, -- skippable fly-down from the Prism
		BossNameCardSeconds = 2,
	},

	-- Hub stub (ROADMAP MVP): an empty plaza with a Map stand that replays the prologue arena.
	HubStub = {
		id = "hub",
		name = "Lumen Square",
		biome = "LumenSquare",
		music = "LumenSquare",
		floor = { 400, 0, 80, 80 },
		bounds = { 400, 0, 84, 84 },
		spawn = { 400, 22 },
		mapStand = { 400, -6 },
		-- Dim locked stations shown on first arrival (05 §2 ~7:15). Positions only; no function yet.
		LockedStations = {
			{ id = "board", name = "Board", level = 7, pos = { 380, -20 } },
			{ id = "forge", name = "Forge", level = 9, pos = { 400, -28 } },
			{ id = "shop", name = "Shop", level = 15, pos = { 420, -20 } },
		},
	},

	-- The Map stand's only zone in the MVP: a replay of Crackshell's Nest as a test zone.
	ArenaReplay = {
		id = "arenaReplay",
		name = "Crackshell's Nest",
		room = "arena", -- reuses the prologue arena geometry
		level = 6,
		recommendedPower = 120,
	},

	-- Prompts (05 §2), index = Protocol.TutorialBeat. nil prompt = no text, just the world.
	-- ghost = which control the ghost hand/key points at ("move" | "attack" | "tap" | "bag" |
	-- "equip" | "dodge" | "skill1" | "skill2" | "super" | nil). Every prompt <= 8 words.
	Beats = Beats,

	TeleportText = "Your town is waiting!",
}

return Zones
