import Foundation
import SQLite3

/// Session persistence implemented from frozen native API observations.
/// The list cache belongs to this repository; low-level deletion/memory changes
/// deliberately leave invalidation to their facade callers.
final class SessionRepository: SQLiteRepository {
    let connection: SQLiteConnection
    private var cachedList: [ChatSession]?

    init(connection: SQLiteConnection) { self.connection = connection }

    func invalidateListCache() { cachedList = nil }

    func create(modelId: String, title: String? = nil, source: String? = nil) -> ChatSession {
        invalidateListCache()
        let now = Date()
        let session = ChatSession(id: UUID().uuidString, title: title, category: nil,
                                  modelId: modelId, createdAt: now, updatedAt: now,
                                  lastMessage: nil, source: source, lastSyncedAt: nil,
                                  remoteDeviceId: nil, remoteDeviceName: nil, pinnedAt: nil,
                                  folderId: nil, documentRef: nil)
        _ = try? execute("""
            INSERT INTO sessions(id,title,model_id,created_at,updated_at,source,memory_enabled)
            VALUES (?,?,?,?,?,?,?)
            """, [.text(session.id), .text(title), .text(modelId), .number(now.timeIntervalSince1970),
                  .number(now.timeIntervalSince1970), .text(source), .number(defaultMemory ? 1 : 0)])
        // This existing API returns a value even when storage is unavailable.
        return session
    }

    func count() -> Int {
        (try? statement("SELECT COUNT(*) FROM sessions") {
            sqlite3_step($0) == SQLITE_ROW ? Int(sqlite3_column_int64($0, 0)) : 0
        }) ?? 0
    }

    func list() -> [ChatSession] {
        if let cachedList { return cachedList }
        let query = """
            SELECT \(columns),u.parts_json,u.sort_order,a.parts_json,a.sort_order
            FROM sessions s
            LEFT JOIN messages u ON u.rowid=(
                SELECT rowid FROM messages WHERE session_id=s.id AND role='user' AND (part_flags & 1) != 0
                ORDER BY sort_order DESC,rowid ASC LIMIT 1)
            LEFT JOIN messages a ON a.rowid=(
                SELECT rowid FROM messages WHERE session_id=s.id AND role='assistant' AND (part_flags & 3) != 0
                ORDER BY sort_order DESC,rowid ASC LIMIT 1)
            ORDER BY s.updated_at DESC
            """
        let result = readSessions(query, enriched: true)
        cachedList = result
        return result
    }

    /// The kind of document a session belongs to: nil when there is no such session or it belongs to none. Throws when
    /// the row can't be read or its document can't be decoded, so callers that guard on it can fail closed.
    func documentKind(_ id: String) throws -> String? {
        try statement("SELECT document_ref FROM sessions WHERE id=?", [.text(id)]) { cursor in
            let step = sqlite3_step(cursor)
            if step == SQLITE_DONE { return nil }
            guard step == SQLITE_ROW else { throw QueryFailure() }
            guard let raw = text(cursor, 0), !raw.isEmpty else { return nil }
            guard let ref = DocumentRef(json: raw) else { throw QueryFailure() }
            return ref.kind
        }
    }

    func get(_ id: String) -> ChatSession? {
        readSessions("SELECT \(columns) FROM sessions s WHERE s.id=?", [.text(id)]).first
    }

    func updateModelId(_ id: String, modelId: String) {
        invalidateListCache()
        _ = try? execute("UPDATE sessions SET model_id=? WHERE id=?", [.text(modelId), .text(id)])
    }

    func updateTitle(_ id: String, title: String, category: String? = nil) {
        invalidateListCache()
        _ = try? execute("UPDATE sessions SET title=?,category=COALESCE(?,category),updated_at=? WHERE id=?",
                         [.text(title), .text(category), .number(Date().timeIntervalSince1970), .text(id)])
    }

    func togglePin(_ id: String) -> Bool {
        invalidateListCache()
        return (try? statement("""
            UPDATE sessions SET pinned_at=CASE WHEN pinned_at IS NULL THEN ? ELSE NULL END
            WHERE id=? RETURNING pinned_at
            """, [.number(Date().timeIntervalSince1970), .text(id)]) { cursor in
                guard sqlite3_step(cursor) == SQLITE_ROW else { return false }
                let pinned = sqlite3_column_type(cursor, 0) != SQLITE_NULL
                guard sqlite3_step(cursor) == SQLITE_DONE else { return false }
                return pinned
            }) ?? false
    }

    func setDocumentRef(_ ref: DocumentRef?, for sessionId: String) {
        invalidateListCache()
        _ = try? execute("UPDATE sessions SET document_ref=? WHERE id=?", [.text(ref?.json), .text(sessionId)])
    }

    func newestSession(for ref: DocumentRef) -> ChatSession? {
        readSessions("""
            SELECT \(columns) FROM sessions s
            WHERE CASE WHEN json_valid(s.document_ref) THEN
                json_extract(s.document_ref,'$.kind')=? AND json_extract(s.document_ref,'$.id')=?
                ELSE 0 END
            ORDER BY s.updated_at DESC LIMIT 1
            """, [.text(ref.kind), .text(ref.id)]).first
    }

    func touch(_ sessionId: String) {
        invalidateListCache()
        _ = try? execute("UPDATE sessions SET updated_at=? WHERE id=?", [.number(Date().timeIntervalSince1970), .text(sessionId)])
    }

    func exists(id: String) -> Bool {
        (try? statement("SELECT 1 FROM sessions WHERE id=?", [.text(id)]) { sqlite3_step($0) == SQLITE_ROW }) ?? false
    }

    func deleteRow(_ id: String) {
        _ = try? execute("DELETE FROM sessions WHERE id=?", [.text(id)])
    }

    func memoryEnabled(sessionId: String) -> Bool {
        (try? statement("SELECT memory_enabled FROM sessions WHERE id=?", [.text(sessionId)]) { cursor in
            sqlite3_step(cursor) == SQLITE_ROW ? sqlite3_column_int64(cursor, 0) != 0 : defaultMemory
        }) ?? defaultMemory
    }

    func setMemoryEnabled(sessionId: String, enabled: Bool) {
        _ = try? execute("UPDATE sessions SET memory_enabled=? WHERE id=?", [.number(enabled ? 1 : 0), .text(sessionId)])
    }

    func extras(_ sessionId: String) -> (memoryEnabled: Bool, modelBinding: String?) {
        (try? statement("SELECT memory_enabled,model_binding FROM sessions WHERE id=?", [.text(sessionId)]) { cursor in
            guard sqlite3_step(cursor) == SQLITE_ROW else { return (true, nil) }
            return (sqlite3_column_int64(cursor, 0) != 0, text(cursor, 1))
        }) ?? (true, nil)
    }

    private var defaultMemory: Bool { UserDefaults.standard.object(forKey: "memory.global.enabled") as? Bool ?? true }

    private var columns: String {
        "s.id,s.title,s.category,s.model_id,s.created_at,s.updated_at,s.source,s.pinned_at,s.folder_id,s.document_ref,s.last_synced_at,s.remote_origin_device_id"
    }

    private func readSessions(_ sql: String, _ values: [Value] = [], enriched: Bool = false) -> [ChatSession] {
        (try? statement(sql, values) { cursor in
            var result: [ChatSession] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let id = text(cursor, 0), !id.isEmpty, let model = text(cursor, 3) else { continue }
                result.append(ChatSession(id: id, title: text(cursor, 1), category: text(cursor, 2),
                                          modelId: model, createdAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 4)),
                                          updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 5)),
                                          lastMessage: enriched ? listPreview(cursor) : nil,
                                          source: text(cursor, 6), lastSyncedAt: enriched ? date(cursor, 10) : nil,
                                          remoteDeviceId: enriched ? text(cursor, 11) : nil, remoteDeviceName: nil,
                                          pinnedAt: date(cursor, 7), folderId: text(cursor, 8),
                                          documentRef: text(cursor, 9).flatMap { DocumentRef(json: $0) }))
            }
            return result
        }) ?? []
    }

    private func listPreview(_ cursor: OpaquePointer) -> String? {
        let user = preview(text(cursor, 12))
        let assistant = preview(text(cursor, 14))
        guard let user else { return assistant }
        guard let assistant else { return user }
        return sqlite3_column_int64(cursor, 15) >= sqlite3_column_int64(cursor, 13) ? assistant : user
    }

    private func preview(_ payload: String?) -> String? {
        guard let payload, let parts = try? JSONDecoder().decode([ContentPart].self, from: Data(payload.utf8)) else { return nil }
        for part in parts.reversed() {
            if case .toolUse(let tool) = part { return toolPreview(tool) }
        }
        for part in parts.reversed() {
            guard case .text(let value) = part else { continue }
            var withoutFiles = value
            if let opening = withoutFiles.range(of: "<user-attached-files>") {
                let closing = withoutFiles.range(of: "</user-attached-files>", range: opening.upperBound..<withoutFiles.endIndex)
                withoutFiles.removeSubrange(opening.lowerBound..<(closing?.upperBound ?? withoutFiles.endIndex))
            }
            let stripped = MessagePresentationMapper.removingSystemReminders(MessagePresentationMapper.removingAttachmentMarkers(withoutFiles))
            let compact = stripped.replacingOccurrences(of: "\n", with: " ").split(separator: " ").joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // The row shows plain text: Markdown marks (headings, bold, links, an image's address) are dropped before
            // the cut, so a cut can't leave half a link. Text that is nothing but marks is shown as written.
            let plain = Self.plainPreview(stripped)
            if !plain.isEmpty { return String(plain.prefix(100)) }
            if !compact.isEmpty { return String(compact.prefix(100)) }
        }
        return parts.contains { if case .mediaRef = $0 { return true }; return false } ? "[Image]" : nil
    }

    /// A link's address, which may hold one level of brackets of its own: `(https://example.com/cat(1).png)`.
    private static let address = #"\((?:[^()]|\([^()]*\))*\)"#

    /// A message as one line of plain text. An image reads as its description, or "[Image]" without one; a link as
    /// its label. Code between fence lines is kept as written (only its spacing is evened out), so `2 ** 3` stays.
    static func plainPreview(_ text: String) -> String {
        var pieces: [String] = []
        var code = false
        var run: [String] = []
        func flush() {
            let joined = run.joined(separator: "\n")
            run = []
            if code {
                pieces.append(joined.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            } else {
                pieces.append(MarkdownStripper.plainText(joined
                    .replacingOccurrences(of: #"!\[\s*\]"# + address, with: "[Image]", options: .regularExpression)
                    .replacingOccurrences(of: #"!?\[([^\]]+)\]"# + address, with: "$1", options: .regularExpression)))
            }
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                code.toggle()
            } else {
                run.append(line)
            }
        }
        flush()
        return pieces.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func toolPreview(_ tool: ToolUse) -> String {
        let arguments = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        let title = (arguments["tool_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary: String
        if let title, !title.isEmpty { summary = title }
        else if tool.name == "shell_execute", let command = arguments["command"] as? String { summary = "$ " + command }
        else if let path = arguments["path"] as? String,
                let verb = ["file_read":"Reading ","file_write":"Writing ","file_edit":"Editing ","read_image":"Reading image "][tool.name] {
            summary = verb + path
        } else if tool.name == "browser_use" {
            summary = (arguments["action"] as? String ?? "browser_use") + " " + (arguments["url"] as? String ?? "browse")
        } else { summary = "🔧 " + tool.name }
        return summary.count > 100 ? String(summary.prefix(100)) + "…" : summary
    }

    private enum Value { case text(String?), number(Double) }
    private struct QueryFailure: Error {}

    @discardableResult
    private func execute(_ sql: String, _ values: [Value] = []) throws -> Int {
        try statement(sql, values) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw QueryFailure() }
            return Int(sqlite3_changes(connection.handle))
        }
    }

    private func statement<T>(_ sql: String, _ values: [Value] = [], _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let handle = connection.handle else { throw QueryFailure() }
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            if let cursor { sqlite3_finalize(cursor) }
            throw QueryFailure()
        }
        defer { sqlite3_finalize(cursor) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .number(let number): status = sqlite3_bind_double(cursor, index, number)
            case .text(let text):
                if let text {
                    status = text.withCString { sqlite3_bind_text(cursor, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                } else { status = sqlite3_bind_null(cursor, index) }
            }
            guard status == SQLITE_OK else { throw QueryFailure() }
        }
        return try body(cursor)
    }

    private func text(_ cursor: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(cursor, index).map { String(cString: $0) }
    }

    private func date(_ cursor: OpaquePointer, _ index: Int32) -> Date? {
        sqlite3_column_type(cursor, index) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(cursor, index))
    }
}
