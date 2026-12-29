import XCTest
@testable import Senko

/// What the Photos and Videos editors' titles say and keep.
final class EditorHeaderRulesTests: XCTestCase {
    func testValidTitle() {
        XCTAssertNil(EditorHeaderRules.validTitle("  "))
        XCTAssertNil(EditorHeaderRules.validTitle(""))
        XCTAssertEqual(EditorHeaderRules.validTitle(String(repeating: "a", count: 200))?.count, 80)
        XCTAssertEqual(EditorHeaderRules.validTitle(" Trip "), "Trip")
    }

    func testSaveState() {
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: false, saved: true, failed: false), "Saved")
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: true, saved: true, failed: false), "Editing…")
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: false, saved: false, failed: true), "Not saved")
    }
}
