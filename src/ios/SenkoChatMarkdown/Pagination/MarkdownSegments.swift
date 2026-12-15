import Foundation

/// Splits a long Markdown document into pieces of roughly `targetSize` characters that each
/// parse on their own.
///
/// A cut is made after a blank line (empty, or only spaces and tabs) that is outside fenced
/// code, is the first blank line since the last content line, and comes once the running
/// length (each line's characters plus one, since the previous cut) has reached `targetSize`.
/// Fenced blocks are therefore never split, even when longer than the target. Each segment
/// loses its trailing newlines and whitespace-only segments are dropped. Input at or below the
/// target comes back unchanged as `[text]`. One pass, no regex.
func splitMarkdownIntoSegments(_ text: String, targetSize: Int) -> [String] {
    guard text.count > targetSize else { return [text] }

    let lines = MarkdownLines.split(text)
    var segments: [String] = []
    var fence = MarkdownFenceTracker()
    var segmentStart = text.startIndex
    var running = 0
    var blankSinceContent = false

    func emit(upTo end: String.Index) {
        var segment = text[segmentStart..<end]
        while let last = segment.last, last.isNewline { segment = segment.dropLast() }
        if !segment.allSatisfy(\.isWhitespace) { segments.append(String(segment)) }
    }

    for line in lines {
        let inFence = fence.consume(line)
        running += line.count + 1
        guard !inFence, MarkdownLines.isBlank(line) else {
            blankSinceContent = false
            continue
        }
        if !blankSinceContent, running >= targetSize {
            emit(upTo: line.endIndex)
            segmentStart = line.endIndex < text.endIndex ? text.utf8.index(after: line.endIndex) : text.endIndex
            running = 0
        }
        blankSinceContent = true
    }
    if segmentStart < text.endIndex { emit(upTo: text.endIndex) }
    return segments
}
