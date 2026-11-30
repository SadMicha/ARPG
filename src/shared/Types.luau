--!strict
-- Shared Luau types. The save schema is 06 §19.2 trimmed to the MVP; later milestones add
-- fields through DataService migrations (never by deleting items). Type-only module: it
-- returns an empty table, so requiring it costs nothing.

-- Compact item (< 60 bytes when saved). 1-letter keys on purpose.
export type Item = {
	id: number, -- u32 from Profile.nextItemId, unique per profile
	b: number, -- base index into Config/Items.Bases (append-only list)
	r: number, -- rarity 1..4 (Protocol.Rarity)
	il: number, -- item level (hidden from players, folded into Power)
	s: { { number } }, -- up to 3 lines { statIndex (Protocol.Stat), value }; percents as whole numbers
	lp: number?, -- Legendary power index (post-MVP; nil in the MVP)
	lk: boolean?, -- locked (never sold)
}

export type HeroSave = {
	level: number,
	xp: number, -- XP into the current level
	sparks: { [string]: string }, -- attack|skill1|skill2|super|special -> "A"|"B" (empty in the MVP)
	gear: { [string]: Item }, -- Protocol.GearSlots name -> Item
}

export type TutorialSave = {
	prologueDone: boolean,
	heroPicked: boolean,
	equipTaught: boolean,
	dodgeTaught: boolean,
	sparkTaught: boolean,
	lastRoom: string, -- room id to resume the prologue in ("start" for new players)
	scriptedLootGranted: { [string]: boolean }, -- Config/Loot.Scripted keys; never re-rolled
	unlocksSeen: { [string]: boolean }, -- unlock toasts already shown
	funnel: { [string]: boolean }, -- analytics funnel steps already logged (by step number string)
}

export type Settings = {
	shake: string, -- "off" | "low" | "full"
	numbers: string, -- "all" | "mine" | "off"
	autoSell: boolean,
	batterySaver: boolean?, -- nil = decide from the device
	slowMotion: boolean, -- false = the dodge lesson pauses instead
	music: number,
	sfx: number,
	ui: number,
	uiScale: number, -- multiplier on the automatic UI scale (Config/UI.Settings.uiScaleRange)
}

export type WorldSave = {
	unlockedZones: { [string]: boolean },
	bossesBeaten: { [string]: boolean },
	storyStep: number,
	badLuckMeter: number,
}

export type Profile = {
	schemaVersion: number,
	createdAt: number,
	lastLogin: number,
	gold: number,
	nextItemId: number,
	activeHero: string, -- "brann" in the MVP
	heroes: { [string]: HeroSave },
	bag: { Item }, -- max Config/Items.BagSize (30), shared by all heroes
	stash: { Item }, -- max Config/Items.StashSize (60); Rare+ go here when the Bag is full
	world: WorldSave,
	tutorial: TutorialSave,
	settings: Settings,
	flags: { cheatScore: number, lastFlagAt: number? },
}

-- What the client receives (Request GetProfile, StateEvent Profile). Same shape minus flags.
export type ClientProfile = {
	schemaVersion: number,
	gold: number,
	activeHero: string,
	heroes: { [string]: HeroSave },
	bag: { Item },
	stash: { Item },
	world: WorldSave,
	tutorial: TutorialSave,
	settings: Settings,
}

-- Server-side enemy/summon record (06 §17). No Instances, no Humanoids.
export type EnemyRecord = {
	id: number, -- u16, recycled after death
	typeId: number, -- Config/Enemies[*].typeId
	key: string, -- Config/Enemies key ("crab", "brute", "crackshell")
	variant: number, -- Elite modifier index (0 = none)
	elite: boolean,
	boss: boolean,
	roomId: string,
	x: number,
	z: number,
	yaw: number,
	radius: number,
	hp: number,
	maxHp: number,
	level: number,
	state: number, -- Protocol.EntityState
	stateUntil: number, -- sim time when the current state ends
	flags: number, -- Protocol.EntityFlag bits (derived each tick)
	targetUserId: number, -- 0 = none
	moveX: number, -- desired steering target set by AIService
	moveZ: number,
	speed: number, -- studs/s before timeScale
	slowUntil: number,
	stunUntil: number,
	flashUntil: number,
	damageTakenMult: number, -- 1; prologue boss assist sets 1.25
	scriptedDrop: string?, -- Config/Loot.Scripted key dropped on death
	harmless: boolean, -- scripted lesson attacks deal no damage
	lastHitUserId: number,
	aiData: { [string]: any }, -- AIService private per-record state
}

export type SkillShape = "arc" | "circle" | "line" | "aura" | "projectile"

-- Shape of every Config/Skills entry.
export type SkillDef = {
	id: string,
	name: string,
	slot: string, -- Protocol.SlotKey
	shape: SkillShape,
	description: string, -- <= 15 words
	coef: number, -- × (hero base + item Damage) × level mult
	cooldown: number, -- seconds; 0 for Attack (uses interval)
	interval: number?, -- Attack repeat interval while held
	range: number?, -- arc/aura reach from the hero
	halfAngleDeg: number?, -- arc
	castRange: number?, -- max distance of the aim point (circle skills)
	radius: number?, -- circle/aura radius
	width: number?, -- line half width
	delay: number?, -- seconds before the hit lands
	duration: number?, -- aura lifetime
	tickInterval: number?, -- aura tick
	stun: number?, -- enemy stun seconds
	knockback: number?, -- studs (regular enemies; Elites 50%, bosses 0)
	rootTime: number, -- seconds the hero cannot move after casting
	moveSpeedMult: number?, -- while the skill lasts
	travel: number?, -- the hero moves this far (Leap Slam): AntiCheat burst allowance
	hitStop: number?, -- local client freeze on hit (Super/crits)
	shake: string?, -- "small" | "medium"
}

export type HeroDef = {
	id: string,
	name: string,
	title: string,
	playable: boolean, -- false = "coming soon" statue in the MVP
	fantasy: string,
	difficulty: number,
	startHealth: number,
	baseDamage: number,
	weaponType: string,
	accentHex: string,
	skills: { attack: string, skill1: string, skill2: string, super: string },
	special: {
		id: string,
		name: string,
		description: string,
		radius: number,
		minEnemies: number,
		damageTakenMult: number,
	},
}

-- Ground loot record kept by LootService (per player; nobody else sees it).
export type GroundLoot = {
	item: Item,
	x: number,
	z: number,
	expiresAt: number,
	roomId: string,
}

-- EntityService.spawn options.
export type SpawnOpts = {
	roomId: string,
	elite: boolean?,
	modifier: number?, -- index into Config/Enemies.Elite.Modifiers (elite only)
	level: number?, -- zone level; defaults to ZoneService.getZoneLevel of the room's player
	scriptedDrop: string?, -- Config/Loot.Scripted key
	harmless: boolean?, -- scripted lesson enemy: its attacks deal no damage
	yaw: number?,
}

-- Server-side hero combat state, owned by CombatService (read-only for everyone else).
-- x/z/facing are refreshed from the character every Heartbeat.
export type PlayerCombatState = {
	player: Player,
	userId: number,
	alive: boolean,
	hp: number,
	maxHp: number,
	x: number,
	z: number,
	facingX: number,
	facingZ: number,
	invulnerableUntil: number, -- os.clock() time (dodge window, roar, respawn)
	lastCombatAt: number, -- os.clock() of the last damage dealt or taken (regen, music)
	deathsInRoom: number, -- reset on room change; prologue boss assist reads it
	moveSpeed: number, -- current allowed studs/s (items, statuses, attack hold)
	combatEnabled: boolean, -- false in the hub
}

-- Request:InvokeServer result.
export type RequestResult = { ok: boolean, err: string?, data: any? }

-- Init/Start registry handed to every service and controller (docs/tech/ARCHITECTURE.md §1).
export type Registry = {
	Services: { [string]: any },
	Controllers: { [string]: any },
}

return {}
