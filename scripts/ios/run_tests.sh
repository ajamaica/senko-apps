#!/bin/sh
# Runs chosen iOS tests on one simulator and prints a short result.
#
#   scripts/ios/run_tests.sh <simulator name or UDID> [test ...]
#
# A test is a class (ChatStoreTests), Target/Class or Target/Class/testName; a bare class
# is taken from SenkoTests. With no tests, all of SenkoTests runs.
#
# It always passes -collect-test-diagnostics never. Without it, xcodebuild asks the
# simulator for a sysdiagnose after the tests and, when the simulator does not answer,
# waits 600 seconds before it exits ("Failure collecting diagnostics from simulator: Timed
# out after 600.0 seconds"). The results are complete before that wait starts.
#
# SENKO_TEST_ACTION        test (default), build-for-testing or test-without-building
# SENKO_TEST_DERIVED_DATA  default build/DerivedData
# SENKO_TEST_LOG           default build/logs/ios-tests-<time>.log (the full xcodebuild output)
# Anything after "--" is passed to xcodebuild unchanged.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
[ "$#" -ge 1 ] || { sed -n '2,8p' "$0" | cut -c3- >&2; exit 2; }
SIMULATOR=$1
shift
case "$SIMULATOR" in
    [0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]-*) DESTINATION="platform=iOS Simulator,id=$SIMULATOR" ;;
    *) DESTINATION="platform=iOS Simulator,name=$SIMULATOR" ;;
esac
ACTION=${SENKO_TEST_ACTION:-test}
DERIVED=${SENKO_TEST_DERIVED_DATA:-$ROOT/build/DerivedData}
LOG=${SENKO_TEST_LOG:-$ROOT/build/logs/ios-tests-$(date +%Y%m%d-%H%M%S).log}
mkdir -p "$(dirname -- "$LOG")"

set -- "$@" --END--
ONLY=0
while [ "$1" != --END-- ] && [ "$1" != -- ]; do
    case "$1" in
        */*) set -- "$@" "-only-testing:$1" ;;
        *) set -- "$@" "-only-testing:SenkoTests/$1" ;;
    esac
    ONLY=1
    shift
done
if [ "$1" = -- ]; then
    shift
    while [ "$1" != --END-- ]; do set -- "$@" "$1"; shift; done
fi
shift
[ "$ONLY" = 1 ] || set -- -only-testing:SenkoTests "$@"

STATUS=0
xcodebuild "$ACTION" -project "$ROOT/src/ios/Senko.xcodeproj" -scheme Senko \
    -destination "$DESTINATION" -derivedDataPath "$DERIVED" \
    -parallel-testing-enabled NO -collect-test-diagnostics never \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    "$@" > "$LOG" 2>&1 || STATUS=$?

# Compile errors, failed tests and the totals; the full output is in the log.
grep -E "(^|[^a-z])error: |^Test Case .* failed|^Testing failed|^\*\* [A-Z ]+ \*\*" "$LOG" | sort -u | cut -c1-400 | head -60 || true
grep -E "^[[:space:]]*Executed [0-9]+ tests?" "$LOG" | tail -1 || true
echo "xcodebuild $ACTION exited $STATUS; log: $LOG"
exit "$STATUS"
