#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
python3 "$repo/scripts/tests/run_agent_tool_schemas_swift.py" "$@"
