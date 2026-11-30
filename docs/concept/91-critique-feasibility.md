# 91 – Critique: Roblox Feasibility & Scope

> **Status: applied.** Every must-fix and most should-fix items are now in the area docs. See `GDD.md` §9 for what was applied, changed or rejected.

> Reviewer lens: senior Roblox engineer. Scope, technical risk (mobile performance, networking, DataStores, exploits), Roblox policy.
> Reviewed: `00-vision.md` to `07-social-monetization.md` (Draft v1). The other docs were not edited.
> Verdict in one sentence: **The design is simple to play but heavy to build. The tech plan in `06` is sound, but the content and live-ops volume is about 3–4× what a small team can ship and keep running. Cut the launch to 2 biomes and 4 skills per hero, and remove the cross-doc contradictions before anyone writes code.**

---

## 1. Summary scorecard

| Area | Status | Main risk |
|---|---|---|
| Combat netcode (`01` §14, `06` §16) | 🟡 Good direction | Unreliable-remote size limit, projectile replication, player knockback vs. client-owned characters |
| Entity system (`06` §17) | 🟡 Right call, real cost | 3–5 weeks of engineering before the first fun test; summons and projectiles are not in the budget |
| Prologue inside the hub (`06` §14) | 🔴 Risky | Up to 24 parallel prologues on one hub server, plus per-player slow motion on server-simulated enemies |
| DataStores (`06` §19) | 🟢 Mostly fine | Too many forced saves, per-key write throttle, bag location in the schema |
| Social plumbing (`04` §7, `07` §3) | 🔴 Over-scoped | Cross-server Party Board, Quick Play, mid-run joins, friends leaderboards: each one is a separate MemoryStore/teleport project |
| Content volume (`02`, `03`, `04`) | 🔴 Over-scoped | 15 zones, 40 rooms, 35 enemy models, 72 skill/Spark behaviours, 29 Legendaries |
| Live-ops cadence (`04` §9, `07` §5) | 🔴 Not sustainable | A season every 6 weeks with 3 skins + a 30-step pass, monthly events and a hero every 12 weeks |
| Monetization policy (`07` §4) | 🟢 Compliant | Two small items to verify (invite reward, Shard Pass as a Developer Product) |
| Cross-doc consistency | 🔴 Blocks implementation | Two different prologues, 3 different Forge unlock levels, conflicting key binds, a dead stat |

---

## 2. Blockers: cross-doc contradictions (fix before any code)

Engineers build what the data tables say. Right now the docs disagree on things that go straight into `shared/Config`:

| Topic | Conflict | Proposed single answer |
|---|---|---|
| **Prologue** | `04` §10: *Firstlight Hill*, ~3 min, mini-Champion Grumblestump, hub at ~L3. `05` §2: *Sunfall Cove*, ~10 min, boss Old Crackshell, hub at L6. `06` §2.3 lights Sunfall Cove. | Keep **Sunfall Cove (`05`)**. It is the most detailed and already budgeted in `06`. Delete Firstlight Hill from `04`. |
| **Forge unlock** | `03`: L8. `04` §2.2: L4. `05` §3: L9. | **L9** (`05`). It avoids the L8 Spark collision. |
| **Bounties** | `04`: L6 "Bounties". `05`: L10 "Daily Quests". `07`: L10 Bounties. | **Bounties, L10.** |
| **Party Board** | `04`: L5. `05`: L7. | **L7** (hub only exists from L6). |
| **Stash** | `03`: L7. `04`: L3. `05`: first hub visit. | First hub visit, no prompt (`05`). |
| **Skill unlocks** | `01` §12: L2/L3/L6. `02`/`05`: L2/L4/L6. | **L2/L4/L6** (`02`). |
| **Map station** | "World Map Portal" (`04`) vs "Map Table" (`05`). Map shows 1 pin per **biome** (`05` §5.3) vs 3 zones per biome (`04`). | One name. Map pins = biomes, tapping a biome shows its 3 zones. |
| **Shop NPC** | Tilly the Tailor (`04`) vs Tessa the Tailor (`07`). | Pick one. |
| **PC binds** | Q/E/R (`01` §10.2) vs 1/2/3 (`05` §4.3). Click-to-move: open question (`01`) vs "also works" (`05` §2.2). | Q/E/R. **No click-to-move at launch** (it is a second movement model to network and test). |
| **Gamepad primary** | RT (`01`) vs X/□ (`05` §2.2). | RT (`01`). |
| **Skill Boost stat** | `03` §3: "+1 to [Skill] level". `02` has **no skill levels** (skills scale with hero level). | **Cut the stat.** 7 stats are enough. |
| **Respec cost** | `03` §10 lists respec as a Gold sink. `02` §5 says free. | Free (`02`). Remove it from the sink table. |
| **Move Speed stat** | "Boots and Charm only" (`03` §3), but Boots' main stat is Health. | Fine as a secondary line. Note it explicitly. |
| **Bag location** | `03` §6: bag is **per hero**. `06` §19.2: `bag` sits at profile root. | Move `bag` into `HeroSave`, or make the bag account-wide (simpler; recommended). |
| **Enemy cap** | Vision: "≤ 40 active enemies **per player instance**". `04`/`06`: per **run server**, any party size. | **40 per run server**, all party sizes. Reword the vision. |
| **Doc numbering** | Every doc raises it. | Renumber the vision's §7 table to the real file names now. |

---

## 3. Technical risks and fixes

### 3.1 Networking: `UnreliableRemoteEvent` payload limit
`06` §16.2 sends `Snapshots` and `CombatEvents` over `UnreliableRemoteEvent`. Roblox **drops unreliable payloads over roughly 900–1,000 bytes**. 40 enemies × 10 B = 400 B fits. Add the budgets from the same doc (60 enemy projectiles, 20 player projectiles × 4 players, up to 16 summons) and one snapshot passes 1 KB in a busy co-op fight. Those packets are lost **silently**.

**Fix:**
- **Never stream projectile positions.** Projectiles are straight lines or simple arcs. Send one reliable `ProjectileSpawned {id, origin, dir, speed, ttl, type}` and one `ProjectileEnded {id}`. Clients simulate the flight. This removes the largest part of the snapshot.
- Split snapshots into chunks of **≤ 800 B**, with the entity range in the header. Add a unit test that fails if any packed snapshot exceeds 800 B.
- Batch `CombatEvents` the same way: cap each packet and drop the lowest-priority numbers first (ally damage, then non-crits).

### 3.2 Summons are missing from the entity budget
Mox (Gizmo + 2–3 turrets + Twin Bots), Vela (traps, Decoy) and Brann (Anvil Wall) all create **server-simulated allied entities with their own AI and attacks**. `02` caps them at 4 per player, so a 4-Mox party adds **16 entities and their projectiles**, and none of that appears in `06` §17.1.

**Fix:** add `summons ≤ 4 per player, ≤ 12 per server` and `summon attacks ≤ 2/s each` to `Config/Budgets`. Turrets must be "dumb" entities (fixed position, fire at nearest target, no pathing).

### 3.3 Player knockback and "soft push" against client-owned characters
`01` §3 says "enemies push players softly", and §11 lists Knockback as a status that affects players. Player characters use **client network ownership** (`06` §16.3). The server cannot push them without fighting the client, which shows up as rubber-banding on mobile. Data-only enemies have **no physics body**, so they cannot push anything.

**Fix:** enemies **never displace players**. Player-side statuses are only **Slow** and **short Stun**, applied on the client by a reliable state event and checked by the server's speed check. Enemy "push" becomes a visual squash. Knockback stays enemy-only.

### 3.4 Lag compensation must use server-measured time
`06` §16.1 rewinds enemy positions about 100 ms. The client actually sees enemies at **interpolation delay (100 ms) + half the round trip**. Two rules:
- The rewind amount = `min(interpDelay + RTT/2, 200 ms)`, using the **server-measured** RTT (`Player:GetNetworkPing()`), never a client-sent timestamp. A client timestamp lets an exploiter hit enemies where they were 2 s ago.
- The dodge grace (100 ms) uses the same measured value.

### 3.5 Prologue inside the hub place (`06` §14): highest single risk
- A 24-player hub can hold **24 new players in parallel prologues** (a new game's launch day, or a front-page boost). Each has 12–15 enemies, scripted AI and loot. That is up to ~360 server entities on a server that also runs the social hub. The 8 ms server frame budget in `06` §17.1 is for a 4-player run server, not this.
- `05` §2.2 pauses the game at **20% speed** for the dodge lesson. Enemies are simulated on the **server**, so the slow motion needs a **per-instance time scale** in `EntityService`. That is doable, but it is extra engine work, and it is exactly the kind of feature that causes desyncs.
- Roblox fills hub servers by its own rules. New players do not get "a quiet server".

**Fix (recommended):** put the prologue in its **own place** (a third place, single-player reserved server, `MaxPlayers = 1`). Players teleport to the hub when they finish. A new player is still fighting within 30 s, because the start place *is* the prologue place for players without a save. Returning players are teleported straight to the hub. The cost is one more teleport (~5–10 s) at minute ~10, where it hurts least. If the team keeps the in-hub version, **cap parallel prologues at 6 per hub server** and give the prologue a lower AI tick rate (5 Hz).

### 3.6 Custom entity system: plan the time honestly
The data-entity approach in `06` §17 is the right one (Humanoids at 40 per server do not hit 30 FPS on mid phones). But it is the **biggest engineering item in the project**: server steering and nav grids, 2D hit shapes, buffer snapshots, a client renderer with pooling and animation, a pathing-free AI for 7 archetypes and 5 bosses, and summons.

**Fix:** answer `06`'s open question directly. **Do not prototype both.** Build the entity system first, with 1 archetype (Swarmer) and 40 instances on the reference phone in **week 1–2**, before any hero work. If that test fails, everything downstream changes.

### 3.7 Animation and rig count
Custom hero rigs (`06` §3.2), 35 enemy models "≤ 12 bones each" and 5 bosses add up to an animation backlog of roughly **35 × 6 + 3 × ~15 + 5 × ~8 ≈ 300 animations** before cosmetics and emotes.

**Fix:** **one rig per archetype** (7 enemy rigs), shared by all 5 biome skins. Biome variants swap meshes on the same bones. Concept art for each archetype must fit the shared rig (a Charger is "a four-legged rusher" in every biome; do not mix a boar, a swordfish and a wheel bug on one rig). This cuts enemy animation work by about 5×.

Also decide early: **does the player play their Roblox avatar or a custom hero mesh?** Custom heroes give the art style, but Roblox players are attached to their avatars, and catalog emotes will not fit 3-heads-tall proportions. The docs assume custom heroes without saying so. Make it an explicit Creative Director decision.

### 3.8 Rendering on mobile
- `Highlight` for a **16-slot hit-flash pool** (`06` §4.3) is expensive on mobile, and Roblox renders only 31 at once. **Fix:** do hit flashes by swapping the pooled model's color/material for 0.08 s. Keep `Highlight` for the boss and the hovered item only.
- Inverted-hull outlines double the vertices of heroes and bosses. They fit the stated budget, but measure them on the reference phone in week 2.
- `Lighting.Technology` cannot be changed by scripts at runtime. "Future with fallback" only works through Roblox's automatic per-device quality scaling. That is fine, but `00` §5 should not promise a game-controlled fallback.
- Death bursts: 150 pooled shard parts on mobile must be **anchored, non-colliding and tweened**, never physics-driven.
- Hub: 24 players × (3k-tri hero + pet "Lumen Sprite" follower + weapon glow particles) plus the Show-off Stage and "Hall of Light" statues. **Cap followers and particle cosmetics to players within 60 studs** on mobile.

### 3.9 Legendary × Spark combinatorics break the projectile budget
Examples from `02` and `03`:
- Vela *Split Shot* (3 bolts) + *Pierce* or *Twin Stars* + **Twinspark Gloves** (+2 projectiles) = 5 piercing bolts per shot at boosted attack speed, × 4 players.
- **Echo Crown** (Big Skill casts twice) + Mox *Mega Gizmo* = two giant Gizmos, or an over-cap summon.
- **Prismcatch Charm** (elite kill resets all cooldowns) + Rift Twist *Elite Parade* = Big Skills chained back to back, so the VFX and server-hit budgets spike.

**Fix:** add a hard rule to `03` §4: *"A Legendary may change what one skill does but never multiplies projectile count above 5 per cast or summon count above the cap. Cooldown resets have an internal cooldown of 10 s."* Add a test that tries every Legendary on every hero skill and checks the budgets.

### 3.10 DataStores
The schema (`06` §19) is small and safe (< 60 KB per profile). Issues:
- **Too many forced saves.** Room clear, boss kill, Legendary drop, purchase and the 60 s autosave can fire within seconds of each other. A DataStore key accepts **about one write every 6 s**, and requests beyond that are throttled and queued. **Fix:** let ProfileStore own saving. Game code only marks the profile "important, save soon". Force a save only on purchase (`ProcessReceipt`), teleport and `BindToClose`.
- **Item IDs:** a 36-character GUID per item eats a third of the 120-byte item budget. **Fix:** a per-profile counter (`nextItemId`, u32). Session locking already prevents cross-server dupes.
- **Teleports.** Every zone run is Hub → Run → Hub, so 2 session-lock handoffs per run. Use ProfileStore's release-then-teleport flow and test "teleport during autosave" (`06` §22 already lists it). Add "**teleport fails**" (Roblox teleports do fail): retry twice, then return the player to the hub with the profile still loaded.
- **Live config in MemoryStore** (`07` §5.4): MemoryStore entries **expire after at most 45 days**. **Fix:** the source of truth for events and kill switches is a DataStore key. Servers cache it and refresh every 60 s (or on a `MessagingService` ping).
- **Party leaderboards** (`04` §8.5): `OrderedDataStore` sorts single keys. A "party" entry needs a composite key and its own store, and the **Friends tab** needs one read per friend (up to 200). **Fix (launch):** one **solo + party combined** board keyed by player ("best tier, any party size"). The Friends tab reads only friends who are **online in this server or in your party**, max 20 reads, cached 5 min. Season top-100 stays.

### 3.11 Teleports and parties
- **Returning a party to the hub:** teleport the whole party in **one `TeleportAsync` call** so they land in the same hub server. Otherwise friends are split after every run. If the target hub is full, Roblox starts a new one for the group.
- **Join a run in progress** (`04` §7.1, `07` §3.1) needs the reserved-server access code stored in MemoryStore, a "between rooms" gate, and mid-run scaling changes. **Cut from launch.**
- **Quick Play + cross-server Party Board** need a MemoryStore queue, matchmaking, stale-entry cleanup and failure handling. **Launch with:** Roblox friend invites + a Party Board that shows **parties in the same hub server only**. Add cross-server Quick Play in a later update, when there are enough players to match.

### 3.12 Exploits (what is still open)
The anti-exploit list in `06` §20 is good. Remaining holes:
- **Lag-compensation timestamps** (see §3.4).
- **Position trust for revives, pickups and Shard Wells.** All use the client-owned character position. They are bounded by the speed check, which is fine, but every "stand here" check must also run the room-bounds check.
- **Auto-farm macros.** *Auto-Primary* (`01` §15) plus a joystick macro makes AFK farming trivial. Without trading this mostly affects leaderboards. **Fix:** leaderboard entries need a clear time above a per-tier minimum, and the AFK check counts *movement and skill input*, not just "any input".
- **Prologue scripted loot.** Leaving and rejoining mid-prologue must not re-roll the guaranteed Magic/Rare drops. Store "granted" flags in `tutorial`.
- **Debug remotes.** `06` §20.9 strips them by group rank. Also strip them from the **built place file** in CI, so a leaked rank check cannot expose them.

---

## 4. Roblox policy check

| Item | Status | Note |
|---|---|---|
| No paid random items | ✅ | Nothing random is sold. `PolicyService` loot-box checks are not needed. |
| Gold not sold for Robux | ✅ | Good, and important because Reforge is random. |
| Stash tabs, loadout and overflow passes | ✅ | Convenience only, with free alternatives. |
| **Shard Pass as a per-season Developer Product** | ⚠️ Verify | Allowed, but `ProcessReceipt` must be idempotent **and** must not charge twice in one season: check ownership **before** prompting, and grant (not reject) if a duplicate receipt arrives. |
| **Invite reward** ("Buddy Lantern", `07` §3.1) | ⚠️ Verify | Rewards tied to invites are an area Roblox has tightened. Check the current Roblox experience guidelines on incentivised invites before launch. The design (reward only after a *new* friend finishes a full zone, cosmetic only) is the safest form. |
| "Season cosmetics never return" | ⚠️ Soft risk | Not a policy break, but it is time pressure for kids. Keep the calm wording in `07` §1 rule 5. |
| Experience questionnaire / maturity label | ⚠️ To do | Fill it in honestly before launch: constant cartoon combat is likely **"Mild"**. That still fits ages 9+. |
| Asset ownership | ✅ | `06` §9.6 puts uploads on the group. Note that **audio uploads have a monthly quota** per uploader. Hundreds of SFX plus 7–10 music tracks need planning across weeks, or bundled sound sheets. |
| Chat | ✅ | Roblox `TextChatService` plus pre-written Quick Chat. No custom chat. |
| IP (Torchlight: Infinite) | ✅ | All names are original. "Trait", "Legendary" and "Rift" are generic genre terms. Do a Roblox name search for "Shardfall" before the title is fixed. |

---

## 5. Scope: what a small team can actually ship

Assumption: **2–4 developers** (1–2 engineers, 1 artist, 1 designer/generalist). Counted from the docs:

| Content | Docs ask for | Rough effort |
|---|---|---|
| Heroes | 3 × 6 skills + 12 Skill Sparks + 6 Trait Sparks = **24 behaviours per hero, 72 total** | Each needs code, VFX, SFX, animation and balance |
| Legendaries | 24 + 5 Rift = **29 unique behaviours** | Each one interacts with 18 skills |
| World | 5 biome kits (≤ 40 meshes each = 200), **40 room layouts**, 6 arenas | Biggest art cost |
| Enemies | 35 models, 7 behaviours, 11 Champions, 5 bosses (+5 Rift variants) | 5 bosses = 5 bespoke AI scripts with gimmicks |
| Hub | 8 stations, 6 NPCs, Show-off Stage, Hall of Light statues, Prism | |
| Systems | Forge (2 modes), Shardbook, Bounties, Welcome Gifts, Season Track (2 lanes), Rifts (30 tiers, 8 Twists, Lives), 3 leaderboards, Party Board, Quick Play, mid-run join, shop | Each is its own UI + server service |
| Live-ops | New season **every 6 weeks** (Twist, 3–5 Legendaries, 5 tiers, 30-step pass with **3 hero skins**), monthly event, Gold Rush every other weekend, hero every 12 weeks | Needs a dedicated content team |

That is a 12–18 month project for a small team **before** live-ops, and the live-ops plan alone would use the whole team.

### 5.1 Proposed MVP (public launch, "v1.0")

| Keep | Change for v1.0 | Cut to post-launch |
|---|---|---|
| Core combat: 5 buttons, auto-aim, dodge, 3 statuses (enemy-only knockback) | — | Click-to-move, Auto-Primary (playtest first) |
| **3 heroes** (Brann, Mox first, Vela last; Vela is the projectile-heaviest) | **4 skills per hero** (L1/L2/L4/L6). Skill 5–6, skill book, swapping and loadouts come later. | Skills 5–6, loadouts, Extra Loadout pass |
| Sparks | **1 Spark per skill (4) + 1 Trait Spark (L16)** = 5 picks per hero | Trait Sparks II/III |
| Levels | **Cap 25** (matches 2 biomes, ~3.7 h of play per `02` §4.2) | Raise to 50 with biomes 3–5 |
| Loot: 4 rarities, 6 slots, Power, auto-junk, bag + stash | **7 stats** (Skill Boost cut). **12 Legendaries** (2 per slot) | Shardbook, Empower Legendary, Rift Legendaries |
| Forge: Reforge only (L9) | — | Empower |
| World: hub, prologue | **2 biomes** (Glimmerwood, Coralcrest) × 3 zones, **5 room layouts per biome** (mirrored) | Biomes 3–5 as content drops (one per update) |
| Champions + 2 bosses | Champions reuse the biome boss arena | — |
| Endgame | **Rifts Tiers 1–10**, random of the 2 biomes, **3 Twists**, no Lives | Tiers 11+, Lives, more Twists |
| Daily: Bounties (L10), Welcome Gifts | — | Season Track (start with Season 1 after stability) |
| Social: friend invites, same-server Party Board, Quick Chat (6 lines) | One combined Rift leaderboard + season top 100 | Quick Play, mid-run join, Friends tab, Hall of Light, Show-off Stage |
| Shop: Supporter pass, stash tabs, 6–9 fixed cosmetics | — | Shard Pass, Starter Bundle, weekly rotation |
| Live-ops: kill switches + Gold Rush weekend toggle | — | Mini-events, Rift Race, holidays |

### 5.2 Sustainable live-ops cadence
- **Seasons every 10–12 weeks**, not 6. A season = 1 Twist, 2–3 Legendaries, +5 Rift tiers, a **20-step** track with **1** premium hero skin.
- **One content drop between seasons:** a biome *or* a hero, never both.
- Events: only the toggles that need no new art (Gold Rush, double Bounty rewards) until the core team is at least 4 people.

### 5.3 Revised build order (adds the risk spikes to `06` §23)
1. Scaffold, DataService, Remotes (as `06`).
2. **Week 1–2 spike:** entity system + 40 Swarmers + snapshot chunking on the reference phone, plus a Hub → Run → Hub teleport with ProfileStore. **Go/no-go gate.**
3. Camera, input, 1 hero (Brann), 4 skills, dodge.
4. Loot + bag + Power.
5. Prologue place + Glimmerwood zone 1-1 + Old Crackshell.
6. Closed playtest: "does a 10-year-old on a phone get it in 5 minutes?"
7. Only after that: hero 2–3, biome 2, Rifts, shop.

---

## 6. Things the docs got right (keep them)

- Server-authoritative everything, data-only enemies, 2D hit shapes, buffer snapshots, typed remotes, token-bucket rate limits.
- No trading, no paid randomness, Gold not sold. That removes most of the economy and exploit risk at once.
- A 40-enemy cap, pooled VFX, a 400-particle budget, a weekly perf gate on a real phone.
- ProfileStore with session locking, schema versioning and an idempotent `ProcessReceipt`.
- A Rojo, strict-Luau, data-first config structure, so designers can tune without touching code.

---

## Open questions

- **Prologue location:** accept a third place (an extra ~5–10 s teleport at minute ~10) to protect hub servers, or keep it in the hub with a hard cap of 6 parallel prologues?
- **Avatar vs custom hero mesh:** do players play their Roblox avatar dressed as a hero, or a custom low-poly hero? This decides rigs, cosmetics and emote work.
- **Launch level cap:** is a 2-biome / level-25 / Rift-10 launch acceptable to the Creative Director, with biomes 3–5 as content drops?
- **Team size:** how many engineers and artists are actually available? The MVP in §5.1 assumes 2–4 people.
- **Invite reward:** keep it after checking the current Roblox guidelines, or drop it to remove the policy risk entirely?
