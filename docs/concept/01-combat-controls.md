# 01 – Combat & Controls

> Owner: Combat Designer · Status: **v2 (aligned with `GDD.md`)** · Stays inside `00-vision.md` (pillars + simplicity contract).
> Reference note: The fast, crowd-smashing isometric combat *feel* is inspired by Torchlight: Infinite. Every skill, enemy, name, sound and UI element here is original.
> Unlock levels are owned by `05-onboarding-ux.md` §3 (master ladder). This doc only links to it.

---

## 0. Combat in one sentence

**Move with one thumb, smash with the other, roll out of the red.**

Every system below has its own one-sentence rule (marked **Rule:**). If a rule needs a second sentence, it is too complicated.

---

## 1. Design goals (checked against the pillars)

| Pillar | What combat must deliver | Measurable target |
|--------|--------------------------|-------------------|
| Instant Fun | You hit something in the first 30 s, with no setup | First enemy within 10 s of spawning in the prologue |
| Juicy Loot | Kills feel like piñatas | Every kill gives a VFX burst + sound + a chance of orbs/loot |
| Readable Chaos | Danger is always visible, even on a phone | Every enemy hit telegraphs ≥ 0.5 s (bosses ≥ 1 s) in red |
| Better Together | Allies never hurt or slow you down | No friendly fire, no body-blocking, revive without a button |

---

## 2. The button budget (5 buttons, never more)

**Rule:** You have Attack, two Skills, a Super and Dodge, and that's all.

These are the **only player-facing names** for the buttons, in every doc, tooltip, prompt and menu. Internal slot IDs (`attack`, `skill1`, `skill2`, `super`, `dodge`) are for code and config only.

| Slot | Player name | Cooldown | What it is |
|------|-------------|----------|------------|
| 1 | **Attack** | None (hold to repeat) | The hero's basic attack. Always available. |
| 2 | **Skill** (left) | 5–8 s | A quick utility or damage skill (leap, volley, turret). |
| 3 | **Skill** (right) | 8–12 s | A crowd-clearing skill (area hit, mine, rain). |
| 4 | **Super** | 20–30 s | The "wow" moment. The button pulses and glows when ready. |
| 5 | **Dodge** | 2 charges, 3 s recharge each | A roll that makes you briefly untouchable. |

- Pickup is **not** a combat button. Gold, health orbs and XP auto-collect. Gear is picked up by tapping its label or walking over it (§8).
- Which skill sits in which slot per hero is in `02-heroes-progression.md` §2. At launch every hero has exactly 4 skills, one per slot.
- If a skill has a **Spark** picked, its button shows a small spark badge (`02` §3).

### Cooldowns, not mana

**Rule:** Skills recharge on a timer, and the button shows a sweeping clock until it is ready.

- No mana bar, no resource rules, no potions. "Wait for the circle to fill" is readable for a 9-year-old.
- Items may lower cooldowns ("−10% Cooldown"), which stays one plain stat.
- Cooldown UI: a radial dark sweep plus a big number for the last 3 s, then a white flash and a soft "ding" when ready. The Super also gets a glow ring.

---

## 3. Movement

**Rule:** You run where you point, and you can keep running while you attack.

| Value | Number | Notes |
|-------|--------|-------|
| Base move speed | 18 studs/s | Slightly above the Roblox default so it feels snappy |
| Move speed while holding Attack | 70% (12.6 studs/s) | Kiting stays possible |
| Root time on cast | ≤ 0.3 s | The Super may root for up to 0.6 s |
| Turn speed | Instant | Heroes snap to face their target |
| Hub move speed | 22 studs/s | No combat in the hub |
| Collision | Players pass through players **and** enemies never move players | No body-blocking, no rubber-banding |

- Move Speed from items is capped at **+30%** so the camera and telegraphs stay readable.
- **No jumping in zones.** The Roblox jump is disabled there. Height changes use ramps.
- **Enemies never displace players** (no push, no pull, no knockback on players). Player characters are client-owned, and the server cannot push them without rubber-banding on mobile. An enemy "shove" is a visual squash only.

---

## 4. Targeting & aim

**Rule:** Your attacks auto-aim at the closest enemy in front of you, unless you aim them yourself.

### Auto-aim (default on every device)
1. Look for enemies inside a **90° cone** in the move/facing direction, within the skill's range (110° on gamepad).
2. Pick the **closest** one. Ties go to the lower-health one.
3. If none is in the cone, pick the closest enemy within **8 studs** in any direction.
4. If there is still none, fire in the facing direction.
5. **Sticky target:** keep the same target while you hold Attack and it stays in range. Bosses are preferred over adds when in range.

The current target gets a **small white chevron** over its head. There is no lock-on button.

### Manual aim (optional, never required)
- **Touch:** press a skill button and **drag** it. A cyan ground arrow/circle shows where it will land; releasing casts. Dragging back to the button cancels.
- **Mouse:** skills always fire toward the cursor.
- **Gamepad:** the right stick overrides auto-aim while held.

> Optional hint at L4 only: "Drag a skill to aim it" (5 words). Never needed to beat launch content.

### Skill shapes (only 5)
Every skill uses one of these, so players learn 5 shapes, not 50 skills:
**Melee arc · Projectile · Ground circle · Dash line · Self aura.**

---

## 5. Dodge

**Rule:** Tap Dodge to roll, and you can't be hit while rolling.

| Value | Number |
|-------|--------|
| Distance | 7 studs |
| Duration | 0.35 s |
| Invulnerable window | First 0.25 s (+ server grace, §14) |
| Charges | 2 (2 pips on the button) |
| Recharge | 3 s per charge |
| Direction | Joystick/WASD direction; with no input, the facing direction (PC: toward the cursor) |
| Cancels | Dodge cancels any skill animation after the cast is accepted |

- Dodging through enemies is allowed.
- A **perfect dodge** (within 0.15 s of a hit) gives a cyan flash and a "whoosh". Cosmetic only.
- Dodge works from second 1; the first red circle in the prologue teaches it (`05` §2).

---

## 6. Health, healing and staying alive

**Rule:** Grab green orbs to heal, and you slowly heal when out of a fight.

- **No potion button.** Healing comes from:
  - **Health orbs** (green, auto-pickup within 6 studs): heal 20% max Health. ~1 in 8 regular kills, always from Elites (3 orbs) and at boss phase changes (4 orbs).
  - **Out-of-combat regen:** after 4 s without taking or dealing damage, heal 10% max Health per second.
  - **Healing Fountain:** a glowing fountain in the first room of each zone and before each boss; walk into it to fully heal.
  - Heal-type skills or Sparks.
- **Low health:** under 30% the screen edges pulse softly and a heartbeat plays. No text.
- One Health bar only. Temporary shields show as a white overlay on the same bar.

---

## 7. Hit feedback ("juice")

**Rule:** Every hit must look, sound and feel like it landed.

| Layer | Spec | Mobile budget |
|-------|------|---------------|
| Enemy flash | Hit enemy flashes white for 0.08 s (pooled model color/material swap, not `Highlight`) | Always on |
| Knockback (enemies only) | Regular enemies pushed 1–3 studs by heavy hits; Elites 50%; bosses never | Server-side data position, client-smoothed |
| Hit-stop | 40 ms freeze on crits and Super hits; 0 ms on Attack | Local client only |
| Screen shake | Small on Super, medium on boss slams; capped | Off / Low / Full |
| Death burst | Enemy pops into 6–12 low-poly shards that fade in 0.6 s, then a cute animal "poof" runs off | Pool max 150 on mobile (anchored, tweened, no physics) |
| Hit sound | Layered impact + material (crystal "tink", wood "thock", goo "splat") | Max 8 hit sounds per 0.1 s |
| Haptics | Short buzz on taking damage and on Super | Toggle |
| Kill streak | Combo counter at 10+ kills within 2 s gaps ("x24!"). Cosmetic. | — |

- Your own skill VFX are at full opacity; allies' at 40%.
- Enemy attacks are the only red/orange effects. Player VFX are always cyan/white (plus the hero's accent), never red.

---

## 8. Damage numbers & loot during combat

**Rule:** White numbers are your hits, big white numbers with "!" are crits, and red numbers are damage you took.

| Number | Look |
|--------|------|
| Normal hit (yours) | White, medium, floats up 0.6 s |
| Critical hit (yours) | **White, 1.6× size, with "!" and a small shake** |
| Damage you take | Red, small, over your hero |
| Healing | Green "+" |
| Ally damage | Hidden by default |

- Yellow/gold is **never** used for numbers. It means Rare loot and Gold only.
- Large numbers are shortened: 1,250 → **1.2K**, 3,400,000 → **3.4M**.
- Hits on the same target within 0.2 s **merge** into one rising number.
- Settings: **All / Mine only (default) / Off**. Mobile caps visible numbers at **20** (pooled), PC/console at 40.
- Damage numbers fade in from the second prologue room (`05` §2) to avoid early clutter.
- Loot: Gold and orbs vacuum to you. Gear drops as a beam + label (rarity colors) and is picked up by **tapping the label** or **walking over it**. Picking up never interrupts combat or opens a menu.

---

## 9. Death & revive

**Rule:** If you fall, a friend stands in your ring to bring you back; otherwise you get up at the door, and you never lose loot.

### Solo
1. At 0 Health the hero collapses, the screen desaturates and a 3-second countdown shows.
2. You respawn at the **current room's entrance** with full Health and cooldowns.
3. Enemies keep their current health.
4. **No penalty:** no lost XP, Gold or items.

### Co-op (2–4 players)
1. At 0 Health you lie inside a **cyan ring with a shrinking timer** (15 s) and a "stand here" icon. There is no word for this state on screen.
2. Any ally who **stands inside the ring for 2 s** revives you at 40% Health. **No button and no remote:** the server checks ally positions against the ring every 0.25 s (with the room-bounds check, `06` §20).
3. If the 15 s run out, you respawn at the room entrance after 3 s.
4. If the whole party is down, everyone respawns at the room entrance.

### Boss fights
- Same rules, but the respawn point is the **arena door** (it stays open).
- If the whole party is down, the boss resets to the start of its **current phase**, never to full health.
- Prism Climb uses the same rules at launch (no lives, `04` §8).

---

## 10. Controls per device

The same 5 actions on every device. Only the input changes. **WASD/stick movement only at launch (no click-to-move).**

### 10.1 Touch (mobile/tablet), the primary target

```
+-----------------------------------------------------------+
| [Health]                                [minimap] [menu]  |
|                                                           |
|                                       (Skill)             |
|   ( floating                   (Skill)        (SUPER)     |
|     joystick )                                            |
|                                     [DODGE]  ( ATTACK )   |
+-----------------------------------------------------------+
```

| Action | Input |
|--------|-------|
| Move | **Floating joystick:** touch anywhere on the left 40% of the screen |
| Attack | Big button bottom-right (≈ 90 px), **hold** to keep attacking |
| Skill / Skill / Super | Three buttons in an arc around Attack (≈ 64 px each); tap = auto-aim, drag = manual aim |
| Dodge | Button left of Attack (≈ 64 px) |
| Pick up gear | Tap its label, or walk over it |
| Camera | Fixed ~55° pitch; pinch for 2 zoom presets. No rotation anywhere. |

- Min hit area **48×48 dp**, ≥ 12 dp spacing.
- Settings: left-handed layout (mirror), button size S/M/L, opacity.
- Built on `ContextActionService` with custom buttons. The Roblox jump button is hidden in zones.

### 10.2 Mouse + keyboard

| Action | Input |
|--------|-------|
| Move | **WASD** (camera-relative) |
| Aim | Mouse cursor (always aims) |
| Attack | **Left mouse** (hold) |
| Skill / Skill / Super | **Q / E / R** |
| Dodge | **Space** |
| Pick up gear | Click its label, or walk over it |
| Bag / Map / Hero | **B / M / H** |
| Menu / close | **Esc** |
| Camera zoom | Mouse wheel (2 presets) |

- All keys can be rebound in Settings. Right mouse is unbound.

### 10.3 Gamepad (Xbox/PlayStation)

| Action | Xbox | PlayStation |
|--------|------|-------------|
| Move | Left stick | Left stick |
| Attack | **RT** (hold) | **R2** (hold) |
| Skill / Skill / Super | **X / Y / B** | **□ / △ / ○** |
| Dodge | **A** | **✕** |
| Manual aim override | Right stick | Right stick |
| Pick up nearest gear | **LB** | **L1** |
| Menu wheel / Map | View / Menu | Touchpad / Options |
| Bag | D-pad Up | D-pad Up |

- Every prompt and ghost hint shows the glyph for the current device (`UserInputService:GetLastInputType()`): the first-attack ghost is **RT/R2** on gamepad, **left mouse** on PC and a finger on touch.

---

## 11. Enemy behavior archetypes (7)

**Rule:** Every enemy is one of 7 behaviors, and you learn each one's red warning once.

These are **behaviors**, not monsters. Each biome dresses each archetype in a new skin **on the same shared rig** (one rig per archetype, `06` §3.2), so knowledge carries over and animation work stays small.

| # | Archetype | Body plan (fixed for the shared rig) | What it does | Telegraph (red) | How to beat it | First seen |
|---|-----------|------|--------------|-----------------|----------------|------------|
| 1 | **Swarmer** | Small 6-legged critter | Weak, fast, packs of 5–10, nibbles | Small red flash under its bite (0.5 s) | Area skills | Prologue room 1 |
| 2 | **Brute** | Big biped | Slow, tanky, overhead smash | Red circle grows under the target (0.9 s) | Roll out, hit its back | Prologue room 2 |
| 3 | **Shooter** | Rooted plant/turret shape | Keeps 10–14 studs away, slow glowing bolts | Red aim line 0.6 s, then a slow orange bolt | Dodge sideways, close in | Zone 1-1 |
| 4 | **Charger** | Four-legged rusher | Paws the ground, rushes in a line | Red lane on the floor (0.8 s) | Step out; it is stunned 1.5 s after a miss | Zone 1-1 |
| 5 | **Bomber** | Round roller | Runs at you and pops; also pops on death | Body blinks red + red circle (1 s) | Kill it at range or walk away | Zone 1-2 |
| 6 | **Support** | Floating lantern-like | Shields/heals allies with a gold link beam | Gold beam to the ally | Kill it first (low Health) | Zone 1-2 |
| 7 | **Spawner** | Static nest/totem | Makes 1 Swarmer every 4 s (max 6 alive) | Pulses before each spawn | Destroy it | Zone 1-3 |

### Rules for every regular enemy
- **Every attack that does more than 10% of a player's max Health has a red ground telegraph ≥ 0.5 s.** Swarmer bites are the only "chip" damage.
- Enemies never attack from off-screen.
- **Max 40 active enemies per run server**, any party size. A typical room: 15–25 enemies in 2–3 waves.
- AI is a **server-side, simple state machine**: Idle → Notice (30 studs) → Approach → Telegraph → Attack → Recover. No complex pathfinding.
- **Elites** = an archetype + **1 visible modifier** (e.g. "Fast", "Big", "Burning trail"), a **purple nameplate with a crown icon** and 3–4× Health. Prompt the first time: **"Crown = strong enemy!"** Max 1 modifier at launch (level cap 25).
- **Mini-bosses** (end of zones x-1 and x-2) are named, scaled-up enemies; see `04` §3.2.

### Status effects (only 3)
| Effect | Who can get it | Look | Effect |
|--------|----------------|------|--------|
| **Slow** | Players and enemies | Blue frost tint | −40% move speed, 2–3 s |
| **Stun** | Players (≤ 0.8 s) and enemies (1–1.5 s) | Spinning white stars | Can't act |
| **Knockback** | **Enemies only** | Push | Moved 1–3 studs |

- Player Slow/Stun are applied **on the client by a reliable state event** and checked by the server's speed check (`06` §16.3).
- Bosses are immune to Stun and Knockback. Damage-over-time shows as ticking numbers; there are no poison stacks or resist tables.

---

## 12. Teaching combat (hand-off to `05-onboarding-ux.md`)

Learn by doing. Every prompt is ≤ 8 words and shows **only until the player does it once**. Levels follow the master ladder in `05` §3.

| When | What the player learns | Prompt (≤ 8 words) | Guided? |
|------|------------------------|--------------------|---------|
| 0–10 s | Move | Ghost thumb/keys: "Move here!" | Icon only |
| 10–30 s | Attack on 3 Crystal Crabs | **"Hold to attack!"** | Icon only |
| ~1:40 | Dodge: a Brute's red circle **pauses in slow motion** until you roll | **"Red means move! Tap Dodge!"** | **Yes, 1 guided moment** |
| L2 | First Skill | "New skill! Tap the glowing button." | Pulse only |
| L4 | Second Skill (+ optional aim hint) | "New skill unlocked!" | Pulse only |
| ~3:45 | Elite | "Crown = strong enemy!" | Icon only |
| L6 | Super | "Your Super is ready!" | Glow only |
| First co-op revive | Revive | Cyan ring + "stand here" icon | Icon only |

---

## 13. Boss design rules

**Rule:** A boss has a few big, red-warned attacks, and each health chunk adds one new trick.

1. **Length:** 60–120 s for a party at the recommended Power. Never longer than 3 min.
2. **Phases:** max **3**, split at 66% and 33% Health, shown as notches on the boss bar. Each transition: a 2 s invulnerable roar, health orbs drop, and **exactly one new attack** is added.
   - *Tutorial exception (labelled):* the prologue boss Old Crackshell has 2 phases split at 50% and adds speed, not a new attack (`05` §2).
3. **Attack count:** 3–5 total. At least one "move or get hit" ground pattern; at least one opening (boss stuck/tired for 2–3 s).
4. **Telegraphs:** ≥ **1.0 s** (big slams ≥ 1.5 s), each with a sound cue.
5. **Signature mechanic:** exactly **one** gimmick, explainable in one sentence.
6. **No one-shots:** no single boss hit deals more than **60%** of max Health at the zone's level.
7. **Adds:** max 10 alive, known archetypes only.
8. **Arena:** 50–70 studs across, flat, no pillars hiding telegraphs. The camera switches to the far zoom preset.
9. **No hard enrage timers.** The Crack Keeper in Prism Climb may get faster after 3 min.
10. **Co-op scaling:** boss Health scales with party size (`04` §7.3); target-based attacks pick a random living player.
11. **Readability test:** winnable on a phone at 30 FPS with all effects on.

---

## 14. Server-authoritative combat (summary; full spec in `06-art-audio-tech.md` §16)

**Rule:** The client asks to use a skill, and the server decides what happens.

- **Client:** reads input, plays animation/VFX instantly (prediction), sends `UseSkill(slot, aim)` or `Dodge(dir)`.
- **Server:** checks slot unlocked and equipped, cooldown/charge ready, hero alive and not stunned, aim within range (+2 studs). Runs 2D hit tests against enemy circles, applies damage, replicates results.
- **Lag fairness:** hits are tested against enemy positions rewound by `min(interpolation delay + RTT/2, 200 ms)`, using **server-measured ping** (`Player:GetNetworkPing()`). Client timestamps are never trusted. The **dodge grace** uses the same value.
- **Rate limits:** ~10 skill requests/s per player; movement speed is sanity-checked.
- **Enemy AI, enemy hits, loot rolls and XP** are 100% server-side. Revive is a server position check with no remote.
- Telegraphs ≥ 0.5 s exist partly so 150–200 ms ping feels fair.

---

## 15. Accessibility & settings (combat-related)

- Screen shake: Off / Low / Full.
- Damage numbers: All / Mine / Off.
- Haptics: On / Off.
- Telegraphs: red **plus** a hatched pattern; "High-contrast telegraph" adds a thick white outline.
- Button layout: left-handed mirror, size S/M/L, opacity.
- **Auto-Attack (optional, off by default):** the hero uses Attack on the nearest enemy in range while moving. For very young players and players with motor impairments. Needs a playtest before launch (`DECISIONS.md`). Leaderboards ignore it via the AFK rule in `06` §20.

---

## 16. Simplicity check

| Contract rule | How this doc complies |
|---------------|-----------------------|
| One sentence per system | Every section has a **Rule:** line |
| 5 buttons | Attack, Skill, Skill, Super, Dodge on every device |
| No mandatory reading | Prompts ≤ 8 words; only the first dodge is a guided moment |
| Server decides | §14 |
| Mobile first, ≤ 40 enemies per run server | §10.1, §11 |
| Gradual unlocks | Links to the master ladder in `05` §3 |
| Reserved colors | Red = enemy danger; cyan/white = player; green = heal/better; white "!" = crit; yellow/gold = Rare loot and Gold only; purple + crown = Elite |

---

## Open questions

- Is **Auto-Attack** a good accessibility option or too passive? Needs a playtest with 9–12 year olds (see `DECISIONS.md`).
- Does the **penalty-free respawn** make bosses too easy for older players? Revisit only for Prism Climb floors above 10.
- Should Skill 2's cooldown range (8–12 s) be tightened after the first playtest data?
