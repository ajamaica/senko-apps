import Foundation

/// Stage 3. CommonMark refuses `**"标题"**` between CJK letters, because a delimiter run next to
/// punctuation must also touch whitespace or punctuation on its other side, and CJK text has no
/// spaces. For every `*` pair that would parse under the whitespace-only (relaxed) flanking
/// rules but fails the full (strict) rules, this inserts U+200B ZERO WIDTH SPACE between the
/// run and the punctuation, which makes it flank strictly. Code spans, escapes and link
/// destinations are never edited or counted. The pass is idempotent.
func fixEmphasisPairsForCJK(_ text: String) -> String {
    guard MarkdownLines.hasContent(text, byte: UInt8(ascii: "*")) else { return text }
    let lines = MarkdownLines.split(text)
    var out: [Substring] = []
    out.reserveCapacity(lines.count)
    var fence = MarkdownFenceTracker()
    var changed = false
    for line in lines {
        if fence.consume(line) || !MarkdownLines.hasContent(line, byte: UInt8(ascii: "*")) {
            out.append(line)
            continue
        }
        if let fixed = EmphasisLine(line).fixed() {
            out.append(Substring(fixed))
            changed = true
        } else {
            out.append(line)
        }
    }
    return changed ? MarkdownLines.join(out, capacity: text.utf8.count + 16) : text
}

private struct EmphasisLine {
    static let zeroWidthSpace: Unicode.Scalar = "\u{200B}"

    private struct Run {
        let start: Int
        let end: Int   // exclusive
        let before: Unicode.Scalar?
        let after: Unicode.Scalar?

        var opensRelaxed: Bool { after.map { !MarkdownCharClass.isWhitespace($0) } ?? false }
        var closesRelaxed: Bool { before.map { !MarkdownCharClass.isWhitespace($0) } ?? false }

        /// Left-flanking: relaxed, and if punctuation follows, whitespace, punctuation or the
        /// line start precedes.
        var opensStrict: Bool {
            guard opensRelaxed, let after, MarkdownCharClass.isPunctuationOrSymbol(after) else { return opensRelaxed }
            return Self.isLoose(before)
        }

        /// Right-flanking: relaxed, and if punctuation precedes, whitespace, punctuation or the
        /// line end follows.
        var closesStrict: Bool {
            guard closesRelaxed, let before, MarkdownCharClass.isPunctuationOrSymbol(before) else { return closesRelaxed }
            return Self.isLoose(after)
        }

        private static func isLoose(_ c: Unicode.Scalar?) -> Bool {
            guard let c else { return true }
            return MarkdownCharClass.isWhitespace(c) || MarkdownCharClass.isPunctuationOrSymbol(c)
        }
    }

    private let chars: [Unicode.Scalar]

    init(_ line: Substring) { chars = Array(line.unicodeScalars) }

    /// The fixed line, or nil when nothing changes.
    func fixed() -> String? {
        let runs = delimiterRuns(protected: protectedMask())
        guard runs.count >= 2 else { return nil }

        var inserts: [Int] = []
        var openers: [Int] = []
        for (index, run) in runs.enumerated() {
            if run.closesRelaxed, let top = openers.last, runs[top].end < run.start {
                openers.removeLast()
                inserts.append(contentsOf: fixes(opener: runs[top], closer: run))
            } else if run.opensRelaxed {
                openers.append(index)
            }
        }
        guard !inserts.isEmpty else { return nil }

        let positions = Set(inserts)
        var out = String.UnicodeScalarView()
        for (index, c) in chars.enumerated() {
            if positions.contains(index) { out.append(Self.zeroWidthSpace) }
            out.append(c)
        }
        if positions.contains(chars.count) { out.append(Self.zeroWidthSpace) }
        return String(out)
    }

    /// Insert positions that make a relaxed pair strict, or none when it already is or a
    /// failure cannot be fixed by a zero-width space.
    private func fixes(opener: Run, closer: Run) -> [Int] {
        var positions: [Int] = []
        if !opener.opensStrict {
            guard let after = opener.after, MarkdownCharClass.isPunctuationOrSymbol(after) else { return [] }
            positions.append(opener.end)
        }
        if !closer.closesStrict {
            guard let before = closer.before, MarkdownCharClass.isPunctuationOrSymbol(before) else { return [] }
            positions.append(closer.start)
        }
        return positions
    }

    private func delimiterRuns(protected: [Bool]) -> [Run] {
        var runs: [Run] = []
        var i = 0
        while i < chars.count {
            guard chars[i] == "*", !protected[i] else {
                i += 1
                continue
            }
            var end = i
            while end < chars.count, chars[end] == "*", !protected[end] { end += 1 }
            runs.append(Run(start: i, end: end,
                            before: i > 0 ? chars[i - 1] : nil,
                            after: end < chars.count ? chars[end] : nil))
            i = end
        }
        return runs
    }

    /// Escapes (a backslash and the next character), code spans (a backtick run up to a run
    /// of the same length; an unclosed run protects only itself) and link destinations (from
    /// `](` to the balanced `)`, or the line end).
    private func protectedMask() -> [Bool] {
        var mask = [Bool](repeating: false, count: chars.count)
        func protect(_ range: Range<Int>) { for p in range { mask[p] = true } }
        var i = 0
        while i < chars.count {
            switch chars[i] {
            case "\\":
                let end = min(i + 2, chars.count)
                protect(i..<end)
                i = end
            case "`":
                let end = codeSpanEnd(from: i)
                protect(i..<end)
                i = end
            case "]" where i + 1 < chars.count && chars[i + 1] == "(":
                let end = linkDestinationEnd(openParen: i + 1)
                protect(i..<end)
                i = end
            default:
                i += 1
            }
        }
        return mask
    }

    private func backtickRunEnd(from start: Int) -> Int {
        var end = start
        while end < chars.count, chars[end] == "`" { end += 1 }
        return end
    }

    private func codeSpanEnd(from start: Int) -> Int {
        let openEnd = backtickRunEnd(from: start)
        let length = openEnd - start
        var i = openEnd
        while i < chars.count {
            if chars[i] == "`" {
                let runEnd = backtickRunEnd(from: i)
                if runEnd - i == length { return runEnd }
                i = runEnd
            } else {
                i += 1
            }
        }
        return openEnd
    }

    private func linkDestinationEnd(openParen: Int) -> Int {
        var depth = 0
        var i = openParen
        while i < chars.count {
            if chars[i] == "(" {
                depth += 1
            } else if chars[i] == ")" {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return chars.count
    }
}
