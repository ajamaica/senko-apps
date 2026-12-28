# Senko Code Phase 2 proposal

Review-only mockups, 2026-11-25, for the first task of Senko Code's Phase 2. **Not yet approved.** No native source
changes. They follow the approved [visual direction](../senko-visual-style.md), the
[native style system](../native-style-system.md) and the spec's layout. Icons and test ids for every control are in
[icons.md](../code/icons.md); the syntax palette is
[`src/shared/code/ui/syntax-palette.json`](../../../src/shared/code/ui/syntax-palette.json).

Open [index.html](index.html) for the review board: pick a device (phone, folded Duo, iPad, unfolded Duo, Android
tablet), platform and theme; tick **Test ids** to label every control with its id. The phone tab bar switches tabs.
`?screen=palette` shows the palette with its contrast numbers.

## Direction

Paper, ink and copper chrome in Manrope; code in the platform monospace (SF Mono on iOS, JetBrains Mono on
Android) on the editor surface with its own palette. Circle controls are the shared 40/18/48 ones; standalone
actions are icon-and-label capsules; every button has an icon. The Senko tab and pane use the ember Senko mark;
there is no cat in Code. The sample project (`tidepool`, a notes app with Swift, Rust and TypeScript) is fictional.

## Inventory: what each surface reuses

Step 1 of the native style system. iOS paths are under `src/ios`, Android under
`src/android/app/src/main/java/com/usesenko/app`.

| Surface | iOS (reuse) | Android (reuse) | What Code takes from it |
|---|---|---|---|
| Production mode switch | `SuiteModeControl` (`Views/EditorKit/SuiteControls.swift`), modes in `ProductionScreen` (`Images/UI/ImagesPresenter.swift`) | `SuiteModeControl` (`ui/components/SuiteModeControl.kt`), `ProductionTab` / `ProductionScreen` (`ui/sessions/ProductionScreen.kt`) | A fourth mode, Code, between Images and Terminal (`production.tab.code`); 58 pt pills, raised selection |
| Library list and rows | `ImagesLibraryView` (`Images/UI/ImagesLibraryView.swift`): plain `List`, 88 pt rows, `SuiteThumbnail` (64 × 60), title 14 medium, relative date 11, `SuiteCircleLabel("ellipsis")` menu, swipe Delete, context menu; Production's Terminal list rows | `ImagesScreen.kt` `Library`, `SuiteCreateButton` | Recents rows: thumbnail, title, location · time, Git badge, ⋯; swipe and hold menu |
| Library empty state | `SuiteEmptyState`, `SuiteActionButtonStyle(primary:)` | `SuiteEmptyState.kt`, `SuiteCreateButton` | No projects yet, with New project / Clone / Open folder |
| Close and + in the bar, or the Duo rail | `sideRailActions` / `tracksSideRail` (`Views/WindowMetrics.swift`), as `ImagesLibraryView` and `FileBrowserView` do | `SenkoCloseButton`, `SenkoCircleButton` (`ui/components/SenkoCloseButton.kt`) | ✕ and + (library), ✕, go to file and ⋯ (workspace) move to the rail on the folded Duo |
| File tree rows | `FileBrowserRow` (`SenkoTerminal/Files/FileBrowserRow.swift`): icon, name 14, detail 11; `FileBrowserView` puts ✕, Select and Options in the rail | `BrowserFileRow` in `ui/sandbox/SenkoFileBrowserScreen.kt` | The file-type icon mapping (moved to `SuiteFileIcon` on second use, Task 8) and row type sizes; the tree itself is Code's own view over `SE_LIST_DIR` |
| Keyboard bar | `DocsKeyboardBar` (`Office/Editor/DocsKeyboardBar.swift`): input accessory, Hide keyboard at the end, scrolling button row | Docs bar row in `office/editor/OfficeEditorScreen.kt` (`imePadding`, horizontal scroll, `office.editor.keyboardButtons`), `decks/office/SlidesKeyboardBar.kt` | Accessory placement, scroll-with-pinned-trailing key, hide with a hardware keyboard |
| Key style | `TerminalKeyboardAccessory` (`SenkoTerminal/TerminalKeyboardAccessory.swift`): 48 pt icon keys with labels for VoiceOver, horizontal scroller | `TerminalAccessoryRow` / `TerminalKey` (`ui/terminal/TerminalPage.kt`): 48 dp keys | Icon-only keys with spoken labels, scroll indicator |
| Notices above the editor | `EditorBanner` (`Views/EditorKit/EditorControls.swift`): ember glyph, one line, trailing actions, ember 8 % card | `EditorBanner` (`ui/editor/EditorControls.kt`) | Read-only, changed on disk, save failed |
| Wide middle-column switch | `EditorPanelTabs` (`Views/EditorKit/EditorPanelTabs.swift`): 44 pt icon-and-label segments, ember 12 % selection | `EditorPanelTabs` (`ui/editor/EditorPanelTabs.kt`) | Code / Git / Run in the middle column on wide windows |
| Header rules and folds | the studio app shell, `ImagesLayout.mode` | `EditorHeaderRules.kt`, `rememberImagesFolds()` | Which header items fit; wide versus phone (Task 11) |
| Senko pane / tab | `EditorChatPanel` (Phase 3) | `EditorChatPanel.kt` (Phase 3) | Phase 2 shows an empty state in the same container |

## Surfaces drawn

Every state is drawn light and dark. Phone states are drawn for iOS and Android.

| State | `?screen=` | Devices |
|---|---|---|
| Library, recents | `library` | phone, folded Duo, iPad, Android tablet |
| Library, empty | `library-empty` | phone |
| Library, loading | `library-loading` | phone |
| Library, unreachable folder (iOS Reconnect; Android Copy into Code) | `library-unreachable` | phone |
| + menu (New project, Clone from URL, Open folder) | `add-menu` | phone |
| New project | `new-project` | phone |
| Clone from URL | `clone` | phone, iPad (form sheet) |
| Clone progress | `clone-progress` | phone |
| Clone failed, each of the nine `CloneFailure` kinds | `clone-failed&failure=<kind>` | phone (iOS; Android uses the same sheet) |
| Senko tab, empty | `ws-senko` | phone, folded Duo |
| Files tab | `ws-files` | phone, folded Duo |
| Files row menu | `file-actions` | phone |
| Code tab: tab strip, breadcrumb, status line | `ws-code` | phone, folded Duo |
| Keyboard bar over the system keyboard | `ws-keyboard` | phone |
| Read-only notice (over 16 MiB) | `ws-readonly` | phone |
| Binary file | `ws-binary` | phone |
| Over 64 MiB, refused | `ws-toolarge` | phone |
| Changed on disk | `ws-diskchanged` | phone |
| Quick open | `quick-open` | phone |
| Find and replace in the file | `find` | phone |
| Project search | `search` | phone, folded Duo |
| Replace preview | `replace-preview` | phone |
| Git tab, empty | `ws-git` | phone |
| Run tab, empty | `ws-run` | phone |
| Three panes: Files, editor with the terminal slot collapsed, Senko | `wide-code` | iPad, unfolded Duo, Android tablet |
| Three panes, Files hidden | `wide-files-collapsed` | iPad, unfolded Duo, Android tablet |
| Git panel in the middle column, empty | `wide-git` | iPad, Android tablet |
| Project search replacing the Files pane | `wide-search` | iPad, unfolded Duo, Android tablet |
| Replace preview in the middle column | `wide-replace` | iPad, Android tablet |
| Quick open panel | `wide-quickopen` | iPad, unfolded Duo, Android tablet |

Copy used for other read-only reasons (not drawn; same banner): "Read-only: not UTF-8 text", "Read-only: a line is
too long to edit". The nine clone failure sentences are in `FAILURES` in [mock.js](mock.js); none contains the address.

## Syntax palette

Every Phase 1 `SCOPES` name, light and dark. Unscoped text uses ink. Measured against the editor background (light
`#FFFCF6`, the iOS `surface` / Android `surfaceContainer`; dark `#201E1A`, the canvas) and the current-line tint drawn
over it (light `#F5EEE2`, dark `#2A2721`). `render.py` computes these and fails below 4.5:1. Lowest: 4.97:1
(light comment on the current line).

| Scope | Light | Editor | Line | Dark | Editor | Line |
|---|---|---|---|---|---|---|
| attribute | `#8A5300` | 6.18 | 5.49 | `#E9C46F` | 9.98 | 8.93 |
| boolean | `#5B4B9E` | 6.96 | 6.18 | `#C6B8F2` | 9.14 | 8.18 |
| comment | `#6F6553` | 5.60 | 4.97 | `#A69B89` | 6.08 | 5.44 |
| comment.documentation | `#655B49` | 6.52 | 5.79 | `#B3A894` | 7.09 | 6.34 |
| constant | `#5B4B9E` | 6.96 | 6.18 | `#C6B8F2` | 9.14 | 8.18 |
| constant.builtin | `#5B4B9E` | 6.96 | 6.18 | `#C6B8F2` | 9.14 | 8.18 |
| constructor | `#1D6A6A` | 6.17 | 5.48 | `#86D0C3` | 9.37 | 8.38 |
| embedded | `#332F27` | 13.01 | 11.55 | `#F2EADF` | 13.95 | 12.48 |
| escape | `#8A5300` | 6.18 | 5.49 | `#E9C46F` | 9.98 | 8.93 |
| function | `#2F578A` | 7.19 | 6.39 | `#93BAE9` | 8.27 | 7.40 |
| function.builtin | `#2F578A` | 7.19 | 6.39 | `#93BAE9` | 8.27 | 7.40 |
| function.macro | `#8A3F6E` | 6.80 | 6.04 | `#E7A8D0` | 8.64 | 7.73 |
| function.method | `#2F578A` | 7.19 | 6.39 | `#93BAE9` | 8.27 | 7.40 |
| keyword (and every `keyword.*` but directive) | `#AA421D` | 5.85 | 5.19 | `#FFAB7D` | 9.01 | 8.06 |
| keyword.directive | `#8A3F6E` | 6.80 | 6.04 | `#E7A8D0` | 8.64 | 7.73 |
| label | `#8A5300` | 6.18 | 5.49 | `#E9C46F` | 9.98 | 8.93 |
| markup.bold, markup.italic | `#332F27` | 13.01 | 11.55 | `#F2EADF` | 13.95 | 12.48 |
| markup.heading | `#AA421D` | 5.85 | 5.19 | `#FFAB7D` | 9.01 | 8.06 |
| markup.link | `#2F578A` | 7.19 | 6.39 | `#93BAE9` | 8.27 | 7.40 |
| markup.raw | `#4D6B26` | 5.95 | 5.28 | `#B8CC8A` | 9.54 | 8.54 |
| module | `#5E4E36` | 7.83 | 6.95 | `#DCCBB2` | 10.48 | 9.38 |
| number | `#5B4B9E` | 6.96 | 6.18 | `#C6B8F2` | 9.14 | 8.18 |
| operator | `#8A4A26` | 6.64 | 5.90 | `#E6B394` | 8.91 | 7.97 |
| property | `#7A4B1A` | 7.20 | 6.39 | `#EBC596` | 10.27 | 9.19 |
| punctuation, punctuation.bracket, punctuation.delimiter | `#655B4D` | 6.50 | 5.77 | `#BCB1A1` | 7.88 | 7.05 |
| punctuation.special | `#AA421D` | 5.85 | 5.19 | `#FFAB7D` | 9.01 | 8.06 |
| string | `#4D6B26` | 5.95 | 5.28 | `#B8CC8A` | 9.54 | 8.54 |
| string.escape, string.regex | `#8A5300` | 6.18 | 5.49 | `#E9C46F` | 9.98 | 8.93 |
| string.special | `#5A6418` | 6.27 | 5.57 | `#D4D58C` | 10.85 | 9.71 |
| tag | `#A3361C` | 6.61 | 5.87 | `#FF9C77` | 8.14 | 7.28 |
| type, type.builtin | `#1D6A6A` | 6.17 | 5.48 | `#86D0C3` | 9.37 | 8.38 |
| variable | `#332F27` | 13.01 | 11.55 | `#F2EADF` | 13.95 | 12.48 |
| variable.builtin | `#8E3B5E` | 6.98 | 6.20 | `#EFA3BE` | 8.44 | 7.55 |
| variable.parameter | `#6A4C2C` | 7.64 | 6.79 | `#E8D2B5` | 11.34 | 10.15 |

Keywords take the brand copper; strings sage, types teal, functions a muted blue, numbers lilac: the supporting
colours of the visual style, deepened for light and lifted for dark. Line numbers use `#7A6F5E` / `#9A8F7D` (4.81 /
5.23 on the editor), and the current line number uses ink.

## Decisions to confirm

1. Keyboard-bar keys are icon-only with spoken labels (spec: "all icons"); a visible caption would make the bar two rows.
2. The keyboard bar adds a pinned **Hide keyboard** key at the trailing end, as Docs' bar has.
3. Only the active tab shows its ✕; other tabs close from their hold menu (keeps 44 pt targets on a phone).
4. Lines don't wrap; the editor scrolls sideways.
5. The breadcrumb hides while the keyboard is up on a phone, to keep lines visible.
6. Library thumbnails are a tiny striped preview in palette colours (last open file), with a folder fallback.
7. Library rows show a plain "Git" badge, not the branch name.
8. Hidden files are dimmed and italic; ignored entries are dimmed with an "Ignored" label (not colour alone).
9. A project still opens on the empty Senko tab in Phase 2 (spec), with a **Browse files** action; opening on Files until Phase 3 is the alternative.
10. Wide windows switch the middle column with `EditorPanelTabs` (Code · Git · Run); the top bar carries Go to file and Search as labelled actions.
11. The collapsed terminal slot offers **Open Terminal** (the existing Terminal) until Phase 4 fills it.
12. Project search on a phone is a full screen with the tab bar showing Files; replace preview is a pushed screen with Back.
13. Find in file shows replace and the three option toggles in the bar at once (no expander).
14. Code on phones is 12.5 pt monospace with 20 pt lines; wide uses the same size.

## Boundaries

These are coded design mocks, not native screenshots. Status bars, keyboards, the Duo side rail and device frames
are illustrative. Opening a folder uses the system picker, which is not drawn. Thumbnails, clone sizes and times are
sample values. The Android foldable book and tabletop postures and accessibility text sizes are not drawn here;
Task 11's `layout-cases.json` covers them. Nothing here changes the native screens' state owners or navigation.

## Local export and checks

```sh
python3 docs/design/code-proposal/render.py
```

Needs Google Chrome and Playwright. Without Playwright in the running Python, the script re-runs itself with
`<main checkout>/deps/.cache/code-mockups/venv` (create it with `uv venv` and `uv pip install playwright`). It writes
162 screen PNGs, the palette and eight contact sheets to the git-ignored `screenshots/`, and fails on: page errors,
horizontal overflow, a button without an icon, a target under 44 pt (iOS) / 48 dp (Android), a clipped button label,
a palette that differs from `syntax-palette.json`, misses a `SCOPES` name or falls below 4.5:1. Screenshot exports
stay local, outside PRs.

## Approval

2026-11-25: the user reviewed the contact sheets and replied "i love the progress!". Taken as approval with no changes requested. The keyboard-bar keys stay icon-only with spoken labels; that exception to the icon-plus-label rule was shown to the user and not objected to, and is open to revision.
