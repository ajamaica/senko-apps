"""Integrity checks for the batch tools: python3 -m unittest discover -s scripts -p test_localization_tools.py"""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

SCRIPTS = Path(__file__).resolve().parent


class BatchValidationTests(unittest.TestCase):
    def check(self, source, translation):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "source.json").write_text(json.dumps(source))
            (root / "translation.json").write_text(json.dumps(translation))
            return subprocess.run([
                sys.executable, str(SCRIPTS / "check_locale_batch.py"),
                str(root / "source.json"), str(root / "translation.json"),
            ], capture_output=True, text=True)

    def test_uses_source_value_and_allows_numbered_reordering(self):
        result = self.check({"lookup": "%1$lld files in %2$@"}, {"lookup": "%2$@内の%1$lldファイル"})
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_rejects_argument_type_change(self):
        self.assertNotEqual(self.check({"key": "%1$d files"}, {"key": "%1$s fichiers"}).returncode, 0)

    def test_rejects_missing_key(self):
        self.assertNotEqual(self.check({"key": "Hello"}, {}).returncode, 0)

    def test_rejects_blank_translation(self):
        self.assertNotEqual(self.check({"key": "Hello"}, {"key": " "}).returncode, 0)

    def test_rejects_lost_literal_escape(self):
        self.assertNotEqual(self.check({"key": r"First\nSecond"}, {"key": "Premier Second"}).returncode, 0)

    def test_flags_partly_translated_prose_even_when_format_valid(self):
        result = self.check(
            {"key": "Your conversation history stays safely stored locally on this device only."},
            {"key": "Votre conversation history stays safely stored locally on this appareil only."},
        )
        self.assertIn("REVIEW:", result.stdout)


class AndroidInsertionTests(unittest.TestCase):
    def test_escapes_xml_quotes_and_preserves_existing_resources(self):
        spec = importlib.util.spec_from_file_location("android_locale", SCRIPTS / "add_android_locale.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "values").mkdir()
            (root / "values-fr").mkdir()
            (root / "values/strings.xml").write_text('<resources><string name="new">New</string><string name="old">Old</string></resources>')
            path = root / "values-fr/strings.xml"
            path.write_text('<resources><string name="old">Ancien</string></resources>')
            module.ROOT = root
            with contextlib.redirect_stdout(io.StringIO()):
                module.apply("values-fr", {"old": "REPLACE", "new": 'L’app & "texte"'})
                first = path.read_bytes()
                module.apply("values-fr", {"old": "REPLACE", "new": 'L’app & "texte"'})
            self.assertEqual(first, path.read_bytes())
            values = {element.attrib["name"]: element.text for element in ET.parse(path).getroot()}
            self.assertEqual(values["old"], "Ancien")
            self.assertEqual(values["new"], 'L’app & \\"texte\\"')


class PluralCatalogTests(unittest.TestCase):
    """add_localization.py writes a plural entry in Xcode's own bytes, and reruns are no-ops."""

    CATALOG = (
        '{\n  "sourceLanguage" : "en",\n  "strings" : {\n'
        '    "Alpha" : {\n      "extractionState" : "manual",\n      "localizations" : {\n'
        '        "de" : {\n          "stringUnit" : {\n            "state" : "translated",\n'
        '            "value" : "Alpha"\n          }\n        }\n      }\n    },\n'
        '    "Camera" : {},\n'
        '    "Zulu" : {\n      "extractionState" : "manual",\n      "localizations" : {\n'
        '        "de" : {\n          "stringUnit" : {\n            "state" : "translated",\n'
        '            "value" : "Zulu"\n          }\n        }\n      }\n    }\n'
        '  },\n  "version" : "1.0"\n}'
    )

    EXPECTED = (
        '    "%lld words" : {\n'
        '      "extractionState" : "manual",\n'
        '      "localizations" : {\n'
        '        "en" : {\n'
        '          "variations" : {\n'
        '            "plural" : {\n'
        '              "one" : {\n'
        '                "stringUnit" : {\n'
        '                  "state" : "translated",\n'
        '                  "value" : "%lld word"\n'
        '                }\n'
        '              },\n'
        '              "other" : {\n'
        '                "stringUnit" : {\n'
        '                  "state" : "translated",\n'
        '                  "value" : "%lld words"\n'
        '                }\n'
        '              }\n'
        '            }\n'
        '          }\n'
        '        },\n'
        '        "ja" : {\n'
        '          "stringUnit" : {\n'
        '            "state" : "translated",\n'
        '            "value" : "%lld 語"\n'
        '          }\n'
        '        }\n'
        '      }\n'
        '    },\n'
    )

    def apply(self, catalog, batch):
        return subprocess.run([sys.executable, str(SCRIPTS / "add_localization.py"), str(batch),
                               "--catalog", str(catalog)], capture_output=True, text=True)

    def test_a_plural_entry_is_spliced_byte_exactly_and_a_rerun_is_a_no_op(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            catalog = root / "Localizable.xcstrings"
            catalog.write_text(self.CATALOG)
            batch = root / "batch.json"
            batch.write_text(json.dumps({"%lld words": {
                "en": {"one": "%lld word", "other": "%lld words"}, "ja": "%lld 語"}}, ensure_ascii=False))
            first = self.apply(catalog, batch)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            text = catalog.read_text()
            self.assertEqual(text, self.CATALOG.replace('    "Alpha"', self.EXPECTED + '    "Alpha"', 1))
            again = self.apply(catalog, batch)
            self.assertEqual(again.returncode, 0, again.stderr)
            self.assertEqual(text, catalog.read_text())

    def test_a_plural_with_an_unknown_category_is_refused(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            catalog = root / "Localizable.xcstrings"
            catalog.write_text(self.CATALOG)
            batch = root / "batch.json"
            batch.write_text(json.dumps({"%lld words": {"de": {"single": "x", "other": "y"}}}))
            self.assertNotEqual(self.apply(catalog, batch).returncode, 0)
            self.assertEqual(self.CATALOG, catalog.read_text())

    def test_an_empty_placeholder_entry_is_filled_in_place(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            catalog = root / "Localizable.xcstrings"
            catalog.write_text(self.CATALOG)
            batch = root / "batch.json"
            batch.write_text(json.dumps({"Camera": {"de": "Kamera"}}))
            result = self.apply(catalog, batch)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            data = json.loads(catalog.read_text())["strings"]
            self.assertEqual(data["Camera"]["localizations"]["de"]["stringUnit"]["value"], "Kamera")
            self.assertEqual(list(data), ["Alpha", "Camera", "Zulu"])
            self.assertNotIn('"Camera" : {},', catalog.read_text())


class PluralBatchValidationTests(BatchValidationTests):
    def test_accepts_plural_forms_with_matching_specifiers(self):
        result = self.check({"k": {"one": "%lld word", "other": "%lld words"}},
                            {"k": {"one": "%lld слово", "few": "%lld слова", "many": "%lld слов", "other": "%lld слова"}})
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_rejects_a_plural_form_that_lost_its_specifier(self):
        result = self.check({"k": {"one": "%lld word", "other": "%lld words"}},
                            {"k": {"one": "слово", "other": "%lld слова"}})
        self.assertNotEqual(result.returncode, 0, result.stdout)


if __name__ == "__main__":
    unittest.main()
