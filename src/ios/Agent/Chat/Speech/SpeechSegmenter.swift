import Foundation

/// Splits reply text into the units read aloud, and picks where a TTS batch
/// is cut.
///
/// Pure and nonisolated: the stream processor calls it off the main actor on
/// every text delta, and the long-press and markdown read-aloud paths call it
/// on finished text, so both produce the same units.
///
/// A unit ends at a sentence ender or a newline, so headings and list items
/// read as their own line. A run that passes `softLimit` characters with no
/// ender is cut at its last pause mark to keep the first utterance quick.
/// Fenced code is skipped. Lead-in Markdown markers are stripped, and units
/// with nothing to read (only symbols, or a bare URL) are dropped.
enum SpeechSegmenter {

    /// Strong boundaries: sentence enders and newline.
    static let enders: Set<Character> = ["。", "！", "？", ".", "!", "?", "\n", "；", ";"]

    /// Weak boundaries, used only to cut a run that has grown past `softLimit`.
    static let pauses: Set<Character> = ["，", ",", "、", "：", ":"]

    /// Run length (characters) after which a run is cut at its last pause.
    /// Kept under the dynamic window's maximum so one unit always fits a batch.
    static let softLimit = 60

    /// Enders the batch cut falls back to when there is no paragraph break.
    /// The same as `enders` without the newline, which the cut handles first.
    static let cutEnders: Set<Character> = ["。", "！", "？", ".", "!", "?", "；", ";"]

    // MARK: Units

    /// Units of a finished text. Falls back to the whole text when nothing
    /// could be cut out, so a caller always has something to speak.
    static func segments(of text: String) -> [String] {
        let units = extractSentences(from: text, spokenOffset: 0).sentences
        return units.isEmpty ? [text] : units
    }

    /// Units completed since `spokenOffset` (a character offset into `text`),
    /// and the offset to resume from. Text after the last boundary, an
    /// unclosed fence, or a trailing `.`/`,` after a digit is left for the
    /// next delta.
    static func extractSentences(from text: String, spokenOffset: Int) -> (sentences: [String], newOffset: Int) {
        guard spokenOffset < text.count else { return ([], spokenOffset) }
        var cursor = UnitCursor(Array(text.dropFirst(spokenOffset)))
        cursor.scan()
        return (cursor.units, spokenOffset + cursor.committed)
    }

    // MARK: Batch cut

    /// Where to end the next TTS batch taken from `text`.
    ///
    /// Text that fits in `maxChars` goes whole. Longer text is cut inside
    /// the window `[minChars, maxChars]`: after its last newline if it has
    /// one, else after its last sentence ender, else at `maxChars`.
    static func coherentCutIndex(in text: String, minChars: Int, maxChars: Int) -> String.Index {
        let chars = Array(text)
        guard chars.count > maxChars else { return text.endIndex }

        let windowStart = max(1, min(minChars, maxChars)) - 1
        var afterParagraph: Int?
        var afterSentence: Int?
        for offset in stride(from: windowStart, to: min(maxChars, chars.count), by: 1) {
            let char = chars[offset]
            if char == "\n" {
                afterParagraph = offset + 1
            } else if cutEnders.contains(char) {
                afterSentence = offset + 1
            }
        }
        return text.index(text.startIndex, offsetBy: afterParagraph ?? afterSentence ?? maxChars)
    }

    // MARK: Unit cleanup

    private static let leadInMarkers: Set<Character> = ["#", ">", "-", "*"]

    /// The unit as spoken, or nil when nothing in it is worth reading.
    fileprivate static func speakable(_ raw: ArraySlice<Character>) -> String? {
        var unit = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = unit.first, leadInMarkers.contains(first) {
            unit.removeFirst()
            unit = unit.trimmingCharacters(in: .whitespaces)
        }
        if let marker = unit.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
            unit.removeSubrange(marker)
        }
        guard !unit.isEmpty,
              unit.range(of: #"[\p{L}\p{N}]"#, options: .regularExpression) != nil,
              unit.range(of: #"^https?://\S+$"#, options: .regularExpression) == nil
        else { return nil }
        return unit
    }
}

/// One left-to-right pass over the unspoken text. `committed` only moves past
/// text that became a unit or was skipped, never past text still pending.
private struct UnitCursor {
    let chars: [Character]
    private(set) var units: [String] = []
    private(set) var committed = 0
    private var unitStart = 0
    private var lastPause: Int?

    init(_ chars: [Character]) {
        self.chars = chars
    }

    mutating func scan() {
        var i = 0
        while i < chars.count {
            if opensFence(at: i) {
                // Skip the block only once its closing fence has arrived.
                guard let close = closingFence(after: i) else { return }
                if i > unitStart { emit(chars[unitStart..<i]) }
                i = close + 3
                restart(at: i)
                continue
            }
            if isInsideNumber(i) {
                i += 1
                continue
            }
            if mayContinueNumber(i) { return }

            let char = chars[i]
            if SpeechSegmenter.pauses.contains(char) { lastPause = i }
            if SpeechSegmenter.enders.contains(char) {
                emit(chars[unitStart...i])
                restart(at: i + 1)
            } else if i - unitStart + 1 >= SpeechSegmenter.softLimit, let pause = lastPause, pause >= unitStart {
                emit(chars[unitStart...pause])
                restart(at: pause + 1)
            }
            i += 1
        }
    }

    private mutating func emit(_ slice: ArraySlice<Character>) {
        if let unit = SpeechSegmenter.speakable(slice) { units.append(unit) }
    }

    private mutating func restart(at index: Int) {
        unitStart = index
        committed = index
        lastPause = nil
    }

    // MARK: Code fences

    private func opensFence(at index: Int) -> Bool {
        index + 2 < chars.count && chars[index] == "`" && chars[index + 1] == "`" && chars[index + 2] == "`"
    }

    private func closingFence(after open: Int) -> Int? {
        stride(from: open + 3, to: chars.count, by: 1).first(where: opensFence(at:))
    }

    // MARK: Numbers

    /// A `.` or `,` with a digit on both sides ("28.98", "1,000") belongs to
    /// the number: it is neither an ender nor a pause.
    private func isInsideNumber(_ index: Int) -> Bool {
        guard isSeparator(chars[index]), index > 0, index + 1 < chars.count else { return false }
        return chars[index - 1].isNumber && chars[index + 1].isNumber
    }

    /// A `.` or `,` after a digit at the very end of the buffer may be a
    /// decimal point whose digits haven't streamed yet, so the scan waits.
    private func mayContinueNumber(_ index: Int) -> Bool {
        index == chars.count - 1 && isSeparator(chars[index]) && index > 0 && chars[index - 1].isNumber
    }

    private func isSeparator(_ char: Character) -> Bool {
        char == "." || char == ","
    }
}
