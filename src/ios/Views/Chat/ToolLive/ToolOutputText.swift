import Foundation
import UIKit

/// One slice of a tool's text output, rendered as a single `Text`.
///
/// Long output is split into slices of a few dozen lines because a single
/// SwiftUI `Text` stops laying out (and gets slow) well before a big log does.
/// `id` is the index of the slice's first line in the whole output, so it
/// stays stable while a live log grows at the end.
struct ToolTextChunk: Identifiable, Equatable {
    let id: Int
    let text: String
}

/// Text preparation for the tool sheet: making raw command output safe for
/// CoreText, slicing it for rendering, and the small labels around it.
enum ToolOutputText {
    /// Longest line handed to CoreText. Its glyph-fallback pass is
    /// super-linear in line length; one minified file or binary dumped by
    /// `cat` could otherwise stall the main thread past the scene watchdog.
    static let maxLineLength = 2000

    /// Lines per rendered slice.
    static let sliceLines = 40

    /// While a tool is still running only its newest lines are kept on screen.
    static let liveLineLimit = 500

    // MARK: Sanitising

    /// Removes terminal escape sequences and control characters and hard-wraps
    /// any line longer than `maxLineLength` (UTF-16 units), so the text can be
    /// laid out quickly. Newlines and tabs survive; carriage returns vanish;
    /// other control characters (C0, DEL, C1) become U+FFFD.
    static func sanitize(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        let cleaned = stripControlSequences(raw)
        return needsWrapping(cleaned) ? hardWrap(cleaned) : cleaned
    }

    private static let replacement = Unicode.Scalar(0xFFFD)!

    /// Scalar-level pass: ESC sequences dropped whole, controls replaced.
    private static func stripControlSequences(_ raw: String) -> String {
        let input = Array(raw.unicodeScalars)
        var output = String.UnicodeScalarView()
        output.reserveCapacity(input.count)
        var at = 0
        while at < input.count {
            let scalar = input[at]
            switch scalar.value {
            case 0x1B:
                at = indexAfterEscape(input, escapeAt: at)
            case 0x0D:
                at += 1
            case 0x09, 0x0A:
                output.append(scalar)
                at += 1
            case 0x00..<0x20, 0x7F, 0x80...0x9F:
                output.append(replacement)
                at += 1
            default:
                output.append(scalar)
                at += 1
            }
        }
        return String(output)
    }

    /// Where scanning resumes after the escape sequence starting at `escapeAt`.
    ///
    /// - `ESC [` (CSI) runs up to and including its final byte (0x40–0x7E).
    /// - `ESC ]` (OSC) runs up to BEL or the string terminator `ESC \`.
    /// - Any other `ESC x` pair is two scalars; a trailing lone ESC is one.
    /// An unterminated sequence swallows the rest of the text.
    private static func indexAfterEscape(_ input: [Unicode.Scalar], escapeAt: Int) -> Int {
        let introducer = escapeAt + 1
        guard introducer < input.count else { return input.count }
        var cursor = introducer + 1
        switch input[introducer].value {
        case 0x5B:
            while cursor < input.count {
                let value = input[cursor].value
                cursor += 1
                if (0x40...0x7E).contains(value) { break }
            }
            return cursor
        case 0x5D:
            while cursor < input.count {
                let value = input[cursor].value
                if value == 0x07 { return cursor + 1 }
                if value == 0x1B, cursor + 1 < input.count, input[cursor + 1].value == 0x5C { return cursor + 2 }
                cursor += 1
            }
            return cursor
        default:
            return introducer + 1
        }
    }

    private static func needsWrapping(_ text: String) -> Bool {
        var run = 0
        for unit in text.utf16 {
            if unit == 0x0A {
                run = 0
                continue
            }
            run += 1
            if run > maxLineLength { return true }
        }
        return false
    }

    /// Breaks over-long lines on grapheme boundaries, keeping whether the
    /// text ended in a newline.
    private static func hardWrap(_ text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.utf16.count > maxLineLength {
                var width = 0
                for character in line {
                    let units = character.utf16.count
                    if width + units > maxLineLength {
                        result.append("\n")
                        width = 0
                    }
                    result.append(character)
                    width += units
                }
            } else {
                result.append(contentsOf: line)
            }
            result.append("\n")
        }
        if !text.hasSuffix("\n") { result.removeLast() }
        return result
    }

    // MARK: Shell links

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Ember used for links on the always-dark terminal card.
    // style: exception (Terminal: the link colour on the always-dark terminal card)
    static let terminalLinkColor = UIColor(red: 1.0, green: 0.67, blue: 0.49, alpha: 1)

    /// A sanitised shell line with every explicit `http(s)://` URL made a
    /// tappable, underlined link. Bare domains the detector would promote to
    /// links (path fragments such as `…/github.com/x`) stay plain text.
    static func shellLine(_ raw: String) -> AttributedString {
        let text = sanitize(raw)
        guard !text.isEmpty, let detector = linkDetector else { return AttributedString(text) }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let found = detector.matches(in: text, range: whole)
        guard !found.isEmpty else { return AttributedString(text) }
        // Built through NSAttributedString so the detector's absolute ranges
        // apply directly (the same URL twice on a line stays unambiguous).
        let styled = NSMutableAttributedString(string: text)
        for match in found where isExplicitWebLink(match, in: text) {
            guard let url = match.url else { continue }
            styled.addAttributes([
                .link: url,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: terminalLinkColor,
            ], range: match.range)
        }
        return AttributedString(styled)
    }

    private static func isExplicitWebLink(_ match: NSTextCheckingResult, in text: String) -> Bool {
        guard let scheme = match.url?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        let written = (text as NSString).substring(with: match.range).lowercased()
        return written.hasPrefix("http://") || written.hasPrefix("https://")
    }

    // MARK: Slicing

    /// The whole output in `size`-line slices.
    static func chunks(_ text: String, size: Int = sliceLines) -> [ToolTextChunk] {
        let lines = sanitize(text).split(separator: "\n", omittingEmptySubsequences: false)
        return slices(of: lines, firstLine: 0, size: size)
    }

    /// The newest `limit` lines in `size`-line slices; slice ids still count
    /// from the top of the whole output.
    static func liveChunks(_ text: String, size: Int = sliceLines, limit: Int = liveLineLimit) -> [ToolTextChunk] {
        let lines = sanitize(text).split(separator: "\n", omittingEmptySubsequences: false)
        let dropped = max(0, lines.count - limit)
        return slices(of: lines.dropFirst(dropped), firstLine: dropped, size: size)
    }

    /// Diff sides: every line prefixed with `prefix` ("- " / "+ ").
    static func diffChunks(_ text: String, prefix: String, size: Int = sliceLines) -> [ToolTextChunk] {
        let lines = sanitize(text).components(separatedBy: "\n").map { prefix + $0 }
        return slices(of: lines[...], firstLine: 0, size: size)
    }

    private static func slices<Lines: Collection>(of lines: Lines, firstLine: Int, size: Int) -> [ToolTextChunk]
    where Lines.Element: StringProtocol, Lines.Index == Int {
        var result: [ToolTextChunk] = []
        var offset = 0
        repeat {
            let from = lines.startIndex + offset
            let to = min(from + size, lines.endIndex)
            result.append(ToolTextChunk(id: firstLine + offset, text: lines[from..<to].joined(separator: "\n")))
            offset += size
        } while offset < lines.count
        return result
    }

    // MARK: Labels

    /// "512 B", "3.4 KB", "1.2 MB".
    static func byteCount(_ bytes: Int) -> String {
        switch bytes {
        case ..<1024: return "\(bytes) B"
        case ..<(1024 * 1024): return String(format: "%.1f KB", Double(bytes) / 1024.0)
        default: return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    /// "0.4s", "12s", "3m 5s".
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return String(format: "%.1fs", seconds) }
        if seconds < 60 { return String(format: "%.0fs", seconds) }
        let whole = Int(seconds)
        return "\(whole / 60)m \(whole % 60)s"
    }

    /// A tool error as the footer shows it: trimmed, without the leading
    /// "Error: " the file tools add (the footer already says it failed).
    static func errorMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Error: "
        return trimmed.hasPrefix(prefix) ? String(trimmed.dropFirst(prefix.count)) : trimmed
    }

    /// The parenthesised detail of a tool result, e.g. "(1 replacement, 234 bytes)".
    static func parenthesisedDetail(_ result: String?) -> String? {
        guard let result, !result.isEmpty,
              let range = result.range(of: #"\(([^)]+)\)"#, options: .regularExpression) else { return nil }
        return String(result[range])
    }

    /// The last `count` lines (thumbnail previews).
    static func tail(_ text: String, lines count: Int) -> String {
        text.components(separatedBy: "\n").suffix(count).joined(separator: "\n")
    }
}

/// The detail sheet reveals a long finished output gradually instead of
/// laying out every slice when it opens.
enum ToolTextReveal {
    /// Slices shown first: at most five (~200 lines)…
    static let initialSlices = 5
    /// …and fewer when those already hold 10 KB of text.
    static let initialByteBudget = 10 * 1024
    /// Slices added by each "Load more" (or by scrolling onto the footer).
    static let batchSlices = 5

    static func initialCount(_ chunks: [ToolTextChunk]) -> Int {
        guard !chunks.isEmpty else { return 0 }
        var shown = 0
        var bytes = 0
        for chunk in chunks.prefix(initialSlices) {
            shown += 1
            bytes += chunk.text.utf8.count
            if bytes >= initialByteBudget { break }
        }
        return max(1, shown)
    }

    /// The count after one more batch, never past `total`.
    static func grown(_ current: Int, total: Int) -> Int {
        min(current + batchSlices, total)
    }

    /// Lines the next "Load more" adds, for its label.
    static func nextBatchLines(revealed: Int, total: Int) -> Int {
        min(batchSlices, total - revealed) * ToolOutputText.sliceLines
    }
}
