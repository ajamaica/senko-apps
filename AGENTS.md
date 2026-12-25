# Notes for coding agents

Follow [CONTRIBUTING.md](CONTRIBUTING.md), in particular **Authorship**: never
add attribution for yourself or any tool to commits, pull requests, code,
comments or docs. No `Co-Authored-By` trailer for a tool, no session links, no
"Generated with …" lines.

# CI build numbering

Build numbers increase automatically in CI for both iOS and Android
(`scripts/ci/set_build_number.py`, run by the Bitrise workflows). Do not bump them by
hand for local builds or device installs. Keep public marketing versions unless asked
to change them, and keep the iOS app and its embedded targets in step.

# Approved visual direction

For website, store screenshot and native UI design work, read
`docs/design/senko-visual-style.md` and `PRODUCT.md`. The creator approved this
direction on 2026-10-27: warm paper/ink/copper, Manrope sans-serif headings, concrete
app examples, purposeful motion, and restrained mascot use. It supersedes older serif
and travel-led art direction; keep native interaction requirements.

For native UI, `docs/design/senko-style.md` is the binding spec for tokens and
components. For native reskins, also read `docs/design/native-style-system.md` for
platform patterns and the mock-to-native workflow. Reuse shared controls and keep
each screen's existing behaviour.

# Senko Style 1.0

New and changed native UI uses the tokens and Style components in
`docs/design/senko-style.md`. `python3 scripts/style/check_style.py` must pass (CI runs
it). Never add a raw size, colour, radius, font or system control where a token or
Style component exists; extend the Style component instead (with a spec line, a
gallery state and a test). Exceptions take a marker of a named class with a truthful
reason. Never rename a declaration or alias a value to get past the check.

# Running iOS tests

Use `scripts/ios/run_tests.sh <simulator> [tests…]`, or pass
`-collect-test-diagnostics never` to every `xcodebuild test` and
`test-without-building`. Without the flag, about one run in five stays open for 600
seconds after the last test while `xcodebuild` waits for simulator diagnostics. When
you wait on a run started another way, wait for the `Executed N tests` line in its
log, not for the process to exit.

# Shared Rust build across worktrees

Local senko-core builds share one target directory and one cache of built archives,
both under the main checkout's `deps/.cache/` (`src/shared/core/scripts/env.sh`). A
worktree whose Rust sources match an archive already built reuses it and compiles
nothing. Don't set `CARGO_TARGET_DIR` to a folder inside a worktree, and don't start a
second Rust build to get past "Waiting for another senko-core build": builds take
turns on purpose.

# Local compute budget

The development Mac is shared by several sessions at once, each in its own worktree.
Simulators, emulators and build daemons left running by one session slow every other
one down, so treat CPU and memory as shared:

- Run `scripts/dev/devices.sh status` before starting a build or a device. If the load
  is already well above the core count, wait for it to drop rather than adding to it.
- One emulator and one simulator per session. Reuse a running one when it fits. Start
  emulators with `scripts/dev/devices.sh emulator <avd>`: headless, a memory and core
  cap, the quick-boot snapshot, and a refusal once two are already running. Pass
  `-no-snapshot` or a window only when the task needs a cold boot or a visible screen.
- Stop what you started when the task ends (`scripts/dev/devices.sh stop <serial|udid>`),
  including after a failure. Do not stop devices another session started;
  `scripts/dev/devices.sh reap` lists the ones that have been up for half a day.
- One heavy build at a time per session: never run Gradle, xcodebuild and cargo side
  by side, and never start a second copy of a build to get past a wait.
- Compile once per platform to check a change, and leave the test suites, UI tests,
  release builds (fat LTO, R8) and screenshot tours to CI unless the task is one of
  those.
