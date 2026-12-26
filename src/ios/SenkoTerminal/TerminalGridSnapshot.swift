import Foundation

/// The active buffer's lines and cursor at one moment. Later output never
/// changes it, so it can be drawn while the emulator keeps running.
struct TerminalGridSnapshot {
    /// Where a snapshot's document lines are counted from. Small enough to
    /// keep without holding on to the lines.
    struct Origin {
        /// The `TerminalBuffer` it was taken from.
        let source: ObjectIdentifier
        let scrollbackHeadIndex: Int
        let scrollbackGeneration: Int
    }

    let origin: Origin
    let scrollback: [[TerminalCell]]
    let grid: [[TerminalCell]]
    /// Grid coordinates, 0-based.
    let cursorRow: Int
    let cursorCol: Int
    let cursorShape: CursorShape
    let cursorVisible: Bool

    @MainActor
    init(_ emulator: TerminalEmulator) {
        let buffer = emulator.activeBuffer
        origin = Origin(source: ObjectIdentifier(buffer), scrollbackHeadIndex: buffer.scrollbackHeadIndex,
                        scrollbackGeneration: buffer.scrollbackGeneration)
        scrollback = buffer.scrollback
        grid = buffer.grid
        cursorRow = buffer.cursorRow
        cursorCol = buffer.cursorCol
        cursorShape = emulator.cursorShape
        cursorVisible = emulator.cursorVisible
    }

    var source: ObjectIdentifier { origin.source }
    var scrollbackHeadIndex: Int { origin.scrollbackHeadIndex }
    var scrollbackGeneration: Int { origin.scrollbackGeneration }

    /// Lines in the document: scrollback, then the grid.
    var lineCount: Int { scrollback.count + grid.count }
    /// The document line of the grid's first row.
    var gridStartLine: Int { scrollback.count }

    /// Lines the buffer dropped from its front since `earlier` was taken;
    /// every document line moved up by this many. Nil when this one does not
    /// continue it: another buffer, or a scrollback cleared in between.
    func linesDropped(since earlier: TerminalGridSnapshot) -> Int? {
        linesDropped(since: earlier.origin)
    }

    func linesDropped(since earlier: Origin) -> Int? {
        guard source == earlier.source, scrollbackGeneration == earlier.scrollbackGeneration,
              scrollbackHeadIndex >= earlier.scrollbackHeadIndex else { return nil }
        return scrollbackHeadIndex - earlier.scrollbackHeadIndex
    }

    /// The document line of the cursor or of the lowest grid row holding
    /// anything, whichever is lower.
    var contentEndLine: Int {
        let cursor = min(max(cursorRow, 0), max(grid.count - 1, 0))
        let last = grid.lastIndex { row in row.contains { $0 != .blank } } ?? 0
        return gridStartLine + max(cursor, last)
    }

    /// Document line `index`, in `0..<lineCount`.
    func line(_ index: Int) -> [TerminalCell] {
        index < scrollback.count ? scrollback[index] : grid[index - scrollback.count]
    }
}
