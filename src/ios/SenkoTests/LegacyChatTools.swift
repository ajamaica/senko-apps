import Foundation

/// Independent test oracle derived from the frozen public-observation corpus.
enum LegacyChatTools {
    static func read(
        _ fullText: String, bytes: Int, path: String, offset: Int, maxLines: Int?, maxLength: Int,
        direction: String
    ) -> String {
        let lines = fullText.components(separatedBy: "\n")
        let tail = direction == "tail"
        precondition(tail || offset > 0)
        precondition(maxLength >= 0)
        let first = tail ? max(1, lines.count - (maxLines ?? lines.count) + 1) : min(offset, lines.count + 1)
        let last = tail ? lines.count : min(lines.count, first - 1 + (maxLines ?? lines.count))
        let selected = first <= last ? lines[(first - 1)..<last].joined(separator: "\n") : ""
        let clipped = selected.count > maxLength
        var body = clipped ? String(tail ? selected.suffix(maxLength) : selected.prefix(maxLength)) : selected
        if clipped && !tail, let newline = body.lastIndex(of: "\n") { body = String(body[..<newline]) }
        if clipped && tail, let newline = body.firstIndex(of: "\n") {
            let following = body.index(after: newline)
            if following < body.endIndex { body = String(body[following...]) }
        }
        var shownFirst = first
        var shownLast = last
        var note = ""
        if clipped {
            let retainedLines = body.components(separatedBy: "\n").count
            if tail {
                shownFirst = last - retainedLines + 1
                note = " | truncated at \(maxLength) chars, retry with a smaller lines value"
            } else {
                shownLast = first + retainedLines - 1
                note =
                    shownLast < lines.count
                    ? " | truncated at \(maxLength) chars, next_offset=\(shownLast + 1)"
                    : " | truncated at \(maxLength) chars, retry with a smaller lines value"
            }
        }
        return
            "[\(path) | \(bytes) bytes | \(lines.count) lines | showing lines \(shownFirst)-\(shownLast) of \(lines.count)\(note)]\n"
            + body
    }

    enum EditOutcome: Equatable {
        case ranges([Range<Int>], fuzzy: Bool)
        case missing(String)
    }

    static func edit(_ oldString: String, in fileContent: String) -> EditOutcome {
        func occurrences(_ needle: String, _ content: String) -> [Range<Int>] {
            guard !needle.isEmpty else { return [] }
            var result: [Range<Int>] = []
            var cursor = content.startIndex
            while cursor < content.endIndex,
                let found = content.range(of: needle, range: cursor..<content.endIndex)
            {
                result.append(offsets(found, in: content))
                cursor = found.upperBound
            }
            return result
        }
        let exact = occurrences(oldString, fileContent)
        if !exact.isEmpty { return .ranges(exact, fuzzy: false) }
        func withoutTrailingSpace(_ value: String) -> (text: String, positions: [Int]) {
            var output = ""
            var positions: [Int] = []
            var pending: [Int] = []
            var hasText = false
            let quotes: [Character: Character] = ["“": "\"", "”": "\"", "‘": "'", "’": "'"]
            for (position, character) in value.enumerated() {
                if character == " " {
                    pending.append(position)
                    continue
                }
                if character != "\n" {
                    for index in hasText ? Array(pending.prefix(1)) : pending {
                        output.append(" ")
                        positions.append(index)
                    }
                }
                pending.removeAll(keepingCapacity: true)
                output.append(quotes[character] ?? character)
                positions.append(position)
                if character == "\n" { hasText = false } else { hasText = true }
            }
            return (output, positions)
        }
        let cleanedNeedle = withoutTrailingSpace(oldString).text
        let cleanedContent = withoutTrailingSpace(fileContent)
        let approximate = occurrences(cleanedNeedle, cleanedContent.text).map { range in
            cleanedContent.positions[range.lowerBound]..<(cleanedContent.positions[range.upperBound - 1] + 1)
        }
        if !approximate.isEmpty { return .ranges(approximate, fuzzy: true) }
        let preview = fileContent.components(separatedBy: "\n").prefix(20).enumerated().map {
            "\($0.offset + 1): \($0.element)"
        }.joined(separator: "\n")
        return .missing("First 20 lines:\n" + preview)
    }

    static func offsets(_ range: Range<String.Index>, in text: String) -> Range<Int> {
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        return lower..<(lower + text.distance(from: range.lowerBound, to: range.upperBound))
    }

    static func memoryListing(_ files: [(label: String, content: String)]) -> String {
        var sections: [String] = []
        var remaining = 500
        for file in files where !file.content.isEmpty {
            guard remaining > 0 else { break }
            let lines = file.content.components(separatedBy: "\n")
            let count = min(remaining, lines.count)
            let suffix = lines.count > count ? " (showing first \(count) of \(lines.count) lines)" : ""
            sections.append("[\(file.label)\(suffix)]\n" + lines.prefix(count).joined(separator: "\n"))
            remaining -= count
        }
        return sections.joined(separator: "\n\n")
    }

    static func memorySearch(_ files: [(label: String, content: String)], keywordText: String) -> String {
        let keywords = keywordText.lowercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        typealias Entry = (label: String, content: String, time: Double?)
        var entries: [Entry] = []
        let dateReader = DateFormatter()
        dateReader.locale = Locale(identifier: "en_US_POSIX")
        dateReader.timeZone = TimeZone(secondsFromGMT: 0)
        dateReader.dateFormat = "yyyy-MM-dd HH:mm:ss"
        dateReader.isLenient = false
        let labelReader = DateFormatter()
        labelReader.locale = dateReader.locale
        labelReader.timeZone = dateReader.timeZone
        labelReader.dateFormat = "yyyy-MM-dd"
        labelReader.isLenient = false
        for file in files {
            let pieces = file.content.components(separatedBy: "<!--")
            for (index, piece) in pieces.enumerated() {
                let content = ((index == 0 ? "" : "<!--") + piece).trimmingCharacters(
                    in: .whitespacesAndNewlines)
                guard !content.isEmpty else { continue }
                var time: Double?
                if content.hasPrefix("<!--"), let end = content.range(of: "-->") {
                    let raw = content[content.index(content.startIndex, offsetBy: 4)..<end.lowerBound]
                        .trimmingCharacters(in: .whitespaces)
                    if let date = dateReader.date(from: raw), dateReader.string(from: date) == raw {
                        time = date.timeIntervalSince1970
                    }
                }
                if time == nil {
                    let label = URL(fileURLWithPath: file.label).deletingPathExtension().lastPathComponent
                    if let date = labelReader.date(from: label), labelReader.string(from: date) == label {
                        time = date.timeIntervalSince1970
                    }
                }
                entries.append((file.label, content, time ?? Date.distantPast.timeIntervalSince1970))
            }
        }
        typealias Match = (index: Int, entry: Entry, hits: Int)
        var matches: [Match] = []
        for (index, entry) in entries.enumerated() {
            let lower = entry.content.lowercased()
            let hits = keywords.filter { lower.contains($0) }.count
            if hits > 0 { matches.append((index, entry, hits)) }
        }
        guard !matches.isEmpty else {
            return
                "No matches found for keywords: \(keywords.joined(separator: ", ")) (scanned \(entries.count) memory entries)"
        }
        let dates = matches.compactMap { $0.entry.time }
        let earliest = dates.min() ?? 0
        let latest = dates.max() ?? earliest
        func score(_ item: Match) -> Double {
            let freshness: Double
            if let date = item.entry.time, latest > earliest {
                freshness = (date - earliest) / (latest - earliest)
            } else {
                freshness = 1
            }
            return 0.5 * (Double(item.hits) / Double(keywords.count) + freshness)
        }
        matches.sort { left, right in
            let lhs = score(left)
            let rhs = score(right)
            return lhs == rhs ? left.index < right.index : lhs > rhs
        }
        var sections: [String] = []
        var size = 0
        var capped = false
        for item in matches.prefix(60) {
            let formatted = String(format: "%.2f", score(item))
            let section =
                "[score: \(formatted) | confidence: \(item.hits)/\(keywords.count) | \(item.entry.label)]\n\(item.entry.content)"
            sections.append(section)
            size += section.utf8.count
            if size >= 30 * 1024 {
                capped = true
                break
            }
        }
        var output =
            "Found \(matches.count) matching entries (scanned \(entries.count) total), sorted by combined score (50% confidence + 50% recency):\n\n"
            + sections.joined(separator: "\n\n---\n\n")
        if capped {
            output +=
                "\n\n[Truncated: showing \(sections.count) of \(matches.count) matching entries, total \(String(format: "%.1f", Double(size) / 1024)) KB]"
        } else if matches.count > 60 {
            output += "\n\n[Showing top 60 of \(matches.count) matching entries]"
        }
        return output
    }

    static func sanitize(_ raw: String) -> String {
        var cleaned = raw
        // Sample the predicate on the supplied string before transformations can change its representation.
        if raw.contains("\r") {
            cleaned = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map {
                line in
                line.components(separatedBy: "\r").last(where: { !$0.isEmpty }) ?? ""
            }.joined(separator: "\n")
            cleaned = cleaned.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            cleaned = cleaned.replacingOccurrences(of: "^\n+", with: "\n", options: .regularExpression)
            let endedWithNewline = cleaned.utf8.last == 10
            while cleaned.last == "\n" { cleaned.removeLast() }
            if !cleaned.isEmpty && endedWithNewline { cleaned += "\n" }
        }
        let escape = "\u{1b}"
        let pattern =
            escape + #"\[[0-9;]*[A-Za-z]|"# + escape + #"\][^\x07\x1b]*(?:\x07|\x1b\\)|"# + escape
            + #"[@-Z\\-_\x1b]"#
        cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        return cleaned
    }

    static func truncate(_ sanitized: String, limit: Int) -> String {
        precondition(limit >= 0)
        let count = sanitized.count
        guard count > limit else { return sanitized }
        let half = limit / 2
        let lines = sanitized.components(separatedBy: "\n").count
        return String(sanitized.prefix(half)) + "\n\n...\n\n" + String(sanitized.suffix(half))
            + "\n\n[OUTPUT TRUNCATED] Showing first & last \(half) of \(count) chars (\(lines) lines total).\nUse file_read tool to read specific sections."
    }
}
