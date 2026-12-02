# UI Kit: "Chunky Arcade"

> Status: v3.6 (2026-12-02: one measured kit, §19b: CardFace, ListRow, InfoPanel, ValueBox, NamePlate, WindowBody; RewardCard, RewardChip, ProgressBar and the Menu body are the measured look). v3 (owner review v3: square corners, flat faces with no lip/shadow/gloss, thin tiled stripes, drawn rarity markers, Bag compare card over the gear panel). v2 added Montserrat, CurrencyBar, ItemSlot, ActionButton. The code side of `docs/tech/UI_STYLE.md`. Screen restylers work from this page only.
> All files live in `src/client/UI/`. Require them like the other UI modules: `local UIFolder = script.Parent.Parent:WaitForChild("UI")`, then `require(UIFolder.ArcadeButton)`.

## 0. Rules for every screen

- **Shapes are square (v3).** No `UICorner` on windows, banners, the X, buttons, tabs, tiles, slots, cards, chips, bars or overlays. The `UI.Arcade.corner` tokens are all 0 and the kit never calls `Widgets.cornerPx`; do not add one to your own boxes. Only the `!` badge, coins, the level disc and tiny status dots stay round (`Widgets.corner(x, 0.5)`). Outlines use `LineJoinMode.Miter`, so their outer corners are square too. `Widgets.toyButton(..., round = true)` and `ArcadeButton { round = true }` draw the same square button.
- **Faces and the bottom band (v3.2).** A face is one vertical gradient inside ONE Ink outline: no offset lip, drop shadow outside the outline, gloss band, bevel or second outline. Every button, tab, ActionButton, the window banner and the X also get the painted bottom band (`Widgets.band`, §19a): a darker band of the same hue along the bottom with a 2 px lighter line on top, inside the face, with no stroke of its own. IconTile (hud / bare), ItemSlot, RewardCard and bars get no band. Press = the face darkens and scales to 96% for a moment; PC hover = it brightens slightly (`Widgets.feedback`). Never build your own lip or shadow frame.
- **Font (v3.1):** Montserrat. `Widgets.label(..., title = true/nil)` is Montserrat ExtraBold (titles, buttons, numbers; the references' weight) with an Ink stroke of 6% of the size (at least 1.5 px, `UI.Arcade.textStrokeRatio` / `textStrokeMinPx`); `title = false` is Montserrat Bold (body, slot captions). Window titles are mixed case ("Bag", "Forge", "Map"). Never set `Font`/`FontFace` yourself; use `Theme.TitleFont`, `Theme.BodyFont` or `Theme.NumberFont` if you must build a raw TextLabel. Client world text (nameplates, damage numbers, the Legendary moment) uses `Theme.WorldFont`, which stays Montserrat Black so it reads over the 3D scene; only the server-built signs keep `UI.Fonts.title`. `Theme.checkFonts()` (called once by the HUD) preloads the family and warns if it fails; there is no silent fallback.

- **Words** come from `UI/Text` (`Text.get`, `Text.f`, `Text.tr`). Components never contain player-facing words. Callers pass every label, footer and title. Symbols (`!`, `?`, `✓`, `x5`) are fine.
- **Icons** are a `Glyphs` key (`"gold"`, `"bag"`, `"hero"`, ...) or a literal emoji. Each key has a slot in `Assets/AssetIds.Icons` (0 = show the emoji). An uploaded image replaces the emoji with no code change.
- **Sizes** are phone points from `Config/UI.Arcade`. Touch targets stay at 56 pt or more. Text never goes below `UI.MinTextPx`: `Widgets.label` applies the floor to `TextSize`, and `Widgets.fit` never lets `TextScaled` shrink below it either (what still does not fit is truncated with "…"). Emoji icons (`Widgets.icon`) are pictures and may shrink further.
- **Colors** come from `Theme` only: `Theme.variant(name)` for buttons, tabs and bars (`green`, `yellow`, `grey`, `red`, `blue`), `Theme.cardFace(variant)` for the measured card / row faces (`green`, `purple`, `red`, `slate`, `row`; returns the face ColorSequence and the rim color, green turns teal under the red-green presets), `Theme.card(name)` for the old two-color card pairs (`green`, `purple`, `red`, `slate`), and `Theme.Arcade.*` for single colors (Ink, GoldText, Highlight, Badge, Trough, ...). Never cache a `Theme.variant` pair across a color-blind change. Every kit component repaints itself through `Widgets.onRepaint`.
- **Meaning of color:** green = claimable or active, yellow = the one big main action, grey = locked or disabled, red = close or danger. Use one yellow button per screen.
- **Motion:** components check `Widgets.isReducedMotion()`. Looping effects listen to `Widgets.onReducedMotionChanged`. Do the same for any loop you add.
- **Cleanup:** destroy a component by destroying its `root` (or `button`) Instance, usually with the screen's Trove. Repaint and motion hooks disconnect on `Destroying`.
- **Pooling:** lists with repeated rows (goals, shop items, leaderboard rows) build each component once and pool it with `Util/Pool`. Every setter is cheap, so a row is re-set rather than rebuilt.
- **Layering:** the kit uses ZIndex 0 for stripes, 1 to 3 for content, 10 to 13 for overlays on cards and 20+ for badges. Your own content inside a component goes at ZIndex 3 or above.

## 1. Window (`Menu`)

`Menu.new(opts: Menu.Options, trove: Trove): Menu.Menu`

| Option | Type | Notes |
|---|---|---|
| `name`, `title`, `displayOrder`, `width`, `height`, `controller` | as before | unchanged |
| `icon` | `string?` | Glyphs key or emoji. It is drawn large and tilted −8° over the banner's left end. |

New fields on the returned menu:
- `banner: Frame`: the blue title banner. Extra banner content goes at ZIndex 4 or above.
- `status: TextLabel`: the right status line.
- `setStatus(prefix: string?, value: string?)`: for example "🪙" plus "12,500". Never a countdown (UI_STYLE §1). The value is drawn in GoldText. `setStatus(nil)` hides the line.
- `setIcon(icon: string?)`: `nil` removes the icon.

- `headerPx(): number`: the banner height right now. It is `UI.Arcade.window.bannerPx` (76) on centered windows and `bannerCompactPx` (60) in full-screen (phone) mode, where the title also drops from 52 to 40 pt. Size content from `menu.body` (or `headerPx()`), not from `bannerPx`.

Unchanged: `body`, `title`, `closeToy` (the red square X built into the banner: `toy.setFlat(UI.Arcade.outlinePx)` gives it the window's 3 pt Ink outline, so the banner and the X share one weight; exactly the banner's height, square corners, no lip or shadow; a press darkens it and scales it to 96% like every button), `open`, `close`, `isOpen`, `isCompact`, `onClosed`, `onLayout`, `openTrove`. Phones get a full-screen window (`UI.Arcade.window.phoneMargin` = 0) inside the CoreUISafeInsets canvas. A PC screen that is too small keeps an 8 pt edge.

```lua
menu = Menu.new({ name = "Daily", title = Text.get("dailyGoals"), displayOrder = 20,
	width = 820, height = 560, controller = controller, icon = "board" }, trove)
menu.setStatus("🪙", Widgets.formatGrouped(profile.gold)) -- a balance, never a countdown
```

## 2. ArcadeButton

`ArcadeButton.new(parent: Instance?, opts: ArcadeButton.Options): ArcadeButton.ArcadeButton`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `size` | `UDim2` | required (≥ 56 pt tall for touch) |
| `position` | `UDim2?` | `UDim2.new()` |
| `variant` | `"green" \| "yellow" \| "grey" \| "red" \| "blue"` | `"green"` |
| `text` | `string` | required (`""` for icon-only) |
| `textPx` | `number?` | `UI.Arcade.button.textPx` (26) |
| `icon` | `string?` | none. Drawn left of the label. |
| `price` | `string?` | none. Adds a price row (coin and number) under the label. |
| `priceIcon` | `string?` | `"gold"`. `""` hides the coin, for prices that carry their own mark ("R$ 99"). |
| `round` | `boolean?` | false. Legacy: v2 draws a square tile either way. Use `ActionButton` for combat buttons. |
| `badge` | `boolean?` | false. Starts with the `!` badge shown. |

Returns `{ toy, button, label, badge, setVariant, setText, setPrice, setEnabled, isEnabled, setIcon }`. `toy` is the underlying `Widgets.ToyButton` (face, stroke, setPressed; `base` is an invisible no-op since v3). `setEnabled(false)` paints the button grey and sets `Interactable = false`, so `Activated` does not fire while it is disabled.

```lua
local buy = ArcadeButton.new(card.root, { name = "Buy", size = UDim2.new(1, -12, 0, 64),
	variant = "yellow", text = Text.get("buy"), price = Widgets.formatShort(cost) })
trove:Connect(buy.button.Activated, function() request(item.id) end)
```

## 3. RewardCard

`RewardCard.new(parent: Instance?, opts: RewardCard.Options): RewardCard.RewardCard`

| Option | Type | Default |
|---|---|---|
| `name`, `size` | `string`, `UDim2` | required |
| `position` | `UDim2?` | |
| `variant` | `"green" \| "purple" \| "red" \| "slate"` | `"slate"` (green = Gold, purple = items or Sparks, red = hero, boss or big rewards, slate = plain or locked) |
| `label` | `string?` | top label |
| `icon` | `string?` | centered icon |
| `iconScale` | `number?` | 0.55 of the card width |
| `subtitle` | `string?` | small gold line under the icon |
| `highlight` | `boolean?` | the `#FFF27A` "today" / "next" / "best" frame (v3.6, daily-rewards.png Day 2): 4 pt wide with 2 pt of window body between it and the Ink outline, so it reaches `CardFace.highlightReach` (10 pt) outside the card. Keep grid gaps and scroll-frame insets at least that wide. |
| `cornerChip` | `string?` | the `"?"` chip in the top-right corner under the label, built like a grey mini button (Ink, a 4 pt light inner frame fading down, the even grey face, a dark band; 21% of the card wide) |

Returns `{ root, hit, label, icon, subtitle, footer, claim, badge, face, setVariant, setLabel, setIcon, setSubtitle, setFooter, setHighlight, setCornerChip }`.
- The look is `CardFace` (§19b): the measured middle-column face with darker sides, the 3 pt light rim, the 8 pt dark bottom band, soft wide stripes and the claimed dim (0.63). `setVariant` repaints all of it; `face` is the CardFace.
- The footer (and the CLAIM! button) is `UI.Arcade.card.footerH` = 56 pt. The icon fills the band between the top label and the subtitle / footer, so a short card never stacks the icon over its text; when even that band is under ~48 pt, the subtitle tucks into the icon's bottom-right corner. Cards need about 150 pt of height to look right.
- `setFooter(kind, text?)` takes `kind` from `RewardCard.Footer`: `"none"`, `"label"` (Day 3), `"gold"` (an amount, drawn in GoldText; there are no countdown footers), `"claim"` (shows `claim`, a green ArcadeButton with `text`) or `"claimed"` (dim overlay plus `"✓ " .. text`).
- `hit` is a transparent full-card button (Selectable for gamepads). `claim.button` sits above it. Wire `hit.Activated` to the same claim handler while the card is claimable, so the whole card is the tap target.

```lua
local card = RewardCard.new(grid, { name = "Day" .. day, size = UDim2.fromOffset(150, 190),
	variant = "green", label = Text.f("goldAmount", gold), icon = "gold", highlight = isToday })
card.setFooter(if claimable then "claim" else "label", if claimable then Text.get("claim") else Text.f("dayN", day))
```

## 4. IconTile

`IconTile.new(parent: Instance?, opts: IconTile.Options): IconTile.IconTile`

| Option | Type | Default |
|---|---|---|
| `name`, `icon` | `string` | required |
| `label` | `string?` | stroked label over the bottom edge. It overhangs the tile (like the references) so long translations stay at the text floor. |
| `labelOverhang` | `number?` | points the label may overhang each side; default 20% of the side. Tiles packed in a grid or row pass half their gap (the HUD passes `GAP / 2`) so neighbouring labels never overlap. |
| `labelLines` | `number?` | 1. With 2, a long label wraps onto a second line (growing up over the icon) at the text floor instead of being cut off. |
| `size` | `number?` | `UI.Arcade.tile.size` (92). Never below 56. |
| `position` | `UDim2?` | |
| `timer` | `string?` | small status line above the tile ("Ready!", "Day 3"; never a countdown). Leave about 20 pt above the tile for it. |
| `badge` | `boolean?` | false |
| `layoutOrder` | `number?` | 0 |
| `style` | `"slate" \| "hud" \| "bare"?` | `"slate"` (striped slate, menus). `"hud"`: the hud-boss tiles: darker (`Theme.Arcade.HudTileTop/Bottom`), `UI.Arcade.tile.hudTransparency` (0.18) translucent, the thin small outline, no stripes (hub left grid, top-right row, run column, Quick Chat). `"bare"`: no face and no outline (gamepad focus still shows a cyan one), a bigger icon and the stroked label; a press only scales it (the hub's bottom dock). |

Returns `{ button, face, icon, label, timer, badge, setIcon, setLabel, setTimer(text?, gold?), setDim(bool), setVariant(name?) }`. `setVariant` paints the face with a `Theme.variant` (`"red"` for the HUD's Leave tile; `nil` = slate) and repaints on a color-blind change. The face is square and flat in one Ink outline (striped for `"slate"`); a press darkens it and scales it to 96%, PC hover brightens it.

```lua
local bagTile = IconTile.new(leftGrid, { name = "Bag", icon = "bag", label = Text.get("bag"), layoutOrder = 2 })
trove:Connect(bagTile.button.Activated, openBag)
bagTile.badge.set(hasNewItem)
```

## 5. Badge

`Badge.new(parent: GuiObject, opts: Badge.Options?): Badge.Badge`

| Option | Type | Default |
|---|---|---|
| `size` | `number?` | 28 |
| `text` | `string?` | `"!"` |
| `anchor` | `Vector2?` | `(1, 0)`, the parent's top-right corner |
| `visible` | `boolean?` | false |

Returns `{ root, circle, label, set(visible), setCount(n), setText, isVisible }`. `setCount(0)` hides the badge and values above 99 show "99+" (3+ characters widen the circle into a pill so the text stays at the floor). The bob is a looping tween, which Reduced Motion stops; a badge shown while Reduced Motion was on starts bobbing when it is turned off. Hide a badge (`set(false)`) when its tile hides, so no tween runs unseen. ArcadeButton, RewardCard and IconTile already contain a hidden badge (`.badge`).

```lua
local badge = Badge.new(shopButton.button)
badge.set(ClientState.get().shopHasNew == true)
```

## 6. Tabs

`Tabs.new(parent: Instance?, opts: Tabs.Options): Tabs.Tabs`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `tabs` | `{ { id: string, text: string, icon: string? } }` | required |
| `selected` | `string?` | the first tab |
| `size` | `UDim2?` | full width × 56 pt (`UI.Arcade.tabs.height`) |
| `position` | `UDim2?` | |

Returns `{ root, buttons: {[id]: ArcadeButton}, select(id), selected(), onChanged(fn) -> unsubscribe, setBadge(id, on), setText(id, text) }`. The active tab is green and the others are grey, all square flat faces in one Ink outline (no ring, lip or shadow, v3). Labels and icons stay full white on every tab, as in the references (v3.1): the grey face alone marks a tab inactive. `select` fires `onChanged` only when the tab actually changes.

```lua
local tabs = Tabs.new(menu.body, { name = "Tabs", tabs = { { id = "bag", text = Text.get("bag"), icon = "bag" },
	{ id = "stash", text = Text.get("stash"), icon = "stash" } } })
trove:Add(tabs.onChanged(showPage))
```

## 7. ProgressBar

`ProgressBar.new(parent: Instance?, opts: ProgressBar.Options): ProgressBar.ProgressBar`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `size` | `UDim2?` | full width × 30 pt |
| `position` | `UDim2?` | |
| `variant` | `string?` | `"green"` |
| `textPx` | `number?` | 20 |

Returns `{ root, fill, text, set(current, max, text?), setFraction(f, text?), setVariant }`. `set` writes "1,768/2,500" by default. v3.6 (quests.png): a 4 pt Ink outline, a trough that lightens downward, and a fill with no stripes: a 3 pt light line along its top, an even gradient, a dark band (16%) along its bottom. `"green"` is the measured fill (teal under the red-green presets); other variants build the same anatomy from their button colors. The fill eases to its new width, or jumps there with Reduced Motion.

```lua
local bar = ProgressBar.new(row, { name = "Progress", size = UDim2.new(1, -260, 0, 30), position = UDim2.fromOffset(90, 44) })
bar.set(goal.progress, goal.target)
```

## 8. RewardChip

`RewardChip.new(parent: Instance?, opts: RewardChip.Options): RewardChip.RewardChip`

| Option | Type | Default |
|---|---|---|
| `name`, `icon` | `string` | required |
| `kind` | `"gold" \| "item"` | `"gold"` (orange frame) or `"item"` (purple frame) |
| `amount` | `string?` | "x5" in the bottom-right corner |
| `size` | `number?` | 64 |
| `position`, `layoutOrder` | | |

Returns `{ root, icon, amount, set(icon, amount?), setKind(kind) }`. v3.6 (quests.png): Ink (4.8% of the side), the colored frame lit top to bottom (3.9%), a 1 pt Ink line, a flat dark face, and a soft glow of the frame color outside (two strokes, 4 and 8 pt). `setKind` repaints frame, face and glow.

```lua
local chip = RewardChip.new(rewards, { name = "Gold", kind = "gold", icon = "gold", amount = Widgets.formatShort(50) })
chip.set("gift", "x1"); chip.setKind("item")
```

## 9. CurrencyBar (was CurrencyPill)

`CurrencyBar.new(parent: Instance?, opts: CurrencyBar.Options): CurrencyBar.CurrencyBar`

A big coin (64 pt, about 1.3× the 48 pt bar) over the left end of a dark bar with **no outline and no rounded ends** that fades from 35% transparent at the coin to fully transparent at the right. The number is 38 pt Montserrat Black in pale gold (`Theme.Arcade.CurrencyText`) with a thick Ink stroke.

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `position`, `anchor` | `UDim2?`, `Vector2?` | |
| `icon` | `string?` | `"gold"` (the code-drawn coin until `AssetIds.Icons.gold` is set) |
| `value` | `number?` | 0 |
| `width` | `number?` | 220, the bar without the coin overhang. Long numbers shrink to fit. |

Returns `{ root, body, coin, label, set(n), countTo(n), value() }`. Numbers use the short format (`Widgets.formatShort`). `countTo` counts up and pops the coin, or sets the value at once with Reduced Motion.
`CurrencyPill.new` still exists with the same options and fields (it returns a CurrencyBar), so old screens keep working; new code requires `CurrencyBar`.

```lua
local gold = CurrencyBar.new(canvas, { name = "Gold", position = UDim2.new(0, 16, 1, -16), anchor = Vector2.new(0, 1) })
gold.countTo(profile.gold)
```

## 10. StageTrack

`StageTrack.new(parent: Instance?, opts: StageTrack.Options): StageTrack.StageTrack`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `position` | `UDim2?` | anchored at its top center |
| `icons` | `{ string }?` | `{ "room", "room", "room" }` (prev, current, next) |

Nodes are square tiles (v3, no UICorner) with square dots between them. Returns `{ root, set(current, total?), setIcons(prev, current, next), fit(maxWidth) -> width }`. `fit` squeezes the track into a band: it drops the dots when the full track is too wide, then scales down (never below the 18 pt number floor), and returns the width it now takes; the HUD centers it in the band between the Health bar and the top-right row with that width and re-fits after every `set` (the first and last steps hide a node). `total = nil` makes the track endless (Prism Climb floors). Step 1 hides the left node and the last step hides the right one. The big node pops when the step changes.

```lua
local rooms = StageTrack.new(canvas, { name = "Rooms", position = UDim2.new(0.5, 0, 0, 12) })
rooms.set(roomIndex, roomCount)
rooms.setIcons("room", if isBossRoom then "boss" else "room", "room")
```

## 11. BossBar

`BossBar.new(parent: Instance?, opts: BossBar.Options): BossBar.BossBar`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `position` | `UDim2?` | anchored at its top center |
| `width` | `number?` | 440 |
| `portrait` | `string?` | `"boss"` |
| `title` | `string?` | red line under the bar ("BOSS FIGHT!"). `nil` hides it. |

The bar is square with a flat striped fill (no gloss band) and the portrait is a square red tile (v3). The boss name takes the whole bar; the Health text sits under the bar on the right of the title row, the title ("BOSS FIGHT!") on its left, so long names fit the 260 pt phone width. Returns `{ root, bar (Widgets.Bar), portrait, nameLabel, hpLabel, title, set(name, fraction, hpText), setTitle, setPortrait, setWidth(width) }`. `setWidth` changes the bar's width (the portrait overhang comes on top); the HUD fits it between the Health bar and the top-right row on phones (260 to 440 pt). During a boss, show the BossBar and hide the StageTrack.

```lua
local boss = BossBar.new(canvas, { name = "Boss", position = UDim2.new(0.5, 0, 0, 12), title = Text.get("bossFight") })
boss.set(Text.tr(def.name), hp / maxHp, Widgets.formatShort(hp) .. " HP")
```

## 11a. ItemSlot

`ItemSlot.new(parent: Instance?, opts: ItemSlot.Options): ItemSlot.ItemSlot`

The Bag / gear slot (UI_STYLE §4, §6), like backpack.png (v3.1): a dark vertical-gradient face (`SlotFill` at the top, `UI.Arcade.slot.faceShade` × it at the bottom; a multiply, so the state setters still recolor it) inside a thick rarity-colored border of about 7% of the slot's side (`slot.borderRatio`, at least `borderMinPx` 4; 5 pt on a 76 pt cell; re-fit when the caller resizes the slot) inside a 3.5 pt Ink edge (`slot.inkPx`). The icon sits centered a little high (62% of the face). The stroked caption (Montserrat ExtraBold, `slot.captionPx`) sits inside the face just above the bottom border, like the reference's "x3 Gold"; it may run under the side borders so "▲1.2k" fits a 56 pt phone cell. The top-right marker ("x2", "🔒") is big (`slot.markerPx` 24). The rarity shape marker sits top-left. Square corners, no light band or inner outline (v3).

The rarity marker is drawn, not text (v3): `Widgets.rarityMarker` makes about 8 pt shapes (`UI.Arcade.slot.rarityPx`): nothing for Common, one dot for Uncommon, two stacked dots for Rare and a diamond for Legendary, each white with an Ink edge. It sits on the Ink edge and rarity border at the top-left corner, outside the icon's box (66% of the face, centered), so it never covers the icon at any slot size, 56 pt phone cells included.

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `size` | `number?` | 96 (`UI.Arcade.slot.size`), never below 56 |
| `position`, `layoutOrder` | `UDim2?`, `number?` | |

Returns `{ button, face, border, icon, caption, marker, rarityMarker (Widgets.RarityMarker: frame, set(rarity)), badge, setItem, setEmpty, setLocked, setCaption, setMarker, setSelected, state }`:
- `setItem(icon, rarity, caption?, captionColor?)`: an item. Use the compact `Theme.deltaShort(delta)` ("▲42", "▼7", "▲1.2k") for slot captions; it returns `(text, color)`, so `slot.setItem(icon, rarity, Theme.deltaShort(d))` works. `Theme.deltaText` ("▲ +42") stays for wide lines such as the compare card.
- `setEmpty(slotIcon, caption?)`: an empty gear slot. Grey frame, faded slot icon (`Glyphs.slotKey("Helmet")`), grey caption (the slot name from `UI/Text`). On phones the caption is hidden: the faded icon already names the slot.
- `setLocked(reason?)`: dark grey with a lock icon and the reason (`"Lv 20"`, from `UI/Text`).
- `setMarker(text?)`: top-right `"x2"` or `"🔒"` (a locked-from-selling item).
- `setSelected(on, color?)`: white (default) or yellow (`Theme.Arcade.Highlight`) inner frame.
- `badge`: hidden `!` badge for a new item.

The whole slot is the button (press darkens and scales to 96%, hover brightens, gamepad focus turns the edge cyan). Pool slots: build 30 once and re-set them.

```lua
local slot = ItemSlot.new(grid, { name = "Bag" .. i, layoutOrder = i })
slot.setItem(Glyphs.SlotIcon[item.slot], item.rarity, Theme.deltaShort(powerDelta))
trove:Connect(slot.button.Activated, function() openCompare(i) end)
```

For the Bag composition (UI_STYLE §6) use `Widgets.inset(parent, name, size, position, "blue")` for the gear panel and `Widgets.inset(...)` (dark) for the grid well.

## 11b. ActionButton

`ActionButton.new(parent: Instance?, opts: ActionButton.Options): ActionButton.ActionButton`

The HUD's square combat button (UI_STYLE §4, §5 runs): `Widgets.toyButton` square tile (one flat gradient face in one Ink outline, no lip, gloss or shadow), the icon centered, an optional key chip above it, the cooldown as a dark overlay draining top to bottom with big stroked seconds, and a lock overlay.

| Option | Type | Default |
|---|---|---|
| `name`, `icon` | `string` | required. `icon` from `Glyphs.skillIcon(heroId, slot)`. |
| `size` | `number` | required (`UI.TouchButtons.attack` 90, `skill`/`dodge` 64). Never below 56. |
| `position`, `anchor` | `UDim2?`, `Vector2?` | |
| `variant` | `string?` | `"blue"`. Attack = `"yellow"`, skills = `"blue"`. Locked paints grey by itself. |
| `key` | `string?` | key chip text (`Glyphs.keyFor(slot, kind)`); nil = no chip (touch) |
| `bigNumberBelow` | `number?` | show the stroked seconds only while fewer than this remain (the HUD passes `UI.Cooldown.bigNumberBelow`); nil = always while cooling. The drain always shows. |

Returns `{ toy, button, icon, drain, cooldownLabel, keyChip, keyLabel, lock, lockText, badge, setCooldown(remaining, total), setLocked(locked, reason?, keepInteractable?), setOpacity(alpha), setKey(text?), setIcon(icon), setVariant(v), isLocked() }`.
- `setCooldown` may run every frame: the drain is quantized to 1/200 and skips unchanged writes, and the seconds text is only written when the shown second changes, so a cooling or idle button allocates nothing. `remaining <= 0` hides the overlay.
- `setLocked(true, reason)` paints grey, shows the lock and reason and sets `Interactable = false`. `setLocked(true, reason, true)` shows the same look but keeps the button interactable (the HUD lets a tap on a locked skill explain itself). `isLocked()` is true either way; touch code that reads `InputBegan` should check it.
- `setOpacity(alpha)` applies the Settings "Button look" opacity to every kit part (face, outline, icon, drain, seconds, lock and its text). Your own extras (pips, chips) you fade yourself.
- `toy.setPressed(on)` drives the pressed look from InputController, as before.
- Extra pips (dodge charges, uses, stars) go on `button` at ZIndex 6+ as small squares (no UICorner), never circles.

```lua
local skill = ActionButton.new(canvas, { name = "skill1", icon = Glyphs.skillIcon(heroId, "skill1"), size = 64,
	position = UDim2.new(1, -200, 1, -90), key = Glyphs.keyFor("skill1", inputKind) })
skill.setCooldown(cd.remaining, cd.total)
```

## 12. Widgets (old API restyled, plus new helpers)

The old functions keep their signatures and now draw the Arcade look:
- `toyButton` (v3.2): one face filling the button, a vertical gradient inside one Ink outline, square corners, with the painted bottom band (§19a); no offset lip, outer shadow or gloss. Press darkens and scales to 96%, hover brightens (`Widgets.feedback`); `setPressed(on)` drives the same look (InputController). `round` means nothing now. The `ToyButton` type keeps `base` as an invisible, empty frame for old callers, plus `gradient`, `setVariant(name)` and `setFlat(outlinePx)` (now only sets the outline width; the window's X uses `UI.Arcade.outlinePx`).
- `panel`: slate gradient, very faint stripes, 3 pt Ink outline, square.
- `sweep(parent, color, transparency)`: same API, a square dark overlay that drains from the top down (`set(fraction)`, 1 = fully covered).
- `icon`: `"gold"` / `"coin"` without an uploaded image draw the code-built coin (`Widgets.coin`) instead of the emoji, everywhere (price rows, cards, chips).
- `bar` (Health, XP, BossBar): square dark trough with a flat striped fill (no shine band).
- `windowChrome`: square blue striped banner with the painted bottom band (v3.2) and the Ink line under it (no bevel or inner light edge); it repaints on a color-blind change. `cornerPx` is ignored.
- `stroke`: `LineJoinMode.Miter`, so outlines keep square corners.
- `keyChip`: a dark chip.
- `label`: the stroke follows UI_STYLE §3.

New helpers:

| Function | Use |
|---|---|
| `Widgets.cornerPx(parent, px)` | fixed-pixel corner (not used by the kit since v3; square is the rule) |
| `Widgets.feedback(button, face, scaler, tintZ) -> Feedback` | v3 press/hover look for a flat face: a `Tint` frame on `face` at `tintZ` darkens it while pressed (`UI.Arcade.pressDarken`) and brightens it on hover (`hoverBrighten`); `scaler` (a UIScale) goes to `pressScale` 0.96 while pressed (not with Reduced Motion). Gamepad/keyboard activation shows a brief press. Returns `{ tint, setPressed, setHover, flash }`. Used by toyButton, IconTile and ItemSlot. |
| `Widgets.rarityMarker(parent, rarity, px) -> RarityMarker` | v3 drawn rarity shape (dot / two dots / diamond, white with an Ink edge, about `px` = 8): `{ frame, set(rarity) }`; Common hides it. The caller places `frame`. |
| `Widgets.outline(parent, small?)` | Ink outline (3 pt, or 2.5 pt when `small`; v3.1) |
| `Widgets.fill(surface, pair) -> UIGradient` | exact Top→Bottom gradient (the surface turns white) |
| `Widgets.stripes(parent, transparency?, cornerPx?, style?) -> Frame` | v3.6: `style = { pitchPx?, duty? }` sets the pitch and the line share per call; the default is the banners' thin lines (`UI.Arcade.stripePitchPx` 22, `stripeDuty` 0.28), `Widgets.SoftStripes` the wide soft bands of cards and rows (28 pt, 0.5). Fine, faint 45° stripe overlay at ZIndex 0 (v3): a `ClipsDescendants` frame covering the parent, holding a grid of square tiles, each with one 45° UIGradient of 4 hard-edged stripes (16 keypoints; a NumberSequence holds at most 20). An even stripe count per tile makes the bands run on seamlessly across tiles. The pitch is `UI.Arcade.stripePitchPx` 10 pt (v3.1); the default transparency `stripeTransparency` 0.965 is for window bodies and slate, `stripeTransparencyBright` 0.94 for banners, cards and rows; tile sides are whole screen pixels. The grid is sized from the overlay's AbsoluteSize, rebuilt only when it changes (no per-frame work) and pooled (a resize reuses and hides tiles). An area that would need more than `UI.Arcade.stripeTileBudget` (256) tiles widens the pitch a little instead. `cornerPx` is ignored. Use it on windows, banners, cards and tiles. |
| `Widgets.icon(parent, name, icon, px, size?, position?) -> IconView` | an icon slot: image if `AssetIds.Icons[key] ~= 0`, emoji otherwise. `view.set(newIcon)` changes it. |
| `Widgets.iconContent(key) -> string?` | the asset content for a key, or nil |
| `Widgets.onRepaint(root, fn) -> stop` | re-run `fn` on a color-blind change until `root` is destroyed |
| `Widgets.onReducedMotionChanged(fn) -> stop` | react to the Reduced Motion setting |
| `Widgets.glow(target, color?) -> stop` | the "press this" pulse. It takes over the target's Border `UIStroke` (the Ink outline; Roblox draws one per object), tweens it and restores it on `stop()`; it adds its own ring only when the target has none. It follows Reduced Motion live. |
| `Widgets.formatShort(n)` / `formatGrouped(n)` / `formatTime(s)` | "1.2K" / "1,768" / "07:05" (short in-run clocks only: party countdown, Climb floor; no hour form, no countdowns) |
| `Widgets.goldRich(prefix, value?)` | RichText "prefix **value**" with the value in GoldText (banner status lines such as the Gold balance) |
| `Widgets.escape(text)` | RichText escaping |
| `Widgets.coin(parent, name, size) -> Frame` | the code-drawn round coin (v2) |
| `Widgets.inset(parent, name, size, position?, tone?) -> Frame` | dark inset well (Bag grid), or `tone = "blue"` for the measured gear panel (v3.6, backpack.png: Ink outline, a face lighter in the middle behind the hero, a 3 pt blue-grey rim and a 4 pt light strip at ZIndex 3, no stripes; the Bag's gear panel, the Hero screen's stage, Inspect) |
| `Widgets.rim(parent, px, color?, insetPx?, topPx?) -> (Frame, UIStroke)` | v3.6: a solid mitred rim `px` wide just inside the parent's edge (`insetPx` further in, `topPx` lower, under a banner). The rims of CardFace, InfoPanel and WindowBody. |
| `Widgets.sideShade(parent, curve, bands, zIndex)` | v3.6: the darker sides of a card face (black strips with a horizontal opacity curve per band). |

Theme gained `Theme.Arcade` (single colors), `Theme.variant(name)`, `Theme.card(name)`, `Theme.sequence(pair)` and `Theme.strokeFor(px, title)`. `Theme.Ink`, `Panel`, `Header` and `Pill` now hold the Arcade values. The world still uses `Palette.Ink`.
`Scale` gained `Scale.isPhone()` and `Scale.canvasPoints(canvas)`.
v2: `Theme.TitleFont` / `Theme.NumberFont` / `Theme.WorldFont` are Montserrat Black, `Theme.BodyFont` Montserrat Bold. `Theme.deltaShort(delta)` is the compact slot caption ("▲42"). `Theme.Arcade` gained `CurrencyText`, `CurrencyBar`, `SlotFill`, `SlotEmpty`, `SlotLocked`, `Inset`, `InsetBlueTop/Bottom`, `CoinTop/Bottom/Rim` (v3 removed `ActionLip`: there is no lip). `Glyphs` gained the icon keys `coin`, `weapon`, `helmet`, `armor`, `gloves`, `boots`, `charm` (each with an `AssetIds.Icons` slot) and `Glyphs.slotKey("Helmet") -> "helmet"`.

## 13. Visual check in Studio

Set `game.Players.LocalPlayer:SetAttribute("UIGallery", true)` in the command bar during Play Solo. `UIGalleryController` then shows every component and variant on one screen (v2 adds ItemSlot in every rarity and state, the inset panels, the coin and all five ActionButtons with a looping demo cooldown and a locked one; v3 adds a held pressed button and a striped slate panel, and the slots show the drawn rarity markers), including a button that opens a sample Window, a color-blind preset cycler and a Reduced Motion toggle. Set the attribute to false to remove it. The gallery never builds outside Studio.

## 14. Text keys

All screen words are in `UI/Text` now; never add an English fallback in a controller. The Arcade keys include
`claim` ("CLAIM!"), `claimAll` ("CLAIM ALL"), `claimed` ("CLAIMED!"), `open` ("OPEN!"), `ready` ("Ready!"), `bossFight` ("BOSS FIGHT!"), `dayN` ("Day %d"), `goldAmount` ("%s Gold"), the HUD tile words (`forge`, `goals`, `party`, `shop`, `gifts`, `ranks`) and the window titles (`welcomeGifts`, `dailyGoals`, `prismClimb`), and the v2 review keys `locked`, `tabBag`, `tabStash`, `emptySlot`, `founder`, `supporter`, `partyLeaveAsk`, `legendaryMoment`, `leave`, `stay`, `tryAgain`. The Studio gallery takes its sample words from these keys too.

## 15. ConfirmDialog

`ConfirmDialog.new(canvas: Frame, trove: Trove.Trove): ConfirmDialog.Dialog` — one modal card per screen, reused: `show(request, onYes)`, `hide()`, `isOpen()`, `yesButton()`. `request.yesVariant` picks the yes button's ArcadeButton variant. v3.6: it is a small window built from the kit (WindowBody, the banner, CloseButton, an InfoPanel for the detail line); its old panel helpers (`body`, `infoBox`, `valueBox`, `plate`, `rowRim` and the text colors) moved into the kit modules of §19b.

## 16. HUD layering

Always-on HUD guis stay below every menu window: HUD 5, Minimap 6, Quick Chat 8. Menus use DisplayOrder 12 to 14, the HUD overlay (toasts, travel) 15, the party invite 16, the run's Leave confirm (SettingsController) 17 and the Tutorial 20. The top-right row (Gift, gear, Ranks in the hub; Leave, gear in runs) has one owner, `HUDController`; `HUDController.getTileButton(id)` returns a shown tile's button for tutorial pointers.

## 17. v2 migration notes for screen restylers

- **HUD action buttons:** done. The HUD builds them with `ActionButton.new` and drives them only through `setCooldown`, `setLocked(..., true)` and `setOpacity`. The touch cluster's positions come from `Shared/Logic/TouchLayout` (a test keeps every pair of square buttons at least 10 pt apart at every Settings size).
- **Gold:** `CurrencyPill.new` already draws the CurrencyBar. Switch the require to `CurrencyBar` when you touch the file.
- **Bag / Stash:** build the gear and grid slots from `ItemSlot`, the panels from `Widgets.inset`.
- **Body sizes:** compute from `menu.body.AbsoluteSize` or `menu.headerPx()`, since the banner is lower on phones.
- **Round leftovers:** search your files for `Widgets.corner(` with `0.5` and keep it only for the `!` badge, coins, the level disc and tiny dots/pips that are not buttons.

## 18. v3 migration notes (owner review: square, flat, thin stripes)

- **Corners:** every `Widgets.cornerPx` call and every local `UICorner` on boxes is gone from `src/client/UI` and `src/client/Controllers` (world billboard health bars in `EntityRenderer` included). Round stays only on the `!` badge, coins, the level disc, the minimap's dots and the tutorial's thumbstick ring.
- **Lips and shadows:** `Widgets.gloss` is removed (the toast called it), and so are the button lip, the window bevel, the banner's bottom strip, the bar/progress shine bands, the ItemSlot light band and inner outline, and the Tabs' active ring. `Theme.BasePx`, `Theme.PressDropPx`, `Theme.PressBounce`, `UI.ButtonBasePx`, `UI.PressDropPx`, `UI.PressBounce`, `UI.Arcade.hoverGrow` and `UI.Arcade.glossTransparency` are gone; the new tokens are `UI.Arcade.pressScale`, `pressDarken`, `hoverBrighten` and `pressFlashSeconds`.
- **Bag compare card:** on PC and tablets it covers the gear panel (it compares against the worn gear), so the item grid always stays visible; full-screen phone windows keep the overlay on the grid.

## 19. v3.1 notes (side-by-side check against the references)

- **Weights:** `UI.Arcade.outlinePx` 3 (panels, windows, the banner and its X), `outlineSmallPx` 2.5 (buttons, chips, badges). Titles, buttons and numbers are Montserrat ExtraBold with a 6% stroke (min 1.5 px).
- **Stripes:** 10 pt pitch; 0.94 on cards, rows and banners, 0.965 on window bodies. The tile budget stays 256, so only very large areas (whole window bodies) widen the pitch.
- **New tokens:** `Palette.Arcade.CardRowTop/Bottom` (`Theme.card("row")`), `HudTileTop/Bottom`, `UI.Arcade.tile.hudTransparency`, `UI.Arcade.slot.borderRatio`, `borderMinPx`, `inkPx`, `faceShade`; `slot.captionPx` 18, `slot.markerPx` 24. `SlotFill` is lighter (`#2C313B`) because the face now shades down to near black.
- **Screens:** Daily Goals rows use `Theme.card("row")`. The HUD's tiles use `style = "hud"`, the hub dock `style = "bare"` (Adventure! stays a yellow ArcadeButton). Window titles are mixed case (`bagTitle` "Bag", `forgeTitle` "Forge", the Map's `actMap` / `roomMap`). The Bag's Worn line takes all the room left in the stats box: the full line when 4 lines fit, else the short `wornShort` form, truncated with "…" rather than clipped. The Leaderboard's "you" frame is drawn on the row's outline like RewardCard's highlight.

## 19a. v3.2: the bottom band (owner review, `banner-closeup.jpg`)

The owner wanted the references' bottom shadow back, without the old lip's extra stroke. `Widgets.toyButton` (so every ArcadeButton, Tabs tab, ActionButton, the Bag card's X and HeroCard's X) and `Widgets.windowChrome` (the window banner) paint it; the Menu's X is a toyButton, so the banner and the X share one outline and both carry the band, at the same ratio so they line up.

- **Geometry:** `Widgets.band(face, zIndex) -> Band { frame, line, paint(Theme.Band) }`. The band is a frame inside the face, anchored to its bottom, `UI.Arcade.bandRatio` (0.18) of the face's height (scale-sized, so it follows resizes and the phone banner height). The line is `UI.Arcade.bandLinePx` (2 pt) tall on the band's top edge. No UIStroke on either, nothing outside the outline. In toyButton the band sits at ZIndex 1 inside the face: over the fill, under the press/hover tint (ZIndex 2, so a press darkens the band too and it stays visible) and the label/icons (3+). In the banner it sits at ZIndex 2, over the stripes. A toyButton label gets an 18% bottom padding (`UIPadding` named `Inset`) so it centers above the band; ArcadeButton drops that padding while a price row is shown (the price row sits over the band).
- **Colors:** `Theme.band(variant) -> { band, line }` reads `Palette.Arcade.<Key>Band` / `<Key>BandLine` (Key = Green, Yellow, Grey, Close for `red`, Banner for `blue` and the window banner) with the color-blind swaps (`ArcadeGreenBand`, `ArcadeGreenBandLine` in the protanopia / deuteranopia presets). `Theme.bandFor(color)` derives a pair for tint-mode buttons (`setColor`): band = the color darkened 45%, line = 45% toward white.
- **API:** `ToyButton.band` is the Band; `toy.setVariant` and the color-blind repaint repaint it. ActionButton's `setOpacity` fades it with the face.


## 19b. v3.6: one measured kit (UI_STYLE §1.13)

Three screen groups had measured the references separately and kept local copies (ConfirmDialog's panel helpers, the `Look` helpers in Map / Party / Settings / HeroPicker / Spark, `skinCard` / `cardEdges` in Welcome Gifts and Shop, the row code in Daily and Leaderboard) and three token blocks (`DialogPanels`, `MenuScreens`, `ScreenCards`). They are gone: the values were re-measured and live in one block per concept, `Palette.Arcade.<Concept>` (colors) and `UI.Arcade.<Concept>` (metrics): `CardFaces`, `Row`, `InfoPanel`, `ValueBox`, `Plate`, `Chip`, `Bar`, `WindowBody`, `GearPanel`. `Palette.Arcade.Highlight` is the measured `#FFF27A` (cards, the Leaderboard's "you" row and every selection ring). `CardRowTop/Bottom` and `Theme.card("row")` are gone (use ListRow or `Theme.cardFace("row")`).

New modules (all in `src/client/UI/`, content at ZIndex 3+):

| Module | API | Look |
|---|---|---|
| `CardFace` | `CardFace.apply(frame, variant?, kind?: "card" \| "row", dimZ?) -> { gradient, rim, dim, setVariant(v), setDim(on), variant() }`; `CardFace.highlight(frame, zIndex?) -> Frame`; `CardFace.highlightReach` | The card / row anatomy on any frame: the face stops, soft stripes (ZIndex 0), darker sides (cards) or ends (rows) and the dark bottom band (1), the light rim (2), the claimed dim (`dimZ`, default 10, hidden). Repaints on a color-blind change. Used by RewardCard, ListRow, the Map's Floor picker, the Bag compare card (purple, slate for worn gear) and HeroCard (red). |
| `ListRow` | `ListRow.new(parent, { name, size, position?, variant?, layoutOrder? })`, `ListRow.apply(frame, variant?) -> { root, face, dim, setVariant, setDim, setHighlight }` | A quests.png row: 4 pt Ink, the even blue face with darker ends, a 3 pt `#5F78BF` rim, a 3 pt dark band, soft stripes; claimed dim 0.57 over the content (put a "✓ CLAIMED!" label at ZIndex 11). `variant` green / purple / red / slate paints the card colors on the row (Leaderboard). `setHighlight` adds the "you" frame. Daily Goals, Leaderboard, Party, Settings, the Forge list and Inspect's gear list. |
| `InfoPanel` | `InfoPanel.new(parent, name, size, position?, topPx?) -> Frame`, `InfoPanel.apply(frame, topPx?)`, `InfoPanel.rimFor(heightPt)`, `InfoPanel.TextGold`, `TextGreen`, `TextGreenHex`, `Bottom` | prestige.png's inner panel: Ink, a grey `#747A7E` rim (3 pt; 6 pt from 100 pt tall, re-checked on resize), a dark face falling fast over its top quarter, no stripes. `topPx` starts the rim under a banner (Lumi's bubble). |
| `ValueBox` | `ValueBox.new(parent, name, size, position?, small?) -> Frame`, `ValueBox.apply(frame, small?)`, `ValueBox.textRatio` | "146 Souls": Ink, a flat `#1D2022` face, a 3 pt rim lit from the top (1 pt of face above the top edge). Forge's Power, Shop's look rows, Leaderboard's rank chip. |
| `NamePlate` | `NamePlate.new(parent, { name, size, position?, heightPx?, caption? }) -> { root, caption, name, setText(caption?, name) }`, `NamePlate.apply(frame)`, `NamePlate.Caption` | backpack.png's "LEADER / Necromancer" plate: small Ink outline, a 4 pt `#50565A` top rim, a dark gradient, a grey caption without a stroke over a big stroked name. Hero screen, Inspect, the Bag. |
| `WindowBody` | `WindowBody.apply(panel, topPx?) -> { rim, setTop(px) }`; `WindowBody.pad`, `gap`, `bottomPad`, `buttonH` | prestige.png's window body: Ink outline, a 4 pt `#585D61` rim starting under the banner, a `#232628`→`#1D2020` face, the faint window stripes. Every Menu window (so windows and dialogs match), ConfirmDialog, the Party invite card and the hub's station markers. |

Changed: `RewardCard` (§3), `RewardChip` (§8), `ProgressBar` (§7), `Menu` (its body is WindowBody; `setHeader` moves the rim with the banner), `Widgets.stripes` / `inset` / `rim` / `sideShade` (§12), `Theme.cardFace`, `Theme.faceKey`, `Theme.stops`, `Theme.hex`, `Theme.greenSwapped`.

Layout rules (v3.6 fixes): a highlighted card keeps `CardFace.highlightReach` (10 pt) of room inside any ScrollingFrame or holder on every side, and neighbouring cards are at least `highlightReach + outlinePx + 2` apart (`2 × highlightReach` when two can be highlighted at once, Welcome Gifts). Windows stay at most 650 pt tall so they fit a 1600 × 900 PC screen under the Roblox top bar; content that is taller scrolls (`AutomaticCanvasSize`, with padding for the last item's outline).
