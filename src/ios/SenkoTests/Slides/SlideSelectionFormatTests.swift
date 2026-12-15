import XCTest
@testable import Senko

/// SlideSelectionFormat against src/shared/decks/ui/selection-cases.json (the Android twin,
/// SlideSelectionFormatTest.kt, reads the same file).
final class SlideSelectionFormatTests: XCTestCase {
    private struct File: Decodable { let cases: [Case] }
    private struct Case: Decodable {
        let name: String
        let state: DeckValue
        let format: DeckValue
        let expect: Expect
    }
    private struct Expect: Decodable {
        let kind: String
        let context: String?
        let phoneTabs: [String]
        let phoneTab: String
        let editingText: Bool
        let font: String?
        let size: Double?
        let bold: Bool, italic: Bool, underline: Bool, strike: Bool
        let align: String?
        let bullets: Bool, numbering: Bool
        let fill: String?
    }

    static let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/decks/ui")

    func testSharedCases() throws {
        let data = try Data(contentsOf: Self.shared.appendingPathComponent("selection-cases.json"))
        let cases = try JSONDecoder().decode(File.self, from: data).cases
        XCTAssertGreaterThanOrEqual(cases.count, 27)
        for c in cases {
            let f = SlideSelectionFormat.of(state: c.state, format: c.format)
            let e = c.expect
            XCTAssertEqual(f.kind.rawValue, e.kind, c.name)
            XCTAssertEqual(f.context?.rawValue, e.context, c.name)
            XCTAssertEqual(f.phoneTabs.map(\.rawValue), e.phoneTabs, c.name)
            XCTAssertEqual(f.phoneTab.rawValue, e.phoneTab, c.name)
            XCTAssertEqual(f.editingText, e.editingText, c.name)
            XCTAssertEqual(f.font, e.font, c.name)
            XCTAssertEqual(f.size, e.size, c.name)
            XCTAssertEqual([f.bold, f.italic, f.underline, f.strike], [e.bold, e.italic, e.underline, e.strike], c.name)
            XCTAssertEqual(f.align?.rawValue, e.align, c.name)
            XCTAssertEqual([f.bullets, f.numbering], [e.bullets, e.numbering], c.name)
            XCTAssertEqual(f.fill, e.fill, c.name)
        }
    }

    /// Review Focus 1: an Aa tab that the new selection doesn't have falls back to its first tab.
    func testResolveKeepsAnExistingTabElseTheFirst() {
        XCTAssertEqual(SlidesFormatTab.resolve(.shape, in: [.text, .shape, .arrange]), .shape)
        XCTAssertEqual(SlidesFormatTab.resolve(.shape, in: [.picture, .arrange]), .picture)
        XCTAssertEqual(SlidesFormatTab.resolve(nil, in: [.slide, .design, .animate]), .slide)
        XCTAssertEqual(SlidesFormatTab.text.id, "slides.format.tab.text")
    }
}
