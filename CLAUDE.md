# ARPG (Roblox)

Colorful, low-poly action RPG for Roblox. Its look and feel are inspired by Torchlight: Infinite, but every name, hero, world, enemy, item and UI is original.

## Project rules
- Keep it simple. Each system must be explainable in one sentence. Prefer one good system over several overlapping ones.
- Onboarding comes first: a new player, often young and on mobile, understands the game within 5 minutes without walls of text.
- Platforms: mobile, PC and console. Touch controls are a first-class citizen.
- Roblox realities: server-authoritative combat, mobile performance budgets, safe DataStores, fair monetization (no pay-to-win).
- The concept docs live in `docs/concept/`. `docs/concept/GDD.md` is the single source of truth. Read it before designing or building features.

## Tooling
- Recurring tasks should be reusable scripts/workflows, not regenerated each time.
- `.claude/workflows/game-concept.js` re-runs the full subagent concept pipeline (vision → area designs → critique → GDD and roadmap). Pass `args: {brief, outDir}` to change the brief or the output folder.
