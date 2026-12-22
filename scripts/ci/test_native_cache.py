import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from native_cache import bitrise_env_vars, core_key, ios_ffmpeg_key, ios_seed_key

ROOT = Path(__file__).resolve().parents[2]


def _load_yaml(path: Path) -> dict:
    try:
        import yaml  # type: ignore[import-not-found]
    except ImportError:
        out = subprocess.check_output(
            ["ruby", "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.load_file(ARGV[0]))", str(path)],
            text=True,
        )
        return json.loads(out)
    return yaml.safe_load(path.read_text(encoding="utf-8"))


class NativeCacheKeyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repo"
        self.root.mkdir()
        self._init_git(self.root)

        # Create a nested git repo at src/shared to mirror the real senko-core submodule.
        self.shared = self.root / "src/shared"
        self.shared.mkdir(parents=True)
        self._init_git(self.shared)
        (self.shared / "core/scripts").mkdir(parents=True)
        (self.shared / "core/Cargo.toml").write_text('[workspace]\nmembers = []\n')
        (self.shared / "core/scripts/env.sh").write_text("export RUSTUP_TOOLCHAIN=1.95.0\n")
        (self.shared / "core/src").mkdir(parents=True)
        (self.shared / "core/src/lib.rs").write_text("pub fn v() -> u32 { 1 }\n")
        self._git(self.shared, "add", ".")
        self._git(self.shared, "commit", "-qm", "core")

        (self.root / "deps/ffmpeg-patch").mkdir(parents=True)
        (self.root / "scripts/ci").mkdir(parents=True)
        for rel, body in (
            ("deps/build_senko_core_ios.sh", "#!/bin/sh\n"),
            ("deps/build_senko_core_android.sh", "#!/bin/sh\n"),
            ("deps/build_skill_archive_host.sh", "#!/bin/sh\n"),
            ("deps/prepare_gridcraft_patched.sh", "#!/bin/sh\n"),
            ("deps/prepare_wordcraft_patched.sh", "#!/bin/sh\n"),
            ("deps/prepare_patched_upstream.sh", "#!/bin/sh\n"),
            ("deps/build_lame.sh", "#!/bin/sh\n"),
            ("deps/build_ffmpeg.sh", "#!/bin/sh\n"),
            ("deps/ffmpeg-patch/0001-test.patch", "patch-v1\n"),
            ("deps/prepare_alpine_rootfs.sh", "#!/bin/sh\n"),
            ("deps/prepare_runtime_seed.py", "# seed\n"),
            ("scripts/ci/native_cache.py", "# cache\n"),
        ):
            (self.root / rel).write_text(body)

        self.xcode = self.root / "Xcode.app/Contents/Developer"
        self.xcode.mkdir(parents=True)
        (self.xcode.parent / "version.plist").write_text("xcode-27.1")

    def _git(self, repo: Path, *args: str):
        subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True)

    def _init_git(self, repo: Path):
        self._git(repo, "init", "-q", "-b", "main")
        self._git(repo, "config", "user.email", "test@example.invalid")
        self._git(repo, "config", "user.name", "Test")
        self._git(repo, "config", "commit.gpgSign", "false")

    def test_core_key_invalidates_on_submodule_source_profile_and_toolchain_changes(self):
        base = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios-sim",
            profile="fast",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        self.assertIsNotNone(base)
        self.assertTrue(base.startswith("aarch64-apple-ios-sim-fast-"))
        # Stable across repeated calls.
        self.assertEqual(
            base,
            core_key(
                self.root,
                platform="ios",
                target="aarch64-apple-ios-sim",
                profile="fast",
                env={},
                deployment_target="27.0",
                developer_dir=str(self.xcode),
            ),
        )

        # Profile changes invalidate the key.
        release = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios-sim",
            profile="release",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        self.assertNotEqual(base, release)

        # Xcode upgrade invalidates the key.
        (self.xcode.parent / "version.plist").write_text("xcode-27.2")
        after_xcode = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios-sim",
            profile="fast",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        self.assertNotEqual(base, after_xcode)

        # Submodule Rust source edit invalidates the key.
        (self.shared / "core/src/lib.rs").write_text("pub fn v() -> u32 { 2 }\n")
        after_src = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios-sim",
            profile="fast",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        self.assertNotEqual(after_xcode, after_src)

        # Build/patch script change invalidates the key.
        (self.root / "deps/prepare_patched_upstream.sh").write_text("#!/bin/sh\n# v2\n")
        after_patch = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios-sim",
            profile="fast",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        self.assertNotEqual(after_src, after_patch)

    def test_ios_ffmpeg_and_seed_keys_invalidate_on_inputs(self):
        ff_sim = ios_ffmpeg_key(self.root, sdk="iphonesimulator", sdk_version="27.1", env={})
        ff_dev = ios_ffmpeg_key(self.root, sdk="iphoneos", sdk_version="27.1", env={})
        self.assertNotEqual(ff_sim, ff_dev)
        (self.root / "deps/ffmpeg-patch/0001-test.patch").write_text("patch-v2\n")
        self.assertNotEqual(
            ff_sim,
            ios_ffmpeg_key(self.root, sdk="iphonesimulator", sdk_version="27.1", env={}),
        )

        seed1 = ios_seed_key(self.root)
        (self.root / "deps/prepare_runtime_seed.py").write_text("# seed v2\n")
        self.assertNotEqual(seed1, ios_seed_key(self.root))

    def test_bitrise_env_vars_for_ios_and_android(self):
        ios_sim = bitrise_env_vars(
            self.root,
            platform="ios",
            mode="simulator",
            env={},
            sdk_version="27.1",
            developer_dir=str(self.xcode),
        )
        self.assertEqual(ios_sim["SENKO_CORE_PREBUILT_CI"], "1")
        self.assertIn("aarch64-apple-ios-sim-fast-", ios_sim["SENKO_CACHE_IOS_CORE_SUBDIR"])
        self.assertTrue(ios_sim["SENKO_CACHE_IOS_CORE_KEY"].endswith(ios_sim["SENKO_CACHE_IOS_CORE_SUBDIR"]))

        android_dbg = bitrise_env_vars(
            self.root,
            platform="android",
            mode="debug",
            env={},
            host_tag="linux-x86_64",
            host_skill_target="host-linux-x86_64",
        )
        self.assertNotIn("SENKO_CACHE_ANDROID_CORE_RELEASE_KEY", android_dbg)
        self.assertIn("aarch64-linux-android-fast-", android_dbg["SENKO_CACHE_ANDROID_CORE_FAST_SUBDIR"])
        self.assertIn("host-linux-x86_64-dev-", android_dbg["SENKO_CACHE_ANDROID_HOST_SKILL_SUBDIR"])

        android_rel = bitrise_env_vars(
            self.root,
            platform="android",
            mode="release",
            env={},
            host_tag="linux-x86_64",
            host_skill_target="host-linux-x86_64",
        )
        self.assertEqual(
            android_dbg["SENKO_CACHE_ANDROID_CORE_DEBUG_KEY"],
            android_rel["SENKO_CACHE_ANDROID_CORE_DEBUG_KEY"],
        )
        self.assertIn("aarch64-linux-android-release-", android_rel["SENKO_CACHE_ANDROID_CORE_RELEASE_SUBDIR"])

    def test_ios_build_script_reuses_prebuilt_cache_in_ci_without_invoking_cargo(self):
        # Copy the real scripts into the temp repo and verify a restored prebuilt archive
        # short-circuits cargo build completely under CI=true.
        for rel in ("deps/build_senko_core_ios.sh", "scripts/ci/native_cache.py"):
            dest = self.root / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, dest)

        env_sh = ROOT / "src/shared/core/scripts/env.sh"
        profile_sh = ROOT / "src/shared/core/scripts/profile.sh"
        if env_sh.is_file() and profile_sh.is_file():
            shutil.copyfile(env_sh, self.root / "src/shared/core/scripts/env.sh")
            shutil.copyfile(profile_sh, self.root / "src/shared/core/scripts/profile.sh")
        else:
            # Release pipeline checks run without fetching the src/shared submodule.
            (self.root / "src/shared/core/scripts/env.sh").write_text(
                'export RUSTUP_TOOLCHAIN=1.95.0\n'
                'export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/deps/.cache/core-target}"\n'
                'SENKO_CORE_PREBUILT="${SENKO_CORE_PREBUILT:-$ROOT/deps/.cache/core-prebuilt}"\n'
                'MANIFEST="$ROOT/src/shared/core/Cargo.toml"\n'
                'core_prebuilt_find() { [ -n "$1" ] && [ -f "$SENKO_CORE_PREBUILT/$1/libsenko_core.a" ] && echo "$SENKO_CORE_PREBUILT/$1/libsenko_core.a" || true; }\n'
                'core_prebuilt_store() { :; }\n'
                'core_copy() { cp "$1" "$2"; }\n'
            )
            (self.root / "src/shared/core/scripts/profile.sh").write_text(
                'CORE_PROFILE="${SENKO_CORE_PROFILE:-$DEFAULT_PROFILE}"\n'
                'PROFILE_DIR="$CORE_PROFILE"\n'
            )

        sdk_dir = self.xcode / "Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
        sdk_dir.mkdir(parents=True)
        fake_bin = self.root / "fake-bin"
        fake_bin.mkdir()
        for tool in ("cargo", "rustup"):
            p = fake_bin / tool
            p.write_text("#!/bin/sh\necho unexpected invocation >&2\nexit 99\n")
            p.chmod(0o755)

        key = core_key(
            self.root,
            platform="ios",
            target="aarch64-apple-ios",
            profile="release",
            env={},
            deployment_target="27.0",
            developer_dir=str(self.xcode),
        )
        cached = self.root / "deps/.cache/core-prebuilt" / key / "libsenko_core.a"
        cached.parent.mkdir(parents=True)
        cached.write_bytes(b"fake-prebuilt-archive")

        env = {
            "HOME": str(self.root),
            "PATH": f"{fake_bin}:{os.environ['PATH']}",
            "CI": "true",
            "SENKO_SKIP_DISK_GUARD": "1",
            "DEVELOPER_DIR": str(self.xcode),
            "IPHONEOS_DEPLOYMENT_TARGET": "27.0",
        }
        proc = subprocess.run(
            ["sh", str(self.root / "deps/build_senko_core_ios.sh"), "aarch64-apple-ios"],
            env=env,
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn(f"Reusing the built senko-core {key}", proc.stdout)
        installed = self.root / "deps/senko-core/iphoneos/libsenko_core.a"
        self.assertEqual(installed.read_bytes(), b"fake-prebuilt-archive")

    def test_ios_prepare_installs_a_fully_cached_core(self):
        # With every cache restored nothing is built, but the app still links deps/senko-core/<sdk>.
        script = "src/ios/ci_scripts/ci_post_clone.sh"
        for sdk in ("iphonesimulator", "iphoneos", "maccatalyst"):
            with self.subTest(sdk=sdk):
                root = Path(self.temp.name) / sdk
                (root / script).parent.mkdir(parents=True)
                shutil.copyfile(ROOT / script, root / script)
                files = {
                    "deps/.cache/ffmpeg-stamp": "key",
                    "deps/.cache/alpine-seed-stamp": "key",
                    "deps/.cache/core-prebuilt/key/libsenko_core.a": "cached core",
                    "deps/resources/alpine-rootfs.zip": "seed",
                    "src/ios/Configs/ProviderCustomization.xcconfig": "",
                }
                for name in ("FFmpeg", "libavutil", "libswresample", "libswscale", "libavcodec", "libavformat", "libavfilter"):
                    files[f"deps/frameworks/{name}.framework/{name}"] = "framework"
                for name, text in files.items():
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text(text)
                fake_bin = root / "fake-bin"
                fake_bin.mkdir()
                for tool, body in (("uname", "echo arm64"), ("xcrun", "echo 27.1"), ("python3", "echo key"), ("brew", "exit 99")):
                    path = fake_bin / tool
                    path.write_text(f"#!/bin/sh\n{body}\n")
                    path.chmod(0o755)
                proc = subprocess.run(
                    ["bash", str(root / script)],
                    env={"PATH": f"{fake_bin}:{os.environ['PATH']}", "HOME": str(root), "IOS_SDK_NAME": sdk},
                    check=False,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                installed = root / "deps/senko-core" / sdk / "libsenko_core.a"
                self.assertEqual(installed.read_text(), "cached core")

    def test_bitrise_workflows_have_valid_yaml_and_matching_cache_keys(self):
        ios = _load_yaml(ROOT / "src/ios/bitrise.yml")["workflows"]
        for wf_name in ("_prepare_simulator", "archive_and_export_app"):
            text = json.dumps(ios[wf_name])
            for key_var in (
                "$SENKO_CACHE_IOS_FFMPEG_KEY",
                "$SENKO_CACHE_IOS_SEED_KEY",
                "$SENKO_CACHE_IOS_CORE_KEY",
            ):
                self.assertIn(key_var, text)
            self.assertIn("restore-cache@3", text)
            self.assertIn("save-cache@1", text)

        android = _load_yaml(ROOT / "src/android/bitrise.yml")["workflows"]
        prep_text = json.dumps(android["_prepare"])
        self.assertIn("$SENKO_CACHE_ANDROID_CORE_DEBUG_KEY", prep_text)
        self.assertIn("$SENKO_CACHE_ANDROID_CORE_RELEASE_KEY", prep_text)
        self.assertIn("restore-cache@3", prep_text)
        self.assertIn("$SENKO_CACHE_ANDROID_CORE_RELEASE_KEY", json.dumps(android["_release_core"]))
        self.assertIn("$SENKO_CACHE_ANDROID_CORE_DEBUG_KEY", json.dumps(android["_finish"]))


if __name__ == "__main__":
    unittest.main()
