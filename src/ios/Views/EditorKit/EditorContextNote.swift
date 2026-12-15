import Foundation

/// Wraps the editor's current-state note and attaches it to the latest user
/// message for one request, without touching stored history.
enum EditorContextNote {
    static let open = "<senko-editor-context>"
    static let close = "</senko-editor-context>"

    /// True for the trailing message `apply` adds after a tool-result turn.
    /// Providers that can't take two user turns in a row fold it back.
    static func isNoteOnly(_ message: AgentMessage) -> Bool {
        guard message.role == .user, message.parts.count == 1, case .text(let text) = message.parts[0] else { return false }
        return isNoteText(text)
    }

    /// True for the text part `apply` adds: the whole wrapped note.
    static func isNoteText(_ text: String) -> Bool {
        text.hasPrefix("\n\n\(open)\n") && text.hasSuffix("\n\(close)")
    }

    private static let forgedMarker: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: "<(?=/?senko-editor-context\\b)", options: [.caseInsensitive])
    }()

    /// The note is editor text, not the app's: a `<system-reminder` in it is
    /// neutralised like tool output, and so is any marker that would close or
    /// reopen the wrapper.
    static func sanitize(_ note: String) -> String {
        let text = PromptTags.neutralizeReminders(note)
        guard text.range(of: "senko-editor-context", options: .caseInsensitive) != nil else { return text }
        return forgedMarker.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "&lt;")
    }

    /// Returns a copy of `history` with the note appended as a text part on the
    /// last user message. When that message carries tool results, the note
    /// goes in a new trailing user message instead: Chat Completions encodes a
    /// tool-result turn as tool items only and would drop a text part on it.
    /// An empty note, or no user message, changes nothing.
    static func apply(note: String, to history: [AgentMessage]) -> [AgentMessage] {
        guard !note.isEmpty, let idx = history.lastIndex(where: { $0.role == .user }) else { return history }
        var out = history
        let text = "\n\n\(open)\n\(sanitize(note))\n\(close)"
        let hasToolResult = out[idx].parts.contains { if case .toolResult = $0 { return true } else { return false } }
        if hasToolResult {
            out.insert(AgentMessage(role: .user, parts: [.text(text)]), at: idx + 1)
        } else {
            out[idx].parts.append(.text(text))
        }
        return out
    }
}
