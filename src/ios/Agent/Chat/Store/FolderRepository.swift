import Foundation
import SQLite3

/// Folder persistence derived from frozen public contracts and native observations.
struct FolderRepository: SQLiteRepository {
    let connection: SQLiteConnection
    let sessions: SessionRepository

    func list() -> [ChatFolder] {
        folders("SELECT \(fields) FROM folders ORDER BY updated_at DESC,rowid ASC")
    }

    func get(_ id: String) -> ChatFolder? {
        folders("SELECT \(fields) FROM folders WHERE id=?", [.text(id)]).first
    }

    func create(name: String, icon: String? = nil, color: String? = nil, origin: String = "manual", desc: String? = nil) -> ChatFolder {
        let now = Date()
        let folder = ChatFolder(name: name, icon: icon, color: color, origin: origin,
                                desc: descriptionValue(desc), createdAt: now, updatedAt: now)
        _ = try? write("""
            INSERT INTO folders(id,name,icon,color,origin,sort_index,description,created_at,updated_at)
            VALUES (?,?,?,?,?,0,?,?,?)
            """, [.text(folder.id), .text(name), .text(icon), .text(color), .text(origin),
                  .text(folder.desc), .number(now.timeIntervalSince1970), .number(now.timeIntervalSince1970)])
        // The existing nonthrowing API returns its value even if persistence fails.
        return folder
    }

    func rename(_ id: String, name: String, desc: String? = nil) {
        var assignments = "name=?,updated_at=?"
        var parameters: [Parameter] = [.text(name), .number(Date().timeIntervalSince1970)]
        if let desc {
            assignments += ",description=?"
            parameters.append(.text(descriptionValue(desc)))
        }
        parameters.append(.text(id))
        _ = try? write("UPDATE folders SET \(assignments) WHERE id=?", parameters)
    }

    func togglePin(_ id: String) -> Bool {
        sessions.invalidateListCache()
        let now = Date().timeIntervalSince1970
        return (try? prepared("""
            UPDATE folders SET pinned_at=CASE WHEN pinned_at IS NULL THEN ? ELSE NULL END,updated_at=?
            WHERE id=? RETURNING pinned_at
            """, [.number(now), .number(now), .text(id)]) { cursor in
                guard sqlite3_step(cursor) == SQLITE_ROW else { return false }
                let pinned = sqlite3_column_type(cursor, 0) != SQLITE_NULL
                guard sqlite3_step(cursor) == SQLITE_DONE else { return false }
                return pinned
            }) ?? false
    }

    func sessionIds(inFolder folderId: String) -> [String] {
        (try? prepared("SELECT id FROM sessions WHERE folder_id=? ORDER BY updated_at DESC,rowid ASC", [.text(folderId)]) { cursor in
            var ids: [String] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                if let id = string(cursor, 0), !id.isEmpty { ids.append(id) }
            }
            return ids
        }) ?? []
    }

    func dissolve(_ id: String) -> [String] {
        sessions.invalidateListCache()
        return (try? atomic {
            let members = sessionIds(inFolder: id)
            try write("UPDATE sessions SET folder_id=NULL WHERE folder_id=?", [.text(id)])
            guard try !hasRow("SELECT 1 FROM sessions WHERE folder_id=?", [.text(id)]) else { throw StorageFailure() }
            try write("DELETE FROM folders WHERE id=?", [.text(id)])
            guard try !hasRow("SELECT 1 FROM folders WHERE id=?", [.text(id)]) else { throw StorageFailure() }
            return members
        }) ?? []
    }

    func setFolder(_ folderId: String?, forSessions sessionIds: [String], markDirty: DirtyMarker) {
        guard !sessionIds.isEmpty else { return }
        sessions.invalidateListCache()
        _ = try? atomic {
            var persisted: [String] = []
            for id in sessionIds {
                guard try hasRow("SELECT 1 FROM sessions WHERE id=?", [.text(id)]) else { continue }
                let count = try write("UPDATE sessions SET folder_id=? WHERE id=?", [.text(folderId), .text(id)])
                guard count == 1,
                      try hasRow("SELECT 1 FROM sessions WHERE id=? AND folder_id IS ?", [.text(id), .text(folderId)]) else { throw StorageFailure() }
                persisted.append(id)
            }
            // Validate the entire batch before emitting callbacks. Durable writes
            // through this same connection remain inside the savepoint.
            for id in persisted { try recordDirty("Session", id, "upsert", markDirty) }
        }
    }

    func setFolderIfUnfiled(_ folderId: String, forSession sessionId: String) -> Bool {
        sessions.invalidateListCache()
        return (try? write("UPDATE sessions SET folder_id=? WHERE id=? AND folder_id IS NULL",
                           [.text(folderId), .text(sessionId)])) == 1
    }

    func lastActivity() -> [String: Date] {
        (try? prepared("SELECT folder_id,MAX(updated_at) FROM sessions WHERE folder_id IS NOT NULL AND folder_id<>'' GROUP BY folder_id") { cursor in
            var activity: [String: Date] = [:]
            while sqlite3_step(cursor) == SQLITE_ROW {
                if let id = string(cursor, 0) {
                    activity[id] = Date(timeIntervalSince1970: sqlite3_column_double(cursor, 1))
                }
            }
            return activity
        }) ?? [:]
    }

    func find(named name: String) -> ChatFolder? {
        func key(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        let activity = lastActivity()
        return list().enumerated().filter { key($0.element.name) == wanted }.sorted { lhs, rhs in
            let a = activity[lhs.element.id], b = activity[rhs.element.id]
            if let a, let b, a != b { return a > b }
            if (a != nil) != (b != nil) { return a != nil }
            if lhs.element.createdAt != rhs.element.createdAt { return lhs.element.createdAt < rhs.element.createdAt }
            return lhs.offset < rhs.offset
        }.first?.element
    }

    private func recordDirty(_ type: String, _ id: String, _ operation: String, _ marker: DirtyMarker) throws {
        marker(type, id, operation)
        // A callback can cause SQLite to roll back the whole transaction. Stop
        // before another callback or mutation can escape into autocommit mode.
        guard let handle = connection.handle, sqlite3_get_autocommit(handle) == 0 else { throw StorageFailure() }
    }

    private var fields: String { "id,name,icon,color,origin,sort_index,pinned_at,description,created_at,updated_at" }

    private func folders(_ sql: String, _ parameters: [Parameter] = []) -> [ChatFolder] {
        (try? prepared(sql, parameters) { cursor in
            var values: [ChatFolder] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let id = string(cursor, 0), !id.isEmpty,
                      let name = string(cursor, 1), let origin = string(cursor, 4) else { continue }
                let pin = sqlite3_column_type(cursor, 6) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(cursor, 6))
                values.append(ChatFolder(id: id, name: name, icon: string(cursor, 2), color: string(cursor, 3),
                                         origin: origin, sortIndex: Int(sqlite3_column_int64(cursor, 5)), pinnedAt: pin,
                                         desc: string(cursor, 7), createdAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 8)),
                                         updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 9))))
            }
            return values
        }) ?? []
    }

    private func descriptionValue(_ input: String?) -> String? {
        guard let input else { return nil }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(100))
    }

    private enum Parameter { case text(String?), number(Double) }
    private struct StorageFailure: Error {}

    private func atomic<T>(_ body: () throws -> T) throws -> T {
        try connection.writeSavepoint("folder_", body)
    }

    private func hasRow(_ sql: String, _ parameters: [Parameter]) throws -> Bool {
        try prepared(sql, parameters) { cursor in
            let status = sqlite3_step(cursor)
            guard status == SQLITE_ROW || status == SQLITE_DONE else { throw StorageFailure() }
            return status == SQLITE_ROW
        }
    }

    @discardableResult
    private func write(_ sql: String, _ parameters: [Parameter] = []) throws -> Int {
        try prepared(sql, parameters) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw StorageFailure() }
            return Int(sqlite3_changes(connection.handle))
        }
    }

    private func prepared<T>(_ sql: String, _ parameters: [Parameter] = [], _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let handle = connection.handle else { throw StorageFailure() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            throw StorageFailure()
        }
        defer { sqlite3_finalize(statement) }
        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch parameter {
            case .number(let value): status = sqlite3_bind_double(statement, index, value)
            case .text(let value):
                if let value {
                    status = value.withCString { sqlite3_bind_text(statement, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                } else { status = sqlite3_bind_null(statement, index) }
            }
            guard status == SQLITE_OK else { throw StorageFailure() }
        }
        return try body(statement)
    }

    private func string(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}
