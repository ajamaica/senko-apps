#!/bin/sh
# Builds libsenko_core.a for one Apple SDK and installs it where the app links it:
#   deps/build_senko_core_ios.sh aarch64-apple-ios        -> deps/senko-core/iphoneos/
#   deps/build_senko_core_ios.sh aarch64-apple-ios-sim    -> deps/senko-core/iphonesimulator/
#   deps/build_senko_core_ios.sh aarch64-apple-ios-macabi -> deps/senko-core/maccatalyst/
# With no argument it builds for Xcode's PLATFORM_NAME (the "Build Senko Core" phase), else
# for the device. It installs Rust 1.95.0 and the target when they are missing and prepares
# the patched GridCraft first. libsenko_core is the app's one Rust library for
# Sheets, Docs, Videos, Images and Presentations.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "$#" -eq 0 ] && [ -n "${PLATFORM_NAME:-}" ]; then
    for arch in ${ARCHS:-arm64}; do
        [ "$arch" = arm64 ] || { echo "senko-core builds arm64 only, not $PLATFORM_NAME $arch" >&2; exit 1; }
    done
    case "$PLATFORM_NAME" in
        iphoneos) set -- aarch64-apple-ios ;;
        iphonesimulator) set -- aarch64-apple-ios-sim ;;
        macosx)
            if [ "${IS_MACCATALYST:-NO}" = YES ] || [ "${EFFECTIVE_PLATFORM_NAME:-}" = "-maccatalyst" ]; then
                set -- aarch64-apple-ios-macabi
            else
                echo "Unsupported macosx variant (expected Mac Catalyst): EFFECTIVE_PLATFORM_NAME=${EFFECTIVE_PLATFORM_NAME:-}" >&2; exit 1
            fi
            ;;
        *) echo "Unsupported platform: $PLATFORM_NAME" >&2; exit 1 ;;
    esac
fi
TARGET="${1:-aarch64-apple-ios}"
case "$TARGET" in
    aarch64-apple-ios) PLATFORM=iPhoneOS; INSTALL=iphoneos ;;
    aarch64-apple-ios-sim) PLATFORM=iPhoneSimulator; INSTALL=iphonesimulator ;;
    aarch64-apple-ios-macabi) PLATFORM=MacOSX; INSTALL=maccatalyst ;;
    *) echo "Supported targets: aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi" >&2; exit 1 ;;
esac
. "$ROOT/src/shared/core/scripts/env.sh"
# Without Xcode's environment, use the selected Xcode (CI images may name it Xcode_27.1.app).
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
BIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin"
export SDKROOT="$DEVELOPER_DIR/Platforms/$PLATFORM.platform/Developer/SDKs/$PLATFORM.sdk"
[ -d "$SDKROOT" ] || { echo "Missing SDK: $SDKROOT" >&2; exit 1; }
# Xcode exports the target's deployment target to the build phase; 27.0 is the app's.
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-27.0}"
export CC="$BIN/clang" AR="$BIN/ar"
export CFLAGS_aarch64_apple_ios="${CFLAGS_aarch64_apple_ios:--Oz}"
export CXXFLAGS_aarch64_apple_ios="${CXXFLAGS_aarch64_apple_ios:--Oz}"
export CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$BIN/clang"
export CARGO_TARGET_AARCH64_APPLE_IOS_SIM_LINKER="$BIN/clang"
export CARGO_TARGET_AARCH64_APPLE_IOS_MACABI_LINKER="$BIN/clang"
# Keep Xcode's tool discovery away from user toolchain symlinks.
export CFFIXED_USER_HOME="${CFFIXED_USER_HOME:-$CARGO_TARGET_DIR/xcode-home}"
mkdir -p "$CFFIXED_USER_HOME"
export RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-4}"
# Simulator and Xcode Debug builds skip LTO. Device Release builds retain fat LTO.
DEFAULT_PROFILE=release
if [ "$INSTALL" = iphonesimulator ] || [ "${CONFIGURATION:-}" = Debug ]; then
    DEFAULT_PROFILE=fast
fi
. "$ROOT/src/shared/core/scripts/profile.sh"
OUT="$CARGO_TARGET_DIR/$TARGET/$PROFILE_DIR"
# An archive already built from the exact same sources and toolchain (another worktree or CI cache)
# skips the compile. SENKO_CORE_SHARED=0 disables prebuilt lookup/storage.
KEY=
if [ "${SENKO_CORE_SHARED:-1}" != 0 ]; then
    if [ -f "$ROOT/scripts/ci/native_cache.py" ] && [ -f "$ROOT/src/shared/core/Cargo.toml" ] \
        && { [ -n "${CI:-}" ] || [ "$CORE_PROFILE" = fast ] || [ "${SENKO_CORE_PREBUILT_CI:-0}" = 1 ]; }; then
        KEY=$(python3 "$ROOT/scripts/ci/native_cache.py" --root "$ROOT" core-key \
            --platform ios --target "$TARGET" --profile "$CORE_PROFILE" \
            --deployment-target "$IPHONEOS_DEPLOYMENT_TARGET" --developer-dir "$DEVELOPER_DIR")
    else
        KEY=$(core_prebuilt_key "$TARGET" "$IPHONEOS_DEPLOYMENT_TARGET" "$(core_sum "$DEVELOPER_DIR/../version.plist" 2>/dev/null || echo "$DEVELOPER_DIR")")
    fi
fi
ARCHIVE=$(core_prebuilt_find "$KEY")
BUILT=0
if [ -n "$ARCHIVE" ]; then
    echo "Reusing the built senko-core $KEY"
else
    rustup +1.95.0 target list --installed 2>/dev/null | grep -qx "$TARGET" || sh "$ROOT/scripts/ci/install_rust.sh" "$TARGET"
    sh "$ROOT/deps/prepare_gridcraft_patched.sh"
    sh "$ROOT/deps/prepare_wordcraft_patched.sh"
    cargo build --profile "$CORE_PROFILE" --locked --manifest-path "$MANIFEST" -p senko-core --target "$TARGET"
    ARCHIVE="$OUT/libsenko_core.a"
    BUILT=1
fi
# A cached archive passed these checks before it was stored.
[ "$BUILT" = 1 ] && "$BIN/lipo" -verify_arch arm64 "$ARCHIVE"
# Every engine's C entry point.
[ "$BUILT" = 1 ] && for entry in mo_resolve mo_release sa_call sa_release sr_call sr_cancel sr_release sd_call wd_call ss_call sv_call si_call se_call se_set_credential_provider sv_transfer_new sv_transfer_cancel sv_transfer_done sv_transfer_total sv_transfer_update sv_transfer_release sv_play_audio sv_play_video sv_play_video_at sv_play_status sv_play_stop sv_play_clear_cache st_new st_free st_feed st_resize st_clear_scrollback st_state st_read st_read_tail st_take_response st_title st_take_note; do
    "$BIN/nm" -gU "$ARCHIVE" 2>/dev/null | grep -q " T _$entry\$" || { echo "libsenko_core.a does not export $entry" >&2; exit 1; }
done
if [ "$BUILT" = 1 ]; then core_prebuilt_store "$KEY" "$ARCHIVE"; fi
DEST="$ROOT/deps/senko-core/$INSTALL"
mkdir -p "$DEST"
# Copy only a changed archive: a fresh mtime makes Xcode relink the app on every build.
# The stamp names the cached archive that was installed and the installed file's size and
# mtime. While all three still match, the archive (about 500 MB) is not read again to compare.
STAMP="$DEST/.libsenko_core.a.installed"
installed_as() { echo "$KEY $(stat -f '%z %m' "$DEST/libsenko_core.a" 2>/dev/null || true)"; }
if [ -n "$KEY" ] && [ "$BUILT" = 0 ] && [ -f "$DEST/libsenko_core.a" ] \
    && [ "$(cat "$STAMP" 2>/dev/null || true)" = "$(installed_as)" ]; then
    echo "Up to date: $DEST/libsenko_core.a"
elif cmp -s "$ARCHIVE" "$DEST/libsenko_core.a"; then
    echo "Up to date: $DEST/libsenko_core.a"
else
    core_copy "$ARCHIVE" "$DEST/.libsenko_core.a.tmp"
    mv -f "$DEST/.libsenko_core.a.tmp" "$DEST/libsenko_core.a"
    echo "Installed $DEST/libsenko_core.a"
fi
if [ -n "$KEY" ]; then installed_as > "$STAMP"; else rm -f "$STAMP"; fi
