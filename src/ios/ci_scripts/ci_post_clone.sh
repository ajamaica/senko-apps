#!/bin/bash
# Xcode Cloud runs this once per build action, after checking out the repository.
set -euo pipefail

REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$REPOSITORY_ROOT"

case "${CI_XCODEBUILD_ACTION:-archive}" in
    build-for-testing) export IOS_SDK_NAME=iphonesimulator ;;
    archive|build|analyze) export IOS_SDK_NAME=iphoneos ;;
    test-without-building) exit 0 ;;
    *) echo 'error: Unsupported Xcode Cloud action.' >&2; exit 1 ;;
esac
if [[ "$(uname -m)" != arm64 ]]; then
    echo 'error: Senko native dependencies require an Apple Silicon build environment.' >&2
    exit 1
fi
SDK_VERSION="$(xcrun --sdk "$IOS_SDK_NAME" --show-sdk-version)"
if [[ "${SDK_VERSION%%.*}" -lt 27 ]]; then
    echo 'error: Select Xcode 27 or newer in the Xcode Cloud workflow environment.' >&2
    exit 1
fi

export HOMEBREW_NO_AUTO_UPDATE=1
brew install llvm lld libarchive pkg-config
export PATH="$(brew --prefix llvm)/bin:$(brew --prefix lld)/bin:$PATH"

# The identifying Claude OAuth prompt is optional; normal Senko uses the backend.
CUSTOMIZATION=src/ios/Configs/ProviderCustomization.xcconfig
if [[ ! -f "$CUSTOMIZATION" ]]; then
    cp "$CUSTOMIZATION.example" "$CUSTOMIZATION"
fi

# LAME must precede FFmpeg. The Linux seed is independent of the runtime build.
bash deps/build_lame.sh
bash deps/build_ffmpeg.sh
case "$IOS_SDK_NAME" in
    iphonesimulator) IMAGES_TARGET=aarch64-apple-ios-sim ;;
    iphoneos) IMAGES_TARGET=aarch64-apple-ios ;;
esac
python3 scripts/ci/prepare_images_rust.py "$IMAGES_TARGET"
env SENKO_IMAGES_RUST_ROOT="$REPOSITORY_ROOT/build/photocraft-rust" \
    CARGO_HOME="$REPOSITORY_ROOT/build/photocraft-rust/cargo" \
    RUSTUP_HOME="$REPOSITORY_ROOT/build/photocraft-rust/rustup" \
    sh deps/build_senko_core_ios.sh "$IMAGES_TARGET"
bash deps/prepare_alpine_rootfs.sh

for artifact in deps/frameworks/FFmpeg.framework/FFmpeg \
    deps/resources/alpine-rootfs.zip \
    "deps/senko-core/$IOS_SDK_NAME/libsenko_core.a"; do
    if [[ ! -f "$artifact" ]]; then
        echo "error: Native dependency build did not produce $artifact" >&2
        exit 1
    fi
done
echo "Senko dependencies are ready for $IOS_SDK_NAME ($SDK_VERSION)."
