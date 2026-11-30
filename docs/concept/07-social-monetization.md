# 07 – Retention, Social & Monetization (plus Live-Ops)

> Owner: Live-Ops & Monetization Designer · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md` (pillars + simplicity contract).
> Scope: retention, social extras, the shop and the first months of live-ops. Party rules, Daily Goals, Prism Climb, leaderboards and the season calendar are **owned by `04`**; unlock levels by **`05` §3**. This doc does not redefine them.
> Reference note: Live-ops structure is *inspired by* modern free-to-play ARPGs (seasons, a season pass, cosmetics). Every name, reward, item and UI here is original.

---

## 0. Everything in one sentence per system

| System | One sentence (for a 10-year-old) | Launch? |
|---|---|---|
| **Daily Goals** | Finish 3 small goals a day for bonus loot. | ✔ (L10, `04` §6) |
| **Welcome Gifts** | Come back each day of your first week for a free gift. | ✔ (L11) |
| **Season Pass** | Playing fills a bar, and every step gives you a cool look. | Season 1, after launch (L12) |
| **Party & friends** | Invite a friend or join a party, and everyone gets their own loot. | ✔ (L7, `04` §7) |
| **Quick Chat** | Tap a bubble to tell your party "Help!" or "Nice!". | ✔ |
| **Show-off Stage** | Stand on the stage in the hub so everyone can see your hero. | ✔ |
| **Leaderboard** | See how high you and your friends climbed. | ✔ (`04` §8.5) |
| **Shop** | Buy looks and storage with Gold or Robux; it never makes you stronger. | ✔ (L15) |

That is **2 retention hooks at launch** (Daily Goals, Welcome Gifts), the **Season Pass** with Season 1, **3 small social extras** and **1 shop**. No second currency, no trading, no loot boxes, no loadouts, no Collection page at launch.

---

## 1. Design rules (stricter than "Roblox allows")

1. **Never pay-to-win.** Robux never buys Power, Gold, XP, items, drop chances, Floors, revives, Spark picks or anything else in the "never sell" list (§4.4).
2. **Never paid randomness.** Every Robux purchase shows exactly what you get before you pay.
3. **Never punish absence.** Missing a day costs nothing already earned. No streak resets, no "you lost X!".
4. **Never interrupt fun to sell.** No purchase prompt in zones, Prism Climb or bosses. **The Shop unlocks at L15** and never prompts on its own.
5. **Never pressure kids.** No fake discounts, no "only 2 left!", no countdown pop-ups, no "your friend bought this". Season end dates are shown calmly on the Season bar only.
6. **Co-op is always free and always better.** Nothing social costs Robux.
7. **One currency stays one currency.** Rewards are Gold, items and cosmetics. No tokens, stars, tickets or event coins.

---

## 2. Retention

### 2.1 What keeps players coming back

| Time frame | Main hook | Supporting hook |
|---|---|---|
| Session 1 (0–40 min) | The loot loop itself; L10 by the end of the session | Prologue boss, first Rare, first Forge Upgrade |
| Days 1–7 | **Welcome Gifts** | Daily Goals, friends |
| Weeks 1–4 | **Daily Goals** + reaching the story end (~4 h) | First Legendary, Coralcrest Shores |
| Months | **Prism Climb + leaderboard**, **Season Pass** (from Season 1) | New Legendaries, content drops |

The healthiest retention is the core loop. Everything below is light glue, not a chore list.

### 2.2 Daily Goals (owned by `04` §6)
3 goals per day at the Board, Gold + a Magic item each, a bonus chest with a Rare for all 3, unfinished goals wait up to 3 days. This doc adds only:
- Each Daily Goal also fills the **Season bar** (once seasons exist, §2.4).
- **Never sold:** no rerolls, no "complete now".

### 2.3 Welcome Gifts (first 7 play days)

**One sentence:** Come back each day of your first week for a free gift.

- Unlocks at **L11** as a **gift box** on the hub HUD (one tap opens it). No calendar screen.
- **7 gifts, counted by days played, not calendar days.** Skipping a day just pauses it.
- Fixed and previewed (the next gift shows as a silhouette):

| Play day | Gift |
|---|---|
| 1 | 500 Gold |
| 2 | Cosmetic: **"Fresh Hero"** nameplate |
| 3 | Guaranteed Rare item for your weakest slot |
| 4 | 1,500 Gold |
| 5 | Cosmetic: **Sunbeam** weapon glow |
| 6 | Guaranteed Rare item for your weakest slot |
| 7 | Cosmetic: **Lumen Kite** back-item + title "Lightbringer" |

### 2.4 Season Pass (from Season 1, after launch)

**One sentence:** Playing fills a bar, and every step gives you a cool look.

- Arrives with **Season 1** (target 4–6 weeks after launch, once the game is stable). Shown on the ladder at **L12** as a thin **Season bar** on the hub HUD. Prompt (once): **"Play to fill your Season bar!"**
- **20 steps per season** (season length 10–12 weeks, `04` §9).
- The bar shows **only the step number and how full the next step is.** Internally each step needs 25 points: zone clear 2, Prism Climb floor 3, Daily Goal 3, +1 when in a party of 2+. Players never see "points" or "units".
- **Pace target:** ~25 min/day, 5 days a week finishes the track in ~6–8 weeks. Weekend-only players reach ~60%.
- **Two lanes on one bar:**

| Lane | Who | Rewards (all cosmetic or Gold) |
|---|---|---|
| **Free lane** | Everyone | 10 rewards: Gold caches, 2 dyes, 1 emote, 1 nameplate, a season title at step 20 |
| **Season Pass lane** (Robux, optional) | Buyers | 20 rewards: **1 premium hero skin**, weapon glows, 2 emotes, a hub follower, a season badge frame |

- **No power in either lane. No Robux step-skips.**
- Buying the pass late still unlocks every step already reached.
- Steps after 20 give a Gold Cache each.

### 2.5 Deliberately NOT in retention
Weekly quest boards, login streaks, streak repair, energy/stamina, timed chests, offline/AFK rewards, a Collection page (Season 2), Hall of Light, Rift-style races.

---

## 3. Social features

### 3.1 Parties and friends (owned by `04` §7)
Launch: Roblox friend invites + a **same-server Party Board**; the whole party returns to one hub server. No Quick Play and no joining a run in progress at launch. This doc adds:
- A Roblox friend in Lumen Square shows as a **"Join [Name]"** row on the Party panel.
- **No invite rewards at launch.** Incentivised invites are an area Roblox has tightened; we remove the policy risk entirely (`DECISIONS.md`).
- Party XP bonus as in `02` §4.2. No Robux version.

### 3.2 Quick Chat

**One sentence:** Tap a bubble to tell your party "Help!" or "Nice!".

- A speech-bubble button opens a wheel of **6 pre-written lines with icons:** "Help!", "Go!", "Wait!", "Nice!", "Thanks!", "Boss time!". Plus **map pings**: tap a spot to drop a cyan marker.
- No typing needed, safe because it is pre-written. Normal Roblox chat (`TextChatService`) stays available; we never build our own chat.
- Rate-limited server-side (1 per 2 s per player).

### 3.3 Show-off Stage + Inspect

**One sentence:** Stand on the stage in the hub so everyone can see your hero.

- A raised, lit platform under the Prism in the middle of Lumen Square. Standing on it shows your **name, hero, ⚡ Power and best Legendary** as a big floating card, plus a spotlight and your emote.
- **Inspect:** tap any player in the hub to view their gear and looks (read-only).
- No new UI system: it reuses the item card and the hero viewport.

### 3.4 Leaderboard (owned by `04` §8.5)
One board keyed by player (best Floor, any party size), top 100, plus a Friends tab for online/party friends only. Never influenced by purchases.

### 3.5 Trading: none
No player-to-player trading (`03` §9). Robux cosmetics are account-bound; no gifting of paid items.

### 3.6 Safety and Roblox rules
- `PolicyService:GetPolicyInfoForPlayerAsync` per player for region/age rules (mainly social and chat features).
- No external links, no Discord prompts, no "follow us" rewards.
- Display names only, filtered as required.
- **Experience maturity questionnaire** filed before Beta. Expected label: **"Mild"** (constant cartoon combat), which still fits ages 9+.

---

## 4. Monetization (fair, cosmetic-first)

### 4.1 The rule in one line
**Robux buys looks, storage and a thank-you. It never buys strength or chance.**

### 4.2 Revenue sources

| # | Source | Why it fits |
|---|---|---|
| 1 | **Roblox Premium Payouts** | Paid for engagement, not selling. |
| 2 | **Cosmetic shop** (hero skins, glows, emotes) | Shown off on the Show-off Stage and in co-op. |
| 3 | **Season Pass** (from Season 1) | Clear, fixed value, cosmetic only. |
| 4 | **Storage** (Stash tabs) | Convenience; a free tab exists. |
| 5 | **Private Servers** (Roblox built-in) | Friends-only hub. |

### 4.3 Catalog at launch (≤ 399 Robux per item)

**Game Pass** (one-time, permanent):

| Pass | Price | What you get |
|---|---|---|
| **Supporter of the Light** | 199 | Golden nameplate frame, "Supporter" title, a hub **Lumen Sprite** follower, a gold spotlight on the Show-off Stage. Pure thank-you. |

**Developer Products** (via `MarketplaceService.ProcessReceipt`):

| Product | Price | Limit | Notes |
|---|---|---|---|
| **Extra Stash Tab** (+30 slots) | 99 each | Max 4 | 1 extra tab is free at L20 |
| **Hero Skin** | 249–399 | Once each | 3 at launch (one per hero), incl. a VFX trim inside the cyan/white rule |
| **Weapon Glow / Dye** | 49–99 | Once each | 2–3 at launch; some glows are Gold-only |
| **Emote** | 49–79 | Once each | 2–3 at launch; usable in the hub and between rooms |

- **Launch shop = 6–9 fixed cosmetics** in one "Always" section. A weekly rotation and a Starter Look Bundle come later.
- Every cosmetic is previewable on your own hero before buying.
- **Roblox Premium perk:** a free Premium nameplate frame. No gameplay perks.

**Added with Season 1:** **Season Pass** (299–399, price open in `DECISIONS.md` C2; Developer Product per season).
- **Check ownership before prompting** (the server refuses to show the prompt if `season.hasPass` is true).
- `ProcessReceipt` is idempotent: if a duplicate receipt arrives, **grant (return `PurchaseGranted`) without charging twice in game state**, never reject.

### 4.4 Never sold (pinned for every future designer)
Gold · XP boosts · drop-rate boosts · items or gear · Legendary meter progress · Forge Upgrades · Power · Spark picks · revives · Floor skips · Daily Goal rerolls or completions · Season Pass steps · heroes · random boxes of any kind · party or matchmaking priority.

### 4.5 Where the shop appears
- **Hub:** the **Shop** station (an unnamed tailor at a market stall), dim with a padlock until **L15**, then it glows once.
- **Menu wheel:** its own **Shop** tile from L15 (tiles: Bag, Hero, Map, Party, Shop, Settings).
- Gold and Robux cosmetics share one screen with clear price icons (coin = Gold, Robux icon = Robux). Earnable looks are listed first.
- Purchases use the standard Roblox prompt. No extra "Are you sure?" pressure screens and no auto-prompts.

### 4.6 Roblox technical compliance (hand-off to `06`)
- `ProcessReceipt`: save the PurchaseId, **force-save**, then return `PurchaseGranted`; return `NotProcessedYet` on any DataStore failure.
- Game pass ownership: `UserOwnsGamePassAsync` on join (cached) + grant live on `PromptGamePassPurchaseFinished`.
- Cosmetic ownership lives in the server profile; the client only asks "equip X".
- Season and Daily Goal progress are server-calculated.
- No paid random items, so no loot-box odds rules apply.

---

## 5. Launch and live-ops plan

Weeks are relative to launch day (**W1**). Detailed milestones in `ROADMAP.md`.

### 5.1 Before launch

| When | What | Goal |
|---|---|---|
| MVP done | **Closed playtest** with 9–16 testers (via guardians) | Does a new player get it in 5 minutes? |
| Beta | **Open beta** (labelled "Beta"), Supporter pass only | Stability, DataStore load, D1/D7 baseline |
| Beta end | Data-wipe decision + free **"Founder"** nameplate for every beta player | Reward early players without power |
| L−1 week | Load test, purchase tests on mobile/console, thumbnail + icon tests | Discovery |

### 5.2 Launch → Season 1 (W1–W6)

| Week | Beat | Notes |
|---|---|---|
| W1 | **Launch.** Free "Launch Lantern" emote for everyone who plays in W1. | No sales; stability first; daily hotfix window. |
| W2 | First balance patch (boss Health, drop rates). **Gold Rush Weekend** toggle. | Patch notes = 3 icons + 3 lines on the hub banner. |
| W3–W4 | Quality-of-life patch. **Double Goals** weekend toggle. | Art-free events only. |
| W5–W7 | **Season 1 "Lantern Tide"** starts once crash-free sessions and save errors meet the launch bar: Season Pass, 1 Twist, 2–3 Legendaries, Floors 11–15. | Season length 10–12 weeks. |

### 5.3 During Season 1
- One **content drop** mid-season: **Sunspire Dunes** (cap → 35) **or** **Nyra**, never both (`DECISIONS.md`).
- Gold Rush / Double Goals toggles at most every other weekend.
- Themed mini-events and holiday reskins only once the team has at least 4 people.

### 5.4 Weekly rhythm
- **Monday:** read dashboards, pick 1–2 fixes.
- **Wednesday:** patch day (soft shutdown that teleports players to the hub, never mid-boss if avoidable).
- **Friday:** event toggles go live via **`LiveConfig`** (a DataStore key; servers refresh every 60 s or on a `MessagingService` ping), so events need no code release.
- Every live feature has a **kill switch** in `LiveConfig` (shop, Season Pass, events, Daily Goals, Prism Climb leaderboard).

### 5.5 KPIs (first 3 months)

| Metric | Target | Tracked with |
|---|---|---|
| Prologue completion (reach hub, L6) | ≥ 80% of new players | `AnalyticsService` funnel |
| D1 retention | ≥ 30% | Creator Dashboard |
| D7 retention | ≥ 10% | Creator Dashboard |
| D30 retention | ≥ 4% | Creator Dashboard |
| Avg. session length | 20–40 min | Creator Dashboard |
| Sessions in a party (2+) | ≥ 25% at launch (same-server parties only) | Custom event |
| All 3 Daily Goals done (L10+ daily players) | ≥ 50% | Custom event |
| Payer conversion | 1–3% | Creator Dashboard |
| "Pay to win" complaints | ~0 | Feedback review |

If D1 is below 25%, fix onboarding (`05`) **before** adding any retention or shop feature.

---

## 6. Simplicity contract check

| Contract rule | How this doc respects it |
|---|---|
| One sentence per system | §0; seasons and events are a calendar |
| One gameplay currency | Gold, items and cosmetics only |
| No mandatory reading | Gift box, bar, bubbles and stage are icon-first |
| No pay-to-win, no paid randomness | §4.4; everything fixed and previewable |
| Server decides | Receipts, ownership, goal and season progress are server-side |
| Mobile first | Quick Chat needs no typing; shop and bar are one screen each |
| Gradual unlocks | Party L7, Daily Goals L10, Welcome Gifts L11, Season bar L12, Shop L15 (`05` §3) |

**Deliberately cut:** trading, loot boxes, energy, login streaks, weekly quests, XP boosts, step-skips, paid revives, event currencies, guilds/clans (revisit after Season 3), PvP, rewarded ads, invite rewards, loadout and overflow passes.

---

## Open questions

- **Season Pass price:** 399 Robux for 20 steps and 1 skin, or 299 to suit small balances? (`DECISIONS.md`)
- **Beta data wipe:** wipe at launch (cleaner balance) or keep progress? Founder nameplate either way. (`DECISIONS.md`)
- **Guilds/"Crews":** is a shared nameplate tag worth adding after Season 3?
