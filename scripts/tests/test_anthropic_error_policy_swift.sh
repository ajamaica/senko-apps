#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
python3 "$repo/scripts/tests/run_anthropic_error_policy_swift.py" "$@"
