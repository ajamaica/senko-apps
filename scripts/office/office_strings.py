#!/usr/bin/env python3
"""Senko Docs (Office) and Images strings on both platforms: extract, export, apply and check.

    office_strings.py ios-keys <derived-data-dir>        # writes scripts/office/ios-office-keys.json from Office .stringsdata
    office_strings.py export <out-dir>                   # source-ios.json {key: english}, source-android.json {name: english}, missing only
    office_strings.py android-apply <values-dir> <batch.json>   # writes/updates values-xx/strings_office.xml in source order, plurals included
    office_strings.py ios-batch <out.json> [--catalog F] # the Office entries of a catalog as one add_localization.py batch
    office_strings.py check                              # exits non-zero on any problem, for every source below
    office_strings.py android-effects                    # Videos: effects.json strings into strings_videos.xml + VideoEffectStrings.kt
    office_strings.py android-history                    # Videos: history-labels.json into strings_videos.xml + VideoHistoryLabelTable.kt

`--root DIR` (before the command) runs against another checkout; the tests use it.
`--source images` (before the command) runs the same commands for the Photos (Images) editor instead of
Office: its iOS keys are src/ios/Images/** plus the shared UI JSON (tools, blend modes, command and history labels)
and the keys the compiler cannot extract (ios-images-keys.json), its Android strings are
values*/images_strings.xml. `check` always covers both sources, so a missing locale in either fails it.
`--source code` is Senko Code (src/ios/Code, values*/code_strings.xml), in every locale; `check` also fails on a
`sparkles` / `AutoAwesome` symbol in its sources (Senko features use the ember Senko mark).

iOS keys live in the app's one src/ios/Localizable.xcstrings (plan ruling 2) and are
added with scripts/add_localization.py. Android strings live in
values-<locale>/strings_office.xml (ruling 3). Batches are JSON objects whose values
are either a string or, for a plural, {"one": "…", "other": "…"} with the locale's
CLDR categories.

After a rebase that conflicts on Localizable.xcstrings, save this branch's Office
entries, take main's catalog and add them back:

    git show <branch-side>:src/ios/Localizable.xcstrings > "$TMPDIR/ours.xcstrings"
    python3 scripts/office/office_strings.py ios-batch "$TMPDIR/office-ios.json" --catalog "$TMPDIR/ours.xcstrings"
    git checkout --theirs src/ios/Localizable.xcstrings     # (main's side; "--ours" during a rebase)
    python3 scripts/add_localization.py "$TMPDIR/office-ios.json"
    python3 scripts/office/office_strings.py check
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

REPO = Path(__file__).resolve().parents[2]

# Plan ruling 1: the app's 22 locales (English is the source).
IOS_LOCALES = ["ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi",
               "zh-Hans", "zh-Hant"]
ANDROID_DIRS = {"ar": "values-ar", "de": "values-de", "es": "values-es", "fil": "values-fil", "fr": "values-fr", "hi": "values-hi", "id": "values-in", "it": "values-it",
                "ja": "values-ja", "ko": "values-ko", "ms": "values-ms", "nl": "values-nl", "pl": "values-pl", "pt-BR": "values-pt-rBR",
                "ro": "values-ro", "ru": "values-ru", "th": "values-th", "tr": "values-tr", "uk": "values-uk", "vi": "values-vi", "zh-Hans": "values-zh",
                "zh-Hant": "values-zh-rTW"}

# CLDR plural categories each locale must give (iOS and Android alike).
CATEGORIES = {
    **{loc: ("other",) for loc in ("ja", "ko", "zh-Hans", "zh-Hant", "th", "id", "ms", "vi")},
    **{loc: ("one", "other") for loc in ("de", "tr", "fil", "hi", "nl")},
    **{loc: ("one", "many", "other") for loc in ("fr", "es", "it", "pt-BR")},
    "ro": ("one", "few", "other"),
    "ar": ("zero", "one", "two", "few", "many", "other"),
    **{loc: ("one", "few", "many", "other") for loc in ("ru", "pl", "uk")},
    "en": ("one", "other"),
}

# Non-Office files whose strings belong to Office (the Office tile, the document
# card and the Documents permission), with the Office keys each one holds; None
# takes every key of the file. The rest of those files is the app's, not Office's.
EXTRA_IOS_SOURCES = {
    "src/ios/Views/SenkoHome.swift": ("Office", "Write and edit documents"),
    "src/ios/Views/Chat/RichBlocks/DocumentCardView.swift": None,
    "src/ios/Agent/Offload/OffloadPermissionManager.swift": (),
    "src/ios/Views/Settings/OffloadPermissionSettingsView.swift": (),
}

# Keys looked up at run time from a non-literal (LocalizedStringKey(command.description) in
# OffloadPermissionSettingsView), which the compiler cannot extract.
DYNAMIC_IOS_KEYS = ("Create and edit documents in your Documents folder",)

# Same English on both platforms, deliberately different translations: {(english, locale): reason}.
ALLOWED_DIFFERENCES: dict = {
    # Sheets' PDF paper size (US Letter) against Docs' letter template on iOS.
    **{("Letter", loc): "a paper size on Android's Sheets, a template on iOS's Docs" for loc in IOS_LOCALES},
}

# "Home (Format tab)": a key whose English needs telling apart from the same word elsewhere in the app.
CONTEXT_KEY = re.compile(r"^(.+) \((.+)\)$")

# English that ends in parentheses but is no context key: these, and every warning summary of
# src/shared/sheets/warnings.md ("Formulas (saved as their values)").
ENGLISH_WITH_PARENTHESES = ("Title (leave empty for none)", "X (px)", "Y (px)", "Move X (px)", "Move Y (px)",
                            "Width (%)", "Height (%)", "Angle (°)")
WARNING_ROW = re.compile(r"^\| `[a-z_]+` \| \w+ \| ([^|]*?) \|")

# iOS keys the whole app shares (menus, toolbars, Slides) that Sheets also shows: they keep the
# app's existing iOS word where Android's Sheets chose another.
IOS_APP_WORDS = {
    "Apply": ("ms",), "Ask Senko": ("fil", "ja", "tr", "zh-Hans", "zh-Hant"), "Back": ("th",),
    "Delete Presentation?": ("ko", "th", "tr"), "Export": ("ja", "ru", "tr", "zh-Hant"),
    "Move Down": ("es", "fil", "id", "pl", "ru", "th", "tr", "zh-Hant"),
    "Move Up": ("es", "fil", "id", "pl", "ru", "th", "tr", "zh-Hant"), "Paste": ("zh-Hant",),
}
ALLOWED_DIFFERENCES.update({(english, loc): "the app's shared iOS word" for english, locs in IOS_APP_WORDS.items()
                            for loc in locs})
# Android's Production tab has said "Görseller" since before Photos; iOS's app-wide "Images" key says "Görüntüler".
ALLOWED_DIFFERENCES[("Images", "tr")] = "Android's existing Production tab title (main), kept as shipped"

# Android strings that live in a checked file but belong to another surface (the Home tiles in
# strings_videos.xml): translated with it, but not held to the iOS key of the same English.
PARITY_EXEMPT_PREFIXES = ("home_",)

IOS_SPEC = re.compile(r"%(?:(\d+)\$)?(lld|llu|ld|lu|d|u|@|f)")
ANDROID_SPEC = re.compile(r"%(?:(\d+)\$)?([dsf])")
KINDS = {"lld": "int", "llu": "int", "ld": "int", "lu": "int", "d": "int", "u": "int", "@": "str", "s": "str",
         "f": "float"}

SWIFT_LITERAL = re.compile(
    r'(accessibilityLabel = "|title: "|AttributedString\("|UIAction\(title: "|\.accessibilityValue = "|'
    r'discoverabilityTitle = ")(?!")')
KOTLIN_LITERAL = re.compile(r'(Text\("|contentDescription = "|label = ")[A-Za-z]')


# What differs between the sources: the key list, the Android file name and the header written into it.
SOURCES = {
    "office": {"keys": "scripts/office/ios-office-keys.json", "xml": "strings_office.xml",
               "header": "Senko Docs (Office). Generated by scripts/office/office_strings.py android-apply; "
                         "edit the batch, not this file."},
    "images": {"keys": "scripts/office/ios-images-keys.json", "xml": "images_strings.xml",
               "header": "Senko Images (Photos). Generated by scripts/office/office_strings.py (source images) "
                         "android-apply; edit the batch, not this file."},
    # The editor kit Photos and Videos share (iOS src/ios/Views/EditorKit, Android com.usesenko.app.ui.editor).
    "editor": {"keys": "scripts/office/ios-editor-keys.json", "xml": "strings_editor.xml",
               "header": "The shared editor kit (com.usesenko.app.ui.editor): Photos and Videos. Checked by "
                         "scripts/office/office_strings.py (source editor)."},
    # The Videos editor (iOS src/ios/Videos, Android com.usesenko.app.videos).
    "videos": {"keys": "scripts/office/ios-videos-keys.json", "xml": "strings_videos.xml",
               "header": "Senko Videos. Checked by scripts/office/office_strings.py (source videos); "
                         "android-apply writes the locale files."},
    # Senko Code (iOS src/ios/Code, Android com.usesenko.app.code), in every locale since Phase 2 Task 12.
    # `localesRequired: False` would report missing locales as owed instead of failing `check` (for a source that is
    # still English only).
    "code": {"keys": "scripts/office/ios-code-keys.json", "xml": "code_strings.xml",
             "header": "Senko Code. Checked by scripts/office/office_strings.py (source code); "
                       "android-apply writes the locale files.",
             "localesRequired": True},
}

# Code keys that live outside src/ios/Code: Home's Production detail with Code in it, and the Production mode title
# (looked up through AppLocalized, which the compiler does not extract). The app's name is its own context key, "Code
# (app name)", kept as "Code" in every language; the plain "Code" key is the Browser's launcher category, translated.
CODE_EXTRA_IOS_SOURCES = {"src/ios/Views/SenkoHome.swift": ("Videos, images, code, and terminal",)}
DYNAMIC_CODE_KEYS = ("Code (app name)",)

# Images keys the compiler cannot extract (looked up at run time from a non-literal), besides the shared UI JSON.
DYNAMIC_IMAGES_KEYS = (
    "Rotate 90° Clockwise", "Rotate 90° Counterclockwise", "Rotate 180°", "Flip Horizontal", "Flip Vertical",
    "Invert Colors", "Width and height must be 1–16384 pixels.",
    "Pass Through",  # a group's blend mode (not in blend-modes.json, which lists the settable modes)
    # The Add menu's entries (ImagesAddMenu) and the no-tool pane's tiles (ImagesNoToolPane) hold plain String keys.
    "Empty layer", "Add layer", "Add group", "Photos", "Files",
)
IMAGES_UI_JSON = "src/shared/images/ui"
# Editor kit keys the compiler cannot extract: EditorHeaderRules.saveStateText returns them as plain Strings.
DYNAMIC_EDITOR_KEYS = ("Saved", "Editing…", "Not saved")
# The hardware-keyboard table: ImagesKeyCommands.swift localizes each listed `title` by name (a discoverability title).
IMAGES_SHORTCUTS_JSON = "src/shared/images/shortcuts/cases.json"
# Titles of the shared UI JSON that the iOS views look up under a context key (the app's plain key means
# something else in some locales); see ImagesBlendMode.displayTitle.
IMAGES_CONTEXT_TITLES = {"Normal": "Normal (blend mode)", "Light": "Light (light source)",
                         "Temperature": "Temperature (color)", "Highlight": "Highlight (tonal range)",
                         "Fit": "Fit (zoom to fit)"}


class Paths:
    def __init__(self, root: Path, source: str = "office"):
        self.root = root
        self.source = source
        self.catalog = root / "src/ios/Localizable.xcstrings"
        self.glossary = root / "scripts/office/glossary.json"
        self.warnings = root / "src/shared/sheets/warnings.md"
        self.res = root / "src/android/app/src/main/res"
        self.ios_office = root / "src/ios/Office"
        self.ios_images = root / "src/ios/Images"
        self.ios_editor = root / "src/ios/Views/EditorKit"
        self.ios_videos = root / "src/ios/Videos"
        self.ios_code = root / "src/ios/Code"
        self.android_videos = root / "src/android/app/src/main/java/com/usesenko/app/videos"
        self.android_office = root / "src/android/app/src/main/java/com/usesenko/app/office"

    @property
    def keys(self):
        return self.root / SOURCES[self.source]["keys"]

    @property
    def locales_required(self):
        """False while a source is English only (its translation task is still to come)."""
        return SOURCES[self.source].get("localesRequired", True)

    @property
    def source_xml(self):
        return self.res / "values" / SOURCES[self.source]["xml"]

    def locale_xml(self, locale):
        return self.res / ANDROID_DIRS[locale] / SOURCES[self.source]["xml"]

    def for_source(self, source):
        return Paths(self.root, source)


# ---------------------------------------------------------------------------- reading

def ios_unit(localization):
    unit = localization.get("stringUnit") if isinstance(localization, dict) else None
    if not unit or not unit.get("value") or unit.get("state") not in ("translated", None):
        return None
    return unit["value"]


def ios_value(entry, locale):
    """A locale's value: a string, a {category: text} plural, or None when missing."""
    localization = (entry or {}).get("localizations", {}).get(locale)
    if localization is None:
        return None
    plural = localization.get("variations", {}).get("plural")
    if plural is not None:
        forms = {category: ios_unit(form) for category, form in plural.items()}
        return forms if all(forms.values()) else {c: v for c, v in forms.items() if v}
    return ios_unit(localization)


def ios_english(key, entry):
    return ios_value(entry, "en") or key


def android_unescape(text):
    text = text or ""
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        text = text[1:-1]
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), text)


def android_escape(text):
    text = text.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t")
    text = text.replace("'", "\\'").replace('"', '\\"')
    text = text.replace("&", "&amp;").replace("<", "&lt;")
    if text.startswith(("@", "?")):
        text = "\\" + text
    # Android trims a value's outer whitespace unless it is quoted (a list separator such as ", ").
    if text != text.strip():
        text = '"' + text + '"'
    return text


def read_android(path: Path):
    """{name: text or {quantity: text}} in file order, unescaped."""
    if not path.exists():
        return {}
    return read_android_text(path.read_text(encoding="utf-8"))


def read_android_text(text):
    """read_android of a file's text."""
    values = {}
    for element in ET.fromstring(text.encode("utf-8")):
        name = element.get("name")
        if not name or element.get("translatable") == "false":
            continue
        if element.tag == "string":
            values[name] = android_unescape("".join(element.itertext()))
        elif element.tag == "plurals":
            values[name] = {item.get("quantity"): android_unescape("".join(item.itertext())) for item in element}
    return values


def write_android(path: Path, source: dict, values: dict, header: str = SOURCES["office"]["header"]):
    lines = ['<?xml version="1.0" encoding="utf-8"?>',
             f"<!-- {header} -->",
             "<resources>"]
    for name in source:
        if name not in values:
            continue
        value = values[name]
        if isinstance(value, dict):
            lines.append(f'    <plurals name="{name}">')
            order = [c for c in ("zero", "one", "two", "few", "many", "other") if c in value]
            lines += [f'        <item quantity="{c}">{android_escape(value[c])}</item>' for c in order]
            lines.append("    </plurals>")
        else:
            # A literal "%" in a string with no argument is no format string: lint's StringFormatInvalid
            # flags "1% and 1000%" unless the string says so.
            plain = "%" in value and not ANDROID_SPEC.search(value.replace("%%", ""))
            attribute = ' formatted="false"' if plain else ""
            lines.append(f'    <string name="{name}"{attribute}>{android_escape(value)}</string>')
    lines.append("</resources>")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


# ---------------------------------------------------------------------------- specifiers

def specs(text, platform):
    """[(argument number, kind)] with unnumbered arguments counted in order."""
    pattern = IOS_SPEC if platform == "ios" else ANDROID_SPEC
    out, position = [], 0
    for match in pattern.finditer(text.replace("%%", "")):
        position += 1
        number = int(match.group(1)) if match.group(1) else position
        out.append((number, KINDS[match.group(2)], bool(match.group(1))))
    return out


def normalized(text, platform):
    """Specifiers as %n (their argument number), so iOS and Android text compare."""
    pattern = IOS_SPEC if platform == "ios" else ANDROID_SPEC
    position = 0

    def repl(match):
        nonlocal position
        position += 1
        return f"%{match.group(1) or position}"
    return pattern.sub(repl, text)


# Plural categories that name exactly one number, where a locale writes the count as a word
# ("ملف واحد", "ملفان", "لا ملفات") instead of the digit. A single-specifier plural may omit
# its specifier in these categories only.
WORD_CATEGORIES = {"ar": ("zero", "one", "two")}


def word_form(locale, category, english, value, platform):
    """True when this plural category may spell its count as a word and does."""
    return (category in WORD_CATEGORIES.get(locale, ())
            and len(specs(english, platform)) == 1 and not specs(value, platform))


def spec_problems(label, english, value, platform):
    """Count and kind must match the English; a reordering needs numbered specifiers."""
    want, got = specs(english, platform), specs(value, platform)
    want_set = sorted((n, k) for n, k, _ in want)
    got_set = sorted((n, k) for n, k, _ in got)
    if want_set != got_set:
        return [f"{label}: specifiers {[s for s in want]} became {[s for s in got]}"]
    if platform == "android" and any(numbered for *_, numbered in want) and not all(n for *_, n in got):
        return [f"{label}: numbered specifiers became unnumbered"]
    if [k for _, k, _ in want] != [k for _, k, _ in got] and not all(n for *_, n in got):
        return [f"{label}: specifiers reordered without numbers"]
    return []


def forms(value):
    return value if isinstance(value, dict) else {"": value}


def english_text(value):
    return value.get("other", "") if isinstance(value, dict) else value


# ---------------------------------------------------------------------------- check

def english_with_parentheses(paths: Paths):
    """Keys that look like context keys but are plain English (see ENGLISH_WITH_PARENTHESES)."""
    plain = set(ENGLISH_WITH_PARENTHESES)
    if paths.warnings.exists():
        for line in paths.warnings.read_text(encoding="utf-8").splitlines():
            row = WARNING_ROW.match(line)
            if row:
                plain.add(row.group(1).strip())
    return plain


def check_ios(paths: Paths, keys, strings, owed=None):
    """The catalog's problems; with `owed` (a list), a missing locale goes there instead (localesRequired False)."""
    problems = []
    plain = english_with_parentheses(paths)
    for key in keys:
        entry = strings.get(key)
        if entry is None:
            problems.append(f"iOS {key!r}: not in the catalog")
            continue
        english = ios_english(key, entry)
        # A context key ("Home (Format tab)") shows its `en` value, which must be the word alone:
        # without it English users would see the suffix.
        # Videos' parentheses are English ("Vectorscope (YUV)", "Decay time (RT60)") except its listed context keys.
        if paths.source == "videos":
            context = (CONTEXT_KEY.match(key) if key in VIDEOS_ALL_CONTEXT_KEYS or key.endswith(VIDEOS_FOLDER_SUFFIX)
                       else None)
            if key in VIDEOS_CONTEXT_KEYS:
                problems.append(f"iOS {key!r}: Videos looks this word up as {VIDEOS_CONTEXT_KEYS[key]!r}")
        else:
            context = CONTEXT_KEY.match(key) if key not in plain else None
        if context and (not isinstance(ios_value(entry, "en"), str)
                        or ios_value(entry, "en").endswith(f"({context.group(2)})")):
            problems.append(f"iOS {key!r}: a context key needs its English without the suffix "
                            f"({context.group(1)!r}) as its en value")
        plural = isinstance(english, dict)
        if plural and len(specs(english["other"], "ios")) != 1:
            problems.append(f"iOS {key!r}: a plural must have exactly one specifier")
        for locale in IOS_LOCALES:
            value = ios_value(entry, locale)
            label = f"iOS {key!r} [{locale}]"
            if not value:
                (problems if owed is None else owed).append(f"{label}: missing")
                continue
            if plural or isinstance(value, dict):
                problems += category_problems(label, value, locale)
            for category, text in forms(value).items():
                if word_form(locale, category, english_text(english), text, "ios"):
                    continue
                problems += spec_problems(f"{label}{'[' + category + ']' if category else ''}",
                                          english_text(english), text, "ios")
    return problems


def category_problems(label, value, locale):
    if not isinstance(value, dict):
        return [f"{label}: the English is a plural but this locale is not"]
    want, got = set(CATEGORIES[locale]), set(value)
    out = []
    if want - got:
        out.append(f"{label}: plural misses {sorted(want - got)}")
    if got - want:
        out.append(f"{label}: plural has categories {locale} does not use: {sorted(got - want)}")
    return out


def check_android(paths: Paths, source, owed=None):
    problems = []
    xml = SOURCES[paths.source]["xml"]
    for locale in IOS_LOCALES:
        path = paths.locale_xml(locale)
        values = read_android(path)
        for name, english in source.items():
            label = f"Android {name} [{ANDROID_DIRS[locale]}]"
            value = values.get(name)
            if not value:
                (problems if owed is None else owed).append(f"{label}: missing")
                continue
            if isinstance(english, dict):
                problems += category_problems(label, value, locale)
            elif isinstance(value, dict):
                problems.append(f"{label}: plural where the English is a string")
                continue
            for category, text in forms(value).items():
                if word_form(locale, category, english_text(english), text, "android"):
                    continue
                problems += spec_problems(f"{label}{'[' + category + ']' if category else ''}",
                                          english_text(english), text, "android")
        for name in set(values) - set(source):
            problems.append(f"Android {name} [{ANDROID_DIRS[locale]}]: not in values/{xml}")
    return problems


def comparable(value, platform):
    if isinstance(value, dict):
        return {c: normalized(t, platform) for c, t in value.items()}
    return normalized(value, platform) if value else value


def check_parity(keys, strings, source, android_values):
    problems = []
    by_english = {}
    for name, english in source.items():
        if name.startswith(PARITY_EXEMPT_PREFIXES):
            continue
        by_english.setdefault(normalized(english_text(english), "android"), []).append(name)
    for key in keys:
        entry = strings.get(key)
        if entry is None:
            continue
        english = normalized(english_text(ios_english(key, entry)), "ios")
        names = by_english.get(english, [])
        for name in names:
            for locale in IOS_LOCALES:
                if (english, locale) in ALLOWED_DIFFERENCES:
                    continue
                ios = comparable(ios_value(entry, locale), "ios")
                android = comparable(android_values[locale].get(name), "android")
                # A plural whose every form is iOS's one string (a count only some locales inflect) matches it.
                if isinstance(android, dict) and isinstance(ios, str) and set(android.values()) == {ios}:
                    continue
                # English Android words in more than one way by context (Series "Columns", PivotTable
                # "Columns"): iOS's context key matches one of them.
                if any(ios == comparable(android_values[locale].get(other), "android") for other in names):
                    continue
                if ios and android and ios != android:
                    problems.append(f"parity {key!r} / {name} [{locale}]: iOS {ios!r} vs Android {android!r}")
    return problems


def check_literals(paths: Paths):
    problems = []
    targets = [(paths.ios_office, "*.swift", SWIFT_LITERAL, "Core"),
               (paths.android_office, "*.kt", KOTLIN_LITERAL, "core")]
    for base, pattern, regex, skip in targets:
        if not base.exists():
            continue
        for path in sorted(base.rglob(pattern)):
            if skip in path.relative_to(base).parts:
                continue
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith(("//", "*", "/*")) or "// l10n-ok:" in line:
                    continue
                if regex.search(line):
                    problems.append(f"literal {path.relative_to(paths.root)}:{number}: {stripped[:100]}")
    return problems


# The Images editor's literals: a Swift string literal given to a SwiftUI text API must be a catalog key (it is
# looked up as a LocalizedStringKey, and one that is not in the catalog shows English everywhere), a registry
# title must not reach Text/Label as a plain String, and Kotlin's must be resources.
IMAGES_SWIFT_CALLS = ("Text", "Label", "Button", "Menu", "Toggle", "TextField", "Picker", "ColorPicker",
                      "accessibilityLabel", "accessibilityHint", "accessibilityValue", "navigationTitle", "alert",
                      "sectionLabel", "section", "hint", "row", "command", "action", "operation", "field",
                      "coordinate", "number", "banner", "menuLabel", "LocalizedStringKey", "localized")
IMAGES_SWIFT_LITERAL = re.compile(r'\b(?:' + "|".join(IMAGES_SWIFT_CALLS) + r')\(\s*"((?:[^"\\]|\\.)*)"')
# `Text(tool.title)`: a String property shown as is. Registry titles are English keys and need LocalizedStringKey.
IMAGES_SWIFT_STRING_TITLE = re.compile(r'\b(?:Text|Label)\(\s*[a-z]\w*\.title\b')
IMAGES_KOTLIN_LITERAL = re.compile(
    r'(Text\("|contentDescription = "|label = "|\bIcon\([^()]*(?:\([^()]*\))?[^()]*,\s*"|'
    r'(?:Images|Editor)ButtonLabel\([^()]*(?:\([^()]*\))?[^()]*,\s*"|(?:Images|Editor)TextAction\(\s*"|model\.error\(")[A-Za-z]')
SWIFT_INTERPOLATION = re.compile(r'\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)')
CATALOG_SPEC = r'%(?:\d+\$)?(?:lld|llu|ld|lu|d|u|@|f|\.\d+f)'
# Literals outside the P1 editor (the library list and its New image sheet), left for their own pass:
# {path relative to the repo: literals allowed there}.
IMAGES_LITERAL_ALLOWLIST = {
    "src/android/app/src/main/java/com/usesenko/app/images/ui/ImagesScreen.kt": {
        "New Image", "Import from Photos…", "Import from Files…", "Images", "From Photos", "From Files", "No Images Yet",
        "Create a canvas or import a photo, layered Photoshop file, or PhotoCraft project. Keep your layers, masks, and text editable.",
        "Import Image", "New image", "Cancel", "Create", "Enter whole pixel dimensions.", "Image name", "Width", "Height",
        "Rename", "Delete", "Project title", "Delete “${item.title}” from this device? This cannot be undone.", "Confirm $action",
    },
    # The library row shows the project's own (user-typed) name.
    "src/ios/Images/UI/ImagesLibraryView.swift": {"project.title"},
}
# Unit suffixes are the same in every locale.
IMAGES_LITERAL_UNITS = {"px", "pt", "%", "°"}


def swift_key_pattern(literal):
    """The catalog key a Swift literal looks up, as a regex: each interpolation is one format specifier."""
    parts = SWIFT_INTERPOLATION.split(literal)
    text = [re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), part) for part in parts]
    return re.compile(CATALOG_SPEC.join(re.escape(part) for part in text))


def check_images_literals(paths: Paths, strings):
    """Images' stray literals; the editor source runs the same scan over the shared editor kit."""
    problems = []
    keys = list(strings)
    if paths.source == "editor":
        ios = paths.ios_editor
        android = paths.root / "src/android/app/src/main/java/com/usesenko/app/ui/editor"
    elif paths.source == "code":
        ios = paths.ios_code / "UI"
        android = paths.root / "src/android/app/src/main/java/com/usesenko/app/code/ui"
    else:
        ios = paths.ios_images / "UI"
        android = paths.root / "src/android/app/src/main/java/com/usesenko/app/images/ui"
    for base, pattern, swift in ((ios, "*.swift", True), (android, "*.kt", False)):
        if not base.exists():
            continue
        for path in sorted(base.glob(pattern)):
            relative = str(path.relative_to(paths.root))
            allowed = IMAGES_LITERAL_ALLOWLIST.get(relative, set())
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith(("//", "*", "/*")) or "// l10n-ok:" in line:
                    continue
                where = f"{relative}:{number}"
                if swift:
                    for match in IMAGES_SWIFT_LITERAL.finditer(line):
                        literal = match.group(1)
                        if not re.search(r"[A-Za-z]", literal) or literal in allowed or literal in IMAGES_LITERAL_UNITS:
                            continue
                        key = swift_key_pattern(literal)
                        if not any(key.fullmatch(k) for k in keys):
                            problems.append(f"literal {where}: {literal!r} is not a catalog key")
                    title = IMAGES_SWIFT_STRING_TITLE.search(line)
                    if title and title.group(0).split("(")[1].strip() not in allowed:
                        problems.append(f"literal {where}: a String title shown as is (use LocalizedStringKey): {stripped[:90]}")
                else:
                    for match in IMAGES_KOTLIN_LITERAL.finditer(line):
                        literal = re.match(r'[^"]*', line[match.end() - 1:]).group(0)
                        if literal not in allowed and literal not in IMAGES_LITERAL_UNITS:
                            problems.append(f"literal {where}: {stripped[:100]}")
    return problems


def check_glossary(paths: Paths, keys, strings, source, android_values):
    glossary = json.loads(paths.glossary.read_text(encoding="utf-8"))
    keep, terms = glossary.get("keep", []), glossary.get("terms", {})
    # A source's own words kept as they are ("Code" and "Git" in Code's strings), except in the English it lists.
    own = glossary.get("sourceKeep", {}).get(paths.source, {})
    own_keep, own_except = own.get("keep", []), set(own.get("except", []))
    problems = []
    texts = []   # (label, english, {locale: value})
    for key in keys:
        entry = strings.get(key)
        if entry is not None:
            texts.append((f"iOS {key!r}", normalized(english_text(ios_english(key, entry)), "ios"),
                          {loc: ios_value(entry, loc) for loc in IOS_LOCALES}))
    for name, english in source.items():
        texts.append((f"Android {name}", normalized(english_text(english), "android"),
                      {loc: android_values[loc].get(name) for loc in IOS_LOCALES}))
    for label, english, values in texts:
        for term, wanted in terms.items():
            if english != term:
                continue
            for locale, expected in wanted.items():
                if values.get(locale) and values[locale] != expected:
                    problems.append(f"glossary {label} [{locale}]: {values[locale]!r}, the glossary says {expected!r}")
        for name in keep + ([] if english in own_except else own_keep):
            if not re.search(r"(?<![\w.])" + re.escape(name) + r"(?![\w])", english):
                continue
            for locale, value in values.items():
                for category, text in forms(value or "").items():
                    if text and name not in text:
                        problems.append(f"glossary {label} [{locale}{'/' + category if category else ''}]: "
                                        f"keeps {name!r} as is, got {text!r}")
    return problems


# Senko's own features use the ember Senko mark, never the generic sparkles symbol (docs/design/senko-interface.md).
SPARKLES = re.compile(r"sparkles|AutoAwesome")


def check_senko_mark(paths: Paths):
    """Code's sources (iOS src/ios/Code, Android code/): no `sparkles` / `AutoAwesome` anywhere."""
    problems = []
    for base, pattern in ((paths.ios_code, "*.swift"), (paths.root / "src/android/app/src/main/java/com/usesenko/app/code", "*.kt")):
        if not base.exists():
            continue
        for path in sorted(base.rglob(pattern)):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                found = SPARKLES.search(line)
                if found:
                    problems.append(f"Senko mark {path.relative_to(paths.root)}:{number}: {found.group(0)} (use the ember Senko mark)")
    return problems


def check_source(paths: Paths, label=""):
    """One source's sections (Office or Images): (total problems, summary line)."""
    keys = json.loads(paths.keys.read_text(encoding="utf-8"))
    # The run-time keys need no build: a refreshed effects.json or command-labels.json is checked at once.
    if paths.source == "videos":
        keys = keys + sorted((videos_dynamic_keys(paths) | videos_history_keys(paths) | videos_shortcut_keys(paths)) - set(keys))
    strings = json.loads(paths.catalog.read_text(encoding="utf-8"))["strings"]
    source = read_android(paths.source_xml)
    android_values = {loc: read_android(paths.locale_xml(loc)) for loc in IOS_LOCALES}
    owed = None if paths.locales_required else []
    sections = [
        ("1. iOS catalog", check_ios(paths, keys, strings, owed)),
        ("2. Android locales", check_android(paths, source, owed)),
        ("4. parity", check_parity(keys, strings, source, android_values)),
    ]
    if paths.source == "office":
        sections.append(("5. stray literals", check_literals(paths)))
    elif paths.source == "videos":
        sections.append(("5. stray literals", check_videos_literals(paths, strings) + check_videos_folders(paths, strings, source)))
    else:
        sections.append(("5. stray literals", check_images_literals(paths, strings)))
    sections.append(("6. glossary", check_glossary(paths, keys, strings, source, android_values)))
    if paths.source == "code":
        sections.append(("7. Senko mark", check_senko_mark(paths)))
    total = 0
    for title, problems in sections:
        print(f"{label}{title}: {len(problems)} problem(s)")
        for problem in problems[:400]:
            print("  FAIL " + problem)
        total += len(problems)
    if owed is not None:
        print(f"{label}translations not required yet: {len(owed)} missing locale value(s) owed")
    return total, f"{label}{len(keys)} iOS keys, {len(source)} Android strings"


def check(paths: Paths):
    """Every source whose key list exists: Office, then Images, then the editor kit."""
    total, summaries = 0, []
    for name in SOURCES:
        sub = paths.for_source(name)
        if name != "office" and not sub.keys.exists():
            continue
        problems, summary = check_source(sub, "" if name == "office" else f"[{name}] ")
        total += problems
        summaries.append(summary)
    print(f"\n{'; '.join(summaries)}, {len(IOS_LOCALES)} locales: {total} problem(s).")
    return 1 if total else 0


# ---------------------------------------------------------------------------- videos

VIDEOS_UI_JSON = "src/shared/videos/ui"
# Videos' context keys: {English: key}. The app's plain key means something else in some locales ("Split" splits Slides
# table cells, German "Teilen", which is also Share; "Frame" is a picture frame, "Time" a time of day, "Title" a
# heading). iOS looks these words up under the key (videoContextKeys, VideoTools.swift); Android's videos strings say
# the same as the key.
VIDEOS_CONTEXT_KEYS = {
    "Split": "Split (clip)", "Start": "Start (edge)", "End": "End (edge)", "Center": "Center (point)",
    "Frame": "Frame (video)", "Time": "Time (timeline)", "Temperature": "Temperature (color)",
    "Normal": "Normal (blend mode)", "Highlight": "Highlight (tonal range)", "Dissolve": "Dissolve (blend mode)",
    "Linear": "Linear (interpolation)", "Reverse": "Reverse (effect)", "Duration": "Duration (clip)",
    "Title": "Title (text clip)", "Background": "Background (color)", "Slide": "Slide (transition)",
    "From": "From (color)", "Forward": "Forward (direction)", "Bypass": "Bypass (effect)", "Feedback": "Feedback (audio)",
    "Duplicate": "Duplicate (clip)", "Transition": "Transition (video)", "Style": "Style (font)",
}
# The effect catalog is its own context: an effect *name* takes only these keys ("Frame" is a border there, not a
# video frame); parameter labels and menu options take VIDEOS_CONTEXT_KEYS with these overrides ("Mix" is wet/dry, an
# option "Center" is an alignment). Mirrored by videoEffect*Keys (VideoTools.swift) and the generated
# VideoEffectStrings.kt.
VIDEOS_EFFECT_NAME_KEYS = {"Frame": "Frame (border)", "Slide": "Slide (transition)", "Split": "Split (clip)"}
VIDEOS_EFFECT_LABEL_KEYS = {"Mix": "Mix (wet/dry)"}
VIDEOS_EFFECT_OPTION_KEYS = {"Center": "Center (alignment)"}
# History rows are edits (V4): a display string whose app-wide word means something else takes its own key ("Link" is a
# web link, "Group" a noun, "Slide" the transition folder, "Extract" an effect). Looked up before VIDEOS_CONTEXT_KEYS;
# mirrored by videoHistoryContextKeys (VideoHistory.swift). Android gives these their own videos_history_* strings.
VIDEOS_HISTORY_CONTEXT_KEYS = {"Slide": "Slide (edit)", "Extract": "Extract (edit)", "Link": "Link (clips)",
                               "Group": "Group (clips)"}
# Every Videos context key (the key → its English), for check_ios.
VIDEOS_ALL_CONTEXT_KEYS = {key: english for table in (VIDEOS_CONTEXT_KEYS, VIDEOS_EFFECT_NAME_KEYS, VIDEOS_EFFECT_LABEL_KEYS,
                                                      VIDEOS_EFFECT_OPTION_KEYS, VIDEOS_HISTORY_CONTEXT_KEYS)
                           for english, key in table.items()}
# Videos keys the compiler cannot extract (looked up at run time from a non-literal), besides the shared UI JSON.
DYNAMIC_VIDEOS_KEYS = ()
# The Transition panel's folder headers (transition-icons.json `folders`): each has its own context key, "Dissolve
# (transition folder)", so a folder never borrows an effect name's or a blend mode's word. iOS looks them up as
# videoTransitionFolderTitle (VideoTransitionPanel.swift); Android's string is videos_folder_<slug> (VideoTransitionPanel.kt).
VIDEOS_TRANSITION_ICONS = "src/shared/videos/ui/transition-icons.json"
VIDEOS_FOLDER_SUFFIX = " (transition folder)"


def videos_transition_folders(paths: Paths):
    """The transition folders, in the table's order."""
    path = paths.root / VIDEOS_TRANSITION_ICONS
    if not path.exists():
        return []
    return [entry["folder"] for entry in json.loads(path.read_text(encoding="utf-8"))["folders"]]


def videos_folder_resource(folder):
    """A folder's Android string name: videos_folder_ and the folder in snake case ("Lights & Blurs" -> lights_blurs)."""
    return "videos_folder_" + re.sub(r"[^a-z0-9]+", "_", folder.lower()).strip("_")


def check_videos_folders(paths: Paths, strings, source):
    """Every transition folder has its iOS context key (English: the folder), its Android string, and its entry in
    VideoTransitionPanel.kt's transitionFolderNames (so a new folder can't fall back to its English name unnoticed)."""
    problems = []
    kotlin = paths.android_videos / "VideoTransitionPanel.kt"
    mapped = dict(re.findall(r'"([^"]+)" to R\.string\.(videos_folder_\w+)', kotlin.read_text(encoding="utf-8"))
                  if kotlin.exists() else [])
    for folder in videos_transition_folders(paths):
        if mapped.get(folder) != videos_folder_resource(folder):
            problems.append(f"folder {folder!r}: VideoTransitionPanel.kt must map it to R.string.{videos_folder_resource(folder)}")
        key, name = folder + VIDEOS_FOLDER_SUFFIX, videos_folder_resource(folder)
        if key not in strings:
            problems.append(f"folder {folder!r}: iOS {key!r} is not in the catalog")
        if source.get(name) != folder:
            problems.append(f"folder {folder!r}: Android {name} must read {folder!r} in values/strings_videos.xml")
    return problems
# Engine strings that read the same in every locale (frequencies, channel and filter abbreviations): looked up
# like the rest, they fall back to the English and are not catalog keys.
VIDEOS_SAME_EVERYWHERE = re.compile(
    r"^(?:[\d.,]+ k?Hz|[\d.,]+ dB/oct|[\d.,]+ IRE|[\d.,]+%?|Q|RGB|LUT|HDR|ID|ASC CDL|Inter|JetBrains mono)$")


def video_title(raw):
    """videoTitle (iOS VideoTools.swift, Android VideoFields.kt): an engine label in sentence case; acronyms and
    words with a capital inside (kHz, dB/oct, DeEsser) and Hz are kept."""
    words = [w for w in raw.strip("…. ").split(" ") if w]
    return " ".join(w if len(w) > 1 and (w == w.upper() or w[1:] != w[1:].lower() or w == "Hz")
                    else (w[:1].upper() + w[1:].lower() if i == 0 else w.lower()) for i, w in enumerate(words))


def videos_effect_key(title, role):
    """The catalog key of an effect-catalog string (in sentence case) shown as `role` (name, label or option)."""
    if role == "name":
        return VIDEOS_EFFECT_NAME_KEYS.get(title, title)
    overrides = VIDEOS_EFFECT_LABEL_KEYS if role == "label" else VIDEOS_EFFECT_OPTION_KEYS
    return overrides.get(title, VIDEOS_CONTEXT_KEYS.get(title, title))


def videos_effect_entries(paths: Paths):
    """{catalog key: English} for the effect catalog's names, parameter labels and menu options as the editors show
    them (videoTitle), in file order; strings that read the same everywhere are left out."""
    path = paths.root / VIDEOS_UI_JSON / "effects.json"
    if not path.exists():
        return {}
    out = []
    for effect in json.loads(path.read_text(encoding="utf-8"))["effects"]:
        out.append((video_title(effect["name"]), "name"))
        for param in effect["params"]:
            out.append((video_title(param["label"]), "label"))
            out += [(video_title(option), "option") for option in param.get("options", [])]
    entries = {}
    for title, role in out:
        if title and not VIDEOS_SAME_EVERYWHERE.match(title):
            entries.setdefault(videos_effect_key(title, role), title)
    return entries


def videos_effect_strings(paths: Paths):
    """The effect catalog's keys (see videos_effect_entries)."""
    return list(videos_effect_entries(paths))


def videos_dynamic_keys(paths: Paths):
    """The Videos keys the compiler cannot extract: command-labels.json (titles, parameter labels, menu choices) and
    the engine's effect catalog (effects.json)."""
    keys = set(DYNAMIC_VIDEOS_KEYS)
    labels = paths.root / VIDEOS_UI_JSON / "command-labels.json"
    if labels.exists():
        for command in json.loads(labels.read_text(encoding="utf-8"))["commands"].values():
            keys.add(command["title"])
            for param in command["params"].values():
                keys.add(param["label"])
                keys.update(param.get("choices", {}).values())
    keys = {VIDEOS_CONTEXT_KEYS.get(key, key) for key in keys}
    keys |= {folder + VIDEOS_FOLDER_SUFFIX for folder in videos_transition_folders(paths)}
    return keys | set(videos_effect_strings(paths))


# History (V4): FilmCraft's step labels → display strings, and the formats of its formatted labels ("Apply %@"). iOS
# mirrors the JSON in VIDEOS_HISTORY_TABLE (engine labels as keys, so the stray-literal check skips it).
VIDEOS_HISTORY_TABLE = "src/ios/Videos/UI/VideoHistoryLabelTable.swift"


def videos_history_key(text):
    """The catalog key a History display string is looked up under (VideoHistoryLabels.display)."""
    return VIDEOS_HISTORY_CONTEXT_KEYS.get(text, VIDEOS_CONTEXT_KEYS.get(text, text))


def videos_history_keys(paths: Paths):
    """The History row strings the views look up by name (history-labels.json): display labels (under their context
    keys) and pattern formats. Like the effect catalog, `check` takes them at once (no iOS build needed)."""
    path = paths.root / VIDEOS_UI_JSON / "history-labels.json"
    if not path.exists():
        return set()
    data = json.loads(path.read_text(encoding="utf-8"))
    return {videos_history_key(text) for text in data["labels"].values()} | {p["format"] for p in data["patterns"]}


def videos_shortcut_keys(paths: Paths):
    """The keyboard shortcut titles (shortcuts.json, V4 Task 11): the iPad's discoverability titles, checked at once."""
    path = paths.root / VIDEOS_UI_JSON / "shortcuts.json"
    if not path.exists():
        return set()
    return {s["title"] for s in json.loads(path.read_text(encoding="utf-8"))["shortcuts"]}


# Android mirrors the same JSON in VIDEOS_HISTORY_KOTLIN (`android-history`). Each display string and format gets its own
# videos_history_* string, written between the markers in strings_videos.xml (the `videos` source, so `check` asks for
# every locale), unless VIDEOS_HISTORY_REUSE pins it to an existing Videos string of the same English. A display string
# whose English some other Videos string already says must be listed there, so which translation a row shows is decided
# by hand, never by the order of strings_videos.xml.
VIDEOS_HISTORY_KOTLIN = "src/android/app/src/main/java/com/usesenko/app/videos/VideoHistoryLabelTable.kt"
VIDEOS_HISTORY_BEGIN = "    <!-- history-labels.json (generated by office_strings.py android-history): History row labels and formats. -->"
VIDEOS_HISTORY_END = "    <!-- end of history-labels.json -->"
# The base row ("Opened"): no engine label, the same block.
VIDEOS_HISTORY_BASE = ("videos_history_opened", "Opened")
# Display strings whose English another Videos string already says: {text: that string, or None for a string of its own}.
# Reviewed in every locale (V4 Task 14): each reused one reads right as a History step.
VIDEOS_HISTORY_REUSE = {
    "Audio gain": "videos_label_audio_gain",
    "Copy": "videos_label_copy",
    "Create mask": "videos_label_create_mask",
    "Cut": "videos_action_cut",
    "Delete": "videos_delete",
    "Delete keyframe": "videos_keyframes_delete",
    "Delete mask": "videos_form_delete_mask",
    "Duplicate": "videos_action_duplicate",
    "Fit to frame": "videos_label_fit_to_frame",
    "Font size": "videos_fx_font_size",
    "Input LUT": "videos_fx_input_lut",
    "Leading": "videos_fx_leading",
    "Move": "videos_label_move",
    "Paste": "videos_action_paste",
    "Ripple trim": "videos_label_ripple_trim",
    "Split": "videos_tool_split",
    "Trim": "videos_label_trim",
    # The effect catalog's "Extract" is an effect (a keyer); the edit lifts a range and closes the gap.
    "Extract": None,
    # The transition folder's "Slide" is a push; the edit slides a clip between its neighbours.
    "Slide": None,
}
# The old English-only file (V4 Tasks 6-13), folded into strings_videos.xml by Task 14.
VIDEOS_HISTORY_XML = "strings_videos_history.xml"


def android_history_format(text):
    """A pattern's format as Android writes it: the argument is %1$s."""
    return text.replace("%@", "%1$s")


def without_block(text, begin, end):
    if begin not in text:
        return text
    return text[:text.index(begin)] + text[text.index(end) + len(end):]


def android_history(paths: Paths):
    """Writes VideoHistoryLabelTable.kt (history-labels.json's labels and patterns, and each display string and format
    → its string resource) and the History block of values/strings_videos.xml (the strings of its own)."""
    data = json.loads((paths.root / VIDEOS_UI_JSON / "history-labels.json").read_text(encoding="utf-8"))
    xml = paths.res / "values" / SOURCES["videos"]["xml"]
    source = xml.read_text(encoding="utf-8")
    existing = {}
    for name, english in read_android_text(without_block(source, VIDEOS_HISTORY_BEGIN, VIDEOS_HISTORY_END)).items():
        if isinstance(english, str):
            existing.setdefault(english, []).append(name)
    texts = sorted(set(data["labels"].values()))
    formats = [p["format"] for p in data["patterns"]]
    stale = sorted(set(VIDEOS_HISTORY_REUSE) - set(texts) - set(formats))
    if stale:
        sys.exit(f"VIDEOS_HISTORY_REUSE lists strings history-labels.json no longer shows: {stale}")
    # `senko` (top level): the engine labels of Senko's own steps (their rows show the Senko mark); each is a label too.
    unlisted = sorted(set(data.get("senko", [])) - set(data["labels"]))
    if unlisted:
        sys.exit(f"history-labels.json: senko lists steps with no label: {unlisted}")
    resources, new, problems = {}, {}, []
    slug = lambda text: re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_") or "x"
    for text in texts + formats:
        android = android_history_format(text)
        if text in VIDEOS_HISTORY_REUSE and VIDEOS_HISTORY_REUSE[text]:
            name = VIDEOS_HISTORY_REUSE[text]
            if name not in existing.get(android, []):
                problems.append(f"VIDEOS_HISTORY_REUSE: {text!r} -> {name}, whose English is not {android!r}")
            resources[text] = name
            continue
        if text not in VIDEOS_HISTORY_REUSE and android in existing:
            problems.append(f"{text!r}: Videos already says it ({', '.join(existing[android])}); add it to "
                            f"VIDEOS_HISTORY_REUSE with the string to reuse, or None for a string of its own")
            continue
        base = "videos_history_" + ("fmt_" + slug(text.replace("%@", "")) if "%@" in text else slug(text))
        name = base if base not in new.values() else base + "_" + hashlib.sha1(text.encode("utf-8")).hexdigest()[:6]
        resources[text], new[text] = name, name
    if problems:
        sys.exit("\n".join(problems))
    block = [VIDEOS_HISTORY_BEGIN,
             f'    <string name="{VIDEOS_HISTORY_BASE[0]}">{android_escape(VIDEOS_HISTORY_BASE[1])}</string>']
    block += [f'    <string name="{name}">{android_escape(android_history_format(text))}</string>' for text, name in new.items()]
    block.append(VIDEOS_HISTORY_END)
    if VIDEOS_HISTORY_BEGIN in source:
        start = source.index(VIDEOS_HISTORY_BEGIN)
        end = source.index(VIDEOS_HISTORY_END) + len(VIDEOS_HISTORY_END)
        source = source[:start] + "\n".join(block) + source[end:]
    else:
        source = source.replace("</resources>", "\n".join(block) + "\n</resources>")
    xml.write_text(source, encoding="utf-8")
    legacy = paths.res / "values" / VIDEOS_HISTORY_XML
    if legacy.exists():
        legacy.unlink()

    def kt(text):
        return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$") + '"'
    labels = "\n".join(f"        {kt(engine)} to {kt(shown)}," for engine, shown in data["labels"].items())
    patterns = "\n".join(f"        VideoHistoryPattern({kt(p['prefix'])}, {kt(p['format'])}, effect = {'true' if p.get('effect') else 'false'}),"
                         for p in data["patterns"])
    strings = "\n".join(f"        {kt(text)} to R.string.{name}," for text, name in resources.items())
    senko = ", ".join(kt(label) for label in data.get("senko", []))
    (paths.root / VIDEOS_HISTORY_KOTLIN).write_text(f"""package com.usesenko.app.videos

import com.usesenko.app.R

// Generated by scripts/office/office_strings.py --source videos android-history from src/shared/videos/ui/history-labels.json;
// do not edit. VideoHistoryTest keeps it equal to the JSON.

/** History's step labels (VideoHistoryLabels): FilmCraft's label → the English the row shows, the formatted labels, and
 *  each display string and format → its string resource. */
internal object VideoHistoryLabelTable {{
    val labels: Map<String, String> by lazy {{ hashMapOf(
{labels}
    ) }}

    val patterns: List<VideoHistoryPattern> = listOf(
{patterns}
    )

    /** Senko's own steps (the JSON's top-level `senko`): their rows show the Senko mark. */
    val senko: Set<String> = setOf({senko})

    val strings: Map<String, Int> by lazy {{ hashMapOf(
{strings}
    ) }}
}}
""", encoding="utf-8")
    print(f"{len(data['labels'])} labels, {len(formats)} formats: {len(new) + 1} strings -> values/{SOURCES['videos']['xml']}, "
          f"{len(resources) - len(new)} reused; {VIDEOS_HISTORY_KOTLIN}")


VIDEOS_EFFECTS_BEGIN = "    <!-- effects.json (generated by office_strings.py android-effects): effect names, parameter labels, options. -->"
VIDEOS_EFFECTS_END = "    <!-- end of effects.json -->"
VIDEOS_EFFECTS_KOTLIN = "src/android/app/src/main/java/com/usesenko/app/videos/VideoEffectStrings.kt"


def videos_effect_names(keys):
    """{catalog key: resource name}: `videos_fx_` and the key in snake case. Keys that share a snake case ("DeNoise",
    "Denoise") all get a suffix from their own text, so a name never depends on the catalog's order."""
    slug = {key: "videos_fx_" + (re.sub(r"[^a-z0-9]+", "_", key.lower()).strip("_") or "x") for key in keys}
    shared = {s for s in slug.values() if list(slug.values()).count(s) > 1}
    return {key: s + "_" + hashlib.sha1(key.encode("utf-8")).hexdigest()[:6] if s in shared else s
            for key, s in slug.items()}


def android_effects(paths: Paths):
    """Writes the effect catalog's strings into values/strings_videos.xml (between the markers) and the Kotlin
    table VideoEffectStrings.kt that looks them up by English (videoEffectText)."""
    entries = videos_effect_entries(paths)
    names = videos_effect_names(entries)
    xml = paths.res / "values" / SOURCES["videos"]["xml"]
    text = xml.read_text(encoding="utf-8")
    block = [VIDEOS_EFFECTS_BEGIN] + [f'    <string name="{name}"{" formatted=" + chr(34) + "false" + chr(34) if "%" in english else ""}>'
                                      f"{android_escape(entries[key])}</string>" for key, name in names.items()
                                      for english in [entries[key]]] + [VIDEOS_EFFECTS_END]
    if VIDEOS_EFFECTS_BEGIN in text:
        start = text.index(VIDEOS_EFFECTS_BEGIN)
        end = text.index(VIDEOS_EFFECTS_END) + len(VIDEOS_EFFECTS_END)
        text = text[:start] + "\n".join(block) + text[end:]
    else:
        text = text.replace("</resources>", "\n".join(block) + "\n</resources>")
    xml.write_text(text, encoding="utf-8")
    def kt(text):
        return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$") + '"'
    rows = "\n".join(f"        {kt(key)} to R.string.{name}," for key, name in names.items())
    def table(mapping):
        return ", ".join(f"{kt(english)} to {kt(key)}" for english, key in mapping.items())
    (paths.root / VIDEOS_EFFECTS_KOTLIN).parent.mkdir(parents=True, exist_ok=True)
    (paths.root / VIDEOS_EFFECTS_KOTLIN).write_text(f"""package com.usesenko.app.videos

import com.usesenko.app.R

// Generated by scripts/office/office_strings.py --source videos android-effects from src/shared/videos/ui/effects.json;
// do not edit. VideoEffectStringsTest keeps it equal to the JSON.

/** Where an effect-catalog string shows: an effect's name, a parameter's label, or a menu option. */
internal enum class VideoEffectRole {{ NAME, LABEL, OPTION }}

/** The effect catalog's names, parameter labels and menu options (videoTitle) → string resources, by catalog key. */
internal object VideoEffectStrings {{
    /** An effect name takes only [names]; labels and options take the Videos context keys with their overrides. */
    private val names = mapOf({table(VIDEOS_EFFECT_NAME_KEYS)})
    private val labels = mapOf({table({**VIDEOS_CONTEXT_KEYS, **VIDEOS_EFFECT_LABEL_KEYS})})
    private val options = mapOf({table({**VIDEOS_CONTEXT_KEYS, **VIDEOS_EFFECT_OPTION_KEYS})})

    /** The catalog key of [title] (sentence case) shown as [role] (office_strings.py's videos_effect_key). */
    fun key(title: String, role: VideoEffectRole): String = when (role) {{
        VideoEffectRole.NAME -> names
        VideoEffectRole.LABEL -> labels
        VideoEffectRole.OPTION -> options
    }}[title] ?: title

    val table: Map<String, Int> by lazy {{ hashMapOf(
{rows}
    ) }}
}}
""", encoding="utf-8")
    print(f"{len(names)} effect strings -> values/{SOURCES['videos']['xml']}, {VIDEOS_EFFECTS_KOTLIN}")


# Literals in the Videos sources: every English-looking Swift literal must be a catalog key (and be looked up through
# a LocalizedStringKey or AppLocalized), every Kotlin one a resource. `// l10n-ok: <why>` marks the exceptions.
# What makes a literal look like English: a capital and a lower-case letter, an ellipsis, OK, or a word in a phrase.
VIDEOS_ENGLISH = re.compile(r"[A-Z][a-z]|…|\bOK\b|^(?=.* ).*\b[A-Za-z]{2,}\b")
# A camelCase or dotted identifier (a JSON key, a command id, a launch argument), never shown.
VIDEOS_IDENTIFIER = re.compile(r"^[a-z_][\w.\-]*$")
# Calls whose literal is never shown: logs and exceptions for the log, Text(verbatim:), a Material icon name (icon:).
VIDEOS_LITERAL_SKIP = re.compile(r"(?:\bLog\.\w+|\bprint|\bos_log|\blogger\.\w+|\bLogger|\bfatalError|\bpreconditionFailure|"
                                 r"\bassert\w*|\bprecondition|\b\w*Exception)\(|\b(?:verbatim|icon):\s*$")


def code_literals(line, swift):
    """The string literals of one line of Swift or Kotlin code (comments dropped): [(start column, literal text)].
    An interpolation (`\\(…)`, `${…}`) stays in the text with its own nested literals skipped."""
    out, i, n = [], 0, len(line)
    while i < n:
        c = line[i]
        if c == "/" and line[i + 1:i + 2] == "/":
            break
        if c == "'" and not swift:   # a Kotlin char literal
            j = line.find("'", i + 2 if line[i + 1:i + 2] == "\\" else i + 1)
            i = (j if j >= 0 else n) + 1
            continue
        if c != '"':
            i += 1
            continue
        if line.startswith('"""', i):
            return out
        j, depth = i + 1, 0
        while j < n:
            ch = line[j]
            if depth == 0 and ch == '"':
                break
            if ch == "\\" and swift and line[j + 1:j + 2] == "(" and depth == 0:
                depth, j = 1, j + 2
                continue
            if not swift and ch == "$" and line[j + 1:j + 2] == "{" and depth == 0:
                depth, j = 1, j + 2
                continue
            if ch == "\\" and depth == 0:
                j += 2
                continue
            if depth:
                if ch == '"':   # a nested literal inside the interpolation
                    k = j + 1
                    while k < n and line[k] != '"':
                        k += 2 if line[k] == "\\" else 1
                    j = k + 1
                    continue
                depth += {"(": 1, "{": 1, ")": -1, "}": -1}.get(ch, 0) if ch in "(){}" else 0
            j += 1
        out.append((i, line[i + 1:j]))
        i = j + 1
    return out


def videos_key_pattern(literal):
    """The catalog key a Swift literal looks up, as a regex: each interpolation (nested to any depth) is one format
    specifier, and a literal % is %% in an interpolated key (a plain literal is its own key)."""
    parts, i, start = [], 0, 0
    while i < len(literal):
        if literal.startswith("\\(", i):
            parts.append(literal[start:i])
            depth, j = 1, i + 2
            while j < len(literal) and depth:
                depth += {"(": 1, ")": -1}.get(literal[j], 0)
                j += 1
            parts.append(None)
            i = start = j
            continue
        i += 2 if literal[i] == "\\" else 1
    parts.append(literal[start:])
    out = []
    for part in parts:
        if part is None:
            out.append(CATALOG_SPEC)
        else:
            text = re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), part)
            out.append(re.escape(text.replace("%", "%%") if None in parts else text))
    return re.compile("".join(out))


def check_videos_literals(paths: Paths, strings):
    """Videos' stray literals: src/ios/Videos/{UI,Core}/*.swift and src/ios/Videos/*.swift, videos/*.kt."""
    problems = []
    keys = list(strings)
    targets = [(paths.ios_videos / "UI", "*.swift", True), (paths.ios_videos / "Core", "*.swift", True),
               (paths.ios_videos, "*.swift", True), (paths.android_videos, "*.kt", False)]
    for base, pattern, swift in targets:
        if not base.exists():
            continue
        for path in sorted(base.glob(pattern)):
            relative = str(path.relative_to(paths.root))
            if relative in (VIDEOS_EFFECTS_KOTLIN, VIDEOS_HISTORY_TABLE, VIDEOS_HISTORY_KOTLIN):   # generated mirrors of shared JSON
                continue
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith(("//", "*", "/*")) or "// l10n-ok:" in line:
                    continue
                where = f"{relative}:{number}"
                for column, literal in code_literals(line, swift):
                    if VIDEOS_LITERAL_SKIP.search(line[:column]):
                        continue
                    plain = SWIFT_INTERPOLATION.sub("", literal) if swift else re.sub(r"\$\{[^}]*\}|\$\w+", "", literal)
                    if not VIDEOS_ENGLISH.search(plain) or VIDEOS_IDENTIFIER.match(plain):
                        continue
                    if swift:
                        key = videos_key_pattern(literal)
                        if not any(key.fullmatch(k) for k in keys):
                            problems.append(f"literal {where}: {literal!r} is not a catalog key")
                    else:
                        problems.append(f"literal {where}: {literal!r} is not a string resource")
    return problems


# ---------------------------------------------------------------------------- commands

def images_dynamic_keys(paths: Paths):
    """The Images keys the compiler cannot extract: the shared UI JSON (tool labels, blend modes, command
    titles and parameter labels, History step titles, which the views look up by name), the keyboard shortcut titles
    and DYNAMIC_IMAGES_KEYS."""
    ui = paths.root / IMAGES_UI_JSON
    keys = set(DYNAMIC_IMAGES_KEYS)
    for file, reader in (("tools.json", lambda d: [t["label"] for t in d["tools"]]),
                         ("blend-modes.json", lambda d: [IMAGES_CONTEXT_TITLES.get(m["title"], m["title"]) for m in d["modes"]]),
                         ("command-labels.json", lambda d: [IMAGES_CONTEXT_TITLES.get(x, x) for c in d["commands"].values()
                                                           for x in [c["title"], *(p["label"] for p in c["params"].values())]]),
                         ("history-labels.json", lambda d: [x["title"] for x in d["labels"].values()])):
        path = ui / file
        if path.exists():
            keys.update(reader(json.loads(path.read_text(encoding="utf-8"))))
    shortcuts = paths.root / IMAGES_SHORTCUTS_JSON
    if shortcuts.exists():
        keys.update(s["title"] for s in json.loads(shortcuts.read_text(encoding="utf-8"))["shortcuts"])
    return keys


def ios_keys(paths: Paths, derived: Path):
    """Collects the Localizable keys of the Office (Images, editor kit) sources from the build's .stringsdata files."""
    images = paths.source == "images"
    editor = paths.source == "editor"
    videos = paths.source == "videos"
    code = paths.source == "code"
    base = (paths.ios_images if images else paths.ios_editor if editor else paths.ios_videos if videos
            else paths.ios_code if code else paths.ios_office)
    wanted_dirs = [str(base.resolve()) + "/"]
    extra = CODE_EXTRA_IOS_SOURCES if code else {} if images or editor or videos else EXTRA_IOS_SOURCES
    wanted_files = {str((paths.root / f).resolve()): only for f, only in extra.items()}
    keys, sources = set(), set()
    for file in derived.rglob("*.stringsdata"):
        try:
            data = json.loads(file.read_text(encoding="utf-8"))
        except (ValueError, UnicodeDecodeError):
            continue
        source = str(Path(data.get("source", "")).resolve())
        if not (source in wanted_files or any(source.startswith(d) for d in wanted_dirs)):
            continue
        sources.add(source)
        for table, entries in data.get("tables", {}).items():
            if table != "Localizable":
                continue
            only = wanted_files.get(source)
            for item in entries:
                if only is None or item["key"] in only:
                    keys.add(item["key"])
    keys.update(images_dynamic_keys(paths) if images else set(DYNAMIC_EDITOR_KEYS) if editor
                else set(DYNAMIC_CODE_KEYS) if code else videos_dynamic_keys(paths) | videos_history_keys(paths) | videos_shortcut_keys(paths) if videos else DYNAMIC_IOS_KEYS)
    if not sources:
        sys.exit(f"no {paths.source} .stringsdata under {derived}; build with SWIFT_EMIT_LOC_STRINGS=YES first")
    paths.keys.write_text(json.dumps(sorted(keys), ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{len(keys)} keys from {len(sources)} source files -> {paths.keys.relative_to(paths.root)}")


def export(paths: Paths, out: Path):
    keys = json.loads(paths.keys.read_text(encoding="utf-8"))
    strings = json.loads(paths.catalog.read_text(encoding="utf-8"))["strings"]
    ios = {}
    for key in keys:
        entry = strings.get(key)
        if entry is None or not all(ios_value(entry, loc) for loc in IOS_LOCALES):
            ios[key] = ios_english(key, entry)
    source = read_android(paths.source_xml)
    android_values = {loc: read_android(paths.locale_xml(loc)) for loc in IOS_LOCALES}
    android = {name: english for name, english in source.items()
               if not all(android_values[loc].get(name) for loc in IOS_LOCALES)}
    out.mkdir(parents=True, exist_ok=True)
    (out / "source-ios.json").write_text(json.dumps(ios, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    (out / "source-android.json").write_text(json.dumps(android, ensure_ascii=False, indent=1) + "\n",
                                            encoding="utf-8")
    print(f"{len(ios)} iOS keys and {len(android)} Android strings need translating -> {out}")


def android_apply(paths: Paths, directory: str, batch_path: Path):
    target = Path(directory)
    if not target.is_absolute():
        target = paths.res / directory
    if not re.fullmatch(r"values-[A-Za-z0-9+-]+", target.name) or target.name not in ANDROID_DIRS.values():
        sys.exit(f"{target.name}: not one of the locale folders")
    locale = next(loc for loc, d in ANDROID_DIRS.items() if d == target.name)
    source = read_android(paths.source_xml)
    batch = json.loads(batch_path.read_text(encoding="utf-8"))
    unknown = sorted(set(batch) - set(source))
    if unknown:
        sys.exit(f"names not in values/{SOURCES[paths.source]['xml']}: {unknown[:5]}")
    for name, value in batch.items():
        if isinstance(source[name], dict) != isinstance(value, dict) or not value:
            sys.exit(f"{name}: a {'plural' if isinstance(source[name], dict) else 'string'} is expected")
        if isinstance(value, dict) and set(value) != set(CATEGORIES[locale]):
            sys.exit(f"{name}: {locale} needs exactly {list(CATEGORIES[locale])}, got {sorted(value)}")
    path = target / SOURCES[paths.source]["xml"]
    values = read_android(path)
    values.update(batch)
    write_android(path, source, values, SOURCES[paths.source]["header"])
    after = read_android(path)
    if any(after.get(name) != value for name, value in batch.items()):
        sys.exit("FAILED: the written file does not read back as the batch")
    print(f"{target.name}: {len(batch)} applied, {len(after)}/{len(source)} strings")


def ios_batch(paths: Paths, out: Path, catalog: Path):
    keys = json.loads(paths.keys.read_text(encoding="utf-8"))
    strings = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
    batch = {}
    for key in keys:
        entry = strings.get(key)
        if entry is None:
            continue
        values = {loc: ios_value(entry, loc) for loc in ["en"] + IOS_LOCALES}
        batch[key] = {loc: value for loc, value in values.items() if value}
    out.write_text(json.dumps(batch, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{len(batch)} {paths.source} entries -> {out}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=REPO)
    parser.add_argument("--source", choices=list(SOURCES), default="office")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("ios-keys").add_argument("derived", type=Path)
    commands.add_parser("export").add_argument("out", type=Path)
    apply_parser = commands.add_parser("android-apply")
    apply_parser.add_argument("directory")
    apply_parser.add_argument("batch", type=Path)
    batch_parser = commands.add_parser("ios-batch")
    batch_parser.add_argument("out", type=Path)
    batch_parser.add_argument("--catalog", type=Path)
    commands.add_parser("check")
    commands.add_parser("android-effects")
    commands.add_parser("android-history")
    args = parser.parse_args()
    paths = Paths(args.root.resolve(), args.source)
    if args.command == "ios-keys":
        ios_keys(paths, args.derived)
    elif args.command == "export":
        export(paths, args.out)
    elif args.command == "android-apply":
        android_apply(paths, args.directory, args.batch)
    elif args.command == "ios-batch":
        ios_batch(paths, args.out, args.catalog or paths.catalog)
    elif args.command == "check":
        return check(paths)
    elif args.command == "android-effects":
        android_effects(paths.for_source("videos"))
    elif args.command == "android-history":
        android_history(paths.for_source("videos"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
