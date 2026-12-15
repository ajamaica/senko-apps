import Foundation

/// How long a tool ran, for its capsule. Nil for a value that cannot be shown.
enum ToolDurationText {
    static func text(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        if seconds < 1 { return String(format: "%.1fs", seconds) }
        if seconds < 60 { return "\(Int(seconds.rounded()))s" }
        // Past this the value is noise, and Int() would trap much further on.
        let whole = Int(min(seconds, 1e12))
        return "\(whole / 60)m \(whole % 60)s"
    }
}

/// The plain-text dump behind Copy Details. Built at tap time, because a
/// running tool's result can be large. The layout is copied into bug reports,
/// so its headings and field names are a format.
enum ToolDetailsReport {
    static func text(for block: AssistantBlock, snapshots: [ToolSnapshotItem]) -> String {
        let snapshot = snapshots.first { $0.id == block.toolUseId }
        let result = block.content.isEmpty ? (snapshot?.snapshot.text ?? "") : block.content
        let hasImage = !(block.imageFilePath ?? "").isEmpty || snapshot?.snapshot.type == .image
        let id = block.toolUseId.flatMap { $0.isEmpty ? nil : $0 } ?? "(none)"
        return [
            "## Tool Call",
            "name: \(wireName(for: block.kind))",
            "id: \(id)",
            "input:",
            input(block.toolInputArgs),
            "",
            "## Tool Result",
            "(\(result.count) chars, \(statusWord(block.toolStatus))\(hasImage ? ", screenshot" : ""))",
            result,
        ].joined(separator: "\n")
    }

    static func wireName(for kind: AssistantBlockKind) -> String {
        switch kind {
        case .shellTool: return "shell_execute"
        case .fileReadTool: return "file_read"
        case .fileWriteTool: return "file_write"
        case .fileEditTool: return "file_edit"
        case .browserTool: return "browser_use"
        case .readImageTool: return "read_image"
        case .memoryTool: return "memory"
        case .text, .thinking, .info: return "unknown"
        }
    }

    private static func statusWord(_ status: ToolBlockStatus?) -> String {
        switch status {
        case .success: return "success"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        case .running: return "running"
        case .streaming: return "streaming"
        case nil: return "unknown"
        }
    }

    private static func input(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "(no input captured)" }
        guard let data = raw.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed),
              let pretty = try? JSONSerialization.data(withJSONObject: value,
                                                       options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let text = String(data: pretty, encoding: .utf8) else { return raw }
        return text
    }
}
