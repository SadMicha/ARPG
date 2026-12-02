# 04 – World, Content & Endgame

> Owner: World & Content Designer · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md`, `01-combat-controls.md` (archetypes, boss rules, revive) and `02-heroes-progression.md` (levels, Power).
> Reference note: The world's *feel* (bright isometric zones, short loot-packed runs, a numbered climb as endgame) is inspired by Torchlight: Infinite. Every place, character, enemy, boss and story beat here is original. The endgame deliberately avoids genre-specific names such as "Rift" or "Guardian".
> Unlock levels are owned by `05-onboarding-ux.md` §3 (master ladder). The prologue (Sunfall Cove) is specified in `05` §2.

---

## 0. The whole world in 7 sentences

| System | One sentence (for a 10-year-old) |
|---|---|
| **Lumen Square (hub)** | The safe town where you get ready, show off and pick where to go. |
| **Map** | Tap an island, then a zone; beat a zone to unlock the next one. |
| **Zones** | A short run of a few rooms with a boss at the end, about 10 minutes long. |
| **Story** | Lumi, your guide, tells you in one line why each zone needs saving. |
| **Daily Goals** | Finish 3 small goals a day for bonus loot. |
| **Party** | Play with up to 3 friends, and everyone gets their own loot. |
| **Prism Climb (endgame)** | After the story, climb numbered floors that get harder and drop better loot. |

Seasons and events are a **calendar**, not systems: they add rewards to things players already know. Seasons start after launch (§9).

---

## 1. World structure at a glance

```
Sunfall Cove (prologue, own place, ~7 min, L1-6)  --teleport-->  Lumen Square (hub)
                                                                      |
                                                                     Map
                                         +----------------------------+----------------------------+
                                         | Island 1: Glimmerwood      | Island 2: Coralcrest Shores|
                                         | L6-16, 3 zones             | L15-25, 3 zones            |
                                         +----------------------------+----------------------------+
                                                                      |
                                   Story complete -> a glowing crack on the Map: Prism Climb (Floors 1-10)

Post-launch islands (one per content drop): Sunspire Dunes, Frostbloom Peaks, Prism Heart.
```

- **Launch content:** prologue, hub, **2 biomes × 3 zones = 6 zones**, 4 mini-bosses, 2 bosses, Prism Climb Floors 1–10.
- **Linear:** zones unlock in one chain (1-1 → 1-2 → 1-3 → 2-1 …). No branching, no hidden zones.
- **Unlock rule:** beat a zone's last fight to unlock the next zone. Level is never a hard gate; the zone just shows **⚡ recommended** with a green ✓ or an orange **!**.

---

## 2. Lumen Square (the hub)

**One sentence:** The safe town where you get ready, show off and pick where to go.

### 2.1 Layout rules
- **Small:** ≤ 15 seconds' walk from the spawn to any station. One round plaza, stations around the edge like a clock face.
- **Center:** the broken **Prism** floats above the **Show-off Stage** (`07` §3.3). The Prism lights up a little more each time you beat a biome boss. Progress without text.
- **No combat, no PvP.** Emotes, the stage and Inspect are what players do there.
- **Server size:** 24 players. Parties returning from a run arrive **together** (one `TeleportAsync` for the whole party).
- **Camera:** fixed, same as in zones. No rotation.
- **Art:** golden-hour plaza, cream stone with teal roofs, ≤ 40 unique meshes.

### 2.2 Stations (6, never more)

| # | Station | What it does (one line) | Unlocks (ladder) |
|---|---|---|---|
| 1 | **Map** | Pick an island and a zone, then go. Lumi stands here. | L6 (hub arrival) |
| 2 | **Hero** | Switch hero, see your skills, pick and change Sparks. | L6 |
| 3 | **Stash** | A big chest that stores items for all your heroes. | L6 (no prompt) |
| 4 | **Board** | Make or join a party; from L10 also your Daily Goals. | L7 (Party), L10 (Daily Goals tab) |
| 5 | **Forge** | Spend Gold to make an item stronger (`03` §7). | L9 |
| 6 | **Shop** | Looks for Gold or Robux, never strength (`07` §4). | L15 |

- At first arrival (L6) three stations are lit (Map, Hero, Stash) and **exactly three are dim** with a padlock and a level number (Board, Forge, Shop). Nothing else is locked or glowing.
- **One named character:** **Lumi**, the guide, at the Map. Station keepers (a smith, a tailor, a sleepy treasure cat on the Stash) are friendly but **unnamed**.
- Each station unlock: one sky beam + one bouncing arrow, never two on the same level.
- Prism Climb is **not a station**; it appears on the Map.

### 2.3 Hub traffic
- Coming back from a zone, you spawn next to the Map with new loot already in your Bag.
- Every zone ends with two portals: **Hub** and **Next Zone** (fewer loading screens on mobile).

---

## 3. Biomes and zones

**Rule for every biome:** 1 dominant hue + 1 accent, 1 enemy family (7 archetype skins on shared rigs), 1 hazard, 2 mini-bosses and 1 boss.

No lava or fire biome (red/orange belong to danger). No biome uses cyan or full-saturation green as its dominant color.

### 3.1 Biome overview

| # | Biome | Levels | Palette | Mood in one line | Enemy family | Hazard | Status |
|---|---|---|---|---|---|---|---|
| 1 | **Glimmerwood** | 6–16 | Emerald + gold | A giant glowing forest with lantern mushrooms. | **Bramblekin** (grumpy forest critters) | None (the learning biome) | **Launch** |
| 2 | **Coralcrest Shores** | 15–25 | Coral pink + sunny sand | Beaches and tide pools with giant shells. | **Shellfolk** (crabs, urchins, puffers) | Tide pools: Slow while you stand in them | **Launch** |
| 3 | Sunspire Dunes | 25–35 | Sand gold + violet | Floating ruins over rolling dunes. | Dune Tinkers (brass clockwork bugs) | Sand vents: red ring, then a puff that Slows | Post-launch |
| 4 | Frostbloom Peaks | 35–45 | Periwinkle + blossom pink | Snowy mountains with pink ice flowers. | Snowpuffs (fluffy yetis, penguins) | Rolling snowballs in red lanes | Post-launch |
| 5 | Prism Heart | 45–50 | Violet + magenta | The crater where the Prism shattered. | Glassborn (living crystal toys) | Crystal beams: slow red lines to step over | Post-launch |

Hazards only reuse known rules (Slow, red telegraphs). **No hazard ever moves the player.**

### 3.2 Launch zones (6)

| Zone | Name | Base level | Ends with |
|---|---|---|---|
| 1-1 | Lanternroot Path | 6 | Mini-boss: **Bristleback** (Charger boar, *Big*) |
| 1-2 | Mosslight Hollow | 9 | Mini-boss: **Puffcap Mother** (Spawner mushroom, *Fast spawns*) |
| 1-3 | Thornhorn Glade | 12 | **Boss: Old Thornhorn** |
| 2-1 | Pebblewash Beach | 15 | Mini-boss: **Sir Pinchington** (Brute crab, *Shielded*) |
| 2-2 | Bubblereef Caves | 18 | Mini-boss: **Grand Puffer** (Bomber, *Splits on death*) |
| 2-3 | Clatterclaw Lagoon | 21 | **Boss: Queen Clatterclaw** |

**Mini-bosses** are an existing biome enemy, scaled ×2, with a name, 1 modifier and 3 attacks, fought for **45–60 s** in the biome's boss arena (re-dressed). They give every zone a "boss moment" for little production cost.

### 3.3 Archetype introduction (matches `01` §11)

All 7 archetypes appear in **Glimmerwood**, so later biomes add new looks, not new rules. Each skin keeps the archetype's **body plan** so it fits the shared rig.

| Archetype (body plan) | First seen | Glimmerwood skin | Coralcrest skin |
|---|---|---|---|
| Swarmer (6-legged critter) | Prologue | Acorn beetles | Hermit crabs |
| Brute (big biped) | Prologue | Stump golem | Rock-shell crab-knight |
| Shooter (rooted turret) | 1-1 | Seed-spitter flower | Coral cannon polyp |
| Charger (four-legged rusher) | 1-1 | Bristle boar | Sand-shell tortoise |
| Bomber (round roller) | 1-2 | Pop-pod beetle | Puffer urchin |
| Support (floating lantern) | 1-2 | Firefly lantern-keeper | Jelly lantern |
| Spawner (static nest) | 1-3 | Hollow log nest | Coral nest |

- Per biome: 7 skins (≤ 1.5k tris), dark desaturated bodies, glowing magenta weak spots.
- Elite modifiers: max 1 at launch.
- When beaten, enemies **pop back into cute normal animals** and run away (tone: friendly).

### 3.4 Zone scaling ("Zones grow with you")

> **Superseded by v3** (`10` §1.1): zones have fixed levels; party catch-up stays.

**Player-facing rule:** "Zones grow with you." The only thing shown is **⚡ recommended** with ✓ or !.

Internal tuning (never shown in UI or tooltips):
- Zone level = the party's highest level, clamped between the zone's base level and the biome cap (Glimmerwood **16**, Coralcrest **25**).
- Lower-level party members are raised to the zone's base Health and skill damage for the run, and earn XP and loot at **their own level**.

### 3.5 Zone run structure (8–12 minutes)

**One sentence:** Follow the golden path through a few rooms, beat the boss and grab your loot.

```
Entrance (Healing Fountain) -> Fight -> Fight -> [Bonus room, 50%] -> Elite room -> Mini-boss/Boss -> Loot fountain + 2 portals
       (0:00)                  (~2 min) (~2 min)     (~1 min)           (~2 min)        (1-2 min)            (0:30)
```

| Room type | What happens | Frequency |
|---|---|---|
| **Fight** | 2–3 waves, 15–25 enemies in total; the door opens when the room is clear. | 2 per zone |
| **Bonus** | One of: **Treasure** (a chest, no enemies), **Crystal Smash** (break 3 crystals in 20 s for Gold) or **Lantern Guard** (stand in the circle for 20 s while enemies attack). | 50% chance |
| **Elite** | 1–2 Elites (crown) plus a normal pack. Guaranteed Magic+ drop. | 1 per zone |
| **Mini-boss / Boss** | Arena fight (`01` §13), a Healing Fountain at the door. | 1 per zone |
| **Loot fountain** | The last loot sprays out, then 2 portals: **Hub** and **Next Zone**. | 1 per zone |

- **Rooms are linear.** A soft **golden trail** on the floor always points to the next door. No mazes, keys or backtracking.
- **Replay variety:** **5 hand-made room layouts per biome**; each run picks 3–4, mirrors some and shuffles packs. Arenas are fixed.
- **Quitting** mid-zone keeps every item and all XP; you restart the zone next time.
- **Performance:** rooms ≤ 70 × 70 studs, streamed as atomic models; **≤ 40 active enemies per run server**.

---

## 4. Bosses

All bosses follow `01` §13. Each gets a 2-second name card on entry (no cutscene). Model ≤ 8k tris.

| Boss | Where | Look | Signature gimmick (one sentence) | What it teaches |
|---|---|---|---|---|
| **Old Crackshell** | Prologue | A giant crab with a crystal shell | "Dodge its shell drop, then hit the glowing crack." (tutorial: 2 phases, no new attack) | Big telegraphs, boss bar |
| **Old Thornhorn** | Glimmerwood | A huge mossy stag with glowing gold antlers | "Dodge its charge so it crashes into a crystal rock and gets dizzy." | Dodging creates openings |
| **Queen Clatterclaw** | Coralcrest | A giant crab queen with a shell castle on her back | "When the tide rises, stand on the sandbars." | Reading safe ground |
| *Post-launch* | Sunspire / Frostbloom / Prism Heart | The Hourglass Colossus · Granny Avalanche · The Splintered Warden | (designed in v1, kept for their biomes) | — |

- **Shape over color:** gimmick cues always use a shape or icon too (sandbar outlines, the crack).
- **First kill:** a guaranteed Rare (Old Thornhorn: a guaranteed **Legendary**), the hub Prism lights up, the next island unlocks.
- **Co-op:** target-based attacks pick a random living player.

---

## 5. Story, told lightly

**One sentence:** Lumi, your guide, tells you in one line why each zone needs saving.

- **Premise:** the Prism shattered, its shards made animals grumpy, and you (a Shardbearer) bonk them back to normal and collect the light.
- **Delivery, in order:**
  1. **Pictures, not text:** each biome's sky and the hub Prism brighten when its boss falls.
  2. **One-line barks:** **Lumi** (the only named guide) says one line (≤ 12 words, chirp audio + portrait) before each zone, e.g. *"The crabs are grumpy. Find out why!"*
  3. **Boss name card:** 2 seconds, name + funny subtitle ("Queen Clatterclaw – Ruler of Very Loud Shells").
  4. **Launch ending:** after Queen Clatterclaw, a 15-second wordless scene: the Prism glows brighter, then a dark **crack** opens in the sky. It appears on the Map as **Prism Climb**.
- **Quest tracker:** one line top-left, e.g. **"Story: Heal Glimmerwood (2/3)"**. No choices, no dialogue trees.
- Every line can be skipped by moving. The game is fully playable with all text ignored.

---

## 6. Daily Goals

**One sentence:** Finish 3 small goals a day for bonus loot.

- **Unlocks:** L10, as a tab on the **Board** in the hub.
- **3 goals per day**, refreshed at 00:00 UTC; all 3 fit in one 30-minute session.
- **Goals are things you already do:** "Beat 2 bosses or mini-bosses", "Defeat 60 Swarmers", "Open 3 chests", "Clear a Bonus room", "Upgrade an item at the Forge".
- **No goal ever needs a friend.** Party play only speeds them up.
- **Reward:** each goal gives Gold + a guaranteed Magic item; finishing all 3 opens a **bonus chest** with a guaranteed Rare.
- Unfinished goals **stay for up to 3 days** (max 9 waiting) and are shown as "3 new", never with a timer.
- **No rerolls**, and nothing about goals is ever sold.
- After the story, 1 of the 3 goals may be a Prism Climb goal ("Clear any floor").

---

## 7. Co-op parties

**One sentence:** Play with up to 3 friends, and everyone gets their own loot.

### 7.1 Party basics
| Rule | Value |
|---|---|
| Party size | **1–4 players** |
| Who picks the zone | The party leader (flag icon on the portrait; crowns are only for Elites). Members tap "Ready". |
| Starting a run | Everyone teleports together once all are Ready, or after a 10 s countdown by the leader. |
| Joining a run in progress | **Not at launch.** |
| Leaving | You go to the hub with **all your loot and XP**; the run goes on for the others. |
| Coming back | The whole party returns to the **same hub server** in one teleport. |
| AFK | No **movement or skill input** for 90 s: "Still there?" After 120 s: sent to the hub, keeping all loot. |

### 7.2 Finding a party (launch: 2 ways, both one tap)
1. **Invite a friend:** Roblox friends from the Party panel (`SocialService:PromptGameInvite`).
2. **Party Board (hub):** shows open parties **on this hub server**, with their zone, heroes and a "Join" button.

Map buttons: **Play** from L6; **Play with Friends** is added at L7. Cross-server Quick Play is post-launch.

Communication: Roblox chat rules + **Quick Chat** (6 pre-written lines, `07` §3.2).

### 7.3 Scaling (party size n = 1–4)

| What | Formula | Example with 4 players |
|---|---|---|
| Enemy Health | × (1 + 0.7 × (n − 1)) | ×3.1 |
| Mini-boss / boss Health | × (1 + 0.8 × (n − 1)) | ×3.4 |
| Enemy damage | unchanged | ×1 |
| Enemies per wave | +15% per extra player, **capped at 40 active**; extras arrive as an extra wave | ~+45% |
| Loot | Rolled **per player** at the full solo rate | each player gets a full solo share |
| Gold | Each player gets their own | — |
| XP | Party bonus (+10% per extra member, max +30%, `02` §4.2) | +30% |

Health scales a little less than 1× per player, so parties clear slightly faster than solo (*Better Together*).

### 7.4 Loot rules
- **All gear and health orbs are per player.** Nobody can take your drops.
- No trading or gifting at launch (`03` §9).

---

## 8. Endgame: Prism Climb

> **Changed by v3** (`10` §5): Tiers are the main endgame; the Climb is a fixed-difficulty Prism Rift ladder that unlocks after the first Hard clear. Floors, scaling and the leaderboard below still apply.

**One sentence:** After the story, climb numbered floors that get harder and drop better loot.

### 8.1 Unlock and entry
- **Unlocks** when Queen Clatterclaw falls (about L22–25). A glowing crack appears on the Map with Lumi's line: **"The crack is open. Climb!"**
- **Entry is free and unlimited.** No keys, stamina or tokens.
- Tap the crack → your highest unlocked **Floor** is pre-selected; arrows change it. ⚡ recommended with ✓ / ! as usual.

### 8.2 A climb (6–8 minutes)
```
Crack entrance -> 4 dense rooms (random launch biome, more Elites) -> Crack Keeper -> Loot fountain -> Hub / Next Floor
```
- Rooms reuse the zone layouts (no new art at launch).
- **Crack Keeper:** one of the two launch bosses, remixed with **+1 attack** and a purple crack tint. Gets faster after 3 min.
- **Clear a Floor to unlock the next.** No timer needed to progress.

### 8.3 Floors and difficulty
| Item | Rule |
|---|---|
| Floors at launch | **1–10** (+5 per season after launch) |
| Enemy Health and damage | × (1 + 0.15 × (Floor − 1)), on top of level 25. Floor 10 ≈ ×2.35 |
| Loot | Item level 25; drop count and Legendary chance rise per floor (`03` §5) |
| Lives | **None.** Same respawn rules as zones (`01` §9). |
| Milestone rewards | Floors 5 and 10 each give a one-time **cosmetic** (portal frame, "Climber" title) |

### 8.4 Twists (the only modifier system)
**One sentence:** From Floor 4, each climb shows one big icon that changes the rules a little.

- Exactly **1 Twist per climb**, a big icon + ≤ 4 words before entering. No stacking.
- **3 Twists at launch:**

| Twist | What it does | Loot bonus |
|---|---|---|
| **Big Ones** | Fewer enemies, but all are big and tough. | +15% |
| **Zoomies** | Everything (you too) moves 25% faster. | +10% |
| **Popcorn** | Every enemy pops a small red circle when it dies. | +15% |

- Post-launch candidates: *Elite Parade* (only with the Prismcatch 10 s rule in place), *Glass Party*, *Tiny Keepers*, *Laser Sweep* (Prism Heart beams; renamed so it never clashes with "Floor").

### 8.5 Leaderboard
- **One board**, keyed by player: **best Floor cleared (any party size)**, tie-break by clear time. Top 100 shown, plus a **Friends** tab that only reads friends who are online on your server or in your party (max 20 reads, cached 5 min).
- Resets each season (before Season 1: never). Top 100 at season end get a cosmetic badge.
- A clear counts only if it took longer than the **minimum clear time for that Floor**, and the AFK rule (movement + skill input) was never triggered. The server records tier, party and time for every clear (`06` §20).

### 8.6 Why this endgame stays simple
It reuses the same rooms, enemies and bosses. The only new things are the **Floor number** and **one Twist icon**. No map-crafting, keys, atlases or endgame skill trees.

---

## 9. Seasons and events (post-launch cadence)

**One sentence:** Every season adds a new Twist, new Legendaries and new looks, and your heroes always stay yours.

### 9.1 Season (every 10–12 weeks, starting after launch is stable)
| Each season adds | Example (Season 1: "Lantern Tide") |
|---|---|
| 1 seasonal Twist | *Lantern Tide*: lanterns float in each room; popping one helps the party for 10 s. |
| 2–3 Legendaries | Built around the Twist. |
| +5 Prism Climb floors | Floors 11–15. |
| A **Season Pass** with **20 steps** | Free lane for everyone + an optional paid lane with **1 premium hero skin** (`07` §2.4). |
| Leaderboard reset | — |

- **Heroes, levels, items and Stash never reset.** No seasonal characters.

### 9.2 Content drops
- **One content drop between seasons:** a new biome (Sunspire Dunes first, raising the level cap by 10) **or** a new hero (Nyra), never both.

### 9.3 Events
- Until the team has at least 4 people, **only art-free toggle events**: *Gold Rush Weekend* (+50% Gold) and *Double Goals* (Daily Goals give double rewards). Each is one hub banner of ≤ 8 words.
- No event currency, no new controls, no new systems. Themed mini-events and holiday reskins come later, one at a time.

---

## 10. Onboarding hooks (wording; placement owned by `05` §3)

| When | World moment | Prompt (≤ 8 words) |
|---|---|---|
| ~7 min, hub arrival | The Map glows; a golden trail leads to it. | "Tap the Map to adventure!" |
| First Map | Only Glimmerwood is lit; tapping it shows zone 1-1 lit. | "Tap the glowing zone!" |
| Zone 1-1 | Golden floor trail points to the door. | "Follow the golden path!" |
| L7 | The Board lights up. | "Play with friends here!" |
| L10 | Daily Goals tab on the Board. | "Daily Goals = bonus loot!" |
| Story complete | The crack opens on the Map. | "The crack is open. Climb!" |

---

## 11. Roblox realities (full spec in `06` §14–§20)

- **Places:** **Prologue** (start place, 1 player), **Hub** (24 players), **Run** (reserved server per party, 1–4 players) for zones and Prism Climb.
- **Server-authoritative:** room clear, boss kill, zone unlock, Floor unlock, Daily Goal progress and loot rolls are decided by the server. The client only asks "start zone X / Floor Y", validated against saved unlocks.
- **Saves:** ProfileStore owns saving; room clears and boss kills only mark the profile "save soon". Forced saves only on purchase, teleport and shutdown.
- **Monetization fit:** nothing in the world is gated behind Robux.

---

## 12. Production scope (launch)

| Content | Launch count | Reuse trick |
|---|---|---|
| Biomes | 2 (+ prologue cove) | Modular kit per biome (≤ 40 meshes) |
| Room layouts | **5 per biome = 10** (+ 2 prologue rooms) | Mirroring + pack shuffle; Prism Climb reuses them |
| Boss arenas | 2 (+1 prologue) | Mini-bosses use their biome's arena, re-dressed |
| Enemy rigs | **7** (one per archetype) | Biome skins are meshes on the same bones |
| Enemy skins | 7 per biome = 14 (+ prologue reuses Glimmerwood/Coralcrest skins) | — |
| Mini-bosses | 4 | Scaled-up skins + 1 modifier |
| Bosses | 3 (incl. Old Crackshell) | Crack Keepers = launch bosses + 1 attack |
| Named characters | 1 (Lumi) | Station keepers are unnamed idle NPCs |

Build order and milestones: see `ROADMAP.md`.

---

## 13. Simplicity check

| Contract rule | How this doc respects it |
|---|---|
| One sentence per system | §0; seasons and events are a calendar |
| One gameplay currency | No keys, tokens or event coins |
| Better is obvious | Zones and Floors show ⚡ recommended with ✓ / ! |
| No mandatory reading | Pictures + 1 skippable line; prompts ≤ 8 words |
| No pay-to-win | Nothing in the world, Prism Climb or Daily Goals is sold |
| Mobile first | ≤ 40 enemies per run server, small rooms, streaming, no typing needed |
| Gradual unlocks | Links to the master ladder (`05` §3) |

**Deliberately cut:** branching story, dialogue trees, keys/map-crafting, lives, stacked modifiers, seasonal resets, event currencies, open world, PvP, housing, Quick Play and mid-run joining (launch), Hall of Light, Rift Race.

---

## Open questions

- **Is 6 zones + Prism Climb Floors 1–10 enough content for launch** (~4 h to the cap plus endgame)? Recommended yes, with Season 1 following within 4–6 weeks (`DECISIONS.md`).
- **First content drop:** Sunspire Dunes (more levels) or Nyra (a support hero)? (`DECISIONS.md`)
- Should **Prism Climb** ever add lives above Floor 15, or stay penalty-free forever?
