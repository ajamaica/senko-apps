#!/usr/bin/env bash
# Videos (FilmCraft) checks, run through the senko-core workspace: formatting, the senko-videos
# tests, lints, then the Swift wrapper and the JNI shim on the Mac against libsenko_core.a, the
# one Rust library the apps link.
set -euo pipefail
ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
. "$ROOT/src/shared/core/scripts/env.sh"
export RAYON_NUM_THREADS="${RAYON_NUM_THREADS:-4}"
unset CRAFT_FONTS_REQUIRED
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
cargo fmt --manifest-path "$MANIFEST" -p senko-videos -- --check
# With senko-core selected, Videos builds with the features of the library the apps link.
cargo test --locked --offline --manifest-path "$MANIFEST" -p senko-core -p senko-videos -- --test-threads=1
cargo clippy --locked --offline --manifest-path "$MANIFEST" -p senko-videos --all-targets -- -D warnings
cargo build --locked --offline --manifest-path "$MANIFEST" -p senko-core
include="$ROOT/src/shared/core/include"
cache="${FILMCRAFT_TEST_CACHE:-$ROOT/deps/.cache/filmcraft-tests}"
mkdir -p "$cache"
if [[ "$(uname -s)" == Darwin ]]; then
    library="$CARGO_TARGET_DIR/debug/libsenko_core.a"
    xcrun swiftc -parse-as-library -I "$include" "$ROOT/src/ios/Videos/Core/VideoSession.swift" \
        "$ROOT/src/ios/Videos/Core/VideoTypes.swift" "$ROOT/scripts/tests/filmcraft/SwiftBridge.swift" "$library" -framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv -o "$cache/swift-bridge"
    "$cache/swift-bridge" "$cache"
    if [[ -n "${JAVA_HOME:-}" ]]; then
        xcrun clang -dynamiclib -Wl,-dead_strip -I "$include" -I "$JAVA_HOME/include" -I "$JAVA_HOME/include/darwin" \
            "$ROOT/src/android/app/src/main/cpp/videos_jni.c" "$library" -framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv -o "$cache/libsenko_core_jni.dylib"
        "$JAVA_HOME/bin/javac" -d "$cache/java" "$ROOT/scripts/tests/filmcraft/NativeVideos.java"
        "$JAVA_HOME/bin/java" -Djava.library.path="$cache" -cp "$cache/java" com.usesenko.app.videos.NativeVideos "$cache"
    fi
fi
