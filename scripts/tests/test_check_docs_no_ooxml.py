#!/usr/bin/env python3
"""Tests for check_docs_no_ooxml.py (the Docs D4 exit check): each rule fails on a violation, comments
don't count, and the repository passes.

  python3 scripts/tests/test_check_docs_no_ooxml.py
"""

from __future__ import annotations

import importlib.util
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("check_docs_no_ooxml", HERE / "check_docs_no_ooxml.py")
check = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["check_docs_no_ooxml"] = check  # dataclasses look the module up while the class is made
spec.loader.exec_module(check)


def rules(source: str) -> list[str]:
    return [f.rule for f in check.check_source("X.swift", source)]


class Rules(unittest.TestCase):
    def test_a_part_name_in_code_fails(self) -> None:
        self.assertEqual(rules('let part = "word/document.xml"\n'), ["OOXML part name"])
        self.assertEqual(rules('val types = "[Content_Types].xml"\n'), ["OOXML part name"])

    def test_a_wordprocessingml_name_fails(self) -> None:
        self.assertEqual(rules('let p = "<w:p>"\n'), ["WordprocessingML name"])
        self.assertEqual(rules('if name == "w:body" {}\n'), ["WordprocessingML name"])

    def test_a_swift_label_or_a_namespaced_word_is_not_a_name(self) -> None:
        self.assertEqual(rules("frame(w: 3, h: 4)\nlet x = a.w:b\n"), [])

    def test_a_zip_reader_fails_only_beside_docx(self) -> None:
        self.assertEqual(rules('import java.util.zip.ZipFile\nval f = File("a.docx")\n'),
                         ["zip reader in a file that handles .docx"])
        self.assertEqual(rules("import java.util.zip.ZipFile\nval f = File(\"a.zip\")\n"), [])

    def test_an_xml_parser_fails_only_beside_package_parts(self) -> None:
        self.assertEqual(rules('let p = XMLParser(data: d)\nlet rels = "_rels/.rels"\n'),
                         ["XML parser in a file that handles package parts"])
        self.assertEqual(rules("let p = XMLParser(data: d)\n"), [])

    def test_comments_are_ignored_and_strings_are_code(self) -> None:
        self.assertEqual(rules("// word/document.xml and <w:p>\n/* w:body /* nested */ */\nlet x = 1\n"), [])
        self.assertEqual(rules('let s = #"<w:t>"#\n'), ["WordprocessingML name"])
        self.assertEqual(rules('val s = """\n<w:r>\n"""\n'), ["WordprocessingML name"])

    def test_line_numbers_survive_comments(self) -> None:
        findings = check.check_source("X.kt", '/*\n\n*/\nval x = "w:tbl"\n')
        self.assertEqual([f.line for f in findings], [4])


class Command(unittest.TestCase):
    def run_main(self, paths: list[str]) -> tuple[int, str]:
        out = io.StringIO()
        with redirect_stdout(out):
            code = check.main(paths)
        return code, out.getvalue()

    def test_a_violation_fails_and_names_its_line(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            bad = Path(folder) / "Bad.kt"
            bad.write_text('package x\n\nval part = "word/document.xml"\n', encoding="utf-8")
            (Path(folder) / "Fine.swift").write_text("let x = 1\n", encoding="utf-8")
            (Path(folder) / "notes.md").write_text("word/document.xml\n", encoding="utf-8")
            code, out = self.run_main([folder])
        self.assertEqual(code, 1)
        self.assertIn("Bad.kt:3: OOXML part name: word/document.xml", out)
        self.assertIn("FAIL: 1 OOXML reference(s)", out)
        self.assertIn("(2 files checked)", out)

    def test_build_outputs_are_skipped(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            build = Path(folder) / "build"
            build.mkdir()
            (build / "Generated.kt").write_text('val p = "<w:p>"\n', encoding="utf-8")
            code, out = self.run_main([folder])
        self.assertEqual(code, 0, out)

    def test_the_repository_passes(self) -> None:
        code, out = self.run_main([])
        self.assertEqual(code, 0, out)
        self.assertIn("PASS", out)


if __name__ == "__main__":
    unittest.main()
