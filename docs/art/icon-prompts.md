# Icon prompts (Gemini)

One matching icon set for the whole game: the 72 icons in use today plus the v3 icons (orbs,
runes, elements, endgame). The set is our own art, so unlike the dobo_ui pack icons it can be
committed to the public repo.

## Status

| Sheet | State |
|---|---|
| A, B, C, D | Done 2026-12-01: sliced, uploaded, in `AssetIds.Images` |
| E – K | To generate |

Slice new sheets with `python scripts/icons/slice_sheets.py <letters>` (needs numpy).

## How to generate

1. **Sheets, not single icons.** Each prompt asks for a 3 × 3 grid of 9 icons in one image.
   Icons made in the same image share lighting, outline and palette far better than single icons.
2. **Sheet A first: it's the style anchor.** When you like it, **attach the Sheet A image to every
   later prompt** and keep the line "Match the attached image's style exactly."
3. Reroll a sheet until all 9 icons read clearly at thumb size. If only one icon is bad, ask Gemini
   to redraw just that cell ("Redraw only the middle-right icon as …, keep everything else").
4. Save sheets as `assets/icons/_gen/sheet_<letter>.png`. I slice the grid, remove the magenta
   background, trim, add our outline pass and upload, like the earlier own-icon pipeline.

Square images, the highest resolution Gemini offers (ideally 2048 × 2048).

## Style block (paste at the start of every prompt)

```
Game UI icon sheet for a bright, kid-friendly Roblox action RPG in the style of top Roblox
simulator games (glossy, chunky, toy-like). A 3x3 grid of 9 separate icons, evenly spaced, each
centered in its own cell with generous empty padding; icons never touch or overlap.
Style: chunky cartoon 3D-rendered objects, slightly tilted 3/4 view, simple bold shapes with few
details, glossy plastic/candy material, soft gradient shading, a bright white highlight on the
top-left, a thick dark navy outline (#1B1F3B) of even width around every icon, saturated
cheerful colors. Readable at 48 pixels: one clear silhouette per icon.
Background: one flat solid pure magenta (#FF00FF) everywhere, no gradient, no shadows on the
background, no grid lines, no frames, no tiles behind the icons.
No text, no letters, no numbers, no watermark, no realistic textures, no red danger colors unless
asked.
```

Row order in every sheet: left to right, top row first.

---

## Sheet A: currencies and core (style anchor)

```
[style block]
The 9 icons:
1. A thick shiny gold coin with a simple star stamped on it.
2. A faceted cut gem, violet-pink.
3. A chunky yellow lightning bolt (the "Power" number).
4. A plump glossy mint-green heart.
5. Swirl Orb: a glowing purple marble with a white swirl spiraling inside.
6. Prism Orb: a glowing light-cyan glass marble with a small rainbow prism shard floating inside.
7. Bloom Orb: a glowing mint-green marble with a tiny flower bud inside.
8. Star Orb: a glowing golden marble with a bright four-pointed star inside.
9. Rift Shard: a jagged floating crystal shard, violet with magenta glowing cracks.
```

## Sheet B: gear slots and item actions

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. A short cartoon sword with a gold hilt.
2. A rounded knight helmet with a small plume.
3. A chunky chest armor vest.
4. A pair of padded gauntlet gloves.
5. A pair of sturdy adventure boots.
6. A round amulet charm on a short cord, blue gem center.
7. A closed padlock, gold.
8. An open padlock, gold, shackle popped up.
9. "Equip best": a sword and a shield crossed with a small green upward arrow badge.
```

## Sheet C: hub stations and menus

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Bag: a stuffed brown leather adventure backpack.
2. Map: a rolled-open treasure map with a dotted path and an X.
3. Hero: a small round helmeted hero head, friendly face.
4. Forge: an anvil with a hammer resting on it, small orange sparks.
5. Stash: a sturdy wooden treasure chest with gold trim, closed.
6. Board: a wooden notice board with three pinned paper notes.
7. Shop: a small market stall with a striped teal-and-white awning.
8. Settings: a chunky silver cog wheel.
9. Party: three small round friendly heads side by side.
```

## Sheet D: interface symbols

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Daily: a tear-off calendar page with a gold star.
2. Gift: a wrapped present box with a big bow.
3. A thick green check mark.
4. A chunky left-pointing arrow, teal.
5. A chunky right-pointing arrow, teal.
6. A small pennant flag on a pole.
7. A swirling round magic portal, cyan and violet.
8. A rounded speech bubble with three dots.
9. Spark: a glowing playing card with a star burst on its face.
```

## Sheet E: rewards and story

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. A golden crown with three round gems.
2. A golden trophy cup with two handles.
3. A silver medal on a blue ribbon.
4. A bronze medal on a teal ribbon.
5. Founder badge: a round enamel badge with a sunrise over a crystal.
6. A glowing paper lantern, warm gold light.
7. A glowing violet crack splitting a floating rock.
8. A cluster of three white-gold sparkles.
9. Tap hint: a round button with concentric ripple rings (no hand, no fingers).
```

## Sheet F: hero skills (Brann, Vela) and Dodge

Skill icons sit on round buttons, so keep each subject compact and centered.

```
[style block] Match the attached image's style exactly. These are action-skill icons: show the
motion with simple swoosh trails.
The 9 icons:
1. Hammer Swing: a big blocky hammer with a curved swoosh arc.
2. Leap Slam: a hammer slamming down with a burst of ground cracks below.
3. Anvil Drop: an iron anvil falling with speed lines, a target ring below.
4. Spinning Storm: a hammer spinning in a whirlwind ring.
5. Quick Shot: a star-shaped crossbow bolt flying with a cyan streak.
6. Arrow Rain: several small arrows falling from a little cloud.
7. Hop Back: a curved backward jump arrow with small dust puffs.
8. Constellation: five small stars connected by glowing lines.
9. Dodge: a fast rolling swoosh circle with a cyan trail.
```

## Sheet G: hero skills (Mox), Twists and two v3 systems

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Bolt Wrench: a chunky wrench with a small lightning bolt.
2. Turret Pop: a tiny cute robot turret on three legs.
3. Magnet Mine: a horseshoe magnet attached to a round mine with a blinking light.
4. Mega Gizmo: a big round friendly robot buddy head with an antenna.
5. Big Ones twist: a huge round monster silhouette next to a tiny one.
6. Zoomies twist: a winged boot with speed lines.
7. Popcorn twist: a popcorn bucket with kernels popping out.
8. Flow: a glowing cyan comet trail curling into a spiral.
9. Weapon swap: two weapons (a sword and a crossbow) with circular swap arrows around them.
```

## Sheet H: shop categories

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Back item: a small pair of cute wings.
2. Badge: a shield-shaped badge with a star.
3. Emote: a happy round face with a hand wave (simple mitten hand).
4. Follower: a tiny cute floating pet creature.
5. Frame: an ornate square picture frame, gold.
6. Nameplate: a blank ribbon banner scroll (no text).
7. Outfit: a shirt on a clothes hanger.
8. Spotlight: a stage spotlight shining a cone of light.
9. Title: a ribbon rosette award with two tails.
```

## Sheet I: quick chat and new menus

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Boss: a big grumpy horned monster face, purple, not scary.
2. Go: a teal arrow bursting forward with speed lines.
3. Help: a round life ring buoy.
4. Nice: a big thumbs-up mitten hand.
5. Thanks: a glowing heart with small sparkles.
6. Wait: a small hourglass with sand.
7. Market: a hanging scale with an orb on one side and a gold coin on the other.
8. Craft: a glowing orb hovering above an anvil.
9. Mastery: a star inside a laurel wreath.
```

## Sheet J: Runes

Each rune is a rounded stone tablet with a glowing symbol, so all 9 share one shape.

```
[style block] Match the attached image's style exactly. Each icon is a rounded gray-blue stone
rune tablet with one glowing carved symbol in the middle; only the symbol and its glow color
change.
The 9 icons:
1. Fire Rune: a flame symbol, orange glow.
2. Frost Rune: a snowflake symbol, ice-blue glow.
3. Storm Rune: a lightning bolt symbol, yellow-violet glow.
4. Split Rune: one line splitting into three arrows, white glow.
5. Chain Rune: three dots linked by a zigzag, cyan glow.
6. Echo Rune: concentric arcs like a sound echo, mint glow.
7. Burst Rune: a round explosion star, gold glow.
8. Empty rune socket: a round carved hole in a stone, no glow.
9. Relic: an ancient gold amulet with a small glowing violet crystal.
```

## Sheet K: elements, combos and endgame

```
[style block] Match the attached image's style exactly.
The 9 icons:
1. Burn: a small cartoon flame.
2. Chill: a frosty ice cube with a snowflake.
3. Shock: a crackling yellow spark ball.
4. Shatter combo: an ice crystal breaking apart with flame-colored cracks.
5. Overload combo: a spark ball exploding with orange flames.
6. Freeze combo: a block of ice with lightning frozen inside.
7. Tier: three stacked chevrons, the top one glowing purple.
8. Torment: a spiky purple crown with a glowing violet gem (spooky-cute, no skulls).
9. Prism Rift: a tall glowing violet crack portal with floating shards.
```

---

## After generation (my side)

- Slice each sheet into 9 icons, key out the magenta, trim, square them to 256 × 256.
- One shared outline and shadow pass so every sheet matches.
- Map each icon to the current file names (`IconGold`, `SkillHammer`, `CatBack` …), upload and
  update `AssetIds.Icons`; new v3 icons get new keys (`OrbSwirl`, `RuneFire`, `Burn` …).
- Retire the dobo_ui-derived PNGs once every slot has its own icon.
