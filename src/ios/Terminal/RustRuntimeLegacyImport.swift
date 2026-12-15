import Foundation
import SQLite3

/// Read-only export of the old filesystem metadata. The caller must stop the
/// old runtime and all file writers before exporting and importing its data tree.
/// Keep the old data/ and meta.db untouched until migration has been validated.
enum RustRuntimeLegacyImport {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private struct Entry: Encodable {
        let path: String
        let inode: UInt64
        let mode: UInt32
        let uid: UInt32
        let gid: UInt32
        let rdev: UInt32
    }
    private struct Manifest: Encodable {
        let version: Int
        let entries: [Entry]
        let mounts: [String]
    }

    static func export(database: URL, to destination: URL, mounts: [String] = []) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READONLY, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard status == SQLITE_OK, let db = connection else {
            throw Failure(message: "Could not open legacy filesystem metadata read-only")
        }
        sqlite3_busy_timeout(db, 5000)
        func execute(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw Failure(message: "Legacy metadata: \(String(cString: sqlite3_errmsg(db)))")
            }
        }
        func prepare(_ sql: String) throws -> OpaquePointer {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw Failure(message: "Could not read legacy filesystem metadata")
            }
            return statement
        }
        try execute("BEGIN")
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        let version = try prepare("PRAGMA user_version")
        defer { sqlite3_finalize(version) }
        guard sqlite3_step(version) == SQLITE_ROW, sqlite3_column_int(version, 0) == 3 else {
            throw Failure(message: "Unsupported legacy filesystem schema")
        }
        let check = try prepare("PRAGMA quick_check")
        defer { sqlite3_finalize(check) }
        guard sqlite3_step(check) == SQLITE_ROW,
              let result = sqlite3_column_text(check, 0), String(cString: result) == "ok",
              sqlite3_step(check) == SQLITE_DONE else {
            throw Failure(message: "Legacy filesystem metadata is damaged")
        }
        let query = try prepare("SELECT paths.path, paths.inode, stats.stat FROM paths LEFT JOIN stats ON paths.inode = stats.inode ORDER BY paths.path")
        defer { sqlite3_finalize(query) }
        var entries: [Entry] = []
        var encodedPaths = 0
        while true {
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, entries.count < 16384,
                  sqlite3_column_type(query, 0) == SQLITE_BLOB,
                  sqlite3_column_type(query, 1) == SQLITE_INTEGER,
                  sqlite3_column_type(query, 2) == SQLITE_BLOB,
                  sqlite3_column_bytes(query, 2) == 16,
                  let rawStat = sqlite3_column_blob(query, 2) else {
                throw Failure(message: "Invalid or oversized legacy metadata row")
            }
            let pathLength = Int(sqlite3_column_bytes(query, 0))
            encodedPaths += pathLength
            guard pathLength <= 4096, encodedPaths <= 8 << 20 else {
                throw Failure(message: "Legacy metadata path bounds exceeded")
            }
            let pathData: Data
            if pathLength == 0 { pathData = Data() }
            else if let rawPath = sqlite3_column_blob(query, 0) { pathData = Data(bytes: rawPath, count: pathLength) }
            else { throw Failure(message: "Missing legacy path") }
            guard let path = String(data: pathData, encoding: .utf8), !path.contains("\0") else {
                throw Failure(message: "Legacy path is not valid UTF-8")
            }
            let inode = sqlite3_column_int64(query, 1)
            guard inode >= 0 else { throw Failure(message: "Invalid legacy inode") }
            let stat = Array(Data(bytes: rawStat, count: 16))
            func word(_ offset: Int) -> UInt32 {
                UInt32(stat[offset]) | UInt32(stat[offset + 1]) << 8 | UInt32(stat[offset + 2]) << 16 | UInt32(stat[offset + 3]) << 24
            }
            entries.append(Entry(path: path.isEmpty ? "/" : path, inode: UInt64(inode), mode: word(0), uid: word(4), gid: word(8), rdev: word(12)))
        }
        try execute("COMMIT")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Manifest(version: 3, entries: entries, mounts: mounts))
        guard data.count <= 16 << 20 else { throw Failure(message: "Legacy metadata exceeds 16 MiB") }
        try data.write(to: destination, options: .atomic)
    }
}
