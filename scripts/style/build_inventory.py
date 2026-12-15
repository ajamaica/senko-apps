#!/usr/bin/env python3
"""Builds the Senko Style 1.0 inventory pages: an index and one page per UI family, as static HTML.

    build_inventory.py [--out build/style/site] [--base build/style] [--manifest scripts/style/surfaces.json]
                       [--links build/style/published.json] [--strict] [--max-files 250] [--max-bytes 62914560]

Reads <base>/sweep.json (counts), <base>/coverage.json (capture coverage from check_coverage.py --mode captures),
the surface manifest, <base>/families/<family>.json (one analysis per family, schema in the Task 8 brief) and the
crops those files name (paths relative to <base>, e.g. crops/buttons/x__ios.jpg).

Writes <out>/index/index.html and <out>/<family>/index.html. Each folder is self-contained: its images are copied to
img/, CSS is inline, and the page makes no external request. <out>/publish.json lists, per page, the files to publish
(absolute paths) and the page's total size. A family file that is absent is listed on the index as "not analysed yet"
(--strict turns that into a failure). A family whose variant uses do not sum to the sweep totals for a platform fails
the build. Two optional variant fields: "not_this_family": true (only with outcome "exception") marks hits that match
a pattern by name only; they count in the sums but sit in a collapsed group at the end of the family page and are left
out of the index outcome counts. "adopted_uses": N (only on a winner) shows "already on the shared component: N places"
and is not part of the sums. Each card carries its variant id as an anchor (<page>#<variant id>); a merge with
"merge_into": null names the first id in its reason that belongs to another family's page. --strict also requires every
non-null "merge_into" to name a winner on the same platform. --links is an optional {"<family>": "<url>", "index": "<url>"} map; the index links family names and family
pages link back to the index only when it has an entry.
"""
import argparse
from html import escape
import json
from pathlib import Path
import re
import shutil
import sys

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from families import FAMILIES  # noqa: E402

NAMES = {
    "colours": "Colours", "typography": "Typography", "spacing-radii-borders": "Spacing, radii and borders",
    "icons": "Icons", "buttons": "Buttons", "bars": "Navigation and top bars", "side-rail": "Duo side rail",
    "mode-controls": "Tab and mode controls", "menus": "Menus", "sliders-dials": "Sliders and dials",
    "selects-toggles": "Selects, pickers and toggles", "text-fields": "Text fields and search",
    "sheets-dialogs": "Sheets, dialogs and popovers", "lists-rows": "Lists and rows", "cards": "Cards",
    "empty-loading-error": "Empty, loading and error states", "toasts-banners": "Toasts and banners",
    "motion-haptics": "Motion and haptics",
}
PLATFORMS = (("ios", "iOS"), ("android", "Android"))
KINDS = ("declares", "uses", "literal")
OUTCOMES = ("winner", "merge", "exception", "delete")
INDEX_TITLE = "Senko Style 1.0 inventory"
CROP_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp"}
MARKER = ".senko-style-site"
MAX_FILES = 250
MAX_BYTES = 60 * 1024 * 1024

CSS = """
:root {
  --canvas: #F7F3E9; --surface: #FFFCF6; --raised: #EFE8DC; --ink: #332F27; --secondary: #756A59;
  --ember: #AA421D; --on-ember: #FFFCF6; --line: #DED5C4; --error: #B3261E;
  --font: Manrope, -apple-system, system-ui, sans-serif;
}
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --canvas: #201E1A; --surface: #292620; --raised: #35312A; --ink: #F2EADF; --secondary: #C0B5A6;
    --ember: #FFAB7D; --on-ember: #201E1A; --line: #534A3F; --error: #F2B8B5; color-scheme: dark;
  }
}
:root[data-theme="dark"] {
  --canvas: #201E1A; --surface: #292620; --raised: #35312A; --ink: #F2EADF; --secondary: #C0B5A6;
  --ember: #FFAB7D; --on-ember: #201E1A; --line: #534A3F; --error: #F2B8B5; color-scheme: dark;
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--canvas); color: var(--ink); font: 400 16px/1.5 var(--font); }
main { max-width: 1100px; margin: 0 auto; padding: 24px 16px 64px; display: grid; grid-template-columns: minmax(0, 1fr); gap: 32px; }
h1, h2, h3 { font-weight: 500; line-height: 1.25; margin: 0; text-wrap: balance; }
h1 { font-size: 28px; } h2 { font-size: 21px; } h3 { font-size: 17px; }
p { margin: 0; max-width: 68ch; }
a { color: var(--ember); }
a:focus-visible, summary:focus-visible { outline: 2px solid var(--ember); outline-offset: 2px; }
.secondary { color: var(--secondary); }
.num { font-variant-numeric: tabular-nums; }
section { display: grid; grid-template-columns: minmax(0, 1fr); gap: 12px; }
header { display: grid; gap: 8px; }
.scroll { overflow-x: auto; }
table { border-collapse: collapse; width: 100%; font-size: 14px; }
th, td { text-align: left; padding: 8px 12px; border-bottom: 1px solid var(--line); vertical-align: top; }
th { font-weight: 500; color: var(--secondary); }
td.num, th.num { text-align: right; }
.panel { background: var(--surface); border: 1px solid var(--line); border-radius: 12px; padding: 16px; }
.call { border-color: var(--ember); }
.call ul { margin: 8px 0 0; padding-left: 20px; }
.cols { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 16px; align-items: start; }
.col { display: grid; gap: 12px; min-width: 0; }
.col > h3 { color: var(--secondary); font-size: 14px; }
.card { background: var(--surface); border: 1px solid var(--line); border-radius: 12px; padding: 12px;
  display: grid; gap: 10px; min-width: 0; }
.card img { display: block; max-width: 100%; height: auto; border: 1px solid var(--line); border-radius: 8px;
  justify-self: start; }
.nocap { border: 1px dashed var(--line); border-radius: 8px; padding: 16px; display: grid; gap: 4px;
  background: var(--raised); overflow-wrap: anywhere; }
code { font: 500 13px/1.4 ui-monospace, Menlo, monospace; overflow-wrap: anywhere; }
dl { display: grid; grid-template-columns: max-content 1fr; gap: 2px 12px; margin: 0; font-size: 14px; }
dt { color: var(--secondary); } dd { margin: 0; overflow-wrap: anywhere; }
.chips { display: flex; flex-wrap: wrap; gap: 6px; }
.chip { display: inline-block; font-size: 13px; font-weight: 500; padding: 2px 10px; border-radius: 999px;
  border: 1px solid var(--line); color: var(--ink); }
.chip.winner { background: var(--ember); border-color: var(--ember); color: var(--on-ember); }
.chip.merge { border-color: var(--ink); }
.chip.exception { color: var(--secondary); }
.chip.delete { border-color: var(--error); color: var(--error); }
.chip.adopted { border-color: var(--ink); }
.chip.notable { border-style: dashed; border-color: var(--ember); color: var(--ember); }
.chip.byname { border-style: dotted; color: var(--secondary); }
code.vid { color: var(--secondary); font-size: 12px; }
details { border: 1px solid var(--line); border-radius: 8px; padding: 8px 12px; background: var(--surface); }
summary { cursor: pointer; font-weight: 500; }
ul.plain { margin: 8px 0 0; padding-left: 20px; }
@media (max-width: 720px) { .cols { grid-template-columns: minmax(0, 1fr); } h1 { font-size: 24px; } }
@media (prefers-reduced-motion: reduce) { * { scroll-behavior: auto; } }
"""


class BuildError(Exception):
    pass


def e(value) -> str:
    return escape(str(value), quote=True)


def load(path: Path, what: str):
    if not path.is_file():
        raise BuildError(f"missing {what}: {path}")
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except ValueError as err:
        raise BuildError(f"{path.name}: malformed JSON ({err})")


def family_name(fid: str) -> str:
    return NAMES.get(fid, fid)


def page(title: str, description: str, body: str) -> str:
    return (f'<!DOCTYPE html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n'
            f'<meta name="viewport" content="width=device-width, initial-scale=1">\n<title>{e(title)}</title>\n'
            f'<meta name="claude:search" content="{e(description)}">\n<style>{CSS}</style>\n</head>\n'
            f'<body>\n<main>\n{body}\n</main>\n</body>\n</html>\n')


class Span(str):
    """A text cell (already-escaped HTML) that spans several columns and is never numeric."""
    def __new__(cls, text: str, cols: int):
        obj = super().__new__(cls, text)
        obj.cols = cols
        return obj


def table(head: list, rows: list, num_from: int = 1) -> str:
    """Cells are already-escaped HTML; columns from num_from on are numeric, except a Span cell."""
    def cell(tag, i, text):
        if isinstance(text, Span):
            return f'<{tag} colspan={text.cols}>{text}</{tag}>'
        return f'<{tag}{" class=num" if i >= num_from else ""}>{text}</{tag}>'
    out = ["<div class=\"scroll\"><table>", "<thead><tr>" + "".join(cell("th", i, h) for i, h in enumerate(head)) + "</tr></thead><tbody>"]
    for row in rows:
        out.append("<tr>" + "".join(cell("td", i, c) for i, c in enumerate(row)) + "</tr>")
    out.append("</tbody></table></div>")
    return "\n".join(out)


# ---- sweep checks ----------------------------------------------------------------------------------------------

def platform_total(sweep: dict, fid: str, platform: str) -> int:
    return sum(sweep.get("totals", {}).get(fid, {}).get(platform, {}).values())


def validate_family(path: Path, fid: str, data) -> None:
    if not isinstance(data, dict):
        raise BuildError(f"{path.name}: expected a JSON object")
    if data.get("family") != fid:
        raise BuildError(f"{path.name}: \"family\" is {data.get('family')!r}, expected {fid!r}")
    if not isinstance(data.get("variants"), list) or not isinstance(data.get("use_cases", []), list):
        raise BuildError(f"{path.name}: \"variants\" and \"use_cases\" must be lists")
    for uc in data.get("use_cases", []):
        if not isinstance(uc, dict) or not isinstance(uc.get("id"), str):
            raise BuildError(f"{path.name}: a use case has no string id: {uc!r}")
    ids = set()
    for i, v in enumerate(data["variants"]):
        if not isinstance(v, dict):
            raise BuildError(f"{path.name}: variant #{i} is not an object")
        label = f"{path.name}: variant {v.get('id', f'#{i}')!r}"
        for key in ("id", "platform", "use_case"):
            if not isinstance(v.get(key), str) or not v[key]:
                raise BuildError(f"{label}: missing or invalid {key!r}")
        if not isinstance(v.get("uses"), int) or isinstance(v.get("uses"), bool):
            raise BuildError(f"{label}: \"uses\" must be an integer, got {v.get('uses')!r}")
        if "not_this_family" in v:
            if not isinstance(v["not_this_family"], bool):
                raise BuildError(f"{label}: \"not_this_family\" must be true or false, got {v['not_this_family']!r}")
            if v["not_this_family"] and v.get("outcome") != "exception":
                raise BuildError(f"{label}: \"not_this_family\" is only valid with \"outcome\": \"exception\"")
        if "adopted_uses" in v:
            n = v["adopted_uses"]
            if not isinstance(n, int) or isinstance(n, bool) or n < 0:
                raise BuildError(f"{label}: \"adopted_uses\" must be a non-negative integer, got {n!r}")
            if v.get("outcome") != "winner":
                raise BuildError(f"{label}: \"adopted_uses\" is only valid on a variant with \"outcome\": \"winner\"")
        if v["id"] in ids:
            raise BuildError(f"{label}: duplicate variant id")
        ids.add(v["id"])
    for v in data["variants"]:
        if v.get("merge_into") is not None and v["merge_into"] not in ids:
            raise BuildError(f"{path.name}: variant {v['id']!r}: merge_into {v['merge_into']!r} names no variant "
                             f"in the family")


def check_merge_targets(path: Path, data: dict) -> None:
    """--strict: a merge target on the same page must be a winner on the same platform."""
    by_id = {v["id"]: v for v in data["variants"]}
    for v in data["variants"]:
        target = by_id.get(v.get("merge_into")) if v.get("merge_into") is not None else None
        if target is None:
            continue
        if target.get("outcome") != "winner":
            raise BuildError(f"{path.name}: variant {v['id']!r}: merge_into {target['id']!r} is a "
                             f"{target.get('outcome')!r}, not a winner")
        if target.get("platform") != v.get("platform"):
            raise BuildError(f"{path.name}: variant {v['id']!r} ({v.get('platform')}): merge_into {target['id']!r} "
                             f"is on platform {target.get('platform')!r}; use merge_into null and name the target "
                             f"in the reason")


def check_sums(fid: str, data: dict, sweep: dict) -> None:
    for platform, label in PLATFORMS:
        have = sum(v.get("uses", 0) for v in data.get("variants", []) if v.get("platform") == platform)
        want = platform_total(sweep, fid, platform)
        if have != want:
            raise BuildError(f"family {fid!r}, platform {platform}: variants add up to {have} uses but "
                             f"sweep.json totals {want}")
    for v in data.get("variants", []):
        if v.get("platform") not in ("ios", "android"):
            raise BuildError(f"family {fid!r}: variant {v.get('id')!r} has platform {v.get('platform')!r} "
                             f"(must be ios or android)")


# ---- family page -----------------------------------------------------------------------------------------------

class Images:
    """Copies crops into one page's img/ folder, once each, with unique names."""
    def __init__(self, base: Path, folder: Path, fid: str = ""):
        self.base, self.folder, self.fid, self.map = base, folder, fid, {}

    def add(self, crop: str, vid: str = "") -> str:
        if crop in self.map:
            return self.map[crop]
        where = f"family {self.fid!r}, variant {vid!r}: crop {crop!r}"
        if not isinstance(crop, str) or Path(crop).is_absolute():
            raise BuildError(f"{where} must be a relative path inside crops/")
        if Path(crop).suffix.lower() not in CROP_SUFFIXES:
            raise BuildError(f"{where} must be a .jpg, .jpeg, .png or .webp file")
        root = (self.base / "crops").resolve()
        src = (self.base / crop).resolve()
        if not src.is_relative_to(root):
            raise BuildError(f"{where} resolves outside {root}")
        if not src.is_file():
            raise BuildError(f"{where} not found: {src}")
        name, n = src.name, 1
        while name in self.map.values():
            n += 1
            name = f"{src.stem}-{n}{src.suffix}"
        (self.folder / "img").mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, self.folder / "img" / name)
        self.map[crop] = f"img/{name}"
        return self.map[crop]


def is_name_only(v: dict) -> bool:
    return v.get("not_this_family") is True


def named_elsewhere(reason: str, elsewhere: dict):
    """The first variant id in the reason that lives on another family's page, as (id, family id), or None."""
    for word in re.findall(r"[\w-]+", reason or ""):
        if word in elsewhere:
            return word, elsewhere[word]
    return None


def outcome_chip(v: dict, by_id: dict, elsewhere: dict) -> str:
    outcome = v.get("outcome")
    label = {"winner": "Winner", "exception": "Exception", "delete": "Delete"}.get(outcome)
    if is_name_only(v):
        label, outcome = "Matched by name only", "byname"
    elif outcome == "merge" and v.get("merge_into") is None:
        label = "Merge into a variant on another page"
        found = named_elsewhere(v.get("reason", ""), elsewhere)
        if found:
            label += f": {found[0]} ({family_name(found[1])})"
    elif outcome == "merge":
        target = by_id.get(v.get("merge_into"), {})
        label = f"Merge into {target.get('symbol') or v.get('merge_into')}"
    if label is None:
        label, outcome = str(outcome), "other"
    chips = f'<span class="chip {e(outcome)}">{e(label)}</span>'
    chips += f'<span class="chip uses num">{e(v.get("uses", 0))} uses</span>'
    if v.get("adopted_uses") is not None:
        chips += f'<span class="chip adopted num">already on the shared component: {e(v["adopted_uses"])} places</span>'
    if v.get("visible_change") == "notable":
        chips += '<span class="chip notable">notable change</span>'
    return f'<div class="chips">{chips}</div>'


def variant_card(v: dict, images: Images, by_id: dict, elsewhere: dict) -> str:
    if v.get("crop"):
        shot = f'<img src="{e(images.add(v["crop"], v.get("id", "")))}" alt="{e(v.get("symbol", ""))} on {e(v["platform"])}">'
    else:
        shot = (f'<div class="nocap"><strong>No capture</strong><code>{e(v.get("symbol", ""))}</code>'
                f'<code class="secondary">{e(v.get("defined_in", ""))}</code></div>')
    meas = v.get("measurements") or {}
    rows = [("Symbol", f'<code>{e(v.get("symbol", ""))}</code>'),
            ("Defined in", f'<code>{e(v.get("defined_in", ""))}</code>'),
            ("Uses", f'<span class="num">{e(v.get("uses", 0))}</span>'),
            ("Surfaces", e(", ".join(v.get("surfaces") or []) or "none")) ]
    rows += [(k, e(val)) for k, val in meas.items()]
    dl = "<dl>" + "".join(f"<dt>{e(k)}</dt><dd>{val}</dd>" for k, val in rows) + "</dl>"
    vid = v.get("id", "")
    return (f'<article class="card" id="{e(vid)}"><code class="vid">{e(vid)}</code>{shot}'
            f'{outcome_chip(v, by_id, elsewhere)}<p>{e(v.get("reason", ""))}</p>{dl}</article>')


def family_page(fid: str, data: dict, base: Path, folder: Path, links: dict, elsewhere: dict = None) -> str:
    """elsewhere maps variant ids on other families' pages to their family id."""
    images = Images(base, folder, fid)
    by_id = {v["id"]: v for v in data.get("variants", [])}
    elsewhere = {k: f for k, f in (elsewhere or {}).items() if k not in by_id}
    name = family_name(fid)
    head = f"<header><h1>{e(name)}</h1><p>{e(data.get('summary', ''))}</p>"
    if links.get("index"):
        head = (f'<p><a href="{e(links["index"])}">Back to the inventory</a></p>') + head
    head += "</header>"
    parts = [head]
    if data.get("open_for_creator"):
        items = "".join(f"<li>{e(x)}</li>" for x in data["open_for_creator"])
        parts.append(f'<section class="panel call"><h2>Needs your call</h2><ul>{items}</ul></section>')
    variants = [v for v in data.get("variants", []) if not is_name_only(v)]
    by_name = [v for v in data.get("variants", []) if is_name_only(v)]
    seen = set()
    for uc in data.get("use_cases", []):
        seen.add(uc["id"])
        parts.append(use_case_section(uc, [v for v in variants if v.get("use_case") == uc["id"]], images, by_id,
                                      elsewhere, f"uc-{uc['id']}"))
    stray = [v for v in variants if v.get("use_case") not in seen]
    if stray:  # internal section id; use case sections are all "uc-<id>", so this cannot collide
        parts.append(use_case_section({"name": "Other", "what": "Variants whose use case is not listed"}, stray,
                                      images, by_id, elsewhere, "unlisted-variants"))
    if by_name:
        cols = []
        for platform, label in PLATFORMS:
            cards = "".join(variant_card(v, images, by_id, elsewhere) for v in by_name if v["platform"] == platform)
            cols.append(f'<div class="col"><h3>{label}</h3>{cards or "<p class=secondary>No variants.</p>"}</div>')
        parts.append('<section id="not-this-family"><details><summary>Matched by name, not part of this family '
                     f'({len(by_name)})</summary><p class="secondary">These hits match a pattern by name only. They '
                     f'count in the totals but are left out of the outcome counts.</p><div class="cols">'
                     f'{"".join(cols)}</div></details></section>')
    tokens = data.get("proposed_tokens") or []
    if tokens:
        rows = [(f"<code>{e(t.get('name'))}</code>", e(t.get("value")), e(t.get("covers_uses")), e(t.get("of")))
                for t in tokens]
        parts.append("<section><h2>Proposed tokens</h2>" + table(["Token", "Value", "Uses covered", "Of"], rows) +
                     "</section>")
    return page(f"{INDEX_TITLE}: {name}", f"A review page for the {name.lower()} in the Senko iOS and Android apps. "
                "Each variant found in code is shown with its screenshot, counts and proposed outcome, in the "
                "paper and ember look of the app.", "\n".join(parts))


def use_case_section(uc: dict, variants: list, images: Images, by_id: dict, elsewhere: dict, anchor: str) -> str:
    cols = []
    for platform, label in PLATFORMS:
        cards = "".join(variant_card(v, images, by_id, elsewhere) for v in variants if v["platform"] == platform)
        cols.append(f'<div class="col"><h3>{label}</h3>{cards or "<p class=secondary>No variants.</p>"}</div>')
    return (f'<section id="{e(anchor)}"><h2>{e(uc.get("name", uc.get("id", "")))}</h2>'
            f'<p class="secondary">{e(uc.get("what", ""))}</p><div class="cols">{"".join(cols)}</div></section>')


# ---- index -----------------------------------------------------------------------------------------------------

def frac(c: dict) -> str:
    return f'{c.get("captured", 0)} / {c.get("expected", 0)}'


def group_missing(missing: list) -> list:
    groups = {}
    for m in missing:
        groups.setdefault(m.get("reason") or "No reason recorded", []).append(m)
    return sorted(groups.items(), key=lambda kv: -len(kv[1]))


SAMPLE_LABELS = {"rtl": "RTL sample", "largest-text": "largest-text sample"}


def by_screen(items: list) -> dict:
    out = {}
    for m in items:
        out.setdefault((m["surface"], m["screen"]), []).append(m)
    return out


def describe_missing(group: list) -> str:
    """One line per screen: 'ios ipad: populated light, dark; empty dark / android phone: RTL sample'."""
    devices = {}
    for m in group:
        slot = devices.setdefault(f"{m['platform']} {m['device']}", {})
        if m.get("sample"):
            slot.setdefault(SAMPLE_LABELS.get(m["sample"], f"{m['sample']} sample"), [])
        else:
            slot.setdefault(m.get("state") or "", []).append(m.get("appearance") or "")
    parts = []
    for device, slot in sorted(devices.items()):
        what = "; ".join(f"{k} {', '.join(v)}".strip() if v else k for k, v in slot.items())
        parts.append(f"{device}: {what}")
    return " / ".join(parts)


def index_page(analysed: dict, absent: list, sweep: dict, coverage: dict, manifest: dict, links: dict) -> str:
    parts = [f"<header><h1>{INDEX_TITLE}</h1><p class=\"secondary\">What the iOS and Android apps use today, family by family, "
             "with the variant proposed to win in each use case. Counts come from the code sweep; screenshots "
             "come from the capture walk.</p></header>"]
    # totals
    rows = []
    for fid in FAMILIES:
        cells = [e(family_name(fid))]
        for platform, _ in PLATFORMS:
            t = sweep.get("totals", {}).get(fid, {}).get(platform, {})
            cells += [str(t.get(k, 0)) for k in KINDS]
        rows.append(cells)
    parts.append("<section><h2>Counts in code</h2><p class=\"secondary\">Declared custom controls, uses of platform or "
                 "shared controls, and literal values that should come from a token.</p>" +
                 table(["Family"] + [f"{l} {k}" for _, l in PLATFORMS for k in KINDS], rows) + "</section>")
    # families
    rows = []
    for fid in FAMILIES:
        label = e(family_name(fid))
        if links.get(fid):
            label = f'<a href="{e(links[fid])}">{label}</a>'
        data = analysed.get(fid)
        if data is None:
            rows.append([label, "Not analysed yet", "", "", "", "", ""])
            continue
        v = [x for x in data.get("variants", []) if not is_name_only(x)]
        count = {o: sum(1 for x in v if x.get("outcome") == o) for o in OUTCOMES}
        rows.append([label, "Analysed", str(len(v))] + [str(count[o]) for o in OUTCOMES] +
                    [str(len(data.get("open_for_creator") or []))])
    parts.append("<section><h2>Families</h2>" + table(
        ["Family", "Status", "Variants", "Winners", "Merges", "Exceptions", "Deletes", "Open questions"],
        [r + [""] * (8 - len(r)) for r in rows], num_from=2) + "</section>")
    # uncaptured variants
    uncaptured = [(fid, v) for fid, d in analysed.items() for v in d.get("variants", []) if not v.get("crop") and not is_name_only(v)]
    if uncaptured:
        items = "".join(f"<li>{e(family_name(fid))}: <code>{e(v['id'])}</code> ({e(v['platform'])}), "
                        f"<code>{e(v.get('symbol', ''))}</code></li>" for fid, v in uncaptured)
        parts.append(f"<section><h2>Seen in code, not captured</h2><p class=\"secondary\">These variants have no "
                     f"screenshot.</p><ul class=plain>{items}</ul></section>")
    # coverage
    per = coverage.get("per_surface", {})
    rows = []
    for s in manifest.get("surfaces", []):
        if not s.get("in_scope"):
            continue
        if not s.get("screens"):
            rows.append([e(s.get("name", s["id"])), Span("shared code, no screens of its own", len(PLATFORMS))])
            continue
        p = per.get(s["id"], {})
        rows.append([e(s.get("name", s["id"]))] + [frac(p.get(pl, {})) for pl, _ in PLATFORMS])
    sm = coverage.get("samples", {})
    parts.append("<section><h2>Surface coverage</h2><p class=\"secondary\">Captured over expected, "
                 f"{coverage.get('captured', 0)} / {coverage.get('expected', 0)} in total "
                 f"(plus {frac(sm)} text-size and right-to-left samples).</p>" +
                 table(["Surface", "iOS captured / expected", "Android captured / expected"], rows) + "</section>")
    out = [s for s in manifest.get("surfaces", []) if not s.get("in_scope")]
    if out:
        items = "".join(f"<li><strong>{e(s.get('name', s['id']))}</strong>: {e(s.get('reason', ''))}</li>" for s in out)
        parts.append(f"<section><h2>Not in 1.0</h2><ul class=plain>{items}</ul></section>")
    missing = coverage.get("missing", [])
    if missing:
        names = {x["id"]: x.get("name", x["id"]) for x in manifest.get("surfaces", [])}
        blocks = []
        for reason, items in group_missing(missing):
            rows = []
            for (surface, screen), group in sorted(by_screen(items).items()):
                rows.append([e(names.get(surface, surface)), f"<code>{e(screen)}</code>", e(describe_missing(group)),
                             str(len(group))])
            blocks.append(f"<details><summary>{e(reason)} ({len(items)})</summary>" +
                          table(["Surface", "Screen", "Missing", "Count"], rows, num_from=3) + "</details>")
        parts.append("<section><h2>Not captured</h2><p class=\"secondary\">Missing captures, grouped by the reason "
                     f"recorded for them. {len(missing)} in all.</p>" + "".join(blocks) + "</section>")
    for key, title in (("stale_notes", "Stale walk notes"), ("unexpected", "Captures the manifest does not expect")):
        if coverage.get(key):
            items = "".join(f"<li>{e(x)}</li>" for x in coverage[key])
            parts.append(f"<section><h2>{title}</h2><ul class=plain>{items}</ul></section>")
    return page(INDEX_TITLE, "An index of the Senko Style 1.0 inventory of iOS and Android interface controls: "
                "counts from the code, screenshot coverage, and a list of families to review. Paper and ember look.",
                "\n".join(parts))


# ---- main ------------------------------------------------------------------------------------------------------

def guard_out(out: Path, base: Path) -> None:
    if out == base or out in base.parents or out == REPO or out in REPO.parents:
        raise BuildError(f"refusing --out {out}: it is the base folder, an ancestor of it, or the repo root")
    if out.exists() and (not out.is_dir() or (any(out.iterdir()) and not (out / MARKER).is_file())):
        raise BuildError(f"refusing --out {out}: it exists, is not empty and has no {MARKER} marker "
                         f"(not made by this script)")


def build(args) -> dict:
    base, out = args.base, args.out
    sweep = load(args.sweep or base / "sweep.json", "sweep.json")
    coverage = load(args.coverage or base / "coverage.json", "coverage.json")
    manifest = load(args.manifest, "surface manifest")
    links = load(args.links, "links file") if args.links else {}
    famdir = args.families or base / "families"
    analysed = {}
    if famdir.is_dir():
        for path in sorted(famdir.glob("*.json")):
            if path.stem not in FAMILIES:
                raise BuildError(f"{path.name}: not a known family id")
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except ValueError as err:
                raise BuildError(f"{path.name}: malformed JSON ({err})")
            validate_family(path, path.stem, data)
            if args.strict:
                check_merge_targets(path, data)
            analysed[path.stem] = data
    analysed = {fid: analysed[fid] for fid in FAMILIES if fid in analysed}
    absent = [fid for fid in FAMILIES if fid not in analysed]
    if args.strict and absent:
        raise BuildError("no analysis file for: " + ", ".join(absent))
    for fid, data in analysed.items():
        check_sums(fid, data, sweep)
    guard_out(out, base)
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    (out / MARKER).write_text("Generated by scripts/style/build_inventory.py; safe to delete and rebuild.\n")
    pages = []

    def emit(pid: str, title: str, html: str, folder: Path):
        (folder).mkdir(parents=True, exist_ok=True)
        (folder / "index.html").write_text(html, encoding="utf-8")
        files = [{"as": "index.html", "path": str(folder / "index.html")}]
        files += [{"as": f"img/{p.name}", "path": str(p)} for p in sorted((folder / "img").glob("*"))] \
            if (folder / "img").is_dir() else []
        size = sum(Path(f["path"]).stat().st_size for f in files)
        if len(files) > args.max_files or size > args.max_bytes:
            raise BuildError(f"page {pid!r} has {len(files)} files and {size} bytes (limits {args.max_files} files, "
                             f"{args.max_bytes} bytes): split the family into two pages or shrink its crops")
        pages.append({"id": pid, "title": title, "dir": str(folder), "files": files, "bytes": size})

    emit("index", INDEX_TITLE, index_page(analysed, absent, sweep, coverage, manifest, links), out / "index")
    home = {v["id"]: fid for fid, data in analysed.items() for v in data.get("variants", [])}
    for fid, data in analysed.items():
        folder = out / fid
        folder.mkdir(parents=True, exist_ok=True)
        emit(fid, f"{INDEX_TITLE}: {family_name(fid)}", family_page(fid, data, base, folder, links, home), folder)
    publish = {"pages": pages}
    (out / "publish.json").write_text(json.dumps(publish, indent=2) + "\n", encoding="utf-8")
    return publish


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--out", type=Path, default=REPO / "build/style/site")
    parser.add_argument("--base", type=Path, default=REPO / "build/style", help="folder with sweep.json, coverage.json, families/, crops/")
    parser.add_argument("--manifest", type=Path, default=REPO / "scripts/style/surfaces.json")
    parser.add_argument("--sweep", type=Path)
    parser.add_argument("--coverage", type=Path)
    parser.add_argument("--families", type=Path)
    parser.add_argument("--links", type=Path, help="JSON {family or index: url}")
    parser.add_argument("--strict", action="store_true", help="fail when a family has no analysis file")
    parser.add_argument("--max-files", type=int, default=MAX_FILES)
    parser.add_argument("--max-bytes", type=int, default=MAX_BYTES)
    args = parser.parse_args()
    args.out, args.base = args.out.resolve(), args.base.resolve()
    try:
        publish = build(args)
    except BuildError as err:
        print(f"error: {err}", file=sys.stderr)
        return 1
    for p in publish["pages"]:
        print(f"{p['id']}: {len(p['files'])} files, {p['bytes']} bytes")
    print(f"wrote {args.out / 'publish.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
