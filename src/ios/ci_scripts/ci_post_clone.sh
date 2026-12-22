#!/bin/bash
# Xcode Cloud runs this once per build action, after checking out the repository.
set -euo pipefail

REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$REPOSITORY_ROOT"

if [[ -z "${IOS_SDK_NAME:-}" ]]; then
    case "${CI_XCODEBUILD_ACTION:-archive}" in
        build-for-testing) export IOS_SDK_NAME=iphonesimulator ;;
        archive|build|analyze) export IOS_SDK_NAME=iphoneos ;;
        maccatalyst) export IOS_SDK_NAME=maccatalyst ;;
        test-without-building) exit 0 ;;
        *) echo 'error: Unsupported Xcode Cloud action.' >&2; exit 1 ;;
    esac
fi
if [[ "$(uname -m)" != arm64 ]]; then
    echo 'error: Senko native dependencies require an Apple Silicon build environment.' >&2
    exit 1
fi
XC_SDK="$IOS_SDK_NAME"
if [[ "$IOS_SDK_NAME" == maccatalyst ]]; then
    XC_SDK=macosx
fi
SDK_VERSION="$(xcrun --sdk "$XC_SDK" --show-sdk-version)"
if [[ "${SDK_VERSION%%.*}" -lt 27 ]]; then
    echo 'error: Select Xcode 27 or newer in the Xcode Cloud workflow environment.' >&2
    exit 1
fi

case "$IOS_SDK_NAME" in
    iphonesimulator) IMAGES_TARGET=aarch64-apple-ios-sim; CORE_PROFILE=fast ;;
    iphoneos) IMAGES_TARGET=aarch64-apple-ios; CORE_PROFILE=release ;;
    maccatalyst) IMAGES_TARGET=aarch64-apple-ios-macabi; CORE_PROFILE=fast ;;
    *) echo "error: Unsupported IOS_SDK_NAME '$IOS_SDK_NAME'." >&2; exit 1 ;;
esac

FFMPEG_KEY="$(python3 scripts/ci/native_cache.py ios-ffmpeg-key --sdk "$IOS_SDK_NAME" --sdk-version "$SDK_VERSION")"
FFMPEG_STAMP="deps/.cache/ffmpeg-stamp"
NEED_FFMPEG=1
if [[ -f "$FFMPEG_STAMP" && "$(cat "$FFMPEG_STAMP")" == "$FFMPEG_KEY" ]]; then
    NEED_FFMPEG=0
    for fw in FFmpeg libavutil libswresample libswscale libavcodec libavformat libavfilter; do
        if [[ ! -f "deps/frameworks/$fw.framework/$fw" ]]; then
            NEED_FFMPEG=1
            break
        fi
    done
fi

CORE_KEY="$(python3 scripts/ci/native_cache.py core-key --platform ios --target "$IMAGES_TARGET" --profile "$CORE_PROFILE" --deployment-target "${IPHONEOS_DEPLOYMENT_TARGET:-27.0}")"
NEED_CORE=1
if [[ -n "$CORE_KEY" && -f "deps/.cache/core-prebuilt/$CORE_KEY/libsenko_core.a" ]]; then
    NEED_CORE=0
fi

if [[ "$NEED_FFMPEG" -eq 1 || "$NEED_CORE" -eq 1 ]]; then
    export HOMEBREW_NO_AUTO_UPDATE=1
    brew install llvm lld libarchive pkg-config
    export PATH="$(brew --prefix llvm)/bin:$(brew --prefix lld)/bin:$PATH"
fi

# The identifying Claude OAuth prompt is optional; normal Senko uses the backend.
CUSTOMIZATION=src/ios/Configs/ProviderCustomization.xcconfig
if [[ ! -f "$CUSTOMIZATION" ]]; then
    cp "$CUSTOMIZATION.example" "$CUSTOMIZATION"
fi

# LAME must precede FFmpeg. The Linux seed is independent of the runtime build.
if [[ "$NEED_FFMPEG" -eq 1 ]]; then
    bash deps/build_lame.sh
    bash deps/build_ffmpeg.sh
    mkdir -p deps/.cache
    printf '%s\n' "$FFMPEG_KEY" > "$FFMPEG_STAMP"
else
    echo "Reusing cached FFmpeg frameworks ($FFMPEG_KEY)."
fi

if [[ "$NEED_CORE" -eq 1 ]]; then
    python3 scripts/ci/prepare_images_rust.py "$IMAGES_TARGET"
    env SENKO_IMAGES_RUST_ROOT="$REPOSITORY_ROOT/build/photocraft-rust" \
        CARGO_HOME="$REPOSITORY_ROOT/build/photocraft-rust/cargo" \
        RUSTUP_HOME="$REPOSITORY_ROOT/build/photocraft-rust/rustup" \
        sh deps/build_senko_core_ios.sh "$IMAGES_TARGET"
else
    echo "Reusing cached senko-core archive ($CORE_KEY)."
    # The build script normally installs the archive, and it did not run.
    mkdir -p "deps/senko-core/$IOS_SDK_NAME"
    cp "deps/.cache/core-prebuilt/$CORE_KEY/libsenko_core.a" "deps/senko-core/$IOS_SDK_NAME/libsenko_core.a"
fi

SEED_KEY="$(python3 scripts/ci/native_cache.py ios-seed-key)"
SEED_STAMP="deps/.cache/alpine-seed-stamp"
if [[ -f "$SEED_STAMP" && "$(cat "$SEED_STAMP")" == "$SEED_KEY" && -s deps/resources/alpine-rootfs.zip ]]; then
    echo "Reusing cached Alpine rootfs seed ($SEED_KEY)."
else
    bash deps/prepare_alpine_rootfs.sh
    mkdir -p deps/.cache
    printf '%s\n' "$SEED_KEY" > "$SEED_STAMP"
fi

for artifact in deps/frameworks/FFmpeg.framework/FFmpeg \
    deps/resources/alpine-rootfs.zip \
    "deps/senko-core/$IOS_SDK_NAME/libsenko_core.a"; do
    if [[ ! -f "$artifact" ]]; then
        echo "error: Native dependency build did not produce $artifact" >&2
        exit 1
    fi
done
echo "Senko dependencies are ready for $IOS_SDK_NAME ($SDK_VERSION)."
