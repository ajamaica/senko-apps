#!/bin/sh
# Build the production Decks surface in a separate QA bundle. It does not replace Senko.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SDK="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
SWIFT="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
OUT="$ROOT/build/deckcraft-qa"
APP="$OUT/DeckQA.app"
mkdir -p "$APP"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
cargo build --locked --manifest-path "$MANIFEST" -p senko-core --no-default-features --features decks --target aarch64-apple-ios-sim
# Use the real palette, without bringing in Home's unrelated screens and services.
python3 - "$ROOT" "$OUT" <<'PY'
from pathlib import Path
import sys,plistlib
root,out=map(Path,sys.argv[1:])
source=(root/'src/ios/Views/SenkoHome.swift').read_text()
(out/'Palette.swift').write_text(source[:source.index('/// Shared page treatment')])
info={'CFBundleIdentifier':'com.usesenko.deckcraft.qa','CFBundleName':'DeckQA','CFBundleDisplayName':'Decks QA','CFBundleExecutable':'DeckQA','CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'1.0','MinimumOSVersion':'27.0','UIDeviceFamily':[1,2],'UILaunchScreen':{},'CFBundleURLTypes':[{'CFBundleURLSchemes':['deckqa']}],'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight']}
(out/'DeckQA.app/Info.plist').write_bytes(plistlib.dumps(info))
PY
"$SWIFT" -swift-version 6 -parse-as-library -target arm64-apple-ios27.0-simulator -sdk "$SDK" \
    -I "$ROOT/src/shared/core/include" "$OUT/Palette.swift" \
    "$ROOT"/src/ios/Decks/Core/*.swift "$ROOT/src/ios/Decks/DeckModel.swift" \
    "$ROOT"/src/ios/Decks/UI/*.swift "$ROOT/scripts/probes/deckcraft/DeckQAApp.swift" "$ROOT/scripts/probes/deckcraft/DeckWorkerProof.swift" \
    "$CARGO_TARGET_DIR/aarch64-apple-ios-sim/debug/libsenko_core.a" \
    -framework UIKit -framework SwiftUI -o "$APP/DeckQA"
codesign --force --sign - "$APP" >/dev/null
printf '%s\n' "$APP"
