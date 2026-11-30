# 06 – Art, Audio & Tech Bible

> Owner: Art Director & Technical Lead · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md` (pillars + simplicity contract).
> Reference note: The look is *inspired by* the bright, stylized, saturated feel of Torchlight: Infinite. Every asset, color set, sound and line of code is original. We never trace, sample or rebuild its characters, maps, UI or music.

---

## 0. Each system in one sentence

| System | One sentence |
|---|---|
| **Look** | Chunky low-poly toys in golden-hour light: bright world, darker enemies, and glowing gameplay colors that always win. |
| **Color rules** | Red means danger, cyan means you, rarity colors mean loot, green means "better" or "heal", purple + crown means Elite. |
| **Camera** | Fixed isometric-style view at 55°, two zoom presets, no rotation anywhere. |
| **VFX** | Effects are simple glowing shapes (rings, shards, arcs), not smoke, so they stay readable and cheap. |
| **Audio** | Every action has a short, punchy, musical sound, and loot sounds get better as rarity goes up. |
| **Architecture** | One Rojo project, three folders (server, client, shared), and all game numbers in data tables. |
| **Combat netcode** | The client shows the skill instantly, and the server decides what it hit. |
| **Enemies** | The server simulates enemies as light data, and each client draws them from a model pool. |
| **Saves** | One session-locked profile per player; ProfileStore decides when to write. |
| **Anti-exploit** | The client can only *ask*; the server checks every ask against rules, distance, cooldowns and rate limits. |
| **Performance** | 30 FPS on a mid-range phone with 40 enemies, 400 particles and a full party on screen. |

---

# Part A – Art Bible

## 1. Style rules (the 8 commandments)

1. **Toy box at golden hour.** Everything looks like a painted wooden or vinyl toy lit by a warm late-afternoon sun.
2. **Flat color first.** Flat-shaded faces, a color per face group. Tiny gradients only (sky, water, crystals). No photo textures, noise or grunge.
3. **Big shapes, few details.** A detail smaller than **0.5 studs** at the default zoom gets deleted.
4. **Bevel the big edges.** One chamfer on large forms so the key light draws a bright edge.
5. **Bright world, dark enemies.** Light, low-contrast floors; darker, desaturated enemies with one glowing weak spot.
6. **Gameplay colors win.** Reserved colors (§2.1) are always the most saturated thing on screen. The environment uses them at ≤ 60% saturation or not at all.
7. **Glow means "gameplay".** `Neon` and Bloom are only for things the player must notice.
8. **Readable on a 6-inch phone.** Every asset is reviewed on a real phone at default zoom.

---

## 2. Palette (hex codes)

### 2.1 Reserved gameplay colors

| Role | Name | Hex | Where it appears |
|---|---|---|---|
| Danger (main) | Danger Red | `#FF2E43` | Enemy telegraph fill + edge, enemy projectiles, damage-taken numbers |
| Danger (hot core) | Ember | `#FF6A1F` | Center of enemy projectiles and explosions only |
| Player | Player Cyan | `#3DF2FF` | Your skills, your ground ring, your dodge trail |
| Player highlight | Skill White | `#F2FDFF` | Skill cores, hit sparks, your nameplate, **crit numbers**, Stun stars |
| Healing / better | Mint Green | `#3BE37A` | Health orbs, heal numbers, ▲ better arrow |
| Worse | Danger Red | `#FF2E43` | ▼ worse arrow (always with the ▼ shape) |
| Elite | Elite Purple | `#9B5CFF` | Elite nameplate + crown icon (UI only, never on the ground) |
| Slow | Frost Blue | `#8FD3FF` | Slow tint on any unit |
| Rarity: Common | Bone White | `#EEF1F5` | Label, icon border, slot background |
| Rarity: Magic | Magic Blue | `#3D8BFF` | Label, small beam, border |
| Rarity: Rare | Rare Gold | `#FFD23F` | Label, medium beam, border; also the **Gold** coin icon |
| Rarity: Legendary | Legend Amber | `#FF9A1F` + sky beam `#FFF4D6` | Label, tall sky beam, star border |
| Enemy weak spot | Weak-spot Magenta | `#E04CFF` | Neon weak spots; death-burst shards |

- **Yellow/gold means exactly two things:** Rare loot and the Gold currency. Crits are white with "!"; Elites are purple with a crown.
- **Danger vs Legendary:** danger is always **on the ground or flying at you** and red-leaning; Legendary is always **a vertical sky beam with a star**. Enemies never use vertical beams; loot never uses ground circles.
- **Party colors** (ring + nameplate dot): you = **Cyan** on your own screen; allies = **Pink** `#FF8AD8`, **Lavender** `#B69CFF`, **Ice** `#DDEBFF` at 60% opacity.

### 2.2 UI neutrals

| Name | Hex | Use |
|---|---|---|
| Ink | `#1B1F3B` | Icon outlines, text stroke (2 px), button borders |
| Night Panel | `#262B55` (90%) | Menu and HUD panels |
| Parchment | `#FFF6E3` | Tooltips, hub dialog panels |
| Text | `#FFFFFF` on panels, `#1B1F3B` on parchment | All text |
| Disabled | `#8A8FB0` | Locked slots, cooldown overlays |

### 2.3 Biome palettes

| Place | Status | Dominant | Accent | Ground | Ambient / shadow | Fog | Enemy body base |
|---|---|---|---|---|---|---|---|
| **Sunfall Cove** (prologue) | Launch | Sea Turquoise `#2EC4B6` | Soft Coral `#F2A28A` | Sand `#F4D58D` | `#7A6A9E` | `#FFE7C2` | `#4A3F5E` |
| **Lumen Square** (hub) | Launch | Cream Stone `#F1E3C6` | Roof Teal `#2A9D8F` | Plaza tile `#E7D3AE` | `#6B6292` | `#FFE9C9` | – |
| **Glimmerwood** | Launch | Emerald `#1E8C5A` | Lantern Gold `#E8B84A` | Moss `#7DB88A` | `#3E5C6E` | `#CFEBD2` | `#2E3B3A` |
| **Coralcrest Shores** | Launch | Coral Pink `#F28AA0` | Sunny Sand `#F6DDA5` | Wet sand `#EBCB96` | `#6E6A9E` | `#FFE0E6` | `#3D3A5C` |
| Sunspire Dunes | Post-launch | Dune Gold `#E9B95E` | Ruin Violet `#7B5CC4` | Pale dune `#EED39C` | `#6A4E8C` | `#FFE3B0` | `#4B3A2E` |
| Frostbloom Peaks | Post-launch | Periwinkle `#8E9CF5` | Blossom Pink `#F7A8C8` | Snow `#EEF3FF` | `#5C6AB0` | `#E8ECFF` | `#3A3F66` |
| Prism Heart | Post-launch | Deep Violet `#5B3FA8` | Prism Rose `#C86BD9` | Crater glass `#8A78C4` | `#2E2266` | `#B9A6F0` | `#1F1A3D` |

Rules:
- Glimmerwood greens stay **blue-leaning and darker** than Mint Green, so "heal/better" never gets lost in grass.
- Gold accents in the world (Lantern Gold, Sunny Sand) stay **≤ 60% saturation** so Rare beams still win.
- Prism Heart pushes weak spots to `#FF9DF5` with extra Bloom; Elite Purple nameplates there get a white outline.
- Each biome has one **palette strip** (§4.1); artists only paint from it.

---

## 3. Shapes, proportions and silhouettes

### 3.1 Shape language

| Who | Base shapes | Feeling |
|---|---|---|
| **Heroes** | Rounded rectangles + one bold triangle | Friendly but heroic |
| **Regular enemies** | Circles and blobs with small triangle spikes | Cute-scary, "bonk-able" |
| **Elites** | Base enemy at **1.3× scale** + a **purple crown nameplate** + 1 modifier aura | "Same guy, but bigger" |
| **Bosses** | Big triangles and squares, asymmetric, one huge glowing weak spot | Clear threat, easy target |
| **Environment** | Chunky blocks, 6–8 sided rounds, tilted 3–5° | Toy diorama |
| **Interactables** | Symmetric shapes + gentle bob/glow | "Touch me" |

### 3.2 Characters and rigs

- **Heroes: 3 heads tall**, ~5.5 studs (close to R15, so doors, camera and hitboxes stay standard). Hands/feet 1.3×, weapons 1.4×.
- **Silhouette test:** each hero is identifiable from a 64 × 64 px black silhouette.
- **Hero rig:** an **R15-compatible custom skinned mesh** (15 bones), so `Animator`, emotes and cosmetic attachments work. **Pending owner decision: custom hero vs Roblox avatar** (`DECISIONS.md`). Art production of heroes does not start before it is decided.
- **Enemy rigs: one shared rig per archetype, 7 in total** (≤ 12 bones). Each archetype has a fixed body plan (`01` §11): Swarmer = 6-legged critter, Brute = big biped, Shooter = rooted turret, Charger = four-legged rusher, Bomber = round roller, Support = floating lantern, Spawner = static nest. **Biome skins are new meshes on the same skeleton and reuse the same animations.** Concept art must fit the rig.
- **Bosses:** ≤ 30 bones, bespoke rig each (3 at launch).
- **Animation budget at launch:** 7 enemy rigs × ~6 clips + 3 heroes × ~15 + 3 bosses × ~8 ≈ **110 clips** (instead of ~300).
- **Faces:** painted eyes and mouth; max 4 expressions per hero via texture offset.

### 3.3 Triangle and asset budgets

| Asset | Tris (incl. outline hull) | Texture | Unique meshes |
|---|---|---|---|
| Hero (incl. weapon) | ≤ 3,000 | 256 px palette atlas | 1 body + 1 weapon per skin |
| Regular enemy | ≤ 1,500 | biome palette atlas | 7 skins per biome |
| Elite | ≤ 3,000 | biome palette atlas | 0 new (scaled base + aura) |
| Boss | ≤ 8,000 | 512 px atlas | 1 per biome |
| Environment prop | ≤ 500 | biome palette atlas | ≤ 40 per biome kit |
| Room (visible) | ≤ 60,000 | – | – |
| Hub (visible) | ≤ 120,000 | – | – |

- **On-screen target (mobile, worst case):** ≤ 200k triangles, ≤ 350 draw calls.
- `RenderFidelity = Automatic`; `CollisionFidelity = Box` for props; decorative props have `CanCollide/CanQuery/CanTouch = false`.

---

## 4. Materials and textures

### 4.1 Palette-atlas workflow
- One **256 × 256 palette texture** per biome; every prop's UVs collapse onto swatches. Dozens of props share one texture, and a seasonal recolor is one image swap.
- Heroes and bosses get their own small atlas so skins can recolor them.

### 4.2 Allowed materials

| Material | Use | Limit |
|---|---|---|
| `SmoothPlastic` (MeshPart + atlas) | 95% of everything | – |
| `Neon` | Weak spots, loot beams, skill cores, telegraph edges, portals | Small surfaces; never a floor |
| `ForceField` | Shields, dodge shimmer | Short-lived VFX |
| `Glass`, `SurfaceAppearance`, `MaterialVariant` | Not used | 0 |
| Terrain | Hub water planes only | Hub |

### 4.3 Outlines and highlights
- **Heroes and bosses:** baked **inverted-hull** outline in Ink, 0.06 studs (in the tri budget; measured on the reference phone in the week 1–2 spike).
- **Regular enemies and props:** no outline; contrast comes from dark-on-light.
- **`Highlight` instances: only the boss (1) and the item/station under your cursor or finger (1).** Hit flashes are a 0.08 s **color/material swap on the pooled model**, never a `Highlight`. Elites are marked by their nameplate and aura, not a `Highlight`.

---

## 5. Lighting and post-processing

### 5.1 Global baseline (golden hour)

| Setting | Value | Why |
|---|---|---|
| `Lighting.Technology` | **Future** (set in Studio) | Best colored point lights. Weaker devices are handled by **Roblox's automatic quality scaling**; scripts cannot change the technology at runtime. |
| `ClockTime` | 17.2 | Low warm sun |
| `GeographicLatitude` | 35 | Sun from the upper left of the fixed camera |
| `Brightness` | 2.6 | Bright, toy-like |
| `ExposureCompensation` | 0.15 | Dark enemies still show detail |
| `EnvironmentDiffuseScale` / `Specular` | 0.35 / 0.15 | Soft fill, almost no shine |
| `ShadowSoftness` | 0.35 | Soft cartoon shadows |
| `GlobalShadows` | true | Props < 2 studs: `CastShadow = false` |
| `Ambient` / `OutdoorAmbient` | Biome shadow tint at 40% / 60% | Colored shadows, never black |
| **Atmosphere** | Density 0.28, Offset 0.1, Haze 1.2, Glare 0, biome fog color | Never hides enemies in a 70-stud room |
| **Bloom** | Intensity 0.6, Size 24, **Threshold 1.6** | Only `Neon` and VFX bloom |
| **ColorCorrection** | Saturation 0.15, Contrast 0.08, Tint `#FFF4E6` | Golden-hour push |
| **SunRays** | Intensity 0.04, Spread 0.6 | Off with Battery Saver |
| **DepthOfField** | Off | Everything sharp |
| `Sky` | Low-poly skybox per biome | – |

### 5.2 Per-biome presets (`shared/Config/LightingPresets.luau`, tweened over 1 s)

| Place | ClockTime | Tint | Bloom | Extra lights |
|---|---|---|---|---|
| Sunfall Cove | 16.8 | `#FFF1DD` | 0.5 | None |
| Lumen Square | 17.4 | `#FFF0DA` | 0.6 | 12 lantern `PointLight`s (no shadows) |
| Glimmerwood | 17.6 | `#F3FFEA` | 0.7 | ≤ 8 mushroom lanterns per room |
| Coralcrest Shores | 16.5 | `#FFF0F3` | 0.5 | None |
| Post-launch biomes | see v1 values in git history | – | – | – |

**Light budget:** ≤ 12 dynamic lights per room, only the sun casts shadows. Skills never spawn lights on mobile.

### 5.3 Graphics settings
Roblox's Graphics Quality stays in charge. One in-game toggle: **Battery Saver** (default On for devices reporting < 3 GB memory or < 28 FPS over the first minute): Bloom and SunRays off, particles × 0.5, ally VFX as simple rings, damage numbers capped at 12.

---

## 6. Camera

| Property | Value |
|---|---|
| Type | `Scriptable`, driven by `CameraController` every `RenderStepped` |
| Pitch | **55°** |
| Yaw | Fixed 45°; minimap north-up matches |
| Field of view | **38°** |
| Distance | Near **42 studs**, Far **56 studs** (boss arenas auto-switch to Far) |
| Follow | 0.12 s smoothing, leads 3 studs toward movement |
| Occlusion | Walls between camera and hero fade to 70% (`LocalTransparencyModifier`, tag `Occluder`) |
| Shake | Max 0.4 studs, 0.25 s; Off/Low/Full |
| Rotation | **None, anywhere (zones and hub).** |

---

## 7. VFX language

### 7.1 The 5 shape families (match the 5 skill shapes in `01` §4)

| Skill shape | VFX build | Player color | Enemy version |
|---|---|---|---|
| **Circle (area)** | Flat ring mesh + 6–10 shard particles | Cyan/white | Red ground circle |
| **Cone / arc** | Fan mesh with a scrolling gradient | Cyan/white | Red cone |
| **Line / beam** | `Beam` between 2 attachments, 0.15 s | Cyan core, white edge | Red line, then a beam |
| **Projectile** | Low-poly mesh (orb, star, wrench) + short `Trail` | Cyan/white + hero accent | Red/Ember orb, bigger and slower |
| **Dash / self** | 2 afterimages + ground streak | Cyan | Red dash lane |

**Hero accents:** Brann `#FFF3E0`, Vela `#FFF0B3`, Mox `#2EE6D6`, Nyra `#9AF0FF`.

### 7.2 Telegraph spec (the most important VFX)
- Flat `Neon` ground mesh: **edge ring** Danger Red 100%, **fill** 35%. The fill **grows from center to edge** over the wind-up ("full = hit now"). Min wind-up 0.5 s (bosses ≥ 1.0 s).
- 0.05 studs above the floor, no shadow, drawn above player VFX, never fogged, never smaller than 4 studs.
- In co-op ally VFX drop to 40%; **telegraphs never fade**.

### 7.3 Particles and pooling
- **Mesh-shard VFX over smoke**: explosions = 6–12 shard meshes + 1 ring.
- 4 shared particle sprites (dot, star, shard, ring), 64 × 64, one atlas.
- **Budgets:** ≤ 400 live particles on mobile, ≤ 1,200 on PC/console. Death-burst pool 150 mobile / 400 PC, **anchored and tweened, never physics**.
- Everything is pooled (`VFXPool`); `ParticleEmitter:Emit(n)` bursts.
- Over budget, drop in this order: ally skills → enemy deaths → loot beams → your skills → telegraphs (never dropped).

### 7.4 Loot VFX

| Rarity | Ground effect | Beam height |
|---|---|---|
| Common | Label only | – |
| Magic | Thin blue beam | 6 studs |
| Rare | Gold beam + 4 sparkles | 12 studs |
| Legendary | Amber sky beam + star + ring burst + 0.3 s local slow-mo flash | To the screen top |

### 7.5 Hub cosmetics on mobile
Followers (e.g. the Supporter "Lumen Sprite"), weapon glows and particle cosmetics of **other players render only within 60 studs** on mobile, and at most 8 at once (closest first).

---

## 8. UI art style (layout in `05-onboarding-ux.md`)

- **Fonts:** `FredokaOne` (titles, numbers, buttons) and `BuilderSans` (body). Roblox built-ins.
- **Icons:** flat, 2-tone, 3 px Ink outline, 128 × 128 grid. One sheet per category (skills, gear, stations, status).
- **Buttons:** `UICorner` 0.25, 2 px Ink `UIStroke`, a 4 px darker base (toy look); press moves down 3 px + click.
- **Touch sizes:** 64 × 64 px for skills, 48 × 48 for everything else.
- **Color-blind safety:** every color carries a shape (rarity markers, ▲/▼, crown, dashed telegraph edge).

---

## 9. Asset pipeline

1. **Model** in Blender (low-poly, flat shading, palette-atlas UVs). 1 m = 1 stud.
2. **Name** with a prefix: `HER_`, `ENM_<archetype>_<biome>`, `BOS_`, `PRP_<biome>_`, `VFX_`, `UI_`.
3. **Export** FBX → 3D Importer (or Open Cloud upload from CI for batches).
4. **Review** in the `ArtReview` place on a real phone: silhouette, colors, tri count, streaming size, **rig fit** for enemies.
5. **Approve** → the asset ID goes into `shared/Assets/AssetIds.luau`. Code never hard-codes asset IDs elsewhere.
6. **Uploads belong to the group** that owns the experience. **Audio uploads have a monthly quota**: schedule them across the production months and use bundled sound sheets (several short SFX in one file, played by time offset) for UI and hit sounds.

---

# Part B – Audio Direction

## 10. Sound pillars

1. **Every action answers** within 1 frame of the visual.
2. **Musical, not noisy.** Rewards are tuned to the music's key (C major / A minor family).
3. **Danger has its own voice.** Enemy wind-ups use a low "whoom" or rising hiss that player skills never use.
4. **Short and soft for young ears.** Most SFX ≤ 0.6 s, no harsh highs, no gore or screams.

## 11. Music

- **Style:** "toy orchestra adventure" (marimba, pizzicato, glockenspiel, light drums, warm pads) + one signature instrument per biome.

| Place | Signature instrument | Tempo | Launch |
|---|---|---|---|
| Sunfall Cove | Ukulele + steel drum | 110 BPM | ✔ |
| Lumen Square | Music box + accordion | 90 BPM | ✔ |
| Glimmerwood | Wooden flute + kalimba | 120 BPM | ✔ |
| Coralcrest Shores | Steel drum + slide guitar | 124 BPM | ✔ |
| Boss theme (shared) | Full toy orchestra + big drums | 132 BPM | ✔ |
| Post-launch biomes | Hand drums · celesta + sleigh bells · glass harmonica | – | later |

- **2 stems per track:** an **Explore** stem always plays; a **Fight** stem fades in (0.8 s) when ≥ 5 enemies are aggroed and out 4 s after the room clears.
- All music is **original**, owned by the group. No licensed music. Launch = **5 tracks** (budget decision in `DECISIONS.md`).

## 12. Sound effects

| Category | Rules | Examples |
|---|---|---|
| Hits | Impact + material layer; max **8 per 0.1 s**; 3 pitch variants | crystal "tink", wood "thock", goo "splat" |
| Player skills | One cast + one impact per skill; hero timbre (Brann metal, Vela airy chime, Mox zap/ratchet) | 4 skills × 2 = 8 per hero at launch |
| Enemy telegraphs | Whoom or rising hiss with the telegraph | 1 per archetype (7) |
| Loot | Common "tink" → Magic chime → Rare arpeggio → Legendary "BWOMM" + sparkle | Always audible |
| Gold / orbs | Tiny coin ticks, merged (max 4 per 0.2 s) | – |
| UI | Soft click, "bloop" confirm, low "bonk" invalid | Sound sheet |
| Level up / unlock | 1.5 s fanfare in key | – |
| Ambience | 1 quiet loop per biome | – |

- **Voice:** no spoken dialogue. Non-word barks (huh!, hup!, ta-da!) at ≤ 1 per 8 s. Lumi "chirps".

## 13. Mix and Roblox setup

- `SoundService` with 5 `SoundGroup`s: **Music, SFX, Danger, UI, Ambience**. Settings sliders: Music, Effects, UI.
- Defaults: Music 0.5, SFX 0.8, **Danger 0.9 (ducks Music 30% during boss wind-ups)**, UI 0.6, Ambience 0.3.
- Max **24 simultaneous sounds** on mobile (pooled), 40 on PC/console. Priority: Danger > Loot (Rare+) > own skills > hits > ally skills > ambience.
- 3D sounds: `InverseTapered`, max 80 studs.
- The game is fully playable muted.

---

# Part C – Roblox Tech Plan

## 14. Places and servers

| Place | Server type | Players | Contains |
|---|---|---|---|
| **Prologue** (start place) | Public, `MaxPlayers = 1` | 1 | Sunfall Cove (2 rooms + Crackshell's Nest). Players **with a save are teleported to the Hub at once**. |
| **Hub** | Public | 24 | Lumen Square, 6 stations, Show-off Stage |
| **Run** | Reserved server per party (`TeleportService:ReserveServer`) | 1–4 | All zones and Prism Climb. The chosen biome kit is cloned from `ServerStorage` at start. |
| **ArtReview / Test** | Private, never public | – | Asset review, perf scenes, bot load tests |

- **Why the prologue has its own place:** a 24-player hub could otherwise run 24 parallel prologues (~360 entities) on a social server, and the dodge lesson's slow motion needs a server time scale. In a 1-player place the time scale is simply global for that server. The cost is one 5–10 s teleport at minute ~7, where it hurts least.
- **Returning players** pay one teleport on join (start place → Hub). The Prologue place preloads nothing but a loading screen for them.
- **Teleports:** Hub → Run with `TeleportAsync` + a reserved server. Party membership and run settings go through a short-lived **MemoryStore** hand-off (`PartyHandoff`, TTL 5 min), never trusted `TeleportData`.
- **Run → Hub:** the **whole party in one `TeleportAsync` call** so friends land on the same hub server (Roblox opens a new server for the group if needed).
- **Teleport failure** (`TeleportInitFailed`): retry twice with backoff, then keep the player where they are with the profile loaded and show "Try again".
- Target: ≤ 10 s per teleport on the reference phone, with a biome image and one ≤ 8-word tip.

## 15. Project architecture (Rojo)

**Tooling:** Rojo, Wally, Selene, StyLua, `--!strict` Luau, GitHub Actions CI (lint + format + unit tests + build checks on every PR). Use the `roblox-dev:setup` scaffold.

```
ARPG/
├─ prologue.project.json       # Prologue place (start place)
├─ hub.project.json            # Hub place
├─ run.project.json            # Run place
├─ wally.toml                  # ProfileStore, TestEZ (small, well-known packages only)
├─ src/
│  ├─ server/                  # -> ServerScriptService.Server
│  │  ├─ Main.server.luau      # single bootstrap: requires + starts every Service in order
│  │  └─ Services/
│  │     ├─ DataService        # ProfileStore, session lock, migrations, "save soon"
│  │     ├─ ConfigService      # live config + kill switches (DataStore key, 60 s refresh, MessagingService ping)
│  │     ├─ CombatService      # skill casts, 2D hit tests, damage, statuses, revive ring checks
│  │     ├─ EntityService      # enemies, summons, projectiles; snapshot chunking
│  │     ├─ AIService          # 7 archetype brains + boss scripts, 10 Hz staggered tick
│  │     ├─ LootService        # drop rolls, item creation (u32 ids), pickup validation
│  │     ├─ InventoryService   # equip, sell, lock, Forge Upgrade, Stash, Gold
│  │     ├─ ProgressionService # XP, levels, unlock ladder, Sparks, Power
│  │     ├─ ZoneService        # room flow, waves, bosses, rewards, prologue script mode
│  │     ├─ PartyService       # same-server Party Board, invites, hand-off, scaling
│  │     ├─ DailyService       # Daily Goals, Welcome Gifts, (later) Season bar
│  │     ├─ ShopService        # Game Passes, Developer Products, ProcessReceipt
│  │     └─ AntiCheatService   # rate limits, speed/bounds checks, AFK, flag log
│  ├─ client/                  # -> StarterPlayerScripts.Client
│  │  ├─ Main.client.luau
│  │  └─ Controllers/
│  │     ├─ InputController    # touch / KBM / gamepad -> one "intent" API
│  │     ├─ CameraController   # §6
│  │     ├─ EntityRenderer     # pooled enemy/summon models, snapshot interpolation, projectile flight
│  │     ├─ VFXController      # pools, budgets, Battery Saver
│  │     ├─ AudioController    # pooled sounds, music stems
│  │     ├─ HUDController, BagController, MapController, TutorialController ...
│  │     └─ LightingController # §5.2
│  └─ shared/                  # -> ReplicatedStorage.Shared
│     ├─ Config/               # ALL tunable numbers: Heroes, Skills, Sparks, Items, Legendaries,
│     │                        # Enemies, Zones, ClimbFloors, Twists, Loot, UnlockLadder, Budgets
│     ├─ Net/Remotes.luau      # every remote + its typed signature
│     ├─ Types.luau
│     ├─ Logic/                # pure functions: damage, Power, loot rolls, Shapes2D, packing
│     └─ Assets/AssetIds.luau
└─ tests/                      # TestEZ specs for shared/Logic + budget tests
```

Rules:
- **No `_G`, no scattered Scripts.** One server and one client entry point; everything else is a ModuleScript with `Init()` and `Start()`.
- **Data-first:** designers change numbers in `shared/Config` only. `Config/UnlockLadder` is the code copy of `05` §3.
- **Pure logic in `shared/Logic`** for unit tests and client prediction.
- `CollectionService` tags (`Occluder`, `Interactable`, `SpawnPoint`, `RoomBounds`) instead of per-object scripts.

## 16. Server-authoritative combat and networking

### 16.1 The flow
```
Client                                  Server
press skill ─► play anim + VFX now ─►  UseSkill(slot, aim)  ─► validate ─► hit test ─► damage
                                                                                  │
show numbers / deaths / drops   ◄──── CombatEvents (batched) + StateEvents ◄──────┘
```
- **Client intents only:** `UseSkill(slot: u8, aim: Vector2)`, `Dodge(dir: Vector2)`, `Intent(action, args)` for pickup, equip, sell, lock, upgrade, chooseSpark. `Request` for start zone/floor, party and shop. **There is no revive remote:** revive is a server-side ring check (`01` §9).
- **Server validates:** skill unlocked and equipped, cooldown ready, alive, not stunned, aim within range + **2 studs**, pickups within **12 studs**, item owned, costs paid, and the **room-bounds check** on every positional check.
- **Hit detection is 2D math** (enemies are circles on XZ; skills are the 5 shapes) in `shared/Logic/Shapes2D`.
- **Lag fairness:** rewind = `min(interpolationDelay + RTT/2, 200 ms)`, with RTT from **`Player:GetNetworkPing()`** measured by the server. Client timestamps are never used. The **dodge grace** uses the same value. The server keeps 200 ms of position history (4 ticks at 20 Hz).

### 16.2 Remotes

| Remote | Type | Direction | Rate limit / size |
|---|---|---|---|
| `UseSkill` | RemoteEvent | C→S | 10/s |
| `Dodge` | RemoteEvent | C→S | 3/s |
| `Intent` (pickup, equip, sell, lock, upgrade, spark) | RemoteEvent with action enum | C→S | 15/s total |
| `Request` (start zone/floor, party, shop) | RemoteFunction (server never invokes the client) | C→S | 2/s |
| `Snapshots` | **UnreliableRemoteEvent**, `buffer` | S→C | 10 Hz, **chunks ≤ 800 B** |
| `CombatEvents` (damage numbers, hit flashes) | UnreliableRemoteEvent, batched `buffer` | S→C | 20 Hz, **≤ 800 B per packet**, priority dropping |
| `Projectiles` (spawn/end) | RemoteEvent (reliable), batched | S→C | on change |
| `StateEvents` (deaths, drops, level-ups, inventory deltas, statuses, room clear) | RemoteEvent (reliable), batched | S→C | on change |

- Unreliable payloads above ~900–1,000 bytes are **silently dropped** by Roblox, so every unreliable packet is capped at **800 B**. A unit test packs the worst case (40 enemies + 12 summons, max flags) and **fails above 800 B per chunk**.
- **CombatEvents priority dropping:** when a packet would exceed 800 B, drop ally damage numbers first, then your non-crit numbers; crits, your deaths and boss events are kept.
- All arguments are checked for **type, range and NaN/inf** before use. Losing an unreliable packet only loses a visual.

### 16.3 Player movement and statuses
- Default character physics with **client network ownership**.
- **Enemies never displace players** (`01` §3). No knockback, push or pull on players.
- **Player Slow and Stun** arrive as a reliable `StateEvents` entry; the client applies them, and the server's speed check expects them.
- Speed check every 0.5 s: allowed = base × (1 + item bonus ≤ 30%) × status × 1.25 tolerance; Dodge allows a 10-stud burst. Violations snap back and add a flag (§20).

## 17. Entities: enemies, summons and projectiles

**One sentence:** The server moves enemies and summons as small data records, and every client draws them with pooled models.

- **Enemy record:** `{id, typeId, pos: Vector2, yaw, hp, state, targetId, statusFlags}`. No `Humanoid`, no physics, no network ownership. Simple steering + pre-baked 2-stud nav grids per room.
- **Summon record:** same shape, `team = player`, `ownerId`. Turrets are static and "fire at nearest" with no pathing. **Summon attacks ≤ 2/s each.**
- **AI tick:** 10 Hz, staggered; movement at 20 Hz.
- **Snapshots:** 10 Hz `buffer`, ~10 B per entity (id u16, x i16, z i16, yaw u8, state u8, hp% u8, flags u8), **chunked ≤ 800 B** with the entity range in the header. Clients interpolate 100 ms behind.
- **Projectiles are never streamed.** The server sends one reliable `ProjectileSpawned {id, origin, dir, speed, ttl, type}` and one `ProjectileEnded {id}`. Flights are straight lines or simple arcs, so clients simulate them deterministically. The server simulates the same path in 2D for hits.
- **Client:** `EntityRenderer` takes a model from the pool (one pool per archetype rig + skin), plays its state animation, applies hit flash (color swap) and death burst.
- **Prologue slow motion:** the prologue server has a global `timeScale` in `EntityService` (single player, so no per-instance complexity).

### 17.1 Budgets per Run server (`shared/Config/Budgets`)

| Item | Budget | Enforcement |
|---|---|---|
| Active enemies | **≤ 40 per run server**, any party size | Extra enemies queue as later waves |
| Summons | **≤ 4 per player, ≤ 12 per server** | Oldest non-Gizmo summon removed first |
| Summon attacks | ≤ 2/s per summon | AI tick |
| Enemy projectiles | ≤ 60 alive | Oldest despawns |
| Player projectiles | ≤ 20 per player; **≤ 5 per cast** | Legendary/Spark budget test (§22) |
| Cooldown resets | 10 s internal cooldown | CombatService |
| Ground loot labels | ≤ 30 visible per player | Auto-sell |
| Server frame time | ≤ 8 ms average, ≤ 16 ms p99 | Bot load test |
| Server → client bandwidth | ≤ 40 KB/s average per player, 80 KB/s peak | Stats sampling in test builds |
| Server memory (Run) | ≤ 800 MB | One biome kit loaded |

## 18. StreamingEnabled

| Setting | Hub | Run / Prologue |
|---|---|---|
| `StreamingEnabled` | true | true |
| `StreamingMinRadius` / `TargetRadius` | 64 / 192 | 64 / 160 |
| `StreamOutBehavior` | Opportunistic | Opportunistic |
| `ModelStreamingMode` | Atomic for stations | Atomic for room kits |
| Persistent models | Plaza landmarks | Current room's doors and exit portal |

- Rooms stream as **Atomic** models. Never assume a part exists on the client: `WaitForChild` with timeouts, `CollectionService` signals, `Player:RequestStreamAroundAsync(nextRoomPos)` ~1 s before moving the party.
- Enemies, projectiles, labels and VFX are client-created from pools, unaffected by streaming.

## 19. DataStore save schema

### 19.1 Rules
- **ProfileStore** for session locking and saving. Store `PlayerData_v1`, key `"P_" .. userId`.
- **ProfileStore owns the write schedule.** Game code only marks the profile **"save soon"** (room clear, boss kill, Legendary, Upgrade). **Forced saves only on: `ProcessReceipt`, before a teleport (release), and `BindToClose`.** This keeps us under the per-key write limit (~1 write per 6 s).
- `schemaVersion` + ordered migrations in `DataService/Migrations`. Migrations add or rename; they never delete items.
- The profile is only changed by server services; the client gets a read-only copy (diffs via `StateEvents`).
- Budget: < 60 KB per profile.

### 19.2 Schema (Luau types; short keys in storage)

```lua
type Profile = {
  schemaVersion: number,
  createdAt: number, lastLogin: number,
  gold: number,
  nextItemId: number,              -- u32 counter for item ids (no GUIDs)
  activeHero: string,              -- "brann" | "vela" | "mox"
  heroes: { [string]: HeroSave },
  bag: { Item },                   -- max 30, shared by all heroes
  stash: { Item },                 -- 60 + 30 per extra tab (1 free at L20, up to 4 bought)
  world: {
    unlockedZones: { [string]: boolean },
    bossesBeaten: { [string]: boolean },
    highestFloor: number,
    storyStep: number,
    badLuckMeter: number,
  },
  daily: { day: number, goals: { { id: string, progress: number, claimed: boolean, issuedDay: number } } },
  welcomeGifts: { claimed: number, lastClaimDay: number },
  season: { id: number, points: number, claimedSteps: { number }, hasPass: boolean },  -- post-launch
  tutorial: {
    prologueDone: boolean, equipTaught: boolean, dodgeTaught: boolean, sparkTaught: boolean,
    scriptedLootGranted: { [string]: boolean },  -- prologue drops never re-roll
    unlocksSeen: { [string]: boolean },
  },
  cosmetics: { owned: { [string]: boolean }, equipped: { [string]: string } },
  purchases: { stashTabs: number, receiptIds: { string } },  -- last 50 PurchaseIds
  settings: { batterySaver: boolean?, shake: "off"|"low"|"full", numbers: "all"|"mine"|"off",
              autoSell: boolean, colorBlind: string?, music: number, sfx: number, ui: number },
  flags: { cheatScore: number, lastFlagAt: number? },
}

type HeroSave = {
  level: number, xp: number,
  sparks: { [string]: "A" | "B" },  -- keys: attack, skill1, skill2, super, special
  gear: { [string]: Item? },        -- Weapon, Helmet, Armor, Gloves, Boots, Charm
}

type Item = {                       -- 1-letter keys, < 60 bytes
  id: number,                       -- from nextItemId
  b: number,                        -- base index into Config/Items
  r: number,                        -- rarity 1-4
  il: number,                       -- item level (raised by Forge Upgrade)
  s: { { number } },                -- up to 3 {statIndex, value}
  lp: number?,                      -- Legendary power index
  lk: boolean?,                     -- locked
}
```

### 19.3 Other stores

| Store | Type | Use |
|---|---|---|
| `ClimbBoard_S{season}` | OrderedDataStore | Best Floor per **player** (any party size), written on run end, read top 100 cached 60 s |
| `LiveConfig` | **DataStore key** (source of truth) | Events, kill switches, shop rotation. Servers cache it, refresh every 60 s, and refresh at once on a `MessagingService` ping. (MemoryStore entries expire after ≤ 45 days, so it is never the source of truth.) |
| `PartyHandoff` | MemoryStore SortedMap, TTL 5 min | Party members + run settings for Hub → Run teleports |
| `FriendJoin` | MemoryStore, TTL 30 min | Which hub server a new player's friend is on (prologue → friend) |
| Purchases | `ProcessReceipt` + `receiptIds` | Grant once, force-save, then `PurchaseGranted` |

## 20. Anti-exploit

**One sentence:** Assume every client is lying, and make lying useless.

1. **Server owns everything that matters:** damage, Health, enemies, summons, drops, items, Gold, XP, unlocks, purchases.
2. **Validate every remote:** types, ranges, NaN/inf, ownership, distance (pickup 12 studs, station 10 studs), state (in hub for Spark changes, in run for skills).
3. **Room-bounds check on every positional check** (pickups, Healing Fountains, revive rings, stations): the position must be inside the current room's `RoomBounds` part.
4. **Rate limits** per remote with a token bucket; excess requests are dropped silently.
5. **Movement checks:** speed, teleport distance, room bounds; violations snap back.
6. **No client-side enemies or loot records,** so "kill all" or "spawn loot" scripts have nothing to touch.
7. **Dupe protection:** u32 item ids, server pickup lock, session locking.
8. **Teleport data is never trusted;** parties and run settings come from MemoryStore and the profile.
9. **Lag compensation uses server-measured ping only** (§16.1).
10. **AFK and leaderboards:** the AFK check counts **movement and skill input** (not "any input"), so Auto-Attack + a joystick macro does not count as playing. A Prism Climb clear counts for the board only above a **per-Floor minimum clear time** and with no AFK trigger.
11. **Prologue loot flags** (`tutorial.scriptedLootGranted`) stop re-rolls by rejoining.
12. **Soft response first:** suspicious actions add to `cheatScore` and are logged; only extreme repeated scores kick. Kids on bad Wi-Fi are never banned for lag.
13. **Debug/cheat remotes** exist only in Studio/test places, gated by group rank, **and are stripped from public place builds by a CI step** that fails if any `Debug*` remote is present.
14. **Economy watch:** daily Gold per hour played; outliers > 3× the median are flagged.

## 21. Performance targets

| Device tier | Example class | Target FPS | Client memory | Defaults |
|---|---|---|---|---|
| **Low phone** | 3 GB Android (2020-era) | 30 (dips to 25 in bosses OK) | ≤ 700 MB | Battery Saver On |
| **Mid phone** (reference) | 4 GB Android (2022-era) / iPhone 11-class | **30 stable** | ≤ 900 MB | Battery Saver Off |
| **PC** | Integrated graphics laptop | 60 | ≤ 1.5 GB | Full |
| **Console** | Xbox One S / PS4 | 30–60 | ≤ 1.2 GB | Full |

- **Join to fighting:** ≤ 30 s on the mid phone (Prologue place preloads only its kit, the hero and 4 UI sheets).
- **Teleports:** ≤ 10 s on the mid phone.
- **Client frame budget (33 ms):** rendering ≤ 20 ms, scripts ≤ 6 ms (EntityRenderer ≤ 2 ms for 40 enemies + 12 summons), physics ≤ 3 ms.
- **Instances:** ≤ 15,000 in `workspace` on the client in a room.
- **Leaks:** every controller uses a cleanup helper (Trove/Maid-style); no per-frame allocations in hot loops.
- **Perf gate:** weekly on the reference phones in a **"worst room"** (4 players incl. 2 Mox, 40 enemies, 12 summons, 60 projectiles, max VFX). Below 30 FPS average blocks release.

## 22. Testing and QA

- **Unit tests (TestEZ, CI):** damage, Power, loot rolls (fixed seeds), Shapes2D, migrations, **snapshot/CombatEvents packing ≤ 800 B**, unlock ladder vs `Config/UnlockLadder`.
- **Budget test (CI):** equips **every Legendary on every hero skill with every Spark** and simulates one cast; fails if a cast exceeds 5 projectiles, the summon caps, or fires a cooldown reset inside 10 s.
- **Bot load test:** 4 scripted players for 10 minutes in the Run place; records frame time and bandwidth against §17.1.
- **Multi-client playtests** (Server + 4 clients) for every combat change.
- **Save safety:** kill the server mid-save, teleport during autosave, teleport failure, join two servers at once, rejoin mid-prologue.
- **Analytics:** the FTUE funnel (`05` §9) + FPS and memory buckets per device tier.

## 23. Tech build order

The milestone plan lives in `ROADMAP.md`. Technical order:

1. Scaffold (Rojo, Wally, CI, bootstraps, Remotes, Config).
2. **Weeks 1–2 go/no-go spike:** EntityService + EntityRenderer with **40 Swarmers** and snapshot chunking on the reference phone at 30 FPS, **plus Hub → Run → Hub with ProfileStore** (incl. one forced teleport failure). If either fails, stop and re-plan. **We do not prototype Humanoid enemies.**
3. Camera + Input (touch first).
4. CombatService with Brann's 4 skills + Dodge.
5. Loot + Bag + Power.
6. Prologue place (Sunfall Cove + Old Crackshell) with the tutorial script.
7. Perf gate on the reference phones → MVP playtest.

---

## Open questions

- **Reference devices:** which 2 real phones (one Android, one iPhone) are the official perf-gate devices? (`DECISIONS.md`)
- **Music budget:** 5 commissioned tracks at launch, or 3 (hub, combat, boss) with biome tracks added per season? (`DECISIONS.md`)
- **Custom hero vs avatar** blocks hero art production (`DECISIONS.md`).
