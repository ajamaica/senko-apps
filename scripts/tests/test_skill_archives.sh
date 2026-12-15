#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
: "${JAVA_HOME:?Set JAVA_HOME to a host JDK}"
python3 "$ROOT/scripts/tests/skill-archives/run.py"
