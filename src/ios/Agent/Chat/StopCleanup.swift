import Foundation

/// What Stop leaves of the reply it interrupted. The candidate is the last
/// assistant message (a queued prompt may sit after it); "committed" blocks
/// are those already written to the model history.
enum StopCleanup {
    enum Plan: Equatable {
        /// Stopped during a tool round: the results are in the history already.
        /// Unfinished tools are marked cancelled and text streamed after the
        /// last result is written down so it survives.
        case afterToolResult
        /// Stopped before anything arrived: the empty reply goes.
        case dropPlaceholder
        /// Stopped while text or a tool call was streaming: decided on what remains.
        case streaming
    }

    /// What became of a reply stopped mid-stream, once half-streamed tool calls are gone.
    enum Outcome: Equatable {
        /// Keep it; its partial text goes into the history.
        case keepPartial
        /// Nothing new since the last committed iteration: back to that point.
        case backToCommitted
        /// Nothing at all: the reply goes.
        case dropReply
    }

    static let interruptedNote = "<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>"

    static func plan(historyEndsWithToolResult: Bool, blocks: [AssistantBlock], previouslyCommitted: Int) -> Plan {
        if historyEndsWithToolResult { return .afterToolResult }
        let hasText = blocks.contains { $0.kind == .text && !$0.content.isEmpty }
        let hasTool = blocks.contains { $0.toolStatus != nil }
        return !hasText && !hasTool && previouslyCommitted == 0 ? .dropPlaceholder : .streaming
    }

    static func outcome(blocks: [AssistantBlock], previouslyCommitted: Int) -> Outcome {
        if blocks.contains(where: { !$0.content.isEmpty }) { return .keepPartial }
        return previouslyCommitted > 0 ? .backToCommitted : .dropReply
    }

    /// The text streamed from `start` on, closed by the interrupted note; nil
    /// when there is none.
    static func interruptedText(_ blocks: [AssistantBlock], from start: Int) -> [AgentContentPart]? {
        let texts = blocks[min(start, blocks.count)...].filter { $0.kind == .text && !$0.content.isEmpty }.map { AgentContentPart.text($0.content) }
        return texts.isEmpty ? nil : texts + [.text(interruptedNote)]
    }

    /// Whether the history's last entry carries tool results.
    static func endsWithToolResult(_ history: [AgentMessage]) -> Bool {
        guard let last = history.last, last.role == .user else { return false }
        return last.parts.contains { if case .toolResult = $0 { return true } else { return false } }
    }
}

/// Prompts queued while a turn ran become one user turn: per prompt, its
/// source note (only alongside text), its attachments, then its text.
enum QueuedTurn {
    static func parts(_ prompts: [QueuedPrompt], attachments: (QueuedPrompt) -> [AgentContentPart]) -> [AgentContentPart] {
        prompts.flatMap { prompt -> [AgentContentPart] in
            var parts: [AgentContentPart] = []
            let note = prompt.sourceNote
                ?? WebhookRouter.note(for: prompt.text, fileNames: prompt.attachments.map(\.fileName))
            if let note, !prompt.text.isEmpty { parts.append(.text(note)) }
            if !prompt.attachments.isEmpty { parts += attachments(prompt) }
            if !prompt.text.isEmpty { parts.append(.text(PromptTags.neutralizeUserText(prompt.text))) }
            return parts
        }
    }
}

/// `[PairDiag]`: each history entry's tool calls (TU) and results (TR), then
/// any result without its call or call without its result.
enum ToolPairingReport {
    static func of(_ history: [AgentMessage], tag: String) -> String {
        var calls: [String] = []
        var results: [String] = []
        let rows = history.enumerated().map { index, entry -> String in
            var uses: [String] = []
            var answers: [String] = []
            var text = false
            for part in entry.parts {
                switch part {
                case .toolUse(let id, _, _): uses.append(id); calls.append(id)
                case .toolResult(let id, _, _, _, _, _, _, _): answers.append(id); results.append(id)
                case .text(let t): text = text || !t.isEmpty
                case .imageData: break
                }
            }
            return "  [\(index)] \(entry.role.rawValue)\(text ? " text" : "")"
                + (uses.isEmpty ? "" : " TU:[\(uses.map { String($0.prefix(8)) }.joined(separator: ","))]")
                + (answers.isEmpty ? "" : " TR:[\(answers.map { String($0.prefix(8)) }.joined(separator: ","))]")
        }
        let orphanResults = results.filter { !calls.contains($0) }.map { String($0.prefix(8)) }
        let orphanCalls = calls.filter { !results.contains($0) }.map { String($0.prefix(8)) }
        let verdict = orphanResults.isEmpty && orphanCalls.isEmpty ? "PAIRING-OK"
            : "ORPHANS orphanTR=[\(orphanResults.joined(separator: ","))] orphanTU=[\(orphanCalls.joined(separator: ","))]"
        return "[PairDiag] \(tag) count=\(history.count) \(verdict)\n\(rows.joined(separator: "\n"))"
    }
}
