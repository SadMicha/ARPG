# 02 – Heroes & Progression

> Owner: Systems Designer · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md` (pillars + simplicity contract).
> Reference note: Hero *feel* (fast, punchy, loot-driven) is inspired by Torchlight: Infinite. Every hero, skill, Special and name here is original. The per-hero unique mechanic is called a **Special** (never "Trait").
> Unlock levels are owned by `05-onboarding-ux.md` §3 (master ladder). Levels quoted here are copies for reading convenience; the ladder wins.

---

## 0. The whole system in 5 sentences

| System | One sentence (for a 10-year-old) |
|---|---|
| **Heroes** | Pick a hero; each one has its own fighting style and one **Special** trick. |
| **Levels** | Beat monsters to fill your XP bar; every level makes you stronger and some levels unlock new stuff. |
| **Skills** | Each hero has 4 skills, one for each button: Attack, Skill, Skill and Super. |
| **Sparks** | Some levels give you a card: pick 1 of 2 upgrades for a skill or your Special. |
| **Respec** | In the hub you can change your Spark picks anytime, for free. |

There are **no stat points, no skill trees, no talent grids, no skill gems, no loadouts**. Power comes from **level + gear** (`03-loot-items.md`). Choices come from **which hero** and **which Spark cards**.

**Guided moments:** only one, the first Spark card (L8). Skill unlocks are a single glowing button + a prompt of ≤ 8 words.

---

## 1. Heroes at launch

**3 heroes at launch: Brann, Mox and Vela** (build order Brann → Mox → Vela, because Vela is the most projectile-heavy). **Nyra** is a post-launch content drop. All heroes are **free and earned through play**, never sold for Robux. Cosmetic hero skins may be sold (`07`).

| | **Brann** | **Vela** | **Mox** | *(Post-launch)* **Nyra** |
|---|---|---|---|---|
| **Title** | The Anvil | The Starshot | The Glowsmith | The Tidesinger |
| **Role** | Melee bruiser | Ranged sharpshooter | Summoner / tinkerer | Support caster |
| **Fantasy** | "I'm a walking earthquake." | "I never miss, and I'm never where you hit." | "My robot buddy and I build a tiny army." | "I keep my friends alive with bubbles and waves." |
| **Difficulty** | ★ Easy ("Good first pick") | ★★ Medium | ★ Easy | ★★ Medium |
| **Weapon look** | Giant stone-and-brass hammer | Folding star-crossbow | Glowing wrench + backpack workshop | Shell staff with water ribbons |
| **Health / Damage feel** | High / Medium | Low / High | Medium / Medium (split with bots) | Medium / Low (high healing) |
| **Special** | **Crowd Brace** | **Star Count** | **Buddy Bot** | **Bubble Overflow** |
| **Special in one sentence** | You take less damage while 3 or more enemies are near you. | Every 5th Attack shot is a big Star Bolt that goes through enemies. | Your robot Gizmo always fights beside you and rebuilds 5 s after breaking. | Extra healing on full-Health friends becomes a bubble shield. |
| **Silhouette rule** | Widest hero, huge hammer on back | Thinnest hero, long cape tail | Smallest hero + backpack + round bot | Floating ribbons + tall staff |

**Why these 3:** close, far and pets, each readable from its silhouette on a phone, and two "Easy" heroes give young players a safe first pick.

### 1.1 Hero VFX colors
Player skills stay **cyan/white**. Each hero gets one small accent inside that family: Brann = warm white sparks, Vela = pale star glints, Mox = electric teal, Nyra = soft aqua. Final hex values in `06` §7.1.

### 1.2 Picking and switching heroes
- **First pick:** three hero statues in the prologue (`05` §2). Prompt: **"Pick your hero!"**
- **Each hero is its own character** with its own level, gear and Sparks.
- **Shared across heroes:** Gold, Bag, Stash, cosmetics, unlocked zones.
- **Switch hero:** anytime at the **Hero** station in the hub (one tap, free).
- **Second and third hero start at level 6** in the hub, with all 4 buttons unlocked. The prologue is never replayed.
- **Catch-up XP:** a hero earns **2× XP** while it is more than 5 levels below your highest hero. Shown as a small "×2" icon on the XP bar.

---

## 2. Skills

### 2.1 Rules
- Each hero has **4 skills at launch**, one per button: **Attack** (no cooldown, hold), **Skill**, **Skill**, **Super**. The **Dodge** is shared by all heroes.
- Skills **auto-aim** by default (`01` §4).
- **Skill power grows automatically with hero level** (+3% skill damage per level, §4.3). Skills have no levels of their own and no points to spend.
- **Summons:** max **4 per player** (Gizmo, turrets, decoys, Anvil Wall) and **12 per run server**. When the server cap is reached, the oldest non-Gizmo summon of the player with the most summons is removed. Summon attacks ≤ 2 per second each. Turrets are static and fire at the nearest enemy, with no pathing.
- Every skill description is **≤ 15 words** on screen.

### 2.2 Skill unlocks (same for every hero; copy of the master ladder)

| Level | Button | Prompt (≤ 8 words) |
|---|---|---|
| 1 | Attack + Dodge | "Hold to attack!" / "Tap Dodge!" |
| 2 | Skill (first) | "New skill! Tap the glowing button." |
| 4 | Skill (second) | "New skill unlocked!" |
| 6 | Super | "Your Super is ready!" |

**Post-launch:** each hero gets 2 extra skills. They introduce **skill swapping** at the Hero station (L12 slot on the ladder). Not in the launch build.

---

## 3. Sparks (the upgrade system)

**One sentence:** Some levels give you a card: pick 1 of 2 upgrades for a skill or your Special.

- Each of the **4 skills** has **1 Spark** with two options, **A** or **B**.
- The **Special** has **1 Special Spark** (A or B) at L16.
- That is **5 Spark choices per hero** at launch.
- Cards are **two big cards side by side** with an icon, a name and **≤ 12 words, no % numbers and no jargon**. Tap one, done.
- A picked Spark shows a **small spark badge on its skill button**, so you always see it working.
- Unpicked Sparks wait with a "!" dot. Nothing is lost by picking later. Cards only appear **after a room clear or in the hub**, never mid-fight.

### 3.1 Spark schedule

| Level | Spark card |
|---|---|
| 8 | Attack Spark (**first Spark → the one guided card moment**) |
| 13 | Skill (first) Spark |
| 16 | **Special Spark** |
| 19 | Skill (second) Spark |
| 22 | Super Spark |
| 25 | Level cap at launch: **Hero Badge** cosmetic (no power) |

### 3.2 Card words glossary
Sparks avoid jargon. When an idea needs a word, these are the only ones used:
- **uses** (not "charges"): "2 uses before it recharges"
- **freeze in place** (not "root")
- **goes through** (not "pierce")

---

## 4. Levels, XP and power growth

### 4.1 Level range
- **Levels 1–25 at launch** (2 biomes). The cap rises with each new biome after launch (target 50).
- **After the cap:** XP keeps filling the bar; each full bar gives a **Gold Cache** (Gold only). No extra power.

### 4.2 XP curve
**XP to go from level L to L+1:** `XP(L) = round_to_10(60 × L^2.2 + 100)`
**Baseline XP income (solo, zone at your level):** `≈ 300 + 120 × L` XP per minute. Prologue XP is scripted so the player reaches L6 at the end of the prologue boss (`05` §2).

| Reach level | XP for that level | Minutes for that level | Total play time (solo, approx.) |
|---|---|---|---|
| 2 | 160 | 0.4 | < 1 min |
| 4 | 770 | 1.2 | ~3 min (prologue) |
| 6 | 2,170 | 2.4 | ~7 min (end of prologue) |
| 8 | 4,440 | 3.8 | ~14 min |
| 10 | 7,640 | 5.4 | **~25 min** (first session) |
| 12 | 11,830 | 7.3 | ~38 min |
| 16 | 23,300 | 11 | ~1.3 h |
| 20 | 39,130 | 15 | ~2.2 h |
| 25 | 65,360 | 21 | **~3.7 h** (launch cap) |

**Design intent:** in the first session a new player owns all 5 buttons, their first Spark and their first Forge upgrade.

**XP modifiers (only two, both shown as icons on the XP bar):**
| Source | Bonus | Icon |
|---|---|---|
| Playing in a party | +10% per extra member (max +30%); every member within 60 studs gets full kill XP | two-heads icon |
| Catch-up (second/third hero) | ×2 while 5+ levels below your highest hero | "×2" icon |

No hidden penalties. Over-levelled zones are handled by zone scaling (`04` §3.4). No Robux XP boosts, ever (`07` §4.4).

### 4.3 Power growth
**Each level gives:** +15% of your starting Health and +3% skill damage (linear). The player never manages it.

| Level | Base Health (Brann / Vela / Mox) | Skill damage multiplier |
|---|---|---|
| 1 | 240 / 160 / 200 | ×1.00 |
| 10 | 564 / 376 / 470 | ×1.27 |
| 25 | 1,104 / 736 / 920 | ×1.72 |

(Formulas: `Health = start × (1 + 0.15 × (L−1))`, `Skill damage = 1 + 0.03 × (L−1)`. Target: gear ≈ 60% of a capped hero's strength, levels ≈ 40%.)

### 4.4 The Power number (⚡)
**One sentence:** Your Power is one number that shows how strong you are; bigger is better.

- **Hero Power = 10 × Level + the Power of all equipped items** (`03` §3).
- Zones show **⚡ recommended** with a green ✓ (you are at or above it) or an orange **!** (might be hard). That is the only difficulty marker in the game.
- Sparks do **not** change Power (they are sideways choices), so Power stays an honest gear number.

---

## 5. Respec

**One sentence:** In the hub, change your Spark picks anytime, for free.

- **Where:** at the Hero station or the Hero tile of the Menu wheel, in the hub only.
- **Cost:** free. No Gold, no Robux, no cooldown.
- **Why free:** young players experiment, and fear of "ruining" a hero kills fun.

---

## 6. Onboarding hooks (exact wording; placement owned by `05`)

| Moment | What the player sees | Words |
|---|---|---|
| L1 | Attack button pulses | "Hold to attack!" |
| L2 | First Skill button appears with a sparkle | "New skill! Tap the glowing button." |
| L6 | Super button glows (after the boss dies) | "Your Super is ready!" |
| L8 | Spark cards after a room clear | "Pick one upgrade!" |
| L16 | Special Spark card | "Make your Special stronger!" |

---

## 7. Hero skill kits (launch)

Format: **Name** (cooldown) – what it does. **A / B** = Spark options (card text).

### 7.1 Brann, the Anvil (melee bruiser, ★ Easy)
**Special – Crowd Brace:** You take less damage while 3 or more enemies are near you (tuning: −20%).

| Button | Skill | Effect | Spark A | Spark B |
|---|---|---|---|---|
| Attack | **Hammer Swing** | Wide arc in front, hits all enemies in it. | *Full Spin*: swing all the way around, a bit weaker. | *Heavy Third*: every 3rd swing slams twice as hard. |
| Skill | **Leap Slam** (6 s) | Jump to a spot and stun enemies when you land. | *Double Leap*: 2 uses before it recharges. | *Big Crater*: a much bigger landing area. |
| Skill | **Anvil Drop** (10 s) | A giant anvil falls after 0.5 s for huge damage. | *Triple Drop*: 3 smaller anvils fall in a line. | *Anvil Wall*: the anvil stays and enemies attack it (summon). |
| Super | **Spinning Storm** (20 s) | Spin for 3 s, move freely, hit everything around you. | *Long Spin*: spin for longer. | *Big Finish*: end with a big shockwave. |

**Special Spark (L16):** *Thorny*: enemies that hit you get hurt too. / *Second Wind*: once a minute, low Health heals you a lot.

**Example build "Living Earthquake":** Full Spin · Double Leap · Triple Drop · Long Spin · Thorny. Leap into a pack, stay surrounded so Crowd Brace is on, then spin. Perfect first hero for a 9-year-old.

### 7.2 Vela, the Starshot (ranged sharpshooter, ★★ Medium)
**Special – Star Count:** Every 5th Attack shot is a big Star Bolt that goes through enemies (tuning: 3× damage). A 5-pip counter sits under her ring.

| Button | Skill | Effect | Spark A | Spark B |
|---|---|---|---|---|
| Attack | **Quick Shot** | Fast bolt at the nearest enemy. | *Split Shot*: 3 bolts in a fan, each a bit weaker. | *Pierce*: bolts go through all enemies. |
| Skill | **Arrow Rain** (6 s) | Rain bolts on an area for 2 s. | *Long Rain*: rain lasts twice as long. | *Sticky Rain*: the rain slows enemies. |
| Skill | **Hop Back** (8 s) | Backflip away, firing a fan of 5 bolts. | *Decoy*: leave a decoy that enemies chase (summon). | *Double Hop*: 2 uses before it recharges. |
| Super | **Constellation** (20 s) | Mark up to 6 enemies; star beams hit each 4 times. | *Big Sky*: mark more enemies. | *Hunter's Mark*: marked enemies take more damage from everyone. |

**Special Spark (L16):** *Faster Count*: a Star Bolt every 4th shot. / *Star Burst*: Star Bolts explode where they stop.

**Example build "Star Machine Gun":** Pierce · Sticky Rain · Double Hop · Hunter's Mark · Faster Count. Hold Quick Shot, hop away from red, mark the boss so the whole party hits harder.

### 7.3 Mox, the Glowsmith (summoner/tinkerer, ★ Easy)
**Special – Buddy Bot:** Your robot Gizmo always fights beside you and rebuilds 5 s after breaking. Gizmo counts as 1 of your 4 summons.

| Button | Skill | Effect | Spark A | Spark B |
|---|---|---|---|---|
| Attack | **Bolt Wrench** | Throw a wrench that bounces between 3 enemies. | *Super Bounce*: the wrench bounces 5 times. | *Boomerang*: the wrench flies back and hits again. |
| Skill | **Turret Pop** (5 s) | Drop a turret that shoots for 10 s (max 2). | *Turret Party*: up to 3 turrets. | *Zap Turret*: turret shots jump to 2 nearby enemies. |
| Skill | **Magnet Mine** (8 s) | A mine pulls enemies in, then explodes. | *Two Mines*: 2 uses before it recharges. | *Super Magnet*: pulls from much farther away. |
| Super | **Mega Gizmo** (25 s) | Gizmo grows giant for 8 s and stomps. | *Long Mega*: Gizmo stays giant for longer. | *Stun Stomp*: stomps stun enemies. |

**Special Spark (L16):** *Bodyguard*: enemies attack Gizmo instead of you. / *Fix-It Beam*: Gizmo's hits heal you a little.

**Example build "Tiny Army":** Boomerang · Turret Party · Super Magnet · Long Mega · Bodyguard. Gizmo tanks, turrets shoot, you throw wrenches from behind. Very forgiving on mobile.

### 7.4 Post-launch
- **Skills 5–6 per hero** (designed in v1: Brann *Iron Skin*, *Ground Chain*; Vela *Comet Bolt*, *Star Trap*; Mox *Rocket Pack*, *Overcharge*). They bring skill swapping.
- **Nyra, the Tidesinger** (support): *Wave Bolt* (Attack), *Healing Spring*, *Bubble Barrier*, *Tidal Song* (Super). Her heals target herself when solo. Full kit when she enters production.

---

## 8. Balance & simplicity guardrails

1. **Every hero clears Glimmerwood solo with no Sparks** at recommended Power.
2. **No "trap" picks:** Spark A and B within ±10% in their intended situation. Telemetry flags any Spark picked < 20% of the time.
3. **Max 3 numbers per skill tooltip** (damage, area, cooldown). Spark cards: no numbers.
4. **No hidden interactions:** each Spark changes only its own skill (or the Special).
5. **Cooldowns:** shortest 5 s, longest 30 s.
6. **Co-op fairness:** party-helping Sparks (Hunter's Mark, Bodyguard) also help solo.
7. **Budgets:** no skill + Spark + Legendary combination may exceed **5 projectiles per cast** or the summon caps (§2.1). An automated test checks every combination (`03` §4, `06` §22).

## 9. Tech notes (full schema in `06` §19)
- **Saved per hero:** `level, xp, sparks = {attack|skill1|skill2|super|special = "A"|"B"}, gear`.
- **Server validates** every cast (unlocked by level, cooldown) and every Spark change (only in the hub, only unlocked Sparks).
- **Skill/Spark data lives in one Config table per hero** (`shared/Config/Heroes`), so new heroes are data-first.
- XP and level-ups are server-granted; the client only plays VFX.

---

## Open questions

- **~3.7 h to the launch cap of 25:** is that long enough before Prism Climb, or should zone XP be slowed by ~20%? Decide from playtest data.
- **Respec inside zones?** Hub-only for now; playtests may show players want it at the zone entrance.
- **Which hero ships with skills 5–6 first** after launch, or do all three get them in one update?
