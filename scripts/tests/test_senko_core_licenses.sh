#!/bin/sh
# Fails if a crate linked into libsenko_core (Sheets, Videos, Images, Presentations and everything they pull in)
# has a license outside the allowlist, if a crate's embedded fonts or data differ from the listed
# ones, if a committed upstream text differs from the pin, or if the generated files
# (DEPENDENCIES.md and the license file each app bundles) are stale.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
python3 -m unittest discover -s "$ROOT/src/shared/core/scripts" -p 'test_licenses.py'
# GridCraft's crates are path packages from the patched tree.
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
python3 "$ROOT/src/shared/core/scripts/licenses.py" --check
echo "senko-core license checks passed"
