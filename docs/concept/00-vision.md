# 00 – Vision

> Owner: Creative Director · Status: **v2 (aligned with `GDD.md`)** · All other concept docs must stay inside this vision.
> Reference note: The game is *inspired by* the bright, stylized look and fast, loot-driven isometric combat of Torchlight: Infinite. Nothing is copied: every name, hero, world, enemy, item, sound and UI element is original. **No Torchlight: Infinite-specific terms are used anywhere, not even as placeholders.**

---

## 1. Elevator pitch and title

**Pitch:** *Shardfall* is a bright, low-poly action RPG on Roblox where you blast through colorful worlds with up to 3 friends, smash monsters into showers of glowing loot, and turn that loot into a hero who looks and feels more powerful every 10 minutes. You can pick it up in one tap, and you can play it on any device.

**Working title:** **Shardfall** (name and trademark check pending, see `DECISIONS.md`)
- Alternative 1: **Prism Raiders**
- Alternative 2: **Gleamheart**

**One-line lore hook:** A sky-crystal called the Prism shattered, and its shards turned friendly animals into grumpy monsters. You are a Shardbearer, and your job is to bonk them back to normal and light the world back up.

**Naming rule:** the word "Shard" is used **only** for the title and the lore (Shardfall, Shardbearer). Every game system gets one plain word instead (Healing Fountain, Season Pass, Prism Climb and so on; see the glossary in `GDD.md`).

---

## 2. Design pillars

Every feature must support at least one pillar. If it supports none, cut it.

| # | Pillar | What it means | Test question |
|---|--------|---------------|---------------|
| 1 | **Instant Fun** | You are fighting within 30 seconds of joining. No menus first and no long cutscenes. | "Is the player hitting something within 30 s?" |
| 2 | **Juicy Loot** | Drops are frequent, they pop with color and sound, and upgrades are obvious (green arrow = better). | "Can a 9-year-old tell if this item is better in 1 second?" |
| 3 | **Readable Chaos** | Big crowds and big effects, but the player, the danger and the loot are always easy to see. | "Can you see the red danger zone during a full-screen fight on a phone?" |
| 4 | **Better Together** | Co-op is the default. Helping friends never costs you anything, because loot is per player and nobody can steal it. | "Does bringing a friend make this more fun, never less?" |

---

## 3. Core gameplay loop

### Moment-to-moment (5–30 seconds)
```
Move -> Attack + Skills -> Dodge out of the red -> Enemies pop into loot and orbs
  ^                                                                  |
  +--------------- auto-pickup orbs, tap to grab gear <--------------+
```

### Session loop (10–20 minutes)
```
Hub (Lumen Square) -> Map -> Zone: 3-4 rooms -> Mini-boss or Boss
      ^                                                 |
      |   equip upgrades, pick Spark cards, Forge,      |
      |   show off on the stage                         |
      +------------------ return with loot <------------+
```

### Long-term loop (days and weeks)
```
Level up (1-25 at launch) -> Unlock the next zone -> Beat the story (2 biomes at launch)
   -> Prism Climb floors with friends -> Chase Legendaries and cosmetic looks -> Seasons (after launch)
```

**The loop in one sentence:** Fight, grab loot, get stronger, go somewhere harder.

---

## 4. Target audience and session length

- **Primary:** Roblox players aged 9–16 who like simulators, tower defense and fighting games and are ready for their first "real" ARPG.
- **Secondary:** Older Roblox players (16+) and ARPG fans who want a quick, good-looking loot game they can play with friends.
- **Device mix assumption:** ~60% mobile, ~30% PC, ~10% console. **Design for mobile first.**
- **Reading level:** Simple. Use icons, color and arrows before words. No tooltip may be longer than 15 words.
- **Session length:** One zone run takes **8–12 minutes**, and a typical session is **20–40 minutes**. Players can quit after any room without losing loot or XP.

---

## 5. Art direction summary

Full rules and hex codes live in `06-art-audio-tech.md`.

**Mood:** "A toy box at golden hour." The world is bright, saturated and friendly, even in dark zones. It should feel magical, not grim.

### Palette
- **World:** Warm, saturated bases such as teal grass, coral rock, violet crystals and sunny sand. Each biome owns **1 dominant hue plus 1 accent** (e.g. Glimmerwood = emerald + gold).
- **Reserved gameplay colors** (the environment never uses these at full saturation):
  - **Red/orange glow** = enemy danger zones and enemy attacks
  - **Cyan/white** = player skills and allies
  - **Loot rarity:** Common = white, Magic = blue, Rare = yellow/gold, Legendary = orange with a sky beam
  - **Green** = healing / "better item" arrow
  - **Purple nameplate + crown** = Elite enemy
- **Crit numbers are white**, bigger, with "!" and a small shake. Yellow/gold means only two things: Rare loot and the Gold currency.
- **Enemies:** Darker, desaturated bodies with **glowing magenta weak spots**, so they stand out against bright floors.

### Low-poly rules
- Flat or very simple gradient shading. **No realistic textures.** One small palette texture per biome.
- Chunky, readable silhouettes. Heroes and bosses get a baked outline; regular enemies rely on dark-on-light contrast.
- Triangle budgets: hero ≤ 3k tris, regular enemy ≤ 1.5k, elite ≤ 3k, boss ≤ 8k, environment props ≤ 500 each.
- Props are reused modular kits per biome (≤ 40 unique meshes per biome).

### Lighting mood
- Roblox **Future** lighting. Weaker devices are handled by **Roblox's own automatic quality scaling** (scripts cannot switch the lighting technology at runtime, so we promise no custom fallback).
- A warm key light, a soft colored ambient light per biome, and bloom on glowing objects only.
- Light, colored fog for depth. It never hides enemies.

### Readability rules
1. **Fixed isometric-style camera** (~55° pitch) **everywhere, including the hub.** Two zoom presets, no rotation.
2. The player always has a **bright ring under their feet** in their party color.
3. **Every enemy attack telegraphs** with a red ground marker at least **0.5 s** before it hits (bosses: 1 s or more).
4. Ground textures stay **low-contrast** so effects and loot pop.
5. Allies' skill VFX are drawn at about **40% opacity**, so your own actions read first. Telegraphs never fade.
6. Loot labels are big and colored by rarity, and the screen never shows more than 30 labels at once (junk auto-converts into Gold).

---

## 6. Simplicity contract

These are hard rules. Any design that breaks one needs Creative Director sign-off.

1. **One sentence per system.** If a system cannot be explained in one sentence to a 10-year-old, redesign it.
2. **5 buttons: Attack, Skill, Skill, Super, Dodge.** Nothing more on mobile. Those are also the only player-facing button names.
3. **4 rarities, 6 gear slots, 5 stats, 1 currency.** Rarities: Common, Magic, Rare, Legendary. Slots: Weapon, Helmet, Armor, Gloves, Boots, Charm. Stats: Damage, Health, Crit Chance, Cooldown, Move Speed. **One gameplay currency: Gold.** Robux is used only through Game Passes and Developer Products.
4. **Every item has at most 4 lines** (up to 3 stats + 1 Legendary power), each one plain phrase ("+40 Damage"). No hidden math is shown.
5. **Better is obvious.** Every comparable item shows a green ▲ or red ▼ based on a single **Power** number (⚡).
6. **No mandatory reading.** Onboarding teaches through doing, arrows and icons. Text prompts are ≤ 8 words each.
7. **No pay-to-win and no paid randomness.** Robux buys cosmetics, storage and supporter perks only. Nothing random is ever sold.
8. **Server decides everything that matters.** Damage, drops, currency and inventory are server-authoritative. The client only predicts visuals.
9. **Mobile first, 30 FPS on a mid-range phone.** That means **≤ 40 active enemies per run server** (any party size), and every feature is touch-usable with a thumb.
10. **New systems unlock gradually.** At most **one new system per level** up to level 15, following the single **unlock ladder in `05-onboarding-ux.md` §3**. No other doc restates it.

---

## 7. Concept documents

The concept set has exactly these files. `GDD.md` is the single source of truth and summarizes all of them.

| File | Area | Key question it answers |
|------|------|-------------------------|
| `GDD.md` | **Game Design Document** | What is the whole game on one page, and what does every word mean? |
| `00-vision.md` | Vision | Why does the game exist, and which rules can never be broken? |
| `01-combat-controls.md` | Combat & controls | How do moving, the 5 buttons, auto-aim, dodging, enemies and bosses work on every device? |
| `02-heroes-progression.md` | Heroes & progression | Which 3 heroes exist, what are their skills, Sparks and Specials, and how do levels work? |
| `03-loot-items.md` | Loot & items | What drops, how rarity, stats, Power, Legendaries, the Bag, the Stash and the Forge work. |
| `04-world-content-endgame.md` | World, content & endgame | What are the hub, the biomes, zones, bosses, Daily Goals, co-op rules and Prism Climb? |
| `05-onboarding-ux.md` | Onboarding & UX | What happens in the first 15 minutes, what unlocks when (the master ladder), and how do the HUD and menus look? |
| `06-art-audio-tech.md` | Art, audio & tech | What are the palettes, VFX, sound rules, places, netcode, save schema, budgets and anti-exploit rules? |
| `07-social-monetization.md` | Social, retention & monetization | What keeps players coming back, how do friends play together, and what does Robux buy? |
| `ROADMAP.md` | Milestones | What do we build first (MVP → Alpha → Beta → Launch)? |
| `DECISIONS.md` | Open decisions | What must the project owner decide, and what do we recommend? |
| `90-…`, `91-…` | Critiques | Review input (historical; their decisions are applied). |

---

## Open questions

All owner-level questions now live in `DECISIONS.md`. The ones that touch this doc:

- Keep the title **Shardfall** after a Roblox name and trademark check, or switch to an alternative?
- Do players play a **custom low-poly hero** (recommended) or their own Roblox avatar?
