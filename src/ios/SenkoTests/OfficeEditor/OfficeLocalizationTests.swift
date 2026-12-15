import XCTest
@testable import Senko

/// The Office strings in the app's 16 languages (plan Task 6, Review Focus 5): every key with a
/// format specifier is in every locale's table and formats there without a raw specifier left.
/// The key list is scripts/office/ios-office-keys.json (office_strings.py ios-keys).
/// Android mirror: OfficeLocalizationTest.everyOfficeStringFormatsInEveryLocale.
@MainActor
final class OfficeLocalizationTests: XCTestCase {
    static let locales = ["ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi",
                          "zh-Hans", "zh-Hant"]

    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private static let specifier = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(lld|ld|d|@|s|f)"#)

    private func json<T>(_ path: String, as: T.Type) throws -> T {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent(path))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? T, path)
    }

    /// Arguments for `key`'s specifiers, in order: `count` for a number, "x" for text.
    private func arguments(_ key: String, count: Int) -> [CVarArg] {
        let text = key.replacingOccurrences(of: "%%", with: "")
        return Self.specifier.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            let kind = String(text[Range(match.range(at: 1), in: text)!])
            return kind == "@" || kind == "s" ? "x" : count
        }
    }

    private func leftover(_ text: String) -> Bool {
        let plain = text.replacingOccurrences(of: "%%", with: "")
        return Self.specifier.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)) != nil
    }

    func testEveryOfficeFormatKeyFormatsInEveryLocale() throws {
        let keys = try json("scripts/office/ios-office-keys.json", as: [String].self)
        let formatted = keys.filter { !arguments($0, count: 3).isEmpty }
        XCTAssertGreaterThanOrEqual(formatted.count, 15, "the key list has the format keys")
        // Xcode compiles a missing translation as the English, so a value equal to the English is a
        // missing one, except for the keys the glossary keeps as they are ("%lld pt").
        let glossary = try json("scripts/office/glossary.json", as: [String: Any].self)
        let same = Set(glossary["keepKeys"] as? [String] ?? [])
        let englishPath = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: englishPath))
        let missing = "\u{1}missing\u{1}"
        var problems: [String] = []
        for locale in Self.locales {
            let path = try XCTUnwrap(Bundle.main.path(forResource: locale, ofType: "lproj"), "no \(locale).lproj in the app")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in formatted {
                let format = bundle.localizedString(forKey: key, value: missing, table: nil)
                if format == missing {
                    problems.append("\(locale) \(key): not in the table")
                    continue
                }
                // 1, 3 and 21 reach every plural form these languages use for small counts.
                for count in [1, 3, 21] {
                    let text = String(format: format, locale: Locale(identifier: locale), arguments: arguments(key, count: count))
                    if leftover(text) { problems.append("\(locale) \(key) (\(count)): a specifier is left in \"\(text)\"") }
                    let source = String(format: english.localizedString(forKey: key, value: nil, table: nil),
                                        locale: Locale(identifier: "en"), arguments: arguments(key, count: count))
                    if text == source, !same.contains(key) {
                        problems.append("\(locale) \(key) (\(count)): \"\(text)\" is the English")
                    }
                }
            }
        }
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
    }

    /// Ruling 2 of Task 4: rows and columns pluralize on their own, in English and in a language with four forms.
    func testTableSpeechPluralizesRowsAndColumnsOnTheirOwn() throws {
        try requireEnglishStrings()
        XCTAssertEqual(OfficeSpeech.table(rows: 1, columns: 3), "Table, 1 row, 3 columns")
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try XCTUnwrap(Bundle(path: path))
        func ru(_ key: String, _ count: Int) -> String {
            // Plural rules follow the locale given here, not the device's.
            String(format: russian.localizedString(forKey: key, value: nil, table: nil), locale: Locale(identifier: "ru"), count)
        }
        XCTAssertEqual(ru("%lld rows", 1), "1 строка")
        XCTAssertEqual(ru("%lld rows", 3), "3 строки")
        XCTAssertEqual(ru("%lld rows", 5), "5 строк")
        XCTAssertEqual(ru("%lld columns", 21), "21 столбец")
    }

    /// The context keys show the word alone in English (Task 6 fix round 1, M2): the catalog's `en` value.
    func testContextKeysShowTheirWordWithoutTheSuffixInEnglish() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        for (key, word) in ["Home (Format tab)": "Home", "Resume (template)": "Resume"] {
            XCTAssertEqual(english.localizedString(forKey: key, value: nil, table: nil), word, key)
        }
    }
}
