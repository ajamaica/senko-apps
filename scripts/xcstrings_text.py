"""Find JSON object members inside the raw text of an .xcstrings catalog.

The catalog tools edit catalogs by splicing new text between existing bytes, so a
change shows up in review as a pure insertion. This module gives them the spans to
splice at, and renders new values in the layout Xcode writes.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass

_STRING = re.compile(r'"(?:[^"\\]|\\.)*"', re.S)
_NESTING = re.compile(r'"(?:[^"\\]|\\.)*"|[\[\]{}]', re.S)
_SPACE = re.compile(r"\s*")
_SCALAR = re.compile(r"[^\s,\]}]+")


@dataclass
class Member:
    key: str
    start: int        # the key's opening quote
    key_end: int      # just after the key's closing quote
    value_start: int
    value_end: int

    def separator(self, text: str) -> str:
        """What sits between key and value, e.g. ' : ' or ': '."""
        return text[self.key_end:self.value_start]

    def indent(self, text: str) -> str:
        return text[text.rfind("\n", 0, self.start) + 1:self.start]


def skip_space(text: str, i: int) -> int:
    return _SPACE.match(text, i).end()


def value_end(text: str, i: int) -> int:
    first = text[i]
    if first == '"':
        return _STRING.match(text, i).end()
    if first in "{[":
        depth = 0
        for token in _NESTING.finditer(text, i):
            mark = token.group()
            if mark in ("{", "["):
                depth += 1
            elif mark in ("}", "]"):
                depth -= 1
                if depth == 0:
                    return token.end()
        raise ValueError(f"unclosed {first!r} at offset {i}")
    return _SCALAR.match(text, i).end()


def members(text: str, brace: int) -> tuple[list[Member], int]:
    """The members of the object opened at `brace`, and the offset of its closing brace."""
    if text[brace] != "{":
        raise ValueError(f"expected an object at offset {brace}")
    found: list[Member] = []
    i = skip_space(text, brace + 1)
    if text[i] == "}":
        return found, i
    while True:
        key = _STRING.match(text, i)
        if not key:
            raise ValueError(f"expected a key at offset {i}")
        colon = skip_space(text, key.end())
        if text[colon] != ":":
            raise ValueError(f"expected ':' at offset {colon}")
        start = skip_space(text, colon + 1)
        end = value_end(text, start)
        found.append(Member(json.loads(key.group()), i, key.end(), start, end))
        i = skip_space(text, end)
        if text[i] == "}":
            return found, i
        if text[i] != ",":
            raise ValueError(f"expected ',' or '}}' at offset {i}")
        i = skip_space(text, i + 1)


def last_by_key(found: list[Member]) -> dict[str, Member]:
    """JSON readers keep the last of duplicate keys, so edits target that copy too."""
    return {member.key: member for member in found}


def strings_members(text: str) -> tuple[list[Member], int, int]:
    """Members of the top-level "strings" object, its opening and its closing offsets."""
    root, _ = members(text, skip_space(text, 0))
    strings = last_by_key(root).get("strings")
    if strings is None or text[strings.value_start] != "{":
        raise ValueError('the catalog has no "strings" object')
    found, close = members(text, strings.value_start)
    return found, strings.value_start, close


def own_line_indent(text: str, member: Member):
    """The member's indent when it starts its own line, else None."""
    indent = member.indent(text)
    return indent if not indent.strip() else None


def style_of(text: str, member: Member, default_step: str = "  ") -> tuple[str, str, str, str]:
    """(indent, key separator, inner separator, indent step) of an object member, so a
    sibling written next to it can copy its layout."""
    indent = own_line_indent(text, member) or ""
    key_separator = member.separator(text)
    inner_separator, step = key_separator, default_step
    if text[member.value_start] == "{":
        children, _ = members(text, member.value_start)
        if children:
            inner_separator = children[0].separator(text)
            child = own_line_indent(text, children[0])
            if child is not None and child.startswith(indent) and len(child) > len(indent):
                step = child[len(indent):]
    return indent, key_separator, inner_separator, step


def insert_before(text: str, member: Member, block: str) -> tuple[int, int, str]:
    """An edit adding `block` as a sibling just before `member`, leaving its line intact."""
    indent = own_line_indent(text, member)
    if indent is None:
        return (member.start, member.start, block + ", ")
    line_start = member.start - len(indent)
    return (line_start, line_start, indent + block + ",\n")


def insert_after(text: str, member: Member, block: str) -> tuple[int, int, str]:
    """An edit adding `block` as a sibling just after `member`."""
    indent = own_line_indent(text, member)
    if indent is None:
        return (member.value_end, member.value_end, ", " + block)
    return (member.value_end, member.value_end, ",\n" + indent + block)


def render(value, indent: str, step: str = "  ", separator: str = " : ") -> str:
    """Xcode's layout: one member per line, sorted keys, literal non-ASCII text."""
    if isinstance(value, dict):
        if not value:
            return "{}"
        inner = indent + step
        lines = [f"{inner}{json.dumps(k, ensure_ascii=False)}{separator}"
                 f"{render(value[k], inner, step, separator)}" for k in sorted(value)]
        return "{\n" + ",\n".join(lines) + "\n" + indent + "}"
    if isinstance(value, list):
        if not value:
            return "[]"
        inner = indent + step
        lines = [inner + render(item, inner, step, separator) for item in value]
        return "[\n" + ",\n".join(lines) + "\n" + indent + "]"
    return json.dumps(value, ensure_ascii=False)


def splice(text: str, edits: list[tuple[int, int, str]]) -> str:
    """Apply (start, end, replacement) edits; edits must not overlap."""
    pieces, cursor = [], 0
    for start, end, replacement in sorted(edits, key=lambda e: (e[0], e[1])):
        if start < cursor:
            raise ValueError("overlapping edits")
        pieces += [text[cursor:start], replacement]
        cursor = end
    pieces.append(text[cursor:])
    return "".join(pieces)


def string_unit(text: str) -> dict:
    return {"stringUnit": {"state": "translated", "value": text}}
