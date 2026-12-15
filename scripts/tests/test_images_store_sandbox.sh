#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
test_build="$(mktemp -d "${TMPDIR:-/tmp}/senko-images-store.XXXXXX")"
test_build="$(cd "$test_build" && pwd -P)"
trap 'rm -rf "$test_build"' EXIT

# Compile the production store without the app or Rust engine. The checks use
# valid metadata caches; any attempt to fall back to the engine fails loudly.
xcrun swiftc \
  "$repo_root/src/ios/Images/Core/ImagesStore.swift" \
  "$repo_root/src/ios/Images/Core/ImagesTypes.swift" \
  "$repo_root/src/ios/Images/Core/ImagesDocument.swift" \
  "$repo_root/src/ios/Images/Core/ImagesVectorGeometry.swift" \
  "$repo_root/scripts/tests/ImagesStoreSandboxChecks.swift" \
  -o "$test_build/checks"

mkdir -p "$test_build/ancestor/container"
# Simulate iOS: the granted container is readable, but an ancestor cannot be
# opened for reading. Metadata access/path traversal remain available.
/usr/bin/sandbox-exec -p "(version 1)(allow default)(deny file-read-data (literal \"$test_build/ancestor\"))" \
  "$test_build/checks" "$test_build/ancestor/container"
