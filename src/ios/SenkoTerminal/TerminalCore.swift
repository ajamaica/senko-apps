import Foundation
import SenkoTerminal

/// Lines of a screen as the shared core packs them: `count` lines from document line `first`,
/// `stride` cells each, a line's own width in `widths`.
struct TerminalLines {
    var first = 0
    var count = 0
    var stride = 0
    var cells: [StCell] = []
    var widths: [UInt32] = []

    var range: Range<Int> { first..<first + count }
}

/// Owns one terminal of the shared core (`senko_terminal.h`): the state machine that takes a
/// program's output and keeps the two screens.
final class TerminalCore {
    let pointer: OpaquePointer

    init(cols: Int, rows: Int, scrollback: Int) {
        // `st_new` clamps the size and never fails.
        pointer = st_new(UInt32(clamping: cols), UInt32(clamping: rows), UInt32(clamping: scrollback))
    }

    deinit {
        st_free(pointer)
    }

    func state(_ screen: UInt32 = ST_ACTIVE) -> StState {
        var state = StState()
        st_state(pointer, screen, &state)
        return state
    }

    /// Lines `wanted` of `screen` (all of them when nil), cut to the lines there are, and the
    /// state they belong to.
    func read(_ screen: UInt32 = ST_ACTIVE, lines wanted: Range<Int>? = nil) -> (lines: TerminalLines, state: StState) {
        var state = state(screen)
        var stride = Int(state.cols)
        var attempt = 0
        while true {
            let total = Int(state.scrollback) + Int(state.rows)
            let range = (wanted ?? 0..<total).clamped(to: 0..<total)
            var after = StState()
            var widest = 0
            var widths = [UInt32](repeating: 0, count: range.count)
            let cells = [StCell](unsafeUninitializedCapacity: range.count * stride) { buffer, initialized in
                widest = Int(st_read(pointer, screen, UInt32(range.lowerBound), UInt32(range.count), UInt32(stride),
                                     buffer.baseAddress, &widths, &after))
                initialized = range.count * stride
            }
            attempt += 1
            // Read again when the terminal changed in between, or a line kept from before a
            // resize is wider than the screen is now.
            if (after.version == state.version && widest <= stride) || attempt == 4 {
                return (TerminalLines(first: range.lowerBound, count: range.count, stride: stride, cells: cells, widths: widths), after)
            }
            state = after
            stride = max(stride, widest)
        }
    }

    /// The most UTF-8 bytes a title or an `OSC 1337` payload can be: 4096 bytes from the
    /// program, each of which may have been replaced by U+FFFD.
    private static let longestText = 3 * 4096

    var title: String {
        var bytes = [UInt8](repeating: 0, count: Self.longestText)
        let length = st_title(pointer, &bytes, bytes.count)
        return String(decoding: bytes[..<min(length, bytes.count)], as: UTF8.self)
    }

    /// The oldest reply to a device query that was not taken yet.
    func takeResponse() -> Data? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let length = st_take_response(pointer, &bytes, bytes.count)
        return length > 0 ? Data(bytes[..<length]) : nil
    }

    /// The oldest `OSC 1337` payload that was not taken yet.
    func takeNote() -> String? {
        var bytes = [UInt8](repeating: 0, count: Self.longestText)
        let length = st_take_note(pointer, &bytes, bytes.count)
        return length > 0 ? String(decoding: bytes[..<length], as: UTF8.self) : nil
    }
}
