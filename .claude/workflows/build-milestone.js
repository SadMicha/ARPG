export const meta = {
  name: 'build-milestone',
  description: 'Build a roadmap milestone in Luau: foundation contract, parallel system builders, review, fix',
  whenToUse: 'Implement a ROADMAP.md milestone. Default args build the MVP; for later milestones pass {milestone, foundationTask, flowCheck, builders:[{key, owns, task}]}.',
  phases: [
    { title: 'Foundation', detail: 'project scaffold, Types, Protocol, Config, pure Logic + tests, ARCHITECTURE contract' },
    { title: 'Build', detail: 'one builder per system group, disjoint files' },
    { title: 'Review', detail: 'Roblox security/perf review + cross-file contract check' },
    { title: 'Fix', detail: 'apply review findings' },
  ],
}

const MILESTONE = (args && args.milestone) || 'MVP (docs/concept/ROADMAP.md section 1): 1 hero (Brann), the Sunfall Cove prologue (2 rooms + arena), boss Old Crackshell, loot + Bag, onboarding, saves, hub stub.'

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

const BUILDERS = (args && args.builders) || DEFAULT_BUILDERS
const FLOW_CHECK = (args && args.flowCheck) || 'can a new player go: spawn -> first kill -> loot -> equip -> skills unlock -> dodge lesson -> boss -> portal -> hub stub -> rejoin with save?'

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
   In this container, run the tests with: luaurun tests/run.luau (a Luau VM with the buffer library; string requires
   resolve relative to the requiring file). They must pass before you finish.
8. docs/tech/ARCHITECTURE.md: THE contract. For each service and controller listed below, its file path, public
   functions with Luau signatures, which remotes/StateEvents it sends or receives, and which Config it reads. Include the
   registry convention (Init(registry) where registry.Services.X / registry.Controllers.X give access to peers).
   Services/controllers to specify: ${BUILDERS.map(b => b.owns).join(' | ')}
`
const FOUNDATION_TASK = (args && args.foundationTask) ? `${args.foundationTask}\nServices/controllers the builders own: ${BUILDERS.map(b => b.owns).join(' | ')}\n` : DEFAULT_FOUNDATION_TASK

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

Make it complete and working, not stubs. Return your files, a summary, and contract gaps.`, { label: b.key, phase: 'Build', schema: SUMMARY })))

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

You are the integrating engineer. Apply every blocker and major finding below, and minor ones when cheap. Keep the
contract in docs/tech/ARCHITECTURE.md in sync with any API change. Run "luaurun tests/run.luau" and keep it passing; if
"selene" and "stylua" are on PATH, run "selene src" and "stylua src tests" and fix lint errors.
Findings:
${JSON.stringify(ALL, null, 1)}
Return the files you changed, a summary, and anything you could not fix in contract_gaps.`, { label: 'integrator', schema: SUMMARY })

return {
  foundation: foundation && foundation.summary,
  builders: built.map(b => ({ files: b.files.length, summary: b.summary })),
  findings: ALL.length, blockersMajors: toFix.length,
  fix: fixed && fixed.summary, unresolved: fixed ? fixed.contract_gaps : ['fix agent failed'],
}
