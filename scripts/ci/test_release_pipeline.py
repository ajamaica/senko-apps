import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import yaml
from dispatch_release import payload
from PIL import Image
from prepare_store_build import (
    badge_vector,
    draw_badge,
    icon_paths,
    prepare,
    set_version,
)
from release_context import release_version, verified_release

ROOT = Path(__file__).resolve().parents[2]


class IdentityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repo"
        subprocess.run(["git", "init", "-q", "-b", "main", str(self.root)], check=True)
        self.git("config", "tag.gpgSign", "false")
        self.git("config", "commit.gpgSign", "false")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "Test")
        (self.root / "test").write_text("test")
        self.git("add", ".")
        self.git("commit", "-qm", "initial")
        self.git("tag", "v1.5")
        remote = Path(self.temp.name) / "origin.git"
        subprocess.run(
            ["git", "clone", "-q", "--bare", str(self.root), str(remote)], check=True
        )
        self.git("remote", "add", "origin", str(remote))
        self.env = {"SENKO_RELEASE_BUILD": "true", "BITRISE_GIT_TAG": "v1.5"}

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", str(self.root), *args], text=True, stderr=subprocess.DEVNULL
        ).strip()

    def test_release_identity_matches_tag_on_main(self):
        self.assertEqual(verified_release(self.root, self.env), ("v1.5", "1.5"))

    def test_normal_build_and_pr_cannot_publish(self):
        for env in ({}, {**self.env, "BITRISE_PULL_REQUEST": "1"}):
            with self.assertRaises(ValueError):
                verified_release(self.root, env)

    def test_wrong_commit_cannot_publish(self):
        with self.assertRaises(ValueError):
            verified_release(self.root, {**self.env, "SENKO_RELEASE_COMMIT": "a" * 40})

    def test_moved_checkout_cannot_publish(self):
        self.git("commit", "--allow-empty", "-qm", "later")
        with self.assertRaises(ValueError):
            verified_release(self.root, self.env)

    def test_tag_outside_main_cannot_publish(self):
        self.git("checkout", "-qb", "feature")
        self.git("commit", "--allow-empty", "-qm", "feature")
        self.git("tag", "v1.6")
        self.git("push", "-q", "origin", "refs/tags/v1.6")
        with self.assertRaises(ValueError):
            verified_release(self.root, {**self.env, "BITRISE_GIT_TAG": "v1.6"})

    def test_dispatch_pins_checkout_and_disables_expansion(self):
        body = payload("v1.5", "a" * 40)["build_params"]
        self.assertEqual(body["workflow_id"], "release_store")
        self.assertEqual(body["commit_hash"], "a" * 40)
        self.assertEqual(body["tag"], "v1.5")
        self.assertFalse(body["environments"][0]["is_expand"])

    def test_rejects_unsafe_or_nonversion_tags(self):
        for tag in ("main", "v1.5/../main", "v1.5$(id)", "--all", "v01.5", "v1.5-beta"):
            with self.assertRaises(ValueError):
                release_version(tag)


class BuildTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_badge_changes_pixels_without_changing_dimensions_or_opacity(self):
        path = self.root / "Icon.png"
        Image.new("RGB", (1024, 1024), "white").save(path)
        original = path.read_bytes()
        draw_badge(
            path, 1042, ROOT / "src/android/app/src/main/res/font/manrope_bold.ttf"
        )
        self.assertNotEqual(path.read_bytes(), original)
        with Image.open(path) as image:
            self.assertEqual(image.size, (1024, 1024))
            self.assertEqual(image.mode, "RGB")

    def test_vector_badge_appends_number_paths(self):
        source = ROOT / "src/android/app/src/main/res/drawable"
        for name in ("senko_launcher_mark.xml", "senko_launcher_monochrome.xml"):
            path = self.root / name
            shutil.copyfile(source / name, path)
            badge_vector(path, 1042)
            xml = path.read_text()
            self.assertTrue(xml.rstrip().endswith("</vector>"))
            self.assertEqual("#FFAF461F" in xml, name == "senko_launcher_mark.xml")
            self.assertGreater(xml.count("<path"), 2)

    def test_icon_discovery_includes_alternates_watch_clip_and_adaptive(self):
        ios = [str(p.relative_to(ROOT)) for p in icon_paths(ROOT, "ios")]
        android = [str(p.relative_to(ROOT)) for p in icon_paths(ROOT, "android")]
        self.assertTrue(any("SenkoWatch" in p for p in ios))
        self.assertTrue(any("SenkoClip" in p for p in ios))
        self.assertTrue(any("AlternateIcons" in p for p in ios))
        self.assertTrue(any("senko_launcher_mark_dark" in p for p in android))
        self.assertTrue(any("senko_launcher_monochrome" in p for p in android))
        self.assertTrue(any("senko_cat_icon" in p for p in android))
        self.assertTrue(any("mipmap-night" in p for p in android))

    def test_release_preserves_icon_bytes_and_sets_all_ios_versions(self):
        source = ROOT / "src/ios/Senko.xcodeproj/project.pbxproj"
        dest = self.root / source.relative_to(ROOT)
        dest.parent.mkdir(parents=True)
        shutil.copyfile(source, dest)
        icon = self.root / "src/ios/Assets.xcassets/AppIcon.appiconset"
        icon.mkdir(parents=True)
        Image.new("RGB", (32, 32), "white").save(icon / "icon.png")
        (icon / "Contents.json").write_text(
            json.dumps({"images": [{"filename": "icon.png"}]})
        )
        original = (icon / "icon.png").read_bytes()
        with (
            patch.dict(os.environ, {"SENKO_RELEASE_BUILD": "true"}, clear=True),
            patch("prepare_store_build.verified_release", return_value=("v1.6", "1.6")),
            patch("prepare_store_build.subprocess.run"),
        ):
            prepare(self.root, "ios")
        self.assertEqual((icon / "icon.png").read_bytes(), original)
        self.assertNotIn("MARKETING_VERSION = 1.5;", dest.read_text())
        self.assertIn("MARKETING_VERSION = 1.6;", dest.read_text())

    def test_android_version_matches_tag(self):
        dest = self.root / "src/android/app/build.gradle.kts"
        dest.parent.mkdir(parents=True)
        dest.write_text('versionName = "1.5"\nversionCode = 1042\n')
        set_version(self.root, "android", "1.6.1")
        self.assertEqual(
            dest.read_text(), 'versionName = "1.6.1"\nversionCode = 1042\n'
        )

    def test_tag_cannot_accidentally_be_badged_as_development(self):
        with (
            patch.dict(os.environ, {"BITRISE_GIT_TAG": "v1.5"}, clear=True),
            self.assertRaises(ValueError),
        ):
            prepare(self.root, "android")

    def test_ci_routes_main_to_stores_and_only_release_to_public_sources(self):
        for platform, main_workflow in (
            ("ios", "archive_and_export_app"),
            ("android", "upload_play_store"),
        ):
            workflows = yaml.safe_load(
                (ROOT / f"src/{platform}/bitrise.yml").read_text()
            )["workflows"]
            triggers = [
                name
                for name, value in workflows.items()
                if value.get("triggers", {}).get("push")
            ]
            expected = [main_workflow]
            if platform == "ios":
                ui_workflow = workflows["run_ui_tests"]
                self.assertFalse(ui_workflow.get("triggers"))
                self.assertIn("-only-testing:SenkoUITests", json.dumps(ui_workflow))
                for workflow in workflows.values():
                    for hook in ("before_run", "after_run"):
                        self.assertNotIn("run_ui_tests", workflow.get(hook, []))
            self.assertCountEqual(triggers, expected)
            for name in expected:
                (push,) = workflows[name]["triggers"]["push"]
                self.assertEqual(push["branch"], "main")
                changed = re.compile(push["changed_files"]["regex"])
                self.assertTrue(changed.search(f"src/{platform}/bitrise.yml"))
                self.assertTrue(changed.search("src/shared"))
                self.assertTrue(changed.search("scripts/ci/set_build_number.py"))
                other = "android" if platform == "ios" else "ios"
                self.assertFalse(changed.search(f"src/{other}/bitrise.yml"))
                self.assertFalse(changed.search("docs/design/senko-style.md"))
            self.assertEqual(
                workflows["release_store"]["before_run"][0], "_release_mode"
            )
            for name, value in workflows.items():
                # Senko is closed source from 2.0: no workflow packages or publishes source.
                self.assertNotIn("mobile_source", json.dumps(value))
                self.assertNotIn("tag", value.get("triggers", {}))


if __name__ == "__main__":
    unittest.main()
