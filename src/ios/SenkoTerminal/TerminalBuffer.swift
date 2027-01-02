import Foundation
import SenkoTerminal

/// One of the emulator's two screens, read from the shared core: its grid, cursor, scroll
/// region and scrollback as they are now. Rows and columns are 0-based.
///
/// `grid` and `scrollback` copy the lines out on every read. Drawing goes through
/// `TerminalGridSnapshot`, which reads only the lines it needs.
final class TerminalBuffer {
    private let core: TerminalCore
    private let screen: UInt32
    let maxScrollback: Int

    init(core: TerminalCore, screen: UInt32, maxScrollback: Int) {
        self.core = core
        self.screen = screen
        self.maxScrollback = maxScrollback
    }

    private var state: StState { core.state(screen) }

    var cols: Int { Int(state.cols) }
    var rows: Int { Int(state.rows) }
    var cursorRow: Int { Int(state.cursor_row) }
    var cursorCol: Int { Int(state.cursor_col) }
    /// A character was written in the last column; the next printed character wraps first
    /// (with auto-wrap on).
    var wrapPending: Bool { state.flags & ST_WRAP_PENDING != 0 }
    /// Scroll region, inclusive.
    var scrollTop: Int { Int(state.scroll_top) }
    var scrollBottom: Int { Int(state.scroll_bottom) }
    /// Counts lines dropped from the front of `scrollback`. 0 again when scrollback is cleared.
    var scrollbackHeadIndex: Int { Int(state.head_index) }
    /// Goes up whenever scrollback is cleared.
    var scrollbackGeneration: Int { Int(truncatingIfNeeded: state.generation) }

    /// Lines scrolled off the top of the region, oldest first. Each keeps the width it had then.
    var scrollback: [[TerminalCell]] {
        let scrollback = Int(state.scrollback)
        return TerminalGridSnapshot.cells(of: core.read(screen, lines: 0..<scrollback).lines)
    }

    var grid: [[TerminalCell]] {
        let state = state
        let first = Int(state.scrollback)
        return TerminalGridSnapshot.cells(of: core.read(screen, lines: first..<first + Int(state.rows)).lines)
    }

    func clearScrollback() {
        st_clear_scrollback(core.pointer, screen)
    }
}
