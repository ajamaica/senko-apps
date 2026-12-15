#!/usr/bin/env python3
"""Drive one language server over stdio for the Code language-server gate (spec §5).

Usage: lsp_drive.py --name NAME --root GUEST_ROOT --file GUEST_FILE --host-file HOST_FILE
                    --language ID [--timeout S] -- COMMAND...

COMMAND starts the server (normally `senko-run ... --stream --rootfs DIR server args`). The
driver sends `initialize`, `initialized` and `didOpen` of a real file, then asks for completion
after a member access in it until one answers with items (warmup, bounded by --timeout), then
10 more. It prints one JSON line: start ms (initialize round trip), warmup ms, completion median
and p95, and the peak resident memory of the host process running COMMAND (for senko-run this
includes the rootfs, which it keeps in memory).

`lsp_drive.py --package-search FILE` instead prints one row per server that has no package to run,
from FILE (lines `<label>: <apk search -q output>`, written by run_lsp_gate.sh).
"""
import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time


class Server:
    def __init__(self, command, log):
        self.proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=log)
        self.next_id = 0
        self.responses = {}
        self.cond = threading.Condition()
        self.closed = False
        self.peak_kib = 0
        self.notes = []
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=self._sample, daemon=True).start()

    def _sample(self):
        while self.proc.poll() is None:
            out = subprocess.run(["ps", "-o", "rss=", "-p", str(self.proc.pid)],
                                 capture_output=True, text=True).stdout.strip()
            if out.isdigit():
                self.peak_kib = max(self.peak_kib, int(out))
            time.sleep(0.2)

    def _send(self, message):
        body = json.dumps(message).encode()
        try:
            self.proc.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
            self.proc.stdin.flush()
        except (BrokenPipeError, OSError):
            pass

    def _read(self):
        out = self.proc.stdout
        while True:
            length = None
            while True:
                line = out.readline()
                if not line:
                    with self.cond:
                        self.closed = True
                        self.cond.notify_all()
                    return
                line = line.strip()
                if not line:
                    break
                if line.lower().startswith(b"content-length:"):
                    length = int(line.split(b":")[1])
            if length is None:
                continue
            message = json.loads(out.read(length))
            if message.get("method") in ("window/logMessage", "window/showMessage"):
                self.notes.append(str(message["params"].get("message", ""))[:500])
            if "method" in message and "id" in message:
                self._answer(message)
            elif "id" in message:
                with self.cond:
                    self.responses[message["id"]] = message
                    self.cond.notify_all()

    def _answer(self, request):
        # Requests from the server: configuration gets one null per item, the rest null.
        result = None
        if request["method"] == "workspace/configuration":
            result = [None] * len(request.get("params", {}).get("items", []))
        self._send({"jsonrpc": "2.0", "id": request["id"], "result": result})

    def notify(self, method, params):
        self._send({"jsonrpc": "2.0", "method": method, "params": params})

    def request(self, method, params, timeout):
        self.next_id += 1
        rid = self.next_id
        self._send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        with self.cond:
            while rid not in self.responses:
                left = deadline - time.monotonic()
                if self.closed or left <= 0:
                    raise TimeoutError(f"{method}: no answer" + (" (server exited)" if self.closed else ""))
                self.cond.wait(left)
            return self.responses.pop(rid)

    def stop(self):
        try:
            self.request("shutdown", None, 10)
            self.notify("exit", None)
            self.proc.wait(10)
        except Exception:
            pass
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()


def completion_point(text):
    """The position just after the first `name.` member access in the middle third of the file."""
    lines = text.split("\n")
    order = list(range(len(lines) // 3, len(lines))) + list(range(len(lines) // 3))
    for n in order:
        m = re.search(r"[A-Za-z_][A-Za-z0-9_]*\.(?=[A-Za-z_])", lines[n])
        if m and not lines[n].lstrip().startswith(("#", "//", "*", "import", "from", "use")):
            col = len(lines[n][: m.end()].encode("utf-16-le")) // 2
            return n, col
    raise ValueError("no member access found")


def items(response):
    result = response.get("result")
    if isinstance(result, dict):
        result = result.get("items")
    return len(result or [])


def pct(values, p):
    s = sorted(values)
    return s[max(1, -(-len(s) * p // 100)) - 1]


# Servers looked up with `apk search`: label in the search file -> (server, language, exact
# package names that would provide it).
PACKAGE_SEARCH = {
    "sourcekit-lsp": ("sourcekit-lsp", "swift", ["sourcekit-lsp", "swift"]),
    "kotlin": ("kotlin-language-server", "kotlin", ["kotlin-language-server", "kotlin-lsp"]),
}


def package_rows(path):
    """One JSON row per server in PACKAGE_SEARCH, from the saved package search."""
    found = {}
    for line in open(path, encoding="utf-8"):
        label, _, rest = line.partition(":")
        found[label.strip()] = rest.split()
    for label, (server, language, names) in PACKAGE_SEARCH.items():
        packages = found.get(label)
        row = {"server": server, "language": language}
        if packages is None:
            row.update(status="not run", error=f"no package search result for {label}")
        elif any(p in names for p in packages):
            row.update(status="package available, not run",
                       packages=[p for p in packages if p in names])
        else:
            row.update(status="not available on device",
                       error="no Alpine aarch64 package named " + " or ".join(names)
                       + " (apk search found: " + (", ".join(packages) or "nothing") + ")")
        print(json.dumps(row), flush=True)


def main():
    if sys.argv[1:2] == ["--package-search"] and len(sys.argv) == 3:
        package_rows(sys.argv[2])
        return
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--root", required=True)
    ap.add_argument("--file", required=True)
    ap.add_argument("--host-file", required=True)
    ap.add_argument("--language", required=True)
    ap.add_argument("--timeout", type=float, default=240)
    ap.add_argument("--log", default=os.devnull)
    ap.add_argument("--init-options", default="null", help="initializationOptions as JSON")
    ap.add_argument("command", nargs=argparse.REMAINDER)
    args = ap.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    text = open(args.host_file, encoding="utf-8").read()
    line, col = completion_point(text)
    report = {"server": args.name, "file": args.file, "position": [line, col]}
    deadline = time.monotonic() + args.timeout
    with open(args.log, "ab") as log:
        server = Server(command, log)
        try:
            t = time.monotonic()
            server.request("initialize", {
                "processId": None,  # a host pid means nothing in the guest; servers exit when it is gone
                "rootUri": "file://" + args.root,
                "workspaceFolders": [{"uri": "file://" + args.root, "name": "project"}],
                "initializationOptions": json.loads(args.init_options),
                "capabilities": {"textDocument": {"completion": {"completionItem": {"snippetSupport": False}}},
                                 "workspace": {"configuration": True}},
            }, deadline - time.monotonic())
            report["start_ms"] = round((time.monotonic() - t) * 1000, 1)
            server.notify("initialized", {})
            uri = "file://" + args.file
            server.notify("textDocument/didOpen", {"textDocument": {
                "uri": uri, "languageId": args.language, "version": 1, "text": text}})
            params = {"textDocument": {"uri": uri}, "position": {"line": line, "character": col}}
            t = time.monotonic()
            attempts = 0
            while True:
                attempts += 1
                r = server.request("textDocument/completion", params, deadline - time.monotonic())
                if items(r) > 0:
                    break
                if time.monotonic() > deadline:
                    raise TimeoutError("completion stayed empty")
                time.sleep(0.5)
            report["warmup_ms"] = round((time.monotonic() - t) * 1000, 1)
            report["warmup_requests"] = attempts
            times = []
            counts = []
            for _ in range(10):
                t = time.monotonic()
                r = server.request("textDocument/completion", params, deadline - time.monotonic())
                times.append((time.monotonic() - t) * 1000)
                counts.append(items(r))
            report["completion_median_ms"] = round(pct(times, 50), 1)
            report["completion_p95_ms"] = round(pct(times, 95), 1)
            report["completion_items"] = counts[-1]
            report["status"] = "ok"
        except Exception as e:  # a recorded result, not a crash of the gate
            report["status"] = "failed"
            report["error"] = str(e)[:300]
        finally:
            server.stop()
            report["host_peak_rss_mib"] = round(server.peak_kib / 1024, 1)
            report["exit_code"] = server.proc.returncode
            log.write(("\n".join(server.notes) + "\n").encode())
    print(json.dumps(report), flush=True)


if __name__ == "__main__":
    sys.exit(main())
