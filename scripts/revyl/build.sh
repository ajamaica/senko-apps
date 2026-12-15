#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
  ios)
    xcodebuild -project src/ios/Senko.xcodeproj -scheme Senko \
      -configuration Debug -sdk iphonesimulator \
      -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath build/revyl-ios ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
      CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES build
    ;;
  android)
    bash src/android/gradlew -p src/android :app:assembleDebug
    ;;
  *) echo 'Expected ios or android' >&2; exit 2 ;;
esac
