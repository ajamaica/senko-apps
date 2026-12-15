import XCTest
@testable import Senko

/// The engine boundary's failure messages at display time (S4 Task 4 fix round 2): a known message shows in the app's
/// language, a `stale_revision: ` code is dropped, unknown text shows as it is, and the table holds engine-messages.json's
/// `shown` list. Android twin: SlidesMessagesTest.kt.
@MainActor
final class SlidesMessagesTests: XCTestCase {
    private func inLanguage(_ language: String, _ body: () throws -> Void) throws {
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
        Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
        try body()
    }

    func testAKnownMessageShowsInGerman() throws {
        try inLanguage("de") {
            XCTAssertEqual(SlidesMessages.shown("Open a presentation first."), "Öffne zuerst eine Präsentation.")
            XCTAssertEqual(SlidesMessages.shown("stale_revision: These slides changed. Reopen the text editor."),
                           "Diese Folien wurden geändert. Öffne den Texteditor erneut.")
        }
    }

    func testUnknownTextShowsAsItIs() throws {
        try inLanguage("de") {
            XCTAssertEqual(SlidesMessages.shown("shape 7 has no text frame"), "shape 7 has no text frame")
            XCTAssertEqual(SlidesMessages.shown(""), "")
        }
    }

    func testTheTableHoldsTheSharedList() throws {
        let shown = try SlidesSharedCases.json("shared/decks/ui/engine-messages.json")["shown"].array.map(\.text)
        XCTAssertEqual(Set(SlidesMessages.keys.keys), Set(shown))
    }
}
