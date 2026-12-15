import Foundation

/// A tool call's JSON arguments, read with the same loose casts the model's
/// JSON needs (numbers arrive as NSNumber; `true` reads as a Bool).
struct ToolArguments {
    let values: [String: Any]

    /// Nil when the text is not a JSON object.
    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        values = object
    }

    func string(_ key: String) -> String? { values[key] as? String }
    func int(_ key: String) -> Int? { values[key] as? Int }
    func bool(_ key: String) -> Bool? { values[key] as? Bool }

    /// A guest path argument, normalized ("//a/./b" → "/a/b").
    func path(_ key: String = "path") -> String? { string(key).map(GuestPaths.normalize) }
}

/// The part of a text file `file_read` returns: a line window (from an offset,
/// or the last lines), then cut to a character budget on whole lines.
struct FileReadWindow: Equatable {
    /// 1-based numbers of the first and last line returned.
    let firstLine: Int
    let lastLine: Int
    let totalLines: Int
    let text: String
    /// The character budget, when the window had to be cut to it.
    let cutAt: Int?
    /// Where the next page starts after a cut, reading forward.
    let nextOffset: Int?

    /// Reads past this many characters are refused whatever the model asks
    /// for (the Android tool has the same ceiling).
    static let characterCeiling = 80_000

    /// `offset` is 1-based; `lineLimit` nil means every line from there on.
    static func make(_ text: String, offset: Int, lineLimit: Int?, maxLength: Int, fromEnd: Bool) -> FileReadWindow {
        let lines = text.components(separatedBy: "\n")
        let total = lines.count
        let range: Range<Int>
        if fromEnd {
            range = (total - min(lineLimit ?? total, total))..<total
        } else {
            let start = min(offset - 1, total)
            range = start..<(start + min(lineLimit ?? (total - start), total - start))
        }
        let window = lines[range].joined(separator: "\n")
        guard window.count > maxLength else {
            return FileReadWindow(firstLine: range.lowerBound + 1, lastLine: range.upperBound, totalLines: total,
                                  text: window, cutAt: nil, nextOffset: nil)
        }
        if fromEnd {
            // Keep the end; drop a partial first line unless only its newline is left.
            var kept = Substring(window.suffix(maxLength))
            if let newline = kept.firstIndex(of: "\n"), kept.distance(from: kept.startIndex, to: newline) < kept.count - 1 {
                kept = kept[kept.index(after: newline)...]
            }
            let shown = String(kept)
            return FileReadWindow(firstLine: range.upperBound - shown.components(separatedBy: "\n").count + 1,
                                  lastLine: range.upperBound, totalLines: total, text: shown, cutAt: maxLength,
                                  nextOffset: nil)
        }
        // Keep the start, backed off to the last whole line.
        var kept = Substring(window.prefix(maxLength))
        if let newline = kept.lastIndex(of: "\n") { kept = kept[..<newline] }
        let shown = String(kept)
        let last = range.lowerBound + shown.components(separatedBy: "\n").count
        return FileReadWindow(firstLine: range.lowerBound + 1, lastLine: last, totalLines: total, text: shown,
                              cutAt: maxLength, nextOffset: last < total ? last + 1 : nil)
    }

    /// "[<path> | <bytes> bytes | <n> lines | showing lines a-b of n …]"
    func header(path: String, bytes: Int) -> String {
        var parts = "[\(path) | \(bytes) bytes | \(totalLines) lines | showing lines \(firstLine)-\(lastLine) of \(totalLines)"
        if let cutAt {
            // `next_offset` is named after the tool's own parameter so it can be passed straight back.
            parts += " | truncated at \(cutAt) chars, " + (nextOffset.map { "next_offset=\($0)" } ?? "retry with a smaller lines value")
        }
        return parts + "]"
    }
}

/// Where `file_edit`'s old_string sits in a file: exact matches first, else
/// matches after folding the differences models introduce when they retype
/// text (curly quotes, trailing spaces, runs of inner spaces). Replacements
/// always apply to the file's original characters.
enum FileEditMatcher {
    enum Outcome {
        case exact([Range<String.Index>])
        case folded([Range<String.Index>])
        case missing(hint: String)
    }

    static func locate(_ needle: String, in text: String) -> Outcome {
        let exact = occurrences(of: needle, in: text)
        if !exact.isEmpty { return .exact(exact) }
        let file = fold(text)
        let wanted = fold(needle).text
        let hits = occurrences(of: wanted, in: file.text)
        guard !hits.isEmpty else { return .missing(hint: missHint(text: text, folded: file.text, foldedNeedle: wanted)) }
        return .folded(hits.compactMap { hit in
            let first = file.text.distance(from: file.text.startIndex, to: hit.lowerBound)
            let end = file.text.distance(from: file.text.startIndex, to: hit.upperBound)
            guard first < file.origins.count else { return nil }
            return file.origins[first]..<text.index(after: file.origins[end - 1])
        })
    }

    /// Non-overlapping matches, left to right; none for an empty needle.
    static func occurrences(of needle: String, in text: String) -> [Range<String.Index>] {
        guard !needle.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex, let hit = text.range(of: needle, range: from..<text.endIndex) {
            found.append(hit)
            from = hit.upperBound
        }
        return found
    }

    /// Folded text plus, for each of its characters, where it came from.
    /// Curly quotes become straight; trailing spaces on a line go; a run of
    /// spaces inside a line becomes one. Leading indentation, tabs and line
    /// breaks are kept so indentation-sensitive files still match.
    static func fold(_ source: String) -> (text: String, origins: [String.Index]) {
        let characters = Array(source)
        let positions = Array(source.indices)
        var text = ""
        var origins: [String.Index] = []
        var lineStart = true
        var i = 0
        while i < characters.count {
            let character = characters[i]
            guard character == " " else {
                text.append(straightened(character))
                origins.append(positions[i])
                lineStart = character == "\n"
                i += 1
                continue
            }
            var runEnd = i
            while runEnd < characters.count, characters[runEnd] == " " { runEnd += 1 }
            if runEnd < characters.count, characters[runEnd] != "\n" {
                for k in (lineStart ? i..<runEnd : i..<(i + 1)) {
                    text.append(" ")
                    origins.append(positions[k])
                }
                lineStart = false
            }
            i = runEnd
        }
        return (text, origins)
    }

    private static func straightened(_ character: Character) -> Character {
        switch character {
        case "\u{201C}", "\u{201D}": return "\""
        case "\u{2018}", "\u{2019}": return "'"
        default: return character
        }
    }

    /// What `file_edit` shows on a miss: ±10 numbered lines around where the
    /// first 60 folded characters of old_string appear, else the first 20 lines.
    static func missHint(text: String, folded: String, foldedNeedle: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let probe = String(foldedNeedle.prefix(60))
        guard !probe.isEmpty, let hit = folded.range(of: probe) else {
            return "First 20 lines:\n" + numbered(lines, from: 0, to: min(lines.count, 20))
        }
        // Folding keeps every line break, so the line number carries over to the original.
        let line = folded[..<hit.lowerBound].reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        let from = max(0, line - 10)
        let to = min(lines.count, line + 11)
        return "Closest match in file (lines \(from + 1)–\(to), normalized old_string anchor at line \(line + 1)):\n"
            + numbered(lines, from: from, to: to)
            + "\n\nNote: file may use smart quotes (\u{201C}\u{201D}\u{2018}\u{2019}), tabs, or trailing whitespace your old_string omits. Re-read the file and copy the exact bytes."
    }

    private static func numbered(_ lines: [String], from: Int, to: Int) -> String {
        (from..<to).map { "\($0 + 1): \(lines[$0])" }.joined(separator: "\n")
    }
}
