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

bash scripts/revyl/prepare.sh android
python3 scripts/ci/prepare_images_rust.py aarch64-linux-android
# Gradle's buildCoreNative task builds and packages the real JNI library.
# Its env.sh discovers the repo-owned compiler prepared above.

for artifact in \
    src/android/app/src/main/assets/alpine-minirootfs.tar.gz; do
    [[ -s "$artifact" ]] || { echo "Missing native artifact: $artifact" >&2; exit 1; }
done
