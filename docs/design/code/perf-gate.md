# Senko Code performance gate

Spec §5 asks for these numbers before UI work. They are simulator and emulator numbers on a Mac,
not device figures. Both targets run on an Apple M4 Pro (24 GB); the simulator runs the code
natively on the Mac, and the arm64 emulator runs it in a hardware-accelerated VM. Phones will be
slower. Measure again on a real iPhone, iPad or Duo and an Android phone before launch.

## Setup

- Engine: `senko-code-engine` at `c72d75f99`, example `perf_gate`
  (`src/shared/core/code/engine/examples/perf_gate.rs`), fast profile.
- Project: a plain copy of the Senko repository at `c72d75f99` (10,784 files, 1.3 GB).
- iOS: simulator `Senko Code Tests`, iPhone Duo, iOS 27.1, run with `xcrun simctl spawn`. The
  project is in the simulator's data folder.
- Android: AVD `Senko_Code_Tests`, `android-34` Google APIs arm64-v8a (Pixel 7 profile, 10 GB data partition), on
  `emulator-5614`, run with `adb shell`. The project is in `/data/local/tmp`.
- Runner: `sh scripts/probes/code/run_perf_gate.sh` (see `scripts/probes/code/README.md`).

Scenarios (5 runs each unless noted; times in ms):

- `open_tree`: open the workspace and list the root and every folder 3 levels below it (211
  folders, 2,718 entries).
- `first_search_result`: project search for `ChatStore` (618 matches in 151 files). The engine
  returns all matches at once, so this is the time to the complete result. "First" is the first
  search after the project is copied in, with a cold file cache.
- `type_5000`: 200 single-character user edits in the middle of a 5,000-line Rust file, each
  followed by highlighting the 60 visible lines.
- `highlight_20000`: open a 20,000-line Rust file and highlight its last screen (the first, full
  parse), then 50 keystrokes there. Engine calls run one at a time on one worker, so an edit can
  wait as long as the longest call.

The 5,000- and 20,000-line files repeat `src/shared/core/runtime/src/linux.rs` (the repository has
no file that long).

## Results

| Scenario | iOS simulator | Android emulator |
|---|---|---|
| `open_tree` median / p95 | 1,386 / 1,994 | 158 / 166 |
| `first_search_result` first (cold) | 6,594 | 1,993 |
| `first_search_result` median of 5 | 653 | 96 |
| `type_5000` keystroke median / p95 / max | 0.30 / 0.58 / 0.70 | 0.30 / 0.56 / 0.96 |
| `highlight_20000` open median | 1.5 | 1.6 |
| `highlight_20000` first highlight median / max | 81 / 87 | 92 / 97 |
| `highlight_20000` keystroke after parse p95 / max | 0.77 / 0.84 | 0.89 / 1.14 |

An earlier iOS run on the same build (kept with the raw results) had the same shape: tree median
1,228, cold search 5,127 then a median of 1,384, first 20,000-line highlight median 197 and max
1,164, and one keystroke after the parse at 34 ms.

## Verdict against spec §5

| Threshold | iOS simulator | Android emulator |
|---|---|---|
| Tree shown in under 2 s | Met, narrowly (p95 1.99 s) | Met |
| First search results in under 1 s | Not met on the first search (6.6 s); met once warm (0.65 s) | Not met on the first search (2.0 s); met once warm |
| Typing in a 5,000-line file under one frame (p95 < 16 ms) | Met | Met |
| Highlighting a 20,000-line file never blocks an edit for more than 16 ms | Not met: the first parse holds the worker 81 to 97 ms | Not met: 92 to 97 ms |

What the misses mean for Phase 2:

- Search sends nothing until it finishes. Streaming matches as files are read, and starting the
  walk when the project opens, would put the first result on screen sooner.
- The first full parse of a large file runs on the same worker as edits. Parsing on a separate
  thread, or in slices, keeps typing at frame rate. Keystrokes after the parse are well under a
  frame.
- The simulator's file system is much slower than the emulator's for a walk of 10,000 files.
  Device numbers decide whether tree opening needs work.

Raw JSON lines: `deps/.cache/code-gates/perf/ios-sim.jsonl` and `android-emu.jsonl` in the main
checkout (not committed), earlier attempts in `perf/attempts/`.

## In the app (Phase 2 exit gate)

The same four scenarios, run again inside the app on 2026-11-27 through the workspace's own model and text input,
not the engine example. **Simulator and emulator numbers from debug builds** (Rust fast profile, Swift and Kotlin
debug), on the same Apple M4 Pro, which was shared with another session's simulator and tests the whole time (load
average 8 to 51, memory nearly full). Debug builds are slower than store builds, Compose most of all. They are not
device figures.

### Setup

- Build: branch `feat/code-p2-mockups` at `cd0300303` plus the debug-only fixture added for this gate.
- Fixture: a debug build launched with `-codeGateFixture senko` (iOS, with `-codeTestFolder <uuid>`) or
  `am start -n com.usesenko.app/.MainActivity -e codeGateFixture senko` (Android). It clones nothing. The test store's
  library must already hold `senko`, put there from the Mac: `git archive cd0300303` of the main checkout's repository,
  tracked files only, `deps/` left out (10,645 files, 1.38 GB). The fixture opens it through Code's own route (iOS
  `requestCodeProject`, Android `CodeActivity`), writes the 5,000- and 20,000-line files (repeating `linux.rs`, as in
  Phase 1) under the ignored `build/code-gate/`, runs the scenarios and appends one JSON line per launch. iOS:
  `Code/Core/CodeGateFixture.swift`, compiled only in `DEBUG`. Android: `code/ui/CodeGateFixture.kt`, which returns at
  once unless `BuildConfig.DEBUG`.
- iOS: simulator `Senko Code Tests` (iPhone Duo folded, iOS 27.1), 5 launches. Android: `emulator-5614`
  (`Senko_Code_Tests`, Pixel 7 profile, API 34), 5 cold processes.
- Raw JSON lines: `deps/.cache/code-gates/t13/ios-sim-gate.jsonl` and `android-emu-gate.jsonl` in the main checkout
  (not committed).

What each number is (times in ms):

- `tree shown`: from the open request to the root's rows on screen in the Files tab, two frames later. This is what a
  person sees; the root has 23 rows.
- `tree, 3 levels`: every folder down to three levels expanded through the tree's model (205 folders, 2,481 rows),
  then two frames: Phase 1's `open_tree`. Each expand lists its folder on the main thread.
- `first search result`: project search for `ChatStore` through the search model, from Run to the first result shown
  (631 matches in 155 files). The engine still answers all at once, so this is also the time to the whole answer.
  "First of a launch" is the first search after the project opened; then four more in a row.
- `keystroke`: 200 keystrokes in the middle of the 5,000-line file, 30 ms apart. iOS: `insertText` on the text view,
  then its layout and drawing, all on the main thread. Android: `commitText` on the editor's input connection (the
  engine call and the model); the frame that draws it is counted separately from FrameMetrics (the UI thread's input,
  animation and composition, layout and draw).
- `typing during the 20,000-line highlight`: the file opens at its last screen (the first full parse) while another
  thread posts a keystroke to the main thread every 8 ms for 600 ms; each keystroke is timed from when it was posted
  to when it ran. Then 50 keystrokes there, as above.

### Results

Medians of the 5 runs (range in brackets).

| Scenario | iOS simulator | Android emulator |
|---|---|---|
| Tree shown (root) | 327 [316 to 631] | 3,582 [3,288 to 5,685] |
| Tree, 3 levels (Phase 1 `open_tree`) | 1,300 [1,282 to 1,333]; the main thread is held 745 | 6,887 [4,670 to 36,394]; held as long |
| First search result, first of a launch | 1,650 [1,637 to 1,898] | 2,010 [1,700 to 12,513; 12,513 is the first launch after the copy] |
| First search result, later searches (20) | median 550, max 649 | median 1,009, max 38,181 (one search during the heaviest host load) |
| Keystroke p95 (median of runs) | 5.3 [5.1 to 5.5]; max 14.2 | input connection 50 [39 to 80]; its frame's UI work p95 152 [118 to 431], median 72 |
| 20,000 lines: open at the last screen | 95 [89 to 107] | 2,471 [966 to 7,070] |
| 20,000 lines: longest a keystroke waited during the open | 102 [100 to 121] | 1,835 [887 to 6,359] |
| 20,000 lines: keystroke p95 after the parse | 5.2 [5.1 to 6.0]; max 11.1 | 56 [44 to 189]; frame UI p95 137 |

### Verdict against spec §5, in the app

| Threshold | iOS simulator | Android emulator |
|---|---|---|
| Tree shown in under 2 s | Met for what is shown (0.33 s); the Phase 1 three-level tree is 1.3 s, also under | Not met: 3.6 s for the root; 6.9 s for three levels |
| First search results in under 1 s | Not met for the first search of a launch (1.65 s); met afterwards (0.55 s) | Not met: 2.0 s first, about 1.0 s afterwards |
| Typing in a 5,000-line file under one frame (p95 < 16 ms) | Met: 5.3 ms, drawing included | Not met: 50 ms in the input connection alone, and the frame after it takes another 72 ms (median) |
| Typing during a 20,000-line highlight never blocked over 16 ms | Not met: a keystroke waits up to 102 ms (median run) for the first parse | Not met: up to 1.8 s |

Every miss is recorded as measured; no threshold was changed.

What the misses point at (not changed in this gate):

- The first full parse of a big file still runs on the main thread, inside the first `SE_LINES` of the open. Phase 1's
  proposal stands: parse on another thread or in slices, and draw plain text until the tree is ready.
- Search still answers once, at the end. The first search of a launch is about 1.1 s slower than the rest on iOS (not
  traced further). Streaming matches as files are read would put the first one on screen sooner.
- Expanding folders lists each one synchronously on the main thread and rebuilds every row each time.
- Android is far slower in every scenario, on a host that was heavily shared, in a debug build. Device numbers from a
  store-config build decide how much of that is real before any Android tuning.

### Android: the 5 MiB minified file (`CodeEditorTest.readOnlyAndBinaryNotices`)

The test's 5 s check from the engine open to the first frame fails at 7.3 to 7.9 s on the emulator (4 runs). Timed
with temporary logs (removed afterwards) on the open and drawing path, run 2 of 4 (the others had the same shape):

| Step | ms |
|---|---|
| Engine open (`SE_OPEN_FILE`) | 66 |
| `SE_LINES` for the one line, in the engine (highlight and JSON of a 5.7-million-character line) | 1,051 |
| UTF-8 bytes to a Kotlin string | 45 |
| kotlinx JSON decode of that answer | 1,249 |
| First composition until the editor draws | about 600 |
| `AnnotatedString` for the drawn 10,017 characters with 4,231 colour spans | 176 |
| `TextMeasurer.measure` of that line | 2,785 |
| `drawText` of that layout | 1,190 |

The same 10,017 characters measure in 88 to 110 ms without spans and 3 to 7 ms at 200 characters; without the
whole-line base colour span (4,230 spans left) measuring still took 1,587 ms. So the time goes to moving the whole
line through JSON (2.3 s) and to laying out and drawing thousands of styled runs on one line (about 4 s). It is not a
small defect: the editor already cuts drawing at 10,000 columns, as designed. Proposed fix: `SE_LINES` returns a long
line's text and spans only up to the drawn columns (with the full length), and the editor lays out only the slice of
a cut line that is on screen (by `scrollX`, a screen either side) instead of all 10,000 columns.

## iOS after the fix wave (2026-11-27)

The in-app gate again, iOS only, after the final-review fix wave moved the iOS editor onto the round B engine: sliced
parsing (`SE_LINES` answers plain until styled), open, save, rescan and in-file find off the main thread, and project
search as the streaming job (`SE_SEARCH_START`/`POLL`). Same simulator, fixture and launch arguments as above; a debug
build of branch `feat/code-p2-mockups` at `f8da5a587` (the `perf(code-ios)` commit); the fixture is a `git archive`
of `49eca4e58` (this wave's base) without `deps/` (10,646 files, 1.3 GB). The Mac was shared with other sessions' builds and simulators
(load average 8 to 17; launch 4 ran during a spike). Raw JSON lines: `deps/.cache/code-gates/final/ios/ios-sim-gate-final.jsonl`
in the main checkout (the last 5 lines; not committed).

How the iOS editor reads lines now: a read for typing, scrolling or layout asks for the engine's minimum parse work
(`budgetMs` 0); lines that come back unstyled are drawn plain (or with their earlier spans for the same text) and a
display link asks for the visible lines once a frame with a 6 ms slice until they are styled.

Medians of the 5 launches (range in brackets), with the earlier in-app iOS column for comparison.

| Scenario | iOS before (above) | iOS after the fix wave |
|---|---|---|
| Tree shown (root) | 327 [316 to 631] | 593 [338 to 1,284] |
| Tree, 3 levels | 1,300 [1,282 to 1,333]; main thread held 745 | 1,366 [1,100 to 1,617]; main thread held 875 |
| First search result, first of a launch | 1,650 [1,637 to 1,898] | 229 [203 to 279] |
| First search result, later searches (20) | median 550, max 649 | median 80, max 88 |
| Whole search answer, first of a launch / later | (same as first result) | 1,895 [1,617 to 2,170] / median 623, max 938 |
| Keystroke p95 (median of runs), 5,000 lines | 5.3 [5.1 to 5.5]; max 14.2 | 4.8 [4.5 to 6.0]; max 8.2 [7.0 to 38.4] |
| 20,000 lines: open at the last screen | 95 [89 to 107] | 38 [28 to 615] |
| 20,000 lines: longest a keystroke waited during the open | 102 [100 to 121] | 16.3 [15.1 to 431]; p95 13.1 |
| 20,000 lines: keystroke p95 after the parse | 5.2 [5.1 to 6.0]; max 11.1 | 6.5 [5.4 to 10.8]; max 6.9 |

Verdict against spec §5, iOS simulator, after the fix wave (thresholds unchanged):

| Threshold | Result |
|---|---|
| Tree shown in under 2 s | Met (0.59 s; the three-level tree 1.37 s) |
| First search results in under 1 s | Met: 0.23 s for the first search of a launch, 0.08 s later (the whole answer still takes 1.9 s, then 0.6 s) |
| Typing in a 5,000-line file under one frame (p95 < 16 ms) | Met: 4.8 ms |
| Typing during a 20,000-line highlight never blocked over 16 ms | Not met, narrowly: the median launch's longest wait was 16.3 ms (15.1 and 15.9 in two launches, 58 and 431 in the two launches with host spikes); p95 13.1 ms |

Notes:

- The first two in-app runs of this wave, before the line reads were limited to the minimum parse work, had the
  longest wait during the open at 72 ms and then 27.5 ms (one launch each); limiting it brought it to about 16 ms.
- The tree's root shows later than before (593 vs 327 ms median) with a wide range; the root listing itself is
  unchanged, and the load now waits for the off-main rescan and the restore checks before it reports done. Not traced
  further; still under the threshold.
- Launch 4 ran during a host load spike: its 615 ms open and 431 ms wait are kept in the ranges, not dropped.
- These are debug builds on a shared Mac, not device figures.

## Android after the fix wave (2026-11-27)

The in-app gate again, Android only, after the final-review fix wave moved the Android editor onto the round B and C
engine: sliced parsing (`SE_LINES` with `budgetMs` and `maxCols`, a per-frame style pump until lines are styled), open,
save, recovery copy, rescan and in-file find off the main thread, project search as the streaming job
(`SE_SEARCH_START`/`POLL`), and the review's seven small performance fixes (line identity kept on refresh, no spans on
cut lines, the line count from the open, one IME update per commit, semantics read outside composition, the first frame
reading only the visible lines, a prefetch hysteresis). Same emulator (`emulator-5614`, `Senko_Code_Tests`, API 34),
fixture and launch as above; a debug build of branch `feat/code-p2-mockups` at `4fae6244c` (the last refactor commit of
the Android wave; behaviour as at `ff3e2c4b4`); the fixture is a `git archive` of `0f245b07c` (this wave's base) without
`deps/` (1.38 GB). Six cold processes; the first (cold file cache after the copy) is left out, the last five are below.
The Mac was shared with other sessions (load average 7 to 17). Raw JSON lines:
`deps/.cache/code-gates/final/android/android-emu-gate-final.jsonl` in the main checkout (not committed).

Medians of the 5 runs (range in brackets), with the earlier in-app Android column for comparison.

| Scenario | Android before (above) | Android after the fix wave |
|---|---|---|
| Tree shown (root) | 3,582 [3,288 to 5,685] | 3,151 [2,860 to 3,568] |
| Tree, 3 levels | 6,887 [4,670 to 36,394]; held as long | 6,256 [3,997 to 7,297]; main thread held 6,241 |
| First search result, first of a launch | 2,010 [1,700 to 12,513] | 1,175 [626 to 1,556] |
| First search result, later searches (20) | median 1,009, max 38,181 | median 146, max 258 |
| Whole search answer, first of a launch / later | (same as first result) | 2,554 [1,059 to 3,441] / median 742, max 1,478 |
| Keystroke in the input connection, p95 (median of runs), 5,000 lines | 50 [39 to 80] | 42 [28 to 164]; median keystroke 25 |
| Its frame's UI work, p95 | 152 [118 to 431]; median 72 | 104 [70 to 332]; median 68 |
| 20,000 lines: open at the last screen | 2,471 [966 to 7,070] | 1,222 [871 to 2,756] |
| 20,000 lines: longest a keystroke waited during the open | 1,835 [887 to 6,359] | 687 [550 to 2,399]; p95 655 |
| 20,000 lines: keystroke p95 after the parse | 56 [44 to 189]; frame UI p95 137 | 44 [29 to 135]; frame UI p95 149 |

The 5 MiB one-line file (`CodeEditorTest.readOnlyAndBinaryNotices`, the engine open to the first frame): 7.3 to 7.9 s
before; 1.08 s after on a quiet host (one run at 5.8 s during a load spike). The line now comes cut at 10,000 units
with its length (`maxCols`), and a cut line is laid out without spans and never pumped.

Verdict against spec §5, Android emulator, after the fix wave (thresholds unchanged):

| Threshold | Result |
|---|---|
| Tree shown in under 2 s | Not met: 3.2 s for the root, 6.3 s for three levels (the tree still lists on the main thread) |
| First search results in under 1 s | Not met for the first search of a launch (1.2 s, 0.63 s at best); met afterwards (0.15 s) |
| Typing in a 5,000-line file under one frame (p95 < 16 ms) | Not met: 42 ms in the input connection, and 104 ms of UI work in its frame |
| Typing during a 20,000-line highlight never blocked over 16 ms | Not met: 687 ms; the parse no longer blocks, but keys posted every 8 ms queue behind the 25 ms each one costs |

Notes:

- The parse no longer holds the main thread: the first 20,000-line screen comes in 1.2 s (2.5 s before) and the wait
  behind it fell from 1.8 s to 0.7 s, which is now the backlog of keystrokes at their own cost, as the review
  predicted. The per-keystroke cost (one `SE_COMMAND` and one `SE_LINES` round trip through JSON, the caret's line
  measured, the tab list published, the IME told) is what is left; it was not traced further. As the review asked, it
  wants one measurement in a non-debuggable build before any tuning.
- The tree's numbers barely move: the root listing is the same single `SE_LIST_DIR`, and the time is activity start
  and first composition in a debug build; three levels still list each folder on the main thread and rebuild every
  row. Listing off the main thread with incremental rows is still Phase 3 work.
- Search streams: the first matches of a later search come in 0.15 s (1.0 s before); the first search of a launch is
  dominated by a cold walk of 10,646 files.
- Debug builds on a shared Mac, not device figures.
