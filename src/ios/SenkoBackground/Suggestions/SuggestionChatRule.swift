import Foundation

/// Decides whether a chat ended on Senko's question or unanswered choices card.
enum SuggestionChatRule {
    private static let questionMarks: Set<Character> = ["?", "？", "؟"]
    private static let trailingWrappers: Set<Character> = [
        "*", "_", "~", "`", "\"", "'", "”", "’", "»", "」", "』", ")", "]", "}",
    ]
    private static let sentenceBreakers: Set<Character> = [".", "!", "。", "！", "\n"]
    private static let maxTrailingNoteLength = 80

    /// `messages` are in order; `text` is an assistant row's text, nil when it has none (tool-only rows).
    /// True when the last assistant message with text ends on a question (including trailing markdown,
    /// quotes, emoji, or a brief closing remark) or a `choices` card, and the person has not replied since.
    static func endedOpen(messages: [(isAssistant: Bool, text: String?)]) -> Bool {
        guard let index = messages.lastIndex(where: {
            $0.isAssistant && !($0.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }) else { return false }
        guard !messages[(index + 1)...].contains(where: { !$0.isAssistant }) else { return false }
        let text = messages[index].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if endsWithChoicesCard(text) { return true }
        if endsWithQuestion(text) { return true }
        return finalParagraphHasOpenQuestion(text)
    }

    private static func endsWithChoicesCard(_ text: String) -> Bool {
        guard text.hasSuffix("```") else { return false }
        let body = text.dropLast(3)
        guard let openRange = body.range(of: "```", options: .backwards) else { return false }
        let afterOpen = body[openRange.upperBound...]
        let header = afterOpen.prefix { $0 != "\n" && $0 != "{" }.trimmingCharacters(in: .whitespaces).lowercased()
        return header == "choices"
    }

    private static func endsWithQuestion(_ text: String) -> Bool {
        var trimmed = text[...]
        while let last = trimmed.last {
            if last.isWhitespace || trailingWrappers.contains(last) || isTrailingEmoji(last) {
                trimmed = trimmed.dropLast()
            } else {
                break
            }
        }
        guard let last = trimmed.last else { return false }
        return questionMarks.contains(last)
    }

    private static func finalParagraphHasOpenQuestion(_ text: String) -> Bool {
        let paragraphs = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let lastParagraph = paragraphs.last, !lastParagraph.contains("```") else { return false }
        guard let qIndex = lastParagraph.lastIndex(where: { questionMarks.contains($0) }) else { return false }
        let after = lastParagraph[lastParagraph.index(after: qIndex)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !after.isEmpty, after.count <= maxTrailingNoteLength, !after.contains("\n") else { return false }
        // Allow at most one brief closing phrase (e.g. "Just let me know." or "(I can keep it short.)").
        var inner = after[...]
        while let last = inner.last, sentenceBreakers.contains(last) || trailingWrappers.contains(last) {
            inner = inner.dropLast()
        }
        return !inner.contains(where: { sentenceBreakers.contains($0) })
    }

    private static func isTrailingEmoji(_ character: Character) -> Bool {
        character.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.properties.isEmoji && $0.value > 0x238C }
    }
}
