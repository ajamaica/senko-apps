#!/bin/bash
set -euo pipefail

# Run production camera geometry, image processing, and OCR tests without iSH.
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
camera_test_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-camera-tests.XXXXXX")"
trap 'rm -rf "$camera_test_dir"' EXIT
mkdir -p "$camera_test_dir/Sources/CameraCore" "$camera_test_dir/Tests/CameraCoreTests"
cp "$repo_dir/src/ios/Views/SenkoCameraDraft.swift" "$repo_dir/src/ios/Views/SenkoCameraImageProcessor.swift" "$camera_test_dir/Sources/CameraCore/"
cp "$repo_dir/src/ios/SenkoTests/CameraTaskTests.swift" "$camera_test_dir/Tests/CameraCoreTests/"
cat > "$camera_test_dir/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "CameraCore", platforms: [.macOS(.v15)], targets: [
    .target(name: "CameraCore"),
    .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"], swiftSettings: [.define("CAMERA_STANDALONE")])
])
PACKAGE
swift test --package-path "$camera_test_dir"
