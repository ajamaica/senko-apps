#!/bin/sh
# Installs rustup if it is missing, then Rust 1.95.0 and the given targets. CI calls it, and
# deps/build_senko_core_{ios,android}.sh call it when the toolchain or target is missing, so a
# fresh machine builds Videos and the other engines without a manual step.
#   sh scripts/ci/install_rust.sh aarch64-apple-ios
set -eu
[ "$#" -gt 0 ] || { echo "Usage: install_rust.sh <target>..." >&2; exit 1; }
export CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}"
export PATH="$CARGO_HOME/bin:$PATH"
if ! command -v rustup >/dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --profile minimal --default-toolchain none --no-modify-path
fi
rustup toolchain install 1.95.0 --profile minimal
rustup target add --toolchain 1.95.0 "$@"
