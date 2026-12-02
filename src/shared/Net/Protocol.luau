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
--   Projectiles  S->C { ProjectileSpawned | ProjectileEnded } batched (see Projectile below)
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

-- Spark keys in HeroSave.sparks: the 4 skill slots + the Special (02 §3).
Protocol.SparkSlots = table.freeze({ "attack", "skill1", "skill2", "super", "special" })

Protocol.GearSlots = table.freeze({ "Weapon", "Helmet", "Armor", "Gloves", "Boots", "Charm" })

Protocol.Rarity = table.freeze({ Common = 1, Magic = 2, Rare = 3, Legendary = 4 })

-- Stat index used in Item.s lines and Config/Items.Stats.
Protocol.Stat = table.freeze({ Damage = 1, Health = 2, Crit = 3, Cooldown = 4, MoveSpeed = 5 })

-- Intent:FireServer(action, arg). AntiCheatService validates `arg` by IntentArg (Logic/ArgCheck)
-- before dispatch. Owner = the one service that registers the handler (docs/tech/ARCHITECTURE.md).
Protocol.IntentAction = table.freeze({
	Pickup = 1, -- arg: item id (u32). Tap a loot label. Walking over loot needs no remote.
	Equip = 2, -- arg: item id in the Bag
	Sell = 3, -- arg: item id in the Bag or Stash (valid from L9, "sellJunk")
	Lock = 4, -- arg: item id in the Bag, Stash or gear (toggles)
	PickHero = 5, -- arg: hero id string. Prologue statue "Play" button (ZoneService)
	TutorialAck = 6, -- arg: TutorialAck string; client-only steps such as "bagOpened"
	SetSetting = 7, -- arg: { key: string, value: string | number | boolean }
	Upgrade = 8, -- arg: item id (Forge Upgrade; hub only, near the Forge, from L9)
	ChooseSpark = 9, -- arg: { slot: SparkSlots key, pick: "A" | "B" }
	-- Alpha
	Respec = 10, -- arg: SparkSlots key, or "all". Clears picks (hub only, free, 02 §5)
	SellJunk = 11, -- arg: nil. Sells every Bag item that is not an upgrade, not Rare+, not locked
	StashMove = 12, -- arg: { itemId: number, to: "bag" | "stash" } (hub only, near the Stash)
	ClaimDaily = 13, -- arg: index 0..9. 1..9 = daily.goals[index]; 0 = the oldest ready bonus chest
	PartyReady = 14, -- arg: boolean
	QuickChat = 15, -- arg: index 1..#Config/Social.QuickChat.Lines
	QuickPing = 16, -- arg: { x: number, z: number } world point (map ping)
	SwitchHero = 17, -- arg: hero id string. Hub Hero station: switch, or create at L6 (02 §1.2)
	-- v4
	Craft = 18, -- arg: { itemId: number, orb: Config/Orbs key } Forge Craft tab (hub, near the Forge, L13)
})

-- Argument kinds the gate checks (Logic/ArgCheck): "id" = integer 1..2^32-1, "string" = <= 32
-- chars, "setting" = { key: string <= 32, value: string <= 32 | finite number | boolean },
-- "spark" = { slot: string, pick: "A" | "B" }, "none" = nil, "index" = integer 0..255,
-- "boolean", "stashMove" = { itemId: id, to: "bag" | "stash" }, "point" = { x, z } finite numbers
-- inside ±4095 studs, "userId" = a non-zero integer within ±2^53 (Roblox UserIds pass 2^32, and
-- Studio test players are negative). [v4] "craft" = { itemId: id, orb: string }.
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
	[10] = "string",
	[11] = "none",
	[12] = "stashMove",
	[13] = "index",
	[14] = "boolean",
	[15] = "index",
	[16] = "point",
	[17] = "string",
	[18] = "craft",
})

-- Client-only tutorial steps the server cannot observe (sent as Intent TutorialAck).
-- Alpha: "firstOpen:<FirstOpen id>" marks a Simple Mode first open as done (tutorial.firstOpens).
Protocol.TutorialAck = table.freeze({
	BagOpened = "bagOpened",
	PromptSeen = "promptSeen",
	SparkCardSeen = "sparkCardSeen", -- the one guided Spark moment was shown (tutorial.sparkTaught)
	FirstOpenPrefix = "firstOpen:",
	EquipBestSeen = "equipBestSeen", -- [v3] the Equip Best button's one glow was shown
})

-- Systems with a Simple Mode first open (05 §3.1 step 3). Keys of tutorial.firstOpens.
Protocol.FirstOpen = table.freeze({
	Map = "map",
	Hero = "hero",
	Stash = "stash",
	Board = "board",
	Forge = "forge",
	Daily = "daily",
	-- [v3]
	Shop = "shop",
	Climb = "climb",
	Gifts = "gifts",
	Leaderboard = "leaderboard",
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
	-- [v3] complete Settings (05 §5.5, §7); allowed values in Config/UI.Settings.Choices / Ranges
	colorBlind = "string", -- "off" | "protanopia" | "deuteranopia" | "tritanopia"
	reduceFlashes = "boolean",
	buttonSize = "string", -- "S" | "M" | "L"
	buttonOpacity = "number", -- 0.3..1
	leftHanded = "boolean",
	autoAttack = "boolean",
	allyVfx = "number", -- 0..1
	lootSweep = "boolean",
})

-- Request:InvokeServer(kind, arg) -> { ok: boolean, err: string?, data: any? }. Max 2/s.
-- Errors are short keys (UI.Errors) the client turns into a toast.
Protocol.RequestKind = table.freeze({
	GetProfile = 1, -- arg: nil. data: Types.ClientProfile (the client's read-only copy)
	StartZone = 2, -- arg: zone id ("gw1".."gw3"; "arenaReplay" in the MVP hub stub). Solo: travel
	--               now. Party leader: sets the zone and starts the Ready countdown (PartyService).
	ReturnToHub = 3, -- arg: nil. Leave a run (keeps all loot and XP; the run goes on for others)
	-- Alpha
	PartyCreate = 4, -- arg: nil. data: Types.PartyView
	PartyInvite = 5, -- arg: userId of a player on this server. Sends them PartyInvite
	PartyAccept = 6, -- arg: party id. Accept an invite or "Join" an open Party Board row
	PartyLeave = 7, -- arg: nil
	PartyKick = 8, -- arg: userId (leader only)
	GetMapData = 9, -- arg: nil. data: MapData (hub: islands + zones; run: the room map)
	GetPartyBoard = 10, -- arg: nil. data: { Types.PartySummary } (<= Config/Social.Party.BoardRows)
	SetPartyOpen = 11, -- arg: nil. Leader toggles the party's Board listing
	-- [v3] Beta. Every Beta request first checks its LiveConfig kill switch (err "featureOff").
	EquipBest = 12, -- arg: nil. data: { itemIds: { number } } equipped (InventoryService; needs
	--                tutorial.equipTaught; never swaps out a worn Legendary; same checks as Equip)
	ClaimWelcomeGift = 13, -- arg: nil. data: { index, gift } (DailyService; hub only, L11, one per UTC day)
	BuyCosmetic = 14, -- arg: Config/Shop.Items id (cosmetics, "stashTab", "supporter"). Gold items are
	--                   granted now; Robux items: the SERVER prompts (MarketplaceService) and grants in
	--                   ProcessReceipt / PromptGamePassPurchaseFinished. data: { prompted: boolean }
	--                   (ShopService; hub only, L15; err "owned" | "maxReached" | "notEnoughGold" |
	--                   "notForSale" when the id is 0)
	EquipCosmetic = 15, -- arg: Config/Shop.Cosmetics id. Equips into its category; the id already
	--                     equipped there unequips it (toggle). Must be owned. (ShopService)
	Inspect = 16, -- arg: userId of a player in the same hub. data: Types.InspectView (HubService)
	LeaderboardFetch = 17, -- arg: LeaderboardTab ("top" | "friends"). data: { rows: { LeaderboardRow },
	--                        me: LeaderboardRow? } (LeaderboardService, cached)
	StartClimb = 18, -- arg: Floor 1..Config/Climb.MaxFloor (<= climb.bestFloor + 1). Solo: travel now;
	--                  party leader: Ready countdown, like StartZone (PartyService)
	ShowoffStage = 19, -- arg: nil. data: { cards: { ShowoffCard } } everyone on the stage now
	--                    (HubService; joiners draw the cards; changes arrive as ShowoffCard events)
})
-- [v3] LeaderboardFetch tabs.
Protocol.LeaderboardTab = table.freeze({ Top = "top", Friends = "friends" })
-- MapData (GetMapData):
--   hub: { islands = { { id, name, unlocked, zones = { { id, name, unlocked, cleared,
--          recommendedPower, status = "ok" | "hard" | "locked", boss: string, bossName: string?,
--          baseLevel: number, label: string? } } } } }  (label = short map tag, e.g. "Boss")
--   run: { zoneId, rooms = { RoomOutline & { cleared: boolean, current: boolean } } }
--        (RoomOutline: see StateEvent ZoneStart)
--   [v3] hub islands also list "Coralcrest" (= Config/Coralcrest.Biome.id; island ids are the
--        Config biome ids, compare against those), and the hub shape gains
--        climb = { unlocked, bestFloor, maxFloor, nextFloor, recommendedPower, status } (the crack
--        pin; nextFloor = the hardest Floor the player may start now).

-- Request arg kinds (same kinds as IntentArg; checked by Logic/ArgCheck).
Protocol.RequestArg = table.freeze({
	[1] = "none",
	[2] = "string",
	[3] = "none",
	[4] = "none",
	[5] = "userId",
	[6] = "string",
	[7] = "none",
	[8] = "userId",
	[9] = "none",
	[10] = "none",
	[11] = "none",
	-- [v3]
	[12] = "none",
	[13] = "none",
	[14] = "string",
	[15] = "string",
	[16] = "userId",
	[17] = "string",
	[18] = "index",
	[19] = "none",
})

-- StateEvents: reliable, batched once per frame per player. Payload fields listed per kind.
Protocol.StateEvent = table.freeze({
	-- Profile and hero
	Profile = 1, -- { profile: ClientProfile } full copy (on load and after big changes)
	HeroStats = 2, -- { level, xp, xpToNext, power, maxHealth, moveSpeed, catchUp: boolean } any change
	--               (catchUp = this hero gets the catch-up XP bonus, Progression.CatchUpMult)
	LevelUp = 3, -- { level, unlocks: { string } } unlock ids from Config/Progression.UnlockLadder
	Unlock = 4, -- { id: string } an unlock granted outside a level-up. Alpha ids: "zone:<zoneId>"
	--              (a Map zone opened by a clear; ClientState marks world.unlockedZones).
	Gold = 5, -- { gold, delta, x: number?, z: number? } x/z = where coins fly from
	BagAdded = 6, -- { item: Item, isUpgrade: boolean, delta: number } delta = Power vs worn
	BagRemoved = 7, -- { itemId, reason: "equip" | "sell" | "autoSell" | "stash" }
	Equipped = 8, -- { slot: string, item: Item, unequippedId: number? } old item goes to the Bag
	ItemLocked = 9, -- { itemId, locked: boolean }
	Toast = 10, -- { key: string, text: string, icon: string? } "Bag full! Sent to Stash." etc.
	-- Alpha: Stash, Forge, Sparks, heroes (11-19)
	StashAdded = 11, -- { item: Item, reason: "move" | "bagFull" | "leftBehind" }
	StashRemoved = 12, -- { itemId, reason: "move" | "sell" }
	ItemUpgraded = 13, -- { item: Item, cost: number, free: boolean, orb: string? } same id, new stats.
	--                    [v4] orb set = a Craft (rarity and lines may change, il stays)
	SparksChanged = 14, -- { heroId, sparks: { [slot]: "A" | "B" } } after ChooseSpark / Respec
	SparkOffer = 15, -- { slots: { string } } unpicked unlocked Sparks; sent after a room clear or in
	--                  the hub, never mid-fight (02 §3). Empty list = nothing waiting.
	HeroSwitched = 16, -- { heroId, hero: HeroSave } the active hero changed (Hero station)
	SoldJunk = 17, -- { count, gold } Sell junk result (Gold arrives separately as Gold)
	TutorialFlag = 18, -- { key: string, value: boolean, sub: string? } a tutorial flag the server set
	--                    after login (sub = firstOpens key when key == "firstOpens")
	LegendaryFound = 19, -- { itemId, legendaryId, name, userId, playerName } to the finder AND
	--                      their party: "[Name] found a Legendary!" (03 §5)
	-- Loot on the ground (client-visual; server keeps the records)
	LootDropped = 20, -- { itemId, item: Item, x, z, isUpgrade: boolean, delta: number, fromX, fromZ }
	LootPicked = 21, -- { itemId }
	LootExpired = 22, -- { itemId }
	OrbDropped = 23, -- { orbId, x, z }
	OrbTaken = 24, -- { orbId, heal: number } picked up (heal > 0)
	OrbExpired = 25, -- { orbId } timed out on the ground: fade out in place, no pickup sound
	BadLuck = 26, -- { meter, pityAt } orange meter under the minimap (after every boss kill)
	-- Hero combat state
	Health = 30, -- { hp, maxHp, shield: number? }
	Status = 31, -- { status: Status, duration: number, mult: number? } (no HUD icon in the MVP yet)
	Died = 32, -- { respawnIn: number }  0 = instant (prologue)
	Respawned = 33, -- { x, z, hp }
	SkillRejected = 34, -- { slot, reason: string, readyIn: number } client fixes its cooldown UI.
	--                     reason: "cooldown" | "dead" | "hub" | "locked" | "range" | "stunned" |
	--                     "summonLimit" | "noGizmo" | "reset" (cooldowns refunded: readyIn 0)
	Dodged = 35, -- { chargesLeft, rechargeIn }
	-- Alpha: co-op (36-39)
	ReviveRing = 36, -- { userId, x, z, secondsLeft, progress } broadcast to the run while a hero is
	--                  down in co-op; progress 0..1 = ally standing time / Combat.Respawn.reviveStandSeconds
	Revived = 37, -- { userId, byUserId }
	SummonSpawned = 38, -- { id, ownerUserId, kind, expiresIn: number? } entity id of a summon
	--                     (positions come from Snapshots; the Summon flag is set there)
	AfkWarning = 39, -- { secondsLeft } "Still there?" (AntiCheat.AfkWarnSeconds); 0 = cleared
	-- Enemies (positions come from Snapshots)
	EntityDied = 40, -- { id, typeId, x, z, elite: boolean } death burst
	Telegraph = 41, -- { tid, entityId, shape: TelegraphShape, x, z, dirX, dirZ, radius, halfAngle,
	--                  length, width, duration, followUserId: number?, followFor: number?,
	--                  inverted: boolean?, tide: boolean? } red grow-fill
	--   [v3] inverted = the danger is everywhere EXCEPT this circle (a Coralcrest sandbar); tide =
	--   this is the Queen's tide flood warning (VFX/audio pick the water look and sound).
	--   Units: x/z/radius/length in studs; radius (circle, cone) and length (line) are the attack
	--   reach measured from the attacker's centre; halfAngle in radians (cone); width = the line's
	--   half-width in studs (0 for circles and cones); duration and followFor in sim seconds
	--   (divide by TimeScale).
	--   followFor > 0: the shape tracks followUserId's hero for that long, then locks in place.
	TelegraphEnd = 42, -- { tid, hit: boolean }
	EliteSpawned = 43, -- { id, modifier: string, modifierId: string } modifier = display name
	--                     (Config/Enemies.Elite.Modifiers[*].name), modifierId = its id
	LinkBeam = 44, -- { fromId, toId, on: boolean } Support archetype's gold beam to the ally it shields
	Dizzy = 45, -- { id, seconds } boss opening (Old Thornhorn hit a crystal rock): stars + bar flash
	-- Zone flow
	Room = 50, -- { roomId, state: "locked" | "fighting" | "cleared" } on every room change;
	--            roomId "hub" = combat off (clients switch skills/HUD on this, nothing else)
	Wave = 51, -- { roomId, wave, of } (informational; no HUD in the MVP)
	BossStart = 52, -- { entityId, name, maxHp, phases: { number }, subtitle: string?, miniBoss: boolean }
	--                 camera far preset, boss bar; subtitle = name-card line, miniBoss = small bar style
	BossPhase = 53, -- { entityId, phase }
	BossEnd = 54, -- { entityId, defeated: boolean }
	TimeScale = 55, -- { scale, roomId } prologue slow motion, sent only to that room's audience;
	--                 clients scale enemy anim + telegraph fill (and reset to 1 on Teleport)
	Portal = 56, -- { open: boolean, x, z } (informational; the portal model itself replicates)
	Teleport = 57, -- { target: "hub" | "arenaReplay" | "prologue" | "run", text: string, zoneId: string? }
	--                travel screen; TravelService sends it before a teleport or in-place move
	-- Tutorial (05 §2)
	TutorialBeat = 60, -- { beat: TutorialBeat, prompt: string?, ghost: string?, targetX, targetZ }
	TutorialBeatDone = 61, -- { beat }
	Funnel = 62, -- { step } debugging echo of an analytics funnel step (Studio only)
	-- Alpha: zone runs (70-79)
	ZoneStart = 70, -- { zoneId, name, level, rooms: { RoomOutline }, lumiLine: string?,
	--                 biome: string?, floor: number?, twistId: string? }
	--   [v3] biome = Config biome id of this run (Climb floors pick one); floor/twistId = set only on
	--   a Prism Climb run (Config/Climb.Twists id, nil below TwistFromFloor).
	--   RoomOutline = { index, kind, id: string (live room id), cx, cz, sizeX, sizeZ (studs),
	--                   bonusKind: BonusKind? }
	ZoneEnd = 71, -- { zoneId, cleared: boolean, firstClear: boolean, nextZoneId: string? } loot
	--               fountain + 2 portals (Hub / Next Zone) after the last fight
	GoldenTrail = 72, -- { roomId, points: { number } } flat x1, z1, x2, z2 ... to the next door;
	--                   empty points = hide the trail
	BonusRoom = 73, -- { roomId, kind, state: "start" | "progress" | "done" | "failed", progress,
	--                 goal, secondsLeft } Treasure / Crystal Smash / Lantern Guard
	LumiLine = 74, -- { key: string, text: string } one-line bark with portrait (<= 12 words)
	Countdown = 75, -- { seconds, reason: "party" | "travel", floor: number? } 0 = cancelled
	--                 [v3] floor = the Prism Climb Floor the party is about to start (nil = a zone)
	TravelFailed = 76, -- { text } teleport failed after the retries: "Try again" (06 §14)
	PortalsOpen = 77, -- { hubX, hubZ, nextX, nextZ, nextZoneId: string?, nextFloor: number? } end-of-zone
	--                   portals; [v3] nextFloor = the Prism Climb Next Floor portal's floor (nil = none)
	-- Alpha: party and Quick Chat (80-89)
	PartyState = 80, -- { party: PartyView? , reason: string? } nil party = not in one
	--                  (reason "kicked" | "left" | "disbanded")
	PartyInvite = 81, -- { partyId, fromUserId, fromName, expiresIn }
	PartyBoard = 82, -- { parties: { PartySummary } } pushed to hub players near the Board on change
	QuickChat = 83, -- { userId, line: number?, x: number?, z: number? } bubble (line) or map ping (x, z)
	-- Alpha: Daily Goals (90-99)
	DailyGoals = 90, -- { day, goals: { DailyGoalSave }, bonusReady: number } full list on change
	DailyProgress = 91, -- { index, progress, target } a goal moved (toast when it completes)
	DailyClaimed = 92, -- { index, gold, itemId: number? } index 0 = bonus chest
	-- [v3] Beta (100-119)
	Lantern = 100, -- { bossKey, on: boolean, healthMult, damageMult } Lumi's Lantern for this attempt
	--                (ZoneService on the arena start; on = false when it ends). HUD lantern icon.
	LootSweep = 101, -- { roomId, itemIds: { number }, leftIds: { number } } items flying to the Bag
	--                  (BagAdded / Gold follow as usual); leftIds stay on the ground with "Bag full"
	--                  (LootService.sweepRoom)
	Twist = 102, -- { twistId: string?, name: string?, icon: string?, floor } shown before a climb starts
	--              (nil twistId = no Twist below Climb.TwistFromFloor) (ZoneService)
	FloorClear = 103, -- { floor, seconds, bestFloor, newBest: boolean, ranked: boolean, nextFloor: number? }
	--                   ranked = the clear counted for the leaderboard (min time, no AFK) (ZoneService)
	EndingScene = 104, -- { beat: EndingBeat, at: number, seconds: number } the wordless launch ending,
	--                    one event per beat to the run's players (ZoneService)
	WelcomeGift = 105, -- { claimed, canClaim: boolean, today: number?, tomorrow: number?, done: boolean,
	--                    gotIndex: number? } gift indices into Config/WelcomeGifts.Gifts; gotIndex = just
	--                    claimed (DailyService, on load / L11 / claim / UTC rollover)
	ShopGranted = 106, -- { itemId: string, cosmetics: { string }?, stashTabs: number? } a purchase landed
	--                    (ShopService; Toast follows)
	LiveConfig = 107, -- { kill: { [string]: boolean }, goldRush, doubleGoals } Config/LiveConfig.ClientKeys
	--                   (LiveConfigService: on join and on every change)
	CosmeticsChanged = 108, -- { owned: { [string]: boolean }, equipped: { [string]: string },
	--                         supporter: boolean } (ShopService; supporter mirrors purchases.supporter,
	--                         so a pass purchase or refund updates the client)
	ShowoffCard = 109, -- { userId, card: ShowoffCard? } nil card = stepped off (HubService, hub broadcast)
	StashTabs = 110, -- { tabs: number } total Stash tabs changed (InventoryService.addStashTab)
	ClimbState = 111, -- { unlocked, bestFloor, bestTime } after the unlock and every clear (ZoneService)
	Founder = 112, -- { founder: boolean } granted on a Beta login (DataService)
	CombatMarks = 113, -- { starCount: number } Vela's Star Count pips (Attack shots since the last
	--                    Star Bolt), server truth for the HUD; sent to the owner only, on every change
	--                    (CombatService)
	-- v4
	Orbs = 114, -- { orbs: { [key]: number }, key: string?, delta: number?, x: number?, z: number? }
	--             the whole purse after a change; x/z = where a dropped orb flies from (Config/Orbs)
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
	-- Alpha (AnalyticsService: once per account, after the onboarding steps)
	FirstParty = 9,
	FirstSpark = 10,
	FirstForge = 11,
	FirstLegendary = 12,
	-- [v3] Beta (once per account)
	CoralcrestReached = 13,
	StoryComplete = 14,
	FirstClimb = 15,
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
	"First Party",
	"First Spark",
	"First Forge",
	"First Legendary",
	"Coralcrest Reached",
	"Story Complete",
	"First Climb",
})

-- Projectiles remote (06 §17): never streamed. One reliable spawn + one end per projectile, batched
-- per frame as an array. Clients fly them along `path` (straight segments) at `speed`.
--   { op = "spawn", id, kind = ProjectileKind, ownerUserId, path = { x1, z1, x2, z2, ... }, speed }
--   { op = "end", id, hit: boolean }
-- Bolt Wrench bounces are resolved on the server at cast time; `path` already holds every bounce.
Protocol.ProjectileKind = table.freeze({
	Wrench = 1, -- Mox Bolt Wrench
	TurretShot = 2, -- Turret Pop
	EnemyBolt = 3, -- Shooter archetype (slow orange-cored red bolt)
	ThornVolley = 4, -- Old Thornhorn phase 3
	-- [v3] Vela (player cyan/white with pale star glints) and Coralcrest enemies (red, Ember core)
	StarBolt = 5, -- Quick Shot (and Split Shot fans)
	BigStarBolt = 6, -- Star Count Special: every Nth Attack, goes through
	HopBolt = 7, -- Hop Back fan
	Bubble = 8, -- Queen Clatterclaw Bubble Barrage
	Spike = 9, -- Grand Puffer Spike Ring
})
-- Logic/ProjectilePath resolves every player projectile at cast time: straight (one segment),
-- pierce (one segment, every enemy on it hit in order) or bounce (one segment per hop); `path` holds
-- the hops and the server applies each hit at its arrival time (distance along the path / speed).

-- [v3] The wordless launch ending (04 §5; Config/Coralcrest.Ending beats).
Protocol.EndingBeat = table.freeze({
	PrismGlow = 1,
	SkyCrack = 2,
	CrackOpens = 3,
	MapCrack = 4,
	Done = 5,
})

-- Bonus room kinds (04 §3.5).
Protocol.BonusKind = table.freeze({
	Treasure = "treasure",
	CrystalSmash = "crystalSmash",
	LanternGuard = "lanternGuard",
})

-- Daily Goal counter keys the server reports (DailyService.report(player, key, amount)).
Protocol.DailyKey = table.freeze({
	BossKill = "bossKill", -- boss or mini-boss killed
	SwarmerKill = "swarmerKill",
	ChestOpened = "chestOpened", -- room chest, Treasure room, loot fountain
	BonusCleared = "bonusCleared",
	ForgeUpgrade = "forgeUpgrade",
	EliteKill = "eliteKill",
})

-- CollectionService tags and attributes WorldBuilder puts on the map (06 §15).
Protocol.Tag = table.freeze({
	RoomBounds = "RoomBounds", -- invisible Part; attribute RoomId
	SpawnPoint = "SpawnPoint", -- attributes RoomId, SpawnId
	Interactable = "Interactable", -- attribute InteractId (see InteractId)
	Occluder = "Occluder", -- camera fades it when between camera and hero
	Door = "Door", -- attribute DoorId
	Station = "Station", -- hub station anchor Part; attribute StationId (HubBuilder)
	Portal = "Portal", -- run end portals; attribute PortalId ("hub" | "next")
	CrystalRock = "CrystalRock", -- Old Thornhorn arena rocks; attribute RockIndex
	BonusObject = "BonusObject", -- chest / smash crystal / lantern circle; attribute BonusKind
	-- [v3]
	TidePool = "TidePool", -- Coralcrest walkable pool (attribute PoolRadius; RoomId); Slows heroes
	Sandbar = "Sandbar", -- Queen Clatterclaw arena safe spot (attribute PoolRadius = sandbar radius)
	ShowoffStage = "ShowoffStage", -- the hub stage platform (HubBuilder)
})

Protocol.Attr = table.freeze({
	RoomId = "RoomId",
	SpawnId = "SpawnId",
	InteractId = "InteractId",
	DoorId = "DoorId",
	HeroId = "HeroId", -- on hero statues
	StationId = "StationId", -- Config/Hub.Stations key
	PortalId = "PortalId",
	RockIndex = "RockIndex",
	BonusKind = "BonusKind",
	RunSlot = "RunSlot", -- Dev place: which run slot a run model belongs to
	PoolRadius = "PoolRadius", -- [v3] TidePool / Sandbar radius in studs
})

-- Attributes the server sets on Player objects (replicated to every client).
Protocol.PlayerAttr = table.freeze({
	InHub = "InHub", -- boolean: standing in the hub (PartyService/Board "busy elsewhere")
	PartyId = "PartyId", -- string?: the party this player is in (PartyService)
	PartyLeader = "PartyLeader", -- boolean?: leads that party
	HubGlowStation = "HubGlowStation", -- string: newest unlocked, never-opened station id ("" = none)
	PrismGlow = "PrismGlow", -- 0..1: biome bosses beaten × Hub.Prism.glowPerBiome
	LightingPreset = "LightingPreset", -- string: Config/Lighting preset the client tweens to
	Health = "Health", -- integer, rounded up: allies' party portraits (CombatService.sendHealth)
	MaxHealth = "MaxHealth",
	-- [v3] what other players see (ShopService / DataService set them; "" = none)
	Founder = "Founder", -- boolean
	Supporter = "Supporter", -- boolean (gold spotlight, Lumen Sprite)
	Nameplate = "Nameplate", -- equipped nameplate cosmetic id
	Title = "Title", -- equipped title cosmetic id
	Skin = "Skin", -- equipped skin for the ACTIVE hero (cosmetics.equipped["skin:<hero>"])
	Glow = "Glow",
	Back = "Back",
	Follower = "Follower",
	Emote = "Emote",
	Lantern = "Lantern", -- boolean: Lumi's Lantern active (party portraits show the icon)
	OnStage = "OnStage", -- boolean: standing on the Show-off Stage (HubService; HeroRigService
	--                      widens the nameplate's MaxDistance from Config/Social.Showoff)
	ShopRobux = "ShopRobux", -- boolean: PolicyService allows Robux items for this player (ShopService);
	--                          the Shop hides Robux prices unless it is true (fail closed)
	ActiveHero = "ActiveHero", -- hero id (Inspect taps, party portraits)
})

Protocol.InteractId = table.freeze({
	StatueBrann = "statue_brann",
	StatueVela = "statue_vela",
	StatueMox = "statue_mox",
	Portal = "portal",
	MapStand = "mapStand",
	Fountain = "fountain", -- prefix; full id "fountain_<roomId>"
	Station = "station_", -- prefix; full id "station_<StationId>" (hub)
	Lumi = "lumi",
	Stage = "stage", -- Show-off Stage (Beta behaviour; Alpha builds the platform)
})

-- Hub station ids (04 §2.2: 6, never more). Config/Hub.Stations is keyed by these.
Protocol.StationId = table.freeze({
	Map = "map",
	Hero = "hero",
	Stash = "stash",
	Board = "board",
	Forge = "forge",
	Shop = "shop",
})

return Protocol
