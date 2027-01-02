#!/bin/sh
# Host JNI for Android JVM tests: the production Rust archive, model-option and terminal engines.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
: "${JAVA_HOME:?Set JAVA_HOME to the host JDK}"
: "${SENKO_SKILL_HOST_OUTPUT:?Set the host JNI output directory}"
HOST_TARGET="host-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m | tr '[:upper:]' '[:lower:]')"
KEY=
if [ "${SENKO_CORE_SHARED:-1}" != 0 ] && [ -f "$ROOT/scripts/ci/native_cache.py" ] && [ -f "$ROOT/src/shared/core/Cargo.toml" ]; then
    KEY=$(python3 "$ROOT/scripts/ci/native_cache.py" --root "$ROOT" core-key \
        --platform host-skill --target "$HOST_TARGET" --profile dev)
fi
ARCHIVE=$(core_prebuilt_find "$KEY")
BUILT=0
if [ -n "$ARCHIVE" ]; then
    echo "Reusing the built host skill-archive core $KEY" >&2
else
    # The workspace has path dependencies on the patched engines; cargo reads them even when unused.
    sh "$ROOT/deps/prepare_gridcraft_patched.sh"
    sh "$ROOT/deps/prepare_wordcraft_patched.sh"
    cargo build --locked --manifest-path "$MANIFEST" -p senko-core --no-default-features --features skill-archive,model-options,terminal
    ARCHIVE="$CARGO_TARGET_DIR/debug/libsenko_core.a"
    BUILT=1
fi
if [ "$BUILT" = 1 ]; then core_prebuilt_store "$KEY" "$ARCHIVE"; fi
mkdir -p "$SENKO_SKILL_HOST_OUTPUT"
case "$(uname -s)" in
    Darwin) JNI_OS=darwin; EXT=dylib; PLATFORM_FLAGS='-framework Security -framework CoreFoundation' ;;
    Linux) JNI_OS=linux; EXT=so; PLATFORM_FLAGS='-ldl -lpthread -lm' ;;
    *) echo "Unsupported host for native skill archive tests" >&2; exit 1 ;;
esac
"${CC:-cc}" -shared -fPIC -Wall -Wextra -Werror \
    -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/$JNI_OS" -I"$ROOT/src/shared/core/include" \
    "$ROOT/src/android/app/src/main/cpp/skill_archive_jni.c" "$ROOT/src/android/app/src/main/cpp/model_options_jni.c" \
    "$ROOT/src/android/app/src/main/cpp/terminal_jni.c" "$ARCHIVE" \
    $PLATFORM_FLAGS -o "$SENKO_SKILL_HOST_OUTPUT/libsenko_core_jni.$EXT"
