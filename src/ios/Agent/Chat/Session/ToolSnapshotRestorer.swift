import Foundation

/// Rebuilds the snapshot bar from stored tool results.
enum ToolSnapshotRestorer {
    /// How much recovered file content a file_write snapshot shows.
    static let filePreviewLineLimit = 200

    /// One item per stored result that carries a snapshot, in row order.
    /// A result whose call isn't stored is labelled "tool".
    static func snapshots(in rows: [RawMessage], mediaResolver: @escaping (MediaRef) -> URL) -> [ToolSnapshotItem] {
        let calls = firstCalls(in: rows)
        return rows.flatMap(\.parts).compactMap { part in
            guard case .toolResult(let result) = part, let snapshot = result.snapshot else { return nil }
            let call = calls[result.toolUseId]
            return ToolSnapshotItem(id: result.toolUseId, toolName: call?.name ?? "tool",
                                    snapshot: restored(snapshot, call: call), mediaResolver: mediaResolver)
        }
    }

    /// The first stored call for each tool-use id.
    static func firstCalls(in rows: [RawMessage]) -> [String: ToolUse] {
        var calls: [String: ToolUse] = [:]
        for case .toolUse(let use) in rows.flatMap(\.parts) where calls[use.toolUseId] == nil {
            calls[use.toolUseId] = use
        }
        return calls
    }

    /// Older builds stored a file_write's confirmation line ("Wrote to …")
    /// as its snapshot. Those show the written content instead, taken from
    /// the call's `content` argument, when the call still has it.
    static func restored(_ snapshot: ToolSnapshot, call: ToolUse?) -> ToolSnapshot {
        guard let call, call.name == "file_write",
              let text = snapshot.text, text.hasPrefix("Wrote to ") || text.hasPrefix("Appended to "),
              let content = writtenContent(of: call), !content.isEmpty else { return snapshot }
        let preview = content.components(separatedBy: "\n").prefix(filePreviewLineLimit).joined(separator: "\n")
        return ToolSnapshot(type: .text, text: preview, mediaRef: nil, duration: snapshot.duration)
    }

    /// The `content` string of a call's JSON arguments.
    static func writtenContent(of call: ToolUse) -> String? {
        let arguments = (try? JSONSerialization.jsonObject(with: Data(call.input.utf8))) as? [String: Any]
        return arguments?["content"] as? String
    }
}
