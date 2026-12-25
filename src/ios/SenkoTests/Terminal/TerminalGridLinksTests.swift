import XCTest
@testable import Senko

/// Where links sit in the grid's columns.
@MainActor
final class TerminalGridLinksTests: XCTestCase {
    private func snapshot(cols: Int, rows: Int, _ text: String) -> TerminalGridSnapshot {
        let emulator = TerminalEmulator(cols: cols, rows: rows)
        emulator.feed(Data(text.utf8))
        return TerminalGridSnapshot(emulator)
    }

    private func links(_ snapshot: TerminalGridSnapshot) -> [TerminalGridLink] {
        TerminalGridLinks.links(in: snapshot, lines: 0..<snapshot.lineCount)
    }

    func testLinkColumnsOnOneRow() {
        let shot = snapshot(cols: 40, rows: 3, "see http://a.test/x now\r\nand http://b.test")
        XCTAssertEqual(links(shot), [TerminalGridLink(line: 0, columns: 4..<19),
                                     TerminalGridLink(line: 1, columns: 4..<17)])
    }

    func testWrappedURLGivesOneEntryPerRow() {
        let shot = snapshot(cols: 20, rows: 4, "go https://example.com/a/very/long/path ok")
        XCTAssertEqual(links(shot), [TerminalGridLink(line: 0, columns: 3..<20),
                                     TerminalGridLink(line: 1, columns: 0..<19)])
    }

    func testWideCharactersBeforeALinkShiftItsColumns() {
        // Two wide characters take four columns; the emoji is two UTF-16 units in two columns.
        let shot = snapshot(cols: 40, rows: 2, "中文 😀 http://a.test")
        XCTAssertEqual(links(shot), [TerminalGridLink(line: 0, columns: 8..<21)])
    }

    func testURLStartingAboveTheVisibleRangeIsFound() {
        let shot = snapshot(cols: 10, rows: 6, "http://example.com/abcdefghij end")
        XCTAssertEqual(TerminalGridLinks.links(in: shot, lines: 2..<3), [TerminalGridLink(line: 2, columns: 0..<9)])
        XCTAssertEqual(TerminalGridLinks.links(in: shot, lines: -3..<1), [TerminalGridLink(line: 0, columns: 0..<10)],
                       "the range is clamped")
        XCTAssertEqual(TerminalGridLinks.links(in: shot, lines: 40..<50), [])
    }

    /// The last row asked for may hold too little of a URL to be read as one.
    func testURLContinuingBelowTheVisibleRangeIsFound() {
        let shot = snapshot(cols: 10, rows: 4, "go to htt" + "p://a.test")
        XCTAssertEqual(TerminalGridLinks.links(in: shot, lines: 0..<1), [TerminalGridLink(line: 0, columns: 6..<10)])
    }

    func testFileNamesAreNotLinks() {
        let shot = snapshot(cols: 40, rows: 3, "main.rs README.md\r\nwww.x.com a@b.co")
        XCTAssertEqual(links(shot), [])
    }
}
