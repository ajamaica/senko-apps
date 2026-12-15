#!/bin/bash
set -euo pipefail

# Use a dedicated, booted iPhone simulator. Adds one fixture to its photo library.
# Requires Xcode and xcodegen. The harness uses the production camera sources;
# only the surrounding app, palette, button style, and attachment type are stand-ins.
device_id="${1:?Usage: bash scripts/tests/test_camera_ui.sh BOOTED_SIMULATOR_UDID}"
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
camera_ui_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-camera-ui.XXXXXX")"
cp -R "$repo_dir/scripts/tests/camera-ui/App" "$repo_dir/scripts/tests/camera-ui/Tests" "$camera_ui_dir/"
cp "$repo_dir/scripts/tests/camera-ui/project.yml" "$camera_ui_dir/"
cp "$repo_dir/src/ios/Views/SenkoCameraTaskView.swift" "$repo_dir/src/ios/Views/SenkoCameraCapture.swift" "$repo_dir/src/ios/Views/SenkoCameraLiveText.swift" "$repo_dir/src/ios/Views/SenkoCameraARMeasure.swift" "$repo_dir/src/ios/Views/SenkoCameraDraft.swift" "$repo_dir/src/ios/Views/SenkoCameraImageProcessor.swift" "$camera_ui_dir/App/"
cp "$repo_dir/src/ios/Resources/IdentityFonts/manrope_regular.ttf" "$repo_dir/src/ios/Resources/IdentityFonts/manrope_medium.ttf" "$camera_ui_dir/App/"
mkdir "$camera_ui_dir/App/Assets.xcassets"
cp -R "$repo_dir/src/ios/Assets.xcassets/SenkoMark.imageset" "$camera_ui_dir/App/Assets.xcassets/"
xcrun simctl addmedia "$device_id" "$repo_dir/scripts/tests/camera-ui/flyer.jpg"
xcodegen generate --spec "$camera_ui_dir/project.yml"
xcodebuild -project "$camera_ui_dir/CameraHarness.xcodeproj" -scheme CameraHarness \
    -destination "platform=iOS Simulator,id=$device_id" -derivedDataPath "$camera_ui_dir/build" \
    -resultBundlePath "$camera_ui_dir/results.xcresult" test
