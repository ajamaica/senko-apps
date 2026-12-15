#!/usr/bin/env python3
"""Append a validated translation batch without replacing existing Android strings.

Input is a JSON map of resource names to translated values. Values use Android
escapes (for example literal \n); quotes and XML characters are escaped here.
Run check_locale_batch.py with the matching English-value map before applying.
"""
import argparse
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[1] / "src/android/app/src/main/res"


def apply(directory, translations):
    if not re.fullmatch(r"values-[A-Za-z0-9+-]+", directory):
        raise ValueError("Expected an Android locale resource directory")
    path = ROOT / directory / "strings.xml"
    text = path.read_text()
    before = ET.fromstring(text)
    existing = {item.attrib["name"]: ET.tostring(item) for item in before if "name" in item.attrib}
    source = {item.attrib["name"] for file in (ROOT / "values").glob("*.xml") for item in ET.parse(file).getroot()
              if item.tag == "string" and item.get("translatable") != "false"}
    if set(translations) - source:
        raise ValueError("Batch contains unknown or nontranslatable string resources")
    additions = []
    for key, value in translations.items():
        if key in existing:
            continue
        if not isinstance(value, str) or not value:
            raise ValueError(f"Empty or invalid translation: {key}")
        value = re.sub(r'''(?<!\\)(['"])''', r"\\\1", value)
        if value.startswith(("@", "?")):
            value = "\\" + value
        additions.append(f'    <string name="{key}">{escape(value)}</string>')
    proposed = text.replace("</resources>", "\n" + "\n".join(additions) + "\n</resources>")
    after = ET.fromstring(proposed)
    names = [item.attrib["name"] for item in after if "name" in item.attrib]
    if len(names) != len(set(names)):
        raise ValueError("Duplicate resource name")
    # Ignore XML tails (formatting outside each element) when comparing old values.
    def values(root):
        result = {}
        for item in root:
            if "name" in item.attrib:
                item.tail = None
                result[item.attrib["name"]] = ET.tostring(item)
        return result
    old, new = values(before), values(after)
    assert all(new[key] == value for key, value in old.items())
    if additions:
        path.write_text(proposed)
    print(f"{directory}: added {len(additions)} strings; existing resources preserved")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory")
    parser.add_argument("translations", type=Path)
    args = parser.parse_args()
    apply(args.directory, json.loads(args.translations.read_text()))
