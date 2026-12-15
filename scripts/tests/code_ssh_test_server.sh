#!/bin/bash
# The loopback build machine for the native UI tests of Settings › Build machines (Phase 4 Task 7).
#
#   scripts/tests/code_ssh_test_server.sh <state folder> <command> [arguments…]
#
# Builds the engine's example `code_ssh_test_server` (`tests/support/ssh_server.rs` as a process:
# a russh server on 127.0.0.1 that authorizes one test key, see its doc comment), starts it with
# its state and temporary files in <state folder>, waits for `<state>/server.json`, runs the
# command with TEST_RUNNER_CODE_SSH_SERVER=<state> (xcodebuild hands it to the UI tests as
# CODE_SSH_SERVER), and stops the server when the command ends, whatever its result. The command's
# exit status is the script's. Nothing listens on anything but the loopback interface.
#
# The iOS simulator reaches the Mac's 127.0.0.1 directly. The Android emulator needs
# `adb -s <serial> reverse tcp:<port> tcp:<port>` (the port is in server.json); remove it after.
#
# With CODE_SSH_LSP=1 (the language-server UI tests, Phase 5), the machine also has a language
# server: the engine's scripted fake (`senko-fake-lsp`, built for this Mac in the fast profile)
# under the catalogue's Pyright program name, `~/tools/pyright-langserver`, which plays
# `~/lsp-script.json` (first a copy of src/shared/code/lsp-fixtures/basic.json); `~/.profile`
# puts `~/tools` first on the login PATH (`~` is the server's temporary home). The script then
# writes `<state>/lsp.json` = {"home":…,"fixtures":…}, so a test can swap the script or the
# profile (a crash loop, a bad PATH, no program) by rewriting those two files. No real language
# server, nothing outside the state folder.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <state folder> <command> [arguments…]" >&2; exit 2; }
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
STATE=$1
shift
mkdir -p "$STATE/tmp"
STATE=$(CDPATH= cd -- "$STATE" && pwd)
rm -f "$STATE/server.json" "$STATE/control"

# A test key's seed (never a device's): the UI tests read it from server.json and launch the app
# with it (`-codeTestDeviceSeed`, DEBUG builds only).
DEVICE_SEED=4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb

(
    export ROOT
    # shellcheck source=/dev/null
    . "$ROOT/src/shared/core/scripts/env.sh"
    cargo build --profile fast --locked --manifest-path "$MANIFEST" -p senko-code-engine \
        --features test-ssh --example code_ssh_test_server
    echo "$CARGO_TARGET_DIR/fast/examples/code_ssh_test_server" > "$STATE/binary"
    if [ "${CODE_SSH_LSP:-}" = 1 ]; then
        cargo build --profile fast --locked --manifest-path "$MANIFEST" -p senko-fake-lsp --bin senko-fake-lsp
        echo "$CARGO_TARGET_DIR/fast/senko-fake-lsp" > "$STATE/fake-lsp"
    fi
)
BINARY=$(cat "$STATE/binary")

TMPDIR="$STATE/tmp" "$BINARY" "$STATE" "$DEVICE_SEED" > "$STATE/server.log" 2>&1 &
SERVER=$!
stop_server() {
    echo stop > "$STATE/control" 2>/dev/null || true
    sleep 0.5
    kill "$SERVER" 2>/dev/null || true
    wait "$SERVER" 2>/dev/null || true
}
trap stop_server EXIT

for _ in $(seq 1 100); do
    [ -f "$STATE/server.json" ] && break
    kill -0 "$SERVER" 2>/dev/null || { echo "the test server stopped:" >&2; cat "$STATE/server.log" >&2; exit 1; }
    sleep 0.1
done
[ -f "$STATE/server.json" ] || { echo "the test server did not start" >&2; exit 1; }
echo "code_ssh_test_server: $(cat "$STATE/server.json")" >&2

if [ "${CODE_SSH_LSP:-}" = 1 ]; then
    # The server's temporary home: the one folder it made under its TMPDIR.
    LSP_HOME=$(find "$STATE/tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    [ -n "$LSP_HOME" ] || { echo "the test server has no home folder" >&2; exit 1; }
    FIXTURES="$ROOT/src/shared/code/lsp-fixtures"
    mkdir -p "$LSP_HOME/tools"
    # Test-only quoting: the paths are this script's scratch folders (no quote, backslash or control character), so
    # the fake's path is single-quoted as is and lsp.json is written with printf, without JSON escaping.
    # Each start leaves its process id in ~/lsp-runs (a test counts runs and checks the process ended).
    printf '#!/bin/sh\necho $$ >> "$HOME/lsp-runs"\nexec %s "$HOME/lsp-script.json"\n' "'$(cat "$STATE/fake-lsp")'" > "$LSP_HOME/tools/pyright-langserver"
    chmod 755 "$LSP_HOME/tools/pyright-langserver"
    cp "$FIXTURES/basic.json" "$LSP_HOME/lsp-script.json"
    printf 'PATH="$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin"\nexport PATH\n' > "$LSP_HOME/.profile"
    printf '{"home":"%s","fixtures":"%s"}\n' "$LSP_HOME" "$FIXTURES" > "$STATE/lsp.json"
    echo "code_ssh_test_server: language server in $LSP_HOME/tools" >&2
fi

set +e
TEST_RUNNER_CODE_SSH_SERVER="$STATE" "$@"
STATUS=$?
set -e
exit "$STATUS"
