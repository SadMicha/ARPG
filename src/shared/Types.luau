--!strict
-- Shared Luau types. The save schema is 06 §19.2, version 3 for the Beta (Config/Save.SchemaVersion).
-- Fields are only added through the ordered migrations in Logic/SaveMigration (never by deleting
-- items). Type-only module: it returns an empty table, so requiring it costs nothing.
-- v3 fields are typed optional (`?`) only so the v2 constructors keep compiling while the Beta
-- builders land; after SaveMigration + DataService.reconcile every v3 field is ALWAYS present.

-- Compact item (< 60 bytes when saved). 1-letter keys on purpose.
export type Item = {
	id: number, -- u32 from Profile.nextItemId, unique per profile
	b: number, -- base index into Config/Items.Bases (append-only list)
	r: number, -- rarity 1..4 (Protocol.Rarity)
	il: number, -- item level (hidden from players, folded into Power)
	s: { { number } }, -- up to 3 lines { statIndex (Protocol.Stat), value }; percents as whole numbers
	lp: number?, -- Legendary power index into Config/Legendaries.List (r = 4 only)
	lk: boolean?, -- locked (never sold)
}

export type HeroSave = {
	level: number,
	xp: number, -- XP into the current level
	sparks: { [string]: string }, -- Protocol.SparkSlots key (attack|skill1|skill2|super|special) -> "A"|"B"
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
	-- v2
	firstOpens: { [string]: boolean }, -- Simple Mode first opens done (Protocol.FirstOpen ids)
	freeUpgradeUsed: boolean, -- the first Forge Upgrade is free (03 §7)
	legendaryTaught: boolean, -- "Legendary! It has a special power." shown once
	-- v3
	equipBestSeen: boolean?, -- the Equip Best button's one glow was shown (it appears after equipTaught)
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
	-- v3 (05 §5.5, §7): choices and ranges in Config/UI.Settings; defaults in UI.Settings.Defaults
	colorBlind: string?, -- "off" | "protanopia" | "deuteranopia" | "tritanopia"
	reduceFlashes: boolean?,
	buttonSize: string?, -- "S" | "M" | "L"
	buttonOpacity: number?, -- 0.3..1
	leftHanded: boolean?,
	autoAttack: boolean?, -- off by default (DECISIONS B4)
	allyVfx: number?, -- 0..1 opacity of allies' skill VFX
	lootSweep: boolean?, -- Loot Sweep on room clear (GDD 3.1); on by default
}

export type WorldSave = {
	unlockedZones: { [string]: boolean }, -- Config/Glimmerwood zone ids ("gw1") that can be started
	bossesBeaten: { [string]: boolean }, -- Config/Enemies keys of bosses AND mini-bosses ever beaten
	storyStep: number,
	badLuckMeter: number, -- empty boss kills since the last Legendary (Logic/BadLuck)
	-- v2
	zonesCleared: { [string]: boolean }, -- first clear bonus given (04 §5 "+1 guaranteed Rare")
	highestFloor: number, -- Prism Climb (Beta); 0 until then
	legendariesFound: number, -- 0 = the next Old Thornhorn kill guarantees one (03 §4.2)
	-- v3
	lanternWipes: { [string]: number }?, -- Lumi's Lantern: party wipes in a row per story boss key
	--                                     (Logic/Lantern; reset on a win; never counted in Prism Climb)
	endingSeen: boolean?, -- the wordless launch ending scene played (Queen Clatterclaw, 04 §5)
}

-- One Daily Goal (04 §6). Goals of up to Config/Daily.BankDays days wait; never a timer.
export type DailyGoalSave = {
	id: string, -- Config/Daily.Goals key
	progress: number,
	claimed: boolean,
	issuedDay: number, -- UTC day number (Logic/DailyGoals.dayNumber)
}

export type DailySave = {
	day: number, -- last UTC day the goals were refreshed (0 = never)
	goals: { DailyGoalSave },
	bonusClaimed: { [string]: boolean }, -- tostring(issuedDay) -> the all-3 bonus chest was opened
}

-- Cosmetics stub (07 §4): nothing is sold at Alpha, the shape is reserved so v3 needs no migration.
export type CosmeticsSave = {
	owned: { [string]: boolean },
	equipped: { [string]: string }, -- category ("skin:brann", "glow", "emote") -> cosmetic id
}

export type PurchasesSave = {
	stashTabs: number, -- bought Extra Stash Tabs (0..Config/Shop.Items.stashTab.max)
	receiptIds: { string }, -- last Shop.MaxReceiptIds PurchaseIds already granted (idempotent ProcessReceipt)
	-- v3
	freeStashTab: boolean?, -- the free L20 tab was granted (Items.FreeStashTabLevel)
	supporter: boolean?, -- owns the Supporter of the Light pass (cached; UserOwnsGamePassAsync on join)
	premiumPerk: boolean?, -- Roblox Premium nameplate frame granted (never a gameplay perk)
}

-- Welcome Gifts (07 §2.3, GDD 3.1): one gift per play day for the first 7 play days. Counted by UTC
-- days played, never calendar days: skipping a day pauses the count. Logic/WelcomeGifts.
export type WelcomeSave = {
	claimed: number, -- gifts claimed so far, 0..Config/WelcomeGifts.Days
	lastClaimDay: number, -- UTC day number of the last claim (0 = never)
}

-- Prism Climb (04 §8). bestFloor is the truth; world.highestFloor is kept equal for v2 readers.
export type ClimbSave = {
	unlocked: boolean, -- Queen Clatterclaw beaten (Config/Climb.UnlockBoss)
	bestFloor: number, -- highest Floor cleared (0 = none); Floors up to bestFloor + 1 can be started
	bestTime: number, -- clear time in seconds of bestFloor's best clear (0 = none)
	boardScore: number, -- last score written to the leaderboard (Logic/Leaderboard.encode); 0 = never
	milestones: { [string]: boolean }, -- tostring(floor) -> milestone cosmetic granted (Climb.Milestones)
}

export type Profile = {
	schemaVersion: number,
	createdAt: number,
	lastLogin: number,
	gold: number,
	nextItemId: number,
	activeHero: string, -- "brann" | "mox" (a key of heroes)
	heroes: { [string]: HeroSave }, -- created on first pick; a second hero starts at Heroes.SecondHeroStartLevel
	bag: { Item }, -- max Config/Items.BagSize (30), shared by all heroes
	stash: { Item }, -- max Config/Items.StashSize (60); Rare+ go here when the Bag is full
	world: WorldSave,
	tutorial: TutorialSave,
	settings: Settings,
	flags: { cheatScore: number, lastFlagAt: number? },
	-- v2
	daily: DailySave,
	cosmetics: CosmeticsSave,
	purchases: PurchasesSave,
	-- v3
	welcome: WelcomeSave?,
	climb: ClimbSave?,
	founder: boolean?, -- played the Beta: keeps the Founder nameplate (DECISIONS C1, Config/Beta)
	-- v4
	orbs: { [string]: number }?, -- Config/Orbs.List key -> count (crafting currency, 10 §3)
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
	daily: DailySave,
	cosmetics: CosmeticsSave,
	-- v3
	welcome: WelcomeSave?,
	climb: ClimbSave?,
	founder: boolean?,
	supporter: boolean?, -- purchases.supporter (the rest of purchases stays server-side)
	stashTabs: number?, -- total Stash tabs (base + free + bought); Stash size = this × Items.StashTabSize
	orbs: { [string]: number }?, -- [v4] crafting Orbs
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
	-- Alpha (all optional so existing constructors stay valid)
	ownerUserId: number?, -- summons: the owning player (team = players); nil = enemy
	summonKind: string?, -- summons: Config/Summons key ("gizmo", "turret", "anvilWall")
	expiresAt: number?, -- summons: sim time when it despawns (nil = until broken)
	spawnedAt: number?, -- sim time of the spawn (summon eviction: oldest first)
	miniBoss: boolean?, -- named mini-boss (boss bar, miniboss loot, Daily Goal "bosses")
	partyMult: number?, -- Health multiplier applied at spawn (Logic/PartyScaling)
	-- Beta [v3] (Prism Climb floors and Twists; all optional)
	damageMult: number?, -- × attack damage (ClimbScaling.mult)
	popOnDeath: boolean?, -- Popcorn Twist: a telegraphed pop where it died (Config/Climb.Popcorn)
	keeper: boolean?, -- Crack Keeper: enrages after Climb.KeeperEnrageSeconds (Enemies[key].enrage)
	shield: number?, -- current shield (Support archetype, the Shielded modifier)
}

export type SkillShape = "arc" | "circle" | "line" | "aura" | "projectile" | "summon" | "buff"

-- Shape of every Config/Skills entry. Sparks (Config/Sparks) change these fields through
-- Logic/Sparks.apply; Legendaries add behaviour through Logic/Legendary.resolve.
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
	-- Alpha (Mox, Sparks)
	charges: number?, -- "uses" before the cooldown starts (default 1)
	projectiles: number?, -- projectiles per cast (Budgets.MaxProjectilesPerCast)
	projectileSpeed: number?, -- studs/s (client flight + server travel time)
	bounces: number?, -- Bolt Wrench: extra enemies it jumps to after the first hit
	bounceRange: number?, -- studs between bounce targets
	returns: boolean?, -- Boomerang: flies back along its path and hits again
	summon: string?, -- Config/Summons key placed by this skill
	maxActive: number?, -- this skill's summons alive at once per player
	pullRadius: number?, -- Magnet Mine / pulls: enemies within this radius are pulled
	pullStuds: number?, -- how far a pull moves an enemy toward the centre
	count: number?, -- Triple Drop: number of impacts
	pattern: string?, -- "line" = impacts spaced along the aim direction
	everyNth: number?, -- Heavy Third: every Nth Attack ...
	nthMult: number?, -- ... deals this × damage
	finisherCoef: number?, -- Big Finish: shockwave coefficient at the end
	finisherRadius: number?,
	chain: number?, -- Zap Turret: extra enemies a turret shot jumps to
	tags: { string }?, -- Logic/Legendary targeting: "projectile", "summon", "pull", "movement"
	-- Beta (Vela, the 6 new Legendaries)
	spreadDeg: number?, -- fan width for projectiles > 1 (Split Shot, Hop Back)
	pierce: boolean?, -- "goes through": the projectile hits every enemy on its path
	hopStuds: number?, -- Hop Back: the hero flips this far backwards (also `travel` for AntiCheat)
	marks: number?, -- Constellation: enemies marked per cast (Budgets.MaxMarksPerCast)
	beamsPerMark: number?, -- star beams that hit each marked enemy
	beamInterval: number?, -- seconds between beams
	markTakenMult: number?, -- Hunter's Mark: marked enemies take this × damage from everyone
	slowOnHit: number?, -- seconds of Slow on every hit (Sticky Rain, Frostlace Hood)
	followCaster: boolean?, -- Stargazer Grips: the Arrow Rain circle follows the hero
	chainEveryNth: number?, -- Gleamfork: every Nth Attack hit ...
	chainTargets: number?, -- ... jumps to this many more enemies
	chainRange: number?,
}

-- A Spark option (Config/Sparks). Card text: <= 12 words, no digits, no "%" (02 §3).
export type SparkOption = {
	id: string,
	name: string,
	text: string,
	icon: string,
	set: { [string]: any }?, -- SkillDef fields replaced
	mul: { [string]: number }?, -- SkillDef number fields multiplied
	add: { [string]: number }?, -- SkillDef number fields increased (missing = 0)
}

export type SparkDef = {
	slot: string, -- Protocol.SparkSlots key
	level: number, -- matches the "spark:<slot>" id in Progression.UnlockLadder
	A: SparkOption,
	B: SparkOption,
}

-- A Legendary power (Config/Legendaries.List[lp]).
export type LegendaryDef = {
	id: string,
	name: string,
	slot: string, -- Protocol.GearSlots name
	hero: string?, -- nil = everyone; hero-specific ones only drop for that active hero
	text: string, -- <= 12 words (03 §4.1)
	effect: { [string]: any }, -- { kind = Legendary.Kind.X, ...params } (Logic/Legendary)
}

-- A summon type (Config/Summons). Summons are EnemyRecords with ownerUserId set.
export type SummonDef = {
	key: string,
	typeId: number, -- snapshot typeId (shares the u8 space with Config/Enemies)
	name: string,
	isGizmo: boolean, -- never evicted by the budget rule
	hpOfOwner: number?, -- max Health = this × the owner's max Health; nil = cannot be hurt (turrets)
	radius: number,
	speed: number, -- 0 = static
	coef: number, -- damage = (owner base + item Damage) × coef × level mult
	attacksPerSecond: number, -- <= Budgets.SummonAttacksPerSecond
	range: number,
	duration: number?, -- seconds; nil = until broken
	taunt: boolean?, -- enemies prefer it over players
}

export type HeroDef = {
	id: string,
	name: string,
	title: string,
	playable: boolean, -- false = "coming soon" statue
	fantasy: string,
	difficulty: number,
	startHealth: number,
	baseDamage: number,
	weaponType: string,
	accentHex: string,
	skills: { attack: string, skill1: string, skill2: string, super: string },
	-- Brann: radius/minEnemies/damageTakenMult (Crowd Brace). Mox: summon/rebuildSeconds (Buddy Bot).
	special: { [string]: any },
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
	partyMult: number?, -- [v2] max Health multiplier (Logic/PartyScaling.healthMult); default 1
	-- [v3] Prism Climb (ZoneService fills these from Logic/ClimbScaling + Logic/Twists)
	hpMult: number?, -- × max Health on top of partyMult (floor mult × Twist enemyHpMult)
	damageMult: number?, -- × attack damage (floor mult)
	speedMult: number?, -- × move speed (Zoomies)
	scale: number?, -- model/radius scale (Big Ones)
	popOnDeath: boolean?, -- Popcorn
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

-- ---------------------------------------------------------------------------------------------
-- Alpha: parties, zone runs, rooms

-- Server-side party (PartyService). Same-server only; the Run place rebuilds it from the hand-off.
export type Party = {
	id: string, -- HttpService GUID without braces
	leaderUserId: number,
	members: { number }, -- userIds, leader first, <= Config/Social.Party.MaxSize
	ready: { [number]: boolean },
	open: boolean, -- listed on the Party Board
	zoneId: string?, -- chosen by the leader (Request StartZone)
	countdownEndsAt: number?, -- os.clock() when the leader's countdown teleports everyone
	floor: number?, -- [v3] the Prism Climb Floor of that countdown (zoneId == Climb.ZoneId)
	invites: { [number]: number }, -- invited userId -> os.clock() expiry
	createdAt: number,
}

-- What clients see (StateEvent PartyState / PartyBoard).
export type PartyMemberView = {
	userId: number,
	name: string, -- DisplayName
	heroId: string,
	level: number,
	power: number,
	ready: boolean,
	colorIndex: number, -- 0 = you (cyan) on your own screen is decided by the client; 1..3 = Palette.Party
}

export type PartyView = {
	id: string,
	leaderUserId: number,
	members: { PartyMemberView },
	open: boolean,
	zoneId: string?,
	floor: number?, -- [v3] Prism Climb Floor when zoneId is the climb (every member sees it)
	countdown: number?, -- seconds left, nil = none
}

export type PartySummary = { -- one Party Board row
	id: string,
	leaderName: string,
	zoneId: string?,
	size: number,
	power: number, -- leader's Power
}

-- Hub -> Run hand-off (MemoryStore Places.MemoryStore.PartyHandoff, key = runId). Never TeleportData.
export type PartyHandoff = {
	runId: string,
	partyId: string,
	zoneId: string,
	leaderUserId: number,
	members: { number },
	seed: number, -- RoomPlan seed, so the plan is the same wherever it is rebuilt
	createdAt: number, -- os.time()
	-- v3: Prism Climb runs use zoneId = Config/Climb.ZoneId ("climb") plus these
	floor: number?, -- 1..Climb.MaxFloor
	biome: string?, -- Climb.Biomes key the floor's rooms come from (picked by Logic/ClimbScaling)
	twist: string?, -- Climb.Twists key or nil (Logic/Twists.pick)
}

-- A fight/elite room's enemy pack after the shuffle (Logic/RoomPlan).
export type PackPlan = {
	wave: number, -- 1..waves
	enemy: string, -- Config/Enemies key
	count: number,
	x: number, -- world XZ (mirroring and room origin already applied)
	z: number,
	spread: number,
	elite: boolean,
	modifier: number?, -- Config/Enemies.Elite.Modifiers index (elite only)
}

export type RoomKind = "fight" | "bonus" | "elite" | "arena"

export type RoomPlan = {
	index: number, -- 1..#rooms in run order
	id: string, -- "r1".."r5" (getPlayerRoom value inside a run)
	kind: RoomKind,
	layoutId: string, -- Config/Glimmerwood.Layouts id, Bonus kind id, or "arena"
	mirror: boolean, -- X flipped around the room centre
	bonusKind: string?, -- "treasure" | "crystalSmash" | "lanternGuard"
	cx: number, -- room centre (world)
	cz: number,
	sizeX: number,
	sizeZ: number,
	entranceX: number,
	entranceZ: number,
	exitX: number,
	exitZ: number,
	waves: number,
	packs: { PackPlan },
	trail: { number }, -- golden trail points, flat x1, z1, x2, z2, ... (world)
}

export type ZoneRunPlan = {
	zoneId: string,
	seed: number,
	level: number, -- zone level (fixed per zone, Config baseLevel; 10 §1.1)
	partySize: number,
	originX: number,
	originZ: number,
	rooms: { RoomPlan },
}

-- Room layout as authored in Config/Glimmerwood.Layouts (local coordinates, room centre = 0,0;
-- the entrance is on the +Z edge, the exit on the -Z edge, so runs advance toward -Z).
export type RoomLayout = {
	id: string,
	size: { number }, -- { sizeX, sizeZ } <= 70 × 70
	entrance: { number }, -- { x, z }
	exit: { number },
	packSpots: { { number } }, -- { x, z } where packs may stand (shuffled per run)
	trail: { { number } }, -- path waypoints entrance -> exit (golden trail)
	props: { { kind: string, x: number, z: number, sizeX: number, sizeZ: number, height: number } },
}

-- ---------------------------------------------------------------------------------------------
-- Beta: shop, cosmetics, Welcome Gifts, Prism Climb, leaderboard, Show-off Stage, LiveConfig

-- A cosmetic (Config/Shop.Cosmetics). Looks only: never Power, Gold, XP, items or drop rates.
export type CosmeticDef = {
	id: string,
	name: string,
	category: string, -- cosmetics.equipped key: "skin:<heroId>" | "glow" | "emote" | "nameplate" |
	--                   "title" | "back" | "frame" | "follower" | "spotlight" | "badge"
	source: string, -- "shop" | "gift" | "climb" | "beta" | "pass" | "premium" | "level"
	icon: string, -- Assets/AssetIds.Images key
	colorHex: string?, -- placeholder look (glows, nameplates, frames)
}

-- A Shop entry (Config/Shop.Items). kind decides how ShopService grants it (Logic/ShopGrant).
export type ShopItemDef = {
	id: string,
	kind: string, -- "pass" (Game Pass) | "stashTab" (Developer Product, stacks to max) | "cosmetic"
	name: string,
	robux: number?, -- price shown with the Robux icon (nil = Gold-only)
	priceGold: number?, -- Gold price (Gold-only cosmetics; spent with InventoryService.spendGold)
	passId: number?, -- Game Pass id, 0 = not created yet (ShopService hides the buy button)
	productId: number?, -- Developer Product id, 0 = not created yet
	cosmetics: { string }?, -- Config/Shop.Cosmetics ids granted
	max: number?, -- stashTab: most a player can own
	order: number, -- shop listing order (earnable looks first, 07 §4.5)
}

export type WelcomeGiftDef = {
	kind: string, -- "gold" | "item" | "cosmetic"
	amount: number?, -- gold
	rarity: number?, -- item: guaranteed rarity for the weakest slot
	ids: { string }?, -- cosmetic ids (day 7 grants the back-item and the title)
	icon: string, -- Assets/AssetIds.Images key (the silhouette uses the same icon)
}

-- One Prism Climb Twist (Config/Climb.Twists, Logic/Twists). Exactly one per climb from Floor 4.
export type TwistDef = {
	id: string,
	name: string, -- <= 4 words, shown with a big icon before entering
	icon: string,
	enemyCountMult: number, -- 1 = unchanged
	enemyHpMult: number,
	enemyScale: number,
	speedMult: number, -- heroes AND enemies (Zoomies)
	popOnDeath: boolean, -- Popcorn: every enemy pops a small telegraphed circle where it died
	lootBonus: number, -- 0.15 = +15% item drops
}

-- Leaderboard row (Request LeaderboardFetch data).
export type LeaderboardRow = {
	rank: number,
	userId: number,
	name: string, -- DisplayName (resolved server-side)
	floor: number,
	seconds: number, -- clear time of that floor
}

-- Show-off Stage card (StateEvent ShowoffCard, Request ShowoffStage) and Inspect (Request Inspect).
export type ShowoffCard = {
	userId: number,
	name: string,
	heroId: string,
	level: number,
	power: number,
	legendary: string?, -- name of the best worn Legendary
	emote: string?, -- equipped emote cosmetic id
	supporter: boolean, -- gold spotlight
	founder: boolean,
}

export type InspectView = {
	userId: number,
	name: string,
	heroId: string,
	level: number,
	power: number,
	gear: { [string]: Item }, -- read-only copy of the active hero's gear
	equipped: { [string]: string }, -- cosmetics.equipped
	founder: boolean,
	supporter: boolean,
}

-- Request:InvokeServer result.
export type RequestResult = { ok: boolean, err: string?, data: any? }

-- Init/Start registry handed to every service and controller (docs/tech/ARCHITECTURE.md §1).
export type Registry = {
	Services: { [string]: any },
	Controllers: { [string]: any },
}

return {}
