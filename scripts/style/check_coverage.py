#!/usr/bin/env python3
"""Checks the Style 1.0 surface manifest (scripts/style/surfaces.json) against the code sweep.

    check_coverage.py --mode manifest [--root DIR] [--manifest FILE] [--sweep FILE]
    check_coverage.py --mode captures [--root DIR] [--manifest FILE] [--sweep FILE] [--captures DIR]
                      [--notes FILE]... [--out FILE]

manifest mode fails (exit 1) and prints one line per problem when:
  - an in-scope UI source file (any path in sweep.json `uses` not tagged "not-in-1.0") is not covered by the
    `paths` of an in-scope surface (an entry ending in "/" is a folder prefix, any other entry is one exact file);
  - a file with a presentation site (a sheets-dialogs or menus `uses` hit: sheet, alert, dialog, menu) is not
    named in some screen's `sources`, so the sheet, menu or dialog it presents has no screen entry;
  - a `paths` or `sources` entry does not exist under --root;
  - surface or screen ids repeat; an `in_scope: false` surface has no `reason`; an in-scope surface has no
    screens without `shared: true`;
  - a screen lacks entry/states/appearances/devices, uses a value outside the vocabularies below, or has an
    `unreachable` that is neither null nor a non-empty reason;
  - a top-level `device_notes` key is not "<platform>.<device>" from the vocabulary, or its value is neither null
    nor a non-empty note (why a device cannot be captured, for example).

captures mode compares the manifest with build/style/captures/<platform>/<device>/<surface>/<screen>__<state>__
<appearance>.png (each needs a same-named .json sidecar) plus, for screens with `samples`, <platform>/<device>/
samples/<screen>__<sample>.png on the first phone-class device (ios duo-outer, android phone). A missing capture
is excused only by a real reason: the screen's `unreachable` (nothing expected), a non-null `device_notes` entry,
or a walk-notes file entry ({"screen","state","appearance"|null,"device","reason"[,"sample"]}). Placeholder
reasons ("not walked", "paused", ...) do not count. It writes coverage.json and exits 1 on an unexcused gap or a
stale note; captures the manifest does not expect are listed under "unexpected" without failing.

Screen fields beyond the brief's schema, all read by later walk tasks: `kind` (screen, sheet, cover, menu, dialog,
popover), `ids` ({"ios": [accessibility identifiers], "android": [testTags or content descriptions]}), `sources` (the
files that draw or present it), `count` (how many near-identical alerts or menus one entry groups) and `note`.
"""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from families import NOT_IN_1_0  # noqa: E402  (the out-of-scope prefixes; sweep.json already tags them)

REPO = Path(__file__).resolve().parents[2]
# duo-outer is the phone-sized iOS capture; there is no separate iphone key.
# watch is the Watch app, which is always dark and has no samples.
DEVICES = {"ios": ("ipad", "duo-outer", "duo-inner", "watch"), "android": ("phone", "tablet")}
STATES = ("populated", "empty", "loading", "error", "selected", "keyboard")
APPEARANCES = ("light", "dark")
SAMPLES = ("largest-text", "rtl")
SITE_FAMILIES = ("sheets-dialogs", "menus")


def in_scope(hit: dict) -> bool:
    return hit.get("scope") != "not-in-1.0" and not hit["path"].startswith(NOT_IN_1_0)


def covers(entry: str, path: str) -> bool:
    return path.startswith(entry) if entry.endswith("/") else path == entry


def reason_ok(value) -> bool:
    return isinstance(value, str) and value.strip() != ""


def check_screen(screen: dict, where: str) -> list:
    problems = []
    sid = screen.get("id")
    label = f"{where} screen {sid}"
    if not reason_ok(sid):
        problems.append(f"{where}: a screen has no id")
    if not reason_ok(screen.get("entry")):
        problems.append(f"{label}: no entry (the tap path from Home)")
    states = screen.get("states")
    if not states or not isinstance(states, list):
        problems.append(f"{label}: no states")
    else:
        problems += [f"{label}: unknown state {s!r}" for s in states if s not in STATES]
    appearances = screen.get("appearances")
    if not appearances or not isinstance(appearances, list):
        problems.append(f"{label}: no appearances")
    else:
        problems += [f"{label}: unknown appearance {a!r}" for a in appearances if a not in APPEARANCES]
    devices = screen.get("devices")
    if not devices or not isinstance(devices, dict):
        problems.append(f"{label}: no devices")
    else:
        for platform, names in devices.items():
            if platform not in DEVICES:
                problems.append(f"{label}: unknown platform {platform!r} in devices")
                continue
            if not names:
                problems.append(f"{label}: empty device list for {platform}")
            problems += [f"{label}: unknown {platform} device {d!r}" for d in names if d not in DEVICES[platform]]
    problems += [f"{label}: unknown sample {s!r}" for s in screen.get("samples", []) if s not in SAMPLES]
    unreachable = screen.get("unreachable")
    if unreachable is not None and not reason_ok(unreachable):
        problems.append(f"{label}: unreachable must be null or a reason, got {unreachable!r}")
    count = screen.get("count")
    if count is not None and (not isinstance(count, int) or count < 1):
        problems.append(f"{label}: count must be a positive integer")
    return problems


def check_manifest(root: Path, manifest: dict, sweep: dict) -> list:
    problems = []
    notes = manifest.get("device_notes", {})
    if not isinstance(notes, dict):
        problems.append("device_notes must be an object")
        notes = {}
    for key, value in notes.items():
        platform, _, device = key.partition(".")
        if device not in DEVICES.get(platform, ()):
            problems.append(f"device_notes: unknown device key {key!r} (want <platform>.<device>)")
        if value is not None and not reason_ok(value):
            problems.append(f"device_notes {key}: must be null or a note, got {value!r}")
    surfaces = manifest.get("surfaces", [])
    surface_ids, screen_ids = set(), set()
    covered_paths, sources = [], set()
    for surface in surfaces:
        sid = surface.get("id")
        where = f"surface {sid}"
        if not reason_ok(sid):
            problems.append("a surface has no id")
        elif sid in surface_ids:
            problems.append(f"{where}: duplicate surface id")
        surface_ids.add(sid)
        if not reason_ok(surface.get("name")):
            problems.append(f"{where}: no name")
        scoped = surface.get("in_scope")
        if not isinstance(scoped, bool):
            problems.append(f"{where}: in_scope must be true or false")
        if scoped is False and not reason_ok(surface.get("reason")):
            problems.append(f"{where}: in_scope false needs a reason")
        screens = surface.get("screens", [])
        if scoped and not screens and surface.get("shared") is not True:
            problems.append(f"{where}: in-scope surface has no screens (only shared: true surfaces may)")
        for platform, entries in surface.get("paths", {}).items():
            if platform not in DEVICES:
                problems.append(f"{where}: unknown platform {platform!r} in paths")
            for entry in entries:
                if not (root / entry).exists():
                    problems.append(f"{where}: path does not exist: {entry}")
                if scoped:
                    covered_paths.append(entry)
        for screen in screens:
            problems += check_screen(screen, where)
            scr = screen.get("id")
            if scr in screen_ids:
                problems.append(f"{where} screen {scr}: duplicate screen id")
            screen_ids.add(scr)
            for source in screen.get("sources", []):
                if not (root / source).is_file():
                    problems.append(f"{where} screen {scr}: source does not exist: {source}")
                sources.add(source)

    hits = [h for h in sweep.get("uses", []) if in_scope(h)]
    for path in sorted({h["path"] for h in hits}):
        if not any(covers(entry, path) for entry in covered_paths):
            problems.append(f"unmapped: {path}")
    site_files = sorted({h["path"] for h in hits if h["family"] in SITE_FAMILIES and h["kind"] == "uses"})
    for path in site_files:
        if path not in sources:
            sites = sum(1 for h in hits if h["path"] == path and h["family"] in SITE_FAMILIES and h["kind"] == "uses")
            problems.append(f"no screen lists this presentation-site file in sources ({sites} sites): {path}")
    return problems


def summary(manifest: dict, sweep: dict) -> str:
    surfaces = manifest.get("surfaces", [])
    screens = [s for surface in surfaces for s in surface.get("screens", [])]
    per = {p: sum(1 for s in screens if p in s.get("devices", {})) for p in DEVICES}
    sites = [h for h in sweep.get("uses", []) if in_scope(h) and h["family"] in SITE_FAMILIES and h["kind"] == "uses"]
    return (f"{len(surfaces)} surfaces ({sum(1 for s in surfaces if s.get('in_scope'))} in scope), "
            f"{len(screens)} screens (ios {per['ios']}, android {per['android']}), "
            f"{len(sites)} presentation sites in {len({h['path'] for h in sites})} files")


PLACEHOLDER_REASONS = ("not walked", "paused", "no recipe", "could not find", "todo", "unknown")
PHONE_DEVICE = {"ios": "duo-outer", "android": "phone"}


def valid_reason(value) -> bool:
    return reason_ok(value) and not value.strip().lower().startswith(PLACEHOLDER_REASONS)


def note_platform(device: str):
    return next((p for p, names in DEVICES.items() if device in names), None)


def sample_device(platform: str, names: list, device_notes: dict):
    """Where a screen's samples are expected: the phone-class device if listed, else the first listed device
    without a device note, else the first listed device (its device note then excuses the samples)."""
    if PHONE_DEVICE[platform] in names:
        return PHONE_DEVICE[platform]
    return next((d for d in names if not device_notes.get(f"{platform}.{d}")), names[0] if names else None)


def load_notes(paths: list, required: bool) -> tuple:
    """Returns (notes, problems). A default path may be absent; an explicit one may not."""
    notes, problems = [], []
    for path in paths:
        if not path.is_file():
            if required:
                problems.append(f"notes file {path}: not found")
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            problems.append(f"notes file {path}: cannot read ({error})")
            continue
        if not isinstance(data, list):
            problems.append(f"notes file {path}: expected a list of notes")
            continue
        for index, note in enumerate(data):
            if isinstance(note, dict):
                notes.append(note)
            else:
                problems.append(f"notes file {path}: note {index} is not an object")
    return notes, problems


def check_captures(manifest: dict, captures: Path, notes: list, sweep: dict) -> dict:
    device_notes = manifest.get("device_notes", {})
    screens = {}  # screen id -> (surface, screen) for in-scope surfaces
    for surface in manifest.get("surfaces", []):
        if surface.get("in_scope"):
            for screen in surface.get("screens", []):
                screens[screen["id"]] = (surface["id"], screen)

    stale, note_index = [], {}
    for note in notes:
        screen_id, device = note.get("screen"), note.get("device")
        if isinstance(note.get("reason"), str):
            note = {**note, "reason": note["reason"].strip()}
        platform = note_platform(device)
        state, appearance, sample = note.get("state"), note.get("appearance"), note.get("sample")
        entry = screens.get(screen_id)
        label = f"stale note: screen {screen_id!r} state {state!r} appearance {appearance!r} device {device!r}"
        if sample:
            label += f" sample {sample!r}"
        if (entry is None or platform is None or device not in entry[1]["devices"].get(platform, ())
                or (appearance is not None and appearance not in entry[1]["appearances"])
                or (sample is None and state not in entry[1]["states"])
                or (sample is not None and (sample not in entry[1].get("samples", [])
                                            or device != sample_device(platform, entry[1]["devices"][platform],
                                                                       device_notes)))):
            stale.append(label)
            continue
        for a in ([appearance] if appearance else [None]):
            note_index[(screen_id, platform, device, None if sample else state, a, sample)] = note.get("reason")

    expected = []  # (platform, device, surface, screen id, state, appearance, sample, relative path)
    for screen_id, (surface_id, screen) in screens.items():
        if screen.get("unreachable") is not None:
            continue
        for platform, names in screen["devices"].items():
            for device in names:
                for state in screen["states"]:
                    for appearance in screen["appearances"]:
                        rel = f"{platform}/{device}/{surface_id}/{screen_id}__{state}__{appearance}.png"
                        expected.append((platform, device, surface_id, screen_id, state, appearance, None, rel))
                if device == sample_device(platform, names, device_notes):
                    for sample in screen.get("samples", []):
                        rel = f"{platform}/{device}/samples/{screen_id}__{sample}.png"
                        expected.append((platform, device, surface_id, screen_id, None, None, sample, rel))

    totals = {"expected": 0, "captured": 0}
    sample_totals = {"expected": 0, "captured": 0}
    per_surface, missing, expected_paths = {}, [], set()
    for platform, device, surface_id, screen_id, state, appearance, sample, rel in expected:
        expected_paths.add(rel)
        bucket = sample_totals if sample else totals
        bucket["expected"] += 1
        counts = per_surface.setdefault(surface_id, {p: {"expected": 0, "captured": 0} for p in DEVICES})[platform]
        counts = {"expected": 0, "captured": 0} if sample else counts  # samples are counted apart
        counts["expected"] += 1
        png = captures / rel
        sidecar_ok = png.with_suffix(".json").is_file()
        empty = png.is_file() and png.stat().st_size == 0
        if png.is_file() and not empty and (sidecar_ok or sample):
            bucket["captured"] += 1
            counts["captured"] += 1
            continue
        item = {"platform": platform, "device": device, "surface": surface_id, "screen": screen_id,
                "state": state, "appearance": appearance}
        if sample:
            item["sample"] = sample
        if png.is_file():
            reason = "empty file" if empty else "no sidecar"
            item["reason"] = reason
            item["excused"] = False
        else:
            reason = (device_notes.get(f"{platform}.{device}")
                      or note_index.get((screen_id, platform, device, state, appearance, sample))
                      or note_index.get((screen_id, platform, device, state, None, sample)))
            reason = reason.strip() if isinstance(reason, str) else reason
            item["excused"] = valid_reason(reason)
            item["reason"] = reason if item["excused"] else None
            if reason and not item["excused"]:
                item["rejected_reason"] = reason
        missing.append(item)

    unexpected = []
    if captures.is_dir():
        unexpected = sorted(str(p.relative_to(captures)) for p in captures.rglob("*.png")
                            if str(p.relative_to(captures)) not in expected_paths)
    sweep_paths = {h["path"] for h in sweep.get("uses", []) if in_scope(h)}
    zero = sorted(sid for sid, per in per_surface.items()
                  if sum(c["captured"] for c in per.values()) == 0
                  and any(covers(e, p) for sf in manifest["surfaces"] if sf["id"] == sid
                          for es in sf.get("paths", {}).values() for e in es for p in sweep_paths))
    return {"expected": totals["expected"], "captured": totals["captured"], "samples": sample_totals,
            "missing": missing, "per_surface": per_surface, "zero_capture_surfaces": zero,
            "unexpected": unexpected, "stale_notes": stale}


def captures_problems(report: dict) -> list:
    problems = list(report["stale_notes"])
    for m in report["missing"]:
        if not m["excused"]:
            what = f"sample {m['sample']}" if m.get("sample") else f"{m['state']} {m['appearance']}"
            why = m.get("reason") or (f"placeholder reason {m['rejected_reason']!r}" if m.get("rejected_reason")
                                      else "no reason")
            problems.append(f"missing: {m['platform']}/{m['device']} {m['surface']}/{m['screen']} {what} ({why})")
    return problems


def run_captures(args) -> int:
    manifest_path = args.manifest or args.root / "scripts/style/surfaces.json"
    sweep_path = args.sweep or args.root / "build/style/sweep.json"
    notes_paths = args.notes or [args.root / f"build/style/walk-notes-{p}.json" for p in ("ios", "android")]
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    sweep = json.loads(sweep_path.read_text(encoding="utf-8")) if sweep_path.is_file() else {}
    notes, note_problems = load_notes(notes_paths, required=bool(args.notes))
    report = check_captures(manifest, args.captures or args.root / "build/style/captures", notes, sweep)
    problems = note_problems + captures_problems(report)
    out = args.out or args.root / "build/style/coverage.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for problem in problems:
        print(problem)
    for sid in report["zero_capture_surfaces"]:
        print(f"zero captures: {sid}")
    for path in report["unexpected"]:
        print(f"unexpected: {path}")
    reasoned = sum(1 for m in report["missing"] if m["excused"])
    for m in report["missing"]:
        del m["excused"]
    print(f"captured {report['captured']}/{report['expected']} (samples {report['samples']['captured']}/"
          f"{report['samples']['expected']}); {len(report['missing'])} missing ({reasoned} with a reason); "
          f"{len(report['unexpected'])} unexpected; wrote {out}")
    if problems:
        print(f"{len(problems)} problem(s)")
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--mode", choices=("manifest", "captures"), required=True)
    parser.add_argument("--root", type=Path, default=REPO, help="checkout (default: this repo)")
    parser.add_argument("--manifest", type=Path, help="default: <root>/scripts/style/surfaces.json")
    parser.add_argument("--sweep", type=Path, help="default: <root>/build/style/sweep.json")
    parser.add_argument("--captures", type=Path, help="default: <root>/build/style/captures")
    parser.add_argument("--notes", type=Path, action="append",
                        help="walk notes file, repeatable (default: <root>/build/style/walk-notes-{ios,android}.json)")
    parser.add_argument("--out", type=Path, help="captures mode: coverage.json (default: <root>/build/style/coverage.json)")
    args = parser.parse_args()
    if args.mode == "captures":
        return run_captures(args)
    manifest_path = args.manifest or args.root / "scripts/style/surfaces.json"
    sweep_path = args.sweep or args.root / "build/style/sweep.json"
    if not sweep_path.is_file():
        print(f"error: {sweep_path} not found; run python3 scripts/style/sweep.py first")
        return 2
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    sweep = json.loads(sweep_path.read_text(encoding="utf-8"))
    problems = check_manifest(args.root, manifest, sweep)
    for problem in problems:
        print(problem)
    print(summary(manifest, sweep))
    if problems:
        print(f"{len(problems)} problem(s)")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
