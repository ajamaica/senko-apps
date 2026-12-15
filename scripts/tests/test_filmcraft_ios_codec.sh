#!/usr/bin/env bash
# Run the production Swift encoder on an already booted iOS simulator, without
# the app-wide XCTest launcher. Requires Xcode and the selected simulator UDID.
set -euo pipefail
ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
: "${SIMULATOR_UDID:?Set SIMULATOR_UDID to the booted Videos QA simulator}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
. "$ROOT/src/shared/core/scripts/env.sh"
sh "$ROOT/deps/build_senko_core_ios.sh" aarch64-apple-ios-sim
export SDKROOT="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
cache="${FILMCRAFT_TEST_CACHE:-$ROOT/deps/.cache/filmcraft-tests}"
mkdir -p "$cache"
xcrun swiftc -parse-as-library -target arm64-apple-ios27.0-simulator -sdk "$SDKROOT" \
    -I "$ROOT/src/shared/core/include" \
    "$ROOT/src/ios/Videos/Core/VideoSession.swift" \
    "$ROOT/src/ios/Videos/Core/VideoTypes.swift" \
    "$ROOT/src/ios/Videos/Core/VideoTransfer.swift" \
    "$ROOT/src/ios/Videos/Core/VideoNativeEncoder.swift" \
    "$ROOT/src/ios/Videos/Core/VideosWorker.swift" \
    "$ROOT/scripts/tests/filmcraft/SwiftNativeCodec.swift" \
    "$ROOT/deps/senko-core/iphonesimulator/libsenko_core.a" \
    -framework Metal -framework CoreGraphics -framework QuartzCore -framework Foundation \
    -framework CoreFoundation -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv \
    -o "$cache/swift-native-codec-sim"
xcrun simctl spawn --standalone "$SIMULATOR_UDID" "$cache/swift-native-codec-sim"
