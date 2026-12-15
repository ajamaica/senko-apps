#!/bin/sh
# Optional, slower compatibility check using the recorded package snapshot.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
: "${SENKO_RUNTIME_PACKAGES_ARCHIVE:?Set this to the archive matching runtime/tests/packages.lock.json}"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
cargo build --locked --manifest-path "$MANIFEST" -p senko-runtime --profile fast
python3 "$ROOT/src/shared/core/runtime/tests/check_packages.py" "$CARGO_TARGET_DIR/fast/senko-run" \
    "$SENKO_RUNTIME_PACKAGES_ARCHIVE" "$CARGO_TARGET_DIR/runtime-packages-report"
