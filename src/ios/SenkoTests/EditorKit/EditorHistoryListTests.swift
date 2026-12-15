import XCTest
@testable import Senko

/// The shared History rows (Photos and Videos): row 0 is the base, k is the state after past[k-1], and the redo steps
/// (next redo first) follow the current one.
final class EditorHistoryListTests: XCTestCase {
    func testRowsPutBaseFirstAndRedoAfterCurrent() {
        let rows = EditorHistoryRow.rows(past: ["A", "B"], redo: ["C", "D"], base: "Opened", label: { $0 })
        XCTAssertEqual(rows.map(\.index), [0, 1, 2, 3, 4])
        XCTAssertEqual(rows.map(\.state), [.past, .past, .current, .redo, .redo])
        XCTAssertEqual(rows.map(\.label), ["Opened", "A", "B", "C", "D"])
        XCTAssertEqual(rows.map(\.isBase), [true, false, false, false, false])
        XCTAssertEqual(rows.map(\.senko), [false, false, false, false, false])
    }

    func testEmptyHistoryIsOnlyTheCurrentBase() {
        let rows = EditorHistoryRow.rows(past: [], redo: [], base: "Opened", label: { $0 })
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].state, .current)
        XCTAssertTrue(rows[0].isBase)
        XCTAssertEqual(rows[0].label, "Opened")
    }

    func testRedoOnlyKeepsTheBaseCurrent() {
        let rows = EditorHistoryRow.rows(past: [], redo: ["C"], base: "Opened", label: { $0 })
        XCTAssertEqual(rows.map(\.state), [.current, .redo])
        XCTAssertEqual(rows.map(\.index), [0, 1])
    }

    func testLabelMapAndSenkoFlagApplyToStepsNotTheBase() {
        let rows = EditorHistoryRow.rows(past: ["Senko Edit", "Trim"], redo: [], base: "Opened",
                                         label: { $0.uppercased() }, senko: { $0 == "Senko Edit" })
        XCTAssertEqual(rows.map(\.label), ["Opened", "SENKO EDIT", "TRIM"])
        XCTAssertEqual(rows.map(\.senko), [false, true, false])
    }
}
