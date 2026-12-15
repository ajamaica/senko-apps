#!/usr/bin/env python3
"""Tests for check_direction.py: each rule flags a fixture line; exemptions and symmetric symbols pass.

    python3 scripts/rtl/test_check_direction.py
"""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "check_direction.py"

IOS = "src/ios/SenkoShell/Views/Row.swift"
KT = "src/android/app/src/main/java/com/usesenko/app/ui/Row.kt"
DRAWABLE = "src/android/app/src/main/res/drawable/ic_arrow_next.xml"
VECTOR = '<vector xmlns:android="http://schemas.android.com/apk/res/android"%s android:width="24dp"/>\n'


class CheckDirection(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def run_check(self, *extra):
        return subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root), *extra],
                              capture_output=True, text=True)

    def assert_flags(self, rel, line, needle=None):
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(f"{rel}:{line}:", result.stdout)
        if needle:
            self.assertIn(needle, result.stdout)

    def assert_clean(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    # (a) SF Symbol names
    def test_rule_a_flags_each_symbol(self):
        for name in ("chevron.left", "chevron.right", "arrow.left", "arrow.right", "chevron.left.circle",
                     "arrow.right.square", "arrow.left.to.line", "chevron.right.circle.fill"):
            self.write(IOS, f'let a = 1\nImage(systemName: "{name}")\n')
            self.assert_flags(IOS, 2, name)

    def test_rule_a_marker_same_line_and_line_above(self):
        self.write(IOS, 'Image(systemName: "arrow.left") // direction: absolute (timeline scrubs left to right)\n')
        self.assert_clean()
        self.write(IOS, '// direction: absolute (pan hint)\nImage(systemName: "chevron.right")\n')
        self.assert_clean()

    def test_rule_a_marker_needs_reason(self):
        self.write(IOS, 'Image(systemName: "arrow.left") // direction: absolute ()\n')
        self.assert_flags(IOS, 1)

    def test_rule_a_marker_two_lines_above_does_not_count(self):
        self.write(IOS, '// direction: absolute (x)\nlet a = 1\nImage(systemName: "arrow.left")\n')
        self.assert_flags(IOS, 3)

    def test_rule_a_symmetric_and_logical_symbols_pass(self):
        self.write(IOS, "\n".join(f'Image(systemName: "{n}")' for n in (
            "arrow.left.and.right", "arrow.left.and.right.circle", "chevron.left.forwardslash.chevron.right",
            "arrow.left.arrow.right", "arrow.right.and.line.vertical.and.arrow.left",
            "arrow.left.and.line.vertical.and.arrow.right", "chevron.forward", "chevron.backward",
            "arrow.forward", "arrow.backward")) + "\n")
        self.assert_clean()

    def test_rule_a_other_one_sided_symbols_and_multiple_literals(self):
        for name in ("arrow.uturn.left", "arrow.turn.up.right", "sidebar.left"):
            self.write(IOS, f'Image(systemName: "{name}")\n')
            self.assert_flags(IOS, 1, name)
        self.write(IOS, 'let p = ["sidebar.leading", "arrow.trailing", "text.alignleft", "arrow.uturn.backward"]\n')
        self.assert_clean()
        self.write(IOS, 'let a = ("chevron.forward", "arrow.left")\n')
        self.assert_flags(IOS, 1, "arrow.left")
        self.write(IOS, 'let a = ("chevron.left", "arrow.right")\n')
        result = self.run_check()
        self.assertEqual(result.stdout.count(f"{IOS}:1:"), 2, result.stdout)

    def test_comments_skipped(self):
        self.write(IOS, '/* "arrow.left"\n   "chevron.right" */\n// "arrow.left"\n/** doc\n * "arrow.right"\n */\nlet r = 1\n')
        self.assert_clean()
        self.write(KT, "/**\n * Icons.Filled.Send\n */\n// Icons.Filled.Undo\n")
        self.assert_clean()
        self.write(IOS, '/* x */\nImage(systemName: "arrow.left")\n')
        self.assert_flags(IOS, 2)

    # (b) Compose icons
    def test_rule_b_flags_each_icon(self):
        for name in ("ArrowBack", "ArrowForward", "KeyboardArrowLeft", "KeyboardArrowRight", "ChevronLeft",
                     "ChevronRight", "Send", "Undo", "Redo"):
            for style in ("Filled", "Outlined", "Rounded", "Default"):
                self.write(KT, f"val x = 1\nIcon(Icons.{style}.{name}, null)\n")
                self.assert_flags(KT, 2, name)

    def test_rule_b_automirrored_and_lookalikes_pass(self):
        self.write(KT, "Icon(Icons.AutoMirrored.Filled.ArrowBack, null)\nIcon(Icons.Filled.SendAndArchive, null)\n")
        self.assert_clean()

    def test_rule_b_import_form(self):
        self.write(KT, "package a\nimport androidx.compose.material.icons.filled.ChevronLeft\nIcon(ChevronLeft, null)\n")
        self.assert_flags(KT, 2, "ChevronLeft")
        self.write(KT, "import androidx.compose.material.icons.twotone.NavigateNext\n")
        self.assert_flags(KT, 1)
        self.write(KT, "import androidx.compose.material.icons.automirrored.filled.ArrowBack\n"
                       "import androidx.compose.material.icons.filled.Home\n")
        self.assert_clean()

    def test_rule_b_extra_names_and_styles(self):
        for style, name in (("Sharp", "ArrowBackIos"), ("TwoTone", "LastPage"), ("Filled", "KeyboardDoubleArrowRight"),
                            ("Default", "ArrowBackIosNew"), ("Outlined", "NavigateBefore"), ("Rounded", "FirstPage"),
                            ("Filled", "ArrowForwardIos"), ("Filled", "ArrowLeft"), ("Filled", "ArrowRight"),
                            ("Filled", "KeyboardDoubleArrowLeft")):
            self.write(KT, f"Icon(Icons.{style}.{name}, null)\n")
            self.assert_flags(KT, 1, name)

    def test_rule_b_every_automirrored_counterpart(self):
        names = ("List", "Notes", "Message", "Chat", "Comment", "Help", "OpenInNew", "Logout", "Login", "KeyboardReturn",
                 "Backspace", "Reply", "Sort", "VolumeUp", "VolumeDown", "VolumeMute", "StickyNote2", "ReadMore",
                 "ShortText", "WrapText", "TrendingUp", "TrendingDown", "Undo", "Redo", "Send", "Article",
                 "Assignment", "Feed", "Label", "MenuOpen", "Input", "ExitToApp")
        for name in names:
            for style in ("Filled", "Outlined", "Rounded", "Sharp", "TwoTone", "Default"):
                self.write(KT, f"Icon(Icons.{style}.{name}, null)\n")
                self.assert_flags(KT, 1, name)
            self.write(KT, f"import androidx.compose.material.icons.outlined.{name}\n")
            self.assert_flags(KT, 1, name)

    def test_rule_b_wider_names_need_the_whole_name(self):
        self.write(KT, "Icon(Icons.Filled.ListAlt, null)\nIcon(Icons.Outlined.ChatBubble, null)\n"
                       "Icon(Icons.Filled.LabelImportant2, null)\nIcon(Icons.AutoMirrored.Filled.List, null)\n"
                       "import androidx.compose.material.icons.automirrored.outlined.Help\n"
                       "import androidx.compose.material.icons.filled.SortByAlpha\n")
        self.assert_clean()

    def test_rule_b_marker(self):
        self.write(KT, "Icon(Icons.Filled.Send, null) // direction: absolute (paper plane points up-right in all locales)\n")
        self.assert_clean()
        self.write(KT, "// direction: absolute (media scrubber)\nimport androidx.compose.material.icons.filled.ChevronLeft\n")
        self.assert_clean()
        self.write(KT, "Icon(Icons.Filled.Send, null) // direction: absolute ()\n")
        self.assert_flags(KT, 1)

    # (c) layout direction comparisons
    def test_rule_c_flags_comparisons(self):
        self.write(IOS, "let a = 1\nif layoutDirection == .rightToLeft { }\n")
        self.assert_flags(IOS, 2)
        self.write(IOS, "if environment.layoutDirection == .leftToRight { }\n")
        self.assert_flags(IOS, 1)
        self.write(KT, "val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl\n")
        self.assert_flags(KT, 1)

    def test_rule_c_reversed_comparisons(self):
        for line in ("if .rightToLeft == layoutDirection { }", "if .leftToRight != direction { }",
                     "let r = (.rightToLeft == d)", "if LayoutDirection.rightToLeft == d { }",
                     "if UIUserInterfaceLayoutDirection.leftToRight != view.effectiveUserInterfaceLayoutDirection { }"):
            self.write(IOS, f"let a = 1\n{line}\n")
            self.assert_flags(IOS, 2)

    def test_rule_c_swift_case_patterns(self):
        self.write(IOS, "switch layoutDirection {\ncase .rightToLeft: x()\ndefault: y() }\n")
        self.assert_flags(IOS, 2)
        self.write(IOS, "if case .leftToRight = direction { }\n")
        self.assert_flags(IOS, 1)

    def test_rule_c_kotlin_when_and_reversed(self):
        self.write(KT, "val x = when (LocalLayoutDirection.current) {\n    LayoutDirection.Rtl -> 1\n    else -> 0\n}\n")
        self.assert_flags(KT, 2)
        self.write(KT, "val x = when (dir) {\n    LayoutDirection.Ltr->0\n    else -> 1\n}\n")
        self.assert_flags(KT, 2)
        self.write(KT, "val r = LayoutDirection.Rtl == dir\n")
        self.assert_flags(KT, 1)
        self.write(KT, "val r = LayoutDirection.Ltr != dir\n")
        self.assert_flags(KT, 1)
        self.write(KT, "val r = dir == LayoutDirection.Rtl\n")
        self.assert_flags(KT, 1)

    def test_rule_c_property_named_right_to_left_passes(self):
        self.write(KT, "val rtl = model.layout?.rightToLeft == true\nif (sheet.rightToLeft != old) { }\n")
        self.write(IOS, "if layout?.rightToLeft == true { }\nlet r = grid.layout!.rightToLeft == flag\n"
                        "let s = items[0].rightToLeft == x\nlet t = f().leftToRight != y\n")
        self.assert_clean()

    def test_rule_c_new_forms_exempt_in_direction_folders(self):
        self.write("src/ios/SenkoShell/Direction/Dir.swift", "switch d {\ncase .rightToLeft: 1\n}\nlet r = .rightToLeft == d\n")
        self.write("src/android/app/src/main/java/com/usesenko/app/ui/direction/Dir.kt",
                   "val r = when (d) { LayoutDirection.Rtl -> 1; else -> 0 }\n")
        self.assert_clean()

    def test_rule_c_not_equal_and_marker_does_not_excuse(self):
        self.write(IOS, "if layoutDirection != .rightToLeft { }\n")
        self.assert_flags(IOS, 1)
        self.write(IOS, "if layoutDirection == .leftToRight { } // direction: absolute (x)\n")
        self.assert_flags(IOS, 1)

    def test_rule_c_direction_folders_exempt(self):
        self.write("src/ios/SenkoShell/Direction/Dir.swift", "let r = layoutDirection == .rightToLeft\n")
        self.write("src/android/app/src/main/java/com/usesenko/app/ui/direction/Dir.kt",
                   "val r = LocalLayoutDirection.current == LayoutDirection.Rtl\n")
        self.assert_clean()

    def test_rule_c_exemption_does_not_cover_rule_a(self):
        self.write("src/ios/SenkoShell/Direction/Dir.swift", 'Image(systemName: "arrow.left")\n')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)

    # (e) startsOnRight
    def test_rule_e_flags_feature_code(self):
        self.write(KT, "import com.usesenko.app.ui.direction.startsOnRight\n\n@Composable\nfun Row() {\n"
                       "    val flip = LocalLayoutDirection.current.startsOnRight\n}\n")
        self.assert_flags(KT, 5, "startsOnRight in Row")

    def test_rule_e_allowlisted_symbol_passes_and_others_do_not(self):
        self.write(KT, "private fun edge(d: LayoutDirection) =\n    d.startsOnRight\n\ninternal fun Other() {\n"
                       "    val x = d.startsOnRight\n}\n")
        self.write("scripts/rtl/starts-on-right.txt", f"# why\n{KT} edge  # popup x\n")
        self.assert_flags(KT, 5, "startsOnRight in Other")
        result = self.run_check()
        self.assertNotIn(f"{KT}:2:", result.stdout)

    def test_rule_e_top_level_resets_on_every_declaration_form(self):
        allowed = "private fun edge(d: LayoutDirection) =\n    d.startsOnRight\n\n"
        for decl, name in (("suspend fun Load() {", "Load"), ("const val Pad = 1", "Pad"),
                           ("@JvmInline value class Px(val v: Int) {", "Px"), ("operator fun Px.plus(o: Px) {", "plus"),
                           ("annotation class Marker", "Marker"), ("typealias Edge = Int", "Edge"),
                           ("fun interface Picker {", "Picker"), ("inline fun Wrap() {", "Wrap"),
                           ("internal inline fun Wrap() {", "Wrap"), ("inline internal fun Wrap() {", "Wrap"),
                           ("private suspend fun Load() {", "Load"), ("internal const val Pad = 1", "Pad"),
                           ("internal data class Row(val a: Int) {", "Row"), ("private object Holder {", "Holder")):
            self.write(KT, allowed + decl + "\n    val x = d.startsOnRight\n}\n")
            self.write("scripts/rtl/starts-on-right.txt", f"{KT} edge  # popup x\n")
            self.assert_flags(KT, 5, f"startsOnRight in {name}")
            result = self.run_check()
            self.assertNotIn(f"{KT}:2:", result.stdout, decl)

    def test_rule_e_function_after_allowlisted_one_is_flagged(self):
        self.write(KT, "internal fun edge(d: LayoutDirection) =\n    d.startsOnRight\n\n"
                       "fun Next(d: LayoutDirection) {\n    val x = d.startsOnRight\n}\n")
        self.write("scripts/rtl/starts-on-right.txt", f"{KT} edge  # popup x\n")
        self.assert_flags(KT, 5, "startsOnRight in Next")

    def test_rule_e_direction_folder_and_comments_exempt(self):
        self.write("src/android/app/src/main/java/com/usesenko/app/ui/direction/Dir.kt",
                   "val LayoutDirection.startsOnRight: Boolean get() = this == LayoutDirection.Rtl\n")
        self.write(KT, "// uses startsOnRight\nval a = 1\n")
        self.assert_clean()

    # (d) vector drawables
    def test_rule_d_flags_unmirrored_arrow_drawable(self):
        self.write(DRAWABLE, VECTOR % "")
        self.assert_flags(DRAWABLE, 1, "autoMirrored")

    def test_rule_d_passes(self):
        self.write(DRAWABLE, VECTOR % ' android:autoMirrored="true"')
        self.write("src/android/app/src/main/res/drawable/ic_plain.xml", VECTOR % "")
        self.write("src/android/app/src/main/res/drawable/ic_arrow_bitmap.xml", "<bitmap/>\n")
        self.assert_clean()

    def test_rule_d_allowlist(self):
        self.write(DRAWABLE, VECTOR % "")
        self.write("scripts/rtl/absolute-drawables.txt", "# why\n\nic_arrow_next.xml\n")
        self.assert_clean()

    def test_rule_d_allowlist_without_extension(self):
        self.write("src/android/app/src/main/res/drawable-night/ic_chevron_x.xml", VECTOR % "")
        self.write("scripts/rtl/absolute-drawables.txt", "ic_chevron_x\n")
        self.assert_clean()

    # exempt test sources
    def test_test_sources_exempt(self):
        self.write("src/ios/SenkoTests/T.swift", 'let a = "arrow.left"\nlet r = layoutDirection == .rightToLeft\n')
        self.write("src/ios/SenkoUITests/T.swift", 'let a = "chevron.right"\n')
        self.write("src/android/app/src/test/java/T.kt", "Icons.Filled.Send\n")
        self.write("src/android/app/src/androidTest/java/T.kt", "Icons.Filled.Undo\n")
        self.assert_clean()

    # output
    def test_summary_counts(self):
        self.write(IOS, 'Image(systemName: "arrow.left")\nlet r = layoutDirection == .rightToLeft\n')
        self.write(KT, "Icons.Filled.Send\nIcons.Filled.Redo\n")
        self.write(DRAWABLE, VECTOR % "")
        result = self.run_check("--summary")
        self.assertNotEqual(result.returncode, 0)
        out = result.stdout
        lines = [line.strip() for line in out.splitlines()]
        for expected in ("rule a: 1", "rule b: 2", "rule c: 1", "rule d: 1", "ios: 2", "android: 3", "total: 5"):
            self.assertIn(expected, lines)

    def test_clean_tree_summary_is_zero(self):
        result = self.run_check("--summary")
        self.assertEqual(result.returncode, 0)
        self.assertIn("total: 0", [line.strip() for line in result.stdout.splitlines()])


if __name__ == "__main__":
    unittest.main()
