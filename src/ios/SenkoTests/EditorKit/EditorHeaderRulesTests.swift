import XCTest
@testable import Senko

/// The shared editor header rules (Photos and Videos): Done leads, one capsule of items trails, Redo folds into ⋯ when
/// the bar is narrow, Share never folds.
final class EditorHeaderRulesTests: XCTestCase {
    func testRedoMinWidthMatchesImages() {
        XCTAssertEqual(EditorHeaderRules.redoMinWidth(itemCount: 5), 364)
        XCTAssertEqual(EditorHeaderRules.redoMinWidth(itemCount: 5), ImagesChrome.redoMinWidth)
        XCTAssertEqual(EditorHeaderRules.pillWidth(5), 5 * 48 + 16)
    }

    func testFourItemsFoldRedoBelow316() {
        let all: [EditorHeaderItem] = [.undo, .redo, .share, .more]
        XCTAssertEqual(EditorHeaderRules.redoMinWidth(itemCount: 4), 316)
        XCTAssertEqual(EditorHeaderRules.items(all, width: 315), [.undo, .share, .more])
        XCTAssertEqual(EditorHeaderRules.items(all, width: 316), all)
    }

    func testShareNeverFolds() {
        for all: [EditorHeaderItem] in [[.undo, .redo, .share, .more], [.undo, .redo, .ask, .share, .more]] {
            XCTAssertTrue(EditorHeaderRules.items(all, width: 200).contains(.share))
            XCTAssertTrue(EditorHeaderRules.items(all, width: 0).contains(.share))
        }
    }

    @MainActor
    func testDoneLabelRule() {
        let english = EditorHeaderRules.doneLabelWidth("Done")
        XCTAssertTrue(EditorHeaderRules.doneShowsLabel(width: 402, labelWidth: english, itemCount: 4))
        let german = EditorHeaderRules.doneLabelWidth("Fertig")
        XCTAssertGreaterThan(german, english)
        // "Fertig" (measured, ~48pt) beside Images' five items at 375 needs 422pt: checkmark only. Beside four items
        // (Videos) it needs 32 + label + 62.4 + 24 + 208 ≈ 374pt, so it fits at 375 by the same rule.
        XCTAssertFalse(EditorHeaderRules.doneShowsLabel(width: 375, labelWidth: german, itemCount: 5))
        XCTAssertEqual(EditorHeaderRules.doneShowsLabel(width: 375, labelWidth: german, itemCount: 4),
                       2 * 16 + german + 62.4 + 24 + EditorHeaderRules.pillWidth(4) <= 375)
        XCTAssertFalse(EditorHeaderRules.doneShowsLabel(width: 360, labelWidth: german, itemCount: 4))
        // Images' five items: English needs 416pt, as ImagesChrome pins.
        XCTAssertFalse(EditorHeaderRules.doneShowsLabel(width: 402, labelWidth: english, itemCount: 5))
        XCTAssertEqual(EditorHeaderRules.doneShowsLabel(width: 416, labelWidth: english, itemCount: 5),
                       ImagesChrome.doneShowsLabel(width: 416, labelWidth: english))
    }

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

    func testHeaderWidthFromSafeArea() {
        XCTAssertEqual(EditorHeaderRules.headerWidth(window: 852, leading: 59, trailing: 59), 734)
        XCTAssertEqual(EditorHeaderRules.headerWidth(window: 10, leading: 20, trailing: 20), 0)
    }
}
