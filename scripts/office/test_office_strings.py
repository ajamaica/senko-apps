"""Tests for office_strings.py: python3 -m unittest scripts/office/test_office_strings.py"""
import json
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "office_strings.py"

IOS = ["ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
ANDROID = {"ar": "ar", "de": "de", "es": "es", "fil": "fil", "fr": "fr", "hi": "hi", "id": "in", "it": "it", "ja": "ja", "ko": "ko", "ms": "ms", "nl": "nl",
           "pl": "pl", "pt-BR": "pt-rBR", "ro": "ro", "ru": "ru", "th": "th", "tr": "tr", "uk": "uk", "vi": "vi", "zh-Hans": "zh",
           "zh-Hant": "zh-rTW"}
CATEGORIES = {
    **{loc: ["other"] for loc in ["ja", "ko", "zh-Hans", "zh-Hant", "th", "id", "ms", "vi"]},
    **{loc: ["one", "other"] for loc in ["de", "tr", "fil", "hi", "nl"]},
    **{loc: ["one", "many", "other"] for loc in ["fr", "es", "it", "pt-BR"]},
    "ro": ["one", "few", "other"],
    "ar": ["zero", "one", "two", "few", "many", "other"],
    **{loc: ["one", "few", "many", "other"] for loc in ["ru", "pl", "uk"]},
}


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def plural(forms):
    return {"variations": {"plural": {cat: unit(text) for cat, text in forms.items()}}}


class Fixture:
    """A minimal repo: one plain key, one plural key, one formatted key, on both platforms."""

    def __init__(self, root: Path):
        self.root = root
        self.catalog = {
            "Done": {loc: unit(f"Done-{loc}") for loc in IOS},
            "%lld words": {loc: plural({cat: f"%lld w-{loc}-{cat}" for cat in CATEGORIES[loc]}) for loc in IOS},
            "Remove %@": {loc: unit(f"Remove-{loc} %@") for loc in IOS},
        }
        self.catalog["%lld words"]["en"] = plural({"one": "%lld word", "other": "%lld words"})
        self.android = {
            "office_done": "Done",
            "office_words": {"one": "%1$d word", "other": "%1$d words"},
            "office_remove": "Remove %1$s",
        }
        self.translations = {loc: {
            "office_done": f"Done-{loc}",
            "office_words": {cat: f"%1$d w-{loc}-{cat}" for cat in CATEGORIES[loc]},
            "office_remove": f"Remove-{loc} %1$s",
        } for loc in IOS}
        self.swift = 'let label = AppLocalized("Done")\n'
        self.kotlin = 'Text(stringResource(R.string.office_done))\n'
        self.glossary = {"keep": ["Senko"], "terms": {"Done": {"de": "Done-de"}}}
        self.images = False
        # Keys of another source that must not join Office's list (an English-only source's keys would fail it).
        self.other_keys = set()

    def write(self):
        r = self.root
        (r / "scripts/office").mkdir(parents=True, exist_ok=True)
        (r / "scripts/office/ios-office-keys.json").write_text(json.dumps(
            sorted(key for key in self.catalog if (not self.images or key not in self.images_keys)
                   and key not in self.other_keys)))
        (r / "scripts/office/glossary.json").write_text(json.dumps(self.glossary))
        (r / "src/ios").mkdir(parents=True, exist_ok=True)
        strings = {key: {"extractionState": "manual", "localizations": locs} for key, locs in self.catalog.items()}
        (r / "src/ios/Localizable.xcstrings").write_text(json.dumps(
            {"sourceLanguage": "en", "strings": strings, "version": "1.0"}, ensure_ascii=False, indent=2))
        swift = r / "src/ios/Office/Editor/View.swift"
        swift.parent.mkdir(parents=True, exist_ok=True)
        swift.write_text(self.swift)
        kotlin = r / "src/android/app/src/main/java/com/usesenko/app/office/editor/View.kt"
        kotlin.parent.mkdir(parents=True, exist_ok=True)
        kotlin.write_text(self.kotlin)
        res = r / "src/android/app/src/main/res"
        self.write_android(res / "values", self.android)
        for loc, values in self.translations.items():
            self.write_android(res / f"values-{ANDROID[loc]}", values)
        if self.images:
            self.write_images()

    def enable_images(self):
        """The Photos (Images) source beside Office: one plain key, one formatted key, on both platforms."""
        self.images = True
        for key in ("Brush", "Layer %@"):
            self.catalog[key] = {loc: unit(f"{key}-{loc}") for loc in IOS}
        self.catalog["Layer %@"] = {loc: unit(f"Layer-{loc} %@") for loc in IOS}
        self.images_android = {"images_brush": "Brush", "images_layer": "Layer %1$s"}
        self.images_translations = {loc: {"images_brush": f"Brush-{loc}", "images_layer": f"Layer-{loc} %1$s"}
                                    for loc in IOS}
        self.images_keys = ["Brush", "Layer %@"]
        self.images_swift = 'Text("Brush")\nLabel("Layer \\(name)", systemImage: "square")\nText(LocalizedStringKey(tool.title))\n'
        self.images_kotlin = 'Text(stringResource(R.string.images_brush))\nIcon(Icons.Outlined.Add, stringResource(R.string.images_brush))\n'
        self.images_extra = {}

    def write_images(self):
        r = self.root
        (r / "scripts/office/ios-images-keys.json").write_text(json.dumps(self.images_keys))
        sources = {"src/ios/Images/UI/View.swift": self.images_swift,
                   "src/android/app/src/main/java/com/usesenko/app/images/ui/View.kt": self.images_kotlin, **self.images_extra}
        for relative, text in sources.items():
            (r / relative).parent.mkdir(parents=True, exist_ok=True)
            (r / relative).write_text(text)
        res = r / "src/android/app/src/main/res"
        self.write_android(res / "values", self.images_android, "images_strings.xml")
        for loc, values in self.images_translations.items():
            self.write_android(res / f"values-{ANDROID[loc]}", values, "images_strings.xml")

    @staticmethod
    def write_android(directory: Path, values, filename="strings_office.xml"):
        directory.mkdir(parents=True, exist_ok=True)
        lines = ['<?xml version="1.0" encoding="utf-8"?>', "<resources>"]
        for name, value in values.items():
            if isinstance(value, dict):
                lines.append(f'    <plurals name="{name}">')
                lines += [f'        <item quantity="{cat}">{text}</item>' for cat, text in value.items()]
                lines.append("    </plurals>")
            else:
                lines.append(f'    <string name="{name}">{value}</string>')
        lines.append("</resources>")
        (directory / filename).write_text("\n".join(lines) + "\n")


def run(root, *args):
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), *args], capture_output=True, text=True)


class CheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.fixture = Fixture(self.root)

    def tearDown(self):
        self.tmp.cleanup()

    def check(self):
        self.fixture.write()
        return run(self.root, "check")

    def assertFails(self, needle):
        result = self.check()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(needle, result.stdout)

    def test_a_clean_minimal_pair_passes(self):
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_missing_ios_locale_entry_fails(self):
        del self.fixture.catalog["Done"]["th"]
        self.assertFails("th")

    def test_a_missing_android_locale_entry_fails(self):
        del self.fixture.translations["ko"]["office_remove"]
        self.assertFails("office_remove")

    def test_a_russian_plural_without_few_fails(self):
        del self.fixture.catalog["%lld words"]["ru"]["variations"]["plural"]["few"]
        self.assertFails("few")

    def test_an_android_russian_plural_without_few_fails(self):
        del self.fixture.translations["ru"]["office_words"]["few"]
        self.assertFails("few")

    def test_arabic_one_and_two_may_spell_the_count(self):
        # Arabic "one"/"two"/"zero" name a single number, so they may be words ("ملف واحد", "ملفان").
        plural = self.fixture.catalog["%lld words"]["ar"]["variations"]["plural"]
        plural["one"]["stringUnit"]["value"] = "كلمة واحدة"
        plural["two"]["stringUnit"]["value"] = "كلمتان"
        self.fixture.translations["ar"]["office_words"]["one"] = "كلمة واحدة"
        self.fixture.translations["ar"]["office_words"]["two"] = "كلمتان"
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_arabic_few_must_keep_the_count(self):
        plural = self.fixture.catalog["%lld words"]["ar"]["variations"]["plural"]
        plural["few"]["stringUnit"]["value"] = "كلمات"
        self.assertFails("few")

    def test_a_numbered_specifier_turned_unnumbered_fails(self):
        self.fixture.translations["fr"]["office_remove"] = "Remove-fr %s"
        self.assertFails("office_remove")

    def test_a_lost_ios_specifier_fails(self):
        self.fixture.catalog["Remove %@"]["de"] = unit("Entfernen")
        self.assertFails("Remove %@")

    def test_an_android_value_that_differs_from_ios_fails(self):
        self.fixture.translations["ja"]["office_done"] = "Something else"
        self.assertFails("parity")

    def test_a_stray_swift_accessibility_label_fails(self):
        self.fixture.swift += 'button.accessibilityLabel = "Bold"\n'
        self.assertFails("View.swift:2")

    def test_a_stray_kotlin_content_description_fails(self):
        self.fixture.kotlin += 'Icon(icon, contentDescription = "Document")\n'
        self.assertFails("View.kt:2")

    def test_a_literal_marked_l10n_ok_passes(self):
        self.fixture.swift += 'button.accessibilityLabel = "Aa" // l10n-ok: a glyph, not a word\n'
        self.fixture.kotlin += 'Text("Aa") // l10n-ok: a glyph\n'
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_glossary_term_translated_otherwise_fails(self):
        self.fixture.glossary["terms"]["Done"]["de"] = "Fertig"
        self.assertFails("glossary")

    def test_a_product_name_must_survive_translation(self):
        self.fixture.catalog["Draft with Senko"] = {loc: unit(f"Draft-{loc} Senko") for loc in IOS}
        self.fixture.catalog["Draft with Senko"]["de"] = unit("Entwerfen")
        self.assertFails("Senko")

    def test_a_context_key_needs_its_english_without_the_suffix(self):
        self.fixture.catalog["Home (Format tab)"] = {loc: unit(f"Home-{loc}") for loc in IOS}
        self.assertFails("Home (Format tab)")

    def test_a_context_key_with_its_english_passes(self):
        self.fixture.catalog["Home (Format tab)"] = {loc: unit(f"Home-{loc}") for loc in IOS}
        self.fixture.catalog["Home (Format tab)"]["en"] = unit("Home")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_warning_summary_with_parentheses_is_no_context_key(self):
        summary = "Formulas (saved as their values)"
        self.fixture.catalog[summary] = {loc: unit(f"Formulas-{loc}") for loc in IOS}
        warnings = self.fixture.root / "src/shared/sheets/warnings.md"
        warnings.parent.mkdir(parents=True, exist_ok=True)
        warnings.write_text(f"| `csv_formulas_as_values` | changed | {summary} | Formulas are saved as values. |\n")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_plural_category_a_locale_does_not_use_fails(self):
        self.fixture.catalog["%lld words"]["ja"]["variations"]["plural"]["one"] = unit("%lld w")
        self.assertFails("ja")


class ImagesCheckTests(unittest.TestCase):
    """`check` covers the Images source beside Office: a missing locale in either fails it."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.fixture = Fixture(self.root)
        self.fixture.enable_images()

    def tearDown(self):
        self.tmp.cleanup()

    def assertFails(self, needle):
        self.fixture.write()
        result = run(self.root, "check")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(needle, result.stdout)
        self.assertIn("[images]", result.stdout)

    def test_a_clean_images_source_passes(self):
        self.fixture.write()
        result = run(self.root, "check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("[images] 2 iOS keys, 2 Android strings", result.stdout)

    def test_an_images_source_is_skipped_without_its_key_list(self):
        self.fixture.images = False
        self.fixture.write()
        result = run(self.root, "check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("[images]", result.stdout)

    def test_a_missing_ios_locale_for_an_images_key_fails(self):
        del self.fixture.catalog["Brush"]["ja"]
        self.assertFails("iOS 'Brush' [ja]: missing")

    def test_an_images_key_missing_from_the_catalog_fails(self):
        del self.fixture.catalog["Layer %@"]
        self.assertFails("iOS 'Layer %@': not in the catalog")

    def test_a_missing_android_images_locale_fails(self):
        del self.fixture.images_translations["ko"]["images_brush"]
        self.assertFails("Android images_brush [values-ko]: missing")

    def test_an_android_images_file_that_is_absent_fails(self):
        self.fixture.write()
        (self.root / "src/android/app/src/main/res/values-th/images_strings.xml").unlink()
        result = run(self.root, "check")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Android images_brush [values-th]: missing", result.stdout)

    def test_a_lost_specifier_in_an_images_string_fails(self):
        self.fixture.images_translations["de"]["images_layer"] = "Ebene"
        self.assertFails("images_layer")

    def test_an_images_android_value_that_differs_from_ios_fails(self):
        self.fixture.images_translations["fr"]["images_brush"] = "Something else"
        self.assertFails("parity")

    def test_the_glossary_applies_to_images_strings(self):
        self.fixture.glossary["terms"]["Brush"] = {"de": "Pinsel"}
        self.assertFails("glossary")


    def test_a_swift_literal_that_is_no_catalog_key_fails(self):
        self.fixture.images_swift += 'Button("Zoom wherever", systemImage: "plus") {}\n'
        self.assertFails("'Zoom wherever' is not a catalog key")

    def test_an_interpolated_swift_literal_matches_its_specifier_key(self):
        self.fixture.images_swift += 'Text("Layer \\(layer.name)")\n'
        self.fixture.write()
        result = run(self.root, "check")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_string_title_shown_as_is_fails(self):
        self.fixture.images_swift += 'Text(tool.title).font(.caption2)\n'
        self.assertFails("a String title shown as is")

    def test_kotlin_text_and_icon_literals_fail(self):
        self.fixture.images_kotlin += 'Text("Dismiss")\n'
        self.assertFails("View.kt:3")
        self.fixture.images_kotlin = 'Icon(Icons.Outlined.Remove, "Zoom out")\n'
        self.assertFails("View.kt:1")

    def test_kotlin_model_error_literal_fails(self):
        self.fixture.images_kotlin += 'model.error("No app can share this image.")\n'
        self.assertFails("stray literals: 1 problem")

    def test_unit_suffixes_and_marked_lines_pass(self):
        self.fixture.images_kotlin += 'suffix = { Text("px") }\nText("Debug") // l10n-ok: debug only\n'
        self.fixture.images_swift += 'Text("px")\n'
        self.fixture.write()
        result = run(self.root, "check")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_allow_listed_library_literals_pass(self):
        self.fixture.images_extra["src/android/app/src/main/java/com/usesenko/app/images/ui/ImagesScreen.kt"] = (
            'Text("No Images Yet")\n')
        self.fixture.write()
        result = run(self.root, "check")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.fixture.images_extra["src/android/app/src/main/java/com/usesenko/app/images/ui/ImagesScreen.kt"] = (
            'Text("Zoom in")\n')
        self.assertFails("ImagesScreen.kt:1")


class ImagesCommandTests(unittest.TestCase):
    def test_android_apply_writes_images_strings_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {"images_b": "B", "images_n": "N %1$d"}, "images_strings.xml")
            batch = root / "fr.json"
            batch.write_text(json.dumps({"images_n": "Né %1$d", "images_b": "L'image"}))
            result = run(root, "--source", "images", "android-apply", "values-fr", str(batch))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            path = res / "values-fr/images_strings.xml"
            self.assertFalse((res / "values-fr/strings_office.xml").exists())
            self.assertIn("Senko Images", path.read_text())
            self.assertIn("L\\'image", path.read_text())
            self.assertEqual([e.get("name") for e in ET.parse(path).getroot()], ["images_b", "images_n"])

    def test_a_literal_percent_without_arguments_is_marked_not_formatted(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {"images_w": "Width (%)", "images_p": "%1$d%%"}, "images_strings.xml")
            batch = root / "de.json"
            batch.write_text(json.dumps({"images_w": "Breite (%)", "images_p": "%1$d %%"}))
            result = run(root, "--source", "images", "android-apply", "values-de", str(batch))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            text = (res / "values-de/images_strings.xml").read_text()
            self.assertIn('<string name="images_w" formatted="false">Breite (%)</string>', text)
            self.assertIn('<string name="images_p">%1$d %%</string>', text)

    def test_ios_keys_collects_the_images_sources_and_the_shared_ui_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            derived = root / "derived"
            derived.mkdir()
            images = root / "src/ios/Images/UI/View.swift"
            images.parent.mkdir(parents=True)
            images.write_text("")
            office = root / "src/ios/Office/View.swift"
            office.parent.mkdir(parents=True)
            office.write_text("")
            for name, source, key in (("a", images, "Brush size"), ("b", office, "Office only")):
                (derived / f"{name}.stringsdata").write_text(json.dumps(
                    {"source": str(source), "tables": {"Localizable": [{"key": key}]}}))
            ui = root / "src/shared/images/ui"
            ui.mkdir(parents=True)
            (root / "scripts/office").mkdir(parents=True)
            (ui / "tools.json").write_text(json.dumps({"tools": [{"label": "Transform"}]}))
            (ui / "blend-modes.json").write_text(json.dumps({"modes": [{"title": "Normal"}, {"title": "Multiply"}]}))
            (ui / "command-labels.json").write_text(json.dumps({"commands": {
                "image.x": {"title": "Levels", "params": {"in": {"label": "Input black"}, "l": {"label": "Light"}}}}}))
            (ui / "history-labels.json").write_text(json.dumps({"labels": {
                "Senko Edit": {"title": "Senko edit", "senko": True},
                "Brightness/Contrast": {"title": "Brightness and contrast", "senko": False}}}))
            (root / "src/shared/images/shortcuts").mkdir(parents=True)
            (root / "src/shared/images/shortcuts/cases.json").write_text(json.dumps({"shortcuts": [
                {"id": "select.deselect", "title": "Deselect"}, {"id": "zoom.actual", "title": "Actual size"}]}))
            result = run(root, "--source", "images", "ios-keys", str(derived))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            keys = json.loads((root / "scripts/office/ios-images-keys.json").read_text())
            self.assertIn("Brush size", keys)
            self.assertNotIn("Office only", keys)
            self.assertEqual({"Transform", "Multiply", "Normal (blend mode)", "Levels", "Input black"} - set(keys), set())
            self.assertNotIn("Normal", keys)
            self.assertIn("Light (light source)", keys)
            self.assertNotIn("Light", keys)
            self.assertIn("Flip Horizontal", keys)
            # History rows look their titles up by name; the engine's labels are never keys.
            self.assertEqual({"Senko edit", "Brightness and contrast"} - set(keys), set())
            self.assertNotIn("Senko Edit", keys)
            self.assertNotIn("Brightness/Contrast", keys)
            # Key commands localize their discoverability titles by name.
            self.assertEqual({"Deselect", "Actual size"} - set(keys), set())


class SourceFixture:
    """A second source beside the Office fixture (editor kit or Videos): one plain key, one formatted key, on both
    platforms, with its Swift and Kotlin files."""

    def __init__(self, fixture: Fixture, keys_file, xml, swift_path, kotlin_path, prefix):
        self.fixture, self.keys_file, self.xml = fixture, keys_file, xml
        self.swift_path, self.kotlin_path, self.prefix = swift_path, kotlin_path, prefix
        for key in ("Trim", "Clip %@"):
            fixture.catalog[key] = {loc: unit(f"{key.split()[0]}-{loc}" + (" %@" if "%@" in key else "")) for loc in IOS}
        self.keys = ["Trim", "Clip %@"]
        self.android = {f"{prefix}_trim": "Trim", f"{prefix}_clip": "Clip %1$s"}
        self.translations = {loc: {f"{prefix}_trim": f"Trim-{loc}", f"{prefix}_clip": f"Clip-{loc} %1$s"} for loc in IOS}
        self.swift = 'Text("Trim")\nLabel("Clip \\(name)", systemImage: "film")\n'
        self.kotlin = f'Text(stringResource(R.string.{prefix}_trim))\n'

    def write(self):
        r = self.fixture.root
        (r / self.keys_file).write_text(json.dumps(self.keys))
        for relative, text in ((self.swift_path, self.swift), (self.kotlin_path, self.kotlin)):
            (r / relative).parent.mkdir(parents=True, exist_ok=True)
            (r / relative).write_text(text)
        res = r / "src/android/app/src/main/res"
        Fixture.write_android(res / "values", self.android, self.xml)
        for loc, values in self.translations.items():
            Fixture.write_android(res / f"values-{ANDROID[loc]}", values, self.xml)


class SourceCheckBase(unittest.TestCase):
    label = ""

    def make(self, fixture):
        raise NotImplementedError

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.fixture = Fixture(self.root)
        self.source = self.make(self.fixture)

    def tearDown(self):
        self.tmp.cleanup()

    def run_check(self):
        self.fixture.write()
        self.source.write()
        return run(self.root, "check")

    def assertPasses(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def assertFails(self, needle):
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(needle, result.stdout)
        self.assertIn(self.label, result.stdout)


class EditorCheckTests(SourceCheckBase):
    """The shared editor kit (src/ios/Views/EditorKit, ui/editor) is checked like Images."""
    label = "[editor]"

    def make(self, fixture):
        return SourceFixture(fixture, "scripts/office/ios-editor-keys.json", "strings_editor.xml",
                             "src/ios/Views/EditorKit/View.swift",
                             "src/android/app/src/main/java/com/usesenko/app/ui/editor/View.kt", "editor")

    def test_a_clean_editor_source_passes(self):
        self.assertIn("[editor] 2 iOS keys, 2 Android strings", self.assertPasses().stdout)

    def test_a_missing_editor_locale_fails(self):
        del self.source.translations["pl"]["editor_trim"]
        self.assertFails("Android editor_trim [values-pl]: missing")

    def test_an_editor_swift_literal_that_is_no_catalog_key_fails(self):
        self.source.swift += 'Button("Zoom wherever", systemImage: "plus") {}\n'
        self.assertFails("'Zoom wherever' is not a catalog key")

    def test_an_editor_kotlin_literal_fails(self):
        self.source.kotlin += 'EditorTextAction("Dismiss", icon, {})\n'
        self.assertFails("View.kt:2")


class VideosCheckTests(SourceCheckBase):
    """Videos: every English-looking literal in src/ios/Videos and videos/*.kt is a catalog key or a resource."""
    label = "[videos]"

    def make(self, fixture):
        return SourceFixture(fixture, "scripts/office/ios-videos-keys.json", "strings_videos.xml",
                             "src/ios/Videos/UI/View.swift",
                             "src/android/app/src/main/java/com/usesenko/app/videos/View.kt", "videos")

    def test_a_clean_videos_source_passes(self):
        self.assertIn("[videos] 2 iOS keys, 2 Android strings", self.assertPasses().stdout)

    def test_a_missing_ios_videos_locale_fails(self):
        del self.fixture.catalog["Trim"]["tr"]
        self.assertFails("iOS 'Trim' [tr]: missing")

    def test_a_swift_literal_in_videos_ui_that_is_no_catalog_key_fails(self):
        self.source.swift += 'Text("Nudge one frame")\n'
        self.assertFails("View.swift:3: 'Nudge one frame' is not a catalog key")

    def test_a_swift_string_literal_anywhere_in_videos_core_is_checked(self):
        self.source.swift_path = "src/ios/Videos/Core/Worker.swift"
        self.source.swift += 'throw Failure(message: "Open a video project first.")\n'
        self.assertFails("Worker.swift:3")

    def test_an_interpolation_with_nested_quotes_matches_its_key(self):
        self.source.swift += 'Button("Clip \\(media["name"].text)", systemImage: "link") {}\n'
        self.assertPasses()

    def test_a_kotlin_literal_in_videos_fails(self):
        self.source.kotlin += 'VideoFormSection(header = "Effects and color") {}\n'
        self.assertFails("View.kt:2: 'Effects and color' is not a string resource")

    def test_a_kotlin_template_literal_fails(self):
        self.source.kotlin += 'contentDescription = "Frame $playhead of $total"\n'
        self.assertFails("View.kt:2")

    def test_l10n_ok_and_identifiers_pass(self):
        self.source.swift += ('let name = "Transport fixture" // l10n-ok: a test fixture\n'
                              'model.run("effects.setParam", ["keyframe": .bool(true)])\n')
        self.source.kotlin += ('val name = "Transport fixture" // l10n-ok: a test fixture\n'
                               'JSONObject().put("durationFrames", 1).put("op", "renderInfo")\n'
                               'Log.d(TAG, "Native encoding started")\n')
        self.assertPasses()

    def test_home_strings_are_exempt_from_parity(self):
        self.source.android["home_videos_subtitle"] = "Trim"
        for loc in IOS:
            self.source.translations[loc]["home_videos_subtitle"] = f"Home-{loc}"
        self.assertPasses()


    def test_a_plain_context_word_fails(self):
        self.fixture.catalog["Split"] = {loc: unit(f"Split-{loc}") for loc in IOS}
        self.source.keys.append("Split")
        self.assertFails("iOS 'Split': Videos looks this word up as 'Split (clip)'")

    def test_a_new_effect_string_missing_on_ios_fails_without_an_ios_build(self):
        # A refreshed effects.json: `check` takes its keys at once, no `ios-keys` run (which needs an iOS build).
        ui = self.root / "src/shared/videos/ui"
        ui.mkdir(parents=True)
        (ui / "effects.json").write_text(json.dumps({"effects": [{"id": "glow", "name": "Glow", "params": []}]}))
        self.assertFails("iOS 'Glow': not in the catalog")

    def test_history_labels_are_checked_at_once_and_their_table_is_no_stray_literal(self):
        # Like the effect catalog: `check` takes the History strings without an `ios-keys` run, under their context keys.
        ui = self.root / "src/shared/videos/ui"
        ui.mkdir(parents=True)
        (ui / "history-labels.json").write_text(json.dumps({"labels": {"Add Edit": "Split clip now", "Link": "Link"},
                                                            "patterns": [{"prefix": "Apply ", "format": "Apply %@", "effect": True}]}))
        self.source.swift_path = "src/ios/Videos/UI/VideoHistoryLabelTable.swift"
        self.source.swift += '"Add Edit": "Split clip now",\n'
        self.assertFails("iOS 'Split clip now': not in the catalog")
        self.assertFails("iOS 'Apply %@': not in the catalog")
        self.assertFails("iOS 'Link (clips)': not in the catalog")
        self.fixture.catalog["Split clip now"] = {loc: unit(f"Split-{loc}") for loc in IOS}
        self.fixture.catalog["Apply %@"] = {loc: unit(f"Apply-{loc} %@") for loc in IOS}
        self.fixture.catalog["Link (clips)"] = {"en": unit("Link"), **{loc: unit(f"Link-{loc}") for loc in IOS}}
        self.assertPasses()

    def test_shortcut_titles_are_checked_at_once(self):
        ui = self.root / "src/shared/videos/ui"
        ui.mkdir(parents=True)
        (ui / "shortcuts.json").write_text(json.dumps({"shortcuts": [{"id": "stepBackJ", "keys": ["j"], "editing": False,
                                                                      "repeats": True, "title": "Step back"}]}))
        self.assertFails("iOS 'Step back': not in the catalog")
        self.fixture.catalog["Step back"] = {loc: unit(f"Back-{loc}") for loc in IOS}
        self.assertPasses()

    def test_a_transition_folder_needs_its_context_key_and_android_string(self):
        ui = self.root / "src/shared/videos/ui"
        ui.mkdir(parents=True)
        (ui / "transition-icons.json").write_text(json.dumps({"folders": [{"folder": "Smart Tools"}]}))
        self.assertFails("iOS 'Smart Tools (transition folder)': not in the catalog")
        self.assertFails("Android videos_folder_smart_tools must read 'Smart Tools'")
        self.assertFails("VideoTransitionPanel.kt must map it to R.string.videos_folder_smart_tools")
        self.fixture.catalog["Smart Tools (transition folder)"] = {
            "en": unit("Smart Tools"), **{loc: unit(f"Smart-{loc}") for loc in IOS}}
        self.source.android["videos_folder_smart_tools"] = "Smart Tools"
        for loc in IOS:
            self.source.translations[loc]["videos_folder_smart_tools"] = f"Smart-{loc}"
        panel = self.root / "src/android/app/src/main/java/com/usesenko/app/videos/VideoTransitionPanel.kt"
        panel.parent.mkdir(parents=True, exist_ok=True)
        panel.write_text('"Smart Tools" to R.string.videos_folder_smart_tools, // l10n-ok: a folder id\n')
        self.assertPasses()
        # The context key's en value must be the plain folder name, not the key with its suffix.
        self.fixture.catalog["Smart Tools (transition folder)"]["en"] = unit("Smart Tools (transition folder)")
        self.assertFails("a context key needs its English without the suffix ('Smart Tools')")


class CodeCheckTests(SourceCheckBase):
    """Senko Code (src/ios/Code, code/*.kt): every locale is required (Phase 2 Task 12), its glossary keeps "Code" and
    "Git" as they are, and its sources never use `sparkles` / `AutoAwesome` (Senko features use the ember Senko mark).
    `localesRequired: False` still turns missing locales into a count owed, for a source that is English only."""
    label = "[code]"

    def make(self, fixture):
        return SourceFixture(fixture, "scripts/office/ios-code-keys.json", "code_strings.xml",
                             "src/ios/Code/UI/View.swift",
                             "src/android/app/src/main/java/com/usesenko/app/code/ui/View.kt", "code")

    def run_in_process(self, required):
        """`check` with the code source's switch set, in this process (the switch is a constant of the script)."""
        sys.path.insert(0, str(HERE))
        import contextlib
        import io
        import office_strings as o
        self.fixture.write()
        self.source.write()
        out = io.StringIO()
        with mock.patch.dict(o.SOURCES["code"], {"localesRequired": required}), contextlib.redirect_stdout(out):
            code = o.check(o.Paths(self.root.resolve()))
        return code, out.getvalue()

    def test_a_clean_code_source_passes(self):
        self.assertIn("[code] 2 iOS keys, 2 Android strings", self.assertPasses().stdout)

    def test_a_missing_code_locale_fails(self):
        del self.source.translations["de"]["code_trim"]
        self.assertFails("Android code_trim [values-de]: missing")
        del self.fixture.catalog["Trim"]["ja"]
        self.assertFails("iOS 'Trim' [ja]: missing")

    def test_locales_not_required_are_owed_instead(self):
        # An English-only source: no locale in the catalog, no values-xx file.
        for key in self.source.keys:
            self.fixture.catalog[key] = {}
        self.fixture.other_keys.update(self.source.keys)
        self.source.translations = {}
        code, out = self.run_in_process(required=False)
        self.assertEqual(code, 0, out)
        self.assertIn("[code] translations not required yet", out)
        code, out = self.run_in_process(required=True)
        self.assertNotEqual(code, 0, out)
        self.assertIn("iOS 'Trim' [de]: missing", out)
        self.assertIn("Android code_trim [values-de]: missing", out)

    def test_a_code_key_missing_from_the_catalog_still_fails(self):
        del self.fixture.catalog["Trim"]
        self.assertFails("iOS 'Trim': not in the catalog")

    def test_a_code_swift_literal_that_is_no_catalog_key_fails(self):
        self.source.swift += 'Button("Zoom wherever", systemImage: "plus") {}\n'
        self.assertFails("'Zoom wherever' is not a catalog key")

    def test_a_code_kotlin_literal_fails(self):
        self.source.kotlin += 'Text("Dismiss")\n'
        self.assertFails("View.kt:2")

    def test_no_sparkles_symbol_in_code(self):
        # Senko's own features use the ember Senko mark: a sparkles symbol anywhere in Code's sources fails.
        self.source.swift += 'Image(systemName: "sparkles")\n'
        self.assertFails("View.swift:3: sparkles")
        self.source.swift = 'Text("Trim")\n'
        self.source.kotlin += 'Icon(Icons.Outlined.AutoAwesome, null)\n'
        self.assertFails("View.kt:2: AutoAwesome")

    def test_code_glossary_keeps_code_and_git(self):
        # "Code" (the app) and "Git" stay as they are in Code's strings; "Code actions" is the editor feature, translated.
        self.fixture.glossary["sourceKeep"] = {"code": {"keep": ["Code", "Git"], "except": ["Code actions"]}}
        self.fixture.catalog["Code opens text files only."] = {loc: unit(f"Code-{loc}") for loc in IOS}
        self.fixture.catalog["Code actions"] = {loc: unit(f"actions-{loc}") for loc in IOS}
        self.source.keys += ["Code opens text files only.", "Code actions"]
        self.assertPasses()
        self.fixture.catalog["Code opens text files only."]["ja"] = unit("コードはテキストのみ")
        self.assertFails("glossary iOS 'Code opens text files only.' [ja]: keeps 'Code' as is")


class VideosContextKeysTests(unittest.TestCase):
    """The Swift mirrors (VideoTools.swift) of the Python context maps, and the effect roles."""
    SWIFT = HERE.parents[1] / "src/ios/Videos/UI/VideoTools.swift"

    @classmethod
    def swift_map(cls, name):
        text = cls.SWIFT.read_text(encoding="utf-8")
        body = re.search(r"let " + name + r": \[String: String\] = \[(.*?)\n\]", text, re.S).group(1)
        return dict(re.findall(r'"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)"', body))

    def test_swift_maps_match_python(self):
        sys.path.insert(0, str(HERE))
        import office_strings as o
        self.assertEqual(self.swift_map("videoContextKeys"), o.VIDEOS_CONTEXT_KEYS)
        self.assertEqual(self.swift_map("videoEffectNameKeys"), o.VIDEOS_EFFECT_NAME_KEYS)
        self.assertEqual(self.swift_map("videoEffectLabelKeys"), o.VIDEOS_EFFECT_LABEL_KEYS)
        self.assertEqual(self.swift_map("videoEffectOptionKeys"), o.VIDEOS_EFFECT_OPTION_KEYS)

    def test_swift_history_context_keys_match_python(self):
        sys.path.insert(0, str(HERE))
        import office_strings as o
        text = (HERE.parents[1] / "src/ios/Videos/UI/VideoHistory.swift").read_text(encoding="utf-8")
        body = re.search(r"let videoHistoryContextKeys: \[String: String\] = \[(.*?)\n\]", text, re.S).group(1)
        self.assertEqual(dict(re.findall(r'"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)"', body)), o.VIDEOS_HISTORY_CONTEXT_KEYS)
        # A History string looks up its own key first, then the Videos one, then its English.
        self.assertEqual(o.videos_history_key("Slide"), "Slide (edit)")
        self.assertEqual(o.videos_history_key("Split"), "Split (clip)")
        self.assertEqual(o.videos_history_key("Ripple delete"), "Ripple delete")

    def test_effect_roles(self):
        sys.path.insert(0, str(HERE))
        import office_strings as o
        # The border effect is a frame (Rahmen), not a video frame.
        self.assertEqual(o.videos_effect_key("Frame", "name"), "Frame (border)")
        self.assertEqual(o.videos_effect_key("Center", "label"), "Center (point)")
        self.assertEqual(o.videos_effect_key("Center", "option"), "Center (alignment)")
        self.assertEqual(o.videos_effect_key("Mix", "label"), "Mix (wet/dry)")
        self.assertEqual(o.videos_effect_key("Temperature", "label"), "Temperature (color)")
        self.assertEqual(o.videos_effect_key("Gaussian blur", "name"), "Gaussian blur")

    def test_resource_names_do_not_depend_on_order(self):
        sys.path.insert(0, str(HERE))
        import office_strings as o
        keys = ["DeNoise", "Glow", "Denoise"]
        self.assertEqual(o.videos_effect_names(keys), o.videos_effect_names(list(reversed(keys))))
        names = o.videos_effect_names(keys)
        self.assertEqual(names["Glow"], "videos_fx_glow")
        self.assertNotEqual(names["DeNoise"], names["Denoise"])


class VideosCommandTests(unittest.TestCase):
    def write_ui(self, root):
        ui = root / "src/shared/videos/ui"
        ui.mkdir(parents=True)
        (ui / "command-labels.json").write_text(json.dumps({"commands": {"masks.set": {"title": "Mask controls", "params": {
            "mode": {"label": "Mode", "choices": {"none": "None", "add": "Add"}}}}}}))
        (ui / "effects.json").write_text(json.dumps({"effects": [
            {"id": "deesser", "name": "DeEsser", "params": [{"id": "f", "label": "Center Frequency"}]},
            {"id": "eq", "name": "Graphic Equalizer (10 Bands)", "params": [
                {"id": "b1", "label": "31.5 Hz"}, {"id": "q", "label": "Q"},
                {"id": "s", "label": "Slope", "options": ["12 dB/oct", "Steep Curve"]}]}]}))
        # `senko`: the steps whose rows show the Senko mark (V5); every reader takes the extra key.
        (ui / "history-labels.json").write_text(json.dumps({"labels": {"Ripple Delete": "Ripple delete"},
                                                            "patterns": [{"prefix": "Apply ", "format": "Apply %@", "effect": True}],
                                                            "senko": ["Ripple Delete"]}))
        (ui / "shortcuts.json").write_text(json.dumps({"shortcuts": [{"id": "markIn", "keys": ["i"], "editing": True, "repeats": False,
                                                                      "title": "Mark in"}]}))
        (root / "scripts/office").mkdir(parents=True)

    def test_ios_keys_collects_videos_sources_command_labels_and_the_effect_catalog(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.write_ui(root)
            derived = root / "derived"
            derived.mkdir()
            videos = root / "src/ios/Videos/UI/View.swift"
            videos.parent.mkdir(parents=True)
            videos.write_text("")
            (derived / "a.stringsdata").write_text(json.dumps({"source": str(videos), "tables": {"Localizable": [{"key": "Nudge one frame"}]}}))
            result = run(root, "--source", "videos", "ios-keys", str(derived))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            keys = set(json.loads((root / "scripts/office/ios-videos-keys.json").read_text()))
            self.assertEqual({"Nudge one frame", "Mask controls", "Mode", "None", "Add", "DeEsser", "Center frequency",
                              "Graphic equalizer (10 bands)", "Slope", "Steep curve", "Ripple delete", "Apply %@",
                              "Mark in"} - keys, set())
            # Units and abbreviations read the same everywhere: no keys.
            self.assertEqual(keys & {"31.5 Hz", "Q", "12 dB/oct"}, set())

    def test_android_effects_writes_resources_and_the_kotlin_table(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.write_ui(root)
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {"videos_trim": "Trim"}, "strings_videos.xml")
            for _ in range(2):   # idempotent
                result = run(root, "android-effects")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            xml = (res / "values/strings_videos.xml").read_text()
            self.assertEqual(xml.count("videos_fx_deesser"), 1)
            self.assertIn('<string name="videos_fx_graphic_equalizer_10_bands">Graphic equalizer (10 bands)</string>', xml)
            self.assertIn('<string name="videos_trim">Trim</string>', xml)
            kotlin = (root / "src/android/app/src/main/java/com/usesenko/app/videos/VideoEffectStrings.kt").read_text()
            self.assertIn('"Steep curve" to R.string.videos_fx_steep_curve,', kotlin)

    def test_android_history_reuses_only_pinned_strings_and_writes_the_rest_into_the_videos_source(self):
        sys.path.insert(0, str(HERE))
        import office_strings as o
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.write_ui(root)
            (root / "src/shared/videos/ui/history-labels.json").write_text(json.dumps({
                "labels": {"Add Edit": "Split", "Ripple Delete": "Ripple delete", "Razor": "Split", "Slide": "Slide"},
                "patterns": [{"prefix": "Apply ", "format": "Apply %@", "effect": True},
                             {"prefix": "Import ", "format": "Import %@", "effect": False}],
                "senko": ["Ripple Delete"]}))
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {"videos_folder_slide": "Slide", "videos_tool_split": "Split"},
                                  "strings_videos.xml")
            (res / "values/strings_videos_history.xml").write_text("<resources/>\n")
            (root / "src/android/app/src/main/java/com/usesenko/app/videos").mkdir(parents=True)
            with mock.patch.dict(o.VIDEOS_HISTORY_REUSE, {"Split": "videos_tool_split", "Slide": None}, clear=True):
                for _ in range(2):   # idempotent
                    o.android_history(o.Paths(root, "videos"))
            xml = (res / "values/strings_videos.xml").read_text()
            self.assertEqual(xml.count(o.VIDEOS_HISTORY_BEGIN), 1)
            self.assertIn('<string name="videos_history_opened">Opened</string>', xml)
            self.assertIn('<string name="videos_history_ripple_delete">Ripple delete</string>', xml)
            self.assertIn('<string name="videos_history_fmt_apply">Apply %1$s</string>', xml)
            # Slide is pinned to a string of its own: the transition folder's word is not the edit's.
            self.assertIn('<string name="videos_history_slide">Slide</string>', xml)
            self.assertIn('<string name="videos_folder_slide">Slide</string>', xml)
            self.assertNotIn(">Split<", xml.split(o.VIDEOS_HISTORY_BEGIN)[1])
            # The English-only file of Tasks 6-13 is gone: every string is in the `videos` source, which `check` covers.
            self.assertFalse((res / "values/strings_videos_history.xml").exists())
            kotlin = (root / "src/android/app/src/main/java/com/usesenko/app/videos/VideoHistoryLabelTable.kt").read_text()
            self.assertIn('"Add Edit" to "Split",', kotlin)
            self.assertIn('"Split" to R.string.videos_tool_split,', kotlin)
            self.assertIn('"Slide" to R.string.videos_history_slide,', kotlin)
            self.assertIn('"Apply %@" to R.string.videos_history_fmt_apply,', kotlin)
            self.assertIn('VideoHistoryPattern("Import ", "Import %@", effect = false),', kotlin)
            # The JSON's `senko` list becomes the table's set (VideoHistoryTest pins it; the rows show the Senko mark).
            self.assertIn('val senko: Set<String> = setOf("Ripple Delete")', kotlin)
            # A string Videos already says must be pinned by hand, never picked by file order.
            with mock.patch.dict(o.VIDEOS_HISTORY_REUSE, {"Split": "videos_tool_split"}, clear=True):
                with self.assertRaises(SystemExit) as raised:
                    o.android_history(o.Paths(root, "videos"))
            self.assertIn("'Slide': Videos already says it (videos_folder_slide)", str(raised.exception))
            # A pin to a string of other English, or to a label the JSON no longer shows, fails too.
            with mock.patch.dict(o.VIDEOS_HISTORY_REUSE, {"Split": "videos_folder_slide", "Slide": None}, clear=True):
                with self.assertRaises(SystemExit) as raised:
                    o.android_history(o.Paths(root, "videos"))
            self.assertIn("'Split' -> videos_folder_slide, whose English is not 'Split'", str(raised.exception))
            with mock.patch.dict(o.VIDEOS_HISTORY_REUSE, {"Split": "videos_tool_split", "Slide": None, "Gone": None}, clear=True):
                with self.assertRaises(SystemExit) as raised:
                    o.android_history(o.Paths(root, "videos"))
            self.assertIn("['Gone']", str(raised.exception))
            # `senko` names steps that have a label (their rows show the Senko mark).
            data = json.loads((root / "src/shared/videos/ui/history-labels.json").read_text())
            data["senko"] = ["Senko Edit"]
            (root / "src/shared/videos/ui/history-labels.json").write_text(json.dumps(data))
            with mock.patch.dict(o.VIDEOS_HISTORY_REUSE, {"Split": "videos_tool_split", "Slide": None}, clear=True):
                with self.assertRaises(SystemExit) as raised:
                    o.android_history(o.Paths(root, "videos"))
            self.assertIn("senko lists steps with no label: ['Senko Edit']", str(raised.exception))

    def test_the_pinned_reuse_list_matches_the_repo(self):
        # Every pin names a string of the same English in the repo's strings_videos.xml (outside the History block).
        sys.path.insert(0, str(HERE))
        import office_strings as o
        source = (HERE.parents[1] / "src/android/app/src/main/res/values/strings_videos.xml").read_text(encoding="utf-8")
        outside = o.read_android_text(o.without_block(source, o.VIDEOS_HISTORY_BEGIN, o.VIDEOS_HISTORY_END))
        for text, name in o.VIDEOS_HISTORY_REUSE.items():
            if name:
                self.assertEqual(outside.get(name), text, name)
            else:
                self.assertIn(text, outside.values(), f"{text!r} needs no pin: no other Videos string says it")


class AndroidApplyTests(unittest.TestCase):
    def test_writes_in_source_order_escapes_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {
                "office_b": "B", "office_a": "Can\\'t", "office_n": {"one": "%1$d n", "other": "%1$d ns"}})
            batch = root / "fr.json"
            batch.write_text(json.dumps({
                "office_n": {"one": "%1$d n", "many": "%1$d n!", "other": "%1$d ns"},
                "office_a": "L'app & co <b>",
                "office_b": 'Dit "oui"',
            }))
            first = run(root, "android-apply", "values-fr", str(batch))
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            path = res / "values-fr/strings_office.xml"
            text = path.read_text()
            once = path.read_bytes()
            self.assertIn("L\\'app &amp; co &lt;b>", text)
            self.assertIn('Dit \\"oui\\"', text)
            names = [element.get("name") for element in ET.parse(path).getroot()]
            self.assertEqual(names, ["office_b", "office_a", "office_n"])
            quantities = [item.get("quantity") for item in ET.parse(path).getroot()[2]]
            self.assertEqual(quantities, ["one", "many", "other"])
            again = run(root, "android-apply", "values-fr", str(batch))
            self.assertEqual(again.returncode, 0, again.stderr)
            self.assertEqual(once, path.read_bytes())

    def test_rejects_names_not_in_the_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            res = root / "src/android/app/src/main/res"
            Fixture.write_android(res / "values", {"office_b": "B"})
            batch = root / "fr.json"
            batch.write_text(json.dumps({"office_z": "Z"}))
            self.assertNotEqual(run(root, "android-apply", "values-fr", str(batch)).returncode, 0)


class ExportTests(unittest.TestCase):
    def test_exports_only_what_is_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixture = Fixture(root)
            del fixture.catalog["Done"]["th"]
            del fixture.translations["ko"]["office_words"]
            fixture.write()
            out = root / "out"
            result = run(root, "export", str(out))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads((out / "source-ios.json").read_text()), {"Done": "Done"})
            self.assertEqual(json.loads((out / "source-android.json").read_text()),
                             {"office_words": {"one": "%1$d word", "other": "%1$d words"}})


if __name__ == "__main__":
    unittest.main()
