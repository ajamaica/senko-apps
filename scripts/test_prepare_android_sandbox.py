"""Behaviour of scripts/prepare_android_sandbox.sh, run offline against a stub curl:
python3 -m unittest discover -s scripts -p test_prepare_android_sandbox.py"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "prepare_android_sandbox.sh"
SEED = "src/android/app/src/main/assets/alpine-minirootfs.tar.gz"
URL = ("https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/"
       "alpine-minirootfs-3.21.3-aarch64.tar.gz")

# Records its arguments, then writes the -o target (or fails when CURL_FAIL is set).
STUB = """#!/bin/sh
printf '%s\\n' "$@" >> "$CURL_LOG"
[ -n "$CURL_FAIL" ] && exit 22
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-o" ]; then out="$2"; shift; fi
  shift
done
printf 'seed' > "$out"
"""


class PrepareAndroidSandboxTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.repo = Path(self.dir.name) / "repo"
        (self.repo / "scripts").mkdir(parents=True)
        shutil.copy(SCRIPT, self.repo / "scripts" / SCRIPT.name)
        bin_dir = Path(self.dir.name) / "bin"
        bin_dir.mkdir()
        (bin_dir / "curl").write_text(STUB)
        (bin_dir / "curl").chmod(0o755)
        self.log = Path(self.dir.name) / "curl.log"
        self.env = dict(os.environ, PATH=f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
                        CURL_LOG=str(self.log))

    def tearDown(self):
        self.dir.cleanup()

    def run_script(self, **env):
        return subprocess.run(["bash", str(self.repo / "scripts" / SCRIPT.name)],
                              cwd=self.dir.name, env=dict(self.env, **env),
                              capture_output=True, text=True)

    def curl_args(self):
        return self.log.read_text().split("\n") if self.log.exists() else []

    def test_downloads_the_pinned_seed_into_the_android_assets(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        args = self.curl_args()
        self.assertIn(URL, args)
        self.assertEqual(args[args.index("-o") + 1], str(self.repo / SEED))
        self.assertEqual((self.repo / SEED).read_text(), "seed")

    def test_an_existing_seed_is_kept_and_nothing_is_downloaded(self):
        seed = self.repo / SEED
        seed.parent.mkdir(parents=True)
        seed.write_bytes(b"already here")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.curl_args(), [])
        self.assertEqual(seed.read_bytes(), b"already here")

    def test_a_failed_download_fails_the_script(self):
        result = self.run_script(CURL_FAIL="1")
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
