import Foundation
import SQLite3

/// Marker storage reconstructed from public contracts and native observations.
/// Savepoints keep each marker mutation and same-connection dirty writes together.
struct CompactMarkerRepository: SQLiteRepository {
    let connection: SQLiteConnection

    func insert(_ marker: CompactMarker, markDirty: DirtyMarker) {
        _ = atomic {
            try store(marker)
            guard try contains(marker.id) else { throw StorageFailure() }
            try recordDirty("CompactMarker", marker.id, "upsert", markDirty)
        }
    }

    func update(_ marker: CompactMarker, markDirty: DirtyMarker) {
        _ = atomic {
            // Replacing a marker also renews its insertion position for ties.
            // Keep the prior row until the entire replacement can commit.
            try write("DELETE FROM compact_markers WHERE id=?", [.text(marker.id)])
            guard try !contains(marker.id) else { throw StorageFailure() }
            guard try store(marker) > 0 else { throw StorageFailure() }
            try recordDirty("CompactMarker", marker.id, "upsert", markDirty)
        }
    }

    func get(id: String) -> CompactMarker? {
        read("id=?", [.text(id)]).first
    }

    func latest(sessionId: String) -> CompactMarker? {
        read("session_id=?", [.text(sessionId)], order: "created_at DESC,rowid DESC LIMIT 1").first
    }

    func list(sessionId: String) -> [CompactMarker] {
        read("session_id=?", [.text(sessionId)], order: "created_at ASC,rowid ASC")
    }

    @discardableResult
    func deleteLocal(id: String) -> Bool {
        atomic {
            let removed = try write("DELETE FROM compact_markers WHERE id=?", [.text(id)])
            guard try !contains(id) else { throw StorageFailure() }
            return removed > 0
        } ?? false
    }

    func deleteAll(sessionId: String, markDirty: DirtyMarker) {
        _ = atomic {
            let ids = try statement("SELECT id FROM compact_markers WHERE session_id=? ORDER BY rowid ASC", [.text(sessionId)]) { cursor in
                var result: [String] = []
                while sqlite3_step(cursor) == SQLITE_ROW {
                    if let id = text(cursor, 0) { result.append(id) }
                }
                return result
            }
            for id in ids { try recordDirty("CompactMarker", id, "delete", markDirty) }
            try write("DELETE FROM compact_markers WHERE session_id=?", [.text(sessionId)])
            let remaining = try statement("SELECT 1 FROM compact_markers WHERE session_id=? LIMIT 1", [.text(sessionId)]) {
                sqlite3_step($0) == SQLITE_ROW
            }
            guard !remaining else { throw StorageFailure() }
        }
    }

    @discardableResult
    private func recordDirty(_ type: String, _ id: String, _ operation: String, _ marker: DirtyMarker) throws {
        marker(type, id, operation)
        // A callback can cause SQLite to roll back the whole transaction. Stop
        // before another callback or mutation can escape into autocommit mode.
        guard let handle = connection.handle, sqlite3_get_autocommit(handle) == 0 else { throw StorageFailure() }
    }

    private func store(_ marker: CompactMarker) throws -> Int {
        try write("""
            INSERT OR IGNORE INTO compact_markers
            (id,session_id,summary,first_kept_sort_order,compacted_count,created_at,
             ui_boundary_sort_order,boundary_message_id,first_kept_message_id,last_compacted_message_id,version)
            VALUES (?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(marker.id), .text(marker.sessionId), .text(marker.summary),
                  .integer(marker.firstKeptSortOrder), .integer(marker.compactedCount),
                  .real(marker.createdAt.timeIntervalSince1970), .integer(marker.uiBoundarySortOrder),
                  .text(marker.boundaryMessageId), .text(marker.firstKeptMessageId),
                  .text(marker.lastCompactedMessageId), .integer(marker.version)])
    }

    private func read(_ predicate: String, _ bindings: [Binding], order: String? = nil) -> [CompactMarker] {
        let sql = """
            SELECT id,session_id,summary,first_kept_sort_order,compacted_count,created_at,
                   ui_boundary_sort_order,boundary_message_id,first_kept_message_id,last_compacted_message_id,version
            FROM compact_markers WHERE id IS NOT NULL AND \(predicate)
            """ + (order.map { " ORDER BY " + $0 } ?? "")
        return (try? statement(sql, bindings) { cursor in
            var result: [CompactMarker] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let id = text(cursor, 0), let session = text(cursor, 1), let summary = text(cursor, 2) else { continue }
                result.append(CompactMarker(id: id, sessionId: session, summary: summary,
                                            firstKeptSortOrder: Int(sqlite3_column_int64(cursor, 3)),
                                            compactedCount: Int(sqlite3_column_int64(cursor, 4)),
                                            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 5)),
                                            uiBoundarySortOrder: sqlite3_column_type(cursor, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(cursor, 6)),
                                            boundaryMessageId: text(cursor, 7), firstKeptMessageId: text(cursor, 8),
                                            lastCompactedMessageId: text(cursor, 9), version: Int(sqlite3_column_int64(cursor, 10))))
            }
            return result
        }) ?? []
    }

    private func contains(_ id: String) throws -> Bool {
        try statement("SELECT 1 FROM compact_markers WHERE id=?", [.text(id)]) { sqlite3_step($0) == SQLITE_ROW }
    }

    private func atomic<T>(_ action: () throws -> T) -> T? {
        try? connection.writeSavepoint("compact_", action)
    }

    private enum Binding { case text(String?), integer(Int?), real(Double) }
    private struct StorageFailure: Error {}

    @discardableResult
    private func write(_ sql: String, _ bindings: [Binding] = []) throws -> Int {
        try statement(sql, bindings) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw StorageFailure() }
            return Int(sqlite3_changes(connection.handle))
        }
    }

    private func statement<T>(_ sql: String, _ bindings: [Binding] = [], _ action: (OpaquePointer) throws -> T) throws -> T {
        guard let db = connection.handle else { throw StorageFailure() }
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            if let cursor { sqlite3_finalize(cursor) }
            throw StorageFailure()
        }
        defer { sqlite3_finalize(cursor) }
        for (offset, binding) in bindings.enumerated() {
            let column = Int32(offset + 1)
            let status: Int32
            switch binding {
            case .integer(let number):
                status = number.map { sqlite3_bind_int64(cursor, column, Int64($0)) } ?? sqlite3_bind_null(cursor, column)
            case .real(let number): status = sqlite3_bind_double(cursor, column, number)
            case .text(let string):
                if let string {
                    status = string.withCString { sqlite3_bind_text(cursor, column, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                } else { status = sqlite3_bind_null(cursor, column) }
            }
            guard status == SQLITE_OK else { throw StorageFailure() }
        }
        return try action(cursor)
    }

    private func text(_ cursor: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(cursor, index).map { String(cString: $0) }
    }
}
