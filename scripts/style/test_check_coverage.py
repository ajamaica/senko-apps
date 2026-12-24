#!/usr/bin/env python3
"""Tests for check_coverage.py --mode manifest: a fixture checkout, sweep.json and surfaces.json in a temp dir.

    python3 scripts/style/test_check_coverage.py
"""
import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "check_coverage.py"

IOS = "src/ios/Views/Settings/SettingsView.swift"
KT = "src/android/app/src/main/java/com/usesenko/app/ui/settings/SettingsScreen.kt"
THEME = "src/ios/SenkoShell/Theme.swift"
WIDGET = "src/ios/AgentWidget/TasksWidget.swift"

SCREEN = {
    "id": "settings-root", "entry": "Home › gear", "states": ["populated"], "appearances": ["light", "dark"],
    "devices": {"ios": ["ipad", "duo-outer", "duo-inner"], "android": ["phone", "tablet"]},
    "samples": ["largest-text", "rtl"], "unreachable": None, "sources": [IOS, KT],
}
MANIFEST = {"device_notes": {"ios.ipad": "no iPad device type on the 27.1 runtime", "ios.duo-inner": None},
            "surfaces": [
    {"id": "settings", "name": "Settings", "in_scope": True,
     "paths": {"ios": ["src/ios/Views/Settings/"],
               "android": ["src/android/app/src/main/java/com/usesenko/app/ui/settings/"]},
     "screens": [SCREEN]},
    {"id": "shared-theme", "name": "Theme", "in_scope": True, "shared": True,
     "paths": {"ios": [THEME]}, "screens": []},
    {"id": "widgets", "name": "Widgets", "in_scope": False, "reason": "Widgets are out of 1.0",
     "paths": {"ios": ["src/ios/AgentWidget/"]}, "screens": []},
]}


def use(path, platform, family="colours", line=1, **extra):
    hit = {"family": family, "platform": platform, "kind": "uses", "pattern": "p", "path": path, "line": line,
           "symbol": "S", "text": "x", "scope": "in-1.0"}
    hit.update(extra)
    return hit


SWEEP = {"commit": "abc", "totals": {}, "uses": [
    use(IOS, "ios", "sheets-dialogs", pattern="sheet"), use(KT, "android", "menus"), use(THEME, "ios"),
    use(WIDGET, "ios", "sheets-dialogs", scope="not-in-1.0"),
]}


class CheckCoverageManifest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)
        for rel in (IOS, KT, THEME, WIDGET):
            self.write(rel, "// source\n")
        self.manifest = copy.deepcopy(MANIFEST)
        self.sweep = copy.deepcopy(SWEEP)

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def run_check(self):
        self.write("scripts/style/surfaces.json", json.dumps(self.manifest))
        self.write("build/style/sweep.json", json.dumps(self.sweep))
        return subprocess.run([sys.executable, str(SCRIPT), "--mode", "manifest", "--root", str(self.root)],
                              capture_output=True, text=True)

    def assert_fails(self, needle):
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(needle, result.stdout)
        return result

    def screen(self):
        return self.manifest["surfaces"][0]["screens"][0]

    def test_valid_manifest_passes(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_unmapped_source_file_is_reported(self):
        stray = "src/android/app/src/main/java/com/usesenko/app/ui/camera/CameraScreen.kt"
        self.write(stray, "// source\n")
        self.sweep["uses"].append(use(stray, "android"))
        self.assert_fails(stray)

    def test_out_of_scope_file_needs_no_surface(self):
        self.manifest["surfaces"].pop()
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_prefix_without_slash_is_an_exact_file(self):
        self.manifest["surfaces"][1]["paths"]["ios"] = ["src/ios/SenkoShell/Theme"]
        self.assert_fails(THEME)

    def test_out_of_scope_surface_needs_a_reason(self):
        del self.manifest["surfaces"][2]["reason"]
        self.assert_fails("widgets")

    def test_unreachable_screen_needs_a_reason(self):
        for value in (True, "", "  "):
            self.screen()["unreachable"] = value
            self.assert_fails("settings-root")
        self.screen()["unreachable"] = "needs a signed-in account"
        self.assertEqual(self.run_check().returncode, 0)

    def test_duplicate_screen_ids_fail(self):
        twin = copy.deepcopy(self.screen())
        self.manifest["surfaces"][1]["screens"].append(twin)
        self.assert_fails("settings-root")

    def test_duplicate_surface_ids_fail(self):
        self.manifest["surfaces"][1]["id"] = "settings"
        self.assert_fails("settings")

    def test_unknown_device_state_appearance_or_sample_fails(self):
        for key, value in (("devices", {"ios": ["iphone-se"]}), ("devices", {"web": ["phone"]}),
                           ("devices", {"android": ["duo-inner"]}), ("states", ["editing"]),
                           ("appearances", ["sepia"]), ("samples", ["rtl-ar"])):
            original = copy.deepcopy(self.screen()[key])
            self.screen()[key] = value
            self.assert_fails("settings-root")
            self.screen()[key] = original

    def test_iphone_is_not_a_device(self):
        self.screen()["devices"]["ios"] = ["iphone"]
        self.assert_fails("iphone")

    def test_device_notes_keys_are_validated(self):
        for key in ("ios.iphone", "android.ipad", "web.phone", "ipad"):
            self.manifest["device_notes"] = {key: "a note"}
            self.assert_fails(key)
        self.manifest["device_notes"] = {"ios.ipad": ""}
        self.assert_fails("ios.ipad")
        self.manifest["device_notes"] = {"android.tablet": None, "ios.duo-outer": "a note"}
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_unswept_file_under_out_of_scope_surface_is_still_reported(self):
        # A file the sweep keeps in scope is not excused because an out-of-scope surface's paths list it:
        # only the sweep's not-in-1.0 tag (families.NOT_IN_1_0) takes a file out of the walk.
        legacy = "src/ios/Legacy/OldSheet.swift"
        self.write(legacy, "// source\n")
        self.manifest["surfaces"][2]["paths"]["ios"].append("src/ios/Legacy/")
        self.sweep["uses"].append(use(legacy, "ios"))
        self.assert_fails(f"unmapped: {legacy}")

    def test_screen_needs_entry_and_states(self):
        for key in ("entry", "states", "devices", "appearances"):
            original = self.screen().pop(key)
            self.assert_fails("settings-root")
            self.screen()[key] = original

    def test_in_scope_surface_without_screens_must_be_shared(self):
        del self.manifest["surfaces"][1]["shared"]
        self.assert_fails("shared-theme")

    def test_missing_path_is_reported(self):
        self.manifest["surfaces"][0]["paths"]["ios"].append("src/ios/Views/Gone/")
        self.assert_fails("src/ios/Views/Gone/")

    def test_presentation_site_file_without_screen_is_reported(self):
        self.screen()["sources"] = [KT]
        self.assert_fails(IOS)

    def test_missing_sweep_is_an_error(self):
        self.write("scripts/style/surfaces.json", json.dumps(self.manifest))
        result = subprocess.run([sys.executable, str(SCRIPT), "--mode", "manifest", "--root", str(self.root)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("sweep.json", result.stdout + result.stderr)


class CheckCoverageCaptures(unittest.TestCase):
    """--mode captures: expected captures (manifest) against PNG + sidecar files and walk notes."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)
        self.manifest = copy.deepcopy(MANIFEST)
        self.sweep = copy.deepcopy(SWEEP)
        self.notes = {"ios": [], "android": []}
        self.captures = self.root / "build/style/captures"

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def capture(self, platform, device, name, surface="settings", sidecar=True):
        folder = self.captures / platform / device / surface
        folder.mkdir(parents=True, exist_ok=True)
        (folder / f"{name}.png").write_bytes(b"png")
        if sidecar:
            (folder / f"{name}.json").write_text("{}", encoding="utf-8")

    def sample(self, platform, device, kind):
        self.capture(platform, device, f"settings-root__{kind}", surface="samples", sidecar=False)

    def capture_all(self, skip=()):
        """Every expected capture except the ipad ones (device_notes) and the keys in skip."""
        for platform, device in (("ios", "duo-outer"), ("ios", "duo-inner"), ("android", "phone"),
                                 ("android", "tablet")):
            for appearance in ("light", "dark"):
                if (platform, device, appearance) not in skip:
                    self.capture(platform, device, f"settings-root__populated__{appearance}")
        for platform, device in (("ios", "duo-outer"), ("android", "phone")):
            for kind in ("largest-text", "rtl"):
                if (platform, device, kind) not in skip:
                    self.sample(platform, device, kind)

    def run_check(self):
        self.write("scripts/style/surfaces.json", json.dumps(self.manifest))
        self.write("build/style/sweep.json", json.dumps(self.sweep))
        for platform, notes in self.notes.items():
            self.write(f"build/style/walk-notes-{platform}.json", json.dumps(notes))
        self.result = subprocess.run(
            [sys.executable, str(SCRIPT), "--mode", "captures", "--root", str(self.root),
             "--out", str(self.root / "build/style/coverage.json")], capture_output=True, text=True)
        out = self.root / "build/style/coverage.json"
        self.report = json.loads(out.read_text(encoding="utf-8")) if out.exists() else None
        return self.result

    def assert_passes(self):
        self.run_check()
        self.assertEqual(self.result.returncode, 0, self.result.stdout + self.result.stderr)

    def assert_fails(self, needle=""):
        self.run_check()
        self.assertNotEqual(self.result.returncode, 0, self.result.stdout + self.result.stderr)
        self.assertIn(needle, self.result.stdout)

    def test_complete_captures_pass_with_device_note_reasons(self):
        self.capture_all()
        self.assert_passes()
        self.assertEqual((self.report["expected"], self.report["captured"]), (10, 8))
        self.assertEqual(self.report["samples"], {"expected": 4, "captured": 4})
        ipad = [m for m in self.report["missing"] if m["device"] == "ipad"]
        self.assertEqual(len(ipad), 2)
        self.assertTrue(all(m["reason"] and m["surface"] == "settings" for m in ipad))
        self.assertEqual(self.report["per_surface"]["settings"]["ios"], {"expected": 6, "captured": 4})
        self.assertEqual(self.report["unexpected"], [])

    def test_missing_capture_without_reason_fails(self):
        self.capture_all(skip={("ios", "duo-inner", "dark")})
        self.assert_fails("settings-root")
        missing = [m for m in self.report["missing"] if m["device"] == "duo-inner"]
        self.assertEqual([(m["state"], m["appearance"], m["reason"]) for m in missing],
                         [("populated", "dark", None)])

    def test_missing_capture_with_reason_is_listed_and_passes(self):
        self.capture_all(skip={("ios", "duo-inner", "dark"), ("ios", "duo-inner", "light")})
        self.notes["ios"].append({"screen": "settings-root", "state": "populated", "appearance": None,
                                  "device": "duo-inner", "reason": "inner display not rotated in the harness"})
        self.assert_passes()
        missing = [m for m in self.report["missing"] if m["device"] == "duo-inner"]
        self.assertEqual({m["appearance"] for m in missing}, {"light", "dark"})
        self.assertTrue(all(m["reason"].startswith("inner display") for m in missing))

    def test_sample_marked_but_absent_fails(self):
        self.capture_all(skip={("android", "phone", "rtl")})
        self.assert_fails("settings-root")
        self.assertEqual(self.report["samples"], {"expected": 4, "captured": 3})
        gone = [m for m in self.report["missing"] if m["device"] == "phone" and m.get("sample") == "rtl"]
        self.assertEqual(len(gone), 1)
        self.assertIsNone(gone[0]["reason"])
        self.notes["android"].append({"screen": "settings-root", "state": "populated", "appearance": None,
                                      "device": "phone", "sample": "rtl", "reason": "RTL needs an Arabic build"})
        self.assert_passes()

    def test_surface_with_sweep_uses_and_zero_captures_is_reported(self):
        self.assert_fails("missing:")
        self.assertEqual(self.report["per_surface"]["settings"]["ios"]["captured"], 0)
        self.assertEqual(self.report["per_surface"]["settings"]["android"]["captured"], 0)
        self.assertEqual(self.report["zero_capture_surfaces"], ["settings"])

    def test_placeholder_reason_does_not_count(self):
        self.capture_all(skip={("ios", "duo-inner", "dark")})
        for reason in ("", "  ", "Not walked", "paused until the driver is fixed", "No recipe yet",
                       "could not find the row", "TODO", "unknown", "Unknown cause"):
            self.notes["ios"] = [{"screen": "settings-root", "state": "populated", "appearance": "dark",
                                  "device": "duo-inner", "reason": reason}]
            self.assert_fails("settings-root")
            self.assertIsNone([m for m in self.report["missing"] if m["device"] == "duo-inner"][0]["reason"])

    def test_stale_note_is_reported(self):
        self.capture_all()
        stale = [
            {"screen": "gone-screen", "state": "populated", "appearance": None, "device": "duo-inner", "reason": "r"},
            {"screen": "settings-root", "state": "error", "appearance": None, "device": "duo-inner", "reason": "r"},
            {"screen": "settings-root", "state": "populated", "appearance": None, "device": "iphone", "reason": "r"},
            {"screen": "settings-root", "state": "populated", "appearance": None, "device": "tablet", "reason": "r"},
        ]
        self.screen()["devices"]["android"] = ["phone"]
        for note in stale:
            self.notes["ios"] = [note]
            self.assert_fails("stale note")

    def test_unexpected_capture_is_listed(self):
        self.capture_all()
        self.capture("ios", "duo-outer", "settings-root__error__light")
        self.capture("ios", "duo-outer", "mystery__populated__light", surface="nowhere")
        self.assert_passes()
        self.assertEqual(sorted(self.report["unexpected"]), [
            "ios/duo-outer/nowhere/mystery__populated__light.png",
            "ios/duo-outer/settings/settings-root__error__light.png"])

    def test_png_without_sidecar_counts_as_missing(self):
        self.capture_all(skip={("android", "tablet", "dark")})
        self.capture("android", "tablet", "settings-root__populated__dark", sidecar=False)
        self.assert_fails("settings-root")
        item = [m for m in self.report["missing"] if m["device"] == "tablet"][0]
        self.assertEqual(item["reason"], "no sidecar")

    def screen(self):
        return self.manifest["surfaces"][0]["screens"][0]

    def test_sample_falls_back_to_first_listed_device(self):
        self.screen()["devices"] = {"ios": ["ipad", "duo-inner"], "android": ["tablet"]}
        # ipad has a device note, so the iOS samples go to duo-inner; android falls back to its only device.
        for appearance in ("light", "dark"):
            self.capture("ios", "duo-inner", f"settings-root__populated__{appearance}")
            self.capture("android", "tablet", f"settings-root__populated__{appearance}")
        self.assert_fails("sample largest-text")
        self.assertEqual(self.report["samples"], {"expected": 4, "captured": 0})
        self.assertEqual({(m["device"], m["sample"]) for m in self.report["missing"] if m.get("sample")},
                         {("duo-inner", "largest-text"), ("duo-inner", "rtl"),
                          ("tablet", "largest-text"), ("tablet", "rtl")})
        self.notes["ios"] = [{"screen": "settings-root", "state": "populated", "appearance": None,
                              "device": "duo-inner", "sample": s, "reason": "inner display"} for s in ("rtl", "largest-text")]
        self.notes["android"] = [{"screen": "settings-root", "state": "populated", "appearance": None,
                                  "device": "tablet", "sample": s, "reason": "tablet harness"} for s in ("rtl", "largest-text")]
        self.assert_passes()
        self.assertNotIn("stale", self.result.stdout)

    def test_bad_notes_file_is_a_problem(self):
        self.capture_all()
        self.write("scripts/style/surfaces.json", json.dumps(self.manifest))
        bad = self.root / "bad.json"
        cases = {"missing": None, "malformed": "{not json", "wrong shape": '{"a": 1}', "non-dict note": '["x"]'}
        for name, text in cases.items():
            if text is not None:
                bad.write_text(text, encoding="utf-8")
            result = subprocess.run(
                [sys.executable, str(SCRIPT), "--mode", "captures", "--root", str(self.root),
                 "--notes", str(bad), "--out", str(self.root / "o.json")], capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, name + result.stdout + result.stderr)
            self.assertIn("notes file", result.stdout)
            self.assertNotIn("Traceback", result.stderr)

    def test_empty_png_is_missing(self):
        self.capture_all(skip={("android", "tablet", "dark")})
        self.capture("android", "tablet", "settings-root__populated__dark")
        (self.captures / "android/tablet/settings/settings-root__populated__dark.png").write_bytes(b"")
        self.notes["android"] = [{"screen": "settings-root", "state": "populated", "appearance": "dark",
                                  "device": "tablet", "reason": "a real reason"}]
        self.assert_fails("settings-root")
        item = [m for m in self.report["missing"] if m["device"] == "tablet"][0]
        self.assertEqual(item["reason"], "empty file")

    def test_unreachable_screen_expects_nothing(self):
        self.manifest["surfaces"][0]["screens"][0]["unreachable"] = "needs a signed-in account"
        self.assert_passes()
        self.assertEqual(self.report["expected"], 0)


if __name__ == "__main__":
    unittest.main()
