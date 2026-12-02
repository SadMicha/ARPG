export const meta = {
  name: 'restyle-ui',
  description: 'Restyle the whole 2D UI to a style spec: shared UI kit first, screen groups in parallel, review, fix',
  whenToUse: 'Change the look of every screen at once. Args: {styleDoc, references:[image paths], groups:[{key, owns, task}]}. Defaults restyle to docs/tech/UI_STYLE.md.',
  phases: [
    { title: 'Kit', detail: 'tokens, Theme, Widgets, Menu/Window and the new components + a Studio gallery' },
    { title: 'Screens', detail: 'one restyler per screen group, disjoint files' },
    { title: 'Review', detail: 'style/readability review + engineering review' },
    { title: 'Fix', detail: 'apply findings and run the checks' },
  ],
}

const STYLE = (args && args.styleDoc) || 'docs/tech/UI_STYLE.md'
const REFS = (args && args.references) || []
const REF_TEXT = REFS.length
  ? `Reference screenshots (open them with the Read tool and study them; copy the visual language only, never icons, names or mechanics): ${REFS.join(', ')}`
  : 'No reference screenshots were given; the style doc is the only source.'

const RULES = `
Project: "Shardfall", a strict-Luau Roblox ARPG (Rojo). The UI is built in code under src/client (no image assets).
Target look: ${STYLE} (read it fully first; it is the contract for this restyle). ${REF_TEXT}
Engineering rules:
- --!strict everywhere; never weaken types or checks. Keep every controller's public API and behaviour: this is a
  visual restyle plus the HUD layout in the style doc, not a gameplay change. Strings stay in src/client/UI/Text.luau.
- Luau allows at most 200 locals per function scope (top-level counts): group constants/UI refs in tables when a file is big.
- Clean up with Trove, pool repeated rows, no per-frame allocations, respect Reduced Motion and color-blind presets,
  minimum text sizes, safe-area insets (CoreUISafeInsets), full-screen windows on phones.
- Checks (run before finishing; fix what fails): "bash scripts/check.sh --fix" runs StyLua, Selene, the 4 Rojo builds,
  the Lune compile step, the tests and luau-lsp when the tools exist. If a tool is missing here, say so; never edit the
  check script or CI to pass. Also: luaurun tests/run.luau must stay green.
- Touch only the files you own.
`.trim()

const DEFAULT_GROUPS = [
  { key: 'hud', owns: 'src/client/Controllers/HUDController.luau, src/client/UI/BetaHud.luau, src/client/Controllers/MinimapController.luau, src/client/Controllers/LootLabelController.luau, src/client/Controllers/TutorialController.luau',
    task: 'Rebuild the HUD layout from the style doc section 5 for hub and runs (CurrencyPill, left IconTile grid gated by the unlock ladder with red ! badges, bottom dock with the yellow ADVENTURE! centre button in the hub, top-right icon row with the Welcome Gift countdown/Ready!, StageTrack for rooms/floors, BossBar during bosses, chunky round action buttons with cooldown sweeps, Health/XP bars). Toasts, unlock pop-ins, tutorial prompts and ghost hints in the new look. Loot labels as small outlined rarity chips.' },
  { key: 'menus-gear', owns: 'src/client/Controllers/BagController.luau, ForgeController.luau, HeroPickerController.luau, SparkController.luau, InspectController.luau, src/client/UI/HeroCard.luau, ItemInfo.luau, HeroViewport.luau',
    task: 'Bag/Stash (Tabs, item slots as outlined rarity tiles, compare card as a RewardCard-style panel with ▲/▼), Forge (one big yellow Upgrade ArcadeButton with price row), Hero picker (hero cards: CardRed for unlocked, CardSlate + lock for locked), Spark cards (CardPurple, words only), Inspect.' },
  { key: 'menus-rewards', owns: 'src/client/Controllers/WelcomeGiftController.luau, DailyController.luau, ShopController.luau, LeaderboardController.luau',
    task: 'Welcome Gifts as the 7-card Daily Rewards grid (today framed yellow, Day 7 tall highlighted card, CLAIMED overlays, status "Next in 18h 26m"). Daily Goals as the Quests list (icon, title, ProgressBar, RewardChips, CLAIM button, "New goals in ..." status). Shop as product RewardCards with yellow price buttons (cosmetics/storage only). Leaderboard rows with rank medals.' },
  { key: 'menus-world', owns: 'src/client/Controllers/MapController.luau, PartyController.luau, SettingsController.luau, HubController.luau, QuickChatController.luau, src/client/UI/ConfirmDialog.luau, src/client/UI/UnlockHints.luau',
    task: 'Map (island Tabs, zone RewardCards with Power, check marks and ! markers, yellow ADVENTURE! button), Party (member cards, Ready as green ArcadeButton, countdown), Settings (Tabs, chunky toggles/sliders), hub station prompts and Lumi dialog as a small banner bubble, Quick Chat wheel, ConfirmDialog as a small Window with green/grey buttons, unlock hints.' },
]
const GROUPS = (args && args.groups) || DEFAULT_GROUPS

const SUMMARY = {
  type: 'object',
  properties: {
    files: { type: 'array', items: { type: 'string' } },
    summary: { type: 'string' },
    checks: { type: 'string', description: 'Which checks ran and their result' },
    gaps: { type: 'array', items: { type: 'string' } },
  },
  required: ['files', 'summary', 'checks', 'gaps'],
}

// ---------- Kit: the shared look, so every screen changes together ----------
phase('Kit')
const kit = await agent(`You are the UI systems engineer. ${RULES}

Read src/client/UI/* (Theme, Widgets, Menu, Text, Glyphs, Scale), Config/UI and Config/Palette, and skim how controllers use
them. Then build the shared kit for the new look. You own: src/client/UI/Theme.luau, Widgets.luau, Menu.luau, Glyphs.luau,
Scale.luau, any NEW files in src/client/UI/ for the components in the style doc section 4 (Window shell via Menu,
ArcadeButton, RewardCard, IconTile, Badge, Tabs, ProgressBar, RewardChip, CurrencyPill, StageTrack, BossBar),
src/shared/Config/UI.luau, src/shared/Config/Palette.luau, src/shared/Assets/AssetIds.luau (icon slots, 0 = emoji),
and a new src/client/Controllers/UIGalleryController.luau that, only in Studio when the local player has the attribute
"UIGallery" = true, shows every component and variant on one screen for visual checks (register it in
src/client/Main.client.luau; that one line is yours too).
Restyle the EXISTING Widgets/Menu functions in place so screens that are not rebuilt still get the new look. Keep their
signatures; add new ones beside them. Write docs/tech/UI_KIT.md: every component's constructor signature, options and a
3-line usage example, so the screen restylers can work only from it. Return files, summary, checks and gaps.`, { label: 'ui-kit', schema: SUMMARY })

// ---------- Screens: parallel, disjoint files ----------
phase('Screens')
const screens = await parallel(GROUPS.map(g => () => agent(`You are a UI engineer restyling one group of screens. ${RULES}

Read docs/tech/UI_KIT.md first (the new kit, already built), then the style doc, then your files. Rebuild your screens with
the kit components so they match the style doc and references. Do not edit src/client/UI kit files; if you need a missing
component variant, build it locally in your file and list it in gaps. You own ONLY: ${g.owns}

Your task: ${g.task}

Return files, summary, checks and gaps.`, { label: g.key, phase: 'Screens', schema: SUMMARY })))

const done = screens.filter(Boolean)
if (done.length < GROUPS.length) log(`${GROUPS.length - done.length} screen group(s) failed and keep the old look`)
const GAPS = done.flatMap(s => s.gaps).concat(kit ? kit.gaps : [])

// ---------- Review ----------
const FINDINGS = {
  type: 'object',
  properties: { findings: { type: 'array', items: { type: 'object', properties: {
    file: { type: 'string' }, line: { type: 'number' }, problem: { type: 'string' }, fix: { type: 'string' },
    severity: { type: 'string', enum: ['blocker', 'major', 'minor'] },
  }, required: ['file', 'problem', 'fix', 'severity'] } } },
  required: ['findings'],
}

phase('Review')
const reviews = (await parallel([
  () => agent(`${RULES}

You are the art director reviewing the restyled UI code under src/client (you cannot run Roblox, so read the code and
picture the result). Check every screen against the style doc and references: outlines and strokes everywhere, stripes,
banner + tilted icon + red X, card variants and footers, button variants with gloss and lip, badges, HUD layout for hub and
runs, consistent spacing and sizes across screens. Also readability on a 6-inch phone: minimum text sizes, 56 pt touch
targets, safe-area insets, nothing overlapping the joystick or action buttons, text that fits in German (about 30% longer).
And the rule that no mechanic was copied (no Robux timer skips, no "leaving resets progress"). Report concrete findings.`,
    { label: 'art-review', phase: 'Review', schema: FINDINGS }),
  () => agent(`Audit the changed Luau UI code under src/client for: leaks (connections, tweens, instances not cleaned by Trove),
per-frame allocations, the 200-locals limit per function, --!strict errors, broken public APIs between controllers and the
UI kit (calls to kit functions that do not exist or with wrong arguments, using docs/tech/UI_KIT.md as the contract), and
these reported gaps: ${JSON.stringify(GAPS)}. Report concrete findings with file, line and fix.`,
    { label: 'code-review', phase: 'Review', schema: FINDINGS, agentType: 'roblox-dev:roblox-reviewer' }),
])).filter(Boolean)

const ALL = reviews.flatMap(r => r.findings)
log(`${ALL.length} findings (${ALL.filter(f => f.severity !== 'minor').length} blocker/major)`)

// ---------- Fix ----------
phase('Fix')
const fixed = await agent(`${RULES}

You are the integrating UI engineer. Apply every blocker and major finding, and minor ones when cheap. Keep
docs/tech/UI_KIT.md in sync with any kit change. Then run the checks until green.
Findings:
${JSON.stringify(ALL, null, 1)}
Return files, summary, checks and anything left in gaps.`, { label: 'ui-integrator', schema: SUMMARY })

return {
  kit: kit && kit.summary,
  screens: done.map(s => ({ files: s.files.length, summary: s.summary })),
  findings: ALL.length,
  fix: fixed && fixed.summary, checks: fixed && fixed.checks, gaps: fixed ? fixed.gaps : ['fix agent failed'],
}
