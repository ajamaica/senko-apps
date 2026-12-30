# Senko Code icons and test ids

Every control in the Phase 2 mockups (`docs/design/code-proposal`), with its SF Symbol (iOS), its Compose icon
(Android, `androidx.compose.material:material-icons-extended`, `Icons.Outlined` unless noted) and its test id. The
same id is used on both platforms (`accessibilityIdentifier` / `Modifier.testTag`). Tasks 2 to 12 read this table.

Rules that apply to every row:

- Every button shows an icon. Standalone actions show the icon and a label. Circle controls (✕, ⋯, +, go to file)
  and keyboard-bar keys show only the icon and always carry an accessibility label.
- Senko's own surfaces use the ember Senko mark: `SenkoMarkIcon` on iOS, `R.drawable.senko_mark` tinted
  `colorScheme.primary` on Android. Never `sparkles` or `AutoAwesome`.
- **custom** means a vector asset Code adds (iOS asset catalog symbol image, Android `res/drawable/ic_code_*.xml`),
  drawn on the 24-point grid the mockups use. **†** marks a system name to confirm in SF Symbols 7 or in
  material-icons-extended when the task that uses it starts; if it is missing, use the custom drawing from `mock.js`.
- Circle controls use `SuiteCircleLabel` / `SenkoCircleButton` (40 visible, 18 glyph, 48 touch). On the folded Duo,
  each screen's ✕ and top actions move to `sideRailActions` with the same ids.
- The icon-only list is exact: the keyboard bar's keys (`code.keys.*`), the circles (`code.library.add`,
  `production.close`, `code.project.<title>.more`, `code.workspace.close`, `.quickOpen`, `.more`, `.search`,
  `code.find.previous`, `.next`, `.close`, `code.search.close`, `code.replace.back`, `code.files.collapse`, `.expand` (Android),
  `code.terminal.open`, and the sheets' ✕), the active tab's ✕ (`code.tabs.close`, a 44 pt glyph inside the tab,
  tolerated for now), and Files' Search / New file / New folder, which become compact circles when the Files pane is too
  narrow for their labels (200 pt / dp in German or Japanese), and iOS's status line path (`code.status.path`), whose folder
  stays alone when the text has no room. Third class: system swipe actions on file rows and
  library rows (iOS: `code.files.swipe.*`, `code.project.swipe.*`). iOS draws a swipe action's title only on rows
  taller than these (44 pt file rows, library rows), so they show their icon with an accessibility label; the plan
  requires swipe on phone, and each row's hold menu carries the same actions with icon and label. Rows stay their height.
- What the tests walk (Task 12, `CodeUITests.testEveryButtonHasAnIconAndLabel`, `CodeNativeTest.everyButtonHasAnIconAndLabel`):
  the library, its + menu, New project and Clone sheets (and on iOS a project's ⋯ menu), the editor with the keyboard
  bar and the find bar, quick open, the ⋯ menu (iOS: the Project menu) and the command palette, Files with a row's hold menu, swipe actions and
  the name and move sheets, (iOS) a library row's swipe actions and (Android) its hold menu (Android also the delete dialog), project search with its options, Preview replace and the
  replace preview, Senko, Git and Run, and the wide panes with Files shown and hidden. Every `code.*` button reached has
  a label; outside the list above it shows a label beside its icon (Android: visible text in the button; iOS: laid out
  at least 60 pt wide and wider than tall, or a 44 pt stacked tab). Not walked: notices that need a failure (save failed,
  changed or deleted on disk, the restore notice, clone failures) and iOS system alerts, whose buttons iOS draws as
  text. Neither test can see the icon itself; icons are reviewed against this table.

## Production and library

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Production mode: Code | `chevron.left.forwardslash.chevron.right` | `Code` | `production.tab.code` |
| Close Production | `xmark` | `Close` (`SenkoCloseButton`) | `production.close` |
| + menu (New or open project) | `plus` | `Add` | `code.library.add` |
| + menu › New project | `folder.badge.plus` | `CreateNewFolder` | `code.library.new` |
| + menu › Clone from URL | `arrow.down.circle` | `Download` | `code.library.clone` |
| + menu › Open folder | `folder` | `FolderOpen` | `code.library.open` |
| Recent project row | thumbnail (no glyph) | thumbnail | `code.project.<title>` |
| Row swipe › Delete / Remove from recents (iOS) | `trash` / `xmark.circle` | n/a (hold menu) | `code.project.swipe.delete`, `code.project.swipe.forget` |
| Row Git badge | `arrow.triangle.branch` | custom `ic_code_branch` | (part of the row) |
| Row ⋯ menu | `ellipsis` | `MoreHoriz` | `code.project.<title>.more` |
| Row menu › Rename (library projects) | `pencil` | `Edit` | `code.project.menu.rename` |
| Row menu › Remove from recents | `xmark.circle` | `RemoveCircleOutline` | `code.project.menu.forget` |
| Row menu › Delete (library projects, asks) | `trash` | `Delete` | `code.project.menu.delete` |
| Reconnect (iOS stale bookmark) | `link` | n/a | `code.project.<title>.reconnect` |
| Copy into Code (Android, no POSIX path) | n/a | `ContentCopy` | `code.project.<title>.copyIn` |
| Unreachable warning glyph | `exclamationmark.triangle` | `WarningAmber` | (part of the row) |
| Recents list / loading | n/a | n/a | `code.library.list`, `code.library.loading` |
| Empty state glyph | `chevron.left.forwardslash.chevron.right` | `Code` | `code.empty` |
| Empty › New project | `plus` | `Add` | `code.empty.new` |
| Empty › Clone from URL | `arrow.down.circle` | `Download` | `code.empty.clone` |
| Empty › Open folder | `folder` | `FolderOpen` | `code.empty.open` |

## New project and clone

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| New project sheet ✕ | `xmark` | `Close` | `code.create.close` |
| Name field | n/a | n/a | `code.create.name` |
| Create project | `plus` | `Add` | `code.create.confirm` |
| Clone sheet ✕ | `xmark` | `Close` | `code.clone.close` |
| Repository address / project name fields | n/a | n/a | `code.clone.url`, `code.clone.name` |
| Clone | `arrow.down.circle` | `Download` | `code.clone.start` |
| Progress (bar and phases) | `checkmark` for done phases | `Check` | `code.clone.progress` |
| Cancel clone | `xmark` | `Close` | `code.clone.cancel` |
| Try again | `arrow.clockwise` | `Refresh` | `code.clone.retry` |
| Failure: Network | `wifi.slash` | `WifiOff` | `code.clone.failure.network` |
| Failure: AuthRequired | `key` | `Key` | `code.clone.failure.authRequired` |
| Failure: NotFound | `questionmark.circle` | `AutoMirrored.Outlined.HelpOutline` | `code.clone.failure.notFound` |
| Failure: Tls | `exclamationmark.shield` | `GppMaybe` | `code.clone.failure.tls` |
| Failure: UnsupportedUrl | `link` | `Link` | `code.clone.failure.unsupportedUrl` |
| Failure: TooLarge | `scalemass` | `Scale` | `code.clone.failure.tooLarge` |
| Failure: NameTaken | `doc.on.doc` | `ContentCopy` | `code.clone.failure.nameTaken` |
| Failure: Cancelled | `stop.circle` | `StopCircle` | `code.clone.failure.cancelled` |
| Failure: Io | `externaldrive.badge.exclamationmark` † | `Storage` | `code.clone.failure.io` |
| Info note | `info.circle` | `Info` | (static) |

## Workspace chrome

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Close project ✕ (rail on folded Duo) | `xmark` | `Close` | `code.workspace.close` |
| Go to file (quick open; iOS: at the end of the file tabs) | `doc.text.magnifyingglass` | `FindInPage` | `code.workspace.quickOpen` |
| Project's name (opens the Project menu) | `chevron.down` | | `code.workspace.title` |
| Undo / Redo (rail on folded Duo) | `arrow.uturn.backward` / `arrow.uturn.forward` | | `code.workspace.undo`, `code.workspace.redo` |
| Ask Senko (rail on folded Duo; beside Hide keyboard while the keyboard covers it) | Senko mark | | `code.workspace.ask`, `code.keys.ask` |
| Minimize Senko's panel | `arrow.down.right.and.arrow.up.left` | | `code.senko.minimize` |
| Show in Files (the status line's path) | `folder` | | `code.status.path` |
| Project menu › Problems | `exclamationmark.triangle` | | `code.workspace.menu.problems` |
| Project menu › Language server | as in the palette | | `code.workspace.menu.languageServer` |
| Project menu › Remove from recents | `xmark.circle` | | `code.workspace.menu.forget` |
| More ⋯ (Android) | | `MoreHoriz` | `code.workspace.more` |
| Search (wide top bar, Android) | | `Search` | `code.workspace.search` |
| Phone tab: Files | `folder` | `Folder` | `code.tab.files` |
| Phone tab: Code | `chevron.left.forwardslash.chevron.right` | `Code` | `code.tab.code` |
| Phone tab: Senko | Senko mark | `R.drawable.senko_mark` | `code.tab.senko` |
| Phone tab: Git | `arrow.triangle.branch` | custom `ic_code_branch` | `code.tab.git` |
| Phone tab: Run | `play` | `PlayArrow` | `code.tab.run` |
| Wide: Code / Git / Run (iOS: the mode column; Android: `EditorPanelTabs`) | as the phone tabs | as the phone tabs | iOS `code.tab.code`, `.git`, `.run`; Android `code.pane.code`, `.git`, `.run` |
| Pane divider | n/a | n/a | `code.pane.divider.files`, `code.pane.divider.senko` |
| Terminal slot (wide, collapsed) | `terminal` | `Terminal` | `code.terminal.slot` |
| Terminal slot › Open Terminal | `terminal` | `Terminal` | `code.terminal.open` |

## Files

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Tree | n/a | n/a | `code.files.tree` |
| Folder row (expand) | `chevron.right` / `chevron.down` + `folder` | `AutoMirrored.Outlined.KeyboardArrowRight` / `ExpandMore` + `Folder` | `code.files.row.<path>` |
| File row | file-type icon from `SuiteFileIcon` (moved from `FileBrowserRow`) | `SuiteFileIcon.kt` | `code.files.row.<path>` |
| Search (opens project search) | `magnifyingglass` | `Search` | `code.files.search` |
| New file | `doc.badge.plus` | `NoteAdd` | `code.files.newFile` |
| New folder | `folder.badge.plus` | `CreateNewFolder` | `code.files.newFolder` |
| Row menu | n/a | n/a | `code.files.menu` |
| Row menu › Rename | `pencil` | `Edit` | `code.files.rename` |
| Row menu › Move | `folder` + arrow: `arrow.forward.folder` | `DriveFileMove` | `code.files.move` |
| Row menu › Delete (asks) | `trash` | `Delete` | `code.files.delete` |
| Hide and show files (wide) | `folder`, Files in the mode column | `ViewSidebar` | iOS `code.tab.files`; Android `code.files.collapse`, `code.files.expand` |

## Editor

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Tab strip / a tab | `doc` | `AutoMirrored.Outlined.InsertDriveFile` | `code.tabs`, `code.tabs.tab.<path>` |
| Close tab (active tab only) | `xmark` | `Close` | `code.tabs.close` |
| Breadcrumb / segment (Android; iOS has the path in the status line, `code.status.path`) | n/a | `Folder`, `AutoMirrored.Outlined.InsertDriveFile` | `code.breadcrumb`, `code.breadcrumb.<index>` |
| Text view | n/a | n/a | `code.editor.text` |
| Status line (language, Ln:Col, read-only; Android: saved) | `lock` when read-only | `Lock` | `code.editor.status` |
| Read-only banner (`EditorBanner`) | `lock` | `Lock` | `code.editor.readOnly` |
| Binary file (`SuiteEmptyState`) | `doc.questionmark` † | `AutoMirrored.Outlined.HelpOutline` | `code.editor.binary` |
| Binary › Close tab | `xmark` | `Close` | `code.editor.binary.close` |
| Over 64 MiB (`SuiteEmptyState`) | `scalemass` | `Scale` | `code.editor.tooLarge` |
| Over 64 MiB › Open Terminal | `terminal` | `Terminal` | `code.editor.tooLarge.terminal` |
| Over 64 MiB › Close tab | `xmark` | `Close` | `code.editor.tooLarge.close` |
| Changed on disk (`EditorBanner`) | `arrow.clockwise` | `Refresh` | `code.editor.diskChanged` |
| Changed on disk › Reload | `arrow.clockwise` | `Refresh` | `code.editor.reload` |
| Changed on disk › Keep mine | `checkmark` | `Check` | `code.editor.keepMine` |
| Save failed (`EditorBanner`, not drawn) | `exclamationmark.triangle` | `WarningAmber` | `code.editor.saveFailed` |

### Keyboard bar

In this order (Task 9 writes it to `src/shared/code/ui/keyboard-bar.json`). It scrolls sideways; Hide keyboard stays
pinned at the trailing end. Bracket and punctuation keys are drawn glyphs, never text.

| Key | Accessibility label | SF Symbol | Android | Test id |
|---|---|---|---|---|
| Tab | Tab | `arrow.right.to.line` | `AutoMirrored.Outlined.KeyboardTab` | `code.keys.tab` |
| `{` | Open brace | custom `code.brace.open` | custom `ic_code_brace_open` | `code.keys.braceOpen` |
| `}` | Close brace | custom `code.brace.close` | custom `ic_code_brace_close` | `code.keys.braceClose` |
| `(` | Open parenthesis | custom `code.paren.open` | custom `ic_code_paren_open` | `code.keys.parenOpen` |
| `)` | Close parenthesis | custom `code.paren.close` | custom `ic_code_paren_close` | `code.keys.parenClose` |
| `[` | Open bracket | custom `code.bracket.open` | custom `ic_code_bracket_open` | `code.keys.bracketOpen` |
| `]` | Close bracket | custom `code.bracket.close` | custom `ic_code_bracket_close` | `code.keys.bracketClose` |
| `"` | Quote | custom `code.quote` | custom `ic_code_quote` | `code.keys.quote` |
| `;` | Semicolon | custom `code.semicolon` | custom `ic_code_semicolon` | `code.keys.semicolon` |
| ← | Left | `arrow.left` | `AutoMirrored.Outlined.ArrowBack` | `code.keys.left` |
| → | Right | `arrow.right` | `AutoMirrored.Outlined.ArrowForward` | `code.keys.right` |
| ↑ | Up | `arrow.up` | `ArrowUpward` | `code.keys.up` |
| ↓ | Down | `arrow.down` | `ArrowDownward` | `code.keys.down` |
| Undo | Undo | `arrow.uturn.backward` | `AutoMirrored.Outlined.Undo` | `code.keys.undo` |
| Redo | Redo | `arrow.uturn.forward` | `AutoMirrored.Outlined.Redo` | `code.keys.redo` |
| Find | Find | `magnifyingglass` | `Search` | `code.keys.find` |
| Go to definition (Phase 5, hidden until then) | Go to definition | `arrow.turn.down.right` | `SubdirectoryArrowRight` | `code.keys.definition` |
| Hide keyboard (pinned) | Hide keyboard | `keyboard.chevron.compact.down` | `KeyboardHide` | `code.keys.hideKeyboard` |

Arrow keys are physical directions (they move the caret in the text's own direction), so on iOS they keep their
glyph in right-to-left layouts; Android uses the `AutoMirrored` left/right icons only for the drawing, not the action.

## Quick open, find and project search

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Quick open sheet ✕ | `xmark` | `Close` | `code.quickOpen.close` |
| Quick open field | `magnifyingglass` | `Search` | `code.quickOpen.field` |
| Quick open results / a result | `doc` | `AutoMirrored.Outlined.InsertDriveFile` | `code.quickOpen.results`, `code.quickOpen.result` |
| Find bar | n/a | n/a | `code.find` |
| Find field and count | n/a | n/a | `code.find.query`, `code.find.count` |
| Previous match | `chevron.up` | `KeyboardArrowUp` | `code.find.previous` |
| Next match | `chevron.down` | `KeyboardArrowDown` | `code.find.next` |
| Close find | `xmark` | `Close` | `code.find.close` |
| Replace field | n/a | n/a | `code.find.replace` |
| Replace (one) | `arrow.2.squarepath` | `FindReplace` | `code.find.replaceOne` |
| Replace all | `text.badge.checkmark` | `AutoMirrored.Outlined.PlaylistAddCheck` | `code.find.replaceAll` |
| Match case toggle | `textformat` | custom `ic_code_match_case` | `code.find.case` / `code.search.case` |
| Whole word toggle | custom `code.wholeWord` | custom `ic_code_whole_word` | `code.find.word` / `code.search.word` |
| Regex toggle | custom `code.regex` | custom `ic_code_regex` | `code.find.regex` / `code.search.regex` |
| Include / exclude globs | `line.3.horizontal.decrease.circle` | `FilterAlt` | `code.search.globs` |
| Close search | `xmark` | `Close` | `code.search.close` |
| Search and replace fields | `magnifyingglass`, `arrow.2.squarepath` | `Search`, `FindReplace` | `code.search.query`, `code.search.replace` |
| Summary ("4 results in 3 files"; truncated notice) | n/a | n/a | `code.search.summary` |
| Results / a file group / a match | `chevron.down` + `doc` | `ExpandMore` + `AutoMirrored.Outlined.InsertDriveFile` | `code.search.results`, `code.search.file.<path>`, `code.search.match` |
| Replace preview | n/a | n/a | `code.replace.preview` |
| Include file checkbox | `checkmark` in a box | `Checkbox` | `code.replace.include.<path>` |
| Back to results / close preview | `chevron.left` / `xmark` | `AutoMirrored.Outlined.ArrowBack` / `Close` | `code.replace.back` |
| Cancel | `xmark` | `Close` | `code.replace.cancel` |
| Replace in N files | `arrow.2.squarepath` | `FindReplace` | `code.replace.apply` |
| Show the replace row (find bar, when hidden) | `arrow.2.squarepath` | `FindReplace` | `code.find.showReplace` |
| Bad pattern / failed search line | `exclamationmark.triangle` | `WarningAmber` | `code.find.error`, `code.search.error` |
| Include and exclude glob fields | n/a | n/a | `code.search.include`, `code.search.exclude` |
| No results | n/a | n/a | `code.search.empty` |
| Preview replace (search pane footer) | `arrow.2.squarepath` | `FindReplace` | `code.search.previewReplace` |
| Replace preview summary | n/a | n/a | `code.replace.summary` |
| Replace report (replaced; skipped, one line per reason: changed, read-only, gone, failed) | `checkmark`, `exclamationmark.triangle` | `Check`, `WarningAmber` | `code.replace.report`, `code.replace.skipped.changed`, `.readOnly`, `.gone`, `.failed` |

## Phase 2 empty tabs

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Senko empty state | Senko mark | `R.drawable.senko_mark` | `code.senko.empty` |
| Senko › Browse files | `folder` | `Folder` | `code.senko.browseFiles` |
| Git empty state | `arrow.triangle.branch` | custom `ic_code_branch` | `code.git.empty` |
| Git current branch (from `.git/HEAD`) | `arrow.triangle.branch` | custom `ic_code_branch` | `code.git.branch` |
| Run empty state | `play` | `PlayArrow` | `code.run.empty` |
| Run › Open Terminal | `terminal` | `Terminal` | `code.run.openTerminal` |

## Added since Task 9 (Task 12 audit)

Controls Tasks 9 to 11 added that the tables above didn't list.

| Control | SF Symbol | Android | Test id |
|---|---|---|---|
| Project menu (iOS), ⋯ menu (Android) › Command palette | `command` | `KeyboardCommandKey` | `code.workspace.more.palette` |
| ⋯ menu › Search in project (Android) | | `Search` | `code.workspace.more.search` |
| ⋯ menu › Open Terminal (Android) | | `Terminal` | `code.workspace.more.terminal` |
| Command palette field / rows / a row / no match | `magnifyingglass` | `Search` | `code.palette.field`, `code.palette.rows`, `code.palette.row.<id>`, `code.palette.empty` |
| Palette row icons | Go to file `doc.text.magnifyingglass`, Command palette `command`, Search in project `magnifyingglass`, Find `text.magnifyingglass`, Replace `arrow.2.squarepath`, Toggle comment `text.quote`, Move line up / down `arrow.up.square` / `arrow.down.square`, Duplicate line `plus.square.on.square`, Select next match `text.cursor`, Indent / Outdent `increase.indent` / `decrease.indent`, Save now `square.and.arrow.down`, Close tab `xmark`, Next / Previous tab `arrow.right.square` / `arrow.left.square`, Undo / Redo `arrow.uturn.backward` / `.forward`, Go to definition `arrow.turn.down.right`, Code actions `lightbulb`, Ask Senko: Senko mark | `FindInPage`, `Keyboard`, `Search`, `Search`, `FindReplace`, `FormatQuote`, `KeyboardDoubleArrowUp` / `Down`, `ContentCopy`, `SelectAll`, `AutoMirrored.Outlined.FormatIndentIncrease` / `Decrease`, `Save`, `Close`, `AutoMirrored.Outlined.NavigateNext` / `NavigateBefore`, `AutoMirrored.Outlined.Undo` / `Redo`, `SubdirectoryArrowRight`, `Lightbulb`, `R.drawable.senko_mark` | (part of the row) |
| Deleted on disk (`EditorBanner`) › Save again | `trash` › `square.and.arrow.down` | `Delete` › `Save` | `code.editor.deletedOnDisk`, `code.editor.saveAgain` |
| Unsaved changes on close › Save my version / Discard / Cancel | `checkmark` / `trash` / `xmark` | `Check` / `Delete` / `Close` | `code.editor.unsaved.save`, `.discard`, `.cancel` |
| Restore notice (tabs that couldn't be opened again) › Dismiss | `exclamationmark.triangle` › `xmark` | `WarningAmber` › `Close` | `code.workspace.restoreNotice`, `code.workspace.restoreNotice.dismiss` |
| Row menu › New file / New folder | `doc.badge.plus` / `folder.badge.plus` | `AutoMirrored.Outlined.NoteAdd` / `CreateNewFolder` | `code.files.menu.newFile`, `code.files.menu.newFolder` |
| Row swipe › Rename / Move / Delete (toward the start; closed, out of the accessibility tree) | `pencil` / `arrow.forward.folder` / `trash` | `Edit` / `AutoMirrored.Outlined.DriveFileMove` / `Delete` | `code.files.swipe.rename`, `.move`, `.delete` |
| Name sheet: field, Create / Rename, Cancel | `doc.badge.plus`, `folder.badge.plus` or `pencil`; `xmark` | `Check`; `Close` | `code.files.name`, `code.files.name.confirm`, `code.files.name.cancel` |
| Delete (asks) › Delete / Cancel | `trash` / `xmark` | `Delete` / `Close` | `code.files.delete.confirm`, `code.files.delete.cancel` |
| Move sheet: Up one folder, a folder, Move here | `chevron.left`, `folder`, `arrow.forward.folder` | `AutoMirrored.Outlined.ArrowBack`, `Folder`, `AutoMirrored.Outlined.DriveFileMove` | `code.move.up`, `code.move.folder.<path>`, `code.move.here` |
| Files empty state | `folder` | `Folder` | `code.files.empty` |
| Editor empty / loading | `doc.text` | n/a | `code.editor.empty`, `code.editor.loading` |
| Replace preview truncated notice | `exclamationmark.triangle` | `WarningAmber` | `code.replace.truncated` |
