# Shardfall – Architecture v2 (Alpha contract)

> Status: **v2 for the Alpha milestone** (`docs/concept/ROADMAP.md` §2): the real loop **Prologue → Hub → Glimmerwood
> zone → Hub** for 1–4 players, Brann + Mox, every system up to level 16. Builds on the CI-green MVP (v1).
> This file is **the contract** between the engineers who build in parallel. If you need something that is not here,
> do not invent a cross-file API silently: add it to your own module and list it as a contract gap.
> Design source of truth: `docs/concept/GDD.md` and `06-art-audio-tech.md` Part C.
> **New in v2** is marked **[v2]**. Everything unmarked is the v1 contract and still binding.

---

## 0. Rules everyone follows

- `--!strict` at the top of every `.luau` file. No `_G`, no loose Scripts, no `wait()` (use `task.*`).
- One bootstrap per side: `src/server/Main.server.luau` and `src/client/Main.client.luau`. Everything else is a
  ModuleScript that returns a table with `Init(registry)` and `Start()`.
- All tunable numbers live in `src/shared/Config/*`. Never hard-code a number that is in Config; if a number you
  need is missing, add it to **your own module** as a named local constant at the top and report it as a gap.
- Pure logic lives in `src/shared/Logic/*` (no Roblox APIs, **zero requires**, plain numbers: no `Vector2`,
  `Instance` or `game`). Config files are also Roblox-free with zero requires, so `tests/` loads both in a plain
  Luau VM.
- Server-authoritative: clients send intents only (`UseSkill`, `Dodge`, `Intent`, `Request`); the server validates
  type, range, NaN/inf (`Logic/ArgCheck`), rate (token bucket), distance, room bounds and ownership (§3.2). Never
  trust client timestamps or `TeleportData`; lag compensation uses `Player:GetNetworkPing()`.
- Enemies **and summons** are server data records (`Types.EnemyRecord`), never Humanoids. Clients draw them from
  pools. Snapshots go out as `buffer` chunks ≤ 800 B on an `UnreliableRemoteEvent`.
- Every per-player or per-controller resource goes into a `Trove` (`Shared.Util.Trove`) and is cleaned on
  `PlayerRemoving` / controller teardown. Pool instances with `Shared.Util.Pool`. No per-frame allocations in
  hot loops (reuse tables, `decodeInto` APIs).
- Placeholder art only: Parts/WedgeParts (no MeshPart assets), colors from `Config/Palette` via
  `Util/Color.fromHex`. Sound/image ids come from `Shared.Assets.AssetIds`; id `0` means "not uploaded":
  `AssetIds.content(id)` returns `nil` and the caller skips it silently.
- **[v2] Places:** the same `src/` runs in four places (§8). Every service and controller is loaded everywhere and
  decides with `Shared.Util.PlaceKind` what to do. **Studio and the Dev place never teleport**: travel falls back
  to moving the character inside the same place (`PlaceKind.canTeleport(kind)` is false there).
- Comment the *why*, not the *what*. Keep functions short. Do not edit files you do not own (§10).

---

## 1. Layout, bootstraps and the registry

### 1.1 Rojo layout and the four projects [v2]

| Folder | Becomes | Notes |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Config, Logic, Net, Util, Assets, Types |
| `src/server` | `ServerScriptService.Server` | `Main.server.luau` + `Services/*.luau` |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | `Main.client.luau` + `Controllers/*.luau` + `UI/*` |

| Project | Place kind (`ReplicatedStorage.PlaceKind` StringValue) | Hosts | Max players |
|---|---|---|---|
| `default.project.json` | `Dev` | prologue + hub + Glimmerwood runs in **one place** (Studio loop) | 4 |
| `prologue.project.json` | `Prologue` | Sunfall Cove (start place) | 1 |
| `hub.project.json` | `Hub` | Lumen Square | 24 |
| `run.project.json` | `Run` | one Glimmerwood run per reserved server | 4 |

All four share the tree; only `name`, `PlaceKind` and `Workspace.StreamingTargetRadius` (Hub 192, others 160)
differ. `StreamingEnabled = true`, `MinRadius 64`, `Opportunistic`, `Lighting.Technology = Future`. CI builds all
four. Max players are set per place in Game Settings (`Config/Places.MaxPlayers`); scripts cannot set them.

Requiring shared code (any side):

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared.Net.Protocol)
local PlaceKind = require(Shared.Util.PlaceKind)
```

### 1.2 Module shape (the registry convention, unchanged)

```lua
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local FooService = {}
local registry: Types.Registry

function FooService.Init(reg: Types.Registry)
	registry = reg            -- store only; never call peers here
end

function FooService.Start()
	local Data = registry.Services.DataService  -- peers are safe to call from Start on
	-- connect events, register gate handlers, start loops
end

-- public API: plain functions called with a dot: FooService.doThing(player, ...)
return FooService
```

- **Init(registry):** build own state, create own instances (builders build the map here). Do **not** call other
  modules: they may not be initialised yet.
- **Start():** called after every `Init` finished. Connect events, register gate handlers, start loops. `Start`
  must not yield for long; spawn loops with `task.spawn` / `RunService` connections.
- **Registry:** `registry.Services.<Name>` on the server, `registry.Controllers.<Name>` on the client
  (`Types.Registry`). Names are the file names. Peers are typed `any`; call only the functions listed here.
- **Callbacks:** cross-module events use `onX(fn) -> () -> ()` (returns a disconnect function), not
  BindableEvents. Callbacks run synchronously; a callback must not yield (spawn if it needs to).
- **[v2] Place gating:** a module whose area is not hosted (`PlaceKind.hosts("hub" | "run" | "prologue")` is false)
  still loads, keeps its public API callable, and simply builds/starts nothing for that area.

### 1.3 Server bootstrap (`src/server/Main.server.luau`, owner: world-hub) [v2 order]

1. `Remotes.create()` (before anything, so clients can `WaitForChild`).
2. Require services in this order into `registry.Services[name]`:
   `AntiCheatService, DataService, AnalyticsService, ProgressionService, InventoryService, LootService,
   EntityService, AIService, CombatService, WorldBuilder, HubBuilder, GlimmerwoodBuilder, HeroRigService,
   PartyService, DailyService, ChatService, ZoneService, HubService, TravelService`.
3. `Init` each in order, then `Start` each in order, each wrapped in `xpcall` with a traceback and
   `warn("[Boot] <Name>.Init failed: ...")`; keep booting the rest. A missing file is skipped with a warning (so a
   builder's service can land after the bootstrap).

### 1.4 Client bootstrap (`src/client/Main.client.luau`, owner: client-core) [v2 order]

1. `Remotes.wait()`, then `ClientState.get()` so the profile mirror subscribes to StateEvents before any
   controller (its handlers run first in every batch).
2. Require controllers in this order into `registry.Controllers[name]`:
   `InputController, CameraController, EntityRenderer, VFXController, AudioController, LootLabelController,
   HUDController, BagController, TutorialController, SettingsController, HeroAnimator, DoorController,
   SparkController, HeroPickerController, ForgeController, MapController, PartyController, DailyController,
   HubController, MinimapController, QuickChatController`.
3. `Init` all, then `Start` all, same error handling (missing file = warning). `ClientState` is not a controller.

---

## 2. Shared foundation (tech lead; read-only for builders)

| Path | What it gives you |
|---|---|
| `Shared/Types.luau` | v1: `Item`, `HeroSave`, `Profile`, `ClientProfile`, `TutorialSave`, `Settings`, `WorldSave`, `EnemyRecord`, `SpawnOpts`, `PlayerCombatState`, `SkillDef`, `HeroDef`, `GroundLoot`, `RequestResult`, `Registry`. **[v2]** `DailyGoalSave`, `DailySave`, `CosmeticsSave`, `PurchasesSave`, `SparkOption`, `SparkDef`, `LegendaryDef`, `SummonDef`, `Party`, `PartyMemberView`, `PartyView`, `PartySummary`, `PartyHandoff`, `PackPlan`, `RoomKind`, `RoomPlan`, `ZoneRunPlan`, `RoomLayout`; `EnemyRecord` gains optional `ownerUserId, summonKind, expiresAt, spawnedAt, miniBoss, partyMult`; `SkillDef` gains Mox/Spark fields |
| `Shared/Net/Protocol.luau` | Wire enums (§3). **[v2]** `SparkSlots`, IntentActions 10–17, `IntentArg` kinds, `TutorialAck.SparkCardSeen/FirstOpenPrefix`, `FirstOpen`, RequestKinds 4–11 + `RequestArg`, StateEvents 11–19, 26, 36–39, 44–45, 70–77, 80–83, 90–92, `ProjectileKind`, `BonusKind`, `DailyKey`, tags `Station/Portal/CrystalRock/BonusObject`, attrs `StationId/PortalId/RockIndex/BonusKind/RunSlot`, `InteractId.Station/Lumi/Stage`, `StationId` |
| `Shared/Net/Remotes.luau` | Unchanged: 8 remotes. `Remotes.create()` (server), `Remotes.wait(timeout?)` (client), `Remotes.get()` |
| `Shared/Net/StateEvents.luau` | Server: `send(player, kind, payload)`, `broadcast(kind, payload)` (batched per frame). Client: `on(kind, fn) -> disconnect` |
| `Shared/Net/ClientState.luau` | Client mirror of the profile (v1 API) **[v2]** plus: mirrors `StashAdded/Removed, ItemUpgraded, SparksChanged, SparkOffer, HeroSwitched, TutorialFlag, DailyGoals, DailyProgress, PartyState, BadLuck, LegendaryFound, Unlock "zone:*", ZoneStart, ZoneEnd`; `findItem` searches Bag, Stash and every hero's gear; accessors `placeKind()`, `sparkOffer()`, `party()`, `isLeader()`, `daily()`, `dailyBonusReady()`, `zone()`, `badLuck()`, `firstOpenDone(id)`; `onChanged` `what` adds `stash, sparks, hero, daily, party, world, zone` |
| `Shared/Util/PlaceKind.luau` **[v2]** | `get(): "Dev"|"Prologue"|"Hub"|"Run"`, `isDev()`, `hosts(area)`, `canTeleport(targetKind)` (false in Studio, Dev, or place id 0), `placeId(kind)` |
| `Shared/Util/Trove.luau`, `Pool.luau`, `Color.luau` | Unchanged (v1) |
| `Shared/Assets/AssetIds.luau` | `Sounds`, `Music`, `Ambience`, `Animations`, `Images` (all `0`), `AssetIds.content(id): string?`. **[v2]** Mox sounds, UI/party/forge sounds, Lumi chirp, Glimmerwood music + ambience, Mox animations, station/chat/spark icons |

### 2.1 Config files

| File | Holds |
|---|---|
| `Heroes` | v1 + **[v2]** `Playable = {"brann","mox"}`, `SecondHeroStartLevel = 6`, full **Mox** (200 Health, wrench, skills, `special = {id="BuddyBot", summon="gizmo", rebuildSeconds=5}`, starter Tin Wrench) |
| `Skills` | v1 + **[v2]** `BoltWrench` (projectile, bounces 2), `TurretPop` (summon "turret", maxActive 2), `MagnetMine` (circle + pull), `MegaGizmo` (buff, 8 s stomps); `tags` |
| `Summons` **[v2]** | `gizmo` (typeId 20, isGizmo, 60% of owner Health, follow), `turret` (21, static, 10 s), `anvilWall` (22, taunt); `TypeIdToKey` |
| `Sparks` **[v2]** | `Schedule` (attack 8, skill1 13, special 16, skill2 19, super 22), per hero per slot `{slot, level, A, B}` with `set/mul/add` mods and word-only `text`; `CardPrompt`, `SpecialPrompt`, `Footer`, `BannedWords` |
| `Legendaries` **[v2]** | `List` (append-only, index = `Item.lp`): Thundernap Hammer, Quakestep Boots (Brann), Tinker's Apron, Pocket Workshop (Mox), Twinspark Gloves, Prismcatch Charm; `FirstToast` |
| `Enemies` | v1 + **[v2]** `Rigs` (7), `PartyEnemiesPerExtra`, typeIds 4–13: `acornBeetle` (Swarmer), `stumpGolem` (Brute), `seedSpitter` (Shooter), `bristleBoar` (Charger), `popPod` (Bomber), `lanternKeeper` (Support), `logNest` (Spawner), mini-bosses `bristleback`, `puffcapMother`, boss `thornhorn` (3 phases, `phaseAttacks`, Charge → `dizzySeconds`); Elite `Modifiers` Big/Fast/FastSpawns, `RandomPool`, `ModifiersPerElite = 1` |
| `Glimmerwood` **[v2]** | `Biome`, `ZoneOrder`, `Zones.gw1..gw3` (name, baseLevel, recommendedPower, boss, next, `packs`, `elites`), `Run` (sequence, chances, waves, corridor, `trailSpacing`, `roomIds`, `liveRoomIdFormat`), 5 `Layouts`, `Bonus` (treasure / crystalSmash / lanternGuard), `Arena`, `FirstClear` |
| `Hub` **[v2]** | Lumen Square: `center`, `bounds`, `spawn`, `Prism`, `Stage`, `Lumi`, `StationOrder`, `Stations.*` (pos, unlock id, placeholder), `FirstArrivalDim`, `Adventure` |
| `Lumi` **[v2]** | `Zones` lines, `Hub` lines, `BossCards` subtitles, word limits |
| `Forge` **[v2]** | `UpgradeCostPerItemLevel = 20`, `FirstUpgradeFree`, `HubOnly`, `ConfirmSellRarity`, `JunkMaxRarity = 2` |
| `Daily` **[v2]** | `GoalsPerDay 3`, `BankDays 3`, `MaxWaiting 9`, `SecondsPerDay`, `Goals`, `Pool`, `Reward`, `BonusChest` |
| `Social` **[v2]** | `Party` (MaxSize 4, ReadyCountdownSeconds 10, InviteSeconds, BoardRows 6), `QuickChat` (6 lines, 1 per 2 s, pings) |
| `Places` | **[v2]** `Kinds`, `PlaceIds` (0 = unknown), `HubPlaceId`, `MaxPlayers`, `Hosts`, `MemoryStore.PartyHandoff/FriendJoin`, `Teleport` (2 retries, backoff {2, 4}), `Dev.RunSlots/RunSlotOriginX/RunSlotSpacing`, `RunOrigin` |
| `Progression` | **[v2]** ladder L1–L22 complete (`secondHero`, `playWithFriends`, `partyTile`, `spark:<slot>`, `sell`, `shopTile`), `AlphaMaxLevel = 16`, `NotYetLive` (welcomeGifts, seasonBar), `Placeholder` (shop) |
| `Items` | **[v2]** bases 15–23 (Mox wrenches, Glimmerwood gear; append-only), `StashTabSize`, `StashBaseTabs`, `FreeStashTabLevel`, `MaxBoughtStashTabs`, `StashHubOnly` |
| `Loot` | **[v2]** `LegendariesEnabled = true`, `BossSources`, `FirstLegendaryBoss = "thornhorn"`, `LegendaryFromAnySource`, `Scripted.firstWeapon.baseByHero` |
| `Combat` | **[v2]** `Respawn.reviveRadius/reviveCheckSeconds/wipeRespawnDelay`, `RaiseToZoneBase` |
| `AntiCheat` | **[v2]** `AfkWarnSeconds = 90`, `AfkSeconds = 120`, `AfkMoveStuds` |
| `Audio` | **[v2]** `Tracks` (SunfallCove, LumenSquare, Glimmerwood, Boss) → `AssetIds.Music` keys |
| `Palette`, `Lighting`, `UI`, `Save` | **[v2]** Glimmerwood palette + preset, `GoldenTrail`, `PrismCrystal`; `UI.Toasts` additions, `UI.Errors`, `SparkCards`, `Minimap`; `Save.SchemaVersion = 2`, `SaveSoonReasons` |
| unchanged | `Budgets`, `Camera`, `VFX` |

### 2.2 Logic modules (pure, tested in `tests/specs`)

v1 (unchanged): `Shapes2D`, `AutoAim`, `Damage`, `Power`, `Rng`, `LootRoll`, `SnapshotCodec`, `CombatEventCodec`,
`TokenBucket`, `Xp` — signatures as in v1:

```lua
Shapes2D.isFiniteNumber(n) ; distSq ; normalize(x, z) ; yawFromDir ; dirFromYaw ; clampToRange
Shapes2D.circleHits(cx, cz, radius, ex, ez, er) ; arcHits(ox, oz, dirX, dirZ, range, halfAngleRad, ex, ez, er)
Shapes2D.closestOnSegment ; lineHits(ax, az, bx, bz, halfWidth, ex, ez, er) ; pointInBox(x, z, cx, cz, hx, hz)
AutoAim.pick(ox, oz, faceX, faceZ, range, halfConeRad, fallbackRadius, candidates, count, stickyId): number
Damage.levelSkillMult ; maxHealth ; critChance ; cooldownMult ; attackIntervalMult ; moveSpeedMult ; rollHit
Damage.incoming ; enemyHealth ; enemyDamage ; partyHealthMult ; rewindSeconds ; formatShort
Power.itemPower ; heroPower ; sumStats ; compare ; bagLess
Rng.new(seed) ; rng:next() ; int(lo, hi) ; range(lo, hi) ; chance(p) ; weighted(w, from?, to?) ; state()
LootRoll.rollRarity ; statValue ; rollSlot ; pickBase ; rollItem ; rollSource ; bossLegendary ; goldAmount
LootRoll.sellPrice ; placement
SnapshotCodec.encode ; decodeHeader ; decodeInto ; maxPerChunk ; MAX_COORD
CombatEventCodec.encode ; decodeInto ; hasFlag ; capacity
TokenBucket.new ; take ; peek
Xp.toNext ; totalToReach ; neededToReach ; add
```

**[v2] new:**

```lua
-- Sparks (02 §3): never mutates Config
Sparks.apply(def, option?): table                -- option.set replaces, .mul multiplies, .add adds
Sparks.applyPick(def, sparkDef?, pick: "A"|"B"|nil): table
Sparks.isUnlocked(level, sparkDef?): boolean
Sparks.pending(level, picks, heroSparks?, slots): { string }  -- unlocked, unpicked, in `slots` order
Sparks.validPick(level, heroSparks?, slot, pick): boolean
Sparks.cardTextOk(text, maxWords, banned): boolean

-- Legendary (03 §4)
Legendary.Kind = { PullOnCast, SummonRebuild, SummonDuration, ExtraProjectiles, CooldownResetOnEliteKill }
Legendary.applies(def, heroId): boolean
Legendary.effectsFor(heroId, lps: { number }, list): { Effect }
Legendary.resolveSkill(def, effects): table       -- after Sparks; adds pullRadius/pullStuds, summonDurationMult, projectiles
Legendary.resolveHooks(effects): { summonRebuildSeconds: number?, cooldownResetIcd: number? }
Legendary.canReset(lastAt: number?, now, icd): boolean
Legendary.pickDrop(rng, heroId, slot?, list): number   -- lp, 0 = none

-- CastPlan: what one cast puts into the world (CombatService casts from it; the budget test checks it)
CastPlan.plan(def): { projectiles, hitsPerProjectile, impacts, summonKind?, summonsPerCast, maxActive,
                      summonDurationMult, pulls }
CastPlan.summonPeak(defs, specialSummon?): number

-- PartyScaling (04 §7.3, §3.4)
PartyScaling.healthMult(n, perExtra) ; enemyCount(base, n, perExtra) ; splitByCap(total, alive, cap): (now, queued)
PartyScaling.xpMult(n, perMember, max) ; zoneLevel(highest, base, cap) ; raisedLevel(heroLevel, base)
PartyScaling.catchUpMult(heroLevel, highestHeroLevel, levels, mult)

-- Forge (03 §6-§7)
Forge.upgradeCost(itemLevel, perLevel, free) ; canUpgrade(itemLevel, heroLevel)
Forge.scaleValue(value, itemLevel, perLevel) ; upgradedLines(lines, itemLevel, perLevel)  -- new table
Forge.isJunk(rarity, locked, isUpgrade, maxRarity) ; junkTotal(items, isUpgradeFn, prices, maxRarity): (ids, gold)

-- BadLuck (03 §5)
BadLuck.rollBoss(rng, chance, meter, pityAt, guaranteed): (drops, newMeter)
BadLuck.firstGuaranteed(bossKey, firstBossKey, legendariesFound) ; onLegendaryFound(meter) -> 0 ; segments(meter, pityAt)

-- RoomPlan (04 §3.5): deterministic from the seed
RoomPlan.plan(rng, Glimmerwood, Enemies, zoneId, { seed, level, partySize, originX, originZ, enemiesPerExtra })
    -> Types.ZoneRunPlan-shaped table (rooms with world coords, packs, waves, golden trail)
RoomPlan.mirrorX(x, mirror) ; shuffle(rng, list) ; trail(points, spacing, out?)

-- DailyGoals (04 §6)
DailyGoals.dayNumber(t, spd) ; secondsUntilReset(t, spd) ; pickForDay(rng, pool, count)
DailyGoals.refresh(daily, today, {perDay, bankDays, maxWaiting}, picker: (day) -> {string}): boolean
DailyGoals.report(daily, key, amount, goalsCfg): { index } ; isComplete(goal, cfg) ; claim(daily, index, cfg): boolean
DailyGoals.bonusReadyDays(daily, perDay): { day } ; claimBonus(daily, perDay): day?

-- SummonBudget (02 §2.1, 06 §17.1)
SummonBudget.evictFor(summons: { {id, ownerUserId, kind, isGizmo, spawnedAt} }, ownerUserId, skillKind,
                      skillMaxActive, perPlayer, perServer): (allowed, evictIds)

-- SaveMigration (06 §19.1)
SaveMigration.Steps[v](data, ctx)               -- v -> v + 1; Steps[1] = MVP -> Alpha
SaveMigration.migrate(data, targetVersion, { firstZoneId, sparkSlots }): fromVersion

-- ArgCheck (the gate's arg kinds)
ArgCheck.check(kind, arg, { maxString, maxId, maxCoord, settingKeys }): (ok, clean)
ArgCheck.isFinite ; isInteger(n, lo, hi) ; isShortString(s, maxLen)
-- kinds: none, id (1..maxId), userId (non-zero integer within ±2^53: PartyInvite/PartyKick; Studio test
-- players are negative, newer accounts pass 2^32), index, string, boolean, setting, spark, stashMove, point

-- Unlocks (one rule for ProgressionService.isUnlocked and ClientState.isUnlocked)
Unlocks.isHeroId(id): boolean                  -- attack/dodge/skill1/skill2/super/sparks/specialSpark, slot:*, spark:*
Unlocks.levelFor(ladder, id): number?          -- first UnlockLadder level listing id (system or quiet)
Unlocks.highestLevel(heroes): number           -- highest HeroSave.level (1 with none)
Unlocks.isUnlocked(need, id, heroLevel, highestLevel): boolean   -- hero ids: active hero; others: account-wide
```

### 2.3 Save schema v2 (`Types.Profile`, `Config/Save.SchemaVersion = 2`)

v1 fields plus: `world.zonesCleared`, `world.highestFloor`, `world.legendariesFound`;
`tutorial.firstOpens`, `tutorial.freeUpgradeUsed`, `tutorial.legendaryTaught`; `daily = {day, goals, bonusClaimed}`;
`cosmetics = {owned, equipped}` (stub); `purchases = {stashTabs, receiptIds}` (stub). `HeroSave.sparks` holds real
picks (`attack|skill1|skill2|super|special -> "A"|"B"`). `heroes.mox` is created on the first `SwitchHero` at
`Heroes.SecondHeroStartLevel` with `Heroes.mox.starterGear`. Stash stays 60 (2 tabs × 30).
`ClientProfile` gains `daily` and `cosmetics`. Migration v1 → v2 = `Logic/SaveMigration.Steps[1]`: adds the
sections, keeps every item, unlocks `gw1` for players with `tutorial.prologueDone`, drops non-`A/B` spark garbage.

---

## 3. Networking

### 3.1 Remotes (`Shared/Net/Remotes.luau`, unchanged)

| Remote | Class | Dir | Args | Rate (Config/Budgets.RemoteRates) | Server listener |
|---|---|---|---|---|---|
| `UseSkill` | RemoteEvent | C→S | `(slot: number, aim: Vector2)` aim = world XZ point | 10/s | AntiCheatService → CombatService |
| `Dodge` | RemoteEvent | C→S | `(dir: Vector2)` XZ direction | 3/s | AntiCheatService → CombatService |
| `Intent` | RemoteEvent | C→S | `(action: number, arg: any)` | 15/s | AntiCheatService → registered handler |
| `Request` | RemoteFunction | C→S | `(kind: number, arg: any) -> RequestResult` | 2/s | AntiCheatService → registered handler |
| `Snapshots` | UnreliableRemoteEvent | S→C | `(chunk: buffer)` ≤ 800 B | 10 Hz | EntityService |
| `CombatEvents` | UnreliableRemoteEvent | S→C | `(packet: buffer)` ≤ 800 B per player | 20 Hz | CombatService |
| `Projectiles` | RemoteEvent | S→C | **[v2]** `({ spawn/end })` batched, see §3.6 | on change | EntityService (`sendProjectile`) |
| `StateEvents` | RemoteEvent | S→C | `({ StateEvent })` batched | per frame | via `Shared/Net/StateEvents` only |

There is **no revive remote and no debug remote**. CI fails if a `Debug*` remote appears in `src/`.

### 3.2 The validation gate (AntiCheatService)

AntiCheatService is the **only** module that connects `OnServerEvent` / `OnServerInvoke` for C→S remotes. It:
1. Drops the call silently if the player's token bucket for that remote is empty (+`Score.rateLimit`).
2. Type-checks every argument. `UseSkill` slot integer 1–4, `aim` a finite `Vector2` inside ±4095; `Dodge` dir a
   finite `Vector2`; **[v2]** `Intent` action known and `arg` passing `ArgCheck.check(Protocol.IntentArg[action],
   arg, limits)`; `Request` kind known and `arg` passing `ArgCheck.check(Protocol.RequestArg[kind], arg, limits)`
   with `limits = { maxString = AntiCheat.MaxStringLength, maxId = Save.MaxItemId, maxCoord =
   SnapshotCodec.MAX_COORD, settingKeys = Protocol.SettingKeys }`. Bad args → drop + `Score.badArgs`.
3. Dispatches the **cleaned** value (`ArgCheck`'s second return) to the one handler registered for it. A missing
   handler → drop (Request returns `{ok=false, err="unavailable"}`). Request handlers run in `pcall`.

Handlers still check *game* rules (cooldowns, ownership, distance, station range, room bounds, hub-only).

### 3.3 Intent and Request owners [v2]

| Intent (`Protocol.IntentAction`) | Arg kind | Handler (registers with `AntiCheatService.onIntent`) |
|---|---|---|
| 1 Pickup | id | LootService |
| 2 Equip, 3 Sell, 4 Lock | id | InventoryService (Sell needs `sellJunk` unlocked; Lock works in Bag, Stash, gear) |
| 5 PickHero | string | ZoneService (prologue statues only) |
| 6 TutorialAck | string | ZoneService (`bagOpened`, `promptSeen`, `sparkCardSeen` → `tutorial.sparkTaught`, `firstOpen:<FirstOpen id>` → `tutorial.firstOpens[id]`; sends `TutorialFlag`) |
| 7 SetSetting | setting | DataService |
| 8 Upgrade | id | InventoryService (hub, near the Forge, `forge` unlocked) |
| 9 ChooseSpark, 10 Respec | spark / string | ProgressionService (ChooseSpark: in the hub or between rooms with no living enemies in the player's room; Respec: hub only) |
| 11 SellJunk | none | InventoryService (`sellJunk` unlocked) |
| 12 StashMove | stashMove | InventoryService (hub, near the Stash) |
| 13 ClaimDaily | index | DailyService (hub, near the Board) |
| 14 PartyReady | boolean | PartyService |
| 15 QuickChat, 16 QuickPing | index / point | ChatService |
| 17 SwitchHero | string | ProgressionService (hub, near the Hero station) |

| Request (`Protocol.RequestKind`) | Arg kind | Handler (`AntiCheatService.onRequest`) |
|---|---|---|
| 1 GetProfile | none | DataService |
| 2 StartZone | string | **[v2] PartyService** (was ZoneService in the MVP; the MVP `arenaReplay` path is retired) |
| 3 ReturnToHub | none | **[v2] TravelService** (was ZoneService) |
| 4 PartyCreate, 5 PartyInvite, 6 PartyAccept, 7 PartyLeave, 8 PartyKick, 10 GetPartyBoard, 11 SetPartyOpen | none / id / string | PartyService |
| 9 GetMapData | none | HubService (in a run it returns `ZoneService.getRoomMap(player)`) |

`RequestResult.err` values are keys of `Config/UI.Errors` (`rateLimited, badArgs, unavailable, locked, notLeader,
partyFull, notInHub, zoneLocked, busy`); the client shows `UI.Errors[err] or "Try again"`.

### 3.4 StateEvents

Reliable, batched per frame, payload = plain table with `k = Protocol.StateEvent.X`. Payload fields are documented
next to the enum in `Protocol.luau` and are binding. Send only through `StateEvents.send/broadcast`. Never
broadcast run-only events server-wide in the Dev place: send them to the run's players (`ZoneService.getRunPlayers`).

| Kind | Sent by | Main listeners |
|---|---|---|
| `Profile` | DataService | ClientState |
| `HeroStats`, `LevelUp`, `Unlock` (level unlocks) | ProgressionService | ClientState, HUD, Input, Tutorial, Audio, Hub |
| `Unlock` `"zone:<id>"` **[v2]** | ZoneService (on a clear) | ClientState, MapController |
| `Gold`, `BagAdded`, `BagRemoved`, `Equipped`, `ItemLocked`, `Toast` | InventoryService (`Toast` from any service) | ClientState, HUD, Bag, Audio |
| `StashAdded`, `StashRemoved`, `ItemUpgraded`, `SoldJunk` **[v2]** | InventoryService | ClientState, Bag, Forge |
| `SparksChanged`, `SparkOffer`, `HeroSwitched` **[v2]** | ProgressionService | ClientState, SparkController, HUD (spark badge), HeroPicker, Input |
| `TutorialFlag` **[v2]** | the service that sets the flag (ZoneService firstOpens/sparkTaught, InventoryService freeUpgradeUsed, LootService legendaryTaught) | ClientState |
| `LootDropped`, `LootPicked`, `LootExpired` | LootService | LootLabelController, Audio |
| `LegendaryFound`, `BadLuck` **[v2]** | LootService (`LegendaryFound` to the finder and their party) | VFX (Legendary moment), HUD toast, Minimap meter, ClientState |
| `OrbDropped`, `OrbTaken`, `OrbExpired`, `Health`, `Status`, `Died`, `Respawned`, `SkillRejected`, `Dodged` | CombatService | HUD, VFX, Audio, Input, ClientState |
| `ReviveRing`, `Revived` **[v2]** | CombatService | VFX (cyan ring + timer), HUD |
| `EntityDied`, `EliteSpawned`, `SummonSpawned` **[v2]** | EntityService | EntityRenderer, VFX, Tutorial, Minimap |
| `Telegraph`, `TelegraphEnd`, `BossStart`, `BossPhase`, `BossEnd`, `LinkBeam` **[v2]**, `Dizzy` **[v2]** | AIService | VFX, Camera, HUD, Audio, EntityRenderer |
| `AfkWarning` **[v2]** | AntiCheatService | HUD ("Still there?") |
| `TimeScale` | EntityService | EntityRenderer, VFX |
| `Room`, `Wave`, `Portal`, `TutorialBeat`, `TutorialBeatDone` | ZoneService | Tutorial, HUD, Audio, ClientState (`Room` = combat on/off: `"hub"` = off) |
| `ZoneStart`, `ZoneEnd`, `GoldenTrail`, `BonusRoom`, `PortalsOpen` **[v2]** | ZoneService | HUD, VFX (trail), Minimap, Map (room map), Audio, ClientState |
| `LumiLine` **[v2]** | HubService (hub moments), ZoneService (zone start) | HubController / HUD (portrait bubble), Audio (chirp) |
| `Teleport`, `TravelFailed` **[v2]**, `Countdown` (reason `"travel"`) | TravelService (ZoneService keeps sending `Teleport` for the prologue portal screen) | Tutorial/HUD travel screen, Audio, ClientState |
| `Countdown` (reason `"party"`), `PartyState`, `PartyInvite`, `PartyBoard` **[v2]** | PartyService | PartyController, HUD, MapController |
| `QuickChat` **[v2]** | ChatService | QuickChatController, Minimap (pings) |
| `DailyGoals`, `DailyProgress`, `DailyClaimed` **[v2]** | DailyService | DailyController, HUD toast, ClientState |
| `Funnel` | AnalyticsService (Studio only) | – |

### 3.5 Snapshots and time

- EntityService sends one `SnapshotCodec.encode(...)` set per 0.1 s (`FireAllClients` per chunk, or per run's
  players in the Dev place when more than one run is live), `serverTime = workspace:GetServerTimeNow()`. Clients
  render at `GetServerTimeNow() - Combat.Lag.interpDelay` and interpolate. A missing entity in a complete snapshot
  means "gone". `hp == 0` or `state == Dead` = play death if `EntityDied` was missed.
- **[v2]** Summons travel in the same snapshots with the `Summon` flag; their typeIds are `Config/Summons.TypeIdToKey`
  (20+), enemies are 1–19. `SummonSpawned` tells clients the owner (party color ring).
- Positions are studs on the XZ plane; the world fits inside ±4095 studs (`SnapshotCodec.MAX_COORD`).
- The server **sim clock** for AI is `EntityService.simTime(roomId)`: each room has its own clock, slowed only while
  that room has a time scale (the prologue dodge lesson, `setTimeScale(scale, roomId)`), so a run next door in the
  Dev place is never affected. Compare a record's timers only with its own room's clock. `TimeScale` goes to that
  room's audience only; clients reset to 1 on `Teleport`. Hero cooldowns use real `os.clock()`.

### 3.6 CombatEvents and Projectiles

- CombatService collects `CombatEventCodec.Event` records per player during 0.05 s and sends one packet each (≤ 800 B,
  priority dropping built in). `id` = entity id; `id = 0` = the recipient's own hero. Flags are relative to the
  recipient (`Mine`, `Ally`).
- **[v2] Projectiles are never streamed** (06 §17). `EntityService.sendProjectile(players?, payload)` batches per
  frame on the `Projectiles` remote:
  `{ op = "spawn", id, kind = Protocol.ProjectileKind, ownerUserId, path = { x1, z1, x2, z2, ... }, speed }` and
  `{ op = "end", id, hit }`. Bolt Wrench bounces (and the Boomerang return) are resolved at cast time on the server:
  `path` already holds every hop; the server applies each hop's damage when the projectile would arrive
  (`distance / speed`). Enemy bolts (Shooter, Thorn Volley) fly straight; the server checks the hero with
  `Shapes2D.lineHits` along the same path. Clients fly them with `EntityRenderer` pools.

---

## 4. World conventions (builders build, everyone reads)

- Coordinates: boxes `{cx, cz, sizeX, sizeZ}`, points `{x, z}`, floor top at **Y = 0**.
  - Prologue rooms run along −Z around X = 0 (`Config/Zones.Prologue`, WorldBuilder).
  - **[v2]** Lumen Square is centred at (400, 0) (`Config/Hub`, HubBuilder). It replaces the MVP hub stub: WorldBuilder
    no longer builds `Zones.HubStub` (kept in Config only for reference).
  - **[v2]** Glimmerwood runs are built by GlimmerwoodBuilder from a `ZoneRunPlan` (`Logic/RoomPlan`) starting at the
    run origin and advancing toward −Z. Run place: origin `Places.RunOrigin` (slot 1). Dev place: slot `i` (1..
    `Places.Dev.RunSlots`) at X = `RunSlotOriginX + (i − 1) × RunSlotSpacing`; ZoneService allocates slots.
- **[v2] Room ids.** Prologue: `start, room1, room2, arena`. Hub: `"hub"` (combat off). Run rooms:
  `string.format(Glimmerwood.Run.liveRoomIdFormat, slot, planRoomId)` → `"1:r3"`. This live id is what
  `ZoneService.getPlayerRoom` returns, what `RoomBounds` parts carry in `RoomId` and what `EnemyRecord.roomId` holds.
  `ZoneService.getRoomFloor(roomId)` gives the floor box for any of them (EntityService clamps movement with it).
- `Workspace.World` (Folder) holds everything the builders make: prologue room `Model`s (WorldBuilder),
  **[v2]** `Hub` (HubBuilder), `Run_<slot>` with one `Model` per room named by live room id (GlimmerwoodBuilder).
  Room models use `ModelStreamingMode = Atomic`; doors, end portals and the hub landmarks are `Persistent`.
- `Workspace.ClientFx` is created by each client for client-only visuals. Server code never touches it.
- CollectionService tags (`Protocol.Tag`) and attributes (`Protocol.Attr`):
  - `RoomBounds` (RoomId), `SpawnPoint` (RoomId, SpawnId), `Interactable` (InteractId), `Door` (DoorId), `Occluder`.
  - **[v2]** `Station` (StationId): one anchor Part per hub station with a `ProximityPrompt` (`RequiresLineOfSight =
    false`, `HoldDuration = 0`, `MaxActivationDistance = AntiCheat.StationRange`); InteractId `station_<id>`.
    Lumi is `Interactable` with InteractId `lumi`; the Show-off Stage `stage`.
  - **[v2]** Run doors are `Door` with DoorId `"<liveRoomId>:exit"`; `Portal` (PortalId `"hub"`/`"next"`, plus
    RunSlot); `CrystalRock` (RockIndex) in the Thornhorn arena; `BonusObject` (BonusKind) for the chest, smash
    crystals and the Lantern Guard circle; Healing Fountains keep InteractId `fountain_<liveRoomId>`.
- Player attributes (`Protocol.PlayerAttr`, set by the server, replicated): `InHub`, `PartyId`, `PartyLeader`,
  `HubGlowStation`, `PrismGlow`, `LightingPreset` (each client tweens its own Lighting), `Health` and `MaxHealth`
  (CombatService.sendHealth, same throttle as the Health event; allies' party portraits read them).
- Collision groups: `Heroes` (no hero-hero collisions). Client enemy/summon models: `CanCollide/CanQuery/CanTouch =
  false`, anchored.
- `ReplicatedStorage.HeroModels.<HeroName>` (built by HeroRigService): **[v2]** `Brann` and `Mox` templates; the Bag,
  Hero station and Show-off viewports clone them.

---

## 5. Server services

Format per service: **path · owner** · purpose · public API · remotes/StateEvents · Config read · calls.
`[v2]` APIs are new; everything else keeps its v1 behaviour unless noted.

### 5.1 DataService — `src/server/Services/DataService.luau` · server-data

Session-locked saves with ProfileStore rules (06 §19.1, `Config/Save`), unchanged mechanics (lease lock, retries,
"save soon", autosave, release on leave/BindToClose, Studio memory fallback decided once at boot, kick on load
failure).

```lua
DataService.getProfile(player: Player): Types.Profile?
DataService.waitForProfile(player: Player, timeout: number?): Types.Profile?   -- yields
DataService.getActiveHero(player: Player): Types.HeroSave?
DataService.onProfileLoaded(fn: (Player, Types.Profile) -> ()): () -> ()  -- also fires for already-loaded players
DataService.onProfileReleasing(fn: (Player, Types.Profile) -> ()): () -> ()
DataService.markDirty(player: Player, reason: string)          -- "save soon" (Save.SaveSoonReasons)
DataService.forceSave(player: Player, reason: string): boolean  -- yields; only teleport/shutdown/purchase
DataService.release(player: Player): boolean                    -- yields; save + unlock (PlayerRemoving/BindToClose)
DataService.releaseForTeleport(player: Player): boolean         -- yields; save + unlock before TeleportAsync so the
    -- destination loads at once; later changes here are dropped. false = write failed, lock kept
DataService.reclaim(player: Player): boolean                    -- yields; the teleport failed: take the lock back
    -- (kicks if another server touched the record meanwhile)
DataService.nextItemId(player: Player): number
DataService.toClientProfile(profile: Types.Profile): Types.ClientProfile   -- deep copy minus flags/purchases
DataService.isNewPlayer(player: Player): boolean
-- [v2]
DataService.createHero(player: Player, heroId: string, level: number): Types.HeroSave?  -- nil if exists/unknown;
    -- level/xp 0, empty sparks, starterGear with fresh ids; markDirty("hero")
```
- **[v2] Migration:** load → `SaveMigration.migrate(data, Save.SchemaVersion, { firstZoneId =
  Glimmerwood.ZoneOrder[1], sparkSlots = Protocol.SparkSlots })` → `reconcile` (now also covering `daily`,
  `cosmetics`, `purchases` and the new `world`/`tutorial` keys). The in-file MVP `MIGRATIONS` table is replaced.
- New profile: as v1 plus `world.zonesCleared = {}`, `highestFloor = 0`, `legendariesFound = 0`,
  `tutorial.firstOpens = {}`, `freeUpgradeUsed = false`, `legendaryTaught = false`,
  `daily = {day = 0, goals = {}, bonusClaimed = {}}`, `cosmetics = {owned = {}, equipped = {}}`,
  `purchases = {stashTabs = 0, receiptIds = {}}`.
- `reconcile` keeps `activeHero` pointing at an existing hero save (else `Heroes.Starting`) and clamps `gold` to an
  integer in 0..`Save.MaxGold` (NaN -> 0).
- Only a missing record (or one with no `data`) is a new player. A record whose root or `data` is not a table fails
  the load (kick, record left untouched and unlocked), so a heartbeat can never overwrite it with defaults.
- Remotes: `Request GetProfile`, `Intent SetSetting`. StateEvents: `Profile`. Config: `Save`, `Heroes`, `Items`,
  `Glimmerwood`. Logic: `SaveMigration`.

### 5.2 InventoryService — `src/server/Services/InventoryService.luau` · server-data

Bag (30, account-wide), Stash (60), equip, sell, sell junk, lock, Forge Upgrade, Gold, stat totals and Power.

```lua
InventoryService.addItem(player, item: Types.Item, x: number?, z: number?): string   -- "bag" | "stash" | "sell"
InventoryService.equip(player, itemId: number): (boolean, string?)
InventoryService.sell(player, itemId: number): (boolean, number)     -- Bag or Stash; needs "sellJunk"
InventoryService.toggleLock(player, itemId: number): boolean         -- [v2] Bag, Stash or any hero's gear
InventoryService.addGold(player, amount: number, reason: string, x: number?, z: number?)
InventoryService.spendGold(player, amount: number, reason: string): boolean   -- [v2] false if not enough
InventoryService.getStatTotals(player): { number }
InventoryService.getPower(player): number
InventoryService.isUpgrade(player, item: Types.Item): (boolean, number)
InventoryService.weakestSlot(player): string
InventoryService.addToStash(player, item: Types.Item, quiet: boolean?): string
InventoryService.onEquipped(fn: (Player, slot: string, item: Types.Item) -> ()): () -> ()
InventoryService.onStatsChanged(fn: (Player) -> ()): () -> ()
-- [v2]
InventoryService.upgrade(player, itemId: number): (boolean, string?)  -- Forge; err "notInHub"|"locked"|"maxLevel"|"gold"
InventoryService.sellJunk(player): (number, number)                   -- count, gold
InventoryService.moveToStash(player, itemId: number): boolean
InventoryService.moveToBag(player, itemId: number): boolean
InventoryService.wornLegendaries(player): { number }                  -- lp of the active hero's gear (cached)
InventoryService.onUpgraded(fn: (Player, Types.Item) -> ()): () -> ()
InventoryService.onLegendaryEquipped(fn: (Player) -> ()): () -> ()     -- worn lp set changed (CombatService refresh)
```
- **Forge Upgrade** (`Intent Upgrade`): `ProgressionService.isUnlocked(player, "forge")`, `HubService.isAtStation(
  player, "forge")`, item owned (Bag, Stash or any hero's gear), `Forge.canUpgrade(item.il, activeHero.level)`,
  cost `Forge.upgradeCost(il, Forge.UpgradeCostPerItemLevel, not tutorial.freeUpgradeUsed)`; on success
  `item.il += 1`, `item.s = Forge.upgradedLines(item.s, il, Items.StatPerItemLevel)`, `tutorial.freeUpgradeUsed =
  true` (+ `TutorialFlag`), `ItemUpgraded{item, cost, free}`, `Gold`, `onStatsChanged` if worn, `onUpgraded`,
  `markDirty("upgrade")`, Daily `forgeUpgrade` via DailyService.report.
- **Sell junk** (`Intent SellJunk`): `Forge.junkTotal(bag, isUpgrade, Items.SellPrice, Forge.JunkMaxRarity)` →
  `BagRemoved{reason="sell"}` each, one `Gold`, `SoldJunk{count, gold}`.
- **Stash** (`Intent StashMove`): hub only (`HubService.isAtStation(player, "stash")`), Bag ↔ Stash with capacity
  checks; `StashAdded{reason="move"}`/`BagRemoved{reason="stash"}` or `StashRemoved{reason="move"}`/`BagAdded`.
  "Bag full → Stash" placement unchanged (`LootRoll.placement`) but now sends `StashAdded{reason="bagFull"}`.
- Equip: weapon type must match the **active** hero; gear is per hero.
- Config: `Items`, `Loot`, `Progression`, `Forge`. Logic: `Power`, `LootRoll`, `Forge`.

### 5.3 LootService — `src/server/Services/LootService.luau` · server-data

```lua
LootService.dropFromSource(player, sourceKey: string, level: number, x: number, z: number)
LootService.dropScripted(player, key: string, x: number, z: number): boolean
LootService.dropItem(player, rolled: { b: number, r: number, il: number, s: { { number } }, lp: number? },
                     x: number, z: number): number
LootService.pickup(player, itemId: number): boolean
LootService.leaveRoom(player, roomId: string)
LootService.onPickedUp(fn: (Player, Types.Item) -> ()): () -> ()
-- [v2]
LootService.dropChest(player, sourceKey: string, level: number, x: number, z: number)  -- room chest, Treasure,
    -- Lantern Guard, loot fountain; reports Daily chestOpened
LootService.dropFirstClear(player, zoneId: string, level: number, x: number, z: number) -- +1 Rare + Gold, once per zone
LootService.grantItem(player, rarity: number, level: number, reason: string): Types.Item?  -- straight into
    -- InventoryService.addItem (Daily rewards); random unlocked slot, active hero's weapon type
LootService.rollLegendary(player, level: number, slot: string?): Types.Item?   -- r = 4 + lp (Legendary.pickDrop)
```
- **[v2] Legendaries:** `Loot.LegendariesEnabled = true`: any rolled rarity 4 gets an `lp` from
  `Legendary.pickDrop(rng, activeHero, slot, Legendaries.List)` (fallback to Rare if 0). Boss kills (`Loot.BossSources`)
  roll `BadLuck.rollBoss(rng, Loot.BossLegendaryChance, world.badLuckMeter, Loot.BadLuckPityAt,
  BadLuck.firstGuaranteed(key, Loot.FirstLegendaryBoss, world.legendariesFound))`; a hit replaces one boss item with
  a Legendary. Every Legendary: `world.legendariesFound += 1`, `badLuckMeter = 0`, `markDirty("legendary")`,
  `LegendaryFound` to the finder and `PartyService.getMembers(player)`, first one ever → `Toast
  Legendaries.FirstToast` + `tutorial.legendaryTaught`. After every boss kill send `BadLuck{meter, pityAt}`.
- Per-player instanced drops in a party: every player in the dead enemy's room (`ZoneService.getRunPlayers`) rolls
  their own loot at **their own** level (04 §3.4: `ZoneService.getLootLevel(player)`).
- Mini-boss/boss `drop` sources from `Config/Enemies`; Elites `Enemies.Elite.drop`.
- Config: `Loot`, `Items`, `Enemies`, `Legendaries`, `Glimmerwood`. Logic: `LootRoll`, `Rng`, `Legendary`, `BadLuck`.

### 5.4 ProgressionService — `src/server/Services/ProgressionService.luau` · server-data

```lua
ProgressionService.getLevel(player): number
ProgressionService.addXp(player, amount: number, reason: string)
ProgressionService.ensureLevel(player, level: number, reason: string)
ProgressionService.setLevelCeiling(player, level: number)
ProgressionService.isUnlocked(player, unlockId: string): boolean
ProgressionService.pushStats(player)
ProgressionService.onLevelUp(fn: (Player, level: number, unlocks: { string }) -> ()): () -> ()
-- [v2]
ProgressionService.getSparks(player): { [string]: string }           -- active hero's picks (read-only)
ProgressionService.chooseSpark(player, slot: string, pick: string): (boolean, string?)
ProgressionService.respec(player, slot: string): boolean              -- slot or "all"; hub only
ProgressionService.offerSparks(player)                                -- sends SparkOffer (call after a room clear / hub arrival)
ProgressionService.switchHero(player, heroId: string): (boolean, string?)  -- creates at SecondHeroStartLevel
ProgressionService.highestHeroLevel(player): number
ProgressionService.onSparksChanged(fn: (Player) -> ()): () -> ()
ProgressionService.onHeroSwitched(fn: (Player, heroId: string) -> ()): () -> ()
```
- **Sparks:** `Sparks.validPick(level, Config/Sparks[hero], slot, pick)`; allowed in the hub, or in a run when the
  player's room has no living enemies (`EntityService.countAlive(ZoneService.getPlayerRoom(player)) == 0`) — never
  mid-fight. Writes `HeroSave.sparks`, sends `SparksChanged`, fires `onSparksChanged` (CombatService rebuilds the
  loadout), `markDirty("spark")`. `Respec` clears picks (hub only, free). `offerSparks` sends
  `SparkOffer{slots = Sparks.pending(...)}`; called on `ZoneService.onRoomCleared`, on hub arrival and after a
  level-up that happens outside combat.
- **Hero switch** (`Intent SwitchHero`, hub, near the Hero station): unknown/unplayable → reject; no save →
  `DataService.createHero(player, id, Heroes.SecondHeroStartLevel)`; sets `activeHero`, sends `HeroSwitched` and
  `HeroStats`, fires `onHeroSwitched` (HeroRigService swaps the rig, CombatService refreshes), `markDirty("hero")`.
  The prologue is never replayed.
- **XP:** kill XP × `PartyScaling.xpMult(ZoneService.getPartySize(player), PartyXpPerMember, PartyXpMax)` ×
  `PartyScaling.catchUpMult(level, highestHeroLevel, CatchUpLevels, CatchUpMult)`; every living party member within
  `PartyXpRadius` gets full kill XP. Kill XP is granted at the player's own level.
- **Ladder:** `LevelUp{level, unlocks}` as v1; toasts/glows are skipped for `Progression.NotYetLive` ids (client
  also checks). Levels 1–25 work; Alpha content ends at 16.
- Config: `Progression`, `Enemies`, `Heroes`, `Sparks`. Logic: `Xp`, `Sparks`, `PartyScaling`.

### 5.5 AnalyticsService — `src/server/Services/AnalyticsService.luau` · server-data

```lua
AnalyticsService.funnel(player, step: number)
AnalyticsService.event(player, name: string, value: number?)
```
- **[v2]** Events (custom, `pcall`): `zoneStart:<zoneId>`, `zoneClear:<zoneId>` (value = seconds), `sparkPick:<id>`,
  `forgeUpgrade`, `legendary:<id>`, `partySize` (value = n), `heroSwitch:<id>`, `dailyClaim`, `travelFail`.

### 5.6 EntityService — `src/server/Services/EntityService.luau` · server-combat

Enemy **and summon** records, 20 Hz movement, budgets, snapshots, the prologue time scale, projectile batching.

```lua
EntityService.spawn(key: string, x: number, z: number, opts: Types.SpawnOpts): Types.EnemyRecord?
EntityService.get(id: number): Types.EnemyRecord?
EntityService.getAll(): { Types.EnemyRecord }
EntityService.countAlive(roomId: string?): number          -- enemies only (summons excluded)
EntityService.pendingCount(roomId: string?): number
EntityService.queryCircle(x, z, radius, out, rewindSeconds: number?): number   -- enemies only
EntityService.positionAt(record, secondsAgo: number): (number, number)
EntityService.applyDamage(record, amount: number, attacker: Player?): boolean
EntityService.knockback(record, dirX, dirZ, studs) ; stun(record, s) ; slow(record, s) ; setInvulnerable(record, on)
EntityService.despawn(record) ; despawnRoom(roomId)
EntityService.setTimeScale(scale, roomId?) ; getTimeScale(roomId?) ; simTime(roomId?)   -- per-room clocks (§3.5);
    -- setTimeScale(1) with no room resets every slowed room
EntityService.onSpawned(fn) ; onDied(fn(record, killer: Player?)) ; onDespawned(fn(record, killed))
EntityService.isInvulnerable(record) ; setHpFloor(record, hp?)
-- [v2]
EntityService.spawnSummon(owner: Player, kind: string, x: number, z: number,
                          opts: { maxActive: number, durationMult: number?, hp: number? }): Types.EnemyRecord?
    -- SummonBudget.evictFor(...) first; nil = refused. Broadcasts SummonSpawned to the run.
EntityService.getSummons(owner: Player): { Types.EnemyRecord }
EntityService.getGizmo(owner: Player): Types.EnemyRecord?
EntityService.despawnSummons(owner: Player, kind: string?)
EntityService.querySummons(x, z, radius, out): number    -- summons enemies can hit/taunt
EntityService.pull(record, towardX: number, towardZ: number, studs: number)   -- enemies only; bosses immune
EntityService.addShield(record, amount: number)          -- Support archetype; absorbed before hp
EntityService.sendProjectile(players: { Player }?, payload: { [string]: any })  -- nil = everyone (§3.6)
EntityService.nextProjectileId(): number
EntityService.setScale(record, scale: number)            -- Mega Gizmo, Big modifier (snapshot-visible via flags/variant)
```
- **[v2] Room floors:** movement clamps use `ZoneService.getRoomFloor(record.roomId)` (prologue, hub and run rooms).
- **[v2] Party scaling:** `SpawnOpts.partyMult` (new optional field, set by ZoneService from
  `PartyScaling.healthMult(n, Enemies.PartyHpPerExtra or BossPartyHpPerExtra)`) multiplies max Health; stored in
  `record.partyMult`. `Budgets.MaxActiveEnemies` still caps live enemies (summons have their own caps).
- **[v2] Summons:** records with `ownerUserId`, `summonKind`, `spawnedAt`, `expiresAt`; Health from
  `Summons[kind].hpOfOwner × owner maxHealth` (nil = cannot be hurt); typeId from `Config/Summons`; flag `Summon`.
  Expired or owner-left summons despawn. Gizmo is never evicted by the budget.
- Spawner archetype children use `SpawnOpts` in the same room and count toward the cap.
- Config: `Enemies`, `Summons`, `Budgets`, `Combat.Lag`. Logic: `SnapshotCodec`, `Damage`, `Shapes2D`,
  `SummonBudget`, `PartyScaling`.

### 5.7 AIService — `src/server/Services/AIService.luau` · server-combat

Archetype state machines at 10 Hz (staggered), summon brains, boss/mini-boss scripts.

```lua
AIService.startBoss(record)                       -- Crackshell, Bristleback, Puffcap Mother, Old Thornhorn
AIService.scriptDodgeLesson(record, player, onDone: (dodged: boolean) -> ())
AIService.onBossPhase(fn: (record, phase: number) -> ()): () -> ()
AIService.secondsUntilHit(player): number
-- [v2]
AIService.onBossDefeated(fn: (record) -> ()): () -> ()  -- after BossEnd{defeated=true} (bosses and mini-bosses)
AIService.resetBossPhase(record)                  -- whole party down: back to the start of its current phase
```
- **[v2] Archetypes** (01 §11, `Config/Enemies`): Swarmer and Brute as v1; **Shooter** (keeps `keepAway`, red aim line
  `telegraph`, then an `EnemyBolt` projectile); **Charger** (red lane, rush at `rushSpeed`, `missStun` after a miss);
  **Bomber** (blinks + red circle, pops and dies; `popsOnDeath` repeats the telegraphed pop where it died);
  **Support** (keeps away, `LinkBeam` to the ally with most Health, `EntityService.addShield`); **Spawner** (pulse
  telegraph, `spawn` child every `interval`, `maxAlive`). Elite modifiers: `speedMult`, `attackCooldownMult`,
  `spawnIntervalMult`, `scale`.
- Targets: nearest living player in the room; **taunting summons** (Anvil Wall, Gizmo with Bodyguard) within their
  `tauntRadius` are preferred. Boss target-based attacks pick a random living player (04 §4). Enemies never move
  players.
- **[v2] Summon brains:** Gizmo follows its owner (`followDistance`, teleports back past `leash`), attacks the nearest
  enemy in `range` at `attacksPerSecond`; Mega Gizmo stomps (`Skills.MegaGizmo`) while the buff lasts. Turrets fire
  `TurretShot` projectiles at the nearest enemy (chain with Zap Turret). Damage via
  `CombatService.summonHit(owner, summonRecord, targetRecord, coef)`.
- **[v2] Mini-bosses:** 3 attacks from `attacks`, one phase, modifier from `modifier`; `BossStart` with the name card.
  **Old Thornhorn:** `phaseAttacks` add one attack per phase at 66%/33% (roar `Phase.roar` s invulnerable,
  `CombatService.dropOrbs`, adds); a `Charge` that ends within `rockRadius` of a `CrystalRock` (positions from
  `ZoneService.getCrystalRocks(record.roomId)`) → `Dizzy{id, seconds}` and `Recover` state for `dizzySeconds`.
- Config: `Enemies`, `Summons`, `Skills`, `Combat.Status`, `Budgets.AiHz`. Logic: `Shapes2D`, `Damage`.

### 5.8 CombatService — `src/server/Services/CombatService.luau` · server-combat

```lua
CombatService.getPlayerState(player): Types.PlayerCombatState?
CombatService.getPlayerStates(): { Types.PlayerCombatState }
CombatService.damagePlayer(player, amount: number, source: Types.EnemyRecord?): boolean
CombatService.healPlayer(player, amount) ; healFull(player)
CombatService.dropOrbs(x, z, count, player: Player?)
CombatService.applyStatus(player, status, duration)
CombatService.refreshStats(player)
CombatService.setHubMode(player, on: boolean)
CombatService.respawnAt(player, x, z)
CombatService.onDodge(fn) ; onSkillUsed(fn(player, slotKey)) ; onPlayerDied(fn) ; onEnemyHit(fn)
-- [v2]
CombatService.refreshLoadout(player)       -- rebuild resolved skill defs: Sparks.applyPick -> Legendary.resolveSkill
CombatService.getLoadout(player): { [string]: { [string]: any } }   -- slotKey -> resolved def (read-only)
CombatService.setCombatLevel(player, level: number?)  -- party raise to the zone base level (nil = own level)
CombatService.summonHit(owner: Player, summon: Types.EnemyRecord, target: Types.EnemyRecord, coef: number)
CombatService.resetCooldowns(player)
CombatService.isDown(player): boolean      -- lying in a revive ring
CombatService.onRevived(fn: (Player, by: Player) -> ()): () -> ()
CombatService.onPartyWiped(fn: (roomId: string) -> ()): () -> ()
```
- **[v2] Loadout:** per player, rebuilt on `ProgressionService.onSparksChanged/onHeroSwitched`,
  `InventoryService.onLegendaryEquipped` and level-up. Every cast uses `CastPlan.plan(def)`: projectiles (Bolt Wrench
  path with bounces resolved now, §3.6), `charges` ("uses"), `count`/`pattern = "line"` impacts, `pullRadius/
  pullStuds` (`EntityService.pull`), summons (`EntityService.spawnSummon(owner, plan.summonKind, x, z,
  {maxActive = plan.maxActive, durationMult = plan.summonDurationMult})`), Mega Gizmo buff on
  `EntityService.getGizmo`, `everyNth/nthMult`, `finisherCoef`. Special: Brann Crowd Brace (+ Spark Thorny /
  Second Wind), Mox Buddy Bot (spawns/rebuilds Gizmo after `special.rebuildSeconds` or
  `hooks.summonRebuildSeconds`; Bodyguard/Fix-It Beam). Prismcatch: on an Elite kill by this player,
  `Legendary.canReset(lastResetAt, os.clock(), hooks.cooldownResetIcd)` → `resetCooldowns`.
- **Humanoid deaths:** the client disables Reset Character (`StarterGui:SetCore("ResetButtonCallback", false)`,
  InputController). A Humanoid death only counts as a void fall (respawn at the door, no ring) when the root is
  gone or within `Combat.Respawn.fallMarginY` of `Workspace.FallenPartsDestroyHeight`; any other takes the normal
  death path (co-op ring + wipe check). Either way the next respawn keeps cooldowns, Super and dodge charges.
- **[v2] Revive rings** (01 §9, no remote): in a run with ≥ 2 players, 0 Health → down (not dead): broadcast
  `ReviveRing{userId, x, z, secondsLeft, progress}` every `Respawn.reviveCheckSeconds`; an ally alive within
  `Respawn.reviveRadius` and `AntiCheatService.inRoomBounds` accumulates; after `reviveStandSeconds` → revive at
  `reviveHealth`, `Revived`. Timeout `coopRingSeconds` → normal respawn at the room entrance after
  `Respawn.delay`. Whole party down → `onPartyWiped(roomId)` (ZoneService respawns everyone, AIService resets the boss
  phase). Solo keeps the v1 rule.
- **[v2] Combat level:** Health and skill damage use `math.max(level, combatLevel)` during a run
  (`Combat.RaiseToZoneBase`); XP and loot stay at the hero's own level.
- AFK input: every accepted `UseSkill` calls `AntiCheatService.noteInput(player)`.
- Config: `Skills`, `Heroes`, `Sparks`, `Summons`, `Legendaries`, `Combat`, `Items`, `Budgets`. Logic: `Shapes2D`,
  `Damage`, `AutoAim`, `CombatEventCodec`, `Rng`, `Sparks`, `Legendary`, `CastPlan`.

### 5.9 AntiCheatService — `src/server/Services/AntiCheatService.luau` · server-combat

```lua
AntiCheatService.onUseSkill(fn) ; onDodge(fn) ; onIntent(action, fn) ; onRequest(kind, fn)
AntiCheatService.inRoomBounds(player, x, z): boolean     -- RoomBounds of ZoneService.getPlayerRoom (live ids)
AntiCheatService.grantBurst(player, studs) ; setMoveAllowance(player, sps) ; allowTeleport(player)
AntiCheatService.flag(player, reason, score) ; getScore(player)
-- [v2]
AntiCheatService.nearPoint(player, x: number, z: number, range: number): boolean   -- station/NPC distance check
AntiCheatService.noteInput(player)                       -- skill input resets the AFK timer
AntiCheatService.onAfk(fn: (Player) -> ()): () -> ()     -- AfkSeconds without movement/skill input, in a run
```
- **[v2]** Gate uses `Logic/ArgCheck` for every Intent/Request kind (§3.2).
- **[v2] AFK** (04 §7.1, 06 §20.10): in a run only, movement ≥ `AfkMoveStuds` per speed check or `noteInput`
  resets it; at `AfkWarnSeconds` send `AfkWarning{secondsLeft}`; at `AfkSeconds` fire `onAfk` (TravelService sends
  the player to the hub, keeping all loot). Movement clears the warning (`AfkWarning{secondsLeft = 0}`).
- Room bounds: run rooms and corridors are covered by the run's `RoomBounds` parts; a hero standing in a corridor
  overlap keeps their current room.
- Config: `AntiCheat`, `Budgets.RemoteRates`, `Save.MaxItemId`. Logic: `TokenBucket`, `Shapes2D`, `ArgCheck`.

### 5.10 WorldBuilder — `src/server/Services/WorldBuilder.luau` · world-zone

Builds the Sunfall Cove prologue (v1) in **Init when `PlaceKind.hosts("prologue")`**. **[v2]** It no longer builds the
MVP hub stub (HubBuilder owns Lumen Square); `getSpawnCFrame("hub")` delegates to `HubBuilder.getSpawnCFrame()`.
Lighting presets now include `Glimmerwood`.

```lua
WorldBuilder.getRoomModel(roomId) ; getInteractable(interactId) ; getStatue(heroId)
WorldBuilder.setDoorOpen(doorId, open) ; isDoorOpen(doorId) ; setPortalOpen(open)
WorldBuilder.applyLightingPreset(name: string)   -- snaps the server Lighting (no tween); prefer applyLightingFor
WorldBuilder.applyLightingFor(player: Player, name: string)   -- every place: PlayerAttr.LightingPreset; the client
    -- (VFXController) tweens its own Lighting, so no tween steps replicate and Dev-place players never fight
WorldBuilder.getSpawnCFrame(roomId: string): CFrame
```
- **[v2]** Mox's statue becomes playable (`Heroes.mox.playable`); Vela stays "Coming soon!".
- Config: `Zones`, `Palette`, `Lighting`, `Heroes`.

### 5.11 HubBuilder [v2] — `src/server/Services/HubBuilder.luau` · world-hub

Builds Lumen Square in **Init when `PlaceKind.hosts("hub")`** from Parts/WedgeParts (cream stone + teal roofs,
`Palette.LumenSquare`): round plaza (`Hub.plazaRadius`), `RoomBounds` with `RoomId = "hub"`, spawn point
(`SpawnId "hub"`), the broken Prism floating over the Show-off Stage, Lumi (round guide NPC, `Interactable lumi`),
and the 6 stations at `Hub.Stations[*].pos` with unnamed keeper NPCs, each tagged `Station` (StationId) with a
`ProximityPrompt`. Stations are built neutral: lit/dim/padlock is per player and drawn by HubController.

```lua
HubBuilder.getStationAnchor(stationId: string): BasePart?
HubBuilder.getStationModel(stationId: string): Model?
HubBuilder.getSpawnCFrame(): CFrame                -- Hub.spawn, facing the Map
HubBuilder.getLumi(): Model?
HubBuilder.setPrismGlow(fraction: number)          -- 0..1, Hub.Prism.glowPerBiome per biome boss beaten
```
- Config: `Hub`, `Palette`, `Lighting`. Uses `Protocol.Tag/Attr/InteractId/StationId`.

### 5.12 GlimmerwoodBuilder [v2] — `src/server/Services/GlimmerwoodBuilder.luau` · world-zone

Builds one run from a plan, from Parts only (`Palette.Glimmerwood`: emerald + lantern gold, bark, lilac mushroom
caps; no cyan, no full green): each room's floor (`sizeX × sizeZ`), low walls (`Occluder`), layout props (mirrored
with the room), the exit door slab (`Door`, closed), corridors, `RoomBounds` per room covering floor + its entry
corridor, `SpawnPoint` entrance per room, the Healing Fountain at room 1's entrance and at the arena door, bonus
objects (`BonusObject`), the arena with `CrystalRock`s (Thornhorn only), loot fountain spot and the two end portals
(`Portal`, hidden until opened).

```lua
GlimmerwoodBuilder.build(plan: Types.ZoneRunPlan, slot: number, liveRoomId: (planId: string) -> string): Model
GlimmerwoodBuilder.destroy(slot: number)
GlimmerwoodBuilder.setDoorOpen(slot: number, liveRoomId: string, open: boolean)   -- the room's exit door
GlimmerwoodBuilder.setPortalsOpen(slot: number, open: boolean)
GlimmerwoodBuilder.getPortal(slot: number, portalId: string): BasePart?            -- "hub" | "next"
GlimmerwoodBuilder.getCrystalRocks(slot: number): { { number } }                  -- world { x, z }
GlimmerwoodBuilder.getBonusObjects(slot: number): { BasePart }
GlimmerwoodBuilder.removeBonusObject(part: BasePart)                               -- smashed crystal / opened chest
```
- Builds synchronously and cheaply (≤ 5 rooms × a few dozen Parts); rooms are `Model`s with
  `ModelStreamingMode = Atomic`; doors/portals `Persistent`. Doors use the v1 slab attributes
  (`ClosedCFrame/OpenCFrame/Open`), so DoorController animates them unchanged.
- Config: `Glimmerwood`, `Palette`, `Places`. Logic: `RoomPlan` (mirrorX for props).

### 5.13 HeroRigService — `src/server/Services/HeroRigService.luau` · world-zone

v1 Brann rig plus **[v2] Mox**: smallest hero, backpack workshop, glowing teal wrench (`HeroAccent.mox`); templates
`ReplicatedStorage.HeroModels.Brann` / `.Mox`. The character model follows the active hero.

```lua
HeroRigService.getTemplate(heroId: string): Model?
HeroRigService.setWeaponLook(player, item: Types.Item?)
HeroRigService.setJumpEnabled(player, on: boolean)
HeroRigService.applyHero(player, heroId: string)    -- [v2] rebuild the character as that hero (keeps position)
```
- Subscribes to `InventoryService.onEquipped` (Weapon) and **[v2]** `ProgressionService.onHeroSwitched`.
  `StarterPlayer.StarterCharacter` stays Brann; `CharacterAdded` swaps to the active hero's rig.
- Config: `Heroes`, `Palette`, `Items`.

### 5.14 ZoneService — `src/server/Services/ZoneService.luau` · world-zone

v1: room flow, waves, doors, the prologue script mode (tutorial beats), failsafes, boss start/end, the prologue portal,
the Healing Fountain. **[v2]** adds Glimmerwood runs (run place and Dev place). The MVP hub-stub Map stand,
`arenaReplay`, `Request StartZone` and `Request ReturnToHub` handlers are retired (PartyService / TravelService own
those requests; HubService owns the hub).

```lua
ZoneService.getPlayerRoom(player): string    -- prologue ids | "hub" | live run ids ("1:r3")
ZoneService.isPrologue(player): boolean ; isHub(player): boolean
ZoneService.getZoneLevel(player): number     -- prologue: clamp; run: plan.level (party's zone level)
ZoneService.getRespawnPoint(player): (number, number)
ZoneService.teleportToHub(player)            -- prologue portal; [v2] calls TravelService.toHub({ player })
ZoneService.onRoomChanged(fn: (Player, roomId: string) -> ()): () -> ()
-- [v2]
ZoneService.startRun(players: { Player }, handoff: Types.PartyHandoff): (boolean, string?)
    -- allocates a slot (Run place: 1), RoomPlan.plan(Rng.new(seed), ...), GlimmerwoodBuilder.build, places
    -- everyone at room 1, CombatService.setHubMode(false) + setCombatLevel, ZoneStart + LumiLine, first wave
ZoneService.leaveRun(player)                 -- keeps loot/XP; LootService.leaveRoom; frees the slot when empty
ZoneService.getRun(player): { slot: number, plan: Types.ZoneRunPlan, roomIndex: number, players: { Player } }?
ZoneService.getRunPlayers(player): { Player }   -- everyone in the same run (solo: { player }; hub/prologue: { player })
ZoneService.getPartySize(player): number        -- players in the run (1 outside runs)
ZoneService.getLootLevel(player): number        -- the hero's own level clamped to the zone (04 §3.4)
ZoneService.getRoomFloor(roomId: string): (number, number, number, number)?   -- cx, cz, sizeX, sizeZ
ZoneService.getRoomMap(player): { [string]: any }?   -- GetMapData "run" shape (Protocol comment)
ZoneService.getCrystalRocks(roomId: string): { { number } }
ZoneService.onRoomCleared(fn: (players: { Player }, liveRoomId: string, kind: string) -> ()): () -> ()
ZoneService.onZoneCleared(fn: (players: { Player }, zoneId: string) -> ()): () -> ()
ZoneService.onRunStarted(fn: (players: { Player }, zoneId: string) -> ()): () -> ()
```
- **Run flow** (04 §3.5): rooms in plan order; the current room's exit door stays closed until its waves are cleared;
  waves spawn `PackPlan`s (`EntityService.spawn` with `partyMult`, `elite`, `modifier`), next wave when
  `countAlive + pendingCount == 0`. Room clear → open door, `Room{state="cleared"}`, `GoldenTrail` of the next room,
  `onRoomCleared` (ProgressionService offers Sparks), `markDirty("roomClear")`, room chest for fight/elite rooms
  (`LootService.dropChest(player, "chest", ...)` per player). Bonus rooms: Treasure (chest), Crystal Smash (3 crystal
  `BonusObject`s with `crystalHp`, hit by skills via `CombatService.onEnemyHit`-style checks inside the room, 20 s,
  Gold per crystal + all-3 bonus), Lantern Guard (stand in the circle 20 s while `wavePack`s spawn) — `BonusRoom`
  updates, Daily `bonusCleared`. Arena: name card (`BossStart`), `AIService.startBoss`; mini-boss/boss death →
  loot fountain (`dropChest(player, "boss"/"miniboss")` per player), `PortalsOpen`, `ZoneEnd{cleared, firstClear,
  nextZoneId}`, `world.zonesCleared`, `world.unlockedZones[next] = true` + `Unlock{"zone:"..next}`,
  `world.bossesBeaten[key]`, `LootService.dropFirstClear`, Daily `bossKill`, `onZoneCleared`.
- **Portals:** Hub → `TravelService.toHub(runPlayers)`; Next Zone (leader's step decides for the party) →
  `TravelService.toNextZone(runPlayers, nextZoneId)`.
- **Revive and wipe:** `CombatService.onPartyWiped(roomId)` → respawn all at the room entrance; arena: also
  `AIService.resetBossPhase`.
- Healing Fountains: 4 Hz proximity per run (`Combat.Fountain.radius`) → `CombatService.healFull`.
- Room changes inside a run follow the v1 door gating (a forward change needs the exit door open).
- Prologue: v1 behaviour; Mox can be picked at the statue (`Heroes.Playable`); the first weapon uses
  `Loot.Scripted.firstWeapon.baseByHero[heroId]` (LootService). The prologue place runs one player.
- Config: `Zones`, `Glimmerwood`, `Enemies`, `Combat`, `Loot`, `Lumi`, `Places`, `UI.Toasts`. Logic: `RoomPlan`,
  `Rng`, `PartyScaling`.

### 5.15 HubService [v2] — `src/server/Services/HubService.luau` · world-hub

The station framework (CollectionService `Station` tags + server proximity checks), hub arrival, Lumi, the Map data.

```lua
HubService.arrive(player, opts: { fromRun: boolean? }?)  -- place at Hub.spawn (next to the Map), setHubMode(true),
    -- Room{roomId="hub"}, lighting/music preset, LumiLine for the next unlock moment, SparkOffer, HubReached funnel
HubService.isInHub(player): boolean
HubService.isAtStation(player, stationId: string): boolean  -- in hub + AntiCheatService.nearPoint(station, StationRange)
HubService.isStationUnlocked(player, stationId: string): boolean   -- ProgressionService.isUnlocked(station.unlock)
HubService.getMapData(player): { [string]: any }          -- GetMapData "hub" shape: islands -> zones with
    -- unlocked (world.unlockedZones), cleared, recommendedPower, status "ok"|"hard"|"locked" (Power vs recommended)
HubService.lumi(player, key: string)                      -- LumiLine from Config/Lumi.Hub
HubService.onStationTriggered(fn: (Player, stationId: string) -> ()): () -> ()  -- server ProximityPrompt
```
- Registers `Request GetMapData` (hub → `getMapData`; in a run → `ZoneService.getRoomMap`).
- Station prompts are server-validated and only *inform* (open UI is client-side: the client listens to the same
  prompt via `ProximityPromptService`); every state-changing station action re-checks `isAtStation` in its owner.
- Prism glow: `HubBuilder.setPrismGlow(#biome bosses beaten × Hub.Prism.glowPerBiome)` per player is client-side;
  the server sets the global glow from the hub's highest progress only for the Show-off moment (Beta). Alpha: client.
- Config: `Hub`, `Lumi`, `Glimmerwood`, `AntiCheat.StationRange`.

### 5.16 TravelService [v2] — `src/server/Services/TravelService.luau` · world-hub

Every move between areas: real `TeleportService` between places, in-place moves in Studio and the Dev place.

```lua
TravelService.toHub(players: { Player })                  -- Run/Prologue -> Hub (ONE TeleportAsync for the group)
TravelService.toRun(players: { Player }, zoneId: string, partyId: string?): (boolean, string?)
TravelService.toNextZone(players: { Player }, zoneId: string)   -- Run place: restarts locally (no teleport)
TravelService.getHandoff(player): Types.PartyHandoff?     -- Run place: what this player arrived with
TravelService.onArrived(fn: (Player, area: string) -> ()): () -> ()   -- "hub" | "run" | "prologue"
```
- `toRun`: `runId = HttpService:GenerateGUID(false)`, `seed = Random.new():NextInteger(1, 2^31 − 1)`, handoff
  `{runId, partyId, zoneId, leaderUserId, members, seed, createdAt}`.
  - `PlaceKind.canTeleport("Run")`: write the handoff to MemoryStore `Places.MemoryStore.PartyHandoff`
    (key runId, TTL), `TeleportService:ReserveServer(placeId)`, send `Teleport{target="run", zoneId}`, wait
    `Places.Teleport.screenSeconds`, `DataService.releaseForTeleport(p)` each member in parallel (forceSave if that
    fails), `TeleportAsync(placeId, players,
    TeleportOptions{ReservedServerAccessCode, TeleportData = {runId = runId}})`. `TeleportData` is only a lookup
    key; everything else comes from MemoryStore and the profile.
  - Otherwise (Studio / Dev / place id 0): `Teleport{...}` screen, then `ZoneService.startRun(players, handoff)`.
  Players still here after the last retry get `DataService.reclaim(p)` before `TravelFailed`.
- `toHub`: Run/Prologue place with `canTeleport("Hub")` → releaseForTeleport + one `TeleportAsync(HubPlaceId, players)`;
  otherwise `ZoneService.leaveRun(p)` + `HubService.arrive(p, {fromRun = true})`.
- Failures (`TeleportInitFailed` or a thrown call): retry `Places.Teleport.retries` times after
  `Places.Teleport.backoff[i]` s; then keep the players where they are (their profile is still loaded: the lock is
  only released by `PlayerRemoving` after a successful teleport), send `TravelFailed{text = UI.Toasts.teleportFail}`,
  `AnalyticsService.event("travelFail")`.
- Arrival: Run place → read `TeleportData.runId` from `player:GetJoinData()`, fetch the handoff, wait up to
  `Teleport.arriveTimeoutSeconds` for every listed member that is coming, then one `ZoneService.startRun`;
  `PartyService.adoptFromHandoff(handoff)`. No/expired handoff → send to the hub. Hub place → `HubService.arrive`.
  Prologue place → a player with `tutorial.prologueDone` is sent to the hub at once (06 §14).
- Registers `Request ReturnToHub` (leave a run: `toHub({player})`, the run goes on) and handles
  `AntiCheatService.onAfk` (→ `toHub({player})`).
- Config: `Places`, `UI.Toasts`. Util: `PlaceKind`.

### 5.17 PartyService [v2] — `src/server/Services/PartyService.luau` · server-social

Same-server parties (04 §7): create, invite, accept, leave, kick, Ready + countdown, the Party Board, starting a zone.

```lua
PartyService.getParty(player): Types.Party?
PartyService.getMembers(player): { Player }        -- online members on this server (solo: { player })
PartyService.getPartySize(player): number
PartyService.isLeader(player): boolean
PartyService.startZone(player, zoneId: string): (boolean, string?)   -- the Request StartZone handler
PartyService.adoptFromHandoff(handoff: Types.PartyHandoff)           -- Run place: rebuild the party, all ready
PartyService.onPartyChanged(fn: (party: Types.Party) -> ()): () -> ()
```
- Requests: `PartyCreate` (needs `ProgressionService.isUnlocked("party")`, hub only), `PartyInvite(userId)` (same
  server, not already in a party, expires after `Social.Party.InviteSeconds` → `PartyInvite` event), `PartyAccept
  (partyId)` (invite or open Board party, `MaxSize`), `PartyLeave`, `PartyKick(userId)` (leader), `GetPartyBoard`
  (≤ `BoardRows` open parties), `SetPartyOpen`. Intent `PartyReady(boolean)`. Friend invites from outside the server
  use `SocialService:PromptGameInvite` on the client (no server call).
- `StartZone(zoneId)`: zone exists in `Glimmerwood.Zones` and `world.unlockedZones[zoneId]` for the requester; solo
  → `TravelService.toRun({player}, zoneId)`. Party: leader only (`notLeader`), sets `zoneId`, starts the
  `ReadyCountdownSeconds` countdown (`Countdown{seconds, reason="party"}`); all Ready → go at once; countdown end →
  `TravelService.toRun(members, zoneId, party.id)`. Members do not need the zone unlocked.
- Sends `PartyState{party = PartyView}` to every member on every change (and `{party = nil, reason}` to a leaver),
  `PartyBoard` to hub players at most every `BoardPushSeconds`. Leader leaves → the next member leads; empty → gone.
- In a run, a member who leaves the run leaves the party for that run only (the run goes on; 04 §7.1).
- Config: `Social.Party`, `Glimmerwood`. Calls `TravelService`, `ProgressionService`, `InventoryService.getPower`.

### 5.18 DailyService [v2] — `src/server/Services/DailyService.luau` · server-social

Daily Goals (04 §6) on the Board from L10.

```lua
DailyService.report(player, key: string, amount: number)   -- Protocol.DailyKey; ignored before L10
DailyService.refresh(player)                                -- UTC rollover check (on load, hub arrival, every minute)
```
- On load / L10 level-up / rollover: `DailyGoals.refresh(profile.daily, DailyGoals.dayNumber(os.time(),
  Daily.SecondsPerDay), rules, picker)` with `picker(day) = DailyGoals.pickForDay(Rng.new(userId * 7919 + day),
  Daily.Pool, Daily.GoalsPerDay)` → `DailyGoals{day, goals, bonusReady}`.
- Gameplay reports: `swarmerKill` (EntityService.onDied for `archetype == "Swarmer"`, the killer's party in the room),
  `eliteKill`, `bossKill` (ZoneService.onZoneCleared / mini-boss + boss deaths), `chestOpened` (LootService.dropChest),
  `bonusCleared` (ZoneService), `forgeUpgrade` (InventoryService.onUpgraded) → `DailyProgress`, toast
  `UI.Toasts.dailyDone` on completion.
- `Intent ClaimDaily(index)`: hub, near the Board, `dailyGoals` unlocked; `1..9` → `DailyGoals.claim` → Gold
  (`Reward.goldBase + goldPerLevel × level`) + `LootService.grantItem(player, Reward.itemRarity, level, "daily")`;
  `0` → `DailyGoals.claimBonus` → `BonusChest` (`items` × Rare + Gold). Sends `DailyClaimed`, `markDirty("daily")`.
- Config: `Daily`, `Loot.Gold`. Logic: `DailyGoals`, `Rng`.

### 5.19 ChatService [v2] — `src/server/Services/ChatService.luau` · server-social

Quick Chat (07 §3.2): pre-written lines and map pings, never typed text (Roblox chat stays as is).

```lua
ChatService.sendLine(player, line: number)          -- also the Intent QuickChat handler
ChatService.sendPing(player, x: number, z: number)  -- also the Intent QuickPing handler
```
- Rate limit: one bubble or ping per `Social.QuickChat.CooldownSeconds` per player (silently dropped).
- Line index 1..#Lines; ping within `PingMaxDistance` of the hero and `AntiCheatService.inRoomBounds`.
- Recipients: the sender's run players (in a run) or party members (in the hub), always including the sender.
  Sends `QuickChat{userId, line}` / `QuickChat{userId, x, z}`.
- Config: `Social.QuickChat`.

---

## 6. Client controllers

Same module shape (`Init(registry)`, `Start()`); peers via `registry.Controllers.X`. Everything client-created goes
under `Workspace.ClientFx` or `PlayerGui`. `ScreenGui.ResetOnSpawn = false`, `ScreenInsets = DeviceSafeInsets`,
`UIScale` for size. Read live data from `ClientState`; listen with `StateEvents.on`. Menus never pause, close with
✕ / Esc / B, full-screen on phones (05 §5).

### 6.1 InputController — `src/client/Controllers/InputController.luau` · client-core

```lua
InputController.getInputKind(): string ; onInputKindChanged(fn) ; press(slotKey) ; release(slotKey)
InputController.pressAt(slotKey, worldX, worldZ) ; onAction(fn(slotKey, phase)) ; getCooldown(slotKey): (rem, total)
InputController.getDodgeCharges(): (charges, toNext) ; setEnabled(on) ; setCombatEnabled(on) ; getFacing()
InputController.cancel(slotKey) ; getSkillId(slotKey): string? ; isCombatEnabled(): boolean
-- [v2]
InputController.getUses(slotKey: string): (number, number)   -- uses left, max (Double Leap, Two Mines)
InputController.getResolvedSkill(slotKey: string): { [string]: any }?  -- client copy of Sparks + Legendary resolve
```
- **[v2]** Skills come from the **active** hero (`ClientState.hero()` + `Heroes[activeHero].skills`); rebuilt on
  `HeroSwitched`, `SparksChanged`, gear changes (same `Sparks.applyPick` → `Legendary.resolveSkill` as the server,
  for prediction only). Mox aim: Bolt Wrench auto-aims the first target; Turret Pop / Magnet Mine aim like circle
  skills; Mega Gizmo has no aim. Cooldown resets: listen for the server's `SkillRejected` corrections only.
- PC: LMB / Q / E / R / Space / B (Bag) / **[v2]** M (Map in the hub), H (Hero station screen in the hub); gamepad
  as v1. Config: `Skills`, `Combat`, `Heroes`, `Sparks`, `Legendaries`.

### 6.2 CameraController — `src/client/Controllers/CameraController.luau` · client-core

```lua
CameraController.setZoom(preset) ; shake(kind) ; setFocusOverride(position?) ; getZoom(): string
```
- Fixed 55° everywhere (hub included). `BossStart` (bosses **and** mini-bosses) → far; `BossEnd` → near.

### 6.3 EntityRenderer — `src/client/Controllers/EntityRenderer.luau` · client-core

```lua
EntityRenderer.getTargets(out): number ; getPosition(id): Vector3? ; getModel(id): Model? ; flash(id)
EntityRenderer.getAggroCount(): number ; hitStop(s) ; setTarget(id) ; getTypeId(id) ; getHeight(id) ; isBoss(id)
-- [v2]
EntityRenderer.isSummon(id: number): boolean ; getOwner(id: number): number?   -- userId from SummonSpawned
EntityRenderer.getAll(out: { { id: number, x: number, z: number, kind: string } }): number  -- minimap feed
```
- **[v2]** One `Pool` per typeId: **7 shared rigs** (`Enemies.Rigs`) built from Parts, skinned by
  `Enemies[key].skin` colors (Glimmerwood: dark desaturated bodies, magenta weak spots), plus the 3 bosses/mini-bosses
  as scaled rigs with a name nameplate, and the 3 summons (Gizmo: round teal bot; turret; anvil wall) with the
  owner's party-color ring (you = cyan, allies = `Palette.Party`). Elites: purple crown nameplate + modifier name.
- **[v2] Projectiles:** listens to the `Projectiles` remote, flies pooled bolts/wrenches along `path` at `speed`
  (player = cyan/white, enemy = red with an Ember core), releases on `end` or arrival.
- `Dizzy` → stars over the boss. Config: `Enemies`, `Summons`, `Combat.Lag`, `Palette`, `VFX`.

### 6.4 VFXController — `src/client/Controllers/VFXController.luau` · client-core

```lua
VFXController.playSkill(slotKey, x, z, dirX, dirZ) ; damageNumber(pos, amount, kind) ; deathBurst(pos, scale)
VFXController.lootBeam(itemId, pos, rarity) ; clearLootBeam(itemId) ; levelUp() ; setBatterySaver(on)
VFXController.damageNumberFor(key, pos, amount, kind) ; isBatterySaver(): boolean
-- [v2]
VFXController.showTrail(points: { number }) ; clearTrail()      -- golden trail dots (Palette.GoldenTrail)
VFXController.legendaryMoment(name: string)                     -- 0.3 s local slow-mo, orange edge glow, banner
VFXController.stationBeam(position: Vector3, seconds: number)   -- one sky beam on a station unlock
```
- **[v2]** Mox skill VFX (teal accent `HeroAccent.mox`), `ReviveRing` (cyan ring + shrinking timer + "stand here"
  icon, no words), `LinkBeam` (gold beam), `GoldenTrail` (runs; the prologue keeps TutorialController's trail),
  `LegendaryFound` for yourself (`legendaryMoment`) or a party member (toast only), `PortalsOpen` portal glow.
  Telegraph shapes add `Line` lanes (Charger, Thornhorn Charge, Shooter aim line).
- Config: `VFX`, `Palette`, `Budgets`, `UI`.

### 6.5 AudioController — `src/client/Controllers/AudioController.luau` · client-core

```lua
AudioController.play(soundKey, position?) ; playMusic(trackKey) ; setVolumes(music, sfx, ui)
```
- **[v2]** `playMusic` takes `Config/Audio.Tracks` keys (`SunfallCove`, `LumenSquare`, `Glimmerwood`, `Boss`);
  Explore/Fight stems per track (`fight` may be nil). Hub arrival → `LumenSquare`; `ZoneStart` → `Glimmerwood`;
  `BossStart` → `Boss`; `BossEnd` → back. New one-shots: Mox skills, `LumiLine` chirp, party/forge/stash/daily/
  revive/portal/legendary sounds. Ids are 0: silent no-ops.

### 6.6 HeroAnimator — `src/client/Controllers/HeroAnimator.luau` · client-core

v1 procedural animation for every `HeroRig` character; **[v2]** Mox (shorter limbs, backpack bob, throw pose on
`onAction("attack", "cast")`), `AssetIds.Animations.Mox*` when non-zero.

### 6.7 DoorController — `src/client/Controllers/DoorController.luau` · client-core

v1; **[v2]** also run doors (same slab attributes) and the end `Portal`s' open/close glow.

### 6.8 HUDController — `src/client/Controllers/HUDController.luau` · client-ui

```lua
HUDController.getSlotButton(slotKey): GuiObject? ; getBagButton(): GuiObject ; getPromptAnchor(): GuiObject
HUDController.pulse(slotKey) ; toast(text, icon?) ; setCombatHudVisible(on) ; getPowerLabel(): GuiObject
-- [v2]
HUDController.setSparkBadge(slotKey: string, state: "none" | "picked" | "waiting")   -- ✦ / "!" on the button
HUDController.getAdventureButton(): GuiObject?
HUDController.showLumi(text: string, seconds: number?)       -- portrait bubble (LumiLine), skipped by moving
HUDController.setXpIcons(party: boolean, catchUp: boolean)  -- two-heads / ×2 icons on the XP bar
HUDController.showCountdown(seconds: number, reason: string)
```
- **[v2]** Skill buttons follow the active hero; uses pips for `charges`; spark badges from `ClientState.sparkOffer()`
  and `hero().sparks`; party portraits (≤ 3 allies: Health bar + down state + leader flag) top-left under your bar;
  `AfkWarning` "Still there?" bubble; travel screen for `Teleport` with the biome image + one tip, `TravelFailed`
  "Try again" button (re-sends the last request); hub HUD: combat buttons hidden, **Adventure!** button (runs to the
  Map: `Humanoid:MoveTo(Hub.Stations.map.pos)`, press twice/arrival → `MapController.open()`), quest line
  "Story: Heal Glimmerwood (n/3)".

### 6.9 BagController — `src/client/Controllers/BagController.luau` · client-ui

```lua
BagController.open() ; close() ; toggle() ; isOpen() ; onOpened(fn) ; getEquipButton() ; equipSelected() ; sellJunk()
-- [v2]
BagController.openStash()        -- hub Stash station: Bag grid + Stash grid side by side; tap moves (Intent StashMove)
BagController.isStashOpen(): boolean
```
- **[v2]** Simple Mode ends at `sellJunk` (L9): Sell, **Sell junk** (one confirm with the Gold total; `Intent
  SellJunk`), Lock (long-press / right-click / Y) everywhere; Legendary items show the orange power line
  (`Legendaries.List[lp].text`) and ask to confirm before Sell (`Forge.ConfirmSellRarity`). The viewport shows the
  active hero (`HeroModels.<Name>`). First open of the Stash → `TutorialAck "firstOpen:stash"`.

### 6.10 TutorialController — `src/client/Controllers/TutorialController.luau` · client-ui

v1 prologue beats, statue cards (**[v2]** Mox playable: "Good first pick" ribbon on both), golden prologue trail,
re-hints, "Still there?", toasts for `EliteSpawned`, travel screen. `TutorialController.isGuiding(): boolean`.

### 6.11 LootLabelController — `src/client/Controllers/LootLabelController.luau` · client-ui

v1 (`pickupNearest`, `pickup`, `getNearestPosition`, `count`); **[v2]** Legendary labels: orange, star marker,
4× beam via `VFXController.lootBeam`, minimap star via `MinimapController.addMarker`.

### 6.12 SettingsController — `src/client/Controllers/SettingsController.luau` · client-ui

v1 panel; **[v2]** the **Leave** button shows in any run (`ClientState.zone() ~= nil`) → `Request ReturnToHub`.

### 6.13 SparkController [v2] — `src/client/Controllers/SparkController.luau` · client-ui

```lua
SparkController.open(slot: string?)      -- the card view for the first waiting slot (or `slot`)
SparkController.isOpen(): boolean
```
- `SparkOffer` with slots → (after combat, never mid-fight: `ClientState` room cleared or hub) shows **two big cards**
  (≥ 40% width on phones): icon (`AssetIds.Images[option.icon]` or a glyph), name, ≤ 12-word text, no numbers. Tap →
  flip + sparkle → `Intent ChooseSpark {slot, pick}`; footer `Sparks.Footer`. The first card ever is the one guided
  moment (`Sparks.CardPrompt`, ghost hand) → `TutorialAck "sparkCardSeen"`. L16 uses `Sparks.SpecialPrompt`.
- Keeps `HUDController.setSparkBadge` in sync. Respec lives on the Hero screen (HeroPickerController calls
  `Intent Respec`).

### 6.14 HeroPickerController [v2] — `src/client/Controllers/HeroPickerController.luau` · client-ui

```lua
HeroPickerController.open() ; close() ; isOpen(): boolean
```
- Hero station screen (05 §5.2): the 4 buttons with names, ✦ per picked Spark, "! Spark" on waiting ones (opens
  `SparkController.open(slot)`), the Special line, **Change Spark** (Respec, hub only, free), and **Switch hero**: a
  row of hero cards (`Heroes.Playable`; Vela "Coming soon!"), the second hero shows "Starts at level 6" →
  `Intent SwitchHero heroId`. Viewport of `HeroModels.<Name>`. First open → `TutorialAck "firstOpen:hero"`.

### 6.15 ForgeController [v2] — `src/client/Controllers/ForgeController.luau` · client-ui

```lua
ForgeController.open() ; close() ; isOpen(): boolean
```
- Forge station panel: item list (worn gear first, then Bag, then Stash), compare-style card with the next level's
  numbers (`Forge.upgradedLines` preview), one big **Upgrade** button with the Gold price
  (`Forge.upgradeCost`, "Free!" for the first one), Sell. Disabled with "Level up to upgrade this more." at the hero's
  level. Simple Mode first open: weakest equipped item selected, Upgrade glowing → `TutorialAck "firstOpen:forge"`.
  Sends `Intent Upgrade / Sell`. Listens `ItemUpgraded`, `Gold`.

### 6.16 MapController [v2] — `src/client/Controllers/MapController.luau` · client-social

```lua
MapController.open() ; close() ; isOpen(): boolean
```
- Hub (05 §5.3): `Request GetMapData` → island pins (Glimmerwood lit; Coralcrest Shores 🔒; `?` pins), tap → its 3
  zones with ⚡ recommended + green ✓ / orange ! / 🔒, the selected zone's name and boss icon, **PLAY**
  (`Request StartZone`) and **PLAY WITH FRIENDS** from L7 (`playWithFriends`: opens `PartyController.open()` with the
  zone chosen). In a party only the leader can Play (others see "Waiting for the leader"). First open:
  `Lumi.Hub.firstMap`, the lit zone glows → `TutorialAck "firstOpen:map"`.
- Run: the same screen shows the room map (`GetMapData` run shape).

### 6.17 PartyController [v2] — `src/client/Controllers/PartyController.luau` · client-social

```lua
PartyController.open() ; close() ; isOpen(): boolean
```
- Party panel / Board tab (05 §5.4): your party (≤ 4 portraits, leader flag, Ready ticks), **Invite friends**
  (`SocialService:PromptGameInvite`), invite players on this server (`Request PartyInvite`), **Open parties on this
  server** (`GetPartyBoard` / `PartyBoard`, ≤ 6 rows: host, zone, ⚡, Join → `PartyAccept`), Ready toggle
  (`Intent PartyReady`), **Leave**, Kick (leader). Incoming `PartyInvite` → a small accept card. `Countdown` → big
  number. First open → `TutorialAck "firstOpen:board"`.

### 6.18 DailyController [v2] — `src/client/Controllers/DailyController.luau` · client-social

```lua
DailyController.open() ; close() ; isOpen(): boolean
```
- Board's Daily Goals tab (from L10): goals grouped as "3 new" (never a timer), progress bars, **Claim** on finished
  ones (`Intent ClaimDaily index`), the bonus chest when `ClientState.dailyBonusReady() > 0` (`ClaimDaily 0`).
  `DailyProgress` completion → HUD toast. First open → `TutorialAck "firstOpen:daily"`.

### 6.19 HubController [v2] — `src/client/Controllers/HubController.luau` · client-social

```lua
HubController.openStation(stationId: string)   -- routes to the station's UI
HubController.getStationMarker(stationId: string): GuiObject?
```
- In the hub: floating station markers (icon + name; locked = dim + 🔒 "Lv N" from the ladder; Shop = "Coming soon!"
  placeholder), glow + golden trail + one sky beam (`VFXController.stationBeam`) for the newest unlocked station
  (05 §3.1), Lumi speech (`LumiLine` → `HUDController.showLumi`). Station `ProximityPrompt` (client
  `ProximityPromptService.PromptTriggered`, `StationId`) → Map → `MapController`, Hero → `HeroPickerController`,
  Stash → `BagController.openStash`, Board → `PartyController` (+ Daily tab from L10), Forge → `ForgeController`,
  Shop → toast "Coming soon!". Locked → toast `UI.Toasts.slotLocked` style "Unlocks at level N!".

### 6.20 MinimapController [v2] — `src/client/Controllers/MinimapController.luau` · client-social

```lua
MinimapController.addMarker(id: string, x: number, z: number, kind: string, seconds: number?)
MinimapController.removeMarker(id: string)
```
- North-up square (`UI.Minimap`) in runs: current/next room outlines from `ZoneStart` + `GoldenTrail`, your dot
  (cyan), allies (party colors), enemies as small dots (`EntityRenderer.getAll`), Legendary stars, Quick Chat pings,
  the bad-luck meter (`ClientState.badLuck()`, orange segments) under it. Hidden in the hub and prologue.

### 6.21 QuickChatController [v2] — `src/client/Controllers/QuickChatController.luau` · client-social

```lua
QuickChatController.open() ; close()
```
- Speech-bubble button (runs and hub, when in a party) → wheel of 6 lines with icons (`Social.QuickChat.Lines`) →
  `Intent QuickChat index`; long-press on the minimap → `Intent QuickPing {x, z}`. `QuickChat` events → bubble over
  the speaker's head for `BubbleSeconds`, pings → `MinimapController.addMarker` + a cyan ground marker for
  `PingSeconds`. Client-side cooldown mirrors the server's.

### 6.22 `src/client/UI/` · client-ui

Shared UI helpers (theme from `Config/Palette` + `Config/UI`: FredokaOne/BuilderSans, `UICorner` 0.25, 2 px Ink
`UIStroke`, 4 px darker base, press drop 3 px). **[v2]** client-social controllers may `require` `UI/*` modules
(read-only); only client-ui edits them. Add generic pieces there (card, list row, tab bar, confirm dialog, countdown)
rather than copying them into controllers.

---

## 7. Key flows (who calls whom)

1. **Join (new player, Prologue place or Dev):** DataService loads (migrates v1 → v2) → `Profile` → ZoneService spawns
   at `start` → statue card (Brann or Mox) → `Intent PickHero` → prologue as v1 (first weapon by hero).
2. **Prologue end:** portal → `tutorial.prologueDone`, `world.unlockedZones.gw1 = true` → `TravelService.toHub` →
   Hub place (or in-place in Studio/Dev) → `HubService.arrive` → Lumi "Tap the Map to adventure!".
3. **Returning player in the Prologue place:** profile has `prologueDone` → `TravelService.toHub` at once.
4. **Solo zone:** Map PLAY → `Request StartZone "gw1"` → PartyService (solo) → `TravelService.toRun({p}, "gw1")` →
   reserved Run server (or Dev slot) → `ZoneService.startRun` → rooms → arena → mini-boss dies → loot fountain,
   `ZoneEnd`, `Unlock "zone:gw2"`, portals → Hub portal → `TravelService.toHub`.
5. **Party zone:** leader Map → StartZone → countdown/Ready → `TravelService.toRun(members, zone, partyId)` →
   handoff in MemoryStore → all members teleport together → Run server reads `GetJoinData().TeleportData.runId` →
   handoff → `PartyService.adoptFromHandoff` + `ZoneService.startRun(players, handoff)` with party scaling → … →
   Hub portal: **one** `TeleportAsync` for the whole party → same hub server.
6. **Kill (party):** CombatService hit → `EntityService.applyDamage` → `onDied` → LootService (per player in the
   room, own level), ProgressionService (party/catch-up XP), CombatService (orbs, Prismcatch reset), ZoneService
   (waves), DailyService (swarmer/elite/boss counters).
7. **Spark:** level 8 → room clear → `ProgressionService.offerSparks` → `SparkOffer` → SparkController cards →
   `Intent ChooseSpark` → `SparksChanged` → CombatService.refreshLoadout, HUD badge.
8. **Forge:** Forge station → ForgeController → `Intent Upgrade` → InventoryService (station + unlock + cost) →
   `ItemUpgraded`, `Gold` → DailyService `forgeUpgrade`.
9. **Second hero:** Hero station → `Intent SwitchHero "mox"` → `DataService.createHero(…, 6)` → `HeroSwitched` →
   HeroRigService.applyHero, CombatService.refreshLoadout, client rebuilds buttons.
10. **Revive:** ally at 0 Health in a party run → `ReviveRing` → a friend stands in it 2 s → `Revived`; whole party
    down → `onPartyWiped` → room-entrance respawn, boss back to its current phase start.
11. **Teleport failure:** `TeleportInitFailed` → 2 retries (2 s, 4 s) → `TravelFailed` "Try again"; profile stays
    loaded.

---

## 8. Places, Studio and the Dev place [v2]

- **Prologue place** (`prologue.project.json`, Max Players 1): WorldBuilder + ZoneService prologue script. Doors,
  portal, lighting and slow motion stay shared world state (one player).
- **Hub place** (`hub.project.json`, 24): HubBuilder + HubService; Party Board is per hub server; combat is off.
- **Run place** (`run.project.json`, reserved servers, 4): GlimmerwoodBuilder + ZoneService runs in slot 1; one run
  per server; "Next Zone" restarts the run in place.
- **Dev place** (`default.project.json`): **everything in one place** — the prologue at X ≈ 0, Lumen Square at X =
  400, run slots from X = 1200. Travel is always an in-place move. Up to `Places.Dev.RunSlots` runs at once. Lighting
  and music are per player (client side) so a hub player and a run player do not fight over `Lighting`.
- Place ids live in `Config/Places.PlaceIds`; while one is 0, travel to it falls back to the in-place move, so an
  unpublished build still plays.
- DataStores without Studio API access fall back to memory (decided once at boot). MemoryStore in Studio: TravelService
  never writes it (in-place moves pass the handoff directly).

---

## 9. Testing and CI

- `luau tests/run.luau` (CI: the official Luau CLI; locally `luaurun tests/run.luau`) runs `tests/specs/*` against
  `src/shared/Logic` and `src/shared/Config` with string requires. Logic and Config keep **zero requires**.
- Specs: v1 (`Shapes2D, AutoAim, Damage, Power, Rng, LootRoll, SnapshotCodec, CombatEventCodec, TokenBucket, Xp,
  ConfigIntegrity`) + **[v2]** `Sparks, Legendary, PartyScaling, Forge, BadLuck, SummonBudget, RoomPlan, DailyGoals,
  SaveMigration, ArgCheck, Unlocks, AlphaConfig, Budget`.
- **[v2] Budget test** (`tests/specs/Budget.luau`, 06 §22): every playable hero × every Legendary (single and stacked)
  × every Spark combination of the 4 skills → `Sparks.applyPick` → `Legendary.resolveSkill` → `CastPlan.plan`. Fails
  above `Budgets.MaxProjectilesPerCast` (5), above `MaxSummonsPerPlayer` per cast or per hero (Gizmo included),
  summon attacks above `SummonAttacksPerSecond`, or a cooldown reset that can fire twice inside
  `CooldownResetLockout` (10 s). A self-check proves a bad Legendary is caught.
- `AlphaConfig` pins: Mox/Sparks/ladder levels, word-only Spark cards, Legendary rules, 7 archetypes on rigs,
  telegraphs ≥ 0.5 s / bosses ≥ 1 s, no boss hit > 60% of the lowest hero Health, phases add one attack each,
  Glimmerwood layouts (≤ 70 studs, props never block trails/spots/doors), hub station walk ≤ 15 s, Daily/Party
  numbers, Lumi word counts, music ids.
- CI (`.github/workflows/ci.yml`): `stylua --check src tests`, `selene src tests`, **`rojo build` of all four
  projects**, strict type check (`rojo sourcemap default.project.json` + `luau-lsp analyze`), the Luau tests, the
  no-`Debug*`-remote check.

---

## 10. File ownership [v2]

| Owner | Files |
|---|---|
| foundation (tech lead) | `aftman.toml`, `selene.toml`, `stylua.toml`, `.luaurc`, `.gitignore`, `.github/workflows/ci.yml`, `src/shared/**`, `tests/**`, `docs/tech/ARCHITECTURE.md` |
| world-hub | `src/server/Services/HubService.luau`, `TravelService.luau`, `HubBuilder.luau`, `default.project.json`, `prologue.project.json`, `hub.project.json`, `run.project.json`, `src/server/Main.server.luau` |
| world-zone | `src/server/Services/ZoneService.luau`, `WorldBuilder.luau`, `HeroRigService.luau`, `GlimmerwoodBuilder.luau` |
| server-combat | `src/server/Services/CombatService.luau`, `EntityService.luau`, `AIService.luau`, `AntiCheatService.luau` |
| server-data | `src/server/Services/DataService.luau`, `InventoryService.luau`, `LootService.luau`, `ProgressionService.luau`, `AnalyticsService.luau` |
| server-social | `src/server/Services/PartyService.luau`, `DailyService.luau`, `ChatService.luau` |
| client-core | `src/client/Controllers/InputController.luau`, `CameraController.luau`, `EntityRenderer.luau`, `VFXController.luau`, `AudioController.luau`, `HeroAnimator.luau`, `DoorController.luau`, `src/client/Main.client.luau` |
| client-ui | `src/client/Controllers/HUDController.luau`, `BagController.luau`, `TutorialController.luau`, `LootLabelController.luau`, `SettingsController.luau`, `SparkController.luau`, `HeroPickerController.luau`, `ForgeController.luau`, `src/client/UI/**` |
| client-social | `src/client/Controllers/MapController.luau`, `PartyController.luau`, `DailyController.luau`, `HubController.luau`, `MinimapController.luau`, `QuickChatController.luau` |

Builders do not edit `src/shared/**` or `tests/**`. If a shared enum, type or Config number is missing, use a local
constant in your own file and report the gap; the tech lead folds it into the shared files afterwards. A peer API you
need that is not listed here: call it defensively (`if Peer.fn then … end`) and report it.
