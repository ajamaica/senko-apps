#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/images/bridge/scripts/env.sh"
cargo test --locked --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine -p senko-images-bridge
cargo fmt --check --manifest-path "$MANIFEST" -p senko-images-engine -p senko-images-bridge
cargo clippy --locked --no-deps --all-targets --manifest-path "$MANIFEST" -p senko-core -p senko-images-engine -p senko-images-bridge -- -D warnings
cargo build --locked --manifest-path "$MANIFEST" -p senko-core
OUT="$CARGO_TARGET_DIR/bridge-harness"
mkdir -p "$OUT"
case "$(uname -s)" in
 Darwin) LIBS="-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv -lSystem" ;;
 Linux) LIBS="-ldl -lpthread -lm" ;;
 *) echo "Unsupported host" >&2; exit 1 ;;
esac
# Intentional splitting: platform linker argument list.
${CC:-cc} -std=c11 -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
 "$ROOT/src/shared/core/images/bridge/tests/harness.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" \
 $LIBS -o "$OUT/harness"
cargo run --quiet --locked --manifest-path "$MANIFEST" -p senko-images-bridge --example fixture -- generate "$OUT/input.png"
"$OUT/harness" "$OUT/input.png" "$OUT/export.png"
cargo run --quiet --locked --manifest-path "$MANIFEST" -p senko-images-bridge --example fixture -- verify "$OUT/export.png"
