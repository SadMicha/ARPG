--!strict
-- Summons (02 §2.1, §7; 06 §17). A summon is an EnemyRecord with ownerUserId set: EntityService
-- moves it, AIService gives it a tiny brain (follow / fire at nearest, no pathing), snapshots carry
-- it with the Summon flag. typeIds share the snapshot u8 space with Config/Enemies (20+ here).
-- Budgets: Budgets.MaxSummonsPerPlayer / MaxSummonsPerServer / SummonAttacksPerSecond; when a cap
-- is hit Logic/SummonBudget picks who goes (oldest non-Gizmo first). Zero requires.

local Summons = {
	-- typeIds 20-29 are reserved for summons; enemies use 1-19 and 30+ (Config/Enemies).
	TypeIdToKey = { [20] = "gizmo", [21] = "turret", [22] = "anvilWall", [23] = "decoy" },

	-- Mox's Buddy Bot (his Special). Rebuilds Heroes.mox.special.rebuildSeconds after breaking.
	gizmo = {
		key = "gizmo",
		typeId = 20,
		name = "Gizmo",
		isGizmo = true,
		hpOfOwner = 0.6, -- max Health = 60% of the owner's max Health
		radius = 1.2,
		speed = 20, -- keeps up with a walking hero
		followDistance = 4,
		leash = 30, -- teleports back beside the owner beyond this (never pathfinds)
		coef = 0.35,
		attacksPerSecond = 1.5,
		range = 5,
		-- Mega Gizmo (Skills.MegaGizmo) while the buff lasts:
		mega = { scale = 2.2, coefMult = 1.5, takenMult = 0.5 },
	},

	-- Turret Pop: static, fires at the nearest enemy in range, no pathing (06 §17).
	turret = {
		key = "turret",
		typeId = 21,
		name = "Turret",
		isGizmo = false,
		radius = 1,
		speed = 0,
		coef = 0.4,
		attacksPerSecond = 2,
		range = 18,
		duration = 10,
		projectileSpeed = 70,
	},

	-- Brann's Anvil Wall Spark: enemies attack it instead of him.
	anvilWall = {
		key = "anvilWall",
		typeId = 22,
		name = "Anvil Wall",
		isGizmo = false,
		hpOfOwner = 0.5,
		radius = 2.5,
		speed = 0,
		coef = 0,
		attacksPerSecond = 0,
		range = 0,
		duration = 6,
		taunt = true,
		tauntRadius = 14, -- enemies within this pick the wall as their target
	},

	-- Vela's Decoy Spark (Hop Back A): a star-glass copy left where she hopped from; enemies chase it.
	decoy = {
		key = "decoy",
		typeId = 23,
		name = "Decoy",
		isGizmo = false,
		hpOfOwner = 0.4,
		radius = 1.2,
		speed = 0,
		coef = 0,
		attacksPerSecond = 0,
		range = 0,
		duration = 4,
		taunt = true,
		tauntRadius = 14,
	},
}

return Summons
