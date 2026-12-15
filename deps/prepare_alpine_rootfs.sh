#!/bin/bash
# Build the iOS seed from the same pinned AArch64 Alpine base as Android.
# The Python builder verifies its SHA-256 and emits Linux metadata without iSH.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${1:-}" in
    ""|3.21|3.21.0) ;;
    clean) rm -f "$SCRIPT_DIR/resources/alpine-rootfs.zip"; exit 0 ;;
    --help|-h) echo "Usage: $0 [3.21|clean]"; exit 0 ;;
    *) echo "Unsupported seed version; update the pinned archive and digest together." >&2; exit 1 ;;
esac
ARCHIVE="$SCRIPT_DIR/.cache/alpine-minirootfs-3.21.0-aarch64.tar.gz"
mkdir -p "$SCRIPT_DIR/.cache" "$SCRIPT_DIR/resources"
if [ ! -f "$ARCHIVE" ]; then
    trap 'rm -f "$ARCHIVE.download"' EXIT
    curl --fail --location --retry 3 \
        https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.0-aarch64.tar.gz \
        --output "$ARCHIVE.download"
    mv "$ARCHIVE.download" "$ARCHIVE"
fi
python3 "$SCRIPT_DIR/prepare_runtime_seed.py" "$ARCHIVE" "$SCRIPT_DIR/resources/alpine-rootfs.zip"
