#!/usr/bin/env bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
exec python3 "$repo_dir/scripts/tests/run_openai_chat_stream_swift.py" "$@"
