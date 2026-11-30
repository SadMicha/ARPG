export const meta = {
  name: 'game-concept',
  description: 'Concept a low-poly Roblox ARPG with subagents: vision, area designs, critique, final GDD + roadmap',
  whenToUse: 'Plan or re-plan the whole game concept. Pass args {brief, outDir} to change the vision or output folder.',
  phases: [
    { title: 'Vision', detail: 'pillars, core loop, art direction, simplicity rules' },
    { title: 'Design', detail: 'one designer per game area, in parallel' },
    { title: 'Critique', detail: 'simplicity/onboarding critic + Roblox feasibility critic' },
    { title: 'Synthesize', detail: 'final GDD, MVP roadmap, open questions' },
  ],
}

const BRIEF = (args && args.brief) || `
A stunning, colorful, low-poly action RPG (ARPG) for Roblox.
- Inspiration: Torchlight: Infinite — its bright, saturated, stylized look and its fast, loot-driven
  isometric combat. Use it as a reference for FEEL and STYLE only: every name, hero, world, enemy,
  item and UI must be original (no copied names, characters, art, music or levels).
- Good features, but nothing complicated. Every system must be explainable in one sentence.
- Onboarding must be crystal clear: a new Roblox player (often young, often on mobile) understands
  the game within the first 5 minutes without reading walls of text.
- Platforms: Roblox on mobile, PC and console; solo and small co-op parties.
`.trim()

const OUT = (args && args.outDir) || 'docs/concept'

const COMMON = `
Project brief:
${BRIEF}

Rules for every designer:
- Keep it simple: prefer 1 good system over 3 overlapping ones. Flag anything that needs a tutorial.
- Be concrete: numbers, examples, lists (e.g. "5 skill slots", "rarities: Common/Magic/Rare/Legendary").
- Stay original; reference Torchlight: Infinite only as "inspired by", never copy its IP.
- Respect Roblox realities: server-authoritative combat, mobile performance, touch controls, DataStores, Roblox monetization rules (no pay-to-win, no loot boxes for Robux without odds).
- Write in Markdown with clear headings. End with "## Open questions" (max 5 bullets).
`.trim()

const SUMMARY = {
  type: 'object',
  properties: {
    file: { type: 'string', description: 'Path of the Markdown file you wrote' },
    summary: { type: 'string', description: '5-10 line summary of the key decisions' },
  },
  required: ['file', 'summary'],
}

// ---------- Phase 1: Vision ----------
phase('Vision')
const vision = await agent(`
You are the creative director. ${COMMON}

Write ${OUT}/00-vision.md containing:
1. Elevator pitch (2 sentences) and a working original game title (+2 alternatives).
2. 3-4 design pillars (e.g. "Juicy loot", "Instant fun", "Readable chaos").
3. The core gameplay loop (moment-to-moment, session, long-term) as a short diagram/list.
4. Target audience and session length.
5. Art direction summary: palette, low-poly rules, lighting mood, readability rules.
6. "Simplicity contract": 6-10 hard rules all other designers must follow.
7. A short list of the game areas that need detailed design (so later designers stay in scope).
Return the file path and a summary.`, { label: 'creative-director', schema: SUMMARY })

const VISION_CTX = `The creative director's vision (read the full file ${vision.file} first and follow its pillars and simplicity contract):\n${vision.summary}`

// ---------- Phase 2: Design areas (parallel) ----------
const AREAS = [
  { key: '01-combat-controls', role: 'combat designer', scope: `Moment-to-moment combat and controls: movement, auto-aim/targeting, basic attack, skills (how many slots, cooldowns vs. mana), dodge, hit feedback ("juice"), damage numbers, death/revive. Controls for touch, mouse+keyboard and gamepad. Enemy behaviour archetypes (5-8) and boss design rules.` },
  { key: '02-heroes-progression', role: 'systems designer', scope: `Playable heroes/classes (3-4 original heroes at launch, each with a clear fantasy and a unique trait), skill unlocking, a SIMPLE talent or upgrade system, levels/XP curve, power growth, and respec. Show one full example build per hero.` },
  { key: '03-loot-items', role: 'loot & economy designer', scope: `Loot: item slots, rarities and colors, affixes (keep tiny), set/legendary items with build-changing effects, loot drop feel (beams, sounds), inventory and auto-sort, salvage/crafting (one simple system), currencies (max 2-3), trading or not, and economy sinks.` },
  { key: '04-world-content-endgame', role: 'world & content designer', scope: `World structure: hub town, zones/biomes (low-poly, colorful, each with a theme and enemy family), quests/story told lightly, dungeon/map runs, bosses, co-op parties (size, scaling, loot rules), and a simple endgame (e.g. tiered portal/map system) plus seasons/events cadence.` },
  { key: '05-onboarding-ux', role: 'UX & onboarding designer', scope: `The first 15 minutes, minute by minute: spawn, first kill, first loot, first skill, first boss, reaching the hub. Tutorial approach (show, don't tell; contextual prompts). HUD layout for mobile and PC, menus (inventory, skills, map) with wireframe-style text descriptions, tooltips, accessibility, and how complexity is unlocked gradually.` },
  { key: '06-art-audio-tech', role: 'art director & technical lead', scope: `Low-poly art bible (palette hex codes, shapes, materials, lighting/post-processing in Roblox, VFX style, character proportions, camera angle), audio direction, and Roblox tech plan: project architecture (Rojo, client/server/shared), server-authoritative combat/networking, enemy/projectile performance budgets, StreamingEnabled, DataStore save schema, anti-exploit, and mobile performance targets.` },
  { key: '07-social-monetization', role: 'live-ops & monetization designer', scope: `Retention (daily/weekly goals, battle-pass-like track if any), social features (parties, friends, leaderboards, trading?), fair Roblox monetization (cosmetics, game passes, developer products; strictly no pay-to-win), and a launch + first 3 months live-ops plan.` },
]

phase('Design')
const designs = await parallel(AREAS.map(a => () => agent(`
You are the ${a.role}. ${COMMON}

${VISION_CTX}

Your area: ${a.scope}

Write ${OUT}/${a.key}.md. Return the file path and a summary.`, { label: a.key, phase: 'Design', schema: SUMMARY })))

const done = designs.filter(Boolean)
if (done.length < AREAS.length) log(`${AREAS.length - done.length} design area(s) failed and are missing from the concept`)
const FILES = [vision.file, ...done.map(d => d.file)].join('\n- ')

// ---------- Phase 3: Critique (parallel, needs all designs) ----------
const CRITIQUE = {
  type: 'object',
  properties: {
    file: { type: 'string' },
    issues: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          doc: { type: 'string' },
          problem: { type: 'string' },
          fix: { type: 'string' },
          severity: { type: 'string', enum: ['must-fix', 'should-fix', 'nice'] },
        },
        required: ['doc', 'problem', 'fix', 'severity'],
      },
    },
  },
  required: ['file', 'issues'],
}

const CRITICS = [
  { key: '90-critique-simplicity', lens: `SIMPLICITY & ONBOARDING. Pretend you are a 12-year-old new Roblox player on a phone. Find every system that is too complex, overlapping, jargon-heavy or that would confuse a new player; contradictions between documents; anything that copies Torchlight: Infinite IP too closely. Propose concrete simplifications or cuts.` },
  { key: '91-critique-feasibility', lens: `ROBLOX FEASIBILITY & SCOPE. As a senior Roblox engineer, find what is technically risky (performance on mobile, networking of many enemies/projectiles, DataStore limits, exploit risks), what is over-scoped for a small team, and what violates Roblox policies. Propose concrete fixes and what to cut from the MVP.` },
]

phase('Critique')
const critiques = (await parallel(CRITICS.map(c => () => agent(`
You are a critical reviewer. Read every concept document:
- ${FILES}

${COMMON}

Your lens: ${c.lens}

Write your review to ${OUT}/${c.key}.md (do not edit the other documents). Return the issues list.`, { label: c.key, phase: 'Critique', schema: CRITIQUE })))).filter(Boolean)

// ---------- Phase 4: Synthesize ----------
phase('Synthesize')
const ISSUES = critiques.flatMap(c => c.issues)
const mustFix = ISSUES.filter(i => i.severity === 'must-fix').length
log(`${ISSUES.length} critique issues (${mustFix} must-fix) go to the lead designer`)

const final = await agent(`
You are the lead game designer. ${COMMON}

Read all concept documents:
- ${FILES}
and the critiques:
- ${critiques.map(c => c.file).join('\n- ')}

Critique issues (apply every must-fix, most should-fix; note what you rejected and why):
${JSON.stringify(ISSUES, null, 1)}

Then:
1. Update the area documents in ${OUT}/ so they reflect the decisions (keep them consistent with each other).
2. Write ${OUT}/GDD.md: the single source of truth — one readable Game Design Document that links to the area docs, with a "Game in one page" section at the top and a glossary of every player-facing term (keep it short).
3. Write ${OUT}/ROADMAP.md: MVP (smallest fun vertical slice: 1 hero, 1 zone, 1 boss, loot, onboarding), then Alpha, Beta, Launch milestones, each with a concrete feature checklist and the Roblox systems to build, in build order.
4. Write ${OUT}/DECISIONS.md: open questions the project owner must decide, each with your recommendation.
Return a summary of the final concept and the list of files.`, { label: 'lead-designer', schema: {
  type: 'object',
  properties: {
    title: { type: 'string' },
    summary: { type: 'string' },
    files: { type: 'array', items: { type: 'string' } },
    decisions_needed: { type: 'array', items: { type: 'string' } },
  },
  required: ['title', 'summary', 'files', 'decisions_needed'],
} })

return { vision: vision.summary, final, critiqueIssues: ISSUES.length, mustFix }
