import Foundation

/// Line and fence helpers shared by the Markdown prep stages and the segment splitter.
///
/// Everything here is a single forward pass with no regex, because the prep stages run on
/// every streamed update.
enum MarkdownLines {
    /// The lines of `text`, split on LF only. A CR before the LF stays on its line, so CRLF
    /// text is split like LF text without merging `\r\n` into one Character.
    static func split(_ text: String) -> [Substring] {
        var lines: [Substring] = []
        var start = text.startIndex
        let utf8 = text.utf8
        var index = utf8.startIndex
        while index != utf8.endIndex {
            if utf8[index] == UInt8(ascii: "\n") {
                lines.append(text[start..<index])
                start = utf8.index(after: index)
            }
            index = utf8.index(after: index)
        }
        lines.append(text[start..<text.endIndex])
        return lines
    }

    /// Rejoins lines produced by `split` (or edited copies of them) with LF.
    static func join<S: StringProtocol>(_ lines: [S], capacity: Int) -> String {
        var out = ""
        out.reserveCapacity(capacity)
        for (offset, line) in lines.enumerated() {
            if offset > 0 { out.append("\n") }
            out.append(contentsOf: line)
        }
        return out
    }

    static func isSpaceOrTab(_ c: Character) -> Bool { c == " " || c == "\t" }
    static func isSpaceOrTab(byte: UInt8) -> Bool { byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") }

    /// Empty, or only spaces and tabs.
    static func isBlank<S: StringProtocol>(_ line: S) -> Bool {
        !anyByte(line) { !isSpaceOrTab(byte: $0) }
    }

    /// Starts with `|` after optional spaces or tabs.
    static func isTableLine<S: StringProtocol>(_ line: S) -> Bool {
        firstNonIndentByte(line) == UInt8(ascii: "|")
    }

    static func firstNonIndentByte<S: StringProtocol>(_ line: S) -> UInt8? {
        line.utf8.first { !isSpaceOrTab(byte: $0) }
    }

    /// Whether `text` contains `byte` (an ASCII trigger). A raw byte scan: no grapheme breaking.
    static func hasContent<S: StringProtocol>(_ text: S, byte: UInt8) -> Bool {
        anyByte(text) { $0 == byte }
    }

    /// Whether `text` has two consecutive `~`.
    static func hasDoubleTilde<S: StringProtocol>(_ text: S) -> Bool {
        var previousWasTilde = false
        return anyByte(text) { byte in
            let isTilde = byte == UInt8(ascii: "~")
            defer { previousWasTilde = isTilde }
            return isTilde && previousWasTilde
        }
    }

    /// Runs `predicate` over the UTF-8 bytes, on the contiguous buffer when there is one.
    static func anyByte<S: StringProtocol>(_ text: S, where predicate: (UInt8) -> Bool) -> Bool {
        if let found = text.utf8.withContiguousStorageIfAvailable({ buffer in buffer.contains(where: predicate) }) {
            return found
        }
        return text.utf8.contains(where: predicate)
    }
}

/// Tracks fenced code while walking lines.
///
/// A fence opens on a line whose start, after spaces or tabs, is three backticks or three
/// tildes. It closes on a line made only of the same character (three or more) plus trailing
/// spaces or tabs.
struct MarkdownFenceTracker {
    private var marker: UInt8?

    var isInside: Bool { marker != nil }

    /// Feeds one line. Returns true when the line belongs to a fence: its opener, its body
    /// or its closer. Such lines must be left untouched.
    mutating func consume<S: StringProtocol>(_ line: S) -> Bool {
        if let marker {
            if Self.closes(line, marker: marker) { self.marker = nil }
            return true
        }
        guard let opener = Self.opener(line) else { return false }
        marker = opener
        return true
    }

    /// The fence byte when the line, after spaces or tabs, starts with three backticks or
    /// three tildes.
    static func opener<S: StringProtocol>(_ line: S, tildes: Bool = true) -> UInt8? {
        var run = 0
        var marker: UInt8?
        for byte in line.utf8 {
            if marker == nil {
                if MarkdownLines.isSpaceOrTab(byte: byte) { continue }
                guard byte == UInt8(ascii: "`") || (tildes && byte == UInt8(ascii: "~")) else { return nil }
                marker = byte
            }
            guard byte == marker else { return nil }
            run += 1
            if run == 3 { return marker }
        }
        return nil
    }

    private static func closes<S: StringProtocol>(_ line: S, marker: UInt8) -> Bool {
        var count = 0
        var sawTrailing = false
        for byte in line.utf8 {
            if byte == marker, !sawTrailing {
                count += 1
            } else if MarkdownLines.isSpaceOrTab(byte: byte), count > 0 {
                sawTrailing = true
            } else {
                return false
            }
        }
        return count >= 3
    }
}

/// Character classes used by the emphasis and strikethrough stages.
enum MarkdownCharClass {
    static func isWhitespace(_ c: Character) -> Bool {
        c.unicodeScalars.first.map(isWhitespace) ?? false
    }

    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar.value == 0x0B || scalar.value == 0x0C }
        return scalar.properties.isWhitespace
    }

    /// Unicode punctuation (P*) or symbol (S*).
    static func isPunctuationOrSymbol(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            let v = scalar.value
            return (0x21...0x2F).contains(v) || (0x3A...0x40).contains(v) || (0x5B...0x60).contains(v) || (0x7B...0x7E).contains(v)
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }
}
