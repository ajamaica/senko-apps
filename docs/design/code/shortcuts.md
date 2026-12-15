# Senko Code shortcuts, keyboard bar and command palette

Phase 2 Task 9. The sources of truth are two shared files, bundled by both apps (never copied per platform):

- `src/shared/code/shortcuts/cases.json`: the hardware-keyboard shortcuts (`shortcuts`) and the palette filter's cases
  (`palette`). iOS bundles the folder as `shortcuts/cases.json`; Android copies it to the assets as
  `code/shortcuts/cases.json`.
- `src/shared/code/ui/keyboard-bar.json`: the keyboard bar's keys, in order. Bundled as `keyboard-bar.json` (iOS) and
  `code/keyboard-bar.json` (Android).

Every shortcut, bar key and palette row runs one `CodeCommandID` through `CodeCommands` (iOS
`src/ios/Code/UI/CodeCommands.swift`, Android `code/ui/CodeCommands.kt`), which calls what the workspace already has.
Which commands run now is decided in one place per platform: `CodeShortcuts.unavailable` (iOS) and
`CodeShortcuts.UNAVAILABLE` (Android): Ask Senko (Phase 3), go to definition and code actions (Phase 5).

## Shortcuts

`Primary` is ⌘ on iPad and Ctrl on Android. Later phases stay listed, disabled (greyed in the iPad's ⌘-hold overlay,
left out of Android's Meta+/ helper, which can't show a disabled row).

| Shortcut (iPad / Android) | Command | Runs through | Now |
|---|---|---|---|
| ⌘P / Ctrl+P | Go to file (`quickOpen`) | the Go to file sheet | yes |
| ⇧⌘P / Ctrl+Shift+P | Command palette (`commandPalette`) | the palette sheet | yes |
| ⇧⌘F / Ctrl+Shift+F | Search in project (`projectSearch`) | `CodeSearchModel`, the Search screen | yes |
| ⌘F / Ctrl+F | Find (`find`) | `CodeFindModel`, the find bar (SE_FIND) | yes |
| ⌥⌘F / Ctrl+Alt+F | Replace (`replace`) | the find bar with its replace row | yes |
| ⌘/ / Ctrl+/ | Toggle comment | SE_COMMAND `toggleLineComment` | yes |
| ⌥↑ / Alt+↑ | Move line up | SE_COMMAND `moveLineUp` | yes |
| ⌥↓ / Alt+↓ | Move line down | SE_COMMAND `moveLineDown` | yes |
| ⌥⇧↓ / Alt+Shift+↓ | Duplicate line | SE_COMMAND `duplicateLine` | yes |
| ⌘D / Ctrl+D | Select next match | SE_COMMAND `selectNextMatch` | yes |
| ⌘] / Ctrl+] | Indent | SE_COMMAND `indent` | yes |
| ⌘[ / Ctrl+[ | Outdent | SE_COMMAND `outdent` | yes |
| ⌘S / Ctrl+S | Save now | the autosave flush | yes (with unsaved edits) |
| ⌘W / Ctrl+W | Close tab | the tab close (asks when unsaved) | yes |
| ⇧⌘] / Ctrl+Shift+] | Next tab | tab order, wrapping | yes |
| ⇧⌘[ / Ctrl+Shift+[ | Previous tab | tab order, wrapping | yes |
| ⌘Z / Ctrl+Z | Undo | iPad: UIKit → `EngineUndoManager`; Android: the model's undo (SE_UNDO) | yes |
| ⇧⌘Z / Ctrl+Shift+Z | Redo | as Undo (SE_REDO) | yes |
| F12 | Go to definition | Phase 5 | disabled |
| ⌘. / Ctrl+. | Code actions | Phase 5 | disabled |
| ⌘K / Ctrl+K | Ask Senko (ember Senko mark) | Phase 3 | disabled |

Notes:

- iPad also takes ⇧⌘} and ⇧⌘{ as hidden alternates of next and previous tab, in case UIKit reports the shifted
  character for ⇧⌘] and ⇧⌘[.
- ⌘Z and ⇧⌘Z get no Code key command on iPad: UIKit's own undo keys reach the text view's `EngineUndoManager`.
- A held key repeats only for commands that repeat (`CodeShortcuts.repeats`): opening a sheet, saving, closing a tab and
  toggling a comment run once per press. Android reads the key's repeat count. iPad treats a delivery as a repeat only
  while the key is still down (`CodeKeyPresses`: a key-up, from `pressesEnded`, ends the press, so two quick presses
  both run); if a key-up never arrives, a delivery more than 0.8 s after the last one counts as a new press.
- Edits need a text tab shown in the editor: on a read-only or binary tab, with no tab, or while the phone's Files tab
  is up, they are disabled; caret moves need a shown editor. Nothing runs while the unsaved-changes question is up.
- Android: plain arrows move the editor's caret while it has focus; Meta chords are the system's.
- The workspace shortcuts work everywhere in the workspace, editor or not: on iPad the text view lists the key commands
  while it has the keyboard and `CodeKeyHostView` (an empty responder behind the workspace) takes first responder
  whenever nothing else has it (a fresh workspace, the Files tab, no tab, a binary tab, after Hide keyboard or a sheet);
  on Android the workspace root is a key focus target (`focusTarget`, no accessibility semantics) that takes focus when
  nothing holds it (after the project loads, when the editor leaves the screen, after Hide keyboard), never from a
  field that has it, and its key handler sees every key. On iPad the check looks only at the workspace's own window. A sheet or dialog in front (Go to file, the palette, a question) has the keys.
- The find and search fields keep the keys while typing (neither the key host nor the workspace root takes them back).
  From them, Return / Enter steps to the next match, Shift+Return the previous, Escape closes find (or Search), and the
  workspace shortcuts still run (⌘F again refocuses the field; the iPad field leaves out the arrow chords, which move
  in the field). Only committed text reaches the query or the replacement: a composition stays in the field. Escape in
  the editor closes find too. On Android an IME whose keyboard is up may take the first Escape (it hides the keyboard).
- AltGr on Android: Ctrl+Alt+F is Replace, but a key that Alt turns into a character on the active layout (AltGr
  layouts) types that character and is never taken as a shortcut (`CodeKeys.altGrTypes`).

## Keyboard bar

Above the software keyboard (iOS `inputAccessoryView`, Android the workspace's last row over `imePadding`); hidden while
a hardware keyboard is attached (`OfficeHardwareKeyboard`, `rememberHardwareKeyboard`). Keys scroll sideways; Hide
keyboard stays pinned at the trailing end. Icons and ids are in `icons.md` (Keyboard bar); every key is icon-only with an
accessibility label, 44 pt / 48 dp.

- `{`, `(`, `[` and `"` always put in the pair through SE_COMMAND `insertPair` (the row's `insert` and `close`), in
  every context (before an identifier too), as one undo step: at a caret the caret lands between them; a selection is
  wrapped and stays selected inside. `}`, `)`, `]` and `;` are one character through `insert` (a closer typed before the
  same closer steps over it).
- Tab runs SE_COMMAND `insertTab`: with only carets, the file's indent unit at each caret (a tab, or spaces to the next
  stop); with a selection, Indent.
- The bar keeps its left-to-right order in right-to-left layouts.
- Arrows move the caret through the editor's own selection path (physical directions; the glyphs never mirror).
- Undo and Redo are the engine's SE_UNDO / SE_REDO through the workspace's undo path.
- Find opens the find bar. Go to definition (`phase: 5`) is hidden until Phase 5.
- During a composition both apps drop the composing text first (iOS's marked text, Android's composing span; the IME
  starts over), so no half-converted text reaches the engine.

## Command palette

⇧⌘P / Ctrl+Shift+P, or the palette's own entry in a later task. Lists every `CodeCommandID` with its icon, title and
listed shortcut; disabled commands are shown disabled. The field filters with `CodePaletteFilter`, a native twin of the
engine's quick-open scorer (16 per matched character, 24 more for a consecutive match, 16 more at a word start, 64 minus
the title's length), because the bridge only scores project paths. Its cases are `cases.json`'s `palette`, run by both
apps' tests. Choosing a row closes the palette and runs the command.

Test ids: `code.palette.field`, `code.palette.rows`, `code.palette.row.<id>`, `code.palette.empty`, `code.palette.close`.
