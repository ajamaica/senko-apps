#!/usr/bin/env bash
set -euo pipefail

# Exercise the production math pass and AST types without the app or cmark.
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
package_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-markdown-math.XXXXXX")"
trap 'rm -rf "$package_dir"' EXIT
mkdir -p "$package_dir/Tests"
cat > "$package_dir/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SenkoMarkdownMathChecks",
    platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "MathTests", path: "Tests")]
)
SWIFT
for source in MarkdownNodes MarkdownMathExtractor; do
    cp "$repo_dir/src/ios/Agent/Markdown/$source.swift" "$package_dir/Tests/"
done
cp "$repo_dir/src/ios/SenkoTests/MarkdownMathExtractorTests.swift" "$package_dir/Tests/"
swift test --package-path "$package_dir" --jobs 2
