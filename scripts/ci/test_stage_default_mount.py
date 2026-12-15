import importlib.util
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("stage_default_mount", Path(__file__).with_name("stage_default_mount.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class DefaultMountStagingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.platform = self.root / "platform"
        self.shared = self.root / "shared"
        self.output = self.root / "derived resources" / "default_mount"
        self.platform.mkdir(); self.shared.mkdir()

    def write(self, root, name, data):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def stage(self):
        module.stage(self.platform, self.shared, self.output)

    def test_overlay_preserves_runtime_layout_bytes_and_executable_modes(self):
        script = self.write(self.platform, "usr/local/bin/tool", b"#!/bin/sh\n")
        script.chmod(0o755)
        self.write(self.shared, "usr/local/lib/tool/main.py", b"print('fixture')\n")
        self.stage()
        self.assertEqual((self.output / "usr/local/bin/tool").read_bytes(), script.read_bytes())
        self.assertEqual((self.output / "usr/local/bin/tool").stat().st_mode & 0o777, 0o755)
        self.assertEqual((self.output / "usr/local/lib/tool/main.py").read_bytes(), b"print('fixture')\n")

    def test_incremental_build_replaces_changes_and_removes_deleted_files_and_caches(self):
        source = self.write(self.shared, "usr/local/lib/tool/main.py", b"original")
        obsolete = self.write(self.shared, "usr/local/lib/tool/old.py", b"obsolete")
        self.stage()
        source.write_bytes(b"changed"); obsolete.unlink()
        self.write(self.shared, "usr/local/lib/tool/__pycache__/main.pyc", b"cache")
        self.write(self.platform, "stray.pyc", b"cache")
        self.write(self.platform, ".DS_Store", b"metadata")
        self.stage()
        files = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(files, {"usr/local/lib/tool/main.py"})
        self.assertEqual((self.output / "usr/local/lib/tool/main.py").read_bytes(), b"changed")

    def test_missing_input_keeps_previous_successful_output(self):
        self.write(self.platform, "retained", b"previous")
        self.stage()
        self.shared.rmdir()
        with self.assertRaises(FileNotFoundError):
            self.stage()
        self.assertEqual((self.output / "retained").read_bytes(), b"previous")


if __name__ == "__main__":
    unittest.main()
