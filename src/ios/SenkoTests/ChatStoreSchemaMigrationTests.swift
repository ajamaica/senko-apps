import SQLite3
import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's schema: the tables, columns and
/// indexes a fresh database gets, the upgrade of an old-schema database
/// (every `addColumnIfMissing` column absent), the one-shot part_flags
/// backfill and the 30-day tombstone prune.
final class ChatStoreSchemaMigrationTests: XCTestCase {

    static let tables = [
        "sessions", "messages", "compact_markers", "sync_dirty_records", "sync_pushed_records",
        "deleted_session_tombstones", "deleted_record_tombstones", "folders", "sync_devices", "webapp_shortcuts",
    ]

    static let indexes = [
        "idx_compact_markers_first_kept", "idx_compact_markers_session", "idx_messages_session",
        "idx_msg_sess_role_sort", "idx_webapp_shortcuts_created",
    ]

    /// Column order of a fresh database after its second open.
    static let freshColumns: [String: [String]] = [
        "sessions": ["id", "title", "model_id", "created_at", "updated_at", "category", "model_binding", "source",
                     "memory_enabled", "last_synced_at", "remote_origin_device_id", "pinned_at", "folder_id",
                     "remote_tombstoned_at", "document_ref"],
        "messages": ["id", "session_id", "role", "parts_json", "created_at", "token_usage", "sort_order",
                     "reasoning_content", "stream_interrupt_count", "updated_at", "error_info", "part_flags",
                     "model_id", "model_display_name", "provider_type", "provider_instance_id"],
        "compact_markers": ["id", "session_id", "summary", "first_kept_sort_order", "compacted_count", "created_at",
                            "ui_boundary_sort_order", "boundary_message_id", "first_kept_message_id",
                            "last_compacted_message_id", "version"],
        "folders": ["id", "name", "icon", "color", "origin", "sort_index", "pinned_at", "description",
                    "created_at", "updated_at"],
        "sync_dirty_records": ["record_type", "record_id", "zone_name", "operation", "priority", "created_at"],
        "sync_pushed_records": ["record_name"],
        "deleted_session_tombstones": ["session_id", "deleted_at"],
        "deleted_record_tombstones": ["record_type", "record_id", "deleted_at"],
        "sync_devices": ["device_id", "device_name", "zone_name", "last_seen", "os_version", "upload_types"],
        "webapp_shortcuts": ["id", "html_path", "path_scope", "scope_context", "title", "icon_ref",
                             "icon_cache_path", "created_at", "source_session_id"],
    ]

    private static func columnNames(_ table: String, at url: URL) -> [String] {
        ChatStoreFixture.rows("PRAGMA table_info(\(table))", at: url).map { $0[1] ?? "" }
    }

    private static func objectNames(_ type: String, at url: URL) -> [String] {
        ChatStoreFixture.rows("SELECT name FROM sqlite_master WHERE type = '\(type)' AND name NOT LIKE 'sqlite_%' ORDER BY name", at: url)
            .map { $0[0] ?? "" }
    }

    // MARK: Fresh database

    func testFreshDatabaseSchema() async throws {
        let fx = ChatStoreFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }

        XCTAssertEqual(Self.objectNames("table", at: fx.dbURL), Self.tables.sorted())
        XCTAssertEqual(Self.objectNames("index", at: fx.dbURL), Self.indexes)
        XCTAssertEqual(ChatStoreFixture.rows("PRAGMA journal_mode", at: fx.dbURL).first?.first, "wal")

        // Fixed after the rewrite (known bug 8 of chat-store-holes.md): a new file has every column on its
        // first open, so the sync ledger's first writes find `priority` and `created_at`.
        for table in Self.tables {
            XCTAssertEqual(Self.columnNames(table, at: fx.dbURL), Self.freshColumns[table], "first open: \(table)")
        }

        await fx.store.reloadDatabase()
        for table in Self.tables {
            XCTAssertEqual(Self.columnNames(table, at: fx.dbURL), Self.freshColumns[table], table)
        }
        XCTAssertEqual(Self.objectNames("index", at: fx.dbURL), Self.indexes)
        await fx.store.closeDatabase()
    }

    func testAllLegacyTablesAreRemovedWithoutTouchingLiveOrSimilarNames() async throws {
        let fx = ChatStoreFixture()
        let session = await fx.store.createSession(modelId: "m", title: "Keep this chat")
        await fx.store.appendMessage(ChatStoreFixtures.text(session.id, .user, "Keep this message", at: 1))
        let obsolete = ["remote_sessions", "remote_messages", "remote_media", "remote_skills",
                        "remote_memories", "remote_provider_configs", "remote_env_vars"]
        let retained = ["remote_sessions_archive", "remote_custom", "xremote_messages", "remote_memories_copy"]
        for name in obsolete + retained {
            fx.exec("CREATE TABLE \(name) (value TEXT); INSERT INTO \(name) VALUES ('keep'); CREATE INDEX index_\(name) ON \(name)(value);")
        }
        for _ in 0..<2 {
            await fx.store.reloadDatabase()
            let tables = Self.objectNames("table", at: fx.dbURL)
            for name in obsolete {
                XCTAssertFalse(tables.contains(name), name)
                XCTAssertFalse(Self.objectNames("index", at: fx.dbURL).contains("index_" + name), name)
            }
            for name in retained { XCTAssertEqual(fx.rows("SELECT value FROM \(name)"), [["keep"]], name) }
            let page = await fx.store.loadMessagePage(sessionId: session.id)
            XCTAssertEqual(page.map(\.text), ["Keep this message"])
        }
        await fx.tearDown()
    }

    func testLegacyViewDoesNotStopCleanupOfOtherCaseInsensitiveTables() async throws {
        let fx = ChatStoreFixture()
        fx.exec("CREATE VIEW remote_sessions AS SELECT 'retained view' AS value;")
        let names = ["REMOTE_MESSAGES", "REMOTE_MEDIA", "REMOTE_SKILLS", "REMOTE_MEMORIES",
                     "REMOTE_PROVIDER_CONFIGS", "REMOTE_ENV_VARS"]
        for name in names { fx.exec("CREATE TABLE \(name) (value TEXT); INSERT INTO \(name) VALUES ('old');") }
        for _ in 0..<2 {
            await fx.store.reloadDatabase()
            let tables = Self.objectNames("table", at: fx.dbURL)
            for name in names { XCTAssertFalse(tables.contains(name), name) }
            XCTAssertEqual(Self.objectNames("view", at: fx.dbURL), ["remote_sessions"])
            XCTAssertEqual(fx.rows("SELECT value FROM remote_sessions"), [["retained view"]])
        }
        await fx.tearDown()
    }

    // MARK: Old database

    static let oldSchema = """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT, model_id TEXT NOT NULL,
            created_at REAL NOT NULL, updated_at REAL NOT NULL);
        CREATE TABLE messages (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
            role TEXT NOT NULL, parts_json TEXT NOT NULL, created_at REAL NOT NULL, token_usage TEXT,
            sort_order INTEGER NOT NULL);
        CREATE INDEX idx_messages_session ON messages(session_id, sort_order);
        CREATE TABLE compact_markers (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
            summary TEXT NOT NULL, first_kept_sort_order INTEGER NOT NULL, compacted_count INTEGER NOT NULL,
            created_at REAL NOT NULL);
        CREATE TABLE folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT, color TEXT,
            origin TEXT NOT NULL DEFAULT 'manual', sort_index INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL, updated_at REAL NOT NULL);
        CREATE TABLE sync_devices (device_id TEXT PRIMARY KEY, device_name TEXT NOT NULL, zone_name TEXT NOT NULL,
            last_seen REAL NOT NULL, os_version TEXT NOT NULL DEFAULT '');
        CREATE TABLE sync_dirty_records (record_type TEXT NOT NULL, record_id TEXT NOT NULL,
            zone_name TEXT NOT NULL, operation TEXT NOT NULL DEFAULT 'upsert', PRIMARY KEY (record_type, record_id));
        CREATE TABLE deleted_session_tombstones (session_id TEXT PRIMARY KEY, deleted_at REAL NOT NULL);
        CREATE TABLE deleted_record_tombstones (record_type TEXT NOT NULL, record_id TEXT NOT NULL,
            deleted_at REAL NOT NULL, PRIMARY KEY (record_type, record_id));
        CREATE TABLE remote_sessions (id TEXT);
        CREATE TABLE remote_messages (id TEXT);
        """

    func testOldSchemaUpgradesToTheFreshSchemaAndKeepsRows() async throws {
        let backfill = DefaultsKeySnapshot("chatStore.partFlagsBackfillV1Done")
        defer { backfill.restore() }
        UserDefaults.standard.removeObject(forKey: "chatStore.partFlagsBackfillV1Done")

        let now = Date().timeIntervalSince1970
        let day = 24.0 * 60 * 60
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chatstore-old-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("senko.db").path, &raw), SQLITE_OK)
        let seed = Self.oldSchema + """
            INSERT INTO sessions VALUES ('s1', 'Old chat', 'old-model', 100, 200);
            INSERT INTO messages VALUES ('m1', 's1', 'user', '[{"type":"text","value":"hello old"}]', 150, NULL, 0);
            INSERT INTO messages VALUES ('m2', 's1', 'assistant',
                '[{"value":{"toolUseId":"t","name":"shell_execute","input":"{}"},"type":"toolUse"}]', 160, NULL, 1);
            INSERT INTO compact_markers VALUES ('c1', 's1', 'old summary', 1, 1, 170);
            INSERT INTO folders VALUES ('f1', 'Old folder', NULL, NULL, 'manual', 0, 10, 20);
            INSERT INTO sync_devices VALUES ('d1', 'iPhone', 'zone', 5, '18.0');
            INSERT INTO sync_dirty_records VALUES ('SessionV2', 's1', 'zone', 'upsert');
            INSERT INTO deleted_session_tombstones VALUES ('stale', \(now - 40 * day));
            INSERT INTO deleted_session_tombstones VALUES ('recent', \(now - 2 * day));
            INSERT INTO deleted_record_tombstones VALUES ('Folder', 'stale', \(now - 31 * day));
            INSERT INTO deleted_record_tombstones VALUES ('Folder', 'recent', \(now - 29 * day));
            """
        XCTAssertEqual(sqlite3_exec(raw, seed, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(raw)))
        sqlite3_close(raw)

        let old = ChatStoreFixture(root: root)
        let store = old.store
        let fresh = ChatStoreFixture()
        await fresh.store.reloadDatabase()
        defer { try? FileManager.default.removeItem(at: fresh.root) }

        // Same columns (name, type, NOT NULL, default, pk) and indexes as a fresh DB.
        XCTAssertEqual(Self.objectNames("table", at: old.dbURL), Self.tables.sorted(), "v1 mirror tables dropped")
        XCTAssertEqual(Self.objectNames("index", at: old.dbURL), Self.indexes)
        for table in Self.tables {
            XCTAssertEqual(ChatStoreFixture.tableInfo(table, at: old.dbURL),
                           ChatStoreFixture.tableInfo(table, at: fresh.dbURL), table)
        }
        // Added columns land at the end, so only folders differs in order.
        XCTAssertEqual(Self.columnNames("folders", at: old.dbURL),
                       ["id", "name", "icon", "color", "origin", "sort_index", "created_at", "updated_at",
                        "pinned_at", "description"])
        for table in Self.tables where table != "folders" {
            XCTAssertEqual(Self.columnNames(table, at: old.dbURL), Self.freshColumns[table], table)
        }

        // Old rows survive with the column defaults.
        XCTAssertEqual(old.rows("SELECT category, model_binding, source, memory_enabled, last_synced_at, pinned_at, folder_id FROM sessions"),
                       [[nil, nil, nil, "1", nil, nil, nil]])
        XCTAssertEqual(old.rows("SELECT id, reasoning_content, stream_interrupt_count, updated_at, error_info, part_flags, model_id FROM messages ORDER BY id"),
                       [["m1", nil, "0", nil, nil, "1", nil], ["m2", nil, "0", nil, nil, "2", nil]],
                       "part_flags backfilled from parts_json")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "chatStore.partFlagsBackfillV1Done"))
        XCTAssertEqual(old.rows("SELECT ui_boundary_sort_order, boundary_message_id, first_kept_message_id, last_compacted_message_id, version FROM compact_markers"),
                       [[nil, nil, nil, nil, "1"]])
        XCTAssertEqual(old.rows("SELECT pinned_at, description FROM folders"), [[nil, nil]])
        XCTAssertEqual(old.rows("SELECT upload_types FROM sync_devices"), [[""]])
        XCTAssertEqual(old.rows("SELECT record_id, priority, created_at = 0 FROM sync_dirty_records"), [["s1", "0", "1"]])

        // 30-day prune of both tombstone tables.
        XCTAssertEqual(old.rows("SELECT session_id FROM deleted_session_tombstones"), [["recent"]])
        XCTAssertEqual(old.rows("SELECT record_id FROM deleted_record_tombstones"), [["recent"]])

        // And read back through the store API.
        let fetchedSession = await store.getSession("s1")
        let session = try XCTUnwrap(fetchedSession)
        XCTAssertEqual(session.title, "Old chat")
        XCTAssertEqual(session.modelId, "old-model")
        XCTAssertEqual(session.updatedAt.timeIntervalSince1970, 200)
        let memory = await store.getMemoryEnabled(sessionId: "s1")
        XCTAssertTrue(memory)
        let messages = await store.loadMessages(sessionId: "s1")
        XCTAssertEqual(messages.map(\.id), ["m1", "m2"])
        XCTAssertEqual(messages.first?.parts, [.text("hello old")])
        XCTAssertEqual(messages.first?.streamInterruptCount, 0)
        let list = await store.listSessions()
        XCTAssertEqual(list.first?.lastMessage, "🔧 shell_execute")
        let marker = await store.getCompactMarker(id: "c1")
        XCTAssertEqual(marker?.version, 1)
        XCTAssertNil(marker?.uiBoundarySortOrder)
        let folders = await store.listFolders()
        XCTAssertEqual(folders.map(\.id), ["f1"])
        XCTAssertNil(folders.first?.pinnedAt)
        XCTAssertNil(folders.first?.desc)

        // A second open changes nothing.
        let before = Self.tables.map { ChatStoreFixture.tableInfo($0, at: old.dbURL) }
        await store.reloadDatabase()
        XCTAssertEqual(Self.tables.map { ChatStoreFixture.tableInfo($0, at: old.dbURL) }, before)

        await store.closeDatabase()
        await fresh.store.closeDatabase()
    }
}
