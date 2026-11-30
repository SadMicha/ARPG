--!strict
-- Skill definitions (01 §2, §4, §5; 02 §7.1, §7.3). Shape names match Logic/Shapes2D:
-- "arc" (melee arc), "circle" (ground circle at the aim point), "aura" (around the hero),
-- "line" (dash line), "projectile", plus "summon" (places a Config/Summons record at the aim point)
-- and "buff" (changes the hero's own summon for `duration`, Mega Gizmo). Damage per hit =
--   (hero baseDamage + item Damage) × coef × (1 + 0.03 × (level − 1)) × (2 if crit).
-- Fields are documented in Types.SkillDef. Zero requires.

local Skills = {
	HammerSwing = {
		id = "HammerSwing",
		name = "Hammer Swing",
		slot = "attack",
		shape = "arc",
		description = "Swing your hammer in a wide arc.",
		coef = 1.0,
		cooldown = 0,
		interval = 0.55, -- hold to repeat; Cooldown stat shortens it by half as much
		range = 8,
		halfAngleDeg = 60, -- 120° wide arc
		knockback = 1,
		rootTime = 0,
	},

	LeapSlam = {
		id = "LeapSlam",
		name = "Leap Slam",
		slot = "skill1",
		shape = "circle",
		description = "Jump and smash the ground.",
		coef = 1.6,
		cooldown = 6,
		castRange = 14, -- aim point clamp; the hero lands there
		radius = 6,
		delay = 0.45, -- airtime; damage lands on touchdown
		travel = 14, -- AntiCheat burst allowance for the hero's own movement
		stun = 1.0,
		tags = { "movement" },
		knockback = 0,
		rootTime = 0.3,
		shake = "small",
	},

	AnvilDrop = {
		id = "AnvilDrop",
		name = "Anvil Drop",
		slot = "skill2",
		shape = "circle",
		description = "A giant anvil falls for huge damage.",
		coef = 3.0,
		cooldown = 10,
		castRange = 16,
		radius = 5,
		delay = 0.5,
		knockback = 2,
		rootTime = 0.3,
		shake = "small",
	},

	SpinningStorm = {
		id = "SpinningStorm",
		name = "Spinning Storm",
		slot = "super",
		shape = "aura",
		description = "Spin and hit everything around you.",
		coef = 0.6, -- per tick
		cooldown = 20,
		radius = 7,
		duration = 3,
		tickInterval = 0.3,
		knockback = 1,
		rootTime = 0,
		moveSpeedMult = 1.0, -- move freely while spinning
		hitStop = 0.04,
		shake = "small",
	},

	-- Mox, the Glowsmith (02 §7.3) ------------------------------------------------------------

	BoltWrench = {
		id = "BoltWrench",
		name = "Bolt Wrench",
		slot = "attack",
		shape = "projectile",
		description = "Throw a wrench that bounces between enemies.",
		coef = 0.8, -- per hit; every bounce hits once
		cooldown = 0,
		interval = 0.6,
		castRange = 22, -- first target / straight-line reach
		width = 1, -- line half width of the first flight
		projectiles = 1,
		projectileSpeed = 60,
		bounces = 2, -- "bounces between 3 enemies" = first hit + 2 bounces
		bounceRange = 10,
		knockback = 0,
		rootTime = 0,
		tags = { "projectile" },
	},

	TurretPop = {
		id = "TurretPop",
		name = "Turret Pop",
		slot = "skill1",
		shape = "summon",
		description = "Drop a turret that shoots nearby enemies.",
		coef = 0, -- the turret deals the damage (Summons.turret.coef)
		cooldown = 5,
		castRange = 10,
		summon = "turret",
		maxActive = 2, -- the oldest turret goes when a third is placed
		rootTime = 0.2,
		tags = { "summon" },
	},

	MagnetMine = {
		id = "MagnetMine",
		name = "Magnet Mine",
		slot = "skill2",
		shape = "circle",
		description = "A mine pulls enemies in, then explodes.",
		coef = 2.4,
		cooldown = 8,
		castRange = 14,
		radius = 6, -- explosion
		pullRadius = 9,
		pullStuds = 4, -- enemies only; never players (01 §3)
		delay = 1.0, -- pull, then boom
		knockback = 0,
		rootTime = 0.2,
		shake = "small",
		tags = { "pull" },
	},

	MegaGizmo = {
		id = "MegaGizmo",
		name = "Mega Gizmo",
		slot = "super",
		shape = "buff",
		description = "Gizmo grows giant and stomps everything nearby.",
		coef = 1.2, -- per stomp
		cooldown = 25,
		duration = 8,
		radius = 7, -- stomp around Gizmo
		tickInterval = 1.0, -- one stomp per second
		knockback = 1,
		rootTime = 0,
		hitStop = 0.04,
		shake = "small",
		tags = { "summon" },
	},

	-- Vela, the Starshot (02 §7.2) ----------------------------------------------------------
	-- Projectiles follow Logic/ProjectilePath: straight paths resolved at cast time, damage applied
	-- when each bolt would arrive (distance / projectileSpeed). Never more than 5 per cast.

	QuickShot = {
		id = "QuickShot",
		name = "Quick Shot",
		slot = "attack",
		shape = "projectile",
		description = "Fire a fast bolt at the nearest enemy.",
		coef = 0.7,
		cooldown = 0,
		interval = 0.45, -- the fastest Attack: she trades Health for range and speed
		castRange = 26,
		width = 1, -- bolt half width
		projectiles = 1,
		spreadDeg = 30, -- used once Split Shot makes it 3
		projectileSpeed = 90,
		knockback = 0,
		rootTime = 0,
		tags = { "projectile" },
	},

	ArrowRain = {
		id = "ArrowRain",
		name = "Arrow Rain",
		slot = "skill1",
		shape = "circle", -- a ground area with ticks (not counted as projectiles: no bolts are simulated)
		description = "Rain bolts on an area for a moment.",
		coef = 0.35, -- per tick
		cooldown = 6,
		castRange = 20,
		radius = 6,
		delay = 0.3, -- first tick
		duration = 2,
		tickInterval = 0.25,
		knockback = 0,
		rootTime = 0.2,
		tags = { "area" },
	},

	HopBack = {
		id = "HopBack",
		name = "Hop Back",
		slot = "skill2",
		shape = "projectile",
		description = "Backflip away while firing a fan of bolts.",
		coef = 0.6, -- per bolt
		cooldown = 8,
		castRange = 20, -- bolt reach
		width = 1,
		projectiles = 5, -- already at Budgets.MaxProjectilesPerCast: Twinspark cannot raise it
		spreadDeg = 60,
		projectileSpeed = 80,
		hopStuds = 10, -- away from the aim direction
		travel = 10, -- AntiCheat burst allowance
		knockback = 0,
		rootTime = 0,
		tags = { "projectile", "movement" },
	},

	Constellation = {
		id = "Constellation",
		name = "Constellation",
		slot = "super",
		shape = "mark",
		description = "Mark up to six enemies; star beams hit each four times.",
		coef = 0.5, -- per beam
		cooldown = 20,
		castRange = 30, -- marks the nearest enemies within this many studs
		marks = 6, -- Budgets.MaxMarksPerCast
		beamsPerMark = 4,
		beamInterval = 0.3,
		knockback = 0,
		rootTime = 0.3,
		hitStop = 0.04,
		shake = "small",
		tags = { "mark" },
	},

	-- Dodge is shared by every hero (01 §5).
	Dodge = {
		distance = 7,
		duration = 0.35,
		invulnerable = 0.25, -- plus the server's lag grace (Combat.Lag)
		charges = 2,
		recharge = 3, -- per charge
		perfectWindow = 0.15, -- cosmetic cyan flash
		burstStuds = 10, -- AntiCheat allowance (06 §16.3)
	},
}

return Skills
