#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform="${1:?Expected ios or android}"
case "$platform" in
  ios)
    # Reuse the maintained Xcode Cloud/Bitrise recipe for a simulator build. It rejects
    # SDKs older than iOS 27 and prepares FFmpeg, the Rust core and the Alpine rootfs.
    CI_XCODEBUILD_ACTION=build-for-testing bash src/ios/ci_scripts/ci_post_clone.sh
    ;;
  android)
    : "${ANDROID_HOME:?Android SDK required}"
    sdkmanager 'platforms;android-36' 'build-tools;35.0.0' 'cmake;3.22.1' 'ndk;28.0.12433566'
    export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.0.12433566"
    bash scripts/prepare_android_sandbox.sh
    # Senko's Rust core: Gradle's buildCoreNative task compiles it, so the toolchain must be
    # ready (bitrise_prepare.sh runs this script too, setting SENKO_SKIP_RUST_INSTALL=1 when
    # it manages the pinned toolchain or reuses cached prebuilt archives).
    if [[ "${SENKO_SKIP_RUST_INSTALL:-0}" != 1 ]]; then
      sh scripts/ci/install_rust.sh aarch64-linux-android
    fi
    ;;
  *) echo 'Expected ios or android' >&2; exit 2 ;;
esac
