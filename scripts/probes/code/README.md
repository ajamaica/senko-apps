# Senko Code gates

Probes for the Senko Code Phase 1 gates.
Results are written up in `docs/design/code/perf-gate.md` and `docs/design/code/lsp-gate.md`.

Scratch files (repository copy, Alpine rootfs, runtime stores, raw results, logs) go to `GATES`,
by default `deps/.cache/code-gates` in the main checkout. Nothing there is committed. Each script
stops if less than 25 GB would stay free.

## Performance gate

```sh
sh scripts/probes/code/run_perf_gate.sh
```

- Copies `git archive HEAD` of this repository to `$GATES/project`.
- Builds the `perf_gate` example of `senko-code-engine` with the fast profile for
  `aarch64-apple-ios-sim` and `aarch64-linux-android`, in the shared target directory.
- Creates once the iOS 27.1 iPhone Duo simulator `Senko Code Tests` and the AVD
  `Senko_Code_Tests` (`system-images;android-34;google_apis;arm64-v8a`), run on port 5614.
- Copies the project into the simulator's data folder and the emulator's `/data/local/tmp`, runs
  the example there with `xcrun simctl spawn` and `adb -s emulator-5614 shell`, and shuts both
  down.
- Results: `$GATES/perf/ios-sim.jsonl` and `$GATES/perf/android-emu.jsonl`, one JSON line per
  scenario. `SKIP_IOS=1` or `SKIP_ANDROID=1` runs one target.

The example alone: `perf_gate <project> <scratch> [identifier] [fixture source]`. Its header lists
the scenarios.

## Language-server gate

```sh
sh scripts/probes/code/run_lsp_gate.sh
```

Needs the repository copy from the performance gate and network access.

- Prepares the pinned Alpine 3.21.0 aarch64 rootfs with
  `src/shared/core/runtime/tests/prepare_alpine.py`.
- Makes two runtime stores, installing packages inside the runtime (`senko-run --network host`):
  `node` (`nodejs npm python3`, then `typescript-language-server`, `typescript` and `pyright` from
  npm) and `rust` (`rust-analyzer cargo`).
- Runs each server under `senko-run --memory-mib 512 --stream` and drives it with
  `lsp_drive.py`: `initialize`, `didOpen` of a real file, completion until it answers with items
  (warmup), then 10 timed completions.
- Results: `$GATES/lsp/results.jsonl`, server logs in `$GATES/logs/lsp-server-*.log`.

`senko-run` here is the Mac host build of the runtime (`deps/.cache/core-target/fast/senko-run`),
not the app on a device.
