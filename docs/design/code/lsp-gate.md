# Senko Code language-server gate

Spec §5: measure start time, memory and completion latency for each server in Senko's runtime. A
server that can't answer completion within 1 second after warmup defaults to the build machine.
This table sets each language's default host for Phase 5.

These servers ran on the Mac host build of the runtime interpreter
(`deps/.cache/core-target/fast/senko-run`, fast profile, Apple M4 Pro), not in the app on a
device. The interpreter is the same code the apps use, but a phone is slower, so device timings
will be worse. A server that fails here fails on device too.

## Setup

- Rootfs: the pinned Alpine 3.21.0 aarch64 minirootfs (`runtime/tests/prepare_alpine.py`), one
  persistent store per group.
- Packages installed inside the runtime with `apk` and `npm` (`senko-run --network host`), the
  path Terminal uses:
  - `node` store: `nodejs` 22.23.5, `npm` 10.9.1, `python3` 3.12.16, then
    `typescript-language-server` 4.4.1, `typescript` 5.9.3, `pyright` 1.1.407.
  - `rust` store: `rust-analyzer` 2024.11.25, `cargo` 1.83.0 (`rust-src` not installed).
- Each server ran as `senko-run --storage <store> --memory-mib 512 --stream --rootfs <rootfs>
  <server>` and was driven by `scripts/probes/code/lsp_drive.py`: `initialize`, `didOpen` of a
  real file, completion after a member access until it returns items (warmup, 240 s limit),
  then 10 timed completions.
- Projects: JavaScript from `src/cloudflare/{lib,entry}` (`lib/deploy.js`), Python from
  `src/backend/app` (`chats.py`, 27 files), a small dependency-free Rust crate (written by the
  script), and `src/shared/core` for rust-analyzer (`code/engine/src/workspace.rs`).
- Runner: `sh scripts/probes/code/run_lsp_gate.sh`.

Peak memory is the peak resident size of the host `senko-run` process. It includes the rootfs,
which the runtime keeps in memory, so it overstates the server's own use. No server hit the
512 MiB guest limit; the failures below are of other kinds.

## Results

| Server | Language | Start ms | Peak memory (host RSS) | Completion median / p95 | Verdict | Default host |
|---|---|---|---|---|---|---|
| typescript-language-server 4.4.1 | TypeScript, JavaScript | 1,941 | 428 MiB | none | Not available on device: `tsserver` exits right after it starts, and completion never answers | build machine |
| pyright 1.1.407 | Python | 3,871 | 202 MiB | 14 ms / 9,889 ms | Fails the 1 s rule: warmup took 18.1 s, then one of 10 completions took 9.9 s, likely waiting behind pyright's check of the file (its log has `[FG] Long operation: checking: file:///work/py/app/chats.py (9492ms)`, without timestamps to tie it to that request) | build machine |
| rust-analyzer 2024.11.25, small crate | Rust | 179 | 2 MiB | none | Not available on device: `senko-run: unsupported instruction 0x7ee08bff at 0x20089af4` | build machine |
| rust-analyzer 2024.11.25, `src/shared/core` | Rust | 57 | 2 MiB | none | Not available on device: the same unsupported instruction | build machine |
| sourcekit-lsp | Swift | | | | Not available on device: no Alpine aarch64 package named `sourcekit-lsp` or `swift` (`apk search` finds only `chromium-swiftshader`) | build machine |
| kotlin-language-server | Kotlin | | | | Not available on device: no Alpine aarch64 package named `kotlin-language-server` or `kotlin-lsp` (`apk search` finds nothing) | build machine |

Start ms is the `initialize` round trip. rust-analyzer answered `initialize`, then the
interpreter stopped while it loaded the project; its 2 MiB is from a process that ran under a
second and means nothing.

Notes on the failures:

- typescript-language-server runs `tsserver` as a forked Node process with an IPC channel. In a
  separate probe, a `child_process.fork` child received its message and exited, but the parent
  never got the reply, so Node IPC from child to parent looks broken in the runtime. With
  TypeScript 4.5.5 (`tsserver` path set by `initializationOptions`), `tsserver` died with SIGABRT.
- pyright's numbers vary between runs. An earlier probe run on the same store had a warmup of
  29.1 s and completion median 20 ms, p95 118 ms. The gate run above is the one recorded. With
  10 samples, p95 is the slowest one.
- Servers must be started with `processId: null`. Given a host process id, pyright and
  typescript-language-server exit because that process doesn't exist in the guest.

## Default host per language

| Language | Default host | Why |
|---|---|---|
| TypeScript, JavaScript | build machine | Server doesn't run in the runtime (Node fork IPC) |
| Python | build machine | Completion p95 9.9 s in the gate run; median 14 ms, so it may be close once checking settles |
| Rust | build machine | rust-analyzer stops on an unsupported instruction |
| Swift | build machine | No server for Alpine aarch64 |
| Kotlin | build machine | No server for Alpine aarch64 |

Spec §4.5 expected TypeScript, JavaScript and Python to run on device. They can move back to
the device default when the runtime fixes Node IPC and the instruction above, and pyright stays
under 1 s at p95 in a rerun. JSON, YAML, Markdown, shell and TOML servers were not measured.

Raw results, one row per server: `deps/.cache/code-gates/lsp/results.jsonl` in the main checkout (not committed),
server logs in `deps/.cache/code-gates/logs/`.

## Phase 5: what was built and measured

Phase 5 runs every language server on the build machine, over SSH, started by the person's tap. No server runs on the
device, so the device timings this gate expected were not taken; the device gets suggested words and the outline for
every language. The catalogue has eight servers: the five above, plus clangd (C), gopls (Go) and jdtls (Java), and
sourcekit-lsp also serves Objective-C. Those three were never measured here.

### Figures from the app

All figures are local, from debug builds, measured inside tests. None is a frame time from a real screen, and none is
from a real device or a real server. "Simulator" is `Senko Code Tests` (iPhone Duo, iOS 27.1); "emulator" is
`emulator-5614` (phone).

| What | iOS | Android | Where measured |
|---|---|---|---|
| Typing while a completion request waits (5 s answers), per keystroke | p95 2.35 ms, max 4.11 ms, with a 2,000-item list following the typing and a request waiting at 27 of 28 keys (final fix wave). Before that fix the list's refilter ran on the main thread: p95 29.82 ms, the refilter alone p95 22 ms. The earlier figure (2.36 to 2.41 ms) never had a request in flight and is withdrawn | p95 10.09 ms, max 10.29 ms, with a 2,000-item list following the typing; the same keys with no server p95 6.30 to 6.55 ms; before the fix that moved the list's filtering off the main thread, p95 29.6 ms | iOS: unit test `testTypingDuringSlowCompletionStaysFast`, simulator, real engine, scripted server answers. Android: device test `typingDuringSlowCompletionStaysFast` and `typingWithoutServerBaseline`, emulator, real engine, scripted server answers. Command to buffer on the main thread, 30 keys |
| Drawing 1,000 diagnostics in a 2,000-line file, per frame while scrolling | p95 13.49 ms, max 27.17 ms (950 one-line, 1 whole-file and 49 overlapping 300-line diagnostics, 170 frames); with one-line diagnostics only, p95 9.72 ms | p95 8.65 ms with the same mix (no diagnostics: 9.49 ms); 1,000 one-character diagnostics on one screen p95 5.25 ms; drawn in software into a bitmap, p95 16.0 ms | iOS: unit test `testThousandDiagnosticsScrollSmoothly`, simulator, canvas draw time. Android: device test `thousandDiagnosticsScrollSmoothly`, emulator, the editor's draw call recorded on the UI thread. No server |
| Opening the largest edit preview (2,000 changes, about 4 MB) | Before the fix 5.29 s on the main thread. Now: prepared in 0.62 s off the main thread, first layout 17 ms, a scroll step p95 2.0 ms, max 2.2 ms | Prepared in 1.9 to 2.0 s off the main thread, first layout 98 to 168 ms, a scroll step p95 about 51 ms (this figure includes the Compose test's own waiting, so it is not a frame time) | iOS: `CodeEditPreviewPerfTests.testWorstCasePreviewOpensAndScrollsWithoutHoldingTheMainThread`, simulator. Android: `CodeActionsTest.worstCasePreviewOpensAndScrollsWithoutHoldingTheMainThread`, emulator. Previews built in the test, no server |
| One 1 MB line in an edit preview | Before the fix, first layout 199 ms on the main thread. Now: prepared in 0.15 s off the main thread, first layout 27 ms, a scroll step p95 0.95 ms, max 2.0 ms | Before the fix the test process was killed for low memory while laying out the line. Now: first layout 73 to 77 ms, a scroll step p95 51 ms (includes the test's waiting) | iOS: `CodeEditPreviewPerfTests.testOneMegabyteSingleLineIsCutAndOpensQuickly`, simulator. Android: `CodeActionsTest.aOneMegabyteLineIsDrawnInPieces`, emulator. No server |
| Making a 64 KiB hover answer safe to show | 11.5 ms; 34.7 ms when every other character is hidden. Done once per answer, off the main thread | not measured | iOS: unit test, simulator |

Start and sync times were not measured. The start tests on both platforms ran against a fake server on a loopback
machine and checked behaviour only: one start per tap, a crashing server relaunched until the restart limit and then
shown as Stopped, and no server process left after the project closed.

### Owed: real devices and real servers

No device pass was possible in this run: it had only the simulator, the emulator and a fake server on a loopback
machine.

- Start time, memory and completion p95 for each real server, on a real iPad or unfolded iPhone Duo and on an Android
  phone, with the server on a real build machine.
- The spec §1 finish line end to end: open the Senko repository, ask Senko to fix a bug, adjust it by hand with
  completion and go to definition, commit, push a branch, open a PR, run the iOS or Android tests on the build machine.
- sourcekit-lsp and a Python server (Pyright) on a real build machine.
- A Kotlin file on Android with the Kotlin server on the build machine.
- The background stop on real devices: iOS suspension and Android's cached-apps freezer and job start delay. Both are
  proven with fakes only.
- Whether the 3 s cap on the background stop is enough for the SSH shutdown to leave on a slow link.
- That rust-analyzer honours check-on-save off, and that a project's own `rust-analyzer.toml` can't turn build
  scripts, proc macros or the check back on.
- A build machine whose login shell is fish.
- Typing cost in a release build (the Android debug figure is about four times the iOS one).
