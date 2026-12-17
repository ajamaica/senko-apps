#!/bin/bash
# Reuse Senko's native recipe instead of shipping an APK without its sandbox.
set -euo pipefail
REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$REPOSITORY_ROOT"

if [[ "$(uname -s)-$(uname -m)" != Linux-x86_64 ]]; then
    echo 'This Bitrise workflow requires an x86_64 Linux Android runner.' >&2
    exit 1
fi
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
: "${ANDROID_HOME:?The Bitrise Android stack must provide an Android SDK}"

# GitHub App linked repositories use the checkout step's HTTPS credentials.
# A personal token is only an optional fallback for other connection methods.
if [[ -n "${SENKO_BUILD_GITHUB_TOKEN:-}" ]]; then
    export GIT_ASKPASS="$PWD/scripts/revyl/git-askpass.sh"
    export GIT_TERMINAL_PROMPT=0
fi

for tool in sdkmanager python3 curl tar make awk sed git; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done

SENKO_SKIP_RUST_INSTALL=1 bash scripts/revyl/prepare.sh android

NEED_RUST=0
if [[ -z "${SENKO_CACHE_ANDROID_CORE_FAST_SUBDIR:-}" || ! -f "deps/.cache/core-prebuilt/$SENKO_CACHE_ANDROID_CORE_FAST_SUBDIR/libsenko_core.a" ]]; then
    NEED_RUST=1
fi
if [[ -z "${SENKO_CACHE_ANDROID_HOST_SKILL_SUBDIR:-}" || ! -f "deps/.cache/core-prebuilt/$SENKO_CACHE_ANDROID_HOST_SKILL_SUBDIR/libsenko_core.a" ]]; then
    NEED_RUST=1
fi
if [[ "${VARIANT:-debug}" == "release" ]]; then
    if [[ -z "${SENKO_CACHE_ANDROID_CORE_RELEASE_SUBDIR:-}" || ! -f "deps/.cache/core-prebuilt/$SENKO_CACHE_ANDROID_CORE_RELEASE_SUBDIR/libsenko_core.a" ]]; then
        NEED_RUST=1
    fi
fi

if [[ "$NEED_RUST" -eq 1 ]]; then
    python3 scripts/ci/prepare_images_rust.py aarch64-linux-android
else
    echo "All Android senko-core archives restored from cache; skipping Rust toolchain setup."
fi
# Gradle's buildCoreNative task links (and on cache miss, compiles) the real JNI library.
# Its env.sh discovers the repo-owned compiler prepared above when a compile is needed.

for artifact in \
    src/android/app/src/main/assets/alpine-minirootfs.tar.gz; do
    [[ -s "$artifact" ]] || { echo "Missing native artifact: $artifact" >&2; exit 1; }
done
