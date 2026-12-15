import Foundation
import SQLite3

/// The one connection to `Library/SenkoChat/skills.db`.
///
/// The file holds the skill registry and the two per-session override tables
/// (skills and MCP servers). Both stores share this connection on the main
/// actor, so their writes never interleave. The layout is a persisted
/// contract: existing installs open the same file in place.
@MainActor
final class StoresDatabase {
    static let shared = StoresDatabase()

    /// A bindable SQLite value.
    enum Value {
        case text(String)
        case real(Double)
        case integer(Int)
        case null
    }

    /// One result row, addressed by column index.
    struct Row {
        fileprivate let values: [Value]
        func text(_ index: Int) -> String? {
            switch values[index] {
            case .text(let s): return s
            case .real(let d): return String(d)
            case .integer(let i): return String(i)
            case .null: return nil
            }
        }
        func real(_ index: Int) -> Double {
            switch values[index] {
            case .real(let d): return d
            case .integer(let i): return Double(i)
            case .text(let s): return Double(s) ?? 0
            case .null: return 0
            }
        }
        func integer(_ index: Int) -> Int {
            switch values[index] {
            case .integer(let i): return i
            case .real(let d): return Int(exactly: d.rounded(.towardZero)) ?? 0
            case .text(let s): return Int(s) ?? 0
            case .null: return 0
            }
        }
    }

    static var fileURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true)
            .appendingPathComponent("skills.db")
    }

    private var handle: OpaquePointer?
    private let log = AppLogger(category: "SkillsDB")

    private init() {
        let url = Self.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            log.error("could not open skills.db at \(url.path)")
            handle = nil
            return
        }
        createSchema()
    }

    private func createSchema() {
        execute("""
            CREATE TABLE IF NOT EXISTS skills (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                version TEXT NOT NULL DEFAULT '1.0.0',
                import_source TEXT NOT NULL DEFAULT 'file',
                is_enabled INTEGER NOT NULL DEFAULT 1,
                installed_at REAL NOT NULL,
                updated_at REAL NOT NULL
            )
            """)
        // Added after the first release. Re-attempted on every open; the
        // duplicate-column failure on upgraded files is expected.
        execute("ALTER TABLE skills ADD COLUMN use_count REAL NOT NULL DEFAULT 0")
        execute("""
            CREATE TABLE IF NOT EXISTS session_skill_overrides (
                session_id TEXT NOT NULL,
                skill_id TEXT NOT NULL,
                is_enabled INTEGER NOT NULL,
                PRIMARY KEY (session_id, skill_id)
            )
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS mcp_session_overrides (
                session_id TEXT NOT NULL,
                server_id TEXT NOT NULL,
                is_enabled INTEGER NOT NULL,
                PRIMARY KEY (session_id, server_id)
            )
            """)
    }

    /// Runs a statement that returns no rows. Failures are ignored by design:
    /// the stores treat the database as best-effort bookkeeping.
    @discardableResult
    func execute(_ sql: String, _ bindings: [Value] = []) -> Bool {
        guard let statement = prepare(sql, bindings) else { return false }
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        return code == SQLITE_DONE || code == SQLITE_ROW
    }

    func query(_ sql: String, _ bindings: [Value] = []) -> [Row] {
        guard let statement = prepare(sql, bindings) else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let count = sqlite3_column_count(statement)
            var values: [Value] = []
            values.reserveCapacity(Int(count))
            for column in 0..<count {
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: values.append(.integer(Int(sqlite3_column_int64(statement, column))))
                case SQLITE_FLOAT: values.append(.real(sqlite3_column_double(statement, column)))
                case SQLITE_NULL: values.append(.null)
                default:
                    if let text = sqlite3_column_text(statement, column) {
                        values.append(.text(String(cString: text)))
                    } else {
                        values.append(.null)
                    }
                }
            }
            rows.append(Row(values: values))
        }
        return rows
    }

    private func prepare(_ sql: String, _ bindings: [Value]) -> OpaquePointer? {
        guard let handle else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let s): sqlite3_bind_text(statement, index, s, -1, transient)
            case .real(let d): sqlite3_bind_double(statement, index, d)
            case .integer(let i): sqlite3_bind_int64(statement, index, Int64(i))
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }
}
