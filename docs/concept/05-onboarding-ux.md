# 05 – Onboarding & UX (First 15 Minutes, Unlock Ladder, HUD, Menus)

> Owner: UX & Onboarding Designer · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md` (pillars + simplicity contract).
> Reference note: The *feel* (instant action, loot showers, clean isometric HUD) is inspired by Torchlight: Infinite. Every place, enemy, screen layout, icon and word here is original.
> **This doc owns the master unlock ladder (§3).** Every other doc links to it instead of restating it.

---

## 0. The whole thing in one sentence per system

| System | One sentence (what the player would say) |
|---|---|
| Tutorial | "The game shows me with arrows and glows, it never makes me read." |
| HUD | "My health is top-left, my 5 buttons are bottom-right, and nothing else gets in the way." |
| Bag | "Tap the bag, tap an item, press Equip if it has a green arrow." |
| Hero screen | "This is where I see my skills and pick Spark cards." |
| Map | "Tap a glowing island, then a zone, to go fight there." |
| Unlocks | "Every level gives me at most one new thing, and it glows so I find it." |

**Guided moments (the full list, 3):** Dodge (1 slow-motion moment), first equip (1 ghost-hand moment), first Spark card (1 card moment, L8). Everything else is a glow, a pulse or an arrow trail.

---

## 1. Onboarding principles

1. **Fighting within 30 seconds.** No login screen, no name entry, no settings wizard, no cutscene longer than 4 s (skippable from second 1).
2. **Show, don't tell.** Teach with a glowing target, a ghost hand (touch) / ghost key (PC) / ghost button (console), a golden arrow trail on the ground, and the world itself (a red circle *is* the lesson).
3. **Prompts are ≤ 8 words**, one at a time, top-center, big font, with an icon. They disappear on success, never on a timer only.
4. **One new thing at a time.** Never teach two things in the same 20 seconds. At most one new system per level (§3).
5. **No fail states in the prologue.** Death respawns you 2 m back with full Health.
6. **Pop-ups never during combat.** Unlocks, Sparks and menus only appear after a room clear, after a boss, or in the hub.
7. **Re-hint, don't nag.** If the asked action hasn't happened after **8 s**, the hint repeats once with a bigger ghost hand, then waits silently.
8. **Device-aware glyphs.** Every hint shows the right input from `UserInputService:GetLastInputType()` and swaps live: finger on touch, left mouse / Q / E / R / Space on PC, RT / X / Y / B / A on gamepad.
9. **Returning players skip it.** Anyone with a saved hero goes straight to the hub. A second or third hero starts at L6 in the hub (`02` §1.2); the prologue is never replayed.

---

## 2. The first 15 minutes

The prologue **Sunfall Cove** runs in its **own single-player place**, which is the game's start place (`06` §14). Slow motion, scripted drops and assists are safe there. At the end, the player teleports to the hub. Co-op begins in the hub.

### 2.1 Overview (~7 minutes of prologue)

| Time | Beat | Where | Teaches | Level |
|---|---|---|---|---|
| 0:00–0:20 | Spawn + pick hero | Sunfall Cove | Choosing | 1 |
| 0:20–0:45 | First kill | Room 1 "The Beach" | Move + Attack | 1 |
| 0:45–1:20 | First loot + first equip | Room 1 | Pickup, green ▲, Equip | 1 → 2 |
| 1:30–2:00 | First dodge | Room 2 "Broken Bridge" | Red = move, Dodge | 2 |
| 2:00–3:15 | First Skill + first crowd | Room 2 | Skill, health orbs, damage numbers | 2 → 4 |
| 3:15–4:15 | First Elite + first Rare | Room 2 (end) | Crown = strong, yellow loot, second Skill | 4 → 5 |
| 4:15–6:15 | First boss | Arena "Crackshell's Nest" | Big telegraphs, boss bar | 5 → 6 |
| 6:15–7:00 | Super + loot shower + portal | Arena | Super, portal | 6 |
| ~7:15 | Hub arrival (after a 5–10 s teleport) | Lumen Square | Map | 6 |
| 8:00–15:00 | First real zone | Glimmerwood 1-1 | Map, golden path, L7 Party, L8 Sparks | 6 → 8 |

Prologue XP is scripted so the player reaches **L2 after the first equip, L4 mid-room 2, L5 at the Elite and L6 when the boss dies.**

### 2.2 Minute by minute

**0:00 – Spawn (no menus).**
- Load screen: one still image + a spinning crystal. Then a 4 s fly-down from the cracked sky Prism to a sunny beach (any input skips).
- The player stands in front of **3 hero statues** (Brann, Vela, Mox). Prompt: **"Pick your hero!"**
- Tapping a statue plays a 3–5 s loop of its best skill and shows the one-line fantasy ("I'm a walking earthquake."), difficulty stars and a big cyan **Play** button. Brann has a "Good first pick" ribbon.
- If nothing is picked after 20 s, Brann's statue glows and bounces. Never auto-pick.

**0:20 – Move.** The hero drops in with a shockwave. A golden arrow trail leads up the beach. Ghost thumb (touch), ghost WASD (PC), ghost left stick (console). Prompt: **"Move here!"**

**0:30 – First kill.** 3 **Crystal Crabs** (Swarmers, 1–2 hits each) scuttle out of the sand. The Attack button pulses. Prompt: **"Hold to attack!"** with a ghost finger / ghost left mouse / ghost **RT**. Kills pop into Gold coins and XP sparkles with a big chime. No damage numbers yet.

**0:45 – First loot.** The 3rd crab drops a scripted **Magic (blue) weapon** with a beam; its label shows **▲ +40**. Prompt: **"Grab it!"** It flies to the Bag icon, which wiggles with a green ▲ badge.

**1:00 – First equip (guided moment #1).**
- The Bag icon glows; a ghost hand taps it. Prompt: **"Tap your bag."**
- The Bag opens in **Simple Mode**: the new item is selected; the compare card shows only **▲ +40** (no Power number yet); one big green **Equip** button glows. Prompt: **"Equip it!"**
- On equip: the hero's weapon changes, a ring of light pulses, the Bag closes after 1 s. The ⚡ Power number appears on the HUD for the first time and counts up.

**1:20 – Level 2.** Level-up fountain, fanfare. The first **Skill** button appears with a sparkle and waits.

**1:30 – First dodge (guided moment #2).**
- Room 2 "Broken Bridge". A Brute (big boar) winds up; a **red circle** appears under the player. The prologue server slows to **20% speed** until the player rolls (max 6 s, then the circle fades harmlessly).
- Dodge pulses. Prompt: **"Red means move! Tap Dodge!"** (PC shows Space, console A/✕).
- On success: cyan flash, "whoosh", time snaps back; the Brute's slam hits sand and it is stunned for 2 s (prologue-only reward window). If the player is hit anyway, there is no damage and the circle repeats once.
- With "slow motion off" in Settings, the lesson simply pauses instead.

**2:00 – First Skill + damage numbers.** White damage numbers fade in. A clump of 6 Crystal Crabs spawns. Prompt: **"New skill! Tap the glowing button."** The skill is picked per hero to clear a clump (Brann Leap Slam, Vela Arrow Rain, Mox Turret Pop).

**2:30 – First crowd and first orb.** 12–15 crabs in waves, no prompts. When the player first drops under 60% Health, a kill drops a **green health orb** with a trail to it. Commons with ▼ auto-sell into Gold floaties so the floor stays clean.

**3:15 – Level 4.** Second **Skill** appears with a sparkle: **"New skill unlocked!"** Optional hint later: "Drag a skill to aim it".

**3:45 – First Elite.** A Brute with a **purple nameplate, a crown icon** and one modifier icon ("Big"). Prompt (once): **"Crown = strong enemy!"** It drops 3 health orbs and a guaranteed **Rare (yellow)** item.

**4:15 – Healing Fountain + boss door.** A fountain before the boss door heals fully with a splash. The door shows a crab icon and a red pulsing frame and opens when the player walks up. **L5** arrives around here (Charm slot, quietly).

**4:30 – First boss: "Old Crackshell".**
- 2 s name card, camera pulls to the far preset, boss bar slides in.
- **Tutorial exception (labelled, `01` §13):** **2 attacks**, each with a ≥ 1 s red telegraph: *Claw Sweep* (red cone) and *Shell Drop* (a red circle follows you for 1 s, then locks).
- **Phase 2 at 50%:** the shell cracks, 4 health orbs drop, a few crabs join, the boss gets faster. No new attack.
- Tuned for **90–120 s** using Attack + 2 Skills + Dodge. If the player dies twice, the boss quietly takes +25% damage (prologue only).

**6:15 – Level 6 + Super.** When the boss dies, the **Super** button unlocks with a glow: **"Your Super is ready!"** The player gets a free cast on the remaining crabs.

**6:30 – Loot shower + portal.** Gold, 4–6 items and **one guaranteed Rare for the weakest slot**; the Bag icon shows a green ▲ (no forced prompt). A cyan portal opens: **"Step in to go home!"** Save icon spins ("Saved"). The prologue never shows again.

**~7:15 – Hub: Lumen Square.**
- The teleport screen shows the hub art + "Your town is waiting!".
- The player lands next to the **Map** (glowing); other players are visible. Lit stations: **Map, Hero, Stash**. Exactly **three dim** stations with a padlock and a level: **Board (Lv 7), Forge (Lv 9), Shop (Lv 15)**. No gift box yet.
- Prompt: **"Tap the Map to adventure!"** with a golden trail 8 studs long.

**7:30 – Map (first menu with a choice).** One lit island (**Glimmerwood**, ✓), others are dark silhouettes. Tapping it shows zone 1-1 lit. **One button: Play.** ("Play with Friends" appears at L7.)

**8:00 – First real zone.** Glimmerwood 1-1. No more scripted moments. Lumi's one line plays at the entrance.

**~10:00 – Level 7.** After the room clears: toast **"Play with friends here!"**; the Board will glow in the hub; the Map gets **Play with Friends**. If a Roblox friend is online in the game, a small hub card says "Friend online! Tap to team up." (hub only, never in a zone).

**~14:00 – Level 8: first Spark (guided moment #3).** After a room clear, two big cards side by side, one glowing. Prompt: **"Pick one upgrade!"** Footer: "Change anytime in the hub." No wrong answer.

**Exit check at minute 15:** picked a hero, killed ~120 enemies, equipped 2–4 items, dodged on purpose, used all 4 skills, beaten a boss, seen the hub, used the Map, made 1 Spark choice, read **~14 prompts of ≤ 8 words**.

### 2.3 Failsafes

| Problem | What happens |
|---|---|
| Idle 8 s on a prompt | Prompt repeats once with a bigger ghost hand + a soft "ding". |
| Idle 60 s | A friendly "Still there?" bubble from the hero. Never kicks in the prologue. |
| Wanders off the path | Invisible soft walls; the trail re-points. |
| Dies in the prologue | Respawn 2 m back with full Health, no countdown. |
| Dies twice to the boss | Invisible +25% damage assist. |
| Leaves mid-prologue | Hero, level and **"scripted loot granted" flags** save at each room; they rejoin at the last room without re-rolling guaranteed drops. |
| Teleport to the hub fails | Retry twice, then show "Try again" with the profile still loaded. |
| Joins a friend directly (Roblox "Join") without a save | They are sent to the prologue first. The friend sees "Your friend is learning! They'll join soon." When the prologue ends, the new player is teleported to the friend's hub server if it has room. |

---

## 3. The master unlock ladder

**One rule:** at most one new **system** per level. Gear slots, the Stash chest and world lessons (damage numbers, orbs, Elites) are quiet additions, not systems.

| Level | The one new thing (glow + toast) | Quiet additions (no prompt) | Where |
|---|---|---|---|
| 1 | Move, Attack, Dodge, pickup, equip | Weapon + Armor slots, Gold counter | Prologue |
| 2 | **Skill** (first) | Helmet slot | Prologue |
| 3 | — | Boots slot, damage numbers, health orbs | Prologue |
| 4 | **Skill** (second) | Gloves slot | Prologue |
| 5 | — (Elites with a crown, taught by the world) | Charm slot, auto-sell notice | Prologue |
| 6 | **Super** → boss → **Hub + Map** (the hub is a place; accepted exception) | Hero station, Stash chest | Prologue end / hub |
| 7 | **Party** (Board lights up, Map gets "Play with Friends") | Party tile on the Menu wheel | Hub |
| 8 | **Sparks** (first card) | — | After a room clear |
| 9 | **Forge** (Upgrade, first one free) | "Sell junk" button in the Bag | Hub |
| 10 | **Daily Goals** (tab on the Board) | — | Hub |
| 11 | **Welcome Gifts** (gift box on the hub HUD) | — | Hub |
| 12 | **Season bar** on the hub HUD (only once a season is live, post-launch) · later also skill swapping when skills 5–6 ship | — | Hub |
| 13 | **Orbs** (first Swirl Orb drops; Forge Craft tab glows) | Currency row in the Bag | Zone → Hub |
| 14 | **Runes** (first Rune drops; sockets glow on the Hero screen; elements + combos come with it) | — | Zone → Hub |
| 15 | **Shop** (station glows, Shop tile appears) | — | Hub |
| 16 | — (Special Spark card) | — | After a room clear |
| 17 | **Flow** (meter appears on the HUD) | — | Zone |
| 18 | **Weapon swap** (second weapon slot, Swap button) | — | Zone |
| 20 | **Market** (Forge Market tab glows) | Free 3rd Stash tab | Hub |
| Story complete (~L22–25) | **Tiers** (Tier selector on the Map) | — | Map |
| First Hard clear | **Prism Rifts + Prism Climb** (crack on the Map) | — | Map |
| 25 | **Mastery** (XP bar turns into the Mastery bar) | — | Anywhere |

Notes:
- L6 holds the Super and the hub: they arrive minutes apart (boss death, then teleport). Accepted exception, signed off in `GDD.md`.
- Spark cards after the first (L13, L16, L19, L22) are not new systems; they reuse the L8 card.
- The first Legendary (Old Thornhorn, ~L12) shows one toast: "Legendary! It has a special power."

### 3.1 How an unlock is presented (always the same 3 steps)
1. **Toast** at the top after combat ends: icon + ≤ 8 words ("Forge unlocked! Make gear stronger.").
2. **Glow + golden trail** in the hub to the station, or a pulse on the HUD button.
3. **First open = Simple Mode:** one obvious action highlighted. Pressing it ends that system's tutorial forever.

---

## 4. HUD

### 4.1 Principles
- **The center 60% of the screen is sacred:** only damage numbers, loot labels and prompts appear there.
- **5 HUD zones:** top-left (you), top-center (prompts/boss), top-right (map/menu), bottom-left (move), bottom-right (buttons).
- Respect Roblox insets (`ScreenInsets = DeviceSafeInsets`) so notches and the Roblox top bar never cover UI.
- Scale-based sizes with `UIScale` + `UIAspectRatioConstraint`, tested at 16:9, 19.5:9 and 4:3.
- In zones: chat collapsed by default (bubble chat on), jump button hidden, player list hidden.

### 4.2 Mobile (landscape, primary)
```
+--------------------------------------------------------------------------+
| [♥■■■■■■■□□ 820]  Lv 6 ▓▓▓▓░░ XP      [ PROMPT / BOSS BAR ]   [▣ map] [≡] |
| [⚡ 214 ▲]   [party: ◉◉◉ mini HP]                               [🎒 bag ▲]|
|                                                                          |
|                         (sacred center: no UI)                           |
|                                                                          |
|                                                  (SKILL)                 |
|   (  floating   )                       (SKILL)          (SUPER)         |
|   (  joystick   )                                                        |
|                                         [DODGE ••]   (  ATTACK  )        |
+--------------------------------------------------------------------------+
```
| Element | Spec |
|---|---|
| Health bar | Top-left, 30% width, number on the bar, white overlay for shields. Low Health = edge pulse. |
| Level + XP | Thin bar under Health; level in a circle; party (two-heads) and catch-up (×2) icons when active. |
| Power | "⚡ 214" with a green ▲ that flashes for 2 s after an upgrade. Hidden until the first equip. |
| Party | Up to 3 mini portraits with Health bars. A fallen ally shows a cyan ring icon. |
| Minimap | Top-right, round, north-up. Shows exit, Healing Fountain, Legendary stars, bad-luck meter below. Tap = room map. |
| Menu ≡ | Opens the Menu wheel (§5). |
| Bag | Under the minimap; wiggles on pickup; green ▲ badge if an upgrade waits. |
| Buttons | Attack ≈ 90 px, Skill/Skill/Super ≈ 64 px in an arc, 48×48 dp min hit area, 12 dp spacing, cooldown sweep, spark badge when a Spark is picked, Dodge shows 2 pips. |
| Joystick | Floating, left 40% of the screen. |
| Prompt slot | Top-center, one line, ≤ 8 words, icon left. Under the boss bar during bosses. |

### 4.3 PC (mouse + keyboard)
```
+--------------------------------------------------------------------------+
| [♥■■■■■■□□ 820] Lv 6 ▓▓▓░ XP    [ PROMPT / BOSS BAR ]       [minimap]    |
| [⚡ 214 ▲] [party]                                           [B][M][H][≡] |
|                                                                          |
|                        (sacred center: no UI)                            |
|                                                                          |
|                 [LMB][ Q ][ E ][ R ]  [Space ••]                         |
+--------------------------------------------------------------------------+
```
- Button bar bottom-center: **Attack (LMB) · Skill (Q) · Skill (E) · Super (R) · Dodge (Space)**. Rebinding in Settings.
- Hotkeys: **B** = Bag, **M** = Map, **H** = Hero, **Esc** = Menu/close.
- WASD movement only (no click-to-move).

### 4.4 Console (gamepad)
- PC layout with controller glyphs (`UserInputService:GetImageForKeyCode`): **RT** Attack, **X / Y / B** Skill / Skill / Super, **A** Dodge.
- **View** opens the Menu wheel; D-pad Up = Bag, D-pad Right = Map. Menus navigable with `GuiService.SelectedObject` and thick cyan focus rings.
- Text minimum 24 px at 1080p.

### 4.5 Hub HUD (Lumen Square)
- Combat buttons hide. One **"Adventure!"** button bottom-right runs to the Map (press twice to open it).
- Station markers float over each station; locked ones show "🔒 Lv 9".
- From L11: a **gift box** icon (Welcome Gifts). From L12 when a season is live: a thin **Season bar** with the next reward and the step number ("Step 7"), never "units".

---

## 5. Menus (wireframes)

**Menu rule:** full-screen on phones, centered panel on PC/console, big **✕** (≥ 56 dp), closes with Esc / B / back-swipe, **never pauses** (multiplayer). In zones, a red pulsing edge warns when enemies are within 20 studs.

**Menu wheel (≡), max 6 tiles:** **Bag, Hero, Map, Party, Shop, Settings.** A tile appears only when its system is unlocked (Party at L7, Shop at L15).

### 5.1 Bag
```
+---------------------------------------------------------------+
| BAG                         Gold 12.4K             [Sell junk] ✕|
+------------------------+--------------------------------------+
|        [Helmet]        | [■][■][■][■][■][■]                   |
| [Weapon] (HERO) [Charm]| [■][■][■][■][■][■]   30 slots, 5×6   |
| [Gloves]       [Armor] | [■][■][■][■][■][■]   always sorted   |
|        [Boots]         | [■][■][■][■][■][■]   ▲/▼ corner badge|
|   ⚡ 214               | [■][■][■][■][■][■]                   |
+------------------------+--------------------------------------+
| COMPARE CARD (when an item is tapped)                         |
|  NEW: Sunsteel Hammer ▲ +40   |   WORN: Driftwood Mallet      |
|  +38 Damage                   |   +22 Damage                  |
|  −6% Cooldown                 |   +40 Health                  |
|        [  EQUIP  ]  [ Lock 🔒 ]  [ Sell → +18 Gold ]           |
+---------------------------------------------------------------+
```
- Left: a 3D `ViewportFrame` of the hero in their gear; locked slots show "Lv 4".
- Right: the 30-slot Bag (shared by all heroes). Each cell: icon, rarity background + shape marker, ▲/▼ badge.
- **Simple Mode** (until L9): only **Equip** and ✕; no Sell, no Sell junk. Auto-sell handles junk until the Forge.
- Long-press (touch) / right-click (PC) = Lock. Double-tap = quick equip.
- In the hub, the Stash opens as a second grid next to the Bag; tap moves an item across.

### 5.2 Hero screen
```
+---------------------------------------------------------------+
| HERO: Brann the Anvil   Lv 8 ▓▓▓░░   ⚡ 214                   ✕ |
+---------------------------------------------------------------+
| YOUR BUTTONS                                                  |
| ( ATTACK )  ( SKILL )   ( SKILL )   ( SUPER )      [Dodge]    |
|  Hammer      Leap        Anvil       Spinning                 |
|  Swing ✦     Slam        Drop        Storm                    |
|  [! Spark]                                                    |
+---------------------------------------------------------------+
| SPECIAL: Crowd Brace — Take less damage near 3+ enemies.      |
+---------------------------------------------------------------+
| [ Switch hero ]  (hub only)                                   |
+---------------------------------------------------------------+
```
- Tap a skill = a 4 s looping clip + one sentence + its Spark (A/B) if unlocked. ✦ = Spark picked.
- **Spark card view:** two big cards (≥ 40% width each on phone), icon + name + ≤ 12 words, no numbers. Tap one → it flips and sparkles. Footer: "Change anytime in the hub."
- An unpicked Spark shows a "!" on the skill and on the Hero tile.

### 5.3 Map
```
+---------------------------------------------------------------+
| MAP                                                        ✕  |
|   (Glimmerwood ✓)-----(Coralcrest Shores 🔒)-----( ? )--( ? )  |
|                                                               |
|   GLIMMERWOOD:  [1-1 ✓]  [1-2 ⚡150 !]  [1-3 🔒]               |
|   Selected: Lanternroot Path   ⚡120 ✓   Mini-boss: (icon)     |
|                                                               |
|   [        PLAY        ]     [  PLAY WITH FRIENDS (L7+)  ]    |
+---------------------------------------------------------------+
```
- A painted low-poly diorama. **Pins are islands (biomes);** tapping one shows its 3 zones.
- Each zone shows **⚡ recommended** with a green ✓ (you are at or above it) or an orange **!** (might be hard). This is the only difficulty marker.
- After the story, **Prism Climb** appears as a glowing crack with a Floor picker.
- In zones, the same screen shows the room map.

### 5.4 Party (L7+)
One panel: your party (up to 4 portraits), **Invite friends** (`SocialService:PromptGameInvite`), **Open parties on this server** (max 6 rows: host, zone, ⚡), **Leave**. Nothing else.

### 5.5 Settings (max 4 tabs)
- **Controls:** button size S/M/L, opacity, left-handed layout, Auto-Attack, PC/console rebinding.
- **Display:** UI scale (80–130%), damage numbers All/Mine/Off, screen shake Off/Low/Full, Battery Saver, ally VFX opacity.
- **Accessibility:** see §7, plus the **ⓘ glossary** of every player-facing word.
- **Loot:** Auto-sell On/Off.

---

## 6. Tooltips

**Rule:** a tooltip is ≤ 15 words, icon first, never scrolls.

| Type | Layout | Example |
|---|---|---|
| Item | Name (rarity color) · ▲/▼ · up to 4 lines · Legendary power in orange | **Sunsteel Hammer** ▲ +40 / +38 Damage / −6% Cooldown |
| Skill | Name · 1 sentence · cooldown icon + seconds | **Leap Slam**: Jump and smash the ground. ⟳ 6 s |
| Stat word | 1 sentence | **Crit Chance**: Sometimes hit for double damage. |
| Station | Name · "🔒 Lv 9" · 1 sentence | **Forge**: Spend Gold to make an item stronger. |
| Elite modifier | icon · 1 sentence | **Fast**: This enemy runs very quickly. |

- PC = hover (0.3 s). Touch = tap in a menu (never in combat). Console = focus.
- Hidden from players: item level, formulas, percentage breakdowns. Power is the one number.

---

## 7. Accessibility

| Area | Feature |
|---|---|
| Color blindness | Rarity = color + shape marker; danger = red + hatch pattern; ▲/▼ shapes; Elites = crown icon. Protanopia/Deuteranopia/Tritanopia presets. |
| Reading | Prompts ≤ 8 words, tooltips ≤ 15, an icon + ghost demo on every prompt. |
| Text size | UI scale 80–130%; min 18 px on phone, 24 px on TV. Fonts: `FredokaOne` + `BuilderSans`. |
| Motion | Shake setting, "reduce flashes", slow motion can be turned off (the dodge lesson then pauses). |
| Motor | Auto-Attack, button size L, hold-to-repeat, no rapid tapping, no timed menus, generous dodge timing. |
| Hearing | Every important sound has a visual twin. No spoken dialogue; subtitles for barks. |
| Language | English base text in one text table, short and literal; Roblox auto-translation is on for other languages, and fixed-size labels shrink rather than clip (owner decision 2026-12-02). |
| Cognitive | One prompt at a time, no timers on decisions, free Spark changes, confirm before selling Rare+, Lock. |

---

## 8. Feedback and notifications

- **Toast queue:** max 1 visible, 3 queued. Priority: Boss/Legendary > Unlock > Daily Goal > Social.
- **Numbers count up** (Power, Gold, XP) over 0.4 s with a tick.
- **Every button press** has a 0.1 s bounce and a click.
- **No "!" spam:** a "!" dot only exists for something you can act on now (unpicked Spark, unseen upgrade, finished goal, unopened gift).

---

## 9. Roblox implementation notes

- `ScreenGui`s with `ResetOnSpawn = false`. The tutorial state machine is client-side, but **completion flags are saved server-side** (`tutorial = {prologueDone, equipTaught, dodgeTaught, sparkTaught, scriptedLootGranted = {...}, unlocksSeen = {...}}`).
- The prologue's scripted drops and assists are **server-decided** like all loot.
- Slow motion only exists in the single-player prologue place (one server time scale, `06` §17).
- Menus reuse one pooled grid of frames; the hero `ViewportFrame` renders only while the Bag is open.
- **FTUE funnel** (`AnalyticsService`): hero picked → first kill → first equip → first dodge → boss start → boss kill → hub reached → first zone started → L8 → D1 return. Targets: ≥ 85% reach the boss kill, ≥ 75% reach the hub.

---

## 10. Simplicity contract check

| Contract rule | How this doc complies |
|---|---|
| One sentence per system | §0 |
| 5 buttons | Attack, Skill, Skill, Super, Dodge; the hub swaps them for 1 "Adventure!" button |
| Better is obvious | ▲/▼ on labels, cells, compare card and HUD Power |
| No mandatory reading | ~14 prompts in 15 minutes; 3 guided moments |
| Server decides | Scripted loot and assists are server-side |
| Mobile first | Phone layouts first; 48 dp targets; sacred center |
| Gradual unlocks | §3 is the master ladder |

---

## Open questions

- **"Skip to friend" during the prologue:** not at launch (the prologue is now ~7 min). Revisit if the friend-join funnel shows drop-off (`DECISIONS.md`).
- Is the **5–10 s teleport at ~7 min** acceptable on low-end phones, or do we need a richer loading screen (a mini "your loot" recap)?
- Should the **Season bar** show the next reward's picture or just the step number on small phones?
