import Foundation
import SQLite3

/// One serialized connection retains the on-disk format used by existing installs.
final class AlarmLabelDatabase: @unchecked Sendable {
    static let shared: AlarmLabelDatabase = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return AlarmLabelDatabase(fileURL: library.appendingPathComponent("SenkoChat/alarm-labels.db"))
    }()

    private let lock = NSLock()
    private var database: OpaquePointer?
    private let now: () -> Date
    private let report: (String, Int32) -> Void
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(fileURL: URL, now: @escaping () -> Date = Date.init,
         report: @escaping (String, Int32) -> Void = { operation, code in
             NSLog("[AlarmLabels] %@ failed (SQLite %d)", operation, code)
         }) {
        self.now = now
        self.report = report
        do { try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true) }
        catch { report("directory", SQLITE_CANTOPEN); return }
        let result = sqlite3_open_v2(fileURL.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK else {
            report("open", result)
            if let database { sqlite3_close(database) }
            database = nil
            return
        }
        for sql in ["PRAGMA journal_mode=WAL", "PRAGMA synchronous=NORMAL",
                    "CREATE TABLE IF NOT EXISTS alarm_labels (alarm_id TEXT PRIMARY KEY, label TEXT NOT NULL, created_at INTEGER)"] {
            let result = sqlite3_exec(database, sql, nil, nil, nil)
            guard result == SQLITE_OK else {
                report("initialize", result)
                sqlite3_close(database); database = nil
                return
            }
        }
    }

    deinit { if let database { sqlite3_close(database) } }

    func labels() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        guard let statement = prepare("SELECT alarm_id,label FROM alarm_labels", operation: "read") else { return [:] }
        defer { sqlite3_finalize(statement) }
        var labels: [String: String] = [:]
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let id = sqlite3_column_text(statement, 0), let label = sqlite3_column_text(statement, 1) {
                labels[String(cString: id)] = String(cString: label)
            }
            result = sqlite3_step(statement)
        }
        if result != SQLITE_DONE { report("read", result) }
        return labels
    }

    func save(_ label: String, for id: String) {
        guard !label.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        guard let statement = prepare("INSERT OR REPLACE INTO alarm_labels(alarm_id,label,created_at) VALUES(?,?,?)", operation: "save") else { return }
        defer { sqlite3_finalize(statement) }
        guard bind(id, to: 1, in: statement), bind(label, to: 2, in: statement) else { return }
        let bound = sqlite3_bind_int64(statement, 3, Int64(now().timeIntervalSince1970))
        guard bound == SQLITE_OK else { report("bind", bound); return }
        finish(statement, operation: "save")
    }

    func remove(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        delete(id)
    }

    func prune(keeping live: Set<String>, snapshotTime: Date) {
        lock.lock(); defer { lock.unlock() }
        guard let statement = prepare("SELECT alarm_id FROM alarm_labels WHERE created_at IS NULL OR created_at < ?", operation: "prune-read") else { return }
        let bound = sqlite3_bind_double(statement, 1, snapshotTime.timeIntervalSince1970 - 60)
        guard bound == SQLITE_OK else { report("bind", bound); sqlite3_finalize(statement); return }
        var stale: [String] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let bytes = sqlite3_column_text(statement, 0) {
                let id = String(cString: bytes)
                if !live.contains(id) { stale.append(id) }
            }
            result = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        guard result == SQLITE_DONE else { report("prune-read", result); return }
        // The lock spans selection and deletion, so a save cannot be erased by
        // a prune that selected its previous value. IDs always use bound values.
        for id in stale { delete(id) }
    }

    private func delete(_ id: String) {
        guard let statement = prepare("DELETE FROM alarm_labels WHERE alarm_id=?", operation: "delete") else { return }
        defer { sqlite3_finalize(statement) }
        guard bind(id, to: 1, in: statement) else { return }
        finish(statement, operation: "delete")
    }

    private func prepare(_ sql: String, operation: String) -> OpaquePointer? {
        guard let database else { return nil }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard result == SQLITE_OK else { report(operation, result); sqlite3_finalize(statement); return nil }
        return statement
    }

    private func bind(_ text: String, to index: Int32, in statement: OpaquePointer) -> Bool {
        let result = text.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
        if result != SQLITE_OK { report("bind", result) }
        return result == SQLITE_OK
    }

    private func finish(_ statement: OpaquePointer, operation: String) {
        let result = sqlite3_step(statement)
        if result != SQLITE_DONE { report(operation, result) }
    }
}
