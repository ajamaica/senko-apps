# Files + History — reskin mock 02

2026-10-30. **The approved Files and History reskins are implemented in iOS and Android.**

Open the [History state board](history.html) to review 30 states in light/dark,
or [index.html](index.html) for the original Files + History comparison.
Portable copy and exported screens:
`~/Desktop/Senko Files and History mocks`.

The creator clarified that this is mostly a reskin: preserve the current features,
entry points and gestures. Apply the approved Home typography, warm paper, ink,
fine rules, restrained copper and neutral dark surfaces. Reduce space occupied by
headers and rows, without making controls harder to tap.

## What changed from mock 01

- Files uses its existing **X / Files / Select / ⋯** toolbar. iOS has a centered
  inline title; the Android controls variant keeps its leading title. Close and
  overflow have circular surfaces; Select/Done has a pill surface. All retain
  48-point hit areas.
- Real clickable path breadcrumbs replace the invented “Workspace” location menu.
  The sample starts at `/var/senko`; ancestors and folders remain navigable.
- Remove proposed Files search, prominent import button and rich listing thumbnails.
  Existing type icons remain; opening a file still leads directly to its preview.
- Files rows are 64 points, with 48-point action targets. Content starts immediately
  after the toolbar and breadcrumbs.
- History keeps **Your history**, New chat, search, horizontally scrolling
  All/Pinned/Ungrouped/group chips and the conversation count.
- Remove proposed date sections, row timestamps, extra header menu and group dropdown.
  Rows retain title, snippet, pin and group label. Compact rows are 82 points.
- History keeps swipe actions and long-press selection. Selection retains row height.
  The bottom shelf uses existing Export / Move / Delete on iOS, Export / Group /
  Delete on Android, plus conditional iOS Force Sync.

## Review the interactive mock

Files: open a folder, tap breadcrumbs, open a file, select items, or use ⋯ to sort,
show hidden files and access platform-specific actions. The X represents dismissal
back to the caller; the prototype shows a boundary message rather than rebuilding Home.

History: search titles/messages, scroll and tap filter chips, open a conversation,
swipe left for More/Delete, swipe right for Pin, or hold a row to select it.
Right-click or Shift+F10 opens conversation actions for desktop review. Pull down
the handle to reveal the contextual Home underlay; tap or pull up its History lip.
The underlay is illustrative, not a new Home proposal.

Controls **outside** the phones switch platform action sets, iCloud availability,
appearance and empty states. These are review controls, not app controls.
The Android setting demonstrates action availability, not an Android hardware/status-bar mock.

Single screens: `?screen=files` or `?screen=history`; optional `&theme=dark`,
`&platform=android`, `&empty=true`, `&folder=references`.

All data stays in browser memory. Import adds a sample file. Export, sync and AI
suggestions do not invoke services. Preview and conversation content are illustrative;
their native renderers and editors are outside this reskin. Reset restores the sample.

## Existing feature audit

Sources inspected:

- [iOS Files](../../../src/ios/Views/Rootfs/FileBrowserView.swift)
- [iOS Home/History](../../../src/ios/Views/SenkoHome.swift)
- [iOS History selection](../../../src/ios/Views/SessionActions.swift)
- [iOS grouping](../../../src/ios/Views/FolderSheets.swift)
- [iOS presentation and action routing](../../../src/ios/SenkoShell/SenkoRootView.swift)
- Android `SenkoFileBrowserScreen.kt`, `SenkoFileBrowserViewModel.kt`,
  `FilePreviewScreen.kt`, `PreviewContent.kt`, `PreviewFileActions.kt`,
  `SenkoNavigationHost.kt`, `SenkoHistory.kt`, `HistorySwipeRow.kt`,
  `GroupPickerSheet.kt` and `SenkoSessionListViewModel.kt` under `src/android`.

| Area | Existing functionality to preserve | Mock coverage |
| --- | --- | --- |
| Files entry/exit | X close; caller-specific roots; Home, Terminal, Chat, Settings and downloads entry points | X and sample breadcrumbs shown; callers remain outside prototype |
| Paths | Guest paths, scoped filesystems, symlinks, downloaded-file highlighting | Sample guest path; no change proposed to runtime behavior |
| Listing | Folder navigation, file type, metadata, row menu, selection | Interactive sample listing with type icons |
| Sort/display | Name, modified, size, kind, ascending/descending, folders first, persisted hidden-files setting | Interactive; prototype settings reset on reload |
| File transfers | Copy/move selected items, select all, destination browsing, busy/error states | Sample copy/move and destination picker; native progress/errors must remain |
| iOS file actions | Copy absolute path, copy/move, export files, delete, import from overflow; HTML Add to Home Screen | Sample actions shown; HTML-specific action not depicted |
| Android file actions | Copy path, copy/move; nonfolder delete; share/save/print through preview | Platform menu filtering shown; native preview integrations remain outside scope |
| Previews | iOS rich text/Markdown/HTML/Quick Look/fallback; Android text, JSON/CSV, PDF, media/gallery, archive/APK and Office/external fallbacks | Sample content only; preserve renderer choice, source toggle, errors and truncation warnings |
| History entry | Home pull-up/lip, collapse gesture; scroll/filter state while opening a chat | Pull-up interaction and filters demonstrated; native scroll retention remains required |
| History list | Titles, snippets, pins, groups; no date section headers | Shown directly |
| Search/filters | Titles and message content; All, Pinned, Ungrouped, groups with pinned groups first | Interactive sample search/filtering and group pinning |
| Row actions | Swipe Pin/Unpin, More/Delete; long press to select; rename, regenerate title, duplicate, move, export | Interactive sample actions; generation/export simulated |
| Selection | Select all/deselect, export JSON/plain text, group/move, delete; iOS conditional Force Sync | Interactive sample selection and menus |
| iOS extras | Conversation lock/unlock, sync/restore when enabled, Open in new window when supported | Lock and conditional sync menus shown; authentication, cloud operations and tablet windows outside mock |
| Groups | Pin, rename, new conversation, dissolve while keeping chats, delete with chats | Sample group menu and deletion confirmation |
| Group picker | Names/descriptions, existing group counts, remove from group, AI suggestions/merge, duplicate-name handling, retry/errors | Sample new-group form, optional description, suggestion and duplicate check; complete native picker behavior remains required |
| Empty/error states | Empty versus no matches, clear filters; export/transfer failures | Empty/no matches shown; runtime error UI remains unchanged |
| Tablet/sidebar | Home/settings, active conversation, expanded navigation | Outside phone reskin proposal; preserve existing behavior |

This audit records behavior to retain, not a request to implement new features or
force platform parity. In particular, neither current Files listing has search;
Android import is not being added, and a new thumbnail pipeline is not proposed.

## Export and checks

Run:

```sh
uv run --with playwright python docs/design/files-history-proposal/render.py
```

Exports light/dark, folder, selection, options, preview, group, search, swipe and
empty review states. Exercises the mock interactions, platform action differences,
History gestures, narrow layouts (320/390/430 points) and browser errors.
These are browser mockups, not native screenshots or store assets.

## Files implementation

The native Files change is confined to `FileBrowserView.swift`, its Home presentation
in `SenkoRootView.swift`, and Android `SenkoFileBrowserScreen.kt`. It applies the
approved typography, compact rows, outline icons, quiet breadcrumbs, circular close
and overflow buttons, Select pill, and copy/move selection shelf. The redundant iOS
Home-wrapper Done button is removed; the browser's X still dismisses it.

Sorting, import/export, hidden files, runtime paths, selection, preview routing,
copy/move, deletion confirmation and existing platform differences remain in place.
Shared palettes and marketing/build versions are unchanged. Android metadata now
omits the separator when file size is blank.

Both app builds passed. Local iOS simulator installation uses the pre-existing
cached simulator FFmpeg frameworks in the built app bundle; no dependency or
project packaging changes are included. Native review captures are in
`~/Desktop/Senko built Files`.

## History state review

`render_history.py` exports 30 states, each in light and dark, and generates
[history.html](history.html). The board covers both swipe directions, pinned/unpinned,
actions, rename/blank/saved titles, regeneration busy state, empty/two-item selection,
export format/progress/preview, grouping/rename/removal, deletion measurement/single/
bulk/result, empty/search/long-title states, locks and conditional iCloud actions.

Rename preserves category, matching both current native implementations. The iOS
delete sheet retains its attachment measurement gate, filenames, permanent-deletion
warning, and explicit Cancel/Delete. No fabricated undo is offered. Android's
existing native rename/delete dialogs remain platform-specific; the board depicts
iOS phone states, not a proposal to replace Android dialogs with iOS sheets.

This state board remains a browser prototype. All sample operations are in memory; generation,
export and sync are demonstrations. The renderer checks rename enablement/cancel/save,
pin/unpin, empty selection, deletion gating/cancel/confirm, and narrow-screen layouts.

Native validation: the iOS Home → Files → overflow → Select → Done → X → Home
Maestro flow passed, with captured screens. Android was visually checked on the
review emulator in list, overflow and selection states; its Maestro driver failed
to connect, so no Android automated UI pass is claimed. Both final app builds and
both browser-mock verification scripts passed.

## History implementation, 2026-10-30

Both native apps use the compact header, circular compose control, quieter filters,
82-point minimum conversation rows, and neutral selection shelf. Existing search,
filters, grouping, exports, locks, and deletion safeguards retain their behavior.
iOS keeps system swipe actions; tighter row insets remove the extra vertical padding.
Android swipe buttons have 8-point vertical insets and equal horizontal spacing.
The state board uses the same swipe spacing.

Both native builds passed. All four existing Android `HistorySurfaceTest` tests
passed. The iOS Maestro flow verified Home tiles, absence of the input Add button,
History opening, swipe Delete, cancellation, long-press selection, and Done in
light and dark. A separate flow verified direct Home Voice entry and all three
Voice workspace tabs. Android swipe, delete confirmation, and selection were
visually reviewed on the dedicated emulator with temporary sample sessions; its
original database was restored afterward.
Native captures are in `~/Desktop/Senko built History`.

## Review regression checks

Run `uv run --with playwright python docs/design/files-history-proposal/check_interactions.py`
for group names containing separators and quotes, recursive folder copies into a
descendant, rejection of cyclic moves in both the picker and action handler, and
breadcrumb/parent navigation after moving a folder. Copying uses a snapshot of the
source tree so it cannot traverse the newly created copy.

The native iOS filled Delete button pairs `SenkoDesign.error` with `onError`: white
on dark red in light appearance (6.54:1), dark red on pale pink in dark appearance
(7.66:1). This matches the semantic foreground/background pairing used on Android.

Standalone actions now use outlined pills, including Select all/Deselect all,
Group options, empty-state actions, and dialog controls. Both native apps retain
48-point minimum touch targets; the mock count row grows to fit its action.
