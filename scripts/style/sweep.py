#!/usr/bin/env python3
"""Counts every use of each UI family in Senko's iOS and Android sources (the counting half of the Style 1.0 inventory).

    sweep.py [--root DIR] [--out build/style/sweep.json]

Walks src/ios (.swift) and src/android/app/src/main (.kt), skipping test sources and comment lines like
scripts/rtl/check_direction.py, and matches the patterns in families.py. Writes JSON with every hit
(family, platform, kind, pattern, path, line, col, symbol, text, scope) and totals per family, platform and kind.
A hit is one occurrence of a pattern, not a line: `listOf(Color(0xFF111111), Color(0xFF222222))` is two hits (cols
differ), `RoundedCornerShape(topStart = 12.dp, bottomEnd = 8.dp)` is one. `text` is the whole source line, trimmed.
A position counts once per family: when two patterns of one family match at the same (path, line, col), the first in
families.py order keeps the hit (the specific literal pattern is listed before the general one, so
`SenkoDesign.font(15` is `senko-font-numeric`, not also `senko-font`). Other families at that position count separately.
Comments (`//` to end of line, `/* */` anywhere, block comments across lines) are masked before matching; a declaration
line is a `declares` hit only (the family's `uses` on it are dropped); Kotlin `*-composable` declarations need
`@Composable` on the same line or within three lines above.
Hits under families.NOT_IN_1_0 (Watch, widgets, extensions) are listed with scope "not-in-1.0" and left out of
the totals. `symbol` is the nearest enclosing top-level declaration (or the declared name for a `declares` hit).
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from families import FAMILIES, NOT_IN_1_0, PATTERNS, WINDOW_LINES

REPO = Path(__file__).resolve().parents[2]
SKIP_DIRS = {".git", "build", ".build", "Pods", "DerivedData", "node_modules", ".gradle", ".cxx", "target"}
TEST_ROOTS = ("src/ios/SenkoTests/", "src/ios/SenkoUITests/", "src/android/app/src/test/",
              "src/android/app/src/androidTest/")
ROOTS = (("src/ios", ".swift", "ios"), ("src/android/app/src/main", ".kt", "android"))
KINDS = ("declares", "uses", "literal")

_MODIFIERS = (r"(?:(?:private|fileprivate|internal|public|open|final|indirect|nonisolated|static|inline|data|sealed|"
              r"abstract|enum|suspend|const|value|operator|annotation|infix|tailrec|external|expect|actual|override|"
              r"lateinit|inner|@\w+(?:\([^)]*\))?)\s+)*")
TOP_LEVEL = {
    "ios": re.compile(r"^" + _MODIFIERS + r"(?:struct|class|enum|actor|protocol|extension|func|typealias|let|var)\s+(\w+)"),
    "android": re.compile(r"^" + _MODIFIERS + r"(?:fun\s+interface|fun|class|object|interface|val|var|typealias)\s+"
                          r"(?:<[^>]*>\s*)?(?:[\w.<>?, ]+\.)?(\w+)"),
}

COMPILED = {
    platform: [(family, kind, name, re.compile(regex))
               for family in FAMILIES for kind, name, regex in PATTERNS[family][platform]]
    for platform in ("ios", "android")
}


def source_files(root: Path):
    for top, suffix, platform in ROOTS:
        for dirpath, dirnames, filenames in os.walk(root / top):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for name in sorted(filenames):
                if not name.endswith(suffix):
                    continue
                path = Path(dirpath) / name
                rel = path.relative_to(root).as_posix()
                if not rel.startswith(TEST_ROOTS):
                    yield path, rel, platform


def mask_comments(line: str, in_block: bool):
    """Returns (code, in_block): the line with comments replaced by spaces (columns stay put)."""
    out = []
    in_string = False
    i = 0
    while i < len(line):
        two = line[i:i + 2]
        if in_block:
            if two == "*/":
                in_block = False
                out.append("  ")
                i += 2
            else:
                out.append(" ")
                i += 1
            continue
        char = line[i]
        if in_string:
            if char == "\\" and i + 1 < len(line):
                out.append(line[i:i + 2])
                i += 2
                continue
            in_string = char != '"'
        elif char == '"':
            in_string = True
        elif two == "//":
            out.append(" " * (len(line) - i))
            break
        elif two == "/*":
            in_block = True
            out.append("  ")
            i += 2
            continue
        out.append(char)
        i += 1
    return "".join(out), in_block


def composable_above(lines: list, number: int, code: str, start: int) -> bool:
    """`@Composable` on the declaration line before the name, or on a line up to three above with no other
    declaration or closing brace in between."""
    if "@Composable" in code[:start]:
        return True
    for back in range(1, 4):
        if number - 1 - back < 0:
            return False
        above = lines[number - 1 - back]
        if "@Composable" in above and not re.search(r"\bfun\b", above):
            return True
        if re.search(r"\bfun\b|^\s*[}]|[{]\s*$", above):
            return False
    return False


def sweep_lines(rel: str, platform: str, lines: list) -> list:
    hits = []
    scope = "not-in-1.0" if rel.startswith(NOT_IN_1_0) else "in-1.0"
    symbol = None
    in_block = False
    for number, raw in enumerate(lines, 1):
        code, in_block = mask_comments(raw, in_block)
        if not code.strip():
            continue
        top = TOP_LEVEL[platform].match(code)
        if top:
            symbol = top.group(1)
        found = []
        for family, kind, name, regex in COMPILED[platform]:
            extra = WINDOW_LINES.get(name, 0)
            text = code if not extra else "\n".join([code] + lines[number:number + extra])
            for match in regex.finditer(text):
                if match.start() >= len(code) or match.end() == match.start():
                    continue
                if kind == "declares" and platform == "android" and name.endswith("-composable"):
                    if re.search(r"\boverride\b", code[:match.start()]) or not composable_above(lines, number, code,
                                                                                               match.start()):
                        continue
                found.append((family, kind, name, regex, match))
        declared = {family for family, kind, _n, _r, _m in found if kind == "declares"}
        placed = set()
        for family, kind, name, regex, match in found:
            if kind == "uses" and family in declared:
                continue
            if (family, match.start()) in placed:
                continue  # one position counts once per family: the first pattern in families.py order keeps it
            placed.add((family, match.start()))
            hit_symbol = symbol
            if kind == "declares" and "name" in regex.groupindex:
                hit_symbol = match.group("name")
            hits.append({"family": family, "platform": platform, "kind": kind, "pattern": name, "path": rel,
                         "line": number, "col": match.start() + 1, "symbol": hit_symbol, "text": raw.strip(),
                         "scope": scope})
    return hits


def sweep(root: Path) -> list:
    hits = []
    for path, rel, platform in source_files(root):
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        hits.extend(sweep_lines(rel, platform, lines))
    return hits


def totals(hits: list) -> dict:
    result = {family: {p: {k: 0 for k in KINDS} for p in ("ios", "android")} for family in FAMILIES}
    for hit in hits:
        if hit["scope"] == "in-1.0":
            result[hit["family"]][hit["platform"]][hit["kind"]] += 1
    return result


def commit_of(root: Path) -> str:
    try:
        return subprocess.run(["git", "-C", str(root), "rev-parse", "HEAD"], capture_output=True, text=True,
                              check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", type=Path, default=REPO, help="checkout to sweep (default: this repo)")
    parser.add_argument("--out", type=Path, default=Path("build/style/sweep.json"),
                        help="JSON output (default: build/style/sweep.json under the cwd)")
    args = parser.parse_args()
    hits = sweep(args.root)
    data = {"commit": commit_of(args.root), "uses": hits, "totals": totals(hits)}
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8")
    print(f"{len(hits)} hits ({sum(h['scope'] == 'not-in-1.0' for h in hits)} not-in-1.0) -> {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
