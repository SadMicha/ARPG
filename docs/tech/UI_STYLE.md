# UI Style: "Chunky Arcade"

> Status: v3 (2026-12-02). **The reference screenshots are the style guide.** Match them exactly in look (shapes, borders, fills, stripes, type), leaving out only their mechanics. When this doc and the references disagree, the references win. · Replaces the "toy box" look of `06` §8 for all 2D UI. The 3D world look is unchanged.
> Source: the owner's reference screenshots of a popular Roblox idle game (Daily Rewards, Playtime Rewards, HUD, Prestige, Quests, Backpack). We take the **visual language** only. Every icon, name, layout detail and screen in Shardfall stays our own, and no mechanic is copied from the references.

## 0. The look in one sentence

Thick-outlined, flat arcade panels: dark striped slate windows with a bright blue title banner, a red square **X**, colorful striped reward cards, fat green and yellow buttons, and red **!** badges on everything that wants a tap.

## 1. Rules

1. **Everything has an Ink outline.** Panels, cards, buttons, tiles and bars get a 3–4 px outline in Ink `#14161C`. Text gets a black stroke too (§3).
2. **Stripes, not flat fills.** Panels, banners and cards carry soft 45° diagonal stripes, **thin and dense like the references (about 14–18 px pitch)**. One `UIGradient` holds at most 4 stripes, so the stripe overlay is a row of tiled gradient frames inside a clipping container. No image assets.
3. **Flat faces, no shadows (owner review v3).** Buttons, tabs, tiles, slots, cards, the window banner and the X have **no drop shadow, no bottom lip, no gloss band and no second outline**. A face is one vertical gradient (lighter top, darker bottom, as in the references) inside one Ink outline. Pressed = the face darkens and scales to 96% for a moment; hover (PC) = it brightens slightly.
4. **One bright banner per window.** The title lives in a blue banner. A big icon overlaps the banner's left end, tilted about −8°. The right side may show one status line, such as the Gold balance, with the value in yellow. **No countdowns** (owner decision 2026-12-02, GDD "no timers, no push").
5. **Color means state.** Green = claimable or active. Yellow = the one big main action. Grey = locked or disabled. Red = close, danger or "best" highlight. Rarity colors stay as in `06` §2.1.
6. **Badges pull the eye.** A red circle with a white **!** sits on the top-right corner of any tile or button that has something new. It bobs gently, and Reduced Motion turns the bob off.
7. **Readable first.** Minimum text sizes from `05` §7 still apply. Touch targets are at least 56 pt. Safe-area insets are respected, and phones get full-screen windows (`05` §5).
8. **English base text.** All UI text is written in English; Roblox auto-translation is on and translates it for other languages, so labels shrink instead of clipping (owner decision 2026-12-02).
9. **Not copied:** Robux skip buttons on timers, "leaving resets progress", luck-potion stacks, "1 in X" roll odds, and any paid randomness. They clash with the GDD's fair-play rules (`07`).

## 2. Tokens (add to `Config/Palette` and `Config/UI`)

| Token | Hex | Use |
|---|---|---|
| Ink | `#14161C` | All outlines and text strokes |
| SlateTop / SlateBottom | `#3A3F4D` / `#262A34` | Window body gradient |
| SlateStripe | `#FFFFFF` at 94% transparency | Stripe overlay on slate |
| BannerTop / BannerBottom | `#4DB5FF` / `#1F6FE6` | Title banner gradient |
| CloseTop / CloseBottom | `#FF4A55` / `#C2182B` | Red square X |
| GreenTop / GreenBottom | `#8BEA3A` / `#3DAA17` | Claim, active tab, progress fill |
| YellowTop / YellowBottom | `#FFE65C` / `#F5B400` | Main action ("CLAIM ALL", "ADVENTURE!") |
| GreyTop / GreyBottom | `#6B7180` / `#454A57` | Inactive tab, locked |
| CardGreen | `#4CC23A` → `#2A8A1E` | Gold and currency rewards |
| CardPurple | `#8E4DFF` → `#5A23C4` | Items, Sparks, potions-style rewards |
| CardRed | `#F0414B` → `#A3101F` | Hero, boss and "big" rewards |
| CardSlate | `#4A5060` → `#30343F` | Plain or locked rewards |
| Highlight | `#FFD23F` | 3 px frame on the "today", "next" or "best" card |
| Badge | `#F2283A` | The **!** badge |
| GoldText | `#FFD23F` | Currency numbers, times |

**Shapes are square (owner review v3).** Windows, banners, the X, cards, tiles, slots, tabs, buttons, bars, chips and the action buttons have **sharp square corners (no UICorner)**. Nothing is a pill or a circle except the red **!** badge, coins, the level number disc and the stage-track nodes (round in the references). The skill/action buttons are **square tiles**, not circles.

## 3. Type

- **Font family: Montserrat** (Roblox built-in, `rbxasset://fonts/families/Montserrat.json`), matching the heavy geometric sans of the references. Fallback: GothamBlack / BuilderSans ExtraBold.
- **Titles, buttons and numbers:** Montserrat **Black**, white. The stroke is Ink and about 9% of the text size, with a minimum of 2 px (Title 44 px → 4 px). Window titles are big (about 1.6× the old size) and sit left in the banner.
- **Body and small labels** (slot captions like "x1.5 DPS", "Premium"): Montserrat **Bold**, white with a 1.5–2 px Ink stroke.
- **Numbers** use the game's short format (1.2k, 3.4M). Short in-game times (a party countdown, a Prism Climb floor timer) use `07:05`.

## 4. Components (in `src/client/UI/`)

| Component | What it is |
|---|---|
| `Window` (Menu shell) | Slate striped body, blue striped banner with an overlapping tilted icon, title, optional right status line, red square **X built into the banner**: it is the banner's right end, a square exactly the banner's height, sharing its top and bottom edges and outline, with no gap, no overhang and no separate shadow (owner review v2) |
| `ArcadeButton` | green / yellow / grey / red variants, flat gradient face, one Ink outline, no shadow, optional price row (coin + number) under the label |
| `RewardCard` | color variant + stripes, top label, centered icon, footer that shows one of: a day/step label, a green **CLAIM!** button, or a dimmed overlay with **✓ CLAIMED!**; optional yellow highlight frame and "?" corner chip |
| `IconTile` | square slate tile with a big icon, a stroked label below, an optional red **!** badge and an optional small status line ("Ready!", never a countdown) |
| `Badge` | red **!** circle (or a number) |
| `Tabs` | row of chunky tabs, active = green, others = grey, each with icon + label |
| `ProgressBar` | dark trough, green striped fill, centered stroked "1,768/2,500" |
| `RewardChip` | small square with a gold (orange frame) or item (purple frame) icon and "x5" in the bottom-right |
| `CurrencyBar` (was CurrencyPill) | a **big coin** (about 1.3× the bar height) overlapping the left end of a **dark bar with no outline** that fades from ~35% transparent at the coin to fully transparent at the right end (UIGradient). The number is large Montserrat Black in a pale gold `#F4D68A` with a thick Ink stroke. No rounded ends, no border. |
| `ItemSlot` | the Bag/gear slot: a dark square (`#1E222B`) with a **thick rarity-colored border** (4 px; colors in §2 and `06` §2.1), the item icon centered, a short stroked caption along the bottom ("▲42", a stat, or the slot name; it may overhang the slot so it never clips; phones hide the slot-name caption of an empty gear slot), and an optional stroked count/marker top-right ("x2", "🔒"). Empty gear slot: same frame in grey with the slot icon faded. Locked slot: dark grey with a lock icon and the unlock reason ("Lv 20"). Selected: a white or yellow inner frame. The rarity shape marker is a small drawn shape (about 8 px, not text), so it never overlaps the icon. |
| `StageTrack` | the room or floor track: small nodes · · · a big current node · · · next node, each with a number underneath |
| `ActionButton` | square tile (sharp corners) with one Ink outline and a flat gradient face, no shadow, the skill icon centered, the key chip above on PC, and the cooldown as a dark overlay draining top-to-bottom with big stroked seconds. Attack = yellow, skills = blue, locked = grey. |
| `BossBar` | dark boxy bar with a square boss portrait at the left, the name across the bar, red fill, and under it a red stroked **BOSS FIGHT!** (left) with the Health text (right) |

Icons are emoji or `Glyphs` for now. Each icon has a slot in `Assets/AssetIds` (0 = use the emoji), so illustrated icons can replace them later without code changes.

## 5. HUD layout

**Hub (Lumen Square)**
- **Bottom-left:** `CurrencyBar` (Gold) with mouse and gamepad. **Touch exception:** the thumbstick owns the bottom-left corner (the hero walks in the hub too, and the reference game has no joystick), so on touch the Gold bar sits under the left grid, with the story line under it.
- **Left column:** a 2-wide grid of `IconTile`s: Forge, Board (Daily Goals), Party. Each tile appears only once unlocked (unlock ladder `05` §3) and pops in with a toast. Labels overhang at most half the gap and wrap to two lines instead of running into a neighbour.
- **Bottom center dock:** big icon buttons with labels: Bag · Shop · **ADVENTURE!** (the largest, yellow, center) · Hero · Map. Bag, Hero and Map live only here, not also in the grid (one good place each).
- **Top-right row:** square icon buttons with one gap: Leaderboard, Settings, Welcome Gift (with a "Ready!" line when a gift waits, nothing otherwise). The hero chip shrinks to stay clear of it.
- Forge, Board and Hero tiles walk the hero to that station and open the screen on arrival (the server checks the station range).
- **Top center:** hero portrait + name + level.

**Runs (zones, Prism Climb)**
- Combat stays clean (`05` §4.1). The joystick and the 5 action buttons (Attack, Skill, Skill, Super, Dodge) keep their places bottom-right, restyled as square `ActionButton`s (sharp corners, one Ink outline, no shadow) with a draining cooldown overlay.
- **Top center:** the `StageTrack` for rooms (or Floors in the Climb), centered in the free band between the Health/XP line and the top-right row; on narrow canvases (notched phones) it drops its dots, then scales down to fit. During a boss it is swapped for the `BossBar`.
- The touch buttons are square tiles on an arc around Attack, spaced so no two tiles come closer than 10 pt at any Settings button size (`Logic/TouchLayout`, tested).
- **Top-left:** Health and XP bars (chunky, stroked numbers), then a compact column of 3 small `IconTile`s (Bag, Map, Party), the `CurrencyBar` under them, then the allies (side by side on short phone canvases).
- **Top-right:** the gear and a small red **Leave** tile that asks once before leaving. The bottom-left stays free for the thumbstick.
- On narrow canvases the `BossBar` shrinks (to 260 pt) to fit between the Health bar and the top-right row.

## 6. Screen mapping

| Shardfall screen | Built like |
|---|---|
| Welcome Gifts | the Daily Rewards window: a 7-card grid, today's card with the yellow frame, Day 7 as a tall highlighted card |
| Daily Goals (Board) | the Quests window: rows with icon, title, `ProgressBar`, `RewardChip`s and a CLAIM button. Tabs only if more than one list exists. |
| Shop | `RewardCard`-style product cards; prices on yellow buttons |
| Bag / Stash | the Backpack reference's composition with **our** content: Tabs top-left (Bag · Stash, icon + label, green active); left panel = a blue-slate gear panel with the 3D hero in the middle, our 6 gear `ItemSlot`s in two columns beside it (left: Weapon, Helmet, Armor; right: Gloves, Boots, Charm), and a name plate under the hero (hero name + "Lv 16" and Power) with a grey "Equip Best" button; right panel = a dark inset grid of `ItemSlot`s for the 30 Bag items. Tapping an item opens the compare card as a square panel over the left gear panel (it compares against the worn gear), so the item grid always stays visible, as in the reference; full-screen phone windows, whose gear panel is too narrow, float it over the grid (▲/▼, stats, Equip / Lock / Sell). |
| Forge / Hero / Sparks / Map / Party / Settings / Leaderboard / Inspect | `Window` + `Tabs` + `RewardCard`/`IconTile` grids + `ArcadeButton`s |
| Toasts and unlocks | a short banner sliding in under the top center, with a stroked title and a tilted icon |
