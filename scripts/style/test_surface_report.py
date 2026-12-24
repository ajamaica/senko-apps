#!/usr/bin/env python3
"""Tests for surface_report.py: findings land under the surface that owns the file, --assert-zero and --unmapped
exit codes, and an unknown surface id.

    python3 scripts/style/test_surface_report.py
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "surface_report.py"

APP = "src/android/app/src/main/java/com/usesenko/app"
HOME_IOS = "src/ios/Views/Home.swift"
HOME_KT = f"{APP}/ui/home/HomeScreen.kt"
SETTINGS_IOS = "src/ios/Views/Settings/SettingsSheet.swift"


class SurfaceReport(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)
        # Two surfaces; `settings` also claims Home.swift, which `home` lists first, so home owns it.
        self.surfaces({
            "home": {"ios": [HOME_IOS], "android": [f"{APP}/ui/home/"]},
            "settings": {"ios": ["src/ios/Views/Settings/", HOME_IOS]},
        })
        self.write(HOME_IOS, "let a = 1\nText(a).foregroundStyle(.red)\n")
        self.write(HOME_KT, "val a = 1\nval s = 14.sp\n")
        self.write(SETTINGS_IOS, "let a = 1\nx.padding(7)\n")

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def surfaces(self, paths):
        data = {"surfaces": [{"id": k, "name": k.title(), "in_scope": True, "paths": v} for k, v in paths.items()]}
        data["surfaces"].append({"id": "widgets", "name": "Widgets", "in_scope": False, "paths": {"ios": ["src/ios/AgentWidget/"]}})
        self.write("scripts/style/surfaces.json", json.dumps(data))

    def run_report(self, *args):
        return subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root), *args],
                              capture_output=True, text=True)

    def test_findings_listed_under_the_owning_surface(self):
        home = self.run_report("home")
        self.assertEqual(home.returncode, 0, home.stderr)
        self.assertIn(f"{HOME_IOS}:2 colour", home.stdout)
        self.assertIn(f"{HOME_KT}:2 font", home.stdout)
        self.assertIn("colour: ios 1, android 0", home.stdout)
        settings = self.run_report("settings")
        self.assertNotIn(HOME_IOS, settings.stdout, "a path two surfaces list belongs to the first")
        self.assertNotIn("padding", settings.stdout, "padding only with --report-padding")
        padded = self.run_report("settings", "--report-padding")
        self.assertIn(f"{SETTINGS_IOS}:2 padding", padded.stdout)

    def test_new_rule_ids_are_totalled(self):
        self.write(HOME_IOS, "let a = 1\n// style: exception (Forwarder: not a named class)\nlet b = 2\n")
        result = self.run_report("home")
        self.assertIn(f"{HOME_IOS}:2 bad-marker", result.stdout)
        self.assertIn("bad-marker: ios 1, android 0", result.stdout)

    def test_platform_filter(self):
        result = self.run_report("home", "--platform", "android")
        self.assertIn(HOME_KT, result.stdout)
        self.assertNotIn(HOME_IOS, result.stdout)

    def test_assert_zero(self):
        self.assertEqual(self.run_report("home", "--assert-zero").returncode, 1)
        # Padding is report-only, so it never fails --assert-zero.
        self.assertEqual(self.run_report("settings", "--assert-zero").returncode, 0)
        self.write(HOME_IOS, "let a = 1\n// style: exception (Chat content: message colour)\nText(a).foregroundStyle(.red)\n")
        self.write(HOME_KT, "val a = 1\n")
        result = self.run_report("home", "--assert-zero")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("exceptions: 1", result.stdout)

    def test_unmapped(self):
        # Unmapped: a checked source file with a finding or an exception marker that no surface claims.
        self.write("src/ios/Orphan/Clean.swift", "let a = 1\nx.padding(7)\n")
        self.assertEqual(self.run_report("--unmapped").returncode, 0)
        self.write("src/ios/Orphan/Thing.swift", "Text(a).font(.system(size: 12))\n")
        self.write("src/ios/Orphan/Marked.swift", "x.cornerRadius(8) // style: exception (Chat content: bubble tail)\n")
        result = self.run_report("--unmapped")
        self.assertEqual(result.returncode, 1)
        self.assertIn("src/ios/Orphan/Thing.swift", result.stdout)
        self.assertIn("src/ios/Orphan/Marked.swift", result.stdout)
        self.assertNotIn("Clean.swift", result.stdout)
        self.assertNotIn(HOME_IOS, result.stdout)
        self.assertIn("2 source path(s) no surface claims", result.stdout)

    def test_unknown_surface(self):
        result = self.run_report("home", "nowhere")
        self.assertEqual(result.returncode, 2)
        self.assertIn("nowhere", result.stderr)

    def test_out_of_scope_surface_skipped(self):
        result = self.run_report("widgets")
        self.assertEqual(result.returncode, 0)
        self.assertIn("not in Style 1.0", result.stdout)


if __name__ == "__main__":
    unittest.main()
