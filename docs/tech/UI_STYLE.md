# UI Style: "Chunky Arcade"

> Status: v1 (2026-12-02) · Replaces the "toy box" look of `06` §8 for all 2D UI. The 3D world look is unchanged.
> Source: the owner's reference screenshots of a popular Roblox idle game (Daily Rewards, Playtime Rewards, HUD, Prestige, Quests). We take the **visual language** only. Every icon, name, layout detail and screen in Shardfall stays our own, and no mechanic is copied from the references.

## 0. The look in one sentence

Thick-outlined, glossy arcade panels: dark striped slate windows with a bright blue title banner, a red square **X**, colorful striped reward cards, fat green and yellow buttons, and red **!** badges on everything that wants a tap.

## 1. Rules

1. **Everything has an Ink outline.** Panels, cards, buttons, tiles and bars get a 3–4 px outline in Ink `#14161C`. Text gets a black stroke too (§3).
2. **Stripes, not flat fills.** Panels, banners and cards carry soft 45° diagonal stripes. Build them with a `UIGradient` on a stripe overlay frame: alternating transparency keypoints, `Rotation = 45`. No image assets.
3. **Gloss and lip on every button.** A lighter top half (gloss), a darker 4–6 px bottom lip that the button drops into when pressed, and a slight grow on hover (PC).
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

Corners: windows 10 px, cards 8 px, buttons 10 px, badges round. Keep everything slightly boxy; no pill-shaped windows.

## 3. Type

- **Titles, buttons and numbers:** FredokaOne, white. The stroke is Ink and about 8% of the text size, with a minimum of 2 px (Title 44 px → 3.5 px).
- **Body:** BuilderSans Bold, white with a 1.5 px Ink stroke on dark backgrounds.
- **Numbers** use the game's short format (1.2k, 3.4M). Short in-game times (a party countdown, a Prism Climb floor timer) use `07:05`.

## 4. Components (in `src/client/UI/`)

| Component | What it is |
|---|---|
| `Window` (Menu shell) | Slate striped body, blue striped banner with an overlapping tilted icon, title, optional right status line, red square X flush right at banner height |
| `ArcadeButton` | green / yellow / grey / red variants, gloss, lip, Ink outline, optional price row (coin + number) under the label |
| `RewardCard` | color variant + stripes, top label, centered icon, footer that shows one of: a day/step label, a green **CLAIM!** button, or a dimmed overlay with **✓ CLAIMED!**; optional yellow highlight frame and "?" corner chip |
| `IconTile` | square slate tile with a big icon, a stroked label below, an optional red **!** badge and an optional small timer line |
| `Badge` | red **!** circle (or a number) |
| `Tabs` | row of chunky tabs, active = green, others = grey, each with icon + label |
| `ProgressBar` | dark trough, green striped fill, centered stroked "1,768/2,500" |
| `RewardChip` | small square with a gold (orange frame) or item (purple frame) icon and "x5" in the bottom-right |
| `CurrencyPill` | dark pill with a big coin overlapping its left end and a gold stroked number |
| `StageTrack` | the room or floor track: small nodes · · · a big current node · · · next node, each with a number underneath |
| `BossBar` | dark pill with a boss portrait at the left, name, Health text, red fill, and a red stroked **BOSS FIGHT!** under it |

Icons are emoji or `Glyphs` for now. Each icon has a slot in `Assets/AssetIds` (0 = use the emoji), so illustrated icons can replace them later without code changes.

## 5. HUD layout

**Hub (Lumen Square)**
- **Bottom-left:** `CurrencyPill` (Gold).
- **Left column:** a 2-wide grid of `IconTile`s: Hero, Bag, Map, Forge, Board (Daily Goals), Party. Each tile appears only once unlocked (unlock ladder `05` §3) and pops in with a toast.
- **Bottom center dock:** big icon buttons with labels: Bag · Shop · **ADVENTURE!** (the largest, yellow, center) · Hero · Map.
- **Top-right row:** square icon buttons with one gap: Leaderboard, Settings, Welcome Gift (with a "Ready!" line when a gift waits, nothing otherwise). The hero chip shrinks to stay clear of it.
- Forge, Board and Hero tiles walk the hero to that station and open the screen on arrival (the server checks the station range).
- **Top center:** hero portrait + name + level.

**Runs (zones, Prism Climb)**
- Combat stays clean (`05` §4.1). The joystick and the 5 action buttons (Attack, Skill, Skill, Super, Dodge) keep their places bottom-right, restyled as round chunky buttons with Ink outlines, a gloss and cooldown sweeps.
- **Top center:** the `StageTrack` for rooms (or Floors in the Climb). During a boss it is swapped for the `BossBar`.
- **Top-left:** Health and XP bars (chunky, stroked numbers), then a compact column of 3 small `IconTile`s (Bag, Map, Party), the `CurrencyPill` under them, then the allies (side by side on short phone canvases).
- **Top-right:** the gear and a small red **Leave** tile that asks once before leaving. The bottom-left stays free for the thumbstick.
- On narrow canvases the `BossBar` shrinks (to 260 pt) to fit between the Health bar and the top-right row.

## 6. Screen mapping

| Shardfall screen | Built like |
|---|---|
| Welcome Gifts | the Daily Rewards window: a 7-card grid, today's card with the yellow frame, Day 7 as a tall highlighted card |
| Daily Goals (Board) | the Quests window: rows with icon, title, `ProgressBar`, `RewardChip`s and a CLAIM button. Tabs only if more than one list exists. |
| Shop | `RewardCard`-style product cards; prices on yellow buttons |
| Bag / Stash / Forge / Hero / Sparks / Map / Party / Settings / Leaderboard / Inspect | `Window` + `Tabs` + `RewardCard`/`IconTile` grids + `ArcadeButton`s |
| Toasts and unlocks | a short banner sliding in under the top center, with a stroked title and a tilted icon |
