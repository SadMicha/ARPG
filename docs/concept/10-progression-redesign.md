# 10 – Progression, Build Depth & Endgame (v3)

Status: **approved by the owner 2026-12-01.** `GDD.md` v3 summarises it; this file holds the detail
for the systems below. Where it disagrees with `02`, `03`, `04` (§3.4, §8) or `05` §3, this file wins
until those docs are rewritten. Numbers are first-pass defaults for `shared/Config`.

Owner brief (2026-12-01): the game has no real early / mid / endgame. Wanted: a **loot-rush
"simulator" feel** (big, rewarding loot explosions), **crafting orbs** like Path of Exile's Chaos /
Divine orbs, **skill & weapon synergy** (socket skills into skills, weapon swap, elemental and combo
chains), **movement / risk-reward loops**, **dual-class hybrids**, **roguelite runs** with relics
and meta-progression, **difficulty tiers + farming** as the endgame, a world that **gets more
dangerous**, systems that **unlock in phases**, and **hero mastery** after max level.
Campaign length stays **~6–8 hours** (2 biomes, 6 zones).

The tension with `CLAUDE.md` (simple systems, young mobile players, onboarding in 5 minutes) is
solved by **phasing**: the first hour is as simple as today; every deeper system unlocks with a
one-line Lumi moment exactly when it starts to matter. Each system still has a one-sentence rule.

---

## 0. The new game in 9 sentences

| System | One sentence | Unlocks |
|---|---|---|
| **Loot Rush** | Enemies burst into piles of loot, and big moments (Elites, bosses, chests) explode into fountains. | Start |
| **Orbs** | Rare glowing orbs drop that change your gear at the Forge: reroll it, add a stat or make it rarer. | L13 |
| **Runes** | Put a Rune into a skill to change how it works, like making it fire, split or chain. | L14 |
| **Elements & combos** | Fire, Frost and Storm mix: hit a chilled enemy with fire and it shatters. (Arrives with Runes.) | L14 |
| **Flow** | Keep moving and fighting to fill your Flow; full Flow makes you faster and stronger until you stop. | L17 |
| **Weapon swap** | Carry two weapons and swap mid-fight; the first hit after a swap is a big Swap Strike. | L18 |
| **Market** | Put Orbs up for Gold, or buy other players' Orbs, safely at the Forge. | L20 |
| **Tiers** | After the story, every zone and boss can be played harder for better loot, up to Torment V. | Story end |
| **Mastery** | After max level, every level gives a Mastery point, including a slot for another hero's skill. | L25 |
| **Prism Rifts** | A short roguelite run: pick a relic after every room, survive rising danger, keep Rift Shards. | First Hard clear |

Unlock levels follow `05` §3 (one new system per level): L8 (Sparks), L12 (Season bar) and L16
(Special Spark) stay as they are.

---

## 1. The three phases

| Phase | Where | Levels | Time | What the player learns and wants |
|---|---|---|---|---|
| **Early: "Grab everything"** | Prologue + Glimmerwood 1-1 to 1-3 | 1–16 | ~2.5 h | Fight, dodge, 4 skills, Sparks, rarities, Loot Rush. Orbs at L13 (first: Swirl Orb). Runes and elements at L14 with the first Rune drop. |
| **Mid: "Make it mine"** | Coralcrest 2-1 to 2-3 | 15–25 | ~3.5 h | Crafting with Orbs, rune + element builds, Flow (L17), weapon swap (L18), the Market (L20), Legendaries that change skills. Zones get hazards and new Elite affixes. |
| **End: "Push and farm"** | All zones on Tiers, Prism Rifts, Prism Climb | 25 + Mastery | open | Tiers for loot quality and boss-only drops, Mastery points, the hybrid skill slot, Rift relic runs, the leaderboard. |

### 1.1 The world gets dangerous (replaces "Zones grow with you")
- **Every zone has a fixed level** (1-1 = 6 … 2-3 = 24). Going back later is easy and fast,
  and it is the place to farm specific items (each zone has a few **signature drops**).
- **New danger per zone:** each zone adds one thing the player has not seen: a hazard, a new
  Elite affix or a new enemy behaviour. Coralcrest stacks tide pools with burning/chilled ground.
- **Party catch-up stays:** lower-level party members are raised to the zone level (today's rule).

---

## 2. Loot Rush (the "simulator" feel)

- **Loot piles, not single drops:** normal kills drop small sprays of Gold and items; magnetised,
  so walking near is enough.
- **Fountains:** Elites, chests and bosses explode into big arcs of loot with a sound build-up,
  screen shake and a slow-motion beat for Legendaries.
- **Treasure Goblins ("Shiny Snatchers"):** a fleeing critter that drops a jackpot if caught in 10 s.
- **Reward pacing:** item quantity is high, but **auto-sell junk** and **Equip Best** keep it
  clean; a Bag never feels like a chore.
- Never pay-to-win: no paid loot, no paid drop rates (unchanged rule).

---

## 3. Orbs (crafting currency, PoE-style but kid-named)

| Orb | Does | Drop weight | Like PoE |
|---|---|---|---|
| **Swirl Orb** | Magic+: every stat except the main one rerolls (new stats, new numbers). | 55 | Chaos |
| **Prism Orb** | Any item: keeps its stats, rerolls the numbers. | 25 | Divine |
| **Bloom Orb** | Common/Magic: one rarity up, plus one new stat. | 15 | Regal / Alch |
| **Star Orb** | Any item: its weakest stat gets the best possible number. | 5 | Exalted (feel) |
| **Gold** | Forge upgrade (+item level), as today. | – | – |

Items always carry their rarity's full number of stats (Common 1, Magic 2, Rare 3), so the
"add a stat" orb became Bloom (rarity up adds the line) and Star perfects a line instead.
Legendary powers are never changed. Drops (`Config/Orbs`): normal 3%, Elite 40%, chest 1–2,
mini-boss 2–3, boss and Crack Keeper 3–4; orbs fly straight into the purse (no pickup).
On the Forge card the Craft tab is an **Orb strip**: tap an Orb and the big button becomes
"Use <Orb>" with its one-line rule.

- Orbs **drop** (never sold for Robux), show in the Bag's currency row, and are used at the
  **Forge** (tabs: Upgrade, Craft, Market).
- Rarer orbs drop more on higher Tiers: farming has a clear goal.

### 3.1 The Market (the only way to trade)
**One sentence:** Put Orbs up for Gold, or buy other players' Orbs, safely at the Forge.

- **No direct player-to-player trades.** A listing moves the Orbs out of the seller's save into
  server escrow at once; a sale is one server-side settlement (buyer's Gold → seller, Orbs → buyer)
  through `UpdateAsync` on the listing with an idempotent purchase id. There is never a moment where
  both players hold the Orbs, which closes the classic duplication window.
- **Orbs only, priced in Gold only.** No items, no Robux, nothing bought with Robux can be listed.
- **Cross-server:** listings live in MemoryStore (sorted map per orb type, cheapest first) with the
  escrow record in a DataStore; expired or cancelled listings return to the seller's save.
- **Gold sink:** a small listing fee (5%, not refunded). Price band per orb type (min/max around a
  rolling average) stops Gold-laundering and scam prices.
- **Safety:** unlocks at L20, max 10 open listings per player, a per-player daily sell cap,
  server logs for every settlement (`06` §20), kill switch in LiveConfig.

---

## 4. Build depth

### 4.1 Runes (socket skills into skills)
- Each of the 4 skills has **1 Rune socket at L12, 2 at L20**. Runes drop like items.
- A Rune changes how the skill works: **Fire / Frost / Storm** (element), **Split** (3 smaller
  projectiles or hits), **Chain** (jumps to 2 more enemies), **Echo** (repeats once), **Burst**
  (bigger area, slower). Sparks stay as the per-skill 1-of-2 choice; Runes are the loot layer.

### 4.2 Elements and combos
- Three elements with one status each: **Fire = Burn**, **Frost = Chill**, **Storm = Shock**.
- Combos (one rule each): **Fire on Chilled = Shatter** (big burst), **Storm on Burning = Overload**
  (explosion), **Frost on Shocked = Freeze** (short stun). Shown with a big icon the first time.

### 4.3 Flow (movement / risk-reward)
- A meter that fills while you **move and hit**, drains while you stand still or get hit.
- Full Flow: +20% move speed and damage, a glowing trail. Bosses get "stand-still punishers"
  (ground slams on campers), so moving is always the safe and the strong choice.

### 4.4 Weapon swap
- At L18 a **second weapon slot**; a big swap button (and a key/pad button). Each weapon brings its
  own basic attack and element; the first hit after a swap is a **Swap Strike** (+50%, 3 s cooldown).

### 4.5 Legendaries that change skills
- Today's 12 Legendaries become the first of a growing pool; endgame adds **boss-only Legendaries**
  (each Tier-3+ boss has 2 signature drops) and **set pairs** (2 items that together change a skill).

---

## 5. Endgame

### 5.1 Tiers
- After the story, the Map shows a Tier selector: **Normal → Hard → Expert → Nightmare →
  Torment I–V**. Each step: enemies tougher, more Elites, better orb and Legendary rates, a higher
  item level cap. Clearing a zone's boss on a Tier unlocks the next Tier.

### 5.2 Mastery (after L25)
- Every further level gives **1 Mastery point** on a small board (Offense / Defense / Loot / Flow
  branches, ~40 nodes). Respec is free in the hub.
- After L25 the XP bar becomes a **Mastery bar**; each fill is a Mastery level.
- **Hybrid slot (dual-class):** a Mastery keystone unlocks **one skill slot that can hold a skill
  from another hero you own** (e.g. Brann with Vela's Arrow Rain), which runes and Sparks also
  affect. One slot only, so heroes keep their identity.

### 5.3 Prism Rifts (roguelite) and the Climb
- **Prism Rift:** a 6–10 minute run of 5 rooms + a Keeper, built from zone rooms. After each room,
  pick **1 of 3 relics** (temporary boons that stack and synergise: "Burns spread", "Swap Strike
  chains"); every room adds a danger modifier. Death ends the run; **Rift Shards** buy permanent
  unlocks (new relics in the pool, a reroll, a starting relic).
- **Prism Climb** stays as the leaderboard ladder (floors), now built on Rifts: a Climb floor is a
  Rift with fixed difficulty and a fixed relic pool. The leaderboard is keyed to **Climb floors**
  (not Tiers). One mode to learn, two ways to play.
- **Unlock:** Rifts and the Climb open after the first zone clear on **Hard**, so the story end
  introduces only Tiers.

---

## 6. What changes in existing systems

| System | Change |
|---|---|
| Zone scaling | Fixed zone levels (1.1); party catch-up kept. |
| Loot (`03`) | Higher quantity, piles and fountains, orbs, runes, boss drops, sets; affix pool grows. |
| Forge | Upgrade (Gold) + Craft (Orbs) + Market (L20) tabs; still one station. |
| Prism Climb (`04` §8) | Becomes fixed-difficulty Rifts; Twists become Rift danger modifiers. |
| Sparks (`02` §3) | Unchanged; Runes add the loot-driven layer. |
| Bag | Currency row; auto-sell and Equip Best stay central. |

## 7. Production order (proposal)

1. **Foundation:** fixed zone levels, Loot Rush, Orbs + Forge crafting, then the Market. (Biggest fun-per-effort.)
2. **Builds:** Runes, elements/combos, Flow, weapon swap.
3. **Endgame:** Tiers, boss drops and sets, Mastery + hybrid slot.
4. **Rifts:** roguelite runs, relics, Rift Shards; Climb rebuilt on top.
5. **World rebuild alongside 1–4:** every zone rebuilt with the art pipeline (kits, ground,
   lighting), new layouts with more room variety, hazards per zone, the hub rebuilt last.

## Decisions (owner, 2026-12-01)
- **Trading:** Orbs are tradeable, but only through the server-escrowed **Market** (§3.1); no direct trades.
- **Weapon swap on mobile:** one button.
- **Tiers at launch:** Normal, Hard, Expert, Nightmare, Torment I–V.

## Open questions
- **Word clash:** "Orb" is also the green **Health orb**. Proposed: rename the green ball to
  **Health bubble** so "Orb" only ever means crafting currency.
- Tier numbers (enemy Health/damage multipliers, item level cap, orb rates per Tier) need a first
  balance pass in `Config/Tiers`.
