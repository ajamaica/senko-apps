import Foundation
import XCTest
@testable import Senko

/// TF0 §3–§4 / §15.3 "Cursor and erase", "Wrap and width", "Scrolling and
/// scrollback": escape-sequence goldens against the screen grid and cursor.
@MainActor
final class TerminalScreenCharacterizationTests: XCTestCase {

    // MARK: C0 controls

    func testBackspaceStopsAtColumnZeroAndNeverWraps() {
        let t = TermProbe().feed("ab\r\n\u{08}\u{08}x")
        XCTAssertEqual(t.lines, ["ab", "x"])
        XCTAssertEqual(TermProbe().feed("abc\u{08}\u{08}Z").lines, ["aZc"])
    }

    func testLineFeedHasNoImpliedCarriageReturn() {
        let t = TermProbe().feed("ab\ncd\u{0B}ef\u{0C}g")
        XCTAssertEqual(t.lines, ["ab", "  cd", "    ef", "      g"])
    }

    func testBellShiftInOutAreIgnored() {
        XCTAssertEqual(TermProbe().feed("a\u{07}\u{0E}b\u{0F}c").lines, ["abc"])
    }

    // MARK: C1 cursor positioning

    func testCursorPositionClampsAndTreatsZeroAsOne() {
        XCTAssertEqual(TermProbe().feed(ESC + "[5;10H").cursor, [4, 9])
        XCTAssertEqual(TermProbe().feed(ESC + "[0;0H").cursor, [0, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[999;999H").cursor, [23, 79])
        XCTAssertEqual(TermProbe().feed(ESC + "[3;4f").cursor, [2, 3])
        XCTAssertEqual(TermProbe().feed(ESC + "[H").cursor, [0, 0])
    }

    // C2
    func testRelativeMovesClampToTheRow() {
        XCTAssertEqual(TermProbe().feed(ESC + "[5;10H" + ESC + "[2A" + ESC + "[3D").cursor, [2, 6])
        XCTAssertEqual(TermProbe().feed(ESC + "[1;76H" + ESC + "[10C").cursor, [0, 79])
        XCTAssertEqual(TermProbe().feed(ESC + "[1;5H" + ESC + "[99D").cursor, [0, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[5;5H" + ESC + "[0A").cursor, [3, 4], "0 counts as 1")
        XCTAssertEqual(TermProbe().feed(ESC + "[5;5H" + ESC + "[2E").cursor, [6, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[5;5H" + ESC + "[3F").cursor, [1, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[5;5H" + ESC + "[20G").cursor, [4, 19])
        XCTAssertEqual(TermProbe().feed(ESC + "[5;5H" + ESC + "[12d").cursor, [11, 4])
    }

    // C3: CUU/CUD never leave the scroll region in the direction of travel.
    func testCursorUpDownClampToMarginsEvenFromOutside() {
        XCTAssertEqual(TermProbe().feed(ESC + "[3;5r" + ESC + "[10;1H" + ESC + "[B").cursor, [4, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[3;5r" + ESC + "[1;1H" + ESC + "[A").cursor, [2, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[3;5r" + ESC + "[4;1H" + ESC + "[9A").cursor, [2, 0])
        XCTAssertEqual(TermProbe().feed(ESC + "[3;5r" + ESC + "[4;1H" + ESC + "[9B").cursor, [4, 0])
    }

    // MARK: C4 erase

    private func filled(cols: Int = 5, rows: Int = 3) -> TermProbe {
        let t = TermProbe(cols: cols, rows: rows)
        let row = String(repeating: "X", count: cols)
        t.feed(Array(repeating: row, count: rows).joined(separator: "\r\n"))
        return t
    }

    func testEraseInLine() {
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[K").screen, ["XXXXX", "XX", "XXXXX"])
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[0K").screen, ["XXXXX", "XX", "XXXXX"])
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[1K").screen, ["XXXXX", "   XX", "XXXXX"])
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[2K").screen, ["XXXXX", "", "XXXXX"])
    }

    func testEraseInDisplay() {
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[0J").screen, ["XXXXX", "XX", ""])
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[1J").screen, ["", "   XX", "XXXXX"])
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[2J").screen, ["", "", ""])
        let t = filled().feed(ESC + "[2;3H" + ESC + "[2J")
        XCTAssertEqual(t.cursor, [1, 2], "ED does not move the cursor")
        XCTAssertEqual(filled().feed(ESC + "[2;3H" + ESC + "[7J").screen, ["XXXXX", "XXXXX", "XXXXX"], "other values ignored")
    }

    func testEraseUsesDefaultBlanksNotCurrentBackground() {
        let t = filled().feed(ESC + "[44m" + ESC + "[2;1H" + ESC + "[2K")
        XCTAssertEqual(t.cell(1, 0).background, .default)
    }

    // C5
    func testEraseDisplay3ClearsScreenAndScrollback() {
        let t = TermProbe()
        t.feed(String(repeating: "line\r\n", count: 30))
        XCTAssertEqual(t.scrollback.count, 7)
        t.feed(ESC + "[3J")
        XCTAssertEqual(t.lines, [])
        XCTAssertEqual(t.scrollback.count, 0)
        XCTAssertEqual(t.buffer.scrollbackHeadIndex, 0)
    }

    // C6
    func testInsertDeleteEraseCharacters() {
        XCTAssertEqual(TermProbe().feed("abcdef" + ESC + "[1;3H" + ESC + "[2@").lines, ["ab  cdef"])
        XCTAssertEqual(TermProbe().feed("abcdef" + ESC + "[1;3H" + ESC + "[2P").lines, ["abef"])
        XCTAssertEqual(TermProbe().feed("abcdef" + ESC + "[1;3H" + ESC + "[2X").lines, ["ab  ef"])
        XCTAssertEqual(TermProbe().feed("abcdef" + ESC + "[1;3H" + ESC + "[X").lines, ["ab def"])
        XCTAssertEqual(TermProbe(cols: 6, rows: 2).feed("abcdef" + ESC + "[1;3H" + ESC + "[2@").lines, ["ab  cd"],
                       "inserted cells push the row's tail off the edge")
    }

    // C7
    func testScrollRegionAlwaysHomesCursor() {
        let t = TermProbe().feed(ESC + "[10;10H" + ESC + "[5;10r")
        XCTAssertEqual([t.buffer.scrollTop, t.buffer.scrollBottom], [4, 9])
        XCTAssertEqual(t.cursor, [0, 0])
        t.feed(ESC + "[7;7H" + ESC + "[10;5r")
        XCTAssertEqual([t.buffer.scrollTop, t.buffer.scrollBottom], [4, 9], "invalid region leaves it unchanged")
        XCTAssertEqual(t.cursor, [0, 0], "still homed")
        t.feed(ESC + "[3;0r")
        XCTAssertEqual([t.buffer.scrollTop, t.buffer.scrollBottom], [4, 9], "bottom 0 is invalid")
        t.feed(ESC + "[r")
        XCTAssertEqual([t.buffer.scrollTop, t.buffer.scrollBottom], [0, 23], "no parameters = full screen")
    }

    // C8
    func testInsertDeleteLinesInsideRegionOnly() {
        func five() -> TermProbe { TermProbe(cols: 3, rows: 5).feed("A\r\nB\r\nC\r\nD\r\nE") }
        XCTAssertEqual(five().feed(ESC + "[2;4r" + ESC + "[2;1H" + ESC + "[L").screen, ["A", "", "B", "C", "E"])
        XCTAssertEqual(five().feed(ESC + "[2;4r" + ESC + "[2;1H" + ESC + "[M").screen, ["A", "C", "D", "", "E"])
        XCTAssertEqual(five().feed(ESC + "[2;4r" + ESC + "[5;1H" + ESC + "[L").screen, ["A", "B", "C", "D", "E"],
                       "IL outside the region is a no-op")
        XCTAssertEqual(five().feed(ESC + "[2;4r" + ESC + "[1;1H" + ESC + "[2M").screen, ["A", "B", "C", "D", "E"],
                       "DL outside the region is a no-op")
        XCTAssertEqual(five().feed(ESC + "[2;4r" + ESC + "[3;1H" + ESC + "[9L").screen, ["A", "B", "", "", "E"])
    }

    func testScrollUpDownCommands() {
        func five() -> TermProbe { TermProbe(cols: 3, rows: 5).feed("A\r\nB\r\nC\r\nD\r\nE") }
        let up = five().feed(ESC + "[2S")
        XCTAssertEqual(up.screen, ["C", "D", "E", "", ""])
        XCTAssertEqual(up.scrollback, ["A", "B"])
        let down = five().feed(ESC + "[2T")
        XCTAssertEqual(down.screen, ["", "", "A", "B", "C"])
        XCTAssertEqual(down.scrollback, [])
        let region = five().feed(ESC + "[2;4r" + ESC + "[S")
        XCTAssertEqual(region.screen, ["A", "C", "D", "", "E"])
    }

    // C9
    func testSaveRestoreCursorIncludesStyle() {
        for (save, restore) in [(ESC + "7", ESC + "8"), (ESC + "[s", ESC + "[u")] {
            let t = TermProbe().feed(ESC + "[1m" + ESC + "[3;4H" + save + ESC + "[10;10H" + ESC + "[0;31m" + restore + "x")
            XCTAssertEqual(t.screen[2], "   x")
            XCTAssertEqual(t.cell(2, 3).foreground, .default)
            XCTAssertEqual(t.cell(2, 3).attributes, [.bold])
        }
        let fresh = TermProbe().feed(ESC + "[31m" + ESC + "[5;5H" + ESC + "8x")
        XCTAssertEqual(fresh.cursor, [0, 1], "nothing saved → home")
        XCTAssertEqual(fresh.cell(0, 0).foreground, .default, "nothing saved → default style")
    }

    // C11
    func testOriginModeOffsetsCUPButNotDSR() {
        let t = TermProbe().feed(ESC + "[?6h" + ESC + "[3;10r" + ESC + "[1;1H")
        XCTAssertEqual(t.cursor, [2, 0])
        t.feed(ESC + "[6n")
        XCTAssertEqual(t.replyStrings, [ESC + "[3;1R"])
        t.feed(ESC + "[99;1H")
        XCTAssertEqual(t.cursor, [23, 0], "origin-relative CUP is clamped to the screen")
        t.feed(ESC + "[5d")
        XCTAssertEqual(t.cursor, [4, 0], "VPA stays absolute")
        t.feed(ESC + "[?6l")
        XCTAssertEqual(t.cursor, [0, 0], "resetting origin mode homes")
    }

    func testOriginModeSetHomesToTopMargin() {
        let t = TermProbe().feed(ESC + "[4;10r" + ESC + "[8;8H" + ESC + "[?6h")
        XCTAssertEqual(t.cursor, [3, 0])
        t.feed(ESC + "[2;2r")
        XCTAssertEqual(t.cursor, [3, 0], "invalid DECSTBM still homes, to the top margin")
    }

    // MARK: Index / reverse index

    func testIndexReverseIndexNextLine() {
        let t = TermProbe(cols: 3, rows: 3).feed("A\r\nB\r\nC")
        t.feed(ESC + "D")
        XCTAssertEqual(t.screen, ["B", "C", ""])
        XCTAssertEqual(t.scrollback, ["A"])
        t.feed(ESC + "[1;1H" + ESC + "M")
        XCTAssertEqual(t.screen, ["", "B", "C"])
        t.feed(ESC + "[2;3H" + ESC + "E")
        XCTAssertEqual(t.cursor, [2, 0])
    }

    func testIndexBelowRegionOnLastRowDoesNothing() {
        let t = TermProbe(cols: 3, rows: 4).feed("A\r\nB\r\nC\r\nD" + ESC + "[1;2r" + ESC + "[4;1H\n")
        XCTAssertEqual(t.screen, ["A", "B", "C", "D"])
        XCTAssertEqual(t.cursor, [3, 0])
    }

    // MARK: W1–W6 wrap and width

    func testPendingWrapThenWrap() {
        let t = TermProbe(cols: 10, rows: 3).feed("0123456789")
        XCTAssertEqual(t.cursor, [0, 9])
        XCTAssertTrue(t.pendingWrap)
        t.feed("A")
        XCTAssertEqual(t.screen, ["0123456789", "A", ""])
        XCTAssertEqual(t.cursor, [1, 1])
        XCTAssertFalse(t.pendingWrap)
    }

    func testCursorMoveClearsPendingWrap() {
        let t = TermProbe(cols: 10, rows: 3).feed("0123456789\r")
        XCTAssertFalse(t.pendingWrap)
        t.feed("X")
        XCTAssertEqual(t.screen, ["X123456789", "", ""])
    }

    func testAutoWrapOffOverwritesLastColumn() {
        let t = TermProbe(cols: 10, rows: 3).feed(ESC + "[?7l" + "0123456789AB")
        XCTAssertEqual(t.screen, ["012345678B", "", ""])
        XCTAssertEqual(t.cursor, [0, 9])
        XCTAssertFalse(t.emulator.autoWrap)
    }

    func testWideCharacterAtLastColumnWraps() {
        let t = TermProbe(cols: 10, rows: 3).feed("012345678中")
        XCTAssertEqual(t.screen, ["012345678", "中·", ""])
        XCTAssertEqual(t.cursor, [1, 2])
    }

    func testWideCharacterAtLastColumnWithoutAutoWrap() {
        let t = TermProbe(cols: 10, rows: 3).feed(ESC + "[?7l" + "012345678中")
        XCTAssertEqual(t.screen, ["01234567中·", "", ""])
        XCTAssertEqual(t.cursor, [0, 9])
    }

    func testWideTrailerKeepsStyle() {
        let t = TermProbe().feed(ESC + "[1;32m中")
        XCTAssertEqual(t.cell(0, 1).foreground, .indexed(2))
        XCTAssertEqual(t.cell(0, 1).attributes, [.bold])
        XCTAssertTrue(t.cell(0, 1).isWideTrailer)
    }

    // W4: widths as the cursor advance shows them.
    func testCharacterWidths() {
        let cases: [(String, Int)] = [
            ("A", 1), ("中", 2), ("한", 2), ("😀", 2), ("é", 1), ("あ", 2), ("Ａ", 2),
            ("❤", 2), ("☀", 2), ("☕", 2), ("⚡", 2), ("✅", 2), ("✨", 2), ("⭐", 2),
            ("→", 1), ("─", 1), ("α", 1), ("\u{1F3FB}", 2),
        ]
        for (text, width) in cases {
            XCTAssertEqual(TermProbe().feed(text).cursor, [0, width], "width of \(text)")
        }
    }

    func testCombiningMarksAndJoinersTakeTheirOwnCells() {
        XCTAssertEqual(TermProbe().feed("e\u{0301}").cursor, [0, 2])
        XCTAssertEqual(TermProbe().feed("\u{2764}\u{FE0F}").cursor, [0, 3], "VS16 is its own 1-cell print")
        XCTAssertEqual(TermProbe().feed("👨\u{200D}👩").cursor, [0, 5], "ZWJ sequences print scalar by scalar")
    }

    // W5
    func testTabStops() {
        XCTAssertEqual(TermProbe().feed("\tX").lines, ["        X"])
        XCTAssertEqual(TermProbe().feed("abc\t").cursor, [0, 8])
        XCTAssertEqual(TermProbe().feed(ESC + "[3I").cursor, [0, 24])
        XCTAssertEqual(TermProbe().feed(ESC + "[I").cursor, [0, 8])
        XCTAssertEqual(TermProbe().feed(ESC + "[1;79H\t").cursor, [0, 79])
        XCTAssertEqual(TermProbe().feed(ESC + "[1;80H\t").cursor, [0, 79])
        XCTAssertEqual(TermProbe().feed(ESC + "H\tX").lines, ["        X"], "HTS is ignored")
    }

    // W6 / R5: overwriting half of a wide character leaves an orphan.
    func testOverwritingWideCharacterHalfLeavesOrphan() {
        let t = TermProbe().feed("中" + ESC + "[1;2HZ")
        XCTAssertEqual(t.lines, ["中Z"])
        XCTAssertEqual(t.cell(0, 0).width, 2)
        let lead = TermProbe().feed("中" + ESC + "[1;1HZ")
        XCTAssertEqual(lead.lines, ["Z·"])
    }

    // MARK: S1–S6 scrolling, scrollback, alternate screen, resize, reset

    func testScrollbackCapIs2000AndDropsOldest() {
        let t = TermProbe()
        t.feed((1...2100).map { "L\($0)" }.joined(separator: "\r\n"))
        XCTAssertEqual(t.scrollback.count, 2000)
        // Visible rows are L2077…L2100, so the oldest kept line is 2000 above L2077.
        XCTAssertEqual(t.screen.first, "L2077")
        XCTAssertEqual(t.scrollback.first, "L77")
        XCTAssertEqual(t.scrollback.last, "L2076")
        XCTAssertEqual(t.buffer.scrollbackHeadIndex, 76)
        XCTAssertEqual(t.buffer.maxScrollback, 2000)
    }

    func testScrollbackKeepsSavedWidth() {
        let t = TermProbe(cols: 10, rows: 2).feed("abc\r\ndef\r\nghi")
        t.emulator.resize(cols: 4, rows: 2)
        XCTAssertEqual(t.buffer.scrollback.first?.count, 10)
    }

    // S2 / R7: lines scrolled out of a partial region still feed scrollback.
    func testPartialRegionScrollFeedsScrollbackToday() {
        let t = TermProbe()
        t.feed((1...24).map { "R\($0)" }.joined(separator: "\r\n"))
        t.feed(ESC + "[2;23r" + ESC + "[23;1H" + String(repeating: "\n", count: 5))
        XCTAssertEqual(t.scrollback, ["R2", "R3", "R4", "R5", "R6"])
        XCTAssertEqual(t.screen.first, "R1")
        XCTAssertEqual(t.screen.last, "R24")
    }

    // S3
    func testAlternateScreen1049RestoresPrimaryAndCursor() {
        let t = TermProbe(cols: 10, rows: 4)
        t.feed("prim\r\nary" + ESC + "[?1049h")
        XCTAssertTrue(t.emulator.isAlternateActive)
        XCTAssertEqual(t.screen, ["", "", "", ""])
        XCTAssertEqual(t.cursor, [0, 0])
        t.feed("alt\r\n\r\n\r\n\r\n\r\nmore")
        XCTAssertEqual(t.emulator.alternateBuffer.scrollback.count, 0)
        t.feed(ESC + "[?1049l")
        XCTAssertFalse(t.emulator.isAlternateActive)
        XCTAssertEqual(t.screen, ["prim", "ary", "", ""])
        XCTAssertEqual(t.cursor, [1, 3])
        XCTAssertEqual(t.scrollback, [])
    }

    func testAlternateScreen1049ClearsOnReentry() {
        let t = TermProbe(cols: 6, rows: 2).feed(ESC + "[?1049hX" + ESC + "[?1049l" + ESC + "[?1049h")
        XCTAssertEqual(t.screen, ["", ""])
    }

    // S4
    func testAlternateScreen47KeepsContentAndDoesNotSaveCursor() {
        let t = TermProbe(cols: 6, rows: 2)
        t.feed(ESC + "[?47hX" + ESC + "[?47l")
        XCTAssertEqual(t.screen, ["", ""])
        t.feed(ESC + "[?47h")
        XCTAssertEqual(t.screen, ["X", ""])
        XCTAssertEqual(t.cursor, [0, 0], "entering homes the alternate cursor")
        let c = TermProbe(cols: 6, rows: 2).feed("ab" + ESC + "[?1047h" + ESC + "[2;3H" + ESC + "[?1047l")
        XCTAssertEqual(c.cursor, [0, 2], "primary keeps its own cursor")
    }

    func testMode1048SavesAndRestoresCursor() {
        let t = TermProbe().feed(ESC + "[4;4H" + ESC + "[?1048h" + ESC + "[9;9H" + ESC + "[?1048l")
        XCTAssertEqual(t.cursor, [3, 3])
    }

    // S5
    func testResizeKeepsTopLeftWithoutReflow() {
        let t = TermProbe(cols: 80, rows: 24)
        t.feed(String(repeating: "x", count: 50) + ESC + "[20;1Hbottom")
        let v0 = t.emulator.version
        t.emulator.resize(cols: 40, rows: 10)
        XCTAssertEqual(t.emulator.version, v0 &+ 1)
        XCTAssertEqual(t.screen.count, 10)
        XCTAssertEqual(t.screen[0], String(repeating: "x", count: 40))
        XCTAssertEqual(t.cursor, [9, 6], "cursor clamped")
        t.emulator.resize(cols: 80, rows: 24)
        XCTAssertEqual(t.screen[0], String(repeating: "x", count: 40))
        XCTAssertEqual(t.lines.count, 1, "rows below the old height are lost, not scrolled back")
        XCTAssertEqual(t.scrollback, [])
        XCTAssertEqual([t.buffer.scrollTop, t.buffer.scrollBottom], [0, 23])
    }

    func testResizeIgnoresNoOpAndNonPositive() {
        let t = TermProbe()
        let v0 = t.emulator.version
        t.emulator.resize(cols: 80, rows: 24)
        t.emulator.resize(cols: 0, rows: 10)
        t.emulator.resize(cols: 10, rows: -1)
        XCTAssertEqual(t.emulator.version, v0)
        XCTAssertEqual([t.emulator.cols, t.emulator.rows], [80, 24])
    }

    // TF1 hardening: sizes are capped and never below one cell.
    func testResizeAndInitClampSize() {
        let t = TermProbe()
        t.emulator.resize(cols: Int.max, rows: 1_000_000)
        XCTAssertEqual([t.emulator.cols, t.emulator.rows], [TerminalEmulator.maxColumns, TerminalEmulator.maxRows])
        t.feed(ESC + "[99999;99999H*")
        XCTAssertEqual(t.buffer.cursorRow, TerminalEmulator.maxRows - 1)

        let tiny = TerminalEmulator(cols: 0, rows: -5)
        XCTAssertEqual([tiny.cols, tiny.rows], [1, 1])
        tiny.feed(Data("ab\r\nc".utf8))
        XCTAssertEqual(tiny.activeBuffer.grid[0][0].character, "c")
    }

    func testVersionBumpsOncePerFeed() {
        let t = TermProbe()
        let v0 = t.emulator.version
        t.feed("a\r\nb" + ESC + "[2J" + ESC + "[31mc")
        XCTAssertEqual(t.emulator.version, v0 &+ 1)
        t.feed("")
        XCTAssertEqual(t.emulator.version, v0 &+ 2)
    }

    // S6
    func testFullResetKeepsTitleOnly() {
        let t = TermProbe()
        t.feed(ESC + "]0;keep\u{07}" + ESC + "[?1h" + ESC + "[?7l" + ESC + "[?25l" + ESC + "[?2004h" + ESC + "=")
        t.feed(ESC + "[?6h" + ESC + "[5 q" + ESC + "[31m" + String(repeating: "x\r\n", count: 30) + ESC + "[?1049h")
        t.feed(ESC + "c")
        XCTAssertEqual(t.emulator.title, "keep")
        XCTAssertFalse(t.emulator.applicationCursorKeys)
        XCTAssertTrue(t.emulator.autoWrap)
        XCTAssertTrue(t.emulator.cursorVisible)
        XCTAssertFalse(t.emulator.bracketedPaste)
        XCTAssertFalse(t.emulator.applicationKeypad)
        XCTAssertFalse(t.emulator.originMode)
        XCTAssertEqual(t.emulator.cursorShape, .block)
        XCTAssertFalse(t.emulator.isAlternateActive)
        XCTAssertEqual(t.lines, [])
        XCTAssertEqual(t.scrollback, [])
        XCTAssertEqual(t.emulator.scrollOffset, 0)
        t.feed("y")
        XCTAssertEqual(t.cell(0, 0).foreground, .default)
    }

    func testInitialStateIs80x24() {
        let t = TerminalEmulator()
        XCTAssertEqual([t.cols, t.rows], [80, 24])
        XCTAssertEqual(t.primaryBuffer.maxScrollback, 2000)
        XCTAssertEqual(t.alternateBuffer.maxScrollback, 0)
        XCTAssertTrue(t.autoWrap)
        XCTAssertTrue(t.cursorVisible)
        XCTAssertEqual(t.cursorShape, .block)
    }
}
