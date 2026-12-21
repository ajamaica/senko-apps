#!/bin/bash
# Called from Bitrise after checkout. Reuse the maintained native-build recipe.
set -euo pipefail
REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$REPOSITORY_ROOT"
case "${1:-}" in
    simulator) export CI_XCODEBUILD_ACTION=build-for-testing ;;
    device) export CI_XCODEBUILD_ACTION=archive ;;
    maccatalyst) export CI_XCODEBUILD_ACTION=maccatalyst ;;
    *) echo 'Usage: bitrise_prepare.sh simulator|device|maccatalyst' >&2; exit 1 ;;
esac

bash src/ios/ci_scripts/ci_post_clone.sh
