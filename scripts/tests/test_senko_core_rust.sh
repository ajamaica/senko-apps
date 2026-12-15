#!/bin/sh
# Rust checks for src/shared/core: every test, formatting, lints, then an offline re-run that
# proves the build needs no network once the cargo cache is warm.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
# Videos' tests share sv_call's one registry, so they run one at a time, as they always have.
# They build with senko-core selected, so Videos is tested with the features the apps link.
test_all() {
    cargo test --locked --workspace --exclude senko-videos --manifest-path "$MANIFEST"
    RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-4}" cargo test --locked -p senko-core -p senko-videos --manifest-path "$MANIFEST" -- --test-threads=1
}
test_all
cargo fmt --all --check --manifest-path "$MANIFEST"
cargo clippy --locked --workspace --all-targets --no-deps --manifest-path "$MANIFEST" -- -D warnings
(export CARGO_NET_OFFLINE=true; test_all)
echo "senko-core Rust checks passed"
