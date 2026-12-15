#!/usr/bin/env python3
"""Docs D4 exit check: no Swift or Kotlin app code reads or writes OOXML.

The Rust core (senko-core, WordCraft) is the only place Office Open XML is parsed or written. This
fails when any Swift or Kotlin source under src/ios or src/android (deps/ and build outputs left out)
has, in its code (comments are ignored, string literals are code):

  - the package part names `word/document.xml` or `[Content_Types].xml`;
  - a WordprocessingML element name such as `w:p` or `<w:body`;
  - a zip reader in a file that deals with `.docx` files;
  - an XML parser in a file that deals with package parts (`.docx`, `word/`, `_rels/`, `.rels`).

  scripts/tests/check_docs_no_ooxml.py            # the repository
  scripts/tests/check_docs_no_ooxml.py PATH...    # these files or folders
"""

from __future__ import annotations

import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCANNED = ("src/ios", "src/android")
SKIPPED_PARTS = {"deps", "build", ".build", "DerivedData", ".gradle", ".cxx", "node_modules", "Pods", ".git"}
EXTENSIONS = {".swift", ".kt", ".kts"}

PART_NAMES = re.compile(r"word/document\.xml|\[Content_Types\]\.xml")
# A WordprocessingML element or attribute name: `w:` then a lowercase letter, not after a letter, digit,
# underscore or dot (so `bw:x`, `a.w:x` and Swift labels such as `w: 3` don't count).
W_NAMES = re.compile(r"(?<![A-Za-z0-9_.])w:[a-z][A-Za-z]*")
ZIP_READERS = re.compile(
    r"\b(ZipInputStream|ZipFile|ZipEntry|java\.util\.zip|ZIPFoundation|ZipArchive|Archive\(|unzip|"
    r"BackupZipReader|BackupZipWriter|ZipReader|ZipWriter)\b"
)
XML_PARSERS = re.compile(
    r"\b(XMLParser|NSXMLParser|XMLDocument|XmlPullParser|XmlPullParserFactory|DocumentBuilderFactory|SAXParser|"
    r"SAXParserFactory|XMLInputFactory|Xml\.newPullParser|OfficeXML|OfficeXml)\b"
)
DOCX = re.compile(r"docx", re.IGNORECASE)
PACKAGE_PARTS = re.compile(r"docx|word/|_rels/|\.rels\b|docProps/|customXml/", re.IGNORECASE)


@dataclass(frozen=True)
class Finding:
    path: str
    line: int
    rule: str
    text: str

    def __str__(self) -> str:
        return f"{self.path}:{self.line}: {self.rule}: {self.text}"


def code_only(source: str) -> str:
    """`source` with every comment replaced by spaces (newlines kept, so line numbers hold).

    Understands `//` and nested `/* */` comments, "…" and '…' literals with escapes, Swift and
    Kotlin triple-quoted strings, and Swift raw strings (#"…"#, ##"…"##).
    """
    out: list[str] = []
    i, n = 0, len(source)

    def blank(text: str) -> str:
        return "".join(c if c == "\n" else " " for c in text)

    while i < n:
        c = source[i]
        if source.startswith("//", i):
            end = source.find("\n", i)
            end = n if end < 0 else end
            out.append(blank(source[i:end]))
            i = end
        elif source.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if source.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif source.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            out.append(blank(source[i:j]))
            i = j
        elif c == "#" and re.match(r"#+\"", source[i:]):
            hashes = re.match(r"#+", source[i:]).group(0)
            quote_at = i + len(hashes)
            closing = ('"""' if source.startswith('"""', quote_at) else '"') + hashes
            start = quote_at + (3 if closing.startswith('"""') else 1)
            end = source.find(closing, start)
            end = n if end < 0 else end + len(closing)
            out.append(source[i:end])
            i = end
        elif source.startswith('"""', i):
            end = source.find('"""', i + 3)
            end = n if end < 0 else end + 3
            out.append(source[i:end])
            i = end
        elif c in "\"'":
            j = i + 1
            while j < n and source[j] != c and source[j] != "\n":
                j += 2 if source[j] == "\\" else 1
            end = min(n, j + 1)
            out.append(source[i:end])
            i = end
        else:
            out.append(c)
            i += 1
    return "".join(out)


def check_source(path: str, source: str) -> list[Finding]:
    code = code_only(source)
    lines = code.split("\n")
    findings: list[Finding] = []
    for number, line in enumerate(lines, 1):
        for rule, pattern in (("OOXML part name", PART_NAMES), ("WordprocessingML name", W_NAMES)):
            match = pattern.search(line)
            if match:
                findings.append(Finding(path, number, rule, match.group(0)))
    if DOCX.search(code):
        for number, line in enumerate(lines, 1):
            match = ZIP_READERS.search(line)
            if match:
                findings.append(Finding(path, number, "zip reader in a file that handles .docx", match.group(0)))
    if PACKAGE_PARTS.search(code):
        for number, line in enumerate(lines, 1):
            match = XML_PARSERS.search(line)
            if match:
                findings.append(Finding(path, number, "XML parser in a file that handles package parts", match.group(0)))
    return findings


def sources(paths: list[Path]) -> list[Path]:
    found: list[Path] = []
    for path in paths:
        if path.is_file():
            if path.suffix in EXTENSIONS:
                found.append(path)
            continue
        for directory, folders, files in os.walk(path):
            folders[:] = sorted(f for f in folders if f not in SKIPPED_PARTS)
            for name in sorted(files):
                if Path(name).suffix in EXTENSIONS:
                    found.append(Path(directory) / name)
    return found


def main(argv: list[str]) -> int:
    paths = [Path(a) for a in argv] if argv else [ROOT / p for p in SCANNED]
    files = sources(paths)
    findings: list[Finding] = []
    for file in files:
        try:
            shown = str(file.resolve().relative_to(ROOT))
        except ValueError:
            shown = str(file)
        findings += check_source(shown, file.read_text(encoding="utf-8", errors="replace"))
    if findings:
        for finding in findings:
            print(finding)
        print(f"FAIL: {len(findings)} OOXML reference(s) in Swift/Kotlin app code ({len(files)} files checked). "
              "Office Open XML belongs to senko-core.")
        return 1
    print(f"PASS: no OOXML in Swift/Kotlin app code ({len(files)} files checked).")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
