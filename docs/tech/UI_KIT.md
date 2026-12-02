# UI Kit: "Chunky Arcade"

> Status: v1 (2026-12-02). The code side of `docs/tech/UI_STYLE.md`. Screen restylers work from this page only.
> All files live in `src/client/UI/`. Require them like the other UI modules: `local UIFolder = script.Parent.Parent:WaitForChild("UI")`, then `require(UIFolder.ArcadeButton)`.

## 0. Rules for every screen

- **Words** come from `UI/Text` (`Text.get`, `Text.f`, `Text.tr`). Components never contain player-facing words. Callers pass every label, footer and title. Symbols (`!`, `?`, `✓`, `x5`) are fine.
- **Icons** are a `Glyphs` key (`"gold"`, `"bag"`, `"hero"`, ...) or a literal emoji. Each key has a slot in `Assets/AssetIds.Icons` (0 = show the emoji). An uploaded image replaces the emoji with no code change.
- **Sizes** are phone points from `Config/UI.Arcade`. Touch targets stay at 56 pt or more. Text never goes below `UI.MinTextPx`: `Widgets.label` applies the floor to `TextSize`, and `Widgets.fit` never lets `TextScaled` shrink below it either (what still does not fit is truncated with "…"). Emoji icons (`Widgets.icon`) are pictures and may shrink further.
- **Colors** come from `Theme` only: `Theme.variant(name)` for buttons, tabs and bars (`green`, `yellow`, `grey`, `red`, `blue`), `Theme.card(name)` for cards (`green`, `purple`, `red`, `slate`), and `Theme.Arcade.*` for single colors (Ink, GoldText, Highlight, Badge, Trough, ...). Never cache a `Theme.variant` pair across a color-blind change. Every kit component repaints itself through `Widgets.onRepaint`.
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
- `setStatus(prefix: string?, value: string?)`: for example "Next in" plus "18h 26m". The value is drawn in GoldText. `setStatus(nil)` hides the line.
- `setIcon(icon: string?)`: `nil` removes the icon.

Unchanged: `body`, `title`, `closeToy` (now a red square X flush right), `open`, `close`, `isOpen`, `isCompact`, `onClosed`, `onLayout`, `openTrove`. Phones get a full-screen window (`UI.Arcade.window.phoneMargin` = 0) inside the CoreUISafeInsets canvas. A PC screen that is too small keeps an 8 pt edge.

```lua
menu = Menu.new({ name = "Daily", title = Text.get("dailyGoals"), displayOrder = 20,
	width = 820, height = 560, controller = controller, icon = "board" }, trove)
menu.setStatus(Text.get("newGoalsIn"), Widgets.formatTime(secondsLeft))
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
| `round` | `boolean?` | false. Makes a circle (HUD action buttons). |
| `badge` | `boolean?` | false. Starts with the `!` badge shown. |

Returns `{ toy, button, label, badge, setVariant, setText, setPrice, setEnabled, isEnabled, setIcon }`. `toy` is the underlying `Widgets.ToyButton` (face, base, stroke, setPressed). `setEnabled(false)` paints the button grey and sets `Interactable = false`, so `Activated` does not fire while it is disabled.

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
| `highlight` | `boolean?` | yellow frame ("today", "next", "best") |
| `cornerChip` | `string?` | small dark chip in the top-right corner (for example `"?"`) |

Returns `{ root, hit, label, icon, subtitle, footer, claim, badge, setVariant, setLabel, setIcon, setSubtitle, setFooter, setHighlight, setCornerChip }`.
- The footer (and the CLAIM! button) is `UI.Arcade.card.footerH` = 56 pt. The icon fills the band between the top label and the subtitle / footer, so a short card never stacks the icon over its text; when even that band is under ~48 pt, the subtitle tucks into the icon's bottom-right corner. Cards need about 150 pt of height to look right.
- `setFooter(kind, text?)` takes `kind` from `RewardCard.Footer`: `"none"`, `"label"` (Day 3), `"timer"` (text drawn in gold), `"claim"` (shows `claim`, a green ArcadeButton with `text`) or `"claimed"` (dim overlay plus `"✓ " .. text`).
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
| `label` | `string?` | stroked label over the bottom edge. It may overhang the tile up to 1.4x its width (like the references) so long translations stay at the text floor. |
| `size` | `number?` | `UI.Arcade.tile.size` (92). Never below 56. |
| `position` | `UDim2?` | |
| `timer` | `string?` | small line above the tile ("26:05", "Ready!"). Leave about 20 pt above the tile for it. |
| `badge` | `boolean?` | false |
| `layoutOrder` | `number?` | 0 |

Returns `{ button, face, icon, label, timer, badge, setIcon, setLabel, setTimer(text?, gold?), setDim(bool), setVariant(name?) }`. `setVariant` paints the face with a `Theme.variant` (`"red"` for the HUD's Leave tile; `nil` = slate) and repaints on a color-blind change. The tile grows on hover (PC) and pops on tap.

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

Returns `{ root, buttons: {[id]: ArcadeButton}, select(id), selected(), onChanged(fn) -> unsubscribe, setBadge(id, on), setText(id, text) }`. The active tab is green and the others are grey; the active one also wears a thick white ring (a shape cue for the color-blind presets, where "green" is a light teal). `select` fires `onChanged` only when the tab actually changes.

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

Returns `{ root, fill, text, set(current, max, text?), setFraction(f, text?), setVariant }`. `set` writes "1,768/2,500" by default. The fill eases to its new width, or jumps there with Reduced Motion.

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

Returns `{ root, icon, amount, set(icon, amount?), setKind(kind) }`.

```lua
local chip = RewardChip.new(rewards, { name = "Gold", kind = "gold", icon = "gold", amount = Widgets.formatShort(50) })
chip.set("gift", "x1"); chip.setKind("item")
```

## 9. CurrencyPill

`CurrencyPill.new(parent: Instance?, opts: CurrencyPill.Options): CurrencyPill.CurrencyPill`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `position`, `anchor` | `UDim2?`, `Vector2?` | |
| `icon` | `string?` | `"gold"` |
| `value` | `number?` | 0 |
| `width` | `number?` | 170. Long numbers shrink to fit. |

Returns `{ root, body, coin, label, set(n), countTo(n), value() }`. Numbers use the short format (`Widgets.formatShort`). `countTo` counts up and pops the coin, or sets the value at once with Reduced Motion.

```lua
local gold = CurrencyPill.new(canvas, { name = "Gold", position = UDim2.new(0, 16, 1, -16), anchor = Vector2.new(0, 1) })
gold.countTo(profile.gold)
```

## 10. StageTrack

`StageTrack.new(parent: Instance?, opts: StageTrack.Options): StageTrack.StageTrack`

| Option | Type | Default |
|---|---|---|
| `name` | `string` | required |
| `position` | `UDim2?` | anchored at its top center |
| `icons` | `{ string }?` | `{ "room", "room", "room" }` (prev, current, next) |

Returns `{ root, set(current, total?), setIcons(prev, current, next) }`. `total = nil` makes the track endless (Prism Climb floors). Step 1 hides the left node and the last step hides the right one. The big node pops when the step changes.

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

Returns `{ root, bar (Widgets.Bar), portrait, nameLabel, hpLabel, title, set(name, fraction, hpText), setTitle, setPortrait, setWidth(width) }`. `setWidth` changes the bar's width (the portrait overhang comes on top); the HUD fits it between the Health bar and the top-right row on phones (260 to 440 pt). During a boss, show the BossBar and hide the StageTrack.

```lua
local boss = BossBar.new(canvas, { name = "Boss", position = UDim2.new(0.5, 0, 0, 12), title = Text.get("bossFight") })
boss.set(Text.tr(def.name), hp / maxHp, Widgets.formatShort(hp) .. " HP")
```

## 12. Widgets (old API restyled, plus new helpers)

The old functions keep their signatures and now draw the Arcade look:
- `toyButton`: 10 pt corner, gloss, 5 pt lip, hover grow. The `ToyButton` type gains `gradient` and `setVariant(name)`.
- `panel`: slate gradient, stripes, 4 pt Ink outline, 10 pt corner.
- `windowChrome`: blue striped banner. The banner and its squared-off bottom strip repaint on a color-blind change, and the stripes run over the strip to the banner's bottom edge.
- `bar`: dark trough with a striped glossy fill.
- `keyChip`: a dark chip.
- `label`: the stroke follows UI_STYLE §3.

New helpers:

| Function | Use |
|---|---|
| `Widgets.cornerPx(parent, px)` | fixed-pixel corner |
| `Widgets.outline(parent, small?)` | Ink outline (4 pt, or 3 pt when `small`) |
| `Widgets.fill(surface, pair) -> UIGradient` | exact Top→Bottom gradient (the surface turns white) |
| `Widgets.stripes(parent, transparency?, cornerPx?) -> Frame` | 45° stripe overlay at ZIndex 0 |
| `Widgets.icon(parent, name, icon, px, size?, position?) -> IconView` | an icon slot: image if `AssetIds.Icons[key] ~= 0`, emoji otherwise. `view.set(newIcon)` changes it. |
| `Widgets.iconContent(key) -> string?` | the asset content for a key, or nil |
| `Widgets.onRepaint(root, fn) -> stop` | re-run `fn` on a color-blind change until `root` is destroyed |
| `Widgets.onReducedMotionChanged(fn) -> stop` | react to the Reduced Motion setting |
| `Widgets.glow(target, color?) -> stop` | the "press this" pulse. It takes over the target's Border `UIStroke` (the Ink outline; Roblox draws one per object), tweens it and restores it on `stop()`; it adds its own ring only when the target has none. It follows Reduced Motion live. |
| `Widgets.formatShort(n)` / `formatGrouped(n)` / `formatTime(s)` | "1.2K" / "1,768" / "07:05" or "18h 26m" |
| `Widgets.goldRich(prefix, value?)` | RichText "prefix **value**" with the value in GoldText |
| `Widgets.escape(text)` | RichText escaping |

Theme gained `Theme.Arcade` (single colors), `Theme.variant(name)`, `Theme.card(name)`, `Theme.sequence(pair)` and `Theme.strokeFor(px, title)`. `Theme.Ink`, `Panel`, `Header` and `Pill` now hold the Arcade values. The world still uses `Palette.Ink`.
`Scale` gained `Scale.isPhone()` and `Scale.canvasPoints(canvas)`.

## 13. Visual check in Studio

Set `game.Players.LocalPlayer:SetAttribute("UIGallery", true)` in the command bar during Play Solo. `UIGalleryController` then shows every component and variant on one screen, including a button that opens a sample Window, a color-blind preset cycler and a Reduced Motion toggle. Set the attribute to false to remove it. The gallery never builds outside Studio.

## 14. Text keys

All screen words are in `UI/Text` now; never add an English fallback in a controller. The Arcade keys include
`claim` ("CLAIM!"), `claimAll` ("CLAIM ALL"), `claimed` ("CLAIMED!"), `open` ("OPEN!"), `ready` ("Ready!"), `nextIn` ("Next in"), `newGoalsIn` ("New goals in"), `bossFight` ("BOSS FIGHT!"), `dayN` ("Day %d"), `goldAmount` ("%s Gold"), the HUD tile words (`forge`, `goals`, `party`, `shop`, `gifts`, `ranks`) and the window titles (`welcomeGifts`, `dailyGoals`, `prismClimb`).

## 15. ConfirmDialog

`ConfirmDialog.new(canvas: Frame, trove: Trove.Trove): ConfirmDialog.Dialog` — one modal card per screen, reused: `show(request, onYes)`, `hide()`, `isOpen()`, `yesButton()`. `request.yesVariant` picks the yes button's ArcadeButton variant.

## 16. HUD layering

Always-on HUD guis stay below every menu window: HUD 5, Minimap 6, Quick Chat 8. Menus use DisplayOrder 12 to 14, the HUD overlay (toasts, travel) 15, the party invite 16, the run's Leave confirm (SettingsController) 17 and the Tutorial 20. The top-right row (Gift, gear, Ranks in the hub; Leave, gear in runs) has one owner, `HUDController`; `HUDController.getTileButton(id)` returns a shown tile's button for tutorial pointers.
