#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
test_build="$(mktemp -d "${TMPDIR:-/tmp}/senko-file-provider-tests.XXXXXX")"
trap 'rm -rf "$test_build"' EXIT
python3 "$repo_root/scripts/tests/ios-file-provider/run_existing.py" --output "$test_build/results"
