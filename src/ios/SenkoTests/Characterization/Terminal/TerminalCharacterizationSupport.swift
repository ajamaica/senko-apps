import Foundation
import XCTest
@testable import Senko

/// A terminal under test: bytes in, screen grid / cursor / modes / replies out.
///
/// The screen is read back the way the spec's fixture format writes it: one
/// string per row, trailing blanks trimmed, `·` for the right half of a wide
/// character. Nothing here restates how the emulator computes a result.
@MainActor
final class TermProbe {
    let emulator: TerminalEmulator
    private(set) var replies: [Data] = []

    init(cols: Int = 80, rows: Int = 24) {
        emulator = TerminalEmulator(cols: cols, rows: rows)
        emulator.onResponse = { [weak self] data in self?.replies.append(data) }
    }

    /// Feeds one chunk; `\u{1B}` etc. in the string are sent as their UTF-8 bytes.
    @discardableResult
    func feed(_ text: String) -> TermProbe {
        emulator.feed(Data(text.utf8))
        return self
    }

    @discardableResult
    func feed(bytes: [UInt8]) -> TermProbe {
        emulator.feed(Data(bytes))
        return self
    }

    var buffer: TerminalBuffer { emulator.activeBuffer }

    /// Rows as text, trailing spaces trimmed, `·` for a wide trailer.
    var screen: [String] {
        buffer.grid.map(Self.render)
    }

    /// Screen rows with trailing empty rows dropped.
    var lines: [String] {
        var out = screen
        while let last = out.last, last.isEmpty { out.removeLast() }
        return out
    }

    var scrollback: [String] { buffer.scrollback.map(Self.render) }

    var cursor: [Int] { [buffer.cursorRow, buffer.cursorCol] }

    var pendingWrap: Bool { buffer.wrapPending }

    func cell(_ row: Int, _ col: Int) -> TerminalCell { buffer.grid[row][col] }

    var replyStrings: [String] { replies.map { String(decoding: $0, as: UTF8.self) } }

    static func render(_ row: [TerminalCell]) -> String {
        var s = row.map { $0.isWideTrailer ? "·" : String($0.character) }.joined()
        while s.hasSuffix(" ") { s.removeLast() }
        return s
    }

}

/// Escape helper so goldens read like the spec (`ESC + "[5;10H"`).
let ESC = "\u{1B}"
