#!/bin/bash
set -euo pipefail
if [[ "${SENKO_RELEASE_BUILD:-}" == true ]]; then
  python3 scripts/ci/prepare_store_build.py "$@"
else
  icon_venv="$(mktemp -d)"
  trap 'rm -rf "$icon_venv"' EXIT
  python3 -m venv "$icon_venv"
  "$icon_venv/bin/pip" install --quiet --disable-pip-version-check Pillow==11.3.0
  "$icon_venv/bin/python" scripts/ci/prepare_store_build.py "$@"
fi
