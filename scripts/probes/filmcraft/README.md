# FilmCraft headless feasibility probe

This probe establishes that Senko can reuse the actual FilmCraft engine without
its desktop frontend. It is not a production adapter, native ABI or mobile UI.
It calls the real upstream commands with small procedural media; no copied
editing implementation, uploaded footage or desktop sample project is involved.

Source baseline: [FilmCraft 0.6.0 at
0800a8b0](https://github.com/storytold/filmcraft/tree/0800a8b0aa4a703ba42172f415b45a61f8d8a5e1).
Cargo.lock fixes all resolved dependency versions. The probe crate forbids
unsafe code. `NoFiles` refuses injected host IO; this is not a sandbox for the
complete command registry, whose direct filesystem paths still need auditing.

## Reproduce

Use Rust 1.95.0 with rustfmt and Clippy. Keep caches and output outside the app
sources. If using an isolated rustup installation, set `CARGO_HOME`,
`RUSTUP_HOME` and `PATH` to that installation; no global toolchain/profile changes
are required. Tests need no Xcode, Android SDK or ffmpeg.

```sh
export RUSTUP_TOOLCHAIN=1.95.0
export CARGO_TARGET_DIR="$PWD/deps/.cache/filmcraft-probe-target"
export CARGO_BUILD_JOBS=4 RAYON_NUM_THREADS=4
unset CRAFT_FONTS_DIR CRAFT_FONTS_REQUIRED
scripts/tests/test_filmcraft_probe.sh

# The output includes all real command metadata for a feature inventory.
cargo run --locked --manifest-path scripts/probes/filmcraft/Cargo.toml \
  > "$CARGO_TARGET_DIR/probe.json"

rustup target add aarch64-apple-ios aarch64-apple-ios-sim \
  aarch64-linux-android x86_64-linux-android
for filmcraft_target in aarch64-apple-ios aarch64-apple-ios-sim \
    aarch64-linux-android x86_64-linux-android; do
  cargo build --locked --lib --target "$filmcraft_target" \
    --manifest-path scripts/probes/filmcraft/Cargo.toml
done
```

The shell driver runs tests, formatting, Clippy with warnings as errors and a
second test run with Cargo networking disabled. Cargo's offline mode verifies
cached dependency availability; it is not an application network sandbox.

## Observed results, 2026-10-11

Host: macOS arm64, Rust/Cargo 1.95.0. Four tests passed, including the offline
rerun. Formatting, Clippy and ShellCheck passed.

| Check | Result |
| --- | --- |
| Place a real generated clip | One video clip, 48 frames at 24 fps |
| Split at frame 24 | Two video clips |
| Undo split | Inspected sequence equals its original state |
| Trim out by 12 frames and undo | 36-frame result; original sequence restored |
| Serialize/decode project and editor view | Reopened project equals original |
| Render reopened frame | 160 × 90, 57,600 RGBA bytes, first pixel `[175,69,31,255]` |
| Integer time round-trip | Exact at 23.976 and 29.97, using large frame counts |
| Import an ungranted media path | Error, project unchanged |
| Enumerate actual commands | 693 commands |
| Build iPhone Rust static library | Passed: `aarch64-apple-ios` |
| Build simulator Rust static library | Passed: `aarch64-apple-ios-sim` |
| Build Android arm64 Rust static library | Passed: `aarch64-linux-android` |
| Build Android x86_64 Rust static library | Passed: `x86_64-linux-android` |

`cargo metadata --locked` confirms this dependency graph contains none of
`egui`, `eframe`, `winit`, `wgpu`, `craft-ui`, `filmcraft-ui-egui`,
`filmcraft-automation`, `filmcraft-platform`, `cpal` or `reqwest`.
The engine still includes codecs, containers, text/fonts, rendering, export,
speech interfaces and DSP. This is much more than the timeline model alone.

Command counts for the largest families, from `command.list`:

| Family | Commands |
| --- | ---: |
| Graphics | 82 |
| Clips | 57 |
| Timeline | 56 |
| Files | 56 |
| Sequences | 45 |
| Project | 40 |
| Edit | 38 |
| Multicam | 35 |
| Markers | 32 |
| Trim | 24 |
| Captions | 22 |
| Mixer | 20 |
| Export | 19 |

The entire catalogue is emitted by the probe; this table is not an allowlist or
a claim that these commands already have Senko touch controls.

## Limits of this evidence

Static archive builds demonstrate compilation/code generation. No C ABI symbols
are exposed here, no Swift/JNI harness is linked and neither Senko app is built
or installed. The probe does not validate large-file streaming, native media
permissions, mobile playback/audio, GPU/HDR surfaces, hardware codecs, export,
background jobs, memory pressure, hostile-file parsing or device performance.

No third-party media assets are added to Senko. Upstream code is MIT OR
Apache-2.0; the text engine embeds OFL Inter, JetBrains Mono and Noto Serif
fonts, and bootstrap audio uses unmodified MPL-2.0 Symphonia crates. Preserve
their texts/notices and complete the transitive inventory before distributing
app binaries. Do not import ArtCraft trademark assets into Senko.

See [port architecture](../../../docs/plans/2026-10-11-filmcraft-videos.md) and
[native UI design](../../../docs/design/videos.md).

The production port now lives in [Senko Videos](../../../src/shared/core/videos/README.md),
with separate bridge/workflow tests and native app build results. The limitations
above describe this earlier probe only.
