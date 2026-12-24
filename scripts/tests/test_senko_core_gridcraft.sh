#!/bin/sh
# Runs GridCraft's own tests for the eleven crates senko-core links, at the pinned commit with
# Senko's patch set applied (the build senko-core uses), with Senko's toolchain. The patched tree
# is prepared under deps/.cache/gridcraft-patched and tested there with GridCraft's own lock file.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
REV=$(sed -n 's/^pub const GRIDCRAFT_REV: &str = "\([0-9a-f]*\)";$/\1/p' "$ROOT/src/shared/core/sheets/engine/src/lib.rs")
SRC="$ROOT/deps/.cache/gridcraft-patched"
PATCHES=$(ls "$ROOT/src/shared/core/patches/gridcraft/"*.patch 2>/dev/null | wc -l | tr -d ' ')
LOG="$CARGO_TARGET_DIR/gridcraft-tests.log"
# No debug info: the suite's target directory is several GB with it, and disk is tight.
CARGO_PROFILE_DEV_DEBUG=0 CARGO_TARGET_DIR="$CARGO_TARGET_DIR/gridcraft" cargo test --locked --manifest-path "$SRC/Cargo.toml" \
  -p gridcraft-core -p gridcraft-numfmt -p gridcraft-formula -p gridcraft-functions -p gridcraft-model \
  -p gridcraft-calc -p gridcraft-xlsx -p gridcraft-chart -p gridcraft-pdf -p gridcraft-math -p gridcraft-engine > "$LOG" 2>&1 || {
  tail -40 "$LOG" >&2; echo "GridCraft's tests failed; the full log is $LOG" >&2; exit 1; }
awk -v rev="$REV" -v n="$PATCHES" '/^test result:/ { p += $4; f += $6; i += $8 }
  END { printf "GridCraft at %s with %d Senko patches: %d passed, %d failed, %d ignored\n", rev, n, p, f, i; exit (f > 0 || p == 0) }' "$LOG"
