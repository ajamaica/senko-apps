#!/bin/sh
set -eu
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/deps/.cache/filmcraft-probe-target}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
export RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-4}"
case "$CARGO_BUILD_JOBS:$RAYON_NUM_THREADS" in
    [1-4]:[1-4]) ;;
    *) echo "Jobs and Rayon threads must be 1..4" >&2; exit 1 ;;
esac
unset CRAFT_FONTS_DIR CRAFT_FONTS_REQUIRED
MANIFEST="$ROOT/scripts/probes/filmcraft/Cargo.toml"
cargo test --locked --manifest-path "$MANIFEST"
cargo fmt --check --manifest-path "$MANIFEST"
cargo clippy --locked --all-targets --no-deps --manifest-path "$MANIFEST" -- -D warnings
CARGO_NET_OFFLINE=true cargo test --locked --manifest-path "$MANIFEST"
