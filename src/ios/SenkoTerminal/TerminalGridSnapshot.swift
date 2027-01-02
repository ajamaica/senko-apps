import Foundation
import SenkoTerminal

/// The active screen's lines and cursor at one moment. Later output never
/// changes it, so it can be drawn while the emulator keeps running.
///
/// It holds either every line or only the ones asked for: a frame reads the lines it draws,
/// whatever the length of the scrollback.
struct TerminalGridSnapshot {
    /// Where a snapshot's document lines are counted from. Small enough to
    /// keep without holding on to the lines.
    struct Origin {
        /// The terminal and the screen of it that it was taken from (`StState.terminal`,
        /// `StState.source`).
        let terminal: UInt64
        let source: UInt64
        let scrollbackHeadIndex: Int
        let scrollbackGeneration: Int
    }

    let origin: Origin
    /// The terminal's count of changes when it was taken (`StState.version`): two snapshots
    /// of one terminal with the same count are of the same screen.
    let version: UInt64
    /// Lines of scrollback, and rows and columns of the grid.
    let scrollbackCount: Int
    let rowCount: Int
    let cols: Int
    /// Grid coordinates, 0-based.
    let cursorRow: Int
    let cursorCol: Int
    let cursorShape: CursorShape
    let cursorVisible: Bool
    /// The document line of the cursor or of the lowest grid row holding
    /// anything, whichever is lower.
    let contentEndLine: Int
    /// The lines it holds. Any other line reads as blank.
    let held: TerminalLines

    /// Every line of the screen.
    @MainActor
    init(_ emulator: TerminalEmulator) {
        self.init(emulator.core.read())
    }

    /// Only `lines` of the screen (document lines; those past the end are left out).
    @MainActor
    init(_ emulator: TerminalEmulator, lines: Range<Int>) {
        self.init(emulator.core.read(lines: lines))
    }

    private init(_ read: (lines: TerminalLines, state: StState)) {
        let state = read.state
        origin = Origin(terminal: state.terminal, source: state.source, scrollbackHeadIndex: Int(state.head_index),
                        scrollbackGeneration: Int(truncatingIfNeeded: state.generation))
        version = state.version
        scrollbackCount = Int(state.scrollback)
        rowCount = Int(state.rows)
        cols = Int(state.cols)
        cursorRow = Int(state.cursor_row)
        cursorCol = Int(state.cursor_col)
        cursorShape = CursorShape(core: state.cursor_shape)
        cursorVisible = state.flags & ST_CURSOR_VISIBLE != 0
        contentEndLine = Int(state.scrollback) + Int(state.content_end_row)
        // Lines the state no longer has (it changed while they were read) are not held.
        var lines = read.lines
        let total = Int(state.scrollback) + Int(state.rows)
        if lines.first + lines.count > total {
            lines.count = max(0, total - lines.first)
        }
        held = lines
    }

    var source: UInt64 { origin.source }
    var scrollbackHeadIndex: Int { origin.scrollbackHeadIndex }
    var scrollbackGeneration: Int { origin.scrollbackGeneration }

    /// Lines in the document: scrollback, then the grid.
    var lineCount: Int { scrollbackCount + rowCount }
    /// The document line of the grid's first row.
    var gridStartLine: Int { scrollbackCount }
    var isWhole: Bool { held.count == lineCount }

    /// Whether `other` is of the same screen as it was then: only the lines held can differ.
    func isSameScreen(as other: TerminalGridSnapshot) -> Bool {
        origin.terminal == other.origin.terminal && version == other.version
    }

    /// Whether it holds all of `lines` that the document has.
    func holds(_ lines: Range<Int>) -> Bool {
        let wanted = lines.clamped(to: 0..<lineCount)
        return wanted.isEmpty || (wanted.lowerBound >= held.first && wanted.upperBound <= held.first + held.count)
    }

    var scrollback: [[TerminalCell]] { (0..<scrollbackCount).map(line) }
    var grid: [[TerminalCell]] { (scrollbackCount..<lineCount).map(line) }

    /// Lines the buffer dropped from its front since `earlier` was taken;
    /// every document line moved up by this many. Nil when this one does not
    /// continue it: another buffer, or a scrollback cleared in between.
    func linesDropped(since earlier: TerminalGridSnapshot) -> Int? {
        linesDropped(since: earlier.origin)
    }

    func linesDropped(since earlier: Origin) -> Int? {
        guard origin.terminal == earlier.terminal, source == earlier.source, scrollbackGeneration == earlier.scrollbackGeneration,
              scrollbackHeadIndex >= earlier.scrollbackHeadIndex else { return nil }
        return scrollbackHeadIndex - earlier.scrollbackHeadIndex
    }

    /// Document line `index`, in `0..<lineCount`.
    func line(_ index: Int) -> [TerminalCell] {
        withCells(index) { cells in
            cells.isEmpty && !held.range.contains(index) ? Array(repeating: .blank, count: cols) : cells.map(TerminalCell.init)
        }
    }

    /// The packed cells of document line `index`; none for a line it does not hold.
    func withCells<Result>(_ index: Int, _ body: (UnsafeBufferPointer<StCell>) -> Result) -> Result {
        held.cells.withUnsafeBufferPointer { body(Self.cells(of: held, line: index, in: $0)) }
    }

    /// All the held lines at once, for a loop over many of them: `line` gives those of one
    /// document line, none for a line that is not held.
    func withLines<Result>(_ body: (_ line: (Int) -> UnsafeBufferPointer<StCell>) -> Result) -> Result {
        held.cells.withUnsafeBufferPointer { all in
            body { Self.cells(of: held, line: $0, in: all) }
        }
    }

    private static func cells(of lines: TerminalLines, line index: Int,
                              in all: UnsafeBufferPointer<StCell>) -> UnsafeBufferPointer<StCell> {
        let row = index - lines.first
        guard row >= 0, row < lines.count else { return UnsafeBufferPointer(start: nil, count: 0) }
        let width = min(Int(lines.widths[row]), lines.stride)
        return UnsafeBufferPointer(rebasing: all[row * lines.stride..<row * lines.stride + width])
    }

    /// Every line of `lines` as cells.
    static func cells(of lines: TerminalLines) -> [[TerminalCell]] {
        lines.cells.withUnsafeBufferPointer { all in
            (lines.first..<lines.first + lines.count).map { cells(of: lines, line: $0, in: all).map(TerminalCell.init) }
        }
    }
}
