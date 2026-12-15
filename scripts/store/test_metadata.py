import json
import re
import unittest

import metadata


class MetadataValidationTests(unittest.TestCase):
    def setUp(self):
        self.copy = json.loads((metadata.FASTLANE / "copy.json").read_text())
        self.locales = json.loads((metadata.FASTLANE / "locales.json").read_text())

    def test_committed_copy_fits_both_stores(self):
        metadata.validate(self.copy, self.locales)

    def test_rejects_oversized_short_description(self):
        self.copy["en"]["short_description"] = "a" * 81
        with self.assertRaisesRegex(ValueError, "short_description"):
            metadata.validate(self.copy, self.locales)

    def test_keywords_count_utf8_bytes(self):
        self.copy["ja"]["keywords"] = "語" * 34
        with self.assertRaisesRegex(ValueError, "100 UTF-8 bytes"):
            metadata.validate(self.copy, self.locales)

    def test_rejects_missing_app_language(self):
        del self.locales["android"]["fil"]
        with self.assertRaisesRegex(ValueError, "app languages"):
            metadata.validate(self.copy, self.locales)

    def test_rejects_colliding_store_destinations(self):
        self.locales["android"]["es"] = ["en-US"]
        with self.assertRaisesRegex(ValueError, "duplicate store locale"):
            metadata.validate(self.copy, self.locales)

    def test_keywords_do_not_repeat_visible_metadata_words(self):
        # Apple recommends not repeating name/subtitle terms in keywords.
        # Exact Unicode word matching only: do not infer CJK segmentation or
        # collapse linguistically distinct compounds, plurals or synonyms.
        for language, destinations in self.locales["ios"].items():
            if not destinations:
                continue
            entry = self.copy[language]
            visible = set(re.findall(r"\w+", (entry["name"] + " " + entry["subtitle"]).casefold()))
            for keyword in entry["keywords"].split(","):
                with self.subTest(language=language, keyword=keyword):
                    self.assertNotIn(keyword.casefold(), visible)

    def test_keywords_have_no_empty_or_padded_terms(self):
        for language, destinations in self.locales["ios"].items():
            if not destinations:
                continue
            for keyword in self.copy[language]["keywords"].split(","):
                with self.subTest(language=language, keyword=keyword):
                    self.assertTrue(keyword)
                    self.assertEqual(keyword, keyword.strip())

    def test_every_store_locale_receives_its_language_copy(self):
        result = metadata.rendered(self.copy, self.locales)
        for platform, mapping in self.locales.items():
            field = "description" if platform == "ios" else "full_description"
            for language, destinations in mapping.items():
                for locale in destinations:
                    with self.subTest(platform=platform, locale=locale):
                        self.assertEqual(
                            result[metadata.Path(platform) / locale / f"{field}.txt"],
                            metadata.description(self.copy[language]),
                        )

    def test_platform_metadata_is_separate(self):
        result = metadata.rendered(self.copy, self.locales)
        self.assertFalse(any(str(p).startswith("ios/fil/") for p in result))
        self.assertIn(metadata.Path("android/fil/full_description.txt"), result)
        self.assertIn(metadata.Path("ios/es-MX/description.txt"), result)


if __name__ == "__main__":
    unittest.main()
