#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
cargo test --locked --offline --manifest-path "$MANIFEST" -p senko-decks-engine -p senko-decks-bridge
cargo fmt --all --check --manifest-path "$MANIFEST"
cargo clippy --locked --offline --manifest-path "$MANIFEST" -p senko-decks-engine -p senko-decks-bridge --all-targets -- -D warnings
cargo build --locked --offline --manifest-path "$MANIFEST" -p senko-core --no-default-features --features decks
cc -std=c11 -Wall -Wextra -Werror -I "$ROOT/src/shared/core/include" \
    "$ROOT/scripts/probes/deckcraft/abi.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" \
    -framework CoreFoundation -framework Security -o "$CARGO_TARGET_DIR/deckcraft-abi"
"$CARGO_TARGET_DIR/deckcraft-abi"
python3 "$ROOT/src/shared/core/scripts/licenses.py" --check
