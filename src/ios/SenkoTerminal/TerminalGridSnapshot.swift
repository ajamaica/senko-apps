import Foundation

/// The active buffer's lines and cursor at one moment. Later output never
/// changes it, so it can be drawn while the emulator keeps running.
struct TerminalGridSnapshot {
    /// The `TerminalBuffer` it was taken from.
    let source: ObjectIdentifier
    let scrollbackHeadIndex: Int
    let scrollbackGeneration: Int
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
        source = ObjectIdentifier(buffer)
        scrollbackHeadIndex = buffer.scrollbackHeadIndex
        scrollbackGeneration = buffer.scrollbackGeneration
        scrollback = buffer.scrollback
        grid = buffer.grid
        cursorRow = buffer.cursorRow
        cursorCol = buffer.cursorCol
        cursorShape = emulator.cursorShape
        cursorVisible = emulator.cursorVisible
    }

    /// Lines in the document: scrollback, then the grid.
    var lineCount: Int { scrollback.count + grid.count }
    /// The document line of the grid's first row.
    var gridStartLine: Int { scrollback.count }

    /// Document line `index`, in `0..<lineCount`.
    func line(_ index: Int) -> [TerminalCell] {
        index < scrollback.count ? scrollback[index] : grid[index - scrollback.count]
    }
}
