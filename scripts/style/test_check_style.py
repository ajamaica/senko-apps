#!/usr/bin/env python3
"""Tests for check_style.py: each rule flags a fixture line; exemptions and markers behave; the ban is plain.

    python3 scripts/style/test_check_style.py
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "check_style.py"

IOS = "src/ios/SenkoShell/Views/Row.swift"
KT = "src/android/app/src/main/java/com/usesenko/app/ui/Row.kt"
APP = "src/android/app/src/main/java/com/usesenko/app"


class CheckStyle(unittest.TestCase):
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

    def assert_flags(self, rel, line, rule, text):
        self.write(rel, f"let a = 1\n{text}\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1, f"{text!r}: {result.stdout}")
        self.assertIn(f"{rel}:{line}: {rule}:", result.stdout, text)

    def assert_clean(self, rel, text, *extra):
        self.write(rel, text)
        result = self.run_check(*extra)
        self.assertEqual(result.returncode, 0, f"{text!r}: {result.stdout}{result.stderr}")

    # Each rule flags
    def test_colour_swift(self):
        for text in ("let c = Color(red: 1, green: 0, blue: 0)", "let c = UIColor(red: 1, green: 0, blue: 0, alpha: 1)",
                     "let c = Color(0xAA421D)", "let c = Color(hex: 0xAA421D)", 'let c = Color(hex: "#AA421D")',
                     'let c = UIColor(hex: "#AA421DFF")', "let c = SenkoDesign.color(.ember)",
                     "Text(a).foregroundStyle(.red)", "Text(a).foregroundColor(Color.blue)", "x.background(.white)",
                     "x.tint(.orange)", "x.fill(on ? .green : .gray)", "x.foregroundStyle(.secondary)",
                     "x.stroke(.black.opacity(0.4), lineWidth: 1)", "let c = Color.yellow",
                     "let c = Color(hue: 0.1, saturation: 0.5, brightness: 0.9)", "x.background(Color(.systemGray5))",
                     "let c = Color(uiColor: .secondaryLabel)", "let c = Color(UIColor.systemRed)",
                     "let c = UIColor.systemRed", "label.textColor = UIColor.label", "let c = UIColor.white.cgColor",
                     "let c = UIColor.black", "view.backgroundColor = .white", "view.tintColor = .systemBlue"):
            self.assert_flags(IOS, 2, "colour", text)

    def test_colour_swift_counts_a_system_colour_once(self):
        self.write(IOS, "let c = Color(UIColor.systemRed)\nlet d = Color(uiColor: UIColor.label)\n")
        self.assertEqual(self.run_check().stdout.count(": colour:"), 2)

    def test_colour_kotlin(self):
        for text in ("val c = Color(0xFFAA421D)", "val c = Color(red = 1f, green = 0f, blue = 0f)",
                     "val c = Color.Red", "tint = Color.White", "val c = Color.DarkGray", 'val c = Color.parseColor("#AA421D")',
                     "val c = Color.hsv(20f, 0.5f, 0.9f)", "val c = android.graphics.Color.rgb(1, 2, 3)",
                     "val c = Color.argb(255, 1, 2, 3)", "val c = Color(color = 0xFFAA421D)"):
            self.assert_flags(KT, 2, "colour", text)
        self.assert_clean(KT, "val c = Color(color = palette.ember)\n")

    def test_font(self):
        for text in ("Text(a).font(.system(size: 15))", "let f = SenkoDesign.font(15, weight: .medium)",
                     "let f = UIFont.systemFont(ofSize: 15)", "Text(a).font(.body)", "Text(a).font(.caption2)",
                     'Text(a).font(.custom("Manrope-Medium", size: 14))', "Text(a).font(.system(.body, design: .rounded))",
                     "label.font = .systemFont(ofSize: 12)", "let f = UIFont.boldSystemFont(ofSize: 12)",
                     "let f = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)",
                     "let f = UIFont.preferredFont(forTextStyle: .body)"):
            self.assert_flags(IOS, 2, "font", text)
        for text in ("Text(a, fontSize = 15.sp)", "val s = TextStyle(fontWeight = FontWeight.Medium, fontSize = 13.sp)",
                     "val s = x.copy(fontSize = 12.5.sp)", "val size = 14.sp", "val s = x.copy(lineHeight = 30.sp)"):
            self.assert_flags(KT, 2, "font", text)

    def test_font_custom_needs_a_size(self):
        self.assert_clean(IOS, 'let c = Confirm.custom(acceptLabel: "Delete", destructive: true)\n')
        self.assert_clean(KT, "val s = x.copy(letterSpacing = 0.sp)\n")

    def test_radius(self):
        for text in ("x.clipShape(RoundedRectangle(cornerRadius: 12))", "let l = Foo(cornerRadius: 8)",
                     "x.cornerRadius(10)", "layer.cornerRadius = 12", "UnevenRoundedRectangle(topLeadingRadius: 12)",
                     "UnevenRoundedRectangle(bottomTrailingRadius: 8)"):
            self.assert_flags(IOS, 2, "radius", text)
        for text in ("val s = RoundedCornerShape(12.dp)", "x.clip(RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp))",
                     "val s = RoundedCornerShape(percent = 25)", "val s = RoundedCornerShape(SenkoRadius.md, 0.dp, 6.dp, 0.dp)",
                     "val c = CornerSize(10.dp)"):
            self.assert_flags(KT, 2, "radius", text)
        self.write(IOS, "let a = 1\n")
        self.write(KT, "val s = RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp)\n")
        self.assertEqual(self.run_check().stdout.count(": radius:"), 1)

    def test_radius_kotlin_capsule_zero_and_names_are_not_findings(self):
        self.assert_clean(KT, "val a = RoundedCornerShape(percent = 50)\nval b = RoundedCornerShape(50)\n"
                              "val c = RoundedCornerShape(topStart = SenkoRadius.lg, bottomStart = 0.dp)\n"
                              "val d = RoundedCornerShape(SenkoSpace.s12)\nval e = RoundedCornerShape(SenkoRadius.md)\n"
                              "val f = CornerSize(0.dp)\n")
        self.assert_clean(IOS, "x.shadow(radius: 4)\nlayer.shadowRadius = 4\n")

    def test_border(self):
        self.assert_flags(IOS, 2, "border", "x.stroke(Color(\"a\"), lineWidth: 1)")
        self.assert_flags(IOS, 2, "border", "layer.borderWidth = 2")
        for text in ("x.border(1.dp, c)", "x.border(width = 1.dp, color = c)", "val b = BorderStroke(1.dp, c)"):
            self.assert_flags(KT, 2, "border", text)

    def test_declare(self):
        for text in ("struct A: ButtonStyle {", "struct A: View, ToggleStyle {", "struct A: MenuStyle {",
                     "struct A: PickerStyle {", "final class A: PrimitiveButtonStyle {", "struct A: LabelStyle {",
                     "struct A: ProgressViewStyle {", "struct A: TextFieldStyle {", "struct A: GroupBoxStyle {",
                     "struct FancyButton: View {", "struct MySlider: View {", "struct MenuRow: View {",
                     "private struct ChipList: View {", "struct Toast<Content: View>: View {", "struct ConfirmDialog: View {",
                     "struct SyncBanner: Equatable, View {"):
            self.assert_flags(IOS, 2, "declare", text)
        for suffix in ("Button", "Slider", "Menu", "Chip", "Toast", "Dialog", "Field", "Banner", "Segmented"):
            self.assert_flags(KT, 3, "declare", f"@Composable\nfun Senko{suffix}(a: Int) {{")
            self.assert_flags(KT, 2, "declare", f"@Composable fun Senko{suffix}(a: Int) {{")

    def test_declare_needs_composable_and_top_level(self):
        self.assert_clean(KT, "fun SenkoButton(a: Int) {\n}\n")
        self.assert_clean(KT, "@Composable\nprivate fun Inner() {\n    @Composable fun SenkoButton() {}\n}\n")
        self.assert_clean(KT, "@Composable\nfun SenkoButtonRow() {\n}\n")
        self.assert_clean(IOS, "struct A: Button {\n}\nstruct B: View {\n}\nstruct ButtonModel: Codable {\n}\n")

    def test_raw_control(self):
        for name in ("Button", "OutlinedButton", "TextButton", "FilledTonalButton", "ElevatedButton", "Slider",
                     "DropdownMenu", "DropdownMenuItem", "FilterChip", "AlertDialog", "CircularProgressIndicator",
                     "OutlinedTextField", "LinearProgressIndicator", "TextField", "FloatingActionButton",
                     "ExtendedFloatingActionButton", "AssistChip", "SuggestionChip", "InputChip", "SegmentedButton"):
            self.assert_flags(KT, 2, "raw-control", f"    {name}(onClick = {{}}) {{")
        self.assert_flags(KT, 2, "raw-control", "Toast.makeText(context, a, Toast.LENGTH_SHORT).show()")
        self.assert_flags(KT, 2, "raw-control", "    androidx.compose.material3.Button(onClick = {}) {")
        self.assert_flags(KT, 2, "raw-control", "    material3.TextField(value = v, onValueChange = {})")
        for text in ("Slider(value: $v)", "x.buttonStyle(.bordered)", "x.buttonStyle(.borderedProminent)",
                     "ContentUnavailableView(\"a\", systemImage: \"b\")", "ProgressView()",
                     "ProgressView(value: 0.4)"):
            self.assert_flags(IOS, 2, "raw-control", text)

    def test_system_chrome_is_not_flagged(self):
        self.assert_clean(KT, "ModalBottomSheet(onDismissRequest = {}) {\nSwitch(checked = a, onCheckedChange = {})\n"
                              "Scaffold(topBar = { TopAppBar(title = {}) }) {\nDatePicker(state = s)\n"
                              "BasicTextField(value = v, onValueChange = {})\n")
        self.assert_clean(IOS, "Toggle(\"a\", isOn: $on)\nPicker(\"a\", selection: $s) {\nMenu(\"a\") {\n"
                               "x.alert(\"a\", isPresented: $p) {\nx.sheet(isPresented: $p) {\n")

    def test_raw_control_not_declaration_member_or_longer_name(self):
        self.assert_clean(KT, "fun Button(a: Int) {}\nval x = SenkoButton()\nval y = Foo.Button(a)\nval z = SenkoIconButton(a)\n"
                              "val t = SenkoField(a)\n")
        self.assert_clean(IOS, "x.buttonStyle(.borderless)\nx.buttonStyle(.plain)\nlet s = SenkoSlider(a)\n")

    # Must not flag
    def test_comments_are_skipped(self):
        self.assert_clean(IOS, "// Color(red: 1, green: 0, blue: 0)\nlet a = 1 // x.font(.system(size: 9))\n"
                               "/* Color(red: 1) */\n/*\n Color(0xAA421D)\n*/\n")
        self.assert_clean(KT, "// Color.Red\n/**\n * Color(0xAA421D) fontSize = 12.sp\n */\nval a = 1 // Button(x)\n")

    def test_strings_that_merely_contain_hash_or_sp(self):
        self.assert_clean(IOS, 'let a = "#channel"\nlet b = "pad: 12.sp"\nlet c = "Color(red: 1)"\n'
                               'Text("#general").foregroundStyle(Color("name"))\n'
                               'let tag = tags["#AA421D"]\n')
        self.assert_clean(KT, 'val a = "#channel"\nval b = "text 12.sp wide"\nval c = "clasp"\nval d = Foo("#AA421D")\n')

    def test_test_sources_are_exempt(self):
        text = "let c = Color(red: 1, green: 0, blue: 0)\n"
        self.write("src/ios/SenkoTests/RowTests.swift", text)
        self.write("src/ios/SenkoUITests/RowUITests.swift", text)
        self.write("src/ios/SenkoClipUITests/Row.swift", text)
        self.write("src/android/app/src/test/java/com/usesenko/app/RowTest.kt", "val c = Color.Red\n")
        self.write("src/android/app/src/androidTest/java/com/usesenko/app/RowTest.kt", "val c = Color.Red\n")
        self.write("src/android/app/src/debug/java/com/usesenko/app/Gallery.kt", "val c = Color.Red\n")
        self.assertEqual(self.run_check().returncode, 0)

    def test_a_folder_named_tests_inside_a_target_is_checked(self):
        self.write("src/ios/Views/ABTests/Row.swift", "let c = Color(red: 1, green: 0, blue: 0)\n")
        self.assertIn("src/ios/Views/ABTests/Row.swift:1: colour:", self.run_check().stdout)

    def test_style_files_are_exempt_only_when_listed(self):
        self.write("scripts/style/style-files.txt", "# style files\nsrc/ios/SenkoStyle/Tokens/**\n"
                                                    f"{APP}/ui/theme/SenkoPalette.kt  # palette\n"
                                                    f"{APP}/ui/components/SenkoButton.kt\n")
        self.write("src/ios/SenkoStyle/Tokens/Deep/SenkoColor.swift", "let c = Color(red: 1, green: 0, blue: 0)\n")
        self.write(f"{APP}/ui/theme/SenkoPalette.kt", "val c = Color(0xFFAA421D)\nval r = RoundedCornerShape(12.dp)\n")
        self.write(f"{APP}/ui/components/SenkoButton.kt", "@Composable\nfun SenkoButton() { Button(onClick = {}) {} }\n")
        self.assertEqual(self.run_check().returncode, 0)
        # an unlisted file in the same folders is checked
        self.write(f"{APP}/ui/components/ModelPicker.kt", "val c = Color.Red\n")
        self.write("src/ios/SenkoStyle/Other/Row.swift", "x.cornerRadius(8)\n")
        out = self.run_check().stdout
        self.assertIn("ModelPicker.kt:1: colour:", out)
        self.assertIn("src/ios/SenkoStyle/Other/Row.swift:1: radius:", out)

    def test_no_source_files_exits_2(self):
        self.write("src/shared/a.txt", "x\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 2)
        self.assertIn("no source files", result.stderr)

    def test_surfaces_not_in_1_0_are_skipped(self):
        text = "let c = Color(red: 1, green: 0, blue: 0)\nx.cornerRadius(8)\nSlider(value: $v)\n"
        for rel in ("src/ios/SenkoWatchUITests/A.swift", "src/ios/AgentWidget/A.swift", "src/ios/ShareExtension/A.swift",
                    "src/ios/ShareActions/A.swift"):
            self.write(rel, text)
        self.write(f"{APP}/widget/A.kt", "val c = Color.Red\nval s = RoundedCornerShape(12.dp)\n")
        self.assertEqual(self.run_check().returncode, 0)

    def test_watch_is_in_scope(self):
        self.write("src/ios/SenkoWatch/A.swift", "x.cornerRadius(8)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("src/ios/SenkoWatch/A.swift:1: radius:", result.stdout)

    def test_app_clip_stays_in_scope(self):
        self.write("src/ios/SenkoClip/A.swift", "x.cornerRadius(8)\n")
        self.assertEqual(self.run_check().returncode, 1)

    def test_multi_line_strings_are_skipped(self):
        self.assert_clean(IOS, 'let s = """\nColor(red: 3, green: 0, blue: 0)\nx.cornerRadius(8)\n"""\nlet one = """Color(red: 1)"""\n')
        self.assert_clean(KT, 'val s = """\n  val c = Color.Red\n  RoundedCornerShape(8.dp)\n""".trimIndent()\nval one = """Color.Red"""\n')
        # code before the opening and after the closing line is still checked
        self.write(IOS, 'x.cornerRadius(8); let s = """\nColor(red: 3)\n"""\nx.cornerRadius(9)\n')
        result = self.run_check()
        self.assertEqual(result.stdout.count(": radius:"), 2, result.stdout)
        self.assertNotIn("colour", result.stdout)

    def test_triple_quote_in_a_comment_opens_nothing(self):
        self.write(IOS, 'let a = 1 // \"\"\" x\nx.cornerRadius(3)\nlet s = \"\"\"\nColor(red: 1)\n\"\"\"\n')
        result = self.run_check()
        self.assertIn(f"{IOS}:2: radius:", result.stdout)
        self.assertNotIn("colour", result.stdout)
        self.write(KT, 'val a = 1 // \"\"\"\n// \"\"\"\nval c = Color.Red\n')
        self.assertIn(f"{KT}:3: colour:", self.run_check().stdout)

    def test_code_around_triple_quotes_is_checked(self):
        self.write(IOS, 'let s = \"\"\"\nColor(red: 1)\n\"\"\" ; x.cornerRadius(2)\nx.cornerRadius(4); let t = \"\"\"\nx\n\"\"\"\n')
        out = self.run_check().stdout
        self.assertIn(f"{IOS}:3: radius:", out)
        self.assertIn(f"{IOS}:4: radius:", out)
        self.assertNotIn(f"{IOS}:2:", out)
        self.write(IOS, 'let r = #\"\"\"\nColor(red: 1) cornerRadius: 8\n\"\"\"#\nx.cornerRadius(5)\n')
        out = self.run_check().stdout
        self.assertEqual(out.count(": radius:"), 1, out)
        self.assertIn(f"{IOS}:4: radius:", out)

    def test_other_languages_and_trees_are_ignored(self):
        self.write("src/ios/Row.m", "Color(red: 1)\n")
        self.write("src/android/app/src/main/res/layout/a.xml", "Color(red: 1)\n")
        self.write("src/shared/core/a.swift", "let c = Color(red: 1, green: 0, blue: 0)\n")
        self.write(IOS, "let a = 1\n")
        self.assertEqual(self.run_check().returncode, 0)

    def test_excused_path_skips_colour_only(self):
        self.write("scripts/style/excused-paths.txt", "# content\nsrc/ios/Linux/**  # terminal colours\n"
                                                      f"{APP}/code/*/Palette.kt  # syntax\n")
        self.write("src/ios/Linux/Deep/Term.swift", "let c = Color(red: 1, green: 0, blue: 0)\n")
        self.write(f"{APP}/code/core/Palette.kt", "val c = Color(0xFFAA421D)\n")
        self.assertEqual(self.run_check().returncode, 0)
        self.write("src/ios/Linux/Deep/Term.swift", "let c = Color(red: 1, green: 0, blue: 0)\nx.cornerRadius(8)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("src/ios/Linux/Deep/Term.swift:2: radius:", result.stdout)
        self.assertNotIn("colour", result.stdout)
        self.write(f"{APP}/code/core/Palette.kt", "val r = RoundedCornerShape(12.dp)\n")
        self.assertIn("Palette.kt:1: radius:", self.run_check().stdout)

    def test_excused_glob_single_star_stays_in_folder(self):
        self.write("scripts/style/excused-paths.txt", f"{APP}/code/*.kt\n")
        self.write(f"{APP}/code/Palette.kt", "val c = Color.Red\n")
        self.write(f"{APP}/code/core/Palette.kt", "val c = Color.Red\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("code/core/Palette.kt:1: colour:", result.stdout)
        self.assertNotIn("code/Palette.kt:1", result.stdout)

    def test_exception_marker(self):
        self.assert_clean(IOS, "let c = Color(red: 1, green: 0, blue: 0) // style: exception (Chat content: user-picked swatch)\n")
        self.assert_clean(IOS, "// style: exception (Camera and media overlays: chrome stays white on black)\nx.foregroundStyle(.white)\n")
        self.assert_clean(KT, "// style: exception (Chat content: user-picked swatch)\nval c = Color.Red\n")

    def test_marker_needs_reason_and_reaches_one_line(self):
        self.write(IOS, "let c = Color(red: 1) // style: exception ()\n")
        self.assertEqual(self.run_check().returncode, 1)
        self.write(IOS, "let c = Color(red: 1) // style: exception\n")
        self.assertEqual(self.run_check().returncode, 1)
        self.write(IOS, "// style: exception (Chat content: a reason)\nlet a = 1\nlet c = Color(red: 1)\n")
        self.assertEqual(self.run_check().returncode, 1)

    def test_marker_on_a_code_line_does_not_reach_the_next_line(self):
        self.write(IOS, "let c = Color(red: 1) // style: exception (Chat content: swatch)\nlet d = Color(red: 2)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"{IOS}:2: colour:", result.stdout)
        self.assertNotIn(f"{IOS}:1:", result.stdout)

    def test_summary_counts_findings_and_exceptions(self):
        self.write(IOS, "let c = Color(red: 1)\nlet d = Color(red: 2) // style: exception (Chat content: swatch)\n"
                        "x.padding(13)\nx.padding(16)\n")
        self.write(KT, "val s = RoundedCornerShape(12.dp)\n")
        result = self.run_check("--summary")
        self.assertEqual(result.returncode, 1)
        self.assertRegex(result.stdout, r"colour:\s+ios 1,\s+android 0")
        self.assertRegex(result.stdout, r"radius:\s+ios 0,\s+android 1")
        self.assertRegex(result.stdout, r"padding:\s+ios 1,\s+android 0")
        self.assertRegex(result.stdout, r"exceptions:.*colour 1")

    # Padding
    def test_padding_reports_only_with_flag_and_never_fails(self):
        self.write(IOS, "x.padding(13)\nx.padding(.horizontal, 7)\nVStack(spacing: 5) {\nx.padding(16)\nx.padding(.top, 8)\n")
        self.write(KT, "m.padding(horizontal = 13.dp, vertical = 8.dp)\nColumn(verticalArrangement = Arrangement.spacedBy(7.dp))\n"
                       "m.padding(16.dp)\nm.padding(start = 0.dp)\n")
        plain = self.run_check()
        self.assertEqual(plain.returncode, 0)
        self.assertNotIn("padding", plain.stdout)
        shown = self.run_check("--report-padding")
        self.assertEqual(shown.returncode, 0)
        for rel, line in ((IOS, 1), (IOS, 2), (IOS, 3), (KT, 1), (KT, 2)):
            self.assertIn(f"{rel}:{line}: padding:", shown.stdout)
        for rel, line in ((IOS, 4), (IOS, 5), (KT, 3), (KT, 4)):
            self.assertNotIn(f"{rel}:{line}: padding:", shown.stdout)

    def test_padding_never_fails_a_run(self):
        self.write(IOS, "x.padding(13)\n")
        self.assertEqual(self.run_check().returncode, 0)
        self.write(IOS, "x.padding(13)\nx.cornerRadius(8)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("padding", result.stdout)

    # The plain ban (Task 17d): every unmarked finding fails; there is no baseline.
    def test_plain_ban_one_unmarked_finding_fails(self):
        self.write(IOS, "let a = 1\n")
        self.assertEqual(self.run_check().returncode, 0)
        self.write(IOS, "let a = 1\nx.cornerRadius(8)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"{IOS}:2: radius:", result.stdout)

    def test_plain_ban_passes_on_a_validly_marked_line(self):
        self.assert_clean(IOS, "x.cornerRadius(8) // style: exception (Chat content: bubble tail)\n")
        self.assert_clean(KT, "// style: exception (Terminal: the terminal's own palette)\nval c = Color.Red\n")

    def test_plain_ban_fails_on_an_unknown_class_or_empty_reason(self):
        for marker in ("(Forwarder: forwards to the capsule)", "(Chat content:  )"):
            self.write(KT, f"val a = 1 // style: exception {marker}\n")
            result = self.run_check()
            self.assertEqual(result.returncode, 1, marker)
            self.assertIn(f"{KT}:1: bad-marker:", result.stdout, marker)

    def test_plain_ban_prints_per_class_totals(self):
        self.write(IOS, "x.cornerRadius(8) // style: exception (Chat content: bubble tail)\n"
                        "// style: exception (Terminal: palette)\nlet d = Color(red: 2)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("exceptions by class: Chat content 1, Terminal 1", result.stdout)
        self.write(IOS, "let a = 1\n")
        self.assertIn("exceptions by class: none", self.run_check().stdout)

    def test_baseline_options_are_gone(self):
        self.write(IOS, "x.cornerRadius(8)\n")
        self.write("baseline.json", json.dumps({IOS: {"radius": 1}}))
        for option in ("--baseline", "--write-baseline"):
            result = self.run_check(option, str(self.root / "baseline.json"))
            self.assertEqual(result.returncode, 2, option)
            self.assertIn("unrecognized arguments", result.stderr, option)

    # Gaps closed in the clean-up (Task 17a)
    def test_raw_control_kotlin_icon_buttons(self):
        for name in ("IconButton", "FilledIconButton", "OutlinedIconButton", "FilledTonalIconButton"):
            self.assert_flags(KT, 2, "raw-control", f"    {name}(onClick = {{}}) {{")
            self.assert_flags(KT, 2, "raw-control", f"    androidx.compose.material3.{name}(onClick = {{}}) {{")
        self.write(KT, "IconButton(onClick = {}) { Icon(a, null) }\n")
        self.assertEqual(self.run_check().stdout.count(": raw-control:"), 1)
        self.assert_clean(KT, "SenkoIconButton(onClick = {}) {}\nval b = SenkoFilledIconButton(a)\nfun IconButton(a: Int) {}\n")

    def test_raw_control_kotlin_type_declarations_are_not_calls(self):
        self.assert_clean(KT, "data class Slider(val value: Float)\nclass Slider(val a: Int)\nprivate class Button(a: Int)\n"
                              "enum class TextField(val id: Int) {\nsealed class DropdownMenu(val a: Int)\n"
                              "object Button {\ninterface Slider {\ninternal data class AlertDialog(val a: Int)\n"
                              "value class Button(val a: Int)\nannotation class Slider(val a: Int)\n")
        self.assert_flags(KT, 2, "raw-control", "val s = Slider(value = v, onValueChange = {})")

    def test_raw_control_kotlin_constructing_a_type_the_file_declares(self):
        # VideoControls.kt: `sealed class VideoEffectControl { data class Slider(...) }` built as `Slider(range, ...)`.
        model = ("sealed class Control {\n    data class Slider(val range: Int) : Control()\n    object Toggle : Control()\n"
                 "    companion object {\n        fun of(kind: String) = when (kind) {\n            \"a\" -> Slider(1)\n"
                 "            else -> Toggle\n        }\n    }\n}\n")
        self.assert_clean(KT, model)
        self.assert_clean(KT, "import androidx.compose.material3.*\n" + model)
        # The Material one stays a finding: imported by name, or written with its package.
        self.write(KT, "import androidx.compose.material3.Slider\n" + model)
        self.assertIn(f"{KT}:7: raw-control:", self.run_check().stdout)
        self.write(KT, model + "val s = androidx.compose.material3.Slider(value = v, onValueChange = {})\n")
        self.assertIn(f"{KT}:11: raw-control:", self.run_check().stdout)
        # Another control name in the same file is still the Material one.
        self.write(KT, model + "val b = Button(onClick = {}) {}\n")
        self.assertIn(f"{KT}:11: raw-control:", self.run_check().stdout)

    def test_raw_control_own_type_skip_is_tight(self):
        # Review I1: only a class/object nested in a type, declared on a code line, and only calls inside that type.
        cases = {
            "top-level private class, star import": "import androidx.compose.material3.*\nprivate class Button\n"
                                                    "@Composable fun A() { Button(onClick = {}) { Text(a) } }\n",
            "a comment": "// class Button was here\nfun A() { Button(onClick = {}) {} }\n",
            "a string": 'val s = "class IconButton"\nfun A() { IconButton(onClick = {}) {} }\n',
            "top-level private class": "private class TextButton\nfun A() { TextButton(onClick = {}) {} }\n",
            "typealias": "private typealias AlertDialog = Unit\nfun A() { AlertDialog(onDismissRequest = {}) }\n",
            "nested interface": "sealed class C {\n    interface Slider\n    fun a() = Slider(value = v, onValueChange = {})\n}\n",
            "call outside the enclosing type": "sealed class C {\n    data class Slider(val r: Int) : C()\n}\n"
                                               "fun a() = Slider(value = v, onValueChange = {})\n",
            "nested in a function, not a type": "fun a() {\n    class Slider(val r: Int)\n}\n"
                                                "fun b() = Slider(value = v, onValueChange = {})\n",
        }
        for name, text in cases.items():
            self.write(KT, text)
            result = self.run_check()
            self.assertEqual(result.returncode, 1, name)
            self.assertIn(": raw-control:", result.stdout, name)

    def test_declare_sees_through_a_comment_after_composable(self):
        self.assert_flags(KT, 4, "declare", "@Composable\n// the row's action\nfun SaveButton() {\n}")
        self.assert_flags(KT, 4, "declare", "@Composable\n/* the row's action */\nfun SaveButton() {\n}")

    def test_marker_reaches_a_declaration_across_annotations_only(self):
        body = "fun SaveButton() {\n    Text(a)\n}\n"
        self.assert_clean(KT, "// style: exception (Chat content: the composer's send)\n@Composable\n" + body)
        self.assert_clean(KT, "// style: exception (Chat content: the composer's send)\n@OptIn(X::class)\n"
                              "@Composable\n" + body)
        self.assert_clean(KT, "@Composable\n// style: exception (Chat content: the composer's send)\n" + body)
        self.write(KT, "// style: exception (Chat content: the composer's send)\n// a note\n@Composable\n" + body)
        self.assertIn(f"{KT}:4: declare:", self.run_check().stdout)
        self.write(KT, "// style: exception (Chat content: the composer's send)\n@Composable val a = 1\n@Composable\n" + body)
        self.assertIn(f"{KT}:4: declare:", self.run_check().stdout)

    def test_accent_colour_swift(self):
        for text in ("let c = Color.accentColor", "x.foregroundStyle(.accentColor)", "x.tint(.accentColor)",
                     "x.tint(Color.accentColor)", "x.fill(on ? .accentColor : SenkoColor.ink)"):
            self.assert_flags(IOS, 2, "colour", text)
            self.assertIn("SenkoColor.ember", self.run_check().stdout)
        self.write(IOS, "x.tint(Color.accentColor)\n")
        self.assertEqual(self.run_check().stdout.count(": colour:"), 1)
        self.assert_clean(IOS, "x.accentColor(SenkoColor.ember)\nlet accentColor = SenkoColor.ember\nlet b = theme.accentColor\n")

    def test_font_scaled_from_another_size(self):
        for text in ("let s = UIFont.labelFontSize * 1.2", "let s = base.pointSize * 0.9", "let s = font.pointSize*2",
                     "let s = style.fontSize * scale"):
            self.assert_flags(IOS, 2, "font", text)
        for text in ("val s = MaterialTheme.typography.bodySmall.fontSize * 0.85", "val s = size.sp * 1.2",
                     "Text(a, fontSize = style.fontSize * zoom)", "val s = base.value.sp * 2"):
            self.assert_flags(KT, 2, "font", text)
        self.write(IOS, "let a = 1\n")
        self.write(KT, "val s = 14.sp * 1.2\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 1)
        self.assert_clean(KT, "val w = width * 0.5f\nval f = style.fontSize\n")
        self.assert_clean(IOS, "let w = fontSize\nlet h = rowHeight * 2\n")

    def test_font_system_style_inside_a_ternary(self):
        for text in ("Text(a).font(on ? .caption : .footnote)", "Text(a).font(on ? SenkoType.body.font : .caption2)"):
            self.write(IOS, f"let a = 1\n{text}\n")
            self.assertIn(f"{IOS}:2: font:", self.run_check().stdout, text)
        self.write(IOS, "Text(a).font(on ? .caption : .footnote)\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 2)
        self.write(IOS, "Text(a).font(.system(.body, design: .rounded))\nText(a).font(.caption.weight(.bold))\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 2)
        self.assert_clean(IOS, "Text(a).font(on ? SenkoType.body.font : SenkoType.caption.font)\n"
                               "Text(a).font(.senko(.body))\nlet f = SenkoDesign.font(size, relativeTo: .subheadline)\n")
        self.assert_flags(IOS, 2, "font", "Text(a).font(SenkoDesign.font(full ? 18 : 15, relativeTo: .subheadline))")
        self.write(IOS, "Text(a).font(SenkoDesign.font(full ? 18 : 15, relativeTo: .subheadline))\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 1)

    # Marker classes
    def test_marker_class_must_be_a_named_class(self):
        for marker in ("(Forwarder: forwards to the capsule)", "(user-picked swatch)", "(Chat content:   )",
                       "(Chat content)", "(chat content: lower case)", ""):
            self.write(KT, f"// style: exception {marker}\nval c = Color.Red\n")
            out = self.run_check().stdout
            self.assertIn(f"{KT}:1: bad-marker:", out, marker)
            self.assertIn(f"{KT}:2: colour:", out, marker)
        self.write(IOS, "let c = Color(red: 1) // style: exception (Terminal fg)\n")
        self.assertIn(f"{IOS}:1: bad-marker:", self.run_check().stdout)

    def test_marker_without_a_reason_names_the_missing_reason(self):
        self.write(KT, "// style: exception (Chat content)\nval c = Color.Red\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:1: bad-marker: missing reason for Chat content", out)
        self.assertNotIn("unknown exception class", out)

    def test_every_named_class_is_accepted(self):
        sys.path.insert(0, str(SCRIPT.parent))
        import check_style
        for cls in check_style.EXCEPTION_CLASSES:
            if cls == "Style composition":
                continue
            self.assert_clean(KT, f"// style: exception ({cls}: a reason (with brackets))\nval c = Color.Red\n")

    def test_exception_classes_match_the_spec_table(self):
        sys.path.insert(0, str(SCRIPT.parent))
        import check_style
        spec = (SCRIPT.parents[2] / "docs/design/senko-style.md").read_text(encoding="utf-8")
        section = spec.split("## Named exception classes", 1)[1].split("\n## ", 1)[0]
        rows = [line.split("|")[1].strip() for line in section.splitlines() if line.startswith("| ")]
        self.assertEqual(rows[:2], ["Class", "---"])
        self.assertEqual(list(check_style.EXCEPTION_CLASSES), rows[2:])
        self.assertIn("Style composition", check_style.EXCEPTION_CLASSES)

    def test_a_marker_in_a_string_is_not_a_marker(self):
        self.assert_clean(KT, 'val s = "// style: exception (nonsense)"\n')
        self.assert_clean(IOS, 'let s = "// style: exception"\n')

    def test_bad_marker_is_in_the_summary(self):
        self.write(KT, "// style: exception (Forwarder: x)\nval a = 1\n")
        self.assertRegex(self.run_check("--summary").stdout, r"bad-marker:\s+ios 0,\s+android 1")

    def test_per_class_exception_totals(self):
        self.write(IOS, "let c = Color(red: 1) // style: exception (Chat content: swatch)\n"
                        "// style: exception (Terminal: palette)\nlet d = Color(red: 2); x.cornerRadius(3)\n")
        for args in ((), ("--summary",)):
            out = self.run_check(*args).stdout
            self.assertIn("exceptions by class:", out)
            self.assertRegex(out, r"Chat content 1\b")
            self.assertRegex(out, r"Terminal 2\b")

    # Style composition
    def components(self):
        self.write("scripts/style/style-files.txt", f"src/ios/SenkoStyle/Components/**\nsrc/ios/SenkoStyle/Tokens/**\n"
                                                    f"{APP}/ui/components/SenkoActionButton.kt\n{APP}/ui/theme/SenkoTokens.kt\n")
        self.write("src/ios/SenkoStyle/Components/SenkoCircleButton.swift",
                   "struct SenkoCircleButton: View {\n}\nextension ButtonStyle where Self == SenkoActionButtonStyle {\n"
                   "    static func senko(_ k: Kind) -> Self { .init() }\n}\n")
        self.write("src/ios/SenkoStyle/Tokens/SenkoSpace.swift", "enum SenkoSpace {\n}\n")
        self.write(f"{APP}/ui/components/SenkoActionButton.kt", "@Composable\nfun SenkoActionButton(a: Int) {\n}\n")
        self.write(f"{APP}/ui/theme/SenkoTokens.kt", "object SenkoSpace {\n}\n")

    COMPOSED = "// style: exception (Style composition: one Style action)\n@Composable\nfun SaveButton() {\n{body}\n}\n"

    def composed(self, body):
        return self.COMPOSED.replace("{body}", body)

    def test_style_composition_valid(self):
        self.components()
        self.assert_clean(KT, self.composed("    SenkoActionButton(1)\n    Row(Modifier.padding(SenkoSpace.s8)) {}"))
        self.assert_clean(KT, "// style: exception (Style composition: one Style action)\n@Composable fun SaveButton(\n"
                              "    onClick: () -> Unit = {},\n) {\n    SenkoActionButton(1)\n}\n")
        self.assert_clean(IOS, "// style: exception (Style composition: one circle)\nstruct SaveButton: View {\n"
                               "    var body: some View {\n        SenkoCircleButton()\n    }\n}\n")
        self.assert_clean(IOS, "// style: exception (Style composition: one action)\nstruct SaveButton: View {\n"
                               "    var body: some View {\n        Button(a) {}.buttonStyle(.senko(.primary))\n    }\n}\n")

    def test_style_composition_needs_a_senko_component(self):
        self.components()
        for body in ("    Row { Text(a) }", "    Row(Modifier.padding(SenkoSpace.s8)) {}"):
            self.write(KT, self.composed(body))
            out = self.run_check().stdout
            self.assertIn(f"{KT}:1: bad-marker:", out, body)
            self.assertIn(f"{KT}:3: declare:", out, body)

    def test_style_composition_body_has_no_raw_values(self):
        self.components()
        for body in ("    SenkoActionButton(1)\n    Text(a, fontSize = 13.sp)", "    SenkoActionButton(1)\n    Box(Modifier.padding(7.dp))",
                     "    SenkoActionButton(1)\n    val c = Color.Red", "    SenkoActionButton(1)\n    IconButton(onClick = {}) {}",
                     "    SenkoActionButton(1)\n    Box(Modifier.clip(RoundedCornerShape(6.dp)))",
                     "    SenkoActionButton(1)\n    // style: exception (Chat content: a bubble)\n    val c = Color.Red\n"
                     "    DropdownMenuItem(text = {}, onClick = {})"):
            self.write(KT, self.composed(body))
            out = self.run_check().stdout
            self.assertIn(f"{KT}:1: bad-marker:", out, body)
            self.assertIn(f"{KT}:3: declare:", out, body)
        self.write(IOS, "// style: exception (Style composition: one circle)\nstruct SaveButton: View {\n"
                        "    var body: some View {\n        SenkoCircleButton().padding(7)\n    }\n}\n")
        self.assertIn(f"{IOS}:1: bad-marker:", self.run_check().stdout)

    def test_style_composition_allows_raw_values_with_their_own_marker(self):
        self.components()
        row = ("    SenkoActionButton(1)\n    // style: exception (System alerts, menus and lists: the platform toast)\n"
               "    Toast.makeText(context, a, Toast.LENGTH_SHORT).show()\n"
               "    Text(a, fontSize = 13.sp) // style: exception (Document and canvas content: the page's own text)")
        self.assert_clean(KT, self.composed(row))
        # the system class no longer excuses an Android menu row, so it voids the composition (follow-up rule 1)
        self.write(KT, self.composed("    SenkoActionButton(1)\n    // style: exception (System alerts, menus and lists: a row)\n"
                                     "    DropdownMenuItem(text = {}, onClick = {})"))
        self.assertIn(f"{KT}:1: bad-marker: Style composition body has a raw value", self.run_check().stdout)
        # a broken marker on the raw value does not count
        self.write(KT, self.composed("    SenkoActionButton(1)\n    // style: exception (Forwarder: x)\n"
                                     "    DropdownMenuItem(text = {}, onClick = {})"))
        out = self.run_check().stdout
        self.assertIn(f"{KT}:1: bad-marker: Style composition body has a raw value", out)
        self.assertIn(f"{KT}:3: declare:", out)
        # nor does a composition that only lends another composition's excused values
        self.write(KT, self.composed("    SenkoActionButton(1)\n    DropdownMenuItem(text = {}, onClick = {})"))
        self.assertIn(f"{KT}:1: bad-marker: Style composition body has a raw value", self.run_check().stdout)

    def test_style_composition_must_mark_a_declaration(self):
        self.components()
        self.write(KT, "// style: exception (Style composition: a call)\nval c = Color.Red\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:1: bad-marker:", out)
        self.assertIn(f"{KT}:2: colour:", out)

    def test_style_composition_follows_one_level(self):
        self.components()
        first = "// style: exception (Style composition: one Style action)\n@Composable\nfun SaveButton() {\n    SenkoActionButton(1)\n}\n"
        second = "// style: exception (Style composition: lays out SaveButtons)\n@Composable\nfun SaveButtonRow() {\n    SaveButton()\n}\n"
        self.assert_clean(KT, first + second)
        third = "// style: exception (Style composition: lays out rows)\n@Composable\nfun SaveButtonMenu() {\n    SaveButtonRow()\n}\n"
        self.write(KT, first + second + third)
        out = self.run_check().stdout
        self.assertIn(f"{KT}:11: bad-marker:", out)
        self.assertNotIn(f"{KT}:6: bad-marker:", out)
        # an overload may lean on its namesake
        self.assert_clean(KT, first + "// style: exception (Style composition: the model form)\n@Composable\n"
                              "fun SaveButton(model: Model) = SaveButton()\n")
        # a declaration without a valid marker does not lend its components
        plain = "@Composable\nprivate fun Inner() {\n    SenkoActionButton(1)\n}\n"
        self.write(KT, plain + "// style: exception (Style composition: x)\n@Composable\nfun SaveButton() {\n    Inner()\n}\n")
        self.assertIn(f"{KT}:5: bad-marker:", self.run_check().stdout)

    # Name allowlist
    NAME_FILE = f"{APP}/images/ui/ImagesLayersPanel.kt"

    def test_name_allowlist(self):
        self.assert_clean(self.NAME_FILE, "@Composable\nprivate fun NameButton(row: Row) {\n    Column {\n        Text(row.name)\n"
                                          "    }\n}\n")
        self.write(self.NAME_FILE, "val a = 1\n")
        self.assert_flags(KT, 3, "declare", "@Composable\nprivate fun NameButton(row: Row) {\n    Text(row.name)\n}")

    def test_name_allowlist_refuses_a_body_with_raw_values(self):
        self.write(self.NAME_FILE, "@Composable\nprivate fun NameButton(row: Row) {\n    Column(Modifier.clip(RoundedCornerShape(6.dp))) {\n"
                                   "        Text(row.name)\n    }\n}\n")
        out = self.run_check().stdout
        self.assertIn(f"{self.NAME_FILE}:2: declare:", out)
        self.assertIn(f"{self.NAME_FILE}:3: radius:", out)


    # Review round 1
    def test_font_product_converted_to_sp(self):
        for text in ("Text(a, fontSize = (size.value * 0.42f).sp)", "val s = (fontSize.value * .85f).sp",
                     "val s = maxOf(9f, heightDp.value * 0.72f).sp"):
            self.assert_flags(KT, 2, "font", text)
        self.write(IOS, "let a = 1\n")
        self.write(KT, "val s = (style.fontSize * 0.8).sp\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 1)
        self.assert_clean(KT, "val w = (size.value * 0.5f).dp\nval s = (a + b).sp.value\n")

    def test_style_composition_overload_needs_its_own_reference(self):
        self.components()
        first = "// style: exception (Style composition: x)\n@Composable\nfun SaveButton() {\n    SenkoActionButton(1)\n}\n"
        self.write(KT, first + "// style: exception (Style composition: y)\n@Composable\nfun SaveButton(m: Int) {\n"
                              "    Row { Text(a) }\n}\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:6: bad-marker:", out)
        self.assertNotIn(f"{KT}:1: bad-marker:", out)

    def test_style_composition_parameter_types_are_not_composition(self):
        self.components()
        self.write(f"{APP}/ui/components/SenkoActionButton.kt", "@Composable\nfun SenkoActionButton(a: Int) {\n}\n"
                                                                 "enum class SenkoActionKind { Primary }\n")
        self.write(KT, "// style: exception (Style composition: x)\n@Composable\nfun SaveButton(kind: SenkoActionKind,\n"
                       "    other: SenkoActionKind) {\n    Row { Text(a) }\n}\n")
        self.assertIn(f"{KT}:1: bad-marker:", self.run_check().stdout)
        self.assert_clean(KT, "// style: exception (Style composition: x)\n@Composable\nfun SaveButton(kind: SenkoActionKind) {\n"
                              "    SenkoActionButton(1)\n}\n")

    def test_declared_generic_fun_and_material2_package(self):
        self.assert_clean(KT, "private fun <T> Slider(a: T) {}\n")
        self.assert_flags(KT, 2, "raw-control", "    androidx.compose.material.IconButton(onClick = {}) {")

    def test_declare_sees_through_a_blank_line_after_composable(self):
        self.assert_flags(KT, 4, "declare", "@Composable\n\nfun SaveButton() {\n}")

    def test_font_spelled_out_text_style(self):
        self.assert_flags(IOS, 2, "font", "Text(a).font(Font.caption)")
        self.write(IOS, "Text(a).font(isBig ? Font.title : Font.caption)\n")
        self.assertEqual(self.run_check().stdout.count(": font:"), 2)

    def test_accent_colour_case_key_path_and_subscript(self):
        self.assert_clean(IOS, "case .accentColor:\nlet k = \\.accentColor\nlet v = dict[.accentColor]\n")

    def test_prose_quoting_the_marker_form_is_not_a_marker(self):
        self.assert_clean(KT, "// Mark lines with // style: exception (<class>: <reason>)\nval a = 1\n")


    # Style token constructors called with raw values
    def test_token_constructor_with_a_raw_size_or_colour(self):
        for text in ("Text(a).font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))",
                     "let f = SenkoType.manrope(full ? 18 : 15)", "let f = SenkoType.manrope(base * 1.2, relativeTo: .body)"):
            self.assert_flags(IOS, 2, "font", text)
            self.assertIn("SenkoType.manrope", self.run_check().stdout)
        for text in ("static let video = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63)",
                     "let c = SenkoColor.dynamic(0x2F578A, 0x93BAE9, lightAlpha: 0.5)",
                     "let c = SenkoColor.dynamic(tone, 16777215)"):
            self.assert_flags(IOS, 2, "colour", text)
            self.assertIn("SenkoColor.dynamic", self.run_check().stdout)
        self.write(IOS, "let c = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63)\nlet f = SenkoType.manrope(15)\n")
        out = self.run_check().stdout
        self.assertEqual((out.count(": colour:"), out.count(": font:")), (1, 1), out)

    def test_token_constructor_with_tokens_or_values(self):
        self.assert_clean(IOS, "let f = SenkoType.manrope(SenkoType.body.size, relativeTo: .body)\n"
                               "let g = SenkoType.manrope(size, relativeTo: .title3, medium: true)\n"
                               "let c = SenkoColor.dynamic(value(0), value(1))\nlet d = SenkoColor.dynamic(rgb.light, rgb.dark)\n"
                               "let e = SenkoColor.dynamic(light, dark, lightAlpha: 0.4)\n")

    def test_token_constructor_inside_the_style_folder(self):
        text = "let c = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63)\nlet f = SenkoType.manrope(15)\n"
        self.write("scripts/style/style-files.txt", "src/ios/SenkoStyle/Tokens/**\n")
        self.write("src/ios/SenkoStyle/Tokens/SenkoType.swift", text)
        self.write("src/ios/SenkoStyle/Previews/TypeSamples.swift", text)
        self.assertEqual(self.run_check().returncode, 0, self.run_check().stdout)

    def test_token_constructor_marked(self):
        self.assert_clean(IOS, "// style: exception (Camera and media overlays: the readout over the viewfinder)\n"
                               "Text(a).font(SenkoType.manrope(40, relativeTo: .largeTitle, medium: true))\n"
                               "let c = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63) // style: exception (Document and canvas content: clip)\n")
        self.write(IOS, "// style: exception (Forwarder: x)\nlet f = SenkoType.manrope(15)\n")
        self.assertIn(f"{IOS}:2: font:", self.run_check().stdout)
        self.write("scripts/style/excused-paths.txt", "src/ios/Videos/**\n")
        self.write("src/ios/Videos/Clips.swift", "let c = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63)\n")
        self.write(IOS, "let a = 1\n")
        self.assertEqual(self.run_check().returncode, 0)


class FollowupRules(unittest.TestCase):
    """The follow-up rules: Android menu rows and icon sizes, iOS shrinking and glyph helpers."""

    setUp, write, run_check = CheckStyle.setUp, CheckStyle.write, CheckStyle.run_check
    assert_flags, assert_clean = CheckStyle.assert_flags, CheckStyle.assert_clean

    MENU = f"{APP}/ui/components/SenkoMenu.kt"
    WIDGET = f"{APP}/widget/Tile.kt"

    def style_files(self, *paths):
        self.write("scripts/style/style-files.txt", "src/ios/SenkoStyle/Components/**\n" + "".join(p + "\n" for p in paths))

    # 1. Android raw menu row
    def test_menu_row_is_a_raw_control(self):
        for text in ("    DropdownMenuItem(text = { Text(a) }, onClick = {})",
                     "    androidx.compose.material3.DropdownMenuItem(text = {}, onClick = {})",
                     "import androidx.compose.material3.DropdownMenuItem"):
            self.assert_flags(KT, 2, "raw-control", text)
        self.write(KT, "SenkoMenu(open, {}) {\n    DropdownMenuItem(\n        text = { Text(a) },\n        onClick = {},\n    )\n}\n")
        self.assertIn(f"{KT}:2: raw-control:", self.run_check().stdout)
        self.write(KT, "val m = foo.bar()\n    .let { DropdownMenuItem(text = {}, onClick = {}) }\n")
        self.assertIn(f"{KT}:2: raw-control:", self.run_check().stdout)

    def test_menu_row_allowed_shapes(self):
        self.assert_clean(KT, "SenkoMenu(open, {}) {\n    SenkoMenuItem(label = a, onClick = {})\n"
                              "    SenkoMenuItem(a, {}, tone = SenkoMenuTone.Destructive)\n}\n"
                              "data class DropdownMenuItem(val a: Int)\nimport com.usesenko.app.ui.components.SenkoMenuItem\n")

    def test_menu_row_system_class_no_longer_excuses_it(self):
        for text in ("// style: exception (System alerts, menus and lists: a menu row)\n"
                     "DropdownMenuItem(text = {}, onClick = {})\n",
                     "DropdownMenuItem(text = {}, onClick = {}) // style: exception (System alerts, menus and lists: row)\n",
                     "// style: exception (System alerts, menus and lists: rows)\nimport androidx.compose.material3.DropdownMenuItem\n"):
            self.write(KT, text)
            out = self.run_check().stdout
            self.assertIn(": raw-control: DropdownMenuItem", out, text)
            self.assertIn("SenkoMenuItem", out, text)
        # the same class still excuses other system chrome on the line
        self.assert_clean(KT, "// style: exception (System alerts, menus and lists: the platform toast)\n"
                              "Toast.makeText(context, a, Toast.LENGTH_SHORT).show()\n")

    def test_menu_row_no_class_excuses_it(self):
        # review round 1, Important 1: app code never builds a DropdownMenuItem (SenkoMenuItem has `preview:`)
        for cls in ("Document and canvas content", "Chat content", "Camera and media overlays"):
            for text in (f"// style: exception ({cls}: a row)\nDropdownMenuItem(text = {{}}, onClick = {{}})\n",
                         f"DropdownMenuItem(text = {{}}, onClick = {{}}) // style: exception ({cls}: a row)\n",
                         f"// style: exception ({cls}: rows)\nimport androidx.compose.material3.DropdownMenuItem\n"):
                self.write(KT, text)
                result = self.run_check()
                self.assertEqual(result.returncode, 1, text)
                self.assertIn("no class excuses an Android menu row", result.stdout, text)
        # the marker still excuses the line's other findings
        self.write(KT, "// style: exception (Document and canvas content: x)\n"
                       "Box(Modifier.background(Color.Red)) { DropdownMenuItem(text = {}, onClick = {}) }\n")
        out = self.run_check().stdout
        self.assertIn(": raw-control:", out)
        self.assertNotIn(": colour:", out)

    def test_menu_row_style_layer_and_out_of_scope_are_exempt(self):
        self.style_files(self.MENU)
        self.write(self.MENU, "import androidx.compose.material3.DropdownMenuItem\n@Composable\nfun SenkoMenuItem() {\n"
                              "    DropdownMenuItem(text = {}, onClick = {})\n}\n")
        self.write(self.WIDGET, "DropdownMenuItem(text = {}, onClick = {})\n")
        self.write("src/android/app/src/androidTest/java/com/usesenko/app/MenuTest.kt", "DropdownMenuItem(text = {}, onClick = {})\n")
        self.assertEqual(self.run_check().returncode, 0, self.run_check().stdout)
        # an unlisted file next to it is checked
        self.write(f"{APP}/ui/components/OtherMenu.kt", "DropdownMenuItem(text = {}, onClick = {})\n")
        self.assertIn("OtherMenu.kt:1: raw-control:", self.run_check().stdout)

    # 2. Android off-token icon size
    def test_icon_size_literal_is_flagged(self):
        for text in ("Icon(Icons.Default.Add, null, Modifier.size(20.dp))",
                     "Icon(Icons.Default.Add, null, Modifier.size(24.dp), tint = c)",
                     "Icon(a, null, modifier = Modifier.size(20.dp))",
                     "Icon(a, null, Modifier.padding(2.dp).size(20.dp))",
                     "Icon(a, null, Modifier.size(20.dp).alpha(0.5f))",
                     "Icon(a, null, Modifier.size(width = 20.dp, height = 18.dp))",
                     "Icon(a, null, Modifier.requiredSize(14.dp))",
                     "Icon(a, null, Modifier.size(SenkoIconSize.large + 4.dp))",
                     "androidx.compose.material3.Icon(a, null, Modifier.size(20.dp))",
                     "Row { Icon(a, null, Modifier.size(20.dp)); Text(b) }",
                     "SenkoMark(20.dp)", "SenkoMark(size = 20.dp, tint = c)", "SenkoMark(modifier = Modifier.size(20.dp))",
                     "SenkoIconButton(onClick = {}, icon = a, iconSize = 22.dp)"):
            self.assert_flags(KT, 2, "icon-size", text)
        self.write(KT, "Icon(a, null, Modifier.size(width = 20.dp, height = 18.dp))\n")
        self.assertEqual(self.run_check().stdout.count(": icon-size:"), 1)

    def test_icon_size_other_size_modifiers_and_literal_forms(self):
        # review round 1, Minor 2
        for text in ("Icon(a, null, Modifier.requiredWidth(18.dp).requiredHeight(18.dp))",
                     "Icon(a, null, Modifier.width(18.dp))", "Icon(a, null, Modifier.sizeIn(maxWidth = 18.dp))",
                     "Icon(a, null, Modifier.requiredSizeIn(minWidth = 18.dp))",
                     "Icon(a, null, Modifier.defaultMinSize(18.dp, 18.dp))", "Icon(a, null, Modifier.size((20 * scale).dp))",
                     "Icon(a, null, Modifier.size(20f.dp))", "Icon(a, null, Modifier.size(Dp(20f)))",
                     "SenkoMark(size = Dp(20f))", "SenkoIconButton(onClick = {}, icon = a, iconSize = 20f.dp)"):
            self.assert_flags(KT, 2, "icon-size", text)
        self.write(KT, "Icon(a, null, Modifier.requiredWidth(18.dp).requiredHeight(18.dp))\n")
        self.assertEqual(self.run_check().stdout.count(": icon-size:"), 2)
        self.assert_clean(KT, "Icon(a, null, Modifier.size((SenkoIconSize.large.value * scale).dp))\n"
                              "Icon(a, null, Modifier.width(SenkoIconSize.large).offset(x = 2.dp))\n"
                              "Icon(a, null, Modifier.size(Dp(size)))\nIcon(a, null, Modifier.size(0.dp))\n")

    def test_icon_size_icon_button_frame_is_not_a_glyph_size(self):
        # review round 1, Minor 3: a SenkoIconButton's modifier sizes its frame; its glyph is `iconSize`
        self.assert_clean(KT, "SenkoIconButton(a, \"x\", {}, modifier = Modifier.size(40.dp))\n"
                              "SenkoIconButton(a, \"x\", {}, Modifier.requiredSize(44.dp))\n")
        self.assert_flags(KT, 2, "icon-size", "SenkoIconButton(a, \"x\", {}, Modifier.size(40.dp), iconSize = 20.dp)")
        # an Icon inside its lambda is still read
        self.assert_flags(KT, 2, "icon-size", "SenkoIconButton(onClick = { show(Icon(a, null, Modifier.size(20.dp))) })")

    def test_icon_size_multi_line_and_chained(self):
        self.write(KT, "Icon(\n    imageVector = a,\n    contentDescription = null,\n    modifier = Modifier\n"
                       "        .padding(2.dp)\n        .size(20.dp),\n    tint = c,\n)\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:6: icon-size:", out)
        self.assertEqual(out.count(": icon-size:"), 1, out)
        self.write(KT, "Icon(a, null,\n    modifier = Modifier.size(20.dp))\nText(b, Modifier.size(20.dp))\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:2: icon-size:", out)
        self.assertNotIn(f"{KT}:3:", out)

    def test_icon_size_allowed_shapes(self):
        self.assert_clean(KT, "Icon(a, null, Modifier.size(SenkoIconSize.control))\n"
                              "Icon(a, null, modifier = Modifier.padding(2.dp).size(SenkoIconSize.large), tint = c)\n"
                              "Icon(a, null, Modifier.size(iconSize))\nIcon(a, null)\nIcon(a, null, Modifier.padding(6.dp))\n"
                              "Icon(\n    a,\n    null,\n    Modifier.size(SenkoIconSize.small),\n)\n"
                              "Box(Modifier.size(20.dp)) { Text(a) }\nImage(bitmap, null, Modifier.size(72.dp))\n"
                              "SenkoMark(SenkoIconSize.large, tint)\nSenkoMark()\nSenkoIconButton(onClick = {}, icon = a)\n"
                              "SenkoIconButton(onClick = {}, icon = a, iconSize = SenkoIconSize.large)\n"
                              "val icon = Icons.Default.Add\nSenkoIcon(a, Modifier.size(SenkoIconSize.inline))\n")

    def test_icon_size_marker(self):
        self.assert_clean(KT, "// style: exception (Camera and media overlays: the play glyph over the video)\n"
                              "Icon(a, null, Modifier.size(56.dp))\n")
        self.assert_clean(KT, "Icon(a, null, Modifier.size(56.dp)) // style: exception (Brand marks and mascot: lockup)\n")
        # a marker above the call excuses a size on a later line of the call, and one above the size line too
        self.assert_clean(KT, "// style: exception (Camera and media overlays: play)\nIcon(\n    a,\n    null,\n"
                              "    Modifier.size(56.dp),\n)\n")
        self.assert_clean(KT, "Icon(\n    a,\n    null,\n    // style: exception (Camera and media overlays: play)\n"
                              "    Modifier.size(56.dp),\n)\n")
        self.write(KT, "// style: exception (Forwarder: x)\nIcon(a, null, Modifier.size(56.dp))\n")
        self.assertIn(f"{KT}:2: icon-size:", self.run_check().stdout)

    def test_icon_size_style_layer_and_out_of_scope_are_exempt(self):
        mark = f"{APP}/ui/components/SenkoMark.kt"
        self.style_files(mark)
        self.write(mark, "@Composable\nfun SenkoMark() { Icon(a, null, Modifier.size(20.dp)) }\n")
        self.write(self.WIDGET, "Icon(a, null, Modifier.size(20.dp))\n")
        self.write("src/android/app/src/test/java/com/usesenko/app/A.kt", "Icon(a, null, Modifier.size(20.dp))\n")
        self.assertEqual(self.run_check().returncode, 0, self.run_check().stdout)
        # colour-excused paths skip `colour` only
        self.write("scripts/style/excused-paths.txt", f"{APP}/code/**\n")
        self.write(f"{APP}/code/Palette.kt", "Icon(a, null, Modifier.size(20.dp))\n")
        self.assertIn("Palette.kt:1: icon-size:", self.run_check().stdout)

    def test_icon_size_in_comments_and_strings_is_skipped(self):
        self.assert_clean(KT, "// Icon(a, null, Modifier.size(20.dp))\nval s = \"Icon(a, null, Modifier.size(20.dp))\"\n"
                              "Icon(a, \"Modifier.size(20.dp)\")\n")

    # 3. iOS stray shrink
    def test_shrink_is_flagged(self):
        for text in ("Text(a).minimumScaleFactor(0.8)", "Text(a).lineLimit(1).minimumScaleFactor(0.7)",
                     "    .minimumScaleFactor(0.5)", "Text(a).minimumScaleFactor(scale)", "label.minimumScaleFactor = 0.7"):
            self.assert_flags(IOS, 2, "shrink", text)
        self.write(IOS, "Text(a)\n    .lineLimit(1)\n    .minimumScaleFactor(0.7)\n    .senkoType(.body)\n")
        self.assertIn(f"{IOS}:3: shrink:", self.run_check().stdout)

    def test_shrink_allowed_shapes(self):
        self.assert_clean(IOS, "Text(a).senkoFit(.slight)\nText(a)\n    .lineLimit(1)\n    .senkoFit(compact ? .strong : nil)\n"
                               "let s = SenkoFitScale.most.factor\n// .minimumScaleFactor(0.5)\n"
                               "let t = \".minimumScaleFactor(0.5)\"\nlet minimumScaleFactorNote = 1\n")

    def test_shrink_marker(self):
        self.assert_clean(IOS, "Text(a)\n    // style: exception (Camera and media overlays: label over the picture)\n"
                               "    .minimumScaleFactor(0.7)\n")
        self.assert_clean(IOS, "Text(a).lineLimit(1).minimumScaleFactor(0.7) // style: exception (Chat content: tile words)\n")
        self.write(IOS, "// style: exception (Forwarder: x)\nText(a).minimumScaleFactor(0.7)\n")
        self.assertIn(f"{IOS}:2: shrink:", self.run_check().stdout)
        # a marker two lines up does not reach it
        self.write(IOS, "// style: exception (Chat content: tile words)\nText(a)\n    .minimumScaleFactor(0.7)\n")
        self.assertIn(f"{IOS}:3: shrink:", self.run_check().stdout)

    def test_shrink_style_folder_and_out_of_scope_are_exempt(self):
        self.style_files()
        self.write("src/ios/SenkoStyle/Components/SenkoFitText.swift", "extension View {\n"
                   "    func senkoFit(_ s: SenkoFitScale?) -> some View { minimumScaleFactor(s?.factor ?? 1) }\n"
                   "    func b() -> some View { self.minimumScaleFactor(0.7) }\n}\n")
        for rel in ("src/ios/AgentWidget/Tasks.swift", "src/ios/SenkoTests/FitTests.swift"):
            self.write(rel, "Text(a).minimumScaleFactor(0.7)\n")
        self.assertEqual(self.run_check().returncode, 0, self.run_check().stdout)
        self.write("scripts/style/excused-paths.txt", "src/ios/Linux/**\n")
        self.write("src/ios/Linux/Term.swift", "Text(a).minimumScaleFactor(0.7)\n")
        self.assertIn("src/ios/Linux/Term.swift:1: shrink:", self.run_check().stdout)

    # 4. iOS raw glyph sizes through the Style helpers
    def test_glyph_helper_literal_is_flagged(self):
        for text in ("SenkoMark.image(size: 20)", "let i = SenkoMark.uiImage(size: 18)",
                     "SenkoMark.scaledImage(base: 24, relativeTo: .body)",
                     "SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: 32)",
                     "SenkoRowGlyph(width: 28) { Image(systemName: a) }", "SenkoRowGlyph(\"gear\", size: 20)",
                     "SenkoRowGlyph(\"gear\", size: SenkoIconSize.control + 2, width: .large)",
                     "SenkoRowSymbol(systemName: a, size: 17, weight: .medium)",
                     "SenkoMark.image(size: compact ? 16 : 20)"):
            self.assert_flags(IOS, 2, "icon-size", text)

    def test_glyph_helper_multi_line_and_chained(self):
        self.write(IOS, "SenkoRowGlyph(\n    \"gear\",\n    size: 20,\n    width: .settings\n)\n.padding(4)\n")
        self.assertIn(f"{IOS}:3: icon-size:", self.run_check().stdout)
        self.write(IOS, "row.overlay { SenkoMark.scaledImage(base: .large,\n    relativeTo: .body,\n    upTo: 30) }.opacity(1)\n")
        self.assertIn(f"{IOS}:3: icon-size:", self.run_check().stdout)

    def test_glyph_helper_allowed_shapes(self):
        self.assert_clean(IOS, "SenkoMark.image(size: .control)\nSenkoMark.uiImage(size: .large)\n"
                               "SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: .display)\n"
                               "SenkoRowGlyph(width: .settings) { Image(systemName: a) }\nSenkoRowGlyph(\"gear\")\n"
                               "SenkoRowGlyph(\"gear\", size: SenkoIconSize.control, width: .circle)\n"
                               "SenkoRowSymbol(systemName: a, size: SenkoIconSize.inline, weight: .medium)\n"
                               "SenkoMark.image(size: compact ? .inline : .control)\nImage(systemName: a).frame(width: 20)\n")

    def test_glyph_helper_marker_and_style_folder(self):
        self.assert_clean(IOS, "// style: exception (Brand marks and mascot: the lockup)\nSenkoMark.image(size: 56)\n")
        self.assert_clean(IOS, "SenkoRowGlyph(\n    \"gear\",\n    // style: exception (Document and canvas content: x)\n"
                               "    size: 20\n)\n")
        self.style_files()
        self.write("src/ios/SenkoStyle/Components/SenkoMark.swift", "static let lockup = SenkoMark.image(size: 56)\n")
        self.write("src/ios/AgentWidget/Mark.swift", "SenkoMark.image(size: 20)\n")
        self.write(IOS, "let a = 1\n")
        self.assertEqual(self.run_check().returncode, 0, self.run_check().stdout)

    def test_new_rules_are_in_the_summary(self):
        self.write(IOS, "Text(a).minimumScaleFactor(0.7)\nSenkoMark.image(size: 20)\n")
        self.write(KT, "Icon(a, null, Modifier.size(20.dp))\n")
        out = self.run_check("--summary").stdout
        self.assertRegex(out, r"shrink:\s+ios 1,\s+android 0")
        self.assertRegex(out, r"icon-size:\s+ios 1,\s+android 1")

    # 5. Raw motion values
    def motion_lines(self, rel, text):
        """The 1-based lines of the motion findings in a fixture."""
        self.write(rel, text)
        prefix, lines = f"{rel}:", []
        for row in self.run_check().stdout.splitlines():
            if row.startswith(prefix) and ": motion: " in row:
                lines.append(int(row[len(prefix):].split(":")[0]))
        return lines

    def test_motion_swift_animation_is_flagged(self):
        for text in ("withAnimation(.easeOut(duration: 0.2)) { open = true }", "withAnimation(.spring()) { open = true }",
                     "withAnimation(.easeInOut) { open = true }", "withAnimation(.linear) { open = true }",
                     "withAnimation(reduceMotion ? nil : .snappy) { open = true }",
                     "withAnimation(Animation.bouncy(duration: 0.3)) { open = true }",
                     "x.animation(.interpolatingSpring(stiffness: 80, damping: 9), value: open)",
                     "x.animation(.smooth, value: open)", "x.animation(.easeIn(duration: SenkoMotion.quick), value: open)",
                     "x.animation(makeCurve(duration: 0.4), value: open)",
                     "x.transition(.opacity.animation(.easeOut(duration: 0.2)))"):
            self.assert_flags(IOS, 2, "motion", text)

    def test_motion_swift_first_argument_is_read_across_lines(self):
        text = "x.animation(reduceMotion ? nil\n    : .easeInOut(duration: 0.5),\n    value: open)\n"
        self.assertEqual(self.motion_lines(IOS, text), [2])
        for marked in ("// style: exception (Motion: the dots pulse while a chat loads)\n" + text,
                       text.replace("\n    :", "\n    // style: exception (Motion: the dots pulse while a chat loads)\n    :")):
            self.assert_clean(IOS, marked)

    def test_motion_swift_allowed_shapes(self):
        self.assert_clean(IOS, "withSenkoAnimation(.quick) { open = true }\nwithAnimation(.senko(.standard)) { open = true }\n"
                               "withAnimation(Animation.senko(.standard).delay(0.05)) { open = true }\n"
                               "withAnimation(reduceMotion ? nil : SenkoMotion.settle) { open = true }\n"
                               "x.animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: open)\n"
                               "x.animation(SenkoMotion.ease(SenkoMotion.entrance).delay(0.08), value: open)\n"
                               "x.senkoAnimation(.quick, value: open)\nwithSenkoRowChange { rows.remove(at: 0) }\n"
                               "TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in }\n"
                               "withAnimation { open = true }\nx.animation(curve, value: kind == .linear)\n"
                               "let kind = Series.linear\nSenkoPassingNote.show(a, duration: .seconds(4))\n"
                               "// withAnimation(.easeOut(duration: 0.2))\nlet t = \".animation(.spring())\"\n")

    def test_motion_uiview_animate(self):
        self.assert_flags(IOS, 2, "motion", "UIView.animate(withDuration: 0.25) { view.alpha = 1 }")
        self.assertEqual(self.motion_lines(IOS, "UIView.animate(\n    withDuration: 0.25, delay: 0) { view.alpha = 1 }\n"), [2])
        self.assert_clean(IOS, "UIView.animate(withDuration: token.duration) { view.alpha = 1 }\n"
                               "SenkoMotion.animate(.quick) { view.alpha = 1 }\n")

    def test_motion_core_animation(self):
        for kind in ("CABasicAnimation", "CASpringAnimation"):
            self.assertEqual(self.motion_lines(IOS, f"func run() {{\n    let ants = {kind}(keyPath: \"a\")\n"
                                                    "    ants.toValue = 8\n    ants.duration = 0.6\n}\n"), [4])
        # A token duration, another object's duration, and another body's variable of the same name.
        self.assert_clean(IOS, "func run() {\n    let ants = CABasicAnimation(keyPath: \"a\")\n"
                               "    ants.duration = SenkoMotion.standard\n    player.duration = 5\n}\n"
                               "func other() {\n    ants.duration = 0.6\n}\n")
        self.assert_clean(IOS, "func run() {\n    let ants = CABasicAnimation(keyPath: \"a\")\n"
                               "    // style: exception (Motion: the ants march while a copy is marked)\n    ants.duration = 0.6\n}\n")

    def test_motion_kotlin_spec_is_flagged(self):
        for text in ("x.animateTo(1f, tween(300))", "val s = spring<Float>(dampingRatio = 0.8f)", "val s = keyframes { }",
                     "val s = keyframes<Float> {", "val s = repeatable(3, SenkoMotion.tween(120))",
                     "val s = infiniteRepeatable(SenkoMotion.tween(120))",
                     "x.animateTo(1f, androidx.compose.animation.core.tween(300))"):
            self.assert_flags(KT, 2, "motion", text)

    def test_motion_number_passed_to_an_entry_point_is_flagged(self):
        for text in ("x.animateTo(1f, SenkoMotion.tween(300))", "x.animateTo(1f, SenkoMotion.tween<Float>(300, 40))",
                     "x.animateTo(1f, com.usesenko.app.ui.theme.SenkoMotion.tween(0))",
                     "x.animateTo(1f, SenkoMotion.tween(delayMillis = 40, durationMillis = 1_200))",
                     "x.animateTo(1f, SenkoMotion.spec(300, reduceMotion))", "val a = SenkoMotion.fadeIn(90)",
                     "val a = SenkoMotion.fadeOut(durationMillis = 90)",
                     "val a = SenkoMotion.enter(reduceMotion, 200) { slideInVertically() }",
                     "val a = SenkoMotion.exit(reduceMotion, durationMillis = 200) { slideOutVertically() }",
                     "val a by animateFloatAsState(1f, senkoSpec(300))", "val a = senkoSpec<Float>(2 * 150)"):
            self.assert_flags(KT, 2, "motion", text)
        for text in ("x.animation(SenkoMotion.ease(0.3), value: open)", "let a = SenkoMotion.ease(.3).delay(0.1)"):
            self.assert_flags(IOS, 2, "motion", text)
        self.write(IOS, "let a = 1\n")
        self.assertEqual(self.motion_lines(KT, "val a = SenkoMotion.tween<Float>(\n    300,\n)\n"), [2])
        self.assert_clean(KT, "// style: exception (Motion: the hint is there at once)\nval a = SenkoMotion.tween<Float>(\n    300,\n)\n")

    def test_motion_named_duration_passed_to_an_entry_point_is_allowed(self):
        self.assert_clean(KT, "x.animateTo(1f, SenkoMotion.tween(SenkoMotion.QUICK, 40))\n"
                              "x.animateTo(1f, SenkoMotion.tween(SenkoMotion.STANDARD * 3 / 4, delayMillis = 40))\n"
                              "x.animateTo(1f, SenkoMotion.tween(if (reduceMotion) 0 else SenkoMotion.STANDARD))\n"
                              "x.animateTo(1f, SenkoMotion.spec(SenkoMotion.exitOf(SenkoMotion.QUICK), reduceMotion, 40))\n"
                              "val a = SenkoMotion.fadeIn() + SenkoMotion.fadeOut(motion)\n"
                              "val b = SenkoMotion.enter(reduceMotion, SenkoMotion.QUICK) { slideInVertically { 8 } }\n"
                              "val c = SenkoMotion.exit(reduceMotion) { slideOutVertically { 8 } }\n"
                              "val d by animateFloatAsState(1f, senkoSpec())\n// senkoSpec(300)\n"
                              "val e = SenkoMotion.step(progress, 0.2f, 0.6f)\n")
        self.assert_clean(IOS, "x.animation(SenkoMotion.ease(SenkoMotion.standard * 0.5).delay(0.08), value: open)\n"
                               "let a = SenkoMotion.ease(token.duration)\nlet b = SenkoMotion.step(progress, 0.2, 0.6)\n")

    def test_motion_snap_is_allowed(self):
        self.assert_clean(KT, "import androidx.compose.animation.core.snap\nval s = if (on) snap() else senkoSpec()\n"
                              "x.animateTo(1f, androidx.compose.animation.core.snap())\n")

    def test_motion_kotlin_allowed_shapes(self):
        self.assert_clean(KT, "import androidx.compose.animation.core.tween\n"
                              "x.animateTo(1f, SenkoMotion.tween(SenkoMotion.QUICK))\n"
                              "x.animateTo(1f, com.usesenko.app.ui.theme.SenkoMotion.tween(SenkoMotion.QUICK))\n"
                              "val a by animateFloatAsState(1f, senkoSpec(SenkoMotion.QUICK))\n"
                              "x.animateTo(1f, SenkoMotion.settleSpec(reduceMotion))\n"
                              "x.animateTo(1f, SenkoMotion.spec(SenkoMotion.QUICK, reduceMotion))\n"
                              "fun snap(line: Int): Int = line\nval b = snap(4)\nval c = VideoTimelineMath.snap(raw)\n"
                              "val d = between(1, 2)\n// tween(300)\nval e = \"spring()\"\n")

    def test_motion_hand_written_press_scale_swift(self):
        for text in ("configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1)",
                     "x.scaleEffect(isPressed ? 0.97 : 1)"):
            self.assert_flags(IOS, 2, "motion", text)
            self.assertIn("use senkoPress", self.run_check().stdout)
        self.assert_clean(IOS, "configuration.label.senkoPress(configuration.isPressed)\nx.scaleEffect(open ? 1 : 0.9)\n"
                               "x.opacity(configuration.isPressed ? 0.6 : 1)\n")

    PRESS = ("@Composable\nfun Tile() {\n    val pressed by source.collectIsPressedAsState()\n"
             "    val size by animateFloatAsState(\n        if (pressed) 0.9f else 1f, senkoSpec(SenkoMotion.QUICK))\n")

    def test_motion_hand_written_press_scale_kotlin(self):
        for line in ("Box(Modifier.graphicsLayer { scaleX = size; scaleY = size })", "Box(Modifier.scale(size))",
                     "Box(Modifier.graphicsLayer(scaleX = size))", "Box(Modifier.scale(if (pressed) 0.9f else 1f))"):
            self.assertEqual(self.motion_lines(KT, self.PRESS + f"    {line}\n}}\n"), [6], line)
            self.assertIn("use senkoPress", self.run_check().stdout)
        self.assertEqual(self.motion_lines(KT, "fun Tile() {\n    val pressed = source.collectIsPressedAsState()\n"
                                               "    Box(Modifier.graphicsLayer {\n        scaleX = if (pressed.value) 0.9f else 1f\n"
                                               "    })\n}\n"), [3])

    def test_motion_press_scale_kotlin_allowed_shapes(self):
        # Pressed drives something other than a scale, the scale follows something else, or another function's `size`.
        self.assert_clean(KT, self.PRESS + "    Box(Modifier.graphicsLayer { scaleX = zoom; scaleY = zoom })\n"
                                           "    Box(Modifier.graphicsLayer { alpha = if (pressed) 0.6f else 1f })\n}\n"
                                           "fun Other() {\n    Box(Modifier.scale(size))\n}\n")
        self.assert_clean(KT, "fun Tile() {\n    Box(Modifier.senkoPress(source))\n}\n")

    def test_motion_marker(self):
        marker = "// style: exception (Motion: spinner turns while a request runs)"
        self.write(KT, f"{marker}\nval s = infiniteRepeatable(SenkoMotion.tween(800))\n")
        self.write(IOS, f"x.animation(.linear(duration: 1), value: on) {marker}\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("exceptions by class: Motion 2\n", result.stdout)
        self.write(IOS, "let a = 1\n")
        self.write(KT, "// style: exception (Motion: )\nval s = tween(800)\n")
        out = self.run_check().stdout
        self.assertIn(f"{KT}:1: bad-marker:", out)
        self.assertIn(f"{KT}:2: motion:", out)

    def test_motion_exempt_files(self):
        listed = (SCRIPT.parent / "style-files.txt").read_text(encoding="utf-8")
        self.write("scripts/style/style-files.txt", listed)
        self.write("src/ios/SenkoShell/Motion/x.swift", "x.animation(.easeOut(duration: 0.2), value: on)\n")
        self.write(f"{APP}/ui/theme/SenkoPress.kt", "val s = tween(120)\n")
        self.write("src/ios/SenkoTests/MotionTests.swift", "x.animation(.easeOut(duration: 0.2), value: on)\n")
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.write("src/ios/SenkoShell/Other/x.swift", "x.animation(.easeOut(duration: 0.2), value: on)\n")
        self.assertIn("src/ios/SenkoShell/Other/x.swift:1: motion:", self.run_check().stdout)

    def test_motion_and_style_compositions(self):
        self.style_files()
        self.write("scripts/style/style-files.txt", "src/ios/SenkoStyle/Components/**\nsrc/ios/SenkoShell/Motion/**\n")
        self.write("src/ios/SenkoStyle/Components/SenkoCard.swift", "struct SenkoCard: View {\n}\n")
        self.write("src/ios/SenkoShell/Motion/SenkoPress.swift", "extension View {\n    func senkoPress() {}\n}\n")
        head = "// style: exception (Style composition: composes the card)\nstruct RowButton: View {\n"
        self.write(IOS, head + "    var body: some View { SenkoCard().animation(.easeOut(duration: 0.2), value: on) }\n}\n")
        self.assertIn("Style composition body has a raw value (motion on line 3)", self.run_check().stdout)
        # A motion helper is not a component, as on Android, where the helpers sit in the theme folder.
        self.write(IOS, head + "    var body: some View { Text(a).senkoPress() }\n}\n")
        self.assertIn("uses no Senko Style component", self.run_check().stdout)

    def test_motion_is_in_the_summary(self):
        self.write(IOS, "x.animation(.spring(), value: on)\n")
        self.write(KT, "val s = tween(300)\n")
        self.assertRegex(self.run_check("--summary").stdout, r"motion:\s+ios 1,\s+android 1")


class OfficeShellChrome(unittest.TestCase):
    """The `office-shell` rule: a Docs, Sheets or Slides editor draws no bar, rail button or dock of its own."""

    setUp, write, run_check, assert_clean = CheckStyle.setUp, CheckStyle.write, CheckStyle.run_check, CheckStyle.assert_clean

    SHEETS = "src/ios/Office/Sheets/X.swift"
    DECK = "src/ios/Decks/UI/DeckScreen.swift"
    CHROME = (".sideRailActions(true) {", "ToolbarItem(placement: .topBarTrailing) {", "ToolbarItemGroup(placement: .bottomBar) {",
              "ToolbarItem {", "ToolbarItemGroup {",
              "SenkoToolDock(items: items)")
    ANDROID = "src/android/app/src/main/java/com/usesenko/app/"
    ANDROID_CHROME = ("SenkoNavigationBar(title = {", "SenkoEditorTitleButton(app, name) {", "SenkoToolDock(items)", "TopAppBar(title = {",
                      "CenterAlignedTopAppBar(title = {", "BottomAppBar(modifier) {")

    def hits(self, rel, text):
        self.write(rel, text)
        return [line for line in self.run_check().stdout.splitlines() if line.startswith(rel + ":") and ": office-shell:" in line]

    def test_office_shell_flags_editor_chrome(self):
        for rel in (self.SHEETS, "src/ios/Office/Editor/X.swift", self.DECK, "src/ios/Decks/UI/Office/X.swift"):
            for text in self.CHROME:
                found = self.hits(rel, f"let a = 1\n    {text}\n")
                self.assertEqual(len(found), 1, f"{rel} {text}: {found}")
                self.assertTrue(found[0].startswith(f"{rel}:2: office-shell:"), found[0])
                self.assertEqual(self.run_check().returncode, 1)

    def test_office_shell_leaves_the_shell_and_the_documents_list(self):
        for rel in ("src/ios/Office/Shell/OfficeShell.swift", "src/ios/Office/UI/OfficeDocumentsView.swift",
                    "src/ios/Decks/Core/X.swift", "src/ios/Views/Home/X.swift", "src/ios/SenkoTests/Office/X.swift"):
            for text in self.CHROME:
                self.assertEqual(self.hits(rel, text + "\n"), [], f"{rel} {text}")

    def test_office_shell_flags_android_editor_chrome(self):
        for rel in ("office/sheets/X.kt", "office/editor/X.kt", "office/docs/X.kt", "decks/DeckScreen.kt", "decks/office/X.kt"):
            for text in self.ANDROID_CHROME:
                found = self.hits(self.ANDROID + rel, f"val a = 1\n    {text}\n")
                self.assertEqual(len(found), 1, f"{rel} {text}: {found}")

    def test_office_shell_leaves_the_android_shell_and_the_documents_list(self):
        for rel in ("office/shell/OfficeShell.kt", "office/ui/OfficeDocumentsScreen.kt", "ui/shell/ShellBar.kt", "images/ui/ImagesScreen.kt"):
            for text in self.ANDROID_CHROME:
                self.assertEqual(self.hits(self.ANDROID + rel, text + "\n"), [], f"{rel} {text}")

    def test_office_shell_reads_code_only(self):
        self.assert_clean(self.SHEETS, "// no ToolbarItem( here\nlet a = \"ToolbarItem(\"\nx.toolbar(.hidden, for: .navigationBar)\n")

    def test_office_shell_marker(self):
        marker = "// style: exception (System alerts, menus and lists: the Rename Sheet dialog's own Cancel)"
        self.assert_clean(self.SHEETS, f"{marker}\nToolbarItem(placement: .cancellationAction) {{\n")
        self.assertIn("System alerts, menus and lists 1", self.run_check().stdout)
        # One marker is for one line, and a marker with no named class excuses nothing.
        self.assertEqual(len(self.hits(self.SHEETS, f"{marker}\nToolbarItem(a) {{\n}}\nToolbarItem(b) {{\n")), 1)
        self.assertEqual(len(self.hits(self.SHEETS, "// style: exception (Dialog: x)\nToolbarItem(a) {\n")), 1)

    def test_office_shell_is_in_the_summary(self):
        self.write(self.SHEETS, "x.sideRailActions(true) {\n")
        self.assertRegex(self.run_check("--summary").stdout, r"office-shell:\s+ios 1,\s+android 0")


class StudioShellChrome(unittest.TestCase):
    """The `studio-shell` rule: the Photos, Videos and Code editors draw no bar, rail button or tool strip of their own."""

    setUp, write, run_check, assert_clean = CheckStyle.setUp, CheckStyle.write, CheckStyle.run_check, CheckStyle.assert_clean

    EDITORS = ("src/ios/Images/UI/ImagesEditorView.swift", "src/ios/Images/UI/ImagesShell.swift", "src/ios/Images/UI/ImagesWideChrome.swift",
               "src/ios/Videos/UI/VideosEditor.swift", "src/ios/Videos/UI/VideosShell.swift", "src/ios/Videos/UI/VideosEditorSheets.swift",
               "src/ios/Code/UI/CodeWorkspaceView.swift", "src/ios/Code/UI/CodeShell.swift", "src/ios/Code/UI/CodePhoneTabs.swift",
               "src/ios/Code/UI/CodeWidePanes.swift", "src/ios/Code/Git/CodeGitTabView.swift", "src/ios/Code/Run/CodeRunTabView.swift")
    CHROME = (".sideRailActions(true) {", "ToolbarItem(placement: .topBarTrailing) {", "ToolbarItemGroup(placement: .bottomBar) {",
              "ToolbarItem {", "ToolbarItemGroup {",
              "SenkoModeControl(modes: modes, selection: $mode)", "SenkoToolStrip(items: items, axis: .horizontal)")
    ANDROID = tuple("src/android/app/src/main/java/com/usesenko/app/" + name for name in (
        "images/ui/ImagesEditor.kt", "images/ui/ImagesShell.kt", "images/ui/ImagesWideChrome.kt", "videos/VideosEditor.kt", "videos/VideosShell.kt",
        "code/ui/CodeWorkspaceScreen.kt", "code/ui/CodeShell.kt", "code/ui/CodePhoneTabs.kt", "code/ui/CodeWidePanes.kt",
        "code/git/CodeGitTab.kt", "code/run/CodeRunTab.kt"))
    ANDROID_CHROME = ("SenkoNavigationBar(title = {})", "SenkoEditorTitleButton(title, state)", "SenkoToolStrip(items, label, tag)",
                      "CenterAlignedTopAppBar(title = {})", "BottomAppBar(actions = {})")

    def hits(self, rel, text):
        self.write(rel, text)
        return [line for line in self.run_check().stdout.splitlines() if line.startswith(rel + ":") and ": studio-shell:" in line]

    def test_studio_shell_flags_editor_chrome(self):
        for rel in self.EDITORS:
            for text in self.CHROME:
                found = self.hits(rel, f"let a = 1\n    {text}\n")
                self.assertEqual(len(found), 1, f"{rel} {text}: {found}")
                self.assertTrue(found[0].startswith(f"{rel}:2: studio-shell:"), found[0])
                self.assertEqual(self.run_check().returncode, 1)
            self.write(rel, "let a = 1\n")

    def test_studio_shell_flags_android_editor_chrome(self):
        for rel in self.ANDROID:
            for text in self.ANDROID_CHROME:
                found = self.hits(rel, f"val a = 1\n    {text}\n")
                self.assertEqual(len(found), 1, f"{rel} {text}: {found}")
            # A tool's item, and a name that only ends like one, are not chrome.
            self.assertEqual(self.hits(rel, "val a = SenkoToolStripItem(id, label, icon)\n"), [])
        library = "src/android/app/src/main/java/com/usesenko/app/images/ui/ImagesScreen.kt"
        self.assertEqual(self.hits(library, self.ANDROID_CHROME[0] + "\n"), [])
        library = "src/android/app/src/main/java/com/usesenko/app/videos/VideosScreen.kt"
        self.assertEqual(self.hits(library, self.ANDROID_CHROME[0] + "\n"), [])

    def test_studio_shell_reads_files_that_exist(self):
        # A file that moves would leave the rule without a word.
        sys.path.insert(0, str(SCRIPT.parent))
        import check_style
        self.assertEqual(check_style.STUDIO_EDITORS, self.EDITORS)
        self.assertEqual(check_style.STUDIO_EDITORS_ANDROID, self.ANDROID)
        for rel in check_style.STUDIO_EDITORS + check_style.STUDIO_EDITORS_ANDROID:
            self.assertTrue((SCRIPT.parents[2] / rel).is_file(), rel)

    def test_studio_shell_leaves_the_shell_and_the_libraries(self):
        for rel in ("src/ios/SenkoShell/Studio/StudioShell.swift", "src/ios/SenkoShell/AppShell/ShellTop.swift",
                    "src/ios/Images/UI/ImagesLibraryView.swift", "src/ios/Videos/UI/VideosScreen.swift",
                    "src/ios/Code/UI/CodeLibraryView.swift", "src/ios/SenkoTests/Videos/VideosEditor.swift"):
            for text in self.CHROME:
                self.assertEqual(self.hits(rel, text + "\n"), [], f"{rel} {text}")

    def test_studio_shell_reads_code_only(self):
        self.assert_clean(self.EDITORS[0], "// no ToolbarItem( here\nlet a = \"SenkoToolStrip(\"\nvar b: [SenkoToolStrip.Item] = []\n")

    def test_studio_shell_marker(self):
        rel = "src/ios/Code/Git/CodeGitTabView.swift"
        marker = "// style: exception (System alerts, menus and lists: the branch sheet's own Cancel)"
        self.assert_clean(rel, f"{marker}\nToolbarItem(placement: .cancellationAction) {{\n")
        self.assertIn("System alerts, menus and lists 1", self.run_check().stdout)
        # One marker is for one line, and a marker with no named class excuses nothing.
        self.assertEqual(len(self.hits(rel, f"{marker}\nToolbarItem(a) {{\n}}\nToolbarItem(b) {{\n")), 1)
        self.assertEqual(len(self.hits(rel, "// style: exception (Sheet: x)\nToolbarItem(a) {\n")), 1)

    def test_studio_shell_is_in_the_summary(self):
        self.write(self.EDITORS[0], "x.sideRailActions(true) {\n")
        self.assertRegex(self.run_check("--summary").stdout, r"studio-shell:\s+ios 1,\s+android 0")


class CircleButtonPress(unittest.TestCase):
    """The `circle-press` rule: an iOS button whose label is a `SenkoCircleLabel` is not styled `.plain`."""

    setUp, write, run_check, assert_clean = CheckStyle.setUp, CheckStyle.write, CheckStyle.run_check, CheckStyle.assert_clean

    def hits(self, text, rel=IOS):
        """The 1-based lines of the circle-press findings in a fixture."""
        self.write(rel, text)
        prefix = f"{rel}:"
        return [int(row[len(prefix):].split(":")[0]) for row in self.run_check().stdout.splitlines()
                if row.startswith(prefix) and ": circle-press: " in row]

    def test_hand_built_circle_buttons_use_the_circle_style(self):
        for text, line in (
            ('Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.plain)\n', 1),
            ('Button(action: close) { SenkoCircleLabel(symbol: "xmark") }\n    .buttonStyle(.plain)\n', 2),
            ('Button { a = true } label: {\n    SenkoCircleLabel(symbol: on ? "a" : "b")\n}\n.buttonStyle(.plain)\n', 4),
            ('Button { go() }\n    label: { SenkoCircleLabel(symbol: "plus") }.buttonStyle(.plain)\n', 2),
            ('Button(role: .destructive) { ask() } label: { SenkoCircleLabel(symbol: "trash") }\n'
             '    .disabled(busy).accessibilityLabel("Clear")\n    .buttonStyle(.plain)\n', 3),
            ('Button(action: a) {\n    VStack { SenkoCircleLabel(symbol: s); Text(t) }\n}\n.buttonStyle(PlainButtonStyle())\n', 4),
            ('Button { x() } label: { SenkoCircleLabel(symbol: "a") }\n#if targetEnvironment(macCatalyst)\n'
             '.buttonStyle(.plain)\n#endif\n', 3),
        ):
            self.assertEqual(self.hits(text), [line], text)

    def test_circle_press_leaves_other_controls(self):
        label = 'SenkoCircleLabel(symbol: "xmark")'
        self.assert_clean(IOS, f"Button {{ a() }} label: {{ {label} }}.buttonStyle(.senkoCircle)\n"
                               f"Button {{ a() }} label: {{ {label} }}\n"
                               f"Menu {{ items }} label: {{ {label} }}.buttonStyle(.plain)\n"
                               f"NavigationLink {{ Detail() }} label: {{ {label} }}.buttonStyle(.plain)\n"
                               f"Menu {{\n    Button {{ a() }} label: {{ Text(t) }}.buttonStyle(.plain)\n}} label: {{\n    {label}\n}}\n"
                               f".buttonStyle(.plain)\n"
                               f"Button {{ a() }} label: {{ Text(t) }}.buttonStyle(.plain)\n"
                               f"Button {{ a() }} label: {{ {label} }}\nText(t)\n    .buttonStyle(.plain)\n"
                               f"HStack {{\n    Button {{ a() }} label: {{ {label} }}\n}}\n.buttonStyle(.plain)\n"
                               f"SenkoCircleButton(\"xmark\", label: \"Close\") {{}}\n"
                               f"// Button {{}} label: {{ {label} }}.buttonStyle(.plain)\n")

    def test_circle_press_marker(self):
        marker = "// style: exception (System alerts, menus and lists: a plain bar item)"
        button = 'Button { a() } label: {\n    SenkoCircleLabel(symbol: "a")\n}\n.buttonStyle(.plain)\n'
        for text in (button.replace(".buttonStyle", f"{marker}\n.buttonStyle"),
                     button.replace("    SenkoCircleLabel", f"    {marker}\n    SenkoCircleLabel")):
            self.assert_clean(IOS, text)
            self.assertIn("System alerts, menus and lists 1", self.run_check().stdout)
        self.assertEqual(self.hits(button.replace(".buttonStyle", "// style: exception (Circle: x)\n.buttonStyle")), [5])

    def test_circle_press_is_in_the_summary(self):
        self.write(IOS, 'Button {} label: { SenkoCircleLabel(symbol: "a") }.buttonStyle(.plain)\n')
        self.assertRegex(self.run_check("--summary").stdout, r"circle-press:\s+ios 1,\s+android 0")


if __name__ == "__main__":
    unittest.main()
