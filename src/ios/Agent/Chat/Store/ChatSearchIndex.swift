import Foundation
import SQLite3

extension ChatStore {
    struct SearchResult {
        let session: ChatSession
        let matchSnippet: String?
        let titleMatched: Bool
    }

    struct SessionMeta {
        let id: String
        let title: String?
        let preview: String?
        let source: String?
        let startedAt: Date
        let lastActive: Date
        let messageCount: Int
    }
}

/// Read-only search, implemented from the frozen public API observations.
struct ChatSearchIndex: SQLiteRepository {
    typealias SearchResult = ChatStore.SearchResult
    typealias SessionMeta = ChatStore.SessionMeta
    let connection: SQLiteConnection

    func searchSessions(query: String) -> [SearchResult] {
        guard !query.isEmpty else { return [] }
        let pattern = Value.text("%" + query + "%")
        return rows("""
            SELECT s.id,s.title,s.category,s.model_id,s.created_at,s.updated_at,
                (SELECT parts_json FROM messages WHERE session_id=s.id AND parts_json LIKE ?
                 ORDER BY sort_order DESC,rowid DESC LIMIT 1)
            FROM sessions s
            WHERE s.title LIKE ? OR EXISTS(SELECT 1 FROM messages WHERE session_id=s.id AND parts_json LIKE ?)
            ORDER BY s.updated_at DESC,s.rowid ASC
            """, [pattern, pattern, pattern]) { cursor in
                guard let id = text(cursor, 0), let model = text(cursor, 3) else { return nil }
                let title = text(cursor, 1)
                let preview = text(cursor, 6).flatMap(Self.extractTextFromPartsJSON)
                let session = ChatSession(id: id, title: title, category: text(cursor, 2), modelId: model,
                                          createdAt: date(cursor, 4), updatedAt: date(cursor, 5), lastMessage: preview,
                                          source: nil, lastSyncedAt: nil, remoteDeviceId: nil, remoteDeviceName: nil,
                                          pinnedAt: nil, folderId: nil, documentRef: nil)
                return SearchResult(session: session, matchSnippet: preview,
                                    titleMatched: title?.range(of: query, options: .caseInsensitive) != nil)
            }
    }

    func querySessionsMeta(sessionIds: [String]? = nil, keywords: [String]? = nil, limit: Int = 100,
                           startDate: Date? = nil, endDate: Date? = nil) -> [SessionMeta] {
        var filter = Filter()
        filter.identifiers(sessionIds, column: "s.id")
        filter.dates(startDate, endDate, column: "s.updated_at")
        for word in keywords ?? [] {
            filter.clauses.append("(s.title LIKE ? OR EXISTS(SELECT 1 FROM messages WHERE session_id=s.id AND parts_json LIKE ?))")
            filter.values += [.text("%" + word + "%"), .text("%" + word + "%")]
        }
        return rows("""
            SELECT s.id,s.title,s.source,s.created_at,s.updated_at,
                (SELECT COUNT(*) FROM messages WHERE session_id=s.id),
                (SELECT parts_json FROM messages WHERE session_id=s.id AND role='user'
                 ORDER BY sort_order ASC,rowid DESC LIMIT 1)
            FROM sessions s WHERE \(filter.sql)
            ORDER BY s.updated_at DESC,s.rowid ASC LIMIT ?
            """, filter.values + [.integer(limit)]) { cursor in
                guard let id = text(cursor, 0) else { return nil }
                let preview = text(cursor, 6).flatMap(Self.extractTextFromPartsJSON).map { String($0.prefix(60)) }
                return SessionMeta(id: id, title: text(cursor, 1), preview: preview, source: text(cursor, 2),
                                   startedAt: date(cursor, 3), lastActive: date(cursor, 4),
                                   messageCount: Int(sqlite3_column_int64(cursor, 5)))
            }
    }

    func searchMessages(sessionIds: [String]? = nil, keywords: [String], limit: Int = 50,
                        startDate: Date? = nil, endDate: Date? = nil)
        -> [(sessionId: String, sessionTitle: String?, messageId: String, role: String, createdAt: Date, snippet: String)] {
        guard !keywords.isEmpty, limit != 0 else { return [] }
        var filter = Filter()
        filter.identifiers(sessionIds, column: "m.session_id")
        filter.dates(startDate, endDate, column: "m.created_at")
        for word in keywords {
            filter.clauses.append("m.parts_json LIKE ?")
            filter.values.append(.text("%" + word + "%"))
        }
        // Preserve the observed candidate window before empty previews are removed.
        let window = limit < 0 ? -1 : (limit > Int.max / 3 ? Int.max : limit * 3)
        let matches: [(String, String?, String, String, Date, String)] = rows("""
            SELECT m.session_id,s.title,m.id,m.role,m.created_at,m.parts_json
            FROM messages m LEFT JOIN sessions s ON s.id=m.session_id
            WHERE \(filter.sql) ORDER BY m.created_at DESC,m.rowid ASC LIMIT ?
            """, filter.values + [.integer(window)]) { cursor in
                guard let session = text(cursor, 0), let id = text(cursor, 2), let role = text(cursor, 3),
                      let payload = text(cursor, 5), let preview = Self.extractTextFromPartsJSON(payload) else { return nil }
                let title = text(cursor, 1).flatMap { $0.isEmpty ? nil : $0 }
                return (session, title, id, role, date(cursor, 4), preview)
            }
        return Array(matches.prefix(max(1, limit)))
    }

    func loadMessagePage(sessionId: String, offset: Int = 0, limit: Int = 20, maxChars: Int = 1000,
                         startDate: Date? = nil, endDate: Date? = nil)
        -> [(messageId: String, role: String, createdAt: Date, text: String, truncated: Bool)] {
        var filter = Filter(clauses: ["session_id=?"], values: [.text(sessionId)])
        filter.dates(startDate, endDate, column: "created_at")
        let cap = max(0, maxChars)
        return rows("""
            SELECT id,role,created_at,parts_json FROM messages WHERE \(filter.sql)
            ORDER BY sort_order ASC,created_at ASC,rowid ASC LIMIT ? OFFSET ?
            """, filter.values + [.integer(limit), .integer(offset)]) { cursor in
                guard let id = text(cursor, 0), let role = text(cursor, 1), let payload = text(cursor, 3),
                      let full = Self.extractFullTextFromPartsJSON(payload) else { return nil }
                return (id, role, date(cursor, 2), String(full.prefix(cap)), full.count > cap)
            }
    }

    func messageCount(sessionId: String, startDate: Date? = nil, endDate: Date? = nil) -> Int {
        var filter = Filter(clauses: ["session_id=?"], values: [.text(sessionId)])
        filter.dates(startDate, endDate, column: "created_at")
        return rows("SELECT COUNT(*) FROM messages WHERE " + filter.sql, filter.values) {
            Int(sqlite3_column_int64($0, 0))
        }.first ?? 0
    }

    static func extractFullTextFromPartsJSON(_ json: String) -> String? {
        guard let parts = decode(json) else { return nil }
        let texts = parts.compactMap { part -> String? in
            guard case .text(let value) = part else { return nil }
            let cleaned = clean(value)
            return cleaned.isEmpty ? nil : cleaned
        }
        if !texts.isEmpty { return texts.joined(separator: "\n\n") }
        if hasMedia(parts) { return "[Image]" }
        let tools = parts.compactMap { part -> String? in
            if case .toolUse(let tool) = part { return toolLabel(tool) }
            return nil
        }
        if !tools.isEmpty { return tools.joined(separator: ", ") }
        let results = parts.compactMap { part -> String? in
            if case .toolResult(let result) = part { return "[Tool result: " + result.output.prefix(200) + "]" }
            return nil
        }
        return results.isEmpty ? nil : results.joined(separator: "\n")
    }

    static func extractTextFromPartsJSON(_ json: String) -> String? {
        guard let parts = decode(json) else { return nil }
        for part in parts.reversed() {
            if case .toolUse(let tool) = part { return toolLabel(tool) }
        }
        for part in parts.reversed() {
            guard case .text(let value) = part else { continue }
            let plain = MarkdownStripper.plainText(clean(value)).replacingOccurrences(of: "\n", with: " ")
                .split(separator: " ").joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty { return String(plain.prefix(100)) }
        }
        return hasMedia(parts) ? "[Image]" : nil
    }

    private static func decode(_ json: String) -> [ContentPart]? {
        try? JSONDecoder().decode([ContentPart].self, from: Data(json.utf8))
    }

    private static func hasMedia(_ parts: [ContentPart]) -> Bool {
        parts.contains { if case .mediaRef = $0 { return true }; return false }
    }

    private static func clean(_ value: String) -> String {
        // Reminders leave first: one that mentions the files tag must not cut the preview short.
        var result = MessagePresentationMapper.removingSystemReminders(value)
        if let opening = result.range(of: "<user-attached-files>") {
            let end = result.range(of: "</user-attached-files>", range: opening.upperBound..<result.endIndex)?.upperBound ?? result.endIndex
            result.removeSubrange(opening.lowerBound..<end)
        }
        return MessagePresentationMapper.removingAttachmentMarkers(result)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func toolLabel(_ tool: ToolUse) -> String {
        let fields = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        func nonempty(_ key: String) -> String? {
            guard let raw = fields[key] as? String else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }

        var label = "🔧 " + tool.name
        if let title = nonempty("tool_title") {
            label = title
        } else {
            switch tool.name {
            case "shell_execute":
                if let command = nonempty("command") { label = "$ " + command }
            case "file_read", "file_write", "file_edit", "read_image":
                if let path = nonempty("path"),
                   let verb = ["file_read":"Reading ", "file_write":"Writing ",
                               "file_edit":"Editing ", "read_image":"Reading image "][tool.name] {
                    label = verb + path
                }
            case "browser_use":
                let action = nonempty("action") ?? "browse"
                label = nonempty("url").map { action + " " + $0 } ?? ("browser_use " + action)
            case "memory_write":
                if let content = nonempty("content") { label = "memory_write: " + content }
            case "memory_get":
                let keywords: String?
                if let values = fields["keywords"] as? [Any] {
                    // Array strings retain their whitespace and comma positions.
                    keywords = values.compactMap { $0 as? String }.joined(separator: ", ")
                } else {
                    keywords = nonempty("keywords")
                }
                if let keywords, !keywords.isEmpty { label = "memory_get: " + keywords }
            default: break
            }
        }
        return label.count > 100 ? String(label.prefix(100)) + "…" : label
    }

    private enum Value { case text(String), integer(Int), real(Double) }
    private struct Filter {
        var clauses: [String] = []
        var values: [Value] = []
        var sql: String { clauses.isEmpty ? "1" : clauses.joined(separator: " AND ") }

        mutating func identifiers(_ ids: [String]?, column: String) {
            guard let ids, !ids.isEmpty else { return }
            clauses.append(column + " IN (" + Array(repeating: "?", count: ids.count).joined(separator: ",") + ")")
            values += ids.map(Value.text)
        }

        mutating func dates(_ start: Date?, _ end: Date?, column: String) {
            if let start { clauses.append(column + ">=?"); values.append(.real(start.timeIntervalSince1970)) }
            if let end { clauses.append(column + "<=?"); values.append(.real(end.timeIntervalSince1970)) }
        }
    }

    private func rows<T>(_ sql: String, _ bindings: [Value], _ transform: (OpaquePointer) -> T?) -> [T] {
        guard let handle = connection.handle else { return [] }
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            if let cursor { sqlite3_finalize(cursor) }
            return []
        }
        defer { sqlite3_finalize(cursor) }
        for (offset, value) in bindings.enumerated() {
            let position = Int32(offset + 1)
            let status: Int32
            switch value {
            case .integer(let number): status = sqlite3_bind_int64(cursor, position, Int64(number))
            case .real(let number): status = sqlite3_bind_double(cursor, position, number)
            case .text(let string):
                status = string.withCString { sqlite3_bind_text(cursor, position, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            }
            guard status == SQLITE_OK else { return [] }
        }
        var output: [T] = []
        while true {
            switch sqlite3_step(cursor) {
            case SQLITE_ROW: if let item = transform(cursor) { output.append(item) }
            case SQLITE_DONE: return output
            default: return []
            }
        }
    }

    private func text(_ cursor: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(cursor, column).map { String(cString: $0) }
    }

    private func date(_ cursor: OpaquePointer, _ column: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(cursor, column))
    }
}
