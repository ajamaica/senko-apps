import Foundation
import XCTest
@testable import Senko

/// Pins the on-disk shape of `Library/SenkoChat/senko-config-audit.db`
/// (config-registry spec §9.1): table and column layout, indexes, WAL mode,
/// the 1000-row cap, and that rows written by older builds stay readable.
@MainActor
final class ConfigAuditLogCharacterizationTests: XCTestCase {

    private var db: URL { ConfigAuditDB.url }

    override func setUp() async throws {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        _ = ConfigAuditLog.shared.usage() // opens / migrates
    }

    func testDatabaseLivesInSenkoChat() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: db.path), db.path)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: CharDB.senkoChat.appendingPathComponent("minis-config-audit.db").path))
    }

    func testTableColumnsInOrder() {
        XCTAssertEqual(CharDB.columns("config_audit", at: db), [
            "id TEXT 0 NULL 1",
            "at REAL 1 NULL 0",
            "actor TEXT 1 NULL 0",
            "session_id TEXT 0 NULL 0",
            "scope TEXT 1 NULL 0",
            "key TEXT 1 NULL 0",
            "old_value TEXT 1 NULL 0",
            "new_value TEXT 1 NULL 0",
            "confirmed_at REAL 0 NULL 0",
            "status TEXT 1 NULL 0",
            "revert_of TEXT 0 NULL 0",
            "caption TEXT 0 NULL 0",
        ])
    }

    func testIndexes() {
        XCTAssertEqual(CharDB.indexNames("config_audit", at: db),
                       ["idx_audit_at", "idx_audit_revert_of", "idx_audit_scope"])
        let sql = CharDB.rows("SELECT name, sql FROM sqlite_master WHERE type='index' AND tbl_name='config_audit' AND sql IS NOT NULL ORDER BY name",
                              at: db).map { "\($0[0] ?? ""): \($0[1] ?? "")" }
        XCTAssertEqual(sql, [
            "idx_audit_at: CREATE INDEX idx_audit_at ON config_audit(at DESC)",
            "idx_audit_revert_of: CREATE INDEX idx_audit_revert_of ON config_audit(revert_of)",
            "idx_audit_scope: CREATE INDEX idx_audit_scope ON config_audit(scope, at DESC)",
        ])
    }

    func testJournalModeIsWAL() {
        XCTAssertEqual(CharDB.rows("PRAGMA journal_mode", at: db).first?.first ?? nil, "wal")
    }

    func testCapacityIsThousandNewestRowsByAt() {
        ConfigAuditLog.shared.clearAll()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        // Insert 1005 rows with strictly increasing `at`, oldest first.
        for i in 0..<1005 {
            ConfigAuditLog.shared.append(ConfigAuditEntry(
                id: String(format: "cap-%04d", i), at: base.addingTimeInterval(Double(i)), actor: .agent,
                sessionId: nil, scope: "chat", key: "chat.fabOnLeft", oldValueJSON: "false",
                newValueJSON: "true", confirmedAt: nil, status: .timeout, revertOf: nil, caption: nil))
        }
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM config_audit", at: db).first?.first ?? nil, "1000")
        XCTAssertEqual(CharDB.rows("SELECT MIN(id), MAX(id) FROM config_audit", at: db).first,
                       ["cap-0005", "cap-1004"], "the oldest five by `at` were evicted")
        let usage = ConfigAuditLog.shared.usage()
        XCTAssertEqual(usage.count, 1000)
        XCTAssertEqual(usage.capacity, 1000)
        // Insert-or-replace by id: re-appending an existing id does not grow the table.
        ConfigAuditLog.shared.append(ConfigAuditEntry(
            id: "cap-1004", at: base.addingTimeInterval(2000), actor: .user, sessionId: "s", scope: "chat",
            key: "chat.fabOnLeft", oldValueJSON: "true", newValueJSON: "false", confirmedAt: base,
            status: .applied, revertOf: nil, caption: ""))
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM config_audit", at: db).first?.first ?? nil, "1000")
        XCTAssertEqual(CharDB.rows("SELECT actor, status, caption FROM config_audit WHERE id='cap-1004'", at: db).first,
                       ["user", "applied", nil], "empty caption is stored as NULL")
        ConfigAuditLog.shared.clearAll()
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM config_audit", at: db).first?.first ?? nil, "0")
    }

    func testRowValuesAsStored() {
        let at = Date(timeIntervalSince1970: 1_700_000_123.5)
        ConfigAuditLog.shared.append(ConfigAuditEntry(
            id: "char-row-1", at: at, actor: .agentRevert, sessionId: "sess-1", scope: "models",
            key: "models.x", oldValueJSON: "{\"a\":1}", newValueJSON: "", confirmedAt: at,
            status: .rejected, revertOf: "orig-1", caption: "why"))
        defer { CharDB.exec("DELETE FROM config_audit WHERE id='char-row-1'", at: db) }
        XCTAssertEqual(CharDB.rows("""
            SELECT at, actor, session_id, scope, key, old_value, new_value, confirmed_at, status, revert_of, caption
            FROM config_audit WHERE id='char-row-1'
            """, at: db).first,
            ["1700000123.5", "agent-revert", "sess-1", "models", "models.x", "{\"a\":1}", "", "1700000123.5",
             "rejected", "orig-1", "why"])
    }

    /// Rows written by older builds: escaped slashes, the mask placeholder,
    /// `<image>`, `<base>.<new>` keys and NULL captions must read back; rows
    /// with an actor or status this build does not know are skipped.
    func testLegacyRowsStayReadable() async {
        CharDB.exec("""
            INSERT INTO config_audit (id, at, actor, session_id, scope, key, old_value, new_value, confirmed_at, status, revert_of)
            VALUES
            ('legacy-1', 1600000000, 'agent', NULL, 'models', 'models.p\\/m.displayName', '"a\\/b"', '"c"', 1600000001, 'applied', NULL),
            ('legacy-2', 1600000002, 'user', NULL, 'soul', 'soul.icon', '"<image>"', '"<image>"', 1600000003, 'applied', NULL),
            ('legacy-3', 1600000004, 'agent', NULL, 'groups', 'groups.<new>', '', '{"apiKey":"••• (hidden)"}', NULL, 'timeout', NULL),
            ('legacy-4', 1600000006, 'robot', NULL, 'chat', 'chat.fabOnLeft', 'false', 'true', NULL, 'applied', NULL),
            ('legacy-5', 1600000008, 'agent', NULL, 'chat', 'chat.fabOnLeft', 'false', 'true', NULL, 'weird', NULL);
            """, at: db)
        defer { CharDB.exec("DELETE FROM config_audit WHERE id LIKE 'legacy-%'", at: db) }
        let entries = ConfigAuditLog.shared.recent(limit: 1000)
        let ids = Set(entries.map(\.id))
        XCTAssertTrue(ids.isSuperset(of: ["legacy-1", "legacy-2", "legacy-3"]))
        XCTAssertFalse(ids.contains("legacy-4"), "unknown actor is skipped")
        XCTAssertFalse(ids.contains("legacy-5"), "unknown status is skipped")
        let one = entries.first { $0.id == "legacy-1" }
        XCTAssertNil(one?.caption)
        XCTAssertEqual(one?.oldValueJSON, "\"a\\/b\"")
        XCTAssertEqual(CharJSON.any(one?.oldValueJSON ?? "") as? String, "a/b")

        let get = await ConfigCLI.run(["audit-get", "legacy-3"])
        XCTAssertEqual(get.exit, 0)
        let entry = get.json?["entry"] as? [String: Any]
        XCTAssertEqual(entry?["key"] as? String, "groups.<new>")
        XCTAssertNil(entry?["confirmed_at"])
        XCTAssertEqual(entry?["at"] as? String, "2020-09-13T12:26:44Z")
        let revert = await ConfigCLI.run(["audit-revert", "legacy-2"])
        XCTAssertEqual(revert.exit, 2)
        XCTAssertEqual(revert.json?["error"] as? String, "not_revertable")
    }
}
