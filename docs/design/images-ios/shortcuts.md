# Photos (Images) keyboard shortcuts

Source of truth: `src/shared/images/shortcuts/cases.json` (iOS `ImagesKeyCommands.swift` and the Android twin read
or mirror it; `ImagesKeyCommandsTests` keeps the Swift table, and this page's ids, equal to it). ⌘ is Ctrl on Android.
Every shortcut is scoped to the canvas.

| Id | Keys | Does |
|---|---|---|
| `tool.move` | V | Move |
| `tool.selection` | M | Select |
| `tool.crop` | C | Crop |
| `tool.paint` | B | Brush (painting, not erasing) |
| `tool.erase` | E | Wide: the Erase tool. Compact and tabletop: Brush erasing; toggles Paint/Erase while Brush is open |
| `tool.text` | T | Text |
| `tool.paths` | P | Paths |
| `colors.swap` | X | Swap the foreground and background colours |
| `edit.undo` | ⌘Z | Undo (as the header's Undo) |
| `edit.redo` | ⇧⌘Z | Redo |
| `zoom.fit` | ⌘0 | Fit to screen (zoom 1, pan reset) |
| `zoom.actual` | ⌘1 | Actual size, 100% (zoom = 1 / fitScale) |
| `zoom.in` | ⌘= (also ⇧⌘=, i.e. ⌘+, `zoom.in.plus`) | Zoom in ×1.5, up to 16× fit |
| `zoom.out` | ⌘− | Zoom out ÷1.5, down to 0.25× fit |
| `layer.delete` | ⌫ (also ⌦, `layer.delete.forward`) | With a selection: clear its pixels (`edit.clear`, when the engine registry offers it). Without one, in Move or the Layers panel: delete the active layer (never the last) |
| `layer.duplicate` | ⌘J | Duplicate the active layer |
| `select.deselect` | ⌘D | Deselect (with nothing selected the key does nothing; the iPad menu's Edit › Duplicate duplicates the layer) |
| `select.all` | ⌘A | Select all |

Return and Esc keep their P2 behaviour and are not bound by the shortcut host: Return applies Move's transform or
Crop's frame, Esc cancels it (or the armed eyedropper).

Rules (both platforms):

- While a text field has the keys (a layer's inline rename, the Text tool's field, a command form's field) no shortcut
  fires: letters type and ⌘Z undoes the text.
- While the editor is busy (an engine call in flight) the editing keys (`editing` in the JSON: undo, redo, delete,
  duplicate, deselect, select all) are swallowed; tool, zoom and colour keys still work.
- Undo and Redo run exactly when the header's buttons are enabled; Duplicate when the canvas menu's Duplicate is; Select
  All and Deselect when the engine registry enables them, so a no-op never raises an error.
- A held key repeats only for Undo, Redo, Zoom in and Zoom out; every other key runs once per press.
- A tool key for the tool already open leaves it open (a strip tap would close it).
- ⌫ without a selection deletes the layer only in Move or the phone's Layers panel, so ⌫ in Brush or Text never removes
  a layer. On wide the Layers section is always open, but the rule still reads the selected tool.
- Zoom keys are not animated (the toolbar's buttons are).
- Titles are localized: the iPad's ⌘-hold overlay and Android's Meta+/ helper show the JSON's `title` in the person's
  language (iOS catalog keys; Android string resources).

iOS (P3 Task 10, `Images/UI/ImagesKeyCommands.swift`, kept equal to the JSON by `ImagesKeyCommandsTests`):

- An invisible first-responder host (`ImagesKeyCommandHost`, modelled on Slides') sits behind every layout (compact,
  wide, tabletop), so a fold or rotation keeps it. It reclaims the keys when a sheet, alert or picker opens or closes,
  when a field stops editing or the soft keyboard hides, when the tool changes, when the scene becomes active and on a
  canvas touch. It never takes them from a text input on screen.
- The host has its own undo manager (`EngineUndoManager`, shared with Slides): the system Undo and Redo menu items
  undo engine steps, never a stale window undo stack.
- Standard actions are answered too: `undo:`, `redo:`, `selectAll:`, `delete:`, and `duplicate:` (Edit › Duplicate in
  the iPadOS menu bar), which duplicates the layer. A press that arrives both as a key command and as a standard action
  within 0.25 s runs once.
- ⌘D is Deselect. With nothing selected it is taken and does nothing, so the menu bar's Edit › Duplicate (also ⌘D)
  never duplicates the layer behind the person's back; choose Edit › Duplicate with the pointer, or press ⌘J.
- While a command's settings are open the editing keys are swallowed, except Undo and Redo: they would change the image
  under the settings. Once the settings hold a changed value, Undo, Redo and the tool keys do nothing either.
- ⌦ and ⌘ chords no key command claims arrive through `pressesBegan`; a "+" key is read as ⇧⌘=.

Android (P3 Task 11, `images/ui/ImagesKeys.kt`, kept equal to the JSON by `ImagesKeysTest.keysMatchSharedCases`):

- Primary is Ctrl; Ctrl and a + key (a keypad's, or a layout's own) is read as Ctrl+Shift+=. Meta chords stay the system's.
- The keys reach the editor through a focus target at its root (`images.editor.keys`, Slides' rule). It takes the focus
  when the editor opens, when a layer rename, dialog, sheet or command form closes, when the tool changes and on a canvas
  touch (a touch leaves a focused field alone). While Move's transform, Crop's frame or the eyedropper is open the canvas
  keeps the focus for Return and Esc, and the table's keys still reach the root.
- A tool change takes the keys back even from a focused field in a panel that stays on screen (wide); iOS leaves them
  with the field. Esc does not leave a panel field.
- Only key-down events run; a held key's repeats are swallowed except for the repeating actions above.
- Ctrl+D with nothing to deselect is taken and does nothing, as on iOS. Android has no menu Duplicate on Ctrl+D; the
  shared rule is kept so the table's wording holds on both platforms.
- The Meta+/ helper lists the table in three groups (Tools, Edit, Zoom) from `ImagesActivity`. The Delete layer,
  Duplicate layer and Select All titles reuse the History labels' strings (`images_history_*`): they are already
  imperative in every language, so the same words serve both. Inside Production › Images (a Compose `Dialog` window)
  the keys work, but the helper does not list them: the dialog's window callback is Compose's own and cannot provide
  shortcut groups.
