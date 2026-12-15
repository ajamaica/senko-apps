"""Sidecar clean-up for the iOS Style 1.0 walk (used by ios_tour.sh's host after every shot, and on its own to repair).

usage: python3 scripts/style/tour/ios_sidecars.py <captures-dir> [...]   rewrites every *.json sidecar below the dirs

clean(data):
  - element frames are clipped to the window (`size`); elements wholly off screen are dropped
  - text that carries an absolute home path (simulator container paths print the Mac account's home folder) has
    the account name replaced: /Users/<name>/... becomes /Users/user/...
"""
import json
import os
import re
import sys

HOME_PATH = re.compile(r"/Users/(?!user/|Shared/)[^/\s\"']+/")


def scrub(text):
    return HOME_PATH.sub("/Users/user/", text) if isinstance(text, str) else text


def clip(frame, w, h):
    x, y, fw, fh = frame
    x0, y0, x1, y1 = max(x, 0), max(y, 0), min(x + fw, w), min(y + fh, h)
    if x1 <= x0 or y1 <= y0:
        return None
    return [x0, y0, x1 - x0, y1 - y0]


def clean(data):
    w, h = (data.get("size") or [0, 0])[:2]
    kept = []
    for e in data.get("elements") or []:
        if w and h and isinstance(e.get("frame"), list) and len(e["frame"]) == 4:
            f = clip(e["frame"], w, h)
            if f is None:
                continue
            e["frame"] = f
        for k in ("label", "id", "value"):
            if k in e:
                e[k] = scrub(e[k])
        kept.append(e)
    if "elements" in data:
        data["elements"] = kept
    return data


def fix_file(path):
    with open(path) as f:
        raw = f.read()
    data = json.loads(raw)
    out = json.dumps(clean(data), indent=1, sort_keys=True)
    if out != raw:
        with open(path, "w") as f:
            f.write(out)
        return True
    return False


if __name__ == "__main__":
    changed = total = 0
    for root in sys.argv[1:]:
        for d, _, files in os.walk(root):
            for name in files:
                if name.endswith(".json"):
                    total += 1
                    changed += fix_file(os.path.join(d, name))
    print(f"sidecars: {total}, rewritten: {changed}")
