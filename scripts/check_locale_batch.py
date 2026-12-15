#!/usr/bin/env python3
"""Check a translation batch against its English source before it is applied.

    check_locale_batch.py <source.json> <translations.json>

source.json is a list of keys (the key is the English text) or a {key: English}
map, where an English value may be a plural map whose "other" form is used.
translations.json maps {key: string | plural map}.

Lines starting FAIL make the exit status 1. NOTE and REVIEW lines are hints only:
NOTE marks text left identical to English, REVIEW marks long text where many
English words survived, which usually means a partial translation.
"""
from __future__ import annotations

import json
import re
import sys
from collections import Counter

SPECIFIER = re.compile(
    r"%%|%(?:(?P<pos>\d+)\$)?[-+#0']*(?:\d+|\*)?(?:\.\d+)?(?P<conv>lld|llu|ld|lu|zu|@|d|u|f|s)")
WORD3 = re.compile(r"[A-Za-z]{3,}")
WORD4 = re.compile(r"[A-Za-z]{4,}")
ESCAPES = {r"\n": "literal \\n", r"\t": "literal \\t", "%%": "%%", "\n": "newline"}


def specifiers(text):
    return [(m["pos"], m["conv"]) for m in SPECIFIER.finditer(text) if m.group() != "%%"]


def english_of(value):
    if isinstance(value, dict):
        return value.get("other", "")
    return value


def form_problems(english, text):
    """Problems with one translated string measured against its English text."""
    if not isinstance(text, str):
        return ["value is not a string"]
    found = []
    if not text.strip() and english.strip():
        found.append("blank translation")
    want, got = specifiers(english), specifiers(text)
    positional = all(pos for pos, _ in want + got)
    if (Counter(want) != Counter(got)) if positional else (want != got):
        found.append(f"format specifiers differ: {english_specs(want)} vs {english_specs(got)}")
    for token, label in ESCAPES.items():
        if english.count(token) != text.count(token):
            found.append(f"{label} count {english.count(token)} became {text.count(token)}")
    if english[:1].isspace() and text[:1] != english[:1]:
        found.append("leading whitespace lost")
    if english[-1:].isspace() and text[-1:] != english[-1:]:
        found.append("trailing whitespace lost")
    return found


def english_specs(specs):
    return " ".join(f"%{pos + '$' if pos else ''}{conv}" for pos, conv in specs) or "none"


def hints(english, text):
    found = []
    if text == english and len(english) > 3 and WORD4.search(english):
        found.append(("NOTE", "identical to English"))
    words = [w.lower() for w in WORD3.findall(english)]
    if len(words) >= 8:
        kept = set(w.lower() for w in WORD3.findall(text))
        share = sum(w in kept for w in words) / len(words)
        if share >= 0.45:
            found.append(("REVIEW", f"{share:.0%} of the English words are still there"))
    return found


def check(source, translations):
    failures = 0
    for key in sorted(set(translations) - set(source)):
        print(f"FAIL {key!r}: not in the source batch")
        failures += 1
    for key in source:
        english = english_of(source[key])
        if key not in translations:
            print(f"FAIL {key!r}: missing translation")
            failures += 1
            continue
        value = translations[key]
        if isinstance(value, dict):
            if "other" not in value:
                print(f"FAIL {key!r}: plural without an \"other\" form")
                failures += 1
            forms = list(value.items())
        else:
            forms = [(None, value)]
        for category, text in forms:
            where = f"{key!r}" + (f" [{category}]" if category else "")
            for problem in form_problems(english, text):
                print(f"FAIL {where}: {problem}")
                failures += 1
            if isinstance(text, str):
                for level, message in hints(english, text):
                    print(f"{level}: {where}: {message}")
    return failures


def main(argv):
    if len(argv) != 2:
        print(__doc__.strip().split("\n\n")[1], file=sys.stderr)
        return 2
    with open(argv[0], encoding="utf-8") as handle:
        source = json.load(handle)
    with open(argv[1], encoding="utf-8") as handle:
        translations = json.load(handle)
    if isinstance(source, list):
        source = {key: key for key in source}
    failures = check(source, translations)
    done = sum(1 for key in source if key in translations)
    print(f"{done}/{len(source)} keys translated, {failures} problem(s).")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
