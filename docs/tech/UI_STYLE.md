# UI Style: "Chunky Arcade"

> Status: v3 (2026-12-02). **The reference screenshots are the style guide.** Match them exactly in look (shapes, borders, fills, stripes, type), leaving out only their mechanics. When this doc and the references disagree, the references win. · Replaces the "toy box" look of `06` §8 for all 2D UI. The 3D world look is unchanged.
> Source: the owner's reference screenshots of a popular Roblox idle game (Daily Rewards, Playtime Rewards, HUD, Prestige, Quests, Backpack). We take the **visual language** only. Every icon, name, layout detail and screen in Shardfall stays our own, and no mechanic is copied from the references.

## 0. The look in one sentence

Thick-outlined, flat arcade panels: dark striped slate windows with a bright blue title banner, a red square **X**, colorful striped reward cards, fat green and yellow buttons, and red **!** badges on everything that wants a tap.

## 1. Rules

1. **Everything has an Ink outline.** Panels, cards, buttons, tiles and bars get a light outline in Ink `#14161C`, as thin as the references': about 3 px on panels and windows (the banner and its X share it), 2.5 px on small parts. Text gets a black stroke too (§3).
2. **Stripes, not flat fills.** Panels, banners and cards carry soft 45° diagonal stripes, **fine and faint like the references (about a 10 pt pitch; about 94% transparent on cards, rows and banners, fainter still on window bodies)**. One `UIGradient` holds at most 4 stripes, so the stripe overlay is a grid of tiled square gradient frames inside a clipping container; only very large areas widen the pitch, to stay under the tile cap. No image assets.
3. **Bottom shadow band on every button, tab, banner and the X (owner review v3.2; see `banner-closeup.jpg`).** Inside the one Ink outline, the face has: the main gradient (lighter top, with the stripes), then along the bottom a **darker band of the same hue about 18% of the height** (e.g. banner `#2A6FD6`-ish under `#4DB5FF`, X `#B3162A` under `#F0414B`), separated from the face by a **thin 2 px lighter highlight line**. The band has **no outline or stroke of its own** and there is **no drop shadow outside** the outline. It is painted, not a separate offset part. Pressed = the face darkens and scales to 96% for a moment; hover (PC) = it brightens slightly.
4. **One bright banner per window.** The title lives in a blue banner. A big icon overlaps the banner's left end, tilted about −8°. The right side may show one status line, such as the Gold balance, with the value in yellow. **No countdowns** (owner decision 2026-12-02, GDD "no timers, no push").
5. **Color means state.** Green = claimable or active. Yellow = the one big main action. Grey = locked or disabled. Red = close, danger or "best" highlight. Rarity colors stay as in `06` §2.1.
6. **Badges pull the eye.** A red circle with a white **!** sits on the top-right corner of any tile or button that has something new. It bobs gently, and Reduced Motion turns the bob off.
7. **Readable first.** Minimum text sizes from `05` §7 still apply. Touch targets are at least 56 pt. Safe-area insets are respected, and phones get full-screen windows (`05` §5).
8. **English base text.** All UI text is written in English; Roblox auto-translation is on and translates it for other languages, so labels shrink instead of clipping (owner decision 2026-12-02).
9. **Not copied:** Robux skip buttons on timers, "leaving resets progress", luck-potion stacks, "1 in X" roll odds, and any paid randomness. They clash with the GDD's fair-play rules (`07`).

10. **v3.3 details (owner review, banner-closeup.jpg).** Outlines are 4 px (small parts 3 px) with **round line joins**, so the outer corners of the stroke are slightly soft while the shapes stay square. Gradients are **stepped**: a lighter upper ~40%, a soft step around the middle, a darker lower part. Stripes are **thin lines with wide gaps** (about 28% line, 22 px pitch). **The X**: about 1.15× wider than tall, a coral face with the banner's stripes, a big glyph (cap height about 55% of the banner) with a heavy round black stroke, a wide dark divider before it, a **dark maroon bottom band with no light line**, and a soft 4 px light-red frame around the face only (it stops where the band starts). The banner keeps its light line above the band.

11. **Button anatomy (v3.4, sampled pixel by pixel from the reference buttons: CLAIM ALL, CLAIM!, Daily/Weekly tabs, Prestige, Change look).** From the outside in: a 4 px Ink outline with soft corners; a **light inner frame (bevel) about 3 px wide on all four sides of the face**, very light along the top (green `#BEFF70`, yellow `#FFF08F`, grey `#81898C`) fading to a medium tone along its bottom edge (`#79F53B`, `#F2C23C`, `#64696D`); the face as an **even (not stepped) gradient** (green `#89F039`→`#5DE023`, yellow `#FFDE47`→`#FFC52B`, grey `#5F6569`→`#505559`) with **no stripes**; then the solid dark band (`#0B7D04`, `#B36F00`, `#2A2E31`) about 14–15% of the height, with **no line of its own** (the bevel's bottom edge sits right on it). The X follows the same anatomy in coral and keeps the banner's stripes.

12. **Banner and X, measured pixel by pixel (v3.5, banner-closeup.jpg).** The X is **square** (as wide as the banner is tall) and shares the banner's **single 4 px outline**: no extra divider. The X has a **solid light-coral rim `#EE7463`** (about 4% of the tile) on its top, left and right sides, constant while the face darkens, meeting the light line; the banner has a light-blue strip `#9FCEF8` along its top edge. Both faces are the sampled stepped gradient (stops at 0 / 24 / 51 / 53 / 100% of the face; banner `#7EBBF4 #64A7F7 #508FF0 #4785EA #1F55B9`, X `#F28274 #EF6B5E #E5443C #E0392F #C5362E`) with the faint stripes, then a **4 px light line** (banner `#64A5F7`, X `#EC6755`) on top of a **dark band 12% of the height** (banner `#112D76`, X `#771514`). The white X glyph is **43% of the tile height**, centred above the band, with a round black stroke about 8.5% of its font size. This rule replaces the X details of rule 10.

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
| Highlight | `#FFD23F` | 3 px frame on the "today", "next" or "best" card, drawn on the card's outline (it hugs the card, no gap) |
| CardRow | `#42598A` → `#27355A` | Blue-slate list rows (Daily Goals, like the Quests rows) |
| HudTile | `#2E3139` → `#1A1C22`, ~18% transparent | HUD tiles (hub left grid, top-right row, run column) |
| Badge | `#F2283A` | The **!** badge |
| GoldText | `#FFD23F` | Currency numbers, times |

**Shapes are square (owner review v3).** Windows, banners, the X, cards, tiles, slots, tabs, buttons, bars, chips and the action buttons have **sharp square corners (no UICorner)**. Nothing is a pill or a circle except the red **!** badge, coins, the level number disc and the stage-track nodes (round in the references). The skill/action buttons are **square tiles**, not circles.

## 3. Type

- **Font family: Montserrat** (Roblox built-in, `rbxasset://fonts/families/Montserrat.json`), matching the heavy geometric sans of the references. Fallback: GothamBlack / BuilderSans ExtraBold.
- **Titles, buttons and numbers:** Montserrat **ExtraBold**, white, like the references' titles ("Daily Rewards", "Backpack", "Quests"). The stroke is Ink and about 6% of the text size, with a minimum of 1.5 px (Title 52 px → about 3 px). Window titles are mixed case ("Bag", "Forge", "Map"), never all caps. Window titles are big (about 1.6× the old size) and sit left in the banner.
- **Body and small labels** (slot captions like "x1.5 DPS", "Premium"): Montserrat **Bold**, white with a 1.5–2 px Ink stroke.
- **Numbers** use the game's short format (1.2k, 3.4M). Short in-game times (a party countdown, a Prism Climb floor timer) use `07:05`.

## 4. Components (in `src/client/UI/`)

| Component | What it is |
|---|---|
| `Window` (Menu shell) | Slate striped body, blue striped banner with an overlapping tilted icon, title, optional right status line, red square **X built into the banner**: it is the banner's right end, a square exactly the banner's height, sharing its top and bottom edges and outline, with no gap, no overhang and no separate shadow (owner review v2) |
| `ArcadeButton` | green / yellow / grey / red variants, flat gradient face, one Ink outline, no shadow, optional price row (coin + number) under the label |
| `RewardCard` | color variant + stripes, top label, centered icon, footer that shows one of: a day/step label, a green **CLAIM!** button, or a dimmed overlay with **✓ CLAIMED!**; optional yellow highlight frame and "?" corner chip |
| `IconTile` | square tile with a big icon, a stroked label below, an optional red **!** badge and an optional small status line ("Ready!", never a countdown). Styles: slate (menus), HUD (darker, slightly translucent, thinner outline, like the hud-boss tiles) and bare (no frame: the bottom dock's big icons with stroked labels) |
| `Badge` | red **!** circle (or a number) |
| `Tabs` | row of chunky tabs, active = green, others = grey, each with icon + label; labels and icons stay full white on every tab (the grey face alone marks a tab inactive) |
| `ProgressBar` | dark trough, green striped fill, centered stroked "1,768/2,500" |
| `RewardChip` | small square with a gold (orange frame) or item (purple frame) icon and "x5" in the bottom-right |
| `CurrencyBar` (was CurrencyPill) | a **big coin** (about 1.3× the bar height) overlapping the left end of a **dark bar with no outline** that fades from ~35% transparent at the coin to fully transparent at the right end (UIGradient). The number is large Montserrat Black in a pale gold `#F4D68A` with a thick Ink stroke. No rounded ends, no border. |
| `ItemSlot` | the Bag/gear slot, like backpack.png: a dark vertical-gradient face (`#2C313B` to near black) with a **thick rarity-colored border** (about 7% of the slot: 5 pt on a 76 pt slot; colors in §2 and `06` §2.1) inside a slightly heavier Ink edge, the item icon centered a little high, a short stroked caption inside the face above the bottom border ("x3 Gold", "▲42", a stat, or the slot name; phones hide the slot-name caption of an empty gear slot), and an optional big stroked count/marker top-right ("x2", "🔒"). Empty gear slot: same frame in grey with the slot icon faded. Locked slot: dark grey with a lock icon and the unlock reason ("Lv 20"). Selected: a white or yellow inner frame. The rarity shape marker is a small drawn shape (about 8 px, not text), so it never overlaps the icon. |
| `StageTrack` | the room or floor track: small nodes · · · a big current node · · · next node, each with a number underneath |
| `ActionButton` | square tile (sharp corners) with one Ink outline and a flat gradient face, no shadow, the skill icon centered, the key chip above on PC, and the cooldown as a dark overlay draining top-to-bottom with big stroked seconds. Attack = yellow, skills = blue, locked = grey. |
| `BossBar` | dark boxy bar with a square boss portrait at the left, the name across the bar, red fill, and under it a red stroked **BOSS FIGHT!** (left) with the Health text (right) |

Icons are emoji or `Glyphs` for now. Each icon has a slot in `Assets/AssetIds` (0 = use the emoji), so illustrated icons can replace them later without code changes.

## 5. HUD layout

**Hub (Lumen Square)**
- **Bottom-left:** `CurrencyBar` (Gold) with mouse and gamepad. **Touch exception:** the thumbstick owns the bottom-left corner (the hero walks in the hub too, and the reference game has no joystick), so on touch the Gold bar sits under the left grid, with the story line under it.
- **Left column:** a 2-wide grid of `IconTile`s: Forge, Board (Daily Goals), Party. Each tile appears only once unlocked (unlock ladder `05` §3) and pops in with a toast. Labels overhang at most half the gap and wrap to two lines instead of running into a neighbour.
- **Bottom center dock:** like the reference's bottom row, bare big icons with stroked labels and no tile frames: Bag · Shop · **ADVENTURE!** (the largest, a yellow button, center: the one main action) · Hero · Map. Bag, Hero and Map live only here, not also in the grid (one good place each).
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
| Daily Goals (Board) | the Quests window: blue-slate striped rows (`CardRow`) with icon, title, `ProgressBar`, `RewardChip`s and a CLAIM button. Tabs only if more than one list exists. |
| Shop | `RewardCard`-style product cards; prices on yellow buttons |
| Bag / Stash | the Backpack reference's composition with **our** content: Tabs top-left (Bag · Stash, icon + label, green active); left panel = a blue-slate gear panel with the 3D hero in the middle, our 6 gear `ItemSlot`s in two columns beside it (left: Weapon, Helmet, Armor; right: Gloves, Boots, Charm), and a name plate under the hero (hero name + "Lv 16" and Power) with a grey "Equip Best" button; right panel = a dark inset grid of `ItemSlot`s for the 30 Bag items. Tapping an item opens the compare card as a square panel over the left gear panel (it compares against the worn gear), so the item grid always stays visible, as in the reference; full-screen phone windows, whose gear panel is too narrow, float it over the grid (▲/▼, stats, Equip / Lock / Sell). |
| Forge / Hero / Sparks / Map / Party / Settings / Leaderboard / Inspect | `Window` + `Tabs` + `RewardCard`/`IconTile` grids + `ArcadeButton`s |
| Toasts and unlocks | a short banner sliding in under the top center, with a stroked title and a tilted icon |
