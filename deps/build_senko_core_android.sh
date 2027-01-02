#!/bin/sh
# Builds libsenko_core_jni.so for one Android ABI: libsenko_core.a plus every engine's
# JNI shim, linked as one library. With SENKO_CORE_C_HARNESS=1, which
# scripts/tests/test_senko_core_android.sh sets, it also links the C harness for that ABI
# (senko-core-c-harness) and the Docs one (senko-core-docs-harness); app builds skip them.
# It links Code's JNI shim (code_jni.c) too, unless SENKO_CORE_WITH_CODE=0.
#   deps/build_senko_core_android.sh aarch64-linux-android   packaged as arm64-v8a
#   deps/build_senko_core_android.sh x86_64-linux-android    a link probe only, never packaged
# With SENKO_CORE_JNI_OUTPUT set (the Gradle task sets it), the arm64 library is copied to
# $SENKO_CORE_JNI_OUTPUT/arm64-v8a/. It installs Rust 1.95.0 and the target when they are
# missing and prepares the patched GridCraft first.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TARGET="${1:-aarch64-linux-android}"
case "$TARGET" in
    aarch64-linux-android) COMPILER=aarch64-linux-android26-clang; ABI=arm64-v8a ;;
    x86_64-linux-android) COMPILER=x86_64-linux-android26-clang; ABI=x86_64 ;;
    *) echo "Supported targets: aarch64-linux-android x86_64-linux-android" >&2; exit 1 ;;
esac
. "$ROOT/src/shared/core/scripts/env.sh"
: "${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK 28.0.12433566, the ndkVersion of the app}"
grep -q '28.0.12433566' "$ANDROID_NDK_HOME/source.properties" || { echo "The NDK must be 28.0.12433566" >&2; exit 1; }
case "$(uname -s)" in
    Darwin) HOST_TAG=darwin-x86_64 ;;
    Linux) HOST_TAG=linux-x86_64 ;;
    *) echo "Unsupported build host" >&2; exit 1 ;;
esac
BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG/bin"
# API 26 is the app's minSdk.
CLANG="$BIN/$COMPILER"
# RANLIB: OpenSSL's install step runs it, and the cc crate otherwise guesses
# aarch64-linux-android-ranlib, which the NDK does not have.
export CC="$CLANG" AR="$BIN/llvm-ar" RANLIB="$BIN/llvm-ranlib"
# The vendored OpenSSL that Code's git2 links (openssl-src) refers to getentropy, which bionic has
# only from API 28, behind its own runtime NULL check (providers/implementations/rands/seeding/
# rand_unix.c, syscall_random). NDK 28 declares such newer symbols "strict" unavailable below
# minSdk, a compile error; this NDK switch declares them weak instead, so that check works as
# written: getentropy on API 28+, the getrandom syscall or /dev/urandom below it. No entropy
# source is removed. Only OpenSSL's Configure reads CPPFLAGS (the cc crate reads CFLAGS), so no
# other C code in the core gets weak references.
export CPPFLAGS="-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__"
export "CARGO_TARGET_$(echo "$TARGET" | tr '[:lower:]-' '[:upper:]_')_LINKER=$CLANG"
export RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-4}"
# Gradle selects fast for Debug and release for shipping builds. Standalone builds
# retain the release default for size checks; test harness builds skip LTO.
DEFAULT_PROFILE=release
if [ "${SENKO_CORE_C_HARNESS:-}" = 1 ]; then DEFAULT_PROFILE=fast; fi
. "$ROOT/src/shared/core/scripts/profile.sh"
OUT="$CARGO_TARGET_DIR/$TARGET/$PROFILE_DIR"
# An archive already built from the exact same sources and toolchain (another worktree or CI cache)
# skips the compile. SENKO_CORE_SHARED=0 disables prebuilt lookup/storage.
KEY=
if [ "${SENKO_CORE_SHARED:-1}" != 0 ]; then
    if [ -f "$ROOT/scripts/ci/native_cache.py" ] && [ -f "$ROOT/src/shared/core/Cargo.toml" ] \
        && { [ -n "${CI:-}" ] || [ "$CORE_PROFILE" = fast ] || [ "${SENKO_CORE_PREBUILT_CI:-0}" = 1 ]; }; then
        KEY=$(python3 "$ROOT/scripts/ci/native_cache.py" --root "$ROOT" core-key \
            --platform android --target "$TARGET" --profile "$CORE_PROFILE" \
            --ndk-version 28.0.12433566 --host-tag "$HOST_TAG" --cppflags="$CPPFLAGS")
    else
        KEY=$(core_prebuilt_key "$TARGET" ndk-28.0.12433566 "$HOST_TAG" "$CPPFLAGS")
    fi
fi
ARCHIVE=$(core_prebuilt_find "$KEY")
BUILT=0
if [ -n "$ARCHIVE" ]; then
    echo "Reusing the built senko-core $KEY" >&2
    mkdir -p "$OUT"
else
    rustup +1.95.0 target list --installed 2>/dev/null | grep -qx "$TARGET" || sh "$ROOT/scripts/ci/install_rust.sh" "$TARGET"
    sh "$ROOT/deps/prepare_gridcraft_patched.sh"
    sh "$ROOT/deps/prepare_wordcraft_patched.sh"
    cargo build --profile "$CORE_PROFILE" --locked --manifest-path "$MANIFEST" -p senko-core --target "$TARGET"
    ARCHIVE="$OUT/libsenko_core.a"
    BUILT=1
fi
INCLUDE="$ROOT/src/shared/core/include"
# Every engine's C entry point is in the archive. A cached archive passed this before it was stored.
[ "$BUILT" = 1 ] && for entry in mo_resolve mo_release sa_call sa_release sr_call sr_cancel sr_release ss_call sd_call wd_call sv_call si_call se_call se_set_credential_provider sv_play_audio sv_play_video sv_play_video_at sv_play_status sv_play_stop sv_play_clear_cache st_new st_free st_feed st_resize st_clear_scrollback st_state st_read st_read_tail st_take_response st_title st_take_note; do
    "$BIN/llvm-nm" --defined-only "$ARCHIVE" 2>/dev/null | grep -q " T $entry\$" \
        || { echo "libsenko_core.a does not export $entry" >&2; exit 1; }
done
if [ "$BUILT" = 1 ]; then core_prebuilt_store "$KEY" "$ARCHIVE"; fi
# One JNI shim per engine, and the Java entry points it defines.
# The load hook belongs to the shared library, and caps the Images and Videos thread pool.
SHIMS="$ROOT/src/android/app/src/main/cpp/model_options_jni.c $ROOT/src/android/app/src/main/cpp/skill_archive_jni.c $ROOT/src/android/app/src/main/cpp/runtime_jni.c $ROOT/src/android/app/src/main/cpp/terminal_jni.c $ROOT/src/android/app/src/main/cpp/decks_jni.c $ROOT/src/android/app/src/main/cpp/core_jni.c $ROOT/src/android/app/src/main/cpp/videos_jni.c $ROOT/src/android/app/src/main/java/com/usesenko/app/images/core/photocraft_jni.c $ROOT/src/android/app/src/main/cpp/sheets_jni.c $ROOT/src/android/app/src/main/cpp/docs_jni.c"
ENTRIES="Java_com_usesenko_app_sandbox_offload_NativeModelOptions_call Java_com_usesenko_app_data_repository_NativeSkillArchive_call Java_com_usesenko_app_sandbox_NativeRustRuntime_call Java_com_usesenko_app_sandbox_NativeRustRuntime_cancel Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_create Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_free Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_feed Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_resize Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_state Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_readTail Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_takeResponse Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_takeNote Java_com_usesenko_app_decks_NativeDecks_call Java_com_usesenko_app_videos_NativeVideos_call Java_com_usesenko_app_videos_NativeVideos_transfer Java_com_usesenko_app_videos_NativeVideos_playAudio Java_com_usesenko_app_videos_NativeVideos_playVideo Java_com_usesenko_app_videos_NativeVideos_playStatus Java_com_usesenko_app_videos_NativeVideos_playStop Java_com_usesenko_app_videos_NativeVideos_playClearCache Java_com_usesenko_app_images_core_PhotoCraftSession_nativeCall Java_com_usesenko_app_office_sheets_core_SheetsNative_call Java_com_usesenko_app_office_docs_core_DocsNative_call JNI_OnLoad"
# Code's shim is linked by default: the app calls CodeNative (Phase 2), behind CodeFeature at
# runtime. SENKO_CORE_WITH_CODE=0 leaves it out (a link without Code, as the size check measures).
CODE_SHIM="$ROOT/src/android/app/src/main/cpp/code_jni.c"
CODE_ENTRY="Java_com_usesenko_app_code_core_CodeNative_call Java_com_usesenko_app_code_core_CodeNative_registerCredentialProvider"
if [ "${SENKO_CORE_WITH_CODE:-1}" = 1 ]; then
    SHIMS="$SHIMS $CODE_SHIM"
    ENTRIES="$ENTRIES $CODE_ENTRY"
fi
# The Android link flags, as for NDK builds: a build id for crash symbolication, unreferenced
# sections dropped, read-only data in the executable segment (one fewer segment), and any
# linker warning is an error.
LINK_FLAGS="-Wl,--build-id=sha1 -Wl,--gc-sections -Wl,--no-rosegment -Wl,--fatal-warnings -Wl,-z,max-page-size=16384"
# The link takes several seconds, so it is skipped while nothing it reads has changed. The stamp
# names the cached archive, a digest of this script, the shims, the headers and the link settings,
# and the library's size and mtime; the target directory is shared between worktrees, so a library
# linked from another worktree's shims does not match. A freshly compiled archive always links.
STAMP="$OUT/libsenko_core_jni.so.linked"
linked_as() {
    LINK_INPUTS=$( { echo "$CLANG $LINK_FLAGS $ENTRIES"; cat "$0" $SHIMS; find "$INCLUDE" -type f | LC_ALL=C sort | xargs cat; } | core_sum | cut -c1-64)
    echo "$KEY $LINK_INPUTS $(stat -c '%s %Y' "$OUT/libsenko_core_jni.so" 2>/dev/null || stat -f '%z %m' "$OUT/libsenko_core_jni.so" 2>/dev/null || true)"
}
if [ -n "$KEY" ] && [ "$BUILT" = 0 ] && [ -f "$OUT/libsenko_core_jni.so" ] \
    && [ "$(cat "$STAMP" 2>/dev/null || true)" = "$(linked_as)" ]; then
    echo "Up to date: $OUT/libsenko_core_jni.so" >&2
else
    rm -f "$STAMP"
    # $SHIMS and $LINK_FLAGS are split on purpose; the repository path has no spaces.
    # --exclude-libs hides the Rust archive's symbols, so the library exports only the shims.
    # -lz: libgit2 (Code's clone, through libz-sys) uses the system zlib, which every API level has.
    "$CLANG" -shared -fPIC -Wall -Wextra -Werror -Wl,--no-undefined -Wl,--exclude-libs,ALL $LINK_FLAGS \
        -I"$INCLUDE" $SHIMS "$ARCHIVE" -landroid -lmediandk -ldl -lm -llog -lz -o "$OUT/libsenko_core_jni.so"
    "$BIN/llvm-strip" --strip-unneeded "$OUT/libsenko_core_jni.so"
    EXPORTED=$("$BIN/llvm-nm" -D --defined-only "$OUT/libsenko_core_jni.so" | awk '{print $3}' | sort)
    [ "$EXPORTED" = "$(printf '%s\n' $ENTRIES | sort)" ] \
        || { echo "libsenko_core_jni.so must export exactly: $ENTRIES; it exports: $EXPORTED" >&2; exit 1; }
    if [ -n "$KEY" ]; then linked_as > "$STAMP"; fi
fi
if [ "${SENKO_CORE_C_HARNESS:-}" = 1 ]; then
    "$CLANG" -Wall -Wextra -Werror $LINK_FLAGS -I"$INCLUDE" \
        "$ROOT/src/shared/core/tests/harness.c" "$ARCHIVE" -landroid -lmediandk -ldl -lm -llog -lz -o "$OUT/senko-core-c-harness"
    "$CLANG" -Wall -Wextra -Werror $LINK_FLAGS -I"$INCLUDE" \
        "$ROOT/src/shared/core/tests/docs_harness.c" "$ARCHIVE" -landroid -lmediandk -ldl -lm -llog -lz -o "$OUT/senko-core-docs-harness"
fi
if [ -n "${SENKO_CORE_JNI_OUTPUT:-}" ]; then
    [ "$ABI" = arm64-v8a ] || { echo "The app packages arm64-v8a only" >&2; exit 1; }
    mkdir -p "$SENKO_CORE_JNI_OUTPUT/arm64-v8a"
    cp "$OUT/libsenko_core_jni.so" "$SENKO_CORE_JNI_OUTPUT/arm64-v8a/.libsenko_core_jni.so.tmp"
    mv -f "$SENKO_CORE_JNI_OUTPUT/arm64-v8a/.libsenko_core_jni.so.tmp" "$SENKO_CORE_JNI_OUTPUT/arm64-v8a/libsenko_core_jni.so"
fi
echo "$OUT/libsenko_core_jni.so"
