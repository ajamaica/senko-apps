#!/bin/sh
# iOS checks for libsenko_core's Sheets bridge, without building the app:
#   1. on the Mac: the Swift wrapper harness, and the SenkoTests/Sheets XCTest classes compiled
#      with the wrapper as module "Senko" (the same trick as scripts/office/test-ios-core.sh);
#   2. in the simulator (SENKO_SIMULATOR, default the "Senko Office Tests" device): the C and
#      Swift harnesses against the archive deps/build_senko_core_ios.sh installs.
# The app itself runs the same XCTest classes in SenkoTests.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
SIMULATOR="${SENKO_SIMULATOR:-F9304AC5-CBD4-4729-BF52-8A4A01CFC263}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin"
INCLUDE="$ROOT/src/shared/core/include"
WRAPPER="$ROOT/src/ios/Office/Sheets/SheetsEngine.swift"
LOCALE="$ROOT/src/ios/Office/Sheets/SheetsLocale.swift"
MODELS="$ROOT/src/ios/Office/Sheets/SheetModels.swift"
HARNESS="$ROOT/src/shared/core/tests/WrapperHarness.swift"
FILE="$ROOT/src/shared/sheets/files/f02-formulas.xlsx"
# Every Apple link of libsenko_core needs these (the app gets them from Xcode): Videos renders with
# wgpu's Metal backend (Foundation brings the Objective-C runtime), and Images (PhotoCraft) uses
# CoreText, Security and iconv.
APPLE_FRAMEWORKS="-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv"
OUT="$CARGO_TARGET_DIR/ios-checks"
mkdir -p "$OUT/cache-mac" "$OUT/cache-sim"

# 1. The Mac, against the debug host library.
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
cargo build --locked --manifest-path "$MANIFEST" -p senko-core
HOST="$CARGO_TARGET_DIR/debug/libsenko_core.a"
xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$OUT/cache-mac" -I "$INCLUDE" \
  "$WRAPPER" "$MODELS" "$HARNESS" "$HOST" $APPLE_FRAMEWORKS -o "$OUT/swift-mac"
"$OUT/swift-mac" "$FILE"
MAC="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer"
cat > "$OUT/main.swift" <<'EOT'
import XCTest
let suite = XCTestSuite(name: "Sheets")
for name in ["SheetsConformanceTests", "SheetsEngineTests"] {
    guard let type = NSClassFromString("Senko.\(name)") as? XCTestCase.Type else { fatalError("No XCTestCase named \(name)") }
    suite.addTest(XCTestSuite(forTestCaseClass: type))
}
suite.run()
exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
EOT
# -D DEBUG as in SenkoTests' Debug build, so the Debug-only test hooks and their tests are in.
# Only the two suites run here are compiled: the other Sheets tests need the app's UI code.
xcrun swiftc -swift-version 6 -D DEBUG -module-name Senko -F "$MAC/Library/Frameworks" -I "$MAC/usr/lib" -L "$MAC/usr/lib" \
  -Xlinker -rpath -Xlinker "$MAC/Library/Frameworks" -Xlinker -rpath -Xlinker "$MAC/usr/lib" \
  -module-cache-path "$OUT/cache-mac" -I "$INCLUDE" "$WRAPPER" "$MODELS" "$LOCALE" \
  "$ROOT"/src/ios/SenkoTests/Sheets/SheetsConformanceTests.swift "$ROOT"/src/ios/SenkoTests/Sheets/SheetsEngineTests.swift \
  "$OUT/main.swift" "$HOST" -framework XCTest $APPLE_FRAMEWORKS -o "$OUT/xctest-mac"
"$OUT/xctest-mac"

# 2. The simulator, against the fast archive the app links by default.
sh "$ROOT/deps/build_senko_core_ios.sh" aarch64-apple-ios-sim
SDK="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
TARGET="arm64-apple-ios${IPHONEOS_DEPLOYMENT_TARGET:-27.0}-simulator"
ARCHIVE="$ROOT/deps/senko-core/iphonesimulator/libsenko_core.a"
"$BIN/clang" -target "$TARGET" -isysroot "$SDK" -std=c11 -Wall -Wextra -Werror -I"$INCLUDE" \
  "$ROOT/src/shared/core/tests/harness.c" "$ARCHIVE" $APPLE_FRAMEWORKS -o "$OUT/c-sim"
"$BIN/swiftc" -sdk "$SDK" -target "$TARGET" -swift-version 6 -parse-as-library -module-cache-path "$OUT/cache-sim" \
  -I "$INCLUDE" "$WRAPPER" "$MODELS" "$HARNESS" "$ARCHIVE" $APPLE_FRAMEWORKS -o "$OUT/swift-sim"
xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null
xcrun simctl spawn "$SIMULATOR" "$OUT/c-sim" "$FILE"
xcrun simctl spawn "$SIMULATOR" "$OUT/swift-sim" "$FILE"
echo "senko-core iOS checks passed"
