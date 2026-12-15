"""add_localization.py on a catalog mixing Xcode's layout with json.dump-style entries:
python3 -m unittest discover -s scripts -p test_add_localization_styles.py"""
import difflib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "add_localization.py"


def xcode_entry(key, value):
    return (f'    "{key}" : {{\n      "extractionState" : "manual",\n      "localizations" : {{\n'
            f'        "de" : {{\n          "stringUnit" : {{\n            "state" : "translated",\n'
            f'            "value" : "{value}"\n          }}\n        }}\n      }}\n    }}')


def dumped_entry(key, value):
    """How json.dump(indent=2) writes an entry pasted in at the top level."""
    return (f'  "{key}": {{\n    "extractionState": "manual",\n    "localizations": {{\n'
            f'      "de": {{\n        "stringUnit": {{\n          "state": "translated",\n'
            f'          "value": "{value}"\n        }}\n      }}\n    }}\n  }}')


CATALOG = ('{\n  "sourceLanguage" : "en",\n  "strings" : {\n'
           + ",\n".join([xcode_entry("Alpha", "Alpha"), dumped_entry("Mango", "Mango"),
                         xcode_entry("Peach", "Pfirsich"), dumped_entry("Plum", "Pflaume")])
           + '\n  },\n  "version" : "1.0"\n}\n')


class MixedStyleInsertionTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.catalog = Path(self.dir.name) / "Localizable.xcstrings"
        self.catalog.write_text(CATALOG, encoding="utf-8")
        self.batch = Path(self.dir.name) / "batch.json"
        # Kiwi sorts just before a dumped entry, Olive before an Xcode one, Quince last
        # (after a dumped entry).
        self.batch.write_text(json.dumps({"Kiwi": {"de": "Kiwi"}, "Olive": {"de": "Olive"},
                                          "Quince": {"de": "Quitte"}}))

    def tearDown(self):
        self.dir.cleanup()

    def run_tool(self):
        return subprocess.run([sys.executable, str(SCRIPT), str(self.batch), "--catalog", str(self.catalog)],
                              capture_output=True, text=True)

    def lines_starting(self, text, key):
        return [line for line in text.splitlines() if line.lstrip().startswith(f'"{key}"')]

    def test_insertions_never_change_an_existing_line(self):
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        text = self.catalog.read_text(encoding="utf-8")
        removed = [line for line in difflib.ndiff(CATALOG.splitlines(), text.splitlines())
                   if line.startswith("- ")]
        self.assertEqual(removed, [])
        self.assertEqual(list(json.loads(text)["strings"]),
                         ["Alpha", "Kiwi", "Mango", "Olive", "Peach", "Plum", "Quince"])

    def test_each_new_entry_copies_the_layout_of_its_neighbour(self):
        self.assertEqual(self.run_tool().returncode, 0)
        text = self.catalog.read_text(encoding="utf-8")
        self.assertEqual(self.lines_starting(text, "Kiwi"), ['  "Kiwi": {'])
        self.assertEqual(self.lines_starting(text, "Olive"), ['    "Olive" : {'])
        self.assertEqual(self.lines_starting(text, "Quince"), ['  "Quince": {'])
        self.assertIn('\n    "extractionState": "manual",\n    "localizations": {\n      "de": {', text)
        self.assertEqual(self.lines_starting(text, "Mango"), ['  "Mango": {'])

    def test_a_rerun_is_a_no_op(self):
        self.assertEqual(self.run_tool().returncode, 0)
        once = self.catalog.read_bytes()
        self.assertEqual(self.run_tool().returncode, 0)
        self.assertEqual(once, self.catalog.read_bytes())


if __name__ == "__main__":
    unittest.main()
