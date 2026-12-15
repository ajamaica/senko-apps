#!/usr/bin/env bash
set -euo pipefail
# Never use connectedAndroidTest for this suite: its teardown may uninstall
# the target app. Require an explicitly selected disposable emulator instead.
serial="${1:-}"
if [[ "$serial" != emulator-* ]]; then
    echo 'Usage: scripts/test_android_widgets.sh emulator-5554 (disposable emulator only)' >&2
    exit 2
fi
if [[ "$(adb -s "$serial" shell getprop ro.kernel.qemu | tr -d '\r')" != 1 ]]; then
    echo 'Refusing to run: target is not an Android emulator.' >&2
    exit 2
fi
project_root="$(cd "$(dirname "$0")/.." && pwd)"
"$project_root/src/android/gradlew" -p "$project_root/src/android" \
    :app:testDebugUnitTest --tests '*AgentRunJournalTest' :app:assembleDebug :app:assembleDebugAndroidTest
adb -s "$serial" install -r "$project_root/src/android/app/build/outputs/apk/debug/app-debug.apk"
adb -s "$serial" install -r "$project_root/src/android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
result_file="$(mktemp)"
trap 'rm -f "$result_file"' EXIT
adb -s "$serial" shell am instrument -w \
    -e class com.usesenko.app.widget.SenkoWidgetTest,com.usesenko.app.widget.LongTaskCancellationTest \
    com.usesenko.app.test/androidx.test.runner.AndroidJUnitRunner | tee "$result_file"
# am instrument can exit zero even when assertions fail.
grep -q 'OK (3 tests)' "$result_file"
