import XCTest
@testable import Senko

/// The pre-S2 Slides screens' words (S4 Task 2): export options, the presenter view, the typed forms, the table editor,
/// preferences and the chat's deck card are translated in the long and the CJK languages, placeholders included.
/// The full list is checked by scripts/office/slides_strings.py (section 1); this samples one word per screen at run time.
@MainActor
final class SlidesS4StringsTests: XCTestCase {
    func testThePreS2WordsAreTranslated() throws {
        try requireEnglishStrings()
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        func words() -> [String: String] {
            ["export": AppLocalized("Export presentation"), "hidden": AppLocalized("Include hidden slides"),
             "end": AppLocalized("End of presentation. Tap Next to close."), "black": AppLocalized("Black screen"),
             "row": AppLocalized("Insert row above"), "rotate": AppLocalized("Rotate with shape"),
             "author": AppLocalized("Comment author"), "hint": AppLocalized("Select text to format it. Changes save on this device as you type."),
             "media": AppLocalized("Media playback"), "open": AppLocalized("Open Slides"), "ready": AppLocalized("Ready to present"),
             "spelling": AppLocalized("Check spelling"), "first": AppLocalized("First slide: \(3)"),
             "goto": AppLocalized("Go to slide \(7)")]
        }
        let english = words()
        for language in ["de", "ru", "ja"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            for (key, word) in words() {
                XCTAssertNotEqual(word, english[key], "\(language): \(key) is still English")
                XCTAssertFalse(word.isEmpty, "\(language): \(key)")
            }
            XCTAssertTrue(AppLocalized("First slide: \(3)").contains("3"), "\(language): the slide number survives")
            XCTAssertTrue(AppLocalized("Go to slide \(7)").contains("7"), "\(language): the slide number survives")
            XCTAssertTrue(AppLocalized("Powered by DeckCraft 0.20.0. Presentations and editing run on this device.").contains("DeckCraft"),
                          "\(language): the engine's name stays")
        }
    }
}
