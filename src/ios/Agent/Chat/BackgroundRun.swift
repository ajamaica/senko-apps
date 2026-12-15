import Foundation

/// The body of the "task finished" notification, from the model history.
enum CompletionSummary {
    /// The latest reply that made no tool calls, else the latest reply with
    /// text, as plain text cut to 200 characters. The bridge turn inserted
    /// when a queued message interrupts a tool loop is addressed to the model,
    /// so it never counts; when it is all there is, the run was interrupted.
    static func text(_ history: [AgentMessage]) -> String {
        let replies = history.filter { $0.role == .assistant }
        let shown = replies.filter { !RawMessage.isInternalBridgeText(rawText($0)) }
        if let last = shown.last(where: { !callsTools($0) }), case let text = plainText(last), !text.isEmpty {
            return String(text.prefix(200))
        }
        if let last = shown.last(where: { !plainText($0).isEmpty }) {
            return String(plainText(last).prefix(200))
        }
        if replies.count != shown.count {
            return AppLocalized("Task interrupted by a new message. Open the session to continue.")
        }
        return AppLocalized("Task completed.")
    }

    private static func rawText(_ message: AgentMessage) -> String {
        message.parts.compactMap { part -> String? in
            if case .text(let text) = part { return text } else { return nil }
        }.joined(separator: "\n")
    }

    private static func plainText(_ message: AgentMessage) -> String {
        MarkdownStripper.plainText(rawText(message))
    }

    private static func callsTools(_ message: AgentMessage) -> Bool {
        message.parts.contains { if case .toolUse = $0 { return true } else { return false } }
    }
}

/// One line about the tool the agent is on, logged while in the background.
enum ToolStatusLine {
    static func name(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .text: return "text"
        case .thinking: return "thinking"
        case .shellTool: return "shell"
        case .fileReadTool: return "file_read"
        case .fileWriteTool: return "file_write"
        case .fileEditTool: return "file_edit"
        case .browserTool: return "browser"
        case .readImageTool: return "read_image"
        case .memoryTool: return "memory"
        case .info: return "info"
        }
    }

    static func status(_ status: ToolBlockStatus?) -> String {
        switch status {
        case .streaming(let bytes): return "streaming(\(bytes)B)"
        case .running: return "running"
        case .success: return "success"
        case .failed(let message): return "failed(\(message.prefix(50)))"
        case .cancelled: return "cancelled"
        case nil: return "pending"
        }
    }

    /// The model's title for the call when it gave one, else the derived description.
    static func description(_ block: AssistantBlock) -> String {
        block.toolSummary ?? block.toolDescription
    }

    /// `browser` is the active tab's URL and whether it is loading, for browser calls.
    static func line(_ block: AssistantBlock, pids: Set<Int32>, browser: (url: String, loading: Bool)?, now: Date = Date()) -> String {
        let elapsed = block.toolStartTime.map { String(format: "%.1fs", now.timeIntervalSince($0)) } ?? "?"
        var line = "tool=\(name(block.kind)) status=\(status(block.toolStatus)) elapsed=\(elapsed)"
        if !pids.isEmpty { line += " pids=[\(pids.sorted().map(String.init).joined(separator: ","))]" }
        line += " desc=\"\(description(block).prefix(40))\""
        if !block.content.isEmpty {
            line += " output=\"...\(block.content.suffix(80).replacingOccurrences(of: "\n", with: "↵"))\""
        }
        if case .browserTool = block.kind, let browser {
            if !browser.url.isEmpty { line += " url=\(browser.url.prefix(60))" }
            if browser.loading { line += " loading=true" }
        }
        return line
    }

    /// For logging: "unlimited" when not on a background clock.
    static func remaining(_ seconds: TimeInterval) -> String {
        seconds > 99999 ? "unlimited" : String(format: "%.1fs", seconds)
    }
}
