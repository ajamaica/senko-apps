import Foundation
import SQLite3

extension ChatStore {
    struct RepairReport {
        var sortOrderFixed = 0
        var markersUpgraded = 0
        var hadAnomaly: Bool { sortOrderFixed != 0 || markersUpgraded != 0 }
    }
}

/// Canonicalizes message order and resolves legacy marker references as one unit.
struct SessionRepairer: SQLiteRepository {
    typealias RepairReport = ChatStore.RepairReport
    let connection: SQLiteConnection
    let sessions: SessionRepository

    func repair(sessionId: String, markDirty: DirtyMarker) -> RepairReport {
        sessions.invalidateListCache()
        do {
            return try transaction {
                let plan = try inspect(sessionId)
                var report = RepairReport()
                var previousOrders: [Int64: String] = [:]
                for (index, message) in plan.messages.enumerated() {
                    previousOrders[message.order] = message.id
                    let desired = Int64(index)
                    if message.order != desired {
                        guard try write("UPDATE messages SET sort_order=? WHERE id=? AND session_id=?",
                                        [.integer(desired), .text(message.id), .text(sessionId)]) == 1 else { throw RepairFailure() }
                        guard try scalarInteger("SELECT sort_order FROM messages WHERE id=? AND session_id=?",
                                                [.text(message.id), .text(sessionId)]) == desired else { throw RepairFailure() }
                        report.sortOrderFixed += 1
                    }
                }
                var changedMarkers: [String] = []
                for marker in plan.markers {
                    let target: String?
                    if marker.boundary >= 0 && marker.boundary < Int64(plan.messages.count) {
                        target = plan.messages[Int(marker.boundary)].id
                    } else { target = previousOrders[marker.boundary] }
                    guard let target else { continue }
                    guard try write("UPDATE compact_markers SET first_kept_message_id=? WHERE id=? AND session_id=?",
                                    [.text(target), .text(marker.id), .text(sessionId)]) == 1 else { throw RepairFailure() }
                    let persisted = try statement("SELECT first_kept_message_id FROM compact_markers WHERE id=? AND session_id=?",
                                                  [.text(marker.id), .text(sessionId)]) { cursor -> String? in
                        guard sqlite3_step(cursor) == SQLITE_ROW else { throw RepairFailure() }
                        return text(cursor, 0)
                    }
                    guard persisted == target else { throw RepairFailure() }
                    changedMarkers.append(marker.id)
                    report.markersUpgraded += 1
                }
                for id in changedMarkers {
                    markDirty("CompactMarker", id, "upsert")
                    // SQLite can roll back the whole transaction while executing
                    // a callback. Never let later callbacks write in autocommit.
                    guard let handle = connection.handle, sqlite3_get_autocommit(handle) == 0 else { throw RepairFailure() }
                }
                return report
            }
        } catch { return RepairReport() }
    }

    func repairIfNeeded(sessionId: String, markDirty: DirtyMarker) -> RepairReport {
        guard let plan = try? inspect(sessionId) else { return RepairReport() }
        let orderChanged = plan.messages.enumerated().contains { Int64($0.offset) != $0.element.order }
        guard orderChanged || !plan.markers.isEmpty else { return RepairReport() }
        return repair(sessionId: sessionId, markDirty: markDirty)
    }

    private struct MessagePosition { let id: String; let order: Int64 }
    private struct MarkerBoundary { let id: String; let boundary: Int64 }
    private struct Plan { let messages: [MessagePosition]; let markers: [MarkerBoundary] }
    private struct RepairFailure: Error {}
    private enum Argument { case text(String), integer(Int64) }

    private func inspect(_ session: String) throws -> Plan {
        let messages = try statement("SELECT id,sort_order FROM messages WHERE session_id=? AND id IS NOT NULL ORDER BY created_at,id", [.text(session)]) { cursor in
            var result: [MessagePosition] = []
            while try advance(cursor) {
                guard let id = text(cursor, 0) else { continue }
                result.append(MessagePosition(id: id, order: sqlite3_column_int64(cursor, 1)))
            }
            return result
        }
        let markers = try statement("""
            SELECT id,first_kept_sort_order FROM compact_markers
            WHERE session_id=? AND id IS NOT NULL
                AND first_kept_message_id IS NULL AND last_compacted_message_id IS NULL
            ORDER BY rowid
            """, [.text(session)]) { cursor in
                var result: [MarkerBoundary] = []
                while try advance(cursor) {
                    guard let id = text(cursor, 0) else { continue }
                    result.append(MarkerBoundary(id: id, boundary: sqlite3_column_int64(cursor, 1)))
                }
                return result
            }
        return Plan(messages: messages, markers: markers)
    }

    private func transaction<T>(_ operation: () throws -> T) throws -> T {
        try connection.writeSavepoint("repair_", operation)
    }

    private func advance(_ cursor: OpaquePointer) throws -> Bool {
        let status = sqlite3_step(cursor)
        guard status == SQLITE_ROW || status == SQLITE_DONE else { throw RepairFailure() }
        return status == SQLITE_ROW
    }

    private func scalarInteger(_ sql: String, _ values: [Argument]) throws -> Int64? {
        try statement(sql, values) { cursor in
            try advance(cursor) ? sqlite3_column_int64(cursor, 0) : nil
        }
    }

    @discardableResult
    private func write(_ sql: String, _ values: [Argument] = []) throws -> Int {
        try statement(sql, values) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw RepairFailure() }
            return Int(sqlite3_changes(connection.handle))
        }
    }

    private func statement<T>(_ sql: String, _ values: [Argument] = [], _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let handle = connection.handle else { throw RepairFailure() }
        var cursor: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &cursor, nil)
        defer { if let cursor { sqlite3_finalize(cursor) } }
        guard status == SQLITE_OK, let cursor else { throw RepairFailure() }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .integer(let number): bound = sqlite3_bind_int64(cursor, index, number)
            case .text(let string):
                bound = string.withCString { sqlite3_bind_text(cursor, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            }
            guard bound == SQLITE_OK else { throw RepairFailure() }
        }
        return try body(cursor)
    }

    private func text(_ cursor: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(cursor, column).map { String(cString: $0) }
    }
}
