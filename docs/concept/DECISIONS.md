# Decisions for the Project Owner

> Status: v1 · Each item: the question, the options, **our recommendation**, and what it blocks. Answer by writing "Decided: …" under an item; then the GDD and the area docs get updated.
> Already decided by the design team (from the critiques) are listed at the end for reference; they can still be overruled.

> **Decided (2026-11-30): the owner accepted every recommendation below** (A1 custom heroes, A2 team of 1–2 engineers + 1 artist + 1 designer, A3 "Shardfall" pending the name/trademark check, A4 reference devices, B1–B4, C1–C5). The MVP is in production.
> Tech note for the MVP: the save layer is a small in-repo session-locked DataStore wrapper with the same rules as ProfileStore (`06` §19.1). No package manager was reachable from the build environment, so ProfileStore can still replace it later behind the same `DataService` API.

> **Decided (2026-12-02):** (1) **No countdown timers** in the UI ("Next in …", "New goals in …", the gift-tile countdown): the GDD rule "no timers, no push" wins over the Chunky Arcade references. Short gameplay timers (party Ready countdown, Prism Climb floor time) stay. (2) **English base text, auto-translation on:** all text is written in English, and Roblox auto-translation translates it for other languages.

---

## A. Blocking (decide before MVP production)

### A1. Custom low-poly hero or the player's Roblox avatar?
- **Options:** (1) custom hero meshes (Brann, Mox, Vela), (2) the player's avatar dressed as a class, (3) custom heroes with the player's avatar head.
- **Recommendation: (1) custom heroes.** The whole look (3-heads-tall toys, silhouettes, outlines, accents) depends on it, and hero skins become the main cosmetic. Show the Roblox display name and let avatar emotes play in the hub only where they fit.
- **Blocks:** hero rigs, animation list, cosmetics pipeline (`06` §3.2).

### A2. Team size and roles
- **Question:** how many engineers, artists and designers are actually available, and for how long?
- **Recommendation:** at least **1–2 engineers + 1 artist + 1 designer** for the plan in `ROADMAP.md` (~36 weeks to launch). With fewer people, cut Vela to post-launch first, then Coralcrest Shores (launch cap 16).
- **Blocks:** the launch scope in `GDD.md` §3 and every date in the roadmap.

### A3. Title
- **Options:** Shardfall · Prism Raiders · Gleamheart.
- **Recommendation:** keep **Shardfall** if a Roblox search and a basic trademark check are clean; otherwise **Prism Raiders** (fits "Prism Climb").
- **Blocks:** experience page, logo, loading screen.

### A4. Reference phones for the performance gate
- **Recommendation:** one ~4 GB Android from 2022 (mid-range) and one iPhone 11-class device, owned by QA; plus one Xbox One S for console.
- **Blocks:** the go/no-go spike exit check (`ROADMAP.md` §0).

---

## B. Scope (decide before Alpha)

### B1. Launch size: 2 biomes / cap 25 / Floors 1–10
- **Options:** (1) 2 biomes, cap 25 (current plan), (2) 3 biomes, cap 35, (3) 1 biome + Prism Climb, cap 16.
- **Recommendation: (1).** About 4 hours to the cap plus an endgame, which is enough for a Roblox launch, and a content drop follows within one season.

### B2. First content drop: a new biome or Nyra?
- **Recommendation: Sunspire Dunes first** (raises the cap to 35, gives everyone new zones), Nyra in the next drop (a support hero is more valuable once parties are common).

### B3. Music budget
- **Options:** 5 commissioned tracks (prologue, hub, 2 biomes, boss) or 3 (hub, combat, boss).
- **Recommendation: 5 tracks**; music is a big part of the "toy box" mood, and 2 stems per track keep it cheap.

### B4. Auto-Attack accessibility option
- **Recommendation:** build it (it is small), keep it **off by default**, and decide after the MVP playtest whether it stays visible in Settings. Leaderboards are protected by the AFK rule.

---

## C. Product and policy (decide before Beta)

### C1. Beta data wipe
- **Options:** wipe at launch, or keep Beta progress.
- **Recommendation: wipe**, because launch balance will change a lot; every Beta player keeps a free **Founder** nameplate.

### C2. Season Pass price
- **Options:** 399, 299, or 399 + a cheaper "Lite" pass.
- **Recommendation: 299** for 20 steps and 1 premium skin. One product only (a "Lite" pass adds confusion).

### C3. Invite reward
- **Recommendation: none at launch.** Revisit only after checking the then-current Roblox guidelines on incentivised invites.

### C4. Trading
- **Recommendation: no trading, ever for Legendaries and Robux items.** A possible later "Gift to party" for Common/Magic items only (Season 2+), if players ask for it.

### C5. Friend joins during the prologue
- **Options:** (1) the new player always finishes the ~7 min prologue first, then lands on the friend's hub server; (2) a "Skip to friend" button after the dodge lesson.
- **Recommendation: (1)** at launch. Add (2) only if the analytics show friends dropping off.

---

## D. Later (decide during or after launch)

| # | Question | Recommendation |
|---|---|---|
| D1 | Should **Reforge** (reroll one line) ever return? | Only at a raised level cap (30+) with its own Simple Mode, and only if players ask for more control. |
| D2 | Should Prism Climb add **lives** at high floors? | No; keep zone rules. Use Twists and numbers for difficulty. |
| D3 | **Crews/guilds** after Season 3? | Maybe a shared nameplate tag only; no guild UI. |
| D4 | Respec inside zones (at the entrance)? | Decide from playtest feedback; default hub-only. |
| D5 | Level-cap pace (~3.7 h to 25) | Keep; tune ±20% from Beta data. |

---

## E. Already decided by the design team (for reference)

These came from the two critiques and are now in the docs. Overrule any of them by writing it here.

| Topic | Decision | Where |
|---|---|---|
| Prologue | Sunfall Cove, ~7 min, own 1-player start place | `05` §2, `06` §14 |
| Button names / inputs | Attack, Skill, Skill, Super, Dodge; LMB, Q/E/R, Space, B/M/H; RT; WASD only | `01` §2, §10 |
| Unlock ladder | One master ladder in `05` §3 | `05` §3 |
| Stats | 5 (Damage, Health, Crit Chance, Cooldown, Move Speed) | `03` §3 |
| Forge | One fixed-price Upgrade button | `03` §7 |
| Storage | Bag (account-wide, 30) + Stash | `03` §6 |
| Hub | 6 stations, one named guide (Lumi) | `04` §2 |
| Endgame name | Prism Climb, Floors, Crack Keeper, Twists | `04` §8 |
| Per-hero mechanic name | Special | `02` §1 |
| Colors | Crit = white "!", Elite = purple + crown, gold = Rare + Gold | `06` §2.1 |
| Live-ops | Seasons every 10–12 weeks, 20 steps, 1 premium skin | `04` §9, `07` §2.4 |
| Second hero start | Level 6 in the hub, no prologue replay | `02` §1.2 |

## F. Added by the design team for Beta (2026-11-30)

Overrule any of these by writing it here; rules in `GDD.md` §3.1.

| Addition | Why |
|---|---|
| **Loot Sweep** on room clear | On a phone, hunting small labels between fights is the slowest, least fun part of the loop; walking-pickup still works mid-fight. |
| **Equip Best** button | Kids compare 6 slots slowly; the ▲ already tells them what is better, so one tap does what they would do anyway. Hidden until the first guided equip. |
| **Lumi's Lantern** after 2 boss wipes | The MVP exit check wants ≥ 80% to beat bosses without help; a soft, visible assist beats players quitting. Off in Prism Climb so the leaderboard stays fair. |
| **Tomorrow's gift** preview | Cheap D1 lever that needs no timers or notifications. |
| Server module named **`LiveConfigService`**, not `ConfigService` | Roblox ships an engine service called `ConfigService` (experience configs); the name clash would confuse every reader. It reads Roblox's experience configs when available and falls back to the `LiveConfig` DataStore key (`ROADMAP.md` Beta). |

## Open questions

- Who signs off a decision (Creative Director, producer, or the owner alone)?
- Should decided items move into an ADR-style log once code exists?
