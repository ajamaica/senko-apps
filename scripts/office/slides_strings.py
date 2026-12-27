#!/usr/bin/env python3
"""Senko Slides strings on both platforms: the check, the catalog-name table and Android fills.

    slides_strings.py check                      # exits non-zero on any problem (CI: .github/workflows/slides-strings.yml)
    slides_strings.py android-fill [--batch F]   # missing deck_* words in values-xx/strings_decks.xml: iOS's word, else F's
    slides_strings.py catalog-export OUT         # the catalog-name entries still missing a locale, as one batch skeleton
    slides_strings.py catalog-apply BATCH        # merges a batch into src/shared/decks/ui/command-names.json
    slides_strings.py catalog                    # regenerates the platform tables from command-names.json

`--root DIR` (before the command) runs against another checkout; the tests use it.

iOS keeps the app's words in src/ios/Localizable.xcstrings (added with scripts/add_localization.py); Android's
values-xx/strings_decks.xml carry the same words (parity is by English text). The catalog's own words (command labels,
groups, field labels, choice options, gallery labels; spec 2026-10-13 §6) live in src/shared/decks/ui/command-names.json
and are generated into src/ios/Decks/SlidesCatalog.xcstrings, res/values*/strings_deck_catalog.xml and
decks/office/SlideCatalogNameIds.kt. A source line marked `// l10n-ok: <why>` holds no user-facing English; one marked
`// l10n-keys` holds catalog keys looked up at run time (checked like AppLocalized literals).
Replaces scripts/tests/check_slides_ask_strings.py (S4). Uses office_strings.py's readers and rules, read only.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import office_strings as office  # noqa: E402  (read only: Docs/Sheets tooling)

REPO = Path(__file__).resolve().parents[2]
LOCALES = office.IOS_LOCALES
DIRS = office.ANDROID_DIRS

KEY_CALLS = ("AppLocalized", "Text", "Button", "Label", "Toggle", "Section", "Menu", "Picker", "TextField", "SecureField",
             "Stepper", "LabeledContent", "ContentUnavailableView", "navigationTitle", "accessibilityLabel",
             "accessibilityHint", "accessibilityValue", "alert", "confirmationDialog", "LocalizedStringKey",
             "LocalizedStringResource", "help",
             # Style components whose first argument is a LocalizedStringKey.
             "SenkoSectionEmpty", "SenkoChip")
LOCALIZATION_PARAMETER = re.compile(r"func (\w+)\(_ \w+: String\.LocalizationValue")
# Two or more words; a word may end in sentence punctuation, so a message of several sentences counts too.
SWIFT_WORDS = re.compile(r'"([A-Z][a-z]+(?:[.,;:!?…]? [A-Za-z][a-z]*)+[.…!?]?)"')
# What comes just before a Kotlin literal that is shown: a call or argument that displays it (any English word in it, `$`
# templates included), or a branch of an if/else, elvis or ifEmpty (a capitalised word, so ids such as "true" pass).
KOTLIN_SHOWN = re.compile(r'(?:Text\(|contentDescription ?= ?|Image\([\w.]+, ?|label ?= ?|title ?= ?|DeckNumber\(|'
                          r'DeckChoice\(|DeckSwitch\(|DeckInput\()$')
# A failure message, which the form or the error banner shows: `require(…) { "…" }`, `check(…) { "…" }`, `error("…")`,
# `IllegalArgumentException("…")`, `IllegalStateException("…")`. Not looked for in ANDROID_ENGINE_BOUNDARY.
KOTLIN_FAILURE = re.compile(r'(?:\b(?:require|check)(?:NotNull)? ?\(.*\) ?\{ ?|(?<![.\w])error\(|'
                            r'\bIllegal(?:Argument|State)Exception\()$')
KOTLIN_BRANCH = re.compile(r'(?:\bif ?\(.*\) ?|\belse ?|\?: ?|\bifEmpty ?\{ ?)$')
# A list of words: `"Label" to "id"` pairs and `listOf("Label", …)`, but not a membership test `x in listOf(…)` (a test
# against ids, never shown); a `for (x in listOf(…))` loop is not a test, so its words count (KOTLIN_MEMBERSHIP).
KOTLIN_LIST = re.compile(r'"([A-Z][a-z][^"$]*)" to "|listOf\("([A-Z][a-z][^"$]*)"')
KOTLIN_MEMBERSHIP = re.compile(r'\bin $')
KOTLIN_LOOP = re.compile(r'\bfor ?\((?:[^()]|\([^()]*\))* in $')
SPEC = r"%(?:\d+\$)?(?:lld|llu|ld|lu|d|u|@|f|\.\d+f)"
CATALOG_SECTIONS = ("groups", "fields", "options")
# Android words allowed to differ from iOS's for the same English, per locale: {name: {locale: why}}. The name's other
# locales are still compared.
PARITY_EXCEPTIONS: dict = {
    "deck_tool_headerfooter": {
        "es": "a ribbon face with no short name: only es differs, iOS's \"Encabezado y pie de página\" takes three lines "
              "on the tablet ribbon (SlidesControlsTest), so Android keeps \"Encabezado y pie\"; iOS shows the full name"},
    "deck_format": {
        "ja": "iOS's \"Format\" key is one word for the dock's group and the file-format pickers, which read "
              "\"フォーマット\"; Android's name is only the formatting group's, so it keeps the office word \"書式\"",
        "ko": "iOS's \"Format\" key is one word for the dock's group and the file-format pickers, which read "
              "\"형식\"; Android's name is only the formatting group's, so it keeps the office word \"서식\""},
}
# Android names paired with an iOS key the Swift code builds without a literal: {name: iOS key}.
EXPLICIT_PAIRS = {"deck_ask_chip_unnamed": "#%lld", "deck_ask_chip_more": "%@ +%lld"}
# Swift files at the engine boundary (paths under Decks), skipped exactly so the rest of Decks/Core is still checked.
ENGINE_BOUNDARY = ("Core/DeckWorker.swift", "Core/DeckSession.swift")
# Kotlin files whose failure messages are the engine boundary's (paths under decks): DeckSession (unchanged, like iOS's) and
# DeckModel, whose session and storage calls are iOS DeckWorker's twins (English there too) and whose engine-call
# functions stay byte for byte. Their shown words (Text, labels, branches, lists) are still checked.
ANDROID_ENGINE_BOUNDARY = ("DeckSession.kt", "DeckModel.kt", "AskHold.kt")
GALLERY_SECTIONS = ("shapes", "shapeCategories", "transitions", "transitionCategories", "animations", "tableStyles")


class Paths:
    def __init__(self, root: Path):
        self.root = root
        self.catalog = root / "src/ios/Localizable.xcstrings"
        self.decks_ios = root / "src/ios/Decks"
        self.decks_android = root / "src/android/app/src/main/java/com/usesenko/app/decks"
        self.res = root / "src/android/app/src/main/res"
        self.controls = root / "src/shared/core/decks/engine/controls.json"
        self.names = root / "src/shared/decks/ui/command-names.json"
        self.glossary = root / "scripts/office/glossary.json"
        self.ios_table = root / "src/ios/Decks/SlidesCatalog.xcstrings"
        self.kotlin_ids = self.decks_android / "office/SlideCatalogNameIds.kt"
        self.engine_messages = root / "src/shared/decks/ui/engine-messages.json"
        self.swift_messages = self.decks_ios / "UI/SlidesMessages.swift"
        self.kotlin_messages = self.decks_android / "SlidesMessages.kt"

    def decks_xml(self, folder="values"):
        return self.res / folder / "strings_decks.xml"

    def catalog_xml(self, folder="values"):
        return self.res / folder / "strings_deck_catalog.xml"


def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def exempt(line):
    stripped = line.strip()
    return stripped.startswith(("//", "*", "/*")) or "l10n-ok:" in line


# ---------------------------------------------------------------------------- iOS

def swift_literals(source, calls):
    """(key pattern, shown) for every `<call>("…")` literal; each \\(…) becomes a specifier slot."""
    found = []
    pattern = re.compile(r"\b(?:" + "|".join(map(re.escape, calls)) + r')\(\s*"')
    starts = [m.end() for m in pattern.finditer(source)]
    for line_start, line in _lines(source):
        if "// l10n-keys" in line:
            starts += [line_start + m.start() + 1 for m in re.finditer(r'"', line)][::2]
    for i in sorted(set(starts)):
        parts, shown = [], []
        broken = False
        while i < len(source) and source[i] != '"':
            if source[i] == "\\" and source[i + 1:i + 2] == "(":
                depth, i = 1, i + 2
                while depth and i < len(source):
                    depth += {"(": 1, ")": -1}.get(source[i], 0)
                    i += 1
                if depth:
                    broken = True
                    break
                parts.append(SPEC)
                shown.append("\\(…)")
            elif source[i] == "\\":
                if i + 1 >= len(source):
                    broken = True
                    break
                char = {"n": "\n", "t": "\t"}.get(source[i + 1], source[i + 1])
                parts.append(re.escape(char))
                shown.append(char)
                i += 2
            else:
                parts.append(re.escape(source[i]))
                shown.append(source[i])
                i += 1
        text = "".join(shown)
        if broken or i >= len(source):
            found.append((None, text))  # no closing quote: reported by check_ios, ignored elsewhere
        elif re.search(r"[A-Za-z]", text):
            found.append(("".join(parts), text))
    return found


def _lines(source):
    offset = 0
    for line in source.splitlines(keepends=True):
        yield offset, line
        offset += len(line)


def check_ios(paths, strings):
    problems = []
    for file in sorted(paths.decks_ios.rglob("*.swift")):
        source = file.read_text(encoding="utf-8")
        calls = KEY_CALLS + tuple(LOCALIZATION_PARAMETER.findall(source))
        rel = file.relative_to(paths.root)
        for pattern, shown in swift_literals(source, calls):
            if pattern is None:
                problems.append(f"iOS {rel}: unterminated string literal {shown!r}")
                continue
            keys = [key for key in strings if re.fullmatch(pattern, key)]
            if not keys:
                problems.append(f"iOS {rel}: {shown!r} is not in the catalog")
                continue
            for locale in LOCALES:
                if not any(office.ios_value(strings[key], locale) for key in keys):
                    problems.append(f"iOS {rel}: {shown!r} [{locale}] missing or not translated")
    return problems


def check_swift_strays(paths):
    """English in Decks Swift outside a localizing call: a word list, a label table, a hard-coded title."""
    problems = []
    # DeckModel's engine-call functions stay byte for byte, so its stale-form message stays English there; it is an
    # engine-messages.json `shown` entry, which SlidesMessages puts in the app language at display time.
    table = load(paths.engine_messages) if paths.engine_messages.exists() else {}
    boundary_shown = set(table.get("shown", []))
    for file in sorted(paths.decks_ios.rglob("*.swift")):
        rel = file.relative_to(paths.root)
        if file.relative_to(paths.decks_ios).as_posix() in ENGINE_BOUNDARY:
            continue  # the engine boundary: spec §1 keeps it unchanged
        model = file.relative_to(paths.decks_ios).as_posix() == "DeckModel.swift"
        source = file.read_text(encoding="utf-8")
        calls = KEY_CALLS + tuple(LOCALIZATION_PARAMETER.findall(source))
        call = re.compile(r"\b(?:" + "|".join(map(re.escape, calls)) + r')\(\s*"?$')
        for number, line in enumerate(source.splitlines(), 1):
            if exempt(line) or "// l10n-keys" in line:
                continue
            seen = set()
            for match in SWIFT_WORDS.finditer(line):
                seen.add(match.start())
                if call.search(line[:match.start()]) or call.search(line[:match.start() + 1]):
                    continue
                if model and match.group(1) in boundary_shown:
                    continue
                problems.append(f"stray {rel}:{number}: {match.group(1)!r}")
            for start, end, text in literals(line, swift=True):
                if start in seen:
                    continue
                prefix = line[:start]
                # A template with English ("Series \(n)") outside a localizing call, or a capitalised word on a branch of
                # `? :` or `??` (`paused ? "Play" : "Pause"`), which no call localizes.
                templated = "\\(" in line[start:end] and re.search(r"\b[A-Z][a-z]+\b", text) and not call.search(prefix)
                # A `switch a ? "Select" : tool` subject is compared with the cases, never shown.
                branch = re.search(r'(?:\?|"\s*:)\s*$', prefix) and re.match(r"[A-Z][a-z]", text) and \
                    not re.search(r"\bswitch\b[^{]*$", prefix)
                if templated or branch:
                    problems.append(f"stray {rel}:{number}: {line[start:end]!r}")
    return problems


# ---------------------------------------------------------------------------- Android

def check_android(paths):
    problems = []
    source = office.read_android(paths.decks_xml())
    for locale, folder in DIRS.items():
        path = paths.decks_xml(folder)
        values = office.read_android(path)
        raw = path.read_text(encoding="utf-8") if path.exists() else ""
        for name, english in source.items():
            label = f"Android {name} [{folder}]"
            value = values.get(name)
            if not value:
                problems.append(f"{label}: missing")
                continue
            defined = raw.count(f'name="{name}"')
            if defined != 1:
                problems.append(f"{label}: defined {defined} times")
            if isinstance(english, dict):
                problems += office.category_problems(label, value, locale)
            for category, text in office.forms(value).items():
                problems += office.spec_problems(f"{label}{'[' + category + ']' if category else ''}",
                                                 office.english_text(english), text, "android")
        for name in set(values) - set(source):
            problems.append(f"Android {name} [{folder}]: not in values/strings_decks.xml")
    return problems


def check_kotlin_strays(paths):
    problems = []
    for file in sorted(paths.decks_android.rglob("*.kt")):
        if file == paths.kotlin_ids:
            continue
        rel = file.relative_to(paths.root)
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            if exempt(line):
                continue
            for found in kotlin_strays(line, failures=file.relative_to(paths.decks_android).as_posix() not in ANDROID_ENGINE_BOUNDARY):
                problems.append(f"stray {rel}:{number}: {found[:70]!r}")
    return problems


def literals(line, swift=False):
    """(start, end, text) for each string literal on a Kotlin (or Swift) line, nested ones in a `${…}` (`\\(…)`) template
    too; each template is a space in the text."""
    found = []

    def string(i):
        start, text = i, []
        i += 1
        while i < len(line):
            char = line[i]
            if swift and line.startswith("\\(", i):
                i = code(i + 2, "(", ")")
                text.append(" ")
            elif char == "\\":
                text.append(line[i:i + 2])
                i += 2
            elif char == '"':
                found.append((start, i + 1, "".join(text)))
                return i + 1
            elif not swift and char == "$" and line[i + 1:i + 2] == "{":
                i = code(i + 2, "{", "}")
                text.append(" ")
            elif not swift and char == "$" and re.match(r"[A-Za-z_]", line[i + 1:i + 2]):
                i += re.match(r"\$[A-Za-z_]\w*", line[i:]).end()
                text.append(" ")
            else:
                text.append(char)
                i += 1
        found.append((start, len(line), "".join(text)))
        return i

    def code(i, opener=None, closer=None):
        depth = 0
        while i < len(line):
            char = line[i]
            if line.startswith('"""', i):
                end = line.find('"""', i + 3)
                i = len(line) if end < 0 else end + 3
            elif char == '"':
                i = string(i)
            elif char == "'" and not swift:
                match = re.match(r"'(?:\\.|[^\\'])*'", line[i:])
                i += match.end() if match else 1
            elif line.startswith("//", i):
                return len(line)
            elif closer and char == opener:
                depth += 1
                i += 1
            elif closer and char == closer:
                if depth == 0:
                    return i + 1
                depth -= 1
                i += 1
            else:
                i += 1
        return i

    code(0)
    return sorted(found)


def kotlin_strays(line, failures=True):
    """The shown English on one Kotlin line (see KOTLIN_SHOWN, KOTLIN_FAILURE when [failures], KOTLIN_BRANCH and KOTLIN_LIST)."""
    if exempt(line):
        return []
    out = []
    for start, end, text in literals(line):
        prefix = line[:start]
        shown = KOTLIN_SHOWN.search(prefix) or (failures and KOTLIN_FAILURE.search(prefix))
        if shown and re.search(r"[A-Za-z]{2,}", text):
            out.append(line[shown.start():end])
            continue
        branch = KOTLIN_BRANCH.search(prefix)
        # `when(if(a) "Select" else tool)`: a when subject is compared with the cases, never shown.
        if branch and re.match(r"[A-Z][a-z]", text) and not re.search(r"\bwhen ?\($", prefix[:branch.start()]):
            out.append(line[branch.start():end])
    for match in KOTLIN_LIST.finditer(line):
        prefix = line[:match.start()]
        if KOTLIN_MEMBERSHIP.search(prefix) and not KOTLIN_LOOP.search(prefix):
            continue
        out.append(match.group(0))
    return out


# ---------------------------------------------------------------------------- parity and glossary

def slides_keys(paths, strings):
    """The catalog keys the Slides Swift code uses (its literals and `// l10n-keys` lines)."""
    keys = set()
    for file in sorted(paths.decks_ios.rglob("*.swift")):
        source = file.read_text(encoding="utf-8")
        for pattern, _ in swift_literals(source, KEY_CALLS + tuple(LOCALIZATION_PARAMETER.findall(source))):
            if pattern is None:
                continue
            keys.update(key for key in strings if re.fullmatch(pattern, key))
    return keys


def ios_by_english(strings, only=None):
    """{normalized English: [key, …]} for the catalog's keys (`only` of them when given; a context key under its `en` word)."""
    out = {}
    for key, entry in strings.items():
        if only is not None and key not in only:
            continue
        english = office.ios_english(key, entry)
        if isinstance(english, str):
            out.setdefault(office.normalized(english, "ios"), []).append(key)
    return out


def check_parity(paths, strings):
    problems = []
    source = office.read_android(paths.decks_xml())
    by_english = ios_by_english(strings, slides_keys(paths, strings))
    values = {locale: office.read_android(paths.decks_xml(folder)) for locale, folder in DIRS.items()}
    for name, english in source.items():
        if isinstance(english, dict):
            continue
        keys = by_english.get(office.normalized(english, "android")) or \
            [key for key in [EXPLICIT_PAIRS.get(name)] if key in strings]
        if not keys:
            continue
        for locale in LOCALES:
            if (english, locale) in office.ALLOWED_DIFFERENCES or locale in PARITY_EXCEPTIONS.get(name, {}):
                continue
            android = office.comparable(values[locale].get(name), "android")
            ios = [office.comparable(office.ios_value(strings[key], locale), "ios") for key in keys]
            ios = [word for word in ios if word]
            if android and ios and android not in ios:
                problems.append(f"parity {name} [{locale}]: Android {android!r} vs iOS {ios[0]!r} ({keys[0]!r})")
    return problems


def check_glossary(paths, strings):
    # Only the names kept as they are ("Senko"): the glossary's terms are Word's words for Docs (de "Standard" is Word's
    # Normal style, PowerPoint's Normal view is "Normal").
    keep = load(paths.glossary).get("keep", [])
    problems = []
    texts = []
    for name, english in office.read_android(paths.decks_xml()).items():
        if isinstance(english, str):
            texts.append((f"Android {name}", english, {loc: office.read_android(paths.decks_xml(DIRS[loc])).get(name) for loc in LOCALES}))
    for label, english, values in texts:
        for word in keep:
            if re.search(r"(?<![\w.])" + re.escape(word) + r"(?![\w])", english):
                problems += [f"glossary {label} [{loc}]: keeps {word!r}, got {v!r}" for loc, v in values.items()
                             if isinstance(v, str) and v and word not in v]
    return problems


# ---------------------------------------------------------------------------- catalog-name table

def table_keys(table):
    """{key: {"en": English, locale: word}}: commands, groups, fields and galleries by English, options as option:<token>."""
    keys, problems = {}, []

    def add(key, english, words, where):
        entry = {"en": english, **{loc: words.get(loc) for loc in LOCALES}}
        if key in keys and keys[key] != entry:
            different = [loc for loc in ["en"] + LOCALES if keys[key].get(loc) != entry.get(loc)]
            problems.append(f"catalog {key!r}: {where} gives other words than before for {different}")
        keys.setdefault(key, entry)

    for row in table.get("commands", []):
        add(row["en"], row["en"], row, f"command {row['command']}")
    for section in CATALOG_SECTIONS:
        for name, words in table.get(section, {}).items():
            if section == "options":
                add("option:" + name, words.get("en", name), words, f"option {name}")
            else:
                add(name, name, words, f"{section} {name}")
    for section in GALLERY_SECTIONS:
        for name, words in table.get("galleries", {}).get(section, {}).items():
            # A context key ("Cut (transition)") carries its own English; the others are their English.
            add(name, words.get("en", name), words, f"gallery {section} {name}")
    return keys, problems


def catalog_needs(controls):
    """What controls.json asks the table for: (id, label) rows, groups, field labels and option tokens."""
    rows = [(c.get("id", ""), c.get("label", "")) for c in controls["controls"]]
    groups = sorted({c.get("group", "") for c in controls["controls"]} - {""})
    fields = sorted({f.get("label", "") for c in controls["controls"] for f in c.get("fields", [])} - {""})
    options = sorted({str(o) for c in controls["controls"] for f in c.get("fields", []) for o in f.get("options", []) or []
                      if not isinstance(o, (dict, list))} - {""})
    return rows, groups, fields, options


def check_catalog(paths):
    if not paths.names.exists():
        return [f"catalog: {paths.names.relative_to(paths.root)} is missing"]
    table, controls = load(paths.names), load(paths.controls)
    problems = []
    if table.get("upstream") != controls.get("upstream"):
        problems.append(f"catalog: upstream {table.get('upstream')!r} is not controls.json's {controls.get('upstream')!r}")
    rows, groups, fields, options = catalog_needs(controls)
    have = [(r.get("command"), r.get("en")) for r in table.get("commands", [])]
    if have != rows:
        missing, extra = [r for r in rows if r not in have], [r for r in have if r not in rows]
        problems.append(f"catalog: commands differ from controls.json (missing {missing[:5]}, extra {extra[:5]}, "
                        f"or out of order)")
    # The engine's per-effect options (the transition and animation forms' Options) are recorded by catalog-export and
    # catalog-apply as `effectOptions`; the forms show them as choice options, so the table must name them too.
    options = sorted(set(options) | set(table.get("effectOptions", [])))
    for section, wanted in (("groups", groups), ("fields", fields), ("options", options)):
        known = set(table.get(section, {}))
        if set(wanted) - known:
            problems.append(f"catalog: {section} missing {sorted(set(wanted) - known)[:8]}")
        if known - set(wanted):
            problems.append(f"catalog: {section} not in controls.json or the effect options {sorted(known - set(wanted))[:8]}")
    keys, conflicts = table_keys(table)
    problems += conflicts
    for key, entry in keys.items():
        for locale in LOCALES:
            word = entry.get(locale)
            if not isinstance(word, str) or not word.strip():
                problems.append(f"catalog {key!r} [{locale}]: missing")
            elif (word.count("%") != entry["en"].count("%")
                  or sorted(re.findall(r"%\S", word)) != sorted(re.findall(r"%\S", entry["en"]))):
                problems.append(f"catalog {key!r} [{locale}]: % signs differ from the English")
    for path, text in generated(paths, table).items():
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            problems.append(f"catalog: {path.relative_to(paths.root)} is out of date (run slides_strings.py catalog)")
    return problems


def slug(key, taken):
    base = re.sub(r"[^a-z0-9]+", "_", key.lower()).strip("_")[:48] or "x"
    name = "deck_cat_" + base
    if name in taken and taken[name] != key:
        name += "_" + hashlib.sha1(key.encode("utf-8")).hexdigest()[:6]
    taken[name] = key
    return name


def generated(paths, table):
    """{path: text} for every platform table generated from command-names.json."""
    keys, _ = table_keys(table)
    ordered = sorted(keys)
    taken, names = {}, {}
    for key in ordered:
        names[key] = slug(key, taken)
    ios = {"sourceLanguage": "en", "strings": {}, "version": "1.0"}
    for key in ordered:
        entry = keys[key]
        locs = {"en": {"stringUnit": {"state": "translated", "value": entry["en"]}}}
        for locale in LOCALES:
            if entry.get(locale):
                locs[locale] = {"stringUnit": {"state": "translated", "value": entry[locale]}}
        ios["strings"][key] = {"extractionState": "manual", "localizations": locs}
    out = {paths.ios_table: json.dumps(ios, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n"}

    def xml(locale):
        lines = ['<?xml version="1.0" encoding="utf-8"?>',
                 "<!-- Slides catalog names. Generated by scripts/office/slides_strings.py catalog from "
                 "src/shared/decks/ui/command-names.json; edit that file, not this one. -->",
                 "<resources>"]
        for key in ordered:
            word = keys[key]["en"] if locale is None else keys[key].get(locale)
            if not word:
                continue
            percent = ' formatted="false"' if "%" in keys[key]["en"] else ""
            lines.append(f'    <string name="{names[key]}"{percent}>{office.android_escape(word)}</string>')
        return "\n".join(lines + ["</resources>"]) + "\n"

    out[paths.catalog_xml()] = xml(None)
    for locale, folder in DIRS.items():
        out[paths.catalog_xml(folder)] = xml(locale)
    kotlin = ["// Generated by scripts/office/slides_strings.py catalog from src/shared/decks/ui/command-names.json;",
              "// edit that file, not this one.",
              "package com.usesenko.app.decks.office", "", "import com.usesenko.app.R", "",
              "/** The catalog-name table's keys (an English name, or option:<token>) to their strings. */",
              "internal object SlideCatalogNameIds {", "    val ids: Map<String, Int> = hashMapOf("]
    kotlin += [f"        {json.dumps(key, ensure_ascii=False).replace('$', chr(92) + '$')} to R.string.{names[key]},"
               for key in ordered]
    kotlin += ["    )", "}", ""]
    out[paths.kotlin_ids] = "\n".join(kotlin)
    return out


def catalog_generate(paths):
    table = load(paths.names)
    _, conflicts = table_keys(table)
    if conflicts:
        sys.exit("\n".join(conflicts))
    for path, text in generated(paths, table).items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path.relative_to(paths.root)}")


def upstream_galleries(controls):
    """The engine's gallery labels, read from the pinned DeckCraft checkout in Cargo's git cache (export only)."""
    home = Path(os.environ.get("CARGO_HOME", Path.home() / ".cargo"))
    rev = controls["upstream"][:7]
    roots = sorted(home.glob(f"git/checkouts/deckcraft-*/{rev}/crates"))
    if not roots:
        sys.exit(f"no DeckCraft checkout for {rev} under {home}/git/checkouts; build the engine once first")
    crates = roots[0]
    preset_file = crates / "geom/src/preset.rs"
    if not preset_file.exists():
        # The shape presets moved to craft-libs, which DeckCraft pins; Cargo.lock holds the revision.
        lock = (REPO / "src/shared/core/Cargo.lock").read_text(encoding="utf-8")
        libs = re.search(r"storytold/craft-libs\?rev=([0-9a-f]{7})", lock)
        found = sorted(home.glob(f"git/checkouts/craft-libs-*/{libs.group(1)}/crates/drawingml/src/preset/catalog.rs")) if libs else []
        if not found:
            sys.exit(f"no craft-libs checkout under {home}/git/checkouts; build the engine once first")
        preset_file = found[0]
    preset = preset_file.read_text(encoding="utf-8")
    anim = (crates / "model/src/anim.rs").read_text(encoding="utf-8")
    table = (crates / "model/src/table.rs").read_text(encoding="utf-8")
    # A label may hold escaped quotes ("\"Not Allowed\" Symbol"), and an entry may span lines (the "Shapes" path).
    shapes = [re.sub(r'\\(.)', r'\1', s) for s in re.findall(r'p!\(\s*"[^"]+",\s*"((?:[^"\\]|\\.)+)"', preset)]
    categories = re.findall(r'Category::\w+ => "([^"]+)"', preset)
    block = lambda name: anim.split(f"pub static {name}")[1].split("\n];")[0]  # noqa: E731
    transitions = re.findall(r'\("[^"]+", "([^"]+)", "([^"]+)", \d+, &\[([^\]]*)\]', block("TRANSITIONS"))
    animations = re.findall(r'\(\s*"[^"]+",\s*"([^"]+)",\s*AnimClass::\w+,\s*\d+,\s*\d+,\s*&\[([^\]]*)\]',
                            block("ANIMATIONS"))
    # Each effect's options (the Options field of the transition and animation forms) become option:<token> keys, ""
    # (Cut's plain option) too.
    effect_options = sorted({o for _, _, opts in transitions for o in re.findall(r'"([^"]*)"', opts)}
                            | {o for _, opts in animations for o in re.findall(r'"([^"]*)"', opts)})
    styles = re.findall(r'\("[a-z0-9]+", "([^"]+)"\)', table.split("pub fn table_styles")[1].split("\n}")[0])
    labels = []
    for base in styles:
        labels.append(base)
        labels += [f"{base} - Accent {a}" for a in range(1, 7)]
    head = re.findall(r'"(No Style, [^"]+)"', table)
    return {"shapes": shapes, "shapeCategories": categories, "transitions": [t[0] for t in transitions],
            "transitionCategories": sorted({t[1] for t in transitions}), "animations": [a[0] for a in animations],
            "tableStyles": head + labels, "effectOptions": effect_options}


def catalog_export(paths, out):
    controls = load(paths.controls)
    table = load(paths.names) if paths.names.exists() else {}
    rows, groups, fields, options = catalog_needs(controls)
    done = {(r["command"], r["en"]): r for r in table.get("commands", [])}
    batch = {"commands": [], "groups": {}, "fields": {}, "options": {}, "galleries": {}}

    def missing(words):
        return [loc for loc in LOCALES if not (words or {}).get(loc)]

    for command, english in rows:
        row = done.get((command, english), {})
        if missing(row):
            batch["commands"].append({"command": command, "en": english, **{loc: row.get(loc, "") for loc in LOCALES}})
    for section, wanted in (("groups", groups), ("fields", fields), ("options", options)):
        for name in wanted:
            words = table.get(section, {}).get(name, {})
            if missing(words):
                batch[section][name] = {**({"en": words.get("en", name)} if section == "options" else {}),
                                        **{loc: words.get(loc, "") for loc in LOCALES}}
    upstream = upstream_galleries(controls)
    effect_options = upstream.pop("effectOptions")
    batch["effectOptions"] = effect_options
    for name in effect_options:
        words = table.get("options", {}).get(name, {})
        if name not in batch["options"] and (missing(words) or not words.get("en")):
            batch["options"][name] = {"en": words.get("en", ""), **{loc: words.get(loc, "") for loc in LOCALES}}
    for section, names in upstream.items():
        for name in names:
            words = table.get("galleries", {}).get(section, {}).get(name, {})
            if missing(words):
                batch["galleries"].setdefault(section, {})[name] = {loc: words.get(loc, "") for loc in LOCALES}
    Path(out).write_text(json.dumps(batch, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    counts = {k: len(v) if not isinstance(v, dict) or k != "galleries" else sum(map(len, v.values()))
              for k, v in batch.items() if k != "effectOptions"}
    print(f"to translate -> {out}: {counts}")


def catalog_apply(paths, batch_path):
    controls = load(paths.controls)
    table = load(paths.names) if paths.names.exists() else {
        "_comment": "Slides catalog names (spec 2026-10-13 §6): every controls.json entry's label by id, its groups, "
                    "field labels and choice options, and the engine's gallery labels, in the app's 22 locales. "
                    "scripts/office/slides_strings.py catalog generates the platform tables from this file.",
        "upstream": controls["upstream"], "locales": LOCALES, "commands": [], "groups": {}, "fields": {}, "options": {},
        "galleries": {}}
    batch = load(batch_path)
    rows = {(r["command"], r["en"]): r for r in table["commands"]}
    for row in batch.get("commands", []):
        rows.setdefault((row["command"], row["en"]), {"command": row["command"], "en": row["en"]}).update(
            {loc: row[loc] for loc in LOCALES if row.get(loc)})
    order = [(c.get("id", ""), c.get("label", "")) for c in controls["controls"]]
    table["commands"] = [rows[key] for key in order if key in rows]
    for section in CATALOG_SECTIONS:
        for name, words in batch.get(section, {}).items():
            table.setdefault(section, {}).setdefault(name, {}).update({k: v for k, v in words.items() if v})
        table[section] = dict(sorted(table.setdefault(section, {}).items()))
    if "effectOptions" in batch:
        table["effectOptions"] = sorted(batch["effectOptions"])
    for section, entries in batch.get("galleries", {}).items():
        target = table["galleries"].setdefault(section, {})
        for name, words in entries.items():
            target.setdefault(name, {}).update({k: v for k, v in words.items() if v})
    paths.names.write_text(json.dumps(table, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"applied {batch_path} -> {paths.names.relative_to(paths.root)}")


# ---------------------------------------------------------------------------- engine-boundary messages

STALE_PREFIX = "stale_revision: "


def boundary_messages(paths):
    """{English: [where]} for every failure message the engine boundary throws (a `stale_revision: ` prefix dropped):
    iOS `Failure(message: …"…")` in ENGINE_BOUNDARY, Android failure messages (KOTLIN_FAILURE) in ANDROID_ENGINE_BOUNDARY."""
    found = {}

    def add(text, where):
        found.setdefault(text.removeprefix(STALE_PREFIX), []).append(where)

    for rel in ENGINE_BOUNDARY:
        file = paths.decks_ios / rel
        if file.exists():
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                for match in re.finditer(r'Failure\(message:[^"\n]*"((?:[^"\\]|\\.)*)"', line):
                    add(match.group(1), f"iOS {rel}:{number}")
    for name in ANDROID_ENGINE_BOUNDARY:
        file = paths.decks_android / name
        if file.exists():
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                for start, end, text in literals(line):
                    if KOTLIN_FAILURE.search(line[:start]) and re.search(r"[A-Za-z]{2,}", text):
                        add(line[start + 1:end - 1], f"Android {name}:{number}")
    return found


def check_engine_messages(paths):
    """engine-messages.json lists every boundary message, as `shown` or `modelOnly`, and nothing else; both SlidesMessages
    lookups hold exactly `shown` (Swift: `"X": "X", // l10n-keys`, its catalog words checked by section 1; Kotlin:
    `"X" to R.string.name`, its locales and parity by sections 3 and 5)."""
    table = load(paths.engine_messages) if paths.engine_messages.exists() else {}
    shown, model = table.get("shown", []), table.get("modelOnly", [])
    problems = []
    thrown = boundary_messages(paths)
    for text, where in sorted(thrown.items()):
        if text not in shown and text not in model:
            problems.append(f"engine message {text!r} ({where[0]}) is not in engine-messages.json (shown or modelOnly)")
    for text in shown + model:
        if text not in thrown:
            problems.append(f"engine-messages.json lists {text!r}, which no boundary file throws")
    swift = paths.swift_messages.read_text(encoding="utf-8") if paths.swift_messages.exists() else ""
    pairs = re.findall(r'^\s*"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)", // l10n-keys$', swift, re.M)
    problems += [f"SlidesMessages.swift: {a!r} maps to another key {b!r}" for a, b in pairs if a != b]
    kotlin = paths.kotlin_messages.read_text(encoding="utf-8") if paths.kotlin_messages.exists() else ""
    for platform, have in (("SlidesMessages.swift", [a for a, _ in pairs]),
                           ("SlidesMessages.kt", re.findall(r'^\s*"((?:[^"\\]|\\.)*)" to R\.string\.\w+,$', kotlin, re.M))):
        missing, extra = sorted(set(shown) - set(have)), sorted(set(have) - set(shown))
        if missing or extra:
            problems.append(f"{platform}: not engine-messages.json's shown list (missing {missing[:5]}, extra {extra[:5]})")
    return problems


# ---------------------------------------------------------------------------- Android fill

def android_fill(paths, batch_path):
    """Writes each missing deck_* word: the iOS catalog's word for the same English, else the batch's {english: {locale: …}}."""
    strings = load(paths.catalog)["strings"]
    by_english = ios_by_english(strings, slides_keys(paths, strings))
    batch = load(batch_path) if batch_path else {}
    source = office.read_android(paths.decks_xml())
    unresolved = []
    for locale, folder in DIRS.items():
        path = paths.decks_xml(folder)
        text = path.read_text(encoding="utf-8")
        lines = []
        for name, english in source.items():
            if f'name="{name}"' in text or isinstance(english, dict):
                continue
            keys = by_english.get(office.normalized(english, "android")) or \
                [key for key in [EXPLICIT_PAIRS.get(name)] if key in strings]
            word = next((office.ios_value(strings[k], locale) for k in keys if isinstance(office.ios_value(strings[k], locale), str)), None)
            if word is not None:
                word = _android_specifiers(word)
            else:
                word = (batch.get(english) or {}).get(locale)
            if not word:
                unresolved.append(f"{name} [{folder}]")
                continue
            lines.append(f'    <string name="{name}">{office.android_escape(word)}</string>')
        if lines:
            text = text.replace("</resources>", "\n".join(lines) + "\n</resources>")
            path.write_text(text, encoding="utf-8")
        print(folder, len(lines))
    if unresolved:
        sys.exit("no word for: " + ", ".join(unresolved[:20]))


def _android_specifiers(text):
    count = [0]

    def number(match):
        count[0] += 1
        return f"%{count[0]}$s" if match.group(0) == "%@" else f"%{count[0]}$d"
    return re.sub(r"%@|%lld|%ld|%d", number, text)


# ---------------------------------------------------------------------------- main

def check(paths):
    strings = load(paths.catalog)["strings"]
    sections = [
        ("1. iOS keys", check_ios(paths, strings)),
        ("2. iOS stray literals", check_swift_strays(paths)),
        ("3. Android locales", check_android(paths)),
        ("4. Android stray literals", check_kotlin_strays(paths)),
        ("5. parity", check_parity(paths, strings)),
        ("6. glossary", check_glossary(paths, strings)),
        ("7. catalog names", check_catalog(paths)),
        ("8. engine messages", check_engine_messages(paths)),
    ]
    total = 0
    for title, problems in sections:
        print(f"{title}: {len(problems)} problem(s)")
        for problem in problems[:300]:
            print("  FAIL " + problem)
        total += len(problems)
    print(f"\nSlides strings: {total} problem(s).")
    return 1 if total else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=REPO)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("check")
    fill = commands.add_parser("android-fill")
    fill.add_argument("--batch", type=Path)
    commands.add_parser("catalog-export").add_argument("out", type=Path)
    commands.add_parser("catalog-apply").add_argument("batch", type=Path)
    commands.add_parser("catalog")
    args = parser.parse_args()
    paths = Paths(args.root.resolve())
    if args.command == "check":
        return check(paths)
    if args.command == "android-fill":
        android_fill(paths, args.batch)
    elif args.command == "catalog-export":
        catalog_export(paths, args.out)
    elif args.command == "catalog-apply":
        catalog_apply(paths, args.batch)
    elif args.command == "catalog":
        catalog_generate(paths)
    return 0


if __name__ == "__main__":
    sys.exit(main())
