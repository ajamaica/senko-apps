#!/usr/bin/env bash
# ios_tour.sh <device-name> <device-key> [section ...]
#
# Walks the Style 1.0 surfaces on one iOS simulator with StyleTourUITests and writes
# build/style/captures/ios/<device-key>/<surface>/<screen>__<state>__<appearance>.{png,json}.
# Sections are surface ids from scripts/style/surfaces.json (none: every surface with a test).
#
# The driver is copied into src/ios/SenkoUITests (a synchronized group, so the project needs no
# edit) for the run and removed on exit, also on failure. The host answers the driver's `.req`
# files: `shot` takes `simctl io screenshot` of the device key's display, adds the PNG scale to the sidecar and
# cleans it with ios_sidecars.py (frames clipped to the window, the Mac account name scrubbed from paths);
# `appearance` runs `simctl ui appearance`. duo-inner needs the Duo unfolded by hand in DeviceHub; the script
# stops when the inner display is black.
#
# Environment:
#   SENKO_TOUR_SKIP_BUILD=1   reuse the last build-for-testing (driver unchanged)
#   SENKO_TOUR_PROBE=<file>   run testProbe with that script instead of sections
#   SENKO_TOUR_TIMEOUT=<s>    per-section limit (default 2400)
#   SENKO_TOUR_DISPLAY=<id>   override the display id for the device key (duo-outer and duo-inner are looked up
#                             with `simctl io enumerate` at run time)
#   SENKO_TOUR_ONLY=<ids>     comma-separated screen ids or walk names: run only the walks that cover them
#   SENKO_TOUR_EXIT_GRACE=<s> seconds xcodebuild gets to exit by itself after the test case ended (default 30)
#   SENKO_TOUR_SSH=1          start the loopback build machine of scripts/tests/code_ssh_test_server.sh (its prebuilt
#                             binary, test key only) with the fake language server, for the Code machine walks
#
# A fixture Chat Completions server (no model, no account) always listens on 127.0.0.1:18431 for the chat walks; the
# app's fixture provider points at it. Its replies are picked by tags in the message (see the server below).
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "usage: $0 <device-name> <device-key> [section ...]" >&2
  exit 2
fi
NAME=$1 KEY=$2
shift 2
SECTIONS=$(echo "$*" | tr ' ' ',' | sed 's/,,*/,/g; s/^,//; s/,$//')

W=$(cd "$(dirname "$0")/../../.." && pwd)
DRIVER_SRC="$W/scripts/style/tour/StyleTourUITests.swift.txt"
DRIVER_DST="$W/src/ios/SenkoUITests/StyleTourUITests.swift"
DD="$W/build/DerivedData"
OUT="$W/build/style/captures/ios/$KEY"
REQ="$W/build/style/req/ios-$KEY"
LOGS="$W/build/style/logs"
NOTES="$W/build/style/walk-notes-ios.json"
MANIFEST="$W/scripts/style/surfaces.json"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

UDID=$(xcrun simctl list devices -j | python3 -c '
import json, sys
name = sys.argv[1]
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if "iOS-27-1" in runtime:
        for d in devs:
            if d["name"] == name: print(d["udid"]); raise SystemExit
' "$NAME")
[[ -n "$UDID" ]] || { echo "no iOS 27.1 simulator named '$NAME'" >&2; exit 2; }

state=$(xcrun simctl list devices | grep "$UDID" || true)
if [[ "$state" != *Booted* ]]; then xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b >/dev/null; fi

# The Duo's display ids change when the simulator is recreated or its displays are re-added, so look them up: the
# framebuffer ports with "Display class: 0" are the screens; the smaller one (1398x2034) is the outer display, the
# larger (2007x2853) the inner one.
duo_display() {
  xcrun simctl io "$UDID" enumerate | awk -v want="$1" '
    /UUID:/ { u = $2; cls = ""; w = 0; h = 0 }
    /Display class:/ { cls = $3 }
    /Default width:/ { w = $3 }
    /Default height:/ { h = $3; if (cls == "0") { n++; id[n] = u; area[n] = w * h } }
    END {
      if (n < 2) exit 1
      small = 1; large = 1
      for (i = 2; i <= n; i++) { if (area[i] < area[small]) small = i; if (area[i] > area[large]) large = i }
      print (want == "outer" ? id[small] : id[large])
    }'
}

case "$KEY" in
  duo-outer) DISPLAY_ID=${SENKO_TOUR_DISPLAY:-$(duo_display outer || true)} ;;
  duo-inner) DISPLAY_ID=${SENKO_TOUR_DISPLAY:-$(duo_display inner || true)} ;;
  *) DISPLAY_ID=${SENKO_TOUR_DISPLAY:-} ;;
esac
if [[ "$KEY" == duo-* && -z "$DISPLAY_ID" ]]; then
  echo "could not find the Duo's $KEY display id (simctl io enumerate); pass SENKO_TOUR_DISPLAY=<id>" >&2
  exit 2
fi
echo "$KEY display: $DISPLAY_ID"

mkdir -p "$OUT" "$REQ" "$LOGS"
rm -f "$REQ"/*.req "$REQ"/*.done "$REQ"/*.tmp
[[ -f "$NOTES" ]] || echo '[]' > "$NOTES"

WATCHER_PID=""
XCB_PID=""
LLM_PID=""
SSH_PID=""
SSH_STATE="$W/build/style/ssh"
cleanup() {
  [[ -n "$XCB_PID" ]] && kill "$XCB_PID" 2>/dev/null || true
  [[ -n "$WATCHER_PID" ]] && kill "$WATCHER_PID" 2>/dev/null || true
  [[ -n "$LLM_PID" ]] && kill "$LLM_PID" 2>/dev/null || true
  if [[ -n "$SSH_PID" ]]; then echo stop > "$SSH_STATE/control" 2>/dev/null; sleep 0.5; kill "$SSH_PID" 2>/dev/null || true; fi
  rm -f "$DRIVER_DST"
  xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
  xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

# duo-inner needs the Duo unfolded (only the user can do that, in DeviceHub). Folded, the inner display is black,
# which PNG-compresses to a few KB: stop rather than photograph black screens.
inner_ok() {
  [[ "$KEY" != duo-inner ]] && return 0
  local probe="$LOGS/inner-check.png"
  xcrun simctl io "$UDID" screenshot --display="$DISPLAY_ID" "$probe" >/dev/null 2>&1 || return 1
  [[ $(stat -f %z "$probe") -gt 60000 ]]
}
inner_ok || { echo "the Duo's inner display is black: unfold the simulator in DeviceHub first" >&2; exit 3; }

cp "$DRIVER_SRC" "$DRIVER_DST"

if [[ "${SENKO_TOUR_SKIP_BUILD:-}" != 1 ]]; then
  echo "build-for-testing (log: $LOGS/build-for-testing.log)"
  if ! xcodebuild build-for-testing -project "$W/src/ios/Senko.xcodeproj" -scheme Senko \
      -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > "$LOGS/build-for-testing.log" 2>&1; then
    grep -E 'error:|\*\* TEST BUILD' "$LOGS/build-for-testing.log" | tail -20 >&2
    exit 1
  fi
fi
XCTESTRUN=$(ls -t "$DD"/Build/Products/*.xctestrun | head -1)

# The App Clip target, for the app-shell walk that launches it: built and installed beside the app.
if [[ " ${SECTIONS//,/ } " == *" app-shell "* ]]; then
  if xcodebuild build -project "$W/src/ios/Senko.xcodeproj" -scheme SenkoClip \
      -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > "$LOGS/build-clip.log" 2>&1; then
    CLIP=$(ls -d "$DD"/Build/Products/Debug-iphonesimulator/*Clip*.app 2>/dev/null | head -1)
    [[ -n "$CLIP" ]] && xcrun simctl install "$UDID" "$CLIP"
  else
    echo "App Clip build failed (log: $LOGS/build-clip.log)" >&2
  fi
fi

# Chat attachment fixtures (made here; nothing personal): three drawn PNGs, a note, Markdown, HTML, and repo media.
FIX="$W/build/style/fixtures/chat"
if [[ ! -f "$FIX/itinerary.html" ]]; then
  mkdir -p "$FIX"
  python3 - "$FIX" <<'PY'
import os, struct, sys, zlib
d = sys.argv[1]
def png(name, w, h, f):
    raw = b''.join(b'\x00' + b''.join(bytes(f(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
    open(os.path.join(d, name), 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                                           + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
png('harbour.png', 480, 320, lambda x, y: (40 + y // 3, 110 + y // 4, 170 + x // 8) if y > 140 else (230, 200 - y // 2, 150 + x // 10))
png('market.png', 480, 320, lambda x, y: (200 - x // 4, 120 + (x * y) % 60, 60 + y // 4))
png('trail.png', 320, 480, lambda x, y: (60 + y // 5, 140 - x // 6 + y // 8, 80))
open(os.path.join(d, 'notes.txt'), 'w').write("Weekend trip notes\n\nTrain leaves 08:40 from platform 4.\nPick up keys from the host after 15:00.\nDinner booked for 20:00.\n")
open(os.path.join(d, 'packing.md'), 'w').write("# Packing list\n\n- Rain jacket\n- Walking shoes\n- Charger and adapter\n\n| Day | Plan |\n| --- | --- |\n| Sat | Harbour walk |\n| Sun | Market |\n")
open(os.path.join(d, 'itinerary.html'), 'w').write("<!doctype html><html><head><meta name=viewport content='width=device-width'><title>Weekend itinerary</title><style>body{font-family:-apple-system;margin:24px;background:#f6f1e7;color:#2b2521}h1{font-size:24px}li{margin:6px 0}</style></head><body><h1>Weekend itinerary</h1><ol><li>Saturday: harbour walk and lunch</li><li>Sunday: market, then the train home</li></ol></body></html>")
PY
  cp "$W/src/website/site/examples/offbeat.mp4" "$FIX/clip.mp4"
  cp "$W/deps/lame-3.100/testcase.mp3" "$FIX/voice-memo.mp3" 2>/dev/null || true
  cp "$W/src/backend/skills/pdf-converter/evals/pdf-format-test.pdf" "$FIX/tickets.pdf"
fi

# A chat page with outside links (for the open-in-browser prompt), added beside the older fixtures.
[[ -f "$FIX/links.html" ]] || printf '%s' "<!doctype html><html><head><meta name=viewport content='width=device-width'><title>Trip links</title><style>body{font:18px -apple-system;margin:24px}:root{color-scheme:light dark}a{display:block;padding:14px 0}</style></head><body><h1>Trip links</h1><a href='https://example.com/'>Example Domain</a><a href='https://example.org/'>Example Org</a></body></html>" > "$FIX/links.html"

# Host side of the `.req` protocol.
SENKO_SSH_STATE="$SSH_STATE" python3 - "$REQ" "$UDID" "$DISPLAY_ID" "$W/build/style/rpc" "$W/scripts/style/tour" <<'PY' &
import json, os, struct, subprocess, sys, time, urllib.request
req, udid, display, rpcdir, tourdir = sys.argv[1:6]
sys.path.insert(0, tourdir)
import ios_sidecars  # clips element frames to the window and scrubs the Mac account name from paths
def rpc(body):
    """The Debug build's JSON-RPC server (127.0.0.1:8321, the app's own reference client, loopback pairing)."""
    os.makedirs(rpcdir, exist_ok=True)
    client, token = os.path.join(rpcdir, 'senko_rpc.py'), os.path.join(rpcdir, 'token')
    if not os.path.exists(client):
        urllib.request.urlretrieve('http://127.0.0.1:8321/skill/examples/python', client)
    base = [sys.executable, '-I', client, '--token-file', token]
    def pair():
        subprocess.run(base + ['pair', '--plain', '--name', 'style-tour'], capture_output=True, timeout=30)
    if not os.path.exists(token):
        pair()
    params = dict(body.get('params') or {})
    if body.get('attach'):
        import base64, mimetypes
        params['attachments'] = [{'name': os.path.basename(f), 'data': base64.b64encode(open(f, 'rb').read()).decode(),
                                  'mime': mimetypes.guess_type(f)[0] or 'application/octet-stream'} for f in body['attach']]
    # The arguments go in on stdin: attachments can pass the system's argument-length limit.
    argv = ['--token-file', token, 'call', body['method'], '--params', json.dumps(params)]
    cmd = [sys.executable, '-I', '-c', 'import json, sys; sys.path.insert(0, sys.argv[1]); import senko_rpc; '
           'sys.exit(senko_rpc.main(json.load(sys.stdin)))', rpcdir]
    if body.get('background'):
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, text=True)
        p.stdin.write(json.dumps(argv)); p.stdin.close()
        return
    r = subprocess.run(cmd, input=json.dumps(argv), capture_output=True, text=True, timeout=120)
    if r.returncode != 0:
        pair()
        r = subprocess.run(cmd, input=json.dumps(argv), capture_output=True, text=True, timeout=120)
    if body.get('out'):
        open(body['out'], 'w').write(r.stdout + r.stderr)
def png_size(path):
    with open(path, 'rb') as f:
        head = f.read(24)
    return struct.unpack('>II', head[16:24])
while True:
    for name in sorted(os.listdir(req)):
        if not name.endswith('.req'):
            continue
        path = os.path.join(req, name)
        try:
            body = json.load(open(path))
        except Exception:
            time.sleep(0.1); continue
        if body.get('op') == 'shot':
            png = body['png']
            os.makedirs(os.path.dirname(png), exist_ok=True)
            cmd = ['xcrun', 'simctl', 'io', udid, 'screenshot'] + ([f'--display={display}'] if display else []) + [png]
            subprocess.run(cmd, capture_output=True, timeout=60)
            side = body.get('json')
            if side and os.path.exists(side) and os.path.exists(png):
                data = json.load(open(side))
                w, h = png_size(png)
                pw = (data.get('size') or [0, 0])[0]
                data['scale'] = round(w / pw, 4) if pw else None
                data['pixels'] = [w, h]
                json.dump(ios_sidecars.clean(data), open(side, 'w'), indent=1, sort_keys=True)
        elif body.get('op') == 'appearance':
            subprocess.run(['xcrun', 'simctl', 'ui', udid, 'appearance', body['value']], capture_output=True, timeout=60)
        elif body.get('op') == 'contentSize':
            subprocess.run(['xcrun', 'simctl', 'ui', udid, 'content_size', body['value']], capture_output=True, timeout=60)
        elif body.get('op') == 'springboard':
            subprocess.run(['xcrun', 'simctl', 'spawn', udid, 'launchctl', 'kickstart', '-k', 'system/com.apple.SpringBoard'],
                           capture_output=True, timeout=60)
            time.sleep(4)
        elif body.get('op') == 'privacy':
            subprocess.run(['xcrun', 'simctl', 'privacy', udid, body['action'], body['service'], 'com.usesenko.app'],
                           capture_output=True, timeout=60)
        elif body.get('op') in ('lspScript', 'lspProfile'):
            home = json.load(open(os.path.join(os.environ['SENKO_SSH_STATE'], 'lsp.json')))['home']
            if body['op'] == 'lspProfile':
                open(os.path.join(home, '.profile'), 'w').write('PATH="%s"\nexport PATH\n' % body['value'])
            else:
                fixtures = json.load(open(os.path.join(os.environ['SENKO_SSH_STATE'], 'lsp.json')))['fixtures']
                stub = os.path.join(home, 'stdlib', 'os_stub.py')
                os.makedirs(os.path.dirname(stub), exist_ok=True)
                open(stub, 'w').write('# A module outside the project\ndef getcwd():\n    return "/"\n')
                text = open(os.path.join(fixtures, body['value'])).read().replace('__OUTSIDE_URI__', 'file://' + stub)
                open(os.path.join(home, 'lsp-script.json'), 'w').write(text)
        elif body.get('op') == 'push':
            subprocess.run(['xcrun', 'simctl', 'addmedia', udid, body['path']], capture_output=True, timeout=60)
        elif body.get('op') == 'apns':
            # A local notification payload delivered as the system would (simctl push), for notification taps.
            payload = os.path.join(os.path.dirname(req), 'apns.json')
            with open(payload, 'w') as f:
                json.dump(body['payload'], f)
            subprocess.run(['xcrun', 'simctl', 'push', udid, 'com.usesenko.app', payload], capture_output=True, timeout=60)
        elif body.get('op') == 'rmData':
            import glob
            data = subprocess.run(['xcrun', 'simctl', 'get_app_container', udid, 'com.usesenko.app', 'data'],
                                  capture_output=True, text=True, timeout=60).stdout.strip()
            for f in glob.glob(os.path.join(data, body['glob'])):
                os.remove(f)
        elif body.get('op') == 'installClip':
            # The test runner's install of the full app removes its App Clip, so the walk reinstalls it right before launch.
            import glob
            root = os.path.normpath(os.path.join(rpcdir, '..', '..', '..'))
            clips = glob.glob(os.path.join(root, 'build', 'DerivedData', 'Build', 'Products', 'Debug-iphonesimulator', '*Clip*.app'))
            if clips:
                subprocess.run(['xcrun', 'simctl', 'install', udid, clips[0]], capture_output=True, timeout=120)
        elif body.get('op') == 'chmodData':
            # Permission bits on a fixture path inside the app's data container (an unreadable folder for error states).
            data = subprocess.run(['xcrun', 'simctl', 'get_app_container', udid, 'com.usesenko.app', 'data'],
                                  capture_output=True, text=True, timeout=60).stdout.strip()
            target = os.path.normpath(os.path.join(data, body['path']))
            if target.startswith(data + os.sep) and os.path.exists(target):
                os.chmod(target, int(body['mode'], 8))
        elif body.get('op') == 'writeData':
            # A fixture file at a path inside the app's data container (never outside it).
            data = subprocess.run(['xcrun', 'simctl', 'get_app_container', udid, 'com.usesenko.app', body.get('container', 'data')],
                                  capture_output=True, text=True, timeout=60).stdout.strip()
            target = os.path.normpath(os.path.join(data, body['path']))
            if target.startswith(data + os.sep):
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with open(target, 'w') as f:
                    f.write(body['content'])
        elif body.get('op') == 'rpc':
            try:
                rpc(body)
            except Exception as e:
                if body.get('out'):
                    open(body['out'], 'w').write('rpc failed: %s' % e)
        os.remove(path)
        open(path[:-4] + '.done', 'w').close()
    time.sleep(0.2)
PY
WATCHER_PID=$!

# The fixture Chat Completions server.
LLM_LOG="$LOGS/fake-llm.jsonl"
if ! curl -s -m 2 http://127.0.0.1:18431/v1/models >/dev/null; then
  python3 - 18431 "$W" "$LLM_LOG" <<'PY' > "$LOGS/fake-llm.out" 2>&1 &
"""Fixture OpenAI-compatible Chat Completions server for the Style 1.0 walk (no real model, no account).

usage: fake_llm.py <port> <repo-root> <log-file>

The app's fixture provider (OpenAI type, key sk-fixture-0000, endpoint http://127.0.0.1:<port>/v1) talks to it.
The reply is picked by a tag in the last user message:
  [slow] text streamed over ~3 min        [fail] HTTP 500 provider error      [limit] HTTP 429
  [think] reasoning then text            [thinkslow] reasoning streamed slowly
  [tools] one shell tool call, then text  [toolfail] a failing shell call    [toolslow] a shell call that sleeps
  [cards] rich-block fences              [cardsbad] malformed fences         [cardsslow] a fence streamed slowly
  [map] a map fence                      [link] a link and an HTML artifact   [image] a write of an SVG file
  [docstool] a senko-docs call (the project-tool permission prompt)
  (none) markdown with a heading, list, code and table. Requests without tools (titles etc.) get a short title.
"""
import json, os, re, sys, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, ROOT, LOG = int(sys.argv[1]), sys.argv[2], sys.argv[3]
BLOCKS = os.path.join(ROOT, "src/shared/blocks")


def read(path):
    with open(path) as f:
        return f.read().strip()


def fence(lang, body):
    return f"```{lang}\n{body}\n```"


def cards():
    parts = ["Here is everything for Saturday."]
    parts.append(fence("weather", read(f"{BLOCKS}/weather/fixtures/valid.json")))
    parts.append(fence("agenda", read(f"{BLOCKS}/agenda/fixtures/valid.json")))
    for name in ["checklist", "recipe", "trip", "chart", "table", "score", "stock", "countdown", "clock",
                 "contact", "receipt", "track", "choices"]:
        p = f"{BLOCKS}/prompt_examples/{name}.json"
        if os.path.exists(p):
            parts.append(fence(name, read(p)))
    return "\n\n".join(parts)


MARKDOWN = """## Weekend packing list

A short list for two nights away:

- **Clothes:** two shirts, a warm layer, rain jacket
- **Toiletries:** toothbrush, sunscreen
- **Tech:** phone charger, headphones

| Item | Qty | Packed |
|---|---|---|
| Socks | 3 | yes |
| T-shirts | 2 | no |

```swift
let bags = ["backpack", "tote"]
print(bags.count)
```

Want me to turn this into a checklist?"""

THINKING = ("The user wants a packing list for a short trip. Two nights means two changes of clothes. "
            "The forecast mentions rain, so a jacket belongs on the list. Keep it short and grouped.")


def last_user_text(messages):
    for m in reversed(messages):
        if m.get("role") == "user":
            c = m.get("content")
            if isinstance(c, list):
                return " ".join(p.get("text", "") for p in c if isinstance(p, dict))
            return c or ""
    return ""


def shell_tool(tools):
    names = [t.get("function", {}).get("name", "") for t in tools or []]
    for want in ["bash", "shell", "execute_command", "run_command", "terminal", "exec"]:
        for n in names:
            if n == want:
                return n
    for n in names:
        if "shell" in n or "bash" in n or "command" in n:
            return n
    return names[0] if names else "bash"


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw or b"{}")
        except Exception:
            return {}

    def send_json(self, code, obj, extra=None):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def mode(self):
        """A path prefix picks a whole-endpoint mode: /fail/v1 always fails, /slow/v1 answers after a minute."""
        if self.path.startswith("/slow/"):
            time.sleep(90)
        return "fail" if self.path.startswith("/fail/") else ""

    def do_GET(self):
        if self.mode() == "fail":
            return self.send_json(500, {"error": {"message": "The fixture server is down.", "code": 500}})
        if self.path.startswith("/hang/"):
            # Never answers: a clone or download that stays in progress for its screenshot.
            time.sleep(120)
            return
        if self.path.startswith("/page/"):
            # A small fixture web page for the chat's web preview.
            data = ("<!doctype html><html><head><meta name=viewport content='width=device-width'><title>Weekend in Lyon</title>"
                    "<style>body{font:17px -apple-system;margin:24px}:root{color-scheme:light dark}h1{font-size:26px}</style></head><body>"
                    "<h1>Weekend in Lyon</h1><p>Saturday: the old town and a long lunch by the river.</p>"
                    "<p>Sunday: the market at Croix-Rousse, then the 16:04 train home.</p></body></html>").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if self.path.startswith("/files/tickets.pdf"):
            # A download for the agent's browser: a repo PDF fixture served as an attachment.
            data = open(f"{ROOT}/src/backend/skills/pdf-converter/evals/pdf-format-test.pdf", "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.send_header("Content-Disposition", 'attachment; filename="tickets.pdf"')
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if self.path.rstrip("/").endswith("models"):
            self.send_json(200, {"object": "list", "data": [
                {"id": "fixture-chat", "object": "model", "owned_by": "fixture"},
                {"id": "fixture-reasoner", "object": "model", "owned_by": "fixture"},
                # Named so the app infers image output (LLMModel.inferOutputModality): the non-text chat warning.
                {"id": "fixture-image-gen", "object": "model", "owned_by": "fixture"}]})
        else:
            self.send_json(404, {"error": {"message": "not found"}})

    def chunk(self, delta, finish=None):
        ev = {"id": "chatcmpl-fixture", "object": "chat.completion.chunk", "created": int(time.time()),
              "model": "fixture-chat", "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
        self.write_line("data: " + json.dumps(ev))

    def write_line(self, line):
        data = (line + "\n\n").encode()
        self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
        self.wfile.flush()

    def stream_text(self, text, delay=0.01, size=24):
        for i in range(0, len(text), size):
            self.chunk({"content": text[i:i + size]})
            time.sleep(delay)

    def do_POST(self):
        req = self.body()
        msgs = req.get("messages") or []
        tools = req.get("tools") or []
        tag_text = last_user_text(msgs)
        tag = (re.findall(r"\[([a-z]+)\]", tag_text) or [""])[-1]
        self._text = tag_text
        last_role = msgs[-1].get("role") if msgs else ""
        with open(LOG, "a") as f:
            f.write(json.dumps({"t": time.time(), "path": self.path, "tag": tag, "last_role": last_role,
                                "n_msgs": len(msgs), "tools": [t.get("function", {}).get("name") for t in tools],
                                "stream": req.get("stream"), "user": tag_text[:120]}) + "\n")
        if self.mode() == "fail":
            return self.send_json(500, {"error": {"message": "The fixture model is unavailable right now.",
                                                  "type": "server_error", "code": 500}})
        if "chat/completions" not in self.path:
            return self.send_json(404, {"error": {"message": "not found"}})
        if tag == "fail" and tools:
            return self.send_json(500, {"error": {"message": "The fixture model is unavailable right now.",
                                                  "type": "server_error", "code": 500}})
        if tag == "limit" and tools:
            return self.send_json(429, {"error": {"message": "Rate limit reached for fixture-chat. Try again in 20s.",
                                                  "type": "rate_limit_error", "code": 429}}, {"Retry-After": "20"})
        if not req.get("stream"):
            text = "Weekend packing list" if not tools else MARKDOWN
            return self.send_json(200, {"id": "chatcmpl-fixture", "object": "chat.completion", "model": "fixture-chat",
                                        "choices": [{"index": 0, "finish_reason": "stop",
                                                     "message": {"role": "assistant", "content": text}}],
                                        "usage": {"prompt_tokens": 1200, "completion_tokens": 40, "total_tokens": 1240}})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        try:
            self.reply(tag, tools, last_role)
            self.chunk({}, "stop" if not getattr(self, "_tool", False) else "tool_calls")
            ev = {"id": "chatcmpl-fixture", "object": "chat.completion.chunk", "choices": [],
                  "usage": {"prompt_tokens": 2400, "completion_tokens": 320, "total_tokens": 2720}}
            self.write_line("data: " + json.dumps(ev))
            self.write_line("data: [DONE]")
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def tool_call(self, tools, command, name=None, args=None):
        self._tool = True
        name = name or shell_tool(tools)
        args = json.dumps(args if args is not None else {"command": command})
        self.chunk({"role": "assistant", "tool_calls": [{"index": 0, "id": "call_" + uuid.uuid4().hex[:12], "type": "function",
                                                         "function": {"name": name, "arguments": ""}}]})
        for i in range(0, len(args), 16):
            self.chunk({"tool_calls": [{"index": 0, "function": {"arguments": args[i:i + 16]}}]})

    def reply(self, tag, tools, last_role):
        self._tool = False
        if not tools:
            return self.stream_text("Weekend packing list")
        after_tool = last_role == "tool"
        if tag == "slow":
            return self.stream_text(MARKDOWN * 3, delay=1.2, size=6)
        if tag in ("think", "thinkslow"):
            d = 1.5 if tag == "thinkslow" else 0.02
            for i in range(0, len(THINKING), 12 if tag == "thinkslow" else 40):
                self.chunk({"reasoning_content": THINKING[i:i + (12 if tag == "thinkslow" else 40)]})
                time.sleep(d)
            if tag == "thinkslow":
                time.sleep(120)
            return self.stream_text(MARKDOWN)
        names = [t.get("function", {}).get("name") for t in tools]
        if tag == "alarm" and not after_tool:
            self.chunk({"content": "Setting it."})
            return self.tool_call(tools, 'apple-alarm set --time 07:30 --label "Train to Lyon" --repeat daily')
        if tag == "alarm":
            return self.stream_text("Your 7:30 alarm is set. It is on the Senko home screen under the alarm icon.")
        if tag == "openurl" and not after_tool:
            # A web page in Senko's web preview sheet (senko-open with an http URL).
            m = re.search(r"\[openurl\]\s+(\S+)", getattr(self, "_text", ""))
            url = m.group(1) if m else "https://example.com/"
            self.chunk({"content": "Opening the page."})
            return self.tool_call(tools, f"senko-open '{url}'")
        if tag == "openurl":
            return self.stream_text("The page is open in the preview.")
        if tag == "open" and not after_tool:
            # Opens one of the chat's files in Senko's own preview (the shell's senko-open marker).
            m = re.search(r"\[open\]\s+(\S+)", getattr(self, "_text", ""))
            name = m.group(1) if m else "notes.txt"
            self.chunk({"content": "Opening it."})
            return self.tool_call(tools, f"f=$(find /var/senko/attachments /var/senko/workspace -name '{name}' 2>/dev/null | head -1); [ -n \"$f\" ] || f=/var/senko/attachments/{name}; senko-open \"$f\"")
        if tag == "open":
            return self.stream_text("It is open in the preview.")
        if tag == "memory" and not after_tool and "memory_write" in names:
            self.chunk({"content": "I'll remember that."})
            return self.tool_call(tools, None, "memory_write", {"content": "Prefers a window seat on long train trips."})
        if tag == "memory":
            return self.stream_text("Saved: you prefer a window seat on long train trips.")
        if tag in ("browse", "download") and not after_tool and "browser_use" in names:
            self.chunk({"content": "Opening the page."})
            url = "https://example.com" if tag == "browse" else f"http://127.0.0.1:{PORT}/files/tickets.pdf"
            return self.tool_call(tools, None, "browser_use", {"action": "navigate", "url": url})
        if tag in ("browse", "download"):
            return self.stream_text("The page is open in the browser." if tag == "browse" else "The tickets file downloaded.",
                                    delay=0.6 if tag == "browse" else 0.01, size=4)
        if tag == "docstool" and not after_tool:
            # A project tool (senko-docs) asks once per chat before it runs (OffloadPermissionManager, askOnce).
            self.chunk({"content": "Let me look at your documents."})
            return self.tool_call(tools, "senko-docs list")
        if tag == "docstool":
            return self.stream_text("You have no documents yet.")
        if tag in ("tools", "toolfail", "toolslow") and not after_tool:
            self.chunk({"content": "Let me check the workspace first."})
            cmd = {"tools": "ls -la && echo 'packing list ready'", "toolfail": "cat /nonexistent/packing.txt",
                   "toolslow": "sleep 300"}[tag]
            return self.tool_call(tools, cmd)
        if tag in ("tools", "toolfail", "toolslow"):
            return self.stream_text("The workspace is ready. I listed its files above.")
        if tag == "cards":
            return self.stream_text(cards(), size=64)
        if tag == "cardsbad":
            return self.stream_text("Here is the forecast.\n\n" + fence("weather", read(f"{BLOCKS}/weather/fixtures/malformed.json"))
                                    + "\n\n" + fence("chart", read(f"{BLOCKS}/chart/fixtures/malformed.json")))
        if tag == "cardsslow":
            text = "Here is the forecast.\n\n```weather\n" + read(f"{BLOCKS}/weather/fixtures/valid.json")
            # The whole block arrives (the card draws) but the turn never finishes: the card's streaming state.
            self.stream_text(text, size=40)
            time.sleep(300)
            return
        if tag == "map":
            return self.stream_text("Here is the walk from the Zócalo to Bellas Artes.\n\n"
                                    + fence("map", read(f"{ROOT}/src/shared/maps/fixtures/block_valid.json")))
        if tag == "mapslow":
            text = "Here is the walk from the Zócalo to Bellas Artes.\n\n" + fence("map", read(f"{ROOT}/src/shared/maps/fixtures/block_valid.json"))
            # The whole block arrives (the card draws) but the turn never finishes: the card's streaming state.
            self.stream_text(text, size=40)
            time.sleep(300)
            return
        if tag == "link":
            return self.stream_text("I found the page: [Example Domain](https://example.com). "
                                    "The broken one is [this link](https://example.invalid/page).\n\n"
                                    + fence("artifact", read(f"{BLOCKS}/prompt_examples/artifact.json")))
        return self.stream_text(MARKDOWN)


ThreadingHTTPServer.daemon_threads = True
def silent_listener(port):
    """PORT+1 accepts connections and never answers (no TLS, no HTTP): an https clone stays in progress."""
    import socket, threading
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", port))
    server.listen(16)
    held = []
    def loop():
        while True:
            conn, _ = server.accept()
            held.append(conn)
            del held[:-32]
    threading.Thread(target=loop, daemon=True).start()


try:
    silent_listener(PORT + 1)
except OSError:
    pass
ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
PY
  LLM_PID=$!
fi

# The loopback build machine (a test key only; nothing listens beyond 127.0.0.1).
SSH_ENV=""
if [[ "${SENKO_TOUR_SSH:-}" == 1 ]]; then
  MAIN=$(cd "$(git -C "$W" rev-parse --git-common-dir)/.." && pwd)
  BIN="$MAIN/deps/.cache/core-target/fast/examples/code_ssh_test_server"
  LSP="$MAIN/deps/.cache/core-target/fast/senko-fake-lsp"
  [[ -x "$BIN" && -x "$LSP" ]] || { echo "build code_ssh_test_server and senko-fake-lsp first (scripts/tests/code_ssh_test_server.sh)" >&2; exit 2; }
  rm -rf "$SSH_STATE"; mkdir -p "$SSH_STATE/tmp"
  TMPDIR="$SSH_STATE/tmp" "$BIN" "$SSH_STATE" 4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb > "$SSH_STATE/server.log" 2>&1 &
  SSH_PID=$!
  for _ in $(seq 1 100); do [[ -f "$SSH_STATE/server.json" ]] && break; sleep 0.1; done
  LSP_HOME=$(find "$SSH_STATE/tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
  FIXTURES="$W/src/shared/code/lsp-fixtures"
  mkdir -p "$LSP_HOME/tools"
  printf '#!/bin/sh\necho $$ >> "$HOME/lsp-runs"\nexec %s "$HOME/lsp-script.json"\n' "'$LSP'" > "$LSP_HOME/tools/pyright-langserver"
  chmod 755 "$LSP_HOME/tools/pyright-langserver"
  cp "$FIXTURES/basic.json" "$LSP_HOME/lsp-script.json"
  printf 'PATH="$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin"\nexport PATH\n' > "$LSP_HOME/.profile"
  printf '{"home":"%s","fixtures":"%s"}\n' "$LSP_HOME" "$FIXTURES" > "$SSH_STATE/lsp.json"
  SSH_ENV="$SSH_STATE"
fi

camel() { python3 -c 'import sys; print("test" + "".join(p[:1].upper() + p[1:] for p in sys.argv[1].split("-")))' "$1"; }

run_once() { # <label> <log> <resume 0|1> <only-testing...>
  local label=$1 log=$2 resume=$3; shift 3
  local only=()
  for t in "$@"; do only+=("-only-testing:SenkoUITests/StyleTourUITests/$t"); done
  env TEST_RUNNER_SENKO_TOUR_REQ="$REQ" TEST_RUNNER_SENKO_TOUR_OUT="$OUT" TEST_RUNNER_SENKO_TOUR_MANIFEST="$MANIFEST" \
      TEST_RUNNER_SENKO_TOUR_NOTES="$NOTES" TEST_RUNNER_SENKO_TOUR_DEVICE="$KEY" TEST_RUNNER_SENKO_TOUR_SECTIONS="$SECTIONS" \
      TEST_RUNNER_SENKO_TOUR_PROBE="${SENKO_TOUR_PROBE:-}" TEST_RUNNER_SENKO_TOUR_ONLY="${SENKO_TOUR_ONLY:-}" \
      TEST_RUNNER_SENKO_TOUR_RESUME="$resume" TEST_RUNNER_CODE_SSH_SERVER="$SSH_ENV" \
      xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "platform=iOS Simulator,id=$UDID" \
      -parallel-testing-enabled NO \
      -resultBundlePath "$LOGS/ios-$KEY-$label-$(date +%Y%m%d-%H%M%S).xcresult" \
      "${only[@]}" > "$log" 2>&1 &
  XCB_PID=$!
  local limit=${SENKO_TOUR_TIMEOUT:-3600} t=0 finished=0
  while kill -0 "$XCB_PID" 2>/dev/null; do
    sleep 5; t=$((t + 5))
    # xcodebuild can hang for minutes after the test ends (seen: a stack dump, then nothing; SIGINT does not end
    # it); the results are already in the log. It is killed only after the test case has ended: a kill during a
    # test has shut the simulator down, which loses a Duo's unfolded state (only the user can unfold it again).
    if grep -qE "Test Case '-\[SenkoUITests.StyleTourUITests .*\]' (passed|failed|skipped)|\*\* TEST" "$log"; then
      finished=$((finished + 5))
      [[ $finished -ge ${SENKO_TOUR_EXIT_GRACE:-30} ]] && { kill "$XCB_PID" 2>/dev/null || true; break; }
    fi
    [[ $t -ge $limit ]] && { echo "timeout in $label" >&2; kill "$XCB_PID" 2>/dev/null || true; break; }
  done
  wait "$XCB_PID" 2>/dev/null || true
  XCB_PID=""
}

run_tests() { # <label> <only-testing...>
  local label=$1; shift
  local log="$LOGS/ios-$KEY-$label.log"
  rm -f "$LOGS/ios-progress-$label.txt" "$log"
  echo "running $label (log: $log)"
  local attempt resume=0
  for attempt in 1 2 3 4 5 6 7 8; do
    run_once "$label" "$log.$attempt" "$resume" "$@"
    cat "$log.$attempt" >> "$log"; rm -f "$log.$attempt"
    grep -E "Test Case .*(passed|failed|skipped)|error: -\[" "$log" | tail -3 | cut -c1-240 | sed 's/^/  /' || true
    # A section ends with its completion marker; probes and skips have none.
    if grep -q "SENKO_TOUR_COMPLETE $label" "$log" || [[ "$label" == probe ]] || grep -q "skipped (" "$log"; then break; fi
    echo "  $label stopped early (attempt $attempt); resuming"
    resume=1
  done
}

if [[ -n "${SENKO_TOUR_PROBE:-}" ]]; then
  run_tests probe testProbe
elif [[ -z "$SECTIONS" ]]; then
  ALL=$(python3 -c 'import json,sys; print(" ".join(s["id"] for s in json.load(open(sys.argv[1]))["surfaces"]))' "$MANIFEST")
  for s in $ALL; do
    m=$(camel "$s")
    grep -q "func $m()" "$DRIVER_SRC" && run_tests "$s" "$m"
  done
else
  for s in ${SECTIONS//,/ }; do
    inner_ok || { echo "the Duo's inner display went black (folded?): stopping before $s" >&2; exit 3; }
    m=$(camel "$s")
    # Some surfaces are walked inside another surface's test (media-previews: testChat's attachments walk).
    if ! grep -q "func $m()" "$DRIVER_SRC"; then
      case "$s" in
        media-previews) echo "media-previews is walked by testChat (attachments): running chat"; s=chat; m=testChat ;;
        *) echo "no test for section $s ($m): skipped" >&2; continue ;;
      esac
    fi
    run_tests "$s" "$m"
  done
fi

echo "captures: $(find "$OUT" -name '*.png' | wc -l | tr -d ' ') PNGs under $OUT"
