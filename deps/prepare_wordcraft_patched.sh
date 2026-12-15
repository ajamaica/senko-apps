#!/bin/sh
# Prepares Senko's patched WordCraft at deps/.cache/wordcraft-patched (see
# deps/prepare_patched_upstream.sh). Run it before any build or test of senko-core.
exec sh "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/prepare_patched_upstream.sh" wordcraft "$@"
