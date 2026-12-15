import Foundation
import SQLite3

private let logger = AppLogger(category: "ChatStore")

/// The chat database handle (`Library/SenkoChat/senko.db`).
///
/// One instance per ChatStore, created and owned by the actor. It is a plain
/// class rather than an actor of its own: every statement on the handle runs
/// inside an actor-isolated ChatStore call, so SQLite access stays serial on
/// the ChatStore executor and neither the handle nor a prepared statement
/// ever leaves it. (The listSessions mutex-misuse traps showed what happens
/// when a statement is stepped on another thread.)
final class SQLiteConnection {
    let url: URL
    private(set) var handle: OpaquePointer?

    var isDegraded = false

    init(url: URL) {
        self.url = url
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    /// How long a statement waits for another connection's lock before it fails.
    static let busyTimeoutMilliseconds: Int32 = 5_000

    func open() {
        // Opening again first lets go of the handle in hand and its file lock.
        close()
        let result = sqlite3_open(url.path, &handle)
        if result != SQLITE_OK {
            // The code only: the file's path names the app's container.
            logger.error("Could not open the chat database (code \(result))")
        }
        // A write made while another connection holds the lock waits for it instead of being dropped.
        if handle != nil { sqlite3_busy_timeout(handle, Self.busyTimeoutMilliseconds) }
        // Applied on every open, also after a failed one: exec reports those itself.
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA foreign_keys=ON")
    }

    func close() {
        if let handle {
            sqlite3_close(handle)
            self.handle = nil
        }
    }

    /// Whether a trivial query prepares, i.e. the file is readable now.
    func isUsable() -> Bool {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, "SELECT count(*) FROM sessions", -1, &stmt, nil)
        sqlite3_finalize(stmt)
        return rc == SQLITE_OK
    }

    /// Runs `sql`; false when a statement failed. Only SQLite's message is logged, never the statement.
    @discardableResult
    func exec(_ sql: String) -> Bool {
        var failure: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &failure) != SQLITE_OK else { return true }
        let reason = failure.map { String(cString: $0) } ?? "unknown"
        sqlite3_free(failure)
        logger.error("Chat database statement failed: \(reason)")
        return false
    }
}

struct SQLiteSavepointFailure: Error {}

extension SQLiteConnection {
    /// Runs `body` inside a savepoint named `prefix` plus a fresh suffix, rolled back when it throws.
    ///
    /// At the top level the savepoint sits in a transaction that takes the write lock first (`BEGIN IMMEDIATE`),
    /// so a lock another connection holds is waited for (the busy timeout) before anything is read. A plain
    /// savepoint would read first, and SQLite does not wait for a lock that a reading transaction needs: the
    /// write would fail at once. Inside an open transaction it is a plain savepoint, as before.
    func writeSavepoint<T>(_ prefix: String, _ body: () throws -> T) throws -> T {
        // No handle (closed, or an open that failed): nothing to run on.
        guard handle != nil else { throw SQLiteSavepointFailure() }
        let name = prefix + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let outermost = sqlite3_get_autocommit(handle) != 0
        if outermost, !exec("BEGIN IMMEDIATE") { throw SQLiteSavepointFailure() }
        guard exec("SAVEPOINT " + name) else {
            if outermost { exec("ROLLBACK") }
            throw SQLiteSavepointFailure()
        }
        do {
            let result = try body()
            guard exec("RELEASE SAVEPOINT " + name), !outermost || exec("COMMIT") else { throw SQLiteSavepointFailure() }
            return result
        } catch {
            exec("ROLLBACK TO SAVEPOINT " + name)
            exec("RELEASE SAVEPOINT " + name)
            if outermost, sqlite3_get_autocommit(handle) == 0 { exec("ROLLBACK") }
            throw error
        }
    }
}

/// The ChatStore-side sync-ledger write (`markDirty`), handed to a repository
/// for the length of one call so the ledger itself can stay in ChatStore.
/// Non-escaping by construction: it runs inside the ChatStore call that
/// passed it, on the actor.
typealias DirtyMarker = (_ recordType: String, _ recordId: String, _ operation: String) -> Void

/// A store type that runs statements on the shared connection. Gives the
/// repositories the same `db`, `exec` and binding helpers ChatStore used.
protocol SQLiteRepository {
    var connection: SQLiteConnection { get }
}

extension SQLiteRepository {
    var db: OpaquePointer? { connection.handle }

    @discardableResult
    func exec(_ sql: String) -> Bool {
        connection.exec(sql)
    }
}
