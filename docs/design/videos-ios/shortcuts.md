# Videos keyboard shortcuts

Source of truth: `src/shared/videos/ui/shortcuts.json` (iOS `VideoKeyCommands.swift` mirrors it and the Android twin
reads it; `VideoKeyCommandsTests.testShortcutTableMatchesSharedJSON` and `VideoKeysTest.shortcutTableMatchesSharedJSON`
keep the Swift and Kotlin tables, and this page's ids, equal to it). ⌘ is Ctrl on Android (Meta chords are the system's), ⌥ is Alt. Every shortcut is scoped to the open editor.

| Id | Keys | Does |
|---|---|---|
| `playPause` | Space | Play from the playhead, or pause (the transport's Play / Pause) |
| `pause` | K | Pause; nothing when paused |
| `play` | L | Play when paused. Forward at 1× only (the player has no other speed); nothing while playing |
| `stepBackJ` | J | Pause, then one frame back (there is no reverse playback); repeats |
| `frameBack` / `frameForward` | ← / → | One frame back / forward (the transport's frame buttons); repeats |
| `secondBack` / `secondForward` | ⇧← / ⇧→ | One second back / forward: the sequence's frame rate, rounded, in frames (25 at 25 fps); repeats |
| `split` | S, ⌘B | The tool strip's Split: `sequence.addEdit` on the selected clip at the playhead; nothing with no clip selected |
| `markIn` / `markOut` | I / O | `markers.markIn` / `markers.markOut {time: playhead (ticks), target: "program"}` |
| `clearInOut` | ⌥X | `markers.clearInOut {target: "program"}`; nothing when neither point is set |
| `undo` / `redo` | ⌘Z / ⇧⌘Z | The header's Undo / Redo; repeats |
| `delete` | ⌫ (also ⌦) | `edit.clear` on the selected clip |
| `zoomIn` / `zoomOut` | ⌘= / ⌘− | Timeline zoom ×2 / ×0.5 (0.25…16), keeping the playhead's distance from the leading edge; repeats |
| `zoomFit` | ⌘0 | Timeline zoom 1: the whole sequence fits the width |

Rules (both platforms), `VideoShortcuts.outcome`:

- While a text field has the keys (the inline title on the preview, the Title panel's Text, a form's number or text
  field, the rename sheet) every key passes to it: Space types a space, S types "s", the arrows move the caret and ⌘Z
  undoes the text. Nothing reaches the timeline.
- The editing keys (`editing` in the JSON: split, markIn, markOut, clearInOut, delete) are swallowed while editing is
  blocked: work running (`busy`), a voice-over recording, a clip action's commands on their way, or a form open (a
  command form, the Title or Transition panel, Editing tools; `VideosModel.formOpen`). Playback, step and zoom keys still
  run.
- Undo and Redo run exactly when the header's buttons are enabled (not busy, not recording, something to undo or redo);
  otherwise they are swallowed.
- Delete with no clip selected passes (the key goes on to the system).
- Split with no clip selected and ⌥X with nothing marked report run (the key is taken, never passed on) and send
  nothing, so a no-op never raises an engine error.
- A held key repeats only for J, the arrows (with or without ⇧), Undo, Redo, Zoom in and Zoom out; every other key runs
  once per press.
- Each key runs one command through the same path as its control: a title being typed is written first (one step of its
  own), then the command (`afterSettlingTitle`, inside `togglePlay`, `stepFrame`, `runEdit`, `undo` and `redo`). A step
  while playing stops playback and lands on the frame playback reached.
- Titles are localized: the iPad's ⌘-hold overlay and Android's Meta+/ helper show the JSON's `title` in the person's
  language (iOS catalog keys; Android string resources), in all 17 languages since V4 Task 14. `office_strings.py check`
  covers them (`videos_shortcut_keys`). Mark in, Mark out and Clear in and out share one string with their History rows,
  worded as actions that read as both a helper title and a History step.

## In and out points on the ruler

I and O set the program's in and out points (the snapshot's `inPoint` / `outPoint`, ticks). The ruler shows a 2-point
ember flag at each (`videos.timeline.in`, `videos.timeline.out`; VoiceOver reads "In point" / "Out point" with the
timecode), and a 12 % ember band between them when both are set and out is after in. The marks never take touches: the
ruler still scrubs under them. ⌥X removes both.

Each of I, O and ⌥X is one FilmCraft command, so each is one undo step and one History row ("Mark in", "Mark out",
"Clear in and out"), as in FilmCraft. Undo takes a mark back like any other edit.

## iOS (V4 Task 11, `Videos/UI/VideoKeyCommands.swift`)

- An invisible first-responder host (`VideoKeyCommandHost`, Photos' `ImagesKeyCommandHost` with Slides' reclaim rule)
  sits behind the editor's GeometryReader, outside the arrangement, so every layout (compact, landscape, wide, tabletop,
  the large-text column) has it and a fold, rotation or the debug layout and resize toggles keep it.
- It reclaims the keys when a form, sheet (History, Media or Clip panel, rename, Share) or alert closes, when typing on a
  title ends, when the layout mode changes, when the scene becomes active, when a field's on-screen keyboard hides and
  shortly after any responder takes the keys from it. It never takes them from a text input on screen, and offers no key
  commands while one has them. While a sheet is presented over the editor it waits. While a title is being typed
  (inline or in the Title panel) it does not reclaim at all; the session's end does.
- The host has its own undo manager (`EngineUndoManager`, shared with Slides and Photos): the system Undo and Redo menu
  items undo engine steps, never a stale window undo stack. Standard actions `undo:`, `redo:` and `delete:` are answered
  too; a press that arrives both as a key command and as a standard action within 0.25 s runs once.
- Space is the key command input `" "` (Photos' rule). ⌦ and ⌘ chords no key command claims arrive through
  `pressesBegan`; a "+" key is read as ⌘=.
- The ⌘-hold overlay lists each action's first key and every ⌘ chord (so both S and ⌘B for Split); ⌦ is not listed.
- The zoom keys change the model's zoom and leading frame (`setTimelineZoom`) and bump `timelineScrollRequest`; the
  timeline scrolls to the new leading frame.

## Android (V4 Task 12, `videos/VideoKeys.kt`)

- `VideoKeys.ALL` mirrors the JSON (the JVM test also checks each title's string resource reads the JSON's English).
  Primary is Ctrl only: every chord with Meta held passes to the system (Meta+/, Meta+Z), as `ImagesKeys` does. Fn
  chords pass.
- The keys reach the editor through one focus target around the whole editor (`VideoEditorKeys`, test tag
  `videos.editor.keys`, Photos' `images.editor.keys` rule). It sits above every arrangement, so compact, landscape, wide
  and tabletop all have it, and a fold, rotation or mode change keeps it. A key goes first to whatever has the focus: a
  focused text field types it, and what the field leaves (Ctrl+B, Alt+X) reaches the target with `typing` set and passes.
  A title being typed (inline or in the Title panel) counts as typing even when its field is not the focused one.
- The target takes the focus when the editor opens and when the layout mode, the open form or Editing tools, the
  History, Media or Clip sheet, the rename or delete dialog, the error alert or Share change, and when a title's typing
  ends. It also takes it 0.3 s after the focus leaves the editor altogether (a field's keyboard Done clears the focus).
  It never takes the focus from a field or control in the editor that has it (a form field keeps typing across a layout
  move, `VideoFieldFocus`), and never while a title is being typed: taking it would blur the inline field and end the
  session (the iOS fix round 1 rule). Sheets and dialogs are their own windows, so keys there never reach the editor: the keys pause while one is open,
  the compact Editing tools sheet included (in wide and landscape the tools sit inline and keep them).
- The model's side is `VideoKeysHost` (`VideosModel.videoKeysHost()`): `togglePlay`, `titles.afterSettling { pausePlayback }`,
  `stepFrame`, `runEdit`, the header's `undo` (the Senko notice dismissed first) and `redo`, so a title change still
  waiting is written first and each key sends one command. `VideoKeys.dispatch` is the key handler the JVM test drives
  for every key of the table (`everyShortcutDispatches`).
- `+` with Ctrl (a keypad's, or a layout's own), and Ctrl+Shift+= ("Ctrl +" on a US layout), zoom in as Ctrl+= does.
  The zoom keys call `VideoEditorViewState.zoomTimelineFromKeys` (the model-owned zoom, keeping the playhead), whose
  `timelineScrollRequest` makes the timeline scroll to the new leading frame.
- A held key repeats only for the repeating actions; another key's repeat is taken and does nothing.
- The Meta+/ helper (`VideosActivity.onProvideKeyboardShortcuts`, one group titled Videos) lists each action's first
  key and every Ctrl chord (S and Ctrl+B for Split); ⌦ is not listed. The Production tab's editor is a Compose `Dialog`
  (`ProductionScreen`): its window has no helper, so the keys work there but Meta+/ does not list them (as Photos).
- The ruler marks (`VideoInOutMarks` in `VideoTimeline.kt`) are 2 dp ember flags with TalkBack's "In point" / "Out point"
  (the translated `videos_choice_in_point` / `videos_choice_out_point`) and the timecode as state, and the 12 % band
  `videos.timeline.inOut`.
- Helper titles reuse translated Videos strings where one says the same English (Previous frame, Next frame, Undo,
  Redo, Split at playhead, Delete clip, Zoom in, Zoom out, Fit timeline) and the History labels (Mark in, Mark out,
  Clear in and out). The rest (Play or pause, Pause, Play, Step back, Back one second, Forward one second) are
  translated in `strings_videos.xml` (V4 Task 14 folded the old `strings_videos_shortcuts.xml` into it).

## Testing

- The tables: `VideoKeyCommandsTests` (iOS) and `VideoKeysTest` (Android JVM) check every id, key and title against the
  JSON, and dispatch every key of the table through the host (Android `everyShortcutDispatches`, iOS
  `testEveryKeyCommandDispatches`).
- Android device tests deliver real key events to `videos.editor.keys`.
- iOS: `typeKey` reaches no responder on the iOS 27.1 iPhone Duo simulator (27.1 has no iPad device type). The key UI
  tests (`testSpacePlaysAndPauses`, `testSSplitsAtPlayhead`, `testIAndOMarkRange`, `testArrowsStepFrames`,
  `testKeysGoToInlineTitle`) first type a key into the rename field (`requireHardwareKeys`) and skip when it does not
  land. Hardware-key delivery on iOS (Space and arrow priority, ⌦ and ⌘ chords through `pressesBegan`, the ⌘-hold
  overlay) therefore still needs a check on a device with a keyboard.
