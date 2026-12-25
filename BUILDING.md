# Building Senko

Senko has two apps, iOS (`src/ios`) and Android (`src/android`), and one Rust library
they share, senko-core (`src/shared/core`). Both apps also need native pieces that
are not committed: built libraries, an Alpine Linux seed for the sandbox, and a pinned
Rust toolchain. The scripts below fetch or build them, and CI runs the same scripts.
When this guide and a script disagree, the script is right. Please report the
difference.

- [What needs Senko's servers](#what-needs-senkos-servers)
- [iOS](#ios)
- [Android](#android)
- [The shared Rust core](#the-shared-rust-core)
- [Tests in CI](#tests-in-ci)
- [Generated and ignored files](#generated-and-ignored-files)
- [Licensing of the native libraries](#licensing-of-the-native-libraries)
- [Troubleshooting](#troubleshooting)

## What needs Senko's servers

Everything that runs on the device works in your own build: chat with your own
provider keys or local models, the Linux computer, the browser, files, skills you
add yourself, memory, voice, and the Docs, Sheets, Slides, Photos, Videos and Code
apps.

A few features talk to Senko's service at `api.senko.computer`, whose code is not
in this repository: Senko sign-in and subscriptions, Senko-managed models and
tools, the built-in skill catalogue, Publish (putting web apps the agent built
online) and content reports. The service checks that requests come from the
official apps (App Attest on iOS, Play Integrity on Android), so a build with
your own bundle ID or signing key is expected to be refused there. Those
features then show an error; the rest of the app is unaffected.

To run on a device you also need your own signing: an Apple team and bundle IDs
for iOS (see [BRANDING.md](BRANDING.md)), and for Android release builds your own
keystore. Android debug builds need no key.

## iOS

### What you need

- A Mac with Apple Silicon. The CI recipe (`src/ios/ci_scripts/ci_post_clone.sh`)
  stops on any other architecture.
- Xcode 27 or newer. The recipe refuses an iOS SDK older than 27. The app's
  deployment target is iOS 27.0.
- Homebrew. The recipe installs `llvm`, `lld`, `libarchive` and `pkg-config`, and puts
  the `llvm` and `lld` binaries first on `PATH`.
- `python3` and `curl`. FFmpeg 6.1.2, the Alpine seed and the Rust toolchain are
  downloaded on the first run.

The project is `src/ios/Senko.xcodeproj` and the scheme is `Senko`.

### Device or simulator

Every native dependency is built for one SDK, picked by `IOS_SDK_NAME`:

| `IOS_SDK_NAME` | Builds for | Rust target |
|---|---|---|
| `iphoneos` (default) | an iOS device | `aarch64-apple-ios` |
| `iphonesimulator` | the iOS simulator | `aarch64-apple-ios-sim` |
| `maccatalyst` | macOS (Mac Catalyst, Optimized for Mac) | `aarch64-apple-ios-macabi` |

All dependencies must be built for the same SDK as the app. LAME and FFmpeg write
to one output directory, so switching SDK means building them again. The Rust core
is installed under `deps/senko-core/<sdk>/`, one folder per SDK.

### The quick way

From the repository root, run the CI recipe. It does every step below in order and
checks the results:

```sh
# Simulator build (what CI uses for tests)
CI_XCODEBUILD_ACTION=build-for-testing bash src/ios/ci_scripts/ci_post_clone.sh

# Device build
CI_XCODEBUILD_ACTION=archive bash src/ios/ci_scripts/ci_post_clone.sh

# macOS (Mac Catalyst) build
CI_XCODEBUILD_ACTION=maccatalyst bash src/ios/ci_scripts/ci_post_clone.sh
```

`bash scripts/revyl/prepare.sh ios` is a shortcut for the simulator command, and
`src/ios/ci_scripts/bitrise_prepare.sh simulator|device|maccatalyst` is the wrapper
Bitrise uses. The recipe also creates `src/ios/Configs/ProviderCustomization.xcconfig`
from its example if it does not exist yet (see [Optional: Claude OAuth](#optional-claude-oauth)).

### Step by step

Run these from the repository root with `IOS_SDK_NAME` exported. The order matters.

1. **LAME** (MP3 encoder): `bash deps/build_lame.sh` builds the vendored source in
   `deps/lame-3.100` into `deps/lame-build/`. Run it before FFmpeg: FFmpeg only
   enables MP3 encoding when it finds `deps/lame-build/lib/libmp3lame.a`.
2. **FFmpeg**: `bash deps/build_ffmpeg.sh` fetches FFmpeg 6.1.2 into
   `deps/ffmpeg-6.1.2/`, applies the patches in `deps/ffmpeg-patch/`, and writes
   `FFmpeg.framework` plus one framework per FFmpeg library into `deps/frameworks/`.
3. **Rust toolchain**: `python3 scripts/ci/prepare_images_rust.py aarch64-apple-ios-sim`
   (or `aarch64-apple-ios` for a device) installs the pinned Rust compiler under
   `build/photocraft-rust/`.
4. **senko-core**: `sh deps/build_senko_core_ios.sh aarch64-apple-ios-sim` (or
   `aarch64-apple-ios`) builds `libsenko_core.a` and installs it in
   `deps/senko-core/iphonesimulator/` (or `deps/senko-core/iphoneos/`). The recipe
   runs it with `SENKO_IMAGES_RUST_ROOT`, `CARGO_HOME` and `RUSTUP_HOME` pointing into
   `build/photocraft-rust`. A local build finds that toolchain without them.
5. **Alpine seed**: `bash deps/prepare_alpine_rootfs.sh` downloads the pinned Alpine
   3.21.0 aarch64 minirootfs, checks its SHA-256 and packs it into
   `deps/resources/alpine-rootfs.zip` with `deps/prepare_runtime_seed.py`. This step
   does not depend on the SDK.

The recipe then checks that these files exist:

- `deps/frameworks/FFmpeg.framework/FFmpeg`
- `deps/resources/alpine-rootfs.zip`
- `deps/senko-core/<sdk>/libsenko_core.a`

`deps/build_lame.sh clean`, `deps/build_ffmpeg.sh clean` and
`deps/prepare_alpine_rootfs.sh clean` remove what those scripts produced.

### Building in Xcode

Open `src/ios/Senko.xcodeproj`, choose the `Senko` scheme and a destination that
matches the SDK you built the dependencies for, and build. The target's **Build
Senko Core** run-script phase calls `deps/build_senko_core_ios.sh` for the active
platform each time, so the Rust core stays current while you work. Cargo skips the
work when nothing changed. Simulator and Debug builds use the faster `fast` profile.
Device Release builds use `release`.

From the command line:

```sh
# iOS Simulator
xcodebuild -project src/ios/Senko.xcodeproj -scheme Senko \
  -destination 'platform=iOS Simulator,name=<your simulator>' build

# macOS (Mac Catalyst, Optimized for Mac)
xcodebuild -project src/ios/Senko.xcodeproj -scheme SenkoMac \
  -destination 'platform=macOS,variant=Mac Catalyst' build
```

For local ad-hoc signed macOS builds without a provisioning team, pass
`CODE_SIGN_IDENTITY="-"` to `xcodebuild`. To run unit tests on macOS:

```sh
xcodebuild -project src/ios/Senko.xcodeproj -scheme SenkoMac \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -only-testing:SenkoTests test
```

On macOS, `Senko-macOS.entitlements` configures the macOS App Sandbox entitlements,
and iOS-only hardware features (NFC, HealthKit, HomeKit, Motion sensors, AlarmKit,
Live Activities, Apple Watch, AR ruler, and Live Text camera scanner) are cleanly
disabled while all core features (Chat, Agent, Alpine Linux sandbox, Terminal, Files,
Browser, Voice, Docs, Sheets, Slides, Photos, Videos, and Code) run natively.

### Optional: Claude OAuth

Build-time values live in `src/ios/Configs/ProviderCustomization.xcconfig`. The file
is ignored by git. Copy the example to create it:

```sh
cp src/ios/Configs/ProviderCustomization.xcconfig.example \
   src/ios/Configs/ProviderCustomization.xcconfig
```

The project already uses this file as its base configuration. It holds one setting,
`ANTHROPIC_OAUTH_IDENTIFIER_PROMPT`, and an empty value is fine.
You only need a value to sign in with Claude OAuth credentials. That endpoint rejects
requests whose system prompt does not start with a particular identifying line, and
the repository does not ship that line. API keys and Senko's default backend do not
use the setting. If you leave it empty, the build works, and only a Claude OAuth
sign-in fails at runtime. The **Generate Provider Customization** build phase turns
the value into `src/ios/Generated/ProviderCustomizationGenerated.swift`.

## Android

### What you need

- The Android SDK, with `ANDROID_HOME` set, and these packages:
  `platforms;android-36`, `build-tools;35.0.0`, `cmake;3.22.1` and
  `ndk;28.0.12433566`. `scripts/revyl/prepare.sh android` installs them with
  `sdkmanager`.
- JDK 17. The app compiles for Java 17.
- Gradle 8.11.1, through the wrapper `src/android/gradlew`.
- `python3`, `curl` and `git`.

The app has `compileSdk` and `targetSdk` 36 and `minSdk` 26. It packages one ABI,
`arm64-v8a`. CI builds on x86_64 Linux. The Rust toolchain script also supports
Apple Silicon macOS.

### Prepare

From the repository root:

```sh
bash scripts/prepare_android_sandbox.sh
sh scripts/ci/install_rust.sh aarch64-linux-android
python3 scripts/ci/prepare_images_rust.py aarch64-linux-android
```

- `scripts/prepare_android_sandbox.sh` downloads the Alpine 3.21.3 aarch64
  minirootfs to `src/android/app/src/main/assets/alpine-minirootfs.tar.gz` and leaves
  an existing file alone. Gradle will not package the app without it.
- `scripts/ci/install_rust.sh` installs rustup if it is missing, then Rust 1.95.0 and
  the Android target.
- `scripts/ci/prepare_images_rust.py` prepares the pinned compiler under
  `build/photocraft-rust/`, which the core build then uses.

`scripts/revyl/prepare.sh android` runs the SDK install and the first two steps.
`src/android/ci_scripts/bitrise_prepare.sh` runs that plus the third step and then
checks for the seed. That is what Bitrise does.

### Build

```sh
cd src/android
./gradlew :app:assembleDebug
```

Before a build type's native libraries are packaged, Gradle's `buildCoreNative` tasks run
`deps/build_senko_core_android.sh aarch64-linux-android` (in CI they run before anything
compiles). Compiling Kotlin and running JVM unit tests locally don't run them. That script builds
`libsenko_core_jni.so` (senko-core plus every engine's JNI shim) with NDK
28.0.12433566 and copies it into the build's generated `jniLibs` folder. Debug builds
use the `fast` Rust profile and release builds use `release`. Set
`SENKO_CORE_PROFILE` to override. The `validateRuntimeAssets` task stops asset merging
when the Alpine seed is missing.

## The shared Rust core

- Rust 1.95.0. `src/shared/core/scripts/env.sh` pins it, and
  `scripts/ci/install_rust.sh` installs it when it is missing. Both core build scripts
  call it on demand.
- Before compiling, the build scripts prepare the patched upstream engines with
  `deps/prepare_gridcraft_patched.sh` and `deps/prepare_wordcraft_patched.sh`. Both
  wrap `deps/prepare_patched_upstream.sh`, which puts each pinned commit, with Senko's
  patches from `src/shared/core/patches/`, under `deps/.cache/<name>-patched`.
- Outside CI, every checkout and worktree shares one Cargo target directory
  (`deps/.cache/core-target`) and one cache of built archives
  (`deps/.cache/core-prebuilt`), both in the **main** checkout. A worktree whose Rust
  sources match an archive that is already built reuses it and compiles nothing.
  `SENKO_CORE_SHARED=0` keeps both in the current checkout. In CI (`CI` set) they
  always stay in the current checkout.
- Local builds take turns: a second build prints
  `Waiting for another senko-core build` and waits for the first to finish. Do not
  start another build to get past it, and do not point `CARGO_TARGET_DIR` at a folder
  inside a worktree.
- The build needs at least 6 GiB free on the target directory's disk.
  `CARGO_BUILD_JOBS` (1 to 4, default 4) sets the number of parallel compile jobs.

## Tests in CI

Bitrise runs, per platform:

| Platform | Workflow | What it runs |
|---|---|---|
| iOS | `run_tests` | Prepares the simulator dependencies, builds the `Senko` scheme once, then runs `SenkoTests` split over two simulators at the same time (`scripts/ci/ios_unit_tests.py`). A failed test is tried up to three times, and one that passed only on a retry is listed at the end of the log. It runs on pull requests that change iOS code, shared code, `deps/` or CI tooling. |
| iOS | `run_ui_tests` | The `SenkoUITests` suite (`-only-testing:SenkoUITests`). It is started by hand because it takes more than an hour. |
| iOS | `archive_and_export_app` | Prepares device dependencies, archives a Release build and uploads it to TestFlight, on every push to `main`. |
| Android | `run_tests` | Prepares the native dependencies, then debug unit tests (`android-unit-test`) and lint (`android-lint`) for the `app` module. It runs on pull requests that change Android code, shared code or CI tooling. |
| Android | `build_apk` | The same checks, then an installable arm64 debug APK. |

The workflows are in `src/ios/bitrise.yml` and `src/android/bitrise.yml`. The iOS
stack is Xcode 27.1 on macOS. The Android stack is Ubuntu 24.04 with Java 17. CI sets
build numbers itself (`scripts/ci/set_build_number.py`), so leave them alone in
source.

To run the same suites locally:

```sh
scripts/ios/run_tests.sh '<your simulator>'                    # all of SenkoTests
scripts/ios/run_tests.sh '<your simulator>' ChatStoreTests     # chosen classes or tests

cd src/android && ./gradlew :app:testDebugUnitTest :app:lintDebug
```

`scripts/ios/run_tests.sh` runs `xcodebuild test` with `-collect-test-diagnostics never`
and prints the failures and the totals. Pass that flag yourself when you call
`xcodebuild test` directly: without it `xcodebuild` can wait 600 seconds after the last
test for simulator diagnostics that never arrive, before it exits.

## Generated and ignored files

None of these are committed (see `.gitignore`). Delete them to start fresh:

| Path | Made by |
|---|---|
| `deps/lame-build/` | `deps/build_lame.sh` |
| `deps/ffmpeg-6.1.2/`, `deps/frameworks/` | `deps/build_ffmpeg.sh` |
| `deps/resources/` | `deps/prepare_alpine_rootfs.sh` |
| `deps/senko-core/` | `deps/build_senko_core_ios.sh` |
| `deps/.cache/` | Rust core builds, patched engines, the Alpine download |
| `build/` | the pinned Rust toolchain (`build/photocraft-rust/`) and other build output |
| `src/android/app/src/main/assets/alpine-minirootfs.tar.gz` | `scripts/prepare_android_sandbox.sh` |
| `src/ios/Configs/ProviderCustomization.xcconfig` | you, from the example |
| `src/ios/Generated/` | the Generate Provider Customization build phase |

## Licensing of the native libraries

Senko's own license is in [LICENSE](LICENSE). Bundled third-party code and its
licenses are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

- FFmpeg is linked dynamically and must stay under the LGPL. Never add
  `--enable-gpl` or `--enable-nonfree` to `deps/build_ffmpeg.sh`, because the app
  could then no longer ship it under the LGPL. The script refuses a GPL or nonfree
  configuration.
- Senko's changes to FFmpeg are the patches in `deps/ffmpeg-patch/` and the stdio
  redirect source next to them. They are covered by FFmpeg's license.
- LAME 3.100 is vendored in `deps/lame-3.100` and built as a static library into
  FFmpeg's codec library.

## Troubleshooting

**`error: Native dependency build did not produce …`**
`ci_post_clone.sh` checks for `deps/frameworks/FFmpeg.framework/FFmpeg`,
`deps/resources/alpine-rootfs.zip` and `deps/senko-core/<sdk>/libsenko_core.a`. Look
further up the log for the step that failed: FFmpeg, the Alpine seed or the Rust core.

**`error: Senko native dependencies require an Apple Silicon build environment.`**
or **`error: Select Xcode 27 or newer …`**
The recipe only runs on arm64 Macs with an iOS 27 or newer SDK. Check
`xcode-select -p`, or set `DEVELOPER_DIR`.

**MP3 export or encoding is missing**
FFmpeg was built without LAME. The FFmpeg build prints a warning when
`deps/lame-build/lib/libmp3lame.a` is missing. Run `bash deps/build_lame.sh`, then
`bash deps/build_ffmpeg.sh`, with the same `IOS_SDK_NAME`.

**Linker errors about the wrong platform for FFmpeg, LAME or `libsenko_core.a`**
The dependencies were built for the other SDK. Rebuild them with the right
`IOS_SDK_NAME`.

**`Missing Alpine runtime seed. Run scripts/prepare_android_sandbox.sh before packaging.`**
Gradle's `validateRuntimeAssets` task found no seed in the Android assets. Run
`bash scripts/prepare_android_sandbox.sh`.

**`The NDK must be 28.0.12433566`** or **`Set ANDROID_NDK_HOME …`**
Install `ndk;28.0.12433566` with `sdkmanager`. Gradle passes that NDK to the core
build. When you run `deps/build_senko_core_android.sh` by hand, set
`ANDROID_NDK_HOME` yourself.

**`Waiting for another senko-core build (pid …)`**
Another local build holds the shared target directory. Let it finish. A lock left by
a process that has exited is taken over automatically.

**`Need at least 6 GiB free for the Rust build`**
Free some disk space. If you know the build is cached, `SENKO_SKIP_DISK_GUARD=1`
skips the check.
