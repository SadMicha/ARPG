--!strict
-- Skill definitions (01 §2, §4, §5; 02 §7.1). Shape names match Logic/Shapes2D:
-- "arc" (melee arc), "circle" (ground circle at the aim point), "aura" (around the hero),
-- "line" (dash line), "projectile". Damage per hit =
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
