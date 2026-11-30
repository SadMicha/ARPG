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
}

local Legendaries = {
	List = List,
	MaxTextWords = 12,
	FirstToast = "Legendary! It has a special power.", -- first find only (03 §11)
}

return Legendaries
