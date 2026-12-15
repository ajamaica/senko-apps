import Foundation
import SQLite3

extension ChatStore {
    struct UsageRecord {
        var modelId: String
        var sessionId: String
        var date: Date
        var usage: StoredTokenUsage
        var modelDisplayName: String?
        var providerType: String?
        var hasSnapshot: Bool
    }
}

/// Read-only usage projections from the frozen storage/API contract.
struct UsageStatsQuery: SQLiteRepository {
    typealias UsageRecord = ChatStore.UsageRecord
    let connection: SQLiteConnection

    func records() -> [UsageRecord] {
        let sql = """
            SELECT m.model_id,s.model_id,m.session_id,m.created_at,m.token_usage,
                   m.model_display_name,m.provider_type
            FROM messages AS m LEFT JOIN sessions AS s ON m.session_id=s.id
            WHERE m.token_usage IS NOT NULL ORDER BY m.rowid
            """
        return withStatement(sql) { cursor in
            let decoder = JSONDecoder()
            var output: [UsageRecord] = []
            while sqlite3_step(cursor) == SQLITE_ROW {
                guard let payload = value(cursor, 4),
                      let usage = try? decoder.decode(StoredTokenUsage.self, from: Data(payload.utf8)) else { continue }
                let snapshot = value(cursor, 0)
                output.append(UsageRecord(modelId: snapshot ?? value(cursor, 1) ?? "",
                                          sessionId: value(cursor, 2) ?? "",
                                          date: Date(timeIntervalSince1970: sqlite3_column_double(cursor, 3)),
                                          usage: usage, modelDisplayName: value(cursor, 5),
                                          providerType: value(cursor, 6), hasSnapshot: snapshot != nil))
            }
            return output
        } ?? []
    }

    func mostUsedModelId(since date: Date) -> String? {
        // This projection deliberately counts non-NULL payloads without decoding:
        // it is a message frequency query, not a total of billed tokens.
        let sql = """
            SELECT COALESCE(m.model_id,s.model_id) AS selected_model
            FROM messages AS m JOIN sessions AS s ON m.session_id=s.id
            WHERE m.token_usage IS NOT NULL AND m.created_at>=?
            GROUP BY COALESCE(m.model_id,s.model_id)
            ORDER BY COUNT(*) DESC,selected_model DESC LIMIT 1
            """
        return withStatement(sql) { cursor -> String? in
            guard sqlite3_bind_double(cursor, 1, date.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_step(cursor) == SQLITE_ROW else { return nil }
            return value(cursor, 0)
        } ?? nil
    }

    private func withStatement<T>(_ sql: String, _ read: (OpaquePointer) -> T) -> T? {
        guard let database = connection.handle else { return nil }
        var cursor: OpaquePointer?
        let status = sqlite3_prepare_v2(database, sql, -1, &cursor, nil)
        defer { if let cursor { sqlite3_finalize(cursor) } }
        guard status == SQLITE_OK, let cursor else { return nil }
        return read(cursor)
    }

    private func value(_ cursor: OpaquePointer, _ index: Int32) -> String? {
        guard let bytes = sqlite3_column_text(cursor, index) else { return nil }
        return String(cString: bytes)
    }
}
