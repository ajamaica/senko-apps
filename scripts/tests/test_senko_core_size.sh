#!/bin/sh
# Measures what Sheets, Docs and Code each add to each shipping slice of libsenko_core and checks
# Sheets and Docs against src/shared/core/size-budget.json (design §10). Videos, Images and
# Presentations are linked in every measurement. Each engine is measured on top of the ones before
# it (Sheets, then Docs, then Code), so the crates they share count for the earlier one:
#   ios-arm64          a minimal iOS executable linked with the device archive, -dead_strip and
#                      stripped, that references every Videos and Images entry point and ss_call,
#                      minus the same executable without ss_call (Sheets); the executable that
#                      also references wd_call, minus the one with ss_call (Docs); and the one
#                      that also references se_call, minus the one with ss_call and wd_call (Code);
#   android-arm64-v8a  the same steps with JNI shims: the link with every shim but docs_jni.c and
#                      code_jni.c, minus the one also without sheets_jni.c (Sheets); the link
#                      without code_jni.c, minus the one without docs_jni.c and code_jni.c (Docs);
#                      and the link with every shim and code_jni.c, minus the link without
#                      code_jni.c (Code). The build script links code_jni.c (its CODE_SHIM)
#                      unless SENKO_CORE_WITH_CODE=0; this script reads SHIMS without it and
#                      always links it in itself, so the measurement doesn't depend on the flag.
# Each slice's total (all of libsenko_core, Code included) is printed too: the iOS executable
# minus an empty one, and the stripped .so with every shim. Docs is checked against
# docsBudgetBytes. Code has no budget yet: its numbers are printed and recorded, never checked.
# codeLaterBytes is what Code's later git phase would add: src/shared/core/code/probe (git2 with
# vendored libgit2 and OpenSSL, and russh), which this script builds with the release profile as
# a staticlib for both slices. It is the link that references the probe's clone-and-push and SSH
# exec entry points, minus the link that references only its standard-library baseline, so the
# probe's own copy of std is not counted (crates it shares with libsenko_core still are). The probe
# is never linked into the apps. It is built last: if its build fails, every other number is still
# printed and codeLaterBytes is reported as not measured (and left as it is in the budget file).
# Run both device build scripts with SENKO_CORE_PROFILE=release first:
#   SENKO_CORE_PROFILE=release sh deps/build_senko_core_ios.sh aarch64-apple-ios
#   SENKO_CORE_PROFILE=release sh deps/build_senko_core_android.sh aarch64-linux-android
# SENKO_WRITE_SIZE=1 records the measurements in the budget file.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/28.0.12433566}"
XBIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin"
SDK="$DEVELOPER_DIR/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
NBIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin"
INCLUDE="$ROOT/src/shared/core/include"
# Read Cargo's release artifact, not the installed archive that a Debug build can replace.
ARCHIVE="$CARGO_TARGET_DIR/aarch64-apple-ios/release/libsenko_core.a"
ANDROID_OUT="$CARGO_TARGET_DIR/aarch64-linux-android/release"
for input in "$ARCHIVE" "$ANDROID_OUT/libsenko_core.a"; do
    [ -f "$input" ] || { echo "Missing $input: build both slices first (see the header)" >&2; exit 1; }
done
# Every Apple link of libsenko_core needs these (the app gets them from Xcode): Videos renders with
# wgpu's Metal backend (Foundation brings the Objective-C runtime), and Images (PhotoCraft) uses
# CoreText, Security and iconv.
APPLE_FRAMEWORKS="-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv"
OUT="$CARGO_TARGET_DIR/size"
mkdir -p "$OUT"

# A caller of the size probe's git and SSH entry points, and one of its standard-library baseline.
PROBE_DECLS='int senko_code_probe_git(const char *, const char *, const char *, const char *, const char *);\nint senko_code_probe_ssh(const char *, const char *, const char *, const char *);\nint senko_code_probe_baseline(const char *, const char *);\n'
printf "$PROBE_DECLS"'void *volatile keep[] = {(void *)senko_code_probe_git, (void *)senko_code_probe_ssh};\nint main(void) { return keep[0] == 0; }\n' > "$OUT/probe_later.c"
printf "$PROBE_DECLS"'void *volatile keep[] = {(void *)senko_code_probe_baseline};\nint main(void) { return keep[0] == 0; }\n' > "$OUT/probe_base.c"

# iOS: what the app's dead-stripping link keeps.
# Every other engine's entry point the app uses, in every executable; Sheets adds ss_call, Docs
# wd_call and Code se_call.
OTHERS='(void *)sv_call, (void *)sv_transfer_new, (void *)sv_transfer_cancel, (void *)sv_transfer_done, (void *)sv_transfer_total, (void *)sv_transfer_update, (void *)sv_transfer_release, (void *)si_call, (void *)sd_call'
HEADERS='#include "senko_videos.h"\n#include "senko_images.h"\n#include "senko_decks.h"\n#include "senko_sheets.h"\n#include "senko_docs.h"\n#include "senko_code.h"\n'
printf "$HEADERS"'void *volatile keep[] = {%s, (void *)ss_call, (void *)wd_call, (void *)se_call};\nint main(void) { return keep[0] == 0; }\n' "$OTHERS" > "$OUT/all.c"
printf "$HEADERS"'void *volatile keep[] = {%s, (void *)ss_call, (void *)wd_call};\nint main(void) { return keep[0] == 0; }\n' "$OTHERS" > "$OUT/no_code.c"
printf "$HEADERS"'void *volatile keep[] = {%s, (void *)ss_call};\nint main(void) { return keep[0] == 0; }\n' "$OTHERS" > "$OUT/no_docs.c"
printf "$HEADERS"'void *volatile keep[] = {%s};\nint main(void) { return keep[0] == 0; }\n' "$OTHERS" > "$OUT/others.c"
printf 'int main(void) { return 0; }\n' > "$OUT/empty.c"
for name in all others no_docs no_code empty; do
    library="$ARCHIVE $APPLE_FRAMEWORKS"
    [ "$name" = empty ] && library=
    "$XBIN/clang" -target arm64-apple-ios27.0 -isysroot "$SDK" -Os -I"$INCLUDE" "$OUT/$name.c" \
        $library -Wl,-dead_strip -o "$OUT/ios-$name"
    "$XBIN/strip" "$OUT/ios-$name"
done
size() { stat -f%z "$1"; }
IOS_SHEETS=$(( $(size "$OUT/ios-no_docs") - $(size "$OUT/ios-others") ))
IOS_DOCS=$(( $(size "$OUT/ios-no_code") - $(size "$OUT/ios-no_docs") ))
IOS_CODE=$(( $(size "$OUT/ios-all") - $(size "$OUT/ios-no_code") ))
IOS_TOTAL=$(( $(size "$OUT/ios-all") - $(size "$OUT/ios-empty") ))

# Android: the .so linked as the build script links it (its flags and shims, plus Code's), against
# the same link without one engine's shim.
BUILD="$ROOT/deps/build_senko_core_android.sh"
LINK_FLAGS=$(sed -n 's/^LINK_FLAGS="\(.*\)"$/\1/p' "$BUILD")
SHIMS=$(sed -n 's/^SHIMS="\(.*\)"$/\1/p' "$BUILD" | sed "s|\$ROOT|$ROOT|g")
CODE_SHIM=$(sed -n 's/^CODE_SHIM="\(.*\)"$/\1/p' "$BUILD" | sed "s|\$ROOT|$ROOT|g")
[ -n "$CODE_SHIM" ] || { echo "CODE_SHIM not found in $BUILD" >&2; exit 1; }
# SHIMS in the build script never lists Code's shim (it is added from CODE_SHIM); it is always measured here.
SHIMS="$SHIMS $CODE_SHIM"
# link <name> <shim file>...: links those shims with the archive, and prints the stripped size.
link() {
    name=$1
    shift
    # $LINK_FLAGS and $@ are split on purpose; the repository path has no spaces.
    "$NBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,--no-undefined -Wl,--exclude-libs,ALL $LINK_FLAGS \
        -I"$INCLUDE" "$@" "$ANDROID_OUT/libsenko_core.a" \
        -landroid -lmediandk -ldl -lm -llog -lz -o "$OUT/lib$name.so"
    "$NBIN/llvm-strip" --strip-unneeded "$OUT/lib$name.so"
    size "$OUT/lib$name.so"
}
# without <name> <shim file>...: links every shim but those, and prints the stripped size.
without() {
    name=$1
    shift
    rest=$SHIMS
    for shim in "$@"; do
        cut=$(printf '%s\n' $rest | grep -v "/$shim\$" | tr '\n' ' ')
        [ -n "$LINK_FLAGS" ] && [ "$cut" != "$(printf '%s\n' $rest | tr '\n' ' ')" ] \
            || { echo "LINK_FLAGS or SHIMS (with $shim) not found in $BUILD" >&2; exit 1; }
        rest=$cut
    done
    # $rest is split on purpose; the repository path has no spaces.
    link "no_$name" $rest
}
# As on iOS: Sheets is measured without Docs or Code, Docs without Code, and Code on top of
# everything else.
NO_CODE=$(without code code_jni.c)
NO_CODE_OR_DOCS=$(without code_or_docs code_jni.c docs_jni.c)
NO_CODE_DOCS_OR_SHEETS=$(without code_docs_or_sheets code_jni.c docs_jni.c sheets_jni.c)
ANDROID_TOTAL=$(link with_code $SHIMS)
ANDROID_SHEETS=$(( NO_CODE_OR_DOCS - NO_CODE_DOCS_OR_SHEETS ))
ANDROID_DOCS=$(( NO_CODE - NO_CODE_OR_DOCS ))
ANDROID_CODE=$(( ANDROID_TOTAL - NO_CODE ))

# Last, the size probe for Code's later git phase, built like libsenko_core (release profile) for
# both device slices. It has its own workspace and Cargo.lock. A failure here only leaves
# codeLaterBytes unmeasured (-1): every other number is already in hand.
PROBE="$ROOT/src/shared/core/code/probe/Cargo.toml"
PROBE_IOS="$CARGO_TARGET_DIR/aarch64-apple-ios/release/libsenko_code_probe.a"
PROBE_ANDROID="$CARGO_TARGET_DIR/aarch64-linux-android/release/libsenko_code_probe.a"
# measure_probe: sets IOS_LATER and ANDROID_LATER, or returns non-zero. set -e does not apply
# inside a function run as an `if` condition, so every step checks its own status.
measure_probe() {
    SDKROOT="$SDK" IPHONEOS_DEPLOYMENT_TARGET=27.0 CC_aarch64_apple_ios="$XBIN/clang" AR_aarch64_apple_ios="$XBIN/ar" \
        CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$XBIN/clang" \
        cargo build --release --locked --manifest-path "$PROBE" --target aarch64-apple-ios || return 1
    # CPPFLAGS: the vendored OpenSSL's getentropy reference at API 26, as in build_senko_core_android.sh.
    CPPFLAGS="-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__" \
    CC_aarch64_linux_android="$NBIN/aarch64-linux-android26-clang" AR_aarch64_linux_android="$NBIN/llvm-ar" \
    RANLIB_aarch64_linux_android="$NBIN/llvm-ranlib" \
        CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$NBIN/aarch64-linux-android26-clang" \
        cargo build --release --locked --manifest-path "$PROBE" --target aarch64-linux-android || return 1
    # libgit2 links Security, CoreFoundation and iconv on Apple (libgit2-sys); zlib is the system one.
    for name in probe_later probe_base; do
        "$XBIN/clang" -target arm64-apple-ios27.0 -isysroot "$SDK" -Os "$OUT/$name.c" "$PROBE_IOS" \
            -framework Security -framework CoreFoundation -liconv -lz -Wl,-dead_strip -o "$OUT/ios-$name" || return 1
        "$XBIN/strip" "$OUT/ios-$name" || return 1
    done
    # The probe as a shared library with the same flags: its caller's keep[] is exported, so
    # --gc-sections keeps what it references.
    for name in probe_later probe_base; do
        "$NBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,--no-undefined -Wl,--exclude-libs,ALL $LINK_FLAGS \
            "$OUT/$name.c" "$PROBE_ANDROID" -ldl -lm -llog -lz -o "$OUT/lib$name.so" || return 1
        "$NBIN/llvm-strip" --strip-unneeded "$OUT/lib$name.so" || return 1
    done
    IOS_LATER=$(( $(size "$OUT/ios-probe_later") - $(size "$OUT/ios-probe_base") ))
    ANDROID_LATER=$(( $(size "$OUT/libprobe_later.so") - $(size "$OUT/libprobe_base.so") ))
}
if ! measure_probe; then
    echo "Code's later git phase (src/shared/core/code/probe) did not build or link; codeLaterBytes is not measured. The numbers below are complete otherwise." >&2
    IOS_LATER=-1
    ANDROID_LATER=-1
fi

python3 - "$ROOT/src/shared/core/size-budget.json" "$IOS_SHEETS" "$IOS_DOCS" "$IOS_CODE" "$IOS_LATER" "$IOS_TOTAL" \
    "$ANDROID_SHEETS" "$ANDROID_DOCS" "$ANDROID_CODE" "$ANDROID_LATER" "$ANDROID_TOTAL" <<'PY'
import json, os, sys
path = sys.argv[1]
values = list(map(int, sys.argv[2:]))
budget = json.load(open(path))
measured = {"ios-arm64": tuple(values[:5]), "android-arm64-v8a": tuple(values[5:])}
if os.environ.get("SENKO_WRITE_SIZE"):
    for name, (sheets, docs, code, later, total) in measured.items():
        budget["slices"][name]["sheetsBytes"] = sheets
        budget["slices"][name]["docsBytes"] = docs
        budget["slices"][name]["codeBytes"] = code
        if later >= 0:
            budget["slices"][name]["codeLaterBytes"] = later
        budget["slices"][name]["totalBytes"] = total
    with open(path, "w") as f:
        f.write(json.dumps(budget, indent=2, ensure_ascii=False) + "\n")
over = []
for name, (sheets, docs, code, later, total) in measured.items():
    limit = budget["slices"][name]["budgetBytes"]
    docs_limit = budget["slices"][name]["docsBudgetBytes"]
    print(f"{name}: Sheets {sheets} bytes ({sheets / 1048576:.2f} MiB), budget {limit / 1048576:.2f} MiB;"
          f" Docs {docs} bytes ({docs / 1048576:.2f} MiB), budget {docs_limit / 1048576:.2f} MiB;"
          f" Code {code} bytes ({code / 1048576:.2f} MiB), no budget;"
          + (f" Code's later git phase (probe) {later} bytes ({later / 1048576:.2f} MiB), no budget;"
             if later >= 0 else " Code's later git phase (probe) not measured: its build failed;")
          + f" libsenko_core total {total} bytes ({total / 1048576:.2f} MiB)")
    if sheets > limit:
        over.append(f"{name} (Sheets)")
    if docs > docs_limit:
        over.append(f"{name} (Docs)")
if over:
    sys.exit("Over budget: " + ", ".join(over))
PY
