#!/bin/sh
# Prepares Senko's patched GridCraft at deps/.cache/gridcraft-patched (see
# deps/prepare_patched_upstream.sh). Run it before any build or test of senko-core.
# --unpatched prepares the pin without the patches, only for writing the reader pins.
exec sh "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/prepare_patched_upstream.sh" gridcraft "$@"
