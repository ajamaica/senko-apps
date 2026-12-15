import Foundation

/// Where retry, delete and re-run cut the model history.
///
/// User bubbles on screen line up with the user entries that carry what the
/// user typed (tool results and injected reminders are user-role entries too,
/// but not bubbles). Cutting at a bubble always lands between whole turns, so
/// no tool call is left without its result.
enum HistoryCut {
    /// Retry from the `n`-th bubble (1-based): the index of that bubble's
    /// entry, the last one kept. Nil when the history has fewer bubbles.
    static func throughBubble(_ n: Int, in history: [AgentMessage], isBubble: (AgentMessage) -> Bool) -> Int? {
        var seen = 0
        for (index, entry) in history.enumerated() {
            if isBubble(entry) { seen += 1 }
            if seen == n { return index }
        }
        return nil
    }

    /// Delete the `n`-th bubble (1-based) and what follows: the index of the
    /// last entry kept, -1 when the first bubble goes. Nil when the history
    /// has fewer bubbles.
    static func beforeBubble(_ n: Int, in history: [AgentMessage], isBubble: (AgentMessage) -> Bool) -> Int? {
        var seen = 0
        for (index, entry) in history.enumerated() where isBubble(entry) {
            seen += 1
            if seen == n { return index - 1 }
        }
        return nil
    }

    /// Sending an edit of a message: the last entry kept before the edited
    /// bubble (the one after `remainingBubbles`), or every entry when it isn't
    /// there. Nil when no bubble remains: the whole history goes, injected
    /// entries before the first bubble included.
    static func beforeEdited(remainingBubbles: Int, in history: [AgentMessage], isBubble: (AgentMessage) -> Bool) -> Int? {
        guard remainingBubbles > 0 else { return nil }
        var seen = 0
        var keep = -1
        for (index, entry) in history.enumerated() {
            if isBubble(entry) {
                seen += 1
                if seen > remainingBubbles { break }
            }
            keep = index
        }
        return keep
    }

    /// The assistant entry and part that issued a tool call.
    static func toolUse(_ id: String, in history: [AgentMessage]) -> (entry: Int, part: Int)? {
        for (entry, message) in history.enumerated() where message.role == .assistant {
            for (part, content) in message.parts.enumerated() {
                if case .toolUse(let use, _, _) = content, use == id { return (entry, part) }
            }
        }
        return nil
    }
}

/// Small text rules behind editing and the composer.
enum ComposerText {
    /// A sent message as the user typed it: the `<user-attached-files>` block
    /// (to its closing tag, or to the end if unclosed) taken out and the rest trimmed.
    static func editable(_ content: String) -> String {
        guard let open = content.range(of: "<user-attached-files>") else { return content }
        let resume = content.range(of: "</user-attached-files>")?.upperBound ?? content.endIndex
        return String(content[..<open.lowerBound] + content[resume...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The draft with `snippet` added: trimmed, after a space unless the draft
    /// already ends in whitespace, and followed by one. A blank draft is
    /// replaced; the draft itself is never altered. Nil for a blank snippet.
    static func appending(_ snippet: String, to draft: String) -> String? {
        let text = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text + " " }
        return draft + (draft.last?.isWhitespace == true ? "" : " ") + text + " "
    }

    /// How a file restored for editing is shown again, by extension.
    static func attachmentKind(forExtension ext: String) -> InputAttachment.Kind {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return .image
        case "mp4", "mov", "m4v": return .video
        default: return .document
        }
    }
}

/// Re-running from a tool block keeps the blocks before it in its turn. A
/// block with nothing real before it (only empty text) means re-running the
/// whole turn instead.
enum ToolBlockRerun {
    static func hasContent(before index: Int, in blocks: [AssistantBlock]) -> Bool {
        blocks[..<index].contains { $0.kind != .text || !$0.content.isEmpty }
    }
}
