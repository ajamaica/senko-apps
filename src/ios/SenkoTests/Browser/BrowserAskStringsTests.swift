import XCTest
@testable import Senko

/// Ask Senko in the Browser (Task 11): the panel, tab badge and confirmation words are translated in every shipped
/// language, with the site and the tab count kept, and "Close {count} other tabs?" takes the language's plural forms.
@MainActor
final class BrowserAskStringsTests: XCTestCase {
    private func words() -> [String: String] {
        ["browsing": AppLocalized("Browsing \("example.com")"), "summarize": AppLocalized("Summarize this page"),
         "fill": AppLocalized("Fill this form"), "favorite": AppLocalized("Add to favorites"),
         "find": AppLocalized("Find on this page"), "closeOthers": AppLocalized("Close the other tabs"),
         "using": AppLocalized("Senko is using this tab"), "thisPage": AppLocalized("this page"),
         "submit": AppLocalized("Allow Senko to submit this form?"),
         "sensitive": AppLocalized("Allow Senko to pay or sign in on \("shop.example")?"),
         "script": AppLocalized("Allow Senko to run a script on \("shop.example")?"),
         "network": AppLocalized("Allow Senko to send data to \("api.example")?"),
         "clearData": AppLocalized("Clear browsing data?"), "clearDataDetail": AppLocalized("History, cookies and site data"),
         "clearHistory": AppLocalized("Clear history?"), "clearHistoryDetail": AppLocalized("Browsing history"),
         "close2": AppLocalized("Close \(2) other tabs?"), "frontStays": AppLocalized("Only the front tab stays open."),
         "allow": AppLocalized("confirmation.allow"), "dontAllow": AppLocalized("confirmation.dont_allow")]
    }

    func testEveryLanguageTranslatesTheBrowserWords() throws {
        try requireEnglishStrings()
        XCTAssertEqual(AppLocalized("Close \(1) other tabs?"), "Close 1 other tab?")
        XCTAssertEqual(AppLocalized("Close \(3) other tabs?"), "Close 3 other tabs?")
        XCTAssertEqual(AppLocalized("confirmation.allow"), "Allow")
        XCTAssertEqual(AppLocalized("confirmation.dont_allow"), "Don’t allow")
        let english = words()
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        let languages = ["ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro",
                         "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            let shown = words()
            for (key, word) in shown {
                XCTAssertFalse(word.isEmpty, "\(language): \(key)")
                XCTAssertFalse(word.hasPrefix("confirmation."), "\(language): \(key) has no entry")
                XCTAssertNotEqual(word, english[key], "\(language): \(key) is still English")
            }
            XCTAssertTrue(shown["browsing"]!.contains("example.com"), "\(language): the site survives")
            XCTAssertTrue(shown["sensitive"]!.contains("shop.example"), "\(language): the site survives")
            XCTAssertTrue(shown["network"]!.contains("api.example"), "\(language): the site survives")
            for count in [1, 2, 5, 21] {
                XCTAssertTrue(AppLocalized("Close \(count) other tabs?").contains("\(count)"), "\(language): \(count) survives")
            }
        }
    }

    func testPluralFormsFollowTheCount() throws {
        try requireEnglishStrings()
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(AppLocalized("Close \(1) other tabs?"), "Закрыть 1 другую вкладку?")
        XCTAssertEqual(AppLocalized("Close \(3) other tabs?"), "Закрыть 3 другие вкладки?")
        XCTAssertEqual(AppLocalized("Close \(5) other tabs?"), "Закрыть 5 других вкладок?")
    }
}
