import Foundation
import SQLite3

/// Independently implemented from the native SQLite contract and frozen fixtures.
/// A savepoint keeps message writes and same-connection dirty records together,
/// without taking ownership of an enclosing transaction.
struct MessageRepository: SQLiteRepository {
    let connection: SQLiteConnection
    let sessions: SessionRepository

    @discardableResult
    func append(_ messages: [RawMessage], markDirty: DirtyMarker) -> Set<String> {
        sessions.invalidateListCache()
        let accepted = messages.filter { message in
            message.role != .assistant || message.parts.contains { part in
                if case .text(let value) = part { return !value.isEmpty }
                return true
            }
        }
        guard !accepted.isEmpty else { return [] }
        return atomic {
            var touched: Set<String> = []
            for message in accepted {
                let order = try highestOrder(message.sessionId) + 1
                let values: [Binding] = [
                    .text(message.id), .text(message.sessionId), .text(message.role.rawValue),
                    .text(try json(message.parts)), .real(message.createdAt.timeIntervalSince1970),
                    .text(try message.tokenUsage.map(json)), .integer(order), .text(message.reasoningContent),
                    .integer(message.streamInterruptCount), .real(message.createdAt.timeIntervalSince1970),
                    .text(message.errorInfo), .integer(PartFlags(parts: message.parts).rawValue),
                    .text(message.modelId), .text(message.modelDisplayName),
                    .text(message.providerType), .text(message.providerInstanceId),
                ]
                try write("""
                    INSERT OR IGNORE INTO messages
                    (id,session_id,role,parts_json,created_at,token_usage,sort_order,
                     reasoning_content,stream_interrupt_count,updated_at,error_info,part_flags,
                     model_id,model_display_name,provider_type,provider_instance_id)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, values)
                // A duplicate is an idempotent append. A trigger that silently
                // discards a new id must not produce a success/dirty record.
                guard try containsMessage(message.id) else { throw StorageFailure() }
                touched.insert(message.sessionId)
                try recordDirty("Message", message.id, "upsert", markDirty)
            }
            for id in touched {
                try trimHistory(id)
                guard try write("UPDATE sessions SET updated_at=? WHERE id=?",
                                [.real(Date().timeIntervalSince1970), .text(id)]) > 0 else {
                    throw StorageFailure()
                }
                try recordDirty("Session", id, "upsert", markDirty)
            }
            return touched
        } ?? []
    }

    func writeStats(sessionId: String) -> (count: Int, maxSortOrder: Int) {
        (try? statement("SELECT COUNT(*),MAX(sort_order) FROM messages WHERE session_id=?", [.text(sessionId)]) { cursor in
            guard sqlite3_step(cursor) == SQLITE_ROW else { throw StorageFailure() }
            return (Int(sqlite3_column_int64(cursor, 0)),
                    sqlite3_column_type(cursor, 1) == SQLITE_NULL ? -1 : Int(sqlite3_column_int64(cursor, 1)))
        }) ?? (0, -1)
    }

    func load(sessionId: String) -> [RawMessage] {
        (try? statement("""
            SELECT id,role,parts_json,created_at,token_usage,sort_order,reasoning_content,
                   stream_interrupt_count,error_info,model_id,model_display_name,provider_type,provider_instance_id
            FROM messages WHERE session_id=? ORDER BY sort_order,created_at,id
            """, [.text(sessionId)]) { cursor in
            var messages: [RawMessage] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let id = string(cursor, 0), let roleName = string(cursor, 1),
                      let role = MessageRole(rawValue: roleName) else { continue }
                var message = RawMessage(id: id, sessionId: sessionId, role: role,
                                         parts: decode([ContentPart].self, string(cursor, 2)) ?? [],
                                         createdAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 3)))
                message.tokenUsage = decode(StoredTokenUsage.self, string(cursor, 4))
                message.sortOrder = Int(sqlite3_column_int64(cursor, 5))
                message.reasoningContent = string(cursor, 6)
                message.streamInterruptCount = Int(sqlite3_column_int64(cursor, 7))
                message.errorInfo = string(cursor, 8)
                message.modelId = string(cursor, 9)
                message.modelDisplayName = string(cursor, 10)
                message.providerType = string(cursor, 11)
                message.providerInstanceId = string(cursor, 12)
                messages.append(message)
            }
            return messages
        }) ?? []
    }

    func interruptedSessionsWithTailDate() -> [String: Date] {
        (try? statement("""
            SELECT m.session_id,m.role,m.parts_json,m.created_at
            FROM messages m
            WHERE m.rowid=(SELECT tail.rowid FROM messages tail WHERE tail.session_id=m.session_id
                           ORDER BY tail.sort_order DESC,tail.created_at DESC,tail.id DESC LIMIT 1)
            """) { cursor in
            var dates: [String: Date] = [:]
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let id = string(cursor, 0), let rawRole = string(cursor, 1),
                      let role = MessageRole(rawValue: rawRole) else { continue }
                let parts = decode([ContentPart].self, string(cursor, 2)) ?? []
                guard RawMessage.isInterruptedTail(role: role, parts: parts) else { continue }
                let time = sqlite3_column_double(cursor, 3)
                dates[id] = time > 0 ? Date(timeIntervalSince1970: time) : Date()
            }
            return dates
        }) ?? [:]
    }

    func deleteAll(sessionId: String, markDirty: DirtyMarker) {
        remove(sessionId: sessionId, after: nil, markDirty: markDirty)
    }

    func updateParts(messageId: String, parts: [ContentPart], markDirty: DirtyMarker) {
        _ = atomic {
            let payload = try json(parts)
            let changed = try write("UPDATE messages SET parts_json=?,part_flags=?,updated_at=? WHERE id=?",
                                    [.text(payload), .integer(PartFlags(parts: parts).rawValue),
                                     .real(Date().timeIntervalSince1970), .text(messageId)])
            if changed > 0 { try recordDirty("Message", messageId, "upsert", markDirty) }
        }
    }

    func deleteAfter(sessionId: String, keepCount: Int, markDirty: DirtyMarker) {
        guard keepCount > 0 else { deleteAll(sessionId: sessionId, markDirty: markDirty); return }
        _ = atomic {
            let cutoff: Int? = try statement("SELECT sort_order FROM messages WHERE session_id=? ORDER BY sort_order LIMIT 1 OFFSET ?",
                                             [.text(sessionId), .integer(keepCount - 1)]) { cursor in
                guard sqlite3_step(cursor) == SQLITE_ROW else { return nil }
                return Int(sqlite3_column_int64(cursor, 0))
            }
            guard let cutoff else { return }
            try removeRows(sessionId: sessionId, after: cutoff, markDirty: markDirty)
        }
    }

    @discardableResult
    func updateErrorInfo(messageId: String, errorInfo: String?) -> Bool {
        let text = errorInfo?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? write("UPDATE messages SET error_info=? WHERE id=?",
                           [.text(text?.isEmpty == false ? text : nil), .text(messageId)]))
            .map { $0 > 0 } ?? false
    }

    func prune(sessionId: String) {
        _ = atomic { try trimHistory(sessionId) }
    }

    func nextSortOrder(sessionId: String) -> Int {
        ((try? highestOrder(sessionId)) ?? -1) + 1
    }

    private func recordDirty(_ type: String, _ id: String, _ operation: String, _ marker: DirtyMarker) throws {
        marker(type, id, operation)
        // A callback can cause SQLite to roll back the whole transaction. Stop
        // before another callback or mutation can escape into autocommit mode.
        guard let handle = connection.handle, sqlite3_get_autocommit(handle) == 0 else { throw StorageFailure() }
    }

    private func remove(sessionId: String, after cutoff: Int?, markDirty: DirtyMarker) {
        _ = atomic { try removeRows(sessionId: sessionId, after: cutoff, markDirty: markDirty) }
    }

    private func removeRows(sessionId: String, after cutoff: Int?, markDirty: DirtyMarker) throws {
        let predicate = "session_id=?" + (cutoff == nil ? "" : " AND sort_order>?")
        var bindings: [Binding] = [.text(sessionId)]
        if let cutoff { bindings.append(.integer(cutoff)) }
        let ids = try statement("SELECT id FROM messages WHERE " + predicate, bindings) { cursor in
            var ids: [String] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                if let id = string(cursor, 0) { ids.append(id) }
            }
            return ids
        }
        for id in ids { try recordDirty("Message", id, "delete", markDirty) }
        try write("DELETE FROM messages WHERE " + predicate, bindings)
        let remaining = try statement("SELECT 1 FROM messages WHERE " + predicate + " LIMIT 1", bindings) {
            sqlite3_step($0) == SQLITE_ROW
        }
        // RAISE(IGNORE) can report success while retaining a selected row.
        // Its deletion marker must not outlive that ignored local deletion.
        guard !remaining else { throw StorageFailure() }
    }

    private func highestOrder(_ sessionId: String) throws -> Int {
        try statement("SELECT MAX(sort_order) FROM messages WHERE session_id=?", [.text(sessionId)]) { cursor in
            guard sqlite3_step(cursor) == SQLITE_ROW else { throw StorageFailure() }
            return sqlite3_column_type(cursor, 0) == SQLITE_NULL ? -1 : Int(sqlite3_column_int64(cursor, 0))
        }
    }

    private func containsMessage(_ id: String) throws -> Bool {
        try statement("SELECT 1 FROM messages WHERE id=?", [.text(id)]) { sqlite3_step($0) == SQLITE_ROW }
    }

    private func trimHistory(_ sessionId: String) throws {
        try write("""
            DELETE FROM messages WHERE rowid IN (
                SELECT rowid FROM messages WHERE session_id=?
                ORDER BY sort_order DESC,created_at DESC,id DESC LIMIT -1 OFFSET 2048
            )
            """, [.text(sessionId)])
    }

    private struct StorageFailure: Error {}
    private enum Binding {
        case text(String?), integer(Int), real(Double)
    }

    private func atomic<Value>(_ operation: () throws -> Value) -> Value? {
        guard connection.handle != nil else { return nil }
        defer { sessions.invalidateListCache() }
        return try? connection.writeSavepoint("message_", operation)
    }

    @discardableResult
    private func write(_ sql: String, _ values: [Binding] = []) throws -> Int {
        try statement(sql, values) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw StorageFailure() }
            return Int(sqlite3_changes(connection.handle))
        }
    }

    private func statement<Value>(_ sql: String, _ values: [Binding] = [],
                                  _ body: (OpaquePointer) throws -> Value) throws -> Value {
        guard let database = connection.handle else { throw StorageFailure() }
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            if let cursor { sqlite3_finalize(cursor) }
            throw StorageFailure()
        }
        defer { sqlite3_finalize(cursor) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .text(let value):
                if let value {
                    status = value.withCString {
                        sqlite3_bind_text(cursor, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                } else { status = sqlite3_bind_null(cursor, index) }
            case .integer(let value): status = sqlite3_bind_int64(cursor, index, Int64(value))
            case .real(let value): status = sqlite3_bind_double(cursor, index, value)
            }
            guard status == SQLITE_OK else { throw StorageFailure() }
        }
        return try body(cursor)
    }

    private func string(_ cursor: OpaquePointer, _ index: Int32) -> String? {
        guard let bytes = sqlite3_column_text(cursor, index) else { return nil }
        return String(cString: bytes)
    }

    private func json<Value: Encodable>(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ source: String?) -> Value? {
        source.flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }
}
