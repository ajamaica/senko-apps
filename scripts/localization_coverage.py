#!/usr/bin/env python3
"""Report resource coverage; this does not measure hardcoded UI text or translation quality.

Use --json to export missing keys for small, independently reviewed translation batches.
Stale iOS keys and explicitly nontranslatable resources are excluded.
"""
import argparse
import json
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


def report():
    catalog = json.loads((ROOT / "src/ios/Localizable.xcstrings").read_text())
    active = {
        key: entry for key, entry in catalog["strings"].items()
        if key and entry.get("extractionState") != "stale"
        and entry.get("shouldTranslate") is not False
    }
    locales = sorted({locale for entry in active.values()
                      for locale in entry.get("localizations", {})} - {catalog["sourceLanguage"]})
    result = {"ios": {}, "android": {}}
    for locale in locales:
        missing = {
            key: entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value", key)
            for key, entry in active.items()
            if not entry.get("localizations", {}).get(locale)
        }
        result["ios"][locale] = {"total": len(active), "missing": missing}
    res = ROOT / "src/android/app/src/main/res"

    def resources(directory):
        found = {}
        for path in directory.glob("*.xml"):
            for item in ET.parse(path).getroot():
                if item.tag in {"string", "plurals", "string-array"} and item.get("translatable") != "false":
                    found[item.attrib["name"]] = "".join(item.itertext())
        return found

    source = resources(res / "values")
    for directory in sorted(res.glob("values-*")):
        # Only language folders, not density, screen-size, or night overrides.
        if not (directory / "strings.xml").exists():
            continue
        target = resources(directory)
        result["android"][directory.name] = {
            "total": len(source), "missing": {key: value for key, value in source.items() if key not in target}
        }
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    coverage = report()
    if args.json:
        print(json.dumps(coverage, ensure_ascii=False, indent=2))
    else:
        for platform, locales in coverage.items():
            for locale, row in locales.items():
                missing = len(row["missing"])
                print(f"{platform:7} {locale:15} {row['total'] - missing}/{row['total']} present; {missing} missing")
