import Foundation
import SQLite3
import XCTest
@testable import Senko

/// A ChatStore on a throwaway directory, plus raw SQLite access to the same
/// file for fixtures and for columns the store API doesn't return.
///
/// Raw statements run on their own short-lived connection without
/// `foreign_keys`, like a plain sqlite3 shell, so a test can build states the
/// store would refuse (orphan rows, duplicate sort orders, NULL ids). Raw
/// writes don't touch the store's session-list cache; call
/// `store.invalidateSessionListCache()` when a test needs them visible.
final class ChatStoreFixture {
    let root: URL
    private(set) var store: ChatStore

    var dbURL: URL { root.appendingPathComponent("senko.db") }
    var mediaRoot: URL { root.appendingPathComponent("senko", isDirectory: true) }

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chatstore-\(UUID().uuidString)", isDirectory: true)
        store = ChatStore(baseURL: root)
    }

    /// Opens a store on `root`, which a test may have filled with a fixture DB.
    init(root: URL) {
        self.root = root
        store = ChatStore(baseURL: root)
    }

    func tearDown() async {
        await store.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    /// Turn on dirty-row writes. The second createTables pass is needed
    /// because a fresh DB's first pass adds `sync_dirty_records.priority` /
    /// `created_at` before the table exists (see ChatStoreSchemaMigrationTests).
    /// Sends stay deferred so no test reaches the sync engine.
    func enableDirtyTracking() async {
        await store.reloadDatabase()
        await store.setSyncSendDeferred(true)
        await store.setSyncZoneName("test-zone")
    }

    // MARK: Raw SQL

    @discardableResult
    func exec(_ sql: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else {
            XCTFail("open failed", file: file, line: line)
            return false
        }
        defer { sqlite3_close(db) }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            XCTFail("SQL failed: \(err.map { String(cString: $0) } ?? "?") — \(sql)", file: file, line: line)
            sqlite3_free(err)
        }
        return rc == SQLITE_OK
    }

    /// Every row of `sql`, each column read as text (NULL → nil).
    func rows(_ sql: String) -> [[String?]] {
        Self.rows(sql, at: dbURL)
    }

    func scalar(_ sql: String) -> String? {
        rows(sql).first?.first ?? nil
    }

    static func rows(_ sql: String, at url: URL) -> [[String?]] {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let n = sqlite3_column_count(stmt)
            out.append((0..<n).map { col in
                sqlite3_column_type(stmt, col) == SQLITE_NULL
                    ? nil : String(cString: sqlite3_column_text(stmt, col))
            })
        }
        return out
    }

    /// `PRAGMA table_info` as name → "type|notnull|default|pk".
    static func tableInfo(_ table: String, at url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for row in rows("PRAGMA table_info(\(table))", at: url) {
            let name = row[1] ?? ""
            out[name] = [row[2] ?? "", row[3] ?? "", row[4] ?? "NULL", row[5] ?? ""].joined(separator: "|")
        }
        return out
    }

    func dirtyRows() -> [String] {
        rows("SELECT record_type, record_id, operation FROM sync_dirty_records ORDER BY record_type, record_id")
            .map { "\($0[0] ?? "")|\($0[1] ?? "")|\($0[2] ?? "")" }
    }
}

// MARK: - Message builders

enum ChatStoreFixtures {
    static func text(_ sessionId: String, _ role: MessageRole, _ text: String,
                     at time: TimeInterval? = nil, id: String = UUID().uuidString) -> RawMessage {
        RawMessage(id: id, sessionId: sessionId, role: role, parts: [.text(text)],
                   createdAt: time.map { Date(timeIntervalSince1970: $0) } ?? Date())
    }

    static func message(_ sessionId: String, _ role: MessageRole, _ parts: [ContentPart],
                        at time: TimeInterval? = nil, id: String = UUID().uuidString) -> RawMessage {
        RawMessage(id: id, sessionId: sessionId, role: role, parts: parts,
                   createdAt: time.map { Date(timeIntervalSince1970: $0) } ?? Date())
    }

    static func toolUse(_ name: String, _ input: String, id: String = "tu-1") -> ContentPart {
        .toolUse(ToolUse(toolUseId: id, name: name, input: input, description: nil, thoughtSignature: nil))
    }

    static func toolResult(_ output: String, id: String = "tu-1") -> ContentPart {
        .toolResult(ToolResult(toolUseId: id, output: output, success: true, mediaRef: nil,
                               snapshot: nil, pageURL: nil, status: nil))
    }

    static func marker(_ sessionId: String, id: String = UUID().uuidString, summary: String = "summary",
                       firstKeptSortOrder: Int = 0, compactedCount: Int = 0, createdAt: TimeInterval,
                       uiBoundarySortOrder: Int? = nil, boundaryMessageId: String? = nil,
                       firstKeptMessageId: String? = nil, lastCompactedMessageId: String? = nil,
                       version: Int = 1) -> CompactMarker {
        CompactMarker(id: id, sessionId: sessionId, summary: summary,
                      firstKeptSortOrder: firstKeptSortOrder, compactedCount: compactedCount,
                      createdAt: Date(timeIntervalSince1970: createdAt),
                      uiBoundarySortOrder: uiBoundarySortOrder, boundaryMessageId: boundaryMessageId,
                      firstKeptMessageId: firstKeptMessageId, lastCompactedMessageId: lastCompactedMessageId,
                      version: version)
    }
}

/// Pins every UploadPolicy category for one test (all on unless listed in
/// `disabled`), and keeps `SyncV2Bootstrap.isEnabled` false so a
/// non-deferred markDirty never reaches the real sync engine.
struct UploadPolicyOverride {
    private let saved: [DefaultsKeySnapshot]

    init(disabled: Set<UploadPolicy.Category> = []) {
        let keys = UploadPolicy.Category.allCases.map(\.defaultsKey) + ["cloudSync.v2.enabled"]
        saved = keys.map(DefaultsKeySnapshot.init)
        for category in UploadPolicy.Category.allCases {
            UploadPolicy.setEnabled(category, !disabled.contains(category))
        }
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.enabled")
    }

    func restore() {
        saved.forEach { $0.restore() }
    }
}

/// Saves and restores one UserDefaults key around a test.
struct DefaultsKeySnapshot {
    let key: String
    let value: Any?

    init(_ key: String) {
        self.key = key
        value = UserDefaults.standard.object(forKey: key)
    }

    func restore() {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
