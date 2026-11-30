--!strict
-- Legendary powers (03 §4). Item.lp is an index into List: APPEND ONLY, never reorder or delete.
-- A Legendary item is a normal rolled item (any base of its slot, r = 4) plus one power.
-- Effects are data for Logic/Legendary.resolve; the `kind` values are Logic/Legendary.Kind.
-- Budget rules (03 §4.1, 06 §22): <= 5 projectiles per cast, summon caps, cooldown resets with a
-- 10 s internal cooldown. tests/specs/Budget casts every Legendary × skill × Spark. Zero requires.

type Legendary = {
	id: string,
	name: string,
	slot: string,
	hero: string?,
	text: string,
	effect: { [string]: any },
}

local List: { Legendary } = {
	-- Alpha: the first 6 (2 universal + 2 Brann + 2 Mox). Hero ones only drop for that active hero.
	-- Beta appends 6 more (indices 7-12): 12 at launch, 2 per gear slot (03 §4.2).
	{
		id = "ThundernapHammer",
		name = "Thundernap Hammer",
		slot = "Weapon",
		hero = "brann",
		text = "Leap Slam pulls enemies in before you land.",
		effect = { kind = "pullOnCast", skill = "LeapSlam", pullRadius = 11, pullStuds = 4 },
	},
	{
		id = "QuakestepBoots",
		name = "Quakestep Boots",
		slot = "Boots",
		hero = "brann",
		text = "Spinning Storm pulls enemies toward you.",
		effect = { kind = "pullOnCast", skill = "SpinningStorm", pullRadius = 10, pullStuds = 1.5 }, -- per tick
	},
	{
		id = "TinkersApron",
		name = "Tinker's Apron",
		slot = "Armor",
		hero = "mox",
		text = "Gizmo rebuilds in one second instead of five.",
		effect = { kind = "summonRebuild", summon = "gizmo", seconds = 1 },
	},
	{
		id = "PocketWorkshop",
		name = "Pocket Workshop",
		slot = "Charm",
		hero = "mox",
		text = "Turret Pop turrets last twice as long.",
		effect = { kind = "summonDuration", skill = "TurretPop", mult = 2 },
	},
	{
		id = "TwinsparkGloves",
		name = "Twinspark Gloves",
		slot = "Gloves",
		text = "Projectile skills fire two extra projectiles.",
		effect = { kind = "extraProjectiles", tag = "projectile", add = 2, max = 5 },
	},
	{
		id = "PrismcatchCharm",
		name = "Prismcatch Charm",
		slot = "Charm",
		text = "Killing an Elite resets your cooldowns, once every ten seconds.",
		effect = { kind = "cooldownResetOnEliteKill", internalCooldown = 10 },
	},
	-- Beta: the other 6 of the launch pool (03 §4.2): 4 universal + 2 Vela. 2 per gear slot in total.
	{
		id = "Gleamfork",
		name = "Gleamfork",
		slot = "Weapon",
		text = "Every fifth hit jumps to three more enemies.",
		-- Attack hits only; the jump hits are plain hits (no further jumps, no projectiles).
		effect = { kind = "chainEveryNth", slot = "attack", every = 5, targets = 3, range = 10 },
	},
	{
		id = "FrostlaceHood",
		name = "Frostlace Hood",
		slot = "Helmet",
		text = "Your skills slow enemies.",
		effect = { kind = "slowOnHit", slots = { "skill1", "skill2", "super" }, seconds = 1.5 },
	},
	{
		id = "SkywatchVisor",
		name = "Skywatch Visor",
		slot = "Helmet",
		hero = "vela",
		text = "Constellation marks three more enemies.",
		effect = { kind = "extraMarks", skill = "Constellation", add = 3 },
	},
	{
		id = "ShellheartPlate",
		name = "Shellheart Plate",
		slot = "Armor",
		text = "Getting hit gives you a shield, once every five seconds.",
		effect = { kind = "shieldOnHit", ofMaxHp = 0.15, seconds = 3, internalCooldown = 5 },
	},
	{
		id = "StargazerGrips",
		name = "Stargazer Grips",
		slot = "Gloves",
		hero = "vela",
		text = "Arrow Rain follows you.",
		effect = { kind = "followCaster", skill = "ArrowRain" },
	},
	{
		id = "CometBoots",
		name = "Comet Boots",
		slot = "Boots",
		text = "Your Dodge leaves a glowing trail that hurts enemies.",
		-- Player-cyan trail (never red): ticks hit enemies standing on it.
		effect = { kind = "dodgeTrail", coef = 0.5, seconds = 1.5, width = 2, tickInterval = 0.25 },
	},
}

local Legendaries = {
	List = List,
	LaunchCount = 12,
	MaxTextWords = 12,
	FirstToast = "Legendary! It has a special power.", -- first find only (03 §11)
}

return Legendaries
