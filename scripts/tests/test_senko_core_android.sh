#!/bin/sh
# Android checks for libsenko_core, without building the app: builds both ABIs (x86_64 is a
# link probe), checks the arm64 library's ELF layout, and runs the arm64 C harness on
# SENKO_ANDROID_SERIAL (default emulator-5584). The Kotlin wrapper is tested by the instrumented
# tests in office/sheets (SheetsConformanceTest, SheetsEngineTest), run through Gradle.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.0.12433566}"
SERIAL="${SENKO_ANDROID_SERIAL:-emulator-5584}"
ADB="$ANDROID_HOME/platform-tools/adb"
case "$(uname -s)" in Darwin) HOST_TAG=darwin-x86_64 ;; *) HOST_TAG=linux-x86_64 ;; esac
READELF="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG/bin/llvm-readelf"
# The C harness links only on request, so app builds don't pay for it.
export SENKO_CORE_C_HARNESS=1
# Link Code's JNI shim (the build script's default since Phase 2), so its link and exports stay checked.
export SENKO_CORE_WITH_CODE=1
DEFAULT_PROFILE=fast
. "$ROOT/src/shared/core/scripts/profile.sh"
export SENKO_CORE_PROFILE="$CORE_PROFILE"
sh "$ROOT/deps/build_senko_core_android.sh" x86_64-linux-android
sh "$ROOT/deps/build_senko_core_android.sh" aarch64-linux-android
LIB="$CARGO_TARGET_DIR/aarch64-linux-android/$PROFILE_DIR/libsenko_core_jni.so"
# A build id, and read-only data folded into the executable segment (no separate R segment).
"$READELF" -n "$LIB" | grep -q 'Build ID' || { echo "libsenko_core_jni.so has no build id" >&2; exit 1; }
[ "$("$READELF" -lW "$LIB" | awk '$1 == "LOAD" && $(NF-1) == "R"' | wc -l | tr -d ' ')" = 0 ] \
  || { echo "libsenko_core_jni.so has a separate read-only LOAD segment" >&2; exit 1; }
[ "$("$ADB" -s "$SERIAL" shell getprop ro.product.cpu.abi | tr -d '\r')" = arm64-v8a ] \
  || { echo "$SERIAL is not running or not arm64-v8a" >&2; exit 1; }
REMOTE="/data/local/tmp/senko-core-$$"
trap '"$ADB" -s "$SERIAL" shell rm -rf "$REMOTE" >/dev/null 2>&1 || true' EXIT
"$ADB" -s "$SERIAL" shell mkdir "$REMOTE"
"$ADB" -s "$SERIAL" push "$CARGO_TARGET_DIR/aarch64-linux-android/$PROFILE_DIR/senko-core-c-harness" \
  "$ROOT/src/shared/sheets/files/f02-formulas.xlsx" "$REMOTE/" >/dev/null
"$ADB" -s "$SERIAL" shell "chmod 755 $REMOTE/senko-core-c-harness && $REMOTE/senko-core-c-harness $REMOTE/f02-formulas.xlsx"
echo "senko-core Android checks passed"
