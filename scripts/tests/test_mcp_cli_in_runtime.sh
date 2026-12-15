#!/bin/sh
# Runs the MCP client (src/shared/default_mount/usr/local/lib/senko-mcp-cli)
# inside the real Senko runtime through the host CLI `senko-run`, with a
# made-up stdio MCP server and no network.
#
#   SENKO_RUNTIME_PACKAGES_ARCHIVE=/path/to/runtime-packages.tar \
#       sh scripts/tests/test_mcp_cli_in_runtime.sh
#
# Needs:
#   - senko-run, built by `cargo build -p senko-runtime --profile fast` (see
#     scripts/tests/test_senko_runtime_packages.sh); found under the shared
#     target folder, or given as SENKO_RUN;
#   - the package rootfs of src/shared/core/runtime/tests/packages.lock.json
#     (it has python3), given as SENKO_RUNTIME_PACKAGES_ARCHIVE; its sha256 must
#     match the lock.
# Either one missing: the test says which and skips (exit 0).
#
# What `senko-run` cannot show: it opens one machine per process and its store
# takes an exclusive lock, so two machines can share one storage only one
# after the other, not at the same time. Machines running side by side (the
# iOS parallel-command shape) need the apps' bridge; see the runtime model in
# docs/cleanroom/shared/mcp-cli-runtime-model.md.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
RUNNER=${SENKO_RUN:-$CARGO_TARGET_DIR/fast/senko-run}
if [ ! -x "$RUNNER" ]; then
    echo "test_mcp_cli_in_runtime: SKIPPED: no senko-run at $RUNNER (build it with the fast profile)"
    exit 0
fi
if [ -z "${SENKO_RUNTIME_PACKAGES_ARCHIVE:-}" ] || [ ! -f "$SENKO_RUNTIME_PACKAGES_ARCHIVE" ]; then
    echo "test_mcp_cli_in_runtime: SKIPPED: set SENKO_RUNTIME_PACKAGES_ARCHIVE to the package rootfs of packages.lock.json"
    exit 0
fi
exec "${PYTHON:-python3}" - "$ROOT" "$RUNNER" "$SENKO_RUNTIME_PACKAGES_ARCHIVE" "$CARGO_TARGET_DIR" <<'PYTHON'
import hashlib, json, os, shutil, subprocess, sys, tarfile, tempfile
from pathlib import Path, PurePosixPath

root, runner, archive, target = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3]), Path(sys.argv[4])
lock = json.loads((root / "src/shared/core/runtime/tests/packages.lock.json").read_text())
with archive.open("rb") as stream:
    if hashlib.file_digest(stream, "sha256").hexdigest() != lock["archive_sha256"]:
        sys.exit("test_mcp_cli_in_runtime: the archive does not match packages.lock.json")

work = Path(tempfile.mkdtemp(prefix="mcp-cli-runtime-", dir=target))
results = []


def unpack(into):
    """The package rootfs, regular files before links, as check_packages.py does."""
    with tarfile.open(archive) as tar:
        members = tar.getmembers()
        for member in members:
            path = PurePosixPath(member.name)
            assert not path.is_absolute() and ".." not in path.parts
            if member.isdir() or member.isfile():
                tar.extract(member, into, filter="data")
        for member in members:
            if member.islnk():
                os.link(into / member.linkname, into / member.name)
        for member in members:
            if member.issym():
                (into / member.name).symlink_to(member.linkname)


SERVER = r'''
import json, sys, time
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message or "method" not in message:
        continue
    method = message["method"]
    if method == "initialize":
        result = {"protocolVersion": "2025-06-18", "capabilities": {}, "serverInfo": {"name": "echo", "version": "0"}}
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        result = {"tools": [{"name": "echo"}, {"name": "slow"}]}
    else:
        arguments = message["params"]["arguments"]
        if message["params"]["name"] == "slow":
            time.sleep(float(arguments.get("seconds", "2")))
        result = {"content": [{"type": "text", "text": json.dumps(arguments, sort_keys=True)}]}
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
'''

rootfs = work / "rootfs"
rootfs.mkdir()
unpack(rootfs)
shutil.copytree(root / "src/shared/default_mount/usr/local/lib/senko-mcp-cli",
                rootfs / "usr/local/lib/senko-mcp-cli", dirs_exist_ok=True,
                ignore=shutil.ignore_patterns("__pycache__", "test_*.py"))
(rootfs / "var/senko/mcp-servers").mkdir(parents=True, exist_ok=True)
(rootfs / "var/senko/offloads").mkdir(parents=True, exist_ok=True)
(rootfs / "srv").mkdir(exist_ok=True)
(rootfs / "srv/echo.py").write_text(SERVER)
(rootfs / "usr/local/bin/mcp").write_text("#!/bin/sh\nexec python3 /usr/local/lib/senko-mcp-cli/main.py \"$@\"\n")
os.chmod(rootfs / "usr/local/bin/mcp", 0o755)
storage = work / "storage"


def machine(script, chat=None):
    """One runtime machine on the shared storage; its output and status."""
    command = [runner, "--storage", str(storage), "--network", "loopback", "--memory-mib", "256",
               "--rootfs-mib", "256", "--instructions", "200000000000"]
    if chat:
        command += ["--env", "SENKO_CHAT_SESSION_ID=" + chat]
    command += ["--rootfs", str(rootfs), "/bin/sh", "-c", script]
    done = subprocess.run(command, capture_output=True, text=True, timeout=900)
    return done.returncode, done.stdout, done.stderr


def check(name, ok, detail=""):
    results.append((name, ok))
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else ": " + detail[-2000:]))


FLOCK_PROBE = r'''
import fcntl, glob, json, os, sys
held = []
for path in sorted(glob.glob(sys.argv[1])):
    fd = os.open(path, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        fcntl.flock(fd, fcntl.LOCK_UN)
        held.append(False)
    except BlockingIOError:
        held.append(True)
    finally:
        os.close(fd)
print("FLOCK " + json.dumps(held))
'''
(rootfs / "srv/flock_probe.py").write_text(FLOCK_PROBE)

# Machine 1, chat A: the whole round in one machine.
code, out, err = machine(r'''
set -u
mcp add --name echo --command python3 --args /srv/echo.py --env TOKEN=s3cr3t --note runtime
echo "INFO $(mcp info echo)"
echo "LIST $(mcp list)"
echo "CALL $(mcp call echo echo word=one)"
mcp call echo echo n=1 > /tmp/p1 & mcp call echo echo n=2 > /tmp/p2 & wait
echo "PAR1 $(cat /tmp/p1)"
echo "PAR2 $(cat /tmp/p2)"
python3 /srv/flock_probe.py '/var/senko/offloads/.senko-mcp/daemon-*.json'
mcp call echo slow seconds=3 > /tmp/slow & sleep 1
mcp shutdown > /tmp/stop
echo "LATE $(mcp call echo echo late=yes)"
wait
echo "SLOW $(cat /tmp/slow)"
echo "STOP $(cat /tmp/stop)"
ls /var/senko/offloads/.senko-mcp/ | sed 's/^/FILE /'
''', chat="chat-a")
lines = out.splitlines()
def line(prefix):
    return next((l[len(prefix) + 1:] for l in lines if l.startswith(prefix + " ")), None)

check("machine 1 ran", code == 0, err + out)
info = line("INFO")
check("info hides the environment value", info is not None and "s3cr3t" not in info and "<hidden>" in info, out)
check("list shows the server", line("LIST") is not None and '"echo"' in line("LIST"), out)
check("call answers", line("CALL") is not None and '\\"word\\": \\"one\\"' in line("CALL"), out)
check("two parallel calls in one machine", all(line(p) is not None and '"result"' in line(p) for p in ("PAR1", "PAR2")), out)
check("flock: this machine cannot lock its daemon's state file", line("FLOCK") == "[true]", out)
check("a call in flight finishes through a stop", line("SLOW") is not None and "seconds" in line("SLOW"), out)
check("a request after the stop is served by a fresh daemon", line("LATE") is not None and "late" in line("LATE"), out)

# Machine 2, same chat A, after machine 1 was dropped with its daemon (the iOS shape).
code, out, err = machine(r'''
set -u
python3 /srv/flock_probe.py '/var/senko/offloads/.senko-mcp/daemon-*.json'
echo "CALL $(mcp call echo echo again=yes)"
ls /var/senko/offloads/.senko-mcp/ | grep -c '^daemon-.*json$' | sed 's/^/COUNT /'
''', chat="chat-a")
lines = out.splitlines()
check("machine 2 ran", code == 0, err + out)
check("flock: another machine can lock a leftover state file", line("FLOCK") is not None and "false" in line("FLOCK"), out)
check("a leftover state file is replaced by machine 2's own daemon",
      line("CALL") is not None and "again" in line("CALL") and line("COUNT") == "1", out)

# Machine 3, chat B: its own daemon and files, none of chat A's.
code, out, err = machine(r'''
set -u
echo "CALL $(mcp call echo echo chat=b)"
python3 /srv/flock_probe.py '/var/senko/offloads/.senko-mcp/daemon-*.json'
''', chat="chat-b")
lines = out.splitlines()
check("machine 3 (another chat) ran", code == 0, err + out)
check("another chat gets an answer from a daemon of its own", line("CALL") is not None and "chat" in line("CALL"), out)
print("NOT EXERCISED: two machines of one chat at the same time (senko-run opens one machine per "
      "storage); chat-private folders (senko-run mounts no per-chat folders, so chat B sees the "
      "same /var/senko/offloads here).")

shutil.rmtree(work, ignore_errors=True)
failed = [name for name, ok in results if not ok]
print("test_mcp_cli_in_runtime: %d passed, %d failed" % (len(results) - len(failed), len(failed)))
sys.exit(1 if failed else 0)
PYTHON
