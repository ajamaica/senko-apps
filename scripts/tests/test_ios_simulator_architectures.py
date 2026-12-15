#!/usr/bin/env python3
"""macOS source-contract tests for Senko's simulator architecture policy."""
import json
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
PROJECT = ROOT / "src/ios/Senko.xcodeproj/project.pbxproj"
SIMULATOR_KEY = "EXCLUDED_ARCHS[sdk=iphonesimulator*]"


class SimulatorArchitectureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.project = json.loads(subprocess.check_output(
            ["plutil", "-convert", "json", "-o", "-", str(PROJECT)], text=True
        ))
        cls.objects = cls.project["objects"]
        root = cls.objects[cls.project["rootObject"]]
        configs = cls.objects[root["buildConfigurationList"]]["buildConfigurations"]
        cls.project_configs = [cls.objects[key] for key in configs]

    def test_debug_and_release_exclude_only_intel_ios_simulators(self):
        self.assertEqual({c["name"] for c in self.project_configs}, {"Debug", "Release"})
        for config in self.project_configs:
            with self.subTest(configuration=config["name"]):
                self.assertEqual(config["buildSettings"].get(SIMULATOR_KEY),
                                 "$(inherited) x86_64")

    def test_no_device_or_watch_architecture_exclusions(self):
        for key, obj in self.objects.items():
            if obj.get("isa") != "XCBuildConfiguration":
                continue
            for setting in obj.get("buildSettings", {}):
                if setting.startswith("EXCLUDED_ARCHS"):
                    with self.subTest(configuration=key, setting=setting):
                        self.assertEqual(setting, SIMULATOR_KEY)

    def test_simulator_backend_is_isolated_in_debug_and_release(self):
        root = self.objects[self.project["rootObject"]]
        app = next(self.objects[key] for key in root["targets"]
                   if self.objects[key]["name"] == "Senko")
        config_keys = self.objects[app["buildConfigurationList"]]["buildConfigurations"]
        configs = [self.objects[key] for key in config_keys]
        self.assertEqual({config["name"] for config in configs}, {"Debug", "Release"})
        for config in configs:
            with self.subTest(configuration=config["name"]):
                settings = config["buildSettings"]
                self.assertEqual(settings["SENKO_API_BASE_URL"],
                                 "https://api.senko.computer")
                self.assertEqual(settings["SENKO_API_BASE_URL[sdk=iphonesimulator*]"],
                                 "https://senko-apple-sandbox-apple-sandbox.up.railway.app")
                self.assertNotIn("SENKO_API_BASE_URL[sdk=iphoneos*]", settings)

    def test_targets_inherit_the_project_policy(self):
        root = self.objects[self.project["rootObject"]]
        for target_key in root["targets"]:
            target = self.objects[target_key]
            configs = self.objects[target["buildConfigurationList"]]["buildConfigurations"]
            for config_key in configs:
                config = self.objects[config_key]
                with self.subTest(target=target["name"], configuration=config["name"]):
                    self.assertNotIn(SIMULATOR_KEY, config["buildSettings"])


if __name__ == "__main__":
    unittest.main()
