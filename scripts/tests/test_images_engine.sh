#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/images/bridge/scripts/env.sh"
if [ "$#" -gt 0 ]; then
    exec cargo "$@" --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine
fi
cargo test --locked --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine
cargo fmt --check --manifest-path "$MANIFEST" -p senko-images-engine
cargo clippy --locked --no-deps --all-targets --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine -- -D warnings
CARGO_NET_OFFLINE=true cargo test --locked --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine
