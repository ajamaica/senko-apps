#!/bin/sh
# Native provider-model editor checks; Rust is not used by this component.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
# Test artifacts may be directed to an external volume.
export SENKO_MODEL_EDITOR_OUTPUT="${SENKO_MODEL_EDITOR_OUTPUT:-$ROOT/deps/.cache/model-editor-tests}"
: "${JAVA_HOME:?Set JAVA_HOME to a host JDK}"
exec python3 "$ROOT/scripts/tests/model-editor/run.py"
