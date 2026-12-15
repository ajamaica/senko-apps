#!/usr/bin/env python3
"""Tests for build_inventory.py: fixture sweep.json, coverage.json, surfaces.json, families and crops in a temp dir.

    python3 scripts/style/test_build_inventory.py
"""
import copy
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "build_inventory.py"

SWEEP = {"uses": [], "totals": {
    "buttons": {"ios": {"declares": 2, "uses": 28, "literal": 0}, "android": {"declares": 0, "uses": 20, "literal": 0}},
    "cards": {"ios": {"declares": 1, "uses": 4, "literal": 0}, "android": {"declares": 1, "uses": 3, "literal": 0}}}}
SURFACES = {"device_notes": {}, "surfaces": [
    {"id": "files", "name": "Files", "in_scope": True, "screens": [{"id": "files-list"}]},
    {"id": "shared-theme", "name": "Theme", "in_scope": True, "shared": True, "screens": []},
    {"id": "watch", "name": "Watch app", "in_scope": False, "reason": "Spec: Watch is out of Style 1.0."}]}
COVERAGE = {"expected": 10, "captured": 7, "samples": {"expected": 2, "captured": 1},
            "per_surface": {"files": {"ios": {"expected": 6, "captured": 4}, "android": {"expected": 4, "captured": 3}}},
            "missing": [{"platform": "ios", "device": "ipad", "surface": "files", "screen": "files-list",
                         "state": "populated", "appearance": "light", "reason": "No iPad device type on 27.1"},
                        {"platform": "android", "device": "phone", "surface": "files", "screen": "files-empty",
                         "state": "empty", "appearance": "dark", "reason": "Needs a clean account"},
                        {"platform": "ios", "device": "ipad", "surface": "files", "screen": "files-list",
                         "state": "populated", "appearance": "dark", "reason": "No iPad device type on 27.1"},
                        {"platform": "ios", "device": "ipad", "surface": "files", "screen": "files-list",
                         "state": None, "appearance": None, "sample": "rtl",
                         "reason": "No iPad device type on 27.1"}],
            "unexpected": [], "stale_notes": [], "zero_capture_surfaces": []}


def variant(vid, platform, uses, crop="crops/buttons/a.jpg", use_case="primary-action", **extra):
    base = {"id": vid, "platform": platform, "use_case": use_case, "symbol": "SuiteButton",
            "defined_in": "src/x/Suite.swift:12", "uses": uses, "surfaces": ["files"],
            "measurements": {"height": 44}, "crop": crop, "outcome": "winner", "merge_into": None,
            "reason": "Closest to the approved look.", "visible_change": "none"}
    base.update(extra)
    return base


BUTTONS = {"family": "buttons", "summary": "Three sentences here.",
           "use_cases": [{"id": "primary-action", "name": "Primary action", "what": "The one thing the screen is for"}],
           "variants": [variant("ios-a", "ios", 30), variant("android-a", "android", 20, crop="crops/buttons/b.jpg")],
           "proposed_tokens": [], "open_for_creator": []}


class Build(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.addCleanup(self.tmp.cleanup)
        self.base = self.root / "build/style"
        (self.base / "families").mkdir(parents=True)
        (self.base / "crops/buttons").mkdir(parents=True)
        for name in ("a.jpg", "b.jpg"):
            (self.base / "crops/buttons" / name).write_bytes(b"\xff\xd8fake" + name.encode())
        self.write("sweep.json", SWEEP)
        self.write("coverage.json", COVERAGE)
        self.surfaces = self.root / "surfaces.json"
        self.surfaces.write_text(json.dumps(SURFACES))
        self.out = self.base / "site"

    def write(self, name, data):
        (self.base / name).write_text(json.dumps(data))

    def family(self, data, name="buttons"):
        self.write(f"families/{name}.json", data)

    def run_build(self, *extra):
        return subprocess.run([sys.executable, str(SCRIPT), "--out", str(self.out), "--base", str(self.base),
                               "--manifest", str(self.surfaces), *extra], capture_output=True, text=True)

    def index(self):
        return (self.out / "index/index.html").read_text()

    def test_counts_come_from_sweep(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["uses"] = 29
        self.family(data)
        result = self.run_build()
        self.assertNotEqual(result.returncode, 0)
        for needle in ("buttons", "ios", "29", "30"):
            self.assertIn(needle, result.stderr)
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0, self.run_build().stderr)

    def test_variant_without_crop_gets_a_no_capture_tile(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["crop"] = None
        self.family(data)
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stderr)
        page = (self.out / "buttons/index.html").read_text()
        self.assertIn("no capture", page.lower())
        self.assertIn("SuiteButton", page)
        self.assertIn("src/x/Suite.swift:12", page)
        index = self.index()
        self.assertIn("seen in code, not captured", index.lower())
        self.assertIn("ios-a", index)

    def test_index_lists_every_surface_with_expected_and_captured(self):
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0)
        index = self.index()
        section = index.split("<h2>Surface coverage</h2>")[1].split("</section>")[0]
        self.assertRegex(section, r"<td>Files</td>\s*<td class=num>4 / 6</td>\s*<td class=num>3 / 4</td>")
        self.assertIn("7 / 10", section)
        self.assertRegex(section, r"<td>Theme</td>\s*<td colspan=2>shared code, no screens of its own</td>")
        self.assertNotIn("0 / 0", section)

    def test_index_lists_not_in_1_0_and_not_captured_with_reasons(self):
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0)
        index = self.index()
        self.assertIn("Watch app", index)
        self.assertIn("Watch is out of Style 1.0", index)
        self.assertIn("No iPad device type on 27.1", index)
        self.assertIn("Needs a clean account", index)
        self.assertIn("files-empty", index)
        self.assertIn("No iPad device type on 27.1 (3)", index)
        self.assertIn("ios ipad: populated light, dark; RTL sample", index)
        self.assertIn("RTL sample", index)

    def test_page_over_60_mib_or_250_files_fails_with_a_split_hint(self):
        self.family(BUTTONS)
        result = self.run_build("--max-files", "2")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("buttons", result.stderr)
        self.assertIn("split", result.stderr)
        result = self.run_build("--max-bytes", "10")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("split", result.stderr)

    def test_html_escapes_source_text(self):
        data = copy.deepcopy(BUTTONS)
        data["summary"] = "Uses <script>alert(1)</script> badly"
        data["variants"][0]["symbol"] = "Foo<T>"
        data["variants"][0]["reason"] = "<b>bold</b> & more"
        data["variants"][0]["measurements"] = {'k"><i>': 'v"><u>'}
        data["variants"][0]["surfaces"] = ["<s>x</s>"]
        data["variants"][1].update(symbol='Bar"><img src=x onerror=1>', outcome="merge", merge_into="ios-a",
                                   id="android-a")
        data["variants"][0]["defined_in"] = "a/<Evil>.swift:1"
        self.family(data)
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stderr)
        page = (self.out / "buttons/index.html").read_text()
        for raw in ("<script", "Foo<T>", "<b>bold", "<i>", "<u>", "<s>x", "<img src=x", "<Evil>"):
            self.assertNotIn(raw, page)
        for escaped in ("Foo&lt;T&gt;", "&lt;script&gt;", "&lt;b&gt;bold", "k&quot;&gt;&lt;i&gt;",
                        "v&quot;&gt;&lt;u&gt;", "Bar&quot;&gt;&lt;img", "&lt;Evil&gt;"):
            self.assertIn(escaped, page)
        self.assertRegex(page, r"Merge into Foo&lt;T&gt;")  # the target's symbol, escaped
        self.assertNotRegex(page, r'alt="[^"]*"[^>]*onerror')

    def test_absent_family_is_listed_not_analysed(self):
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0)
        index = self.index()
        self.assertIn("not analysed yet", index.lower())
        self.assertIn("Colours", index)
        self.assertTrue((self.out / "buttons/index.html").is_file())
        self.assertFalse((self.out / "colours").exists())

    def test_strict_fails_on_absent_family(self):
        self.family(BUTTONS)
        result = self.run_build("--strict")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("colours", result.stderr)

    def test_no_external_requests(self):
        self.family(BUTTONS)
        links = self.base / "published.json"
        links.write_text(json.dumps({"buttons": "https://example.test/buttons"}))
        self.assertEqual(self.run_build("--links", str(links)).returncode, 0)
        index = self.index()
        self.assertIn('href="https://example.test/buttons"', index)
        for path in self.out.rglob("*.html"):
            text = path.read_text()
            text = text.replace('href="https://example.test/buttons"', "")
            self.assertEqual(re.findall(r'(?:src|href)\s*=\s*"https?:', text), [], path)
            self.assertNotRegex(text, r"url\(\s*['\"]?https?:")
            self.assertNotIn("@import", text)
        self.assertNotIn("https://", (self.out / "buttons/index.html").read_text())
        links.write_text(json.dumps({"index": "https://example.test/index"}))
        self.assertEqual(self.run_build("--links", str(links)).returncode, 0)
        self.assertIn("https://example.test/index", (self.out / "buttons/index.html").read_text())

    def test_publish_json_lists_every_file_with_absolute_paths(self):
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0)
        publish = json.loads((self.out / "publish.json").read_text())
        pages = {p["id"]: p for p in publish["pages"]}
        self.assertEqual(list(pages), ["index", "buttons"])
        self.assertEqual(pages["index"]["title"], "Senko Style 1.0 inventory")
        self.assertEqual(pages["buttons"]["title"], "Senko Style 1.0 inventory: Buttons")
        page = pages["buttons"]
        names = [f["as"] for f in page["files"]]
        self.assertEqual(names[0], "index.html")
        self.assertEqual(len([n for n in names if n.startswith("img/")]), 2)
        for f in page["files"]:
            self.assertTrue(Path(f["path"]).is_absolute())
            self.assertTrue(Path(f["path"]).is_file())
        self.assertEqual(page["bytes"], sum(Path(f["path"]).stat().st_size for f in page["files"]))
        self.assertTrue(Path(page["dir"]).is_absolute())
        html = (self.out / "buttons/index.html").read_text()
        for n in names:
            if n.startswith("img/"):
                self.assertIn(n, html)

    def test_needs_your_call_and_tokens_and_chips(self):
        data = copy.deepcopy(BUTTONS)
        data["open_for_creator"] = ["Should the destructive button be red?"]
        data["proposed_tokens"] = [{"name": "radius.control", "value": 12, "covers_uses": 181, "of": 399}]
        data["variants"][0].update(outcome="merge", merge_into="android-a", visible_change="notable")
        data["variants"][1].update(outcome="delete")
        data["variants"].append(variant("ios-c", "ios", 0, use_case="elsewhere"))
        data["use_cases"].append({"id": "other", "name": "Another", "what": "x"})
        self.family(data)
        self.assertEqual(self.run_build().returncode, 0)
        page = (self.out / "buttons/index.html").read_text()
        self.assertLess(page.index("Needs your call"), page.index("Primary action"))
        self.assertIn("radius.control", page)
        self.assertIn("181", page)
        self.assertIn("Merge into SuiteButton", page)
        self.assertIn("notable change", page)
        self.assertIn("30 uses", page)
        self.assertIn("20 uses", page)
        ids = re.findall(r'<section id="([^"]+)"', page)
        self.assertEqual(len(ids), len(set(ids)))
        self.assertIn("uc-other", ids)
        self.assertIn("unlisted-variants", ids)

    def test_merge_into_unknown_variant_is_a_build_error(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"][0].update(outcome="merge", merge_into="nope")
        self.family(data)
        result = self.run_build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("nope", result.stderr)
        self.assertNotIn("Traceback", result.stderr)

    def test_crop_outside_crops_dir_is_rejected(self):
        secret = self.root / "secret.png"
        secret.write_bytes(b"secret")
        (self.base / "crops/buttons/link.png").symlink_to(secret)
        (self.base / "other.png").write_bytes(b"x")
        (self.base / "crops/buttons/a.txt").write_bytes(b"x")
        for crop in ("../../../secret.png", str(secret), "crops/buttons/link.png", "other.png",
                     "crops/../other.png", "crops/buttons/a.txt"):
            data = copy.deepcopy(BUTTONS)
            data["variants"][0]["crop"] = crop
            self.family(data)
            result = self.run_build()
            self.assertNotEqual(result.returncode, 0, crop)
            self.assertIn("buttons", result.stderr, crop)
            self.assertIn("ios-a", result.stderr, crop)
            self.assertNotIn("Traceback", result.stderr, crop)
            self.assertFalse(list(self.out.rglob("secret*")), crop)

    def test_out_dir_guard(self):
        self.family(BUTTONS)
        for bad in (self.base, self.root, self.base.parent):
            result = self.run_build_to(bad)
            self.assertNotEqual(result.returncode, 0, bad)
            self.assertIn("refusing", result.stderr)
            self.assertTrue((self.base / "sweep.json").is_file())
        precious = self.root / "precious"
        precious.mkdir()
        (precious / "keep.txt").write_text("keep")
        result = self.run_build_to(precious)
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((precious / "keep.txt").is_file())
        self.assertEqual(self.run_build_to(self.out).returncode, 0)
        self.assertTrue((self.out / ".senko-style-site").is_file())
        self.assertEqual(self.run_build_to(self.out).returncode, 0)  # rebuild over its own output
        empty = self.root / "empty"
        empty.mkdir()
        self.assertEqual(self.run_build_to(empty).returncode, 0)

    def run_build_to(self, out):
        return subprocess.run([sys.executable, str(SCRIPT), "--out", str(out), "--base", str(self.base),
                               "--manifest", str(self.surfaces)], capture_output=True, text=True)

    def test_not_this_family_group_and_counts(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"].append(variant("ios-name", "ios", 0, crop=None, outcome="exception", symbol="NameOnlyButton",
                                        not_this_family=True))
        data["variants"][0]["uses"] = 20
        data["variants"][2]["uses"] = 10
        self.family(data)
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stderr)  # still counts in check_sums (20 + 10 == 30)
        page = (self.out / "buttons/index.html").read_text()
        group = page.split("Matched by name, not part of this family")[1]
        self.assertIn("NameOnlyButton", group)
        self.assertIn("<details>", page.split("Matched by name, not part of this family")[0][-80:])
        self.assertNotIn(" open", page.split("Matched by name, not part of this family")[0][-80:])
        self.assertLess(page.index("Primary action"), page.index("Matched by name"))
        self.assertNotIn("NameOnlyButton", page.split("Matched by name, not part of this family")[0])
        self.assertEqual(page.count("chip exception"), 0)  # a name-only card is not an exception to the family
        self.assertNotIn(">Exception<", group)
        self.assertIn("Matched by name only", group)
        row = re.search(r"<td>Buttons</td>\s*<td>Analysed</td>((?:\s*<td[^>]*>\d+</td>)+)", self.index()).group(1)
        self.assertEqual(re.findall(r">(\d+)<", row), ["2", "2", "0", "0", "0", "0"])

    def test_not_this_family_and_adopted_uses_validation(self):
        def build_with(index, **extra):
            data = copy.deepcopy(BUTTONS)
            data["variants"][index].update(extra)
            self.family(data)
            return self.run_build()
        for extra in ({"not_this_family": True},  # outcome is winner
                      {"not_this_family": "yes", "outcome": "exception"},
                      {"adopted_uses": 3, "outcome": "exception"},
                      {"adopted_uses": -1}, {"adopted_uses": "3"}, {"adopted_uses": True}, {"adopted_uses": 1.5}):
            result = build_with(0, **extra)
            self.assertNotEqual(result.returncode, 0, extra)
            self.assertIn("buttons.json", result.stderr, extra)
            self.assertIn("ios-a", result.stderr, extra)
            self.assertNotIn("Traceback", result.stderr, extra)
        self.assertEqual(build_with(0, adopted_uses=0).returncode, 0)
        self.assertEqual(build_with(0, adopted_uses=12).returncode, 0)
        self.assertEqual(build_with(0, outcome="exception", not_this_family=True).returncode, 0)
        self.assertEqual(build_with(0, outcome="exception", not_this_family=False).returncode, 0)

    def test_adopted_uses_chip(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["adopted_uses"] = 12
        self.family(data)
        self.assertEqual(self.run_build().returncode, 0)
        page = (self.out / "buttons/index.html").read_text()
        self.assertIn("already on the shared component: 12 places", page)
        self.assertEqual(page.count("already on the shared component"), 1)
        self.assertIn("30 uses", page)

    def test_card_shows_variant_id_and_is_an_anchor(self):
        self.family(BUTTONS)
        self.assertEqual(self.run_build().returncode, 0)
        page = (self.out / "buttons/index.html").read_text()
        for vid in ("ios-a", "android-a"):
            self.assertIn(f'<article class="card" id="{vid}">', page)
            self.assertIn(f'<code class="vid">{vid}</code>', page)
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["id"] = 'ios-"><b>x'
        self.family(data)
        self.assertEqual(self.run_build().returncode, 0)
        page = (self.out / "buttons/index.html").read_text()
        self.assertNotIn('"><b>x', page)
        self.assertIn('id="ios-&quot;&gt;&lt;b&gt;x"', page)

    def test_merge_to_another_page_names_the_target_from_the_reason(self):
        cards = copy.deepcopy(BUTTONS)
        cards["family"] = "cards"
        cards["variants"] = [variant("ios-card-win", "ios", 5, crop=None), variant("android-c", "android", 4, crop=None)]
        data = copy.deepcopy(BUTTONS)
        data["variants"].append(variant("ios-b", "ios", 0, outcome="merge", merge_into=None,
                                        reason="Same job as ios-card-win on the Cards page, not ios-a here."))
        data["variants"].append(variant("ios-d", "ios", 0, outcome="merge", merge_into=None,
                                        reason="Decided on the Cards page."))
        self.family(data)
        self.family(cards, "cards")
        self.assertEqual(self.run_build().returncode, 0)
        page = (self.out / "buttons/index.html").read_text()
        self.assertIn("Merge into a variant on another page: ios-card-win (Cards)", page)
        self.assertEqual(page.count("Merge into a variant on another page"), 2)
        self.assertNotIn("Merge into another variant", page)

    def test_strict_merge_into_must_be_a_winner_on_the_same_platform(self):
        sys.path.insert(0, str(SCRIPT.parent))
        from families import FAMILIES
        for fid in FAMILIES:
            if fid != "buttons":
                self.family(dict(BUTTONS, family=fid, variants=[], use_cases=[]), fid)
            if fid == "cards":
                self.family(dict(BUTTONS, family=fid, variants=[variant("ios-c", "ios", 5), variant("android-c", "android", 4)]), fid)
        def build_with(extra_variant, *flags):
            data = copy.deepcopy(BUTTONS)
            data["variants"][0]["uses"] = 30 - extra_variant.get("uses", 0) if extra_variant.get("platform") == "ios" else 30
            data["variants"][1]["uses"] = 20 - extra_variant.get("uses", 0) if extra_variant.get("platform") == "android" else 20
            data["variants"].append(extra_variant)
            self.family(data)
            return self.run_build(*flags)
        cross = variant("android-m", "android", 2, outcome="merge", merge_into="ios-a")
        result = build_with(cross, "--strict")
        self.assertNotEqual(result.returncode, 0)
        for needle in ("buttons.json", "android-m", "ios-a", "platform"):
            self.assertIn(needle, result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(build_with(cross).returncode, 0)  # only --strict checks the target
        loser = variant("ios-m", "ios", 2, outcome="merge", merge_into="ios-x")
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["uses"] = 26
        data["variants"] += [loser, variant("ios-x", "ios", 2, outcome="exception")]
        self.family(data)
        result = self.run_build("--strict")
        self.assertNotEqual(result.returncode, 0)
        for needle in ("ios-m", "ios-x", "winner"):
            self.assertIn(needle, result.stderr)
        good = variant("ios-m", "ios", 2, outcome="merge", merge_into="ios-a")
        self.assertEqual(build_with(good, "--strict").returncode, 0, build_with(good, "--strict").stderr)

    def test_index_not_captured_skips_name_only_variants(self):
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["uses"] = 20
        data["variants"][1]["crop"] = None
        data["variants"].append(variant("ios-name", "ios", 10, crop=None, outcome="exception", symbol="NameOnlyButton",
                                        not_this_family=True))
        self.family(data)
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stderr)
        section = self.index().split("Seen in code, not captured")[1].split("</section>")[0]
        self.assertIn("android-a", section)
        self.assertNotIn("ios-name", section)
        self.assertNotIn("NameOnlyButton", section)
        self.assertEqual(section.count("<li>"), 1)

    def test_same_winner_symbol_on_two_pages_builds(self):
        cards = copy.deepcopy(BUTTONS)
        cards["family"] = "cards"
        cards["variants"] = [variant("ios-c", "ios", 5, crop=None), variant("android-c", "android", 4, crop=None)]
        self.family(BUTTONS)
        self.family(cards, "cards")
        sys.path.insert(0, str(SCRIPT.parent))
        from families import FAMILIES
        for fid in FAMILIES:
            if fid not in ("buttons", "cards"):
                self.family(dict(BUTTONS, family=fid, variants=[], use_cases=[]), fid)
        result = self.run_build("--strict")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Cards", self.index())

    def test_same_variant_id_in_two_families(self):
        cards = copy.deepcopy(BUTTONS)
        cards["family"] = "cards"
        cards["variants"] = [variant("ios-a", "ios", 5, crop=None), variant("android-a", "android", 4, crop=None)]
        self.family(BUTTONS)
        self.family(cards, "cards")
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Cards", self.index())

    def test_malformed_family_is_a_build_error(self):
        def fails(text, *needles, name="buttons"):
            for f in (self.base / "families").glob("*.json"):
                f.unlink()
            (self.base / "families" / f"{name}.json").write_text(text)
            result = self.run_build()
            self.assertNotEqual(result.returncode, 0, text)
            self.assertNotIn("Traceback", result.stderr, text)
            for needle in needles:
                self.assertIn(needle, result.stderr, text)
        fails("{not json", "buttons.json")
        data = copy.deepcopy(BUTTONS)
        data["variants"][0]["uses"] = "34"
        fails(json.dumps(data), "buttons.json", "ios-a", "uses")
        for key in ("id", "platform", "use_case"):
            data = copy.deepcopy(BUTTONS)
            del data["variants"][0][key]
            fails(json.dumps(data), "buttons.json", key)
        data = copy.deepcopy(BUTTONS)
        del data["family"]
        fails(json.dumps(data), "buttons.json", "family")
        data = copy.deepcopy(BUTTONS)
        data["family"] = "cards"
        fails(json.dumps(data), "buttons.json", "cards")
        fails(json.dumps(BUTTONS), "notes.json", name="notes")


if __name__ == "__main__":
    unittest.main()
