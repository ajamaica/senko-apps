import Combine
import Foundation
import SQLite3

enum ConfigAuditActor: String {
    case agent
    case user
    case agentRevert = "agent-revert"
    case userRevert = "user-revert"

    /// The actor an agent-facing caller (the CLI, debug RPC) may record. The
    /// user actors are reserved for the app's own UI, so a requested `user`
    /// becomes `agent` and `user-revert` becomes `agent-revert`.
    static func agentSide(_ raw: String?) -> ConfigAuditActor {
        switch raw {
        case "agent-revert", "user-revert": return .agentRevert
        default: return .agent
        }
    }
}

enum ConfigAuditStatus: String {
    case applied
    case rejected
    case timeout
    case reverted
}

/// One row of `config_audit`. Values are JSON text exactly as stored.
struct ConfigAuditEntry: Identifiable, Equatable {
    let id: String
    let at: Date
    let actor: ConfigAuditActor
    let sessionId: String?
    let scope: String
    let key: String
    let oldValueJSON: String
    let newValueJSON: String
    let confirmedAt: Date?
    var status: ConfigAuditStatus
    let revertOf: String?
    let caption: String?

    init(id: String = UUID().uuidString, at: Date = Date(), actor: ConfigAuditActor, sessionId: String?,
         scope: String, key: String, oldValueJSON: String, newValueJSON: String, confirmedAt: Date?,
         status: ConfigAuditStatus, revertOf: String?, caption: String?) {
        self.id = id
        self.at = at
        self.actor = actor
        self.sessionId = sessionId
        self.scope = scope
        self.key = key
        self.oldValueJSON = oldValueJSON
        self.newValueJSON = newValueJSON
        self.confirmedAt = confirmedAt
        self.status = status
        self.revertOf = revertOf
        self.caption = caption
    }

    static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// The CLI form (`audit-list` / `audit-get`). The caption is not included.
    var cliDictionary: [String: Any] {
        let iso = Self.iso
        var out: [String: Any] = [
            "id": id, "at": iso.string(from: at), "actor": actor.rawValue, "scope": scope, "key": key,
            "old": oldValueJSON, "new": newValueJSON, "status": status.rawValue,
        ]
        if let sessionId { out["session_id"] = sessionId }
        if let confirmedAt { out["confirmed_at"] = iso.string(from: confirmedAt) }
        if let revertOf { out["revert_of"] = revertOf }
        return out
    }
}

/// Rolling log of every attempted config change, in its own SQLite file
/// (`Library/SenkoChat/senko-config-audit.db`, WAL) so it never joins sync.
/// Keeps the newest `capacity` rows by `at`.
@MainActor
final class ConfigAuditLog: ObservableObject {
    static let shared = ConfigAuditLog()
    static let capacity = 1000

    /// Bumped on every insert, status change and clear.
    @Published private(set) var revision = 0

    private var db: OpaquePointer?
    private let logger = AppLogger(category: "ConfigAudit")
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static var databaseURL: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let base = library.appendingPathComponent("SenkoChat", isDirectory: true)
        return LegacyStorageMigration.configAuditDatabase(in: base)
    }

    private init() {}

    private func open() -> OpaquePointer? {
        if let db { return db }
        let url = Self.databaseURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            logger.error("open failed: \(String(cString: sqlite3_errmsg(handle)))")
            sqlite3_close(handle)
            return nil
        }
        sqlite3_busy_timeout(handle, 2000)
        db = handle
        exec("PRAGMA journal_mode=WAL")
        migrate()
        logger.info("opened \(url.lastPathComponent) with \(count()) rows")
        return handle
    }

    private func migrate() {
        if !objectExists("table", "config_audit") {
            exec("""
                CREATE TABLE config_audit (
                    id TEXT PRIMARY KEY,
                    at REAL NOT NULL,
                    actor TEXT NOT NULL,
                    session_id TEXT,
                    scope TEXT NOT NULL,
                    key TEXT NOT NULL,
                    old_value TEXT NOT NULL,
                    new_value TEXT NOT NULL,
                    confirmed_at REAL,
                    status TEXT NOT NULL,
                    revert_of TEXT,
                    caption TEXT
                )
                """)
        } else if !columnExists("config_audit", "caption") {
            exec("ALTER TABLE config_audit ADD COLUMN caption TEXT")
        }
        let indexes = [
            ("idx_audit_at", "CREATE INDEX idx_audit_at ON config_audit(at DESC)"),
            ("idx_audit_scope", "CREATE INDEX idx_audit_scope ON config_audit(scope, at DESC)"),
            ("idx_audit_revert_of", "CREATE INDEX idx_audit_revert_of ON config_audit(revert_of)"),
        ]
        for (name, sql) in indexes where !objectExists("index", name) { exec(sql) }
    }

    // MARK: - Public API

    func append(_ entry: ConfigAuditEntry) {
        guard open() != nil else { return }
        exec("BEGIN IMMEDIATE")
        run("""
            INSERT OR REPLACE INTO config_audit
            (id, at, actor, session_id, scope, key, old_value, new_value, confirmed_at, status, revert_of, caption)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(entry.id), .real(entry.at.timeIntervalSince1970), .text(entry.actor.rawValue),
                  .text(entry.sessionId), .text(entry.scope), .text(entry.key), .text(entry.oldValueJSON),
                  .text(entry.newValueJSON), .real(entry.confirmedAt?.timeIntervalSince1970),
                  .text(entry.status.rawValue), .text(entry.revertOf),
                  .text((entry.caption?.isEmpty ?? true) ? nil : entry.caption)])
        run("DELETE FROM config_audit WHERE id NOT IN (SELECT id FROM config_audit ORDER BY at DESC LIMIT ?)",
            [.integer(Self.capacity)])
        exec("COMMIT")
        revision += 1
    }

    func setStatus(id: String, _ status: ConfigAuditStatus) {
        guard open() != nil else { return }
        run("UPDATE config_audit SET status = ? WHERE id = ?", [.text(status.rawValue), .text(id)])
        revision += 1
    }

    /// Newest first, optionally limited to one scope. Rows with an unknown
    /// actor or status are skipped.
    func recent(limit: Int, scope: String? = nil) -> [ConfigAuditEntry] {
        if let scope {
            return query("SELECT \(columns) FROM config_audit WHERE scope = ? ORDER BY at DESC LIMIT ?", [.text(scope), .integer(limit)])
        }
        return query("SELECT \(columns) FROM config_audit ORDER BY at DESC LIMIT ?", [.integer(limit)])
    }

    func entry(id: String) -> ConfigAuditEntry? {
        query("SELECT \(columns) FROM config_audit WHERE id = ?", [.text(id)]).first
    }

    func usage() -> (count: Int, capacity: Int) {
        (count(), Self.capacity)
    }

    func clearAll() {
        guard open() != nil else { return }
        exec("DELETE FROM config_audit")
        revision += 1
    }

    /// Folds the WAL into the main file (on background / terminate).
    func checkpoint() {
        guard let db else { return }
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    // MARK: - SQLite helpers

    private let columns = "id, at, actor, session_id, scope, key, old_value, new_value, confirmed_at, status, revert_of, caption"

    private func count() -> Int {
        guard let db = open() else { return 0 }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM config_audit", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func objectExists(_ type: String, _ name: String) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type = ? AND name = ?", -1, &stmt, nil) == SQLITE_OK
        else { return false }
        bind(stmt, [.text(type), .text(name)])
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func columnExists(_ table: String, _ column: String) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else { return false }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(stmt, 1), String(cString: name) == column { return true }
        }
        return false
    }

    private func exec(_ sql: String) {
        guard let db else { return }
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            logger.error("exec failed (\(sql.prefix(40))): \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    /// A typed SQLite parameter, so Int and Double never get bridged into each other.
    private enum Param {
        case text(String?)
        case real(Double?)
        case integer(Int)
    }

    private func bind(_ stmt: OpaquePointer?, _ values: [Param]) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let s?): sqlite3_bind_text(stmt, index, s, -1, SQLITE_TRANSIENT)
            case .real(let d?): sqlite3_bind_double(stmt, index, d)
            case .integer(let i): sqlite3_bind_int64(stmt, index, Int64(i))
            default: sqlite3_bind_null(stmt, index)
            }
        }
    }

    private func run(_ sql: String, _ values: [Param]) {
        guard let db = open() else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            logger.error("prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return
        }
        bind(stmt, values)
        if sqlite3_step(stmt) != SQLITE_DONE {
            logger.error("step failed: \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private func query(_ sql: String, _ values: [Param]) -> [ConfigAuditEntry] {
        guard let db = open() else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        bind(stmt, values)
        func text(_ column: Int32) -> String? {
            guard sqlite3_column_type(stmt, column) != SQLITE_NULL, let raw = sqlite3_column_text(stmt, column) else { return nil }
            return String(cString: raw)
        }
        func date(_ column: Int32) -> Date? {
            guard sqlite3_column_type(stmt, column) != SQLITE_NULL else { return nil }
            return Date(timeIntervalSince1970: sqlite3_column_double(stmt, column))
        }
        var out: [ConfigAuditEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = text(0), let at = date(1),
                  let actor = text(2).flatMap(ConfigAuditActor.init(rawValue:)),
                  let status = text(9).flatMap(ConfigAuditStatus.init(rawValue:)) else { continue }
            out.append(ConfigAuditEntry(
                id: id, at: at, actor: actor, sessionId: text(3), scope: text(4) ?? "", key: text(5) ?? "",
                oldValueJSON: text(6) ?? "", newValueJSON: text(7) ?? "", confirmedAt: date(8), status: status,
                revertOf: text(10), caption: text(11)))
        }
        return out
    }
}
