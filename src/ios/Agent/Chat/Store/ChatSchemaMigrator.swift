import Foundation
import SQLite3

/// Installs the observed database contract and performs retryable maintenance.
struct ChatSchemaMigrator: SQLiteRepository {
    let connection: SQLiteConnection

    func migrate() {
        guard connection.handle != nil else { return }
        for table in Self.foundation { install(table) }
        for table in Self.remaining { install(table) }
        // After every table exists, so a new file has all its columns on its first open. A table made just now
        // already has the columns of its own declaration; the others are added at the end, as on an older file.
        for (table, fields) in Self.additions {
            let present = columnNames(table)
            for (name, definition) in fields where !present.contains(name) {
                _ = try? execute("ALTER TABLE \(identifier(table)) ADD COLUMN \(identifier(name)) \(definition)")
            }
        }
        let indexes: [(String, String, String)] = [
            ("idx_messages_session", "messages", "session_id,sort_order"),
            ("idx_msg_sess_role_sort", "messages", "session_id,role,sort_order DESC"),
            ("idx_compact_markers_session", "compact_markers", "session_id,created_at"),
            ("idx_compact_markers_first_kept", "compact_markers", "session_id,first_kept_message_id"),
            ("idx_webapp_shortcuts_created", "webapp_shortcuts", "created_at DESC")
        ]
        for (name, table, fields) in indexes {
            _ = try? execute("CREATE INDEX IF NOT EXISTS \(identifier(name)) ON \(identifier(table))(\(fields))")
        }
        for obsolete in ["remote_sessions", "remote_messages", "remote_media", "remote_skills", "remote_memories", "remote_provider_configs", "remote_env_vars"] {
            _ = try? execute("DROP TABLE IF EXISTS " + identifier(obsolete))
        }
        guard backfill() != .aborted else { return }
        // Purge only children of malformed parents that are actually present.
        // Unrelated orphan messages and compact markers retain their old policy.
        _ = try? execute("""
            DELETE FROM messages WHERE session_id IN
                (SELECT id FROM sessions WHERE id IS NULL OR id='')
            """)
        _ = try? execute("DELETE FROM sessions WHERE id IS NULL OR id=''")
        let cutoff = Date().timeIntervalSince1970 - 30 * 24 * 60 * 60
        for table in ["deleted_session_tombstones", "deleted_record_tombstones"] {
            _ = try? statement("DELETE FROM \(identifier(table)) WHERE deleted_at < ?") { cursor in
                guard sqlite3_bind_double(cursor, 1, cutoff) == SQLITE_OK,
                      sqlite3_step(cursor) == SQLITE_DONE else { throw MigrationFailure() }
            }
        }
    }

    private func install(_ table: Table) {
        var fields = table.fields.map { identifier($0.0) + " " + $0.1 }
        if !table.compositeKey.isEmpty {
            fields.append("PRIMARY KEY(" + table.compositeKey.map(identifier).joined(separator: ",") + ")")
        }
        _ = try? execute("CREATE TABLE IF NOT EXISTS " + identifier(table.name) + "(" + fields.joined(separator: ",") + ")")
    }

    private func columnNames(_ table: String) -> Set<String> {
        (try? statement("PRAGMA table_info(" + identifier(table) + ")") { cursor in
            var names = Set<String>()
            while sqlite3_step(cursor) == SQLITE_ROW {
                if let text = sqlite3_column_text(cursor, 1) { names.insert(String(cString: text)) }
            }
            return names
        }) ?? []
    }

    private enum BackfillStatus { case finished, failed, aborted }
    private struct MigrationFailure: Error {}

    private func backfill() -> BackfillStatus {
        let marker = "chatStore.partFlagsBackfillV1Done"
        guard !UserDefaults.standard.bool(forKey: marker) else { return .finished }
        guard let handle = connection.handle else { return .failed }
        let ownsTransaction = sqlite3_get_autocommit(handle) != 0
        let savepoint = "senko_flag_backfill_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        do { try execute("SAVEPOINT " + savepoint) } catch { return .failed }
        do {
            let count = try statement("SELECT COUNT(*) FROM messages WHERE part_flags=0") { cursor in
                guard sqlite3_step(cursor) == SQLITE_ROW else { throw MigrationFailure() }
                return sqlite3_column_int64(cursor, 0)
            }
            // The existing on-disk contract is lexical and ASCII case-insensitive.
            // JSON whitespace/validity intentionally does not change this rule.
            try statement("""
                UPDATE messages SET part_flags=
                    (CASE WHEN parts_json LIKE ? THEN 1 ELSE 0 END)+
                    (CASE WHEN parts_json LIKE ? THEN 2 ELSE 0 END)
                WHERE part_flags=0
                """) { cursor in
                    for (offset, pattern) in ["%\"type\":\"text\"%", "%\"type\":\"toolUse\"%"].enumerated() {
                        let status = pattern.withCString {
                            sqlite3_bind_text(cursor, Int32(offset + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                        }
                        guard status == SQLITE_OK else { throw MigrationFailure() }
                    }
                    guard sqlite3_step(cursor) == SQLITE_DONE,
                          sqlite3_changes64(handle) == count else { throw MigrationFailure() }
                }
            try execute("RELEASE " + savepoint)
            // A caller can still roll back its transaction. A later migration
            // outside that transaction will verify and persist the marker.
            if ownsTransaction { UserDefaults.standard.set(true, forKey: marker) }
            return .finished
        } catch {
            let aborted = sqlite3_get_autocommit(handle) != 0
            if !aborted {
                _ = try? execute("ROLLBACK TO " + savepoint)
                _ = try? execute("RELEASE " + savepoint)
            }
            return aborted ? .aborted : .failed
        }
    }

    private func identifier(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func execute(_ sql: String) throws {
        try statement(sql) { cursor in
            guard sqlite3_step(cursor) == SQLITE_DONE else { throw MigrationFailure() }
        }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let handle = connection.handle else { throw MigrationFailure() }
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            if let cursor { sqlite3_finalize(cursor) }
            throw MigrationFailure()
        }
        defer { sqlite3_finalize(cursor) }
        return try body(cursor)
    }

    // Database compatibility data captured through PRAGMA, not original SQL bodies.
    private struct Table {
        let name: String
        let fields: [(String, String)]
        let compositeKey: [String]
    }
    private static let foundation: [Table] = [
        Table(name: "sessions", fields: [
            ("id", "TEXT PRIMARY KEY"),
            ("title", "TEXT"),
            ("model_id", "TEXT NOT NULL"),
            ("created_at", "REAL NOT NULL"),
            ("updated_at", "REAL NOT NULL")
        ], compositeKey: []),
        Table(name: "messages", fields: [
            ("id", "TEXT PRIMARY KEY"),
            ("session_id", "TEXT NOT NULL REFERENCES sessions(id)"),
            ("role", "TEXT NOT NULL"),
            ("parts_json", "TEXT NOT NULL"),
            ("created_at", "REAL NOT NULL"),
            ("token_usage", "TEXT"),
            ("sort_order", "INTEGER NOT NULL")
        ], compositeKey: []),
        Table(name: "compact_markers", fields: [
            ("id", "TEXT PRIMARY KEY"),
            ("session_id", "TEXT NOT NULL REFERENCES sessions(id)"),
            ("summary", "TEXT NOT NULL"),
            ("first_kept_sort_order", "INTEGER NOT NULL"),
            ("compacted_count", "INTEGER NOT NULL"),
            ("created_at", "REAL NOT NULL")
        ], compositeKey: [])
    ]

    private static let remaining: [Table] = [
        Table(name: "deleted_record_tombstones", fields: [
            ("record_type", "TEXT NOT NULL"),
            ("record_id", "TEXT NOT NULL"),
            ("deleted_at", "REAL NOT NULL")
        ], compositeKey: ["record_type", "record_id"]),
        Table(name: "deleted_session_tombstones", fields: [
            ("session_id", "TEXT PRIMARY KEY"),
            ("deleted_at", "REAL NOT NULL")
        ], compositeKey: []),
        Table(name: "folders", fields: [
            ("id", "TEXT PRIMARY KEY"),
            ("name", "TEXT NOT NULL"),
            ("icon", "TEXT"),
            ("color", "TEXT"),
            ("origin", "TEXT NOT NULL DEFAULT 'manual'"),
            ("sort_index", "INTEGER NOT NULL DEFAULT 0"),
            ("pinned_at", "REAL"),
            ("description", "TEXT"),
            ("created_at", "REAL NOT NULL"),
            ("updated_at", "REAL NOT NULL")
        ], compositeKey: []),
        Table(name: "sync_devices", fields: [
            ("device_id", "TEXT PRIMARY KEY"),
            ("device_name", "TEXT NOT NULL"),
            ("zone_name", "TEXT NOT NULL"),
            ("last_seen", "REAL NOT NULL"),
            ("os_version", "TEXT NOT NULL DEFAULT ''")
        ], compositeKey: []),
        Table(name: "sync_dirty_records", fields: [
            ("record_type", "TEXT NOT NULL"),
            ("record_id", "TEXT NOT NULL"),
            ("zone_name", "TEXT NOT NULL"),
            ("operation", "TEXT NOT NULL DEFAULT 'upsert'")
        ], compositeKey: ["record_type", "record_id"]),
        Table(name: "sync_pushed_records", fields: [
            ("record_name", "TEXT PRIMARY KEY")
        ], compositeKey: []),
        Table(name: "webapp_shortcuts", fields: [
            ("id", "TEXT PRIMARY KEY"),
            ("html_path", "TEXT NOT NULL"),
            ("path_scope", "TEXT NOT NULL"),
            ("scope_context", "TEXT"),
            ("title", "TEXT NOT NULL"),
            ("icon_ref", "TEXT NOT NULL"),
            ("icon_cache_path", "TEXT"),
            ("created_at", "REAL NOT NULL"),
            ("source_session_id", "TEXT")
        ], compositeKey: [])
    ]

    private static let additions: [(String, [(String, String)])] = [
        ("compact_markers", [
            ("ui_boundary_sort_order", "INTEGER"),
            ("boundary_message_id", "TEXT"),
            ("first_kept_message_id", "TEXT"),
            ("last_compacted_message_id", "TEXT"),
            ("version", "INTEGER NOT NULL DEFAULT 1")
        ]),
        ("folders", [
            ("pinned_at", "REAL"),
            ("description", "TEXT")
        ]),
        ("messages", [
            ("reasoning_content", "TEXT"),
            ("stream_interrupt_count", "INTEGER NOT NULL DEFAULT 0"),
            ("updated_at", "REAL"),
            ("error_info", "TEXT"),
            ("part_flags", "INTEGER NOT NULL DEFAULT 0"),
            ("model_id", "TEXT"),
            ("model_display_name", "TEXT"),
            ("provider_type", "TEXT"),
            ("provider_instance_id", "TEXT")
        ]),
        ("sessions", [
            ("category", "TEXT"),
            ("model_binding", "TEXT"),
            ("source", "TEXT"),
            ("memory_enabled", "INTEGER NOT NULL DEFAULT 1"),
            ("last_synced_at", "REAL"),
            ("remote_origin_device_id", "TEXT"),
            ("pinned_at", "REAL"),
            ("folder_id", "TEXT"),
            ("remote_tombstoned_at", "REAL"),
            ("document_ref", "TEXT")
        ]),
        ("sync_devices", [
            ("upload_types", "TEXT NOT NULL DEFAULT ''")
        ]),
        ("sync_dirty_records", [
            ("priority", "INTEGER NOT NULL DEFAULT 0"),
            ("created_at", "REAL NOT NULL DEFAULT 0")
        ])
    ]

}
