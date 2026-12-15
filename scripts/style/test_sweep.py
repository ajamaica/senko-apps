#!/usr/bin/env python3
"""Tests for sweep.py: fixture sources in a temp dir, one expectation per family of finding.

    python3 scripts/style/test_sweep.py
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "sweep.py"

IOS = "src/ios/SenkoShell/Views/Row.swift"
KT = "src/android/app/src/main/java/com/usesenko/app/ui/Row.kt"


class Sweep(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def sweep(self):
        out = self.root / "out" / "sweep.json"
        result = subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root), "--out", str(out)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return json.loads(out.read_text(encoding="utf-8"))

    def hits(self, data, family, platform, **match):
        return [u for u in data["uses"] if u["family"] == family and u["platform"] == platform
                and all(u.get(k) == v for k, v in match.items())]

    def test_swift_button_style_declaration_is_found(self):
        self.write(IOS, "import SwiftUI\n\nstruct FooStyle: ButtonStyle {\n    func makeBody() {}\n}\n")
        data = self.sweep()
        found = self.hits(data, "buttons", "ios", kind="declares")
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["symbol"], "FooStyle")
        self.assertEqual(found[0]["line"], 3)
        self.assertEqual(found[0]["path"], IOS)
        self.assertEqual(data["totals"]["buttons"]["ios"]["declares"], 1)

    def test_kotlin_raw_button_calls_are_counted(self):
        calls = ["Button(", "OutlinedButton(", "TextButton(", "FilledTonalButton(", "IconButton("]
        self.write(KT, "fun Screen() {\n" + "".join(f"    {c}onClick = {{}}) {{}}\n" for c in calls) + "}\n")
        data = self.sweep()
        found = self.hits(data, "buttons", "android", kind="uses")
        self.assertEqual(sorted(u["pattern"] for u in found), sorted(c[:-1] for c in calls))
        self.assertEqual({u["symbol"] for u in found}, {"Screen"})
        self.assertEqual(data["totals"]["buttons"]["android"]["uses"], 5)

    def test_literal_colours_both_platforms(self):
        self.write(IOS, "let a = Color(red: 1, green: 0, blue: 0)\nlet b = UIColor(red: 0, green: 0, blue: 0, alpha: 1)\n"
                        "let c = Color(0xFF112233)\nText(\"x\").foregroundStyle(.red)\n")
        self.write(KT, "val a = Color(0xFF112233)\nval b = Color(red = 1f, green = 0f, blue = 0f)\n")
        data = self.sweep()
        self.assertEqual(sorted(u["line"] for u in self.hits(data, "colours", "ios", kind="literal")), [1, 2, 3, 4])
        self.assertEqual(sorted(u["line"] for u in self.hits(data, "colours", "android", kind="literal")), [1, 2])

    def test_literal_type(self):
        self.write(IOS, "a.font(.system(size: 13))\nb.font(SenkoDesign.font(15, weight: .bold))\nc.font(.caption)\n")
        self.write(KT, "Text(\"x\", fontSize = 13.sp)\n")
        data = self.sweep()
        ios = {u["line"]: u["pattern"] for u in self.hits(data, "typography", "ios", kind="literal")}
        self.assertEqual(ios[1], "system-size")
        self.assertEqual(ios[2], "senko-font-numeric")
        self.assertEqual(ios[3], "system-text-style")
        self.assertEqual(len(self.hits(data, "typography", "android", kind="literal")), 1)

    def test_literal_radius(self):
        self.write(IOS, "RoundedRectangle(cornerRadius: 12)\n")
        self.write(KT, "val s = RoundedCornerShape(12.dp)\n")
        data = self.sweep()
        self.assertEqual(len(self.hits(data, "spacing-radii-borders", "ios", pattern="corner-radius")), 1)
        self.assertEqual(len(self.hits(data, "spacing-radii-borders", "android", pattern="corner-radius")), 1)

    def test_token_radius_and_member_calls_are_not_literal(self):
        self.write(IOS, "RoundedRectangle(cornerRadius: SenkoRadius.card)\n")
        self.write(KT, "x.Button(\nSurface(shape = RoundedCornerShape(SenkoRadius.card))\n")
        data = self.sweep()
        self.assertEqual(self.hits(data, "spacing-radii-borders", "ios", kind="literal"), [])
        self.assertEqual(self.hits(data, "spacing-radii-borders", "android", kind="literal"), [])
        self.assertEqual(self.hits(data, "buttons", "android"), [])

    def test_test_sources_and_comments_are_skipped(self):
        self.write("src/ios/SenkoTests/StyleTests.swift", "let a = Color(0xFF112233)\n")
        self.write("src/android/app/src/test/java/x/T.kt", "val a = Color(0xFF112233)\n")
        self.write("src/android/app/src/androidTest/java/x/T.kt", "val a = Color(0xFF112233)\n")
        self.write(IOS, "// Color(0xFF112233)\n/* Color(0xFF112233)\n   Color(0xFF112233) */\n/// Color(0xFF112233)\n")
        self.write(KT, "// Color(0xFF112233)\n/**\n * Color(0xFF112233)\n */\n")
        data = self.sweep()
        self.assertEqual(data["uses"], [])

    def test_out_of_scope_targets_are_tagged(self):
        paths = ["src/ios/SenkoWatch/SenkoWatchApp.swift", "src/ios/AgentWidget/W.swift",
                 "src/ios/ShareExtension/S.swift", "src/ios/ShareActions/S.swift"]
        for rel in paths:
            self.write(rel, "struct S: ButtonStyle {}\n")
        self.write("src/android/app/src/main/java/com/usesenko/app/widget/W.kt", "val a = Color(0xFF112233)\n")
        self.write(IOS, "struct Mine: ButtonStyle {}\n")
        data = self.sweep()
        out = [u for u in data["uses"] if u.get("scope") == "not-in-1.0"]
        self.assertEqual(len(out), 5)
        self.assertEqual([u["scope"] for u in data["uses"] if u["path"] == IOS], ["in-1.0"])
        self.assertEqual(data["totals"]["buttons"]["ios"]["declares"], 1)
        self.assertEqual(data["totals"]["colours"]["android"]["literal"], 0)

    def test_totals_match_uses(self):
        self.write(IOS, "struct A: ButtonStyle {}\nlet c = Color(0xFF)\nlet d = Color(0xEE)\nMenu {\n}\n")
        self.write(KT, "fun F() {\n  DropdownMenu(expanded = true) {}\n  Slider(value = 1f)\n}\n")
        data = self.sweep()
        from collections import Counter
        counted = Counter((u["family"], u["platform"], u["kind"]) for u in data["uses"] if u["scope"] == "in-1.0")
        self.assertGreater(sum(counted.values()), 4)
        for family, platforms in data["totals"].items():
            for platform, kinds in platforms.items():
                for kind, n in kinds.items():
                    self.assertEqual(n, counted.get((family, platform, kind), 0), (family, platform, kind))
        import families
        self.assertEqual(list(data["totals"]), families.FAMILIES)
        self.assertIn("commit", data)

    def patterns(self, data, family, platform, kind=None):
        return sorted(u["pattern"] for u in self.hits(data, family, platform, **({"kind": kind} if kind else {})))

    def test_dialog_is_not_a_dial(self):
        self.write(IOS, "struct ColorDial: View {}\nstruct ShareDialog: View {}\nstruct Barcode: View {}\n")
        self.write(KT, "@Composable\nfun ColorDial() {}\n@Composable\nfun ShareDialog() {}\n@Composable fun Barcode() {}\n")
        data = self.sweep()
        self.assertEqual([u["symbol"] for u in self.hits(data, "sliders-dials", "ios")], ["ColorDial"])
        self.assertEqual([u["symbol"] for u in self.hits(data, "sliders-dials", "android")], ["ColorDial"])
        self.assertEqual([u["symbol"] for u in self.hits(data, "sheets-dialogs", "android", kind="declares")], ["ShareDialog"])
        self.assertEqual(self.hits(data, "bars", "ios") + self.hits(data, "bars", "android"), [])

    def test_non_composable_functions_are_not_declares(self):
        self.write(KT, "class V {\n    override fun onReceivedError(x: Int) {}\n    fun stopLoading() {}\n"
                       "    fun getRowCount(): Int = 0\n    fun parseErrorBody(s: String) {}\n"
                       "    fun ErrorState() {}\n}\n")
        self.assertEqual([u for u in self.sweep()["uses"] if u["kind"] == "declares"], [])

    def test_receiver_composable_is_a_declare(self):
        self.write(KT, "@Composable\nfun ColumnScope.FooCard(x: Int) {}\n@Composable internal fun <T> Row.BarRow() {}\n")
        found = self.hits(self.sweep(), "cards", "android", kind="declares")
        self.assertEqual([u["symbol"] for u in found], ["FooCard"])

    def test_icon_call_with_material_icon_counts_once(self):
        self.write(KT, "Icon(imageVector = Icons.Default.Add, contentDescription = null)\n"
                       "Icon(\n    imageVector = Icons.Outlined.Close,\n    contentDescription = null)\n"
                       "Icon(painter = painterResource(R.drawable.x), contentDescription = null)\n"
                       "Icon(imageVector = custom, contentDescription = null)\n")
        data = self.sweep()
        self.assertEqual(self.patterns(data, "icons", "android"),
                         ["icon-call", "material-icon", "material-icon", "painter-resource"])

    def test_declaration_line_is_not_also_a_use(self):
        self.write(IOS, "struct SideRailActions: View {}\nprivate func errorBanner() {}\n")
        self.write(KT, "@Composable\nfun Slider(value: Float) {}\n@Composable fun Card() {}\nfun Slider2() {}\n")
        data = self.sweep()
        self.assertEqual(self.patterns(data, "side-rail", "ios"), ["side-rail-view"])
        self.assertEqual(self.patterns(data, "toasts-banners", "ios"), [])
        self.assertEqual(self.patterns(data, "sliders-dials", "android"), ["slider-composable"])
        self.assertEqual(self.patterns(data, "cards", "android"), ["card-composable"])

    def test_semantic_colours_are_uses_not_literals(self):
        self.write(IOS, "a.foregroundStyle(.primary)\nb.foregroundStyle(.secondary)\nc.foregroundStyle(.red)\n")
        self.write(KT, "val a = Color.White\nval b = Color.Black\nval c = Color.Transparent\nval d = Color.Red\n")
        data = self.sweep()
        self.assertEqual(self.patterns(data, "colours", "ios", "literal"), ["system-chromatic-colour"])
        self.assertEqual(self.patterns(data, "colours", "ios", "uses"), ["semantic-system-colour"] * 2)
        self.assertEqual(self.patterns(data, "colours", "android", "literal"), ["system-chromatic-colour"])
        self.assertEqual(self.patterns(data, "colours", "android", "uses"), ["named-constant-colour"] * 3)

    def test_multiple_literals_on_one_line_each_count(self):
        self.write(KT, "val l = listOf(Color(0xFF111111), Color(0xFF222222))\n"
                       "val s = RoundedCornerShape(topStart = 12.dp, bottomEnd = 8.dp)\n")
        data = self.sweep()
        colours = self.hits(data, "colours", "android", kind="literal")
        self.assertEqual(len(colours), 2)
        self.assertEqual(len({u["col"] for u in colours}), 2)
        shapes = self.hits(data, "spacing-radii-borders", "android", pattern="corner-radius")
        self.assertEqual(len(shapes), 1)
        self.assertIn("topStart = 12.dp", shapes[0]["text"])
        self.assertEqual(data["totals"]["colours"]["android"]["literal"], 2)

    def test_spacing_literals_generics_and_comments(self):
        self.write(IOS, "VStack(alignment: .leading, spacing: 8) {}\nLazyVStack(spacing: 4) {}\n"
                        "VStack(spacing: SenkoSpace.s) {}\nstruct Foo<T>: View {}\nstruct FooCard<T>: View {}\n"
                        "struct X: Foo, ButtonStyle {}\nlet a = 1 // Color(0xFF112233)\n/* x */ let b = Color(0xFF1)\n")
        self.write(KT, "Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {}\n"
                       "val p = PaddingValues(horizontal = 12.dp)\nModifier.padding(horizontal = 12.dp)\n"
                       "val u = \"https://example.com\" // Color(0xFF1)\n")
        data = self.sweep()
        self.assertEqual(len(self.hits(data, "spacing-radii-borders", "ios", pattern="stack-spacing")), 2)
        self.assertEqual([u["symbol"] for u in self.hits(data, "cards", "ios", kind="declares")], ["FooCard"])
        self.assertEqual([u["symbol"] for u in self.hits(data, "buttons", "ios", kind="declares")], ["X"])
        self.assertEqual([u["line"] for u in self.hits(data, "colours", "ios", kind="literal")], [8])
        self.assertEqual(sorted(self.patterns(data, "spacing-radii-borders", "android", "literal")),
                         ["padding", "padding", "spacing"])
        self.assertEqual(self.hits(data, "colours", "android"), [])

    def test_one_position_matched_by_two_patterns_counts_once(self):
        self.write(IOS, "a.font(SenkoDesign.font(15, weight: .bold))\nb.font(SenkoDesign.font(size))\n"
                        "c.font(SenkoDesign.font(12)).padding(SenkoDesign.font(13))\n")
        data = self.sweep()
        found = self.hits(data, "typography", "ios")
        positions = [(u["line"], u["col"]) for u in found]
        self.assertEqual(len(positions), len(set(positions)))
        by_line = {}
        for u in found:
            by_line.setdefault(u["line"], []).append(u["pattern"])
        self.assertEqual(by_line[1], ["senko-font-numeric"])  # the more specific, earlier pattern wins
        self.assertEqual(by_line[2], ["senko-font"])
        self.assertEqual(by_line[3], ["senko-font-numeric", "senko-font-numeric"])
        self.assertEqual(data["totals"]["typography"]["ios"]["literal"], 3)
        self.assertEqual(data["totals"]["typography"]["ios"]["uses"], 1)

    def test_two_families_at_one_position_each_count_once(self):
        self.write(IOS, "x.background(Color(0xFF112233).cornerRadius(8))\n")
        data = self.sweep()
        pos = {(u["line"], u["col"], u["family"]) for u in data["uses"]}
        self.assertEqual(len(pos), len(data["uses"]))
        for family in ("colours", "spacing-radii-borders"):
            self.assertTrue(self.hits(data, family, "ios"), family)

    def test_same_position_in_two_families_is_kept_in_both(self):
        import families
        sys.path.insert(0, str(SCRIPT.parent))
        import sweep
        lines = ["let x = FooCall(1)"]
        saved = sweep.COMPILED["ios"]
        import re
        try:
            sweep.COMPILED["ios"] = [("colours", "literal", "p1", re.compile(r"FooCall\(")),
                                     ("typography", "literal", "p2", re.compile(r"FooCall\(")),
                                     ("typography", "uses", "p3", re.compile(r"FooCall\("))]
            hits = sweep.sweep_lines("src/ios/A.swift", "ios", lines)
        finally:
            sweep.COMPILED["ios"] = saved
        self.assertEqual(sorted((h["family"], h["pattern"]) for h in hits), [("colours", "p1"), ("typography", "p2")])
        self.assertTrue(families.FAMILIES)

    def test_families_are_the_agreed_list(self):
        sys.path.insert(0, str(SCRIPT.parent))
        import families
        self.assertEqual(families.FAMILIES, [
            "colours", "typography", "spacing-radii-borders", "icons", "buttons", "bars", "side-rail",
            "mode-controls", "menus", "sliders-dials", "selects-toggles", "text-fields", "sheets-dialogs",
            "lists-rows", "cards", "empty-loading-error", "toasts-banners", "motion-haptics"])


if __name__ == "__main__":
    unittest.main()
