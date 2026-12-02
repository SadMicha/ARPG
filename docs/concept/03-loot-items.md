# 03 – Loot & Items

> Owner: Loot & Economy Designer · Status: **v2 (aligned with `GDD.md`)** · Follows `00-vision.md` and `01-combat-controls.md` (pickup, damage numbers).
> Reference note: The loot *feel* (bright beams, frequent drops, build-changing Legendaries) is inspired by Torchlight: Infinite. Every item name, effect, icon and sound here is original.
> Unlock levels are owned by `05-onboarding-ux.md` §3 (master ladder).

---

## 0. Loot in one sentence

**Monsters drop colorful gear, a green arrow tells you if it's better, and anything you don't want turns into Gold.**

| System | One sentence |
|--------|--------------|
| Gear slots | You wear 6 things: Weapon, Helmet, Armor, Gloves, Boots and Charm. |
| Rarity | The brighter the color (white, blue, yellow, orange), the better the item. |
| Power | One number sums up an item, and a green ▲ means it's better than what you wear. |
| Legendary powers | Orange items have one special power that changes how one thing works. |
| Bag & Stash | Your Bag holds 30 items, and the Stash in the hub holds the rest. |
| Gold | Gold is the only currency, and you spend it at the Forge and on looks. |
| The Forge | Spend Gold to make an item stronger. |
| Trading | There is no trading, so nobody can scam you and all your loot is yours. |

---

## 1. Gear slots (6, fixed)

| Slot | Main stat (always present) | Look on the hero? | Unlocks (quietly, in the prologue) |
|------|---------------------------|-------------------|--------|
| **Weapon** | Damage | Yes (biggest visual change) | L1 |
| **Armor** | Health | Yes | L1 |
| **Helmet** | Health | Yes | L2 |
| **Boots** | Health | Yes (small) | L3 |
| **Gloves** | Damage | Yes (small) | L4 |
| **Charm** | Any stat | Floating gem orbits the hero | L5 |

- New slots are **new drops, not new systems**: they arrive with no prompt.
- **Weapons fit your hero.** Each hero has one weapon type. **Smart loot:** 85% of weapon drops are your current hero's type; the rest show a small hero icon and are kept for your other heroes or sold.
- Armor pieces fit every hero. **No two-handers, off-hands, rings or belts.**

---

## 2. Rarities and colors (4)

| Rarity | Color (label + beam) | Shape marker | Stat lines | Drop share* | Sound |
|--------|----------------------|------|------------|-------------|-------|
| **Common** | White | plain border | 1 (main stat) | 70% | Soft "tink" |
| **Magic** | Blue | 1 dot | 2 | 22% | Bright two-note chime |
| **Rare** | Yellow/gold | 2 dots | 3 | 7.5% | Rising three-note arpeggio |
| **Legendary** | Orange + **sky beam** | star | 3 + 1 power | 0.5% | Deep "BWOMM" + sparkle + 0.3 s slow-motion flash |

\*Share of gear drops in normal zones. Tuning values.

- An item never shows more than **4 lines**.
- Rarity color appears on the ground beam, the label, the icon border and the slot background, always paired with its shape marker (color-blind safe).
- Yellow/gold is reserved for **Rare loot and the Gold currency**. Crit numbers are white; Elites are purple with a crown (`01`).

---

## 3. Stats (5 total)

| # | Stat | Example | Cap | Notes |
|---|------|---------|-----|-------|
| 1 | **Damage** | +45 Damage | – | Main stat for Weapon and Gloves |
| 2 | **Health** | +120 Health | – | Main stat for Armor, Helmet, Boots |
| 3 | **Crit Chance** | +5% Crit Chance | 50% | Crits always deal ×2 |
| 4 | **Cooldown** | −10% Cooldown | −40% | Also speeds up Attack by half as much |
| 5 | **Move Speed** | +6% Move Speed | +30% | Extra line on Boots and Charm only |

Cut on purpose: Attack Speed (folded into Cooldown), Health on Kill (healing comes from orbs), skill-level boosts (skills have no levels), resistances, armor, block, leech. Defense is just **Health**.

### Item Level and stat values
- **Item Level = the zone's level** (1–25 at launch; Prism Climb drops at 25). Item Level is never shown; it is folded into Power.
- Stat value = `base(stat) × (1 + 0.12 × itemLevel) × roll`, with `roll` from 0.8 to 1.2. Rarity adds lines, not bigger numbers.

### Power (the one number, ⚡)
- **Item Power = weighted sum of its stats** (server table, e.g. 1 Damage = 1, 1 Health = 0.35, 1% Crit = 6). A Legendary power adds **+15%** of the item's stat Power.
- **Hero Power** = all equipped items + 10 × hero level (`02` §4.4).
- Comparison: **green ▲ +85**, **red ▼ −40**, grey "=" for equal.
- A Legendary with a red ▼ still shows a small orange **"Special power!"** tag, so players don't sell it by accident.

---

## 4. Legendary items (the build-changers)

**Rule:** Each Legendary has normal stats plus **one power that changes how one skill, the Dodge, kills or getting hit works**.

### 4.1 Hard rules
1. Affects exactly **one** thing.
2. Visible: the power changes VFX or numbers on screen.
3. Uses only existing statuses (Slow, Stun, enemy Knockback).
4. No "+X% damage" Legendaries.
5. Works solo and in co-op; never harms allies.
6. **Budgets:** no Legendary may push a cast above **5 projectiles** or past the **summon caps** (4 per player, 12 per server). **Cooldown resets have a 10 s internal cooldown.**
7. An automated test equips every Legendary on every hero skill and fails the build if a budget is exceeded (`06` §22).
8. Power text **≤ 12 words**.

### 4.2 Launch pool: 12 Legendaries (2 per slot: 1 universal + 1 hero-specific)

Hero-specific ones only drop while you play that hero (smart loot).

| Name | Slot | Who | Power (≤ 12 words) |
|------|------|-----|--------------------|
| **Gleamfork** | Weapon | Everyone | Every 5th hit jumps to 3 more enemies. |
| **Thundernap Hammer** | Weapon | Brann | Leap Slam pulls enemies in before you land. |
| **Frostlace Hood** | Helmet | Everyone | Your skills slow enemies. |
| **Skywatch Visor** | Helmet | Vela | Constellation marks 3 more enemies. |
| **Shellheart Plate** | Armor | Everyone | Getting hit gives you a shield for 3 s (once every 5 s). |
| **Tinker's Apron** | Armor | Mox | Gizmo rebuilds in 1 s instead of 5 s. |
| **Twinspark Gloves** | Gloves | Everyone | Projectile skills fire 2 extra projectiles (max 5 per cast). |
| **Stargazer Grips** | Gloves | Vela | Arrow Rain follows you. |
| **Comet Boots** | Boots | Everyone | Your Dodge leaves a glowing trail that hurts enemies. |
| **Quakestep Boots** | Boots | Brann | Spinning Storm pulls enemies toward you. |
| **Prismcatch Charm** | Charm | Everyone | Killing an Elite resets your cooldowns (once every 10 s). |
| **Pocket Workshop** | Charm | Mox | Turret Pop turrets last twice as long. |

- **Sets are cut.** One system for special items: Legendaries.
- **First Legendary is guaranteed** from the first kill of the Glimmerwood boss, Old Thornhorn (about level 12, minute ~45). The prologue gives a guaranteed Rare instead.
- More Legendaries arrive with seasons and new biomes (2–3 per season, `04` §9). The **Collection** page (all Legendaries found) is a Season 2 feature.

---

## 5. Drop rates and drop feel

### What drops (per player, instanced)
Every player rolls their own loot on the server. Allies can't see or take your drops.

| Source | Gear drops | Gold | Notes |
|--------|-----------|------|-------|
| Normal enemy | 8% chance of 1 item | 60% chance of a small pile | Orbs per `01` §6 |
| Elite (crown) | 1–2 items, at least Magic | Medium pile | |
| Room chest (end of each room) | 2 items, 1 at least Magic | Medium pile | Bursts like a piñata |
| Mini-boss | 3 items, at least 1 Magic | Medium-big pile | |
| Boss | 4 items, at least 1 Rare | Big pile | **Legendary chance 10%** |
| First clear of any zone | +1 guaranteed Rare | Bonus pile | |
| Prism Climb Crack Keeper | 4 items + 1 per 2 floors, at least 1 Rare | Big pile | Legendary chance 10% + 1% per floor |

**Target pace:** 25–35 gear drops per 8–12 minute zone run, about 2 of them Rare; about 1 Legendary every ~5 boss kills at the cap.

### Bad-luck protection (shown to the player)
- Each boss kill without a Legendary adds a segment to a small **orange meter** under the minimap. After **8 empty boss kills**, the next boss guarantees one. The meter resets when any Legendary drops. Never sold.

### Drop feel ("juice")
1. **Pop:** items burst out in a small arc and bounce once (0.4 s), never further than 6 studs.
2. **Beam:** Magic and better get a vertical beam in their rarity color. Legendary beams are 4× taller, pulse, and show a minimap star.
3. **Sound:** one sound per rarity, rising in pitch. Max 3 loot sounds per 0.5 s.
4. **Label:** big rounded rarity-colored text + icon + ▲/▼. Max 30 labels; the lowest-value labels hide first.
5. **Pickup:** tap the label or walk over it. The item flies into the Bag icon ("+1"); an upgrade adds a **green ▲ badge** to the Bag icon.
6. **Legendary moment:** 0.3 s slow motion (local only), orange screen-edge glow, a name banner, and party members see "[Name] found a Legendary!".

### Auto-sell
- **Auto-sell: On (default) / Off.** When On, **Commons that are not upgrades** turn into Gold on pickup ("+12 Gold" floaty). Magic and better are never auto-sold.
- Before the Forge unlocks (L9), auto-sell is the only way items become Gold: "Weak items turn into Gold by themselves."

---

## 6. Bag and Stash

| Container | Size | Where |
|-----------|------|-------|
| **Bag** | 30 slots (5×6 grid, big touch targets), **shared by all your heroes** | Everywhere |
| **Stash** | 60 slots (2 tabs of 30) | Hub only (a chest, no prompt) |
| **Extra Stash tab** | +30 slots each, max +4 | Robux convenience (`07`); **1 extra tab free at L20** |

- **Always sorted** by slot, then rarity, then Power. No sort button, no toggle.
- **Lock:** long-press (touch) / right-click (PC) / Y (gamepad). Locked items are never sold.
- **Sell junk** button (from L9): sells everything in the Bag that is **not an upgrade, not Rare+ and not locked**, with one confirm showing the Gold total.
- **Bag full:** non-upgrade Commons and Magics are sold on pickup; **Rare and Legendary go straight to the Stash** with a toast "Bag full! Sent to Stash." If the Stash is full too, the item is sold for Gold with the toast "Stash full! Sold for Gold." Nothing waits in a hidden pouch.
- **Equip:** tap an item → compare card (new left, worn right, ▲/▼ on top) → big **Equip** button. Equipping works anywhere, takes 0 s.
- **Ground loot** disappears after 90 s; Rare+ items left in a room are sent to the Stash when the room is left.

---

## 7. The Forge (one button)

> **Extended by v3** (`10` §3): the Forge gets **Craft** (Orbs) and **Market** tabs next to Upgrade.

**One sentence:** Spend Gold to make an item stronger.

The Forge is one station in Lumen Square. It unlocks at **L9** with: **"Forge unlocked! Make gear stronger."**

| Action | Where | What it does | Price |
|---|---|---|---|
| **Upgrade** | Forge | Raises the item's level by 1 (all its stat values grow, its lines and Legendary power stay). The item can go up to **your hero's level**. | `20 × current item level` Gold, always shown on the button |
| **Sell** | Bag (anywhere) or Forge | Turns an item into Gold. | Common 1 / Magic 3 / Rare 10 / Legendary 40 × item level (Legendary asks to confirm) |

- **Simple Mode on first open:** the Forge opens with your weakest equipped item selected and the Upgrade button glowing. The first Upgrade is free.
- Upgrade is also how you **keep a favorite Legendary useful** as you level.
- What the Forge will **never** do: reroll stats, add lines, raise rarity, gamble, or take Robux.
- **Post-launch option:** a Reforge ("reroll one line") at level 30+ with its own Simple Mode, only if players ask for more control (`DECISIONS.md`).

---

## 8. Currency: Gold only

| Currency | How you get it | What you spend it on |
|----------|---------------|----------------------|
| **Gold** (the only gameplay currency) | Enemy drops, chests, auto-sell, selling, Daily Goals, Welcome Gifts | Forge Upgrade, Gold cosmetics in the Shop |
| *Robux* (not an in-game currency) | Real money | Cosmetics, Stash tabs, supporter perks (`07`) |

- No crafting materials, dust or tokens. Gold is never sold for Robux.
- Gold shows as one number at the top of the Bag, shortened like damage numbers (12.4K).

---

## 9. Trading: none at launch

**No player-to-player trading.** All gear is bound to your account (the Bag and Stash are shared by your own heroes).

Why: scam safety for ages 9–16, no real-money trading, generous drop rates stay possible, nothing to moderate. Per-player loot means a friend's Legendary is a brag, not a loss.

Optional later (Season 2+, director sign-off): "Gift to party" for Common/Magic only.

---

## 10. Economy sinks and faucets

| Faucet (Gold in) | Approx. share |
|------------------|---------------|
| Enemy drops + chests | 55% |
| Auto-sell + selling | 35% |
| Daily Goals, first clears, Welcome Gifts | 10% |

| Sink (Gold out) | Role |
|-----------------|------|
| **Forge Upgrade** | Main sink; every new level makes every item upgradeable again |
| **Gold cosmetics** (dyes, weapon glows, emotes) | Long-term sink |

- Respec is free (`02` §5), so it is not a sink.
- By L10 a player has spent Gold at least once (the free first Upgrade, then a paid one).
- No death penalty in Gold, no repair costs, no durability.

---

## 11. Loot-related unlocks (copy of the master ladder, `05` §3)

| Level | Loot thing | Prompt (≤ 8 words) |
|-------|---------------|--------------------|
| 1 | Weapon + Armor drops, green ▲, equip | "Green arrow means better! Tap to equip." |
| 2–5 | Helmet, Boots, Gloves, Charm slots | – (just drops) |
| 5 | Auto-sell notice | "Weak items turn into Gold by themselves." |
| 6 | Stash chest in the hub | – (no prompt; glows the first time the Bag is 80% full) |
| 9 | **Forge** (Upgrade) + "Sell junk" button | "Forge unlocked! Make gear stronger." |
| ~L12 | First Legendary (Old Thornhorn) | "Legendary! It has a special power." |
| 20 | Free 3rd Stash tab | – |

---

## 12. Roblox and tech notes (full spec in `06` §17–§19)

- **Server-authoritative:** rolls, item creation, selling, Upgrade and Gold changes happen only on the server. The client sends intents ("pick up #id", "upgrade #id"); the server checks ownership, distance (pickup ≤ 12 studs plus the room-bounds check), cost and rate limits.
- **Item IDs:** a per-profile **u32 counter** (`nextItemId`), not GUIDs. Session locking prevents cross-server dupes; duplicate pickups are rejected by ID.
- **Compact save:** `{id, base, r, il, s=[{stat,value}×≤3], lp?, lk?}` with short keys, < 60 bytes per item. Worst case 30 Bag + 180 Stash = 210 items ≈ 13 KB.
- **Saving:** ProfileStore owns saving. A Legendary drop only marks the profile "save soon"; it never forces a write (`06` §19).
- **Ground loot is client-visual:** beams and labels are drawn locally from pools; the server tracks item records.
- **Prologue drops** (guaranteed Magic weapon, Rare from the Elite and the boss) set "granted" flags in the tutorial profile, so leaving and rejoining never re-rolls them.
- **Monetization:** nothing random is sold. Stash tabs and cosmetics are fixed-price.

---

## 13. Simplicity check

| Contract rule | This doc |
|---------------|----------|
| 4 rarities, 6 slots, 5 stats | ✔ |
| ≤ 4 lines per item | ✔ max 3 stats + 1 power |
| One gameplay currency | ✔ Gold only, no materials |
| Better is obvious | ✔ Power + green ▲/red ▼ + "Special power!" tag |
| No paid randomness | ✔ Forge is Gold-only and not random |
| One sentence per system | ✔ §0 |

---

## Open questions

- Is a **10% Legendary chance per boss** plus the 8-kill meter too generous for a 2-biome launch? Tune from Beta data.
- Should **Reforge** ever come back after launch, or is the single Upgrade button enough forever? (`DECISIONS.md`)
- Should **Legendaries stay account-bound forever**, even if "Gift to party" arrives later? Recommended: yes.
