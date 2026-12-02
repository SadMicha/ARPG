# Roadmap

> Status: v1 · Follows `GDD.md` §3 (launch scope). Durations assume a small team of **2–4 people** (1–2 engineers, 1 artist, 1 designer/generalist); confirm the team size in `DECISIONS.md`.
> Rule: a milestone is done only when its **exit check** passes. Nothing from a later milestone starts before the current exit check, except art pre-production.

```
Spike (wk 1-2) -> MVP (wk 3-10) -> Alpha (wk 11-22) -> Beta (wk 23-32) -> v3 Rebuild -> Launch -> Season 1 (+4-6 wk)
```

---

## 0. Go/no-go spike (weeks 1–2)

The two riskiest unknowns are tested before any gameplay work (`06` §23).

**Checklist**
- [ ] Rojo project with 3 place files (Prologue, Hub, Run), Wally, Selene, StyLua, `--!strict`, GitHub Actions CI.
- [ ] Bootstraps (`Main.server.luau`, `Main.client.luau`), `Net/Remotes.luau`, `Config/`, `Types.luau`.
- [ ] **EntityService + EntityRenderer:** 40 Swarmers (data records, steering, 10 Hz AI) drawn from a model pool.
- [ ] **Snapshot packing** into `buffer`, chunked ≤ 800 B, sent on an `UnreliableRemoteEvent`; unit test fails above 800 B.
- [ ] **DataService with ProfileStore:** load, session lock, "save soon", release before teleport.
- [ ] **Hub → Run → Hub** with `TeleportAsync` + reserved server + MemoryStore hand-off; whole-party return in one call; a forced teleport failure is retried.

**Exit check (go/no-go):** 40 moving enemies at **30 FPS on the reference mid phone**, no data loss across 20 Hub → Run → Hub round trips. If either fails, stop and re-plan before the MVP.

---

## 1. MVP: the smallest fun vertical slice (weeks 3–10)

**Goal:** prove that a new 10-year-old on a phone has fun and understands the game in 5 minutes.
**Content:** **1 hero (Brann), 1 zone (Sunfall Cove prologue: 2 rooms + arena), 1 boss (Old Crackshell), loot, onboarding.**

### Feature checklist
- [ ] Fixed 55° camera with 2 zoom presets.
- [ ] Touch controls (floating joystick, Attack/Skill/Skill/Super/Dodge buttons), PC (WASD, LMB, Q/E/R, Space), gamepad (RT, X/Y/B, A).
- [ ] Brann: Hammer Swing, Leap Slam, Anvil Drop, Spinning Storm + Dodge, auto-aim, cooldown sweeps.
- [ ] 2 archetypes on shared rigs: **Swarmer** (Crystal Crab) and **Brute**; Elite variant (purple crown nameplate, "Big").
- [ ] Red telegraphs (grow-fill), hit flash (color swap), white damage numbers + white crit "!", death bursts.
- [ ] Health, health orbs, Healing Fountain, respawn rules.
- [ ] Old Crackshell (2 attacks, 2 phases at 50%, tutorial assist).
- [ ] Loot: 6 slots, 4 rarities, 5 stats, Power, ▲/▼ labels, pickup by tap/walk, auto-sell Commons.
- [ ] Bag in Simple Mode (Equip only), hero viewport, compare card hiding Power on the first equip.
- [ ] Prologue script: hero statues (Brann playable, others "coming soon"), all prompts and ghost hints per device, dodge slow motion, scripted drops with "granted" flags, failsafes, levels 1–6.
- [ ] Save/load of hero, level, gear, Bag, tutorial flags. Portal at the end teleports to a **hub stub** (empty plaza + Map that replays the prologue arena as a test zone).
- [ ] Core SFX (hits, loot, telegraphs, UI) and 1 music track (Sunfall Cove) with Explore/Fight stems.
- [ ] FTUE analytics funnel.

### Roblox systems (build order)
1. `InputController` (`ContextActionService`, `UserInputService:GetLastInputType`) + `CameraController`.
2. `CombatService` (`UseSkill`, `Dodge`, 2D `Shapes2D` hit tests, server-ping rewind, rate limits) + `VFXController` pools.
3. `AIService` archetype state machines (Swarmer, Brute) + boss script support in `ZoneService`.
4. `LootService` (rolls, u32 item ids) + `InventoryService` (equip, auto-sell) + `StateEvents`/`CombatEvents` batching.
5. `ProgressionService` (XP, levels 1–6, `Config/UnlockLadder`).
6. HUD, Bag UI (`ScreenGui`, `UIScale`, safe-area insets, pooled grid, `ViewportFrame`).
7. `TutorialController` + prologue script mode in `ZoneService` (server `timeScale` for slow motion).
8. `AudioController` + `SoundGroup`s; `AnalyticsService` funnel events.
9. `AntiCheatService` basics: speed check, room bounds, token buckets.

### Exit check
- Closed playtest with 8–12 kids aged 9–14 (via guardians), mostly on phones: **≥ 80% beat Old Crackshell without help**, ≥ 70% can say "green arrow = better" and "red = move" afterwards.
- 30 FPS on the reference mid phone in the boss fight; join-to-fighting ≤ 30 s.

---

## 2. Alpha: the full first island with friends (weeks 11–22)

**Goal:** the real loop (hub → zone → hub) for 1–4 players through Glimmerwood, with the systems up to L16.

### Feature checklist
- [ ] **Mox** (4 skills, Gizmo Special, summons with budgets) and the hero picker with 2 heroes; second hero starts at L6.
- [ ] **Lumen Square hub:** 6 stations (Map, Hero, Stash, Board, Forge, Shop as dim placeholder), Prism + Show-off Stage area, Lumi, fixed camera, "Adventure!" button.
- [ ] **Glimmerwood:** 3 zones, 5 room layouts (mirroring + pack shuffle), bonus rooms (Treasure, Crystal Smash, Lantern Guard), golden trail.
- [ ] All **7 archetypes** on shared rigs with Glimmerwood skins; Elites with 1 modifier.
- [ ] Mini-bosses Bristleback and Puffcap Mother; boss **Old Thornhorn** (guaranteed first Legendary).
- [ ] **Sparks** (L8, L13, L16 Special Spark) with card UI, spark badges, free respec in the hub.
- [ ] **Forge Upgrade** (L9, first one free) + Sell + Sell junk + Lock; **Stash** (60 slots) with "Bag full → Stash".
- [ ] First **6 Legendaries** (universal + Brann/Mox ones), bad-luck meter, Legendary moment.
- [ ] **Party:** invites, same-server Party Board, Ready/countdown, scaling, per-player loot, revive rings, Quick Chat, whole-party return.
- [ ] **Daily Goals** (L10) on the Board.
- [ ] Unlock ladder L1–L16 complete with toasts, glows and Simple Mode first opens.
- [ ] Map UI (islands → zones, ⚡ ✓ / !), room map, minimap.
- [ ] Music: hub + Glimmerwood + shared boss theme.

### Roblox systems (build order)
1. `HubService` station framework (`CollectionService` tags, proximity checks), Hub place streaming setup.
2. Run place: `ZoneService` room flow, waves, atomic room streaming + `RequestStreamAroundAsync`.
3. Remaining `AIService` archetypes + summons in `EntityService` (summon caps, static turrets).
4. `PartyService` (same-server board, `SocialService:PromptGameInvite`, `PartyHandoff` MemoryStore, scaling).
5. `InventoryService` Forge/Stash/Lock; `ProgressionService` Sparks and respec.
6. `DailyService` (Daily Goals, UTC reset, 3-day banking).
7. Revive ring check in `CombatService` (no remote) + AFK rule (movement + skill input).
8. CI **budget test** (every Legendary × skill × Spark) and the worst-room bot load test.

### Exit check
- 4-player party (incl. 2 Mox) in the worst room: **30 FPS on the mid phone**, server ≤ 8 ms average, bandwidth ≤ 40 KB/s per player.
- Internal playtest: L1 → L16 in ~1.5 h solo; ≥ 3 of 4 testers can explain Sparks and the Forge in one sentence.
- Zero data loss in save-safety tests (kill mid-save, teleport during autosave, teleport failure, double join).

---

## 3. Beta: launch content complete (weeks 23–32)

**Goal:** everything in the launch scope exists, runs in public and earns its first data.

### Feature checklist
- [ ] **Vela** (4 skills, Star Count Special, projectile budgets) and her 2 Legendaries.
- [ ] **Coralcrest Shores:** 3 zones, 5 layouts, tide-pool hazard, 7 skins on the shared rigs, mini-bosses Sir Pinchington and Grand Puffer, boss **Queen Clatterclaw**, launch story ending scene.
- [ ] All **12 Legendaries**; level cap **25**; free Stash tab at L20.
- [ ] **Prism Climb:** crack on the Map, Floors 1–10, Crack Keepers (2 remixed bosses), 3 Twists (Big Ones, Zoomies, Popcorn), floor milestone cosmetics.
- [ ] **Leaderboard:** best Floor per player, top 100, Friends tab (online/party friends, ≤ 20 reads), minimum clear times.
- [ ] **Welcome Gifts** (L11), **Show-off Stage + Inspect**.
- [ ] **Shop** (L15): Supporter of the Light pass, Extra Stash Tabs, 6–9 cosmetics with previews; Premium nameplate perk.
- [ ] Settings complete (controls, display, accessibility incl. color-blind presets and glossary, loot), Battery Saver, English base text with Roblox auto-translation on (check that translated labels shrink instead of clipping).
- [ ] **LiveConfig** with kill switches and the Gold Rush / Double Goals toggles.
- [ ] Music: Coralcrest Shores (5 launch tracks total).
- [ ] Public **open Beta** with a "Beta" label; Founder nameplate for every Beta player.
- [ ] Beta additions (`GDD.md` §3.1): **Loot Sweep**, **Equip Best**, **Lumi's Lantern**, **Tomorrow's gift**.

### Roblox systems (build order)
1. Projectile spawn/end events (reliable) + client flight simulation for Vela; CombatEvents priority dropping.
2. Coralcrest biome kit + hazard; boss scripts.
3. Prism Climb in `ZoneService` (floor scaling, Twists from `Config/Twists`).
4. `OrderedDataStore` board (`ClimbBoard_S{season}`), cached reads, server-side clear validation.
5. `ShopService` (`MarketplaceService`, idempotent `ProcessReceipt`, `UserOwnsGamePassAsync`, `PromptGamePassPurchaseFinished`).
6. `LiveConfigService` (Roblox experience configs when available, else the `LiveConfig` DataStore key; 60 s refresh, `MessagingService` ping).
7. `PolicyService` checks.
8. CI step that strips/blocks debug remotes in public place builds.

### Exit check
- Beta KPIs: prologue completion ≥ 80%, **D1 ≥ 25%** (target 30%), crash-free sessions ≥ 99%, save errors < 0.1% of sessions.
- No open "pay to win" or "lost my items" reports.
- Maturity questionnaire filed; audio uploads complete within the monthly quotas.

---

## 3b. v3 Rebuild: early, mid and endgame (after Beta, before Launch)

**Goal:** the game has a real early / mid / endgame (`GDD.md` v3, `10-progression-redesign.md`), and every zone and the hub are rebuilt with the art pipeline. Each step ships to the open Beta on its own.

### Step 1: Foundation (biggest fun per effort)
- [ ] Fixed zone levels (1-1 = 6 … 2-3 = 24) replace "Zones grow with you"; party catch-up kept; ⚡ ✓ / ! on the Map unchanged.
- [ ] **Loot Rush:** loot piles per kill, magnet pickup, fountains for Elites/chests/bosses (sound build-up, shake, Legendary slow beat), Shiny Snatcher critter.
- [ ] **Orbs:** 4 orbs as save-file currency, drop tables per zone/Tier, Bag currency row, Forge **Craft** tab (L13).
- [ ] **Market** (L20): escrow listings (MemoryStore sorted map per orb + DataStore escrow), idempotent settlement, 5% fee, price band, caps, expiry returns, settlement log, kill switch.

### Step 2: Builds
- [ ] **Runes** (L14): 6 kinds, sockets per skill (1 at L14, 2 at L20), Hero-screen socket UI, budget test extended to Rune × skill × Spark.
- [ ] **Elements:** Burn / Chill / Shock statuses on entities; Shatter / Overload / Freeze combos with a first-time big icon.
- [ ] **Flow** (L17): HUD meter, buff at full, boss "stand-still punishers".
- [ ] **Weapon swap** (L18): second weapon slot, one Swap button (touch, key, pad), Swap Strike.

### Step 3: Endgame
- [ ] **Tiers** Normal → Torment V on every zone (`Config/Tiers`), Tier selector on the Map, per-zone Tier unlocks.
- [ ] Boss-only Legendaries (2 per boss, Tier 3+) and set pairs; zone signature drops.
- [ ] **Mastery** (after L25): Mastery bar, ~40-node board, free respec in the hub, hybrid-slot keystone.

### Step 4: Prism Rifts
- [ ] Rifts (5 rooms + Keeper), 1-of-3 relic picks, a danger modifier per room, Rift Shards and permanent unlocks.
- [ ] Prism Climb rebuilt as fixed-difficulty Rifts; Twists become Rift danger modifiers; leaderboard keyed to Climb floors.

### Alongside steps 1–4: world rebuild
- [ ] Every Glimmerwood and Coralcrest zone rebuilt with the art pipeline (prop kit, ground textures, lighting preset), more room layouts, one new danger per zone.
- [ ] Coralcrest prop kit and ground; the hub rebuilt last.

### Exit check
- Internal playtest: testers can name the three phases' new things in one sentence each; L1 → L16 still ~2.5 h and the first hour as easy as v2 (FTUE funnel unchanged or better).
- Market: zero duplication in a scripted stress test (parallel buys of one listing, server kill mid-settlement, cancel during purchase).
- Perf gate holds with Loot Rush fountains and 4-player Rifts (30 FPS on the mid phone, ≤ 400 particles).

---

## 4. Launch (weeks 33–36)

**Goal:** a stable, polished public release.

### Checklist
- [ ] Balance pass from Beta data (boss Health, drop rates, XP to cap ≈ 3.7 h, Legendary pace).
- [ ] Beta data-wipe decision executed (`DECISIONS.md`); Founder nameplates granted.
- [ ] Perf gate passed on **both** reference phones (Android + iPhone) and one console.
- [ ] Load test: full hub servers + 50 parallel Run servers; DataStore and MemoryStore error rates within budget.
- [ ] Purchase flow tested on mobile, PC and console; refunds/edge cases (duplicate receipts) verified.
- [ ] Experience page: icon, thumbnails, description (short, icon-first), age guidance.
- [ ] Analytics dashboards (FTUE funnel, D1/D7/D30, FPS and memory per device tier, Gold per hour).
- [ ] Launch week plan: free "Launch Lantern" emote toggle, daily hotfix window, kill switches tested.

### Roblox systems
- Soft-shutdown script (teleport players to the hub on updates, never mid-boss if avoidable).
- Monitoring of `DataStoreService` budgets and ProfileStore warnings in server logs.

### Exit check
- Week 1: crash-free ≥ 99%, D1 ≥ 30%, no data-loss incidents. Then Season 1 production gets the green light.

---

## 5. After launch (not part of v1.0)

| When | What | Notes |
|---|---|---|
| Launch + 4–6 weeks | **Season 1 "Lantern Tide":** Season Pass (20 steps, 1 premium skin, ownership check before prompt), Season bar (L12), 1 Twist, 2–3 Legendaries, Floors 11–15, leaderboard reset | Seasons then every 10–12 weeks |
| Mid Season 1 | **One content drop:** Sunspire Dunes (cap 35) **or** Nyra | Never both |
| Season 2 | Collection page (all Legendaries found), skills 5–6 + skill swap | One at a time |
| When players are enough | Cross-server Quick Play, joining runs between rooms | MemoryStore queue |
| Team ≥ 4 | Themed mini-events and holiday reskins | One event at a time |
| Maybe | Reforge (L30+), "Gift to party" (Common/Magic), Crews | Each needs an owner decision |
