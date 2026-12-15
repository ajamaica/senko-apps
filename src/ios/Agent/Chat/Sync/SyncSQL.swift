import Foundation
import SQLite3

/// A value for one `?` placeholder. Text is bound with SQLITE_TRANSIENT, so
/// SQLite keeps its own copy and no Swift string has to outlive the call.
enum SQLArg {
    case text(String)
    case integer(Int64)
    case real(Double)
    case null

    static func optionalText(_ value: String?) -> SQLArg {
        guard let value else { return .null }
        return .text(value)
    }

    static func optionalReal(_ value: Double?) -> SQLArg {
        guard let value else { return .null }
        return .real(value)
    }

    static func int(_ value: Int) -> SQLArg { .integer(Int64(value)) }
    static func flag(_ value: Bool) -> SQLArg { .integer(value ? 1 : 0) }
    static func time(_ date: Date) -> SQLArg { .real(date.timeIntervalSince1970) }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    fileprivate func bind(to statement: OpaquePointer?, at position: Int32) {
        switch self {
        case .text(let string): sqlite3_bind_text(statement, position, string, -1, Self.transient)
        case .integer(let number): sqlite3_bind_int64(statement, position, number)
        case .real(let number): sqlite3_bind_double(statement, position, number)
        case .null: sqlite3_bind_null(statement, position)
        }
    }
}

/// The current row of a stepping statement. Text reads never trap: SQL NULL
/// and bad UTF-8 degrade to a fallback value instead.
struct SQLRow {
    fileprivate let statement: OpaquePointer?

    func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(statement, column) == SQLITE_NULL
    }

    func text(_ column: Int32) -> String {
        optionalText(column) ?? ""
    }

    func optionalText(_ column: Int32) -> String? {
        guard !isNull(column), let bytes = sqlite3_column_text(statement, column) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: length), as: UTF8.self)
    }

    func real(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    func optionalReal(_ column: Int32) -> Double? {
        isNull(column) ? nil : real(column)
    }

    func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }
}

/// What one write did, for callers that log or count it. `changes` is only
/// meaningful when the statement prepared.
struct SQLOutcome {
    let prepareCode: Int32
    let stepCode: Int32
    let changes: Int

    var prepared: Bool { prepareCode == SQLITE_OK }
    var finished: Bool { stepCode == SQLITE_DONE }
}

/// Prepared-statement plumbing for the sync, merge and restore types. Like
/// the repositories it borrows the ChatStore connection and only ever runs
/// inside an actor-isolated ChatStore call; nothing it prepares escapes.
struct SyncSQL {
    let connection: SQLiteConnection

    var handle: OpaquePointer? { connection.handle }

    /// The connection's last error text, for diagnostics.
    var lastError: String { String(cString: sqlite3_errmsg(handle)) }

    private func withStatement<T>(_ sql: String, _ args: [SQLArg],
                                  onFailure: (Int32) -> T, _ body: (OpaquePointer?) -> T) -> T {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK else { return onFailure(code) }
        for (offset, arg) in args.enumerated() {
            arg.bind(to: statement, at: Int32(offset + 1))
        }
        return body(statement)
    }

    /// Prepare, bind and step once.
    @discardableResult
    func write(_ sql: String, _ args: [SQLArg] = []) -> SQLOutcome {
        withStatement(sql, args, onFailure: { SQLOutcome(prepareCode: $0, stepCode: -999, changes: -1) }) { statement in
            let step = sqlite3_step(statement)
            return SQLOutcome(prepareCode: SQLITE_OK, stepCode: step, changes: Int(sqlite3_changes(handle)))
        }
    }

    /// Runs one statement per argument list, reusing the prepared statement.
    func writeEach(_ sql: String, _ argLists: [[SQLArg]]) {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return }
        for args in argLists {
            for (offset, arg) in args.enumerated() {
                arg.bind(to: statement, at: Int32(offset + 1))
            }
            sqlite3_step(statement)
            sqlite3_reset(statement)
        }
    }

    /// Calls `visit` for every result row.
    func forEachRow(_ sql: String, _ args: [SQLArg] = [], _ visit: (SQLRow) -> Void) {
        withStatement(sql, args, onFailure: { _ in () }) { statement in
            while sqlite3_step(statement) == SQLITE_ROW {
                visit(SQLRow(statement: statement))
            }
        }
    }

    /// Maps every result row.
    func rows<T>(_ sql: String, _ args: [SQLArg] = [], _ read: (SQLRow) -> T) -> [T] {
        var out: [T] = []
        forEachRow(sql, args) { out.append(read($0)) }
        return out
    }

    /// Maps the first result row, or nil when there is none.
    func firstRow<T>(_ sql: String, _ args: [SQLArg] = [], _ read: (SQLRow) -> T) -> T? {
        withStatement(sql, args, onFailure: { _ in nil }) { statement in
            sqlite3_step(statement) == SQLITE_ROW ? read(SQLRow(statement: statement)) : nil
        }
    }

    func hasRow(_ sql: String, _ args: [SQLArg] = []) -> Bool {
        firstRow(sql, args) { _ in true } ?? false
    }

    /// Column 0 of every row as text.
    func strings(_ sql: String, _ args: [SQLArg] = []) -> [String] {
        rows(sql, args) { $0.text(0) }
    }

    /// Column 0 of the first row as an integer; 0 when there is no row or the
    /// statement can't prepare.
    func integer(_ sql: String, _ args: [SQLArg] = []) -> Int64 {
        firstRow(sql, args) { Int64($0.int(0)) } ?? 0
    }

    /// `sqlite3_exec` that reports failure instead of logging it.
    func execute(_ sql: String) -> Bool {
        sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    // MARK: - Children of a session

    func messageIds(inSession sessionId: String) -> [String] {
        strings("SELECT id FROM messages WHERE session_id = ?", [.text(sessionId)])
    }

    func markerIds(inSession sessionId: String) -> [String] {
        strings("SELECT id FROM compact_markers WHERE session_id = ?", [.text(sessionId)])
    }

    func sessionRowExists(_ sessionId: String) -> Bool {
        hasRow("SELECT id FROM sessions WHERE id = ?", [.text(sessionId)])
    }

    /// A comma-separated, single-quoted list for an `IN (...)` clause. Only
    /// for the fixed record-type names, never for user input.
    static func quotedList(_ names: [String]) -> String {
        names.map { "'" + $0 + "'" }.joined(separator: ",")
    }
}
