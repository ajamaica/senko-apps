#!/usr/bin/env python3
"""Add one locale's translations to entries that already exist in a string catalog.

    add_locale.py <locale> <translations.json> [--dry-run] [--catalog PATH]

translations.json maps catalog keys to either a string (stored as a translated
stringUnit) or a complete localization object such as {"variations": {...}}.
Only the new locale blocks are spliced into the file; every other byte stays put.
Keys that already carry the locale keep their value. The edited text is re-parsed
and checked before anything is written.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import xcstrings_text as xc  # noqa: E402

DEFAULT_CATALOG = Path(__file__).resolve().parent.parent / "src/ios/Localizable.xcstrings"


def localization_for(value):
    if isinstance(value, str):
        return xc.string_unit(value)
    if isinstance(value, dict) and value:
        return value
    raise ValueError("each value must be a string or a localization object")


def insert_sorted(text, siblings, name, block):
    """An edit that places `block` among `siblings` before the first name sorting after it."""
    for sibling in siblings:
        if sibling.key > name:
            return xc.insert_before(text, sibling, block)
    return xc.insert_after(text, siblings[-1], block)


def edit_for_entry(text, entry, locale, localization):
    if text[entry.value_start] != "{":
        raise ValueError(f"entry {entry.key!r} is not an object")
    entry_indent = entry.indent(text)
    fields, entry_close = xc.members(text, entry.value_start)
    if fields:
        field_indent = fields[0].indent(text)
        separator = fields[0].separator(text)
        step = field_indent[len(entry_indent):] if field_indent.startswith(entry_indent) else "  "
    else:
        separator = entry.separator(text)
        step = "  "
        field_indent = entry_indent + step
    step = step or "  "

    localizations = xc.last_by_key(fields).get("localizations")
    if localizations is None:
        block = f'"localizations"{separator}' + xc.render({locale: localization}, field_indent, step, separator)
        if not fields:
            body = "{\n" + field_indent + block + "\n" + entry_indent + "}"
            return (entry.value_start, entry_close + 1, body)
        return insert_sorted(text, fields, "localizations", block)

    if text[localizations.value_start] != "{":
        raise ValueError(f'"localizations" of {entry.key!r} is not an object')
    locales, locales_close = xc.members(text, localizations.value_start)
    if locales:
        locale_indent = locales[0].indent(text)
        separator = locales[0].separator(text)
    else:
        locale_indent = field_indent + step
    block = f"{json.dumps(locale, ensure_ascii=False)}{separator}" + \
        xc.render(localization, locale_indent, step, separator)
    if not locales:
        body = "{\n" + locale_indent + block + "\n" + field_indent + "}"
        return (localizations.value_start, locales_close + 1, body)
    return insert_sorted(text, locales, locale, block)


def without_locale(entry, locale):
    copy = dict(entry)
    if "localizations" in copy:
        copy["localizations"] = {k: v for k, v in copy["localizations"].items() if k != locale}
        if not copy["localizations"]:
            del copy["localizations"]
    return copy


def problems_after(before, after, locale, expected):
    """Why the edited catalog must not be written, or [] when it is fine."""
    old, new = before["strings"], after["strings"]
    if set(old) != set(new):
        return ["the set of keys changed"]
    found = []
    for key in old:
        if without_locale(old[key], locale) != without_locale(new[key], locale):
            found.append(f"{key!r}: something other than {locale} changed")
        had = old[key].get("localizations", {}).get(locale)
        has = new[key].get("localizations", {}).get(locale)
        want = expected.get(key, had)
        if has != want:
            found.append(f"{key!r}: {locale} is not what was requested")
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("locale")
    parser.add_argument("translations", type=Path)
    parser.add_argument("--dry-run", action="store_true", help="check and report, write nothing")
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    args = parser.parse_args(argv)

    try:
        batch = json.loads(args.translations.read_text(encoding="utf-8"))
        if not isinstance(batch, dict):
            raise ValueError("the translations file must hold a JSON object")
        wanted = {key: localization_for(value) for key, value in batch.items()}
    except (OSError, ValueError) as error:
        print(f"error: {args.translations}: {error}", file=sys.stderr)
        return 1

    text = args.catalog.read_text(encoding="utf-8")
    before = json.loads(text)
    strings = before["strings"]

    missing = sorted(key for key in wanted if key not in strings)
    if missing:
        print(f"error: {len(missing)} key(s) are not in {args.catalog}:", file=sys.stderr)
        for key in missing:
            print(f"  {key}", file=sys.stderr)
        return 1

    present = [key for key in wanted if args.locale in strings[key].get("localizations", {})]
    todo = {key: value for key, value in wanted.items() if key not in present}
    if not todo:
        print(f"{args.locale}: nothing to add ({len(present)} key(s) already translated)")
        return 0

    entries = xc.last_by_key(xc.strings_members(text)[0])
    try:
        edits = [edit_for_entry(text, entries[key], args.locale, value) for key, value in todo.items()]
        edited = xc.splice(text, edits)
        after = json.loads(edited)
    except ValueError as error:
        print(f"error: could not edit the catalog: {error}", file=sys.stderr)
        return 1
    problems = problems_after(before, after, args.locale, todo)
    if problems:
        print("error: refusing to write, the edited catalog fails its checks:", file=sys.stderr)
        for problem in problems[:20]:
            print(f"  {problem}", file=sys.stderr)
        return 1

    verb = "would add" if args.dry_run else "added"
    print(f"{args.locale}: {verb} {len(todo)} key(s), kept {len(present)} existing translation(s)")
    if not args.dry_run:
        args.catalog.write_text(edited, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
