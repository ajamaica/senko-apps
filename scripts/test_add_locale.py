"""Behaviour of scripts/add_locale.py: python3 -m unittest discover -s scripts -p test_add_locale.py"""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "add_locale.py"


def unit(value, pad):
    return (f'{pad}"stringUnit" : {{\n'
            f'{pad}  "state" : "translated",\n'
            f'{pad}  "value" : {json.dumps(value, ensure_ascii=False)}\n'
            f'{pad}}}\n')


def entry(key, locales, last=False):
    """An entry the way Xcode writes it: ' : ' separators, two-space steps, sorted locales."""
    out = f'    {json.dumps(key)} : {{\n      "localizations" : {{\n'
    names = sorted(locales)
    for i, name in enumerate(names):
        out += f'        "{name}" : {{\n' + unit(locales[name], " " * 10)
        out += "        }" + ("," if i < len(names) - 1 else "") + "\n"
    return out + "      }\n    }" + ("" if last else ",") + "\n"


BARE = '    "Bare" : {\n      "extractionState" : "manual"\n    },\n'
CATALOG = ('{\n  "sourceLanguage" : "en",\n  "strings" : {\n'
           + BARE
           + entry("Close", {"en": "Close", "fr": "Fermer"})
           + entry("Open", {"de": "Öffnen", "en": "Open"})
           + entry("Save", {"en": "Save", "ja": "保存"}, last=True)
           + '  },\n  "version" : "1.0"\n}\n')


class AddLocaleTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        self.catalog = self.root / "Localizable.xcstrings"
        self.catalog.write_text(CATALOG, encoding="utf-8")

    def tearDown(self):
        self.dir.cleanup()

    def run_tool(self, locale, translations, *extra):
        batch = self.root / "batch.json"
        batch.write_text(json.dumps(translations, ensure_ascii=False), encoding="utf-8")
        return subprocess.run([sys.executable, str(SCRIPT), locale, str(batch),
                               "--catalog", str(self.catalog), *extra],
                              capture_output=True, text=True)

    def strings(self):
        return json.loads(self.catalog.read_text(encoding="utf-8"))["strings"]

    def test_adds_the_locale_in_sorted_position_and_leaves_other_entries_alone(self):
        result = self.run_tool("es", {"Close": "Cerrar", "Open": "Abrir"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        strings = self.strings()
        self.assertEqual(strings["Close"]["localizations"]["es"]["stringUnit"],
                         {"state": "translated", "value": "Cerrar"})
        self.assertEqual(list(strings["Close"]["localizations"]), ["en", "es", "fr"])
        self.assertEqual(list(strings["Open"]["localizations"]), ["de", "en", "es"])
        self.assertNotIn("es", strings["Save"]["localizations"])
        text = self.catalog.read_text(encoding="utf-8")
        self.assertIn(entry("Save", {"en": "Save", "ja": "保存"}, last=True), text)
        self.assertIn(BARE, text)
        self.assertIn(entry("Close", {"en": "Close", "es": "Cerrar", "fr": "Fermer"}), text)

    def test_a_rerun_with_the_same_batch_changes_nothing(self):
        self.assertEqual(self.run_tool("es", {"Close": "Cerrar"}).returncode, 0)
        once = self.catalog.read_bytes()
        again = self.run_tool("es", {"Close": "Cerrar"})
        self.assertEqual(again.returncode, 0, again.stdout)
        self.assertEqual(once, self.catalog.read_bytes())

    def test_dry_run_writes_nothing(self):
        result = self.run_tool("es", {"Close": "Cerrar"}, "--dry-run")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(CATALOG, self.catalog.read_text(encoding="utf-8"))

    def test_a_key_missing_from_the_catalog_is_refused_without_writing(self):
        result = self.run_tool("es", {"Close": "Cerrar", "Nope": "No"})
        self.assertEqual(result.returncode, 1)
        self.assertEqual(CATALOG, self.catalog.read_text(encoding="utf-8"))

    def test_existing_values_of_the_same_locale_are_kept(self):
        result = self.run_tool("fr", {"Close": "Clore", "Save": "Enregistrer"})
        self.assertEqual(result.returncode, 0, result.stdout)
        strings = self.strings()
        self.assertEqual(strings["Close"]["localizations"]["fr"]["stringUnit"]["value"], "Fermer")
        self.assertEqual(strings["Save"]["localizations"]["fr"]["stringUnit"]["value"], "Enregistrer")

    def test_a_localization_object_value_is_written_as_given(self):
        plural = {"variations": {"plural": {
            "one": {"stringUnit": {"state": "translated", "value": "%lld fichier"}},
            "other": {"stringUnit": {"state": "translated", "value": "%lld fichiers"}}}}}
        result = self.run_tool("es", {"Save": plural})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.strings()["Save"]["localizations"]["es"], plural)

    def test_an_entry_without_localizations_gets_one(self):
        result = self.run_tool("es", {"Bare": "Desnudo"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        bare = self.strings()["Bare"]
        self.assertEqual(bare["extractionState"], "manual")
        self.assertEqual(bare["localizations"]["es"]["stringUnit"]["value"], "Desnudo")
        self.assertEqual(list(self.strings()), ["Bare", "Close", "Open", "Save"])


if __name__ == "__main__":
    unittest.main()
