#!/usr/bin/env python3
"""Render and validate versioned store copy. Never connects to a store."""

import argparse
import json
import re
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FASTLANE = ROOT / "fastlane"
POLICY = "https://senko.computer/policy"


def validate(copy, locales):
    ios = json.loads((ROOT / "src/ios/Localizable.xcstrings").read_text())
    ios_languages = {ios["sourceLanguage"]} | {
        lang
        for item in ios["strings"].values()
        for lang in item.get("localizations", {})
    }
    android = ET.parse(ROOT / "src/android/app/src/main/res/xml/locales_config.xml")
    android_languages = {
        node.attrib["{http://schemas.android.com/apk/res/android}name"]
        for node in android.getroot()
    }
    android_languages.discard("zh")
    android_languages.add("zh-Hans")
    for platform, supported in [("ios", ios_languages), ("android", android_languages)]:
        if set(locales[platform]) != supported:
            raise ValueError(f"{platform}: locale map does not match app languages")
        targets = [value for values in locales[platform].values() for value in values]
        if len(set(targets)) != len(targets):
            raise ValueError(f"{platform}: duplicate store locale")
        if any(not re.fullmatch(r"[a-z]{2,3}(?:-[A-Za-z0-9]+)*", x) for x in targets):
            raise ValueError(f"{platform}: invalid store locale")
    required = set(locales["ios"]) | set(locales["android"])
    if set(copy) != required:
        raise ValueError("Copy does not cover exactly the supported languages")
    for lang, entry in copy.items():
        for field, limit in [("name", 30), ("subtitle", 30), ("short_description", 80)]:
            value = entry[field]
            if not value.strip() or len(value) > limit or "\n" in value:
                raise ValueError(
                    f"{lang}/{field}: must contain 1–{limit} characters on one line"
                )
        body = description(entry)
        # Conservative across Unicode counters used by the two stores.
        if (
            not entry["description"].strip()
            or len(body.encode("utf-16-le")) // 2 > 4000
        ):
            raise ValueError(
                f"{lang}: description exceeds 4,000 UTF-16 units or is empty"
            )
        if re.search(r"<[^>]+>|\b(?:TODO|TBD|Lorem ipsum)\b", body):
            raise ValueError(f"{lang}: description has markup or placeholders")
        if lang in locales["ios"]:
            keywords = entry["keywords"]
            if not keywords or len(keywords.encode("utf-8")) > 100:
                raise ValueError(f"{lang}: keywords must fit 100 UTF-8 bytes")
            if ", " in keywords or len(set(keywords.lower().split(","))) != len(
                keywords.split(",")
            ):
                raise ValueError(f"{lang}: duplicate or spaced keywords")


def description(entry):
    return entry["description"].strip() + "\n"


def rendered(copy, locales):
    files = {}
    for platform, mappings in locales.items():
        for lang, targets in mappings.items():
            entry = copy[lang]
            values = (
                {
                    "name": entry["name"],
                    "subtitle": entry["subtitle"],
                    "keywords": entry["keywords"],
                    "description": description(entry),
                    "promotional_text": entry["short_description"],
                    "privacy_url": POLICY,
                    "marketing_url": "https://senko.computer",
                    "support_url": "https://senko.computer/support",
                }
                if platform == "ios"
                else {
                    "title": entry["name"],
                    "short_description": entry["short_description"],
                    "full_description": description(entry),
                }
            )
            for locale in targets:
                for field, value in values.items():
                    files[Path(platform) / locale / f"{field}.txt"] = (
                        value.rstrip() + "\n"
                    )
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check", action="store_true", help="Fail if committed output differs"
    )
    args = parser.parse_args()
    copy = json.loads((FASTLANE / "copy.json").read_text())
    locales = json.loads((FASTLANE / "locales.json").read_text())
    validate(copy, locales)
    expected = rendered(copy, locales)
    directory = FASTLANE / "metadata"
    existing = {p.relative_to(directory) for p in directory.rglob("*.txt")}
    if existing - expected.keys():
        raise ValueError(
            "Unexpected metadata files; remove stale generated locales explicitly"
        )
    for path, content in expected.items():
        output = directory / path
        if args.check:
            if not output.exists() or output.read_text() != content:
                raise ValueError(
                    f"Metadata is stale: {path}. Run python3 scripts/store/metadata.py"
                )
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(content)
    print(
        f"Validated {len(locales['ios'])} iOS languages and {len(locales['android'])} Android languages; {len(expected)} metadata files."
    )


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError) as error:
        raise SystemExit(str(error)) from None
