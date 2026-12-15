#!/usr/bin/env python3
"""Insert new keys into a string catalog without re-serializing it.

    add_localization.py <input.json | -> [--dry-run] [--catalog PATH]

Input maps each new key to {locale: value}; a bare string is shorthand for
{"zh-Hans": value}. A value is a string or a plural map {category: text} using
CLDR categories, with "other" required. English defaults to the key itself, and
locales that are not given stay absent.

New entries are written the way Xcode writes them and spliced in at their sorted
position. Keys already in the catalog are skipped, except empty placeholders
("key" : {}), which are filled in place. After writing, the catalog is re-read and
the original bytes are restored if anything other than the requested change shows.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import xcstrings_text as xc  # noqa: E402

DEFAULT_CATALOG = Path(__file__).resolve().parent.parent / "src/ios/Localizable.xcstrings"
PLURAL_CATEGORIES = {"zero", "one", "two", "few", "many", "other"}


class InputError(ValueError):
    pass


def localization(key, locale, value):
    if isinstance(value, str):
        return xc.string_unit(value)
    if isinstance(value, dict):
        unknown = sorted(set(value) - PLURAL_CATEGORIES)
        if unknown:
            raise InputError(f"{key!r} [{locale}]: unknown plural categories {unknown}")
        if "other" not in value:
            raise InputError(f"{key!r} [{locale}]: a plural needs an \"other\" form")
        for category, text in value.items():
            if not isinstance(text, str) or not text:
                raise InputError(f"{key!r} [{locale}]: the {category!r} form must be a non-empty string")
        return {"variations": {"plural": {c: xc.string_unit(t) for c, t in value.items()}}}
    raise InputError(f"{key!r} [{locale}]: a value must be a string or a plural map")


def entry_for(key, locales):
    if isinstance(locales, str):
        locales = {"zh-Hans": locales}
    if not isinstance(locales, dict):
        raise InputError(f"{key!r}: expected {{locale: value}} or a string")
    locales = {"en": key, **locales}
    return {
        "extractionState": "manual",
        "localizations": {loc: localization(key, loc, v) for loc, v in locales.items()},
    }


def plan(text, batch):
    """Edits for the batch, plus the keys added, filled and skipped."""
    found, opening, closing = xc.strings_members(text)
    entries = xc.last_by_key(found)
    data = json.loads(text)["strings"]

    def block(key, entry, neighbour):
        """The entry written in the layout of the entry it sits next to."""
        if neighbour is None:
            indent, key_separator, separator, step = "    ", " : ", " : ", "  "
        else:
            indent, key_separator, separator, step = xc.style_of(text, neighbour)
        return json.dumps(key, ensure_ascii=False) + key_separator + xc.render(entry, indent, step, separator)

    new, filled, skipped, edits = {}, {}, [], []
    for key, locales in batch.items():
        entry = entry_for(key, locales)
        if key not in data:
            new[key] = entry
        elif data[key] == {}:
            filled[key] = entry
            member = entries[key]
            # Keep the placeholder's own key line; only its {} is replaced.
            indent, _, separator, step = xc.style_of(text, member)
            edits.append((member.value_start, member.value_end, xc.render(entry, indent, step, separator)))
        else:
            skipped.append(key)

    before_member = {}
    trailing = []
    for key in sorted(new):
        anchor = next((m for m in found if m.key > key), None)
        if anchor is None:
            trailing.append(key)
        else:
            before_member.setdefault(anchor.start, (anchor, []))[1].append(key)
    for anchor, keys in before_member.values():
        for key in keys:
            edits.append(xc.insert_before(text, anchor, block(key, new[key], anchor)))
    if trailing:
        if found:
            last = found[-1]
            edits.append(xc.insert_after(text, last, "".join(
                (",\n" + (xc.own_line_indent(text, last) or "") if i else "") + block(k, new[k], last)
                for i, k in enumerate(trailing))))
        else:
            body = "{\n" + ",\n".join("    " + block(k, new[k], None) for k in trailing) + "\n  }"
            edits.append((opening, closing + 1, body))
    return edits, new, filled, skipped


def problems(original_text, edited_text, new, filled):
    try:
        after = json.loads(edited_text)["strings"]
    except (ValueError, KeyError) as error:
        return [f"the result is not a valid catalog: {error}"]
    before = json.loads(original_text)["strings"]
    found = []
    lost = set(before) - set(after)
    if lost:
        found.append(f"{len(lost)} key(s) were lost")
    for key, value in before.items():
        if key in filled:
            if after.get(key) != filled[key]:
                found.append(f"placeholder {key!r} was not filled")
        elif key in after and after[key] != value:
            found.append(f"existing entry {key!r} changed")
    for key, value in new.items():
        if after.get(key) != value:
            found.append(f"requested key {key!r} is missing or wrong")
    if len(after) - len(before) != len(new):
        found.append(f"expected {len(new)} new key(s), found {len(after) - len(before)}")
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("input", help="batch JSON file, or - for stdin")
    parser.add_argument("--dry-run", action="store_true", help="report, write nothing")
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    args = parser.parse_args(argv)

    try:
        raw = sys.stdin.read() if args.input == "-" else Path(args.input).read_text(encoding="utf-8")
        batch = json.loads(raw)
        if not isinstance(batch, dict):
            raise InputError("the input must be a JSON object of {key: {locale: value}}")
        original_bytes = args.catalog.read_bytes()
        original = original_bytes.decode("utf-8")
        edits, new, filled, skipped = plan(original, batch)
    except (OSError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    edited = xc.splice(original, edits)
    print(f"{len(new)} to add, {len(filled)} placeholder(s) to fill, {len(skipped)} already present")
    for label, keys in (("add", new), ("fill", filled), ("skip", skipped)):
        for key in keys:
            print(f"  {label}: {key}")

    issues = problems(original, edited, new, filled)
    if issues:
        print("error: the edited catalog fails its checks, nothing written:", file=sys.stderr)
        for issue in issues[:20]:
            print(f"  {issue}", file=sys.stderr)
        return 1
    if args.dry_run or not edits:
        return 0

    args.catalog.write_text(edited, encoding="utf-8")
    issues = problems(original, args.catalog.read_text(encoding="utf-8"), new, filled)
    if issues:
        args.catalog.write_bytes(original_bytes)
        print("error: the written catalog failed its checks, original restored:", file=sys.stderr)
        for issue in issues[:20]:
            print(f"  {issue}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
