#!/usr/bin/env python3
"""Style findings for one or more surfaces, for the Project 3 clean-up.

    surface_report.py <surface-id>... [--platform ios|android] [--assert-zero] [--report-padding] [--root DIR]
    surface_report.py --unmapped [--root DIR]

Runs the same scan as check_style.py (imported, not copied) and prints, for each surface named (ids and paths from
scripts/style/surfaces.json), each finding as `path:line rule text`, then that surface's totals per rule and
platform and its exception markers; with several surfaces, overall totals follow. A path that several surfaces
list belongs to the first surface that lists it, in surfaces.json order. A path ending in `/` is a folder (any
depth); any other path is one file. Surfaces with `"in_scope": false` are skipped with a note.

`padding` findings are report-only: they are printed (and totalled) only with `--report-padding` and never count for
`--assert-zero`, which exits 1 when any other finding remains outside an exception marker. `--platform` keeps one
platform's files. `--unmapped` lists the checked source paths with a finding (padding aside) or an exception marker
that no surface claims, and exits 1 if there are any. An unknown surface id exits 2.
"""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_style import REPO, RULES, check  # noqa: E402

SURFACES = "scripts/style/surfaces.json"
PLATFORMS = {"ios": "src/ios/", "android": "src/android/"}


def load_surfaces(root: Path) -> list:
    return json.loads((root / SURFACES).read_text(encoding="utf-8"))["surfaces"]


def claims(entry: str, rel: str) -> bool:
    return rel.startswith(entry) if entry.endswith("/") else rel == entry


def owner(surfaces: list, rel: str):
    """The id of the first surface whose paths include rel, or None."""
    for surface in surfaces:
        for paths in surface.get("paths", {}).values():
            if any(claims(entry, rel) for entry in paths):
                return surface["id"]
    return None


def platform_of(rel: str) -> str:
    return "ios" if rel.startswith(PLATFORMS["ios"]) else "android"


def unmapped(root: Path, surfaces: list) -> int:
    findings, _exceptions, per_file, _scanned = check(root)
    paths = {f[0] for f in findings if f[2] != "padding"} | set(per_file)
    orphans = sorted(p for p in paths if owner(surfaces, p) is None)
    for path in orphans:
        print(path)
    print(f"{len(orphans)} source path(s) no surface claims")
    return 1 if orphans else 0


def totals(findings: list, exceptions: int, padding: bool, indent: str = "  ") -> list:
    lines = []
    for rule in RULES + (("padding",) if padding else ()):
        ios = sum(1 for f in findings if f[2] == rule and platform_of(f[0]) == "ios")
        android = sum(1 for f in findings if f[2] == rule and platform_of(f[0]) == "android")
        lines.append(f"{indent}{rule}: ios {ios}, android {android}")
    counted = [f for f in findings if f[2] != "padding"]
    lines.append(f"{indent}findings: {len(counted)} in {len({f[0] for f in counted})} file(s)")
    lines.append(f"{indent}exceptions: {exceptions}")
    return lines


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("surfaces", nargs="*", help="surface ids from scripts/style/surfaces.json")
    parser.add_argument("--root", type=Path, default=REPO, help="checkout to report on (default: this repo)")
    parser.add_argument("--platform", choices=sorted(PLATFORMS), help="only this platform's files")
    parser.add_argument("--assert-zero", action="store_true", help="exit 1 if any non-padding finding remains")
    parser.add_argument("--report-padding", action="store_true", help="also print padding findings (never fail)")
    parser.add_argument("--unmapped", action="store_true", help="list source paths with findings or markers no surface claims")
    args = parser.parse_args()

    surfaces = load_surfaces(args.root)
    if args.unmapped:
        return unmapped(args.root, surfaces)
    if not args.surfaces:
        parser.error("name at least one surface id, or pass --unmapped")
    by_id = {s["id"]: s for s in surfaces}
    unknown = [s for s in args.surfaces if s not in by_id]
    if unknown:
        print(f"unknown surface id(s): {', '.join(unknown)}; known: {', '.join(by_id)}", file=sys.stderr)
        return 2

    findings, _exceptions, per_file, _scanned = check(args.root)
    if args.platform:
        prefix = PLATFORMS[args.platform]
        findings = [f for f in findings if f[0].startswith(prefix)]
        per_file = {p: n for p, n in per_file.items() if p.startswith(prefix)}
    if not args.report_padding:
        findings = [f for f in findings if f[2] != "padding"]

    reported, reported_exceptions, wanted = [], 0, []
    for sid in dict.fromkeys(args.surfaces):
        surface = by_id[sid]
        if not surface.get("in_scope", True):
            print(f"== {sid} ({surface.get('name', sid)}): not in Style 1.0, skipped")
            continue
        wanted.append(sid)
        mine = [f for f in findings if owner(surfaces, f[0]) == sid]
        marked = sum(n for p, n in per_file.items() if owner(surfaces, p) == sid)
        print(f"== {sid} ({surface.get('name', sid)})")
        for rel, line, rule, reason in mine:
            print(f"{rel}:{line} {rule} {reason}")
        print(f"{sid} totals:")
        print("\n".join(totals(mine, marked, args.report_padding)))
        reported += mine
        reported_exceptions += marked
    if len(wanted) > 1:
        print(f"totals ({', '.join(wanted)}):")
        print("\n".join(totals(reported, reported_exceptions, args.report_padding)))
    if args.assert_zero and any(f[2] != "padding" for f in reported):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
