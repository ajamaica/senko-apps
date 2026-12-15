import Foundation

/// Shell output as the model should read it: what a terminal would have
/// shown, cut to a size the conversation can carry.
enum TerminalOutput {
    /// Replays carriage returns (a line keeps its last non-empty overwrite,
    /// and the blank lines that leaves collapse to one), then removes ANSI
    /// escape sequences: CSI colour and cursor codes, OSC titles and links,
    /// single-character escapes and stray ESC bytes.
    static func cleaned(_ raw: String) -> String {
        let folded = raw.contains("\r") ? replayingCarriageReturns(raw) : raw
        guard folded.contains("\u{1B}"), let escapes else { return folded }
        return escapes.stringByReplacingMatches(in: folded, range: NSRange(folded.startIndex..., in: folded), withTemplate: "")
    }

    /// Longer output keeps its first and last `limit / 2` characters with a
    /// note in between pointing the model at file_read.
    static func clipped(_ output: String, limit: Int) -> String {
        guard output.count > limit else { return output }
        let half = limit / 2
        return String(output.prefix(half)) + "\n\n...\n\n" + String(output.suffix(half))
            + "\n\n[OUTPUT TRUNCATED] Showing first & last \(half) of \(output.count) chars (\(output.components(separatedBy: "\n").count) lines total)."
            + "\nUse file_read tool to read specific sections."
    }

    private static func replayingCarriageReturns(_ raw: String) -> String {
        var lines: [String] = []
        var previousBlank = false
        for chunk in raw.components(separatedBy: "\n") {
            let overwrites = chunk.components(separatedBy: "\r")
            let line = overwrites.last { !$0.isEmpty } ?? overwrites.last ?? ""
            if line.isEmpty && previousBlank { continue }
            previousBlank = line.isEmpty
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static let escapes = try? NSRegularExpression(
        pattern: "\u{1B}(?:\\[[0-9;]*[A-Za-z@`]|\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)|[@-Z\\\\-_]|\u{1B})")
}
