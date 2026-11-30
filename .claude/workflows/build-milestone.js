export const meta = {
  name: 'build-milestone',
  description: 'Build a roadmap milestone in Luau: foundation contract, parallel system builders, review, fix, verify',
  whenToUse: 'Implement a ROADMAP.md milestone. Pass {preset: "beta"} (see PRESETS in the script), or a custom {milestone, foundationTask, flowCheck, builders:[{key, owns, task}]}. No args = MVP.',
  phases: [
    { title: 'Foundation', detail: 'project scaffold, Types, Protocol, Config, pure Logic + tests, ARCHITECTURE contract' },
    { title: 'Build', detail: 'one builder per system group, disjoint files' },
    { title: 'Review', detail: 'Roblox security/perf review + cross-file contract check' },
    { title: 'Fix', detail: 'apply review findings' },
    { title: 'Verify', detail: 'scripts/check.sh green (format, lint, 4 place builds, tests, strict types)' },
  ],
}

// ---------- Milestone presets: re-run a milestone with {preset: "<name>"}; any other arg overrides a preset field ----------
const PRESETS = {
  beta: {
    milestone: 'Beta (docs/concept/ROADMAP.md section 3): Vela, Coralcrest Shores + Queen Clatterclaw + story ending, all 12 Legendaries, level cap 25, Prism Climb Floors 1-10 with 3 Twists and Crack Keepers, leaderboard, Welcome Gifts, Show-off Stage + Inspect, Shop (Supporter pass, Stash tabs, cosmetics), complete Settings, LiveConfig with kill switches, Founder nameplate, and the GDD section 3.1 Beta additions (Loot Sweep, Equip Best, Lumi’s Lantern, Tomorrow\'s gift). Builds on the CI-green Alpha.',
    flowCheck: 'L16 Alpha save loads and migrates -> pick Vela at L6 in the hub -> travel to Coralcrest zone 1 -> tide pools telegraph and hurt -> room clear sweeps loot into the Bag -> Equip Best -> lose to Sir Pinchington twice -> Lantern on the third try -> Queen Clatterclaw -> ending scene -> Prism Climb unlocked on the Map -> Floor 1 with a Twist banner -> Crack Keeper -> best Floor on the leaderboard -> back in the hub: Welcome Gift with tomorrow’s silhouette, Shop at L15 with previews (purchase prompts, receipt granted once), Show-off Stage + Inspect, Settings color-blind preset, LiveConfig kill switch turns Prism Climb off -> rejoin with everything saved',
    foundationTask: `First read docs/concept/ROADMAP.md section 3, GDD.md (including section 3.1 Beta additions and the new
DECISIONS.md section F), docs/tech/ARCHITECTURE.md v2 (the current contract), then the parts of 02 (Vela), 03 (all 12
Legendaries, Stash tabs), 04 (Coralcrest Shores, Queen Clatterclaw, Prism Climb, Twists, leaderboard), 05 (Settings,
accessibility, glossary) and 07 (Welcome Gifts, Show-off Stage, Shop catalog, Founder) that Beta needs. Read the existing
src/shared files before changing them: you EXTEND the Alpha foundation, never rewrite working code.
Then write the shared foundation every Beta builder builds against (they work in parallel and only see what you write):
1. src/shared/Types.luau + Config/Save: save schema v3 (Welcome Gifts day/claimed, Prism Climb best floor + best clear
   time, owned/equipped cosmetics, Stash tab count (free L20 tab + bought), shop receipts already granted (purchase ids
   for idempotency), founder flag, settings (color-blind preset, Battery Saver, loot options), lantern wipe counters per
   boss id, equipBestSeen). Logic/SaveMigration v2 -> v3 with a spec that migrates a real v2 fixture.
2. Config: Heroes/Skills (Vela: 4 skills + Star Count Special, projectile speeds, <= 5 projectiles per cast), Sparks for
   Vela, Legendaries (all 12, each with its budget fields), Enemies (7 Coralcrest skins on the 7 shared rigs, mini-bosses
   Sir Pinchington and Grand Puffer, boss Queen Clatterclaw, 2 Crack Keepers remixed from existing bosses: telegraphs
   >= 0.5 s / bosses >= 1 s), new Config/Coralcrest (3 zones, 5 layouts, tide-pool hazard timings, ending scene beats),
   new Config/Climb (Floors 1-10, scaling 1 + 0.15 x (Floor - 1), Twists Big Ones / Zoomies / Popcorn with their numbers,
   floor milestone cosmetics, minimum clear times), Progression (cap 25, XP curve, ladder to 25 incl. L11 Welcome Gifts,
   L15 Shop, L20 free Stash tab, story end -> Prism Climb), new Config/Shop (Supporter of the Light, Extra Stash Tab x4,
   6-9 cosmetics with prices from 07; product/pass ids 0 = not created yet, code must handle 0), new Config/WelcomeGifts
   (7 days), new Config/LiveConfig (defaults + kill switches per feature + Gold Rush / Double Goals toggles), Config/Beta
   (founder grant on, Beta label), Config/Lantern (2 wipes, +25% Health, +15% Damage, story bosses only), Loot Sweep and
   Equip Best numbers, Audio/AssetIds for Coralcrest music (0 = not uploaded).
3. Logic (zero requires, plain numbers): ClimbScaling + Twists, ProjectilePath (straight / pierce / bounce hops, arrival
   times), Leaderboard (score encoding floor + clear time into one OrderedDataStore integer, minimum-clear-time check),
   WelcomeGifts (day advance by UTC day, 7-day cycle, tomorrow preview), ShopGrant (idempotent receipt grant against the
   save's granted ids; never grants Power), LiveConfigMerge (validate + merge remote values over defaults, reject bad
   types), EquipBest (pick per slot by Power for a hero, never swap out an equipped Legendary), Lantern (wipe counter
   rules), LootSweep (which drops of a room belong to whom, Bag-full leftovers). Extend Legendary/CastPlan for Vela and
   the 6 new Legendaries so the existing Budget test covers 3 heroes x 12 Legendaries x all Spark picks.
4. Net/Protocol + Remotes + StateEvents: new Request kinds (EquipBest, ClaimWelcomeGift, BuyCosmetic/EquipCosmetic,
   Inspect, LeaderboardFetch, StartClimb, ShowoffStage), StateEvent kinds (Lantern, LootSweep, Twist, FloorClear,
   EndingScene, WelcomeGift, ShopGranted, LiveConfig), ProjectileKinds for Vela, tutorial/ending beat ids.
5. tests/specs for every new Logic module plus a BetaConfig spec pinning the numbers above (cap 25, 12 Legendaries,
   3 heroes, 2 islands x 3 zones x 5 layouts, Floors 1-10, 3 Twists, no Shop item that touches Power/Gold/XP/drop rates,
   Lantern never in Climb, telegraph minimums for every new enemy). Keep all 146 existing tests passing.
6. docs/tech/ARCHITECTURE.md v3: mark new items [v3]; add the new services/controllers below with their public API,
   remotes/StateEvents and Config; update the server ORDER in section 1.3 (new services: ShopService, LiveConfigService,
   LeaderboardService) and the client order in 1.4; update section 9 (local checks = bash scripts/check.sh, tests run
   with Lune locally) and the file-ownership table in section 10 to match the builders below. Roblox ships an engine
   service named ConfigService: our module is LiveConfigService.
Finish with: bash scripts/check.sh (it must pass; builders' service files do not exist yet, that is fine).`,
    builders: [
      { key: 'server-combat', owns: 'src/server/Services/CombatService.luau, EntityService.luau, AIService.luau, AntiCheatService.luau',
        task: 'Vela: 4 skills + Star Count Special with projectile spawn/end events (server resolves hops from Logic/ProjectilePath and applies damage on arrival; never stream projectiles), her Sparks and 2 Legendaries, plus the 6 new Legendaries via Logic/Legendary. CombatEvents priority dropping under Vela volleys. Coralcrest skins of the 7 archetypes (Config-driven behavior tweaks only), tide-pool hazard damage (zone tells the service which circles are live through an API you expose), mini-bosses Sir Pinchington and Grand Puffer, boss Queen Clatterclaw, 2 Crack Keepers. Prism Climb: floor scaling and the 3 Twists applied at spawn/death (Big Ones, Zoomies incl. heroes, Popcorn red circles that are telegraphed). Lumi’s Lantern buff in Health/Damage when the zone flags the attempt. AFK rule (movement + skill input) feeding leaderboard eligibility. Token buckets for every new Request.' },
      { key: 'world-zone', owns: 'src/server/Services/ZoneService.luau, WorldBuilder.luau, HeroRigService.luau, GlimmerwoodBuilder.luau, and new src/server/Services/CoralcrestBuilder.luau, ClimbBuilder.luau',
        task: 'CoralcrestBuilder: 3 Coralcrest Shores zones, 5 room layouts (mirroring + pack shuffle via RoomPlan), chunky low-poly beach/reef kit from the palette, tide-pool hazard spots, bonus rooms reused from Glimmerwood. ClimbBuilder: the Prism Climb floor arena kit (reuses biome rooms with a crystal tint). ZoneService: Coralcrest room flow and hazard timing, Queen Clatterclaw fight and the launch story ending scene (beats via StateEvents, then Prism Climb unlocks), Prism Climb run mode (Floors 1-10, one Twist per climb shown as a banner event, Crack Keeper on each floor top, floor milestone cosmetics via the data services, clear time -> LeaderboardService.submit with server-side validation), Loot Sweep on every room clear (calls LootService), Lumi’s Lantern (count party wipes per story boss, flag the next attempt, reset on win, never in Climb). Respect LiveConfig kill switches (Climb off -> refuse start politely). HeroRigService: Vela placeholder rig; replace the deprecated Player:LoadCharacter with LoadCharacterAsync. WorldBuilder: Vela statue becomes playable at L6 note only (prologue stays Brann).' },
      { key: 'server-data', owns: 'src/server/Services/DataService.luau, InventoryService.luau, LootService.luau, ProgressionService.luau, AnalyticsService.luau',
        task: 'Schema v3 load/migrate (via Logic/SaveMigration), level cap 25 and the ladder to 25, free Stash tab at L20 + bought tabs (granted by ShopService through an API you expose), all 12 Legendaries in drop tables (hero-specific ones only for that hero), Equip Best request (Logic/EquipBest, same validation as Equip, unlocked after the first manual equip), Loot Sweep API (LootService.sweepRoom(runId, roomId) -> Bag or Bag-full leftovers, junk auto-sold), cosmetics ownership/equip (shop, floor milestones, Founder), Founder flag on any Beta login (Config/Beta), Lantern counters in the save, forced save after purchases. Analytics: economy events for Gold sources/sinks, progression events for Climb floors, funnel steps for Coralcrest and the ending, shop events.' },
      { key: 'world-hub', owns: 'src/server/Services/HubService.luau, TravelService.luau, HubBuilder.luau, PartyService.luau, ChatService.luau, src/server/Main.server.luau, default.project.json, prologue.project.json, hub.project.json, run.project.json',
        task: 'Main: add ShopService, LiveConfigService, LeaderboardService to the boot ORDER from the contract. Hub: Coralcrest island lit on the Map once Glimmerwood is done, the Prism crack after the story ending, Shop station live at L15, Show-off Stage (stand on it -> spotlight + nameplate visible hub-wide, cosmetics within 60 studs on mobile) and Inspect (tap a player -> their gear card + Power; read-only, rate limited), Founder/Premium/Supporter nameplate tags, Beta label. Travel/Party: Coralcrest zones and Prism Climb runs for the whole party (Climb requires every member to have unlocked it), LiveConfig kill switches checked before travel. Chat: Quick Chat lines for Climb/Lantern if the contract adds them.' },
      { key: 'server-meta', owns: 'new src/server/Services/ShopService.luau, LiveConfigService.luau, LeaderboardService.luau, and src/server/Services/DailyService.luau',
        task: 'ShopService: MarketplaceService ProcessReceipt that is idempotent (Logic/ShopGrant against the save, grant then save, return PurchaseGranted only after the save), UserOwnsGamePassAsync cached per session, PromptGamePassPurchaseFinished handling, Supporter of the Light perks (cosmetic + nameplate only), Extra Stash Tabs (max 4), 6-9 cosmetics with Gold or Robux prices, PolicyService checks (hide paid items where not allowed), product id 0 = item hidden. LiveConfigService: read Roblox experience configs if available else the LiveConfig DataStore key, merge via Logic/LiveConfigMerge, refresh every 60 s and on a MessagingService ping, expose get(key) and changed signal, push LiveConfig StateEvents. LeaderboardService: OrderedDataStore ClimbBoard_S{season}, submit with server-side clear validation (min clear time, AFK flag, party size), cached top 100 (refresh <= every 60 s), Friends tab with <= 20 reads per request, budget-aware retries. DailyService: Welcome Gifts (L11, 7 days by UTC day, claim request, tomorrow preview) and the Double Goals toggle from LiveConfig.' },
      { key: 'client-core', owns: 'src/client/Controllers/InputController.luau, CameraController.luau, EntityRenderer.luau, VFXController.luau, AudioController.luau, HeroAnimator.luau, DoorController.luau, src/client/Main.client.luau',
        task: 'Vela projectiles flown on clients from the Projectiles remote (pooled bolts/stars, end events), Vela animations, the 7 Coralcrest skins on the shared rigs, Sir Pinchington / Grand Puffer / Queen Clatterclaw / Crack Keeper placeholder models, tide-pool and Popcorn red telegraphs, Zoomies speed lines, Big Ones scale, Loot Sweep fly-to-player VFX (pooled, capped), Lantern glow on heroes, cosmetics (hero skins, glows) rendered within 60 studs on mobile, color-blind presets (telegraph/rarity colors from Config) and Battery Saver tiers in VFX, Coralcrest + Climb music via AudioController, ending scene camera. Main.client: register new controllers in the contract order.' },
      { key: 'client-ui', owns: 'src/client/Controllers/HUDController.luau, BagController.luau, TutorialController.luau, LootLabelController.luau, SettingsController.luau, SparkController.luau, HeroPickerController.luau, ForgeController.luau, src/client/UI/ (any files)',
        task: 'Vela in the hero picker (L6) and HUD (Star Count), Equip Best button in the Bag (appears after the first manual equip), Bag-full bubble after a sweep, Lantern icon + Lumi bubble on the HUD, Twist banner (big icon, <= 4 words) and Floor counter in Climb, ending-scene captions, Beta label. Settings complete: controls (layout, Auto-Attack option off by default), display, accessibility (color-blind presets, text size, reduced motion, glossary from GDD section 8), loot options, Battery Saver. All player-facing strings short and routed through one UI text table so Roblox auto-translation works (DE/PT/ES length check: no clipped labels with TextScaled limits).' },
      { key: 'client-meta', owns: 'src/client/Controllers/MapController.luau, PartyController.luau, DailyController.luau, HubController.luau, MinimapController.luau, QuickChatController.luau, and new src/client/Controllers/ShopController.luau, LeaderboardController.luau, InspectController.luau, WelcomeGiftController.luau',
        task: 'Map: Coralcrest island + zones with check/! marks, the Prism crack and Floor picker (best floor + 1). Shop UI (L15): Supporter pass, Stash tabs, cosmetics with 3D previews in a ViewportFrame, owned state, purchase prompts only, never a timer or random box. Leaderboard: top 100 and Friends tabs, own rank, Floor + time. Inspect card on tapping a player in the hub. Welcome Gift card with today’s gift, claim button and tomorrow’s silhouette. Show-off Stage prompt. Party: Climb start needs everyone ready. Hub station markers for the live Shop. Touch-first, gamepad-navigable, safe-area aware.' },
    ],
  },
}

const A = Object.assign({}, (args && args.preset && PRESETS[args.preset]) || {}, args || {})
if (args && args.preset && !PRESETS[args.preset]) throw new Error(`Unknown preset ${args.preset}; known: ${Object.keys(PRESETS).join(', ')}`)

const MILESTONE = A.milestone || 'MVP (docs/concept/ROADMAP.md section 1): 1 hero (Brann), the Sunfall Cove prologue (2 rooms + arena), boss Old Crackshell, loot + Bag, onboarding, saves, hub stub.'

const RULES = `
Project: "Shardfall", a colorful low-poly Roblox ARPG. Source of truth: docs/concept/GDD.md and the area docs it links
(01 combat/controls, 02 heroes, 03 loot, 04 world, 05 onboarding/UX, 06 art/audio/tech bible). Milestone: ${MILESTONE}
Engineering rules (from 06 Part C, apply them, do not re-litigate):
- Rojo layout: src/server -> ServerScriptService.Server, src/client -> StarterPlayer.StarterPlayerScripts.Client,
  src/shared -> ReplicatedStorage.Shared. One bootstrap each (Main.server.luau / Main.client.luau); everything else is a
  ModuleScript exposing Init(registry) and Start(). No _G, no loose Scripts, --!strict at the top of every file.
- Server-authoritative: the client only sends intents (UseSkill, Dodge, Intent, Request); validate type, range, NaN/inf,
  rate limits (token bucket), distances, ownership. Enemies are data records on the server (no Humanoids), replicated as
  buffer snapshots on an UnreliableRemoteEvent in chunks <= 800 bytes; clients render pooled models and interpolate.
- All tunable numbers live in src/shared/Config. Pure, Roblox-free logic lives in src/shared/Logic (plain numbers, no
  Vector2/Instance/game, no require of Roblox-only modules) so tests/ can run it in a plain Luau VM.
- No external assets exist yet: build placeholder low-poly art from Parts/WedgeParts/MeshParts-free geometry using the
  palette hex codes in 06 §2. Asset ids (sounds, images) go in src/shared/Assets/AssetIds.luau with 0 = "not yet", and
  code must skip id 0 gracefully.
- Clean up connections (a small Trove-like helper in shared/Util), pool instances, no per-frame allocations in hot loops.
- In Studio TeleportService does not work: anything that teleports must fall back to moving the player inside the same
  place when RunService:IsStudio() is true.
- Keep it simple and readable; comment the why, not the what. Do not touch files outside the ones you own.
- Checks: \`bash scripts/check.sh\` runs everything CI runs (StyLua, Selene, rojo build of all four places, the Logic/Config
  tests with Lune or the Luau CLI, the no-Debug-remote check, the luau-lsp strict type check). Run single steps while you
  work: \`stylua <files>\`, \`selene <files>\`, \`lune run tests/run.luau\`. Files use LF line endings and tabs (stylua.toml).
- Before writing Roblox API code, load the matching roblox-skills skill (e.g. roblox-skills:roblox-monetization for
  purchases, roblox-skills:roblox-data-stores for saves/leaderboards, roblox-skills:roblox-ui for screens) instead of
  guessing APIs; prefer current APIs over deprecated ones (e.g. Player:LoadCharacterAsync, not LoadCharacter).
`.trim()

const DEFAULT_BUILDERS = [
  { key: 'server-data', owns: 'src/server/Services/DataService.luau, InventoryService.luau, LootService.luau, ProgressionService.luau, AnalyticsService.luau',
    task: 'Session-locked saves (UpdateAsync lock with lease + heartbeat, schemaVersion + migrations, "save soon" queue respecting the per-key write limit, BindToClose, release on leave/teleport; Studio-safe when API access is off). Loot rolls on kill (via Logic), pickup validation (12 studs, pickup lock), scripted prologue drops with tutorial.scriptedLootGranted, auto-sell Commons, Bag (30) equip/sell, Gold, Power, XP and levels 1-6 with the unlock ladder, FTUE analytics funnel (AnalyticsService:LogOnboardingFunnelStepEvent where valid, otherwise print in Studio). Push inventory/level deltas through StateEvents.' },
  { key: 'server-combat', owns: 'src/server/Services/EntityService.luau, AIService.luau, CombatService.luau, AntiCheatService.luau',
    task: 'EntityService: enemy records, 20 Hz movement, global timeScale (prologue slow motion), snapshot packing via shared Logic codec at 10 Hz, budgets. AIService: Swarmer (Crystal Crab), Brute, Elite variant, and the Old Crackshell boss script (2 attacks, phase 2 at 50%, tutorial assist), 10 Hz staggered, with telegraphs sent as StateEvents >= 0.5 s before hits. CombatService: Brann Hammer Swing / Leap Slam / Anvil Drop / Spinning Storm + Dodge, cooldowns, auto-aim fallback, 2D shape hit tests from Logic, damage/crit, player Health, health orbs, Healing Fountain, death/respawn rules, CombatEvents batching with priority dropping. AntiCheatService: token buckets per remote, speed check, room bounds, cheatScore logging.' },
  { key: 'server-world', owns: 'src/server/Services/WorldBuilder.luau, ZoneService.luau, HeroRigService.luau, src/server/Main.server.luau',
    task: 'WorldBuilder: procedurally builds the Sunfall Cove prologue (beach start with hero statues - Brann playable, others "coming soon" -, room 1, room 2, Crackshell\'s Nest arena, Healing Fountain, exit portal) and a hub stub plaza with a Map stand, all chunky low-poly "toy box at golden hour", plus Lighting/Atmosphere/post-processing per 06 §5 and StreamingEnabled settings. RoomBounds/SpawnPoint/Interactable CollectionService tags. ZoneService: room flow (doors lock, waves, room clear), prologue script mode with ordered tutorial beats that the client TutorialController listens to via StateEvents, dodge-lesson slow motion, failsafes, boss start/end, portal to hub stub (teleport or Studio move), Map stand that replays the arena as a test zone. HeroRigService: placeholder custom Brann hero as a chunky R6-compatible StarterCharacter built from parts (decision A1: custom heroes), player display name shown. Main.server.luau: require every service in src/server/Services, Init all, then Start all, with clear error output.' },
  { key: 'client-core', owns: 'src/client/Controllers/InputController.luau, CameraController.luau, EntityRenderer.luau, VFXController.luau, AudioController.luau, src/client/Main.client.luau',
    task: 'InputController: one intent API across touch (floating joystick handled by default controls; Attack/Skill/Skill/Super/Dodge buttons provided by HUD and routed here), PC (WASD, LMB attack, Q/E/R, Space dodge, B bag), gamepad (RT, X/Y/B, A); aim = mouse/stick or auto-aim nearest enemy. CameraController: fixed 55° isometric follow camera with 2 zoom presets, no rotation. EntityRenderer: decode snapshots with the shared codec, interpolate 100 ms behind, pooled placeholder low-poly models per archetype (crab, brute, boss), hit flash, death burst, Elite crown nameplate. VFXController: pooled skill shapes in Player Cyan, red grow-fill telegraphs, white damage numbers with "!" crits, loot beams per rarity, Battery Saver budget. AudioController: pooled SFX + music stems from AssetIds (skip id 0). Main.client.luau: require every controller, Init then Start.' },
  { key: 'client-ui', owns: 'src/client/Controllers/HUDController.luau, BagController.luau, TutorialController.luau, LootLabelController.luau, src/client/UI/ (any files)',
    task: 'Build UI in code (no assets): ScreenGuis with UIScale + safe-area insets, chunky readable toy-like style from 06 §8 and layouts from 05. HUD: Health bar, level + XP, Power, the 5 touch buttons with cooldown sweeps and lock icons until unlocked, Bag button. Bag in Simple Mode (Equip only), 6 gear slots, hero ViewportFrame, compare card with ▲ green / ▼ red labels and Power hidden on the first equip. LootLabelController: tap-to-pick rarity labels (<= 30). TutorialController: listens to prologue beats, shows <= 8-word prompts with device-specific ghost hints (touch/PC/gamepad), toasts for unlocks. Use the Protocol/Remotes from shared only.' },
]

const BUILDERS = A.builders || DEFAULT_BUILDERS
const FLOW_CHECK = A.flowCheck || 'can a new player go: spawn -> first kill -> loot -> equip -> skills unlock -> dodge lesson -> boss -> portal -> hub stub -> rejoin with save?'

const DEFAULT_FOUNDATION_TASK = `First read docs/concept/ROADMAP.md, GDD.md, and the parts of 01/02/03/05/06 the milestone needs. Then write the shared
foundation every other engineer builds against (they work in parallel and only see what you write):
1. Rojo: default.project.json (one place for this milestone, StreamingEnabled set in Workspace properties), selene.toml
   (std = "roblox"), stylua.toml, .gitignore, aftman.toml (rojo, selene, stylua), and .github/workflows/ci.yml running
   stylua --check, selene, rojo build, and the Logic tests with the official luau CLI.
2. src/shared/Types.luau (save schema from 06 §19.2 trimmed to the milestone, Item, HeroSave, enemy/skill types).
3. src/shared/Net/Remotes.luau (server creates, client waits; names from 06 §16.2) and src/shared/Net/Protocol.luau
   (enums: Intent actions, Request kinds, StateEvent kinds with their payload shapes documented, entity states/flags,
   tutorial beat ids, CombatEvent kinds).
4. src/shared/Config/*.luau with every number the milestone needs: Heroes (Brann), Skills (shapes, ranges, damage,
   cooldowns), Enemies (Swarmer, Brute, Elite rules, Old Crackshell), Items (6 slots, bases), Loot (rarity weights,
   stats, scripted prologue drops), Progression (XP curve L1-6, UnlockLadder from 05 §3), Budgets (06 §17.1),
   Palette (06 §2 hex codes as Color3-free hex strings plus a helper in Util), Zones (prologue rooms, waves, beats).
5. src/shared/Logic/*.luau (Roblox-free): Shapes2D, Damage, Power, LootRoll (seeded RNG you implement, no math.random
   state leaks), SnapshotCodec + CombatEventCodec (buffer, chunk <= 800 B), TokenBucket, Xp. Use only the Luau buffer
   library and plain math.
6. src/shared/Util/Trove.luau and Util/Color.luau (hex -> Color3).
7. tests/: a tiny self-contained harness (tests/run.luau with describe/it/expect, exit non-zero on failure) and specs for
   every Logic module, including the worst-case snapshot test (40 enemies + 12 summons) failing above 800 B per chunk.
   Tests load modules with string requires like require("../src/shared/Logic/Shapes2D") so they run under the luau CLI.
   String requires do not work inside Roblox, so Logic modules must have ZERO requires (pass dependencies as arguments).
   Run them with: lune run tests/run.luau (or luau tests/run.luau). They must pass before you finish.
8. docs/tech/ARCHITECTURE.md: THE contract. For each service and controller listed below, its file path, public
   functions with Luau signatures, which remotes/StateEvents it sends or receives, and which Config it reads. Include the
   registry convention (Init(registry) where registry.Services.X / registry.Controllers.X give access to peers).
   Services/controllers to specify: ${BUILDERS.map(b => b.owns).join(' | ')}
`
const FOUNDATION_TASK = A.foundationTask ? `${A.foundationTask}\nServices/controllers the builders own: ${BUILDERS.map(b => b.owns).join(' | ')}\n` : DEFAULT_FOUNDATION_TASK

const SUMMARY = {
  type: 'object',
  properties: {
    files: { type: 'array', items: { type: 'string' } },
    summary: { type: 'string' },
    contract_gaps: { type: 'array', items: { type: 'string' }, description: 'Anything you needed from another owner that the contract did not provide' },
  },
  required: ['files', 'summary', 'contract_gaps'],
}

// ---------- Foundation: one author for the shared contract ----------
phase('Foundation')
const foundation = await agent(`
You are the technical lead. ${RULES}

${FOUNDATION_TASK}
Do NOT write those services/controllers yourself. Return the files you wrote and a summary.`, { label: 'tech-lead', schema: SUMMARY })

// ---------- Build: parallel builders, disjoint file ownership ----------
phase('Build')
const builds = await parallel(BUILDERS.map(b => () => agent(`
You are a senior Roblox engineer. ${RULES}

Read docs/tech/ARCHITECTURE.md first (the contract), then src/shared (Types, Net, Config, Logic, Util), then the design
docs your task touches. Implement exactly the public API the contract gives for your files; if you need something the
contract lacks, add it inside YOUR files only and report it in contract_gaps. You own ONLY: ${b.owns}

Your task: ${b.task}

Make it complete and working, not stubs. Before you return, run \`stylua\` and \`selene\` on the files you own and fix what
they report (do not run them on other owners' files: they are being edited in parallel). Return your files, a summary,
and contract gaps.`, { label: b.key, phase: 'Build', schema: SUMMARY })))

const built = builds.filter(Boolean)
if (built.length < BUILDERS.length) log(`${BUILDERS.length - built.length} builder(s) failed; their files are missing`)
const GAPS = built.flatMap(b => b.contract_gaps)

// ---------- Review: two independent lenses (needs all code) ----------
const FINDINGS = {
  type: 'object',
  properties: {
    findings: { type: 'array', items: { type: 'object', properties: {
      file: { type: 'string' }, line: { type: 'number' }, problem: { type: 'string' }, fix: { type: 'string' },
      severity: { type: 'string', enum: ['blocker', 'major', 'minor'] },
    }, required: ['file', 'problem', 'fix', 'severity'] } },
  },
  required: ['findings'],
}

phase('Review')
const reviews = (await parallel([
  () => agent(`Audit all Luau code under src/ for this Roblox game: remote validation and exploits, DataStore safety and data loss,
memory/connection leaks and per-frame allocations, --!strict typing errors that would fail luau-analyze. Report concrete
findings with file, line and fix. Ignore style nits.`, { label: 'roblox-review', phase: 'Review', schema: FINDINGS, agentType: 'roblox-dev:roblox-reviewer' }),
  () => agent(`${RULES}

You are the integration checker. Five engineers built src/ in parallel against docs/tech/ARCHITECTURE.md. Find every place
where the pieces do not fit: requires of paths/modules that do not exist, functions called that are not defined or with
the wrong arguments, remotes/StateEvent kinds/Protocol enums used inconsistently between sender and receiver, Config keys
read that do not exist, services never initialized by Main, UI that calls controllers that do not exist, and gameplay
flow breaks (${FLOW_CHECK}). Also these reported contract gaps: ${JSON.stringify(GAPS)}
Report concrete findings with file, line and fix.`, { label: 'integration-check', phase: 'Review', schema: FINDINGS }),
])).filter(Boolean)

const ALL = reviews.flatMap(r => r.findings)
const toFix = ALL.filter(f => f.severity !== 'minor')
log(`${ALL.length} findings (${toFix.length} blocker/major)`)

// ---------- Fix ----------
phase('Fix')
const fixed = await agent(`${RULES}

You are the integrating engineer. Apply every blocker and major finding below, and minor ones when cheap. Fold the
builders' contract gaps into src/shared (Config numbers, Protocol enums, Types) where a builder used a local stand-in, and
keep docs/tech/ARCHITECTURE.md in sync with any API change. Finish by running "bash scripts/check.sh --fix" until it
prints "All checks passed." (fix the code, never weaken a check or a test).
Findings:
${JSON.stringify(ALL, null, 1)}
Return the files you changed, a summary, and anything you could not fix in contract_gaps.`, { label: 'integrator', phase: 'Fix', schema: SUMMARY })

// ---------- Verify: the same gate CI runs; up to 2 repair rounds ----------
phase('Verify')
const CHECK = {
  type: 'object',
  properties: {
    passed: { type: 'boolean', description: 'true only if the last run of scripts/check.sh printed "All checks passed."' },
    fixed: { type: 'array', items: { type: 'string' } },
    remaining: { type: 'array', items: { type: 'string' }, description: 'failures still open, with file:line' },
  },
  required: ['passed', 'fixed', 'remaining'],
}
let verify = null
for (let round = 1; round <= 2; round++) {
  verify = await agent(`${RULES}

You are the release gate. Run "bash scripts/check.sh --fix". If anything fails, fix the code (never weaken a check, a
lint rule or a test, never delete a test) and run it again, until it prints "All checks passed." Then re-read the
flow check below against the code and fix any obvious break you find: ${FLOW_CHECK}
Report honestly: passed must be false if the last run did not pass.`, { label: `verify-${round}`, phase: 'Verify', schema: CHECK })
  if (verify && verify.passed) break
  log(`verify round ${round}: ${verify ? verify.remaining.length : '?'} failure(s) left`)
}

return {
  foundation: foundation && foundation.summary,
  builders: built.map(b => ({ files: b.files.length, summary: b.summary })),
  findings: ALL.length, blockersMajors: toFix.length,
  fix: fixed && fixed.summary, unresolved: fixed ? fixed.contract_gaps : ['fix agent failed'],
  checksPassed: !!(verify && verify.passed), checkFailures: verify ? verify.remaining : ['verify agent failed'],
}
