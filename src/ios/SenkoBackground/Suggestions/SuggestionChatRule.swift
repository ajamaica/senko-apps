import Foundation

/// Decides whether a chat ended on Senko's question.
enum SuggestionChatRule {
    /// `messages` are in order; `text` is an assistant row's text, nil when it has none (tool-only rows).
    /// True when the last assistant message with text ends in a question mark and the person has not replied since.
    static func endedOpen(messages: [(isAssistant: Bool, text: String?)]) -> Bool {
        guard let index = messages.lastIndex(where: {
            $0.isAssistant && !($0.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }) else { return false }
        guard !messages[(index + 1)...].contains(where: { !$0.isAssistant }) else { return false }
        let text = messages[index].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ["?", "？", "؟"].contains { text.hasSuffix($0) }
    }
}
