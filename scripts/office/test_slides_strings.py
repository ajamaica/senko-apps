#!/usr/bin/env python3
"""Tests for slides_strings.py: each rule fails on a broken fixture and passes on a clean one.

    python3 scripts/office/test_slides_strings.py
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "slides_strings.py"
sys.path.insert(0, str(SCRIPT.parent))
import slides_strings  # noqa: E402

LOCALES = slides_strings.LOCALES
DIRS = slides_strings.DIRS
WORDS = {"ar": "تم", "de": "Fertig", "es": "Listo", "fil": "Tapos na", "fr": "OK", "hi": "हो गया", "id": "Selesai", "it": "Fine", "ja": "完了", "ko": "완료",
         "ms": "Selesai", "nl": "Gereed", "pl": "Gotowe", "pt-BR": "OK", "ro": "Gata", "ru": "Готово", "th": "เสร็จ", "tr": "Bitti", "uk": "Готово", "vi": "Xong",
         "zh-Hans": "完成", "zh-Hant": "完成"}


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


class Fixture:
    """A tiny checkout: one Swift key ("Done"), one deck_* string, one catalog command, its tables generated."""

    def __init__(self, root: Path):
        self.root = root
        self.write("src/ios/Localizable.xcstrings", json.dumps({"sourceLanguage": "en", "strings": {
            "Done": {"localizations": {loc: unit(word) for loc, word in WORDS.items()}}}}))
        self.write("src/ios/Decks/UI/View.swift", 'Button(AppLocalized("Done")) {}\n')
        self.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", "Text(stringResource(R.string.deck_done))\n")
        self.android("values", "Done")
        for locale, folder in DIRS.items():
            self.android(folder, WORDS[locale])
        self.write("src/shared/core/decks/engine/controls.json", json.dumps({"upstream": "abc", "controls": [
            {"id": "edit.cut", "label": "Cut", "group": "Clipboard", "fields": [
                {"key": "mode", "label": "Mode", "type": "choice", "options": ["sng"]}], "params": {}}]}))
        self.write("scripts/office/glossary.json", json.dumps({"keep": ["Senko"], "terms": {}}))
        words = {loc: f"{loc}-x" for loc in LOCALES}
        self.write("src/shared/decks/ui/command-names.json", json.dumps({
            "upstream": "abc", "locales": LOCALES, "commands": [{"command": "edit.cut", "en": "Cut", **words}],
            "groups": {"Clipboard": dict(words)}, "fields": {"Mode": dict(words)},
            "options": {"sng": {"en": "Single", **words}}, "galleries": {"shapes": {"Oval": dict(words)}}}))
        self.run("catalog")

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")

    def android(self, folder, word, name="deck_done"):
        self.write(f"src/android/app/src/main/res/{folder}/strings_decks.xml",
                   f'<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <string name="{name}">{word}</string>\n</resources>\n')

    def run(self, *args, env=None):
        return subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root), *args], capture_output=True, text=True,
                              env=env)

    def names(self):
        return json.loads((self.root / "src/shared/decks/ui/command-names.json").read_text(encoding="utf-8"))

    def engine_checkout(self):
        """A fake DeckCraft checkout in a Cargo cache, with one gallery label of each kind; returns the env to use it."""
        crates = self.root / "cargo/git/checkouts/deckcraft-x/abc/crates"
        for path, text in {
            "geom/src/preset.rs": 'p!("oval", "Oval", x)\nCategory::Basic => "Basic"\n',
            "model/src/anim.rs": 'pub static TRANSITIONS: &[T] = &[\n    ("fade", "Fade", "Subtle", 700, &["throughBlack"]),\n];\n'
                                 'pub static ANIMATIONS: &[A] = &[\n    ("appear", "Appear", AnimClass::Entrance, 1, 0, &[]),\n];\n',
            "model/src/table.rs": 'pub fn table_styles() {\n    ("medium1", "Medium Style 1")\n}\n"No Style, No Grid"\n',
        }.items():
            (crates / path).parent.mkdir(parents=True, exist_ok=True)
            (crates / path).write_text(text, encoding="utf-8")
        return {**os.environ, "CARGO_HOME": str(self.root / "cargo")}


class SlidesStringsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.fixture = Fixture(Path(self.temp.name))

    def tearDown(self):
        self.temp.cleanup()

    def check(self):
        result = self.fixture.run("check")
        return result.returncode, result.stdout

    def test_a_clean_checkout_passes(self):
        code, out = self.check()
        self.assertEqual(code, 0, out)

    def test_a_swift_key_missing_from_the_catalog_fails(self):
        self.fixture.write("src/ios/Decks/UI/View.swift", 'Text("Slide canvas")\n')
        code, out = self.check()
        self.assertEqual(code, 1)
        self.assertIn("'Slide canvas' is not in the catalog", out)

    def test_a_function_taking_a_localization_value_counts_as_a_key_call(self):
        self.fixture.write("src/ios/Decks/UI/View.swift",
                           'func w(_ name: String.LocalizationValue) -> String { AppLocalized(name) }\nlet a = w("Font Size")\n')
        code, out = self.check()
        self.assertIn("'Font Size' is not in the catalog", out)
        self.assertIn("2. iOS stray literals: 0 problem(s)", out)

    def test_english_in_a_word_list_is_a_stray_unless_marked(self):
        self.fixture.write("src/ios/Decks/UI/View.swift", 'let rows = [("Check spelling", "review.spelling")]\n')
        code, out = self.check()
        self.assertIn("stray src/ios/Decks/UI/View.swift:1: 'Check spelling'", out)
        self.fixture.write("src/ios/Decks/UI/View.swift", 'let id = "Notes page" // l10n-ok: a view-mode id\n')
        code, out = self.check()
        self.assertEqual(code, 0, out)

    def test_a_message_of_several_sentences_is_a_stray(self):
        self.fixture.write("src/ios/Decks/DeckModel.swift",
                           'if stale { error = "Presentation changed. Reopen this tool."; return }\n')
        code, out = self.check()
        self.assertIn("stray src/ios/Decks/DeckModel.swift:1: 'Presentation changed. Reopen this tool.'", out)
        self.fixture.write("src/ios/Decks/DeckModel.swift", 'let pair = "Rows, columns"\n')
        code, out = self.check()
        self.assertIn("'Rows, columns'", out)

    def test_deck_models_boundary_message_is_shown_through_slides_messages(self):
        stale = 'if stale { error = "Presentation changed. Reopen this tool."; return }\n'
        self.fixture.write("src/shared/decks/ui/engine-messages.json",
                           '{"shown": ["Presentation changed. Reopen this tool."], "modelOnly": []}\n')
        self.fixture.write("src/ios/Decks/DeckModel.swift", stale)
        self.fixture.write("src/ios/Decks/UI/View.swift", stale)
        code, out = self.check()
        self.assertNotIn("stray src/ios/Decks/DeckModel.swift", out)
        self.assertIn("stray src/ios/Decks/UI/View.swift:1: 'Presentation changed. Reopen this tool.'", out)

    def test_a_kotlin_literal_is_a_stray(self):
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", 'Text("Speaker notes")\n')
        code, out = self.check()
        self.assertIn("4. Android stray literals: 1 problem(s)", out)

    def test_a_missing_android_locale_fails(self):
        (self.fixture.root / "src/android/app/src/main/res/values-ja/strings_decks.xml").write_text(
            '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n</resources>\n', encoding="utf-8")
        code, out = self.check()
        self.assertIn("Android deck_done [values-ja]: missing", out)

    def test_android_and_ios_words_must_match(self):
        self.fixture.android("values-de", "Erledigt")
        code, out = self.check()
        self.assertIn("parity deck_done [de]: Android 'Erledigt' vs iOS 'Fertig'", out)
    def test_a_parity_exception_covers_only_its_locales(self):
        self.fixture.android("values-de", "Erledigt")
        self.fixture.android("values-fr", "Terminé")
        strings = json.loads((self.fixture.root / "src/ios/Localizable.xcstrings").read_text())["strings"]
        slides_strings.PARITY_EXCEPTIONS["deck_done"] = {"de": "test"}
        try:
            problems = slides_strings.check_parity(slides_strings.Paths(self.fixture.root), strings)
        finally:
            del slides_strings.PARITY_EXCEPTIONS["deck_done"]
        self.assertEqual(problems, ["parity deck_done [fr]: Android 'Terminé' vs iOS 'OK' ('Done')"])

    def test_a_kotlin_template_literal_is_a_stray(self):
        for line, count in (('Text("${start} · ${duration} ms")', 1), ('Text("Go to slide ${n + 1}")', 1),
                            ('Text("${item.optString("a")} ${item.optInt("b")} ms")', 1), ('Text("${index + 1}. ${title}")', 0),
                            ('contentDescription = "$label $code"', 0)):
            self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", line + "\n")
            code, out = self.check()
            self.assertIn(f"4. Android stray literals: {count} problem(s)", out, line)

    def test_a_kotlin_branch_literal_is_a_stray(self):
        for line, count in (('Text(if(notes) "Hide notes" else "Notes")', 2), ('Text(name ?: "Untitled")', 1),
                            ('Text(text.ifEmpty { "Empty" })', 1), ('Text(if(item.optBoolean("on")) "Show" else "Hide")', 2),
                            ('val a = if(on) "true" else "false"', 0), ('val tool = when(if(force) "Select" else touchTool) {', 0)):
            self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", line + "\n")
            code, out = self.check()
            self.assertIn(f"4. Android stray literals: {count} problem(s)", out, line)

    def test_a_kotlin_membership_test_is_not_a_stray(self):
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt",
                           'if(busy || touchTool in listOf("Pan","Pen")) return\n')
        code, out = self.check()
        self.assertIn("4. Android stray literals: 0 problem(s)", out)

    def test_a_kotlin_loop_over_a_list_of_english_is_a_stray(self):
        for line, count in (('for (name in listOf("Bold", "Italic")) Text(name)', 1),
                            ('for ((i, name) in listOf("Bold", "Italic").withIndex()) Text(name)', 1),
                            ('if (tool in listOf("Pan", "Pen")) return', 0),
                            ('val busy = tool in listOf("Pan", "Pen")', 0)):
            self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", line + "\n")
            code, out = self.check()
            self.assertIn(f"4. Android stray literals: {count} problem(s)", out, line)

    def test_a_kotlin_failure_message_is_a_stray(self):
        for line, count in (('require(ok) { "Complete $label." }', 1), ('check(count > 0) { "Audio output stopped." }', 1),
                            ('val s = session ?: error("Open a presentation first.")', 1),
                            ('throw IllegalArgumentException("Enter a number for $label.")', 1),
                            ('throw IllegalStateException("Presentation closed.")', 1),
                            ('require(ok) { messages.required(label) }', 0), ('model.error("x")', 0),
                            ('error("Presentation closed.") // l10n-ok: said to the model', 0)):
            self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", line + "\n")
            code, out = self.check()
            self.assertIn(f"4. Android stray literals: {count} problem(s)", out, line)

    def test_the_android_engine_boundary_skips_only_failure_messages(self):
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/DeckModel.kt",
                           'val s = session ?: error("Open a presentation first.")\n')
        code, out = self.check()
        self.assertIn("4. Android stray literals: 0 problem(s)", out)
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/DeckModel.kt", 'Text("Speaker notes")\n')
        code, out = self.check()
        self.assertIn("4. Android stray literals: 1 problem(s)", out)

    def engine_messages(self, shown=(), model=(), swift=None, kotlin=None):
        self.fixture.write("src/shared/decks/ui/engine-messages.json", json.dumps({"shown": list(shown), "modelOnly": list(model)}))
        swift = shown if swift is None else swift
        kotlin = shown if kotlin is None else kotlin
        self.fixture.write("src/ios/Decks/UI/SlidesMessages.swift", "".join(f'        "{t}": "{t}", // l10n-keys\n' for t in swift))
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/SlidesMessages.kt",
                           "".join(f'        "{t}" to R.string.deck_msg_{i},\n' for i, t in enumerate(kotlin)))

    def test_every_engine_boundary_message_is_listed(self):
        self.fixture.write("src/ios/Decks/Core/DeckWorker.swift", 'throw DeckSession.Failure(message: "Open a presentation first.")\n')
        self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/DeckModel.kt",
                           'require(ok) { "stale_revision: These slides changed." }\nval s = session ?: error("Presentation closed.")\n')
        code, out = self.check()
        self.assertIn("8. engine messages: 3 problem(s)", out)
        self.assertIn("'These slides changed.' (Android DeckModel.kt:1)", out)
        self.engine_messages(shown=["Open a presentation first.", "These slides changed."], model=["Presentation closed."])
        code, out = self.check()
        self.assertIn("8. engine messages: 0 problem(s)", out)

    def test_both_lookups_hold_exactly_the_shown_list(self):
        self.fixture.write("src/ios/Decks/Core/DeckWorker.swift", 'throw DeckSession.Failure(message: "Open a presentation first.")\n')
        self.engine_messages(shown=["Open a presentation first."], kotlin=[])
        code, out = self.check()
        self.assertIn("8. engine messages: 1 problem(s)", out)
        self.assertIn("SlidesMessages.kt: not engine-messages.json's shown list (missing ['Open a presentation first.']", out)
        self.engine_messages(shown=["Open a presentation first.", "Gone."])
        code, out = self.check()
        self.assertIn("engine-messages.json lists 'Gone.', which no boundary file throws", out)

    def test_a_swift_template_or_branch_literal_is_a_stray(self):
        for line, count in (('let row = ["name": .string("Series \\(rows.count + 1)")]', 1),
                            ('Text(paused ? "Play" : "Pause")', 2), ('let title = name ?? "Untitled"', 1),
                            ('let id = "slides.rail.slide.\\(n)"', 0), ('switch force ? "Select" : touchTool {', 0)):
            self.fixture.write("src/ios/Decks/UI/View.swift", line + "\n")
            code, out = self.check()
            self.assertIn(f"2. iOS stray literals: {count} problem(s)", out, line)

    def test_the_catalog_table_follows_controls_json(self):
        controls = self.fixture.root / "src/shared/core/decks/engine/controls.json"
        data = json.loads(controls.read_text(encoding="utf-8"))
        data["controls"].append({"id": "edit.copy", "label": "Copy", "group": "Clipboard", "fields": [], "params": {}})
        controls.write_text(json.dumps(data), encoding="utf-8")
        code, out = self.check()
        self.assertIn("commands differ from controls.json", out)

    def test_generated_tables_must_be_current(self):
        names = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = json.loads(names.read_text(encoding="utf-8"))
        table["groups"]["Clipboard"]["de"] = "Zwischenablage"
        names.write_text(json.dumps(table), encoding="utf-8")
        code, out = self.check()
        self.assertIn("SlidesCatalog.xcstrings is out of date", out)
        self.fixture.run("catalog")
        code, out = self.check()
        self.assertEqual(code, 0, out)
        ids = (self.fixture.root / "src/android/app/src/main/java/com/usesenko/app/decks/office/SlideCatalogNameIds.kt").read_text()
        self.assertIn('"option:sng" to R.string.deck_cat_option_sng', ids)
        de = (self.fixture.root / "src/android/app/src/main/res/values-de/strings_deck_catalog.xml").read_text()
        self.assertIn('<string name="deck_cat_clipboard">Zwischenablage</string>', de)

    def test_one_english_name_has_one_translation(self):
        names = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = json.loads(names.read_text(encoding="utf-8"))
        table["galleries"]["shapes"]["Cut"] = {loc: "other" for loc in LOCALES}
        names.write_text(json.dumps(table), encoding="utf-8")
        code, out = self.check()
        self.assertIn("catalog 'Cut': gallery shapes Cut gives other words than before", out)

    def test_android_fill_takes_the_ios_word(self):
        self.fixture.write("src/ios/Localizable.xcstrings", json.dumps({"sourceLanguage": "en", "strings": {
            "Done": {"localizations": {loc: unit(word) for loc, word in WORDS.items()}},
            "Slide %lld of %lld": {"localizations": {loc: unit(f"{loc} %lld / %lld") for loc in LOCALES}}}}))
        self.fixture.write("src/ios/Decks/UI/View.swift", 'Button(AppLocalized("Done")) {}\nText("Slide \\(a) of \\(b)")\n')
        source = self.fixture.root / "src/android/app/src/main/res/values/strings_decks.xml"
        source.write_text(source.read_text().replace("</resources>", '    <string name="deck_of">Slide %1$d of %2$d</string>\n</resources>'))
        result = self.fixture.run("android-fill")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        ru = (self.fixture.root / "src/android/app/src/main/res/values-ru/strings_decks.xml").read_text()
        self.assertIn('<string name="deck_of">ru %1$d / %2$d</string>', ru)
        code, out = self.check()
        self.assertEqual(code, 0, out)

    def test_the_engine_boundary_files_are_skipped_but_other_core_files_are_not(self):
        self.fixture.write("src/ios/Decks/Core/DeckWorker.swift", 'let a = "Engine words here"\n')
        self.fixture.write("src/ios/Decks/Core/DeckSession.swift", 'let a = "Session words here"\n')
        code, out = self.check()
        self.assertEqual(code, 0, out)
        self.fixture.write("src/ios/Decks/Core/DeckExternalDisplay.swift", 'let a = "Second screen"\n')
        code, out = self.check()
        self.assertEqual(code, 1)
        self.assertIn("stray src/ios/Decks/Core/DeckExternalDisplay.swift:1: 'Second screen'", out)

    def test_a_trailing_percent_sign_is_compared(self):
        names = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = json.loads(names.read_text(encoding="utf-8"))
        table["groups"]["Clipboard"]["de"] = "Zwischenablage 50%"
        names.write_text(json.dumps(table), encoding="utf-8")
        code, out = self.check()
        self.assertIn("catalog 'Clipboard' [de]: % signs differ from the English", out)

    def test_an_unterminated_literal_is_a_problem_not_a_crash(self):
        for source in ('Text("Slide canvas', 'Text("Slide \\(a', 'Text("Slide\\'):
            self.fixture.write("src/ios/Decks/UI/View.swift", source)
            result = self.fixture.run("check")
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            self.assertIn("unterminated string literal", result.stdout)

    def test_l10n_keys_marks_catalog_keys_looked_up_at_run_time(self):
        self.fixture.write("src/ios/Decks/UI/View.swift", 'let key = "Done" // l10n-keys\n')
        code, out = self.check()
        self.assertEqual(code, 0, out)
        self.fixture.write("src/ios/Decks/UI/View.swift", 'let key = "Slide canvas" // l10n-keys\n')
        code, out = self.check()
        self.assertIn("'Slide canvas' is not in the catalog", out)
        self.assertIn("2. iOS stray literals: 0 problem(s)", out)

    def test_a_kotlin_list_of_english_is_a_stray(self):
        for line in ('val rows = listOf("Speaker notes", "x")', 'val rows = mapOf("Speaker notes" to "notes")'):
            self.fixture.write("src/android/app/src/main/java/com/usesenko/app/decks/View.kt", line + "\n")
            code, out = self.check()
            self.assertIn("4. Android stray literals: 1 problem(s)", out, line)

    def test_an_explicit_pair_is_compared_with_its_ios_key(self):
        self.fixture.write("src/ios/Localizable.xcstrings", json.dumps({"sourceLanguage": "en", "strings": {
            "Done": {"localizations": {loc: unit(word) for loc, word in WORDS.items()}},
            "#%lld": {"localizations": {loc: unit("Nr. %lld") for loc in LOCALES}}}}))
        self.fixture.write("src/android/app/src/main/res/values/strings_decks.xml",
                           '<resources>\n<string name="deck_done">Done</string>\n'
                           '<string name="deck_ask_chip_unnamed">#%1$d</string>\n</resources>\n')
        self.fixture.write("src/android/app/src/main/res/values-de/strings_decks.xml",
                           '<resources>\n<string name="deck_done">Fertig</string>\n'
                           '<string name="deck_ask_chip_unnamed">Folie %1$d</string>\n</resources>\n')
        code, out = self.check()
        self.assertIn("parity deck_ask_chip_unnamed [de]: Android", out)

    def test_a_kept_name_must_stay_in_every_locale(self):
        self.fixture.android("values", "Senko")
        code, out = self.check()
        self.assertIn("glossary Android deck_done [de]: keeps 'Senko', got 'Fertig'", out)

    def test_catalog_export_lists_what_is_missing(self):
        env = self.fixture.engine_checkout()
        out_file = self.fixture.root / "batch.json"
        result = self.fixture.run("catalog-export", str(out_file), env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        batch = json.loads(out_file.read_text(encoding="utf-8"))
        self.assertEqual(batch["commands"], [])
        self.assertEqual(batch["groups"], {})
        galleries = batch["galleries"]
        self.assertNotIn("shapes", galleries)  # "Oval" is in the table already
        self.assertEqual(list(galleries["shapeCategories"]), ["Basic"])
        self.assertEqual(list(galleries["transitions"]), ["Fade"])
        self.assertEqual(list(galleries["animations"]), ["Appear"])
        self.assertEqual(set(galleries["shapeCategories"]["Basic"]), set(LOCALES))

    def test_catalog_export_reads_escaped_quotes_and_entries_over_several_lines(self):
        env = self.fixture.engine_checkout()
        crates = self.fixture.root / "cargo/git/checkouts/deckcraft-x/abc/crates"
        (crates / "geom/src/preset.rs").write_text('p!("noSmoking", "\\"Not Allowed\\" Symbol", x)\n', encoding="utf-8")
        (crates / "model/src/anim.rs").write_text(
            'pub static TRANSITIONS: &[T] = &[\n];\npub static ANIMATIONS: &[A] = &[\n    (\n        "shapes",\n        "Shapes",\n'
            '        AnimClass::Path,\n        1,\n        2000,\n        &["circle", "hexagon"],\n    ),\n];\n', encoding="utf-8")
        out_file = self.fixture.root / "batch.json"
        result = self.fixture.run("catalog-export", str(out_file), env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        galleries = json.loads(out_file.read_text(encoding="utf-8"))["galleries"]
        self.assertEqual(list(galleries["shapes"]), ['"Not Allowed" Symbol'])
        batch = json.loads(out_file.read_text(encoding="utf-8"))
        self.assertEqual(batch["effectOptions"], ["circle", "hexagon"], "a multi-line entry's options are read too")
        self.assertEqual(list(galleries["animations"]), ["Shapes"])

    def test_catalog_export_lists_each_effects_options(self):
        env = self.fixture.engine_checkout()
        out_file = self.fixture.root / "batch.json"
        result = self.fixture.run("catalog-export", str(out_file), env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        batch = json.loads(out_file.read_text(encoding="utf-8"))
        self.assertEqual(batch["effectOptions"], ["throughBlack"])
        self.assertIn("throughBlack", batch["options"], "an effect option the table lacks is to translate")
        self.assertEqual(set(batch["options"]["throughBlack"]), {"en", *LOCALES})

    def test_a_recorded_effect_option_must_be_named(self):
        table_path = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = json.loads(table_path.read_text(encoding="utf-8"))
        table["effectOptions"] = ["horzIn"]
        table_path.write_text(json.dumps(table), encoding="utf-8")
        self.fixture.run("catalog")
        code, out = self.check()
        self.assertIn("catalog: options missing ['horzIn']", out)
        table["options"]["horzIn"] = {"en": "Horizontal In", **{loc: f"{loc}-h" for loc in LOCALES}}
        table_path.write_text(json.dumps(table), encoding="utf-8")
        self.fixture.run("catalog")
        code, out = self.check()
        self.assertNotIn("horzIn", out, "named, and allowed although controls.json doesn't list it")

    def test_a_context_key_carries_its_own_english(self):
        table_path = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = json.loads(table_path.read_text(encoding="utf-8"))
        table["galleries"]["transitions"] = {"Cut (transition)": {"en": "Cut", **{loc: f"{loc}-t" for loc in LOCALES}}}
        table_path.write_text(json.dumps(table), encoding="utf-8")
        self.fixture.run("catalog")
        code, out = self.check()
        self.assertNotIn("Cut (transition)", out)
        ios = json.loads((self.fixture.root / "src/ios/Decks/SlidesCatalog.xcstrings").read_text(encoding="utf-8"))
        self.assertEqual(ios["strings"]["Cut (transition)"]["localizations"]["en"]["stringUnit"]["value"], "Cut")
        self.assertEqual(ios["strings"]["Cut"]["localizations"]["de"]["stringUnit"]["value"], "de-x", "the command keeps its word")

    def test_catalog_apply_merges_a_batch_into_the_table(self):
        batch = {"commands": [], "groups": {"Slides": {loc: f"{loc}-s" for loc in LOCALES}}, "fields": {},
                 "options": {"dbl": {"en": "Double", **{loc: f"{loc}-d" for loc in LOCALES}}},
                 "galleries": {"shapes": {"Star": {loc: f"{loc}-star" for loc in LOCALES}}}}
        path = self.fixture.root / "batch.json"
        path.write_text(json.dumps(batch), encoding="utf-8")
        result = self.fixture.run("catalog-apply", str(path))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        table = self.fixture.names()
        self.assertEqual(list(table["groups"]), ["Clipboard", "Slides"])
        self.assertEqual(table["options"]["dbl"]["de"], "de-d")
        self.assertEqual(table["galleries"]["shapes"]["Star"]["ja"], "ja-star")
        self.assertIn("Oval", table["galleries"]["shapes"])

    def test_catalog_apply_adds_a_section_the_table_lacks(self):
        names = self.fixture.root / "src/shared/decks/ui/command-names.json"
        table = self.fixture.names()
        for section in ("groups", "fields", "options"):
            del table[section]
        names.write_text(json.dumps(table), encoding="utf-8")
        batch = {"groups": {"Slides": {"de": "Folien"}}, "fields": {"Size": {"de": "Grosse"}},
                 "options": {"dbl": {"en": "Double", "de": "Doppelt"}}}
        path = self.fixture.root / "batch.json"
        path.write_text(json.dumps(batch), encoding="utf-8")
        result = self.fixture.run("catalog-apply", str(path))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        table = self.fixture.names()
        self.assertEqual(table["groups"]["Slides"]["de"], "Folien")
        self.assertEqual(table["fields"]["Size"]["de"], "Grosse")
        self.assertEqual(table["options"]["dbl"]["de"], "Doppelt")

    def test_the_engine_boundary_is_the_exact_path(self):
        self.fixture.write("src/ios/Decks/UI/DeckWorker.swift", 'let a = "Engine words here"\n')
        code, out = self.check()
        self.assertEqual(code, 1)
        self.assertIn("stray src/ios/Decks/UI/DeckWorker.swift:1", out)


if __name__ == "__main__":
    unittest.main()
