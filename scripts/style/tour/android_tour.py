#!/usr/bin/env python3
"""Style 1.0 Android walk: drives the Senko debug build over adb and captures every screen in the manifest.

    android_tour.py --serial emulator-5602 --device phone [--sections settings,home] [--appearances light,dark]
    android_tour.py --serial emulator-5602 --device phone --samples          # largest-text and rtl samples
    android_tour.py --serial emulator-5602 --device phone --probe            # print what is on screen now

Writes build/style/captures/android/<device>/<surface>/<screen>__<state>__<appearance>.png with a sidecar
<same name>.json ({screen, state, appearance, platform, device, scale, size, elements}), elements from
`uiautomator dump`, frames in dp. Screens or states that cannot be reached are recorded in
build/style/walk-notes-android.json. Re-running a section overwrites its captures and its notes (idempotent).

Driving rules: taps by uiautomator text or content-desc (Compose testTags are not resource ids); the app starts
from com.usesenko.app/.MainActivityIconAuto; appearance via `cmd uimode night`; never Back right after typing.
"""
import argparse
import hashlib
import io
import json
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
MANIFEST = REPO / "scripts/style/surfaces.json"
OUT = REPO / "build/style/captures/android"
NOTES = REPO / "build/style/walk-notes-android.json"
LOGS = REPO / "build/style/logs"
PKG = "com.usesenko.app"
LAUNCH = f"{PKG}/.MainActivityIconAuto"
INNER_DISPLAY = {"tablet": "4619827259835644672"}


class Skip(Exception):
    """A screen or state cannot be reached; the message is the specific reason recorded in the notes."""


class Dev:
    def __init__(self, serial, device):
        self.serial, self.device = serial, device
        self.display = INNER_DISPLAY.get(device)
        self.scale = int(self.sh("wm density").split()[-1]) / 160.0
        self.appearance = None
        self._nodes = None
        self.log = None

    # ---- adb ---------------------------------------------------------------------------------------------
    def adb(self, *args, binary=False, timeout=60):
        out = subprocess.run(["adb", "-s", self.serial, *args], capture_output=True, timeout=timeout)
        return out.stdout if binary else out.stdout.decode("utf-8", "replace")

    def sh(self, cmd, timeout=60):
        return self.adb("shell", cmd, timeout=timeout)

    def say(self, msg):
        line = f"[{time.strftime('%H:%M:%S')}] {self.device} {msg}"
        print(line, flush=True)
        if self.log:
            self.log.write(line + "\n")
            self.log.flush()

    # ---- screen ------------------------------------------------------------------------------------------
    def screencap(self):
        args = ["exec-out", "screencap"] + (["-d", self.display] if self.display else []) + ["-p"]
        for _ in range(5):
            data = self.adb(*args, binary=True)
            if data[:8] == b"\x89PNG\r\n\x1a\n":
                return data
            time.sleep(0.5)
        raise RuntimeError("screencap did not return a PNG")

    def stable_png(self, timeout=8.0):
        """Screenshot once two frames in a row (0.6 s apart) differ by under 0.3% of pixels (cursor blink ok)."""
        from PIL import Image, ImageChops
        prev = None
        end = time.time() + timeout
        while True:
            data = self.screencap()
            img = Image.open(io.BytesIO(data)).convert("RGB")
            if prev is not None:
                small = (img.width // 4, img.height // 4)
                diff = ImageChops.difference(img.resize(small), prev.resize(small)).convert("L")
                changed = sum(1 for p in diff.getdata() if p > 24)
                if changed < 0.003 * small[0] * small[1] or time.time() > end:
                    return data, img
            prev = img
            time.sleep(0.6)

    def dump(self, retries=8):
        out = ""
        for i in range(retries):
            try:
                out = self.sh("uiautomator dump /sdcard/tour.xml 2>&1", timeout=15)
            except subprocess.TimeoutExpired:
                self.say("uiautomator dump timed out; retrying")
                self.sh("pkill -f uiautomator; pkill uiautomator", timeout=15)
                out = "timeout"
                continue
            if "dumped to" in out:
                xml = self.adb("exec-out", "cat", "/sdcard/tour.xml")
                try:
                    root = ET.fromstring(xml)
                except ET.ParseError:
                    time.sleep(0.5)
                    continue
                self._nodes = [n for n in root.iter("node")]
                return self._nodes
            time.sleep(0.6 + 0.3 * i)
        raise RuntimeError(f"uiautomator dump kept failing: {out.strip()[:200]}")

    def fast_nodes(self):
        """Nodes of the app's main window from the debug RPC view tree (about 0.5 s, against 2-5 s for
        uiautomator). Dialogs, sheets and menus live in other windows, so callers fall back to dump()."""
        try:
            tree = self.rpc("debug.viewTree", maxDepth=120)
        except Exception:
            return []
        out = []

        def walk(n):
            b = n.get("bounds") or {}
            if n.get("text") or n.get("description"):
                e = ET.Element("node")
                e.set("text", str(n.get("text") or ""))
                e.set("content-desc", str(n.get("description") or ""))
                e.set("bounds", f"[{b.get('left', 0)},{b.get('top', 0)}][{b.get('right', 0)},{b.get('bottom', 0)}]")
                out.append(e)
            for c in (n.get("children") or []) + (n.get("compose") or []):
                walk(c)
        walk(tree)
        return out

    @staticmethod
    def bounds(node):
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
        return x1, y1, x2, y2

    def find(self, text=None, desc=None, contains=False, nodes=None, clickable_only=False):
        nodes = nodes if nodes is not None else self.dump()
        res = []
        for n in nodes:
            for want, attr in ((text, "text"), (desc, "content-desc")):
                if want is None:
                    continue
                got = n.get(attr) or ""
                wants = want if isinstance(want, (list, tuple)) else [want]
                for w in wants:
                    ok = (w.lower() in got.lower()) if contains else (got == w)
                    if ok and got:
                        x1, y1, x2, y2 = self.bounds(n)
                        if x2 > x1 and y2 > y1 and (not clickable_only or n.get("clickable") == "true"):
                            res.append(n)
        return res

    def has(self, text=None, desc=None, contains=False):
        return bool(self.find(text, desc, contains))

    def wait_for(self, text=None, desc=None, contains=False, timeout=12.0):
        end = time.time() + timeout
        while time.time() < end:
            hits = self.find(text, desc, contains)
            if hits:
                return hits[0]
            time.sleep(0.7)
        return None

    def tap_xy(self, x, y):
        self.sh(f"input tap {int(x)} {int(y)}")

    def tap_node(self, node):
        x1, y1, x2, y2 = self.bounds(node)
        self.tap_xy((x1 + x2) / 2, (y1 + y2) / 2)

    def tap(self, text=None, desc=None, contains=False, timeout=10.0, index=0, settle=1.0, required=True):
        end = time.time() + timeout
        while True:
            hits = self.find(text, desc, contains)
            if len(hits) > index:
                self.tap_node(hits[index])
                time.sleep(settle)
                return True
            if time.time() > end:
                if required:
                    raise Skip(f"control '{text or desc}' was not on screen")
                return False
            time.sleep(0.7)

    def long_press(self, text=None, desc=None, contains=False, node=None, ms=900):
        node = node if node is not None else self.wait_for(text, desc, contains)
        if node is None:
            raise Skip(f"control '{text or desc}' was not on screen")
        x1, y1, x2, y2 = self.bounds(node)
        x, y = (x1 + x2) // 2, (y1 + y2) // 2
        self.sh(f"input swipe {x} {y} {x} {y} {ms}")
        time.sleep(1.0)

    def type(self, text):
        # input text: spaces must be %s; keep fixture strings plain ASCII
        self.sh("input text " + "'" + text.replace(" ", "%s").replace("'", "") + "'")
        time.sleep(0.8)

    def key(self, code):
        self.sh(f"input keyevent {code}")
        time.sleep(0.8)

    def back(self):
        self.key("KEYCODE_BACK")

    def hide_keyboard(self):
        if "mInputShown=true" in self.sh("dumpsys input_method | grep mInputShown"):
            self.key("KEYCODE_ESCAPE")

    def wait_healthy(self, limit=600):
        """On an overloaded host the emulator's system_server can restart ("Can't find service: window"): wait until
        the window manager answers again before the next screen."""
        end = time.time() + limit
        while True:
            try:
                out = subprocess.run(["adb", "-s", self.serial, "shell", "wm size"], capture_output=True,
                                     timeout=20, text=True).stdout
                if "size" in out:
                    return
            except subprocess.TimeoutExpired:
                pass
            if time.time() > end:
                raise RuntimeError("the emulator did not recover within 10 minutes")
            self.say("emulator not answering; waiting")
            time.sleep(10)

    def dismiss_anr(self):
        """The busy host sometimes makes Android show "Senko isn't responding"; choose Wait and let it recover."""
        for _ in range(3):
            hits = [n for n in self.dump() if "isn't responding" in (n.get("text") or "") or
                    "isn’t responding" in (n.get("text") or "")]
            if not hits:
                return
            self.say("ANR dialog: tapping Wait")
            wait = self.find(text="Wait")
            if wait:
                self.tap_node(wait[0])
            time.sleep(4)
        raise RuntimeError("the app stayed unresponsive (ANR dialog)")

    def keyboard_overlaps(self, node):
        # the view tree knows nothing of the keyboard window; a node under it is not tappable
        return False

    def keyboard_shown(self):
        return "mInputShown=true" in self.sh("dumpsys input_method | grep mInputShown")

    # ---- clipboard privacy: the emulator copies the Mac clipboard into the guest, and Gboard offers recent clips as
    # chips in its suggestion row, so a keyboard capture could show host text (a shell command, a phone number) ----
    clipboard_off = False  # set once Gboard's own Clipboard switch was seen off in its settings

    def ime_package(self):
        cur = self.sh("settings get secure default_input_method").strip()
        return cur.split("/")[0] if "/" in cur else ""

    def gboard_clipboard_off(self):
        """Turn off Gboard's clipboard (Gboard settings > Clipboard > the page's switch), so it offers no clip chips.
        The settings activity comes from the IME's own record (ime list -a). Confirms the switch is off afterwards;
        returns False (and keyboard states are then refused) when that cannot be confirmed."""
        pkg = self.ime_package()
        info = self.sh("ime list -a")
        block = next((b for b in re.split(r"\n(?=\S)", info) if b.startswith(pkg + "/")), "") if pkg else ""
        m = re.search(r"mSettingsActivityName=(\S+)", block)
        if not m:
            self.say("CLIPBOARD the keyboard's settings activity is not listed; keyboard states will be refused")
            return False
        try:
            self.sh(f"am start -W -n {pkg}/{m.group(1)}")
            time.sleep(2)
            # Gboard reopens on the page last shown: already on Clipboard when its suggestions-bar switch is listed
            if not self.find(text="recently copied", contains=True):
                try:
                    row = self.scroll_to(text="Clipboard", max_swipes=4)
                except Skip:
                    self.say("CLIPBOARD the keyboard settings showed no Clipboard page; keyboard states will be refused")
                    return False
                self.tap_node(row)
                time.sleep(1.5)
            for _ in range(2):
                switches = [n for n in self.dump() if n.get("checkable") == "true"]
                if not switches:
                    break
                top = min(switches, key=lambda n: self.bounds(n)[1])  # the page's first switch: Use clipboard
                if top.get("checked") != "true":
                    self.clipboard_off = True
                    self.say("CLIPBOARD Gboard clipboard is off")
                    return True
                self.tap_node(top)
                time.sleep(1.0)
            self.say("CLIPBOARD Gboard's clipboard switch could not be turned off; keyboard states will be refused")
            return False
        finally:
            self.key("KEYCODE_HOME")

    def ime_nodes(self):
        """The soft keyboard window's nodes, or None when this device's uiautomator dumps only the app's window.
        `uiautomator dump --windows FILE` dumps every window where supported; elsewhere the option is ignored and the
        dump holds no node of the keyboard's package, which is what is checked."""
        pkg = self.ime_package()
        try:
            out = self.sh("uiautomator dump --windows /sdcard/ime.xml 2>&1", timeout=20)
        except subprocess.TimeoutExpired:
            return None
        if "dumped to" not in out or not pkg:
            return None
        try:
            root = ET.fromstring(self.adb("exec-out", "cat", "/sdcard/ime.xml"))
        except ET.ParseError:
            return None
        nodes = [n for n in root.iter("node") if n.get("package") == pkg]
        return nodes or None

    def clipboard_guard(self):
        """Refuse a keyboard capture that could show clipboard text. Gboard's clipboard must have been seen off; where
        the keyboard window can be read, any node with clip-like text in it (digits, spaces, @, /, :, an ellipsis, or
        a long string: word suggestions are single words) stops the capture. The text itself is never logged."""
        if not self.clipboard_off:
            raise Skip("Gboard's clipboard was not confirmed off, so a keyboard capture could show the host clipboard")
        nodes = self.ime_nodes()
        if not nodes:
            return
        # only the suggestion row above the keys: the keys carry their own hint digits (q = 1, w = 2 ...)
        keys = [self.bounds(n)[1] for n in nodes if re.search(r"key_pos_\d", n.get("resource-id") or "")]
        top = min(keys) if keys else None
        chips = [n for n in nodes if (n.get("text") or "") and (top is None or self.bounds(n)[3] <= top) and
                 (re.search(r"[\d\s@/:…]", n.get("text")) or len(n.get("text")) > 24)]
        if chips:
            raise Skip(f"the keyboard showed {len(chips)} clipboard-like chip(s) in its suggestion row")

    def size_px(self):
        if not hasattr(self, "_size"):
            w, h = self.sh("wm size").split("Physical size:")[1].split()[0].split("x")
            self._size = (int(w), int(h))
        return self._size

    def swipe(self, x1, y1, x2, y2, ms=400):
        self.sh(f"input swipe {int(x1)} {int(y1)} {int(x2)} {int(y2)} {ms}")
        time.sleep(1.0)

    def scroll_down(self, frac=0.5):
        self.hide_keyboard()  # a swipe over the keyboard would gesture-type into the focused field
        w, h = self.size_px()
        self.swipe(w / 2, h * 0.75, w / 2, h * (0.75 - frac))

    def scroll_up(self, frac=0.5):
        self.hide_keyboard()
        w, h = self.size_px()
        self.swipe(w / 2, h * 0.3, w / 2, h * (0.3 + frac))

    def scroll_to(self, text=None, desc=None, contains=False, max_swipes=10, up_first=False):
        for _ in range(max_swipes):
            hits = self.find(text, desc, contains)
            if hits:
                return hits[0]
            self.scroll_down(0.4)
        raise Skip(f"row '{text or desc}' not found after scrolling")

    # ---- app ---------------------------------------------------------------------------------------------
    def set_appearance(self, appearance, settle=1.5):
        self.sh(f"cmd uimode night {'yes' if appearance == 'dark' else 'no'}")
        self.appearance = appearance
        time.sleep(settle)

    def launch(self):
        # force-stop, then NEW_TASK | CLEAR_TASK: a warm start, or a plain start after force-stop, restores the
        # last screen's back stack instead of Home
        self.sh(f"am force-stop {PKG}")
        time.sleep(0.3)
        # NEW_TASK | CLEAR_TASK: a plain start after force-stop restores the last screen's back stack
        self.sh(f"am start -W -f 0x10008000 -n {LAUNCH}")
        time.sleep(2.0)
        # the wide layout focuses History search a moment after launch and raises the keyboard: wait, hide it
        end = time.time() + (6 if self.device == "tablet" else 0)
        while time.time() < end and not self.keyboard_shown():
            time.sleep(0.5)
        self.hide_keyboard()

    def link(self, uri):
        """Open a senko:// deep link (DeepLinkHandler) in a fresh app process."""
        self.sh(f"am force-stop {PKG}")
        time.sleep(0.3)
        self.sh(f"am start -W -f 0x10008000 -a android.intent.action.VIEW -d '{uri}' {PKG}")
        time.sleep(2.5)

    # ---- debug RPC (debug builds only: DebugServer on device loopback port 5321, reached through adb forward) ----
    @property
    def rpc_port(self):
        return 15000 + int(self.serial.split("-")[1])

    def rpc(self, method, **params):
        import urllib.request
        self.adb("forward", f"tcp:{self.rpc_port}", "tcp:5321")
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
        req = urllib.request.Request(f"http://127.0.0.1:{self.rpc_port}/", body, {"Content-Type": "application/json"})
        for attempt in range(10):
            try:
                # a request sent while the app is still starting can hang: short timeout except for model runs
                with urllib.request.urlopen(req, timeout=180 if method == "chat.prompt" else 25) as r:
                    out = json.loads(r.read())
                break
            except OSError:
                try:
                    running = self.sh(f"pidof {PKG}").strip()
                except subprocess.TimeoutExpired:  # the swapping host stalls adb: wait it out, then ask again
                    self.wait_healthy()
                    continue
                if attempt in (1, 5) and not running:
                    self.say("app not running (the DebugServer lives in it): launching")
                    self.launch()
                    self.adb("forward", f"tcp:{self.rpc_port}", "tcp:5321")
                time.sleep(2)
        else:
            raise RuntimeError(f"debug RPC {method} unreachable")
        if "error" in out:
            raise RuntimeError(f"rpc {method}: {out['error']}")
        return out["result"]


# ---- fixture model server ----------------------------------------------------------------------------------
# A local OpenAI-compatible server with canned fixture replies, so chats can be seeded without any real account
# or key. The app reaches it from the emulator at http://10.0.2.2:<port>, added as a custom provider.
FIXTURE_PORT = 18090
SH = "files/senko-global/shared"  # app data: the shared Documents, Images and Code folders (run-as paths)
FLAGS = REPO / "build/style/fixtures/flags"  # slow-models, fail-models, slow-replies: set by flag:+name steps
BLOCKS = REPO / "src/shared/blocks"


def fixture_block(name):
    for p in (BLOCKS / name / "fixtures/valid.json", BLOCKS / "prompt_examples" / f"{name}.json"):
        if p.exists():
            return f"```{name}\n{json.dumps(json.loads(p.read_text()))}\n```"
    return ""


ROUTE_ID = "r_5a3e1f000001"
ROUTE_PTS = [(48.8606, 2.3376), (48.8611, 2.3410), (48.8620, 2.3445), (48.8634, 2.3470), (48.8656, 2.3212)][:4]


def polyline6(points):
    """Google polyline encoding at 1e6 precision (the format of Senko route files)."""
    out, plat, plon = [], 0, 0
    for lat, lon in points:
        for v, prev in ((round(lat * 1e6), plat), (round(lon * 1e6), plon)):
            d = v - prev
            d = ~(d << 1) if d < 0 else d << 1
            while d >= 0x20:
                out.append(chr((0x20 | (d & 0x1f)) + 63))
                d >>= 5
            out.append(chr(d + 63))
        plat, plon = round(lat * 1e6), round(lon * 1e6)
    return "".join(out)


def route_file():
    a, b = ROUTE_PTS[0], ROUTE_PTS[-1]
    return {"id": ROUTE_ID, "mode": "walking", "distance_m": 950, "duration_s": 720, "polyline": polyline6(ROUTE_PTS),
            "from": {"lat": a[0], "lon": a[1], "title": "Sample museum"},
            "to": {"lat": b[0], "lon": b[1], "title": "Sample cafe"},
            "steps": [{"instruction": "Head east along the garden path", "distance_m": 300},
                      {"instruction": "Turn left at the fountain", "distance_m": 400},
                      {"instruction": "Arrive at the cafe on the right", "distance_m": 250}]}


def fixture_reply(prompt):
    p = prompt.lower()
    if "cards" in p:
        names = ["weather", "stock", "score", "recipe", "trip", "agenda", "checklist", "chart", "table", "receipt",
                 "contact", "countdown", "clock", "track", "home", "health", "sense", "choices", "document",
                 "artifact"]
        return "Here are the sample cards.\n\n" + "\n\n".join(b for b in map(fixture_block, names) if b), None
    if "broken card" in p:  # a weather block whose JSON is cut short: the card cannot be drawn
        return ("This card did not come through.\n\n```weather\n{\"v\": 1, \"location\": {\"name\": \"Sample "
                "City\", \"lat\": 19.4\n```"), None
    if "trip guide links" in p:
        # each link is a paragraph of its own, so a tap at the paragraph's centre lands on the link
        return (f"Here are the guides for the weekend.\n\n[Sample trip guide](http://10.0.2.2:{FIXTURE_PORT}/page)"
                f"\n\n[Old trip guide](http://10.0.2.2:9/old-guide)", None)
    if "on a map" in p:
        block = {"routes": [f"senko://maps/{ROUTE_ID}.json"],
                 "pins": [{"lat": ROUTE_PTS[0][0], "lon": ROUTE_PTS[0][1], "title": "Sample museum"},
                          {"lat": ROUTE_PTS[-1][0], "lon": ROUTE_PTS[-1][1], "title": "Sample cafe"}]}
        return "Here is the walk from the museum to the cafe.\n\n```map\n" + json.dumps(block) + "\n```", None
    if "photos from the trip" in p:
        return "Lovely pictures. The beach one would make a good cover for the trip album.", None
    if "at length" in p:  # over ThinkingRules.HARD_CAP (100K chars): the header opens the full-text viewer
        step = ("Step {}: compare the train and the bus for the museum day, check the prices and the walking time "
                "between the stations, then note which option leaves more time at the museum. ")
        return ("After weighing every option, the train is the better choice for the museum day.",
                "".join(step.format(i) for i in range(1, 760)))
    if "opening hours" in p:
        return "The museum opens at 10:00 and closes at 18:00; Saturday entry is 12 EUR.", None
    if "summar" in p or "compact" in p:
        return "The user planned a weekend trip: museum on Saturday, park walk on Sunday, budget 12 EUR.", None
    if "odd numbers" in p:
        return ("The sum of the first ten odd numbers is **100**, because the first *n* odd numbers add up to n².",
                "The odd numbers are 1, 3, 5, 7, 9, 11, 13, 15, 17 and 19. Pairing them from the outside in gives "
                "five pairs of 20, so the total is 100. This matches the identity that the first n odd numbers "
                "sum to n squared.")
    if "title" in p or "short title" in p:
        return "Sample trip plan", None
    return ("## Weekend plan\n\nA sample answer with **bold**, *italic* and `inline code`.\n\n"
            "1. Pack the bags\n2. Check the train times\n3. Book the museum\n\n"
            "| Day | Plan | Cost |\n|---|---|---|\n| Saturday | Museum | 12 EUR |\n| Sunday | Park walk | 0 EUR |\n\n"
            "```python\ndef total(costs):\n    return sum(costs)\n\nprint(total([12, 0]))\n```\n\n"
            "> Tip: trains fill up early on Saturdays.", None)


FIXTURE_PAGE = """<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sample trip guide</title><style>body{font-family:sans-serif;margin:24px;line-height:1.5;color:#222}
h1{color:#a0401f}.card{border:1px solid #ddd;border-radius:12px;padding:12px;margin:12px 0}</style></head>
<body><h1>Sample trip guide</h1><p>A fixture page served on the host for the Style 1.0 walk.</p>
<div class="card"><b>Saturday</b><br>Museum, 10:00 - 13:00</div><div class="card"><b>Sunday</b><br>Park walk</div>
<p><a href="/page?2">Next page</a></p></body></html>"""

FIXTURE_TOOL_CALLS = [
    ("file_write", {"tool_title": "Write sample notes", "path": "/root/sample-notes.md",
                    "content": "# Sample notes\n\n- Pack the bags\n- Check the train times\n"}),
    ("shell_execute", {"tool_title": "List the home folder", "command": "ls -la /root"}),
    ("memory_write", {"tool_title": "Remember answer style",
                      "content": "## Answer style\nThe user prefers short answers with lists."}),
]


def serve_fixtures(port=FIXTURE_PORT):
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _json(self, obj, code=200):
            data = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path.startswith("/slow/"):  # a server that takes its time (clone and import loading states)
                time.sleep(20)
                return self._json({"error": "not found"}, 404)
            if self.path.rstrip("/").endswith("/models") and (FLAGS / "fail-models").exists():
                return self._json({"error": {"message": "Fixture server error (sample)", "type": "server_error"}}, 500)
            if self.path.rstrip("/").endswith("/models") and (FLAGS / "slow-models").exists():
                time.sleep(8)
            if self.path.rstrip("/").endswith("/models"):
                self._json({"object": "list", "data": [{"id": "fixture-chat", "object": "model", "owned_by": "fixture"},
                                                       {"id": "fixture-think", "object": "model", "owned_by": "fixture"}]})
            elif self.path.startswith("/download"):  # a file the browser downloads (Downloads list)
                data = b"Day,Plan,Cost\nSaturday,Museum,12\nSunday,Park walk,0\n"
                self.send_response(200)
                self.send_header("Content-Type", "text/csv")
                self.send_header("Content-Disposition", 'attachment; filename="trip-budget.csv"')
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            elif self.path.startswith("/page"):
                if "slow" in self.path or (FLAGS / "slow-page").exists():  # browser / web preview loading states
                    time.sleep(12)
                data = FIXTURE_PAGE.encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            else:
                self._json({"ok": True})

        def do_POST(self):
            n = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(n) or b"{}")
            msgs = body.get("messages") or []
            last = ""
            for m in reversed(msgs):
                if m.get("role") == "user":
                    c = m.get("content")
                    last = c if isinstance(c, str) else " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                    break
            sysmsg = " ".join(str(m.get("content")) for m in msgs if m.get("role") == "system")
            if "sample error" in last.lower() or body.get("model") == "fixture-image":
                # the image model answers with an error (quick test error state)
                return self._json({"error": {"message": "Fixture server error (sample)", "type": "server_error"}}, 500)
            if body.get("tools"):
                (REPO / "build/style/fixture-tools.json").write_text(json.dumps(body["tools"], indent=1))
            with open(REPO / "build/style/fixture-requests.jsonl", "a") as f:
                f.write(json.dumps({"tools": [t.get("function", {}).get("name") for t in body.get("tools") or []], "n": len(msgs), "sys": sysmsg[:300],
                                    "last": last[:300], "keys": sorted(body)}) + "\n")
            if not body.get("tools") and "generate concise titles" in sysmsg.lower():
                last = last.split("Based on the following conversation")[-1]
                low = last.lower()
                title = ("Odd numbers sum" if "odd" in low else "Sample cards" if "cards" in low else
                         "Sample notes" if "save my notes" in low else
                         "Trip guide links" if "guide links" in low else "Museum route" if "on a map" in low else
                         "Trip photos" if "photos" in low else "Museum day notes" if "museum day" in low else
                         "Failing check" if "failing check" in low else "Long thinking" if "at length" in low else "Packing list" if "packing" in low else "Ticket check" if "check back" in low else "Broken card" if "broken card" in low else "Slow check" if "slow check" in low else "Ticket reminder" if "remind me" in low else "Trip check" if "trip check" in low else "Calendar check" if "my calendar" in low else
                         "Sample essay" if "long essay" in low else "Weekend trip plan")
                text, reasoning = json.dumps({"title": title, "category": "travel"}), None
            else:
                text, reasoning = fixture_reply(last)
            calls = None
            user_turn = msgs and msgs[-1].get("role") == "user"
            if "save my notes" in last.lower() and user_turn:
                calls = FIXTURE_TOOL_CALLS
            elif "failing check" in last.lower() and user_turn:
                calls = [("shell_execute", {"tool_title": "Read the missing report",
                                            "command": "cat /root/missing-report.txt"})]
            elif "check back" in last.lower() and user_turn:  # senko-wait: the chat shows the wait banner
                calls = [("shell_execute", {"tool_title": "Wait two hours",
                                            "command": "senko-wait in 2h --note 'Check the museum tickets'"})]
            elif "remind me" in last.lower() and user_turn:
                # a scheduled notification (ScheduledNotificationStore): Home lists it under Reminders
                calls = [("shell_execute", {"tool_title": "Schedule a reminder",
                                            "command": "android-notification schedule --title 'Museum tickets' "
                                                       "--body 'Check the museum tickets' --after 86400"})]
            elif "my calendar" in last.lower() and user_turn:
                # android-calendar is a gated command (OffloadGate.commandPermissions, Calendar row = Ask): the chat
                # shows the Permission Request dialog before it runs
                calls = [("shell_execute", {"tool_title": "Read this week's calendar",
                                            "command": "android-calendar list"})]
            elif "trip check" in last.lower() and user_turn:  # Code's Ask Senko: one command, drawn as a command card
                calls = [("shell_execute", {"tool_title": "Run the trip check", "command": "python3 app.py"})]
            elif "slow check" in last.lower() and user_turn:
                calls = [("shell_execute", {"tool_title": "Count to sixty slowly",
                                            "command": "for i in $(seq 1 60); do echo $i; sleep 1; done"})]
            elif msgs and msgs[-1].get("role") == "tool":
                if "failing check" in last.lower():
                    text, reasoning = "The report file is missing, so there is nothing to read yet.", None
                elif "slow check" in last.lower():
                    text, reasoning = "Counted to sixty.", None
                elif "check back" in last.lower():
                    text, reasoning = "I will check the museum tickets again in two hours.", None
                elif "trip check" in last.lower():
                    text, reasoning = "app.py runs: the trip costs 12 in total.", None
                elif "remind me" in last.lower():
                    text, reasoning = "Done: I will remind you about the museum tickets tomorrow.", None
                elif "my calendar" in last.lower():
                    text, reasoning = "Your calendar has nothing this week.", None
                else:
                    text, reasoning = ("I saved **sample-notes.md** in your files, listed the folder and noted your "
                                       "preference for short answers."), None
            slow = "long essay" in last.lower() or "slowly" in last.lower() or (FLAGS / "slow-replies").exists()
            model = body.get("model", "fixture-chat")
            if not body.get("stream"):
                msg = {"role": "assistant", "content": text}
                if reasoning:
                    msg["reasoning_content"] = reasoning
                return self._json({"id": "fx", "object": "chat.completion", "model": model, "choices": [
                    {"index": 0, "message": msg, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 120, "completion_tokens": 80, "total_tokens": 200}})
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()

            def chunk(delta, finish=None, usage=None):
                obj = {"id": "fx", "object": "chat.completion.chunk", "model": model,
                       "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
                if usage:
                    obj["usage"] = usage
                self.wfile.write(f"data: {json.dumps(obj)}\n\n".encode())
                self.wfile.flush()
            try:
                if calls:
                    chunk({"role": "assistant", "content": None})
                    for i, (name, args) in enumerate(calls):
                        chunk({"tool_calls": [{"index": i, "id": f"call_{i}", "type": "function",
                                               "function": {"name": name, "arguments": json.dumps(args)}}]})
                    chunk({}, "tool_calls", {"prompt_tokens": 120, "completion_tokens": 40, "total_tokens": 160})
                    self.wfile.write(b"data: [DONE]\n\n")
                    self.wfile.flush()
                    return
                chunk({"role": "assistant", "content": ""})
                if reasoning:
                    for piece in re.findall(r".{1,40}" if len(reasoning) < 5000 else r".{1,4000}", reasoning, re.S):
                        chunk({"reasoning_content": piece})
                        time.sleep(0.6 if slow else 0.02)
                pieces = re.findall(r".{1,30}", text, re.S)
                for i, piece in enumerate(pieces):
                    chunk({"content": piece})
                    time.sleep(3.0 if slow else 0.01)
                chunk({}, "stop", {"prompt_tokens": 120, "completion_tokens": 80, "total_tokens": 200})
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
            except BrokenPipeError:
                pass

    ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()  # the emulator reaches it as 10.0.2.2


# ---- output -------------------------------------------------------------------------------------------------
def save_notes(device, mine):
    """Merge this device's notes into the shared file (phone and tablet runs may write it in turn)."""
    NOTES.parent.mkdir(parents=True, exist_ok=True)
    others = [n for n in json.loads(NOTES.read_text())] if NOTES.exists() else []
    others = [n for n in others if n["device"] != device]
    allnotes = others + mine
    allnotes.sort(key=lambda n: (n["device"], n["screen"], n["state"] or "", n["appearance"] or "", n.get("sample") or ""))
    NOTES.write_text(json.dumps(allnotes, indent=1) + "\n")


EDITOR_TAG_ROOTS = {"slides", "sheets", "docs", "images", "videos", "code"}


class Walk:
    def __init__(self, dev, manifest):
        self.d = dev
        self.manifest = manifest
        self.screens, self.surface_of = {}, {}
        for s in manifest["surfaces"]:
            for sc in s["screens"]:
                self.screens[sc["id"]] = sc
                self.surface_of[sc["id"]] = s["id"]
        old = json.loads(NOTES.read_text()) if NOTES.exists() else []
        self.notes = [n for n in old if n["device"] == dev.device]
        self.done = set()

    def wanted(self, screen_id):
        sc = self.screens[screen_id]
        return sc["unreachable"] is None and self.d.device in sc["devices"].get("android", [])

    def path(self, screen, state, appearance, sample=None):
        base = OUT / self.d.device
        if sample:
            return base / "samples" / f"{screen}__{sample}.png"
        return base / self.surface_of[screen] / f"{screen}__{state}__{appearance}.png"

    def _drop_note(self, screen, state, appearance):
        self.notes = [n for n in self.notes if not (n["screen"] == screen and n["state"] == state and
                      n["appearance"] in (appearance, None))]

    # -- capture ---------------------------------------------------------------------------------------------
    def shot(self, screen, state="populated", sample=None, wait=0.6, quick=False, _retry=False):
        d = self.d
        if screen not in self.screens:
            raise KeyError(f"unknown screen {screen}")
        if sample is None and not self.wanted(screen):
            return
        if sample is None and state not in self.screens[screen]["states"]:
            raise KeyError(f"{screen} has no state {state}")
        time.sleep(wait)
        if state != "keyboard":
            # the wide layout re-focuses History search and raises the keyboard on its own: Escape hides it without
            # navigating (twice, the first can land while the field is still taking focus)
            for _ in range(2):
                d.hide_keyboard()
                if not d.keyboard_shown():
                    break
                time.sleep(0.6)
            if d.keyboard_shown():
                # last resort: Back. It can pop the screen when the keyboard does not take it, so the target screen
                # must still be there afterwards: its landmark, or else most of the same elements as before
                before = {n.get("resource-id") or n.get("content-desc") or n.get("text") for n in d.dump()} - {"", None}
                d.back()
                time.sleep(0.8)
                if d.keyboard_shown():
                    raise Skip("the soft keyboard stayed up for a state that is drawn without it")
                if self._landmark is not None:
                    if self.locate(self._landmark, timeout=2.0, scroll=False) is None:
                        raise Skip(f"Back (to hide the keyboard) left the screen: its landmark '{self._landmark}' "
                                   "was gone")
                else:
                    after = {n.get("resource-id") or n.get("content-desc") or n.get("text") for n in d.dump()} - {"", None}
                    if before and len(before & after) < 0.8 * len(before):
                        raise Skip("Back (to hide the keyboard) left the screen: most of its elements were gone")
        elif "mInputShown=true" not in d.sh("dumpsys input_method | grep mInputShown"):
            # dialogs focus their field without raising the soft keyboard: tap the first text field, then check
            fields = [n for n in d.dump() if n.get("class", "").endswith("EditText")]
            if fields:
                d.tap_node(fields[0])
                time.sleep(1.5)
            if "mInputShown=true" not in d.sh("dumpsys input_method | grep mInputShown"):
                raise Skip("the soft keyboard did not appear")
        if state == "keyboard":
            d.clipboard_guard()
        if quick:  # transient states (loading): take the first frame, do not wait for the screen to settle
            from PIL import Image
            png = d.screencap()
            img = Image.open(io.BytesIO(png))
        else:
            png, img = d.stable_png()
        nodes = d.dump(retries=3) if quick else d.dump()
        if state == "keyboard" and not d.keyboard_shown():  # it went away while the screen settled
            raise Skip("the soft keyboard closed before the capture (dumpsys input_method mInputShown=false)")
        if state == "keyboard":
            d.clipboard_guard()  # a clip can arrive from the host while the screen settles
        if any("responding" in (n.get("text") or "") for n in nodes):
            if _retry:
                raise RuntimeError("an ANR dialog covered the screen at capture time")
            d.dismiss_anr()
            return self.shot(screen, state, sample, wait, quick, _retry=True)
        p = self.path(screen, state, d.appearance, sample)
        base = self.path(screen, "populated", d.appearance)
        if sample is None and state in ("loading", "selected") and base.exists():
            # a loading or selected frame that equals the populated capture is not that state (round 2 review)
            from PIL import Image, ImageChops
            ref = Image.open(base).convert("RGB")
            cur = img.convert("RGB")
            if ref.size == cur.size:
                diff = ImageChops.difference(ref, cur).convert("L").point(lambda v: 255 if v > 16 else 0)
                share = sum(diff.histogram()[255:]) / (cur.width * cur.height)
                if share < 0.0005:  # equal frames differ by 0.01-0.03% (cursor, ripple); a moved check mark by more
                    raise Skip(f"the {state} frame matched the populated capture ({share * 100:.2f}% of pixels "
                               "differ), so the screen was already in its populated state")
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(png)
        s = d.scale
        elements = []
        for n in nodes:
            x1, y1, x2, y2 = d.bounds(n)
            if x2 <= x1 or y2 <= y1:
                continue
            ident = n.get("resource-id") or n.get("content-desc") or n.get("text")
            if not ident:
                continue
            elements.append({"id": ident, "type": n.get("class", "").split(".")[-1], "text": n.get("text") or "",
                             "frame": [round(x1 / s, 1), round(y1 / s, 1), round((x2 - x1) / s, 1),
                                       round((y2 - y1) / s, 1)]})
        side = {"screen": screen, "state": state, "appearance": d.appearance, "platform": "android",
                "device": d.device, "scale": s, "size": [round(img.width / s, 1), round(img.height / s, 1)],
                "elements": elements}
        if sample:
            side["sample"] = sample
        p.with_suffix(".json").write_text(json.dumps(side, indent=1) + "\n")
        if sample is None:
            self._drop_note(screen, state, d.appearance)
            self.done.add((screen, state, d.appearance))
            save_notes(d.device, self.notes)
        d.say(f"captured {p.relative_to(OUT)}")
        self._landmark = None
        return {n.get("text") or n.get("content-desc") for n in nodes} - {""}

    def note(self, screen, state, reason, every_appearance=False):
        """Record screen/state ('*' = every state of the screen) as not captured, with a specific reason."""
        if screen not in self.screens or not self.wanted(screen):
            return
        states = self.screens[screen]["states"] if state == "*" else [state]
        app = None if every_appearance else self.d.appearance
        for st in states:
            if (screen, st, self.d.appearance) in self.done or self.path(screen, st, self.d.appearance).exists():
                continue  # captured (in this run or an earlier one): a note would contradict the image
            self._drop_note(screen, st, self.d.appearance)
            self.notes.append({"screen": screen, "state": st, "appearance": app, "device": self.d.device,
                               "reason": reason})
        save_notes(self.d.device, self.notes)
        self.d.say(f"note {screen} {state}: {reason}")

    # -- navigation DSL --------------------------------------------------------------------------------------
    def _find(self, label, nodes=None):
        d = self.d
        nodes = nodes if nodes is not None else d.dump()
        if label.startswith("r=") or label.startswith("r~"):
            # a Compose testTag (exposed as the resource-id); the RPC view tree has none, so these use dump()
            if nodes and not any(n.get("resource-id") is not None for n in nodes):
                return []
            want, exact = label[2:], label[1] == "="
            return [n for n in nodes if (n.get("resource-id") == want if exact else
                                         (n.get("resource-id") or "").startswith(want))
                    and d.bounds(n)[2] > d.bounds(n)[0] and d.bounds(n)[3] > d.bounds(n)[1]]
        if label.startswith("r*"):  # a testTag containing the text (tags built from an unknown prefix)
            if nodes and not any(n.get("resource-id") is not None for n in nodes):
                return []
            return [n for n in nodes if label[2:] in (n.get("resource-id") or "")
                    and d.bounds(n)[2] > d.bounds(n)[0] and d.bounds(n)[3] > d.bounds(n)[1]]
        if label.startswith("d="):
            return d.find(desc=label[2:], nodes=nodes)
        if label.startswith("t="):
            return d.find(text=label[2:], nodes=nodes)
        if label.startswith("~"):
            return d.find(text=label[1:], contains=True, nodes=nodes) or d.find(desc=label[1:], contains=True,
                                                                                nodes=nodes)
        return d.find(text=label, nodes=nodes) or d.find(desc=label, nodes=nodes)

    def locate(self, label, timeout=4.0, scroll=True, index=0):
        d = self.d
        end = time.time() + timeout
        while True:
            hits = self._find(label, d.fast_nodes())
            if len(hits) > index and not d.keyboard_overlaps(hits[index]):
                return hits[index]
            hits = self._find(label)
            if len(hits) > index:
                return hits[index]
            if time.time() > end:
                break
            time.sleep(0.6)
        if not scroll:
            return None
        # the History sidebar swipes (x = 0.15 of the width) would draw on or drag an editor's canvas: editors skip them
        sidebar = d.device == "tablet" and not any((n.get("resource-id") or "").split(".")[0] in EDITOR_TAG_ROOTS
                                                   for n in d.dump())
        if sidebar:  # the wide layout's History sidebar (left) scrolls on its own: try it first
            w_, h_ = d.size_px()
            for i in range(5):
                d.hide_keyboard()
                d.swipe(w_ * 0.15, h_ * 0.8, w_ * 0.15, h_ * 0.4)
                time.sleep(0.4)
                hits = self._find(label)
                if len(hits) > index:
                    return hits[index]
        for i in range(9):
            if i < 4:
                d.scroll_down(0.45)
            else:
                d.scroll_up(0.6)
            time.sleep(0.3)
            fast = self._find(label, d.fast_nodes())
            hits = fast if len(fast) > index else self._find(label)
            if len(hits) > index:
                time.sleep(0.6)
                hits = self._find(label)
                if len(hits) > index:
                    return hits[index]
        if sidebar:  # the wide layout's History sidebar scrolls on its own, left of the detail pane
            w_, h_ = d.size_px()
            for i in range(6):
                d.hide_keyboard()
                d.swipe(w_ * 0.15, h_ * 0.35, w_ * 0.15, h_ * 0.9)  # back up the sidebar
                time.sleep(0.5)
                hits = self._find(label)
                if len(hits) > index:
                    return hits[index]
        return None

    def go(self, *steps):
        """Run navigation steps. A step is a label to tap ('d=desc', 't=text', '~contains', plain = text or
        desc, prefix '?' = optional, suffix '#n' = nth match) or a command: home, link:URI, back, esc, enter,
        wait:S, type:TEXT, lp:LABEL (long-press), xy:FX,FY (fractions of the screen), swipe:FX1,FY1,FX2,FY2,
        down, up, noscroll:LABEL."""
        d = self.d
        for st in steps:
            if st == "home":
                d.launch()
                # a "Senko isn't responding" dialog from the process launch() just stopped can stay on top of the new one
                for n in d.dump():
                    if "responding" in (n.get("text") or ""):
                        close = d.find(text="Close app")
                        if close:
                            d.say("stale ANR dialog after launch: Close app, then launch again")
                            d.tap_node(close[0])
                            time.sleep(2)
                            d.launch()
                        break
                end = time.time() + 15  # the splash (logo only) stays a while on a loaded host
                while time.time() < end and not any((n.get("text") or n.get("content-desc"))
                                                    for n in d.fast_nodes()):
                    time.sleep(1)
            elif st == "share":  # share sample text into Senko (ACTION_SEND), as another app would
                d.sh(f"am force-stop {PKG}")
                d.sh(f"am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "
                     f"'Sample shared text for the trip' {PKG}")
                time.sleep(3)
            elif st.startswith("act:"):  # debug playground activity; extras k=v, theme follows the appearance
                parts = st[4:].split("|")
                extras = dict(x.split("=", 1) for x in parts[1:])
                extras["theme"] = d.appearance
                activity(self, parts[0], **{k: (v == "true") if v in ("true", "false") else v
                                            for k, v in extras.items()})
            elif st.startswith("link:"):
                d.link(st[5:])
            elif st == "clip:paste":  # a paste over PASTE_AS_FILE_THRESHOLD (15,000 chars) becomes a pasted-text chip
                text = "Sample pasted notes for the trip\n" + "Pack the bags, check the train times. " * 450
                d.rpc("debug.setClipboard", text=text)
            elif st.startswith("key:"):
                d.key(st[4:])
            elif st.startswith("flag:"):  # fixture server switches (build/style/fixtures/flags/<name>)
                f = FLAGS / st[6:]
                f.parent.mkdir(parents=True, exist_ok=True)
                f.touch() if st[5] == "+" else f.unlink(missing_ok=True)
            elif st == "cancel-after":
                pass  # handled by screen(): running replies are cancelled after the capture
            elif st in ("spoken:on", "spoken:off"):
                # Spoken replies is a global switch in the chat options; the speaker button shows while it is on
                on = bool(self._find("d=Spoken replies settings", d.fast_nodes()))
                if on != (st == "spoken:on"):
                    if st == "spoken:off":  # from a clean chat: a sheet left open hides the menu
                        self.go(*CHAT)
                    self.go("d=More", "switch:Spoken replies", "wait:1", "back", "wait:1")
            elif st.startswith("switch:"):  # the switch at the end of a labelled row (the label itself is not a tap target)
                n = self.locate(st[7:])
                if n is None:
                    raise Skip(f"row '{st[7:]}' was not on screen")
                x1, y1, x2, y2 = d.bounds(n)
                cy = (y1 + y2) / 2
                # the checkable node on the same row (a Compose Switch), else the row's far end
                sw = [m for m in d.dump() if m.get("checkable") == "true" and d.bounds(m)[1] <= cy <= d.bounds(m)[3]]
                if sw:
                    d.tap_node(sw[0])
                else:
                    d.tap_xy(d.size_px()[0] - 110 * d.scale / 2.625, cy)
                time.sleep(1.0)
            elif st.startswith("is:"):
                # landmark of the target screen: is:LABEL or is:LABEL|why; no scrolling, no tap; absent = Skip
                label, _, why = st[3:].partition("|")
                self._landmark = label  # shot() checks it again if it has to press Back to hide the keyboard
                if self.locate(label, timeout=6.0, scroll=False) is None:
                    raise Skip(f"the target screen did not open: its landmark '{label}' was not shown"
                               + (f" ({why})" if why else ""))
            elif st.startswith("not:"):  # a control that must be absent (e.g. a tab that would show the wrong pane)
                label, _, why = st[4:].partition("|")
                if self.locate(label, timeout=1.5, scroll=False) is not None:
                    raise Skip(f"'{label}' was on screen, so this is not the wanted state" + (f" ({why})" if why else ""))
            elif st.startswith("tapin:") or st.startswith("lpin:") or st.startswith("tapin2:"):
                # tapin:LABEL@FX,FY / lpin:LABEL@FX,FY = a tap or long-press at fractions of a node's own bounds;
                # tapin2: two taps 1.5 s apart at the one point (no tree dump between them: a selected Slides text box
                # keeps the tree busy, and a dump then stalls the emulator)
                cmd, _, arg = st.partition(":")
                label, _, frac = arg.rpartition("@")
                n = self.locate(label, scroll=False)
                if n is None:
                    raise Skip(f"'{label}' was not on screen")
                fx, fy = map(float, frac.split(","))
                x1, y1, x2, y2 = d.bounds(n)
                x, y = int(x1 + fx * (x2 - x1)), int(y1 + fy * (y2 - y1))
                if cmd == "tapin":
                    d.tap_xy(x, y)
                elif cmd == "tapin2":
                    d.tap_xy(x, y)
                    time.sleep(1.5)
                    d.tap_xy(x, y)
                else:
                    d.sh(f"input swipe {x} {y} {x} {y} 900")
                time.sleep(1.2)
            elif st.startswith("field:"):  # the Nth text field on screen (top to bottom), tapped to focus it
                fields = [n for n in d.dump() if n.get("class", "").endswith("EditText")]
                fields.sort(key=lambda n: (d.bounds(n)[1], d.bounds(n)[0]))
                if len(fields) <= int(st[6:]):
                    raise Skip(f"the screen had {len(fields)} text field(s), not a field number {int(st[6:]) + 1}")
                d.tap_node(fields[int(st[6:])])
                time.sleep(1.0)
            elif st.startswith("dragin:"):  # dragin:LABEL@FX1,FY1,FX2,FY2 = a drag inside a node's bounds
                label, _, frac = st[7:].rpartition("@")
                n = self.locate(label, scroll=False)
                if n is None:
                    raise Skip(f"'{label}' was not on screen")
                a = list(map(float, frac.split(",")))
                x1, y1, x2, y2 = d.bounds(n)
                d.swipe(x1 + a[0] * (x2 - x1), y1 + a[1] * (y2 - y1), x1 + a[2] * (x2 - x1), y1 + a[3] * (y2 - y1),
                        700)
            elif st.startswith("view:"):  # view:NAME[|nowait] = open a fixture file from another app (ACTION_VIEW)
                name, _, flag = st[5:].partition("|")
                view_file(self, name, wait=flag != "nowait")
            elif st == "clear":  # empty the focused text field
                d.sh("input keyevent KEYCODE_MOVE_END")
                d.sh("input keyevent " + " ".join(["KEYCODE_DEL"] * 40))
                time.sleep(0.5)
            elif st.startswith("grant:"):  # a runtime permission, granted the way the user would in the system dialog
                d.sh(f"pm grant {PKG} android.permission.{st[6:]}")
            elif st.split(":")[0] in ("lock", "net", "revoke", "stash"):
                # failures forced from outside the app, each undone after the screen (undo_forced, in screen()):
                #   lock:w:PATH  app files under PATH lose write permission (chmod -R a-w; undone with u+w)
                #   lock:r:PATH  the file at PATH loses read permission (chmod a-r; undone with u+r)
                #   net:off      Wi-Fi and mobile data off (svc; undone by turning both on)
                #   revoke:PERM  a runtime permission revoked (pm revoke; undone with pm grant)
                #   stash:DIR    DIR's *.log files moved aside to DIR-walk (undone by moving them back)
                kind, _, arg = st.partition(":")
                if kind == "lock":
                    mode, _, path = arg.partition(":")
                    if mode == "w":
                        d.sh(f"run-as {PKG} chmod -R a-w {path}")
                        self._undo.append(f"run-as {PKG} chmod -R u+w {path}")
                    else:
                        d.sh(f"run-as {PKG} chmod a-r {path}")
                        self._undo.append(f"run-as {PKG} chmod u+r {path}")
                elif kind == "net":
                    d.sh("svc wifi disable; svc data disable")
                    self._undo.append("svc wifi enable; svc data enable")
                    time.sleep(3)
                elif kind == "revoke":
                    d.sh(f"pm revoke {PKG} android.permission.{arg}")
                    self._undo.append(f"pm grant {PKG} android.permission.{arg}")
                else:
                    d.sh(f"run-as {PKG} sh -c 'mkdir -p {arg}-walk && mv {arg}/*.log {arg}-walk/ 2>/dev/null'")
                    self._undo.append(f"run-as {PKG} sh -c 'mv {arg}-walk/*.log {arg}/ 2>/dev/null'")
            elif st.startswith("sh:"):  # a shell command on the device (app data under run-as, fixture setup)
                d.sh(st[3:])
            elif st == "back":
                d.back()
            elif st == "esc":
                d.hide_keyboard()
            elif st == "enter":
                d.key("KEYCODE_ENTER")
            elif st.startswith("wait:"):
                time.sleep(float(st[5:]))
            elif st.startswith("type:"):
                d.type(st[5:])
            elif st.startswith("xy:"):
                fx, fy = map(float, st[3:].split(","))
                w, h = d.size_px()
                d.tap_xy(fx * w, fy * h)
                time.sleep(1.2)
            elif st.startswith("left:"):  # a link inside a wide text node: tap its start, not the node's centre
                n = self.locate(st[5:])
                if n is None:
                    raise Skip(f"'{st[5:]}' was not on screen")
                x1, y1, x2, y2 = d.bounds(n)
                d.tap_xy(x1 + 40 * d.scale / 2.625, (y1 + y2) / 2)
                time.sleep(1.0)
            elif st.startswith("lpxy:"):  # long-press at a fraction of the screen
                fx, fy = map(float, st[5:].split(","))
                w, h = d.size_px()
                d.sh(f"input swipe {int(fx * w)} {int(fy * h)} {int(fx * w)} {int(fy * h)} 900")
                time.sleep(1.2)
            elif st.startswith("swipe:"):
                a = list(map(float, st[6:].split(",")))
                w, h = d.size_px()
                d.swipe(a[0] * w, a[1] * h, a[2] * w, a[3] * h)
            elif st.startswith("see:"):  # scroll until visible, do not tap
                if self.locate(st[4:]) is None:
                    raise Skip(f"'{st[4:]}' was not on screen")
            elif st.startswith("row:") or st.startswith("top:"):
                # row:N = the Nth list row (by y, below the top bar); row:LABEL / top:LABEL = the lowest-y match
                # below / above the top bar
                arg = st[4:]
                w_, h_ = d.size_px()
                bar = h_ * (0.11 if d.device == "phone" else 0.13)
                if arg.isdigit():
                    nodes = [n for n in d.dump() if n.get("text") and d.bounds(n)[1] > bar * 1.6]
                    nodes.sort(key=lambda n: d.bounds(n)[1])
                    if len(nodes) <= int(arg):
                        raise Skip("list has no rows")
                    d.tap_node(nodes[int(arg)])
                else:
                    hits = self._find(arg)
                    hits = [n for n in hits if (d.bounds(n)[1] > bar) == st.startswith("row:")]
                    if not hits:
                        raise Skip(f"'{arg}' was not on screen ({st[:3]})")
                    hits.sort(key=lambda n: d.bounds(n)[1])
                    d.tap_node(hits[0])
                time.sleep(1.0)
            elif st.startswith("bottom:"):  # the lowest match on screen (a bottom tab whose label repeats above it)
                hits = self._find(st[7:])
                if not hits:
                    raise Skip(f"'{st[7:]}' was not on screen")
                d.tap_node(max(hits, key=lambda n: d.bounds(n)[1]))
                time.sleep(1.0)
            elif st.startswith("swiperow:"):
                n = self.locate(st[9:])
                if n is None:
                    raise Skip(f"row '{st[9:]}' was not on screen to swipe")
                x1, y1, x2, y2 = d.bounds(n)
                d.swipe(x2 - 10, (y1 + y2) / 2 + 20, max(x1 - 40, 5) if x1 > 300 else 20, (y1 + y2) / 2 + 20, 300)
            elif st == "down":
                d.scroll_down(0.5)
            elif st == "up":
                d.scroll_up(0.6)
            elif st.startswith("lp:"):
                n = self.locate(st[3:])
                if n is None:
                    raise Skip(f"'{st[3:]}' was not on screen to long-press")
                d.long_press(node=n)
            else:
                optional = st.startswith("?")
                label = st.lstrip("?")
                index = 0
                if "#" in label and label.rsplit("#", 1)[1].isdigit():
                    label, index = label.rsplit("#", 1)[0], int(label.rsplit("#", 1)[1])
                scroll = not label.startswith("noscroll:")
                label = label.replace("noscroll:", "")
                n = self.locate(label, timeout=2.5 if optional else 4.0, scroll=scroll and not optional,
                                index=index)
                if n is None:
                    if optional:
                        continue
                    raise Skip(f"'{label}' was not on screen")
                d.tap_node(n)
                time.sleep(1.0)

    def try_go(self, *steps):
        """Set-up steps outside a capture (seeding a group, a saved command...): a failure is logged and the section
        goes on, so one missing control does not stop every later screen."""
        try:
            self.go(*steps)
            return True
        except Skip as e:
            self.d.say(f"SETUP {steps[-1] if steps else ''}: {e}")
            return False

    appearances = ["light", "dark"]
    redo = False

    def screen(self, screen, state, *steps, quick=False, renav=False):
        """Navigate with steps and capture the state in every appearance. After the first capture the appearance is
        switched in place (the activity is recreated on the same route); when the screen then differs (a sheet,
        menu or the keyboard went away with the old activity) or renav is set, the steps run again. Captures already
        on disk are kept unless --redo. A failing step is logged as FAILED for the driver to be fixed."""
        if not self.wanted(screen):
            return False
        d = self.d
        d.wait_healthy()
        todo = [a for a in self.appearances if self.redo or not self.path(screen, state, a).exists()]
        if not todo:
            return True
        if d.appearance in todo:
            todo.remove(d.appearance)
            todo.insert(0, d.appearance)
        # transient or typed states do not survive the activity being recreated: navigate again for each appearance
        renav = renav or quick or state in ("keyboard", "selected", "loading") or any(
            st.split(":")[0] in ("type", "swiperow", "lp", "act") for st in steps)
        sig = lm = None
        for i, app in enumerate(todo):
            try:
                if i == 0 or renav:
                    if d.appearance != app:
                        d.set_appearance(app)
                    self._landmark = None
                    self.go(*steps)
                    lm = self._landmark
                else:
                    d.set_appearance(app, settle=2.5)
                    self._landmark = lm
                    if state == "keyboard" and not d.keyboard_shown():
                        self.go(*steps)
                    # capture, then compare the capture's own elements with the first appearance's: when the
                    # screen changed (a sheet or menu went away with the recreated activity), navigate and capture
                    # again (saves a separate dump on the common path)
                    now = self.shot(screen, state, quick=quick)
                    if sig is not None and len(now ^ sig) > 0.1 * max(len(sig), 1):
                        d.say(f"{screen} {state}: screen changed with the appearance; navigating again")
                        self._landmark = None
                        self.go(*steps)
                        now = self.shot(screen, state, quick=quick)
                    sig = now
                    continue
                sig = self.shot(screen, state, quick=quick)
                if "cancel-after" in steps:
                    self.cancel_runs()
            except Exception as e:  # Skip, RuntimeError, adb timeouts on a loaded host: log, recover, go on
                d.say(f"FAILED {screen} {state} {app}: {type(e).__name__}: {str(e)[:160]}")
                d.wait_healthy()
                self.failed.append((screen, state, app, str(e)))
                return False
            finally:
                if renav or i == len(todo) - 1:
                    self.undo_forced()
        return True

    failed = []
    _landmark = None  # the last is: landmark of the screen being captured
    _undo = []  # shell commands that undo the forced failures of the screen being captured (lock:, net:, ...)

    def undo_forced(self):
        while self._undo:
            cmd = self._undo.pop()
            try:
                self.d.sh(cmd)
            except subprocess.TimeoutExpired:
                self.d.sh(cmd)

    def cancel_runs(self):
        for sess in self.d.rpc("chat.sessions.list", limit=50, includeEmpty=True)["sessions"]:
            if sess.get("isRunning"):
                self.d.rpc("chat.session.cancel", sessionId=sess["id"])
        time.sleep(1)


# ---- fixtures -----------------------------------------------------------------------------------------------
FIXTURE_LABEL = "Fixture AI"
# prompt -> title the fixture server gives it
FIXTURE_CHATS = [
    ("Plan a sample weekend trip", "Weekend trip plan"),
    ("What do the first ten odd numbers add up to?", "Odd numbers sum"),
    ("Show me the sample cards", "Sample cards"),
    ("Please save my notes for the trip", "Sample notes"),
]
# extra chats for the chat-detail screens (seeded by Fixtures.extra_chats)
EXTRA_CHATS = [
    ("Share the trip guide links", "Trip guide links"),
    ("Show the museum route on a map", "Museum route"),
    ("Here are photos from the trip", "Trip photos"),
    ("Notes for the museum day", "Museum day notes"),
    ("Run the failing check", "Failing check"),
    ("Think it through at length", "Long thinking"),
    ("Draft a packing list", "Packing list"),
    ("Check back on the museum tickets later", "Ticket check"),
    ("Show a broken card", "Broken card"),
]


def ensure_fixture_server():
    import socket
    import threading
    with socket.socket() as sck:
        if sck.connect_ex(("127.0.0.1", FIXTURE_PORT)) == 0:
            return
    threading.Thread(target=serve_fixtures, daemon=True).start()
    time.sleep(0.5)


class Fixtures:
    """Seeds the app through its debug RPC (debug builds only) with a fixture provider and sample chats whose
    replies come from the local fixture server. Nothing here signs in to any account."""

    def __init__(self, dev):
        self.d = dev

    def instance(self):
        for i in self.d.rpc("provider.instances.list", includeDisabled=True)["instances"]:
            if i["label"] == FIXTURE_LABEL:
                return i["id"]
        return None

    def entry(self):
        return f"{self.instance()}/fixture-chat"

    def sessions(self):
        return self.d.rpc("chat.sessions.list", limit=200, includeEmpty=True)["sessions"]

    def session_id(self, title):
        for s in self.sessions():
            if s.get("title") == title:
                return s["id"]
        raise Skip(f"fixture chat '{title}' is missing")

    def provider(self):
        ensure_fixture_server()
        iid = self.instance()
        if iid is None:
            iid = self.d.rpc("provider.instances.create", providerType="openAI", label=FIXTURE_LABEL,
                             credentialType="apiKey", apiKey="fixture-key",
                             customBaseURL=f"http://10.0.2.2:{FIXTURE_PORT}", seedBuiltInModels=False)["instance"]["id"]
            self.d.rpc("provider.models.add", instanceId=iid, modelId="fixture-chat", displayName="Fixture Chat",
                       contextWindow=128000, supportsReasoning=True)
        models = json.dumps(self.d.rpc("provider.models.list", instanceId=iid))
        if "fixture-image" not in models:  # an image-output model, for the 'Use this model for chat?' warning
            self.d.rpc("provider.models.add", instanceId=iid, modelId="fixture-image", displayName="Fixture Image",
                       contextWindow=32000, supportsImageOutput=True)
        return iid

    def chats(self):
        self.provider()
        have = set()
        for s in self.sessions():
            have.add(s.get("title"))
            if "sample-notes" in (s.get("lastMessagePreview") or ""):
                have.add("Sample notes")  # the tool chat is often left untitled
        for prompt, title in FIXTURE_CHATS:
            if title == "Odd numbers sum" and title in have and not self.has_thinking(title):
                try:
                    self.d.rpc("chat.session.delete", sessionId=self.session_id(title), confirm=True)
                    have.discard(title)
                except RuntimeError as e:  # the list can name a chat the store has already dropped
                    self.d.say(f"chat clean-up skipped: {e}")
            if title not in have:
                self.d.say(f"seeding chat {title}")
                # thinking on, so the reply keeps its thinking card (a chat with thinking off hides it)
                extra = {"thinkingLevel": "medium"} if title == "Odd numbers sum" else {}
                r = self.d.rpc("chat.prompt", prompt=prompt, modelEntryId=self.entry(), wait=True, waitTimeout=120,
                               **extra)
                if extra:
                    self.marker().parent.mkdir(parents=True, exist_ok=True)
                    self.marker().write_text(r["sessionId"])
        time.sleep(1)

    def marker(self):
        return REPO / f"build/style/fixtures/thinking-session-{self.d.device}.txt"

    def has_thinking(self, title):
        """The session list does not report a chat's thinking level: the driver remembers the id it seeded with
        thinking on."""
        m = self.marker()
        return m.exists() and m.read_text().strip() == self.session_id(title)

    def extra_chats(self):
        """Chats for links (web preview), a map card, attached pictures (gallery), a compacted chat and a failing
        tool. The route file the map block points at is written into the app's files with run-as."""
        import base64
        self.chats()
        d = self.d
        subprocess.run(["adb", "-s", d.serial, "exec-in", "run-as", PKG, "sh", "-c",
                        f"mkdir -p files/chat-maps && cat > files/chat-maps/{ROUTE_ID}.json"],
                       input=json.dumps(route_file()).encode(), timeout=30)
        sessions = self.sessions()
        have = {s.get("title") for s in sessions}
        # some of these chats stay untitled (a tool or long-reasoning first turn): remember their ids per device
        seeded_file = REPO / f"build/style/fixtures/extra-chats-{d.device}.json"
        seeded = json.loads(seeded_file.read_text()) if seeded_file.exists() else {}
        ids = {s.get("id") or s.get("sessionId") for s in sessions}
        for prompt, title in EXTRA_CHATS:
            if title in have or seeded.get(title) in ids:
                continue
            d.say(f"seeding chat {title}")
            extra = {"thinkingLevel": "medium"} if title in ("Long thinking", "Packing list") else {}
            if title == "Trip photos":
                extra["attachments"] = [{"name": n, "mime": "image/png", "data": base64.b64encode(
                    sample_png(hue=i)).decode()} for i, n in enumerate(("beach.png", "hills.png"))]
            r = d.rpc("chat.prompt", prompt=prompt, modelEntryId=self.entry(), wait=True, waitTimeout=120, **extra)
            seeded[title] = r.get("sessionId")
            seeded_file.parent.mkdir(parents=True, exist_ok=True)
            seeded_file.write_text(json.dumps(seeded))
            if title == "Museum day notes":
                sid = r["sessionId"]
                d.rpc("chat.prompt", prompt="Add the opening hours", sessionId=sid, wait=True, waitTimeout=120)
                d.rpc("chat.compact.before", sessionId=sid, includesBoundary=True)
        time.sleep(1)

    def seed(self):
        self.chats()

    def clear(self):
        """Back to an empty install (onboarding done): no chats, no fixture provider, no memory notes."""
        for s in self.sessions():
            self.d.rpc("chat.session.delete", sessionId=s["id"], confirm=True)
        iid = self.instance()
        if iid:
            self.d.rpc("provider.instances.delete", instanceId=iid, confirm=True)
        self.d.sh(f"run-as {PKG} sh -c 'rm -f files/senko-global/memory/20*.md'")


def fx(w):
    if not hasattr(w, "_fx"):
        w._fx = Fixtures(w.d)
    return w._fx


# ---- sections -----------------------------------------------------------------------------------------------
SETTINGS = ("home", "d=Settings")
ADV = SETTINGS + ("Advanced",)
PROVIDERS = SETTINGS + ("AI connection", "Custom providers")
NO_ACCOUNT = "needs a signed-in Senko account; the style emulators have no account signed in"


def sec_settings(w):
    F = fx(w)
    S = w.screen
    # empty states first, on an empty install (skipped once they are all on disk: clearing reseeds every chat)
    empties = [("settings-usage", "empty"), ("settings-providers", "empty"), ("settings-memory", "empty"),
               ("settings-mcp", "empty"), ("settings-env-vars", "empty"), ("settings-integrations", "empty"),
               ("settings-external-folders", "empty"), ("settings-logs", "empty")]
    if any(w.wanted(sc) and not w.path(sc, st, a).exists() for sc, st in empties for a in w.appearances):
        F.clear()
    S("settings-usage", "empty", *SETTINGS, "Usage")
    S("settings-providers", "empty", *PROVIDERS)
    S("settings-memory", "empty", *ADV, "Memory")
    S("settings-mcp", "empty", *ADV, "Connected services")
    S("settings-env-vars", "empty", *ADV, "Environment variables")
    S("settings-integrations", "empty", *SETTINGS, "Integrations")
    S("settings-external-folders", "empty", *ADV, "External folders")
    S("settings-external-folders", "populated", *ADV, "External folders", "?d=Connect folder", "?Connect folder",
      "wait:1", "Folder name", "type:Downloads", "Source path", "type:/sdcard/Download", "esc", "t=Connect",
      "wait:2")
    # the app writes daily and crash logs into files/logs: with the app stopped, empty the folder first
    S("settings-logs", "empty", f"sh:am force-stop {PKG}", "stash:files/logs", *ADV,
      "Logs", "not:~crash-|crash logs were still listed", renav=True)
    # populated
    F.seed()
    S("settings-root", "populated", *SETTINGS)
    S("settings-advanced", "populated", *ADV)
    S("settings-appearance", "populated", *SETTINGS, "Appearance")
    S("settings-language", "populated", *SETTINGS, "Appearance", "Language")
    S("settings-chat-preferences", "populated", *SETTINGS, "Chat preferences")
    S("settings-usage", "populated", *SETTINGS, "Usage")
    S("settings-permissions", "populated", *SETTINGS, "Permissions")
    S("settings-shizuku", "populated", *SETTINGS, "Permissions", "Advanced device control")
    S("settings-background", "populated", *SETTINGS, "Background activity")
    S("settings-backup", "populated", *SETTINGS, "Backup & restore")
    S("settings-backup", "empty", *SETTINGS, "Backup & restore", "Restore")
    S("settings-about", "populated", *SETTINGS, "About Senko")
    S("settings-licenses", "populated", *SETTINGS, "About Senko", "~licen")
    S("settings-providers", "populated", *PROVIDERS)
    S("settings-add-provider", "populated", *PROVIDERS, "d=Add provider")
    S("settings-provider-detail", "populated", *PROVIDERS, FIXTURE_LABEL)
    S("settings-model-entry", "populated", *PROVIDERS, FIXTURE_LABEL, "Fixture Chat")
    S("settings-add-custom-model", "populated", *PROVIDERS, FIXTURE_LABEL, "~Add custom model")
    S("settings-local-models", "populated", *PROVIDERS, "~On-device")
    S("settings-model-groups", "populated", *ADV, "Model groups")
    S("settings-model-group-detail", "populated", *ADV, "Model groups", "Senko")
    S("settings-skills", "populated", *ADV, "Skills")
    S("settings-identity", "populated", *ADV, "Assistant identity")
    S("settings-memory", "populated", *ADV, "Memory")
    S("settings-storage", "populated", *ADV, "Storage")
    S("settings-session-storage", "populated", *ADV, "Storage", "Weekend trip plan")
    S("settings-logs", "populated", *ADV, "Logs")
    S("settings-device-environment", "populated", "link:senko://settings/rootfs")
    S("billing-plan-card", "populated", *SETTINGS)
    S("billing-ai-connection", "populated", *SETTINGS, "AI connection")
    S("billing-default-model", "populated", *SETTINGS, "AI connection", "Default model")
    S("billing-default-model", "selected", *SETTINGS, "AI connection", "Default model", "wait:1", "t=Fixture Chat",
      "wait:1.5", "is:t=Done|choosing a row closed the sheet", renav=True)
    w.try_go(*SETTINGS, "AI connection", "Default model", "wait:1", "t=Senko", "wait:1", "?t=Done", "wait:1")
    S("scheduled-tasks", "empty", *SETTINGS, "Scheduled Tasks")
    S("published-apps-settings", "empty", *SETTINGS, "Published apps")
    sec_settings_detail(w)


PROV = PROVIDERS + (FIXTURE_LABEL,)
GROUPS = ADV + ("Model groups",)


def sec_settings_detail(w):
    """Settings pages below the first level: provider forms, quick test, thinking rules, model groups, skills,
    identity, memory, services, variables, shared folders, logs and package mirrors."""
    F, S = fx(w), w.screen
    F.seed()
    S("settings-add-provider", "keyboard", *PROVIDERS, "d=Add provider", "OpenAI", "wait:1", "~API key", "wait:1")
    S("settings-add-custom-model", "keyboard", *PROV, "~Add custom model", "Model ID", "wait:1")
    S("settings-provider-detail", "loading", *PROV, "flag:+slow-models", "see:Refresh Models", "Refresh Models",
      "wait:1", "flag:-slow-models", quick=True)
    S("settings-provider-detail", "error", *PROV, "flag:+fail-models", "see:Refresh Models", "Refresh Models",
      "wait:3", "flag:-fail-models")
    S("settings-quick-test", "populated", *PROV, "Fixture Chat", "see:Quick Test", "Quick Test", "wait:5")
    S("settings-quick-test", "loading", *PROV, "flag:+slow-replies", "Fixture Chat", "see:Quick Test",
      "Quick Test", "wait:1.5", "flag:-slow-replies", quick=True)
    S("settings-quick-test", "error", *PROV, "Fixture Image", "see:Quick Test", "Quick Test", "wait:5")
    S("settings-thinking-rule", "populated", *PROV, "see:Thinking Rules", "Add Rule", "wait:1", "esc")
    S("settings-thinking-rule", "keyboard", *PROV, "see:Thinking Rules", "Add Rule", "wait:1", "Rule name",
      "wait:1")
    # model groups: a custom group with no models first (empty detail), then its Add Models picker
    w.try_go(*GROUPS)
    if not w.locate("Trip models", timeout=2):
        w.try_go(*GROUPS, "New Group", "wait:1", "type:Trip models", "esc", "Create", "wait:1.5")
    S("settings-model-group-detail", "empty", *GROUPS, "Trip models")
    S("settings-add-models-to-group", "populated", *GROUPS, "Trip models", "Add Models", "wait:1.5")
    S("settings-add-models-to-group", "selected", *GROUPS, "Trip models", "Add Models", "wait:1.5",
      "Fixture Chat", "wait:1")
    S("settings-add-agent-loop", "populated", *GROUPS, "see:Add Models", "Add Models", "wait:1.5")
    S("settings-add-agent-loop", "selected", *GROUPS, "see:Add Models", "Add Models", "wait:1.5", "Fixture Chat",
      "wait:1")
    # Android shows UnifiedModelPickerSheet from one place only: the voice panel's Voice settings
    # (InlineVoiceInputPanel › VoiceInputPickerSheet); Model groups use their own Add Models page
    # Voice settings is a list; its Advanced › Speech recognition row opens the UnifiedModelPickerSheet
    UNIFIED = CHAT + ("d=Voice input", "wait:1.5", "d=Voice settings", "wait:2", "is:Advanced|Voice settings did not open",
                      "Speech recognition", "wait:2", "not:Advanced")
    S("settings-unified-model-picker", "populated", *UNIFIED, "not:MANAGED BY SENKO")
    S("settings-unified-model-picker", "selected", *UNIFIED, "not:MANAGED BY SENKO", "row:3", "wait:1.5")
    # skills
    SKILL = ADV + ("Skills", "wait:1", "skill-creator", "wait:1.5", "is:SKILL.md|skill-creator opened no detail page")
    S("settings-skill-detail", "populated", *SKILL)
    S("settings-skill-file", "populated", *SKILL, "SKILL.md", "wait:1.5")
    S("settings-skill-file", "keyboard", *SKILL, "SKILL.md", "wait:1.5", "Edit", "wait:1", "field:0", "wait:1")
    S("settings-skill-catalog", "populated", *ADV, "Skills", "d=Add Skill", "~Browse skills", "wait:5")
    # loading: the catalog is drawn on the first frame after the tap (the quick captures equalled populated); noted
    S("settings-skill-catalog", "error", "net:off", *ADV, "Skills", "d=Add Skill", "~Browse skills", "wait:8",
      renav=True)
    S("settings-skill-catalog-detail", "populated", *ADV, "Skills", "d=Add Skill", "~Browse skills", "wait:5",
      "row:2", "wait:2")
    S("settings-skill-catalog-detail", "loading", *ADV, "Skills", "d=Add Skill", "~Browse skills", "wait:5",
      "row:2", quick=True)
    IMPORT = ADV + ("Skills", "d=Add Skill", "Import skill", "wait:1.5", "is:t=URL", "t=URL", "wait:1")
    S("settings-skill-import", "populated", *IMPORT, "esc")
    S("settings-skill-import", "loading", *IMPORT, "field:0", f"type:{PAGE}?slow", "esc", "t=Import", "wait:1",
      quick=True)
    S("settings-skill-import", "error", *IMPORT, "field:0", "type:http://10.0.2.2:9/SKILL.md", "esc", "t=Import",
      "wait:5")
    # identity and memory
    S("settings-identity", "keyboard", *ADV, "Assistant identity", "t=Senko#1", "wait:1")
    S("settings-identity-emoji", "populated", *ADV, "Assistant identity", "d=Change icon", "Choose Emoji",
      "wait:1", "esc")
    S("settings-memory-file", "populated", *ADV, "Memory", "SOUL.md", "wait:1.5", "esc")
    S("settings-memory-file", "keyboard", *ADV, "Memory", "SOUL.md", "wait:1.5", "field:0", "wait:1")
    # connected services: the add form, its JSON import tab, then one saved stdio service for the list
    S("settings-mcp-form", "populated", *ADV, "Connected services", "d=Add service", "wait:1", "esc")
    S("settings-mcp-form", "keyboard", *ADV, "Connected services", "d=Add service", "wait:1", "field:0", "wait:1")
    S("settings-mcp-form", "error", *ADV, "Connected services", "d=Add service", "wait:1", "esc", "Save", "wait:1")
    S("settings-mcp-import", "populated", *ADV, "Connected services", "d=Add service", "wait:1", "~Import",
      "wait:1", "esc")
    S("settings-mcp-import", "keyboard", *ADV, "Connected services", "d=Add service", "wait:1", "~Import",
      "wait:1", "field:0", "wait:1")
    # one saved HTTP service for the list (field 0 = Name, field 1 = Server URL; nothing connects until it is used)
    w.try_go(*ADV, "Connected services")
    if not w.locate("sample-notes-server", timeout=2, scroll=False):
        w.try_go("d=Add service", "wait:1", "field:0", "type:sample-notes-server", "field:1",
                 "type:https://mcp.example.com/mcp", "esc", "Save", "wait:2")
    S("settings-mcp", "populated", *ADV, "Connected services")
    # environment variables
    w.try_go(*ADV, "Environment variables")
    if not w.locate("TRIP_CITY", timeout=2, scroll=False):
        w.try_go("d=Add", "wait:1", "field:0", "type:TRIP_CITY", "field:1", "type:Lisbon", "t=Add", "wait:1.5")
    S("settings-env-vars", "populated", *ADV, "Environment variables", "is:TRIP_CITY")
    S("settings-env-var-form", "populated", *ADV, "Environment variables", "TRIP_CITY", "wait:1", "esc")
    S("settings-env-var-form", "keyboard", *ADV, "Environment variables", "d=Add", "wait:1", "field:0", "wait:1")
    # folders, logs, package sources
    S("settings-shared-folders", "populated", *ADV, "Shared folders")
    S("settings-shared-folder-detail", "populated", *ADV, "Shared folders", "Shared", "wait:1")
    S("settings-log-detail", "populated", *ADV, "Logs", "~.log", "wait:1.5")
    S("settings-mirror-category", "populated", "link:senko://settings/rootfs", "Alpine APK", "wait:1.5")
    S("settings-mirror-category", "loading", "link:senko://settings/rootfs", "Alpine APK", "wait:1.5",
      "Test Speed", quick=True)


HIST = ("home", "?noscroll:Open history")          # phone: bottom History handle; tablet: sidebar already shown
CHAT = HIST + ("Weekend trip plan",)
THINK = HIST + ("Odd numbers sum",)
CARDS = HIST + ("Sample cards",)
TOOLS = HIST + ("~I saved sample-notes",)
MORE = ("d=More",)


def onboarding_reset(w):
    """Show the first-run introduction again: the app records it as done in permission_welcome.xml."""
    w.d.sh(f"am force-stop {PKG}")
    w.d.sh(f"run-as {PKG} rm -f shared_prefs/permission_welcome.xml")


def sec_onboarding(w):
    S = w.screen
    onboarding_reset(w)
    S("onboarding-intro", "populated", "home", "wait:2")
    w.go("?Skip")


def sec_home(w):
    F, S = fx(w), w.screen
    F.clear()
    S("home-root", "empty", "home")
    S("home-subscription-banner", "populated", "home")
    F.seed()
    S("home-root", "populated", "home")
    S("home-suggestion-opt-in", "populated", "home", "see:~Let Senko suggest")
    S("home-task-explorer", "populated", "home", "d=Explore tasks")
    S("home-task-explorer", "keyboard", "home", "d=Explore tasks", "Search tasks")
    S("home-task-shortcut-menu", "populated", "home", "lp:Add an event")
    # Home holds four shortcuts: pin two more, then a fifth asks which one to replace; the two are unpinned after
    EXPLORE = ("home", "d=Explore tasks", "wait:1")
    if not all(w.path("home-task-replace", "populated", a).exists() for a in w.appearances):
        w.try_go(*EXPLORE, "?d=Add Build a Flappy-style game to Home", "?d=Add Build chess to Home")
        S("home-task-replace", "populated", *EXPLORE, "d=Add Check my schedule to Home", "wait:1")
        w.try_go(*EXPLORE, "?d=Remove Build a Flappy-style game from Home", "?d=Remove Build chess from Home")


def sec_history(w):
    F, S = fx(w), w.screen
    F.clear()
    S("history-drawer", "empty", *HIST)
    F.seed()
    S("history-drawer", "populated", *HIST)
    S("history-drawer", "selected", *HIST, "lp:Odd numbers sum")
    S("history-search", "keyboard", *HIST, "Search history")
    S("history-search", "populated", *HIST, "Search history", "type:sample", "esc")
    S("history-search", "empty", *HIST, "Search history", "type:zebra", "esc")
    S("history-swipe-row", "selected", *HIST, "swiperow:Odd numbers sum")
    S("history-conversation-actions", "populated", *HIST, "swiperow:Odd numbers sum", "noscroll:More")
    S("history-rename-chat", "populated", *HIST, "swiperow:Odd numbers sum", "noscroll:More",
      "Rename chat", "esc")
    S("history-rename-chat", "keyboard", *HIST, "swiperow:Odd numbers sum", "noscroll:More", "Rename chat", "noscroll:Conversation title", "wait:1")
    S("history-group-picker", "populated", *HIST, "swiperow:Odd numbers sum", "noscroll:More",
      "Move to group")
    S("history-delete-confirm", "populated", *HIST, "swiperow:Odd numbers sum", "noscroll:Delete")
    # multi-select delete; the notes chat wrote a file, so the dialog lists files to keep or delete
    S("history-delete-confirm", "selected", *HIST, "lp:Odd numbers sum", "~I saved sample-notes", "noscroll:Delete",
      "wait:1.5")
    # groups: one chat moved into a new group "Trips" through the picker's own New Group form
    w.try_go(*HIST)
    if not w.locate("Trips", timeout=2, scroll=False):
        w.try_go("swiperow:Weekend trip plan", "noscroll:More", "Move to group", "field:0", "type:Trips", "esc",
             "Create", "wait:1.5")
    S("history-group-picker", "populated", *HIST, "swiperow:Odd numbers sum", "noscroll:More", "Move to group")
    S("history-group-menu", "populated", *HIST, "noscroll:Trips", "Group options")
    S("history-group-dialogs", "populated", *HIST, "noscroll:Trips", "Group options", "Remove group")
    S("history-group-dialogs", "keyboard", *HIST, "noscroll:Trips", "Group options", "Rename group", "wait:1")


def sec_chat(w):
    F, S = fx(w), w.screen
    F.seed()
    F.extra_chats()
    S("chat-empty", "empty", *HIST, "d=New chat", "wait:1")
    S("chat-empty", "keyboard", *HIST, "d=New chat", "noscroll:Ask Senko…")
    S("chat-conversation", "populated", *CHAT)
    S("chat-conversation", "keyboard", *CHAT, "noscroll:Ask Senko…")
    S("chat-composer", "keyboard", *CHAT, "noscroll:Ask Senko…", "type:Draft for the museum day")
    S("chat-composer", "populated", *CHAT, "noscroll:Ask Senko…", "type:Draft for the museum day", "esc")
    # Move draft is offered only for a draft shared in from another app (hasInjectedShareContent)
    S("chat-move-draft", "populated", "share", "wait:2", *MORE, "Move draft to another chat", renav=True)
    S("chat-mention-popup", "keyboard", *CHAT, "noscroll:Ask Senko…", "type:@")
    S("chat-mention-popup", "populated", *CHAT, "noscroll:Ask Senko…", "type:@", "esc")
    S("chat-slash-popup", "keyboard", *CHAT, "noscroll:Ask Senko…", "type:/")
    S("chat-slash-popup", "populated", *CHAT, "noscroll:Ask Senko…", "type:/", "esc")
    S("chat-attachment-source", "populated", *CHAT, "d=Attach", "wait:1", "is:~Photo", renav=True)
    S("chat-options", "populated", *CHAT, *MORE)
    S("chat-model-picker", "populated", *CHAT, *MORE, "Change model")
    S("chat-model-picker", "selected", *CHAT, *MORE, "Change model", "wait:1.5", "t=Senko#1", "wait:1.5",
      "?t=Change model", "?d=More", "?Change model", "wait:1.5",
      "is:t=Done|the picker did not open again after a row was chosen", renav=True)
    w.try_go(*CHAT, *MORE, "Change model", "wait:1.5", "t=Fixture Chat", "wait:1", "?t=Done", "wait:1")
    S("chat-non-text-warning", "populated", *CHAT, *MORE, "Change model", "wait:1.5",
      "?~Show 2 models", "wait:1", "Fixture Image", "wait:1.5")  # a provider's other models fold under Show N models
    S("chat-token-usage", "populated", *CHAT, *MORE, "Chat details", "Usage")
    S("chat-session-skills", "populated", *CHAT, *MORE, "Chat details", "Skills in this chat")
    S("chat-session-memory", "populated", *TOOLS, *MORE, "Chat details", "Memory in this chat")
    S("chat-session-memory", "empty", *CHAT, *MORE, "Chat details", "Memory in this chat")
    S("chat-session-services", "empty", *CHAT, *MORE, "Chat details", "Integrations in this chat")
    S("chat-memory-inspector", "populated", *TOOLS, *MORE, "Chat details", "Memory in this chat", "~Answer style")
    S("chat-confirm-alerts", "populated", *CHAT, *MORE, "Clear Chat")
    S("senko-alert-dialog", "populated", *CHAT, *MORE, "Clear Chat")
    S("chat-message-menu", "populated", *CHAT, "lp:Plan a sample weekend trip")
    S("chat-text-selection", "selected", *CHAT, "lp:Check the train times")
    S("content-report", "populated", *CHAT, *MORE, "Advanced", "wait:1", "Report reply")
    S("content-report", "keyboard", *CHAT, *MORE, "Advanced", "wait:1", "Report reply", "Details (optional)", "wait:1")
    S("chat-pasted-text-preview", "populated", *CHAT, "noscroll:Ask Senko…", "clip:paste", "key:KEYCODE_PASTE",
      "wait:1.5", "esc", "~Sample pasted notes", renav=True)
    S("chat-thinking", "populated", *THINK)
    S("chat-thinking-full", "populated", *HIST, "~the train is the better choice", "Deep Thinking", "wait:1.5")
    S("chat-compact-summary", "populated", *HIST, "Museum day notes", "~Show full summary", "wait:1")
    S("tool-activity-capsule", "populated", *TOOLS)
    S("tool-activity-capsule", "error", *HIST, "~The report file is missing")
    S("chat-wait-banner", "loading", *HIST, "~check the museum tickets again", "wait:1.5")
    S("tool-live-sheet", "populated", *TOOLS, "List the home folder", "wait:1.5")
    S("tool-live-sheet", "error", *HIST, "~The report file is missing", "Read the missing report", "wait:1.5")
    S("rich-cards", "populated", *CARDS)
    S("rich-card-fullscreen", "populated", *CARDS, "~Open ", "wait:1.5")
    S("rich-cards", "error", *HIST, "Broken card", "wait:1")
    S("map-card", "populated", *HIST, "Museum route", "wait:4")
    S("map-card", "loading", *HIST, "Museum route", quick=True)
    S("map-card-steps", "populated", *HIST, "Museum route", "wait:3", "Open map", "wait:3", "Steps")
    S("web-preview-sheet", "populated", *HIST, "Trip guide links", "left:Sample trip guide", "wait:3")
    S("web-preview-sheet", "loading", "flag:+slow-page", *HIST, "Trip guide links", "left:Sample trip guide",
      "wait:1.5", quick=True)
    w.try_go("flag:-slow-page")
    S("web-preview-sheet", "error", *HIST, "Trip guide links", "left:Old trip guide", "wait:4")
    S("web-preview-fullscreen", "populated", *HIST, "Trip guide links", "left:Sample trip guide", "wait:3", "d=More",
      "Open fullscreen", "wait:2")
    S("browser-save-web-app", "populated", *HIST, "Trip guide links", "left:Sample trip guide", "wait:3", "d=More",
      "Add to Home screen", "wait:1.5", "esc")
    S("browser-save-web-app", "keyboard", *HIST, "Trip guide links", "left:Sample trip guide", "wait:3", "d=More",
      "Add to Home screen", "wait:1.5")
    S("preview-gallery", "populated", *HIST, "Trip photos", "d=Image attachment", "wait:2")
    # spoken replies: the speaker button and its controls exist only while Spoken replies is on (a global setting)
    S("chat-spoken-replies", "populated", *CHAT, "spoken:on", "d=Spoken replies settings", renav=True)
    S("chat-voice-picker", "populated", *CHAT, "spoken:on", "d=Spoken replies settings", "t=Voice", "wait:1.5",
      renav=True)
    S("chat-voice-picker", "selected", *CHAT, "spoken:on", "d=Spoken replies settings", "t=Voice", "wait:1.5",
      "t=English (United States)", "wait:1.5", "is:t=Done|choosing a voice closed the picker", renav=True)
    w.try_go(*CHAT, "spoken:on", "d=Spoken replies settings", "t=Voice", "wait:1.5", "System Voice (Auto)", "wait:1",
             "?t=Done", "wait:1")
    w.try_go("spoken:off")
    # runs typed into the scratch chat (Packing list): errors, streaming and running tools stay out of the others
    SCR = HIST + ("Packing list", "noscroll:Ask Senko…")
    S("chat-conversation", "error", *SCR, "type:Show a sample error", "d=Send", "wait:6",
      "is:~Fixture server error|the error reply was not shown")
    S("chat-conversation", "loading", *SCR, "type:Write a long essay", "d=Send", "wait:3", "cancel-after", quick=True)
    S("chat-thinking", "loading", *SCR, "type:Think slowly about odd numbers", "d=Send", "wait:2.5",
      "cancel-after", quick=True)
    S("tool-activity-capsule", "loading", *SCR, "type:Run the slow check", "d=Send", "wait:5", "cancel-after",
      quick=True)
    S("tool-live-sheet", "loading", *SCR, "type:Run the slow check", "d=Send", "wait:5", "Count to sixty slowly",
      "wait:2", "cancel-after", quick=True)
    # a device tool asks first: android-calendar is gated by the Calendar permission row (Ask by default)
    S("onboarding-permission-prompt", "populated", *SCR, "type:What is on my calendar this week", "d=Send", "wait:5",
      "is:Permission Request|the calendar command raised no permission prompt", "cancel-after")
    # Home's Reminders list: the fixture model schedules one with android-notification (ScheduledNotificationStore)
    w.go("home")
    if w.locate("Museum tickets", timeout=2) is None:
        w.try_go("grant:POST_NOTIFICATIONS", *SCR, "type:Remind me about the museum tickets tomorrow", "d=Send",
                 "wait:8")
    S("home-reminders", "populated", "home", "see:Museum tickets", "is:Reminders")
    # last: Refresh on a card sends its prompt and the cards wait for the reply (this adds a turn to Sample cards)
    S("rich-cards", "loading", *CARDS, "flag:+slow-replies", "Refresh", "wait:2", "flag:-slow-replies",
      "cancel-after", quick=True)
    w.go("home")


PAGE = f"http://10.0.2.2:{FIXTURE_PORT}/page"
BROWSER = ("home", "Browser")
FILES = ("home", "Files")
VOICE = ("home", "Voice")
OFFICE = ("home", "Office")
PROD = ("home", "Production")


def sample_png(w=960, h=640, hue=0):
    """A plain fixture picture (sky, hills, sun) drawn here, so no real photo is used."""
    from PIL import Image, ImageDraw
    img = Image.new("RGB", (w, h), [(200, 222, 240), (240, 214, 190), (214, 232, 210)][hue % 3])
    dr = ImageDraw.Draw(img)
    dr.ellipse((w * 0.68, h * 0.12, w * 0.84, h * 0.36), fill=(236, 170, 90))
    dr.polygon([(0, h), (0, h * 0.62), (w * 0.3, h * 0.45), (w * 0.6, h * 0.66), (w, h * 0.5), (w, h)],
               fill=[(120, 150, 110), (160, 110, 80), (90, 130, 140)][hue % 3])
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


SHARED = "/var/senko/shared"


def seed_files(w):
    """Fixture files in Files › shared (/var/senko/shared): a note, a table, two pictures, a damaged archive and an
    empty folder. Written through the debug RPC; nothing is copied from the host user's files."""
    import base64
    d = w.d
    files = {"sample-notes.md": "# Sample notes\n\n- Pack the bags\n- Check the train times\n- Book the museum\n",
             "trip-budget.csv": "Day,Plan,Cost\nSaturday,Museum,12\nSunday,Park walk,0\n",
             "damaged-archive.zip": "this is not a zip archive"}
    for name, text in files.items():
        d.rpc("debug.writeFile", path=f"{SHARED}/{name}", content=text)
    for i, name in enumerate(("beach.png", "hills.png")):
        d.rpc("debug.writeFile", path=f"{SHARED}/{name}", content=base64.b64encode(sample_png(hue=i)).decode(),
              encoding="base64")
    d.rpc("debug.shellExecute", command=f"mkdir -p {SHARED}/Archive && rm -rf {SHARED}/Archive/*")


SHARED_FIXTURES = ("sample-notes.md", "trip-budget.csv", "damaged-archive.zip", "beach.png", "hills.png", "Archive")


def clear_shared(w):
    """Only the fixture files: shared also holds the Code library and Office documents."""
    names = " ".join(f"{SHARED}/{n}" for n in SHARED_FIXTURES)
    w.d.rpc("debug.shellExecute", command=f"rm -rf {names} {SHARED}/.senko-copy-*")


SHARED_DIR = FILES + ("shared",)
NOTE_MORE = SHARED_DIR + ("wait:1", "see:sample-notes.md", "d=More#3")  # rows sort by name: Archive, beach, damaged, sample


def sec_files(w):
    fx(w).seed()
    S = w.screen
    seed_files(w)
    S("files-browser", "empty", *SHARED_DIR, "Archive", "wait:1")  # an empty folder
    S("files-browser", "populated", *FILES)
    S("files-browser", "selected", *FILES, "Select", "row:0")
    S("files-browser", "error", *NOTE_MORE, "Copy", "Copy here", "wait:1.5")
    S("files-sort-menu", "populated", *FILES, "top:d=More")
    S("files-row-menu", "populated", *FILES, "row:d=More")
    S("senko-menu", "populated", *FILES, "row:d=More")
    S("files-delete-confirm", "populated", *NOTE_MORE, "Delete")
    S("files-folder-picker", "populated", *NOTE_MORE, "Move")
    S("files-folder-picker", "empty", *NOTE_MORE, "Move", "Archive", "wait:1")
    S("files-preview", "populated", *SHARED_DIR, "sample-notes.md", "wait:1.5")
    S("files-preview", "error", *SHARED_DIR, "damaged-archive.zip", "wait:2")
    S("preview-gallery", "populated", *SHARED_DIR, "beach.png", "wait:2")


def sec_browser(w):
    S = w.screen
    S("browser-main", "empty", *BROWSER)
    S("browser-main", "keyboard", *BROWSER, "Search or enter address")
    S("browser-main", "populated", *BROWSER, "Search or enter address", f"type:{PAGE}", "enter", "wait:3")
    S("browser-main", "error", *BROWSER, "Search or enter address", "type:http://10.0.2.2:9/", "enter", "wait:4")
    S("browser-menu", "populated", *BROWSER, "d=Browser menu")
    S("browser-tabs", "populated", *BROWSER, "~Open tabs")
    S("browser-bookmarks", "empty", *BROWSER, "d=Browser menu", "Bookmarks")
    # noscroll: a scroll on the phone would raise Senko's own History sheet, whose title is also History
    BHIST = ("d=Browser menu", "wait:1", "noscroll:History", "wait:1.5", "is:Search history", "not:Your history")
    S("browser-history", "populated", *BROWSER, *BHIST, "not:No browsing history")
    S("browser-downloads", "empty", *BROWSER, "d=Browser menu", "Downloads")
    S("browser-settings", "populated", *BROWSER, "d=Browser menu", "wait:1.5", "t=Settings", "wait:2", "see:Browser Settings")
    S("browser-fire", "populated", *BROWSER, "d=Browser menu", "Clear tabs and data", "wait:1")
    S("browser-main", "loading", *BROWSER, "Search or enter address", f"type:{PAGE}?slow", "enter", "wait:2",
      quick=True)
    LOADED = BROWSER + ("Search or enter address", f"type:{PAGE}", "enter", "wait:3")
    S("browser-bookmarks", "populated", *LOADED, "d=Browser menu", "?Add Bookmark", "wait:1", "d=Browser menu",
      "Bookmarks")
    S("browser-downloads", "populated", *BROWSER, "Search or enter address",
      f"type:http://10.0.2.2:{FIXTURE_PORT}/download", "enter", "wait:4", "d=Browser menu", "Downloads")
    # last: clearing tabs and data empties History
    S("browser-history", "empty", *BROWSER, "d=Browser menu", "Clear tabs and data", "wait:1.5", "noscroll:t=Clear", "wait:3",
      "see:Frequently Visited", *BHIST, "is:No browsing history")


def seed_voice(w, on=True):
    """A meeting draft (made-up transcript and notes) where VoiceWorkspaceModel restores it from, so the Meeting tab
    opens with content; on=False removes it again for the empty state."""
    d = w.d
    if not on:
        d.sh(f"run-as {PKG} rm -f files/voice/meeting-draft.json")
        return
    draft = {"id": "5a3e1f00-0000-4000-8000-000000000001", "title": "Museum planning",
             "transcript": "Let's meet at the museum at ten. The tickets are twelve euros each. After lunch we can "
                           "walk to the park and be back at the station by six.",
             "notes": "- Meet at the museum at 10:00\n- Tickets: 12 EUR each\n- Park walk after lunch\n"
                      "- Back at the station by 18:00"}
    subprocess.run(["adb", "-s", d.serial, "exec-in", "run-as", PKG, "sh", "-c",
                    "mkdir -p files/voice && cat > files/voice/meeting-draft.json"],
                   input=json.dumps(draft).encode(), timeout=30)


def sec_voice(w):
    S = w.screen
    if not all(w.path("voice-root", "empty", a).exists() for a in w.appearances):
        seed_voice(w, on=False)
        d = w.d
        d.sh(f"am force-stop {PKG}")
        S("voice-root", "empty", *VOICE, "bottom:Notes", "wait:1", "is:~Capture a thought")
    seed_voice(w)
    w.d.sh(f"am force-stop {PKG}")
    S("voice-root", "populated", *VOICE, "bottom:Notes", "wait:1", "is:~Continue draft")
    S("voice-more-menu", "populated", *VOICE, "d=More options")
    S("voice-rename-meeting", "populated", *VOICE, "bottom:Notes", "wait:1", "d=More options", "Rename meeting", "wait:1", "esc")
    S("voice-rename-meeting", "keyboard", *VOICE, "bottom:Notes", "wait:1", "d=More options", "Rename meeting", "wait:1")
    S("voice-language-picker", "populated", *VOICE, "bottom:Translate", "wait:1", "~Choose language", "wait:1.5")
    S("voice-inline-panel", "populated", *CHAT, "d=Voice input")
    S("voice-inline-panel", "loading", *CHAT, "d=Voice input", "wait:0.3", quick=True)
    S("voice-settings", "populated", *CHAT, "d=Voice input", "wait:1", "d=Voice settings", "wait:1.5")
    # error: microphone permission revoked (restored right after)
    if not all(w.path("voice-inline-panel", "error", a).exists() for a in w.appearances):
        w.d.sh(f"pm revoke {PKG} android.permission.RECORD_AUDIO")
        try:
            S("voice-inline-panel", "error", *CHAT, "d=Voice input", "?t=Don’t allow", "?t=Don't allow", "wait:1.5")
        finally:
            w.d.sh(f"pm grant {PKG} android.permission.RECORD_AUDIO")
    # last: listening (it adds to the fixture meeting)
    S("voice-root", "loading", *VOICE, "bottom:Notes", "wait:1", "Continue draft", "Resume", "wait:2", quick=True)


def sec_production(w):
    S = w.screen
    if not any(w.path("production-root", "populated", a).exists() for a in w.appearances):
        w.try_go(*PROD)
        if w.locate("No videos yet", timeout=3, scroll=False):
            S("production-root", "empty", *PROD)
    S("terminal-list", "populated", *PROD, "t=Terminal")
    S("terminal-main", "populated", *PROD, "t=Terminal", "Open Terminal", "wait:3", "esc")
    S("terminal-main", "keyboard", *PROD, "t=Terminal", "Open Terminal", "wait:3", "?d=Show", "wait:1.5")
    S("terminal-menu", "populated", *PROD, "t=Terminal", "Open Terminal", "wait:2", "esc", "d=More")


CAMERA = ("home", "Camera")


def sec_camera(w):
    S = w.screen
    S("camera-main", "loading", *CAMERA, quick=True)
    S("camera-main", "populated", *CAMERA, "wait:2")
    S("camera-main", "error", "revoke:CAMERA", *CAMERA, "wait:2", "?t=Don’t allow", "?t=Don't allow", "wait:1",
      renav=True)
    S("camera-review", "loading", *CAMERA, "wait:2", "Take photo", quick=True)
    S("camera-review", "populated", *CAMERA, "wait:2", "Take photo", "wait:3")
    S("camera-translate-menu", "populated", *CAMERA, "wait:2", "~Translat", "~Translate into")


def sec_office(w):
    """Before any document exists: the empty list, the add menu and the template picker."""
    S = w.screen
    if not all(w.path("office-documents", "empty", a).exists() for a in w.appearances):
        clean_office(w, fixtures_too=True)  # the docs and sheets sections add their documents again
        w.try_go(*OFFICE)
        if w.locate("No documents yet", timeout=3, scroll=False):
            S("office-documents", "empty", *OFFICE)
    S("office-add-menu", "populated", *OFFICE, "d=New or Import")
    S("office-template-picker", "populated", *OFFICE, "d=New or Import", "New Document", "wait:1.5")


def sec_office_lib(w):
    """After the docs section made documents: the list, its row menu, rename and delete."""
    S = w.screen
    S("office-documents", "populated", *OFFICE)
    S("office-documents", "loading", "home", "Office", "wait:0.2", quick=True)
    S("office-row-menu", "populated", *OFFICE, "d=More actions")
    S("office-rename", "populated", *OFFICE, "d=More actions", "Rename", "wait:1", "esc")
    S("office-rename", "keyboard", *OFFICE, "d=More actions", "Rename", "wait:1")
    S("office-delete-confirm", "populated", *OFFICE, "d=More actions", "Delete", "wait:1")
    S("office-documents", "error", *OFFICE, f"lock:w:{SH}", "d=More actions", "wait:1", "Duplicate", "wait:2",
      "is:Can't Do That|a duplicate into the write-locked Documents folder showed no alert", renav=True)


NEW = OFFICE + ("d=New or Import",)


def sec_docs(w):
    S = w.screen
    clean_office(w)
    wide = w.d.device == "tablet"
    BLANK = NEW + ("New Document", "Blank", "wait:3", "is:r=office.editor.page|New Document › Blank did not open")
    DOC = NEW + ("New Document", "Report", "wait:3", "is:r=office.editor.page|New Document › Report did not open")
    MOREDOC = DOC + ("d=More#0",)
    PAGE = "r=office.editor.page"
    S("docs-editor", "empty", *BLANK)
    S("docs-editor", "populated", *DOC)
    S("docs-editor", "keyboard", *DOC, f"tapin:{PAGE}@0.5,0.3", "wait:1.5")
    S("docs-editor", "selected", *DOC, f"lpin:{PAGE}@0.3,0.15", "wait:1")
    S("docs-editor", "error", *DOC, f"lock:w:{SH}", f"tapin:{PAGE}@0.5,0.3", "wait:1", "type:Note", "wait:6", "esc",
      "wait:1", "is:~Couldn|an edit saved into the write-locked Documents folder showed no alert", renav=True)
    # phones: Aa opens the format sheet (tabs Home / Insert / Styles); the wide layout has the ribbon instead
    FMT = ("d=Format", "wait:1.5", "is:r=office.format.sheet|Format opened no format sheet")
    INSERT = (("r=office.ribbon.tab.insert", "wait:1") if wide else
              FMT + ("r=office.format.tab.insert", "wait:1"))
    S("docs-format-sheet", "populated", *DOC, *FMT)
    S("docs-format-menus", "populated", *DOC, *(("?r=office.ribbon.tab.home",) if wide else FMT),
      f"tapin:{PAGE}@0.5,0.3", "esc", "r*.font", "wait:1.5")
    # Insert › Take photo hands over to the system camera (ACTION_IMAGE_CAPTURE); its shot comes back as a picture
    CAMERA_SHOT = DOC + INSERT + ("r=office.insert.camera", "wait:3", "not:r=office.editor.page")
    S("docs-take-photo", "populated", *CAMERA_SHOT)
    PICTURE = CAMERA_SHOT + ("?d=Shutter", "wait:3", "?d=Done", "wait:3",
                             "is:r=office.picture.actions|no picture came back from the camera to select")
    S("docs-picture", "selected", *PICTURE)
    S("docs-picture", "keyboard", *PICTURE, "r=office.picture.actions", "wait:1", "r=office.picture.alt", "wait:1",
      "r=office.picture.alt.field", "wait:1")
    if wide:
        S("docs-ribbon-overflow", "populated", *DOC, "d=More#1")
        S("docs-share-menu", "populated", *DOC, "d=Share")
    else:  # a compact width: Share is inside More (OfficeEditorScreen compactBar)
        S("docs-share-menu", "populated", *MOREDOC, "~Share", "wait:1")
    S("docs-more-menu", "populated", *MOREDOC)
    S("docs-info", "populated", *MOREDOC, "~Document Info")
    S("docs-rename", "populated", *MOREDOC, "~Rename", "is:r=office.editor.rename.field", "esc")
    S("docs-rename", "keyboard", *MOREDOC, "~Rename", "r=office.editor.rename.field", "wait:1")
    S("docs-delete", "populated", *MOREDOC, "~Delete")
    S("docs-find", "keyboard", *DOC, "d=Find", "wait:1")


BUDGET_ROWS = [["Day", "Plan", "Cost"], ["Saturday", "Museum", 12], ["Saturday", "Lunch", 18],
               ["Sunday", "Park walk", 0], ["Sunday", "Train", 24]]


def xlsx_bytes(rows):
    """A minimal workbook (one sheet, inline strings) written with zipfile: the fixture spreadsheet."""
    import io
    import zipfile
    from xml.sax.saxutils import escape

    def cell(r, c, v):
        ref = f"{chr(65 + c)}{r + 1}"
        if isinstance(v, (int, float)):
            return f'<c r="{ref}"><v>{v}</v></c>'
        return f'<c r="{ref}" t="inlineStr"><is><t>{escape(v)}</t></is></c>'
    data = "".join(f'<row r="{r + 1}">' + "".join(cell(r, c, v) for c, v in enumerate(row)) + "</row>"
                   for r, row in enumerate(rows))
    ns = "http://schemas.openxmlformats.org"
    parts = {
        "[Content_Types].xml": f'<?xml version="1.0" encoding="UTF-8"?><Types xmlns="{ns}/package/2006/content-types">'
            '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.'
            'spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/'
            'vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
        "_rels/.rels": f'<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="{ns}/package/2006/relationships">'
            f'<Relationship Id="rId1" Type="{ns}/officeDocument/2006/relationships/officeDocument" '
            'Target="xl/workbook.xml"/></Relationships>',
        "xl/workbook.xml": f'<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="{ns}/spreadsheetml/2006/main" '
            f'xmlns:r="{ns}/officeDocument/2006/relationships"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/>'
            '</sheets></workbook>',
        "xl/_rels/workbook.xml.rels": f'<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="{ns}/package/2006/'
            f'relationships"><Relationship Id="rId1" Type="{ns}/officeDocument/2006/relationships/worksheet" '
            'Target="worksheets/sheet1.xml"/></Relationships>',
        "xl/worksheets/sheet1.xml": f'<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="{ns}/spreadsheetml/2006/'
            f'main"><sheetData>{data}</sheetData></worksheet>',
    }
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, text in parts.items():
            z.writestr(name, text)
    return buf.getvalue()


DOCS_DIR = f"{SHARED}/Documents"


def seed_sheet(w):
    import base64
    w.d.rpc("debug.writeFile", path=f"{DOCS_DIR}/Trip budget.xlsx", content=base64.b64encode(
        xlsx_bytes(BUDGET_ROWS)).decode(), encoding="base64")


BUDGET = OFFICE + ("t=Sheets", "wait:1", "Trip budget", "wait:3")




def activity(w, component, **extras):
    """Start a debug-build playground activity (exported only in debug builds) with string/boolean extras."""
    args = " ".join(f"--ez {k} {str(v).lower()}" if isinstance(v, bool) else f"--es {k} {v}" for k, v in extras.items())
    w.d.sh(f"am force-stop {PKG}")
    w.d.sh(f"am start -W -n {PKG}/{component} {args}")
    time.sleep(3)


def sec_publish(w):
    """Publish screens need a Senko subscription; the debug PublishPlaygroundActivity renders the same composables
    with made-up data for screenshots."""
    pg = "act:.publish.PublishPlaygroundActivity|show="
    for screen, state, show in [("publish-consent", "populated", "sheet-publish"),
                                ("publish-consent", "loading", "preview-working"),
                                ("publish-consent", "error", "preview-failed"),
                                ("published-apps-home", "populated", "home"),
                                ("published-apps-settings", "populated", "list"),
                                ("published-apps-settings", "empty", "list-empty"),
                                ("published-apps-settings", "loading", "list-loading"),
                                ("published-apps-settings", "error", "list-unavailable")]:
        w.screen(screen, state, pg + show, renav=True)




def sec_shell(w):
    F, S = fx(w), w.screen
    F.seed()
    S("shell-split-layout", "populated", *CHAT)
    S("shell-split-layout", "selected", *HIST, "lp:Odd numbers sum")
    S("shell-share-receiver", "populated", "share", renav=True)


def sec_billing(w):
    S = w.screen
    S("billing-plans", "populated", *SETTINGS, "Find your plan", "wait:3")
    S("billing-plans", "loading", *SETTINGS, "Find your plan", quick=True)
    S("billing-plans", "error", "net:off", *SETTINGS, "Find your plan", "wait:8", renav=True)
    S("onboarding-ai-data-sharing", "populated", *SETTINGS, "AI connection", "About your data")


def sec_automations(w):
    S = w.screen
    S("scheduled-tasks", "empty", *SETTINGS, "Scheduled Tasks")
    S("scheduled-task-edit", "populated", *SETTINGS, "Scheduled Tasks", "d=New scheduled task", "esc")
    S("scheduled-task-edit", "keyboard", *SETTINGS, "Scheduled Tasks", "d=New scheduled task", "wait:1", "Label", "wait:1")
    w.try_go(*SETTINGS, "Scheduled Tasks")
    if not w.locate("Museum tickets", timeout=2, scroll=False):
        w.try_go("d=New scheduled task", "wait:1", "Label", "type:Museum tickets", "Prompt",
             "type:Check whether museum tickets for Saturday are still available", "esc", "Save", "wait:2")
    S("scheduled-tasks", "populated", *SETTINGS, "Scheduled Tasks")


def sec_tools(w):
    F, S = fx(w), w.screen
    F.seed()
    S("tool-activity-capsule", "populated", *TOOLS)
    S("rich-cards", "populated", *CARDS)
    S("content-report", "populated", *CHAT, *MORE, "Advanced", "wait:1", "Report reply")
    S("chat-thinking", "populated", *THINK)


IMAGES = PROD + ("t=Images",)
VIDEOS = PROD + ("t=Videos",)
CODE = PROD + ("t=Code",)






CODE_LIB = f"{SHARED}/Code"
CODE_FILES = {
    "README.md": "# Trip site\n\nA small sample site for the weekend trip.\n",
    "index.html": "<!doctype html>\n<html>\n<head><title>Trip site</title>\n<link rel=\"stylesheet\" "
                  "href=\"style.css\"></head>\n<body>\n<h1>Weekend trip</h1>\n<p>Museum on Saturday, park on "
                  "Sunday.</p>\n</body>\n</html>\n",
    "style.css": "body {\n  font-family: sans-serif;\n  margin: 24px;\n}\n\nh1 {\n  color: #a0401f;\n}\n",
    "app.py": "def total(costs):\n    return sum(costs)\n\n\ndef describe(day, plan):\n    return f\"{day}: "
              "{plan}\"\n\n\nprint(total([12, 0]))\nprint(describe(\"Saturday\", \"Museum\"))\n",
}


def build_code_repo():
    """A fixture Git repository built on the host with a made-up author and an example.com remote (two commits,
    a second branch, one modified and one new file), so the Git screens have something to show."""
    import shutil
    base = REPO / "build/style/tmp/style-code"
    shutil.rmtree(base, ignore_errors=True)  # one fixed folder, rebuilt each time (no pile of temp folders)
    for old in (REPO / "build/style/tmp").glob("style-code-*"):
        shutil.rmtree(old, ignore_errors=True)
    root = base / "trip-site"
    root.mkdir(parents=True)
    env = {"HOME": str(root.parent), "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
           "PATH": "/usr/bin:/bin:/opt/homebrew/bin", "GIT_AUTHOR_NAME": "Sample Author",
           "GIT_AUTHOR_EMAIL": "sample@example.com", "GIT_COMMITTER_NAME": "Sample Author",
           "GIT_COMMITTER_EMAIL": "sample@example.com", "GIT_AUTHOR_DATE": "2026-12-05T10:00:00",
           "GIT_COMMITTER_DATE": "2026-12-05T10:00:00"}

    def git(*a):
        subprocess.run(["git", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main", *a], cwd=root,
                       env=env, check=True, capture_output=True)
    git("init", "-q")
    git("config", "user.name", "Sample Author")
    git("config", "user.email", "sample@example.com")
    for name, text in CODE_FILES.items():
        (root / name).write_text(text)
    git("add", "-A")
    git("commit", "-q", "-m", "Start the trip site")
    (root / "style.css").write_text(CODE_FILES["style.css"] + "\np {\n  line-height: 1.5;\n}\n")
    git("commit", "-q", "-am", "Space out the paragraphs")
    git("branch", "museum-day")
    git("remote", "add", "origin", "https://example.com/sample/trip-site.git")
    shutil.rmtree(root / ".git/hooks", ignore_errors=True)
    (root / "README.md").write_text(CODE_FILES["README.md"] + "\nOpening hours: 10:00 to 18:00.\n")
    (root / "packing.md").write_text("# Packing\n\n- Tickets\n- Water\n")
    return root


def build_conflict_repo():
    """merge-practice: a fixture repository stopped mid-merge with a conflict in plan.md, for the Git conflicts
    screen (made-up author, no remote)."""
    import shutil
    root = REPO / "build/style/tmp/style-code/merge-practice"
    shutil.rmtree(root, ignore_errors=True)
    root.mkdir(parents=True)
    env = {"HOME": str(root.parent), "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
           "PATH": "/usr/bin:/bin:/opt/homebrew/bin", "GIT_AUTHOR_NAME": "Sample Author",
           "GIT_AUTHOR_EMAIL": "sample@example.com", "GIT_COMMITTER_NAME": "Sample Author",
           "GIT_COMMITTER_EMAIL": "sample@example.com", "GIT_AUTHOR_DATE": "2026-12-05T10:00:00",
           "GIT_COMMITTER_DATE": "2026-12-05T10:00:00"}

    def git(*a, check=True):
        subprocess.run(["git", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main", *a], cwd=root,
                       env=env, check=check, capture_output=True)
    git("init", "-q")
    (root / "plan.md").write_text("# Plan\n\nSaturday: museum\n")
    git("add", "-A")
    git("commit", "-q", "-m", "Start the plan")
    git("checkout", "-q", "-b", "park-day")
    (root / "plan.md").write_text("# Plan\n\nSaturday: park walk\n")
    git("commit", "-q", "-am", "Saturday in the park")
    git("checkout", "-q", "main")
    (root / "plan.md").write_text("# Plan\n\nSaturday: museum and lunch\n")
    git("commit", "-q", "-am", "Add lunch")
    git("merge", "park-day", check=False)  # stops with a conflict in plan.md
    shutil.rmtree(root / ".git/hooks", ignore_errors=True)
    return root


def seed_code(w):
    import base64
    d = w.d
    have = d.rpc("debug.shellExecute", command=f"ls {CODE_LIB} 2>/dev/null")["output"]
    for name, build in (("trip-site", build_code_repo), ("merge-practice", build_conflict_repo)):
        if name in have:
            continue
        root = build()
        for f in sorted(root.rglob("*")):
            if f.is_file():
                d.rpc("debug.writeFile", path=f"{CODE_LIB}/{name}/{f.relative_to(root)}",
                      content=base64.b64encode(f.read_bytes()).decode(), encoding="base64")
    d.rpc("debug.shellExecute", command=f"mkdir -p {CODE_LIB}/empty-project")
    # Code lists projects from its registry (files/code/registry.json). It adopts the library's folders only through
    # its own recovery for a registry it can't read (CodeStore.read moves that file aside as
    # registry-unreadable-<time>.json and writes a new, valid registry listing every library folder). The walk
    # uses that recovery once, when a fixture folder is missing from the registry, and removes the set-aside file
    # after Code has rebuilt the registry.
    def registry():
        return subprocess.run(["adb", "-s", d.serial, "shell", "run-as", PKG, "cat", "files/code/registry.json"],
                              capture_output=True, text=True, timeout=30).stdout
    if not all(name in registry() for name in ("trip-site", "merge-practice", "empty-project")):
        d.sh(f"am force-stop {PKG}")
        subprocess.run(["adb", "-s", d.serial, "exec-in", "run-as", PKG, "sh", "-c",
                        "mkdir -p files/code && cat > files/code/registry.json"], input=b"{", timeout=30)
        w.try_go(*CODE, "wait:3")  # Code reads the registry, sets the unreadable one aside and adopts the folders
        if "trip-site" in registry():
            d.sh(f"run-as {PKG} sh -c 'rm -f files/code/registry-unreadable-*.json'")
        else:
            d.say("Code did not rebuild its registry with the fixture projects")


CODE_NEW = CODE + ("d=New or open project", "wait:1")
TRIP = CODE + ("trip-site", "wait:3")
TRIP_FILE = TRIP + ("wait:2", "t=Files", "wait:1.5", "app.py", "wait:2")
TRIP_GIT = TRIP + ("t=Git", "wait:2")
TRIP_RUN = TRIP + ("t=Run", "wait:2")




def clean_office(w, fixtures_too=False):
    """Remove the documents that earlier recipes created from templates (Report…, Untitled…), keeping the seeded
    fixtures (Trip budget.xlsx) unless fixtures_too, so repeated walks do not pile files up in the Office library."""
    files = "*" if fixtures_too else "Report* Untitled*"
    try:
        w.d.rpc("debug.shellExecute", command=f"cd '{DOCS_DIR}' 2>/dev/null && rm -rf {files}")
    except RuntimeError as e:
        w.d.say(f"office clean-up skipped: {e}")


def sec_slides(w):
    S = w.screen
    wide = w.d.device == "tablet"
    DECK = NEW + ("New Presentation", "wait:3", "is:r=slides.editor.more|New Presentation did not open the editor")
    MORE_ = DECK + ("r=slides.editor.more", "wait:1")
    if wide:
        INSERT = ("r=slides.ribbon.tab.insert", "wait:1")
        TEXT = DECK + INSERT + ("r=slides.ribbon.textbox", "wait:2")
        TABLE = DECK + INSERT + ("r=slides.ribbon.table", "wait:1", "r=slides.ribbon.table.insert", "wait:2")
        EDIT_TEXT = TEXT + ("t=Edit Text", "wait:1.5")  # the new text box opens the Shape tab, Edit Text first
        EDIT_CELLS = TABLE + ("?r=slides.ribbon.tab.table", "wait:1", "r=slides.ribbon.editcells", "wait:1.5")
        SHARE = DECK + ("r=slides.editor.share", "wait:1")
        REVIEW = DECK + ("r=slides.ribbon.tab.review", "wait:1", "~Spelling", "wait:2")
    else:
        INSERT = ("r=slides.editor.insert", "wait:1", "is:r=slides.insert|the + button did not open the Insert sheet")
        TEXT = DECK + INSERT + ("r=slides.insert.textbox", "wait:2")
        TABLE = DECK + INSERT + ("r=slides.insert.table", "wait:1", "r=slides.insert.table.insert", "wait:2")
        FORMAT = ("r=slides.editor.format", "wait:1.5", "is:r=slides.format.sheet|Aa did not open the format sheet")
        EDIT_TEXT = TEXT + FORMAT + ("?r=slides.format.tab.text", "wait:1", "r=slides.format.edittext", "wait:1.5")
        EDIT_CELLS = TABLE + FORMAT + ("?r=slides.format.tab.table", "wait:1", "r=slides.format.editcells", "wait:1.5")
        # below 480 dp Play and Share are items of ⋯ (SlidesTopBar): Share opens its own page of the menu
        SHARE = MORE_ + ("r=slides.editor.share", "wait:1")
        # the phone ⋯ menu carries the Review tab's tools (SlideRibbon.PHONE_MENU): Check Spelling is its own item
        REVIEW = MORE_ + ("r=slides.editor.spelling", "wait:2")
    MORE_TOOL = MORE_ + ("r=slides.editor.moretools", "wait:1.5", "is:r=slides.moretools.search",
                         "r=slides.moretools.search", "type:Custom slide size", "wait:1", "Custom slide size#1",
                         "wait:1.5", "is:r=slides.form|Custom slide size did not open its control form")
    S("slides-editor", "empty", *DECK)
    S("slides-editor", "populated", *TEXT, "tapin:r=slides.canvas.slide@0.04,0.96", "wait:1")
    S("slides-editor", "selected", *TEXT, "is:r=slides.canvas.slide")
    S("slides-editor", "error", *DECK, f"lock:w:{SH}", *TEXT[len(DECK):], "wait:6", renav=True)
    S("slides-editor", "keyboard", *TEXT, "tapin2:r=slides.canvas.slide@0.5,0.5", "wait:1.5")
    S("slides-rail-menu", "populated", *DECK, "lp:r=slides.rail.slide.1", "wait:1",
      "is:r=slides.rail.menu.duplicate|long-pressing the first slide in the rail opened no menu")
    S("slides-canvas-menu", "selected", *TEXT, "lpin:r=slides.canvas.slide@0.5,0.5", "wait:1",
      "is:r~slides.menu|long-pressing the text box opened no canvas menu")
    S("slides-canvas-tools", "populated", *DECK, "r=slides.canvas.tool.draw", "wait:1", "is:Pen")
    if wide:
        S("slides-controls", "populated", *TEXT, "?r=slides.ribbon.tab.home", "wait:1", "r=slides.ribbon.font",
          "wait:1.5")
    else:
        S("slides-format-sheet", "populated", *TEXT, *FORMAT)
        S("slides-controls", "populated", *TEXT, *FORMAT, "?r=slides.format.tab.text", "wait:1",
          "r=slides.format.font", "wait:1.5")
    S("slides-review-sheet", "populated", *REVIEW, "is:r=slides.review|the Spelling review dialog did not open")
    S("slides-control-form", "populated", *MORE_TOOL)
    S("slides-control-form", "keyboard", *MORE_TOOL, "field:0", "wait:1")
    S("slides-control-form", "error", *MORE_TOOL, "field:0", "clear", "type:0", "r=slides.form.apply",
      "wait:1.5", "is:r=slides.form|the form closed, so a width of 0 was accepted and no error shows")
    S("slides-text-editor", "populated", *EDIT_TEXT, "is:Edit text", "esc")
    S("slides-text-editor", "keyboard", *EDIT_TEXT, "is:Edit text", "field:0", "wait:1")
    S("slides-table-editor", "populated", *EDIT_CELLS, "is:Table cells", "esc")
    S("slides-table-editor", "keyboard", *EDIT_CELLS, "is:Table cells", "t=Empty", "wait:1.5", "field:0", "wait:1")
    S("slides-share-menu", "populated", *SHARE, "is:~Export Options")
    S("slides-export-options", "populated", *SHARE, "~Export Options", "wait:1.5", "is:Export presentation")
    S("slides-export-options", "loading", *SHARE, "~Export Options", "wait:1.5", "is:Export presentation",
      "t=Export", "wait:0.3", quick=True)
    S("slides-more-menu", "populated", *MORE_)
    S("slides-more-tools", "populated", *MORE_, "r=slides.editor.moretools", "wait:1.5", "is:r=slides.moretools.search")
    S("slides-preferences", "populated", *MORE_, "r=slides.editor.preferences", "wait:1.5")
    S("slides-about", "populated", *MORE_, "r=slides.editor.about", "wait:1.5")
    S("slides-info", "populated", *MORE_, "r=slides.editor.info", "wait:1.5", "is:Modified")
    S("slides-rename", "populated", *MORE_, "r=slides.editor.rename", "wait:1", "is:r=slides.rename.field", "esc")
    S("slides-rename", "keyboard", *MORE_, "r=slides.editor.rename", "wait:1", "r=slides.rename.field", "wait:1")
    # ⋯ › View lists view modes and toggles only (DeckViewMenuItems); Slide Master is a More Tools form (master index),
    # and Apply opens the master bar (DeckMasterRail): Editing master, Close master, then one button per master
    MASTER = MORE_ + ("r=slides.editor.moretools", "wait:1.5", "r=slides.moretools.search", "type:Slide Master",
                      "wait:1", "Slide Master#1", "wait:1.5", "is:r=slides.form", "r=slides.form.apply", "wait:1.5",
                      "?r=slides.moretools.done", "wait:2")
    S("slides-master-menu", "populated", *MASTER, "is:Close master",
      "tapin:Close master@1.8,0.5", "wait:1", "is:Edit master|the master's button opened no menu")
    if wide:
        S("slides-play-menu", "populated", *DECK, "lp:r=slides.editor.play", "wait:1",
          "is:r=slides.editor.play.start")
        S("slides-show", "populated", *DECK, "r=slides.editor.play", "wait:2", "not:r=slides.editor.more")
    else:
        S("slides-show", "populated", *MORE_, "r=slides.editor.play", "wait:2", "not:r=slides.editor.more")


def sec_editor_panel(w):
    """The editor chat panel (Ask Senko) through the debug EditorChatPlaygroundActivity, which renders the panel over a
    sample document with the scripted model: no account and no real model."""
    S = w.screen
    pg = "act:.ui.editor.panel.EditorChatPlaygroundActivity|scripted=true|detent=half"
    S("editor-ask-panel", "populated", pg + "|demo=true", renav=True)
    S("editor-ask-panel", "empty", pg, renav=True)
    S("editor-ask-panel", "keyboard", pg, "t=Ask Senko…", "wait:1.5", renav=True)
    S("editor-ask-panel", "loading", pg, "t=Ask Senko…", "type:Shorten line 3", "d=Send", "wait:0.4",
      quick=True)
    S("editor-model-picker", "populated", pg + "|demo=true", "d=Model", "wait:1.5", renav=True)
    S("editor-model-picker", "selected", pg + "|demo=true", "d=Model", "wait:1.5", "t=Fixture Chat", "wait:1.5",
      "?d=Model", "wait:1.5", "is:t=Done|the picker did not open again after a row was chosen", renav=True)
    # a document line on the panel's chip opens in the chat's own file preview
    S("editor-file-preview", "populated", pg + "|demo=true", "Line 3#1", "wait:2",
      "is:d=Close|the chip opened no file preview", renav=True)
    # the shared EditorHistoryList (Images History, Videos History) and EditorColorRow's Custom colour dialog
    S("editor-history", "populated", *IMG, *(("r=images.editor.more", "wait:1", "History…")
                                             if w.d.device == "phone" else ("t=History", "wait:1", "is:r=images.panel.history")),
      "wait:1.5", "is:History|History opened no history list")
    S("editor-color-picker", "populated", *VID, *VIDEO_MEDIA[w.d.device], "Color clip", "wait:1.5",
      "is:r=videos.panel|the colour clip's form did not open", "~Custom…", "wait:1.5",
      "is:Hue|Custom… opened no colour dialog")  # the dialog is its own window, untagged
    # SenkoMenuButton (was EditorMenuButton): Images' Add image and the Video tools' menus are built on it
    S("editor-menu-button", "populated", *IMG, "r=images.editor.more", "wait:1", "Add Image", "wait:1",
      "is:From Photos|Add Image opened no source menu")


IMG = IMAGES + ("t=Untitled", "wait:3", "is:r=images.canvas.panel|the Untitled image did not open in the editor")
VID = VIDEOS + ("t=Untitled Video", "wait:3", "is:r=videos.editor|the Untitled Video project did not open")
# the media panel: a sheet from the tool strip on phones, the inspector's Media tab in the wide editor
# the phone Media sheet is a ModalBottomSheet window: its rows carry no test tags, so they are found by their words
VIDEO_MEDIA = {"phone": ("r=videos.tool.media", "wait:1.5", "is:Project media|the Media tool opened no media sheet"),
               # the inner display's inspector is short: Color clip and Title sit below Project media, so the panel scrolls up first
               "tablet": ("?r=videos.inspector.tab.media", "wait:1.5", "swipe:0.8,0.5,0.8,0.2", "wait:1",
                          "swipe:0.8,0.5,0.8,0.2", "wait:1")}


def sec_images(w):
    S = w.screen
    wide = w.d.device == "tablet"
    S("images-library", "empty", *IMAGES)
    S("images-library-menus", "populated", *IMAGES, "d=New or Import")
    S("images-new", "populated", *IMAGES, "d=New or Import", "~New image", "esc")
    S("images-new", "keyboard", *IMAGES, "d=New or Import", "~New image", "Image name")
    S("images-editor", "populated", *IMAGES, "d=New or Import", "~New image", "esc", "Create", "wait:3",
      "is:r=images.canvas.panel")
    S("images-library", "populated", *IMAGES)
    S("images-library", "error", f"lock:r:{SH}/Images", *IMAGES, "wait:2", renav=True)
    S("images-library-dialogs", "error", *IMAGES, f"lock:w:{SH}/Images", "d=More actions", "Rename", "wait:1",
      "field:0", "type:2", "esc", "Confirm Rename", "wait:2", renav=True)
    # the header menus are popup windows, which carry no test tags (only the screen root sets testTagsAsResourceId)
    MOREI = IMG + ("r=images.editor.more", "wait:1.5", "is:Rename…|⋯ opened no menu")
    S("images-editor-menus", "populated", *MOREI)
    if wide:  # the wide editor shows Layers inline beside the canvas: its blend menu and add menu are the sheet's parts
        S("images-layers", "populated", *IMG, "is:r=images.panel.layers")
        S("images-layers", "selected", *IMG, "r=images.panel.layers.blend", "wait:1",
          "is:Multiply|the blend control opened no menu")
    else:
        S("images-layers", "populated", *IMG, "~Layer 1", "wait:1.5")
        S("images-layers", "selected", *IMG, "~Layer 1", "wait:1.5", "r=images.panel.layers.blend", "wait:1",
          "is:Multiply|the blend control opened no menu")
    S("images-history", "populated", *IMG, *(("t=History", "wait:1", "is:r=images.panel.history") if wide else
                                              ("r=images.editor.more", "wait:1", "History…")),
      "wait:1.5", "is:History")
    S("images-size", "populated", *MOREI, "Image Size…", "wait:1.5", "is:Width")
    S("images-size", "keyboard", *MOREI, "Image Size…", "wait:1.5", "field:0",
      "wait:1")
    # the zoom percentage: a tap switches Fit / 100 %, a long-press opens More zoom levels
    S("images-zoom-menu", "populated", *IMG, "lp:r=images.canvas.tool.zoom", "wait:1",
      "is:r=images.zoom.menu.fit|a long press on the zoom percent opened no menu")  # Zoom in/out join it on narrow bars only
    S("images-canvas-menu", "selected", *IMG, "lpin:r=images.canvas.panel@0.5,0.5", "wait:1",
      "is:Arrange|long-pressing the canvas opened no menu")
    S("images-tool-menus", "populated", *IMG, "r=images.tool.crop", "wait:1.5", "r=images.crop.aspect", "wait:1",
      "is:Free|the crop aspect control opened no menu")
    S("images-move", "populated", *IMG, "r=images.tool.move", "wait:1", "r=images.move.actions", "wait:1",
      "~Position & size", "wait:1.5", "is:~Width")
    S("images-move", "keyboard", *IMG, "r=images.tool.move", "wait:1", "r=images.move.actions", "wait:1",
      "~Position & size", "wait:1.5", "field:0", "wait:1")
    S("images-editor", "selected", *IMG, "r=images.tool.selection", "wait:1",
      "dragin:r=images.canvas.panel@0.3,0.3,0.7,0.6", "wait:1", "is:r=images.canvas.ants|no selection outline was drawn")
    if wide:
        S("images-color-picker", "populated", *IMG, "r=images.colors.fg", "wait:1.5",
          "is:t=Foreground color|the foreground well opened no colour sheet")  # a ModalBottomSheet window: its tags are not exposed
    S("images-command-form", "populated", *MOREI, "t=Image", "wait:1", "r~images.command.", "wait:1.5",
      "is:d=Apply|the first Image command opened no form")
    # an adjustment layer's Edit <kind> opens its parameters again in the seed sheet (ImagesAdjustmentControls)
    LAYERS = ("is:r=images.panel.layers",) if wide else ("~Layer 1", "wait:1.5")
    S("images-seed-sheet", "populated", *IMG, *LAYERS, "r=images.layers.add", "wait:1",
      "t=Adjustment", "wait:1", "Levels", "wait:2", "?d=Apply",
      "wait:1.5", "~Edit ", "wait:1.5", "is:d=Apply|Edit opened no parameter sheet")
    S("images-library-dialogs", "populated", *IMAGES, "d=More actions", "Rename", "wait:1", "esc")
    S("images-library-dialogs", "keyboard", *IMAGES, "d=More actions", "Rename", "wait:1")
    S("images-editor-dialogs", "populated", *MOREI, "Rename…", "wait:1", "esc")
    S("images-editor-dialogs", "keyboard", *MOREI, "Rename…", "wait:1")
    S("images-editor-dialogs", "error", *IMG, f"lock:w:{SH}/Images", "r=images.editor.more", "wait:1.5", "Rename…",
      "wait:1", "field:0", "type:2", "esc", "t=Rename", "wait:2", renav=True)
    # Delete removes the file first and leaves the open image as it was when that throws (ImagesModel.deleteOpen):
    # with the folder write-locked the image stays and the editor shows the error
    S("images-editor", "error", *IMG, f"lock:w:{SH}/Images", "r=images.editor.more", "wait:1.5", "Delete Image…",
      "wait:1", "t=Delete", "wait:2", "is:r=images.canvas.panel|the editor closed after Delete", renav=True)


def sec_videos(w):
    S = w.screen
    M = VIDEO_MEDIA[w.d.device]
    S("videos-library", "empty", *VIDEOS)
    S("videos-library-menus", "populated", *VIDEOS, "d=New or Import")
    S("videos-new", "populated", *VIDEOS, "d=New or Import", "New Video", "esc")
    S("videos-new", "keyboard", *VIDEOS, "d=New or Import", "New Video", "wait:1", "field:0", "wait:1.5")
    S("videos-editor", "empty", *VIDEOS, "d=New or Import", "New Video", "esc", "Create", "wait:3",
      "is:r=videos.editor")
    S("videos-library", "populated", *VIDEOS)
    S("production-root", "populated", *PROD, "t=Videos", "wait:1")
    # two colour clips on the timeline (once): the populated, selected, clip-menu and transition states need them
    w.try_go(*VID)
    if w.locate("r~videos.timeline.clip.", timeout=2, scroll=False, index=1) is None:  # fewer than two clips
        for _ in range(2):
            w.try_go(*VID, *M, "Color clip", "wait:1.5", "is:r=videos.panel", "r=videos.panel.apply", "wait:2")
    CLIP = ("r~videos.timeline.clip.", "is:r~videos.timeline.clip.|the timeline has no clip")
    S("videos-editor", "populated", *VID, "is:r~videos.timeline.clip.")
    S("videos-editor", "selected", *VID, *CLIP, "wait:1")
    # Android's clip menu is the context bar (VideoContextBar) a selected clip raises above the tool strip
    S("videos-clip-menu", "selected", *VID, *CLIP, "wait:1", "is:r=videos.context|selecting the clip raised no context bar")
    S("videos-transition", "populated", *VID, "r~videos.timeline.addTransition.", "wait:1.5",
      "is:r=videos.panel.transition|the cut between the clips offered no transition")
    S("videos-command-form", "populated", *VID, *M, "Color clip", "wait:1.5", "is:r=videos.panel")
    S("videos-command-form", "keyboard", *VID, *M, "Color clip", "wait:1.5", "is:r=videos.panel", "field:0",
      "wait:1")
    S("videos-title", "populated", *VID, *M, "Title", "wait:1.5", "is:r=videos.panel.title")
    S("videos-title", "keyboard", *VID, *M, "Title", "wait:1.5", "is:r=videos.panel.title", "field:0", "wait:1")
    if w.d.device == "phone":
        S("videos-panel-sheet", "populated", *VID, *M)
    S("videos-more-menu", "populated", *VID, "d=Video actions", "wait:1")
    TOOLS = VID + ("Tools", "wait:1.5", "is:Editing tools|Tools opened no Editing tools sheet")
    S("videos-tools", "populated", *TOOLS)
    S("videos-advanced", "populated", *TOOLS, "Export a timeline", "wait:1",
      "is:FCPXML|Export a timeline opened no format menu")
    S("videos-control-menus", "populated", *TOOLS, "Color scopes", "wait:1.5",
      "Scope", "wait:1", "is:~Waveform|the Scope row opened no menu")
    S("videos-history", "populated", *VID, *(("d=Video actions", "wait:1.5", "t=History") if w.d.device == "phone"
                                             else ("r=videos.inspector.tab.history",)), "wait:1.5",
      "is:Opened|History opened no history list")
    S("videos-rename", "populated", *VID, "d=Video actions", "wait:1", "Rename…", "wait:1", "esc")
    S("videos-rename", "keyboard", *VID, "d=Video actions", "wait:1", "Rename…", "wait:1.5")
    S("videos-editor", "error", *VID, "lock:w:files/Videos", "d=Video actions", "wait:1", "Rename…", "wait:1.5",
      "field:0", "type:2", "esc", "t=Rename", "wait:2", "is:~could not be updated|the rename into a write-locked library "
      "showed no alert", renav=True)
    S("videos-library", "error", *VIDEOS, "lock:w:files/Videos", "d=More actions", "wait:1", "~Duplicate", "wait:2",
      "is:~could not be updated|a duplicate into a write-locked library showed no alert", renav=True)
    S("videos-delete", "populated", *VIDEOS, "d=More actions", "Delete", "wait:1")
    S("videos-share-menu", "populated", *VID, "Share")


B2 = ("r=sheets.cell.B2", "wait:1")


def select_range(ref):
    """Select a range the way a finger does: tap its first cell, then drag the selection handle (the first cell's
    bottom-right corner) to the centre of its last cell. The name box only shows the reference; it takes no typing."""
    first, last = ref.split(":")

    def rc(name):
        m = re.match(r"([A-Z]+)(\d+)", name)
        col = 0
        for ch in m.group(1):
            col = col * 26 + ord(ch) - 64
        return col, int(m.group(2))
    (c1, r1), (c2, r2) = rc(first), rc(last)
    away = "r=sheets.cell.D8"  # a tap elsewhere first: a tap on the selected cell would open its menu
    # an inserted chart or PivotTable leaves the workbook on its own sheet: back to the data first
    return ("?t=Budget", "wait:1", away, "wait:1", f"r=sheets.cell.{first}", "wait:1",
            f"dragin:r=sheets.cell.{first}@0.97,0.97,{c2 - c1 + 0.5},{r2 - r1 + 0.5}", "wait:1.5",
            f"is:~{ref}|dragging the selection handle did not select {ref}")


def sec_sheets(w):
    S = w.screen
    wide = w.d.device == "tablet"
    seed_sheet(w)
    # the walk's own added sheets can be the one that reopens: the Budget tab first
    BUD = BUDGET + ("?t=Budget", "wait:1", "is:r=sheets.cell.B2|the Trip budget workbook did not open")
    # a tap on a cell inside the selection opens the cell menu (SheetsGrid: selection.contains -> menuOpen)
    MENU = B2 + ("r=sheets.cell.B2", "wait:1", "is:r=sheets.menu|a second tap on the selected cell opened no menu")
    RANGE_MENU = select_range("A1:C5") + ("r=sheets.cell.B2", "wait:1", "is:r=sheets.menu")
    S("sheets-editor", "populated", *BUD)
    S("sheets-editor", "selected", *BUD, *B2)
    S("sheets-editor", "keyboard", *BUD, *B2, "r=sheets.formula", "wait:1", "wait:1.5")
    S("sheets-editor", "error", *BUD, f"lock:w:{SH}", *B2, "r=sheets.formula", "wait:1", "type:Gallery", "enter",
      "wait:6", "esc", "wait:1", "is:~Couldn|an edit saved into the write-locked Documents folder showed no alert",
      renav=True)
    S("sheets-cell-menu", "selected", *BUD, *MENU)
    S("sheets-series", "populated", *BUD, *MENU, "r=sheets.menu.fillseries", "wait:1", "is:r=sheets.series")
    if wide:  # wide windows have the ribbon; Format… is a cell-menu item on phones only (SheetMenu.items format=)
        RIB = ("?r=sheets.ribbon.tab.home", "wait:1")
        # the inner display is too narrow for the whole Home row: Number format and Merge fold under More (⋯)
        NUM = ("?r=sheets.ribbon.more", "wait:1", "r=sheets.ribbon.number", "wait:1")
        S("sheets-format-menus", "populated", *BUD, *B2, *RIB, *NUM,
          "is:~Custom|the number format control opened no menu")
        S("sheets-custom-format", "populated", *BUD, *B2, *RIB, *NUM, "~Custom",
          "wait:1.5", "is:r=sheets.custom", "esc")
        S("sheets-custom-format", "keyboard", *BUD, *B2, *RIB, *NUM, "~Custom",
          "wait:1.5", "is:r=sheets.custom", "field:0", "wait:1")
        SIZE = BUD + B2 + ("?r=sheets.ribbon.tab.cells", "wait:1", "r=sheets.ribbon.columnwidth", "wait:1.5")
        MERGE = BUD + select_range("A1:B1") + RIB + ("?r=sheets.ribbon.more", "wait:1", "r=sheets.ribbon.merge", "wait:1.5")
    else:
        FMT = B2 + ("r=sheets.format", "wait:1.5", "is:r=sheets.format.sheet|Format opened no tool panel")
        S("sheets-format-menus", "populated", *BUD, *FMT, "r=sheets.format.tab.text", "wait:1", "r=sheets.format.font",
          "wait:1.5")
        # on a number cell (C2): Custom applies to the cell's value and shows its code field under the list
        CUSTOM = BUD + ("r=sheets.cell.C2", "wait:1", "r=sheets.format", "wait:1.5", "is:r=sheets.format.sheet") + ("r=sheets.format.tab.number", "wait:1", "Custom", "wait:1.5",
                              "see:r=sheets.format.custom.field", "wait:1")  # Custom's code field sits under the list
        S("sheets-custom-format", "populated", *CUSTOM, "esc")
        S("sheets-custom-format", "keyboard", *CUSTOM, "r=sheets.format.custom.field", "wait:1")
        SIZE = BUD + FMT + ("r=sheets.format.tab.cell", "wait:1", "r=sheets.format.columnwidth.value", "wait:1.5")
        MERGE = BUD + select_range("A1:B1") + ("r=sheets.format", "wait:1.5", "r=sheets.format.tab.cell", "wait:1",
                                               "r=sheets.format.merge", "wait:1.5")
    S("sheets-size-sheet", "populated", *SIZE, "is:r=sheets.size", "esc")
    S("sheets-size-sheet", "keyboard", *SIZE, "is:r=sheets.size", "r=sheets.size.field", "wait:1")
    S("sheets-merge", "populated", *MERGE, "is:r=sheets.merge|Merge asked nothing (Merge these cells? shows when both "
                                            "cells hold data)")
    if wide:  # the cell menu runs past the inner display's bottom; the Data tab's Insert menu holds both
        DATA_INSERT = select_range("A1:C5") + ("r=sheets.ribbon.tab.data", "wait:1", "r=sheets.ribbon.insert", "wait:1")
        CHART = BUD + DATA_INSERT + ("~Insert Chart", "wait:1.5", "is:r=sheets.charttype")
    else:
        CHART = BUD + RANGE_MENU + ("r=sheets.menu.insertchart", "wait:1.5", "is:r=sheets.charttype")
    S("sheets-chart-type", "populated", *CHART)
    S("sheets-chart-title", "populated", *CHART, "r=sheets.charttype.0", "wait:2",
      "is:r=sheets.chartmenu.title|the new chart's menu was not open (the chart is drawn on the grid canvas and has "
      "no node of its own to tap)", "r=sheets.chartmenu.title", "wait:1.5", "is:r=sheets.charttitle", "esc")
    S("sheets-chart-title", "keyboard", *CHART, "r=sheets.charttype.0", "wait:2", "is:r=sheets.chartmenu.title",
      "r=sheets.chartmenu.title", "wait:1.5", "r=sheets.charttitle.field", "wait:1")
    PIVOT = BUD + (DATA_INSERT + ("~Insert PivotTable", "wait:2") if wide else RANGE_MENU + ("r=sheets.menu.insertpivot", "wait:2")) \
        + ("is:r=sheets.pivot.panel",)
    S("sheets-pivot-panel", "empty", *PIVOT)
    S("sheets-pivot-panel", "populated", *PIVOT, "r=sheets.pivot.field.Plan.menu", "wait:1",
      "r=sheets.pivot.field.Plan.to.rows", "wait:1.5", "r=sheets.pivot.field.Cost.menu", "wait:1",
      "r=sheets.pivot.field.Cost.to.values", "wait:1.5", "is:r=sheets.pivot.rows.0")
    # data typed just below the empty report: adding fields grows the report over it and asks to replace it
    S("sheets-pivot-replace", "populated", *PIVOT, "r=sheets.pivot.close", "wait:1", "r=sheets.cell.A4", "wait:1",
      "r=sheets.formula", "wait:1", "type:Kept", "enter", "wait:1", "esc", "r=sheets.pivot.open", "wait:1.5",
      "r=sheets.pivot.field.Plan.menu", "wait:1", "r=sheets.pivot.field.Plan.to.rows", "wait:2",
      "is:r=sheets.pivot.replace|adding Plan to Rows did not reach the typed cell, so nothing asked to replace it")
    S("sheets-pdf-options", "populated", *BUD, "r=office.title", "wait:1", "r=office.menu.export", "wait:1", "r=sheets.menu.pdf", "wait:1.5")
    S("sheets-delete-tab", "populated", *BUD, "d=Add a sheet", "wait:1.5", "lp:~Sheet", "wait:1", "t=Delete",
      "wait:1")
    # Open in Senko from another app: a CSV viewed through the system's ACTION_VIEW, as a file manager would send it
    # Open in Senko from another app: the fixture CSV, indexed by MediaStore, sent with ACTION_VIEW as a file manager would
    S("sheets-open-with", "populated", "view:trip-budget.csv", "wait:4",
      "is:r=sheets.grid|Senko did not show the opened spreadsheet", renav=True)
    S("sheets-open-with", "loading", "view:trip-budget.csv|nowait", "wait:0.6", quick=True, renav=True)
    BLANK = NEW + ("New Spreadsheet", "wait:3", "is:r=sheets.grid")
    S("sheets-editor", "empty", *BLANK)
    S("sheets-more-menu", "populated", *BLANK, "r=office.title", "wait:1")
    S("sheets-rename-delete", "populated", *BLANK, "r=office.title", "wait:1", "r=office.menu.delete", "wait:1")
    S("sheets-rename-delete", "keyboard", *BLANK, "r=office.title", "wait:1", "r=office.menu.name", "wait:1")
    S("sheets-tab-menus", "populated", *BLANK, "lp:Sheet1")
    S("sheets-rename-tab", "populated", *BLANK, "lp:Sheet1", "~Rename", "is:r=sheets.rename.field", "esc")
    S("sheets-rename-tab", "keyboard", *BLANK, "lp:Sheet1", "~Rename", "r=sheets.rename.field", "wait:1")


def view_file(w, name, wait=True):
    """Open a fixture file in Senko through ACTION_VIEW with a content:// address, as a file manager would: the file
    is pushed to Download, indexed by MediaStore, and its row's URI is sent with a read grant."""
    d = w.d
    local = REPO / "build/style/tmp" / name
    local.parent.mkdir(parents=True, exist_ok=True)
    local.write_text("\n".join(",".join(str(c) for c in row) for row in BUDGET_ROWS) + "\n")
    d.adb("push", str(local), f"/sdcard/Download/{name}")

    def row_id():
        out = d.sh(f"content query --uri content://media/external/downloads --projection _id "
                   f"--where \"_display_name='{name}'\"")
        m = re.search(r"_id=(\d+)", out)
        return m.group(1) if m else None
    rid = row_id()
    if rid is None:
        d.sh(f"am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/{name}")
        time.sleep(3)
        rid = row_id()
    if rid is None:
        raise Skip("MediaStore did not index the fixture CSV, so there was no content:// address to open")
    d.sh(f"am force-stop {PKG}")
    d.sh(f"am start {'-W ' if wait else ''}-a android.intent.action.VIEW -t text/csv --grant-read-uri-permission "
         f"-d content://media/external/downloads/{rid} -n {PKG}/.office.sheets.SheetsOpenActivity")


def sec_code(w):
    S = w.screen
    wide = w.d.device == "tablet"
    # phones switch panes with the bottom tabs (code.tab.*); the wide workspace shows Files beside the editor
    FILES = ("r=code.tab.files", "wait:1.5") if not wide else ()
    if not any(w.path("code-library", "populated", a).exists() for a in w.appearances):
        S("code-library", "empty", *CODE)
    S("code-library-menus", "populated", *CODE_NEW)
    S("code-new", "populated", *CODE_NEW, "New project", "wait:1", "esc")
    S("code-new", "keyboard", *CODE_NEW, "New project", "wait:1", "field:0", "wait:1")
    S("code-clone", "populated", *CODE_NEW, "Clone from URL", "wait:1", "esc")
    S("code-clone", "keyboard", *CODE_NEW, "Clone from URL", "wait:1", "field:0", "wait:1")
    S("code-clone", "loading", *CODE_NEW, "Clone from URL", "wait:1", "field:0",
      f"type:http://10.0.2.2:{FIXTURE_PORT}/slow/trip-site.git", "esc", "t=Clone", "wait:1",
      "not:~save the project", quick=True)  # an emulator that refuses the write ends the clone at once: no progress frame
    # Clone from GitHub, signed out of GitHub: Connect GitHub opens Settings › Integrations over the sheet
    S("code-github-integrations", "populated", *CODE_NEW, "Clone from URL", "wait:1", "r=code.clone.fromGitHub",
      "wait:2", "is:r=code.github.connect|Clone from GitHub showed no Connect GitHub button",
      "r=code.github.connect", "wait:2", "is:Integrations")
    seed_code(w)
    S("code-library", "populated", *CODE, "is:trip-site")
    # forced failures (undone after each capture): an unreadable registry fails loading the recents; write-locked
    # app data fails a rename; a write-locked project folder fails a save
    S("code-library", "error", "lock:r:files/code/registry.json", *CODE, "wait:2",
      "is:t=OK|the Code library showed no alert with its registry unreadable", renav=True)
    S("code-library-dialogs", "error", *CODE, "lock:w:files/code", f"lock:w:{SH}/Code", "d=More for trip-site",
      "Rename", "wait:1", "field:0", "type:2", "esc", "t=Rename", "wait:2",
      "is:t=OK|the rename into a write-locked store showed no alert", renav=True)
    S("code-library-dialogs", "populated", *CODE, "d=More for trip-site", "Rename", "wait:1", "esc")
    S("code-library-dialogs", "keyboard", *CODE, "d=More for trip-site", "Rename", "wait:1", "field:0", "wait:1")
    S("code-workspace", "empty", *CODE, "empty-project", "wait:3", "is:r=code.workspace")
    OPEN = TRIP + ("is:r=code.workspace|trip-site did not open",) + FILES + (
        "r=code.files.row.app.py", "wait:2", "?r=code.tab.code", "wait:1", "is:r=code.editor.text")
    S("code-workspace", "populated", *OPEN)
    S("code-workspace", "error", *OPEN, f"lock:w:{SH}/Code", "tapin:r=code.editor.text@0.6,0.1", "type:x", "wait:5",
      "esc", "wait:1", "is:t=OK|a save into the write-locked project showed no alert", renav=True)
    S("code-workspace", "keyboard", *OPEN, "tapin:r=code.editor.text@0.6,0.1", "wait:1.5")
    S("code-workspace", "selected", *OPEN, "lpin:r=code.editor.text@0.3,0.05", "wait:1")
    S("code-completion", "keyboard", *OPEN, "tapin:r=code.editor.text@0.6,0.1", "wait:1", "key:KEYCODE_MOVE_END",
      "enter", "type:tot", "wait:2", "is:r=code.completion.words|typing tot offered no word completion")
    # the phone's ⋯ stays disabled once the project is open: CodeMoreMenu reads model.session, which is not Compose
    # state, so the button never recomposes enabled (Go to file beside it does). Checked, then noted.
    w.try_go(*TRIP)
    more = w.locate("r=code.workspace.more", timeout=3, scroll=False)
    if more is not None and more.get("enabled") == "false":
        w.note("code-more-menu", "populated", "the ⋯ button stays disabled after the project opens: CodeMoreMenu "
               "reads model.session, a plain field rather than Compose state, so it never recomposes enabled "
               "(checked on the emulator: enabled=false while Go to file beside it is enabled)",
               every_appearance=True)
    else:
        S("code-more-menu", "populated", *TRIP, "r=code.workspace.more", "wait:1", "is:Command palette|⋯ opened no menu")
    S("code-quick-open", "populated", *TRIP, "r=code.workspace.quickOpen", "wait:1", "esc")
    S("code-quick-open", "keyboard", *TRIP, "r=code.workspace.quickOpen", "wait:1", "field:0", "wait:1")
    S("code-quick-open", "empty", *TRIP, "r=code.workspace.quickOpen", "wait:1", "field:0", "type:zzz", "wait:1")
    # the palette by its keyboard shortcut (Ctrl+Shift+P, as on a hardware keyboard); its sheet has no resource-ids
    PALETTE = OPEN + ("sh:input keycombination KEYCODE_CTRL_LEFT KEYCODE_SHIFT_LEFT KEYCODE_P", "wait:2",
                      "is:Command name|Ctrl+Shift+P opened no palette")
    S("code-command-palette", "populated", *PALETTE, "esc")
    S("code-command-palette", "keyboard", *PALETTE, "field:0", "wait:1")
    S("code-outline", "populated", *OPEN, "r=code.status.server", "wait:2", "t=Outline",  # the server sheet's Outline
      "wait:2", "is:r=code.outline.sheet")
    S("code-problems", "empty", *PALETTE, "esc", "field:0", "type:Problems", "wait:1", "~Problems#1",
      "wait:2", "is:r=code.problems")
    S("code-language-server", "populated", *OPEN, "r=code.status.server", "wait:2", "is:r=code.server.sheet")
    # the Run tab's own Open Terminal (the ⋯ item is out of reach while that button stays disabled)
    S("code-terminal", "populated", *TRIP_RUN, "see:Open Terminal", "Open Terminal", "wait:3")
    # the file tree's row menu is a long-press (CodeFileRow combinedClickable onLongClick)
    ROW_MENU = TRIP + ("is:r=code.workspace",) + FILES + ("lp:r=code.files.row.app.py", "wait:1",
                                                          "is:Rename|the long-press opened no row menu")
    S("code-file-menu", "populated", *ROW_MENU)
    S("code-file-dialogs", "populated", *ROW_MENU, "Rename", "wait:1.5", "esc")
    S("code-file-dialogs", "keyboard", *ROW_MENU, "Rename", "wait:1.5", "field:0", "wait:1")
    S("code-git-tab", "populated", *TRIP_GIT)
    S("code-git-tab", "empty", *CODE, "empty-project", "wait:3", *(("r=code.tab.git",) if not wide else
                                                                   ("r=code.pane.git",)), "wait:2",
      "is:Not a Git repository")
    S("code-git-diff", "populated", *TRIP_GIT, "README.md", "wait:2")
    S("code-git-branches", "populated", *TRIP_GIT, "r=code.git.branchPicker", "wait:1.5",
      "is:museum-day|the branch control opened no branch list")
    S("code-git-branches", "keyboard", *TRIP_GIT, "r=code.git.branchPicker", "wait:1.5", "~New branch", "wait:1",
      "field:0", "wait:1")
    S("code-git-identity", "populated", *TRIP_GIT, "r=code.git.identity.edit", "wait:1.5", "esc")
    S("code-git-identity", "keyboard", *TRIP_GIT, "r=code.git.identity.edit", "wait:1.5", "field:0", "wait:1")
    S("code-git-remote", "populated", *TRIP_GIT, "Push", "wait:2")
    S("code-git-remote", "keyboard", *TRIP_GIT, "Push", "wait:2", "field:0", "wait:1")
    w.note("code-git-tab", "loading", "the fixture repository is local: the Git tab was fully drawn (changes, history, "
           "remotes) in the first frame the walk could take after the tap, so there was no loading frame to keep",
           every_appearance=True)
    # merge-practice is seeded mid-merge with a conflict in plan.md
    S("code-git-conflicts", "populated", *CODE, "merge-practice", "wait:3",
      *(("r=code.tab.git",) if not wide else ("r=code.pane.git",)), "wait:2", "r=code.git.conflicts.open",
      "wait:1.5", "is:r=code.git.conflicts")
    S("code-run-tab", "empty", *TRIP_RUN)
    S("code-run-editor", "populated", *TRIP_RUN, "Add command", "wait:1", "esc")
    S("code-run-editor", "keyboard", *TRIP_RUN, "Add command", "wait:1", "field:0", "wait:1")
    w.try_go(*TRIP_RUN)
    if not w.locate("Serve the site", timeout=2, scroll=False):
        w.try_go("Add command", "wait:1", "field:0", "type:Serve the site", "field:1", "type:python3 -m http.server",
                 "esc", "Save", "wait:1.5")
    S("code-run-tab", "populated", *TRIP_RUN, "is:Serve the site")
    w.note("code-run-tab", "loading", "the fixture's run command (python3 -m http.server) ends at once on the device "
           "with exit code 127 (/bin/sh: python3: not found), so the run shows its finished output, never a running "
           "frame", every_appearance=True)
    S("code-build-machine-editor", "populated", *SETTINGS, "Build machines", "Add build machine", "wait:1", "esc")
    S("code-build-machine-editor", "keyboard", *SETTINGS, "Build machines", "Add build machine", "wait:1",
      "field:0", "wait:1")
    # Ask Senko in the workspace: the fixture model runs one shell command, drawn as a command card
    SENKO = OPEN + (("r=code.tab.senko",) if not wide else ("r=code.pane.senko",)) + ("wait:2", "field:0",
                                                                                         "type:Run the trip check",
                                                                                         "d=Send")
    S("code-chat-cards", "loading", *SENKO, "wait:1", "not:~subscription is required", quick=True)
    S("code-chat-cards", "populated", *SENKO, "wait:6", "?t=Allow", "?t=Allow once", "wait:4",
      "is:r~code.card|the reply drew no code card")
    S("code-transcript", "populated", *SENKO, "wait:6", "?t=Allow", "?t=Allow once", "wait:4",
      "r=code.card.command", "wait:1.5", "is:r=code.transcript")


SECTIONS = {"onboarding": sec_onboarding, "home": sec_home, "history": sec_history, "chat": sec_chat,
            "settings": sec_settings, "files": sec_files, "browser": sec_browser, "voice": sec_voice,
            "production": sec_production, "office": sec_office, "publish": sec_publish,
            "editor-panel": sec_editor_panel, "shell": sec_shell, "billing": sec_billing,
            "automations": sec_automations, "tools": sec_tools, "camera": sec_camera,
            "office-lib": sec_office_lib, "images": sec_images, "docs": sec_docs, "sheets": sec_sheets, "slides": sec_slides, "videos": sec_videos, "code": sec_code}
# editor-panel opens the Untitled image and video the images and videos sections create; office-lib lists the
# documents that docs, sheets and slides leave behind (sec_docs clears the previous walk's at its start)
ORDER = ["onboarding", "home", "history", "chat", "settings", "files", "browser", "voice", "production", "office",
         "publish", "shell", "billing", "automations", "tools", "camera", "images", "videos", "code", "editor-panel",
         "docs", "sheets", "slides", "office-lib"]


PRIVACY_DEVICE_KEY = ("not captured for privacy: Settings › Build machines (also opened from Code › Run › target) "
                      "shows this device's SSH public key and its fingerprint, which must not appear in a capture")
NEEDS_LANGUAGE_SERVER = ("needs a running language server (CodeWorkspaceModel.requireServer); Code starts language "
                         "servers only on an SSH build machine (CodeServerSheet: 'Add a build machine in Settings › "
                         "Build machines to use …'), and the style emulators have none")
NO_BIOMETRICS = ("App lock is offered only when the device has a screen lock and enrolled biometrics; the style "
                 "emulators have neither")
NOT_EMPTY_BUILTIN = "the list always holds built-in entries, so it has no empty state on a fresh install"
REASONS = {
    ("settings-skills", "empty"): "skill-creator is a built-in skill, so the Skills list is never empty",
    ("settings-shared-folders", "empty"): "Shared, Skills and Memory are built-in shared folders; the list is never empty",
    ("settings-app-lock", "*"): NO_BIOMETRICS,
    ("shell-app-lock", "*"): NO_BIOMETRICS,
    ("settings-integrations", "populated"): "needs a connected third-party account (GitHub, Notion...); no account "
                                            "is signed in on the style emulators",
    # app shell
    ("shell-web-app-cover", "*"): "needs a saved web app; saving one starts from a Senko-built HTML artifact, which "
                                  "the fixture model does not produce",
    ("shell-config-confirm", "*"): "needs a senko:// config link or an agent config change; DeepLinkHandler on this "
                                   "build has no config route and the fixture model does not change config",
    ("shell-pending-artifact", "*"): "needs a saved artifact to open by link; the fixture chats create none",
    ("shell-newer-database", "*"): "needs chat data written by a newer app version than the installed debug build",
    ("shell-split-layout", "empty"): "the split layout always shows Home in the detail pane; with no chats the "
                                     "capture equals home-root empty on the tablet",
    ("docs-ribbon-overflow", "*"): "the ribbon is drawn only in the page view, which needs a wide window "
                                   "(OfficeLayout.chrome: wideClass); the phone uses the format sheet instead",
    ("onboarding-model-selection", "*"): "Routes.ONBOARDING_MODELS is reached only through SenkoHomeScreen's "
                                         "onSelectModelsClick, which the screen accepts but never calls; no button "
                                         "on this build opens it",
    # home
    ("home-root", "error"): "Home draws its Couldn't connect line only while it also has no usable model "
                            "(SenkoHomeScreen: setupError != null && !canStart); the walk's fixture provider gives it one "
                            "on every launch, so turning the network off alone leaves the line hidden, and removing the "
                            "provider and guest session would undo the set-up every later section depends on",
    ("home-root", "loading"): "Getting ready is shown only while the runtime prepares on the first launch after "
                              "install; later launches open ready",
    ("home-root", "keyboard"): "tapping Ask Senko on Home opens a new chat; that keyboard is chat-empty keyboard",
    ("home-artifacts-all", "*"): "needs pinned artifacts; pinning starts from a Senko-built HTML artifact, which "
                                 "the fixture model does not produce",
    ("home-artifact-menu", "*"): "needs a pinned artifact; pinning starts from a Senko-built HTML artifact, which "
                                 "the fixture model does not produce",
    ("home-custom-task-editor", "*"): "Android's Explore tasks offers built-in tasks only; SenkoTaskShortcuts.kt has "
                                      "no New task entry or custom task editor",
    ("settings-system-permissions", "*"): "CorrectionPrivacyPage (System Permissions) is not referenced from any "
                                          "Android navigation; Permissions › Open device permissions opens Android's "
                                          "own App info screen instead",
    ("files-browser", "loading"): "the Senko folder listing is read from local storage and is complete on the first "
                                  "frame; no loading state is drawn on the emulator",
    # chat
    ("chat-subscription-limit", "*"): "needs a signed-in Senko account that reached its allowance; no account is "
                                      "signed in",
    # publish / billing
    ("billing-connect-openai", "*"): "needs a signed-in Senko account with a low allowance (the banner links "
                                     "there); no account is signed in",
    ("billing-plan-card", "loading"): "the plan card loads from Google Play at once on the emulator; there is no "
                                      "loading frame to capture",
    ("billing-ai-connection", "loading"): "AI connection reads local provider settings and opens at once",
    ("scheduled-task-runs", "*"): "needs a scheduled task that has already run; runs happen at their scheduled "
                                  "time with a working model",
    # settings
    ("settings-shadow-voice", "*"): "needs a voice provider account (shadow voice); the only voice service is "
                                    "Senko's, which has no detail page without an account",
    ("settings-kimi-login", "*"): "needs Kimi's device-login server to issue a code for a real account",
    ("settings-provider-token", "*"): "needs an OAuth provider instance; adding one signs in to a real account",
    ("settings-backup-detail", "*"): "needs a backup record; creating a backup goes through the system file "
                                     "picker to a real destination",
    ("settings-mcp-review", "*"): "shown only after restoring a backup that holds connected services",
    ("settings-language", "selected"): "choosing a language applies it at once and closes the list "
                                        "(AppearanceSettingsModel.selectLanguage), so no selected-but-unapplied frame "
                                        "exists",
    ("content-report", "loading"): "Send report posts to the production /v1/reports endpoint; the walk does not file "
                                   "real reports",
    ("record-link-browser", "*"): "record link chips appear only when a shell tool runs senko-open with a URL while a "
                                  "page preview is open; the fixture model's tools cannot open a preview",
    ("chat-session-skills", "empty"): "skill-creator is built in and always listed, so Skills in this chat is never "
                                      "empty",
    ("settings-model-groups", "empty"): "the managed Senko model groups are built in, so Model groups is never empty",
    ("settings-local-models", "empty"): "the on-device model catalog is built into the app; the list always shows "
                                        "its models with Download buttons",
    ("settings-local-models", "loading"): "the loading state is a model download from Hugging Face (gigabytes); the "
                                          "style emulators do not download models",
    ("settings-storage", "loading"): "Storage sizes come from local files and appear on the first frame on the "
                                     "emulator",
    ("settings-device-environment", "loading"): "the rootfs is already installed, so Rootfs Management opens with "
                                                "its status and no install progress",
    ("settings-backup", "loading"): "creating a backup writes through the system file picker to a real destination, "
                                    "which the walk does not drive",
    ("office-text-import", "*"): "Import… opens the system document picker (another app); the import sheet follows "
                                 "a file picked there",
    ("terminal-list", "empty"): "Android has one terminal: the Terminal segment always draws the same single "
                                "Open Terminal panel (ProductionScreen.TerminalList), so it has no separate empty "
                                "state; that panel is terminal-list populated",
    ("browser-tabs", "empty"): "the browser always keeps one tab open, so the tab list is never empty",
    ("history-delete-confirm", "loading"): "deleting local chats finishes at once; no progress frame is drawn",
    ("files-preview", "loading"): "fixture files are small local files that render on the first frame",
    ("settings-external-folder-detail", "*"): "needs a folder granted through the system folder picker",
    ("settings-external-folder-add", "*"): "the add sheet follows the system folder picker, which grants a real "
                                           "folder",
    # Code: privacy, and features that need an SSH build machine or GitHub
    ("code-build-machines", "*"): PRIVACY_DEVICE_KEY,
    ("code-run-machines", "*"): PRIVACY_DEVICE_KEY,
    ("code-locations", "*"): NEEDS_LANGUAGE_SERVER,
    ("code-rename-symbol", "*"): NEEDS_LANGUAGE_SERVER,
    ("code-actions", "*"): NEEDS_LANGUAGE_SERVER,
    ("code-language-server", "loading"): NEEDS_LANGUAGE_SERVER,
    ("code-language-server", "error"): NEEDS_LANGUAGE_SERVER,
    ("code-host-key", "*"): "the host key sheet appears when Code first connects to an SSH server (a build machine or "
                            "an ssh:// Git remote); no SSH server answers on the style emulators' network, and adding "
                            "a build machine shows this device's SSH key (see code-build-machines)",
    ("code-pull-request", "*"): "Open pull request is shown only when the branch's upstream is a github.com remote "
                                "that Code has checked and stored (CodeGitModel.pullRequestTarget); the fixture "
                                "repository's remote is example.com, and the walk does not point a fixture at a real "
                                "GitHub repository",
}

# causes that hold on one device only: a control or sheet the other layout draws differently
REASONS_BY_DEVICE = {
    "tablet": {
        ("slides-format-sheet", "*"): "the Aa button and its format sheet are drawn only below the wide breakpoint "
                                      "(SlidesTopBar: + and Aa when !chrome.wide); the tablet's inner display shows "
                                      "the ribbon instead (slides-controls)",
        ("sheets-format-sheet", "*"): "Format… is a cell-menu item on phones only (SheetMenu.items: format = "
                                      "formatInMenu, 'wide windows have the ribbon'); the tablet formats from the "
                                      "ribbon",
        ("videos-panel-sheet", "*"): "the wide editor shows Media and Clip as inspector tabs beside the timeline "
                                     "(videos.inspector.tab.*), so no panel sheet opens on the tablet",
    },
    "phone": {
        ("images-color-picker", "*"): "the colour wells and their picker sheet are drawn only in the wide editor's "
                                      "tool column (ImagesScreen: if (wide) … ImagesColorPair); the phone's tools pick "
                                      "colours from their own options rows",
        ("slides-play-menu", "*"): "below 480 dp wide Play is an item of ⋯ rather than a bar button (SlidesTopBar), "
                                   "so there is no Play button to long-press; ⋯ lists Play from Current Slide and Play "
                                   "from Start (slides-more-menu)",
    },
}


def plain_step(text):
    """A logged Skip message in plain words: selector prefixes (d=, t=, r=, ~...) become what the person sees."""
    text = re.sub(r"'(?:\?)?(?:noscroll:|lp:|bottom:)?(?:d=|t=|r=|r~|r\*|~)?([^']*)'", lambda m: f"'{m.group(1)}'",
                  text)
    return text.replace("'#", "'").strip()


def finalize(w):
    """Write this device's walk notes: every wanted screen/state/appearance without a capture gets its reason from
    REASONS_BY_DEVICE, REASONS ((screen, state) or (screen, '*')), the reviewed walk observations, or the last
    failed attempt in the log. A state with none of these is listed as a gap and gets no note: it still needs a
    recipe or a specific cause. Both appearances missing collapse to appearance null."""
    notes, gaps = [], []
    failures = {}
    # per-device observations written during review (git-ignored): {"screen/state" | "screen/*" | "prefix-*": reason}
    obs_file = REPO / f"build/style/fixtures/walk-observations-{w.d.device}.json"
    observed = json.loads(obs_file.read_text()) if obs_file.exists() else {}
    log = LOGS / f"android-{w.d.device}.log"
    if log.exists():
        import re
        for line in log.read_text(errors="ignore").splitlines():
            m = re.search(r"FAILED (\S+) (\S+)(?: (?:light|dark))?: (?:Skip: )?(.*)", line)
            # adb timeouts, a failing view dump or an emulator restart say nothing about the state: the last failure
            # that came from the recipe itself is kept (none = a gap that needs a real cause)
            if m and not m.group(1).startswith("(") and not re.match(
                    r"(TimeoutExpired|CalledProcessError|RuntimeError: (uiautomator dump|the emulator did not|an ANR))",
                    m.group(3)):
                failures[(m.group(1), m.group(2))] = m.group(3)[:160]
    for sid, sc in w.screens.items():
        if not w.wanted(sid):
            continue
        for st in sc["states"]:
            missing = [a for a in sc["appearances"] if not w.path(sid, st, a).exists()]
            if not missing:
                continue
            dev_reasons = REASONS_BY_DEVICE.get(w.d.device, {})
            reason = (dev_reasons.get((sid, st)) or dev_reasons.get((sid, "*")) or REASONS.get((sid, st)) or
                      REASONS.get((sid, "*")))
            if reason is None:  # what the walk showed for this state (reviewed captures, stopped sections)
                reason = next((why for key, why in observed.items()
                               if key in (f"{sid}/{st}", f"{sid}/*") or (key.endswith("-*") and sid.startswith(key[:-1]))),
                              None)
            if reason is None and (sid, st) in failures:
                reason = (f"the walk's last attempt did not reach this state: {plain_step(failures[(sid, st)])} "
                          f"(build/style/logs/android-{w.d.device}.log)")
            if reason is None:
                gaps.append(f"{sid}/{st}/{','.join(missing)}")
                continue
            apps = [None] if len(missing) == len(sc["appearances"]) else missing
            for a in apps:
                notes.append({"screen": sid, "state": st, "appearance": a, "device": w.d.device, "reason": reason})
    # samples (largest-text, rtl) live on the phone, or on the tablet for tablet-only screens
    for sid, sc in w.screens.items():
        if not w.wanted(sid) or (w.d.device == "tablet" and "phone" in sc["devices"]["android"]):
            continue
        for sample in sc.get("samples", []):
            if w.path(sid, sc["states"][0], None, sample).exists():
                continue
            reason = observed.get(f"{sid}/sample:{sample}") or observed.get(f"{sid}/sample:*")
            if reason is None:
                gaps.append(f"{sid}/sample:{sample}")
                continue
            notes.append({"screen": sid, "state": None, "appearance": None, "device": w.d.device,
                          "sample": sample, "reason": reason})
    save_notes(w.d.device, notes)
    print(f"{w.d.device}: {len(notes)} notes; {len(gaps)} states neither captured nor explained")
    for g in gaps:
        print("  gap", g)


SAMPLE_RECIPES = {
    "home-root": ("home",),
    "history-drawer": HIST,
    "chat-empty": HIST + ("d=New chat",),
    "tool-activity-capsule": TOOLS,
    "files-browser": FILES,
    "browser-main": BROWSER + ("Search or enter address", f"type:{PAGE}", "enter", "wait:3"),
    "voice-root": VOICE + ("bottom:Notes", "wait:1"),
    "production-root": PROD,
    "office-documents": OFFICE,
    "settings-root": SETTINGS,
    "scheduled-tasks": SETTINGS + ("Scheduled Tasks",),
    "billing-plans": SETTINGS + ("Find your plan", "wait:3"),
    "content-report": CHAT + MORE + ("Advanced", "wait:1", "Report reply"),
    "camera-main": CAMERA + ("wait:2",),
    "web-preview-sheet": HIST + ("Trip guide links", "left:Sample trip guide", "wait:3"),
    "terminal-main": PROD + ("t=Terminal", "Open Terminal", "wait:3", "esc"),
    # a new document from the Report template (the docs section clears these at its next start)
    "docs-editor": NEW + ("New Document", "Report", "wait:3"),
    "sheets-editor": BUDGET,
    "slides-editor": NEW + ("New Presentation", "wait:3"),
    "images-editor": IMAGES + ("t=Untitled", "wait:3"),
    "videos-editor": VIDEOS + ("t=Untitled Video", "wait:3"),
    "code-library": CODE + ("wait:2",),
    "editor-ask-panel": ("act:.ui.editor.panel.EditorChatPlaygroundActivity|scripted=true|detent=half|demo=true",
                         "wait:2"),
    "publish-consent": ("act:.publish.PublishPlaygroundActivity|show=sheet-publish", "wait:2"),
    "shell-split-layout": CHAT,
}
# file and chat names the walk created: the same in every language
SAMPLE_LITERALS = {"Untitled", "Untitled Video", "Trip budget"}


def run_samples(w):
    """Phone samples: change the font scale (2.0) or the app language (Arabic, right-to-left) first, then navigate
    and capture. A change made in place recreates the activity, which closes sheets and returns some screens to
    Home, and the app resets its locale to its own Language setting on every start, so Arabic is set there.
    In Arabic the recipe's labels are looked up in the app's own string resources. Restores both afterwards."""
    d = w.d
    fx(w).seed()
    d.set_appearance("light")
    todo = [sid for sid, sc in w.screens.items() if sc.get("samples") and w.wanted(sid)]
    try:
        for sample in ("largest-text", "rtl"):
            for sid in todo:
                if sample not in w.screens[sid]["samples"]:
                    continue
                steps = SAMPLE_RECIPES.get(sid)
                if steps is None and sid != "onboarding-intro":
                    continue
                if d.device == "tablet" and "phone" in w.screens[sid]["devices"]["android"]:
                    continue  # samples are taken on the phone; the tablet only for tablet-only screens
                if not w.redo and w.path(sid, w.screens[sid]["states"][0], None, sample).exists():
                    continue
                try:
                    apply_sample(d, sample)
                    if sid == "onboarding-intro":
                        onboarding_reset(w)
                        steps = ("home", "wait:2")
                    if sample == "rtl":
                        steps = tuple(arabic_step(s) for s in steps)
                    w.go(*steps)
                    time.sleep(2)
                    d.hide_keyboard()
                    w.shot(sid, w.screens[sid]["states"][0], sample=sample)
                except (Skip, RuntimeError) as e:
                    d.say(f"FAILED sample {sid} {sample}: {e}")
                finally:
                    restore_samples(d)
                if sid == "onboarding-intro":
                    w.go("home", "?Skip")
    finally:
        restore_samples(d)


APPEARANCE_PREFS = "shared_prefs/appearance_prefs.xml"


def _write_language(d, tag):
    """Set the app's own Language setting (appearance_prefs app_language) with the app stopped."""
    d.sh(f"am force-stop {PKG}")
    xml = subprocess.run(["adb", "-s", d.serial, "shell", "run-as", PKG, "cat", APPEARANCE_PREFS],
                         capture_output=True, text=True, timeout=30).stdout
    if "<map" not in xml:
        xml = "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n</map>\n"
    xml = re.sub(r'\s*<string name="app_language">[^<]*</string>', "", xml)
    if tag:
        xml = xml.replace("</map>", f'    <string name="app_language">{tag}</string>\n</map>')
    subprocess.run(["adb", "-s", d.serial, "exec-in", "run-as", PKG, "sh", "-c", f"cat > {APPEARANCE_PREFS}"],
                   input=xml.encode(), timeout=30)


def apply_sample(d, sample):
    if sample == "largest-text":
        d.sh("settings put system font_scale 2.0")
    else:
        _write_language(d, "ar")
        d.sh(f"cmd locale set-app-locales {PKG} --user 0 --locales ar")


def restore_samples(d):
    d.sh("settings put system font_scale 1.0")
    _write_language(d, "")
    d.sh(f"cmd locale set-app-locales {PKG} --user 0 --locales ''")


_AR = None
# labels whose Arabic text the app takes from outside res/values-ar (read from the running app)
ARABIC_LABELS = {"Report reply": "الإبلاغ عن الرد", "Code": "Code"}


def arabic_step(step):
    """The same step with its label in Arabic (from res/values-ar), when the app has a translation for it."""
    global _AR
    if _AR is None:
        import xml.etree.ElementTree as ET
        res = REPO / "src/android/app/src/main/res"
        def load(folder):
            out = {}
            for f in (res / folder).glob("*.xml"):
                for e in ET.parse(f).getroot().iter("string"):
                    out[e.get("name")] = "".join(e.itertext()).replace("\\'", "'").replace('\\"', '"')
            return out
        en, ar = load("values"), load("values-ar")
        _AR = dict(ARABIC_LABELS)
        for name, text in en.items():
            if name in ar and text not in _AR:
                _AR[text] = ar[name]
    m = re.match(r"^(\??(?:noscroll:|lp:|bottom:|is:|not:|see:)?(?:d=|t=|~)?)(.*)$", step)
    prefix, label = m.group(1), m.group(2)
    if label in SAMPLE_LITERALS:
        return step
    return prefix + _AR[label] if label in _AR else step


# ---- probe --------------------------------------------------------------------------------------------------
def probe(dev):
    nodes = dev.dump()
    for n in nodes:
        t, c, r = n.get("text"), n.get("content-desc"), n.get("resource-id")
        if t or c or n.get("clickable") == "true":
            print(f"{n.get('bounds'):28} {n.get('class','').split('.')[-1]:14} "
                  f"{'C' if n.get('clickable')=='true' else ' '}{'S' if n.get('scrollable')=='true' else ' '} "
                  f"t={t!r} d={c!r} r={r!r}"[:220])


def main():
    import faulthandler
    import signal
    faulthandler.register(signal.SIGUSR1)
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True)
    ap.add_argument("--device", required=True, choices=["phone", "tablet"])
    ap.add_argument("--sections", default="")
    ap.add_argument("--appearances", default="light,dark")
    ap.add_argument("--samples", action="store_true")
    ap.add_argument("--redo", action="store_true", help="capture again even when the PNG exists")
    ap.add_argument("--probe", action="store_true")
    ap.add_argument("--finalize", action="store_true", help="write walk notes for states without captures")
    ap.add_argument("--shot", help="write a stable screenshot to this path")
    ap.add_argument("--fixture-server", action="store_true", help="only run the fixture model server")
    args = ap.parse_args()
    if args.fixture_server:
        serve_fixtures()
        return
    if args.serial not in ("emulator-5602", "emulator-5604"):
        sys.exit("only emulator-5602 and emulator-5604 may be driven")
    dev = Dev(args.serial, args.device)
    if args.probe:
        probe(dev)
        return
    if args.shot:
        Path(args.shot).write_bytes(dev.stable_png()[0])
        return
    manifest = json.loads(MANIFEST.read_text())
    walk = Walk(dev, manifest)
    LOGS.mkdir(parents=True, exist_ok=True)
    dev.log = open(LOGS / f"android-{args.device}.log", "a")
    if args.finalize:
        finalize(walk)
        return
    if args.samples:
        run_samples(walk)
        return
    sections = [s for s in args.sections.split(",") if s] or ORDER
    walk.appearances = args.appearances.split(",")
    walk.redo = args.redo
    dev.set_appearance(walk.appearances[0])
    dev.gboard_clipboard_off()  # before any keyboard state (clipboard_guard refuses them until this succeeded)
    try:
        for sec in sections:
            for attempt in (1, 2):
                dev.say(f"== section {sec}")
                try:
                    SECTIONS[sec](walk)
                    break
                except Exception as e:  # a fixture/RPC step outside a screen failed: log it, the next section goes on
                    dev.say(f"FAILED section {sec}: {type(e).__name__}: {str(e)[:200]}")
                    dev.wait_healthy()
                    # a stalled emulator (adb timeouts) is the host's load, not the recipe: go through the section
                    # once more; states captured on the first pass are skipped
                    if not isinstance(e, subprocess.TimeoutExpired):
                        break
    finally:
        walk.undo_forced()
        dev.sh("cmd uimode night no")
        for f in Walk.failed:
            dev.say(f"FAILED {f}")


if __name__ == "__main__":
    main()
