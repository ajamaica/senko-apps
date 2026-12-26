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

    func testWideCharactersInALinkCountTwoColumns() {
        let shot = snapshot(cols: 40, rows: 3, "https://example.com/中文/x\r\n😀 https://example.com/中文/x end")
        XCTAssertEqual(links(shot), [TerminalGridLink(line: 0, columns: 0..<26),
                                     TerminalGridLink(line: 1, columns: 3..<29)])
    }

    func testSeveralLinksOnSeveralLines() {
        let shot = snapshot(cols: 30, rows: 6,
                            "http://a.test http://b.test\r\nnone\r\n  HTTP://C.TEST\r\nhttp://d.test")
        let all = [TerminalGridLink(line: 0, columns: 0..<13), TerminalGridLink(line: 0, columns: 14..<27),
                   TerminalGridLink(line: 2, columns: 2..<15), TerminalGridLink(line: 3, columns: 0..<13)]
        XCTAssertEqual(links(shot), all)
        XCTAssertEqual(TerminalGridLinks.links(in: shot, lines: 2..<3), [all[2]])
    }

    func testLinesWithoutHTTPAreNotSearched() {
        XCTAssertFalse(TerminalGridLinks.mayHoldLinks(in: snapshot(cols: 20, rows: 2, "h t t p htt\r\nx"), lines: 0..<2))
        XCTAssertTrue(TerminalGridLinks.mayHoldLinks(in: snapshot(cols: 20, rows: 2, "hHtTp"), lines: 0..<2))
        // The scheme itself cut by the edge of a row.
        XCTAssertTrue(TerminalGridLinks.mayHoldLinks(in: snapshot(cols: 4, rows: 3, "a ht" + "tp://b.co"), lines: 0..<1))
        let runs = TerminalGridLinks.detectorRuns
        XCTAssertEqual(links(snapshot(cols: 20, rows: 2, "main.rs")), [])
        XCTAssertEqual(TerminalGridLinks.detectorRuns, runs)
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
