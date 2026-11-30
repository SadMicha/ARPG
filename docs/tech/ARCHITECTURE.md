# Shardfall – Architecture (MVP contract)

> Status: v1 for the **MVP milestone** (`docs/concept/ROADMAP.md` §1): Brann, the Sunfall Cove prologue
> (2 rooms + arena), Old Crackshell, loot + Bag, onboarding, saves, hub stub.
> This file is **the contract** between the engineers who build in parallel. If you need something that is
> not here, do not invent a cross-file API silently: add it to your own module and list it as a contract gap.
> Design source of truth: `docs/concept/GDD.md` and `06-art-audio-tech.md` Part C.

---

## 0. Rules everyone follows

- `--!strict` at the top of every `.luau` file. No `_G`, no loose Scripts, no `wait()` (use `task.*`).
- One bootstrap per side: `src/server/Main.server.luau` and `src/client/Main.client.luau`. Everything else is a
  ModuleScript that returns a table with `Init(registry)` and `Start()`.
- All tunable numbers live in `src/shared/Config/*`. Never hard-code a number that is in Config; if a number you
  need is missing, add it to **your own module** as a named local constant at the top and report it as a gap.
- Pure logic lives in `src/shared/Logic/*` (no Roblox APIs, **zero requires**). Config files are also
  Roblox-free with zero requires, so `tests/` can load both in a plain Luau VM.
- Server-authoritative: clients send intents only; the server validates type, range, NaN/inf, rate, distance,
  room bounds and ownership (§3.2). Never trust client timestamps; lag compensation uses `Player:GetNetworkPing()`.
- Enemies are server data records (`Types.EnemyRecord`), never Humanoids. Clients draw them from pools.
- Every per-player or per-controller resource goes into a `Trove` (`Shared.Util.Trove`) and is cleaned on
  `PlayerRemoving` / controller teardown. Pool instances with `Shared.Util.Pool`. No per-frame allocations in
  hot loops (reuse tables, `decodeInto` APIs).
- Placeholder art only: Parts/WedgeParts (no MeshPart assets), colors from `Config/Palette` via
  `Util/Color.fromHex`. Sound/image ids come from `Shared.Assets.AssetIds`; id `0` means "not uploaded":
  `AssetIds.content(id)` returns `nil` and the caller skips it silently.
- **Studio:** `TeleportService` does not work there. Anything that teleports must, when `RunService:IsStudio()`
  is true (and in this one-place MVP always), move the player inside the place instead (§6.4).
- Comment the *why*, not the *what*. Keep functions short. Do not edit files you do not own (§10).

---

## 1. Layout, bootstraps and the registry

### 1.1 Rojo layout (`default.project.json`)

| Folder | Becomes | Notes |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Config, Logic, Net, Util, Assets, Types |
| `src/server` | `ServerScriptService.Server` | `Main.server.luau` + `Services/*.luau` |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | `Main.client.luau` + `Controllers/*.luau` + `UI/*` |

Workspace has `StreamingEnabled = true` (MinRadius 64, TargetRadius 160, Opportunistic) and
`Lighting.Technology = Future`, both set in the project file. Everything else is built at runtime.

Requiring shared code (any side):

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared.Net.Protocol)
local Zones = require(Shared.Config.Zones)
```

### 1.2 Module shape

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

- **Init(registry):** build own state, create own instances (WorldBuilder builds the map here). Do **not** call
  other modules: they may not be initialised yet.
- **Start():** called after every `Init` finished. Connect events, register gate handlers, start loops. `Start`
  must not yield for long; spawn loops with `task.spawn` / `RunService` connections.
- **Registry:** `registry.Services.<Name>` on the server, `registry.Controllers.<Name>` on the client
  (`Types.Registry`). Names are the file names. Peers are typed `any`; call only the functions listed here.
- **Callbacks:** cross-module events use `onX(fn) -> () -> ()` (returns a disconnect function), not
  BindableEvents. Callbacks run synchronously; a callback must not yield (spawn if it needs to).

### 1.3 Server bootstrap (`src/server/Main.server.luau`, owner: server-world)

1. `Remotes.create()` (before anything, so clients can `WaitForChild`).
2. Require services in this order and put each in `registry.Services[name]`:
   `AntiCheatService, DataService, AnalyticsService, ProgressionService, InventoryService, LootService,
   EntityService, AIService, CombatService, WorldBuilder, HeroRigService, ZoneService`.
3. Call `Init(registry)` on each in order, then `Start()` on each in order. Wrap each call in `xpcall` with a
   traceback and `warn("[Boot] <Name>.Init failed: ...")`, then keep booting the rest (a broken service must not
   take down the whole server in Studio).

### 1.4 Client bootstrap (`src/client/Main.client.luau`, owner: client-core)

1. `Remotes.wait()`, then `ClientState.get()` so the profile mirror subscribes to StateEvents before any
   controller (its handlers run first in every batch, so controllers always read updated flags).
2. Require controllers in this order into `registry.Controllers[name]`:
   `InputController, CameraController, EntityRenderer, VFXController, AudioController, LootLabelController,
   HUDController, BagController, TutorialController, SettingsController, HeroAnimator, DoorController`.
3. `Init` all, then `Start` all, same error handling as the server. `ClientState` (shared) is not a controller.

---

## 2. Shared foundation (already written; read-only for builders)

| Path | What it gives you |
|---|---|
| `Shared/Types.luau` | `Item`, `HeroSave`, `Profile`, `ClientProfile`, `TutorialSave`, `Settings`, `EnemyRecord`, `SpawnOpts`, `PlayerCombatState`, `SkillDef`, `HeroDef`, `GroundLoot`, `RequestResult`, `Registry` |
| `Shared/Net/Protocol.luau` | Wire enums: `Slot`, `SlotKey`, `GearSlots`, `Rarity`, `Stat`, `IntentAction` + `IntentArg`, `TutorialAck`, `SettingKeys`, `RequestKind`, `StateEvent` (payloads documented inline), `CombatEventKind`, `CombatFlag`, `EntityState`, `EntityFlag`, `Status`, `TelegraphShape`, `TutorialBeat`, `Funnel` + `FunnelName`, `Tag`, `Attr`, `InteractId` |
| `Shared/Net/Remotes.luau` | `Remotes.create()` (server), `Remotes.wait(timeout?)` (client), `Remotes.get()`; returns `RemoteSet` |
| `Shared/Net/StateEvents.luau` | Server: `send(player, kind, payload)`, `broadcast(kind, payload)` (batched per frame). Client: `on(kind, fn) -> disconnect` |
| `Shared/Net/ClientState.luau` | Client mirror of the profile: `get()`, `waitForProfile(t?)`, `hero()`, `findItem(id)`, `stats` (`level, xp, xpToNext, power, maxHealth, hp, moveSpeed`), `isUnlocked(id)`, `room()` / `inHub()` (from StateEvent `Room`; the one combat on/off signal), `setSetting(key, value)` (local apply + `Intent SetSetting`), `onChanged(fn(what))` with `what` in `profile, stats, health, gold, bag, gear, level, tutorial, settings, room`. Tutorial flags it mirrors after login: `equipTaught` (on `Equipped`), `heroPicked` (on `TutorialBeatDone` PickHero), `prologueDone` (on `Teleport` to `"hub"`) |
| `Shared/Config/*.luau` | `Heroes, Skills, Combat, Enemies, Items, Loot, Progression (XP + UnlockLadder), Budgets, Palette, Zones, Lighting, Camera, UI, Audio, VFX, Save, AntiCheat, Places`. Tuning that used to be service-local now lives here: `Zones.Prologue.Flow` (ZoneService timings/radii), `Enemies.AI`, `Enemies.Sim`, `Combat.AutoAim.defaultReach/aimEpsilon` (shared by client and server), `Combat.Orb.ringRadius/tickSeconds`, `Combat.Respawn.invulnerableSeconds`, `Save.GetProfileWaitSeconds/WriteRetries/ShutdownBudgetSeconds/SchedulerTickSeconds/StoreWaitSeconds/MaxItemId`, `Loot.PopSeconds/WalkOverHz/MaxGroundPerPlayer`, `VFX.BatterySaver.sampleSeconds/fpsLow`, `VFX.DoorSlideSeconds`, `UI.Toasts` (all toast copy), `UI.Settings`, `Places.HubPlaceId/PrologueMaxPlayers`, `AntiCheat.MaxRootHeight` |
| `Shared/Logic/*.luau` | Pure functions (§2.1) |
| `Shared/Util/Trove.luau` | `Trove.new()`, `:Add(x)`, `:Connect(signal, fn)`, `:Extend()`, `:Remove(x)`, `:Clean()` |
| `Shared/Util/Pool.luau` | `Pool.new(create, reset, maxParked, destroy?)`, `:Get()`, `:Release(obj)`, `:Prewarm(n)`, `:Destroy()`. `destroy` runs when parking is full and from `:Destroy()`; required for table objects that hold Instances (default destroys Instances only) |
| `Shared/Util/Color.luau` | `Color.fromHex("#RRGGBB"): Color3` (cached), `Color.lerpHex(a, b, t)`, `Color.darken(c, amount)` |
| `Shared/Assets/AssetIds.luau` | `Sounds`, `Music`, `Ambience`, `Animations`, `Images` (all `0` now), `AssetIds.content(id): string?` |

### 2.1 Logic modules (pure, tested in `tests/specs`)

```lua
-- Shapes2D (yaw convention: CFrame.Angles(0, yaw, 0) faces (dirX, dirZ) = (-sin yaw, -cos yaw))
Shapes2D.isFiniteNumber(n: any): boolean
Shapes2D.distSq(ax, az, bx, bz): number
Shapes2D.normalize(x, z): (number, number, number)            -- unit x, unit z, length (0,0,0 for zero)
Shapes2D.yawFromDir(dirX, dirZ): number
Shapes2D.dirFromYaw(yaw): (number, number)
Shapes2D.clampToRange(ox, oz, tx, tz, maxRange): (number, number)
Shapes2D.circleHits(cx, cz, radius, ex, ez, er): boolean       -- ground circle, aura
Shapes2D.arcHits(ox, oz, dirX, dirZ, range, halfAngleRad, ex, ez, er): boolean
Shapes2D.closestOnSegment(ax, az, bx, bz, px, pz): (number, number)
Shapes2D.lineHits(ax, az, bx, bz, halfWidth, ex, ez, er): boolean  -- dash line, projectile sweep
Shapes2D.pointInBox(x, z, cx, cz, halfX, halfZ): boolean

-- AutoAim (01 §4): boss in cone > sticky in range > closest in cone (ties: lower hp) > closest within fallback > 0
AutoAim.pick(ox, oz, faceX, faceZ, range, halfConeRad, fallbackRadius,
             candidates: {AutoAim.Candidate}, count: number, stickyId: number): number
-- Candidate = { id, x, z, r, hp, isBoss }

-- Damage
Damage.levelSkillMult(level, perLevel): number
Damage.maxHealth(startHealth, level, perLevel, itemHealth): number
Damage.critChance(critPct, capPct): number                     -- 0..1
Damage.cooldownMult(cooldownPct, capPct): number
Damage.attackIntervalMult(cooldownPct, capPct): number
Damage.moveSpeedMult(moveSpeedPct, capPct): number
Damage.rollHit(heroBaseDamage, itemDamage, coef, levelMult, critFraction, roll01, critMult): (number, boolean)
Damage.incoming(amount, nearbyEnemies, braceMinEnemies, braceMult, extraMult): number
Damage.enemyHealth(baseHp, level, perLevel, eliteMult, partyMult): number
Damage.enemyDamage(baseDamage, level, perLevel): number
Damage.partyHealthMult(partySize, perExtra): number
Damage.rewindSeconds(interpDelay, rttSeconds, maxRewind): number
Damage.formatShort(n): string                                   -- "1.2K", "3.4M" (also for Gold)

-- Power
Power.itemPower(item, weights, legendaryBonus): number
Power.heroPower(level, perLevel, gear, weights, legendaryBonus): number
Power.sumStats(gear, statCount, out: {number}): {number}        -- totals per Protocol.Stat index
Power.compare(newPower, wornPower): (delta, sign)                 -- sign 1 ▲ / -1 ▼ / 0 =
Power.bagLess(a, b, slotOrder: (item) -> number, powerOf: (item) -> number): boolean

-- Rng (seeded LCG, explicit state; never math.random)
Rng.new(seed): Rng ;  rng:next() [0,1) ; rng:int(lo, hi) ; rng:range(lo, hi) ; rng:chance(p)
rng:weighted(weights, from?, to?): index ; rng:state(): number

-- LootRoll (pass an Rng and Config tables)
LootRoll.rollRarity(rng, weights, minRarity): number
LootRoll.statValue(base, itemLevel, perLevel, roll): number
LootRoll.rollSlot(rng, slots, unlocked: {[string]: boolean}): string?
LootRoll.pickBase(rng, Items, slot, weaponType?): number        -- 0 = none
LootRoll.rollItem(rng, Items, baseIndex, rarity, itemLevel): { b, r, il, s }   -- caller assigns id
LootRoll.rollSource(rng, source, weights, out: {number}): number -- count; rarities in out
LootRoll.bossLegendary(rng, chance, meter, pityAt): (boolean, newMeter)
LootRoll.goldAmount(rng, pile, level, jitter): number
LootRoll.sellPrice(rarity, itemLevel, prices): number
LootRoll.placement(rarity, isUpgrade, autoSellOn, bagFull, stashFull): "bag" | "stash" | "sell"

-- SnapshotCodec (13 B header + 12 B/entity; chunks <= maxBytes)
SnapshotCodec.encode(entities, count, seq, serverTime, maxBytes): {buffer}
SnapshotCodec.decodeHeader(buf, outHeader): boolean
SnapshotCodec.decodeInto(buf, outHeader, outEntities): number   -- reuses tables
SnapshotCodec.maxPerChunk(maxBytes): number ; SnapshotCodec.MAX_COORD (±4095 studs)

-- CombatEventCodec (1 B header + 8 B/event; priority dropping)
CombatEventCodec.encode(events, count, maxBytes): (buffer?, kept, dropped)
CombatEventCodec.decodeInto(buf, out): number
CombatEventCodec.hasFlag(flags, bit): boolean ; CombatEventCodec.capacity(maxBytes): number

-- TokenBucket (caller passes os.clock())
TokenBucket.new(capacity, ratePerSecond, now): Bucket ; TokenBucket.take(b, now, cost?): boolean ; TokenBucket.peek(b, now)

-- Xp
Xp.toNext(level, curve): number ; Xp.totalToReach(level, curve) ; Xp.neededToReach(level, xp, target, curve)
Xp.add(level, xp, amount, ceiling, curve): (newLevel, newXp, levelsGained)  -- stops one point below full at ceiling
```

---

## 3. Networking

### 3.1 Remotes (`Shared/Net/Remotes.luau`, names from 06 §16.2)

| Remote | Class | Dir | Args | Rate (Config/Budgets.RemoteRates) | Server listener |
|---|---|---|---|---|---|
| `UseSkill` | RemoteEvent | C→S | `(slot: number, aim: Vector2)` aim = world XZ point | 10/s | AntiCheatService → CombatService |
| `Dodge` | RemoteEvent | C→S | `(dir: Vector2)` XZ direction | 3/s | AntiCheatService → CombatService |
| `Intent` | RemoteEvent | C→S | `(action: number, arg: any)` | 15/s | AntiCheatService → registered handler |
| `Request` | RemoteFunction | C→S | `(kind: number, arg: any) -> RequestResult` | 2/s | AntiCheatService → registered handler |
| `Snapshots` | UnreliableRemoteEvent | S→C | `(chunk: buffer)` | 10 Hz | EntityService sends |
| `CombatEvents` | UnreliableRemoteEvent | S→C | `(packet: buffer)` per player | 20 Hz | CombatService sends |
| `Projectiles` | RemoteEvent | S→C | reserved (Brann has no projectiles) | – | – |
| `StateEvents` | RemoteEvent | S→C | `({ StateEvent })` batched | per frame | via `Shared/Net/StateEvents` only |

There is **no revive remote and no debug remote**. CI fails if a `Debug*` remote appears in `src/`.

### 3.2 The validation gate (AntiCheatService)

AntiCheatService is the **only** module that connects `OnServerEvent` / `OnServerInvoke` for C→S remotes. It:
1. Drops the call silently if the player's token bucket for that remote is empty (+`Score.rateLimit`).
2. Type-checks every argument: `UseSkill` slot is an integer 1–4 and `aim` a `Vector2` with finite components;
   `Dodge` dir a finite `Vector2` (zero vector → hero facing); `Intent` action a known `Protocol.IntentAction` and
   `arg` matching `Protocol.IntentArg[action]` (`"id"` integer 1..2^32−1, `"string"` ≤ 32 chars, `"setting"`
   `{key, value}` with `key` in `Protocol.SettingKeys` and value of that type, `"spark"`); `Request` kind known.
   Bad args → drop + `Score.badArgs`.
3. Dispatches to the handler registered for it. Handlers receive **already validated plain values**
   (numbers, not Vector2). A missing handler → drop (Request returns `{ok=false, err="unavailable"}`).

Handlers still check *game* rules (cooldowns, ownership, distance, room bounds).

### 3.3 StateEvents

Reliable, batched per frame, payload = plain table with `k = Protocol.StateEvent.X`. The payload fields of each
kind are documented next to the enum in `Protocol.luau` and are binding. Send only through
`StateEvents.send/broadcast`. Owners of each kind:

| Kind | Sent by | Main listeners |
|---|---|---|
| `Profile` | DataService | ClientState |
| `HeroStats`, `LevelUp`, `Unlock` | ProgressionService (`Unlock` reserved: not sent in the MVP) | ClientState, HUD, Input, Tutorial, Audio |
| `Gold`, `BagAdded`, `BagRemoved`, `Equipped`, `ItemLocked`, `Toast` | InventoryService (`Toast` also ZoneService) | ClientState, HUD, Bag, Audio |
| `LootDropped`, `LootPicked`, `LootExpired` | LootService | LootLabelController, Audio |
| `OrbDropped`, `OrbTaken`, `OrbExpired`, `Health`, `Status`, `Died`, `Respawned`, `SkillRejected`, `Dodged` | CombatService | HUD, VFX, Audio, Input, ClientState (`Status` has no HUD icon yet) |
| `EntityDied`, `EliteSpawned` | EntityService | EntityRenderer, VFX, Tutorial |
| `Telegraph`, `TelegraphEnd`, `BossStart`, `BossPhase`, `BossEnd` | AIService | VFX, Camera, HUD, Audio |
| `TimeScale` | EntityService (`setTimeScale`) | EntityRenderer, VFX |
| `Room`, `Wave`, `Portal`, `Teleport`, `TutorialBeat`, `TutorialBeatDone` | ZoneService | Tutorial, HUD, Audio, ClientState. `Room` drives combat on/off on the client (`roomId == "hub"` = off) via `ClientState.inHub()`; `Wave` and `Portal` are informational |
| `Funnel` | AnalyticsService (Studio only) | – |

### 3.4 Snapshots and time

- EntityService sends one `SnapshotCodec.encode(...)` set per 0.1 s to every player (`FireAllClients` per chunk),
  `serverTime = workspace:GetServerTimeNow()`. Clients render at `GetServerTimeNow() - Combat.Lag.interpDelay`
  and interpolate between the two snapshots around that time. A missing entity in a complete snapshot (all chunks of
  a `seq`) means "gone": release its model. `hp == 0` or `state == Dead` = play death if `EntityDied` was missed.
- Positions are studs on the XZ plane; the world fits inside ±4095 studs (`SnapshotCodec.MAX_COORD`).
- The server **sim clock** for AI and cooldown-free enemy timing is `EntityService.simTime()` (scaled by the
  prologue `timeScale`). Hero cooldowns use real `os.clock()`.

### 3.5 CombatEvents

CombatService collects `CombatEventCodec.Event` records per player during a 0.05 s window and sends one packet
each (≤ 800 B, priority dropping built in). `id` = enemy entity id; `id = 0` = the recipient's own hero.
Flags are relative to the recipient (`Mine` = the recipient caused it, `Ally` = another player did).

---

## 4. World conventions (WorldBuilder builds, everyone reads)

- Coordinates come from `Config/Zones`: boxes `{cx, cz, sizeX, sizeZ}`, points `{x, z}`, floor top at **Y = 0**.
  Prologue rooms run along −Z (`start` → `room1` → `room2` → `arena`); the hub stub is at X = 400.
- `Workspace.World` (Folder) holds everything WorldBuilder builds: one `Model` per room named by room id
  (`ModelStreamingMode = Atomic`), plus `Hub`. Doors and the portal are `Persistent`.
- `Workspace.ClientFx` is created by each client for client-only visuals (enemy models, VFX, labels). Server code
  never touches it.
- CollectionService tags (`Protocol.Tag`) and attributes (`Protocol.Attr`):
  - `RoomBounds`: invisible, `CanCollide/CanQuery/CanTouch = false` Part per room, size from `bounds`, very tall
    (Y size 200), attribute `RoomId`. The hub has one with `RoomId = "hub"`.
  - `SpawnPoint`: attribute `RoomId` + `SpawnId` (`"entrance"`, `"boss"`, `"hub"`).
  - `Interactable`: attribute `InteractId` (`statue_brann`, `statue_vela`, `statue_mox`, `portal`, `mapStand`,
    `fountain_room2`). Statues and the map stand carry a `ProximityPrompt` (`RequiresLineOfSight = false`,
    `HoldDuration = 0`). Statues also carry attribute `HeroId`.
  - `Door`: attribute `DoorId` (`doorStart`, `door1`, `doorBoss`).
  - `Occluder`: walls/props the camera fades.
- Collision groups (created by HeroRigService in Init): `Heroes` (does not collide with `Heroes`). Client enemy
  models are `CanCollide = false`, `CanQuery = false`, `CanTouch = false` and anchored.
- `ReplicatedStorage.HeroModels.<HeroId>` (built by HeroRigService) is the template the Bag viewport clones.

---

## 5. Server services

Format per service: **path · owner** · purpose · public API · remotes/StateEvents · Config read · calls.

### 5.1 DataService — `src/server/Services/DataService.luau` · server-data

Session-locked saves with ProfileStore rules (06 §19.1, `Config/Save`): `UpdateAsync` lock with a lease
(`LockLeaseSeconds`) renewed every `LockHeartbeatSeconds`; retries with `RetryBackoff`; "save soon" queue that
writes at most once per `MinWriteInterval` and within `SaveSoonDelay`; autosave every `AutosaveSeconds`;
release on `PlayerRemoving` and in `BindToClose`; migrations by `schemaVersion`.
- Store vs memory is decided **once at boot**: only when `RunService:IsStudio()` and `Save.StudioMemoryFallback`,
  and only when `GetDataStore` fails or a probe `GetAsync` fails with a Studio API-access error ("Studio access to
  API", "publish this place", "403 (Forbidden)"). The mode never changes while sessions exist. A **live server never
  uses memory**: it retries `GetDataStore` with `RetryBackoff`; a load waits up to `Save.StoreWaitSeconds` for it,
  then kicks with `KICK_LOAD_FAILED` instead of handing out a fresh profile.
- `migrate` + `reconcile` run in a `pcall`. On failure the lock is cleared with an `UpdateAsync` that keeps
  `record.data` unchanged, and the player is kicked. `reconcile` resets fields whose type is wrong (against the new
  profile defaults, nested sections included), replaces non-table hero saves with `newHeroSave`, drops invalid items
  from bag/stash/gear (bad base/rarity/shape) and re-ids duplicate item ids.
- A release write (player left, server running) retries with backoff until it succeeds, the lock is found stolen,
  or `Save.LockLeaseSeconds` passed; only `BindToClose` is bounded (`Save.ShutdownBudgetSeconds`).
- If a profile cannot be loaded after retries: kick with "We couldn't load your save. Please rejoin!".

```lua
DataService.getProfile(player: Player): Types.Profile?
DataService.waitForProfile(player: Player, timeout: number?): Types.Profile?   -- yields
DataService.getActiveHero(player: Player): Types.HeroSave?
DataService.onProfileLoaded(fn: (Player, Types.Profile) -> ()): () -> ()  -- also fires at once for already-loaded players
DataService.onProfileReleasing(fn: (Player, Types.Profile) -> ()): () -> ()  -- last chance to write state
DataService.markDirty(player: Player, reason: string)          -- "save soon"; never forces a write
DataService.forceSave(player: Player, reason: string): boolean  -- yields; only teleport/shutdown/purchase
DataService.release(player: Player): boolean                    -- yields; save + unlock (before a real teleport)
DataService.nextItemId(player: Player): number                  -- returns profile.nextItemId then increments (u32)
DataService.toClientProfile(profile: Types.Profile): Types.ClientProfile   -- deep copy minus `flags`
DataService.isNewPlayer(player: Player): boolean                -- not tutorial.prologueDone
```
- New profile: `schemaVersion = Save.SchemaVersion`, `activeHero = Heroes.Starting`, Brann at L1/0 XP with
  `Heroes.brann.starterGear` (item ids assigned from `nextItemId`, starting at 1), `gold = 0`, empty bag/stash,
  `world = {unlockedZones = {}, bossesBeaten = {}, storyStep = 0, badLuckMeter = 0}`, tutorial all false with
  `lastRoom = "start"`, settings `{shake="full", numbers="mine", autoSell=true, slowMotion=true, music=0.5,
  sfx=0.8, ui=0.6, uiScale=1}`, `flags = {cheatScore = 0}`.
- Remotes: registers `Request GetProfile` → `{ok=true, data=toClientProfile(profile)}` (waits up to 10 s for the
  load, `Save.GetProfileWaitSeconds`) and `Intent SetSetting` → checks choices, clamps volumes to 0..1 and
  `uiScale` to `UI.Settings.uiScaleRange`, writes `profile.settings[key]`, `markDirty`.
- StateEvents: sends `Profile` once after load.
- Config: `Save`, `Heroes`, `Items`.

### 5.2 InventoryService — `src/server/Services/InventoryService.luau` · server-data

Bag (30, account-wide), equip, sell, lock, Gold, stat totals and Power (03 §5–§7).

```lua
InventoryService.addItem(player: Player, item: Types.Item, x: number?, z: number?): string
    -- "bag" | "stash" | "sell" via LootRoll.placement (auto-sell setting, Bag/Stash full). Sold items add Gold.
InventoryService.equip(player: Player, itemId: number): (boolean, string?)
InventoryService.sell(player: Player, itemId: number): (boolean, number)          -- needs isUnlocked "sellJunk"
InventoryService.toggleLock(player: Player, itemId: number): boolean
InventoryService.addGold(player: Player, amount: number, reason: string, x: number?, z: number?)
InventoryService.getStatTotals(player: Player): { number }   -- per Protocol.Stat, equipped gear (cached, read-only)
InventoryService.getPower(player: Player): number             -- Hero Power (10 × level + gear)
InventoryService.isUpgrade(player: Player, item: Types.Item): (boolean, number)   -- vs worn item in its slot; delta
InventoryService.weakestSlot(player: Player): string          -- unlocked slot with the lowest worn Power (empty first)
InventoryService.onEquipped(fn: (Player, slot: string, item: Types.Item) -> ()): () -> ()
InventoryService.addToStash(player: Player, item: Types.Item, quiet: boolean?): string  -- extra: LootService "left behind"
InventoryService.onStatsChanged(fn: (Player) -> ()): () -> ()  -- gear changed: CombatService/Progression refresh
```
- Equip rules: item must be in the Bag, its slot unlocked (`ProgressionService.isUnlocked(player, "slot:"..slot)`),
  weapon type must match the active hero. The worn item goes back to the Bag (a swap never overflows). Sends
  `BagRemoved{reason="equip"}`, `Equipped`, then `BagAdded` for the old item. First equip → `tutorial.equipTaught
  = true`, `AnalyticsService.funnel(player, Protocol.Funnel.FirstEquip)`.
- `addItem` sends `BagAdded{item, isUpgrade, delta}`, or `Gold` (+ `Toast "Stash full! Sold for Gold."`), or
  `Toast "Bag full! Sent to Stash."`. Every change → `DataService.markDirty`.
- Intents: `Equip`, `Sell`, `Lock` (via `AntiCheatService.onIntent`). `Upgrade` and `ChooseSpark` are rejected
  (post-MVP).
- Config: `Items`, `Loot`, `Progression`. Logic: `Power`, `LootRoll` (placement, sellPrice).

### 5.3 LootService — `src/server/Services/LootService.luau` · server-data

Per-player instanced drops, scripted prologue loot, pickups, ground-loot lifetime (03 §5, 06 §20.7/§20.11).

```lua
LootService.dropFromSource(player: Player, sourceKey: string, level: number, x: number, z: number)
LootService.dropScripted(player: Player, key: string, x: number, z: number): boolean  -- false if already granted
LootService.dropItem(player: Player, rolled: { b: number, r: number, il: number, s: { { number } } },
                     x: number, z: number): number                      -- assigns id, tracks, sends LootDropped
LootService.pickup(player: Player, itemId: number): boolean
LootService.leaveRoom(player: Player, roomId: string)    -- Rare+ left behind → Stash, the rest vanish
LootService.onPickedUp(fn: (Player, Types.Item) -> ()): () -> ()
```
- Subscribes to `EntityService.onDied`: for every player in the dead enemy's room (solo: the one player) rolls
  `Config/Enemies[key].drop` (Elites use `Enemies.Elite.drop`) at `ZoneService.getZoneLevel(player)`, plus Gold via
  `InventoryService.addGold(..., x, z)`. In the prologue, `normal` uses `Loot.PrologueNormalItemChance`. If
  `record.scriptedDrop` is set, also `dropScripted`. Boss death also drops `Loot.Scripted.bossShower` (once, flag).
- Scripted keys (`Loot.Scripted`): `firstWeapon` uses the fixed base/stats; `eliteRare` rolls a Rare in a random
  unlocked slot; `bossRare` rolls a Rare for `InventoryService.weakestSlot`. Each sets
  `tutorial.scriptedLootGranted[key] = true` and `markDirty`.
- Rolls: one `Rng` per player seeded from `Random.new():NextInteger(1, 2^31 - 1)`; slots from unlocked
  `slot:*`; weapons of the active hero's `Items.WeaponTypeByHero`; `Loot.LegendariesEnabled = false` turns a
  rolled 4 into 3.
- Pickup: `Intent Pickup` (tap): item is this player's ground loot, ≤ `Items.PickupRange` (12) from the hero, and
  `AntiCheatService.inRoomBounds(player, x, z)`. Walk-over: a 5 Hz loop picks up loot within
  `Items.WalkOverPickupRadius`. A per-item pickup lock prevents double grants. Success → `InventoryService.addItem`,
  `LootPicked`. Expiry after `Items.GroundLootLifetime` → `LootExpired`.
- StateEvents: `LootDropped{itemId, item, x, z, isUpgrade, delta, fromX, fromZ}`, `LootPicked`, `LootExpired`.
- Config: `Loot`, `Items`, `Enemies`. Logic: `LootRoll`, `Rng`.

### 5.4 ProgressionService — `src/server/Services/ProgressionService.luau` · server-data

XP, levels 1–6 (max 25 supported), the unlock ladder, the HeroStats push.

```lua
ProgressionService.getLevel(player: Player): number
ProgressionService.addXp(player: Player, amount: number, reason: string)
ProgressionService.ensureLevel(player: Player, level: number, reason: string)   -- scripted prologue levels
ProgressionService.setLevelCeiling(player: Player, level: number)              -- default Progression.MaxLevel
ProgressionService.isUnlocked(player: Player, unlockId: string): boolean        -- UnlockLadder system/quiet ids
ProgressionService.pushStats(player: Player)                                    -- sends HeroStats
ProgressionService.onLevelUp(fn: (Player, level: number, unlocks: { string }) -> ()): () -> ()
```
- Kill XP: subscribes to `EntityService.onDied`; every living player within `Progression.PartyXpRadius` of the kill
  gets `Enemies[key].xp` (× `Elite.xpMult` for Elites). `Xp.add` with the current ceiling.
- Level-up: updates `HeroSave`, sends `LevelUp{level, unlocks}` (the ladder `system` + `quiet` ids of each new
  level), then `pushStats`; fires `onLevelUp`; `markDirty`.
- `pushStats` sends `HeroStats{level, xp, xpToNext, power = InventoryService.getPower, maxHealth, moveSpeed}`
  with `maxHealth`/`moveSpeed` from `CombatService.getPlayerState(player)`. Also called on
  `InventoryService.onStatsChanged` (after CombatService refreshed).
- Config: `Progression`, `Enemies`. Logic: `Xp`.

### 5.5 AnalyticsService — `src/server/Services/AnalyticsService.luau` · server-data

```lua
AnalyticsService.funnel(player: Player, step: number)   -- Protocol.Funnel; once per player (tutorial.funnel[tostring(step)])
AnalyticsService.event(player: Player, name: string, value: number?)
```
- Uses `game:GetService("AnalyticsService"):LogOnboardingFunnelStepEvent(player, step, Protocol.FunnelName[step])`
  in `pcall`; in Studio also `print` and sends `StateEvent Funnel{step}`.
- Callers: ZoneService (`HeroPicked, FirstKill, FirstDodge, BossStart, BossKill, HubReached, FirstZoneStarted`),
  InventoryService (`FirstEquip`).

### 5.6 EntityService — `src/server/Services/EntityService.luau` · server-combat

Enemy records, 20 Hz movement, budgets, snapshots, the prologue time scale (06 §17).

```lua
EntityService.spawn(key: string, x: number, z: number, opts: Types.SpawnOpts): Types.EnemyRecord?
    -- nil when over Budgets.MaxActiveEnemies: the spawn is queued and happens when a slot frees (onSpawned fires)
EntityService.get(id: number): Types.EnemyRecord?
EntityService.getAll(): { Types.EnemyRecord }            -- live array; read-only; do not keep across yields
EntityService.countAlive(roomId: string?): number
EntityService.pendingCount(roomId: string?): number     -- queued spawns
EntityService.queryCircle(x: number, z: number, radius: number, out: { Types.EnemyRecord },
                          rewindSeconds: number?): number   -- fills `out`, returns count; uses rewound positions
EntityService.positionAt(record: Types.EnemyRecord, secondsAgo: number): (number, number)
EntityService.applyDamage(record: Types.EnemyRecord, amount: number, attacker: Player?): boolean  -- true = killed
EntityService.knockback(record: Types.EnemyRecord, dirX: number, dirZ: number, studs: number)  -- Elite 50%, boss 0
EntityService.stun(record: Types.EnemyRecord, seconds: number)        -- bosses immune
EntityService.slow(record: Types.EnemyRecord, seconds: number)
EntityService.setInvulnerable(record: Types.EnemyRecord, on: boolean)
EntityService.despawn(record: Types.EnemyRecord)
EntityService.despawnRoom(roomId: string)
EntityService.setTimeScale(scale: number)               -- broadcasts TimeScale
EntityService.getTimeScale(): number
EntityService.simTime(): number                          -- scaled seconds since start (AI timers use this)
EntityService.onSpawned(fn: (Types.EnemyRecord) -> ()): () -> ()
EntityService.onDied(fn: (Types.EnemyRecord, killer: Player?) -> ()): () -> ()
-- Extras used by peers:
EntityService.isInvulnerable(record: Types.EnemyRecord): boolean
EntityService.setHpFloor(record: Types.EnemyRecord, hp: number?)      -- damage never drops hp below this (nil = off)
EntityService.onDespawned(fn: (Types.EnemyRecord, killed: boolean) -> ()): () -> ()  -- every removal, kills too
```
- Records: ids are u16, recycled. `hp/maxHp` from `Damage.enemyHealth(Enemies[key].hp, level, Enemies.HpPerLevel,
  elite ? Elite.hpMult × modifier.hpMult : 1, 1)`; bosses with `fixedStats` use `hp` as is.
- Movement 20 Hz: steer toward `record.moveX/moveZ` at `speed × slow × timeScale`, separation by
  `Enemies[key].separation`, clamped to the room floor (`Zones.Prologue.Rooms[roomId].floor`; `arenaReplay` uses
  `arena`). Keeps `Combat.Lag.historySeconds` of positions for rewind.
- `applyDamage` multiplies by nothing (CombatService already applied `damageTakenMult`), sets `flashUntil`,
  `lastHitUserId`; on death: `state = Dead`, broadcasts `EntityDied{id, typeId, x, z, elite}`, fires `onDied`, frees
  the id after one snapshot. Elite spawn broadcasts `EliteSpawned{id, modifier, modifierId}` (`modifier` = the
  modifier's display `name`, `modifierId` = its `id`).
- Tuning: `Enemies.Sim` (spawn rise, hit-flash flag, arrive epsilon, separation push).
- Snapshots: 10 Hz, `flags` derived each tick (`Elite, Boss, Slowed, Stunned, Invulnerable, HitFlash, Aggro`).
- Config: `Enemies`, `Budgets`, `Combat.Lag`, `Zones`. Logic: `SnapshotCodec`, `Damage`, `Shapes2D`.

### 5.7 AIService — `src/server/Services/AIService.luau` · server-combat

Archetype state machines (01 §11) at 10 Hz, staggered across records, and the Old Crackshell script.

```lua
AIService.startBoss(record: Types.EnemyRecord)          -- sends BossStart, runs the 2-phase script
AIService.scriptDodgeLesson(record: Types.EnemyRecord, player: Player,
                            onDone: (dodged: boolean) -> ())   -- prologue: harmless smash + slow motion
AIService.onBossPhase(fn: (Types.EnemyRecord, phase: number) -> ()): () -> ()
AIService.secondsUntilHit(player: Player): number   -- extra: real seconds until the next telegraph on this hero lands (math.huge = none)
```
- States (`Protocol.EntityState`): Idle → Notice (`noticeRange`) → Approach → Telegraph → Attack → Recover.
  Targets the nearest living player from `CombatService.getPlayerStates()` in the same room. Swarmer bite and
  Brute smash per `Enemies.crab.attack` / `Enemies.brute.attack`; damage `Damage.enemyDamage(...)`.
- Telegraphs: broadcast `Telegraph{tid, entityId, shape, x, z, dirX, dirZ, radius, halfAngle, length, width,
  duration, followUserId?, followFor?}` at wind-up start (units in the `Protocol.StateEvent.Telegraph` comment:
  studs, radians, sim seconds; `width` is 0 in the MVP) (duration in real seconds = sim duration / timeScale is handled by the
  client using `TimeScale`), then on resolve test players with `Shapes2D` and call
  `CombatService.damagePlayer(player, amount, record)`; broadcast `TelegraphEnd{tid, hit}`.
- Old Crackshell: attacks `ClawSweep` (cone) and `ShellDrop` (circle follows the target for `follow` s, locks for
  `lock` s, then hits; `recover` = tired opening), `attackGap` between attacks. At 50%: `Roar` state with
  `setInvulnerable` for `Phase2.roar` s, `CombatService.dropOrbs(x, z, Phase2.orbs)`, spawns `Phase2.adds`, applies
  `speedMult`/`attackGapMult`, broadcasts `BossPhase`, fires `onBossPhase`. On death `BossEnd{defeated=true}`.
- Dodge lesson: telegraph a Brute smash circle under the player with `harmless = true`,
  `EntityService.setTimeScale(Zones.Prologue.DodgeLesson.timeScale)` until `CombatService.onDodge` for that player or
  `maxSlowSeconds`; restore scale 1; on success stun the brute `stunAfter` s; if the player is "hit", no damage and
  repeat once (`repeatOnFail`); then `onDone(dodged)`. With `settings.slowMotion == false` use scale 0 (pause).
- The prologue boss assist is **not** here: ZoneService owns it (it knows the mode).
- Config: `Enemies` (incl. `Enemies.AI`), `Combat.Status`, `Budgets.AiHz`, `Zones.Prologue.DodgeLesson`.

### 5.8 CombatService — `src/server/Services/CombatService.luau` · server-combat

Hero skills, Dodge, Health, healing, death/respawn, statuses, CombatEvents (01 §2–§9, §14; 06 §16).

```lua
CombatService.getPlayerState(player: Player): Types.PlayerCombatState?
CombatService.getPlayerStates(): { Types.PlayerCombatState }          -- read-only
CombatService.damagePlayer(player: Player, amount: number, source: Types.EnemyRecord?): boolean  -- applied?
CombatService.healPlayer(player: Player, amount: number)
CombatService.healFull(player: Player)                                 -- Healing Fountain
CombatService.dropOrbs(x: number, z: number, count: number, player: Player?)  -- nil = every player in that room
CombatService.applyStatus(player: Player, status: number, duration: number)   -- Protocol.Status; sends Status
CombatService.refreshStats(player: Player)       -- maxHealth/moveSpeed from level + InventoryService.getStatTotals
CombatService.setHubMode(player: Player, on: boolean)   -- hub: no skills, Combat.HubMoveSpeed
CombatService.respawnAt(player: Player, x: number, z: number)          -- full Health, cooldowns ready
CombatService.onDodge(fn: (Player, perfect: boolean) -> ()): () -> ()
CombatService.onSkillUsed(fn: (Player, slotKey: string) -> ()): () -> ()
CombatService.onPlayerDied(fn: (Player) -> ()): () -> ()
CombatService.onEnemyHit(fn: (Player, Types.EnemyRecord, amount: number, crit: boolean) -> ()): () -> ()
```
- `UseSkill` (via the gate): slot unlocked (`ProgressionService.isUnlocked(player, Protocol.SlotKey[slot])`),
  alive, not stunned, combat enabled, cooldown ready (`Combat.CooldownGrace`), aim within `castRange +
  Combat.AimRangeTolerance` then clamped. Attack repeats every `interval × Damage.attackIntervalMult`. Hit tests
  with `EntityService.queryCircle` + `Shapes2D` on positions rewound by `Damage.rewindSeconds(Combat.Lag.interpDelay,
  player:GetNetworkPing(), Combat.Lag.maxRewind)` (`GetNetworkPing` is the round trip). Damage `Damage.rollHit(hero.baseDamage, totals[Damage],
  coef, levelMult, critChance, rng:next(), Combat.CritMult) × record.damageTakenMult`. Leap Slam / dodge grant
  movement bursts with `AntiCheatService.grantBurst`. Rejections send `SkillRejected{slot, reason, readyIn}`.
- If the client sends no useful aim (aim == hero position), auto-aim with `AutoAim.pick` over live records.
- `Dodge`: 2 charges, 3 s recharge each (`Skills.Dodge`); invulnerable for `invulnerable + rewindSeconds`; sends
  `Dodged{chargesLeft, rechargeIn}`; fires `onDodge` (perfect if a telegraph resolved within `perfectWindow`).
- Health: `maxHp = Damage.maxHealth(hero.startHealth, level, Combat.HealthPerLevel, totals[Health])`; Crowd Brace
  via `Damage.incoming` counting enemies within `special.radius`; `harmless` sources do nothing. Sends `Health` and
  `PlayerHit` CombatEvents. Regen after `Combat.Regen.delay`. Orbs: `Combat.Orb` (1 in 8 normal kills, 3 for Elites,
  `firstOrbBelow` rule in the prologue), pickup radius 6, `OrbDropped/OrbTaken`.
- Death: `Died{respawnIn}`; respawn after `Combat.Respawn.delay` (prologue: `prologueDelay`) at
  `ZoneService.getRespawnPoint(player)`; fires `onPlayerDied`. Enemies keep their Health; no penalty.
- Movement speed: sets `Humanoid.WalkSpeed` (zones 18 × item mult, × `AttackMoveMult` while holding Attack, ×
  `Status.slowMult` when slowed; hub 22) and `AntiCheatService.setMoveAllowance(player, studsPerSecond)`.
- CombatEvents 20 Hz per player (`CombatEventCodec.encode`, `Budgets.MaxUnreliableBytes`).
- Config: `Skills`, `Heroes`, `Combat`, `Items` (caps), `Budgets`. Logic: `Shapes2D`, `Damage`, `AutoAim`,
  `CombatEventCodec`, `Rng`.

### 5.9 AntiCheatService — `src/server/Services/AntiCheatService.luau` · server-combat

The remote gate (§3.2), movement checks and soft flags (06 §16.3, §20).

```lua
AntiCheatService.onUseSkill(fn: (Player, slot: number, aimX: number, aimZ: number) -> ())
AntiCheatService.onDodge(fn: (Player, dirX: number, dirZ: number) -> ())      -- unit vector or (0, 0)
AntiCheatService.onIntent(action: number, fn: (Player, arg: any) -> ())        -- one handler per action
AntiCheatService.onRequest(kind: number, fn: (Player, arg: any) -> Types.RequestResult)  -- may yield
AntiCheatService.inRoomBounds(player: Player, x: number, z: number): boolean  -- inside the RoomBounds of ZoneService.getPlayerRoom
AntiCheatService.grantBurst(player: Player, studs: number)        -- dodge/leap: allowed extra distance for BurstWindow
AntiCheatService.setMoveAllowance(player: Player, studsPerSecond: number)
AntiCheatService.allowTeleport(player: Player)                    -- call right before a server-side move
AntiCheatService.flag(player: Player, reason: string, score: number)
AntiCheatService.getScore(player: Player): number                 -- extra: current decayed score (QA)
```
- Token buckets per player per remote from `Budgets.RemoteRates` (`TokenBucket`).
- Speed check every `SpeedCheckInterval`: allowed distance = allowance × interval × `SpeedTolerance` + bursts; a
  violation snaps the character back to the last good position (`PivotTo`) and adds `Score.speed`. Leaving the
  room bounds snaps back too (`Score.bounds`), and so does a root above `MaxRootHeight` (`Score.height`). Locked
  doors are enforced by ZoneService (room-change gating, `Score.doorSkip`). Scores decay; log at `Score.logAt`;
  kick only at `Score.kickAt`.
- Config: `AntiCheat`, `Budgets.RemoteRates`. Logic: `TokenBucket`, `Shapes2D`.

### 5.10 WorldBuilder — `src/server/Services/WorldBuilder.luau` · server-world

Builds the placeholder low-poly world from Parts/WedgeParts in **Init**: the Sunfall Cove start beach with the 3
hero statues (Brann playable; Vela/Mox dim with "Coming soon!"), room 1, the broken bridge, room 2 with the Healing
Fountain, the boss door, Crackshell's Nest, the exit portal (hidden until opened) and the hub stub plaza with a Map
stand and 3 dim locked stations (`Zones.HubStub.LockedStations`). Applies `Config/Lighting` (Atmosphere, Bloom,
ColorCorrection, SunRays, Sky colors) and tags (§4).

```lua
WorldBuilder.getRoomModel(roomId: string): Model?
WorldBuilder.getInteractable(interactId: string): BasePart?
WorldBuilder.getStatue(heroId: string): Model?
WorldBuilder.setDoorOpen(doorId: string, open: boolean)   -- snaps CFrame + collision; sets slab attribute "Open"
WorldBuilder.isDoorOpen(doorId: string): boolean          -- extra: ZoneService door gating
WorldBuilder.setPortalOpen(open: boolean)
WorldBuilder.applyLightingPreset(name: string)     -- "SunfallCove" | "LumenSquare", tweened Lighting.TweenSeconds
WorldBuilder.getSpawnCFrame(roomId: string): CFrame -- room entrance (hub: Zones.HubStub.spawn), facing into the room
```
- Doors: the server never tweens. Each slab carries `ClosedCFrame`/`OpenCFrame`/`Open` attributes; the client
  `DoorController` replays the slide locally (`VFX.DoorSlideSeconds`).
- Config: `Zones`, `Palette`, `Lighting`. Uses `Protocol.Tag/Attr/InteractId`.

### 5.11 ZoneService — `src/server/Services/ZoneService.luau` · server-world

Room flow, waves, doors, the prologue script mode (tutorial beats), failsafes, boss start/end, the portal to the hub
stub, the Map stand replay, the Healing Fountain.

```lua
ZoneService.getPlayerRoom(player: Player): string        -- "start" | "room1" | "room2" | "arena" | "hub" | "arenaReplay"
ZoneService.isPrologue(player: Player): boolean
ZoneService.isHub(player: Player): boolean
ZoneService.getZoneLevel(player: Player): number         -- hero level clamped to the zone's min/max (item level)
ZoneService.getRespawnPoint(player: Player): (number, number)
ZoneService.teleportToHub(player: Player)                 -- same-place move (+ TeleportService only outside Studio, later)
ZoneService.startArenaReplay(player: Player): (boolean, string?)
ZoneService.onRoomChanged(fn: (Player, roomId: string) -> ()): () -> ()
```
- On `DataService.onProfileLoaded`: new players spawn at `start` (or `tutorial.lastRoom`) and get beat `PickHero`;
  players with `prologueDone` go straight to the hub stub. `HubReached` is logged on every hub arrival
  (AnalyticsService de-duplicates per profile), so a player who left during the teleport screen still gets it.
- Placement retries `moveHero` up to `Flow.placeRetries` until the root is within `Flow.placeTolerance`; a
  character that spawns while a placement runs (`st.busy`) sets `pendingMove` and is placed again afterwards.
- One player per server: doors, portal, lighting and time scale are shared world state. `Start` warns when
  `Players.MaxPlayers > Places.PrologueMaxPlayers`. Multiplayer needs them per player first.
- Beats: sends `TutorialBeat{beat, prompt, ghost, targetX, targetZ}` from `Zones.Beats[beat]` and
  `TutorialBeatDone{beat}` when the server sees it done: PickHero (`Intent PickHero "brann"` within 12 studs of
  the statue → `tutorial.heroPicked`, door opens, funnel `HeroPicked`), Move (hero reaches `room1.moveTarget`),
  Attack (first kill, funnel `FirstKill`), Grab (`LootService.onPickedUp` of `firstWeapon`), OpenBag (`Intent
  TutorialAck "bagOpened"`), Equip (`InventoryService.onEquipped`), then `ProgressionService.ensureLevel(2)`,
  Dodge (`AIService.scriptDodgeLesson`, funnel `FirstDodge`), FirstSkill (`CombatService.onSkillUsed "skill1"`),
  SecondSkill (L4 level-up + use), Elite (Elite spawn), Fountain, BossIntro (funnel `BossStart`), BossPhase2, Super
  (boss kill → `ensureLevel(6)`, funnel `BossKill`), Portal, HubMap. Only one beat is active at a time.
- Waves: from `Zones.Prologue.Waves[roomId]`, next wave when `countAlive + pendingCount == 0`; `levelOnClear` →
  `ensureLevel`; sends `Room` and `Wave`. Per-room level ceilings from `Zones.Prologue.LevelCeilings`.
- Room changes (position inside a `RoomBounds`): `tutorial.lastRoom`, `markDirty`, `LootService.leaveRoom`,
  `onRoomChanged`. Doors via `WorldBuilder.setDoorOpen` per `Zones.Prologue.Doors`.
- Door gating (server-side): a forward room change needs every exit door on the way open (`isDoorOpen`) and every
  room on the way cleared. A hero past a closed door (`Flow.doorPastMargin`) is flagged
  (`AntiCheat.Score.doorSkip`) and moved back to the current room's entrance; one standing in the doorway overlap
  just keeps the current room. Hub mode only allows `hub`, replay mode only `arenaReplay`.
- Fountain: 4 Hz proximity (`Combat.Fountain.radius`) → `CombatService.healFull`.
- Boss: on arena entry spawn `crackshell` and `AIService.startBoss`; count `CombatService.onPlayerDied` in the arena
  (prologue only; ZoneService is the single owner of this rule) → after `Enemies.crackshell.Assist.deathsBeforeAssist`
  set `record.damageTakenMult = Assist.damageTakenMult`. Boss dead →
  `Portal{open=true}`, `WorldBuilder.setPortalOpen(true)`, `world.bossesBeaten.crackshell = true`.
- Portal: hero within 4 studs → `tutorial.prologueDone = true`, `DataService.forceSave`, `Teleport{target="hub"}`,
  `AntiCheatService.allowTeleport`, move to `HubStub.spawn`, `CombatService.setHubMode(true)`,
  `WorldBuilder.applyLightingPreset("LumenSquare")`, beat `HubMap`, funnel `HubReached`. **One place in the MVP:
  this is always an in-place move.** (When places split later: `TeleportService:TeleportAsync` outside Studio with
  2 retries per `Failsafes`, in-place fallback when `RunService:IsStudio()`.)
- Map stand (server `ProximityPrompt.Triggered`) and `Request StartZone "arenaReplay"`: `startArenaReplay` moves the
  hero to the arena entrance, resets/despawns the arena, spawns the boss again at `ArenaReplay.level` with
  `roomId = "arenaReplay"` (= `getPlayerRoom` during the replay, so LootService's room match is exact), funnel
  `FirstZoneStarted`. Its portal returns to the hub. `Request ReturnToHub` leaves early (client: SettingsController's
  Leave button).
- Failsafes: `Zones.Prologue.Failsafes` (re-hints are client-side; the server only handles respawn and assist).
- Config: `Zones` (incl. `Zones.Prologue.Flow`), `Enemies`, `Combat`, `Loot`, `Places`, `UI.Toasts`.

### 5.12 HeroRigService — `src/server/Services/HeroRigService.luau` · server-world

Placeholder custom hero (DECISIONS A1): a chunky R6-compatible Brann built from Parts (3 heads tall, widest
silhouette, big stone-and-brass hammer on his back) placed at `StarterPlayer.StarterCharacter` and as a template in
`ReplicatedStorage.HeroModels.Brann` (Init). On `CharacterAdded`: collision group `Heroes`, `JumpHeight = 0` in
zones, a BillboardGui with the Roblox display name (Skill White on Ink stroke), and weapon look from the worn
weapon's rarity.

```lua
HeroRigService.getTemplate(heroId: string): Model?
HeroRigService.setWeaponLook(player: Player, item: Types.Item?)   -- recolors the hammer head by rarity
HeroRigService.setJumpEnabled(player: Player, on: boolean)
```
- Subscribes to `InventoryService.onEquipped` (Weapon slot).
- Config: `Heroes`, `Palette`, `Items`.

---

## 6. Client controllers

Same module shape (`Init(registry)`, `Start()`); peers via `registry.Controllers.X`. Everything client-created goes
under `Workspace.ClientFx` or `PlayerGui`. `ScreenGui.ResetOnSpawn = false`, `ScreenInsets = DeviceSafeInsets`,
`UIScale` for size. Read live data from `ClientState`; listen to server events with `StateEvents.on`.

### 6.1 InputController — `src/client/Controllers/InputController.luau` · client-core

One intent API across touch, PC and gamepad (01 §10). Movement uses the default PlayerModule controls (WASD / left
stick / thumbstick; the touch jump button hides because `JumpHeight = 0`). Binds with `ContextActionService`.

```lua
InputController.getInputKind(): string        -- "Touch" | "KeyboardMouse" | "Gamepad"
InputController.onInputKindChanged(fn: (string) -> ()): () -> ()
InputController.press(slotKey: string)        -- "attack" | "skill1" | "skill2" | "super" | "dodge" (HUD touch buttons)
InputController.release(slotKey: string)
InputController.pressAt(slotKey: string, worldX: number, worldZ: number)   -- touch drag-to-aim release
InputController.onAction(fn: (slotKey: string, phase: string) -> ()): () -> ()  -- "began" | "ended" | "cast" | "rejected"
InputController.getCooldown(slotKey: string): (number, number)   -- remaining, total (client prediction)
InputController.getDodgeCharges(): (number, number)              -- charges, seconds to next
InputController.setEnabled(on: boolean)        -- false while a guided moment or menu blocks input
InputController.setCombatEnabled(on: boolean)  -- hub
InputController.getFacing(): (number, number)
```
- PC: LMB hold = Attack, Q/E/R = Skill/Skill/Super, Space = Dodge, B = `BagController.toggle()`, mouse aims.
  Gamepad: RT hold, X/Y/B, A dodge, LB = pick up nearest loot (`LootLabelController.pickupNearest()`), D-pad Up = Bag,
  right stick overrides aim.
- Fires `UseSkill(slot, Vector2.new(x, z))` (aim from mouse ray on Y = 0, stick, or `AutoAim.pick` over
  `EntityRenderer.getTargets`) and `Dodge(Vector2)`. Attack hold repeats at the skill interval. Locked slots (not
  `ClientState.isUnlocked`) do nothing. Plays local prediction via `VFXController.playSkill`.
- Listens: `SkillRejected`, `Dodged`, `LevelUp`, `Died`/`Respawned`.
- Config: `Skills`, `Combat`, `Heroes`.

### 6.2 CameraController — `src/client/Controllers/CameraController.luau` · client-core

```lua
CameraController.setZoom(preset: string)                 -- "near" | "far"
CameraController.shake(kind: string)                     -- "small" | "medium"; respects settings.shake
CameraController.setFocusOverride(position: Vector3?)    -- intro fly-down / boss name card; nil = hero
```
- `Scriptable` camera on `RenderStepped`, pitch 55°, yaw 45°, FOV 38, smoothing + lead (`Config/Camera`). Fades
  `Occluder`-tagged parts between camera and hero. `BossStart` → far; `BossEnd` → near.

### 6.3 EntityRenderer — `src/client/Controllers/EntityRenderer.luau` · client-core

```lua
EntityRenderer.getTargets(out: { any }): number          -- fills AutoAim.Candidate records, returns count
EntityRenderer.getPosition(id: number): Vector3?
EntityRenderer.getModel(id: number): Model?
EntityRenderer.flash(id: number)                          -- 0.08 s color swap (Config/VFX.HitFlashSeconds)
EntityRenderer.getAggroCount(): number                    -- enemies with the Aggro flag (music)
```
- Decodes `Snapshots` with `SnapshotCodec.decodeInto` (reused tables), interpolates at
  `GetServerTimeNow() - Combat.Lag.interpDelay`. One `Pool` per typeId of placeholder low-poly models built from
  Parts: crab (6-legged critter), brute (big biped boar), Old Crackshell (giant crab, magenta weak spot); Elites at
  `Modifiers[variant].scale` with a purple crown nameplate. State-driven placeholder animation (bob, wind-up squash,
  roar). `EntityDied` → `VFXController.deathBurst`, model back to the pool. Respects `TimeScale`.
- Config: `Enemies`, `Combat.Lag`, `Palette`, `VFX`.

### 6.4 VFXController — `src/client/Controllers/VFXController.luau` · client-core

```lua
VFXController.playSkill(slotKey: string, x: number, z: number, dirX: number, dirZ: number)  -- own skills, cyan/white
VFXController.damageNumber(position: Vector3, amount: number, kind: string)  -- "hit" | "crit" | "taken" | "heal"
VFXController.deathBurst(position: Vector3, scale: number)
VFXController.lootBeam(itemId: number, position: Vector3, rarity: number)
VFXController.clearLootBeam(itemId: number)
VFXController.levelUp()
VFXController.setBatterySaver(on: boolean)
```
- Listens: `CombatEvents` (decode → numbers + `EntityRenderer.flash`), `Telegraph`/`TelegraphEnd` (red Neon ground
  shape, edge 100%, fill 35% growing to full over `duration`, never dropped), `OrbDropped`/`OrbTaken` (green orbs),
  `TimeScale`, `LevelUp`, `Dodged` (cyan trail), `Died`. Damage numbers only once `ClientState.isUnlocked
  ("damageNumbers")`, capped by `Budgets.DamageNumbers`, merged within `UI.DamageNumbers.mergeWindow`, white + "!" for
  crits (1.6×), red for damage taken, green "+" for heals, numbers per `settings.numbers`.
- Config: `VFX`, `Palette`, `Budgets`, `UI`.

### 6.5 AudioController — `src/client/Controllers/AudioController.luau` · client-core

```lua
AudioController.play(soundKey: string, position: Vector3?)   -- key in AssetIds.Sounds; id 0 = silent no-op
AudioController.playMusic(trackKey: string)                   -- "SunfallCove" | "LumenSquare" | "Boss"
AudioController.setVolumes(music: number, sfx: number, ui: number)
```
- 5 `SoundGroup`s (`Config/Audio.Groups`), pooled `Sound`s capped by `Budgets.Sounds`, hit/loot/coin rate caps,
  Explore/Fight stems driven by `EntityRenderer.getAggroCount()`. Listens to `LootDropped` (rarity sound),
  `LevelUp`, `Telegraph` (Danger), `BossStart`/`BossEnd`, `Teleport`.

### 6.6 HUDController — `src/client/Controllers/HUDController.luau` · client-ui

```lua
HUDController.getSlotButton(slotKey: string): GuiObject?   -- for ghost hints
HUDController.getBagButton(): GuiObject
HUDController.getPromptAnchor(): GuiObject                  -- top-center slot (TutorialController fills it)
HUDController.pulse(slotKey: string)                        -- unlock glow
HUDController.toast(text: string, icon: string?)            -- queue: 1 visible, 3 queued
HUDController.setCombatHudVisible(on: boolean)             -- hub hides combat buttons
```
- Health bar (top-left, number on bar, low-Health edge pulse), level + XP bar, ⚡ Power (hidden until the first
  equip, count-up), Bag button (wiggle, green ▲ badge), boss bar (name, notches at phases), the 5 touch buttons
  (Attack 90 px, Skill/Skill/Super 64 px arc, Dodge with 2 pips) with cooldown sweeps, lock icons until unlocked,
  calling `InputController.press/release`; PC/console show a bottom-center bar with key glyphs.
- Listens: `ClientState.onChanged`, `Toast`, `LevelUp` (unlock toast from `Progression.UnlockLadder[].toast`),
  `BossStart/BossPhase/BossEnd`, `Health`, `Died`.

### 6.7 BagController — `src/client/Controllers/BagController.luau` · client-ui

```lua
BagController.open() ; BagController.close() ; BagController.toggle() ; BagController.isOpen(): boolean
BagController.onOpened(fn: () -> ()): () -> ()
BagController.getEquipButton(): GuiObject?                 -- ghost hand target
```
- Simple Mode (until `ClientState.isUnlocked("sellJunk")`): only Equip and ✕. 6 gear slots around a hero
  `ViewportFrame` (clone of `ReplicatedStorage.HeroModels.<hero>`; renders only while open), locked slots show
  "Lv N", pooled 30-cell grid sorted with `Power.bagLess`, rarity border + shape marker, ▲/▼ badge. Compare card:
  new vs worn, ▲ +40 green / ▼ red; Power numbers hidden until `tutorial.equipTaught`. Sends `Intent Equip/Lock/
  Sell`; on open sends `Intent TutorialAck "bagOpened"`. Closes 1 s after the first equip.

### 6.8 TutorialController — `src/client/Controllers/TutorialController.luau` · client-ui

```lua
TutorialController.isGuiding(): boolean
```
- Listens `TutorialBeat` / `TutorialBeatDone`: one ≤ 8-word prompt at `HUDController.getPromptAnchor()` with an
  icon, a device-specific ghost hint (`InputController.getInputKind()`: finger / left mouse, Q/E/R, Space / RT, X,
  Y, B, A) pointing at `HUDController.getSlotButton`, `getBagButton` or `BagController.getEquipButton`, and a golden
  ground trail to `targetX/targetZ`. Re-hint once after `Zones.Prologue.Failsafes.rehintSeconds` with a bigger
  ghost; "Still there?" bubble after `stillThereSeconds`.
- Hero pick: on the client `ProximityPromptService.PromptTriggered` for a statue (attribute `HeroId`) shows the
  hero card (fantasy line, stars, "Good first pick" ribbon, big cyan Play; Vela/Mox show "Coming soon!") → Play
  sends `Intent PickHero heroId`. After `statueGlowSeconds` idle, Brann's statue glows.
- Toasts for `EliteSpawned` (first time: "Crown = strong enemy!" comes from the beat), `Teleport` screen
  ("Your town is waiting!").

### 6.9 LootLabelController — `src/client/Controllers/LootLabelController.luau` · client-ui

```lua
LootLabelController.pickupNearest(): boolean    -- gamepad LB
LootLabelController.pickup(itemId: number): boolean
LootLabelController.getNearestPosition(): Vector3?
LootLabelController.count(): number
```
- `LootDropped` → pooled `BillboardGui` label (rarity color + shape marker + name + ▲ delta / ▼), pop arc from
  `fromX/fromZ`, tap/click → `Intent Pickup itemId`; ≤ `Budgets.LootLabels` visible, lowest Power hides first;
  `VFXController.lootBeam` for Magic+. `LootPicked`/`LootExpired` release the label and beam.

### 6.10 SettingsController — `src/client/Controllers/SettingsController.luau` · client-ui

Gear button next to the Bag → panel with one cycling button per `Protocol.SettingKeys` entry (shake, numbers,
slow motion, Battery Saver, music/sfx/ui volume from `UI.Settings.volumeSteps`, text size from
`UI.Settings.uiScaleSteps`). Applies locally at once (`AudioController.setVolumes`, `VFXController.setBatterySaver`,
`Scale.setUserScale`) and saves via `ClientState.setSetting`. In `arenaReplay` it shows a **Leave** button →
`Request ReturnToHub`.

### 6.11 HeroAnimator — `src/client/Controllers/HeroAnimator.luau` · client-core

Animates every `HeroRig` character: `AssetIds.Animations` tracks when ids are non-zero, otherwise a procedural
limb swing + bob on the R6 `Motor6D.Transform`s driven by `Humanoid.MoveDirection` (skipped if an `Animate` script
exists).

### 6.12 DoorController — `src/client/Controllers/DoorController.luau` · client-core

Watches `Tag.Door` slabs' `Open` attribute and tweens the slab locally between its `ClosedCFrame`/`OpenCFrame`.

### 6.13 Controller extras used by peers

```lua
InputController.cancel(slotKey: string)          InputController.getSkillId(slotKey: string): string?
InputController.isCombatEnabled(): boolean       -- follows ClientState.inHub() (StateEvent Room)
EntityRenderer.hitStop(seconds: number)          EntityRenderer.setTarget(id: number)
EntityRenderer.getTypeId(id: number): number     EntityRenderer.getHeight(id: number): number?
EntityRenderer.isBoss(id: number): boolean
VFXController.damageNumberFor(key: number, position: Vector3, amount: number, kind: string)
VFXController.isBatterySaver(): boolean          CameraController.getZoom(): string
HUDController.getSlotButton(slotKey: string): GuiObject?   HUDController.getBagButton(): GuiObject
HUDController.getPromptAnchor(): GuiObject       HUDController.pulse(slotKey: string)
HUDController.toast(text: string, icon: string?) HUDController.setCombatHudVisible(on: boolean)
HUDController.getPowerLabel(): GuiObject
BagController.open() / close() / toggle() / isOpen(): boolean / onOpened(fn): () -> ()
BagController.getEquipButton(): GuiObject?       BagController.equipSelected()   BagController.sellJunk()
```
- HUD Adventure button: near the Map stand (`MAP_NEAR`) it sends `Request StartZone`; from afar it walks there
  (`Humanoid:MoveTo`) and sends the request on arrival, never while still far away.
- Orbs: `OrbTaken` (heal > 0) flies into the hero with the pickup sound; `OrbExpired` fades out in place, silently.

### 6.14 `src/client/UI/` · client-ui

Any shared UI helpers (theme from `Config/Palette` + `Config/UI`: fonts FredokaOne/BuilderSans, `UICorner` 0.25,
2 px Ink `UIStroke`, 4 px darker base, press drop 3 px). Only client-ui requires these.

---

## 7. Key flows (who calls whom)

1. **Join (new player):** DataService loads → `Profile` event → ZoneService (onProfileLoaded) spawns the hero at
   `start`, sets ceiling 1, beat `PickHero` → TutorialController card → `Intent PickHero` → ZoneService opens
   `doorStart`, beat `Move`.
2. **Kill:** CombatService hit → `EntityService.applyDamage` → `onDied` → LootService (drops + Gold),
   ProgressionService (XP), CombatService (orb chance), ZoneService (wave/beat progress); EntityService broadcasts
   `EntityDied`.
3. **Pickup + equip:** label tap → `Intent Pickup` → LootService → `InventoryService.addItem` → `BagAdded` →
   ClientState → HUD badge; Bag Equip → `Intent Equip` → InventoryService → `Equipped` + `onStatsChanged` →
   CombatService.refreshStats → ProgressionService.pushStats → `HeroStats`.
4. **Dodge lesson:** ZoneService spawns the lesson Brute (`harmless`) → `AIService.scriptDodgeLesson` →
   `EntityService.setTimeScale(0.2)` + `Telegraph` → client `Dodge` → CombatService.onDodge → scale 1, Brute stunned
   → ZoneService beat done.
5. **Boss:** arena entry → spawn `crackshell` → `AIService.startBoss` (`BossStart`) → phase 2 at 50% → death →
   LootService (bossRare + shower) → ZoneService `ensureLevel(6)` (`LevelUp` with `super`) → portal opens.
6. **To the hub stub:** portal → save → in-place move → hub mode → beat `HubMap` → Map stand → arena replay.

---

## 8. Studio and the one-place MVP

- The MVP ships as **one place** (`default.project.json`); set *Max Players = 1* in Game Settings for the prologue
  server (06 §14). Code still keys state per player.
- Teleports are in-place moves (`ZoneService.teleportToHub`). Any future `TeleportService` call must branch on
  `RunService:IsStudio()` and move in place there.
- DataStores without Studio API access fall back to memory (`Save.StudioMemoryFallback`), decided once at boot.
  Live servers never fall back (§5.1).
- AnalyticsService calls are wrapped in `pcall`; in Studio they also `print`.

---

## 9. Testing and CI

- `luau tests/run.luau` (CI uses the official Luau CLI; locally `luaurun tests/run.luau`) runs
  `tests/specs/*` against `src/shared/Logic` and `src/shared/Config` with string requires. Logic and Config files
  must keep **zero requires** and no Roblox globals so this keeps working.
- `ConfigIntegrity` pins design numbers (XP table, ▲ +40 first drop, ladder levels, ≤ 8-word prompts, boss hit ≤
  60% Health, codec flags = Protocol). The snapshot test packs the worst case (40 enemies + 12 summons, max flags) and
  fails above 800 B per chunk.
- CI (`.github/workflows/ci.yml`): `stylua --check src tests`, `selene src tests`, `rojo build`, a strict type
  check (`rojo sourcemap` + `luau-lsp analyze` with the Roblox definitions), the Luau tests, and the
  no-`Debug*`-remote check. Tool versions are pinned in `aftman.toml` (luau-lsp in the workflow env).
  StyLua must be a build with Luau support (the aftman release is); a Lua-only build exits 0 on directories
  without formatting anything.

---

## 10. File ownership

| Owner | Files |
|---|---|
| foundation (tech lead) | `default.project.json`, `aftman.toml`, `selene.toml`, `stylua.toml`, `.luaurc`, `.gitignore`, `.github/workflows/ci.yml`, `src/shared/**`, `tests/**`, `docs/tech/ARCHITECTURE.md` |
| server-data | `DataService`, `InventoryService`, `LootService`, `ProgressionService`, `AnalyticsService` |
| server-combat | `EntityService`, `AIService`, `CombatService`, `AntiCheatService` |
| server-world | `WorldBuilder`, `ZoneService`, `HeroRigService`, `src/server/Main.server.luau` |
| client-core | `InputController`, `CameraController`, `EntityRenderer`, `VFXController`, `AudioController`, `src/client/Main.client.luau` |
| client-ui | `HUDController`, `BagController`, `TutorialController`, `LootLabelController`, `src/client/UI/**` |

Builders do not edit `src/shared/**`. If a shared enum, type or Config number is missing, use a local constant in
your own file and report the gap; the tech lead folds it into the shared files afterwards.
