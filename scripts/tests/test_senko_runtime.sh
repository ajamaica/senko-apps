#!/bin/sh
# Shared runtime, C boundary, and Swift process integration checks.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
# Cargo resolves the shared workspace even though the runtime uses only a small subset of its dependencies.
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
RUNTIME="$ROOT/src/shared/core/runtime"
cargo fmt --manifest-path "$MANIFEST" -p senko-runtime -p senko-runtime-bridge --check
cargo test --locked --manifest-path "$MANIFEST" -p senko-runtime -p senko-runtime-bridge
cargo clippy --locked --manifest-path "$MANIFEST" -p senko-runtime -p senko-runtime-bridge --all-targets -- -D warnings
cargo build --locked --manifest-path "$MANIFEST" -p senko-runtime --bin senko-run
python3 "$RUNTIME/tests/check_elf.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures"
python3 "$RUNTIME/tests/check_float.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures"
python3 "$RUNTIME/tests/check_vectors.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures"
python3 "$RUNTIME/tests/check_simd.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures"
# Instruction-word fuzzing compares with SENKO_RUNTIME_QEMU/SENKO_RUNTIME_REFERENCE_JSON when available.
python3 "$RUNTIME/tests/check_fuzz.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures/fuzz"
SENKO_RUNTIME_FUZZ_KIND=memory python3 "$RUNTIME/tests/check_fuzz.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures/fuzz-memory"
python3 "$RUNTIME/tests/check_saturation.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures"
python3 "$RUNTIME/tests/check_large_elf.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures/large-elf"
python3 "$RUNTIME/tests/check_alpine.py" "$CARGO_TARGET_DIR/debug/senko-run" "$CARGO_TARGET_DIR/runtime-fixtures/alpine"
python3 "$RUNTIME/compat/test_run.py"
# A host shell smoke run verifies the harness; it is not a Linux compatibility baseline.
python3 "$RUNTIME/compat/run.py" --label host-shell-smoke --rootfs-id host \
    --group shell --report "$CARGO_TARGET_DIR/runtime-fixtures/host-shell.json"

# Link the actual C boundary without compiling unrelated document engines.
cargo build --locked --manifest-path "$MANIFEST" -p senko-core --no-default-features --features runtime
"${CC:-cc}" -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
    "$RUNTIME/tests/bridge.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" -lpthread -ldl -lm \
    -o "$CARGO_TARGET_DIR/runtime-fixtures/runtime-bridge-test"
python3 "$RUNTIME/tests/check_terminal.py" "$CARGO_TARGET_DIR/debug/senko-run" \
    "$CARGO_TARGET_DIR/runtime-fixtures/terminal" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-bridge-test"

"${CC:-cc}" -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
    "$RUNTIME/tests/bridge_store.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" -lpthread -ldl -lm \
    -o "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test"
python3 "$RUNTIME/tests/check_store.py" "$CARGO_TARGET_DIR/debug/senko-run" \
    "$CARGO_TARGET_DIR/runtime-fixtures/store" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test"
PYTHONPATH="$RUNTIME/tests" python3 "$ROOT/scripts/tests/test_senko_core_large_store.py" "$CARGO_TARGET_DIR/debug/senko-run"
python3 "$RUNTIME/tests/check_seed.py" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test"
python3 "$RUNTIME/tests/check_bootstrap.py" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test" \
    "$CARGO_TARGET_DIR/runtime-fixtures/bootstrap"
python3 "$RUNTIME/tests/check_legacy.py" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test" \
    "$CARGO_TARGET_DIR/runtime-fixtures/legacy"
python3 "$RUNTIME/tests/check_mounts.py" "$CARGO_TARGET_DIR/debug/senko-run" \
    "$CARGO_TARGET_DIR/runtime-fixtures/runtime-store-test" "$CARGO_TARGET_DIR/runtime-fixtures/mounts"
"${CC:-cc}" -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
    "$RUNTIME/tests/bridge_native.c" "$CARGO_TARGET_DIR/debug/libsenko_core.a" -lpthread -ldl -lm \
    -o "$CARGO_TARGET_DIR/runtime-fixtures/runtime-native-test"
python3 "$RUNTIME/tests/check_native.py" "$CARGO_TARGET_DIR/runtime-fixtures/runtime-native-test" \
    "$CARGO_TARGET_DIR/runtime-fixtures/native"

python3 "$RUNTIME/tests/check_swift_process.py" "$CARGO_TARGET_DIR/debug/libsenko_core.a" \
    "$CARGO_TARGET_DIR/runtime-fixtures/swift-process"

python3 "$RUNTIME/tests/check_swift_coordinator.py" "$CARGO_TARGET_DIR/debug/libsenko_core.a" \
    "$CARGO_TARGET_DIR/runtime-fixtures/swift-coordinator"
