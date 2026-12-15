import Foundation

// Markdown preprocessing for the chat renderer.
//
// `prepareMarkdownForRender` runs on the streaming hot path: once per streamed update for every
// visible block, and again inside the renderer's sizing and update passes. Every stage is one
// linear pass, skips quickly when its trigger character is absent, compiles nothing per call,
// and returns its input unchanged (same storage) when there is nothing to do. Fenced code is
// never edited.

/// Runs the prep stages in order: blank line after tables, list markers, CJK emphasis,
/// (inline-code padding, a no-op), strict strikethrough.
func prepareMarkdownForRender(_ text: String) -> String {
    var out = insertBlankLineAfterTable(text)
    out = normalizeMarkdownListSyntax(out)
    out = fixEmphasisPairsForCJK(out)
    out = padInlineCode(out)
    out = strictifyStrikethrough(out)
    return out
}

/// Stage 1. Inserts an empty line between a table line and a directly following line that is
/// neither blank nor a table line, so the prose after a table is not swallowed into it.
func insertBlankLineAfterTable(_ text: String) -> String {
    guard MarkdownLines.hasContent(text, byte: UInt8(ascii: "|")) else { return text }
    let lines = MarkdownLines.split(text)
    guard lines.count >= 2 else { return text }

    var fence = MarkdownFenceTracker()
    var out: [Substring] = []
    out.reserveCapacity(lines.count + 4)
    var changed = false
    for (index, line) in lines.enumerated() {
        out.append(line)
        if fence.consume(line) { continue }
        guard index + 1 < lines.count, MarkdownLines.isTableLine(line) else { continue }
        let next = lines[index + 1]
        if !MarkdownLines.isBlank(next), !MarkdownLines.isTableLine(next) {
            out.append("")
            changed = true
        }
    }
    return changed ? MarkdownLines.join(out, capacity: text.utf8.count + 8) : text
}

/// Stage 2. At the start of a line, `1)` becomes `1.` and `•`, `·` or `●` becomes `-`, keeping
/// the indent and collapsing the whitespace after the marker to one space.
///
/// Fence handling here is deliberately looser than the other stages: any line whose trimmed
/// start is three backticks toggles "in fence" (an info string included), and tilde fences are
/// not recognised.
func normalizeMarkdownListSyntax(_ text: String) -> String {
    // Byte pre-check: `)`, or the lead byte of `·` (C2) or of `•`/`●` (E2). Conservative.
    guard MarkdownLines.anyByte(text, where: { $0 == UInt8(ascii: ")") || $0 == 0xC2 || $0 == 0xE2 }) else {
        return text
    }
    let lines = MarkdownLines.split(text)
    var out: [Substring] = []
    out.reserveCapacity(lines.count)
    var inFence = false
    var changed = false
    for line in lines {
        if MarkdownFenceTracker.opener(line, tildes: false) != nil {
            inFence.toggle()
            out.append(line)
            continue
        }
        if !inFence, mayHaveListMarker(line), let normalized = ListMarkerNormalizer.normalize(line) {
            out.append(Substring(normalized))
            changed = true
        } else {
            out.append(line)
        }
    }
    return changed ? MarkdownLines.join(out, capacity: text.utf8.count + 8) : text
}

/// Byte pre-check for stage 2: the first non-indent byte is a digit, or a lead byte of
/// `·` (C2) or `•`/`●` (E2).
private func mayHaveListMarker(_ line: Substring) -> Bool {
    guard let first = MarkdownLines.firstNonIndentByte(line) else { return false }
    return (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first) || first == 0xC2 || first == 0xE2
}

private enum ListMarkerNormalizer {
    static func normalize(_ line: Substring) -> String? {
        let markerStart = line.firstIndex { !MarkdownLines.isSpaceOrTab($0) } ?? line.endIndex
        guard markerStart < line.endIndex else { return nil }
        let indent = line[line.startIndex..<markerStart]
        let first = line[markerStart]

        let replacement: String
        let afterMarker: Substring.Index
        if first.isASCII, first.isWholeNumber {
            let digitsEnd = line[markerStart...].firstIndex { !($0.isASCII && $0.isWholeNumber) } ?? line.endIndex
            guard digitsEnd < line.endIndex, line[digitsEnd] == ")" else { return nil }
            replacement = String(line[markerStart..<digitsEnd]) + ". "
            afterMarker = line.index(after: digitsEnd)
        } else if first == "•" || first == "·" || first == "●" {
            replacement = "- "
            afterMarker = line.index(after: markerStart)
        } else {
            return nil
        }
        guard afterMarker < line.endIndex, MarkdownCharClass.isWhitespace(line[afterMarker]) else { return nil }
        let rest = line[afterMarker...].drop(while: MarkdownCharClass.isWhitespace)
        return String(indent) + replacement + rest
    }
}

/// Stage 4, inline-code padding: intentionally the identity. Kept as a named step so the
/// stage order stays readable; it must stay a no-op.
@inline(__always)
private func padInlineCode(_ text: String) -> String { text }

/// Stage 5. A `~~` whose two neighbours are both non-boundaries (letters, digits, …) becomes
/// `\~\~`, so `41797~~42810` is not struck through. A neighbour is a boundary when it is the
/// line start or end, whitespace, punctuation or a symbol; either boundary keeps the `~~`.
/// Single backticks toggle an inline-code state in which nothing is escaped.
func strictifyStrikethrough(_ text: String) -> String {
    guard MarkdownLines.hasDoubleTilde(text) else { return text }
    let lines = MarkdownLines.split(text)
    var out: [Substring] = []
    out.reserveCapacity(lines.count)
    var fence = MarkdownFenceTracker()
    var changed = false
    for line in lines {
        if fence.consume(line) || !MarkdownLines.hasDoubleTilde(line) {
            out.append(line)
            continue
        }
        if let escaped = StrikethroughEscaper.escape(line) {
            out.append(Substring(escaped))
            changed = true
        } else {
            out.append(line)
        }
    }
    return changed ? MarkdownLines.join(out, capacity: text.utf8.count + 16) : text
}

private enum StrikethroughEscaper {
    static func escape(_ line: Substring) -> String? {
        let chars = Array(line.unicodeScalars)
        var out = String.UnicodeScalarView()
        var inCode = false
        var changed = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "`" {
                inCode.toggle()
            } else if !inCode, c == "~", i + 1 < chars.count, chars[i + 1] == "~" {
                let before = i > 0 ? chars[i - 1] : nil
                let after = i + 2 < chars.count ? chars[i + 2] : nil
                if isBoundary(before) || isBoundary(after) {
                    out.append(contentsOf: "~~".unicodeScalars)
                } else {
                    out.append(contentsOf: "\\~\\~".unicodeScalars)
                    changed = true
                }
                i += 2
                continue
            }
            out.append(c)
            i += 1
        }
        return changed ? String(out) : nil
    }

    private static func isBoundary(_ c: Unicode.Scalar?) -> Bool {
        guard let c else { return true }
        return MarkdownCharClass.isWhitespace(c) || MarkdownCharClass.isPunctuationOrSymbol(c)
    }
}

/// Splits a streaming (non-final) reply so a half-received table row is not re-parsed on every
/// chunk. Returns the text up to and including the last LF as `prefix`, and the unterminated
/// final line as `plainSuffix`, which the renderer shows as plain text. Returns `(text, "")`
/// when there is no `|`, when the text ends with LF, or when the final line is empty or has
/// no `|`.
func splitStreamingTableTail(_ text: String) -> (prefix: String, plainSuffix: String) {
    guard MarkdownLines.hasContent(text, byte: UInt8(ascii: "|")), utf8Last(text) != UInt8(ascii: "\n") else { return (text, "") }
    let utf8 = text.utf8
    let lastNewline = utf8.lastIndex(of: UInt8(ascii: "\n"))
    let tailStart = lastNewline.map { utf8.index(after: $0) } ?? text.startIndex
    let tail = text[tailStart...]
    guard !tail.isEmpty, tail.utf8.contains(UInt8(ascii: "|")) else { return (text, "") }
    return (String(text[..<tailStart]), String(tail))
}

private func utf8Last(_ text: String) -> UInt8? { text.utf8.last }
