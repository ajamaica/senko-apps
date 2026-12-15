#!/usr/bin/env python3
"""Keeps right-to-left hazards out of Senko's iOS and Android code.

    check_direction.py [--root DIR] [--summary]

Prints `path:line: reason` per finding and exits non-zero if there are any (CI: .github/workflows/rtl-direction.yml).
`--root DIR` runs against another checkout; the tests use it. `--summary` adds counts per rule and per platform.

Rules:
  a  Swift string literals naming an SF Symbol with a `left` or `right` part but not both ("chevron.left", "arrow.right",
     "arrow.uturn.left", "sidebar.left", ...). Use the forward/backward/leading/trailing name. Symbols naming both sides
     (arrow.left.and.right) are symmetric and pass.
  b  Kotlin non-mirrored icons, as `Icons.(Filled|Outlined|Rounded|Sharp|TwoTone|Default).<Name>` or as an
     `import androidx.compose.material.icons.<style>.<Name>` line (the bare use is then not seen). Names: ArrowBack,
     ArrowForward, ArrowBackIos, ArrowBackIosNew, ArrowForwardIos, ArrowLeft, ArrowRight, KeyboardArrowLeft,
     KeyboardArrowRight, KeyboardDoubleArrowLeft, KeyboardDoubleArrowRight, ChevronLeft, ChevronRight, NavigateNext,
     NavigateBefore, FirstPage, LastPage, Send, Undo, Redo, and every other icon with an AutoMirrored counterpart in
     material-icons 1.7.8 (Compose BOM 2025.09.00) that Senko might pick: List, Notes, Message, Chat, Comment, Help,
     OpenInNew, Logout, Login, KeyboardReturn, Backspace, Reply, Sort, VolumeUp, VolumeDown, VolumeMute, StickyNote2,
     ReadMore, ShortText, WrapText, TrendingUp, TrendingDown, Article, Assignment, Feed, Label, MenuOpen, Input,
     ExitToApp. Use Icons.AutoMirrored.* instead.
  Rules a and b: a line is excused by `// direction: absolute (<non-empty reason>)` on the same line or the line above.
  c  Comparing the layout direction directly outside the direction helpers (*/SenkoShell/Direction/*,
     */ui/direction/*), either way round or as a pattern: `layoutDirection == .rightToLeft`, `.rightToLeft != x`,
     `case .rightToLeft` (Swift switch / if case), `LocalLayoutDirection.current ==`, `== LayoutDirection.Rtl`,
     `LayoutDirection.Rtl ==`, `LayoutDirection.Rtl ->` (Kotlin when). No marker excuses it.
  e  Kotlin `startsOnRight` (the direction layer's one boolean) outside the direction helpers, unless the file and its
     enclosing top-level declaration (the last declaration starting at column 0: fun, suspend/inline/operator fun,
     fun interface, class of any kind, object, interface, val/var/const val, typealias, with any modifiers) are listed in scripts/rtl/starts-on-right.txt (`<path> <symbol>  # reason`). It
     is for physical math that must follow reading order (popup x, drag reversal), not a loophole around rule c.
  d  Vector drawables named *arrow* or *chevron* without android:autoMirrored="true", unless listed in
     scripts/rtl/absolute-drawables.txt (file names, one per line, `#` comments).

Test sources are exempt from every rule: they may assert directions. Comment lines (// and block/KDoc) are skipped.
"""
import argparse
import os
from pathlib import Path
import re
import sys

REPO = Path(__file__).resolve().parents[2]
ALLOWLIST = "scripts/rtl/absolute-drawables.txt"
STARTS_ON_RIGHT_ALLOWLIST = "scripts/rtl/starts-on-right.txt"

SKIP_DIRS = {".git", "build", ".build", "Pods", "DerivedData", "node_modules", ".gradle", ".cxx", "target"}
TEST_ROOTS = ("src/ios/SenkoTests/", "src/ios/SenkoUITests/", "src/android/app/src/test/",
              "src/android/app/src/androidTest/")
DIRECTION_FOLDERS = ("/SenkoShell/Direction/", "/ui/direction/")

SYMBOL_LITERAL = re.compile(r'"([A-Za-z0-9]+(?:\.[A-Za-z0-9]+)+)"')
MARKER = re.compile(r"//\s*direction:\s*absolute\s*\(\s*\S[^)]*\)")
# Each name has an Icons.AutoMirrored counterpart in material-icons(-core|-extended) 1.7.8, which Compose BOM
# 2025.09.00 (src/android/app/build.gradle.kts) resolves to; checked against the jars' automirrored/filled classes.
ICON_NAMES = (r"ArrowBackIosNew|ArrowBackIos|ArrowBack|ArrowForwardIos|ArrowForward|ArrowLeft|ArrowRight|KeyboardArrowLeft|"
              r"KeyboardArrowRight|KeyboardDoubleArrowLeft|KeyboardDoubleArrowRight|ChevronLeft|ChevronRight|"
              r"NavigateNext|NavigateBefore|FirstPage|LastPage|Send|Undo|Redo|"
              r"List|Notes|Message|Chat|Comment|Help|OpenInNew|Logout|Login|KeyboardReturn|Backspace|Reply|Sort|"
              r"VolumeUp|VolumeDown|VolumeMute|StickyNote2|ReadMore|ShortText|WrapText|TrendingUp|TrendingDown|"
              r"Article|Assignment|Feed|Label|MenuOpen|Input|ExitToApp")
KOTLIN_ICON = re.compile(r"\bIcons\.(?:Filled|Outlined|Rounded|Sharp|TwoTone|Default)\.(" + ICON_NAMES + r")(?!\w)")
KOTLIN_ICON_IMPORT = re.compile(r"^\s*import\s+androidx\.compose\.material\.icons\.(?:filled|outlined|rounded|sharp|twotone)\."
                                r"(" + ICON_NAMES + r")\s*$")
# The reversed Swift form matches an implicit member (`.rightToLeft == x`) or a direction type's case, not a property
# that happens to be named rightToLeft (a sheet's own `layout?.rightToLeft == true`).
DIRECTION_COMPARE = re.compile(r"[!=]=\s*\.(?:rightToLeft|leftToRight)\b|"
                               r"(?:(?<![\w?!)\]])|\b(?:LayoutDirection|UIUserInterfaceLayoutDirection|"
                               r"UITraitEnvironmentLayoutDirection|NSWritingDirection))\.(?:rightToLeft|leftToRight)\s*[!=]=|"
                               r"\bcase\s+\.(?:rightToLeft|leftToRight)\b|"
                               r"LocalLayoutDirection\.current\s*[!=]=|"
                               r"[!=]=\s*LayoutDirection\.(?:Rtl|Ltr)\b|\bLayoutDirection\.(?:Rtl|Ltr)\s*(?:[!=]=|->)")
DRAWABLE_DIR = re.compile(r"/res/drawable[^/]*/[^/]+\.xml$")

STARTS_ON_RIGHT = re.compile(r"\bstartsOnRight\b")
TOP_LEVEL = re.compile(r"^(?:@[\w.]+(?:\([^)]*\))?\s+)*"
                       r"(?:(?:private|internal|public|protected|inline|data|sealed|abstract|open|enum|suspend|const|value|"
                       r"operator|annotation|infix|tailrec|external|expect|actual|override|lateinit|inner)\s+)*"
                       r"(?:fun\s+interface|fun|class|object|interface|val|var|typealias)\s+"
                       r"(?:<[^>]*>\s*)?(?:[\w.<>?, ]+\.)?(\w+)")

RULES = ("a", "b", "c", "d", "e")


def load_starts_on_right(root: Path) -> set:
    path = root / STARTS_ON_RIGHT_ALLOWLIST
    allowed = set()
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.split("#", 1)[0].strip()
            if line:
                rel, symbol = line.split()
                allowed.add((rel, symbol))
    return allowed


def is_one_sided(symbol: str) -> bool:
    parts = symbol.split(".")
    if "left" not in parts and "right" not in parts:
        return False
    return not ("left" in parts and "right" in parts)


def load_allowlist(root: Path) -> set:
    path = root / ALLOWLIST
    names = set()
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#"):
                names.add(line)
                names.add(line[:-4] if line.endswith(".xml") else line + ".xml")
    return names


def source_files(root: Path):
    for top in ("src/ios", "src/android"):
        for dirpath, dirnames, filenames in os.walk(root / top):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
            for name in filenames:
                path = Path(dirpath) / name
                rel = path.relative_to(root).as_posix()
                if rel.startswith(TEST_ROOTS):
                    continue
                yield path, rel


def check_lines(rel: str, lines: list, swift: bool, starts_on_right: set = frozenset()) -> list:
    findings = []
    symbol = None
    exempt_c = any(folder in "/" + rel for folder in DIRECTION_FOLDERS)
    in_block = False
    for number, line in enumerate(lines, 1):
        stripped = line.lstrip()
        if in_block:
            in_block = "*/" not in line
            continue
        if stripped.startswith("/*"):
            in_block = "*/" not in line
            continue
        if stripped.startswith(("//", "*")):
            continue
        top = TOP_LEVEL.match(line)
        if top:
            symbol = top.group(1)
        above = lines[number - 2] if number > 1 else ""
        excused = bool(MARKER.search(line) or MARKER.search(above))
        if swift:
            for match in SYMBOL_LITERAL.finditer(line):
                name = match.group(1)
                if is_one_sided(name) and not excused:
                    findings.append((rel, number, "a", f'"{name}" is left/right-only; use the forward/backward '
                                     "symbol or mark `// direction: absolute (<why>)`"))
        else:
            for match in list(KOTLIN_ICON.finditer(line)) + list(KOTLIN_ICON_IMPORT.finditer(line)):
                if not excused:
                    findings.append((rel, number, "b", f"{match.group(1)} does not mirror; use Icons.AutoMirrored "
                                     "or mark `// direction: absolute (<why>)`"))
        if (not swift and not exempt_c and not stripped.startswith("import ") and STARTS_ON_RIGHT.search(line)
                and (rel, symbol) not in starts_on_right):
            findings.append((rel, number, "e", f"startsOnRight in {symbol}; use a direction helper or list it in "
                             f"{STARTS_ON_RIGHT_ALLOWLIST} with a reason"))
        if not exempt_c and DIRECTION_COMPARE.search(line):
            findings.append((rel, number, "c", "compares the layout direction directly; use the direction helpers"))
    return findings


def check(root: Path) -> list:
    allowed = load_allowlist(root)
    starts_on_right = load_starts_on_right(root)
    findings = []
    for path, rel in source_files(root):
        if rel.endswith(".swift") and rel.startswith("src/ios/"):
            swift = True
        elif rel.endswith(".kt") and rel.startswith("src/android/"):
            swift = False
        elif rel.startswith("src/android/") and DRAWABLE_DIR.search("/" + rel):
            stem = path.stem
            if not re.search(r"arrow|chevron", stem, re.I) or path.name in allowed or stem in allowed:
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            if "<vector" in text and 'android:autoMirrored="true"' not in text:
                findings.append((rel, 1, "d", 'vector drawable lacks android:autoMirrored="true" '
                                 f"(or list it in {ALLOWLIST})"))
            continue
        else:
            continue
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        findings.extend(check_lines(rel, lines, swift, starts_on_right))
    return sorted(findings)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", type=Path, default=REPO, help="checkout to check (default: this repo)")
    parser.add_argument("--summary", action="store_true", help="also print counts per rule and per platform")
    args = parser.parse_args()
    findings = check(args.root)
    for rel, line, _rule, reason in findings:
        print(f"{rel}:{line}: {reason}")
    if args.summary:
        print("summary:")
        for rule in RULES:
            print(f"  rule {rule}: {sum(1 for f in findings if f[2] == rule)}")
        for platform in ("ios", "android"):
            print(f"  {platform}: {sum(1 for f in findings if f[0].startswith(f'src/{platform}/'))}")
        print(f"  total: {len(findings)}")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
