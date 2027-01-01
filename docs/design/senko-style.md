# Senko Style 1.0

The single reference for Senko's native interface style on iOS and Android: tokens, components, the named
exceptions and the check that enforces them. Read [PRODUCT.md](../../PRODUCT.md) for behaviour and [Senko
visual style](senko-visual-style.md) for art direction. For the steps of restyling a screen and the rules for
preserving its behaviour, read [Native style system](native-style-system.md).

## What Style 1.0 is
Style 1.0 writes down the look the creator approved on 2026-10-27 (warm paper, ink, ember, Manrope chrome,
fine outlines, 40/18/48 circular actions) as one set of tokens and components shared by both apps. It is not a
redesign: where several versions of a control existed, the one closest to the approved direction won and the
others were removed. Every native screen is built from these tokens and components, and a check (see
"Enforcement") stops new UI being written outside them.

**Status.** This document is the binding rule for native UI on iOS and Android. The Project 3 clean-up moved
every in-scope screen onto the tokens and components and removed the old styles; what still keeps its own look
is marked with a named exception class.

### The five rules that decide what is inside the style
1. **Type is by role.** Text in chrome names a role from the type scale. A literal size is a violation,
   including through iOS `SenkoType.manrope(<number>, …)`. Chrome in the system font moves to Manrope. Chat
   message and input text, Markdown and code, the terminal, document and editor content, and text inside
   system alerts and system menus keep their own type.
2. **System chrome is part of the style.** System alerts and confirmation dialogs, native menus, the system
   sheet presentation and detents, system navigation and tool bars, the iOS segmented picker and inset-grouped
   lists are the platform's version of the matching component (see "System chrome that counts as the
   component"). Anything custom (a drawn bar, sheet header, menu row, picker or button style) lives in the
   style folders. Semantic system colours in custom chrome are violations: `.primary` is `ink`, `.secondary`
   is `secondary`, `.red` is `error`.
3. **Android consumes tokens through Material's roles.** `MaterialTheme.colorScheme` and
   `MaterialTheme.typography` stay the call sites for colour and type, through the role map below. Tokens
   Material has no role for (space, radius, control metrics, identity colours) use the shared names on both
   platforms.
4. **One value per token.** Every token has the same value on both platforms, except the listed platform
   metrics where a native container sets the size: `control.settingsRow.height`, `radius.settingsGroup` and
   `icon.rail`.
5. **Editors are in scope.** Editor chrome (bars, panels, buttons, sliders, dials, lists, sheets) uses the
   shared tokens and components, including Photos and Videos. Only canvas, content and engine values under
   `src/shared/<app>/ui/` stay outside. Behaviour the editor passes proved with tests (minimum canvas height
   with a panel open, pending edits landing as one undo step) must survive unchanged.

## Where things live
| What | iOS | Android |
| --- | --- | --- |
| Token values (the source of truth) | `src/shared/style/tokens.json` | same file |
| Tokens | `src/ios/SenkoStyle/Tokens/` (`SenkoColor`, `SenkoType`, `SenkoSpace`, `SenkoRadius`, `SenkoBorder`, `SenkoIconSize`, `SenkoControl`, `SenkoElevation`) | `ui/theme/SenkoTokens.kt` (same objects), `ui/theme/SenkoPalette.kt` (colours Material has no role for, read through `LocalSenkoPalette`), `ui/theme/SenkoTheme.kt` (the Material schemes) |
| Motion | `SenkoMotion` in `src/ios/SenkoShell/Motion/SenkoMotion.swift` | `SenkoMotion` in `ui/theme/SenkoMotion.kt` |
| Components | `src/ios/SenkoStyle/Components/` | `ui/components/` |
| Watch components | `src/ios/SenkoStyle/Watch/` (compiled only for watchOS) | none |
| Gallery (debug only) | `src/ios/SenkoStyle/Gallery/StyleGalleryView.swift` | `src/android/app/src/debug/java/com/usesenko/app/ui/style/` |
| Token tests | `src/ios/SenkoTests/Style/StyleTokenTests.swift` | `src/android/app/src/test/java/com/usesenko/app/ui/theme/StyleTokenTest.kt` |

Android paths are under `src/android/app/src/main/java/com/usesenko/app/`. The token tests fail when a
hand-written constant differs from `tokens.json`; there is no generator.

## Tokens
Use the token in code, never the value. Colours are light / dark.

### Colour roles
| Token | Use | Light | Dark | iOS | Android |
| --- | --- | --- | --- | --- | --- |
| `paper` | screen and sheet canvas | #F7F3E9 | #201E1A | `SenkoColor.paper` | `colorScheme.background` |
| `surface` | cards, controls, fields | #FFFCF6 | #292620 | `SenkoColor.surface` | `colorScheme.surfaceContainer` |
| `raised` | selected and pressed neutral, tracks | #EFE8DC | #35312A | `SenkoColor.raised` | `colorScheme.surfaceContainerHigh` |
| `ink` | primary text and icons | #332F27 | #F2EADF | `SenkoColor.ink` | `colorScheme.onSurface` |
| `secondary` | supporting text | #756A59 | #C0B5A6 | `SenkoColor.secondary` | `colorScheme.onSurfaceVariant` |
| `ember` | primary emphasis, primary action fill | #AA421D | #FFAB7D | `SenkoColor.ember` | `colorScheme.primary` |
| `onEmber` | text and icons on ember | #FFF8F0 | #412010 | `SenkoColor.onEmber` | `colorScheme.onPrimary` |
| `line` | borders and separators | #DED5C4 | #534A3F | `SenkoColor.line` | `colorScheme.outlineVariant` |
| `error` | errors, destructive fill | #B3261E | #F2B8B5 | `SenkoColor.error` | `colorScheme.error` |
| `onError` | text and icons on error | #FFFFFF | #601410 | `SenkoColor.onError` | `colorScheme.onError` |
| `success` | success status | #4C6B2F | #B5D194 | `SenkoColor.success` | `LocalSenkoPalette.current.success` |
| `warning` | warning status | #8A5300 | #E9C46F | `SenkoColor.warning` | `LocalSenkoPalette.current.warning` |

The Android column is `MaterialTheme.colorScheme` (the `androidRole` map in `tokens.json`). Android's Material
`surface` role is not the `surface` token; follow the map, not the name.

### Identity and overlay colours
| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `sage` | #DCE3CA | #353D2C | illustrations and specifically approved surfaces only |
| `lilac` | #E5E2EE | #383342 | same |
| `peach` | #E9D6C3 | #48372C | same |
| `sand` | #EEE4D8 | #383229 | same |
| `promo` | #F2E4D6 | #292620 | promotion and invitation cards |
| `scrim` | black 12% | black 12% | dimming behind a popup |
| `overlay` | black 72% | black 72% | dark backing for controls over media |
| `onOverlay` | #FFFFFF | #FFFFFF | text and icons on `overlay` |
| `thumb` | #FFFFFF | #FFFFFF | a drawn slider thumb, white in both appearances like the system thumb |
| `shadow` | black 12% | black 25% | shadow colour |

iOS: `SenkoColor.<name>`. Android: `LocalSenkoPalette.current.<name>`. Identity colours are not default
backgrounds; Home's tiles and working surfaces stay neutral in both appearances.

### Colour themes
A person picks a colour theme in Settings › Appearance › Theme, beside System / Light / Dark. A theme replaces
colour roles and nothing else: type, spacing, radius and components are the same in every theme. **Senko** is the
tables above and the default. The others are in `src/style/themes.json`, which the token tests on both platforms
read:

| Theme | Character | Light paper / ink / ember | Dark paper / ink / ember |
| --- | --- | --- | --- |
| Blossom | soft rose paper, berry accent | #FFF5F7 / #3A1F2B / #C2185B | #24161D / #FBE9EF / #FF9EC0 |
| Terminal | green-grey desk, one signal green | #F3F5F2 / #16201B / #0B6B34 | #0D1110 / #DCE8E1 / #4ADE80 |

A theme names `paper`, `surface`, `raised`, `ink`, `secondary`, `ember`, `onEmber`, `line`, `sage`, `lilac`,
`peach`, `sand` and `promo`. Status and overlay tokens are shared. Token names do not change with the theme: in
Terminal, `ember` is green.

- Call sites do not change. iOS: `SenkoColor.<name>` draws in `SenkoAppTheme.current` (`SenkoColor.themeHex`).
  Android: `SenkoTheme` provides the chosen theme's Material scheme and palettes (`ui/theme/SenkoAppTheme.kt`).
- A new theme: add it to `themes.json` and to both platforms, with text at 4.5:1 or better on `paper`, `surface`
  and `raised` in both appearances, and `onEmber` on `ember`.
- Content palettes with their own colours (the terminal, code syntax, media overlays), the app icon, the launch
  screen, widgets and the Watch do not follow the theme. The Senko mark in the app is drawn in `ember`, so it takes
  the theme's accent.

### Type
All roles are Manrope and scale with both the system text size and Senko's own text size (Settings ›
Appearance): on iOS through Dynamic Type and `.appFontScale()`, on Android through `sp` and the `fontScale`
that `SenkoTheme` hands to `LocalSenkoTextScale`.

| Token | Size | Weight | iOS scales with | Android Material role |
| --- | --- | --- | --- | --- |
| `display` | 28 | medium | `largeTitle` | `headlineLarge`, `displaySmall` |
| `title` | 22 | medium | `title2` | `titleLarge`, `headlineMedium`, `headlineSmall` |
| `headline` | 17 | medium | `headline` | `titleMedium` |
| `body` | 15 | regular, medium for emphasis | `body` | `bodyLarge`, `bodyMedium`; `titleSmall` and `labelLarge` are the emphasis form |
| `footnote` | 13 | regular, medium for emphasis | `footnote` | `bodySmall` |
| `caption` | 12 | regular, medium for emphasis | `caption` | `labelMedium` |
| `micro` | 11 | medium | `caption2` | `labelSmall` |

`headline` also has a plain form, 17 regular (`"plain": "regular"` in `tokens.json`), for running text that was
system body size (text editors, fields, argument values); headings keep the medium form. iOS
`.senkoType(.headline, plain: true)`; Android `SenkoType.headlinePlain` (`SenkoType.Base.headlinePlain` unscaled).

The dial readout's floor (Android `SenkoType.readoutFloor`, `micro` at 0.6) is the smallest `SenkoAdjustRuler`'s
readout shrinks to; not a role. The fit floor (`SenkoType.fitFloor`, 9) is not a role: it is the smallest size `SenkoFitText` shrinks text to (Android:
a one-line value, Videos' timecode; iOS: the Slides ribbon tile's caption), and only `SenkoFitText` and the layout
rules that size room for it read it.

iOS: `.senkoType(.body)` or `.senkoType(.footnote, emphasis: true)` on a view; `SenkoType.body.font()` where a
`Font` is needed; `SenkoType.body.uiFont(emphasis:monospacedDigits:sizeCategory:)` is its UIKit twin, for measuring a
label or a UIKit label in chrome; it follows the in-app text size unless given a size category. Its `plain:` is
`headline`'s regular form, as in SwiftUI (a UIKit message that was system body: a saved web app's load failure).
Do not write new `SenkoType.manrope(<number>, …)` calls outside the token files: a size no role has is a finding.

Fixed-width text in chrome (a path, a branch name, a commit id, a shortcut, a code identifier in a list) takes its
role's size and weight in the system's fixed-width face: iOS `.senkoMono(role, emphasis:, plain:)`, which scales
with the text size in the environment (`when: false` keeps the role's Manrope, for a field that is fixed-width only
for technical values), and `SenkoType.uiFont(monospaced: true)` for UIKit; Android the role's style with
`FontFamily.Monospace`. Code content itself (the editor, diff and conflict lines, shell commands, terminal output)
is content and keeps its own face under the Markdown and code or Terminal exception.

Android: `SenkoType.body`, and `SenkoType.emphasis(SenkoType.body)` for the medium form: composable getters
that apply `LocalSenkoTextScale` (`SenkoType.Base.body` is the unscaled style, for code outside composition).
`MaterialTheme.typography` carries the same sizes through the roles in the table, so an existing
`MaterialTheme.typography.*` call site is already on the scale. `displayLarge` and `displayMedium` also take
`display` (28). Material's weights and letter spacing stay, and each style keeps its earlier line-height ratio.
`MaterialTheme.shapes` is on the radius scale: `extraSmall` 4, `small` 8, `medium` 12, `large` 18,
`extraLarge` 24. `colorScheme.surfaceContainerHighest` is `raised`, like `surfaceContainerHigh`.

### Space, radius, border
| Space | 0 | 2 | 4 | 6 | 8 | 10 | 12 | 14 | 16 | 18 | 20 | 24 | 32 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Symbol | `SenkoSpace.s0` | `s2` | `s4` | `s6` | `s8` | `s10` | `s12` | `s14` | `s16` | `s18` | `s20` | `s24` | `SenkoSpace.s32` |

Padding and stack spacing take a step from this scale (`space.<n>` in `tokens.json`).

| Radius token | Value | Use |
| --- | --- | --- |
| `radius.none` | 0 | square |
| `radius.xs` | 4 | small marks, swatches |
| `radius.sm` | 8 | segments, small tiles |
| `radius.md` | 12 | cards, fields, banners (10 rounds up to 12) |
| `radius.lg` | 18 | large cards, mode pill |
| `radius.xl` | 24 | mode control, large panels |
| `radius.sheet` | 28 | sheets and dialogs |
| `radius.capsule` | shape | buttons, chips, badges (`Capsule()`, `CircleShape`) |
| `radius.circle` | shape | circular actions |
| `radius.settingsGroup` | Android 17 | Android Settings group corner only |

Symbols: `SenkoRadius.md` and so on, on both platforms. Capsule and circle are shapes, not numbers.

Border (`SenkoBorder`): `hairline` 0.5 for the circular action outline; `regular` 1 for cards, fields, secondary
buttons and chips; `strong` 2 for a focused field and selection.

### Opacity
`SenkoOpacity` on both platforms (a `Double` on iOS, a `Float` alpha on Android):

| Token | Value | Use |
| --- | --- | --- |
| `opacity.disabled` | 0.4 | a disabled control, field or row |
| `opacity.pressed` | 0.85 | a pressed filled action on iOS (Android shows a ripple) |
| `opacity.toneFill` | 0.15 | a badge's tone fill behind its text |
| `opacity.bannerTint` | 0.08 | the ember tint behind a banner |

### Icon sizes
| Token | Value | Use |
| --- | --- | --- |
| `icon.small` | 12 | small glyphs beside `caption` and `micro` text |
| `icon.inline` | 16 | beside footnote text, passing note |
| `icon.control` | 18 | glyph in buttons, chips, circular actions, toolbar icons, search field |
| `icon.large` | 24 | section empty state |
| `icon.display` | 32 | large glyphs in headers |
| `icon.hero` | 48 | the largest glyphs, such as an empty library |
| `icon.rail` | iOS 20 | glyph in the iPhone Duo side rail only |

iOS draws a system glyph at a token with `Image(systemName:).senkoIcon(SenkoIconSize.control)` (optional `weight:`);
glyphs do not grow with Dynamic Type, and a glyph that only inherits its label's font stays as it is.

Icons are Senko-drawn or system glyphs at 18 in controls. Use the filled form only for a selected or on state.
Senko's own actions and recommendations use the Senko mark, never sparkles.

### Control metrics
Symbols are the same on both platforms: `SenkoControl.Action.height`, `SenkoControl.Field.radius` and so on.

| Group | Tokens |
| --- | --- |
| `control.action` | `height` 48 · `compactHeight` 40, inside a 48 touch area · `paddingHorizontal` 20 · `border` 1 |
| `control.circle` | `diameter` 40 · `glyph` 18 |
| `control.hitArea` | 48 (`SenkoControl.hitArea`) |
| `control.field` | `height` 48 · `radius` 12 · `paddingHorizontal` 14 · `labelGap` 8 · `borderWidth` 1 · `borderWidthFocused` 2 |
| `control.modeControl` | `height` 58 · `radius` 24 · `pillRadius` 18 |
| `control.slider` / `control.spinner` | `touchHeight` 48 · `drawnTrack` 4 / `regular` 20 · `small` 16 · `stroke` 2 |
| `control.progressBar.height` | 4 (`SenkoControl.progressBarHeight`) |
| `control.settingsRow.height` | iOS 48, Android 60 (`SenkoControl.settingsRowHeight`) |

Every control is at least 48 tall to touch, and grows with the text size rather than clipping. These are the only
controls allowed under 48, each a documented form: the status chip, 30 high (`SenkoChip` status form, both
platforms: a status line that must not grow; on iOS the capsule is drawn 24 inside the 30 it is touched on); the popover menu row, 44 (iOS `SenkoPopoverMenuRow`, the system menu's
row); the menu field and the format sheet's field row, 44 (Android `SenkoMenuField`, `SenkoToolRow(minHeight)`);
the in-card action size (iOS `.inCard`: no minimum or hit frame inside a fixed-height rich card); and the
compact action, drawn 40 (`control.action.compactHeight`) inside a 48 touch area.

### Elevation and motion
Elevation (`SenkoElevation`): `raised` 3 for the passing note, `dialog` 6, `popup` 8, `menu` 12 with a black
35% shadow (`menuShadowAlpha`). Android reads these as dp of elevation; iOS uses them as shadow radius.

| Token | Value | iOS | Android |
| --- | --- | --- | --- |
| `motion.quick` | 120 ms: taps, toggles | `SenkoMotion.quick` | `SenkoMotion.QUICK` |
| `motion.standard` | 220 ms: selection, show and hide | `SenkoMotion.standard` | `SenkoMotion.STANDARD` |
| `motion.emphasized` | 320 ms: layout changes | `SenkoMotion.emphasized` | `SenkoMotion.EMPHASIZED` |
| `motion.entrance` | 480 ms: entrances | `SenkoMotion.entrance` | `SenkoMotion.ENTRANCE` |
| `motion.ease` | cubic-bezier(0.25, 1, 0.5, 1) | `SenkoMotion.ease(_:)` (points: `easeCurve`) | `SenkoMotion.Ease` (points: `EaseCurve`) |
| `motion.settle` | spring, response 0.35, damping 0.86 | `SenkoMotion.settle` (`settleResponse`, `settleDamping`) | `SenkoMotion.settle()`, `settleSpec(reduceMotion)` (`SETTLE_RESPONSE`, `SETTLE_DAMPING`) |
| `motion.toast.short` / `motion.toast.long` | 1600 / 4000 ms | `SenkoMotion.toastShort` / `SenkoMotion.toastLong` | `SenkoMotion.TOAST_SHORT` / `SenkoMotion.TOAST_LONG` |
| `motion.press.scale` | 0.975 (Mac 0.985): a pressed control | `SenkoMotion.pressScale` | `SenkoMotion.PRESS_SCALE` |
| `motion.swap.scale` | 0.6: the size an arriving glyph starts from | `SenkoMotion.swapScale` | `SenkoMotion.SWAP_SCALE` |
| `motion.rise` | 8: how far an arriving element travels | `SenkoMotion.rise` | `SenkoMotion.RISE` |
| `motion.stagger.step` / `motion.stagger.max` | 45 ms / 6: the gap between items of a staggered entrance; items after the sixth arrive with the sixth | `SenkoMotion.staggerStep` / `SenkoMotion.staggerMax` | `SenkoMotion.STAGGER_STEP` / `SenkoMotion.STAGGER_MAX` |
| `motion.drag.resistance` | 0.3: the fraction of finger travel applied past a drag's end stop | `SenkoMotion.dragResistance` | `SenkoMotion.DRAG_RESISTANCE` |
| `motion.loop.cycle` | 900 ms: one cycle of a steady loop (a spinner's turn, one step of marching ants) | `SenkoMotion.loopCycle` | `SenkoMotion.LOOP_CYCLE` |
| `motion.loop.pulse` | 800 ms: one way of a pulse that breathes while work goes on | `SenkoMotion.loopPulse` | `SenkoMotion.LOOP_PULSE` |
| `motion.loop.pass` | 2800 ms: one pass of a sweep, or of an illustrated example | `SenkoMotion.loopPass` | `SenkoMotion.LOOP_PASS` |

Animate through `withSenkoAnimation` and `SenkoMotion.animation(_:reduceMotion:)` (iOS) or `SenkoMotion.spec`
and `SenkoMotion.enter` (Android) so reduced motion is respected.

**An exit uses the next shorter duration than its entrance:** emphasized in, standard out; standard in, quick out
(iOS `SenkoMotion.Token.exit`, Android `SenkoMotion.exitOf`).

## Micro animations
The small movements Senko uses, one entry per pattern. Use the pattern's helper; the check refuses raw durations,
curves and springs, and a hand-written press scale, outside the style files. Every pattern uses the tokens above, never
bounces or overshoots for effect, and never delays the next tap: a control takes input while it animates. Horizontal
movement mirrors in right-to-left; vertical movement does not. "Reduce Motion" below also means Android's Remove
animations. The patterns move and fade what is drawn, so a component's size at rest does not change. "Helper only"
marks a helper that is ready but which no component uses yet, on both platforms or on the one named.

### Feedback

#### Press
- **Use for:** a control or tappable card while a finger is on it.
- **What moves:** it dims to `opacity.pressed` and scales to `motion.press.scale` while held. **Token:** `motion.quick`.
  Android keeps the ripple, which already marks the press, so it does not dim unless asked. On iOS a control whose
  fill turns `raised` while held (a plain secondary action, `SenkoChipButtonStyle`) only shrinks.
  A circle presses when it draws its own surface circle; a half of a joined control and a circle in the side rail do
  not.
- **Reduce Motion:** it dims (where it dims) and does not scale.
- **iOS:** `.senkoPress(configuration.isPressed, dims: true)` in a `ButtonStyle`, or
  `.buttonStyle(SenkoPressButtonStyle())` for a button whose label draws its whole face. Used by `SenkoActionButton`,
  `SenkoCircleButton` (and so `SenkoCloseButton`), `SenkoChip`, `SenkoChipButtonStyle` and `SenkoEntryButtonStyle`.
  `.buttonStyle(.senkoCircle)` is the circle's rule for a button whose label is a `SenkoCircleLabel`.
  **Android:** `Modifier.senkoPress(interactionSource, dims = false)`, before the clip and background. Used by
  `SenkoActionButton`, `SenkoCircleButton` (and so `SenkoCloseButton`; every Android circle draws its own disc, so
  every one presses) and `SenkoChip`. Home's request entry and the camera's shutter call it directly.
- **Not for:** list rows, menu rows, `SenkoIconButton` (scaling a bare 18 glyph reads as a flicker) or anything inside
  system chrome.

#### Icon toggle
- **Use for:** a glyph with an outline and a filled form that shows a state (Star).
- **What moves:** the outline fades out; the filled glyph fades in and grows from `motion.swap.scale`. **Token:**
  `motion.quick` for the fade, `motion.standard` for the scale.
- **Reduce Motion:** a cross-fade only. On Android the system's Remove animations setting lands it at once.
- **iOS:** `SenkoGlyphSwap(isOn:, style: .toggle) { off } on: { on }`. **Android:** `SenkoGlyphSwap(on, style =
  SenkoGlyphSwapStyle.Toggle, off = { … }, onGlyph = { … })`. The caller's control names the state.
  `SenkoIconButton` uses it for the selected glyph: on iOS in its symbol forms, on Android in its icon form when
  `selectedIcon` differs from `icon`. The drawn-glyph form does not.
- **Not for:** two different actions (Glyph replace). The colours stay the component's: `ink` on `raised`, or its tone.

#### Check mark draws
- **Use for:** the check of a pick-one row.
- **What moves:** the old check leaves over `motion.quick`, then the new one is drawn as a stroke from its start. **Token:**
  `motion.standard`, after a `motion.quick` delay.
- **Reduce Motion:** it appears at once.
- **iOS:** `SenkoDrawnCheck(isOn:, size:, color:)`. **Android:** `SenkoDrawnCheck(checked, modifier, size, color)`. It is
  decoration: the row states the selection. `SenkoChoiceRow` draws it on both platforms (on Android through the
  Settings kit's `ChoiceRow`).
- **Not for:** `SenkoCheckbox`, the platform check box, which draws its own check.

#### Confirm in place
- **Use for:** an action whose button stays on screen and only needs a "done", such as Copy.
- **What moves:** the icon and label are replaced by a check and a short word ("Copied") for `motion.toast.short`, then
  return; each label moves half of `motion.rise` and fades. An icon-only button swaps its glyph for the check. The
  button keeps its width, so its neighbours do not shift. **Token:** `motion.standard`.
- **Reduce Motion:** it fades and does not move.
- **iOS:** `.senkoConfirms("Copied", count: copies)` on a button with `.buttonStyle(.senko(…))` or on a
  `SenkoIconButton`; raise the count when the action has happened. The word is a `LocalizedStringResource`, a plain
  phrase with no values in it (a debug build asserts on a format specifier), looked up in the app's language. A rise
  while the word shows is ignored and the button stays enabled; loading wins over it. A label style that hides icons
  shows the word only. The `SenkoIconButton` form that draws its own glyph does not confirm. On iOS these copy
  buttons use it: the ones in the full error sheet, the chat screenshot sheet, a group chat's invite link, a published app's
  link, a build machine's device key, the code server's log and a Voice translation. **Android:**
  `val copied = rememberSenkoConfirmation(stringResource(…))`, passed as `confirmation = copied` to
  `SenkoActionButton` or `SenkoIconButton`; call `copied.confirm()` in `onClick` when the action has happened. A call
  while the word shows is ignored and the click still runs; loading wins over it. The action button reads as the word
  while it shows; the icon button keeps its spoken name and reads the word out as its state. The `SenkoIconButton`
  form that draws its own glyph does not confirm. On Android these copy buttons use it: the ones in the compaction
  summary, a code block in a skill's preview or Voice's notes, a group chat's invite link, a published app's link, a
  webhook's address, an environment variable's value, a build machine's device key, the code server's log and a Voice
  translation.
- **Not for:** an action from a menu or from a control that goes away: that shows a passing note. One action never does
  both. The confirmation is read out, as the passing note is.

#### Glyph replace
- **Use for:** one button whose action changes, such as the composer's Send and Stop.
- **What moves:** the old glyph turns 90° and shrinks to half as it fades; the new one grows from half. **Token:**
  `motion.standard`.
- **Reduce Motion:** a cross-fade only, as for Icon toggle.
- **iOS:** `SenkoGlyphSwap(isOn:, style: .replace)`. **Android:** `SenkoGlyphSwap(on, style =
  SenkoGlyphSwapStyle.Replace, …)`. On both platforms `ComposerSendButton` uses it, in chats, the editor chat panel
  and group chats.
- **Not for:** a state of the same action (Icon toggle).

### State changes

#### Selection slides
- **Use for:** the selected pill of a segmented control.
- **What moves:** the pill travels to the new segment; a label whose selected colour differs from its resting colour
  cross-fades with it. **Token:** `motion.standard`; `SenkoModeControl` slides over `motion.emphasized`.
- **Reduce Motion:** the pill jumps; a colour change fades.
- **iOS and Android:** inside the component; there is no separate helper. `SenkoModeControl` slides its pill on both
  platforms and its labels keep one colour. Android `SenkoSegmented` slides its pill too, mirrored in right-to-left;
  the pill also jumps when the options change and on a first selection, and none is drawn when the selection is not
  one of the options.
- **Not for:** the iOS segmented picker, which keeps the system's motion.

#### Switch
- **Use for:** on and off settings. **What moves, token and Reduce Motion:** the platform's own.
- **iOS:** `Toggle`. **Android:** `Switch`. There is no helper.
- **Not for:** a drawn replacement: switches keep the platform's motion.

#### Count rolls
- **Use for:** a whole number that changes while it is on screen: a badge's count, the number of open tabs.
- **What moves:** the old number leaves and the new one arrives along the vertical axis: up for an increase, down for a
  decrease. **Token:** `motion.standard`.
- **Reduce Motion:** the number is replaced at once.
- **iOS:** `SenkoRollingCount(value)`, in the caller's font and colour. **Android:** `SenkoRollingCount(value, modifier,
  style, color, contentAlignment)`. `SenkoBadge`'s count form draws it on both platforms (iOS `SenkoBadge(count:)`, Android
  `SenkoBadge(count)`). On both platforms that is a group chat's unread count in History, and on iOS also the count on
  the browser's Downloads button. The open-tabs count in the browser's toolbar rolls too.
- **Not for:** a number that changes many times a second (a timer, a slider's value).

### Layout changes

#### Disclosure opens
- **Use for:** a Senko-drawn row that opens in place.
- **What moves:** the chevron turns a quarter to point down; the detail is revealed from its top edge and what follows
  moves with it. On Android the detail also fades as it opens and closes; on iOS it is clipped only.
  **Token:** `motion.emphasized`; closing uses `motion.standard`.
- **Reduce Motion:** it opens at once with the chevron already turned.
- **iOS:** `SenkoReveal(isOpen:) { … }` and `SenkoDisclosureChevron(isOpen:)` (`size:` takes an icon size
  token; the control size if left out). Closed content stays in the hierarchy, so
  its `onAppear` and `.task` run while closed. **Android:** `SenkoReveal(open, modifier) { … }` and
  `SenkoDisclosureChevron(open, modifier, size)` (`size` takes an icon size token; the control size if left out);
  closed content is not composed. The row states expanded or collapsed (on Android
  with `Modifier.senkoDisclosure(open, onToggle)` on the node that takes the tap); the chevron is decoration. On iOS
  the chat's waits banner and the Info row of the Office Document menu use both, with the chevron at
  `SenkoIconSize.small`. The model picker (rows of a system `List`) does not use them on iOS, and Code search (rows of
  a lazy list, which turns its own chevron) uses them on neither platform. On Android
  `SettingsReveal(open, dividerStart) { … }` reveals the rows of a Settings group that a disclosure row opens: model
  group assignments, default thinking rules, backup contents and an MCP server's OAuth fields. `SenkoReveal` also
  opens Usage's model rows, Add provider's further sections, an integration's access guidance and advanced settings,
  the allowance details, the sections of chat options, a group's models in the model pickers and Home's reminders. On
  both platforms Home's reminders reveal what "See all" opens and keep their own down and up chevrons, swapped at
  once: the content opens above the button, where a forward chevron would read as navigation. On Android the
  integration and allowance buttons and the model pickers' group buttons swap down and up chevrons too.
- **Not for:** system `DisclosureGroup`, or `SenkoSectionHeader`, which collapses nothing.

#### Row leaves, list closes up
- **Use for:** a row deleted from, or added to, a list the person is looking at.
- **What moves:** the row fades over `motion.standard` while the rows after it move into place. An inserted row fades
  in over `motion.emphasized`. **Token:** `motion.emphasized`.
- **Reduce Motion:** the row is gone and the list is already closed.
- **iOS:** `.senkoRowTransition()` on a row in a stack or lazy stack, with the change made in `withSenkoRowChange { … }`.
  The composer's attachment tiles, the browser's tab switcher, Home's artifacts and the saved notes in Voice's Files
  sheet use it.
  **Android:** `Modifier.senkoItemMotion(this)` on the root of an item of a keyed lazy list or lazy grid. History, the
  browser's tab switcher, the file browser, Office documents, the lists of photo and video projects and Code's recent
  projects use it. Where something in the list also opens in place, `rememberSenkoRowsMove(rows, open)` says whether the
  rows slide: a photo's inline confirmation and Model groups' default assignments push the other rows at once. A list
  that can be reordered keeps the reorder library's own movement through `Modifier.senkoReorderMotion(this)`, which
  drops it under reduced motion: Model groups and a group's own page.
- **Not for:** the message list inside a chat, or a system `List` on iOS, which animates its own removal.

### Entrances and notes

#### Staggered entrance
- **Use for:** the tiles or cards a screen opens with.
- **What moves:** each item rises `motion.rise` and fades in, `motion.stagger.step` after the one before, up to
  `motion.stagger.max`. It plays once, the first time the content appears; coming back to the screen, rotating or
  folding shows it at rest, and content that arrives later does not replay it. **Token:** `motion.entrance`.
- **Reduce Motion:** everything is there at once.
- **iOS:** `@State private var entrance = SenkoEntrance()` in the screen, then `.senkoEntrance(order:, in: entrance)`.
  **Android:** `val entrance = rememberSenkoEntrance()`, then `Modifier.senkoEntrance(order, entrance)`. No
  screen uses either helper.
- **Boot reveal:** on both platforms `BootAnimation` does not call the helper. It reads two of the tokens and keeps its
  own timing: at most once per launch it brings Home's tiles in `motion.stagger.step` apart, each rising `motion.rise`
  over `motion.emphasized`. Home therefore has no entrance of its own, which would be a second one on the same tiles.
  Explore is a list of rows, not cards, and has none.
- **Not for:** the composer's entrance (one element with its own timing), or chat messages.

#### Passing note
- **Use for:** every `SenkoPassingNote`.
- **What moves:** the note fades in and rises `motion.rise`; it leaves by fading only, over `motion.quick`. A note that
  replaces one still showing takes its place at once, with no exit and no second rise. **Token:** `motion.standard`.
- **Reduce Motion:** no movement and no fade.
- **iOS and Android:** inside `SenkoPassingNote` and the iOS in-place form; there is no separate helper.
- **Not for:** an action whose button stays on screen (Confirm in place).

### Loops

#### Working loop
- **Use for:** movement that repeats for as long as real work goes on: a turning ring, a mark that breathes, a sweep
  across a running step, dots that wait for a reply, the marching border of a copied range. Never to suggest work that
  is not happening.
- **What moves:** one of four loops. *Cycle*: steady and one way, `motion.loop.cycle` a turn. *Pulse*: there and back on
  the shared curve, `motion.loop.pulse` each way. *Pass*: steady and one way, `motion.loop.pass` a sweep. *Wave*: dots
  one after another, `motion.entrance` each way and `motion.quick` apart.
- **Reduce Motion:** the loop does not start; the view shows its resting state.
- **iOS:** `SenkoMotion.loop(_:reduceMotion:)` with `.cycle`, `.pulse`, `.pass` or `.wave(order:)`; Core Animation reads
  `SenkoMotion.loopCycle` and `SenkoMotion.easeTiming`. **Android:** `SenkoMotion.cycleLoop()`, `pulseLoop()`,
  `passLoop()`, `waveLoop(order)`; `SenkoMotion.pass()` is one pass that does not repeat.
- **Not for:** a wait with a known fraction (`SenkoProgressBar`), or a plain wait with no surface of its own
  (`SenkoSpinner`, which turns on `motion.loop.cycle`).

### Gestures

#### Dragged panel settles
- **Use for:** a Senko-drawn panel the person drags between resting positions.
- **What moves:** on release the panel travels to the resting position nearest its projected end point (position plus
  velocity × 0.2 s), starting at the finger's velocity, held to the speed that would cover the distance left in those
  0.2 s so that a hard flick does not carry it past its stop; past an end stop it follows the finger at
  `motion.drag.resistance`. **Token:** `motion.settle`.
- **Reduce Motion:** it follows the finger and lands at once.
- **Detents:** a panel with several resting heights may choose its stop by its own rule: the editor chat panel moves at
  most one detent a flick (`EditorChatSheetMetrics.snap`). The release still uses the settle spring, and past the
  shortest and tallest detent the panel still resists.
- **Caught mid-flight:** on iOS a panel that can be caught while it settles starts its settle with no velocity,
  because a spring that carries one jumps when it is interrupted. The drag takes the panel over where it is drawn and stops the
  settle. A release of the History lip's handle or of the editor chat panel is measured from there; the lip's
  pull-to-close goes by the finger's travel alone. The interrupted-task notice, the video player and the image viewer
  return on the settle when a pull does not dismiss them. They are not caught, but for the video player on Android,
  which the next pull takes over where it is drawn. Under the finger, the notice follows a push up and does not move
  down, the video follows a pull down and resists a push up at `motion.drag.resistance`, and the image follows the
  finger without resistance, at half its travel sideways. On iOS keep a `SenkoPanelCatch`, draw the panel with
  `.senkoPanel(at:catching:place:)`, and call `follow(_:rest:in:_:)` on every change and `end()` on release. A SwiftUI
  drag reports no end when the system cancels it: add `.senkoDragCancelled(isDragging:catching:settle:)`.
- **At an edge:** a panel is never pulled away from the screen edge it is attached to. Under the finger the History
  lip stops at closed (only the spring's own slight pass goes beyond), and resists above open only as far as its foot
  reaches below the screen; where none of it does, it stops at open. The editor chat panel, pulled shorter than
  collapsed, resists as it sinks past the bottom edge; pulled past full, it grows only into its container's top inset,
  so it never covers a bar above it.
- **iOS:** `SenkoSettle.target(position:velocity:stops:)`, `SenkoSettle.resisted(_:in:)` (reversed by `unresisted(_:in:)`) and
  `SenkoSettle.animation(velocity:distance:reduceMotion:)` (the starting speed alone: `startVelocity(_:distance:)`).
  Used by the History lip and the editor chat panel, both with `SenkoMotion.settle`. The interrupted-task notice, the video
  player and the image viewer return on the same spring when a pull does not dismiss them; `DismissGesture` shares its
  projection time.
- **Android:** `SenkoSettle.target(position, velocity, stops)`, `SenkoSettle.resisted(position, min, max)` and
  `Animatable.senkoSettleTo(target, velocity, reduceMotion)`; `SenkoSettle.unresisted(position, min, max)` reverses
  `resisted`. Used by the editor chat panel and the video player. A caught panel goes on from the value its `Animatable`
  is drawn at, so here the settle keeps the release velocity; `senkoSettleTo` starts still when it leads away from the stop.
- **Before adopting it:** the range given to `resisted` must have min ≤ max; compute it so that a panel with no room to
  travel gives an empty range, not a reversed one. Start the spring through the helper, not at the raw release speed:
  the helper is what keeps a hard flick from passing the stop.
- **Not for:** system sheets.

#### Swipe row settles
- **Use for:** the horizontal travel of a Senko-drawn swipe row. **What moves, token, Reduce Motion and symbols:** as
  Dragged panel settles, mirrored in right-to-left. Android: the History row and the Code file row; each keeps its own
  rule for the resting stop.
- **Not for:** system swipe actions. Android `SwipeRowActions` keeps the library's gesture and fling, which stays between
  its anchors, and settles on `motion.settle`.

## Components
Each component has the same name on both platforms and is listed by use case below ("Use for"); "system" means
the platform control is the component and nothing is drawn by Senko. "Replaces" names the controls it took
over; the Project 3 clean-up moved their call sites onto it.

### SenkoActionButton
- **Use for:** a standalone primary, secondary or destructive action. Always an icon and a label.
- **Look:** capsule, 20 horizontal padding, icon leading. Kind primary (ember fill, `onEmber` label),
  secondary (`surface` fill, `line` border 1, `ink` label), destructive (`error` fill, `onError` label). Size
  regular 48 with a `body` emphasis label, or compact drawn 40 in a 48 touch area with a `caption` emphasis
  label. The label wraps and the button grows with the text size. A label that wraps keeps 8 (`control.action.paddingVertical`)
  above and below on iOS. Action buttons and icon and value chips draw a capsule up to 48 high. When text
  wraps, cap the corner radius at 24 (`radius.xl`) to keep the outline clear of the first and last lines.
  Disabled: 40% opacity. Pressed: on iOS
  it shrinks (Press), a plain secondary filling `raised` and the others dimming to 85%; on Android the drawn capsule
  shrinks without dimming (Press, `Modifier.senkoPress`), with a ripple clipped to it.
  Loading: a 16 spinner in the label colour replaces the icon at full colour; taps and screen-reader
  activation are ignored and the button reads as dimmed (iOS: the label must be a `Label`).
  Confirmed (iOS `.senkoConfirms(word, count:)`, Android `confirmation`): a check and the word take the place of the
  icon and label for a moment, at the wider label's width (on Android also the taller label's height) (Confirm in
  place).
- **iOS:** `SenkoActionButtonStyle`, as `.buttonStyle(.senko(.secondary, size: .compact))` on a button whose
  label is a `Label`, plus `.senkoLoading(isSaving)` on the button for the loading state; full width through the label (`.frame(maxWidth: .infinity)`).
  Inside a `List` a bare `Label` takes the list row's look (icon in a wide column); set `SenkoActionLabelStyle`
  outside the button (`.labelStyle(SenkoActionLabelStyle())`) to keep icon, 8, title. The style reads the button's
  enabled and loading state where the button sits, so a style that forwards to it by calling `makeBody` keeps them. **Android:**
  `SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Primary, size = SenkoActionSize.Regular,
  enabled = true, loading = false, fillWidth = false, modifier, arrangement = SenkoActionArrangement.Centered,
  emberIcon = false, singleLine = false)`;
  `fillWidth = true` with `Modifier.fillMaxWidth()` stretches the capsule for a pinned sheet action, content centred.
  `emberIcon = true` draws a secondary action's icon in primary (ember), so it keeps the ember Senko mark (History's
  group suggestion); the label and the loading spinner keep the kind's colour, and other kinds ignore it. There is
  no free icon colour. `singleLine = true` keeps the label on one line, ending in an ellipsis (the editor kit's
  narrow inspector rows, through `EditorTextAction(singleLine)`). `dense = true` (compact only) narrows the side
  padding to 12 and the icon gap to 6, for equal-width buttons three to a row (a contact card's Call, Directions and
  Website); it is not a general size. iOS: `.senko(.secondary, size: .compact, dense: true)`; the caller's label
  takes `.frame(maxWidth: .infinity)` for an equal share.
  `emberLabel = true` (secondary only) draws the label and icon in ember, for a secondary action whose ember text was
  its meaning (Videos' "+ Media" once the timeline has clips). `bodyLabel = true` (compact only) keeps the label at
  `body` emphasis instead of `caption`, for a compact action whose label was a body-size label (the same "+ Media").
  iOS: `.senko(.secondary, emberLabel: true)` (label, icon and spinner in ember; other kinds ignore it), used by
  Slides' table editor tools and text editor More, which were ember text, and Videos' "+ Media";
  `.senko(kind, size: .compact, bodyLabel: true)` is the iOS `bodyLabel` (Videos' "+ Media").
  `toneFilled` (iOS, secondary only) draws an ember `toneFill` capsule with no border, for an action that toggles a
  panel and shows it open (Photos' Looks; Android draws Looks as a selected `SenkoChip`); it dims to 85% while
  pressed, as the filled kinds do.
  **In-card size (iOS):** `.senko(.secondary, size: .inCard)` for an action inside a chat rich card whose registered
  height is fixed (Open in Code, Open Slides, Open Image, a spreadsheet's Open): the same secondary capsule hugging its
  label, `s12` side and `s6` top and bottom padding, no minimum height or hit frame, the label in the type role the
  card gives it; 40% disabled, `raised` while pressed. The whole label frame takes the tap (a rectangle, as before
  1.0), since this size has no 48 hit frame. Not for anything outside a fixed-height card.
  `onClickLabel` (Android) is what TalkBack says the tap does when the label alone does not say it (Code's Problems
  button: "Opens Problems").
- **Forward arrangement:** label at the start, icon at the end, full width. For the single step-forward button of a
  page and for disclosures. iOS and Android. Reserve the trailing icon or spinner first, even when the action
  hugs its label. The label wraps within the remaining space. Android: `arrangement = SenkoActionArrangement.Forward`, with
  `fullWidth = false` for the label's width; iOS: `.senko(kind, size:, arrangement: .forward)` with `fullWidth: false`.
  Full width is the default (onboarding's step forward); the label's width is for a small trailing disclosure such
  as Home's "View all".
- **Not for:** menu rows, list rows, disclosures, breadcrumbs, bar items, or a bare icon. **Replaces:** iOS
  `PublishDestructiveButtonStyle`, the removed forwarders (`SuiteActionButtonStyle`, `SenkoOutlinedActionStyle`),
  the editor button styles, the rich cards' `ChatRichCardActionStyle`, `.bordered` and local capsule styles; Android `SenkoButton` and its variants, `SuiteCreateButton`
  and raw Material buttons.
- **Android:** the old `SenkoButton`, `SenkoOutlinedButton`, `SenkoTextButton` and `SenkoSmallButton` forwarders
  are gone (Project 3); every caller is a `SenkoActionButton`. The old `SuiteCreateButton` is now a primary
  `SenkoActionButton` with the add glyph.

### Navigation bars

- Use Close at the reading start of a workspace, Back for a pushed screen and Done when the action commits
  a change. Keep native back gestures, unsaved-edit prompts and split-view sidebar controls. Put the most
  frequent action before More at the reading end. Preserve Stop during loading.
- Centre the title group in its pane. Use `headline` for the title and `caption` for context.
  Android's `SenkoNavigationBar` uses 16 side and 8 vertical insets around a minimum 48 row.
  The larger action group plus an 8 gap determines how much room to reserve on both sides.
  When the title needs more room it moves below the buttons. The bar handles safe drawing insets unless
  the host already does so (`insetTop = false`). Mirror the actions in RTL.
- On iOS use `.senkoNavigationTitle(_:)` for static titles. It keeps the native inline title for
  navigation and draws `SenkoNavigationTitle` as the centred principal item in `headline` ink, including
  on the Duo outer display. A picker, preview or editor with its own principal item keeps that item.
  Honour the system title width during interactive navigation. Keep Duo's hardware rail on the physical right, with exit first and actions
  in reading order. Keep titles and controls clear of a book fold.
- Use `SenkoNavigationPicker` for Chat's model button. Show the title, model and disclosure in one capsule
  with a minimum 48 touch area. Keep the capsule centred when the spoken replies menu appears beside it.
  Keep the floating glass treatment on Duo. Static titles have no capsule.
- In Files, Select changes to Done and Select all takes the place of More. Show the count in the title.
  Keep Copy and Move in the bottom bar.
- In app previews, show a local name and Local app only for local files. For websites use the current
  host above the page name or Web preview. Preserve the private indicator and address confirmation.
  Both platforms use `SenkoPreviewTitle`. A saved app gets floating Close and More over the page, with both buttons
  clear of the safe edges. Use `SenkoOverlayCircle` on iOS for a native menu or action, and
  `SenkoCircleButton` in overlay colours on Android. Keep the page interactive between them.
- Preserve Home's wordmark and History drawer, browser address field, native sheets, media controls,
  and editor ribbons. Keep layout-specific tools in the editor to protect the canvas.

### SenkoCircleButton and SenkoCloseButton
- **Use for:** close, back, add, pencil and more as a circle in a bar or sheet corner.
- **Look:** 40 circle, 18 glyph, 48 touch area, `surface` fill, `line` hairline.
  Pressed (iOS): `SenkoCircleButton` and `SenkoCloseButton` shrink and dim (Press) when they draw their own surface
  circle; a half of a joined control and a circle in the side rail do not.
  Pressed (Android): both shrink their disc without dimming (Press, `Modifier.senkoPress`) and keep the ripple.
- **iOS:** `SenkoCircleButton(symbol, label:, action:)`, `SenkoCloseButton(label:action:)`;
  `SenkoCircleLabel(symbol:)` is the bare label and draws the rail circle inside `sideRailActions`.
  **Android:** `SenkoCircleButton(icon, description, onClick)`, `SenkoCloseButton(onClick)`.
- **Ember glyph (iOS):** `SenkoCircleButton("plus", label: "Explore tasks", ember: true)` draws a copper glyph
  on the same neutral 40 circle as Android’s `SenkoCircleTone.Ember`. The default remains ink.
- **Tone (Android):** `tone: SenkoCircleTone`, tokens only: `Ink` (default), `Ember` (the same circle with an ember
  glyph: a Done check, Home's task shortcut +), `EmberDisc` (an ember disc with an `onEmber` glyph that keeps its disc
  and dims the glyph to 40% when disabled: Photos' crop, move and panel confirm). There is no free colour:
  `colors = SenkoCircleColors(container, content, border)` is only for a dark surface the tokens do not cover (the
  camera's and gallery's glass, the terminal's palette), and its call carries a Camera and media overlays or
  Terminal marker. `glyphSize` takes an icon token only (refused otherwise, as `SenkoIconButton.iconSize`).
  `SenkoControlMetrics` (`Diameter`, `Glyph`, `HitArea`) is an old alias of `SenkoControl`'s circle metrics, kept
  for its few callers; new code reads `SenkoControl`.
- **Filled form (Android and iOS):** `filled = true` is a bar's main action (Videos' Play/Pause): an ember disc with an
  `onEmber` glyph and no hairline, `raised` with a 40% `ink` glyph when disabled. `progress` (0…1) draws a 4 ember
  ring over a 20% ember track around an ember glyph on a `raised` disc (Play's preparing ring; Stop cancels).
  `glyphSize` sets the glyph (18 by default; a transport glyph is `icon.large`, 24). iOS:
  `SenkoCircleButton(symbol, spoken:, filled: true, progress:, glyphSize:, action:)`, which shrinks and dims
  while pressed (Videos' transport, its 40 disc in a 44 slot; iOS Videos keeps the 18 default glyph, its base size).
- **Not for:** inline clear, status, formatting or composer controls, or camera and media chrome. X dismisses
  a sheet or workspace; a pushed page uses the system Back. **Replaces:** hand-drawn circles and Android
  `FilledIconButton`, `FilledTonalButton` and floating action buttons.

### SenkoJoinedControl (iOS)
- **Use for:** a bar's Close joined with one more action on the same screen, as a desktop window's controls sit
  together. Today: Close with "Open in new window" on iPad, on every app and editor screen (`opensInWindow`).
- **Look:** one capsule, `surface` fill, `line` hairline, 40 tall inside a 48 touch area. Each half is 48 wide with an
  18 ink glyph; an 18 tall `line` hairline divides them. Close comes first in reading order.
- **iOS:** `SenkoJoinedControl(symbol, label:, identifier:, ownsSurface:, action:) { first }`. `first` is the screen's
  own button, unchanged: a `SenkoCircleLabel` label draws as a bare glyph inside the control. A button with another
  label (a Done check, a text Done) wraps it in `SenkoJoinedClose { label }`, which shows a cross while joined and
  the label everywhere else, so the pair always reads Close then action.
- **Surface:** `ownsSurface: false` draws no capsule, for a plain bar item the system puts on its own glass (the
  editors' system bars); the control is then 40 tall. The [Office app shell](#office-app-shell) draws its own bar, so
  there the control keeps its capsule.
- **States:** the second action dims while disabled. The control does not grow with Dynamic Type, as the circle
  buttons do not.
- **Not for:** two unrelated actions (use two `SenkoCircleButton`s), more than two halves (use a toolbar), or iPhone
  Duo's side rail, where each action keeps its own rail circle. **Replaces:** a second circle beside Close.
- **Android:** none; Android shows one window.

### SenkoIconButton
- **Use for:** a bare icon in a tool bar or panel header.
- **Look:** 18 `ink` glyph in a 48 touch area, 40% when disabled. Selected draws the filled glyph, still
  `ink`, on a `raised` 40 circle (`control.circle.diameter`).
  The symbol forms on iOS, and the icon form on Android (`SenkoGlyphSwap`, when `selectedIcon` differs from `icon`),
  swap to the filled glyph (Icon toggle); on Android the `raised` circle fades in and out over `motion.quick`.
  The button does not press.
  Confirmed (iOS `.senkoConfirms(word, count:)`, Android `confirmation`): the glyph swaps for a check for a moment;
  the spoken name stays (Confirm in place).
- **iOS:** `SenkoIconButton(symbol, label:, isSelected:, fillSlot:, action:)` (the `.fill` variant of the
  symbol); the glyph form is `SenkoIconButton(label: Text, fillSlot:, action:) { glyph }`, its label the whole
  spoken name (it may carry the count); `SenkoIconButton(symbol, spoken: Text, …)` takes a name already localized
  (Videos' clip actions, whose labels are `LocalizedStringResource`); `role:` passes a `ButtonRole` through (Photos'
  layer Delete stays `.destructive` with the `error` tone). **Android:** `SenkoIconButton(icon, contentDescription, onClick, selected, enabled, selectedIcon)`; pass the
  filled glyph as `selectedIcon`. `selected = null`, the default, is a plain action with no selected state for screen
  readers (most bar actions, the tool sheet's pager steps); pass `true` or `false` only for a button that shows a state. `fillSlot = true` (both platforms) makes the touch target the whole space the
  parent gives it, at least 48 (a weighted tool bar slot: the browser's back, forward and menu). A second form takes a drawn
  `glyph` slot for a glyph no vector can be (the browser's open-tabs count), drawn in the 18 box in `ink`. On
  Android the node that takes the caller's `modifier` (its test tag) is the one TalkBack stop: it carries the name,
  the button role and the click, and the glyph adds no node of its own (a caller's state, set in `modifier`, stays).
- **Tone (iOS):** `SenkoIconButton(symbol, label:, …, tone: SenkoIconTone)`, the same roles as Android: `.ink`
  (default), `.ember` (an editor panel header's Undo and Redo, a formula bar's Enter), `.muted` (`secondary`: Cancel,
  Dismiss) and `.error`; disabled draws the tone at 40%.
- **Tone (Android):** `tone: SenkoIconTone` keeps a glyph's colour role, Style colours only: `Ink` (default),
  `Ember` (`primary`: an editor header's Undo, Redo, Share and ⋯, Photos' Move ⋯ and Layers +), `Muted`
  (`onSurfaceVariant`: secondary actions such as Layers' row actions and Swap colours, a hidden layer's eye) and
  `Error` (`error`: a destructive action, Delete layer, Videos' clip Delete). Both forms take it (the glyph form
  provides it as the content colour); disabled draws the tone at 40%. Colour meaning is behaviour: a migration keeps it.
- **Icon size (Android):** `iconSize` takes an icon token only (`SenkoIconSize`; any other value is refused): 18
  (`control`) by default, `large` 24 for a glyph that must match a list's icons beside it (the chat top bar's sidebar
  toggle, lifted onto the session list's baseline).
- **Toggle form (Android):** `toggle = true` with `selected` as the checked state (Videos' Ripple): the selected look
  when checked, and TalkBack hears a checkbox, checked or not checked (the role of Material's icon toggle button),
  never a button with a selected state. Pass `tone` for an on glyph whose colour meant on (Ripple's ember).
- **Not for:** circular bar actions (`SenkoCircleButton`) or an action that needs a label. **Replaces:**
  plain, borderless and default buttons around a glyph, from `ImagesToolbarIconButtonStyle`. Android starts
  from Material `IconButton`.

### SenkoChip
- **Use for:** an option or filter chip.
- **Look:** capsule drawn at least 48 tall, 14 horizontal padding, 18 icon leading, 8 gap, `footnote` emphasis
  label. Selected: `raised` fill, `ink` label and icon, no border (not sage). Unselected: `surface` fill,
  `line` border 1. The label wraps and the capsule grows at large text sizes.
  Pressed (iOS): every form shrinks and dims; `SenkoChipButtonStyle` turns `raised` and shrinks (Press).
  Pressed (Android): every form of `SenkoChip` shrinks without dimming (Press, `Modifier.senkoPress`) and keeps the
  ripple.
- **iOS:** `SenkoChip(title, systemImage:, isSelected:, action:)`; `SenkoChip(verbatim:systemImage:isSelected:action:)`
  for the person's own text, and `SenkoChip(verbatim:isSelected:action:icon:)` for a drawn icon in the 18 box;
  `SenkoChip(title, image:, isSelected:, action:)` takes an asset template image in the 18 box (Code's Whole word and
  Regex). A
  chip that is not a toggle passes `isSelected: false` and reads as a plain button. **Android:** `SenkoChip(label, icon,
  selected, onClick)`; optional `onLongClick` and its spoken `onLongClickLabel` add a press and hold on the same node
  (Home's task shortcuts open their options that way). **Value form** (Android `value = true`, `icon` null): for a
  row of short value choices too many for `SenkoSegmented`, such as a receipt's five tip percentages. No icon, 8
  side padding, the capsule drawn 40 in the 48 touch area, the same selected and unselected look; a chip with a
  selected state reads as a checkbox, as Material's filter chip did. iOS: `SenkoChip(value:isSelected:action:)`, the
  value shown as written, with the selected trait. **Ember selected (iOS):** `.emberSelected()` on any form fills the
  selected chip with ember at `opacity.toneFill` instead of `raised`, with no border, for a toggle whose on state was
  ember; the icon and asset forms also draw the label and glyph in ember (Code's find and search options), the value
  form keeps its `ink` label (Slides' Accent 1–6). Unselected is unchanged. iOS only for now. Android `leading = { … }` replaces the icon with content of the
  caller's (Photos' 24 layer thumbnail; the twin of iOS's drawn-icon form), 8 side padding, the label then on one line
  ending in an ellipsis; `trailing` adds a trailing 16 glyph in `secondary`: ▾ for a chip that opens a list, ✕ for an
  action chip whose tap cancels a mode (Photos' armed eyedropper, `selected = null`);
  `showsLabel = false` draws no label in a narrow bar, TalkBack still reading it; `onClickLabel` is what TalkBack says
  the tap does. `enabled = false` dims the chip to `opacity.disabled` and ignores taps (an action that does not apply
  now: Videos' clip bar); `emberIcon = true` draws the icon in ember: the Senko mark on Senko's own action, or an action
  row whose glyphs were ember (Videos' clip bar); the label stays ink. `singleLine = true` keeps the label on one line
  at every text size (Videos' clip bar, a row that must not grow).
- **Compact icon chip:** Use beside a circular action, as in Home’s pinned shortcuts. iOS
  `SenkoChip(…).compactIcon()`, Android `SenkoChip(…, compactIcon = true)`. The 40 minimum face sits in a 48
  minimum hit area, with 10 side padding and a 6 gap after the 18 glyph. Keep the regular label size, wrapping,
  selected and disabled appearances, and long press. The last shortcut wraps beside Explore. Other icon chips
  keep the 48 face. On Android, always reserve a trailing glyph’s width before laying out the label.
- **Role (Android):** `role = SenkoChipRole.Button` (default) is a button, with a selected state when `selected` is
  set. `SenkoChipRole.Switch` is an on/off option (Photos' Move Auto-Select and Snap): TalkBack hears a switch, on or
  off, with no selected state on top. `SenkoChipRole.Radio` is one of an exclusive set shown as chips (Photos'
  Selection shape and mode): TalkBack hears a radio button and whether it is selected. Both need `selected`; the look
  is the same `raised` fill when on.
- **Status form (Android):** `status = true` is a compact read-out that opens its details, inside a status line that
  must not grow (Code's language-server chip): a 30 dp capsule (`icon.inline` 16 glyph, 8 side padding, 4 gap, the
  label in `micro` on one line, `surface` fill and `line` border), tapped on its face as the line allows. An action
  only (`selected` null, button role); `showsLabel = false` is the icon alone on a narrow line.
- **Status form (iOS):** `SenkoChip(status: Text, systemImage:, showsLabel:, action:)`, the same look, 30 tall to
  touch (`SenkoChip.statusHeight`), with the capsule drawn 24 in the middle (`statusDrawnHeight`: the 16 `inline`
  glyph with `s4` above and below), so it keeps 3 off the status line's hairlines; `showsLabel: false` is the
  icon alone and the caller keeps the spoken label (Code's `code.status.server`).
- **Not for:** exclusive choices (`SenkoSegmented`), workspace modes or status (`SenkoBadge`). **Replaces:**
  iOS `EditorChipButtonStyle` (removed); Android `FilterChip`.
- **Button style (iOS):** `SenkoChipButtonStyle(fillsWidth:)` draws the unselected chip around a caller's own label
  (`footnote` emphasis `ink`, 14 side and 8 top and bottom padding, as the chip's icon form, `surface` fill, `raised` while pressed, `line`
  border 1, at least 48 tall, 40% disabled); `fillsWidth` takes the share it is offered (an editor's equal-width
  answers). `EditorChipRow` keeps only such a row's sizing rules (each chip's share, the one-line check).

### SenkoModeControl
- **Use for:** modes inside a workspace: Voice at the bottom, Office and Production under the header.
- **Look:** 58 tall, radius 24, `surface` with a `line` border; the `raised` selected pill (radius 18) slides
  between modes over `motion.emphasized`. Icon over a `micro` label; the icon is drawn 20 (iOS
  `SenkoIconSize.large - 4`, Android `20.dp`), its size before 1.0, which is not an icon token.
  Under Reduce Motion the pill jumps (Selection slides).
- **iOS:** `SenkoModeControl(modes:selection:)` with `SenkoMode` values. **Android:** `SenkoModeControl(modes,
  selection, onSelect)` with `SuiteMode` values.
- **Not for:** navigation tabs or settings choices. **Replaces:** nothing; moved unchanged from
  `SuiteModeControl` (removed).

### SenkoSegmented
- **Use for:** two to four exclusive choices.
- **iOS:** system: `Picker` with `.pickerStyle(.segmented)`. **Android:** `SenkoSegmented(options, selection,
  onSelect)`: each segment's touch area fills the 48 control; radius 12 outside, the selected segment a
  `raised` pill (radius 8) drawn 2 inside it with a `footnote` emphasis `ink` label. `enabled = false` dims it to
  40% and stops choosing (a switch that must hold while work runs). `optionTag` gives each segment its own test
  tag (a form whose tests tap one choice by name). `optionIcon` gives a segment a leading 18 (`icon.control`) ink
  glyph, 6 before its label (Photos' Paint and Erase); height and semantics are unchanged.
  The pill slides to a new selection (Selection slides), inside `SenkoSegmented`.
- **Not for:** more than four choices (`SenkoChoiceRow` or a menu) or workspace modes. **Replaces:** iOS
  `VoiceSegmented`; Android `SingleChoiceSegmentedButtonRow` and two local rows.

### SenkoMenu
- **Use for:** an action menu from a button or long press.
- **iOS:** system: `Menu` and `.contextMenu`. A menu the system `Menu` cannot anchor (opened from code at a point on a
  canvas or timeline: Videos' clip long-press menu) is `SenkoPopoverMenu { SenkoPopoverMenuRow(title, symbol:, tone:,
  action:) … Divider() … }` in a `.popover`: rows on `surface`, `s6` above and below them, at least 220 wide
  (`SenkoPopoverMenuMetrics.minWidth`); a row is an 18 glyph in a 24 column, 12, the label in `headline` plain, at
  least 44 tall (`rowMinHeight`, the system menu's row, so seven rows fit beside a clip on a phone); `tone` `error`
  for a destructive row, `ember` with the Senko mark (`symbol: nil`) for one that asks Senko; disabled is `secondary`
  at 40%. It stays a popover on a phone.
- **Android:** `SenkoMenu(expanded, onDismissRequest) { … }` with `SenkoMenuDivider`. It keeps the menu inside the
  window and mirrors in right-to-left. Look: corner `radius.lg` (18); fill `surface` (`surfaceContainer`); a
  `border.hairline` edge in `line`, which dividers also use; shadow `elevation.menu` at `menuShadowAlpha`; no padding
  above or below the rows. Options: `minWidth` (default 232; the rows set the width up to 280); `alignEnd = true`
  lines the menu's end edge up with its anchor's (mirrored in right-to-left); `scrollState` is the caller's, for a
  long menu that scrolls itself; `colors` is for a menu on a fixed palette of its own: only the terminal's dark
  key-bar menu, and its constructor (`SenkoMenuColors`) is internal to the app. The default
  `SenkoMenuDefaults.colors()` is `surface`, `line`, an ink label, an ink glyph and `secondary` value text.
  `offset`'s side part mirrors in right-to-left (a submenu beside its row opens toward the
  row's end in both directions); its vertical part moves the menu down under the anchor and, flipped above, the
  other way. `placement = SenkoMenuPlacement.InsideMargin` is Material's drop-down order for a menu at a press
  point on a canvas (Slides' canvas and rail menus): under the press, above it, centred on it, then at the
  window's foot, the first that stays 48 inside the window's top and bottom; the default `Anchored` tries under,
  then above, then clamps. The Style menu has no padding above and below its rows, 16 less than Material's: Slides'
  canvas menu adds Material's 8 at each end, so it keeps its old height and opens where it did.
- **Rows (Android): `SenkoMenuItem`.** `SenkoMenuItem(label, onClick, modifier, icon:, enabled:, tone:, senkoMark:,
  selected:, check:, trailing:, value:, detail:)`, Material's menu row inside the Style layer. Semantics are the
  Material row's: one merged clickable node named by its text, **with no role of its own** (not a button), disabled
  when `enabled = false`, at least 48 tall (`control.hitArea`); a choice row adds selected or not selected. Tags and
  other semantics go on `modifier`. Look: the label in `labelLarge` (`body` emphasis) ink, a leading glyph at 24
  (`icon.large`) in ink, 12 from the edges and between.
  - `tone`: `Default` (the menu's ink); `Destructive` draws the label and glyph in `error`; `Senko` draws the ember
    Senko mark in the glyph slot and an ember label (Senko's own action: the Videos clip menu's Ask Senko).
  - `senkoMark = true` puts the ember mark beside an ink label (an Ask row among editing commands: Photos and Slides
    canvas menus, the Sheets cell menu). Never a sparkle.
  - A disabled row is neutral in every tone: label, glyph, mark and check in the menu's ink at `opacity.disabled`
    (a dimmed Delete is not red, a dimmed Ask is not ember).
  - `selected` (not null) makes a choice row, read as selected or not selected; `check` places the ember check:
    `Leading` in the glyph slot, `Trailing` at the end (shown when selected), `Highlight` the end check plus an
    ember label and glyph on a `bannerTint` ember fill (a format that is on: Bold, a number format).
  - `trailing`: `SenkoMenuTrailing.Submenu` a chevron that mirrors in right-to-left, `.Checkbox(checked)` a
    `SenkoCheckbox` (the row's tap toggles it), `.Switch(checked, onCheckedChange)` a switch.
  - `value`: a one-line `secondary` value at the end; `detail`: a `secondary` second line under the label.
  - `alignsWithIcons` keeps the glyph slot empty, so a row without a glyph lines up with rows that have one.
  - Options that codify one caller's existing rule: `labelMinWidth` (the Sheets number-format name column),
    `labelMaxLines` (the two-line Sheets Ask row), `labelFont` (a font menu draws each name in its face),
    `leftToRightLabel` (machine names in Code Run) and `preview` (a caller-drawn glyph slot: the Slides colour
    swatch, document content under its own marker).
  App code never builds a `DropdownMenuItem`: the check flags one outside `SenkoMenu.kt` (and its import) as
  `raw-control`, and no marker class excuses it (a caller-drawn slot is `preview:`).
- **Glyph size, a platform difference:** menu row glyphs are ink on both platforms, 24 (`icon.large`) on Android
  (Material's menu row) and 18 (`icon.control`) on iOS (`SenkoPopoverMenuRow`; the system `Menu` draws its own).
  Checks are ember on both.
- **Menu button form (Android):** `SenkoMenuButton(label, icon, enabled, modifier, singleLine, spoken) { close -> rows }`
  is a secondary `SenkoActionButton` showing its current value (or naming its action) that opens a `SenkoMenu` under
  itself (Photos' Blend and Channel, Videos' Export timeline); `spoken` is what TalkBack reads when the shown label is
  shortened (the layer's Blend reads "Blend · value", one button node). Replaces the editor kit's `EditorMenuButton`.
- **Not for:** a choice that stays visible (`SenkoSegmented`, `SenkoChoiceRow`). **Replaces:** Android raw
  `DropdownMenu`; Material `DropdownMenuItem` rows and per-screen row wrappers (Office `MenuItem`, Slides
  `Item`/`MenuEntry`/`SlidesMenuItem`, which now delegate to `SenkoMenuItem`).

### SenkoSliderRow
- **Use for:** a value slider with its name and formatted value.
- **Look:** name (`footnote`, `ink`) leading, value (`footnote`, `secondary`) trailing, then the track in a 48
  touch height; ember track and thumb on `raised`, drawn track 4. Disabled: 40% opacity.
- **iOS:** `SenkoSliderRow(title, value:, in:, step:, format:, onEditingChanged:)`, the system `Slider` tinted
  ember (system thumb); `SenkoSliderRow(title, spokenAs:, …)` when VoiceOver needs a longer name ("Brush size");
  `SenkoSliderRow(verbatim:, …)` for a name already localized or the data's own (a Home accessory's control);
  `textRole = .body` (or `.withTextRole(.body)` on the row; `.withTextRole(.headline, plain: true)` for headline's
  regular form, Photos' Levels and Curves) sets name and value in `body`, for the editors' panels
  (`EditorSliderRow`, Photos' panels), whose rows were 15. `.hidingLabel()` (`showsLabel = false`) is the bare form,
  Android's `showsLabel = false`: the track alone in its 48 touch height (Photos' wide zoom, a layer's opacity),
  VoiceOver still hearing the name and value; an identifier put on the row lands on the slider. The centred form,
  `SenkoSliderRow(title, value:, in:, origin:, adjustStep:, format:)`, draws Photos' straighten (Android's centred
  form): a `line` track, a 2 × 14 `secondary` tick at `origin`, the ember fill from `origin` to the value and a 24
  `paper` knob ringed in ember 2; a touch sets the value where it lands, a drag follows, the track runs left to
  right in every language, and the row is one VoiceOver element adjusted by `adjustStep`.
  `.withValueField(text:, focused:, id:, onSubmit:)` (`valueField`) draws the typed-value field itself: the row's text
  role with tabular figures, trailing, at least 44 × 32 (`SenkoSliderRow.Metrics`), `ink` while focused and
  `secondary` otherwise, the numbers keyboard, no autocorrection, VoiceOver hint "Type an exact value";
  `.fillingFrom(origin)` (`fillFrom`: the system fill cleared over a `line` track filled ember from
  `origin` to the thumb, left to right in every language) and `.sliderIdentifier(id)` (`sliderTag`, for a row that
  also holds a field) are the iOS twins of Android's options below (Videos' forms and wide zoom, 90 wide).
  **Android:** `SenkoSliderRow(label, value, onValueChange, valueRange, valueText, steps, onValueChangeFinished,
  enabled)`, a 20 ember thumb. `monospacedDigits` sets the value in tabular figures, so a changing value does not
  shift (Photos' tone levels). `showsLabel = false` is the bare form for a bar with no room for the name row (Photos'
  wide zoom, a layer's opacity beside Blend): the track alone, name and value still read by TalkBack. `sliderTag` is
  the test tag on the slider node itself (the node TalkBack and tests set the value on). `labelStyle` sets the name
  and value row's role where the slider sits among larger rows (Photos' Levels and Curves at `headline`'s regular
  form, the 16 they had; Videos' forms at `body`). `valueField` replaces the value text with the caller's own field,
  where the person types an exact number (Videos' forms; TalkBack still reads `valueText`). `fillFrom` fills the track
  from that value to the thumb rather than from the start (a value either side of a centre: Videos' pan), the track
  then running left to right in both directions; the fill is a measurable box (`senko-slider-fill` inside
  `senko-slider-track`). Videos' wide timeline zoom uses the bare form, 96 wide. The centred
  form, `SenkoSliderRow(label, value, onValueChange, valueRange, valueText, origin, snap, enabled)`, is for a value
  either side of `origin` (Photos' straighten, −45…45°): the fill runs from `origin` to the value with a 2 tick at
  `origin`, the track runs left to right in both directions (the value's sign is physical); a tap sets the value
  when the finger lifts and a drag once it passes the touch slop sideways (a vertical drag is left to the scroll
  around it); taps, drags and TalkBack land on `snap` of the value, and the value is in tabular figures.
- **Not for:** the Photos adjust dial and ruler (`SenkoAdjustRuler`), media scrubbing or steppers. Which centred
  form: `fillFrom` for a plain Material drag that fills from a centre (Videos' pan); the centred form (`origin`,
  `snap`, a tick) where the centre is a resting value the thumb snaps to (Photos' straighten). **Replaces:**
  `EditorSliderRow`, Videos slider controls, Settings sliders, and the tone, layer opacity, straighten and
  colour-channel sliders.

### SenkoFitText
- **Use for:** a one-line value whose every character counts in the narrowest bar (Videos' playhead timecode beside
  the transport); on iOS also a label whose room is fixed by its control (the Slides ribbon tile's caption in its
  fixed-height row).
- **Look:** the caller's style and colour, one line, shrinking in steps to fit the width it is given, never under
  9 sp (`SenkoFitTextDefaults.Floor`: the narrowest Videos bar still shows the whole timecode); full size where it fits.
- **Android:** `SenkoFitText(text, style, color, modifier, onTextLayout)`. **iOS:** `SenkoFitText.font(_:scale:)`
  draws a role's `UIFont` at a fitted box's scale, and `SenkoFitText.font(_:lineHeightAtMost:)` caps it so one line
  fits a height; both stop at `SenkoType.fitFloor`.
- **iOS fit rule `.senkoFit(_:)` (not `SenkoFitText`):** a SwiftUI label in a fixed room (a tile's or tab's caption,
  a timecode, a figure in a tile or a fixed-height row, a value beside a control) takes `.senkoFit(_:)` with a named
  `SenkoFitScale`. The scale is a share of the label's own role size, the factor each label had before 1.0, with
  **no 9-pt floor**: `most` on `micro` (11) goes down to 6.6, `strong` on `micro` to 7.7, `most` on `headline` to
  10.2. `slight` 85% (two-line ribbon captions, stacked panel tabs, the tool row's label, the Sheets format
  sheet's tile caption), `moderate` 80% (one-line tile and chip captions, a figure in a card, a fixed-height choice
  row, the Photos layer blend value, the Photos canvas-size presets, the browser's private preview strip), `strong`
  70% (the narrowest tiles, the Videos timecode and viewer bar, a countdown, the Photos panel header title and
  editor tile captions, the editor chip row), `most` 60% (Health and Sense readings, the Videos timeline's smallest labels, the dial readout); nil keeps full size. Full size wherever the text fits.
  Sites: Slides ribbon captions; Sheets format UI; Photos adjust panel, no-tool pane, editor tiles,
  layers panel, panel headers, canvas presets; Videos screen, project summary, timeline, transition panel, viewer
  bar; Home; the countdown, choices, Health and Sense rich cards; EditorKit panel tabs and chip row; the browser's
  private preview strip. App code never calls `.minimumScaleFactor` itself, except in the content classes (camera
  and media overlays, chat content, brand marks) with a marker; the check's `shrink` rule flags any other.
- **Not for:** prose or labels (they wrap), or text over media. **Replaces:** Videos' own auto-size timecode.

### SenkoField and SenkoSearchField
- **Use for:** a labelled text field in a sheet, panel or dialog; a search or filter field.
- **Look:** label above (`footnote` emphasis, `secondary`, 8 gap), then a 48 `surface` well, radius 12, 14
  padding, `line` border 1, ember 2 while focused; text in `body`. Error: the border turns `error` and the
  error text sits below in `caption`, `error`; otherwise an optional help line below in `caption`, `secondary`.
  Disabled: 40% opacity. The search field leads with an 18 magnifier in `secondary`.
- **iOS:** `SenkoField(label, focused:, error:, help:) { TextField(…) }` wraps one control and cannot see focus
  inside it: pass `focused:` from the caller's `@FocusState`, or the ember border never shows. `error` and `help`
  are the caller's localized keys (nil hides the line). `showsLabel: false` is the inline form (Android's
  `showsLabel = false`): the well alone, the label still the field's spoken name (Photos' text box and a layer's
  inline rename). `fieldSpeaks: true` lets VoiceOver read the inner field's own name (its placeholder) instead of
  the visible label, for a field whose spoken name was its example value (Code's Branch name, commit Message, and a
  run command's Name and Command). `SenkoSearchField(text:
  prompt:)` tracks its own focus. `SenkoSearchField(focused:systemImage:) { field }` draws the same well around the
  caller's own input (Code's find and search fields, a UIKit field that keeps its hardware-key commands): `focused`
  comes from the caller, `systemImage` replaces the magnifier and nil leaves the glyph out (a find field whose count
  sits at its end), as Android's `icon` and `TextFieldValue` form. **Android:** `SenkoField(label, value, onValueChange, …)` tracks focus and
  adds `isError`, `supportingText`, `enabled`, `keyboardOptions` (keyboard type, capitals, IME action), and `textStyle`, `visualTransformation`, `keyboardActions` and
  `testTag` so it can replace `CodeSheetField`, and `maxLines`, `minLines`, `readOnly` and a `trailing` slot (a
  show/hide toggle, a clear button inside the box). `onClick` on the read-only form makes a picker field (a date, a
  chat, a model): the value is shown, not editable; a tap on the label or box (never `trailing`) is a normal click
  with touch slop that a scrolling parent cancels, the box fills `raised` while pressed, TalkBack reads label and
  value as a button, and no keyboard shows. The label, box and help line are drawn in the field's
  decoration, so they are the text field's own semantics (TalkBack reads the label on the field; with `isError`
  the help line is its error), and `modifier` and `testTag` land on the node that takes text. A second form takes a
  `TextFieldValue` (and its `onValueChange`), for a caller that sets the text and the cursor together, such as a
  suggested group name filled in with the cursor at its end; same look and semantics. `showsLabel = false` is the
  inline form for a field that takes a row's place (renaming a layer in Photos' list): the well alone, the label
  read by TalkBack as the field's description. `fillsHeight = true` draws the box down the whole height the
  `modifier` gives the field (a weight or a fixed height), the text from its top: a page-filling editor (Settings'
  memory and skill files) or a fixed-height paste box. It replaces the old label-free `DialogTextField`.
  `SenkoSearchField(text, onChange, placeholder, trailing, testTag)`; `trailing` sits at the end inside the box (a
  clear button); `imeAction` is the keyboard's action key (Search unless given: a replace field asks for Done). `modifier` lands on the box; `testTag` lands on the node that takes text, which screen readers
  name by the placeholder. `icon` replaces the magnifier (a find-and-replace field leads with
  its replace glyph), `keyboardActions` answers the keyboard's Search key, and `fieldModifier` lands on the editable
  field itself (a focus requester, hardware Enter and Escape in a find bar).
  A `TextFieldValue` form (Android) takes the same frame for a field that needs its selection or composing text
  (Code's find and replace fields, which act on committed text only); `icon = null` leaves the glyph out (`icon`
  may be `null` in this form only) and `textStyle` sets the text (Code's monospace body). It does not fill the
  width by itself: the caller's `modifier` sizes it.
- **Not for:** fields in native lists, the chat composer, the formula bar, the browser address field or text
  on a canvas. **Replaces:** field: `CodeSheetField`, `EditorFieldStyle`, `DialogTextField`,
  `OutlinedTextField`. Search: `CodeSearchFieldBox`, `CodeSearchField`, find-bar fields.

### SenkoSheetScaffold
- **Use for:** a task sheet: centred `headline` navigation title on iOS, the ✕ circle, a scrolling body on `paper`, one action
  pinned at the bottom.
- **iOS:** `SenkoSheetScaffold(title:closeID:close:content:footer:)`; the ✕ moves to the Duo side rail. A sheet
  that must be answered (tool access) passes `close: nil`: no ✕ and no drag indicator; its footer stacks two
  full-width actions. `SenkoSheetScaffold(verbatimTitle:titleID:close:content:footer:)` takes a title that is the
  request's own text, shown as written (an action confirmation's question): it is the body's first element, where a
  long question wraps (header trait, `titleID` on it), and that sheet keeps its drag indicator and a divider over the
  footer. The body scrolls in the space above
  the footer, so nothing sits under the pinned actions at any sheet height. `reveal:` (iOS) is a view id in the body
  to scroll to the top when it changes (Code's server sheet brings a new start card up).
  `fitsContent: true` makes the sheet as tall as its body and footer need, up to the full height (the new group
  chat sheet, a short form); beside the Duo side rail it keeps the full height, where the rail's ✕ belongs, and the
  system raises it to the full height while the keyboard is up. `footerFollowsKeyboard: false` lets the keyboard cover the footer and lift nothing:
  only for a sheet whose one field is the first thing in the body, which stays in view over the keyboard.
  **Android:** `SenkoSheetScaffold(title, closeTag, onDismiss, footer) { … }`, a full-height
  `ModalBottomSheet`, radius 28, title with heading semantics, footer above the keyboard; with no `footer` the
  bottom takes no space. Pin a full-width action with `SenkoActionButton(…, fillWidth = true)`.
  `fitsContent = true` (Android) makes the sheet as tall as its body and footer need (the new group chat sheet, a
  short form); it still rises over the keyboard, as every Material sheet does.
- **Not for:** quick edits, editor tool sheets or the Ask Senko panel. **Replaces:** `CodeSheetScaffold` on
  both; MCP form sheets and raw `ModalBottomSheet` forms.

### SenkoSheetHeader, SenkoSectionLabel, SenkoFootnote (Android)
- **Use for:** the media editors' own sheets (Photos' New image, Videos' sheets): a leading action, a centred
  title and a trailing action (✕ · title · Create, or title · Done), the sections' labels and the notes under
  fields. `SenkoSheetHeader`'s `modifier` places it (a tag, padding).
- **Android:** `SenkoSheetHeader(title, leading, trailing)`: at least 56 tall, 8 at the sides, the title centred
  in `titleMedium` with 96 clear on each side so it never runs under an action. `SenkoSectionLabel(text)`:
  `titleSmall` in `secondary`, 12 above and 2 below. `SenkoFootnote(text)`: `bodySmall` in `secondary`. They keep
  the Material roles they were drawn in before 1.0 (their letter spacing).
- **Not for:** task sheets (`SenkoSheetScaffold`). **Replaces:** `VideoSheetHeader`, `VideoSectionLabel`,
  `VideoFootnote` (they forward).

### SenkoAdjustRuler
- **Use for:** Photos' Adjust dials: a value set by where the finger is along a 48 control, previewed live while it
  moves. `SenkoAdjustRuler(label, value, valueRange, valueText, onDrag, onDragEnd, onSet, form, origin, nudge, tag, key, latestValue)`;
  `form` is `SenkoAdjustRulerForm.Ruler` (the default) or `Slim`.
- **Look:** `Ruler` (the phone): 1 × 16 ticks in `line` every 12, a 2 × 24 mark in `secondary` at `origin`, a 4
  ember fill from `origin` (or the range's start) to the value and a 4 × 34 ember bar for the knob, the travel 8
  inside each end. `Slim` (the wide row): a 4 track in `outline` (iOS `line`, the same colour), a 1 × 10 mark at
  `origin`, the ember fill and a 7 radius `ink` knob ringed in `surface`. Both forms are 48 tall. The drawing
  metrics are `SenkoAdjustRulerMetrics` (Android) and `SenkoAdjustRuler.Metrics` (iOS).
- **Behaviour:** only a horizontal drag moves it (`onDrag` on each move, `onDragEnd` on lift or cancel); a vertical
  drag is left to the panel's scroll. TalkBack hears the name and `valueText` and sets the value through `onSet`
  (a final change); the arrow keys step by `nudge` through `onSet`, from `latestValue` (the caller's live value, read
  when the key lands, so key repeats faster than a recomposition keep every step; the composed `value` when null).
  `Modifier.senkoAdjustable(…, latest, onSet)` gives a dial that shows the same value the same semantics and keys.
- **Readout:** `SenkoAdjustDialReadout(text, color)` is a dial's value inside its 44 ring: `labelSmall` medium
  with tabular figures, at most `micro`. Fit rule: a long value (−100) shrinks to fit the ring, down to 60% of
  `micro` (6.6 at the default text size), as iOS `.minimumScaleFactor(0.6)` on the same ring; it never wraps or
  clips.
- **Shrinking to fit:** the Style layer owns three fit rules: this
  readout (down to 60% of `micro`), `SenkoFitText` (down to `SenkoType.fitFloor`, 9) and the iOS tool row
  style's label (`SenkoToolRowStyle.labelMinScale`, two lines then down to 85%). On iOS the readout and the tool row
  are `SenkoFitScale.most` and `.slight`, and every other chrome label that shrinks names a `SenkoFitScale`. A
  label in a fixed room keeps its shrink; a label drops it only where the text can wrap instead.
- **iOS:** `SenkoAdjustRuler(value:range:origin:form:label:valueText:nudge:onSet:onDrag:onEnd:onStep:)`, the same
  look, metrics and behaviour (`form: .ruler` and `.slim` 48 tall, travel inset 8, a horizontal drag only, the arrow
  keys through `onStep`); `origin: nil` fills from the range's start with no mark. VoiceOver and UI tests meet a
  system slider in its place (`label`, `valueText`, one `nudge` per swipe, each change final through `onSet`).
  `SenkoAdjustDialReadout(text:color:)` is the readout: `micro` emphasis with tabular figures, capped at the default
  text size, shrinking to `minScale` 0.6 at most.
- **Not for:** an ordinary named value (`SenkoSliderRow`). **Replaces:** Photos' `AdjustSlider` drawing and the
  dial readout's `DIAL_MIN_SCALE`; iOS `ImagesAdjustSlider` and the dial's 11.5 monospaced readout.

### senkoQuickEditBar (iOS)
- **Use for:** a quick edit sheet: ✕ cancels (leading), ✓ confirms (trailing), both circles, in the Duo rail
  when it shows. `.senkoQuickEditBar(cancelLabel:confirmLabel:confirmDisabled:onCancel:onConfirm:)` inside the
  sheet's `NavigationStack`; the labels default to the localized Cancel and Done and are spoken, not shown.
  Android sheets use `SenkoSheetScaffold`.
- **Replaces:** system bars with text Cancel, Done and Save buttons.

### SenkoDialog
- **Use for:** a confirmation that blocks until answered.
- **iOS:** system: `.alert`, or `.confirmationDialog` for a choice of actions. **Android:**
  `SenkoDialog(title, text, actions, onDismiss)` with `SenkoDialogAction(label, icon, kind, onClick)`: a
  Material `AlertDialog`, radius 28, `dialog` elevation, `headline` title, compact `SenkoActionButton` actions
  with icons, end-aligned on one row when they fit side by side, otherwise stacked one per row in the same order
  (the primary, given last, at the bottom), each label wrapping inside its capsule. For a destructive confirm give the action `kind =
  SenkoActionKind.Destructive`. A `SenkoDialogAction` also takes `enabled`, `loading` and `tag` (a test tag
  replacing `senko-dialog-action.i`). Optional `content` sits under `text` for the fields or choices the answer
  needs; `properties` are the window's (no dismiss on an outside tap), and `modifier` sizes the dialog (with
  `usePlatformDefaultWidth = false`, a wide dialog for a long list, as History's delete confirmation). With no actions (answers stacked in
  `content`) no action row is drawn. There is no leading icon parameter. A null `title` draws none, for a message that is the whole answer
  (a task's "Save failed"). `SenkoDialogMetrics.fieldMinWidth` (280) is the least width of a field that is the
  whole content (a format code).
- **Not for:** detailed consent (a sheet) or a note that needs no answer (`SenkoPassingNote`). **Replaces:**
  Android raw `AlertDialog`, `SenkoAlertDialog` and its `DialogTextField` (both removed; a dialog's field is a
  `SenkoField`), the editor kit's `EditorRenameDialog` (removed), Slides deck dialogs.

### SenkoDialogCard (Android)
- **Use for:** a `SenkoDialog`'s card for a caller that places the window itself (Slides' hinge-safe dialog
  window). `SenkoDialogCard(title, text, actions, modifier, content)`: radius 28 on `surfaceContainer` with
  `dialog` elevation, content in `onSurface`, 280 to 560 wide, padding 24 and 16 between parts, `headline`
  title, `body` text in `secondary`, then `content`, then the compact icon actions as one end-aligned row when
  they fit side by side, otherwise stacked one per row in the same order (the primary, given last, at the
  bottom), each label wrapping inside its capsule (tagged `senko-dialog-action.i` unless they name a tag); no
  actions, no action row. `SenkoDialog`'s
  no-actions form draws this card in its window.
- **Not for:** a dialog with its own window (`SenkoDialog`). **Replaces:** Slides' own deck dialog card.

### SenkoEmptyState
- **Use for:** an empty library: a quiet, leading-aligned invitation with create or import actions.
- **iOS:** `SenkoEmptyState(title:message:symbol:senkoMark:wideActions:actions:)`. **Android:** `SenkoEmptyState(title,
  message, icon, iconTint) { actions }`. Moved unchanged from `SuiteEmptyState` (removed), with its
  shipped sizes, which are not yet type roles. iOS `wideActions`: the actions may run past the 472 text column's
  trailing edge, up to the page's trailing padding, so several full-size actions keep one row on a wide window
  (Code's library); the column keeps its place, and the caller's `ViewThatFits` still wraps them on a narrow one.
- **Not for:** an empty section (`SenkoSectionEmpty`). **Replaces:** `CodeSenkoEmptyState`.

### SenkoSectionHeader
- **Use for:** a section's name over its items, with "View all ›" to the full list (Home's Artifacts and On the web).
- **Look:** the name in `caption` emphasis `secondary` (a header), then at the trailing end "View all" and a small
  chevron in `caption` emphasis `ember`, small text and not a pill, a 48 touch target; 8 above, 4 below.
- **iOS:** `SenkoSectionHeader(title:actionID:viewAll:)`. Without `viewAll` it is the name alone (the Document menu's
  sections).
- **Not for:** a page title or a list's grouped section header (the system's).

### SenkoSectionEmpty
- **Use for:** an empty, error or "nothing here yet" section inside a page or group.
- **Look:** Android's small Settings empty state, which iOS ports (creator Q19): optional 24 ember icon, title
  in `body` emphasis `ink`, optional help line in `caption` `secondary`, optional action below, centred, 24 ×
  28 padding, 8 between lines.
- **iOS:** `SenkoSectionEmpty(title, systemImage:, message:) { action }`; the action closure is optional.
  `SenkoSectionEmpty(title: Text, systemImage:, message: Text?)` takes text that is already localized or not
  Senko's own words (a page's load error, an error's description) as `Text(verbatim:)`.
  **Android:** `SenkoSectionEmpty(title, modifier, message, icon, action)` (use named arguments), moved from
  `SettingsEmptyState` (removed); it keeps its shipped Material `titleSmall` / `bodySmall` styles (the Material
  theme's sizes are not yet switched to the type roles).
- **Not for:** a whole empty library (`SenkoEmptyState`). **Replaces:** iOS `ContentUnavailableView` and the
  web load error overlay (no forwarder on iOS; the call sites moved in Project 3); Android `EmptyRuns`,
  `ModelPickerEmptyState`, `VideoEmptyState`.

### SenkoSpinner and SenkoProgressBar
- **Use for:** loading with no measure; progress with a fraction.
- **Spinner:** ember 270° arc, 20 (16 small), stroke 2, one turn in 0.9 s. Screen readers hear it as in
  progress (iOS the localized "In progress"; Android the platform's indeterminate progress). Under reduce
  motion it does not turn; it pulses its opacity slowly so it does not look stuck. iOS `SenkoSpinner(.small)`;
  Android `SenkoSpinner(size = SenkoControl.Spinner.small, color = …)`. On iOS it is one element on a fixed
  square of its nominal size (20, 16 small), the ring's stroke inset to fit inside it, clipped to it, so its frame
  does not follow the turning arc and no caller grows.
- **Bar:** 4 tall, ember on `raised`, 0 to 1. iOS `SenkoProgressBar(value:)`; Android
  `SenkoProgressBar(progress = { … })`. With no fraction, `SenkoProgressBar()` on both platforms is the
  indeterminate bar (a page loading, a download of unknown size): an ember segment slides from the leading edge
  to the trailing one, and screen readers hear progress with no measure (iOS "In progress"); a shorter parent sets
  its thickness (the browser's 2 strip). Under reduce motion it does not slide: the whole bar pulses its opacity
  slowly, as the spinner does.
- **Not for:** chat activity dots, playback position, or anything over camera and media. **Replaces:** plain
  or tinted `ProgressView`, `CircularProgressIndicator` and `LinearProgressIndicator`.

### SenkoBanner
- **Use for:** a one-line notice above a canvas or content: ember glyph (the Senko mark by default), text,
  optional detail and progress, trailing actions, on a light ember card with radius 12.
- **iOS:** `SenkoBanner(text:message:symbol:floating:detail:progress:twoLines:lines:severity:actions:)` with
  `SenkoBannerProgress`; `twoLines` (or `lines: .two`) lets a sentence take two lines, as Android's `wrapLines`
  (the chat error); `lines: .all` shows every line (the suspended-tasks strip);
  `lines: .wrap` never truncates; the actions stay beside the text only while the text column keeps at least half
  the banner's content width, otherwise they go under the text in one row, trailing-aligned with the primary last,
  and stack (trailing, same order) only when that row does not fit (the interruption notice, Voice's notices).
  Every form follows the same move: beside the actions the text keeps at least a third of the content width
  (`SenkoBannerRules.arrangement`), otherwise the actions go under it in one row, then stacked. The banner decides
  from the width it is offered, in one layout pass (no measured state; only whether the progress bar shows reads the
  measured width). With no width offered (a scroll view, `fixedSize`) it lays out beside, at its ideal size. At the
  accessibility text sizes every form shows the whole text, and labelled actions go under it at every width (an
  icon-only dismiss may stay beside). A stacked action column takes the content width less the bar, so its labels
  wrap between words.
  `severity: .warning`/`.error` makes the glyph speak "Warning"/"Error". Type: one role on both platforms, `body`
  (15, Android `labelLarge`; `SenkoBannerRules.textType`): the text, detail and action labels in its emphasis
  (medium) form (Android draws its action labels SemiBold over `labelLarge`: open). iOS only: `message` makes
  `text` a title (Android has no title + message form): the title in `body` emphasis ink, the message under it on
  its own line in `body` secondary, read as one element
  "title, message" (the interruption notice). Insets: 12 leading (14 floating); trailing 4 only when an icon
  button (✕, a chevron) ends the actions, since its 48 target brings its own inset; text or a labelled action at
  the edge (no actions, a labelled last action, or the stacked form) takes the leading inset. The banner reads the
  edge from its last action (wider than tall: labelled); `actionEdge:` only overrides that. When the actions sit
  under the text the top inset is the leading inset; beside them it is 6 over several lines and 0 over one. Under
  an action row whose last action is labelled, the bottom inset matches the sides, so a capsule that fills its
  target at the largest sizes keeps clear of the card's edge. `textIdentifier:` puts an accessibility identifier on the text element (text, message
  and detail, read as one), so a notice keeps its text's id (`sheets.notice.text`, `slides.moretools.error`).
  **Android:** `SenkoBanner(text, icon, tag, floating, detail, progress, wrapLines) { actions }`, with
  `SenkoBannerAction(label, icon, enabled, tag, onClick)` for its actions. Moved unchanged from `EditorBanner`
  and `EditorBannerAction` (both removed).
- **Not for:** a note that goes away by itself or a blocking question. **Replaces:** chat error strip, wait,
  Voice and interruption banners, code intelligence, Slides and Sheets notices.

### SenkoPassingNote
- **Use for:** a short confirmation that goes away by itself ("Copied"). One at a time; a new note replaces
  the one showing; read out by VoiceOver and TalkBack.
- **Look:** `surface` capsule, `line` border 1, 16 horizontal and 10 vertical padding, a 16 `ink` icon and
  `footnote` emphasis `ink` text, `raised` shadow; a long text wraps inside the capsule (no line limit; on iOS the
  window less 24 is its widest, with no fixed cap); it fades in and rises `motion.rise` over `motion.standard`
  and fades out over `motion.quick` (no movement and no fade under reduce motion; see Passing note under Micro
  animations); shown for `motion.toast.short` by default. Follows the in-app text size.
- **iOS:** `SenkoPassingNote.show(text, systemImage:, duration:)`, over the key window, 48 above the bottom
  safe area and above the keyboard while it is up; touches pass through it. `duration: nil` holds it (a pull still running) until a new
  note replaces it or `SenkoPassingNote.dismiss(id)` takes it away; `show` returns that id, and `dismiss` leaves a
  newer note alone. **Android:** `val
  notes = rememberSenkoPassingNoteState()`, `SenkoPassingNoteHost(notes)` where it should sit, then
  `notes.show(text, icon)`. A screen whose nested content (Markdown, the text selection bar) cannot take a
  parameter provides `LocalSenkoPassingNotes provides notes` beside its host (the chat screen, the editors' Ask
  Senko panel; a Markdown file preview hosts its own); that content reads it, and reading it with no provider
  throws, so a note is never dropped silently.
- **In place (iOS):** `SenkoInPlacePassingNote(text: $text, systemImage:, duration:, identifier:, restartKey:)` draws
  the same capsule with the same motion, announcement and default duration where the caller puts it (the terminal's
  joined-paste note above its key bar; Sheets' note over the grid's foot), under the caller's accessibility
  identifier; it shows while `text` is set and sets it back to nil after `duration` (`nil` holds it); `restartKey`
  starts the duration again for the same text. Touches pass through it.
- **Not for:** errors that need action (`SenkoBanner`, `SenkoDialog`). **Replaces:** iOS `SenkoToast` and the
  sync and share toasts; Android `SheetsToast`, snackbars and `Toast.makeText` calls on Senko screens.

### SenkoBadge
- **Use for:** a short status label. Tone success, warning, ember, error or neutral (`secondary`): capsule, 8
  × 3 padding, the tone at 15% behind a one-line `caption` emphasis label in the tone. Keep it to a word or
  two. Pick the tone by meaning (creator Q11): done is success, active is ember, failed is error, needs
  attention is warning, anything else neutral.
- **iOS:** `SenkoBadge(text, tone:)`; `SenkoBadge(text, tone:, monospacedDigits: true)` keeps figures from shifting as
  they change (a measured time); `SenkoBadge(verbatim:tone:)` for a status already localized or the data's own
  word (a score card's period, a parcel's status). `systemImage:` adds the `icon.small` glyph in the tone before the
  label, 4 gap, as Android's `icon` (Code's ↑ to push and ↓ to pull). `SenkoBadge(count:)` is the filled count form for a number of
  new things on a control's corner (the chat's downloads button): an `error` capsule at least `icon.control` (18) square, the count
  in `micro` emphasis `onError` with monospaced digits; it rolls to a new number (Count rolls).
  **Android:** `SenkoBadge(text, tone)` with `SenkoTone`;
  `icon` adds an `icon.small` (12) glyph in the tone before the label, 4 gap, for a badge whose direction the glyph
  carries (Code's commits to push ↑ and to pull ↓); the badge reads as one item. `SenkoBadge(count)` is the filled
  count form, with the same look and roll as iOS (Count rolls, `SenkoRollingCount`).
- **Not for:** chips the user taps. **Replaces:** `TrackStatusChip` and the Git and server badges.

### senkoCard
- **Use for:** a card surface: `surface` fill, `line` border 1, radius 12, or 18 with `large`; no padding. iOS
  `.senkoCard(large:fill:)`, Android `Modifier.senkoCard(large = …, fill = …)`: on both, `fill` set to `promo`
  makes a promotion card (Home's plan invitation, `SenkoSubscriptionCard`). iOS `border: false` is the borderless
  form, the fill and corner only, not clipped: tiles and groups on a sheet that had no outline (the browser menu).
  Android `accent = true` (iOS `.senkoCard(accent: true)`) draws the one border in `primary` (ember) instead of
  `line`, for a card that waits on the person (Code's approval card and its banner, a language-server card ready to
  start).
- **Not for:** Settings groups, editor panels, menus. **Replaces:** `chatRichCardSurface` (iOS),
  `richCardSurface` (Android), `codeCardSurface` and the tool cards.

### SenkoChoiceRow
- **Use for:** pick one from a list; the chosen row shows a trailing ember check; at least 48 tall.
- **Check:** its room is always reserved, so choosing never rewraps the title, and it draws (pattern "Check mark
  draws": `SenkoDrawnCheck` on both platforms; on Android in the kit row's 22 frame).
- **iOS:** `SenkoChoiceRow(title, detail:, isSelected:, action:)`. **Android:** `SenkoChoiceRow(title,
  selected, onSelect, subtitle, icon)`, forwarding to the Settings kit `ChoiceRow`; `leading` replaces the icon with
  the caller's content, and `userContent = true` marks title and subtitle as the person's or data text (a chat title,
  a path, a model name), each read in its own direction rather than the app's. `SenkoChoiceRow(title,
  onClick, subtitle, icon)` is the action form for a list whose rows act at once (insert this chart type, go to
  this slide): a button to TalkBack with no selected state, no check frame, its icon muted (`onSurfaceVariant`),
  and 48 dp tall at least with 8 dp vertical padding (a dialog's list), where the selection form keeps the
  Settings row's 60. `enabled = false` dims it and ignores taps (Photos' anchor list while the editor is busy).
- **Not for:** on/off settings (system switch rows). **Replaces:** iOS `PickerChoiceRow` and
  `FolderPickerRow`; Android `RadioButton` rows.

### SenkoCheckbox (Android)
- **Use for:** a check box in a selection list or a menu row (History's and Files' select mode, Code's replace
  preview, Slides' multi-select) and a rich card's done state.
- **Look:** the platform check box in Style colours: checked fills `ember` with an `onEmber` check, unchecked is a
  `secondary` outline, disabled is the platform's dimmed form. `destructive = true` fills `error` with an `onError`
  check, for a list of what an action will delete (History's delete dialog).
- **Android:** `SenkoCheckbox(checked, onCheckedChange, modifier, enabled, destructive)`; `onCheckedChange` null
  draws the state for a row that is itself the toggle. `senkoCheckboxColors(destructive)` gives the same colours to
  a caller or test that reads them. iOS has no check box (a list uses `SenkoChoiceRow` or the
  system edit mode).
- **Not for:** on/off settings (system switch rows) or a pick-one list (`SenkoChoiceRow`). **Replaces:** raw
  Material `Checkbox`. A Markdown task box in a message keeps the message's link colour (Chat content).

### SenkoRowGlyph (iOS)
- **Use for:** a row's leading glyph column (Settings rows, Home lists). `SenkoRowGlyph(symbol, size:
  SenkoIconSize.control, width: .settings, square:)` or `SenkoRowGlyph(width:) { glyph }`: a fixed icon-size glyph in a
  fixed column, so every title starts at the same x; neither grows with Dynamic Type. The column is a named
  `SenkoGlyphColumn`, never a number: an icon token (`.small` … `.hero`), `.settings` (28, the default) or `.circle`
  (`SenkoControl.Circle.diameter`, 40, a round glyph tile). `SenkoRowSymbol` is the
  symbol view the first form draws (`systemName`, `size`, `weight`), named for a caller's generic type. **Replaces:** per-row
  `@ScaledMetric` columns and `minWidth` glyph frames. Android rows size the glyph in `dp` and need none.

### SenkoSettingsRow (iOS)
- **Use for:** a Settings or editor list row's label: `SenkoSettingsRowLabel(title:symbol:status:color:)` or
  `(verbatim:detail:symbol:color:)`, a `SenkoRowGlyph` and a `body` emphasis title (detail in `footnote` `secondary`,
  status in `caption` emphasis ember), at least 48 tall. `color` is the row's tone and colours glyph and title: `ink`
  by default, `ember` for an action row (Automations' Run now), `error` for a destructive one. A disabled row draws at
  `opacity.disabled`. At the accessibility text sizes the glyph sits above the title, so the title has the row's
  full width and never breaks inside a word ("Integrations", "New automation").

### SenkoEntryButtonStyle (iOS)
- **Use for:** a large tappable entry drawn by its own label (Home tiles, template and app cards). **Look:** the
  label as drawn, dimmed to `pressed` (85%) and scaled to 97.5% while pressed (no scale under Reduce Motion,
  over `motion.quick`; Press); nothing else. **Not for:** actions (`SenkoActionButton`).

### SenkoMark
- **Use for:** Senko's own actions, recommendations and answers, in ember. Never sparkles.
- **iOS:** `SenkoMark.image(size:)`, `SenkoMark.uiImage(size:)` (the old `SenkoMarkIcon` alias is removed). The size is a
  named `SenkoMarkSize`, never a number: an icon token (`.small` … `.hero`), `.mode` (20, the mode control's glyph),
  `.emptyState` (35, an empty state's mark) or `.lockup` (56, the mark above the "Senko" wordmark).
  `SenkoMark.scaledImage(base:relativeTo:upTo:)` grows a named size with a text style, capped at another named
  size; the scaled metric lives inside the Style layer, so app code never passes a number (the check's `icon-size`
  rule also flags one). **Android:** `SenkoMark(size = SenkoIconSize.control)`; a `<n>.dp` size is an `icon-size`
  finding.
- **Replaces:** direct `Image("SenkoMark")` uses on iOS and the drawable on Android.

### Editor chrome (Android)
- **Use for:** the chrome around a document editor's content (Docs, Sheets, Slides): the bars, headers, tabs and
  tools. The page, grid and slides stay the editor's own. All in `SenkoEditorChrome.kt`; sizes in
  `SenkoEditorMetrics` (tool 44, field 44, tool row 52, stacked label line 13).
- **Title:** `SenkoEditorTitleButton(app, title, state, onClick)`, the title in an app shell's bar: the name in
  `headline` with a small chevron, the save state under it in `caption` (`error` for a failed save), at least 48 tall. A
  tap opens the shell's menu, where the name is changed. The bar around it is the
  [Office app shell](#office-app-shell)'s or the studio one's.
- **Keyboard bar:** `SenkoKeyboardBar(toolsTag, trailing) { tools }`, 12 sides and 6 top and bottom; the tools
  scroll sideways in their own row and `trailing` (Ask Senko) stays at the end. In the Office app shell the app
  supplies `tools` and the shell owns `trailing`.
- **Tools:** `SenkoToolButton(icon, contentDescription, on, onClick, filled, enabled, selectedTrait)`, a 44 tile in a 44 slot (the ribbons'
  fit tables count on it) whose touch target is the 48 minimum, centred over the slot; radius 12, 24 ink glyph, `raised` when off and filled (clear on the keyboard bar), ember at `opacity.toneFill` with an ember glyph
  when on; TalkBack hears On or Off (`on = null` for an action with no state); `selectedTrait` adds the selected state
  on top (a tool that is one of a set). `SenkoStackedToolButton` puts an 18
  glyph over a `micro` label of two lines at most (a ribbon's table commands); with `selected` it is a tool that
  stays chosen (Photos' tool strip and wide tool column): chosen, it fills ember at `opacity.toneFill` with an ember
  glyph and label, and TalkBack hears it selected; a tool that stays chosen clips to radius 12, a command to 8.
  `singleLine` keeps the label on one line for a bar that scrolls sideways rather than squeeze its tools at a large
  text size (Photos' phone strip); `sidePadding` (default 2) widens the tile's side room (Photos' strip: 8, so
  neighbouring labels keep a gap); `tint` colours an unchosen tool (Photos' strip: `secondary`); `alignTop` keeps a row's
  glyphs in line when one label takes two lines. `SenkoToolRow(icon, label)` is a
  format sheet's full-width row, an ember glyph and ink label on `raised`, radius 12, 52 tall (`compact`: as wide
  as its content, 48 tall; `minHeight` overrides the height: a 44 field row), with `selected` for a radio
  choice, `highlight` for the ember fill, `trailing` at its end (a check) and `onClickLabel` for the action TalkBack
  names (Clear Formatting's "clear"). Its label is Material `bodyLarge`.
  `SenkoMenuField(text)` is a value on `raised` with a ▾ that opens a `SenkoMenu` (at least 44 tall; `fitText`
  for a ribbon); its value is Material `bodyLarge`, whose letter spacing the ribbons' fit tables measure. `SenkoMenuToolButton(icon, contentDescription, stateDescription)` is a ribbon glyph with a ▾,
  read as a drop-down list. `SenkoAskButton(contentDescription, onClick, label, working)` is Ask Senko with the
  ember Senko mark: a `SenkoIconButton` holding a 24 mark, or with `label` a 48 capsule with an 18 mark and ink
  label; `working` turns its ring. `promoted = true` (with a label) is the media editors' header pill: an ember
  capsule at `opacity.toneFill` with the label in ember `labelLarge` medium, so Senko's own action keeps its ember
  emphasis beside the ink header buttons (Photos' and Videos' wide headers).
- **Panel header and tabs:** `SenkoPanelTabs(selected, onSelect, tabs, groupTag)`, a 48 capsule outlined in
  the theme's `outline`, segments sized by their labels' lengths, the selected one ember at `opacity.toneFill` with
  an ember Material `labelLarge` label; one group of tabs for TalkBack. `SenkoPanelHeader(…, oneRowWidth) { actions }` puts the
  tabs and the actions (on the Office app shell only Close) on one row from `oneRowWidth`, and stacks the actions above
  full-width tabs when narrower, so a label is never cut.
- **Find bar:** `SenkoFindBar(query, onQuery, placeholder, fieldTag, count, canStep, previousLabel, nextLabel,
  onPrevious, onNext, …) { trailing }`: an optional `leading` (the replace toggle), a `SenkoSearchField` taking
  the room left with the count ("2 of 5", `footnote` `secondary`) inside it at its end, previous and next as
  `SenkoIconButton`s, then `trailing` (Done or Close); `below` is a second row (replace). On a phone a replace
  row puts its answers on a row of their own under its field, so the field keeps its width. `onSearch` answers the
  keyboard's Search key (next by default), `fieldModifier` goes on the editable field (a focus requester, hardware
  keys), and `countTag`, `previousTag` and `nextTag` tag the count and the two steps for a caller's tests.
- **Shell title:** `SenkoEditorTitleButton(app, title, state, onClick, stateIsError, detail)` is an app shell's title:
  one button at least 48 tall, leading, the name in `headline` with a 12 chevron, then `detail` and the state in `caption`.
  The name is cut first, in the middle. TalkBack names the tap "Document menu" or "Project menu" (`app.menuLabel`).
- **Action tile:** `SenkoActionTile(label, icon, onClick, enabled, note)`, an ember glyph over a `caption` label on a
  `senkoCard`, at least 62 tall; the row shares its width out. `note` is why it is off, read after the label.
- **Tool dock:** `SenkoToolDock(items)`, at least 52 tall on `paper` under a `line` hairline: the tool groups, icon over
  label, then the one action in ember at the end. `holdMenu` is what a long press opens. A label shrinks before it cuts.
- **Not for:** the document content, the Sheets formula bar and grid, slide thumbnails. **Replaces:** Office's
  `FormatButton` and `Tabs` (they forward), Slides' `MenuField` (removed), the format sheets' headers, `OfficeFindBar`'s and Sheets' find rows, and
  the editors' own top bars and keyboard bars (the Office names forward).

### Editor chrome (iOS)
- **Use for:** the chrome around Docs' and Sheets' content, in `SenkoEditorChrome.swift`. The page and the grid stay
  the editor's own; the keyboard bar (the system `UIToolbar` input accessory) and a panel's tabs (the system segmented
  `Picker`) are system chrome and have no drawn component.
- **Title:** `SenkoEditorTitle(app:title:state:stateIsError:form:action:)`. The default form, `.row`, centres the
  filename in `headline` ink, with a small ember glyph and app name (`App`: Docs, Sheets, Slides, Photos, Videos, Code)
  beside the save state in `caption` (`secondary` or `error`). At accessibility sizes allow two lines of `title` and
  stack the context in `footnote`. The row is one rename button.
- **Title, `.bar` form:**
  - Use for: the title in the Office app shell's document bar (iPhone and wide): the name with a small chevron, the
    save state under it in `caption`, 48 tall. A button, read with the hint "Document menu", or "Project menu" when
    `app` is Photos, Videos or Code.
  - `detail` (optional; the `.line` form too): a few words in `caption` `secondary` before the save state (Code's Git
    branch). A long one is cut in its middle; the save state stays whole.
  - Not for: renaming on tap (the Document menu holds the name field), or a screen with no Document menu.
  - Replaces: the `.row` form and the navigation bar above it in the Docs, Sheets and Slides editors.
- **Title, `.line` form:**
  - Use for: the title line of the Office app shell on Duo folded: name, chevron and save state on one line,
    leading-aligned, 44 tall. The name truncates before the state. A button, with the same hint.
  - Not for: a layout where the title shares a bar with buttons (`.bar`).
  - Replaces: the folded editors' `.row` title.
- **Action tile:** `SenkoActionTile(title, symbol:, id:, action:)`.
  - Use for: the Document menu's row of actions (Share, Export, Print, Copy): an ember glyph over the label on
    `surface` with a `line` border, at least 62 tall.
  - Not for: a standalone action (`SenkoActionButton`), a list row (`SenkoSettingsRow`) or a large entry drawn by its
    own label (`SenkoEntryButtonStyle`).
  - Replaces: the Share and export rows of the editors' More menus.
- **Tool dock:** `SenkoToolDock(items:)`.
  - Use for: an editor's tool groups on phones and Duo folded: icon over label, 52 tall, attached to the bottom edge
    on `paper` with a `line` hairline over it. At most four groups and one action (`isAction`), which sits last and
    draws in `ember`. A selected item is ember on the tone fill; an unavailable one is `secondary`.
  - An item with `menu` rows (`ShellMenuRow`) shows them as the system context menu while held, and as VoiceOver
    actions; its tap is unchanged. A bar button takes the same menu with `.senkoHoldMenu(_:)`.
  - Not for: workspace modes (`SenkoModeControl`), wide windows (the ribbon) or a floating card.
  - Replaces: `OfficeToolBar` and each editor's own tool bar items.
- **Ask pill:** `SenkoAskPill(working:on:action:)`: Ask Senko at the end of an editor's ribbon tab row (Docs, Slides,
  Sheets) or of an app shell's bar from 600 wide (under that, the mark alone), the ember Senko mark and "Ask Senko" in ember `body` emphasis on an ember capsule at `opacity.toneFill`, at
  least 44 tall; `working` turns the mark's ring. `on` (iOS), only where a tap also puts the panel away (Code): ember fill
  and `onEmber` mark and label while the panel is open. While the ribbon shows, the editor's bar and Duo's rail have no Ask.
- **Panel header:** `SenkoPanelHeader { tabs } actions: { … }`: the tabs at their own width beside the actions
  (`SenkoIconButton`s with `tone: .ember` for Undo and Redo, `SenkoCloseButton`) while they fit whole, else the actions
  on a row of their own above full-width tabs. In the Office app shell's tool panel the only action is Close, and
  the segments are as wide as their names; names too long even so scroll sideways, so none is cut.
- **Find bar:** `SenkoFindBar(query:placeholder:count:focus:ids:onSubmit:onPrevious:onNext:) { trailing } below:
  { … }`: a search well (18 magnifier, `body` query, `footnote` count with monospaced digits) taking the room left,
  previous and next as `SenkoIconButton`s (⌘⇧G, ⌘G), then `trailing` (replace toggle, Done); `below` is the replace
  row. `.senkoFindWell(focused:)` draws a second field (Replace with) in the same well.
  While the well would be narrower than `SenkoFindBar.wellMinWidth` (160), `trailing` moves to a row of its own under
  the field, trailing-aligned, so the query never narrows below its width before 1.0 (the Duo's outer display).
- **Field and answers:** `SenkoFieldAnswersRow(minFieldWidth:) { field } answers: { … }` keeps the answers beside a field
  while the field keeps `minFieldWidth`, else puts them on a row of their own under it, trailing (the replace row's
  Replace and All); on that row they stay side by side while they fit, else stack, trailing (the largest sizes). The
  field stays in place, so it keeps its focus.
- **Tool row:** `SenkoToolRow(title, symbol:, action:)`, Android's `SenkoToolRow` on iOS: a format sheet's full-width
  row (Sheets' Merge and Auto-fit), an ember 18 glyph and an ink `headline` plain label leading on `raised`, radius 12,
  at least 48 tall, the label wrapping to two lines; disabled, glyph and label go `secondary`.
- **Tool row button style (iOS):** `.buttonStyle(.senkoTool)` (`SenkoToolRowStyle`) draws a panel's text action on the
  same raised tile: the caller's `Label` leading in `body` emphasis, `ink`, `s12` side and `s6` top and bottom padding,
  at least 48 tall, two lines then down to 85%; a destructive role (Remove point, Delete anchor) draws the label in
  `error` on the tile. Pressed dims the tile to 85%; disabled dims the row to 40%. Photos' panel actions and path
  controls and Videos' curve points; Android's `ImagesPanelAction` tile. Not a capsule action.
- **Replaces:** Docs' title row and `OfficeFindBar`'s own drawing, the Docs and Sheets format sheets' headers.

### Studio chrome
The parts of the [Studio app shell](#studio-app-shell) in Photos, Videos and Code.

- **Tool strip:** `SenkoToolStrip(items:axis:action:label:id:)`, in three axes: `strip` (64 tall along the bottom),
  `column` (60 wide, 52 tiles) and `rail` (80 wide, labels may take two lines; its rule runs to the window's bottom
  edge, under the home indicator).
  - Use for: the tools or modes of an app on the [Studio app shell](#studio-app-shell): icon over label on `surface`.
    Selected: the tile on `raised`, icon and label in `ink`, the icon semibold and the label in Manrope's medium form,
    its heaviest here (the column's `micro` label is always medium). Unavailable: dimmed to `secondary`. One optional
    action comes last, in `ember`, with its rows while held. While each item's share of the strip is
    at least 56 wide (growing with the text), the tiles share its width; under that, the strip scrolls sideways and
    snaps to whole tiles, about 64 wide. The selected tile is brought into view, also when a strip, column or rail gets
    less room. It stops growing at the largest standard text size; a long press shows the large-content viewer. A
    `line` hairline is on the edge toward the stage: the top, the column's trailing edge or the rail's leading edge.
    Its accessibility frame is the strip's own bounds, so it ends where the strip does (at a book fold, too).
  - Not for: an Office editor's tool groups (`SenkoToolDock`), navigation tabs or settings choices.
  - Replaces: Photos' tool tiles, `VideoToolTile`, and `SenkoModeControl` in Code's workspace.
- **Tool strip on Android:** `SenkoToolStrip(items, label, tag, axis)` has the same three axes, sizes and looks, with two
  differences: it has no action slot, and a strip that scrolls doesn't snap. A long press shows the tool's name.
- **Stage bar:** `SenkoStageBar(_:line:content:)`, a `.bar` form 48 tall and a `.status` form 30 tall, on `surface`
  with one `line` hairline on the edge the app names (top unless given). It is a frame only: the row brings its controls
  and side padding, and makes the bar taller only when it needs more height (it stacks at accessibility text sizes).
  - Use for: the Studio shell's stage bar and context bar, and Code's status line.
  - Not for: the project bar (`ShellBar`), a keyboard bar or a find bar (`SenkoFindBar`).
  - Replaces: the bar frames Photos, Videos and Code draw around these rows.
  - Android: `SenkoStageBar(form, lineBelow) { row }`.

### Office app shell
- **Use for:** the frame of a document editor in Docs, Sheets and Slides, and of any editor added after them.
  `OfficeShell` (`src/ios/Office/Shell/`, Android `office/shell/`) is one container: the editor fills named slots and draws no bars of its own.
  Every command has one home, the same in all three apps.
- **Not for:** Photos, Videos and Code, which have the [Studio app shell](#studio-app-shell); Vectors and the other
  apps; or the documents list (`OfficeDocumentsView`).
- **Replaces:** the frame each editor assembled from `OfficeEditorHeader`, `OfficeToolBar` and `OfficeFoldedRail`,
  with its own rail buttons, More menu, top bar, tool bar items and hide rules.

The shell has no per-app switches: app differences come in through the slots. Phone surfaces are attached to the
screen's edges, not floating cards, and no bar appears or disappears while reading or scrolling. Everything sits on
`paper` with `line` hairlines.

#### Zones
Four zones, top to bottom: the document bar, the app's top strip, the canvas with the app's bottom strip under it, and
the tool dock. Wide windows have the ribbon under the document bar and no dock.

Phone:

```
+------------------------------------------+
| X   Name v            Undo  Redo  Ask    |  document bar, 48
|     Saved                                |
+------------------------------------------+
| top strip (optional)                     |
+------------------------------------------+
|                                          |
| canvas                                   |
|                                          |
+------------------------------------------+
| bottom strip (optional)                  |
+------------------------------------------+
| Group   Group   Group   Group    Action  |  tool dock, 52
+------------------------------------------+
```

Folded (Duo folded, buttons in the side rail):

```
+------------------------------------+------+
| Name v  Saved                      | (X)  |  title line, 44
+------------------------------------+      |
| top strip (optional)               | Undo |
+------------------------------------+ Redo |
| canvas                             | Ask  |
+------------------------------------+      |
| bottom strip (optional)            |      |
+------------------------------------+      |
| Group  Group  Group  Group  Action |      |  tool dock, 52
+------------------------------------+------+
```

Wide (Duo unfolded, iPad):

```
+---------------------------------------------------------+
| X   Name v                        Undo  Redo  Action    |  document bar
|     Saved                                               |
+---------------------------------------------------------+
| ribbon tabs                                  Ask Senko  |
| ribbon tools                                            |
+---------------------------------------------------------+
| top strip (optional)                                    |
+---------------------------------------------------------+
| canvas                                                  |
+---------------------------------------------------------+
| bottom strip (optional)                                 |
+---------------------------------------------------------+
```

**Document bar.** It holds Close, the title, Undo, Redo and Ask Senko (on wide, Ask Senko is the ribbon's pill); on
phones, nothing else. Its three forms, the side rail and the title's behaviour are in
[App shell top](#app-shell-top). What is the Office shell's own:

- Phone: in a narrow iPad window ✕ is joined with "Open in new window", as on wide. There is no navigation bar above
  the bar.
- Folded: the dock, or whatever is last without it, sits by the screen's bottom edge: its labels keep 8 above the home
  indicator, in place of the full bottom safe area.
- Wide: the app's action is Slides' Play. The ribbon follows the bar, with the Ask Senko pill at the end of its tab
  row. No Find button. On iPad, where the screen opts in with `opensInWindow`, ✕ is joined with "Open in new window"
  (`SenkoJoinedControl`) at the bar's leading end, in its own capsule.
- When the last save fails on iOS, Close differs by app. Docs and Sheets stay open and offer "Close Without Saving" (Docs asks
  which version to keep when the file changed elsewhere). Slides saves each change as it is made: one that could not be
  saved shows "Not saved" in the title, and Close closes without asking.

**Document menu** (`ShellMenu`). Its form, five sections and tile order are in
[App shell top](#app-shell-top). The last section is "Document". What each app puts in them:

- **Actions.**
  - Share sends the document in its native format (Word, Excel, PowerPoint).
  - Export offers the app's other formats (PDF, Markdown, images, Slides' More Formats and Export Options).
  - Print opens the system print flow. Docs prints its PDF export; where that is not a small job on a platform, Docs
    leaves the tile out.
- **View.** Zoom (−, value, +), the app's view toggles, then Find.
  - Docs shows Zoom in page mode only; the reflowed phone layout has no zoom row. A zoom the user sets overrides the
    automatic fit until the document is closed and is not remembered.
  - Docs: Reading View, Outline. Sheets: Gridlines. Slides: the View items (modes, gridlines, guides, ruler,
    grayscale, notes, object list).
- **App section.** Slides' is "Review": Comments, Spelling, Accessibility, Compare. Docs and Sheets have none.
- **Document.** Info, the app's Preferences, About (Slides), then Delete. Sheets' Info gives the sheet count,
  modified date and size. An app with no preferences has no Preferences row (Docs and Sheets).

**App strips.** The only chrome an app owns. The shell gives the two slots and draws their hairlines; an empty strip
has none.

- **Top strip**, under the document bar (on wide, under the ribbon): Sheets' formula bar; Docs' find bar and agent
  banner while active; Sheets' find bar (`SenkoFindBar`) above the formula bar; Slides' master rail while editing
  masters.
- **Bottom strip**, above the dock: Sheets' sheet tabs; Slides' thumbnails, and its notes and object list when shown.
- Slides' floating canvas tools are Select Multiple and Draw in one capsule over the canvas corner, with no reserved
  band. Zoom is in the Document menu; pinch still works.

**Tool dock and tool panel.** Phone and folded only; wide uses the ribbon. The dock (`SenkoToolDock`) holds up to four
tool groups and one optional app action at the trailing end, in `ember`.

| App | Groups | Action |
| --- | --- | --- |
| Docs | Format, Insert, Styles, Review | none |
| Sheets | Format, Cells, Data, Insert | Function (types "=") |
| Slides | Format, Insert, Design, Animate | Play (from the current slide; long press offers From Start and the Slide Show items) |

- Tapping a group opens the **tool panel** (`OfficeToolPanel`), one shared sheet. Its header is a segmented control of
  the app's groups, so the group changes without closing, and a close button. No Undo, Redo or Ask Senko.
- The panel body is the app's content for that group. Docs' Layout tools are a section of Format.
- Detents: a compact height of 320, the same in the three apps, and large. On a window at least 700 wide that is not
  using the ribbon, the panel is a 320 side panel.
- On Android the sheet is drawn inside the editor's own window, with no scrim: the canvas above it stays in use. Dragging
  its grabber or header sizes it, and down from 320 closes it, as Back does. An editor passes `onTop` in `OfficeTools` to
  keep its selection above the sheet.
- Slides keeps "More Tools…" at the foot of its panels only.

#### Slots

| Slot | Required | Holds |
| --- | --- | --- |
| document | yes | app, name, save state and whether it is an error |
| commands | yes | Close, Undo, Redo and Ask Senko, and whether each can run |
| menu | yes | the Document menu's rows and actions (`ShellMenu`) |
| canvas | yes | the page, grid or slide |
| top strip | no | the app's bar under the document bar |
| bottom strip | no | the app's bar above the dock |
| groups | no | up to four tool groups, each with its panel body |
| action | no | one app action, with an optional long-press menu |
| ribbon | no | the wide layout's ribbon tabs and tools |
| keyboard tools | no | the app's formatting buttons at the leading end of the keyboard bar |

An editor on the shell may not draw navigation bar items, `sideRailActions`, bottom bars or a More menu. Context menus
on a selection (grid cell, slide object) and keyboard shortcuts stay.

#### Layout rule
The shell decides the layout once (`OfficeShellLayout`) and passes it to its slots.

| Case | When |
| --- | --- |
| `wide` | the window is at least 600 wide and 480 tall with a regular horizontal size class (Android: at least 600 × 480 dp), and the app's `supportsWide` is true |
| `folded` | not wide, and the Duo side rail is present |
| `phone` | everything else |

- A phone in landscape stays on `phone`.
- An app passes `supportsWide: false` for a state that cannot take the ribbon. Docs does while it is not in page mode,
  so no ribbon sits over the reflowed canvas.
- The Mac window takes the wide form as it falls out; it has no rules of its own.

#### Command homes

| Command | Home |
| --- | --- |
| Close, Undo, Redo, Ask Senko | Document bar or rail (on wide, Ask Senko is the ribbon's pill) |
| Share, Export, Print, Copy, Rename | Document menu |
| Zoom, view options, Find | Document menu, View |
| Info, Preferences, About, Delete | Document menu, Document |
| Formatting and inserting | Tool dock and panel on phone and folded, ribbon on wide |
| Function, Play | The dock's action on phone and folded; Play is in the bar on wide |

A command is never reachable from two visible places in one layout. Context menus and keyboard shortcuts are not
counted as a second place, and Ask Senko stays in the context menus. Docs' Find is in the Document menu, not the dock;
⌘F still opens it.

#### Hide and keyboard rules
The shell owns these (`OfficeShellRules`, `ShellRail`); an editor only reports its state, except where a rule says
otherwise.

- The dock hides while the app reports text editing and while Ask Senko is open. Under Ask Senko's sheet it keeps its room
  on Android (`Modifier.holdsPlace`), so the canvas doesn't move. Each app passes one `isEditingText`
  value (Docs page focus; Sheets cell or formula editing; Slides text editing, the notes field included; in each, a
  focused find field). The rule is editing state, not keyboard frames.
- When editing starts, the shell closes the tool panel's sheet, as it would share the screen with the keyboard; the 320
  side panel stays. On iOS an editor passes `closesPanelOnEdit: false` while its field may keep the sheet open: Sheets
  does for its find field, so only editing a cell or formula closes the panel there.
- One rule decides on iOS whether a keyboard bar shows (`OfficeShellRules.showsKeyboardBar`): only while text is edited,
  and then whenever no hardware keyboard is attached, or with one attached when the bar holds something besides Hide
  Keyboard: a rail tool there is no room for, or the app's own buttons where they are nowhere else on screen (Docs'
  formatting in the phone layout; on wide the ribbon has it). So a hardware keyboard never leaves a strip with only Hide
  Keyboard. The rule asks whether a hardware keyboard is attached, not whether the software keyboard is on screen. One bar
  is outside it: Slides' Edit Text sheet hides its bar, formatting buttons included, whenever a hardware keyboard is
  attached.
- In a UIKit keyboard bar on iOS the cluster always stays whole. When the app's row does not fit beside it, the row
  scrolls, cut through the middle of a button. On Duo folded that is Docs' row once two rail tools are in the bar, and
  always the row of Slides' Edit Text sheet, whose bar has all three rail tools there. The bar is plain: no glass
  capsule around the buttons (`OfficeKeyboardBarContent.fill`).
- On Android Docs' keyboard bar shows while the page is typed in, in the phone form only: on wide the ribbon has its tools.
- On phone the document bar always stays.
- The side rail with the keyboard up or Ask Senko open, and the keyboard bar's trailing cluster, follow
  [App shell top](#app-shell-top). Sheets has the keyboard bar with no app buttons, as does a focused find field in
  Docs. Tool groups are reached after minimising Ask Senko.

#### Metrics
Points on iOS, dp on Android.

| Part | Size |
| --- | --- |
| Document bar (phone) | 48 |
| Title line (folded) | 44 |
| Top strip (formula bar) | 44 |
| Sheet tabs | 44 |
| Slide thumbnails strip | 58 folded, 64 phone |
| Tool dock | 52 |
| Under the dock (folded) | 17: the home indicator's 13 and `space.4` |
| Tool panel compact detent | 320 |
| Keyboard bar (iOS) | 60 |
| Cluster button in a UIKit keyboard bar (iOS) | 44 × 44 |
| Gap between rail buttons (iOS) | 12 |
| Side panel | 320, from a window 700 wide |

#### Components
The shell draws nothing with raw values. Each part is a Style component; a part with no Android twin gets one added,
never a Material default in its place.

| Shell part | iOS | Android |
| --- | --- | --- |
| Close | `SenkoCloseButton`; on iPad, where the screen opts in with `opensInWindow`, joined with "Open in new window" through `SenkoJoinedControl` (`ownsSurface: true`, the editor saving and closing before the window opens); on the rail, the side rail's circle | `SenkoCloseButton` |
| Undo, Redo, Ask Senko in the bar and rail | `SenkoIconButton`; the Senko mark for Ask Senko; `sideRailActions` and `sideRailCircle` for the rail | `SenkoIconButton`, `SenkoAskButton`; no rail |
| Title | `SenkoEditorTitle`, `.bar` and `.line` | `SenkoEditorTitleButton` |
| Ask Senko on wide | `SenkoAskPill` | `SenkoAskButton` with its label |
| Document menu sheet and popover | `SenkoSheetScaffold`, `SenkoPopoverMenu` | `SenkoSheetScaffold`, `SenkoMenu` |
| Name field | `SenkoField` | `SenkoField` |
| Section labels | `SenkoSectionHeader` | `SenkoSectionLabel` |
| Menu rows | `SenkoSettingsRow` with `SenkoRowGlyph` | `SenkoMenuItem`, `sidePadding` 0 in the sheet and the popover |
| Zoom row | `SenkoIconButton` − and + around the value | `SenkoIconButton` − and + around the value |
| Action tiles | `SenkoActionTile` | `SenkoActionTile` |
| Dock | `SenkoToolDock` | `SenkoToolDock` |
| Tool panel header | `SenkoPanelHeader` with the segmented `Picker` (`SenkoSegmented`), `SenkoCloseButton` | `SenkoPanelTabs`, scrolling when the names need more than the row, `SenkoCloseButton` |
| Find bar | `SenkoFindBar` | `SenkoFindBar` |
| Keyboard bar | `OfficeKeyboardBar` in a SwiftUI strip; `OfficeKeyboardBarContent` with `ShellKeyboardClusterView` in a UIKit input accessory | `SenkoKeyboardBar` |

**Android** has the same zones and the same command homes, with Sheets, Docs and Slides on its `OfficeShell`. It
has no side rail, so it uses the `phone` and `wide` forms; on a hinge it keeps its two-pane layout and uses one of them
inside it. On a hinge Slides' second pane shows the tool panel at all times, so that panel has no close button. The editor passes the form it is in (`OfficeShellRules.form`), its tool groups as `OfficeTools`, Ask Senko's
panel in `over`, and in `beside` the padding that keeps the editor clear of that panel where it is a side column.

#### How to put an editor on the shell
1. Replace the editor's body with one `OfficeShell`. Keep the page, grid or slide as the `canvas` slot.
2. Pass the `document` (app, name, save state, error) and the `commands` (Close, Undo, Redo, Ask Senko). Add the app to
   `SenkoEditorTitle.App` if it is new.
3. Build its `ShellMenu`: rename, the tiles it supports, export formats, zoom, view rows, Find, its app
   section if it has one, Info and Delete.
4. Declare up to four tool groups and, at most, one action. Give each group a panel body with no header of its own.
5. Put the ribbon in the `ribbon` slot, and any bar of the app's own in the top or bottom strip at the metrics above.
6. Pass one `isEditingText` value, and `supportsWide: false` for any state that cannot take the ribbon. The shell
   closes the tool panel's sheet when editing starts; on iOS, pass `closesPanelOnEdit: false` while a field may share the
   screen with it. On iOS, a screen that offers "Open in new window" passes `openInWindow: ShellWindow(route:leave:)`; the shell joins it
   to Close with `opensInWindow`. Draw the Ask Senko panel over or beside the shell, report it in `commands.askOpen`,
   and give it `railTopInset: ShellRail.askPanelTopInset(layout:)`. The editor around the shell gets the layout
   from the canvas slot: `.modifier(OfficeShellLayoutReader(layout: $layout))` copies `\.officeShellLayout` out of it.
7. Present every sheet, picker, form or alert of the editor through the shell's `\.shellAfterPanel` environment
   action (iOS), read in a slot or a panel body: `afterPanel { showsPicker = true }`. It runs at once when no panel sheet
   is up; otherwise it closes the panel and runs once the sheet has gone. Never clear the selected group and present in
   the same update: the new presentation can be dropped. The Document menu's rows already wait. Call the action the
   environment has when it is needed; never store it: one kept from an earlier update sees the panel as it was then.
   For what the editor itself presents, `ShellPanelGate(wanted:open:)` on the canvas waits for the panel and
   the Document menu together. Print goes through one `OfficePrint` and `.officePrint(_:ready:in:failed:)`, which waits
   in the same way.
8. Give the keyboard bar the app's formatting buttons only; the shell adds the trailing cluster. On iOS, ask
   `OfficeShellRules.showsKeyboardBar` whether the bar shows, with `OfficeHardwareKeyboard` for the keyboard. A UIKit
   bar's one item is `OfficeKeyboardBarContent(row:)`, which scrolls the row beside the cluster.
9. Delete the editor's navigation bar items, `sideRailActions`, bottom bars, More menu, hide rules and layout checks.
10. Check the three layouts (phone, folded, wide) on iOS, with the keyboard up and Ask Senko open, at the largest text
    size and in right-to-left, and compare them with the gallery's shell states.

The style check (`office-shell`) refuses `sideRailActions`, `ToolbarItem` and `SenkoToolDock` in an editor's files, and on
Android `SenkoNavigationBar`, `SenkoEditorTitleButton`, `SenkoToolDock` and the Material app bars. A
sheet of the editor's own keeps its navigation bar's buttons with a marker that says so.

#### Known limitations of the shell
- The 13 of the home indicator under the folded dock was measured on a screenshot of the simulator; a check on a real
  Duo is owed.
- On the folded screen the open tool panel covers the rail's Ask Senko and Redo. The owner has accepted this as it is;
  no change is planned.
- On iPad, ✕ joined with "Open in new window" has unit tests for its steps but has not been driven on a device.

### App shell top
- **Use for:** the top of an editor on either shell, [Office](#office-app-shell) or [Studio](#studio-app-shell): the
  bar, the title and the menu it opens, the side rail on Duo folded, and the end of a keyboard bar. All six editors
  open, close, rename, share, undo and ask Senko the same way.
- **Not for:** screens that are not on a shell; each shell's own zones below the bar.
- **Replaces:** each editor's navigation bar, title row, rail buttons and More menu.

Both shells use these parts and keep one implementation, in `src/ios/SenkoShell/AppShell/`: `ShellBar`, `ShellMenu`,
`ShellTop` (`ShellTopState`, `.shellTop(…)`), `ShellRail`, `ShellKeyboardTop` and `ShellKeyboardCluster`. Nothing in that
folder uses an app's or a shell's own types. Android's twin is the package `ui/shell`: `ShellBar`, `ShellMenu`,
`ShellMenuView` and `ShellMenuState`, which an editor holds above its layouts so a fold keeps the open menu and a
half-typed name; it has the Phone and Wide forms below. Each shell gives its accessibility identifiers in one `ShellIDs`: the six
controls, and the prefixes of the menu's and the keyboard cluster's (`office.menu`, `office.keyboard`).

#### The bar
The Office shell calls it the document bar, the Studio shell the project bar.

| Layout | Form |
| --- | --- |
| Phone | One 48 row: ✕, the title (`.bar`: the name with a small chevron, the save state in `caption`), Undo, Redo, Ask Senko. |
| Folded | The side rail holds ✕ in its own circle, then Undo, Redo, Ask Senko. The title is one 44 line (`.line`), leading-aligned. No ⋯ and no Share in the rail. A hairline (`line`, `border.regular`) separates the content from the rail, from the top edge of the screen to the bottom, behind a keyboard and the bar on it. |
| Wide | ✕, the title (`.bar`), Undo, Redo, then the app's action if it has one. The buttons are in the bar on every wide window, Duo unfolded included. With a side rail beside the window, the rail stays empty and the same hairline as on Folded separates it from the content. No ⋯ and no Share. Ask Senko is a pill: at the end of the ribbon's tab row in the Office shell, at the trailing end of the bar in the Studio shell (the mark alone under 600 of bar). |

- Close is ✕, labelled "Close", in all six apps and all layouts. There is no ✓ "Done" form.
- Close and Ask Senko can be off (`canClose`, `canAsk`) while what is being made would be lost or Senko couldn't work:
  while Videos records a voice-over. Off, a button is dimmed in its place in the bar, the rail and the keyboard cluster.
- The title is one button that opens the menu. It does not rename on tap, and it has no pencil.
- An app may give a short detail, shown between the name and the save state (Code: the Git branch).
- The save state keeps each app's words. A save error shows in `error` in the same place.
- At accessibility text sizes the phone bar keeps all five items; the title truncates first.

#### The side rail
- With the keyboard up, the rail keeps ✕ and as many of Undo, Redo, Ask Senko as fit, in that order. Where the app
  has a keyboard bar, what does not fit moves to the bar's trailing end, Ask Senko first.
- With Ask Senko open on the rail, the rail shows ✕, the panel's Model and Minimize, then Undo.
- The panel's keyboard moves nothing under a panel on a sheet. A panel in the shell's own window (Code on phones,
  `askCovers`) ends at the keyboard, and so does the shell under it.

#### The menu
Opened from the title: a sheet on phone and folded, a popover 320 wide anchored to the title on wide. The sections
are in the same order in all six apps; a section with nothing in it is left out.

1. **Name.** A text field under the app name and save state. Editing it renames the document or project.
2. **Actions.** Tiles, in the order Share, Export, Print, Copy; the others keep their order when one is absent.
   - Share sends the work through the system share sheet, in the one format the app names.
   - Export offers the app's other formats.
   - Print opens the system print flow.
   - Copy makes a duplicate beside the original. The user stays in the original and sees a `SenkoPassingNote`.
   - A tile or a row that can't run for now stays in its place, dimmed (`tilesOff`, a row's `enabled`, `canDelete`).
     `exportNote` says why formats are off, over Export's rows and as Share's hint: "Add a clip to export a video".
3. **View.** The app's view commands that have no place in a bar.
4. **App section** (optional, one group, named by the app).
5. **Document** (Office) or **Project** (Studio); the sheet's title and the title's hint say the same. Info, the app's own
   rows and Preferences, then Delete last, in `error`.

#### The keyboard cluster
A keyboard bar is shared between the app and the shell (`ShellKeyboardCluster`): the app fills the leading end with its
own buttons; the shell owns the trailing cluster (the rail items that did not fit, then Hide keyboard).

### Studio app shell
- **Use for:** the frame of a production editor in Photos, Videos and Code, and of any studio app added after them.
  `StudioShell` (`src/ios/SenkoShell/Studio/`) is one container: the app fills named slots and draws no bars of its
  own. Every command has one home, the same in all three apps.
- **Not for:** the document editors ([Office app shell](#office-app-shell)), Vectors, CAD and the other apps, or the
  lists of pictures, videos and projects.
- **Replaces:** the frame each app assembled itself: the header capsule, large title row, rail buttons, ⋯ menu, tool
  strip and tool column of Photos and Videos, and Code's centred title, rail actions and bottom mode control.

The shell has no per-app switches: app differences come in through the slots. Bars are attached, not floating over the
stage. Everything sits on `paper` and `surface` with `line` hairlines. An app keeps its own stage, tools, panels and
timeline; their gestures, drawing and playback are not the shell's. On iOS all three apps are on it; Android follows
(see [Components](#components-2)).

#### Zones
Eight zones. On a phone they stack in this order, top to bottom.

| # | Zone | Size | Who draws it |
| --- | --- | --- | --- |
| 1 | Project bar | 48; a 44 title line on Duo folded | Shell |
| 2 | Project menu | Sheet, or popover on wide | Shell, with the app's rows |
| 3 | Stage | What is left | App |
| 4 | Stage bar | 48 | App content, shell frame |
| 5 | Workspace | App decides; optional | App |
| 6 | Context bar | 48 (Code: a 30 status line); optional | App content, shell frame |
| 7 | Tool panel | Up to the room it is given | Shell container, app content |
| 8 | Tool strip | 64 | Shell, from the app's list |

Compact (phone):

```
+------------------------------------------+
| X   Name v            Undo  Redo  Ask    |  project bar, 48
|     Saved                                |
+------------------------------------------+
| notice (optional)                        |
+------------------------------------------+
| stage                                    |
+------------------------------------------+
| stage bar                                |  48
+------------------------------------------+
| workspace (optional)                     |
+------------------------------------------+
| context bar (optional)                   |  48
+------------------------------------------+
| tool panel (while a tool is open)        |
+------------------------------------------+
| Tool   Tool   Tool   Tool   Tool   Tool  |  tool strip, 64
+------------------------------------------+
```

Duo folded (compact, buttons in the side rail):

```
+------------------------------------+------+
| Name v  Saved                      | (X)  |  title line, 44
+------------------------------------+      |
| stage                              | Undo |
+------------------------------------+ Redo |
| stage bar                          | Ask  |
+------------------------------------+      |
| workspace, context bar, tool panel |      |
+------------------------------------+      |
| Tool  Tool  Tool  Tool  Tool  Tool |      |  tool strip, 64
|                                    |      |  17 gap, inside the strip
+------------------------------------+------+
```

Wide:

```
+------------------------------------------------------------+
| X   Name v                          Undo  Redo  Ask Senko  |  project bar, 48
+------+-----------------------------------+-----------------+
| Tool | stage                             | inspector, 320  |
| Tool +-----------------------------------+                 |
| Tool | stage bar                         |                 |
|      +-----------------------------------+                 |
| foot | workspace (optional)              |                 |
+------+-----------------------------------+-----------------+
  60
```

Landscape (Videos, a phone on its side):

```
+---------------------------------------------------+
| X   Name v                  Undo  Redo  Ask Senko |  project bar, one line
+---------------------+---------------------+-------+
| stage (monitor)     | workspace           | Tool  |
|                     | (timeline)          | Tool  |
+---------------------+                     | Tool  |
| stage bar           |                     |       |
+---------------------+---------------------+-------+
                                               80
```

Tabletop (Photos and Videos; shown with the Duo rail):

```
+------------------------------------+------+
| Name v  Saved                      | (X)  |  upright half:
+------------------------------------+      |  title line and stage
| stage                              | Undo |
|                                    | Redo |
|                                    | Ask  |
+====================================+      |  crease: nothing on it
| stage bar                          |      |  flat half
+------------------------------------+      |
| workspace, context bar, tool panel |      |
+------------------------------------+      |
| Tool  Tool  Tool  Tool  Tool  Tool |      |  tool strip, 64
+------------------------------------+------+
```

**1. Project bar** and **2. Project menu** are the [App shell top](#app-shell-top). Close, the title, Undo, Redo and
Ask Senko are in the bar or rail; there is nothing else in it.

- The detail beside the save state: Code shows the Git branch. Photos and Videos show none; the picture's size and the
  video's length and format are in the menu.
- Save state keeps each app's words. Code's status line does not repeat it.
- In Code, Undo and Redo act on the code editor and are disabled while Files, Git or Run shows.
- Redo is never folded into a menu.

| Menu part | Photos | Videos | Code |
| --- | --- | --- | --- |
| Share | PNG | H.264 MP4 | none |
| Export | JPG, WEBP, TIFF, PSD | ProRes, Motion JPEG, DNxHR, GIF, audio only, project with media | none |
| Copy | yes | yes; left out on a platform where duplicating a project with its media is not a small job | none |
| App section | "Image": Image Size… (the current size as its value) and the image commands | "Video": Project settings… (frame size and rate), Relink media (only while media is missing) | none |
| Info | size, layers, file size | length, format, file size | folder, branch, files |

The Project section holds Info, History (Photos and Videos on phones; wide has it in the inspector), the app's
Preferences if it has any, and Delete last. Code has its commands there, before Delete: Command palette, and Problems
and Language server while the status line is not on screen. A folder opened in place in Code has Remove from recents
instead of Delete. Photos keeps a Save row there while the picture is not saved. A command
with another home has no menu row (Audio mixer and Editing tools are the strip's Audio and Tools, Add Image is the
stage bar's Add, Search in project is in the Files view, Open Terminal is in the Run view, and in the workspace on
wide).

**3. Stage.** The thing being made. The app draws it and owns its gestures; the shell decides where it sits and gives
it all the room the other zones leave. Photos: the canvas card. Videos: the monitor. Code: the editor, or the Files,
Git or Run view while that mode is selected. Code's Find and Replace in the file is the bar at the top of the editor,
open while the user edits.

**4. Stage bar.** One 48 row that belongs to the stage (`SenkoStageBar`). The app says whether it sits under the stage
or above it.

- Photos, under the canvas: Add, the layer chip, zoom and Fit. It steps aside on a phone while Layers is open.
- Videos, under the monitor: timecode, the transport, the length.
- Code, above the stage, changing with the mode: Code has the file tabs with Go to file at the trailing end; Files has
  search and the tree's own actions; Git has the branch with Pull, Push and Open pull request; Run has the Run view's
  top actions. Git and Run add no buttons to the side rail.

**5. Workspace.** An optional second work area: under the stage bar on phones, under the stage on wide. Videos: the
timeline with its own toolbar (on wide, under the stage and the inspector, full width). Code: the terminal and
problems, on wide only. Photos: none.

**6. Context bar.** One row for the thing that is selected, directly above the tool strip, shown only while there is
something to show.

- Photos: the Move bar and the Crop bar, 48.
- Videos: the selected clip's bar, 48: the clip's name, Split, Trim, Speed, Volume, Effects, Duplicate, Delete and Ask
  Senko about the clip. Trim changes the bar in place to its row (`VideoTrimBar`: Start | End, a frame earlier or later,
  the time trimmed, Done), so the timeline stays in view: options that need the workspace go here, not to the tool panel.
- Code: the status line under the editor, 30, always shown with the Code mode: the file's path at the leading end,
  the problem count and the language-server chip (both buttons), the caret's line and column, the language, the
  read-only lock. The path takes the room the rest leaves, truncates from its start, shows the file in Files on a tap,
  and keeps only its folder icon, still a button, when less than 80 remains. On wide it is at the foot of the stage, and the path shows the Files pane.

On wide, Photos and Videos have no context bar: what it holds is in the inspector's Properties tab, and Videos'
timeline toolbar keeps Split, Duplicate and Delete. Code keeps its status line.

**7. Tool panel** (`StudioPanel`, drawn by `StudioToolPanel`). The options of the chosen tool, opened in place directly
above the tool strip. It never covers the stage, the stage bar or the rail.

- Header: `SenkoPanelHeader` with the tool's name and a close button. No Undo, Redo or Ask Senko. A command's settings
  show Cancel and Apply there instead of close. The header is `StudioPanelHeader`, which the app also puts in the
  inspector while a command's settings are in Properties. Where a command's title and the two labelled buttons don't fit
  on one row, Cancel becomes its icon alone, then Apply too, spoken as before; only when that doesn't fit either do the
  buttons take a row of their own above the title, which stays at the reading start.
- The inspector with an on-screen keyboard up for a command's field or the Text tool's (Photos): Layers steps aside and
  Properties has the whole column until the typing ends. It comes back as it was, with a layer's name half typed still
  open. A layer's name is typed in Layers, which stays.
- On a page the tool opened, the title is the page's and Back (`chevron.backward`) is before it.
- Body: the app's content for that tool, scrolling when it is taller than its room. Content that is a `Form` or a
  `List` scrolls itself (`contentScrolls`): it has the height under the header and keeps its own place, and the panel
  takes all the room it can have. Where that is too little for the header and a row, a title on a row of its own goes and
  VoiceOver has it; a title beside the buttons stays.
- A command's settings are panel content too (Photos' Effects and More; Videos' Effects, Audio and Tools), with the
  live preview on the stage.
- Room on phones. Photos: the panel takes height from the stage (Layers up to 45 % of the editor, other tools up to
  42 %, the canvas never under 30 %). Videos: the panel takes the place of the workspace and the context bar; the
  monitor and its bar stay where they are. Code: no tool panel, as its strip holds modes.
- It fades in place and does not slide, so a button never moves under a finger.
- Tapping the selected tool again, or the close button, closes it.
- On wide its content shows in the inspector (Properties). Videos' landscape form has no room for a panel and keeps
  sheets on iOS; on Android the panel has the timeline's place.
- Sheets are for libraries and for forms about the whole project: the media and photo pickers, colour pickers, Image
  Size, Project settings, rename and delete confirmations, Code's Go to file and Command palette.

**8. Tool strip** (`SenkoToolStrip`). The app's tools, or in Code its modes: icon over label, attached to the bottom
edge. On Duo folded it keeps the 17 gap above the home indicator inside its own background, with no blank band under
it. It has one optional action slot at its trailing end, in `ember`; none of the three apps uses it. Scrolling and
snapping, the text-size cap, the large-content viewer and unavailable items are in the
[`SenkoToolStrip` entry](#studio-chrome).

| App | Items |
| --- | --- |
| Photos | its tools, scrolling |
| Videos | Media, Clip, Split, Effects, Audio, Tools. The strip is Media's home on the phone layout. |
| Code | the modes Files, Code, Git, Run |

Videos' Split and Effects are in the strip and in the clip bar, one of the two exceptions to "one home" (see
[Where each command lives](#where-each-command-lives)).

On wide the strip stands upright as the **tool column**, 60 wide at the leading edge with 52 tiles. The app supplies
the column's items, which may differ from the strip's (Videos leaves out Media, an inspector tab there; Photos adds
Erase and leaves out Layers, which is always open), and an optional foot (Photos' colour pair). In Videos' landscape
form it is a rail at the trailing edge, 80 wide.

**Inspector** (wide only). A column at the trailing edge with tabs (`EditorPanelTabs`) and an optional section under
them that is always open. Photos: Properties and History, with Layers always open under them, 320. Videos: Media,
Properties and History, 320. Code: Senko, with no tabs; a third of the window by default, at least 320, dragged up to
half, saved with the project.

**Notices.** One slot under the project bar (Photos' mode banners, Code's restore notice). Videos' recording banner and
its notice card over the monitor are Videos' own.

#### Slots

| Slot | Required | Holds |
| --- | --- | --- |
| document | yes | app, name, short detail, save state and whether it is an error |
| commands | yes | Close, Undo, Redo and Ask Senko, and whether each can run |
| menu | yes | the Project menu's rows and actions (`ShellMenu`) |
| form | yes | which arrangement to draw (`StudioForm`) |
| tools | yes | the strip's items: id, title, symbol, enabled, selected, and what a tap does (open a tool, run a command or show a mode) |
| stage | yes | the canvas, monitor or editor |
| notice | no | the app's banner under the project bar |
| stage bar | no | the stage's row, above or below it |
| workspace | no | the second work area |
| context bar | no | the row for the selection |
| panel | no | the open tool or command and its body |
| column tools | no | the tool column's items, where they differ from the strip's |
| column foot | no | what sits at the foot of the column (Photos' colours; Code's Search and Go to file) |
| leading pane | no | a wide pane beside the stage (Code's Files) |
| inspector | no | the wide trailing column |

Beside the slots, `StudioShell` and its `ShellCommands` take what only the app knows. Each has a default, so nothing
fails to build when one is forgotten:

| Input | Pass | Without it |
| --- | --- | --- |
| `commands.askOpen` | Ask Senko's panel is up, in any placement | The rail keeps all its tools, under the panel's Model and Minimize, and the shell shrinks for the keyboard of a panel on a sheet. |
| `stripCovered` | The panel is a sheet over the tool strip (Photos and Videos on phones, folded and tabletop) | The strip can be touched and is spoken under the sheet, and the sheet's keyboard hides it and moves the zones. |
| `commands.askCovers` | The open panel is in the shell's own window, not on a sheet (Code on phones and Duo folded) | The shell takes no notice of the keyboard, and the panel's field is under it. |
| `commands.askToggles` | Ask Senko also closes the open panel (Code) | The pill in the wide bar never looks on. |
| `keyboardUp` | The software keyboard is up; the shell doesn't work it out. Code passes it on phones and Duo folded only. | The strip stays, on top of the keyboard, in the stage's room, and an open panel can be under 120 tall. |
| `stageBarEdge` | `.top` for a stage bar above the stage (Code's file tabs) | It is under the stage. |
| `wide` (`StudioWide`) | `inspectorWidth` where it isn't 320 (Code's is dragged); `titleEnd`, where a book fold starts; `workspaceUnderInspector` for a workspace as wide as the window (Videos); `landscapeStageWidth`, the monitor column's (Videos) | The inspector is 320, the title runs over the fold, the workspace stops at the inspector, and the monitor has half of the room beside the rail. |
| `openInWindow` (`ShellWindow`) | What a new iPad window opens, and how the editor saves and closes first | ✕ has no "Open in new window" on iPad. |

`stripCovered` and `askOpen` are set together: a sheet over the strip needs both, as `askOpen` keeps the shell still for
the sheet's keyboard and `stripCovered` keeps its zones still. A panel that leaves the strip alone (a column beside the
editor, Code's) sets `askOpen` and not `stripCovered`.

An app on the shell may not draw navigation bar items, `sideRailActions`, a bottom bar or a tool tile of its own.
Context menus on a selection and keyboard shortcuts stay.

The shell has no slot of its own for Ask Senko. Photos and Videos draw their panel over or beside the shell and report
that it is open. Code lays its Senko panel over the `stage` slot on phones and Duo folded, from outside the shell (which
draws none of its zones under the side rail, where the panel has its model and Minimize), with the stage bar and
context bar left out (the strip stays, no mode is selected, and choosing a mode closes it), and in the `inspector` slot
on wide, or in the `stage` slot as on phones when the column does not fit (see [Ask Senko](#ask-senko)).

What a slot can count on:

- An empty slot takes no room and has no hairline. The shell draws the hairline at the edge of the workspace, of the
  inspector and along the tool column, its foot included; `SenkoStageBar` draws the bars' own; a leading pane brings its
  own divider.
- The bars are measured, so one that grows with the text takes its room from the stage.
- A stage with a greatest height (Videos' monitor) gets that height while the workspace keeps its least, and the
  workspace gets the rest. A stage without one gets what the workspace leaves; the workspace takes at most half unless it
  needs more. The stage's own least height is what a panel leaves it.
- A panel that takes the workspace's place fills that room. One that takes height from the stage is as tall as its
  content, up to its limit.
- The stage, the workspace and the inspector keep their state when the form changes. The inspector therefore stays alive,
  unseen and disabled, in the forms that do not show it; an app that does not want that passes nothing there (it reads
  `\.studioForm`). The workspace and the context bar stay alive the same way behind a panel in their place.
- In tabletop the shell puts the zones where `form` says and does not move the split for the keyboard: while typing, the
  app passes the smaller `upper` and `flatTop` that keep the flat half 220 above it.
- `\.studioPanelPlacement` says where the open panel's content goes: in place, in the inspector, or in the app's sheet.
- Beside a side rail nothing in a slot is drawn under the rail, even what ignores the safe area.

#### Arrangements
The app passes its form; the shell never computes one. Each app keeps its own pinned rule (`ImagesLayout.mode`,
`VideosLayout.mode`, `CodeLayout.mode`). The side rail is a separate fact that the shell reads itself.

| Form | Used by | Where the zones go |
| --- | --- | --- |
| `compact` | all three (Code calls it phone) | The stack above. |
| `wide` | all three | Bar across the top. Tool column at the leading edge (Code: the mode column and the Files pane). Stage with its bar, workspace under it, inspector at the trailing edge. No tool strip, no in-place panel, no context bar except Code's status line. |
| `landscape` | Videos | Monitor column, timeline, tool rail at the trailing edge. The bar is one line. |
| `tabletop(upper:flatTop:)` | Photos, Videos | The title line and the stage on the upright half. Stage bar, workspace, context bar, panel and strip on the flat half. Nothing on the crease. Code stays compact on a tabletop fold. |

Code on wide:

- The **mode column** (60) holds Code, Git and Run, which choose what the stage shows. There are no middle tabs.
- Files is not a mode there. The file tree is the pane beside the stage (200 to 360, dragged, saved), and the button
  that shows and hides it is at the top of the mode column. Search in project takes the pane's place while it is open.
  Hidden, the pane leaves nothing behind.
- The foot of the column has Search while the pane is hidden, and Go to file while the stage has no file tabs. With the
  pane or the tabs there, theirs are the only ones.
- Under the editor: the status line, then Problems while it is open and the terminal's bar (the `workspace` slot).
- Git and Run take the stage; they are not side panes.
- When the editor would be narrower than 360, Files gives way first, then Senko's column. A book fold keeps every pane
  and divider off it, and the title ends before it (`StudioWide.titleEnd`). With Files hidden and Senko closed the page
  after the fold is blank.

#### Where each command lives

| Command | Home |
| --- | --- |
| Close, Undo, Redo, Ask Senko | Project bar or rail |
| Rename, Share, Export, Copy | Project menu |
| Image Size, Project settings, Command palette, Info, History (phones), Preferences, Delete | Project menu |
| Problems, Language server | Code's status line, and the Project menu while the status line is hidden |
| Find and Replace in the file | Code's find bar in the stage |
| Zoom, Fit, Add, layer | Photos' stage bar |
| Play, timecode | Videos' stage bar |
| File tabs, Go to file | Code's stage bar (Go to file on wide in Git and Run: the mode column's foot) |
| Search in project | Code's Files view (on wide with Files hidden: the mode column's foot) |
| Pull, Push, Open pull request | Code's stage bar in Git |
| Run, Open Terminal | Code's Run view |
| Options for the selection | Context bar on phones, inspector on wide |
| Tools, their options and a command's settings | Tool strip and panel on phones, tool column and inspector on wide |
| Modes (Code) | Tool strip on phones, mode column on wide |

A command is never reachable from two visible places in one layout, with two exceptions: Videos' Split and Effects (the
strip and the clip bar), and Code's Problems on wide, where the status line's count opens what it counts, beside the
toggle in the terminal's bar. Context menus and keyboard shortcuts are not counted as a second place. A run in Code starts only from the Run view's own Run button,
where the full command and its machine are shown.

#### Hide and keyboard rules
The shell owns these, except where one says it is the app's.

- The tool strip hides while the software keyboard is up. A hardware keyboard hides nothing. While the app covers the
  strip (`stripCovered`) the strip keeps its room and no zone moves for the keyboard.
- The shell never closes a tool panel because typing started; the app decides (Videos' Title panel stays open while its
  text is typed on the picture). A panel open with the keyboard up rides above the keyboard, at least 120 tall with its
  content scrolling, and the stage gives way down to the app's own least height (Videos' monitor: 120). The stage
  returns when the keyboard goes.
- The rail with the keyboard up follows [App shell top](#app-shell-top). Code has a keyboard bar, so what does not fit
  on the rail moves there, before Hide keyboard. Photos and Videos have none and get none: what does not fit comes
  back when the keyboard goes.
- Tabletop typing: the flat half keeps 220 above the keyboard and the stage gives way. This one is the app's to supply:
  while typing it passes the smaller `upper` and `flatTop` in `form`.
- Code's status line hides while the keyboard is up. The file tabs stay.

#### Ask Senko
The button is in the bar or the rail in all three apps. What it opens depends on the room, using the shared panel
(`EditorChatPanel`) and its three placements.

| App | Phones and Duo folded | Wide |
| --- | --- | --- |
| Photos, Videos | A sheet over the tool area; the strip steps aside under it and keeps its room, so the stage does not resize. | A column beside the editor. |
| Code | The panel fills the stage, stage bar and context bar. The strip stays, with no mode selected; tapping a mode closes the panel and shows that mode. | The inspector column. The button shows and hides it, and choosing a mode leaves it open. When the column does not fit beside a 360 editor (the unfolded Duo held upright, a narrow iPad window), the panel fills the stage as on phones and choosing a mode closes it. If it stops fitting while the editor or another field of the stage has the keyboard (a fold, Files or Search opening), the panel closes instead, so what is being typed in stays in front; its chat goes on as after Minimize. |

- Code has no Senko mode. A new project opens with the panel open, and a reopened project comes back as it was left
  (panel open or not, and its mode).
- While Senko waits for an answer in Code and the panel is not on screen, the approval banner shows directly above the
  tool strip, or on wide under the stage, at the top of the workspace; tapping it opens the panel at the request.

#### Metrics
Points on iOS, dp on Android.

| Part | Size |
| --- | --- |
| Project bar | 48 |
| Title line (folded) | 44 |
| Stage bar | 48 |
| Context bar | 48 |
| Status line (Code) | 30 |
| Tool strip | 64 |
| Tool column | 60, with 52 tiles |
| Tool rail (landscape) | 80 |
| Inspector | 320 |
| Under the strip (folded) | 17 |
| Tool panel while typing | at least 120 |

The selected tool or mode is one style everywhere: the tile on `raised`, icon and label in `ink`, semibold. `ember` is
only for an action.

#### Components

| Shell part | iOS | Android |
| --- | --- | --- |
| Close, Undo, Redo, Ask Senko, title, Project menu, tiles | the [App shell top](#app-shell-top) parts, drawn with the components in the Office shell's [component table](#components-1) | the Office shell's twins |
| Stage bar and context bar frames | `SenkoStageBar` | `SenkoStageBar` |
| Tool strip, tool column and landscape rail | `SenkoToolStrip` | `SenkoToolStrip` |
| Tool panel | `SenkoPanelHeader`, `StudioPanelHeader` and `StudioToolPanel` | `SenkoPanelHeader`, `StudioPanelHeader` and `StudioToolPanel` |
| Inspector tabs | `EditorPanelTabs` | `SenkoPanelTabs` |
| Hairline beside the rail | `screenRightAlignment(in:)` from the direction helpers | no rail |

**Android** has the same zones and the same command homes. Photos, Videos and Code are on its `StudioShell` (package
`ui/shell/studio`). It has no side rail, so the forms are `Compact`, `Wide`, `Landscape` and
`Tabletop`, and on a hinge each app keeps its current fold handling. The app passes the window's `insets` for the
edges it touches, and draws Ask Senko's panel in `over`; while that sheet covers the strip, Back is the sheet's and a
panel under it stays. A command's settings are the panel's, or Properties' on wide, held in the app's model.
Undo, Redo and History wait while Photos' are open, and the tools once they hold a change; in Videos all of them wait
only once the form holds a change, as on iOS. In Videos' landscape form the panel has the timeline's place beside the
monitor, where iOS has a sheet; the app draws it there, in the `workspace` slot. The system's share sheet has
no way to save a file, so an Export row of Photos asks: Save to Files or Share. The inspector is drawn on wide only,
so what it must keep when the window folds lives in the app's model.

Code passes the whole window, or the page before a half-open book fold where it is a phone layout. It draws Senko's
panel in the `stage` slot itself, with no stage bar and no context bar: Minimize, Ask Senko, Back or a mode puts it
away. Back takes away what covers the stage first (Senko's panel, the replace preview, Search), then
closes the project; while a replace runs it does nothing. The row of keys over the keyboard is the last row of the
context bar on phones, and under the shell on wide. On wide the status line is the last row of the stage. At the largest
text sizes the status line wraps. `groundFoot` says that the workspace and the inspector are drawn on `paper`, so the
strip under the navigation bar is too. Delete and Remove from recents run once the workspace has let the project go,
on the workspace's own scope, so turning the phone never stops them halfway.

#### How to put an app on the studio shell
1. Replace the editor's body with one `StudioShell`. Keep the canvas, monitor or code editor as the `stage` slot.
2. Keep the app's own arrangement rule and pass its result as the `form`, with `wide` for its own widths. Do not add a
   layout check for the shell.
3. Pass the `document` (app, name, detail, save state, error), the `commands` (Close, Undo, Redo, Ask Senko),
   `keyboardUp` and, for iPad, `openInWindow` (see [Slots](#slots-1) for these inputs). Add the app to
   `SenkoEditorTitle.App` if it is new.
4. Build its Project menu: rename, the tiles it supports, export formats, view rows, its app section, Info and Delete.
5. List the tools or modes for the strip, and the column's items and foot where they differ. Keep the existing
   accessibility identifiers with their controls.
6. Put the app's row for the stage in the stage bar (`stageBarEdge` says which side of it), its second work area in the workspace, and its bar for the
   selection in the context bar.
7. Give each tool a panel body with no header of its own, and say what room the panel takes: height from the stage, or
   the workspace's place. In the wide form, show the same content in the inspector.
8. Ask Senko has no slot of its own. Report its panel in `askOpen` wherever it is. A tools app (Photos, Videos) draws it
   over or beside the shell, and sets `stripCovered` too while it is a sheet over the strip. Code sets `askToggles` and
   lays its panel over the `stage` slot's place from outside the shell on phones and Duo folded (the strip stays, no mode
   selected, choosing a mode closes it). There it sets `askCovers`, so the shell ends at the keyboard and the panel, as
   tall as the stage, with it. On wide the panel goes in the `inspector` slot, or over the stage when the column does not
   fit. Over the stage it has Minimize, on the Duo's rail with its Model.
9. Delete the app's navigation bar items, `sideRailActions`, bottom bars, tool tiles, ⋯ menu and header. Keep open
   state (tool, form, mode, pane widths) in the app's model, so it survives a fold, an unfold or a rotation.
10. Check the forms the app uses on iOS, with the keyboard up and Ask Senko open, at the largest text size and in
    right-to-left, and compare them with the gallery's shell states.

The style check (`studio-shell`) refuses `sideRailActions`, `ToolbarItem`, `SenkoModeControl` and `SenkoToolStrip` in the
editors' files, which it lists by name; on Android, in the files of the editors that have moved, `SenkoNavigationBar`,
`SenkoEditorTitleButton`, `SenkoToolStrip` and Material's app bars. A sheet of the editor's own keeps its navigation bar's buttons with a marker that
says so.

### iPhone Duo side rail (iOS)
- **Use for:** on the Duo outer display every screen's ✕ and top icons go in the side rail.
- `.sideRailActions(isActive, topInset:) { … }` places actions there (`topInset` moves them down the rail, below an
  item the system keeps in its first slot); `.sideRailCircle()` draws the 48 glass circle with
  a 20 (`icon.rail`) glyph, at `opacity.disabled` while its button is disabled; `.senkoSheetClose(_:usesRail:accessibilityID:action:)` adds a sheet's ✕ in the bar
  or the rail; `SideRailCircleLabelStyle()` draws a `Label`'s icon in that circle (a rich card's full-screen
  actions moved to the rail: Done, Pin as widget, Refresh, More). Names unchanged from before 1.0. Android has none.
- **Replaces:** hand-computed rail columns and per-screen close buttons.

### Watch (watchOS)
The Watch app (`src/ios/SenkoWatch/`) uses the same tokens. The Watch is always dark, so every colour token
resolves to its dark value there (`SenkoColor.dynamic`'s watchOS path), and the type roles are used unchanged.
Token files and the phone components that need no UIKit (`SenkoMark.image(size:)`, `SenkoSpinner`) compile into the
Watch target; a UIKit-only helper is left out with `#if !os(watchOS)`, never a second value. The Watch registers
Manrope itself (`SenkoType.registerFonts()`). Components that exist only on the Watch live in
`src/ios/SenkoStyle/Watch/`, inside `#if os(watchOS)` because the phone target compiles the whole Style folder.
Android has none.
- **`SenkoWatchButtonStyle(.primary)`:** the one filled action on a screen. `ember` capsule, `onEmber` label in
  `body` emphasis, full width, at least `SenkoControl.Action.height` (48) tall, `space.12` at the sides; the label
  wraps at large text. Pressed: the fill at `opacity.pressed`. Disabled: `opacity.disabled`.
- **`SenkoWatchButtonStyle(.secondary)`:** a quiet action beside the primary one. `surface` capsule (`raised`
  while pressed), `ink` label, at least `SenkoControl.Action.compactHeight` (40) tall.
- **`SenkoWatchRowStyle()`:** a full-width row that is a button. `surface` (`raised` while pressed), `radius.lg`,
  at least `SenkoControl.settingsRowHeight` (48) tall, padding `space.12` / `space.8`.
- **`SenkoWatchTaskLabel(title:icon:)`:** a row's content: an `ember` symbol in an `icon.large` (24) column,
  `space.10`, then a `body` title in `ink` that wraps.
- **`SenkoWatchNote(text:icon:tone:)`:** a status line the wearer reads but does not act on, in `footnote`.
  `.quiet` is `secondary`; `.alert` (a failure) is `ember`.
- **`SenkoWatchScreen { … }`:** a screen's content in one scrolling column on `paper`: `space.10` between
  items, `space.4` at the sides, `space.12` below.
- **`senkoWatchCard(radius:padding:raised:)`:** a full-width surface for a group inside a reply (a card, a code
  block): `surface`, or `raised` on top of another surface; `radius.lg` and `space.10` unless given.
- **Not for:** the phone or iPad; use the components above this entry.
- **Replaces:** `WatchStyle` and the private button, row, label and note types in `SenkoWatchApp.swift`.

## System chrome that counts as the component
These are the platform's own versions of a component. They are not violations and nothing is drawn.

| Component | iOS | Android |
| --- | --- | --- |
| Confirm (`SenkoDialog`) | `.alert`, `.confirmationDialog`, text fields inside alerts | Material `AlertDialog` inside `SenkoDialog` |
| Menu (`SenkoMenu`) | `Menu`, `.contextMenu`, buttons and toggles inside them | `SenkoMenu` popup |
| Segmented (`SenkoSegmented`) | `Picker` with `.pickerStyle(.segmented)` | none |
| Sheets | `.sheet`, `.presentationDetents`, `.fullScreenCover`, `.popover` | `ModalBottomSheet` inside the Style sheets |
| Bars | system navigation bar and bar items with icons, the system Back, keyboard bar, items the system moves to the Duo rail | `TopAppBar` inside `SettingsPage` |
| Lists | inset-grouped `List` and `Form` rows, fields, `Toggle` and `Stepper` in them, swipe actions | Settings kit rows |
| Effects | `.symbolEffect(.pulse)` | none |
| Toast with no screen | none | `Toast.makeText` from crash recovery, the share receiver and background work |

System materials and glass are allowed only through Style helpers (`sideRailCircle` today).

System controls keep the platform's motion: switches, the iOS segmented picker, system sheets, row removal in a system
`List` and `DisclosureGroup`. Nothing is drawn or timed to replace it.

The check follows the same ruling: `ModalBottomSheet`, `Switch`, `Scaffold` and `TopAppBar`, the system date
picker, and iOS `Toggle`, `Picker`, `Menu`, `.alert` and `.sheet` are system chrome and are never flagged.
Material `TextField`, chips, floating action buttons, segmented buttons and progress indicators, and SwiftUI
`ProgressView`, are flagged because a Style component replaces them.

## Named exception classes
These keep their own colours, type or controls. Mark a line `// style: exception (<class>: <reason>)` only when
it belongs to one of these classes, with the class written exactly as in the first column. The inventory
(`build/style/families/*.json`) recorded 60 exceptions in six classes, plus two metric classes set by tokens; 29
further "exceptions" were sweep matches by name only and are not UI.

| Class | What it covers |
| --- | --- |
| Chat content | message text and rows, the composer and inputs built on it (voice transcript, App Clip ask box), image placeholders in messages, Markdown task checkboxes |
| Markdown and code | Markdown rendering and its code blocks, code and diff lists, syntax colours, chart data and rich-card data colours |
| Terminal | terminal bar, palette, surfaces and its system haptic |
| Camera and media overlays | camera bars, glass, pickers, fields and rings; player, gallery and preview controls; white-on-black over media; spinners and position bars on media; camera rail circles; photo and video tiles in messages |
| Document and canvas content | slide and site thumbnails, timeline clips, canvas strokes and marching ants, title text on video |
| Style composition | a declaration whose name the checker's name rule flags but which only composes Style components and draws no fill, border, radius, type or control size of its own, only layout (the chat's downloads button: `SenkoCircleButton` with `SenkoBadge(count:)`; the browser's More sheet: `senkoCard` tiles and groups, `SenkoRowGlyph` rows, `SenkoCloseButton`); marked directly above the declaration |
| Brand marks and mascot | the "senko" wordmark, the Senko logo mark, mascot art, the brand linework motif (its drawn size, weight and tracking) and the assistant's avatar (the mark or its SOUL.md emoji) |
| Third-party attribution marks | required attribution marks of another company (Apple Weather): the mark keeps its own font and glyph |
| System alerts, menus and lists | see "System chrome" above |
| Settings platform metrics (tokens) | iOS 48 row; Android 60 row and 17 group corner |
| Duo rail glyph (`icon.rail`) | 20 glyph in the 48 rail circle |
| Motion | a continuous loop tied to real state that none of the working loops fits (a recording meter that follows the sound level); a one-off choreography with its own documented timing (the composer entrance) |

Content colours are excused by path in `scripts/style/excused-paths.txt` (terminal palettes, syntax palettes,
the Photos canvas, Videos clip colours, Markdown code blocks) and the debug-only inspectors on both platforms
(`src/ios/Debug/**`, Android `debug/**`), for the `colour` rule only.

## Known limitations

- The passing note fills with `surface`, so in light appearance it is close to `paper` and relies on its
  border and shadow (creator to confirm against Q7's "paper").
- Android `SenkoField` exposes its label, text and error on one node (instrumented test); a spoken TalkBack pass
  on a device is still owed.
- Android `SenkoDialog` asks for `dialog` elevation, but Material draws tonal elevation only on the `surface`
  role and the dialog uses `surfaceContainer`; not verified on a device.
- `SenkoBanner` (moved unchanged) truncates at the largest text sizes (Android `wrapLines` allows more).
- The galleries show no component's pressed state (only the Press sample under Motion); the iOS gallery has not been captured on the Duo inner display or on
  iPad.
- Android component tests (`StyleComponentTest`) are instrumented and CI does not run them; run them on an
  emulator before changing a component.
- Icon sizes: the check's `icon-size` rule reads a glyph's size at the call site only where it can tell a glyph from
  art: on Android a Material `Icon(` and `SenkoMark(` (a size modifier among their arguments: `size`, `width`,
  `height`, their `required` forms, `sizeIn`, `defaultMinSize`; or their `size` argument) and `SenkoIconButton(`'s
  `iconSize` (its modifier sizes the button's frame); on iOS the Style glyph helpers (`SenkoMark.image`/`uiImage`/
  `scaledImage`, `SenkoRowGlyph`, `SenkoRowSymbol`). `SenkoMarkSize` and `SenkoGlyphColumn` refuse a number already;
  `SenkoRowGlyph`/`SenkoRowSymbol` `size:` is a `CGFloat`, so a size held in a variable passes there. It does not read
  `Image(` (photos, app icons and art share it), a `Box(Modifier.size(…))` around a glyph, a size held in a variable,
  or iOS `.senkoIcon(`/`.frame(` sizes. Control heights (44/48 written at a call site) still have no rule.
- Shrinking: `.minimumScaleFactor` outside the style files is a `shrink` finding, so a screen-level shrink now
  needs a content-class marker (camera and media overlays, chat content, brand marks: 8 today); everything else uses
  `.senkoFit(_:)`. Android has no equivalent rule (`SenkoFitText` is its only shrinking text).

## The gallery
Settings › Style in debug builds only (iOS `StyleGalleryView` inside `#if DEBUG`; Android `StyleGalleryActivity`
in the debug source set, listed when `BuildConfig.DEBUG`); its strings are not localized. It shows every token
(the Control section draws each metric; the Motion section lists the motion tokens, plays the emphasized
ease beside the settle spring on a tap, and has a live sample of each micro animation that has a helper) and every
component in its states, with appearance, text-size (Android: system scale and the app's own size) and Reduce Motion
controls that change only the gallery. On iOS the Reduce Motion switch reaches the Motion section, the
micro-animation helpers and the components that use them. The window-hosted passing note, `SenkoProgressBar` and
`SenkoSpinner` read the system setting themselves and keep following the system. Check a component there, in both
appearances and at large text, first.

## How to add a token or component
Add one only for a use case nothing here covers; check the component table and the inventory first. Everything
lands in one PR:

1. **The value** in `src/shared/style/tokens.json` (one value, or `ios` and `android` values with a reason for
   a native-container metric). `scripts/style/test_tokens.py` pins some groups: a new space step also goes in
   its `test_space_scale` list and in `SPACE_SCALE` in `scripts/style/check_style.py`.
2. **Both platforms:** the constant in `src/ios/SenkoStyle/Tokens/` and `ui/theme/SenkoTokens.kt` (or
   `SenkoPalette.kt`, or the Material scheme in `SenkoTheme.kt` for a mapped colour role). A space step is
   `SenkoSpace.s<value>` (`s28` for 28) on both. A colour on iOS is one entry in `SenkoColor.hex` (and `alpha`
   if it has one) plus `static let name = token("name")`.
3. **A component:** one file with the same name in `src/ios/SenkoStyle/Components/` and `ui/components/`,
   built from tokens only. Add the Android file to `scripts/style/style-files.txt` (the iOS folder is listed
   whole); otherwise the check counts its raw values.
4. **Tests:** the token tests (`StyleTokenTests`, `StyleTokenTest`) read the new key; a component test checks
   its sizes, large text and right-to-left order.
5. **The gallery** on both platforms shows it in every state, and its name joins the gallery tests' lists
   (`StyleGalleryTests`, `StyleGalleryTest`).
6. **This document:** the token table or a component entry with use cases, variants and states, measurements,
   both symbols, what it is not for, and what it replaces.

A Watch-only component goes in `src/ios/SenkoStyle/Watch/` inside `#if os(watchOS)`, with an entry under Watch
above and a `#Preview` in place of a gallery state: the gallery is a phone screen.

An existing control with the approved look moves into the style folder and leaves a `typealias` or one-line
forwarder; a changed look is a new component beside the old one. Text buttons carry an icon; user-facing
strings go in every shipped locale.

## Enforcement
The check is a plain ban: any finding that no valid exception marker excuses fails it. There is no baseline
and no ratchet. CI runs it on every pull request, and on pushes to `main` that touch native source, the style
scripts or this document (`.github/workflows/style.yml`, after the scripts' tests); it needs no build. Run it
before you push:

```sh
python3 scripts/style/check_style.py            # exit 1 and `path:line: <rule>: reason` per finding
python3 scripts/style/check_style.py --summary  # plus counts per rule and platform
```

Every run ends with the exception totals per class (`exceptions by class: …`).

**Scope.** Non-test `.swift` under `src/ios` and `.kt` under `src/android/app/src/main`, except the style files
and the surfaces not in 1.0 (widgets and Live Activities, share extensions, Android widget providers). The Watch app
(`src/ios/SenkoWatch/`) is checked like the phone app.
Test targets are `src/ios/<Target>Tests/` and the Android source sets other than `main`. A scan that finds no
source files exits 2.

**Style files** are listed in `scripts/style/style-files.txt` (globs): `src/ios/SenkoStyle/Tokens/`,
`Components/` and `Gallery/`, and the Android token, theme and component files by name. Only they may hold raw
values. Any other file, even in the same folder, is checked, and a new style file needs a line there.

**Rules:** `colour`, `font`, `radius`, `border`, `declare` (a control declared outside the style files),
`raw-control` (a raw platform control where a Style component exists, including an Android `DropdownMenuItem`
row and its import: use `SenkoMenuItem`; no marker class excuses a menu row),
`icon-size` (a glyph size written as a number: an Android `Icon(` or `SenkoMark(` whose size modifier or size
argument, or a `SenkoIconButton(` whose `iconSize`, holds a raw dp (`20.dp`, `20f.dp`, `(20 * s).dp`, `Dp(20f)`),
on-token values included, so write `SenkoIconSize.*`; an iOS
`SenkoMark.image(size:)`/`uiImage(size:)`/`scaledImage(base:upTo:)`, `SenkoRowGlyph(size:width:)` or
`SenkoRowSymbol(size:)` given a number), `shrink` (an iOS `.minimumScaleFactor` outside the style files; use
`.senkoFit(_:)`), `motion` (a raw duration, curve or spring in an animation call, or a hand-written press scale; use the
`SenkoMotion` tokens and the micro-animation helpers), `office-shell` (iOS: `.sideRailActions(`, `ToolbarItem(`,
`ToolbarItemGroup(` or `SenkoToolDock(` under `src/ios/Office/` or `src/ios/Decks/UI/`, outside the shell itself and the
documents list in `src/ios/Office/UI/`; Android: `SenkoNavigationBar(`, `SenkoEditorTitleButton(`, `SenkoToolDock(` or a
Material app bar under `office/` or `decks/`, outside `office/shell/` and `office/ui/`), `circle-press` (iOS: a `Button` whose label holds a `SenkoCircleLabel` and whose
own style is `.plain`; use `.buttonStyle(.senkoCircle)`, or `SenkoCircleButton`. A style set on a container around the
button or given through a helper, a ternary or a variable, `PlainButtonStyle.plain`, a qualified `SwiftUI.Button`, and a
label built by a helper are not seen), `studio-shell` (iOS: `.sideRailActions(`, `ToolbarItem(`, `ToolbarItemGroup(`,
`SenkoModeControl(` or `SenkoToolStrip(` in an editor's file of Photos, Videos or Code; Android:
`SenkoNavigationBar(`, `SenkoEditorTitleButton(`, `SenkoToolStrip(` or a Material app bar in
Photos', Videos' or Code's editor; the checker lists the files),
`bad-marker` (a marker that is not valid) and `padding` (off the space scale;
report only, with `--report-padding`). The glyph-size rule reads a call across lines to its closing parenthesis; a marker on the
call's first line or on the size's own line excuses it. The exact patterns are in
`scripts/style/README.md`; system chrome is never flagged. Content colours are excused by path in
`scripts/style/excused-paths.txt`, for the `colour` rule only.

**Markers.** A marker is a `//` comment, on the line or on a comment-only line right above it (only annotation
lines may sit between), and excuses every rule on that line:

```swift
// style: exception (Camera and media overlays: chrome stays white over the live preview)
```

The class is one of the table under "Named exception classes", written exactly (a test keeps the checker's
list and the table equal); the reason is not empty and says what this line is and why it keeps its own look.
A marker with an unknown class, an empty reason or another form is a `bad-marker` finding and excuses nothing.
Markers never excuse `padding`.

**Style composition markers are verified.** A `Style composition` marker sits directly above a declaration
(annotations may sit between). The declaration's body must use a Senko Style component (a `Senko…`/`senko…`
name declared in a component file, or, one level, a declaration in the same file with a valid `Style
composition` marker) and hold no raw value unless that value's own line carries a valid marker of another
class. Its own name, generic parameters and parameter list do not count as using a component.

**Known limits of the checker.** A declaration's body is found by indentation. A `.font(` ternary split across
lines and a scaled size nested three parentheses deep are not seen. An enum entry named like a control (Kotlin
`Slider(1)` in an `enum class`) is flagged. A bare call of a control-named class or object nested in the
same enclosing type (VideoControls' `VideoEffectControl.Slider`) is that type, not the Material control, so a
Material `Button(` called inside a type that also nests a `class Button` is not seen. Fix a false positive in the checker with a test; never rename a
declaration or alias a value to get past the check.

**Per surface.** `scripts/style/surface_report.py` runs the same scan for the surfaces named in
`scripts/style/surfaces.json` and prints each finding as `path:line rule text`, then totals per rule and
platform and the exception markers:

```sh
python3 scripts/style/surface_report.py settings system-dialogs [--platform ios|android] [--report-padding]
python3 scripts/style/surface_report.py settings --assert-zero   # exit 1 while a non-padding finding remains
python3 scripts/style/surface_report.py --unmapped               # exit 1 if a file with findings or markers has no surface
```

A path that several surfaces list belongs to the first one in `surfaces.json`; a path ending in `/` is a folder.
Surfaces not in 1.0 are skipped, padding is printed only with `--report-padding` and never fails
`--assert-zero`, and an unknown surface id exits 2.
