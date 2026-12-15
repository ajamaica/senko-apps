#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/code/bridge/scripts/env.sh"
cargo test --locked --manifest-path "$MANIFEST" -p senko-core -p senko-code-engine -p senko-code-bridge
# The language-server targets need their features: a plain `cargo test -p senko-code-engine`
# skips them (`required-features`), so they are named here.
cargo test --locked --manifest-path "$MANIFEST" -p senko-code-engine --features test-lsp --test lsp
cargo test --locked --manifest-path "$MANIFEST" -p senko-code-engine --features test-lsp --test lsp_apply
cargo test --locked --manifest-path "$MANIFEST" -p senko-code-engine --test lsp_config
cargo test --locked --manifest-path "$MANIFEST" -p senko-code-engine --features test-ssh --test lsp_remote
# The boundary tests that use the bridge's test hooks (`__lsp_hub`, `__unconfigure`): the hooks
# are not in the shipped library, so the feature is named here.
cargo test --locked --manifest-path "$MANIFEST" -p senko-code-bridge --features test-hooks --test boundary
cargo fmt --check --manifest-path "$MANIFEST" -p senko-code-engine -p senko-code-bridge
cargo clippy --locked --no-deps --all-targets --manifest-path "$MANIFEST" -p senko-core -p senko-code-engine -p senko-code-bridge -- -D warnings
cargo clippy --locked --no-deps --all-targets --manifest-path "$MANIFEST" -p senko-code-engine --features test-lsp,test-ssh -- -D warnings
cargo clippy --locked --no-deps --all-targets --manifest-path "$MANIFEST" -p senko-code-bridge --features test-hooks -- -D warnings
cargo build --locked --manifest-path "$MANIFEST" -p senko-core
OUT="$CARGO_TARGET_DIR/code-harness"
rm -rf "$OUT"
mkdir -p "$OUT/root" "$OUT/trash"
printf 'fn main() {}\n' > "$OUT/root/main.rs"
case "$(uname -s)" in
 Darwin) LIBS="-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv -lSystem" ;;
 Linux) LIBS="-ldl -lpthread -lm -lz" ;;
 *) echo "Unsupported host" >&2; exit 1 ;;
esac
# Intentional splitting: platform linker argument list.
${CC:-cc} -std=c11 -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
 "$ROOT/src/shared/core/code/bridge/tests/harness.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" \
 $LIBS -o "$OUT/harness"
"$OUT/harness" "$OUT/root" "$OUT/trash"
