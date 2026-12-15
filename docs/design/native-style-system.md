# Native style system and reskin guide

Process guide for restyling a native iOS or Android screen in the
creator-approved direction. Tokens, components and their values live in
[Senko Style 1.0](senko-style.md); read [PRODUCT.md](../../PRODUCT.md) for
behavior and [Senko visual style](senko-visual-style.md) for art direction.
This guide covers what a reskin must preserve and the steps to do it.

Senko is a personal AI computer. Its interface should feel warm, practical and
capable, without imitating a desktop. Use paper and ink, Manrope chrome, copper
actions, fine outlines, real work previews and restrained mascot placement.
Preserve the native interaction that already works.

## Tokens and components: see Senko Style 1.0

[Senko Style 1.0](senko-style.md) is the single reference for colour roles, type, spacing, radii, icon
sizes, control metrics, motion and every shared component, with the iOS and Android symbol for each, the
named exceptions and the style check. This guide no longer lists values or controls; where an older note
or mock disagrees with that document, the document wins.

Start at the Style component that matches the use case. Change a token only when the change applies to
every consumer, and add it the way the spec describes. A screen reskin is not permission to replace a
state owner, navigation stack, text renderer or preview engine.

Some presentation lives outside the style folders and keeps its owners:

| Layer | iOS source | Android source | Responsibility |
| --- | --- | --- | --- |
| Settings layout | `senkoSettingsPage()` and `senkoSettingsChrome()` in [SenkoHome.swift](../../src/ios/Views/SenkoHome.swift) | [Settings kit](../../src/android/app/src/main/java/com/usesenko/app/ui/settings/kit) | Page chrome, groups, rows, dividers, keyboard and width handling |
| Chat-specific presentation | [ChatScreenChrome.swift](../../src/ios/Views/Chat/ChatScreen/ChatScreenChrome.swift), [ToolSheetChrome.swift](../../src/ios/Views/Chat/ToolLive/ToolSheetChrome.swift) | [ChatPalette.kt](../../src/android/app/src/main/java/com/usesenko/app/ui/theme/ChatPalette.kt), [ChatSheetSurface.kt](../../src/android/app/src/main/java/com/usesenko/app/ui/chat/ChatSheetSurface.kt) | Conversation roles and sheet chrome; keep existing content renderers |
| Editor chat panel | `EditorChatPanel` in [EditorChatPanel.swift](../../src/ios/Views/EditorKit/EditorChatPanel.swift), detents in [EditorChatPanelLayout.swift](../../src/ios/Views/EditorKit/EditorChatPanelLayout.swift), debug [EditorChatPlayground.swift](../../src/ios/Views/EditorKit/EditorChatPlayground.swift) (`-editorChatPlayground YES`) | `EditorChatPanel` in [EditorChatPanel.kt](../../src/android/app/src/main/java/com/usesenko/app/ui/editor/panel/EditorChatPanel.kt), detents in [EditorChatPanelLayout.kt](../../src/android/app/src/main/java/com/usesenko/app/ui/editor/panel/EditorChatPanelLayout.kt), debug [EditorChatPlaygroundActivity.kt](../../src/android/app/src/debug/java/com/usesenko/app/ui/editor/panel/EditorChatPlaygroundActivity.kt) | Chat sheet and side panel inside editors; ids in `src/shared/editor/chat-panel-ids.json` |
| Feature screen | Existing view and model | Existing composable and state owner | Data, navigation, permissions, commands and lifecycle |

## Behaviour to preserve

These rules hold whichever component a screen uses.

- **Content keeps its colours and type.** Actual images, video, maps and document previews keep their
  content colours; do not recolor an artifact to fit the theme. Keep native Chat message and input
  typography, Markdown emphasis, text selection, code styling, line growth, document typography and
  platform or script fallbacks. Manrope chrome around them does not replace the text stack.
- **Neutral working surfaces.** Home's six tiles stay neutral in both themes; dark UI stays charcoal with
  restrained accents. Identity colours are for illustrations and specifically approved surfaces.
- **Approved overrides stay.** The shared composer's default Stop uses the error role, while Slides keeps
  its approved ember Stop.
- **Text sizing.** Preserve system and in-app text sizing. Reflow labels and actions at larger sizes;
  avoid fixed-height text containers or shrinking labels to fit.
- **Close and Back.** Use X to dismiss a workspace or sheet and Back for a pushed destination. Keep the
  existing callback, including save-on-close and confirmation logic. Preserve accessibility IDs and
  established action labels; iOS Settings' X keeps the accessibility label "Done" for compatibility. Avoid
  duplicate native Back and custom X controls. Keep iOS back gestures and Android system Back behaviour.
  For custom circular toolbar items, follow the existing `.sharedBackgroundVisibility(.hidden)` placement
  to avoid a second system background; do not add a navigation host to apply the style.
- **Camera, media and terminal chrome** keep their contrasting surfaces through their existing wrappers.
  Inline clear, status, formatting and composer controls have their own context.
- **Visible actions.** Standalone actions must look interactive, with visible disabled, selected and
  pressed states. Menu rows, disclosures and breadcrumbs keep their contextual affordances.
- **Settings.** Apply iOS `senkoSettingsChrome()` explicitly to Settings lists; do not broaden
  `senkoSettingsPage()` globally, since other screens use it. Android uses `SettingsPage`,
  `SettingsGroup`, `SettingsItem` and the related kit rows; the kit owns dividers and tablet width.
- **Modes.** Reuse the mode control for existing workspace modes (Voice at the bottom, Office and
  Production below their header). Do not add navigation tabs as part of a reskin. iOS Appearance keeps
  its native segmented picker; Android Appearance adds `.selectableGroup()`. Preserve selected traits,
  tags and external preference updates.
- **Libraries and lists.** Keep library previews from existing loaders, with file-type fallbacks. Opening
  a file still goes directly to its current editor. Thumbnail generation must not modify source files or
  bypass cache and cancellation limits. Review empty states explicitly; a populated mock does not cover
  them. Preserve History's bottom pull-up and native search, selection and swipe behaviour; a swipe
  action must fit the cell's height and insets, and tests cover the revealed buttons and cancellation.
- **Editors.** Rules the Photos and Videos passes proved with tests (minimum canvas height with a panel
  open, pending edits landing as one undo step) are behaviour and survive any restyle.

## Applying the style to another screen

1. **Inventory the existing screen before drawing.** Trace entry/exit, system
   Back, keyboard, menus, swipe/long press, selection, persistence, permissions
   and async lifecycle. Record accessibility IDs and relevant tests. Check both
   platforms; do not invent feature parity.
2. **Define the visual scope.** List the components being restyled and their
   existing owners. Editor chrome is in scope for Style 1.0 (canvas, content
   and engine values are not); this guide does not authorize an editor
   redesign beyond moving its chrome onto the Style tokens and components.
3. **Make mocks first for a new surface.** Use the current controls and content
   hierarchy. Show populated, empty, loading, error, disabled, selected/edit,
   swipe/delete, keyboard and modal states wherever they exist. Include light
   and dark. Validate the proposal with the creator before implementing it,
   unless that implementation has already been explicitly authorized.
4. **Map to Style primitives.** Use the tokens and components in
   [Senko Style 1.0](senko-style.md). Keep view models, callbacks, bindings and
   state lifetimes in place. If a new reusable primitive is necessary, add it as
   the spec describes (token file, both platforms, gallery and spec in one PR),
   keep it presentation-only and review its consumers before changing a shared
   default. Run `python3 scripts/style/check_style.py`; it must pass.
5. **Build and compare native screens.** Capture the actual iOS and Android
   views in the same states as the mock. Check proportions at logical pt/dp,
   not raw screenshot pixels. Include safe areas, status/navigation bars and
   keyboard; a mock is not evidence that native layout or behavior works.
6. **Verify the behavior boundary.** Run relevant existing tests and add targeted
   regression coverage only for changed behavior or uncovered risk. Update stale
   entry selectors or approved color assertions without weakening their checks.
   Include other consumers of shared controls: the Slides composer tests are an
   example of coverage needed when changing a shared Stop color.
7. **Record the result.** Document changed surfaces, preserved interactions,
   tests actually run and remaining limitations. Keep screenshot exports local
   unless requested for the repo. Update the spec if shared tokens or components
   change, and this guide if a process or behaviour rule changes; do not
   introduce a competing per-screen style guide.

## Review checklist

- [ ] Both appearances use the existing theme; Home tiles and working surfaces
  stay neutral. Colored previews remain actual content.
- [ ] Controls come from Senko Style 1.0: circular actions are 40/18/48;
  standalone actions have shapes, icons, labels, usable hit areas and visible
  disabled/selected states.
- [ ] Text reflows on compact screens, large text, long translations and tablet/
  fold layouts. Preserve existing width caps, keyboard insets and RTL behavior.
- [ ] Screen readers expose meaningful labels, selected state and heading order.
  Decorative cat, linework and duplicate thumbnail descriptions are excluded.
- [ ] Back, close, save, selection, swipe, confirmation and restoration still
  behave as before. No action became harder to reach or acquired an extra step.
- [ ] Input, attachments, live output and previews keep their existing owners.
  Stop remains available. Progress follows real work; reduced motion is respected.
- [ ] Required content stays visible: for example, iOS Apple Weather attribution
  and its legal link. Do not infer attribution correctness from Android captures.
- [ ] Native evidence covers empty/error/edit states, not only the happy path.
  Report visual checks separately from live-service or permission-flow testing.

## Existing implementations to study

| Surface | Reference | Useful precedent |
| --- | --- | --- |
| Home/onboarding | [Native identity](native-identity/README.md), current Home rules in PRODUCT | Six neutral tiles, optional artifact row, composer and History lip |
| Files/History | [Files and History notes](files-history-proposal/README.md) | Compact lists, selection shelf, circular actions, swipe padding |
| Voice/Browser/libraries | [Suite implementation](suite-surface-implementation/README.md) | Mode controls, translation typing, actual previews, library empty states |
| Chat | [Chat reskin](chat-reskin/README.md) | Native text preservation, tool cards, attachments, thinking mark and attribution |
| Settings | [Settings implementation](native-settings-reskin.md) | Explicit chrome, native picker compatibility, adaptive actions and compact controls |

Older mockups and captures describe their revision, not necessarily today's UI.
Use current product rules and shared source over an earlier screenshot. The
website and store compositions share the identity; their layouts and animation
timings are not prescriptions for a working native screen.
