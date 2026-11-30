--!strict
-- Hero combat rules: movement, health, healing, death, aim, lag fairness, statuses
-- (01 §3-§9, §11, §14; 06 §16). Zero requires.

local Combat = {
	-- Movement (01 §3)
	MoveSpeed = 18, -- studs/s in zones
	HubMoveSpeed = 22,
	AttackMoveMult = 0.7, -- while holding Attack
	AttackHoldWindow = 0.7, -- seconds after the last Attack request that still count as "holding"
	MoveSpeedCapPct = 30,
	JumpInZones = false,

	-- Derived hero stats (02 §4.3, 03 §3)
	HealthPerLevel = 0.15,
	SkillDamagePerLevel = 0.03,
	CritMult = 2,
	CritCapPct = 50,
	CooldownCapPct = 40,

	-- Server validation of casts (01 §14)
	AimRangeTolerance = 2, -- studs beyond castRange still accepted (then clamped)
	CooldownGrace = 0.15, -- seconds a cast may arrive early (latency), never more

	-- Healing (01 §6)
	Orb = {
		heal = 0.2, -- fraction of max Health
		pickupRadius = 6,
		lifetime = 30,
		ringRadius = 2.5, -- several orbs spread on a small ring
		tickSeconds = 0.1, -- pickup/expiry check interval
		normalKillChance = 1 / 8,
		eliteCount = 3,
		bossPhaseCount = 4,
		firstOrbBelow = 0.6, -- prologue: first time under 60% Health, the next kill drops an orb
	},
	Regen = {
		delay = 4, -- seconds without dealing or taking damage
		perSecond = 0.1, -- fraction of max Health
	},
	Fountain = {
		radius = 6, -- walk into it to fully heal
	},
	LowHealth = 0.3, -- screen-edge pulse below this

	-- Line impacts (Triple Drop anvils): × impact radius between impacts. Server hits and client
	-- VFX both read this, so they can never drift apart.
	LineImpactSpacing = 2,

	-- Death and respawn (01 §9, 05 §2.3)
	Respawn = {
		delay = 3, -- solo: countdown, then the room entrance
		prologueDelay = 0, -- prologue: instant, at the room entrance, full Health
		-- Co-op revive ring (01 §9): no button, no remote; CombatService checks ally positions.
		coopRingSeconds = 15,
		reviveStandSeconds = 2,
		reviveHealth = 0.4,
		reviveRadius = 4, -- an ally within this many studs of the downed hero counts as "in the ring"
		reviveCheckSeconds = 0.25,
		wipeRespawnDelay = 3, -- whole party down: everyone respawns at the room entrance
		invulnerableSeconds = 1.5, -- grace after a respawn
		-- A Humanoid death counts as a void fall (respawn at the door, no ring) only within this many
		-- studs above Workspace.FallenPartsDestroyHeight; any other is a normal death (Reset button).
		fallMarginY = 60,
	},

	-- Auto-aim (01 §4)
	AutoAim = {
		coneDeg = 90,
		gamepadConeDeg = 110,
		fallbackRadius = 8,
		-- No target: circle skills land at this fraction of castRange. Client and server share it
		-- so the predicted landing spot matches the real one.
		defaultReach = 0.5,
		aimEpsilon = 0.5, -- aim this close to the hero = "no aim": use auto-aim
	},

	-- Lag fairness (06 §16.1)
	Lag = {
		interpDelay = 0.1, -- clients render enemies this far behind server time
		maxRewind = 0.2,
		historySeconds = 0.25, -- position history kept per enemy
	},

	-- Statuses (01 §11)
	Status = {
		slowMult = 0.6, -- −40% move speed
		slowDuration = 2.5,
		playerStunMax = 0.8,
		enemyStun = 1.2,
	},

	-- Knockback (enemies only)
	Knockback = {
		eliteMult = 0.5,
		bossMult = 0,
	},

	-- Combat state for regen and music
	InCombatWindow = 4,

	-- Second hero / low-level party members are raised to the zone's base level for Health and skill
	-- damage during a run, but earn XP and loot at their own level (04 §3.4).
	RaiseToZoneBase = true,
}

return Combat
