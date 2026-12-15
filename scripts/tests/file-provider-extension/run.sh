#!/bin/bash
# Runs the real FileProviderExtension class on the Mac: no app target can load an extension, so
# this is the only place its queue, cancellation and completion handling can run.
# Everything stays in a scratch folder, which stands in for the App Group.
#   run.sh <scratch folder>           # scratch must not exist or must be empty
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
scratch="${1:?scratch folder}"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd -P)"
package="$scratch/package"
sources="$package/Sources/FileProviderHost"
tests="$package/Tests/FileProviderHostTests"
mkdir -p "$sources" "$tests" "$scratch/home" "$scratch/tmp"
for name in SenkoFilesExtension FileProviderRules FileProviderDisk ProviderFileRecord ProviderDirectoryEnumerator ProviderSyncTrace; do
  cp "$repo_root/src/ios/FileProvider/$name.swift" "$sources/"
done
cp "$repo_root/src/ios/SenkoShell/ExternalFolders/SharedFolderVisibility.swift" "$sources/"
# On a Mac the App Group lookup ignores HOME, so the scratch copies get a scratch container.
# This is the only change to the sources under test. The checks stop if the root still escapes.
python3 - "$sources/ProviderSyncTrace.swift" <<'PYTRACE'
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = 'FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app")'
assert s.count(old) == 1
p.write_text(s.replace(old, '(ProcessInfo.processInfo.environment["FP_HOST_HOME"].map { URL(fileURLWithPath: $0) })'))
PYTRACE
sed -i '' 's/let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app")/let container = ProcessInfo.processInfo.environment["FP_HOST_HOME"].map { URL(fileURLWithPath: $0) }/' "$sources/SenkoFilesExtension.swift"
cp "$repo_root/scripts/tests/file-provider-extension/ExtensionChecks.swift" "$tests/"
cat > "$package/Package.swift" <<'PACKAGE'
// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "FileProviderHost", platforms: [.macOS(.v14)], targets: [
    .target(name: "FileProviderHost"),
    .testTarget(name: "FileProviderHostTests", dependencies: ["FileProviderHost"]),
])
PACKAGE
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift build --build-tests --build-system native --package-path "$package"

run() { # home folder, filter
  TMPDIR="$scratch/tmp/" FP_HOST_HOME="$1" \
    xcrun swift test --skip-build --build-system native --package-path "$package" --filter "$2"
}
run "$scratch/home" 'ExtensionChecks'

# A true "no space left": a small volume, full, under the same class.
image="$scratch/small.dmg"
volume="$scratch/small"
hdiutil create -quiet -size 48m -fs APFS -volname FPSmall "$image"
mkdir -p "$volume"
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$image"
trap 'hdiutil detach -quiet -force "$volume" || true' EXIT
FP_FULL_DISK=1 run "$volume" 'FullDiskChecks'
