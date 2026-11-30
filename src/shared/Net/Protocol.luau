--!strict
-- Wire-level enums shared by server and client. Numbers here go over the network or into saves,
-- so never renumber an existing value; append new ones. Zero requires (tests load this file).
--
-- Remote signatures (see Net/Remotes and docs/tech/ARCHITECTURE.md):
--   UseSkill:FireServer(slot: number, aim: Vector2)        aim = world XZ target point
--   Dodge:FireServer(dir: Vector2)                         dir = XZ direction (normalized by server)
--   Intent:FireServer(action: number, arg: any)            arg shape per IntentArg below
--   Request:InvokeServer(kind: number, arg: any) -> RequestResult
--   Snapshots    S->C buffer  (Logic/SnapshotCodec)
--   CombatEvents S->C buffer  (Logic/CombatEventCodec)
--   Projectiles  S->C { ProjectileSpawned | ProjectileEnded } (not used by Brann in the MVP)
--   StateEvents  S->C { StateEvent }   batched array, each { k = StateEvent.X, ...payload }

local Protocol = {}

-- Skill slots (01 §2). Index = UseSkill slot argument; key = Config/Heroes skill key.
Protocol.Slot = table.freeze({
	Attack = 1,
	Skill1 = 2,
	Skill2 = 3,
	Super = 4,
})
Protocol.SlotKey = table.freeze({ "attack", "skill1", "skill2", "super" })

Protocol.GearSlots = table.freeze({ "Weapon", "Helmet", "Armor", "Gloves", "Boots", "Charm" })

Protocol.Rarity = table.freeze({ Common = 1, Magic = 2, Rare = 3, Legendary = 4 })

-- Stat index used in Item.s lines and Config/Items.Stats.
Protocol.Stat = table.freeze({ Damage = 1, Health = 2, Crit = 3, Cooldown = 4, MoveSpeed = 5 })

-- Intent:FireServer(action, arg). AntiCheatService validates `arg` by IntentArg before dispatch.
Protocol.IntentAction = table.freeze({
	Pickup = 1, -- arg: item id (u32). Tap a loot label. Walking over loot needs no remote.
	Equip = 2, -- arg: item id in the Bag
	Sell = 3, -- arg: item id in the Bag (hidden in Simple Mode, valid from L9)
	Lock = 4, -- arg: item id (toggles)
	PickHero = 5, -- arg: hero id string ("brann"); prologue statue "Play" button
	TutorialAck = 6, -- arg: TutorialAck string; client-only steps such as "bagOpened"
	SetSetting = 7, -- arg: { key: string, value: string | number | boolean }
	Upgrade = 8, -- arg: item id (Forge, post-MVP; reject in the MVP)
	ChooseSpark = 9, -- arg: { slot: string, pick: "A" | "B" } (post-MVP; reject in the MVP)
})

-- Argument kinds the gate checks: "id" = integer 1..2^32-1, "string" = <= 32 chars,
-- "setting" = { key: string <= 32, value: string <= 32 | finite number | boolean },
-- "spark" = { slot: string, pick: "A" | "B" }.
Protocol.IntentArg = table.freeze({
	[1] = "id",
	[2] = "id",
	[3] = "id",
	[4] = "id",
	[5] = "string",
	[6] = "string",
	[7] = "setting",
	[8] = "id",
	[9] = "spark",
})

-- Client-only tutorial steps the server cannot observe (sent as Intent TutorialAck).
Protocol.TutorialAck = table.freeze({
	BagOpened = "bagOpened",
	PromptSeen = "promptSeen",
})

-- Settings keys accepted by SetSetting (Types.Settings).
Protocol.SettingKeys = table.freeze({
	shake = "string", -- "off" | "low" | "full"
	numbers = "string", -- "all" | "mine" | "off"
	autoSell = "boolean",
	batterySaver = "boolean",
	slowMotion = "boolean",
	music = "number", -- 0..1
	sfx = "number",
	ui = "number",
	uiScale = "number", -- multiplier on the automatic UI scale, Config/UI.UserScaleRange (05 §7)
})

-- Request:InvokeServer(kind, arg) -> { ok: boolean, err: string?, data: any? }. Max 2/s.
Protocol.RequestKind = table.freeze({
	GetProfile = 1, -- arg: nil. data: Types.ClientProfile (the client's read-only copy)
	StartZone = 2, -- arg: zone id string ("arenaReplay"). Hub-stub Map; ZoneService decides.
	ReturnToHub = 3, -- arg: nil. Leave a replay/test zone.
})

-- StateEvents: reliable, batched once per frame per player. Payload fields listed per kind.
Protocol.StateEvent = table.freeze({
	-- Profile and hero
	Profile = 1, -- { profile: ClientProfile } full copy (on load and after big changes)
	HeroStats = 2, -- { level, xp, xpToNext, power, maxHealth, moveSpeed } any change
	LevelUp = 3, -- { level, unlocks: { string } } unlock ids from Config/Progression.UnlockLadder
	Unlock = 4, -- { id: string } RESERVED: not sent in the MVP (every unlock arrives with LevelUp);
	--              for post-MVP unlocks granted outside a level-up. Audio/Tutorial already listen.
	Gold = 5, -- { gold, delta, x: number?, z: number? } x/z = where coins fly from
	BagAdded = 6, -- { item: Item, isUpgrade: boolean, delta: number } delta = Power vs worn
	BagRemoved = 7, -- { itemId, reason: "equip" | "sell" | "autoSell" | "stash" }
	Equipped = 8, -- { slot: string, item: Item, unequippedId: number? } old item goes to the Bag
	ItemLocked = 9, -- { itemId, locked: boolean }
	Toast = 10, -- { key: string, text: string, icon: string? } "Bag full! Sent to Stash." etc.
	-- Loot on the ground (client-visual; server keeps the records)
	LootDropped = 20, -- { itemId, item: Item, x, z, isUpgrade: boolean, delta: number, fromX, fromZ }
	LootPicked = 21, -- { itemId }
	LootExpired = 22, -- { itemId }
	OrbDropped = 23, -- { orbId, x, z }
	OrbTaken = 24, -- { orbId, heal: number } picked up (heal > 0)
	OrbExpired = 25, -- { orbId } timed out on the ground: fade out in place, no pickup sound
	-- Hero combat state
	Health = 30, -- { hp, maxHp, shield: number? }
	Status = 31, -- { status: Status, duration: number, mult: number? } (no HUD icon in the MVP yet)
	Died = 32, -- { respawnIn: number }  0 = instant (prologue)
	Respawned = 33, -- { x, z, hp }
	SkillRejected = 34, -- { slot, reason: string, readyIn: number } client fixes its cooldown UI
	Dodged = 35, -- { chargesLeft, rechargeIn }
	-- Enemies (positions come from Snapshots)
	EntityDied = 40, -- { id, typeId, x, z, elite: boolean } death burst
	Telegraph = 41, -- { tid, entityId, shape: TelegraphShape, x, z, dirX, dirZ, radius, halfAngle,
	--                  length, width, duration, followUserId: number?, followFor: number? } red grow-fill
	--   Units: x/z/radius/length in studs; radius (circle, cone) and length (line) are the attack
	--   reach measured from the attacker's centre; halfAngle in radians (cone); width is always 0
	--   in the MVP (no line attacks); duration and followFor in sim seconds (divide by TimeScale).
	--   followFor > 0: the shape tracks followUserId's hero for that long, then locks in place.
	TelegraphEnd = 42, -- { tid, hit: boolean }
	EliteSpawned = 43, -- { id, modifier: string, modifierId: string } modifier = display name
	--                     (Config/Enemies.Elite.Modifiers[*].name), modifierId = its id
	-- Zone flow
	Room = 50, -- { roomId, state: "locked" | "fighting" | "cleared" } on every room change;
	--            roomId "hub" = combat off (clients switch skills/HUD on this, nothing else)
	Wave = 51, -- { roomId, wave, of } (informational; no HUD in the MVP)
	BossStart = 52, -- { entityId, name, maxHp, phases: { number } } camera far preset, boss bar
	BossPhase = 53, -- { entityId, phase }
	BossEnd = 54, -- { entityId, defeated: boolean }
	TimeScale = 55, -- { scale } prologue slow motion; clients scale enemy anim + telegraph fill
	Portal = 56, -- { open: boolean, x, z } (informational; the portal model itself replicates)
	Teleport = 57, -- { target: "hub" | "arenaReplay" | "prologue", text: string }
	-- Tutorial (05 §2)
	TutorialBeat = 60, -- { beat: TutorialBeat, prompt: string?, ghost: string?, targetX, targetZ }
	TutorialBeatDone = 61, -- { beat }
	Funnel = 62, -- { step } debugging echo of an analytics funnel step (Studio only)
})

-- CombatEvents (unreliable, Logic/CombatEventCodec). id = entity id, 0 = the recipient's hero.
Protocol.CombatEventKind = table.freeze({
	Damage = 1, -- amount = damage on an enemy (white number, "!" if Crit)
	PlayerHit = 2, -- amount = damage taken by the recipient (red number)
	Heal = 3, -- amount = heal on the recipient (green "+")
	PerfectDodge = 4, -- amount = 0, cyan flash
	Shield = 5, -- amount = shield absorbed
})

Protocol.CombatFlag = table.freeze({
	Crit = 1,
	Mine = 2, -- caused by the recipient
	Ally = 4, -- caused by another player (hidden by default)
	Boss = 8, -- target is a boss
	Kill = 16, -- killing blow
})

-- Snapshot entity state (AIService writes, EntityRenderer picks the animation).
Protocol.EntityState = table.freeze({
	Spawning = 0,
	Idle = 1,
	Notice = 2,
	Approach = 3,
	Telegraph = 4,
	Attack = 5,
	Recover = 6, -- also the boss "tired" opening
	Stunned = 7,
	Roar = 8, -- boss phase change, invulnerable
	Dead = 9,
})

-- Snapshot flag bits (u8).
Protocol.EntityFlag = table.freeze({
	Elite = 1,
	Boss = 2,
	Summon = 4,
	Slowed = 8,
	Stunned = 16,
	Invulnerable = 32,
	HitFlash = 64, -- set for one snapshot after a hit (backup for lost CombatEvents)
	Aggro = 128, -- fighting a player (drives the music Fight stem)
})

Protocol.Status = table.freeze({ Slow = 1, Stun = 2 })

Protocol.TelegraphShape = table.freeze({ Circle = 1, Cone = 2, Line = 3 })

-- Prologue beats in order (05 §2). Prompts live in Config/Zones.Beats.
Protocol.TutorialBeat = table.freeze({
	PickHero = 1,
	Move = 2,
	Attack = 3,
	Grab = 4,
	OpenBag = 5,
	Equip = 6,
	Dodge = 7,
	FirstSkill = 8,
	Crowd = 9, -- no prompt; first health orb under 60% Health
	SecondSkill = 10,
	Elite = 11,
	Fountain = 12,
	BossIntro = 13,
	BossPhase2 = 14,
	Super = 15,
	Portal = 16,
	HubMap = 17,
	Done = 18,
})

-- FTUE funnel (05 §9) for AnalyticsService:LogOnboardingFunnelStepEvent. Steps must stay 1..N.
Protocol.Funnel = table.freeze({
	HeroPicked = 1,
	FirstKill = 2,
	FirstEquip = 3,
	FirstDodge = 4,
	BossStart = 5,
	BossKill = 6,
	HubReached = 7,
	FirstZoneStarted = 8,
})
Protocol.FunnelName = table.freeze({
	"Hero Picked",
	"First Kill",
	"First Equip",
	"First Dodge",
	"Boss Start",
	"Boss Kill",
	"Hub Reached",
	"First Zone Started",
})

-- CollectionService tags and attributes WorldBuilder puts on the map (06 §15).
Protocol.Tag = table.freeze({
	RoomBounds = "RoomBounds", -- invisible Part; attribute RoomId
	SpawnPoint = "SpawnPoint", -- attributes RoomId, SpawnId
	Interactable = "Interactable", -- attribute InteractId (see InteractId)
	Occluder = "Occluder", -- camera fades it when between camera and hero
	Door = "Door", -- attribute DoorId
})

Protocol.Attr = table.freeze({
	RoomId = "RoomId",
	SpawnId = "SpawnId",
	InteractId = "InteractId",
	DoorId = "DoorId",
	HeroId = "HeroId", -- on hero statues
})

Protocol.InteractId = table.freeze({
	StatueBrann = "statue_brann",
	StatueVela = "statue_vela",
	StatueMox = "statue_mox",
	Portal = "portal",
	MapStand = "mapStand",
	Fountain = "fountain", -- prefix; full id "fountain_<roomId>"
})

return Protocol
