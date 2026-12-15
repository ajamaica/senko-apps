#!/usr/bin/env python3
"""Tests for inline_site.py: fixture pages and images in a temp dir.

    python3 scripts/style/test_inline_site.py
"""
import base64
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "inline_site.py"
PNG = b"\x89PNG\r\n\x1a\nfixture"
JPG = b"\xff\xd8\xff\xe0fixture"


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


class InlineSiteTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.site = Path(self._tmp.name) / "site"
        self.out = Path(self._tmp.name) / "out"

    def page(self, name, html, images=None):
        folder = self.site / name
        folder.mkdir(parents=True)
        (folder / "index.html").write_text(html, encoding="utf-8")
        for fname, data in (images or {}).items():
            (folder / "img").mkdir(exist_ok=True)
            (folder / "img" / fname).write_bytes(data)

    def run_script(self):
        return subprocess.run([sys.executable, str(SCRIPT), str(self.site), str(self.out)],
                              capture_output=True, text=True)

    def test_inlines_png_and_jpeg_with_mime_types(self):
        self.page("buttons", '<img src="img/a.png"><a href="img/b.jpg">x</a>', {"a.png": PNG, "b.jpg": JPG})
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        html = (self.out / "buttons" / "index.html").read_text(encoding="utf-8")
        self.assertIn(f'src="data:image/png;base64,{b64(PNG)}"', html)
        self.assertIn(f'href="data:image/jpeg;base64,{b64(JPG)}"', html)
        self.assertNotIn('="img/', html)
        self.assertTrue(result.stdout.startswith("buttons"))

    def test_missing_image_fails(self):
        self.page("buttons", '<img src="img/gone.png">')
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("gone.png", result.stderr)

    def test_page_without_images_is_copied_unchanged(self):
        html = "<html><body>no images é</body></html>\n"
        self.page("index", html)
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.out / "index" / "index.html").read_text(encoding="utf-8"), html)

    def test_unsupported_extension_fails(self):
        self.page("buttons", '<img src="img/a.svg">', {"a.svg": b"<svg/>"})
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("a.svg", result.stderr)


if __name__ == "__main__":
    unittest.main()
