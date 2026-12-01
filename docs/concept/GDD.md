# Shardfall – Game Design Document

> **Single source of truth.** Status: v3 (2026-12-01: progression, build depth and endgame redesign, detail in `10-progression-redesign.md`) · Platform: Roblox (mobile, PC, console) · Working title pending a name check (`DECISIONS.md`).
> Inspired by the bright, stylized look and fast, loot-driven isometric combat of Torchlight: Infinite, as **feel and style only**. Every name, hero, world, enemy, item, sound and UI is original. No Torchlight: Infinite-specific terms are used, not even as placeholders.
> When this file and an area doc disagree, this file wins and the area doc gets fixed.

---

## 1. The game in one page

**Pitch.** A bright, low-poly action RPG where you and up to 3 friends smash grumpy toy-like monsters into showers of glowing loot, and every 10 minutes your hero looks and feels stronger. One tap to start, playable on any device.

**Lore in one line.** The sky-crystal Prism shattered and its shards made the animals grumpy; you bonk them back to normal and light the world up again.

**The loop.** Fight → grab loot → get stronger → go somewhere harder.

**Three phases** (`10` §1): **Early** "Grab everything" (L1–16, ~2.5 h) · **Mid** "Make it mine" (L15–25, ~3.5 h) · **End** "Push and farm" (Tiers, Rifts, Mastery). The first hour is as simple as v2; every deeper system arrives on its own level with one Lumi line.

| | |
|---|---|
| **Who** | Roblox players aged 9–16 (mobile first, ~60%), plus older ARPG fans |
| **Session** | 8–12 min per zone, 20–40 min per session |
| **Controls** | 5 buttons: **Attack, Skill, Skill, Super, Dodge** + a joystick; a 6th **Swap** button from L18 |
| **Heroes** | 3 at launch: **Brann** (hammer bruiser), **Mox** (robot-buddy tinkerer), **Vela** (star-crossbow sharpshooter). Each has 4 skills and 1 **Special** |
| **Growth** | Levels 1–25 + **Mastery** levels after that, + gear. One number shows strength: **⚡ Power** |
| **Loot** | **Loot Rush**: piles and fountains of loot. 6 slots (+ a second weapon at L18), 4 rarities, 5 stats, green ▲ = better, junk turns into Gold. **Orbs** craft gear and trade on the **Market** |
| **Choices** | **Spark** cards (1 of 2 per skill), **Runes** in skills, **Fire / Frost / Storm** combos, weapon swap, a **hybrid** skill slot |
| **World** | Prologue **Sunfall Cove** → hub **Lumen Square** → 2 islands (**Glimmerwood**, **Coralcrest Shores**) × 3 zones, each zone a fixed level and one new danger |
| **Endgame** | **Tiers** (Normal → Torment V) on every zone, **Prism Rifts** (roguelite runs with relics) and the **Prism Climb** leaderboard built on them |
| **Together** | Parties of up to 4; loot is per player, so nobody steals anything |
| **Daily** | 3 **Daily Goals**; **Welcome Gifts** for the first 7 play days |
| **Money** | Robux buys looks, Stash space and a Supporter pass. Never strength, never random boxes |
| **Look** | "A toy box at golden hour": chunky low-poly, flat colors, glowing gameplay colors, fixed 55° camera |

**First 5 minutes.** Pick a hero statue → "Hold to attack!" on 3 Crystal Crabs → a blue weapon drops with ▲ +40 → "Equip it!" → a red circle freezes time → "Red means move! Tap Dodge!" → new skill → a crowned Elite drops a yellow Rare → boss Old Crackshell. No reading needed; about 14 prompts of ≤ 8 words in 15 minutes.

**The five promises (pillars + contract, `00-vision.md`).** Fighting within 30 s · better loot is obvious in 1 s · danger is always readable on a phone · friends never cost you anything · every system fits in one sentence.

---

## 2. Every system in one sentence

| # | System | One sentence | Details |
|---|---|---|---|
| 1 | Controls | Move with one thumb, attack with the other, roll out of the red. | `01` §2–§10 |
| 2 | Heroes | Pick one of 3 heroes; each has its own style and one Special trick. | `02` §1 |
| 3 | Skills | Each hero has 4 skills, one for each button. | `02` §2 |
| 4 | Sparks | Some levels give you a card: pick 1 of 2 upgrades for a skill or your Special. | `02` §3 |
| 5 | Levels & Power | Beat monsters to level up, and ⚡ Power shows how strong you are. | `02` §4 |
| 6 | Loot | A green ▲ means better, junk turns into Gold by itself, and a cleared room sends your loot to you. | `03` §2–§5, §3.1 below |
| 7 | Legendaries | Orange items have one special power that changes how one thing works. | `03` §4 |
| 8 | Bag & Stash | Your Bag holds 30 items, and the Stash in the hub holds the rest; **Equip Best** wears every ▲ in one tap. | `03` §6, §3.1 below |
| 9 | Forge | Spend Gold to make an item stronger. | `03` §7 |
| 10 | Hub | The safe town where you get ready, show off and pick where to go. | `04` §2 |
| 11 | Map & Zones | Tap an island, pick a zone, follow the golden path and beat the boss. | `04` §3 |
| 12 | Daily Goals | Finish 3 small goals a day for bonus loot. | `04` §6 |
| 13 | Party | Play with up to 3 friends, and everyone gets their own loot. | `04` §7 |
| 14 | Prism Climb | After the story, climb numbered floors that get harder and drop better loot. | `04` §8 |
| 15 | Welcome Gifts | Come back each day of your first week for a free gift; you can already see tomorrow's. | `07` §2.3, §3.1 below |
| 16 | Show-off Stage | Stand on the stage in the hub so everyone can see your hero. | `07` §3.3 |
| 17 | Shop | Robux buys looks and storage, never strength. | `07` §4 |
| 18 | Season Pass *(Season 1)* | Playing fills a bar, and every step gives you a cool look. | `07` §2.4 |
| 19 | Loot Rush | Enemies burst into piles of loot, and big moments explode into fountains. | `10` §2 |
| 20 | Orbs | Rare glowing orbs change your gear at the Forge: reroll it, add a stat or make it rarer. | `10` §3 |
| 21 | Market | Put Orbs up for Gold, or buy other players' Orbs, safely at the Forge. | `10` §3.1 |
| 22 | Runes & elements | Put a Rune into a skill to change how it works; Fire, Frost and Storm mix into combos. | `10` §4.1–4.2 |
| 23 | Flow | Keep moving and fighting to fill your Flow; full Flow makes you faster and stronger. | `10` §4.3 |
| 24 | Weapon swap | Carry two weapons and swap mid-fight; the first hit after a swap is a Swap Strike. | `10` §4.4 |
| 25 | Tiers | After the story, every zone can be played harder for better loot, up to Torment V. | `10` §5.1 |
| 26 | Mastery | After max level, every level gives a Mastery point, including a slot for another hero's skill. | `10` §5.2 |
| 27 | Prism Rifts | A short run where you pick a relic after every room and the danger keeps rising. | `10` §5.3 |

Systems 19–27 are the v3 redesign (`10`). Prism Climb (14) is now a fixed-difficulty Rift ladder; "Zones grow with you" is replaced by fixed zone levels (`10` §1.1).

**Guided tutorial moments in the whole game: 3** (first equip, first dodge, first Spark card). Everything else is a glow, a pulse or a golden trail.

---

## 3. Launch scope (v1.0)

| Area | At launch | After launch |
|---|---|---|
| Heroes | Brann, Mox, Vela; 4 skills each | Skills 5–6 + skill swapping; Nyra (support) |
| Sparks | 4 skill Sparks + 1 Special Spark (L16) per hero | More with new skills |
| Levels | Cap **25**, then **Mastery** levels (board ~40 nodes, hybrid slot) | +10 per new biome (target 50) |
| World | Prologue + hub + **2 biomes × 3 zones**, 5 room layouts per biome | Sunspire Dunes, Frostbloom Peaks, Prism Heart (one per content drop) |
| Bosses | Old Crackshell (prologue), Old Thornhorn, Queen Clatterclaw + 4 mini-bosses | One boss per new biome |
| Loot | 4 rarities, 5 stats, **12 Legendaries** | 2–3 Legendaries per season; Collection page (Season 2) |
| Forge | **Upgrade** + Sell, **Craft** with 4 Orbs (Swirl, Star, Bloom, Prism), **Market** (Orbs for Gold) | More orbs |
| Builds | **Runes** (6 kinds, 1–2 sockets per skill), **Fire / Frost / Storm** + 3 combos, **Flow**, **weapon swap** | More runes and combos |
| Endgame | **Tiers** Normal → Torment V, boss-only Legendaries + set pairs, **Prism Rifts** (relics, Rift Shards), **Prism Climb Floors 1–10** on Rifts, 1 leaderboard | +5 Floors, relics and Tiers per season |
| Social | Friend invites, same-server Party Board, Quick Chat, Show-off Stage + Inspect | Cross-server Quick Play, mid-run join |
| Retention | Daily Goals, Welcome Gifts | Season Pass from Season 1 (4–6 weeks after launch) |
| Shop | Supporter pass, Stash tabs, 6–9 fixed cosmetics | Season Pass, rotation, bundle |
| Live-ops | Art-free toggles (Gold Rush, Double Goals), kill switches | Seasons every 10–12 weeks; mini-events once the team has ≥ 4 people |

### 3.1 Beta additions (design team, 2026-11-30; overrule in `DECISIONS.md` §F)

Small upgrades to existing systems, aimed at young mobile players. None adds a new menu, currency or word except "Equip Best" and "Lantern".

| Addition | One sentence | Rules |
|---|---|---|
| **Loot Sweep** (Loot) | When a room is clear, your loot flies to you. | Server-side: every item that dropped for you in that room and is still on the ground goes to your Bag (junk still auto-sells). Bag full → the item stays on the ground with the "Bag full" bubble. Not in the prologue before the first equip beat (the player must walk to that first drop). Never takes another player's loot (loot is per player anyway). |
| **Equip Best** (Bag) | One tap wears your best gear. | A Bag button that equips the highest-Power item per slot for the current hero. It appears only after the player's first manual equip (the guided moment stays). It never swaps out an equipped Legendary. Same validation as Equip. |
| **Lumi's Lantern** (Bosses) | Lose to a story boss twice and Lumi lends you a lantern for the next try. | After 2 party wipes in a row on the same story boss or mini-boss, the next attempt gives every party member +25% max Health and +15% Damage, shown as a lantern icon on the HUD and a one-line Lumi bubble. Resets on a win. **Never in Prism Climb** (leaderboard fairness). Tracked per player in the save. |
| **Tomorrow's gift** (Welcome Gifts) | You can see tomorrow's gift before you leave. | The Welcome Gifts card shows tomorrow's gift as a silhouette with "Tomorrow!". No timers, no push. |
| **Founder** (Beta) | Everyone who plays the Beta keeps a Founder nameplate. | Granted on any Beta login (`DECISIONS.md` C1); survives the launch wipe. |

Milestones and build order: **`ROADMAP.md`**.

---

## 4. Unlock ladder (summary; master copy in `05` §3)

| Level | The one new thing |
|---|---|
| 1 | Move, Attack, Dodge, pickup, equip |
| 2 | Skill |
| 4 | Second Skill |
| 6 | Super → boss → Hub + Map (+ Hero station, Stash chest) |
| 7 | Party (Board, "Play with Friends") |
| 8 | Sparks |
| 9 | Forge (Upgrade) + Sell junk |
| 10 | Daily Goals |
| 11 | Welcome Gifts |
| 12 | Season bar (once a season is live) |
| 13 | Orbs (Forge Craft tab) |
| 14 | Runes + elements |
| 15 | Shop |
| 17 | Flow |
| 18 | Weapon swap |
| 20 | Market (Forge tab) |
| Story end (~22–25) | Tiers |
| First Hard clear | Prism Rifts + Prism Climb |
| 25 | Mastery |

---

## 5. Key numbers (Config defaults)

| Thing | Value | Owner |
|---|---|---|
| Move speed | 18 studs/s (hub 22) | `01` §3 |
| Dodge | 7 studs, 0.25 s untouchable, 2 uses, 3 s recharge | `01` §5 |
| Telegraphs | ≥ 0.5 s (bosses ≥ 1 s), always red | `01` §11, §13 |
| Enemy cap | ≤ 40 active per run server, any party size | `00` §6 |
| Summons | ≤ 4 per player, ≤ 12 per server | `02` §2.1 |
| Projectiles per cast | ≤ 5 | `03` §4.1 |
| XP to next level | `round_to_10(60 × L^2.2 + 100)`; cap 25 ≈ 3.7 h | `02` §4.2 |
| Hero Power | 10 × level + item Power | `02` §4.4 |
| Rarity shares | 70 / 22 / 7.5 / 0.5% | `03` §2 |
| Boss Legendary chance | 10%, guaranteed after 8 empty boss kills | `03` §5 |
| Forge Upgrade | +1 item level, `20 × item level` Gold, max = hero level | `03` §7 |
| Bag / Stash | 30 / 60 (+1 free tab at L20, up to 4 bought) | `03` §6 |
| Party scaling | Enemy Health × (1 + 0.7 × (n − 1)); bosses 0.8 | `04` §7.3 |
| Prism Climb | × (1 + 0.15 × (Floor − 1)) | `04` §8.3 |
| Zone levels | Fixed: 1-1 = 6 … 2-3 = 24; party catch-up kept | `10` §1.1 |
| Tiers | 9 steps, Normal → Torment V; multipliers in `Config/Tiers` (first pass pending) | `10` §5.1 |
| Market | 5% listing fee, ≤ 10 listings, price band per orb, unlock L20 | `10` §3.1 |
| Performance | 30 FPS on a mid phone; ≤ 400 particles; ≤ 800 B per unreliable packet | `06` §17, §21 |

---

## 6. How it is built (tech summary, `06` Part C)

- **3 places:** **Prologue** (start place, 1 player) → **Hub** (24 players) → **Run** (reserved server per party, 1–4).
- **Server-authoritative everything:** the client sends intents (`UseSkill`, `Dodge`, `Intent`, `Request`); the server validates, hit-tests in 2D and owns Health, loot, Gold and XP.
- **Data-entity enemies** (no Humanoids): server records, buffer snapshots chunked ≤ 800 B, pooled client models on **7 shared archetype rigs**. Projectiles are spawn/end events simulated on clients.
- **Lag fairness:** rewind = min(interp delay + RTT/2, 200 ms) from server-measured ping.
- **Saves:** ProfileStore with session locking; game code marks "save soon"; forced saves only for purchases, teleports and shutdown. Items use a u32 counter id. Live config lives in a DataStore key.
- **Rojo + strict Luau + CI**, all numbers in `shared/Config`, pure logic unit-tested, a budget test for every Legendary × skill × Spark.
- **Weeks 1–2 are a go/no-go spike:** 40 enemies at 30 FPS on the reference phone + Hub → Run → Hub with ProfileStore.

---

## 7. Monetization summary (`07` §4)

Robux buys **looks, Stash space and a thank-you**. Launch catalog: Supporter of the Light (199), Extra Stash Tab (99, max 4), 3 hero skins (249–399), 2–3 glows and 2–3 emotes (49–99). Season Pass (299–399, price in `DECISIONS.md` C2) arrives with Season 1. **Never sold:** Gold, XP, items, Orbs, Runes, relics, Rift Shards, Mastery, drop rates, Power, Spark picks, revives, Floors, Tiers, goals, steps, heroes, anything random. The Market trades Orbs for Gold only, never Robux.

---

## 8. Glossary (every player-facing word)

| Word | What it means (as a player would read it) |
|---|---|
| **Attack** | Your main button. Hold it to keep hitting. |
| **Skill** | One of your two cooldown buttons. |
| **Super** | Your biggest move; it glows when ready. |
| **Dodge** | Roll away; you can't be hit while rolling. 2 uses, then it recharges. |
| **Special** | Your hero's own trick that is always on (e.g. Brann takes less damage when surrounded). |
| **Spark** | An upgrade card: pick 1 of 2 for a skill or your Special. Change it free in the hub. |
| **Level / XP** | Fill the XP bar by beating monsters; each level makes you stronger. |
| **Power (⚡)** | One number for how strong you or an item is. Bigger is better. |
| **▲ / ▼** | Green ▲ = better than what you wear. Red ▼ = worse. |
| **✓ / !** | On the Map: ✓ = you're strong enough, ! = might be hard. |
| **Common / Magic / Rare / Legendary** | Item rarity: white, blue, yellow, orange. Brighter is better. |
| **Legendary power** | The special orange line on a Legendary item. |
| **Gold** | The only money in the game. |
| **Bag** | Your 30 item slots, shared by all your heroes. |
| **Stash** | The big chest in the hub for extra items. |
| **Lock** | Keeps an item safe from selling. |
| **Sell / Sell junk / Auto-sell** | Turn items into Gold; Auto-sell does it for weak items by itself. |
| **Forge / Upgrade** | Spend Gold to make one item stronger (up to your level). |
| **Health orb** | Green ball that heals you. |
| **Healing Fountain** | Walk into it to heal fully. |
| **Elite (crown)** | A stronger enemy with a purple name and a crown. |
| **Mini-boss / Boss** | The big fight at the end of a zone. |
| **Slow / Stun / Knockback** | Blue = slower; white stars = can't act; pushed back (enemies only). |
| **Lumen Square (hub)** | The safe town. |
| **Lumi** | Your guide at the Map. |
| **Map / Island / Zone** | Where you pick your next fight: islands hold 3 zones each. |
| **Board** | Hub station for parties and Daily Goals. |
| **Party** | Up to 4 players together. |
| **Quick Chat** | Pre-written bubbles like "Help!" and "Nice!". |
| **Daily Goals** | 3 small goals a day for bonus loot. |
| **Welcome Gifts** | A free gift on each of your first 7 play days. |
| **Show-off Stage / Inspect** | Stand on the stage to show your hero; tap a player to see their gear. |
| **Prism Climb / Floor** | The endgame: climb numbered floors. |
| **Twist** | One rule change for a climb, shown as a big icon. |
| **Crack Keeper** | The boss at the top of each Prism Climb floor. |
| **Season Pass / Season bar / Step** | *(From Season 1)* Playing fills the bar; each step gives a reward. |
| **Shop** | Looks for Gold or Robux. |
| **Loot Rush / fountain** | Piles of loot from every fight; big moments explode into a fountain. |
| **Orb (Swirl / Prism / Bloom / Star)** | Crafting money for gear: new extra stats, new numbers, one rarity up, or a perfect stat. |
| **Craft** | The Forge tab where you use Orbs. |
| **Market** | The Forge tab where you sell Orbs for Gold or buy them from other players. |
| **Rune** | Goes into a skill and changes how it works (Fire, Frost, Storm, Split, Chain, Echo, Burst). |
| **Burn / Chill / Shock** | What Fire, Frost and Storm do to enemies. |
| **Shatter / Overload / Freeze** | Combos: Fire on Chilled, Storm on Burning, Frost on Shocked. |
| **Flow** | The meter that fills while you move and fight; full Flow = faster and stronger. |
| **Swap / Swap Strike** | Change to your other weapon; the next hit is extra big. |
| **Tier / Torment** | How hard a zone is after the story: Normal, Hard, Expert, Nightmare, Torment I–V. |
| **Mastery** | Points you earn after max level. |
| **Hybrid slot** | One skill slot that can hold another hero's skill. |
| **Prism Rift / relic / Rift Shard** | A short run; pick a relic after each room; Shards unlock new relics for next time. |
| **uses / freeze in place / goes through** | The only "rules words" on Spark cards (never "charges", "root", "pierce"). |

Internal-only words (never shown): item level, zone clamp, biome cap, units/points, snapshot, entity.

---

## 9. Critique resolution log

All must-fix items from `90-critique-simplicity.md` and `91-critique-feasibility.md` are applied. Should-fix items are applied unless listed under "Changed or rejected".

### 9.1 Applied (short list)
- One prologue: **Sunfall Cove**, ~7 min (rooms 2 and 3 merged), boss Old Crackshell; Firstlight Hill and Grumblestump deleted. In its **own 1-player place**.
- One master unlock ladder in `05` §3; all docs link to it.
- Button names **Attack / Skill / Skill / Super / Dodge**; PC LMB, Q/E/R, Space, B/M/H; gamepad RT/R2; prompts "Hold to attack!" / "Tap Dodge!"; WASD only; revive is proximity-only with no remote.
- 5 stats; Skill Boost, Attack Speed and Health on Kill cut; respec removed from Gold sinks.
- Crits white with "!"; Elites purple + crown; yellow/gold = Rare loot and Gold only.
- "Shard" only in title/lore; renames: Healing Fountain, Season Pass, Collection, Crystal Smash, Crystal Crabs, Bolt Wrench, Big Finish, Daily Goals, Mini-boss, Coralcrest Shores, Lumi as the only guide.
- Trait → **Special**; Shard Rifts → **Prism Climb** with Floors; Rift Guardian → **Crack Keeper**.
- Forge = one fixed-price **Upgrade** (Empower merged in; Reforge post-launch at best).
- Bag + Stash only; Overflow Pouch, Big Bag Charm, Auto-sort toggle and the 3-way auto-sell cut.
- One Special Spark; spark badge on buttons; loadouts and the Extra Loadout pass cut; only party and catch-up XP bonuses, shown as icons; no % on Spark cards; word glossary.
- Hub: 6 stations (Map, Hero, Stash, Board, Forge, Shop); Prism Climb on the Map; Hall of Light and Rift Race cut; wheel tiles Bag/Hero/Map/Party/Shop/Settings; Season bar on the hub HUD.
- First hub arrival shows exactly 3 dim stations; first compare card hides Power; "Play" at L6, "Play with Friends" at L7.
- MVP scope: 3 heroes × 4 skills, 4 + 1 Sparks, cap 25, 2 biomes × 3 zones × 5 layouts, 12 Legendaries, Floors 1–10, 3 Twists, no lives.
- Live-ops: seasons every 10–12 weeks, 20 steps, 1 premium skin, one content drop between seasons, art-free toggles until the team has 4 people.
- Tech: no streamed projectiles; ≤ 800 B chunks + unit test; batched CombatEvents with priority dropping; enemies never move players; summon budgets; Legendary budget rule + automated test; server-ping lag compensation; ProfileStore owns saving; u32 item ids; account-wide Bag; live config in a DataStore key; same-server Party Board + one-call party return; one leaderboard keyed by player + top 100 + small Friends tab; 7 shared enemy rigs; hit flash via color swap; no scripted lighting fallback; cosmetics within 60 studs on mobile; maturity questionnaire, audio quota plan, Season Pass double-charge protection; AFK/leaderboard rules, prologue loot flags, room-bounds checks, debug remotes stripped in CI; weeks 1–2 go/no-go spike; fixed camera everywhere; vision table renumbered; "40 per run server".

### 9.2 Changed or rejected (and why)

| Critique suggestion | Decision | Why |
|---|---|---|
| 3 biomes, cap 30, 20 tiers, 4 Twists (simplicity, *nice*) | **Rejected** in favour of 2 biomes, cap 25, Floors 1–10, 3 Twists | The feasibility must-fix MVP is smaller and the team size is unknown. |
| 7 stats (feasibility) | **5 stats** | The simplicity must-fix asked for 5; fewer words for kids. |
| Launch with the Season bar (simplicity) | **Season Pass arrives with Season 1** (4–6 weeks after launch); its ladder slot (L12) is reserved | The feasibility must-fix moves the Season Track after launch. |
| Quick Play together with "Play with Friends" at L7 (simplicity) | **No Quick Play at launch** | Cross-server matchmaking is cut for launch (feasibility). |
| One Trait Spark at **L30** (simplicity) | **One Special Spark at L16** | The launch cap is 25. |
| Rename Shard Rifts to just "Rifts" (simplicity) | **Prism Climb** | The IP finding also flags "Rift" + numbered tiers + "Guardian". |
| "Laser Floor" Twist name | **"Laser Sweep"** (post-launch) | "Floor" is now the Prism Climb unit. |
| Keep the in-hub prologue (simplicity "keep" list) | **Own place** | Feasibility must-fix: hub load and slow motion. |
| Cap in-hub prologues at 6 (fallback) | Not needed | The prologue has its own place. |
| Show-off Stage post-launch (feasibility MVP table) | **Kept at launch** | Cheap (reuses item card + viewport), and simplicity asked for it; not in the feasibility must-fix text. |
| Daily Goal reroll and "with a friend" goals | **Cut** (own call) | Simpler; no goal may need a friend. |
| Welcome Gifts at L6 | **L11** | One new thing per level. |
| "Hero Trial" room for a second hero (old `05`) | **Second/third hero starts at L6 in the hub** | No in-hub instancing, no replayed prologue. |
| Invite reward (cosmetic) | **Dropped at launch** | Policy risk; can return after a guideline check. |
| "No new currency or menu" for the v2 Beta, Prism Climb as the only endgame, "Zones grow with you", Orbs never traded | **Replaced by v3** (owner, 2026-12-01; `10`) | The game had no real early / mid / endgame. Depth now comes in phases so the first hour stays simple; trading only through the escrowed Market against duplication. |

---

## 10. Document map

| File | What it holds |
|---|---|
| `00-vision.md` | Pitch, pillars, simplicity contract, art summary |
| `01-combat-controls.md` | Buttons, movement, aim, dodge, health, hit feel, controls per device, enemy archetypes, bosses |
| `02-heroes-progression.md` | Heroes, skills, Sparks, Specials, XP, Power, respec |
| `03-loot-items.md` | Slots, rarities, stats, Legendaries, drops, Bag, Stash, Forge, Gold |
| `04-world-content-endgame.md` | Hub, Map, biomes, zones, bosses, story, Daily Goals, party, Prism Climb, seasons |
| `05-onboarding-ux.md` | First 15 minutes, **master unlock ladder**, HUD, menus, accessibility |
| `06-art-audio-tech.md` | Palette, rigs, VFX, audio, places, netcode, entities, saves, anti-exploit, performance |
| `07-social-monetization.md` | Retention, social extras, shop, live-ops, KPIs |
| `10-progression-redesign.md` | v3: phases, Loot Rush, Orbs + Market, Runes, elements, Flow, weapon swap, Tiers, Mastery, Prism Rifts |
| `ROADMAP.md` | MVP → Alpha → Beta → Launch, with checklists and Roblox systems in build order |
| `DECISIONS.md` | Questions for the project owner, each with a recommendation |
| `90-…`, `91-…` | The critiques (historical input) |

---

## Open questions

The owner-level questions are collected in **`DECISIONS.md`**. The top three:
- **Custom low-poly hero or Roblox avatar?** (blocks hero art)
- **Team size**, which decides whether the Launch scope in §3 holds.
- **Title:** keep "Shardfall" after a name and trademark check?
