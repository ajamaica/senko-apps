#!/usr/bin/env python3
"""Exercise mobile build profile routing without invoking a Rust compilation."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[2]


class CoreProfileTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name in (
            "deps/build_senko_core_ios.sh",
            "deps/build_senko_core_android.sh",
            "src/shared/core/scripts/env.sh",
            "src/shared/core/scripts/profile.sh",
            "scripts/tests/test_senko_core_size.sh",
        ):
            dest = self.root / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, dest)
        (self.root / "deps/prepare_gridcraft_patched.sh").write_text("exit 0\n")
        (self.root / "deps/prepare_wordcraft_patched.sh").write_text("exit 0\n")
        self.bin = self.root / "cargo/bin"
        self.bin.mkdir(parents=True)
        self.stub("rustup", "printf '%s\\n' aarch64-apple-ios aarch64-apple-ios-sim aarch64-linux-android x86_64-linux-android\n")
        # Stop at the compiler boundary: all earlier selection/setup code is real.
        self.stub("cargo", 'printf "%s\\n" "$@" > "$PROFILE_TEST_ARGS"\nexit 42\n')
        for platform in ("iPhoneOS", "iPhoneSimulator"):
            (self.root / f"xcode/Platforms/{platform}.platform/Developer/SDKs/{platform}.sdk").mkdir(parents=True)
        (self.root / "ndk").mkdir()
        (self.root / "ndk/source.properties").write_text("Pkg.Revision = 28.0.12433566\n")
        self.env = {k: v for k, v in os.environ.items() if not k.startswith((
            "SENKO_", "CARGO_", "RUSTUP_", "CONFIGURATION", "PLATFORM_NAME", "ARCHS"
        ))}
        self.env.update({
            "CARGO_HOME": str(self.root / "cargo"),
            "CARGO_TARGET_DIR": str(self.root / "target"),
            "SENKO_SKIP_DISK_GUARD": "1",
            "DEVELOPER_DIR": str(self.root / "xcode"),
            "ANDROID_NDK_HOME": str(self.root / "ndk"),
            "PROFILE_TEST_ARGS": str(self.root / "args"),
        })

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def build(self, platform, target, expected, xcode=False, **env):
        result = subprocess.run(
            ["sh", str(self.root / f"deps/build_senko_core_{platform}.sh")] + ([] if xcode else [target]),
            env=self.env | env, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 42, result.stdout + result.stderr)
        args = (self.root / "args").read_text().splitlines()
        self.assertEqual(args[args.index("--profile") + 1], expected)
        self.assertEqual(args[args.index("--target") + 1], target)

    def test_ios_defaults_and_overrides(self):
        cases = [
            ("aarch64-apple-ios", {}, "release"),
            ("aarch64-apple-ios", {"CONFIGURATION": "Release"}, "release"),
            ("aarch64-apple-ios", {"CONFIGURATION": "Debug"}, "fast"),
            ("aarch64-apple-ios-sim", {}, "fast"),
            ("aarch64-apple-ios-sim", {"CONFIGURATION": "Release"}, "fast"),
            ("aarch64-apple-ios-sim", {"SENKO_CORE_PROFILE": "release"}, "release"),
            ("aarch64-apple-ios-sim", {"SENKO_CORE_PROFILE": "dev"}, "dev"),
        ]
        for target, env, expected in cases:
            with self.subTest(target=target, env=env):
                self.build("ios", target, expected, **env)

    def test_xcode_build_phase_without_target_argument(self):
        self.build("ios", "aarch64-apple-ios-sim", "fast", xcode=True,
                   PLATFORM_NAME="iphonesimulator", CONFIGURATION="Debug", ARCHS="arm64")
        self.build("ios", "aarch64-apple-ios", "release", xcode=True,
                   PLATFORM_NAME="iphoneos", CONFIGURATION="Release", ARCHS="arm64")

    def test_android_defaults_harness_and_overrides(self):
        for target in ("aarch64-linux-android", "x86_64-linux-android"):
            for env, expected in (
                ({}, "release"),
                ({"SENKO_CORE_C_HARNESS": "1"}, "fast"),
                ({"SENKO_CORE_PROFILE": "fast"}, "fast"),
                ({"SENKO_CORE_PROFILE": "dev"}, "dev"),
                ({"SENKO_CORE_C_HARNESS": "1", "SENKO_CORE_PROFILE": "release"}, "release"),
            ):
                with self.subTest(target=target, env=env):
                    self.build("android", target, expected, **env)

    def test_output_directories_and_invalid_profile(self):
        script = self.root / "src/shared/core/scripts/profile.sh"
        for profile, directory in (("release", "release"), ("fast", "fast"), ("dev", "debug")):
            result = subprocess.check_output(
                ["sh", "-c", '. "$1"; printf "%s" "$PROFILE_DIR"', "sh", str(script)],
                env=self.env | {"DEFAULT_PROFILE": profile}, text=True,
            )
            self.assertEqual(result, directory)
        result = subprocess.run(
            ["sh", str(script)], env=self.env | {"SENKO_CORE_PROFILE": "typo"},
            capture_output=True, text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("release, fast or dev", result.stderr)

    def test_size_check_rejects_installed_debug_archive(self):
        installed = self.root / "deps/senko-core/iphoneos/libsenko_core.a"
        installed.parent.mkdir(parents=True)
        installed.touch()
        result = subprocess.run(
            ["sh", str(self.root / "scripts/tests/test_senko_core_size.sh")],
            env=self.env, capture_output=True, text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("aarch64-apple-ios/release/libsenko_core.a", result.stderr)

    def test_fast_keeps_release_semantics_without_lto(self):
        with (ROOT / "src/shared/core/Cargo.toml").open("rb") as manifest:
            profiles = tomllib.load(manifest)["profile"]
        self.assertEqual(profiles["release"]["lto"], "fat")
        self.assertEqual(profiles["release"]["codegen-units"], 1)
        self.assertEqual(profiles["release"]["panic"], "unwind")
        self.assertEqual(profiles["fast"]["inherits"], "release")
        self.assertEqual(profiles["fast"]["lto"], "off")
        self.assertGreater(profiles["fast"]["codegen-units"], 1)
        self.assertEqual(profiles["dev"]["lto"], "off")


if __name__ == "__main__":
    unittest.main()
