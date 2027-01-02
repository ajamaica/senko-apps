import UIKit
import XCTest
@testable import Senko

/// The lines snapshot and the cells built from it for the grid renderer.
@MainActor
final class TerminalGridCellsTests: XCTestCase {

    /// What one build asked the atlas for.
    private struct SlotCall: Equatable {
        var character: Character
        var face: Int
        var width: Int
    }

    private var slotCalls: [SlotCall] = []

    private let foreground = TerminalGridCells.pack(TerminalPalette.defaultForeground)
    private let background = TerminalGridCells.pack(TerminalPalette.defaultBackground)
    private let cursorFlags = TerminalGridFlag.cursorBlock | TerminalGridFlag.cursorUnderline
        | TerminalGridFlag.cursorBar

    private func feed(_ emulator: TerminalEmulator, _ text: String) {
        emulator.feed(Data(text.utf8))
    }

    private func emulator(_ text: String) -> TerminalEmulator {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        feed(emulator, text)
        return emulator
    }

    private func build(_ snapshot: TerminalGridSnapshot, firstLine: Int = 0, rowCount: Int = 3,
                       showsCursor: Bool = true, links: [TerminalGridLink] = []) -> [TerminalGridCell] {
        var cells: [TerminalGridCell] = []
        TerminalGridCells.build(snapshot, firstLine: firstLine, rowCount: rowCount,
                                showsCursor: showsCursor, links: links,
                                slot: { scalar, face, width in
                                    slotCalls.append(SlotCall(character: Character(scalar), face: face, width: width))
                                    return TerminalAtlasSlot(x: 7, y: 9, isColour: false)
                                },
                                into: &cells)
        return cells
    }

    private func build(_ text: String, showsCursor: Bool = true,
                       links: [TerminalGridLink] = []) -> [TerminalGridCell] {
        build(TerminalGridSnapshot(emulator(text)), showsCursor: showsCursor, links: links)
    }

    func testCellLayoutIsTwentyBytes() {
        XCTAssertEqual(MemoryLayout<TerminalGridCell>.stride, 20)
    }

    func testPlainTextEmitsOneCellPerCharacterWithDefaultColours() {
        let cells = build("ab")
        XCTAssertEqual(cells.count, 3, "two characters and the cursor cell")
        XCTAssertEqual(cells.map(\.col), [0, 1, 2])
        for cell in cells.prefix(2) {
            XCTAssertEqual(cell.row, 0)
            XCTAssertEqual(cell.atlasX, 7)
            XCTAssertEqual(cell.atlasY, 9)
            XCTAssertEqual(cell.foreground, foreground)
            XCTAssertEqual(cell.background, background)
            XCTAssertEqual(cell.flags, 1 | TerminalGridFlag.hasGlyph)
        }
        XCTAssertEqual(slotCalls, [SlotCall(character: "a", face: 0, width: 1),
                                   SlotCall(character: "b", face: 0, width: 1)])
    }

    func testColourGlyphSlotIsFlagged() {
        var cells: [TerminalGridCell] = []
        TerminalGridCells.build(TerminalGridSnapshot(emulator("a")), firstLine: 0, rowCount: 1,
                                showsCursor: false, links: [],
                                slot: { _, _, _ in TerminalAtlasSlot(x: 1, y: 2, isColour: true) },
                                into: &cells)
        XCTAssertEqual(cells.map(\.flags), [1 | TerminalGridFlag.hasGlyph | TerminalGridFlag.colourGlyph])
    }

    func testBoldBrightensPaletteForeground() {
        let cells = build("\u{1B}[1;31mX", showsCursor: false)
        XCTAssertEqual(cells.map(\.foreground), [TerminalGridCells.pack(TerminalPalette.colors[9])])
        XCTAssertEqual(slotCalls, [SlotCall(character: "X", face: 1, width: 1)])
    }

    func testBoldLeavesBackgroundsAndBrightColoursAlone() {
        let cells = build("\u{1B}[1;91;41mX\u{1B}[0;1;38;5;100;42mY", showsCursor: false)
        XCTAssertEqual(cells.map(\.foreground), [TerminalGridCells.pack(TerminalPalette.colors[9]),
                                                 TerminalGridCells.pack(TerminalPalette.colors[100])])
        XCTAssertEqual(cells.map(\.background), [TerminalGridCells.pack(TerminalPalette.colors[1]),
                                                 TerminalGridCells.pack(TerminalPalette.colors[2])])
    }

    func testItalicPicksItsFaces() {
        _ = build("\u{1B}[3mi\u{1B}[1mj", showsCursor: false)
        XCTAssertEqual(slotCalls.map(\.face), [2, 3])
    }

    func testInverseHiddenAndDim() {
        let cells = build("\u{1B}[7mI\u{1B}[0;8mH\u{1B}[0;2;38;2;200;100;50;48;2;100;50;11mD",
                          showsCursor: false)
        XCTAssertEqual(cells.count, 3)
        XCTAssertEqual(cells[0].foreground, background)
        XCTAssertEqual(cells[0].background, foreground)
        XCTAssertEqual(cells[1].foreground, cells[1].background)
        XCTAssertEqual(cells[1].background, background)
        XCTAssertEqual(cells[2].background, 100 | 50 << 8 | 11 << 16 | 255 << 24)
        XCTAssertEqual(cells[2].foreground, 150 | 75 << 8 | 30 << 16 | 255 << 24)
    }

    func testWideCharacterIsOneCellOfWidthTwo() {
        let cells = build("中", showsCursor: false)
        XCTAssertEqual(cells.count, 1, "no cell for the trailer")
        XCTAssertEqual(cells.first.map { $0.flags & TerminalGridFlag.widthMask }, 2)
        XCTAssertEqual(slotCalls, [SlotCall(character: "中", face: 0, width: 2)])
    }

    func testCursorOnAWideTrailerIsItsOwnCellAfterTheWideOne() {
        let cells = build("\u{1B}[41m中\u{1B}[1;2H")
        XCTAssertEqual(cells.map(\.col), [0, 1])
        XCTAssertEqual(cells.map(\.flags), [
            2 | TerminalGridFlag.hasGlyph,
            1 | TerminalGridFlag.hasGlyph | TerminalGridFlag.cursorBlock | TerminalGridFlag.rightHalf,
        ])
        XCTAssertEqual(cells.map(\.atlasX), [7, 7])
        XCTAssertEqual(cells.map(\.atlasY), [9, 9])
        XCTAssertEqual(cells.map(\.foreground), [foreground, foreground])
        XCTAssertEqual(cells.map(\.background), Array(repeating: TerminalGridCells.pack(TerminalPalette.colors[1]),
                                                      count: 2))
        XCTAssertEqual(slotCalls, Array(repeating: SlotCall(character: "中", face: 0, width: 2), count: 2))
    }

    func testBlankCellsEmitNothingButBackgroundSpacesDo() {
        let cells = build("\u{1B}[41m  \u{1B}[0m", showsCursor: false)
        XCTAssertEqual(cells.map(\.col), [0, 1])
        for cell in cells {
            XCTAssertEqual(cell.flags & TerminalGridFlag.hasGlyph, 0)
            XCTAssertEqual(cell.background, TerminalGridCells.pack(TerminalPalette.colors[1]))
        }
        XCTAssertTrue(slotCalls.isEmpty)
    }

    func testUnderlineStrikethroughFlags() {
        let cells = build("\u{1B}[4mu\u{1B}[0;9ms", showsCursor: false)
        XCTAssertEqual(cells.map(\.flags), [
            1 | TerminalGridFlag.hasGlyph | TerminalGridFlag.underline,
            1 | TerminalGridFlag.hasGlyph | TerminalGridFlag.strikethrough,
        ])
    }

    func testCursorShapes() {
        let shapes: [(sequence: String, flag: UInt32)] = [
            ("", TerminalGridFlag.cursorBlock),
            ("\u{1B}[4 q", TerminalGridFlag.cursorUnderline),
            ("\u{1B}[6 q", TerminalGridFlag.cursorBar),
        ]
        for shape in shapes {
            let cells = build("a" + shape.sequence)
            XCTAssertEqual(cells.map(\.col), [0, 1])
            XCTAssertEqual(cells.map { $0.flags & cursorFlags }, [0, shape.flag])
            XCTAssertEqual(cells.last?.flags, 1 | shape.flag, "a blank cell with only the cursor")
        }
        XCTAssertEqual(build("a", showsCursor: false).map(\.col), [0])
        XCTAssertEqual(build("a\u{1B}[?25l").map(\.col), [0])
        XCTAssertEqual(build("ab\u{1B}[H", showsCursor: false).map { $0.flags & cursorFlags }, [0, 0])
        XCTAssertEqual(build("ab\u{1B}[H\u{1B}[?25l").map { $0.flags & cursorFlags }, [0, 0])
    }

    func testLinkCellsAreFlaggedAndTinted() {
        let cells = build("ab cd", showsCursor: false,
                          links: [TerminalGridLink(line: 0, columns: 1..<3),
                                  TerminalGridLink(line: 1, columns: 0..<5)])
        let tint = TerminalGridCells.pack(TerminalPalette.selectionTint)
        XCTAssertEqual(cells.filter { $0.row == 0 }.map(\.col), [0, 1, 2, 3, 4])
        XCTAssertEqual(cells.filter { $0.row == 0 }.map { $0.flags & TerminalGridFlag.link != 0 },
                       [false, true, true, false, false])
        XCTAssertEqual(cells.filter { $0.row == 0 }.map(\.foreground),
                       [foreground, tint, tint, foreground, foreground])
        // A link over blank cells emits them without a glyph.
        let blanks = cells.filter { $0.row == 1 }
        XCTAssertEqual(blanks.map(\.col), [0, 1, 2, 3, 4])
        XCTAssertEqual(blanks.map(\.flags), Array(repeating: 1 | TerminalGridFlag.link, count: 5))
    }

    func testRowsOutsideTheDocumentAreSkippedAndRowIsRelative() {
        let short = TerminalGridSnapshot(emulator("a\r\nb\r\nc"))
        let padded = build(short, firstLine: -2, rowCount: 6, showsCursor: false)
        XCTAssertEqual(padded.map(\.row), [2, 3, 4])

        let scrolled = TerminalGridSnapshot(emulator("0\r\n1\r\n2\r\n3\r\n4"))
        XCTAssertEqual(scrolled.gridStartLine, 2)
        XCTAssertEqual(scrolled.lineCount, 5)
        slotCalls = []
        let across = build(scrolled, firstLine: 1, rowCount: 2, showsCursor: false)
        XCTAssertEqual(across.map(\.row), [0, 1])
        XCTAssertEqual(slotCalls.map(\.character), ["1", "2"])
        // The cursor's document line counts the scrollback above the grid.
        let cursor = build(scrolled, firstLine: 3, rowCount: 4).filter { $0.flags & cursorFlags != 0 }
        XCTAssertEqual(cursor.map(\.row), [1])
        XCTAssertEqual(cursor.map(\.col), [1])
    }

    func testSnapshotIsUnaffectedByLaterOutput() {
        let emulator = emulator("0\r\n1\r\n2\r\n3")
        let snapshot = TerminalGridSnapshot(emulator)
        let lines = (0..<snapshot.lineCount).map(snapshot.line)
        XCTAssertEqual(snapshot.source, emulator.core.state().source)
        feed(emulator, "\u{1B}[H\u{1B}[2Jnew\r\n\r\n\r\n\r\n\u{1B}[3J\u{1B}[4 q")
        XCTAssertEqual((0..<snapshot.lineCount).map(snapshot.line), lines)
        XCTAssertEqual(snapshot.scrollback.count, 1)
        XCTAssertEqual(snapshot.scrollbackGeneration, 0)
        XCTAssertEqual(snapshot.cursorShape, .block)
    }

    func testASnapshotOfAnotherTerminalContinuesNothing() {
        let first = TerminalGridSnapshot(emulator("0\r\n1\r\n2\r\n3"))
        let second = TerminalGridSnapshot(emulator("0\r\n1\r\n2\r\n3"))
        XCTAssertEqual(first.linesDropped(since: first), 0)
        XCTAssertNil(second.linesDropped(since: first))
        XCTAssertFalse(second.isSameScreen(as: first))
    }

    func testAWindowHoldsOnlyItsLines() {
        let emulator = emulator((0..<8).map { "line \($0)" }.joined(separator: "\r\n"))
        let whole = TerminalGridSnapshot(emulator)
        let window = TerminalGridSnapshot(emulator, lines: 2..<5)
        XCTAssertTrue(whole.isWhole)
        XCTAssertFalse(window.isWhole)
        XCTAssertTrue(window.isSameScreen(as: whole))
        XCTAssertEqual(window.lineCount, whole.lineCount)
        XCTAssertTrue(window.holds(2..<5))
        XCTAssertFalse(window.holds(1..<5))
        XCTAssertTrue(window.holds(whole.lineCount..<whole.lineCount + 4), "lines past the end are nobody's")
        for index in 0..<whole.lineCount {
            XCTAssertEqual(window.line(index), (2..<5).contains(index) ? whole.line(index) : Array(repeating: .blank, count: 10))
        }
    }

    func testSnapshotUsesTheAlternateScreenWhenItIsActive() {
        let emulator = emulator("0\r\n1\r\n2\r\n3")
        let main = TerminalGridSnapshot(emulator)
        XCTAssertEqual(main.scrollback.count, 1)
        feed(emulator, "\u{1B}[?1049h\u{1B}[Halt")
        let alternate = TerminalGridSnapshot(emulator)
        XCTAssertEqual(alternate.source, emulator.core.state().source)
        XCTAssertNotEqual(alternate.source, main.source)
        XCTAssertNil(alternate.linesDropped(since: main))
        XCTAssertEqual(alternate.scrollback.count, 0)
        XCTAssertEqual((0..<alternate.lineCount).map { String(alternate.line($0).map(\.character)) },
                       ["alt       ", "          ", "          "])
    }
}
