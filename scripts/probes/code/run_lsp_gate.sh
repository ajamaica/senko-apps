#!/bin/sh
# Runs the Code language-server gate (spec §5): each server inside Senko's runtime (`senko-run`,
# the Mac host build of the interpreter) on the pinned Alpine 3.21.0 rootfs, with 512 MiB of guest
# memory. Packages are installed by apk and npm inside the runtime, as Terminal does. Writes one
# JSON line per server to $GATES/lsp/results.jsonl and keeps server logs in
# $GATES/logs/lsp-server-*.log.
#
# GATES (scratch: rootfs, stores, logs) defaults to deps/.cache/code-gates in the main checkout;
# nothing there is committed. Needs network for apk, npm and cargo.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
HERE="$ROOT/scripts/probes/code"
COMMON=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)
MAIN=${COMMON%/.git}
GATES=${GATES:-$MAIN/deps/.cache/code-gates}
RUN=${SENKO_RUN:-$MAIN/deps/.cache/core-target/fast/senko-run}
MEMORY_MIB=${MEMORY_MIB:-512}
TIMEOUT=${LSP_TIMEOUT:-240}
INSTRUCTIONS=1000000000000000
MIN_FREE_GB=25
mkdir -p "$GATES/logs" "$GATES/lsp" "$GATES/stores"

if [ "$(df -g "$GATES" | awk 'NR==2 {print $4}')" -lt $((MIN_FREE_GB + 3)) ]; then
    echo "BLOCKED: under $((MIN_FREE_GB + 3)) GB free" >&2
    exit 1
fi
if [ ! -x "$RUN" ]; then
    (. "$ROOT/src/shared/core/scripts/env.sh" && \
        cargo build --profile fast --locked --manifest-path "$MANIFEST" -p senko-runtime --bin senko-run)
fi

# The pinned Alpine rootfs (runtime/tests/prepare_alpine.py checks its SHA-256).
if [ ! -d "$GATES/base/etc" ]; then
    ARCHIVE="$MAIN/deps/.cache/alpine-minirootfs-3.21.0-aarch64.tar.gz"
    [ -f "$ARCHIVE" ] || ARCHIVE=""
    OUT=$(cd "$ROOT/src/shared/core/runtime/tests" && python3 -c '
import sys
from prepare_alpine import prepare
print(prepare(sys.argv[1], sys.argv[2] or None))' "$GATES/alpine" "$ARCHIVE")
    rm -rf "$GATES/base"
    mv "$OUT" "$GATES/base"
fi
[ -d "$GATES/project/src" ] || { echo "Run run_perf_gate.sh first: it makes the repository copy" >&2; exit 1; }

# A rootfs per store: the base, a resolver, and the projects under /work.
make_rootfs() {
    NAME=$1
    rm -rf "$GATES/rootfs-$NAME"
    cp -c -R "$GATES/base" "$GATES/rootfs-$NAME"
    echo 'nameserver 1.1.1.1' > "$GATES/rootfs-$NAME/etc/resolv.conf"
    mkdir -p "$GATES/rootfs-$NAME/work"
}

guest() {
    STORE=$1
    shift
    "$RUN" --network host --storage "$GATES/stores/$STORE" --rootfs-mib 2048 --memory-mib 2048 \
        --instructions $INSTRUCTIONS --rootfs "$GATES/rootfs-$STORE" /bin/sh -c "$*"
}

if [ ! -f "$GATES/stores/node.ready" ]; then
    make_rootfs node
    mkdir -p "$GATES/rootfs-node/work/js" "$GATES/rootfs-node/work/py"
    cp -R "$GATES/project/src/cloudflare/lib" "$GATES/project/src/cloudflare/entry" "$GATES/rootfs-node/work/js/"
    cp -R "$GATES/project/src/backend/app" "$GATES/rootfs-node/work/py/"
    rm -rf "$GATES/stores/node"
    guest node 'apk add --no-progress nodejs npm python3 && npm install -g --no-fund --no-audit \
        typescript-language-server@4.4.1 typescript@5.9.3 pyright@1.1.407' > "$GATES/logs/install-node.log" 2>&1
    touch "$GATES/stores/node.ready"
fi

if [ ! -f "$GATES/stores/rust.ready" ]; then
    make_rootfs rust
    mkdir -p "$GATES/rootfs-rust/work/rs/src" "$GATES/rootfs-rust/work/core"
    cp -R "$GATES/project/src/shared/core/." "$GATES/rootfs-rust/work/core/"
    # A small crate with no dependencies.
    printf '[package]\nname = "small"\nversion = "0.1.0"\nedition = "2021"\n' > "$GATES/rootfs-rust/work/rs/Cargo.toml"
    cat > "$GATES/rootfs-rust/work/rs/src/lib.rs" <<'EOF'
use std::collections::HashMap;

pub struct Inventory {
    items: HashMap<String, u32>,
}

impl Inventory {
    pub fn new() -> Self {
        Self { items: HashMap::new() }
    }

    pub fn add(&mut self, name: &str, count: u32) {
        *self.items.entry(name.to_string()).or_insert(0) += count;
    }

    pub fn total(&self) -> u32 {
        self.items.values().sum()
    }
}
EOF
    rm -rf "$GATES/stores/rust"
    guest rust 'apk add --no-progress rust-analyzer cargo' > "$GATES/logs/install-rust.log" 2>&1
    touch "$GATES/stores/rust.ready"
fi

# Swift and Kotlin servers: record what apk has (turned into result rows below).
guest node 'apk update -q >/dev/null 2>&1; echo "sourcekit-lsp: $(apk search -q sourcekit-lsp swift | tr "\n" " ")"; \
    echo "kotlin: $(apk search -q kotlin-language-server kotlin-lsp kotlin | tr "\n" " ")"' \
    > "$GATES/lsp/apk-search.txt" 2>"$GATES/logs/apk-search.log" || true

RESULTS="$GATES/lsp/results.jsonl"
: > "$RESULTS"
drive() {
    NAME=$1 STORE=$2 PROOT=$3 FILE=$4 LANG=$5
    shift 5
    python3 -I "$HERE/lsp_drive.py" --name "$NAME" --root "$PROOT" --file "$PROOT/$FILE" \
        --host-file "$GATES/rootfs-$STORE$PROOT/$FILE" --language "$LANG" --timeout "$TIMEOUT" \
        --log "$GATES/logs/lsp-server-$NAME.log" -- \
        "$RUN" --network host --storage "$GATES/stores/$STORE" --rootfs-mib 2048 \
        --memory-mib "$MEMORY_MIB" --instructions $INSTRUCTIONS --stream \
        --rootfs "$GATES/rootfs-$STORE" "$@" | tee -a "$RESULTS"
}
rm -f "$GATES"/logs/lsp-server-*.log
drive typescript-language-server node /work/js lib/deploy.js javascript /usr/local/bin/typescript-language-server --stdio
drive pyright node /work/py app/chats.py python /usr/local/bin/pyright-langserver --stdio
drive rust-analyzer-small rust /work/rs src/lib.rs rust /usr/bin/rust-analyzer
drive rust-analyzer-core rust /work/core code/engine/src/workspace.rs rust /usr/bin/rust-analyzer
# One row for each server that has no Alpine aarch64 package, from the search above.
python3 -I "$HERE/lsp_drive.py" --package-search "$GATES/lsp/apk-search.txt" | tee -a "$RESULTS"
