--!strict
-- Hard budgets (06 §17.1, §7.3, §13, §21) and network rates (06 §16.2). Zero requires.

local Budgets = {
	-- Entities
	MaxActiveEnemies = 40, -- per server, any party size; extra spawns queue as later waves
	MaxSummonsPerPlayer = 4,
	MaxSummonsPerServer = 12,
	SummonAttacksPerSecond = 2,
	MaxEnemyProjectiles = 60,
	MaxPlayerProjectiles = 20,
	MaxProjectilesPerCast = 5,
	CooldownResetLockout = 10,
	MaxMarksPerCast = 12, -- Constellation 6 + Big Sky 3 + Skywatch Visor 3 (budget test)
	MaxChainTargets = 3, -- Gleamfork jumps
	ProjectileHopsMax = 8, -- Logic/ProjectilePath: most hops one resolved path may hold

	-- Network
	MaxUnreliableBytes = 800, -- Roblox drops unreliable payloads above ~900-1000 B
	SnapshotHz = 10,
	CombatEventsHz = 20,
	EntityMoveHz = 20,
	AiHz = 10,
	RemoteRates = { -- token bucket: capacity = burst, rate = per second
		UseSkill = { capacity = 10, rate = 10 },
		Dodge = { capacity = 3, rate = 3 },
		Intent = { capacity = 15, rate = 15 },
		Request = { capacity = 2, rate = 2 },
	},
	BandwidthPerPlayerKBs = 40,
	BandwidthPeakKBs = 80,

	-- Server
	ServerFrameMsAvg = 8,
	ServerFrameMsP99 = 16,

	-- Client (mobile / PC-console)
	Particles = { mobile = 400, desktop = 1200 },
	DeathBurstPool = { mobile = 150, desktop = 400 },
	DamageNumbers = { mobile = 20, desktop = 40, batterySaver = 12 },
	LootLabels = 30,
	Sounds = { mobile = 24, desktop = 40 },
	HitSoundsPer100ms = 8,
	LootSoundsPer500ms = 3,
	CoinSoundsPer200ms = 4,
	DynamicLightsPerRoom = 12,
	InstancesInWorkspace = 15000,
	EntityRendererMs = 2,
}

return Budgets
