#!/usr/bin/env bash
# Fast local loop for the Office core (src/ios/Office/Core: the senko-docs command
# layer, the document card, the session's atomic save, the Documents folder, and
# the layout, ribbon-fit and shortcut tables): compiles it and the Office XCTest
# cases into one macOS executable and runs them, without senko-core (the command
# layer reaches the Rust core through a protocol). The module is named "Senko" so
# the tests' `@testable import Senko` resolves to these sources. CI runs the same
# tests in the SenkoTests target on the simulator.
#
#   scripts/office/test-ios-core.sh                  # all Office test classes
#   scripts/office/test-ios-core.sh DocsCardTests    # selected classes
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IOS="$ROOT/src/ios"
CORE_DIR="${CORE_DIR:-$IOS/Office/Core}"
TEST_DIR="${TEST_DIR:-$IOS/SenkoTests/Office}"
OUT="${TMPDIR:-/tmp}/senko-office-core-tests"
DEV="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
mkdir -p "$OUT"

if [ $# -gt 0 ]; then
  CLASSES=("$@")
else
  CLASSES=($(grep -ho 'final class [A-Za-z0-9]*: XCTestCase' "$TEST_DIR"/*.swift | awk '{print $3}' | tr -d ':'))
fi

cat > "$OUT/main.swift" <<'EOT'
import XCTest
let suite = XCTestSuite(name: "Office core")
for name in CommandLine.arguments.dropFirst() {
    guard let type = NSClassFromString("Senko.\(name)") as? XCTestCase.Type else {
        fatalError("No XCTestCase named \(name)")
    }
    suite.addTest(XCTestSuite(forTestCaseClass: type))
}
suite.run()
exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
EOT

xcrun swiftc -swift-version 6 -module-name Senko \
  -F "$DEV/Library/Frameworks" -I "$DEV/usr/lib" -L "$DEV/usr/lib" \
  -Xlinker -rpath -Xlinker "$DEV/Library/Frameworks" -Xlinker -rpath -Xlinker "$DEV/usr/lib" \
  -framework XCTest \
  "$OUT/main.swift" "$CORE_DIR"/*.swift "$TEST_DIR"/*.swift \
  "$IOS/SenkoTests/TestSupport_AppLogger.swift" \
  -o "$OUT/runner"

"$OUT/runner" "${CLASSES[@]}"
