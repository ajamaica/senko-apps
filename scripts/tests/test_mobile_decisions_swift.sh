#!/usr/bin/env bash
set -euo pipefail

# Run the production decision logic and its XCTest cases without booting the app.
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
package_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-decisions.XXXXXX")"
trap 'rm -rf "$package_dir"' EXIT
mkdir -p "$package_dir/Tests"
cat > "$package_dir/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SenkoDecisionChecks",
    platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "DecisionTests", path: "Tests")]
)
SWIFT
cp "$repo_dir/src/ios/Agent/ToolLoopDetector.swift" "$package_dir/Tests/"
cp "$repo_dir/src/ios/Agent/Chat/FileMentionRanking.swift" "$package_dir/Tests/"
cp "$repo_dir/src/ios/Agent/Chat/FileMentionScan.swift" "$package_dir/Tests/"
for source in ToolLoopDetectorTests FileMentionRankingTests FileMentionScanTests TestSupport_AppLogger; do
    cp "$repo_dir/src/ios/SenkoTests/$source.swift" "$package_dir/Tests/"
done
swift test --package-path "$package_dir" --jobs 2
