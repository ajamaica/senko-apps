import Foundation
import XCTest
@testable import Senko

/// TF0 §3.4–§3.7 / §15.3 "SGR" and C10: attributes, DEC modes, cursor shape
/// and the four device replies sent back as terminal input.
@MainActor
final class TerminalModesCharacterizationTests: XCTestCase {

    // MARK: Replies (C10)

    func testTheFourDeviceReplies() {
        let t = TermProbe().feed(ESC + "[5;10H" + ESC + "[6n")
        XCTAssertEqual(t.replyStrings, [ESC + "[5;10R"])
        XCTAssertEqual(TermProbe().feed(ESC + "[5n").replyStrings, [ESC + "[0n"])
        XCTAssertEqual(TermProbe().feed(ESC + "[c").replyStrings, [ESC + "[?62;22c"])
        XCTAssertEqual(TermProbe().feed(ESC + "[0c").replyStrings, [ESC + "[?62;22c"])
        XCTAssertEqual(TermProbe().feed(ESC + "[>c").replyStrings, [ESC + "[>0;0;0c"])
        XCTAssertEqual(TermProbe().feed(ESC + "[>1;2c").replyStrings, [ESC + "[>0;0;0c"])
    }

    func testQueriesWithoutReply() {
        let t = TermProbe()
        for q in ["[1c", "[4n", "[>q", "[>0m", "[=1c", "[18t", "[?u", "[x"] { t.feed(ESC + q) }
        XCTAssertEqual(t.replyStrings, [])
        XCTAssertEqual(t.lines, [])
    }

    func testRepliesKeepOrderWithinOneFeed() {
        let t = TermProbe().feed(ESC + "[5n" + ESC + "[2;3H" + ESC + "[6n" + ESC + "[c")
        XCTAssertEqual(t.replyStrings, [ESC + "[0n", ESC + "[2;3R", ESC + "[?62;22c"])
    }

    func testCursorReportUsesPendingWrapColumn() {
        let t = TermProbe(cols: 10, rows: 3).feed("0123456789" + ESC + "[6n")
        XCTAssertEqual(t.replyStrings, [ESC + "[1;10R"])
    }

    // MARK: SGR (G1–G4)

    func testBoldAndBasicColors() {
        let t = TermProbe().feed(ESC + "[1;31mX")
        XCTAssertEqual(t.cell(0, 0).foreground, .indexed(1))
        XCTAssertEqual(t.cell(0, 0).attributes, [.bold])
        let all = TermProbe().feed(ESC + "[1;2;3;4;5;7;8;9mX")
        XCTAssertEqual(all.cell(0, 0).attributes,
                       [.bold, .dim, .italic, .underline, .blink, .inverse, .hidden, .strikethrough])
        XCTAssertEqual(TermProbe().feed(ESC + "[21mX").cell(0, 0).attributes, [.underline])
    }

    func testPaletteRanges() {
        let t = TermProbe().feed(ESC + "[37;40ma" + ESC + "[90;107mb" + ESC + "[39;49mc")
        XCTAssertEqual(t.cell(0, 0).foreground, .indexed(7))
        XCTAssertEqual(t.cell(0, 0).background, .indexed(0))
        XCTAssertEqual(t.cell(0, 1).foreground, .indexed(8))
        XCTAssertEqual(t.cell(0, 1).background, .indexed(15))
        XCTAssertEqual(t.cell(0, 2).foreground, .default)
        XCTAssertEqual(t.cell(0, 2).background, .default)
    }

    // G2
    func testExtendedColors() {
        let t = TermProbe().feed(ESC + "[38;5;196mX" + ESC + "[48;2;1;2;3mY")
        XCTAssertEqual(t.cell(0, 0).foreground, .indexed(196))
        XCTAssertEqual(t.cell(0, 1).background, .rgb(1, 2, 3))
        XCTAssertEqual(t.cell(0, 1).foreground, .indexed(196))
        let clamped = TermProbe().feed(ESC + "[38;5;999mX")
        XCTAssertEqual(clamped.cell(0, 0).foreground, .indexed(255))
    }

    func testTrueColorComponentsClamp() {
        let t = TermProbe().feed(ESC + "[38;2;300;10;999mX")
        XCTAssertEqual(t.cell(0, 0).foreground, .rgb(255, 10, 255))
    }

    // G3: malformed extended colors.
    func testMalformedExtendedColors() {
        // `38` alone: ignored.
        XCTAssertEqual(TermProbe().feed(ESC + "[31m" + ESC + "[38mX").cell(0, 0).foreground, .indexed(1))
        // `38;5` with no index: pair consumed, colour unchanged.
        XCTAssertEqual(TermProbe().feed(ESC + "[31m" + ESC + "[38;5mX").cell(0, 0).foreground, .indexed(1))
        // `38;2;10`: pair consumed, the 10 is then read as an ordinary code (ignored).
        let short = TermProbe().feed(ESC + "[31m" + ESC + "[38;2;10mX")
        XCTAssertEqual(short.cell(0, 0).foreground, .indexed(1))
        // `38;2;1;4`: pair consumed; 1 → bold, 4 → underline.
        let leftover = TermProbe().feed(ESC + "[38;2;1;4mX")
        XCTAssertEqual(leftover.cell(0, 0).attributes, [.bold, .underline])
        XCTAssertEqual(leftover.cell(0, 0).foreground, .default)
        // `38;3;4`: only 38 consumed; 3 → italic, 4 → underline.
        let unknown = TermProbe().feed(ESC + "[38;3;4mX")
        XCTAssertEqual(unknown.cell(0, 0).attributes, [.italic, .underline])
    }

    // G4
    func testAttributeResets() {
        let t = TermProbe().feed(ESC + "[7;8;2mX" + ESC + "[22;27;28mY")
        XCTAssertEqual(t.cell(0, 0).attributes, [.inverse, .hidden, .dim])
        XCTAssertEqual(t.cell(0, 1).attributes, [])
        let b = TermProbe().feed(ESC + "[1;2;3;4;5;9m" + ESC + "[22;23;24;25;29mX")
        XCTAssertEqual(b.cell(0, 0).attributes, [])
        XCTAssertEqual(TermProbe().feed(ESC + "[1;31;44m" + ESC + "[mX").cell(0, 0), TermProbe().feed("X").cell(0, 0))
    }

    func testUnsupportedSGRCodesAreIgnored() {
        let t = TermProbe().feed(ESC + "[1m" + ESC + "[6;53;58;59mX")
        XCTAssertEqual(t.cell(0, 0).attributes, [.bold])
    }

    // MARK: DEC private modes (G5, G6)

    func testCursorKeysAndVisibility() {
        let t = TermProbe().feed(ESC + "[?1;25h")
        XCTAssertTrue(t.emulator.applicationCursorKeys)
        XCTAssertTrue(t.emulator.cursorVisible)
        t.feed(ESC + "[?1;25l")
        XCTAssertFalse(t.emulator.applicationCursorKeys)
        XCTAssertFalse(t.emulator.cursorVisible)
        t.feed(ESC + "[?2004h")
        XCTAssertTrue(t.emulator.bracketedPaste)
        t.feed(ESC + "[?12h" + ESC + "[?1000h" + ESC + "[?2026h" + ESC + "[?1004h")
        XCTAssertEqual(t.lines, [])
    }

    func testKeypadModeIsTracked() {
        let t = TermProbe().feed(ESC + "=")
        XCTAssertTrue(t.emulator.applicationKeypad)
        t.feed(ESC + ">")
        XCTAssertFalse(t.emulator.applicationKeypad)
    }

    func testCursorShapes() {
        let expected: [(String, CursorShape)] = [
            ("5", .bar), ("6", .bar), ("3", .underline), ("4", .underline),
            ("0", .block), ("1", .block), ("2", .block),
        ]
        let t = TermProbe()
        for (n, shape) in expected {
            t.feed(ESC + "[\(n) q")
            XCTAssertEqual(t.emulator.cursorShape, shape, "DECSCUSR \(n)")
        }
        t.feed(ESC + "[5 q" + ESC + "[9 q")
        XCTAssertEqual(t.emulator.cursorShape, .bar, "unknown values ignored")
        t.feed(ESC + "[2q")
        XCTAssertEqual(t.emulator.cursorShape, .bar, "needs the space intermediate")
    }

    func testModesAreGlobalAcrossBuffers() {
        let t = TermProbe().feed(ESC + "[?1h" + ESC + "[?1049h")
        XCTAssertTrue(t.emulator.applicationCursorKeys)
        t.feed(ESC + "[?1l" + ESC + "[?1049l")
        XCTAssertFalse(t.emulator.applicationCursorKeys)
    }

    // G6 / R4 quirks: the DECRQM reset is fixed in TF1; the kitty-pop and
    // DECALN quirks below are kept as today's contract.
    func testQuestionPrefixWithOtherFinalIsIgnored() {
        let t = TermProbe().feed(ESC + "[?1h" + ESC + "[?1$p")
        XCTAssertTrue(t.emulator.applicationCursorKeys)
    }

    func testDECRQMShouldNotResetModes() {
        let t = TermProbe().feed(ESC + "[?1h" + ESC + "[?1$p")
        XCTAssertTrue(t.emulator.applicationCursorKeys)
    }

    func testKittyPopRestoresCursorToday() {
        let t = TermProbe().feed(ESC + "[3;3H" + ESC + "7" + ESC + "[9;9H" + ESC + "[<u")
        XCTAssertEqual(t.cursor, [2, 2])
    }

    func testDECALNRestoresCursorToday() {
        let t = TermProbe().feed(ESC + "[3;3H" + ESC + "7" + ESC + "[9;9H" + ESC + "#8")
        XCTAssertEqual(t.cursor, [2, 2])
        XCTAssertEqual(t.lines, [])
    }

    // G7
    func testNoLineDrawingCharset() {
        XCTAssertEqual(TermProbe().feed(ESC + "(0qx" + ESC + "(B").lines, ["qx"])
        XCTAssertEqual(TermProbe().feed(ESC + ")0\u{0E}q\u{0F}").lines, ["q"])
    }

    // MARK: Scroll offset

    func testScrollOffsetClampsToScrollback() {
        let t = TermProbe(cols: 4, rows: 2).feed("a\r\nb\r\nc\r\nd")
        XCTAssertEqual(t.scrollback.count, 2)
        t.emulator.scrollOffset = 10
        XCTAssertEqual(t.emulator.scrollOffset, 2)
        t.emulator.scrollOffset = -3
        XCTAssertEqual(t.emulator.scrollOffset, 0)
    }
}
