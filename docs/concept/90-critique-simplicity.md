# 90 – Critique: Simplicity & Onboarding

> **Status: applied.** Every must-fix and most should-fix items are now in the area docs. See `GDD.md` §9 for what was applied, changed or rejected.

> Reviewer lens: **a 12-year-old on a phone, first time in the game.** I read all 8 concept docs (`00`–`07`) and looked for anything too complex, overlapping, jargon-heavy or confusing, any contradictions between docs, and anything that sits too close to Torchlight: Infinite (or other ARPG) IP.
> This doc does not edit the others. Each finding has a concrete fix. Severity: **must-fix** (blocks a coherent GDD or breaks onboarding), **should-fix** (adds confusion or scope), **nice** (polish).

---

## 0. Verdict in one paragraph

The core is strong and already simple: 5 buttons, cooldowns instead of mana, 4 rarities, one currency, a green ▲ for "better", per-player loot, no trading, no loot boxes. The real risk is not any single system. It is **two different first-15-minute scripts, three different unlock ladders and too many named things in the hub**. A new player would meet about **25 proper nouns** before level 15, and most of them start with "Shard". Fix the contradictions first, then cut the extras listed in §4.

---

## 1. Contradictions between documents (must be resolved before the GDD)

### 1.1 Two different tutorials (must-fix)
| Topic | `04-world-content-endgame` | `05-onboarding-ux` + `06-art-audio-tech` |
|---|---|---|
| Tutorial place | **Firstlight Hill** | **Sunfall Cove** |
| Length | ~3 min, 2 rooms | ~10 min, 3 rooms + boss |
| Tutorial boss | **Grumblestump** (mini-Champion, 30 s) | **Old Crackshell** (full boss, 90–150 s) |
| Hub arrives at | ~L2 (Hero Gate unlocks at L2 *in the hub*) | L6, after the boss |
| Map station | **World Map Portal** | **Map Table** |

**Fix:** keep `05`'s script (it is the most detailed and fits the XP curve), but shorten it to **~7 min** by merging Room 2 and Room 3 (the dodge lesson and the elite fit in one room). Name: **Sunfall Cove**, boss: **Old Crackshell**, station: **Map** (one word, see §3). Delete Firstlight Hill and Grumblestump.

### 1.2 Three different unlock ladders (must-fix)
| Thing | `02` | `03` | `04` | `05` | `07` |
|---|---|---|---|---|---|
| Skill 3 | L4 | – | – | L4 | – (`01` says **L3**) |
| Stash | – | L7 | L3 | first hub visit (L6) | – |
| Forge | – | **L8** | **L4** | **L9** | – |
| Party Board | – | – | **L5** | **L7** | – |
| Bounties / "Daily Quests" | – | – | **L6** | **L10** | **L10** |
| Shop / Wardrobe | – | – | **L7** | – | **L6 silent, L12 active** |
| Welcome Gifts | – | – | – | – | **L6** |
| Sparks | **L8** | – | – | L8 | – |

L6 is overloaded in the current mix: Big Skill + first hub visit + Welcome Gift box (+ Bounties in `04`, + Shop in `07`). L8 has Sparks and the Forge in `03`.

**Fix: one master ladder, owned by `05`, that every other doc links to instead of restating.** Proposed:

| Level | The one new thing |
|---|---|
| 1 | Move, attack, dodge, pick up, equip (prologue) |
| 2 | Skill 2 |
| 4 | Skill 3 |
| 6 | Big Skill → boss → **Hub + Map** (the hub is a place, accepted exception) |
| 7 | **Play with friends** (Party) |
| 8 | **Sparks** (first card) |
| 9 | **Forge** (salvage + upgrade) |
| 10 | **Bounties** (daily goals) |
| 11 | **Welcome Gift** box appears (moved off L6) |
| 12 | Skill swapping + Season bar |
| 15 | Shop NPC gets a glow (first time it is pointed at) |

Stash is just a chest in the hub with no prompt (as `05` says). Gear slots arrive silently.

### 1.3 Button names and inputs don't match (must-fix)
- `01` calls slot 1 **Primary** and the others **Skill A / Skill B / Big Skill**. `02` calls them **Skill 1–4** and **Basic**. `05` uses **SK1/SK2/SK3/BIG**. A kid reads one name on the button, another in the Hero screen and a third in a tip.
  **Fix:** player-facing names are **Attack**, **Skill**, **Skill**, **Super** and **Dodge**. Designers can keep internal slot IDs.
- PC keys: `01` = LMB / **Q / E / R** / Space, inventory **I**, map **M**. `05` = LMB / **1 / 2 / 3** / Space, bag **B**, hero **H**. **Fix:** pick `01`'s Q/E/R (hand stays on WASD) and `05`'s B/M/H menus. Write it down once.
- Gamepad: `01` puts the attack on **RT**, while `05`'s first-kill prompt shows a ghost **X/□**. **Fix:** RT/R2 everywhere.
- First prompts: `02` says "Tap to attack!" and "**Swipe** to dodge!", while `01`/`05` say "**Hold** to attack!" and "Tap Dodge!". There is no swipe input. **Fix:** "Hold to attack!" / "Tap Dodge!".
- Revive: `01` says "no button: stand in the ring", while `06` lists a `Revive(allyId)` client intent. **Fix:** make the revive server-side and proximity-based, with no remote.
- PC click-to-move: `05` says "click-to-move also works", but `01` leaves it as an open question. **Fix:** WASD only at launch (one scheme to teach).

### 1.4 Same thing, different names (should-fix)
- **Bounties** (`04`, `07`) vs **Daily Quests board** (`05`). Use **Bounties**. Note: "Bounty" is an odd word for a 9-year-old. **Daily Goals** is clearer (see §3).
- Shop NPC: **Tilly the Tailor** (`04`) vs **Tessa the Tailor** (`07`). Pick one.
- Story guide: **Archivist Lumi** (`04` §2.2/§5) vs **The Keeper (story guide)** at the Rift Gate (`04` §2.2). That is 2 guides in one doc. Keep **Lumi** only.
- Zone 2: **Coralcrest Shores** (`04`) vs **Coral Steps** (`05` map wireframe).
- "Champion" means a **zone mini-boss** in `04` and an **elite** in `03` ("Elite / champion"). Use **Elite** for gold-name enemies and **Mini-boss** for zone-end fights.
- Zone difficulty marker: red ▼ **"Tough!"** (`02`, `04`) vs orange **"!" "might be hard"** (`05`). Use one marker.

### 1.5 Rules that break other rules (must-fix)
- **Skill Boost stat (`03` §3): "+1 to [Skill] level".** `02` says there are **no skill levels or skill points**, because skills scale with hero level. The stat refers to something that doesn't exist. **Fix:** cut Skill Boost (it is also the most "build-math" stat of the 8).
- **Crit yellow = Rare yellow** (`01` §8, `06` §2.1 `#FFE14D` vs `#FFD23F`). Two near-identical yellows mean "crit" and "rare loot". **Fix:** make crit numbers **white, bigger, with a "!" and a shake**, and keep yellow for loot.
- **Simple Mode hides Salvage until L9** (`05` §5.1), but `03` says salvage works from the bag "anywhere", and auto-junk starts at L5. That is fine if the explanation is "auto-junk does it for you until the Forge". Just state it in one place.
- **Boss phase rule:** `01` says phases at 66%/33% with "exactly one new attack". The prologue boss (`05`) phases at 50% with "no new attack types". That is fine as a tutorial exception, but label it as one.
- **"Charm"** is a gear slot (`00`, `03`) **and** the name of a Robux pass (**Big Bag Charm**, `07`). Rename the pass to **Bigger Pouch**.
- `07` §6 claims "nothing new added to L1–L9", but Welcome Gifts appear at **L6**. Covered by the §1.2 fix.

### 1.6 File numbering (should-fix, cheap)
Every doc spends an open question on this. **Fix:** renumber the vision's §7 table to the real files (`01` combat … `07` social/monetization) and drop the phantom `08`–`13` file names. That removes about 6 open questions across the set.

---

## 2. Too complex for a 12-year-old on a phone

| # | System (doc) | Why it confuses | Concrete fix |
|---|---|---|---|
| 1 | **Spark schedule** (`02` §3): 6 skill Sparks + 3 Trait Sparks = 9 choices, "active only while equipped", 512 combinations | "Why did my upgrade stop working?" (because the skill is unequipped). Trait Sparks are a second kind of card. | Keep Sparks, but **cut Trait Sparks to 1** (at L30). A Spark always shows a small badge on its skill button, so its state is visible. |
| 2 | **6 skills, equip 4, skill book, swap from L12, loadouts at L20, paid 3rd loadout** (`02`) | Loadouts solve a problem kids don't have yet. Swapping is already free in the hub. | **Cut loadouts** at launch (and the Extra Loadout pass in `07`). Keep 6 skills / 4 slots. |
| 3 | **XP modifiers** (`02` §4.2): party %, catch-up ×2, daily first boss, above-level +%, below-level −50% | Hidden, invisible math. The −50% feels like a punishment nobody explained. | Keep only **party bonus** and **catch-up**, both shown as an icon on the XP bar. Cut the other 3, because zone scaling (`04` §3.4) already handles over-levelling. |
| 4 | **Zone level clamping + biome caps + Buddy Boost** (`04` §3.4, §7.3) | Three rules for "how hard is this zone?" | Player-facing rule: **"Zones grow with you."** Show only Recommended Power. Keep the clamp as an internal tuning rule and keep it out of any UI or tooltip. |
| 5 | **Forge: Reforge with doubling cost + Empower Legendary** (`03` §7) | Pick a line, pay, keep-new/keep-old, then the cost doubles. This needs a guided tutorial (`03` admits it) and it is 2 buttons. | One button at launch: **Upgrade** (+1 item level for Gold, fixed visible price). Move Reforge to post-launch, or to L30+ with its own Simple Mode. Empower merges into Upgrade. |
| 6 | **Bag + Stash + Overflow Pouch + auto-sell setting + Sell junk + Lock + Auto-sort toggle** (`03` §6) | That is 3 containers and 4 rules for "where did my item go?" | Bag + Stash only. When the bag is full, auto-sell Commons/Magics and **send Rare+ to the Stash** (no Pouch). Cut the Auto-sort toggle (always sort). Keep Lock. |
| 7 | **8 stats** (`03` §3) incl. Attack Speed ("basic attacks and channels only"), Health on Kill, Skill Boost | "Channels" is jargon. Attack Speed vs Cooldown is a subtle split. | **5 stats:** Damage, Health, Crit Chance, Cooldown, Move Speed. Cut Skill Boost (contradiction), fold Attack Speed into Cooldown/attack rate, cut Health on Kill (healing comes from orbs). |
| 8 | **Shardbook** (`03` §4) + **Shard Memories** (`04`, already post-launch) + **Hall of Light** (`07`) + **Show-off Stage** (`07`) | 4 "look at collection / show off" things. | Launch with **Show-off Stage only** (the Inspect tap covers Legendaries). Move Shardbook to Season 2. Cut Hall of Light. |
| 9 | **Rift Lives** from Tier 10 (`04` §8.3) | The first "run over" state in the game arrives at the very end. | Keep it, but show it **only as 5 lanterns** with no rule text. Players who never reach T10 never see it. Fine. (Low priority.) |
| 10 | **Rift Twists**: 8 + 1 per season (`04` §8.4) | They are OK (1 icon, ≤ 4 words), but 8 at launch is content scope, not simplicity. | Launch with **4 Twists**. |
| 11 | **Season Track with a free lane, a paid lane, progress units, bonus units, Gold caches after 30** (`07` §2.4) | "Units" is math. Two lanes on one bar is standard on Roblox, so acceptable. | Show it as **1 bar = 1 step per zone clear** (Rift = 2, Bounty = 2, party = +1 hidden). Never show "units". |
| 12 | **Welcome Gifts + Bounties + Bounty banking + Bounty Chest + Season Track + Gold Rush + mini-events + Rift Race + holiday events** (`04`, `07`) | For a new player this is 4 reward clocks before level 15. | Welcome Gifts and Bounties only in the first week. Season bar from L12 (already). Events only change the **hub banner**, as `04` says. Cut **Rift Race** (overlaps leaderboards). |
| 13 | **Hub: 8 stations + Prism + Show-off Stage + Hall of Light + Welcome box + 2–3 NPC names** (`04`, `07`) | `04` says the hub is ≤ 15 s to cross and "like a clock face", but it is getting crowded. | **6 stations max:** Map, Hero, Stash, Forge, Party+Bounties board (merge them into one "Board"), Shop/Wardrobe. Show-off Stage sits in the middle by the Prism. Rift Gate replaces nothing: it appears **on the Map** (as `05` §5.3 already suggests), not as a 7th station. |
| 14 | **Menu wheel "Hero" tile** holds skills, Sparks, Season Track and the Looks shop (`05`, `07`) | "Where is the shop?" "In the Hero tile." Not intuitive. | Wheel tiles: **Bag, Hero, Map, Party, Shop, Settings**. Shardbook is cut (see #8), so the slot is free for Shop. Season bar lives on the hub HUD. |
| 15 | **Status/feedback words**: "Downed", "Recommended Power", "iLvl", "Overflow", "Empower", "Reforge", "Trait", "Spark", "Twist", "Tier" | Too much vocabulary for one game. | See the glossary cut in §3. |

---

## 3. Jargon and naming: the "Shard" problem

Words with **Shard-** a new player meets: Shardfall, Shardbearer, Shard Wells, Shardlings, Shard Geyser, Shard Rifts, Shard Storm, Shardborn, Shard Magenta, Shardbook, Shard Memories, Shard Pass. **12 compound words.** A kid cannot tell the healing fountain (Shard Well) from the endgame (Shard Rift) from the paid pass (Shard Pass). The word "Spark" has the same problem: it is the upgrade system, part of two skill names (*Spark Wrench*, Brann's *Spark Finish*) and a color name (*Spark White*).

**Fix: one plain word per thing; keep "Shard" only for the lore and the title.**

| Now | Player-facing name |
|---|---|
| Shard Well | **Healing Fountain** |
| Shard Rifts / Rift Gate | **Rifts** (endgame only) |
| Shard Pass | **Season Pass** |
| Shardbook | **Collection** (post-launch) |
| Shard Geyser (bonus room) | **Crystal Smash** |
| Shard Storm (Twist) | **Laser Floor** |
| Shardlings (tutorial enemy) | **Crystal Crabs** |
| Spark Wrench / Spark Finish (skills) | **Bolt Wrench** / **Big Finish** |
| Trait | **Special** ("Brann's Special: tougher when surrounded"); not "Power-Up", which clashes with the Power number |
| Recommended Power | Show **⚡120** + ✓ or ! — no label text at all |
| Bounties | **Daily Goals** |
| Downed | (no word) cyan ring + "stand here" icon only |
| Champion | **Mini-boss** |

Also keep **one guide character** (Lumi). Cut "The Keeper", Captain Wix, Pip the cat and Dorra the Smith *as named speakers*. The stations can still have characters; they just don't need names a kid has to remember.

---

## 4. Cut list (recommended scope reductions for launch)

**Cut now (they add explanation cost without supporting a pillar):**
1. Skill Boost stat (contradiction) → **5 stats total**.
2. Overflow Pouch + Big Bag Charm pass → Rare+ goes straight to the Stash.
3. Loadouts (2 free + paid 3rd).
4. Trait Sparks I and III (keep one, at L30).
5. Reforge's doubling cost and the Empower button → one fixed-price **Upgrade** button.
6. 3 of the 5 XP modifiers.
7. Hall of Light, Rift Race, The Keeper NPC.
8. Shardbook → Season 2.
9. Click-to-move on PC; hub camera snap-rotation (`06` §6, an extra control the vision did not ask for).
10. Auto-sort toggle and the Auto-sell **Common + Magic** option (keep On/Off).

**Shrink:** Rift Twists 8 → 4; Rift tiers 30 → 20 at launch; launch biomes 5 → 3 with a level cap of 30 (`04` asks this itself, and it also shortens the time to the endgame for kids).

**Keep, they are great for onboarding:** the in-hub prologue with no teleport (`06` §14), the dodge slow-motion moment, Simple Mode on first open of every screen, the golden floor trail, the ghost hand, the green ▲, auto-junk, per-player loot, free respec, no death penalty, the "never sell" list, no trading, the friend-join note during the prologue.

---

## 5. Onboarding walkthrough as a 12-year-old (what still trips me up)

| Minute | What I see | Problem | Fix |
|---|---|---|---|
| 0:00 | 3 statues: Brann, Vela, Mox | ★★ "Medium" Vela with "never where you hit" fantasy text: fine. The **Trait** sentence is shown nowhere yet. Good. | — |
| 0:30 | "Hold to attack!" | On PC the ghost shows LMB, on console a ghost X/□ (contradicts RT). | §1.3. |
| 1:00 | Bag opens in Simple Mode | Bag shows "Gold 12.4K", Sort and Sell junk in the wireframe; Simple Mode hides them. Good. | Also hide the Power number until L2, so the first card shows only ▲ +40. |
| 1:30 | Dodge slow-mo | Excellent. | — |
| 4:00 | "Gold name = strong enemy!" | Gold name vs Gold currency vs gold loot beam (Rare is gold-yellow). Three meanings of gold. | Make the elite nameplate **purple with a crown icon**, or say "Crown = strong enemy!". |
| 6:30 | Boss | Fine. | — |
| 10:30 | Hub | Many dim stations with "Lv 8", "Lv 9" ... plus a gift box, plus other players. | With the 6-station hub, only 3 dim stations are visible. Put the Welcome box on L11 (§1.2). |
| 11:00 | Map: "Play Solo" / "Play with Friends" | "Play with Friends" before Party unlocks (L7) leads nowhere if I have no friends online. | At L6 show **Play** only. "Play with Friends" appears at L7 together with Quick Play. |
| 13:00 | First Spark card | "Change anytime in the hub" is good. | Card copy must avoid numbers ("−35% damage each" in *Split Shot*). Rule: Spark cards use **words and an icon**, no % at all. |
| Later | Tooltips | `02` example Sparks have %, "charges", "root", "pierce". | Add these to the glossary: **charges** → "uses", **root** → "freeze in place", **pierce** → "goes through". |

**Hard-number check:** `05` says ~14 prompts in 15 minutes and 3 guided moments. Good. With the ladder fix, the first 15 minutes contain 5 unlock toasts. Keep it at that.

---

## 6. Torchlight: Infinite (and other IP) closeness check

Overall the docs are clean: all names, heroes, enemies, biomes and bosses are original, and every doc carries the "inspired by" note. Points to watch:

| Item | Risk | Fix |
|---|---|---|
| Hero **"Trait"** as the per-hero unique mechanic (`02`) | Torchlight: Infinite's hero identity system is built on hero **Traits**. The *word plus the role* together is a close echo. | Rename it **Special** (also simpler, see §3). |
| **Rifts with numbered tiers + solo/party leaderboards** (`04` §8) | Generic, but the exact package (endless numbered "Rift" tiers + a boss "Guardian" + weekly solo/party boards) is very close to Diablo III's Greater Rifts, including the word "Guardian". | Rename it something original that fits the lore: **Prism Climb** / **Crack Tiers**, and change "Rift Guardian" to **Crack Keeper**. |
| Legendary = **orange** + sky beam, Rare = yellow, Magic = blue (`00`, `03`) | This is a genre convention (Diablo/Torchlight/PoE), not protectable IP. OK. | Keep it, and give our beams a distinct shape (star top, as `06` already says). |
| **Season Pass** with free + paid lanes | Industry-standard pattern. OK. | — |
| Pet/companion summoner (Mox + Gizmo) | Torchlight's series identity includes pets. Gizmo is a robot tied to one hero, so it is distinct. OK. | Don't add a general "pet for every hero" system later without a fresh IP check. |
| Hub "Lumen Square", currency "Gold", "Forge" | Generic. OK. | Run the title trademark check (`00` open question) and include "Shardfall" vs existing games. |

No copied UI layouts, music or level designs were found. Rule for later docs: **no TLI-specific terms** (hero names, "Pactspirit"-style companions, "Netherrealm"-style map systems, TLI currency names) even as placeholders.

---

## 7. Every system in one sentence after cuts (the test)

| System | One sentence |
|---|---|
| Controls | Move with one thumb, attack with the other, roll out of the red. |
| Heroes | Pick one of 3 heroes, and each has one Special. |
| Skills | Unlock 6 skills, put 4 on your buttons, and swap for free in the hub. |
| Sparks | Some levels let you pick 1 of 2 upgrade cards for a skill. |
| Loot | A green ▲ means better, and junk turns into Gold by itself. |
| Forge | Spend Gold to make an item stronger. |
| Zones | Follow the golden path through a few rooms and beat the boss. |
| Daily Goals | Finish 3 small goals a day for bonus loot. |
| Party | Play with up to 3 friends, and everyone gets their own loot. |
| Season Pass | Playing fills a bar, and every step gives you a cool look. |
| Rifts / Prism Climb | After the story, climb numbered floors that get harder and drop better loot. |
| Shop | Robux buys looks and comfort, never strength. |

12 systems at launch, each one sentence, no system needing more than one guided moment.

---

## Open questions

- Do we accept **3 biomes / level cap 30** at launch to cut scope and get kids to the endgame sooner, or hold 5 biomes?
- Should **Reforge** come back post-launch at all, or is a single fixed-price **Upgrade** button enough forever?
- Elite marker: **crown icon + purple nameplate**, or keep gold and accept the "gold" overload?
- Who owns the **single master unlock ladder** (recommend `05`), and do the other docs replace their ladders with a link to it?
- Final player-facing names: approve the rename table in §3 (Special, Daily Goals, Healing Fountain, Season Pass, Prism Climb) as one batch?
