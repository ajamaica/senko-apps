#!/bin/sh
# Runs the Code performance gate (spec §5) on the iOS 27.1 simulator "Senko Code Tests" (iPhone
# Duo) and on an Android emulator on port 5614 (AVD Senko_Code_Tests), against a plain copy of this
# repository's HEAD. Writes one JSON line per scenario to $GATES/perf/<target>.jsonl.
#
# GATES (scratch: project copy, logs, results) defaults to deps/.cache/code-gates in the main
# checkout. Nothing there is committed. Set SKIP_IOS=1 or SKIP_ANDROID=1 to run one target.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
COMMON=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)
MAIN=${COMMON%/.git}
GATES=${GATES:-$MAIN/deps/.cache/code-gates}
SIM_NAME="Senko Code Tests"
AVD=Senko_Code_Tests
PORT=5614
SERIAL=emulator-$PORT
ANDROID_SDK=${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}
SYSTEM_IMAGE=${SYSTEM_IMAGE:-"system-images;android-34;google_apis;arm64-v8a"}
MIN_FREE_GB=25
mkdir -p "$GATES/perf" "$GATES/logs"

free_gb() { df -g "$GATES" | awk 'NR==2 {print $4}'; }
need_disk() {
    if [ "$(free_gb)" -lt $((MIN_FREE_GB + $1)) ]; then
        echo "BLOCKED: $(free_gb) GB free; this step needs $1 GB and must leave $MIN_FREE_GB GB" >&2
        exit 1
    fi
}

# A plain copy of HEAD (no .git), refreshed when HEAD changes.
HEAD_SHA=$(git -C "$ROOT" rev-parse HEAD)
PROJECT="$GATES/project"
if [ "$(cat "$GATES/project.sha" 2>/dev/null || true)" != "$HEAD_SHA" ]; then
    need_disk 2
    rm -rf "$PROJECT"
    mkdir -p "$PROJECT"
    git -C "$ROOT" archive HEAD | tar -x -C "$PROJECT"
    echo "$HEAD_SHA" > "$GATES/project.sha"
fi

# Builds the perf_gate example for one target, fast profile, in the shared target directory.
build() (
    TARGET=$1
    . "$ROOT/src/shared/core/scripts/env.sh"
    case "$TARGET" in
        aarch64-apple-ios-sim)
            export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
            BIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin"
            export SDKROOT="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
            export IPHONEOS_DEPLOYMENT_TARGET=27.0
            export CC="$BIN/clang" AR="$BIN/ar"
            export CARGO_TARGET_AARCH64_APPLE_IOS_SIM_LINKER="$BIN/clang"
            export CFFIXED_USER_HOME="$CARGO_TARGET_DIR/xcode-home"
            mkdir -p "$CFFIXED_USER_HOME"
            ;;
        aarch64-linux-android)
            NDK=${ANDROID_NDK_HOME:-$ANDROID_SDK/ndk/28.0.12433566}
            BIN="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin"
            export CC="$BIN/aarch64-linux-android26-clang" AR="$BIN/llvm-ar"
            export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC"
            ;;
    esac
    cargo build --profile fast --locked --manifest-path "$MANIFEST" \
        -p senko-code-engine --example perf_gate --target "$TARGET" >&2
    echo "$CARGO_TARGET_DIR/$TARGET/fast/examples/perf_gate"
)

run_ios() {
    need_disk 3
    BIN=$(build aarch64-apple-ios-sim)
    UDID=$(xcrun simctl list devices -j | python3 -I -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if runtime.endswith("iOS-27-1"):
        for d in devices:
            if d["name"] == sys.argv[1]:
                print(d["udid"]); raise SystemExit' "$SIM_NAME")
    if [ -z "$UDID" ]; then
        UDID=$(xcrun simctl create "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo \
            com.apple.CoreSimulator.SimRuntime.iOS-27-1)
    fi
    echo "simulator $UDID" >&2
    xcrun simctl bootstatus "$UDID" -b >/dev/null
    trap 'xcrun simctl shutdown "$UDID" 2>/dev/null || true' EXIT
    DATA=$(xcrun simctl getenv "$UDID" HOME)
    WORK="$DATA/tmp/senko-code-gate"
    rm -rf "$WORK"
    mkdir -p "$WORK/scratch"
    # Copy-on-write clones on APFS: the copy costs no disk.
    cp -c -R "$PROJECT" "$WORK/project"
    cp "$BIN" "$WORK/perf_gate"
    xcrun simctl spawn "$UDID" "$WORK/perf_gate" "$WORK/project" "$WORK/scratch" \
        | tee "$GATES/perf/ios-sim.jsonl"
    rm -rf "$WORK"
    xcrun simctl shutdown "$UDID"
    trap - EXIT
}

run_android() {
    need_disk 10
    BIN=$(build aarch64-linux-android)
    ADB="$ANDROID_SDK/platform-tools/adb"
    if [ ! -f "$HOME/.android/avd/$AVD.ini" ]; then
        echo no | "$ANDROID_SDK/cmdline-tools/latest/bin/avdmanager" create avd -n "$AVD" \
            -k "$SYSTEM_IMAGE" -d pixel_7 >&2
        # 4 GB RAM and a 10 GB data partition (the project copy and its tar need about 3 GB).
        CONFIG="$HOME/.android/avd/$AVD.avd/config.ini"
        for SETTING in hw.ramSize=4096 disk.dataPartition.size=10G; do
            KEY=${SETTING%%=*}
            if grep -q "^$KEY=" "$CONFIG"; then
                sed -i '' -e "s/^$KEY=.*/$SETTING/" "$CONFIG"
            else
                echo "$SETTING" >> "$CONFIG"
            fi
        done
    fi
    if ! "$ADB" devices | grep -q "^$SERIAL"; then
        "$ANDROID_SDK/emulator/emulator" -avd "$AVD" -port $PORT -no-window -no-audio \
            -no-snapshot -no-boot-anim > "$GATES/logs/emulator-$PORT.log" 2>&1 &
    fi
    trap '"$ADB" -s $SERIAL emu kill >/dev/null 2>&1 || true' EXIT
    "$ADB" -s $SERIAL wait-for-device
    until [ "$("$ADB" -s $SERIAL shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
        sleep 2
    done
    WORK=/data/local/tmp/senko-code-gate
    "$ADB" -s $SERIAL shell rm -rf $WORK
    "$ADB" -s $SERIAL shell mkdir -p $WORK/scratch $WORK/project
    # One tar file, extracted on the device: adb push can't create the repository's symlinks,
    # and a tar stream through exec-in stalls.
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$PROJECT" -cf "$GATES/project.tar" .
    "$ADB" -s $SERIAL push "$GATES/project.tar" $WORK/project.tar >/dev/null
    rm -f "$GATES/project.tar"
    "$ADB" -s $SERIAL shell "tar -xf $WORK/project.tar -C $WORK/project && rm $WORK/project.tar"
    "$ADB" -s $SERIAL push "$BIN" $WORK/perf_gate >/dev/null
    "$ADB" -s $SERIAL shell chmod 755 $WORK/perf_gate
    "$ADB" -s $SERIAL shell $WORK/perf_gate $WORK/project $WORK/scratch \
        | tr -d '\r' | tee "$GATES/perf/android-emu.jsonl"
    "$ADB" -s $SERIAL shell rm -rf $WORK
    "$ADB" -s $SERIAL emu kill >/dev/null
    trap - EXIT
}

[ "${SKIP_IOS:-0}" = 1 ] || run_ios
[ "${SKIP_ANDROID:-0}" = 1 ] || run_android
