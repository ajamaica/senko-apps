#!/usr/bin/env bash
set -euo pipefail
exec python3 "$(dirname "$0")/run_model_discovery_swift.py" "$@"
