import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's backup-restore writes: sessions,
/// messages and compact markers restored as locally authored rows, into an
/// empty store and into one that already holds data.
final class ChatBackupRestoreTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func backupSession(_ id: String, title: String? = "backup", updated: Double,
                               pinned: Double? = nil, folder: String? = nil) -> ChatSession {
        var s = ChatSession(id: id, title: title, modelId: "backup-model",
                            createdAt: Date(timeIntervalSince1970: 10),
                            updatedAt: Date(timeIntervalSince1970: updated))
        s.category = "bcat"
        s.pinnedAt = pinned.map { Date(timeIntervalSince1970: $0) }
        s.folderId = folder
        return s
    }

    private func sessionRow(_ id: String) -> [String?] {
        fx.rows("""
            SELECT title, category, model_id, created_at, updated_at, remote_origin_device_id,
                   memory_enabled, model_binding, pinned_at, folder_id
            FROM sessions WHERE id = '\(id)'
            """).first ?? []
    }

    private func partsJSON(_ text: String) -> String {
        String(data: try! JSONEncoder().encode([ContentPart.text(text)]), encoding: .utf8)!
    }

    @discardableResult
    private func restore(_ id: String, session: String, text: String = "restored", created: Double = 10,
                         updated: Double, sortOrder: Int, modelId: String? = nil) async -> ChatStore.RestoreOutcome {
        await fx.store.restoreMessage(id: id, sessionId: session, role: "assistant", partsJson: partsJSON(text),
                                      createdAt: Date(timeIntervalSince1970: created), tokenUsageJson: nil,
                                      sortOrder: sortOrder, reasoningContent: nil, streamInterruptCount: 1,
                                      updatedAt: Date(timeIntervalSince1970: updated), modelId: modelId)
    }

    private func outcomeName(_ o: ChatStore.RestoreOutcome) -> String {
        switch o {
        case .inserted: return "inserted"
        case .updated: return "updated"
        case .skippedLocalNewer: return "skippedLocalNewer"
        case .skippedNoParent: return "skippedNoParent"
        case .skippedSessionRunning: return "skippedSessionRunning"
        }
    }

    // MARK: Into an empty store

    func testRestoreIntoEmptyStore() async throws {
        let store = fx.store
        let outcome = await store.restoreSession(backupSession("s", updated: 100, pinned: 50, folder: "f"),
                                                 memoryEnabled: false, modelBinding: "bind")
        XCTAssertEqual(outcomeName(outcome), "inserted")
        XCTAssertEqual(sessionRow("s"), ["backup", "bcat", "backup-model", "10.0", "100.0", nil, "0", "bind", "50.0", "f"],
                       "restored rows carry no remote origin")

        // Original sort orders survive, even out of insertion order.
        var o = await restore("m2", session: "s", updated: 20, sortOrder: 5)
        XCTAssertEqual(outcomeName(o), "inserted")
        o = await restore("m1", session: "s", updated: 20, sortOrder: 2, modelId: "mid")
        XCTAssertEqual(outcomeName(o), "inserted")
        XCTAssertEqual(fx.rows("SELECT id, sort_order, updated_at, part_flags, stream_interrupt_count, model_id FROM messages ORDER BY sort_order"),
                       [["m1", "2", "20.0", "\(PartFlags.hasText.rawValue)", "1", "mid"],
                        ["m2", "5", "20.0", "\(PartFlags.hasText.rawValue)", "1", nil]])
        XCTAssertEqual(sessionRow("s")[4], "100.0", "message restores don't touch the session clock")

        let marker = await store.restoreCompactMarker(F.marker("s", id: "k", createdAt: 30))
        XCTAssertEqual(outcomeName(marker), "inserted")
        let got = await store.getCompactMarker(id: "k")
        XCTAssertNotNil(got)
    }

    func testOrphansAreSkipped() async throws {
        let store = fx.store
        let o = await restore("m", session: "missing", updated: 1, sortOrder: 0)
        XCTAssertEqual(outcomeName(o), "skippedNoParent")
        let marker = await store.restoreCompactMarker(F.marker("missing", id: "k", createdAt: 1))
        XCTAssertEqual(outcomeName(marker), "skippedNoParent")
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM messages"), "0")
    }

    // MARK: Into a populated store

    func testRestoreIntoPopulatedStoreIsLastWriterWins() async throws {
        let store = fx.store
        _ = await store.restoreSession(backupSession("s", title: "local", updated: 100), memoryEnabled: true, modelBinding: nil)

        var o = await store.restoreSession(backupSession("s", title: "older", updated: 50), memoryEnabled: false, modelBinding: nil)
        XCTAssertEqual(outcomeName(o), "skippedLocalNewer")
        o = await store.restoreSession(backupSession("s", title: "equal", updated: 100), memoryEnabled: false, modelBinding: nil)
        XCTAssertEqual(outcomeName(o), "skippedLocalNewer")
        XCTAssertEqual(sessionRow("s")[0], "local")

        fx.exec("UPDATE sessions SET remote_origin_device_id = 'peer' WHERE id = 's'")
        o = await store.restoreSession(backupSession("s", title: "newer", updated: 200, folder: "f2"),
                                       memoryEnabled: false, modelBinding: "b2")
        XCTAssertEqual(outcomeName(o), "updated")
        XCTAssertEqual(sessionRow("s"), ["newer", "bcat", "backup-model", "10.0", "200.0", "peer", "0", "b2", nil, "f2"],
                       "an update rewrites model_id and pin but leaves origin and created_at")

        _ = await restore("m", session: "s", text: "v1", updated: 50, sortOrder: 3)
        o = await restore("m", session: "s", text: "older", updated: 40, sortOrder: 9)
        XCTAssertEqual(outcomeName(o), "skippedLocalNewer")
        o = await restore("m", session: "s", text: "equal", updated: 50, sortOrder: 9)
        XCTAssertEqual(outcomeName(o), "skippedLocalNewer")
        o = await restore("m", session: "s", text: "v2", updated: 60, sortOrder: 4)
        XCTAssertEqual(outcomeName(o), "updated")
        XCTAssertEqual(fx.rows("SELECT sort_order, updated_at FROM messages WHERE id = 'm'"), [["4", "60.0"]])
        let loaded = await store.loadMessages(sessionId: "s")
        guard case .text(let text)? = loaded.first?.parts.first else { return XCTFail("no text") }
        XCTAssertEqual(text, "v2")

        // A local row with NULL updated_at reads as 0, so any positive stamp wins.
        fx.exec("UPDATE messages SET updated_at = NULL WHERE id = 'm'")
        o = await restore("m", session: "s", updated: 1, sortOrder: 4)
        XCTAssertEqual(outcomeName(o), "updated")

        let first = await store.restoreCompactMarker(F.marker("s", id: "k", summary: "one", createdAt: 1))
        let again = await store.restoreCompactMarker(F.marker("s", id: "k", summary: "two", createdAt: 99))
        XCTAssertEqual(outcomeName(first), "inserted")
        XCTAssertEqual(outcomeName(again), "skippedLocalNewer", "markers are immutable: presence decides")
        let marker = await store.getCompactMarker(id: "k")
        XCTAssertEqual(marker?.summary, "one")
    }

    func testRestoreBypassesTombstonesOnlyAfterTheyAreCleared() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let original = await store.getSession(s.id)!
        await store.deleteSession(s.id)
        // The restore path itself never consults the tombstone.
        let o = await store.restoreSession(original, memoryEnabled: true, modelBinding: nil)
        XCTAssertEqual(outcomeName(o), "inserted")
        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNotNil(tomb, "clearing is the importer's separate step")
        await store.clearRestoreTombstone(sessionId: s.id)
        let cleared = await store.deletedSessionTombstone(s.id)
        XCTAssertNil(cleared)
    }

    func testRunningSessionsAreRefused() async throws {
        let store = fx.store
        _ = await store.restoreSession(backupSession("busy", updated: 1), memoryEnabled: true, modelBinding: nil)
        await MainActor.run { SessionActivityTracker.shared.setActive("busy", source: "test") }
        let running = store.isSessionRunning("busy")
        let session = await store.restoreSession(backupSession("busy", updated: 999), memoryEnabled: true, modelBinding: nil)
        let message = await restore("m", session: "busy", updated: 1, sortOrder: 0)
        let marker = await store.restoreCompactMarker(F.marker("busy", id: "k", createdAt: 1))
        await MainActor.run { SessionActivityTracker.shared.setInactive("busy", source: "test") }
        XCTAssertTrue(running)
        XCTAssertEqual(outcomeName(session), "skippedSessionRunning")
        XCTAssertEqual(outcomeName(message), "skippedSessionRunning")
        XCTAssertEqual(outcomeName(marker), "skippedSessionRunning")
        XCTAssertEqual(sessionRow("busy")[4], "1.0")
        XCTAssertFalse(store.isSessionRunning("busy"))
    }

    func testRestoredMarkerIsQueuedForSync() async throws {
        let policy = UploadPolicyOverride()
        defer { policy.restore() }
        await fx.enableDirtyTracking()
        let store = fx.store
        _ = await store.restoreSession(backupSession("s", updated: 1), memoryEnabled: true, modelBinding: nil)
        _ = await restore("m", session: "s", updated: 1, sortOrder: 0)
        _ = await store.restoreCompactMarker(F.marker("s", id: "k", createdAt: 1))
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|k|upsert"], "only the marker write marks dirty")
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM sync_pushed_records"), "0")
    }

    // MARK: Erase

    func testEraseLocalConversationsKeepsNonChatLedgerRowsAndClearsPending() async throws {
        let policy = UploadPolicyOverride()
        defer { policy.restore() }
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "a", at: 1, id: "m"))
        _ = await store.createFolder(name: "F")
        await store.markDirty(recordType: "Skill", recordId: "k")
        await store.markDirty(recordType: "SessionFile", recordId: "\(s.id):workspace/a")
        fx.exec("INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation) VALUES ('Message', 'v1', 'z', 'upsert')")
        fx.exec("INSERT INTO webapp_shortcuts (id, html_path, path_scope, title, icon_ref, created_at, source_session_id) VALUES ('w', 'p', 'session', 't', 'i', 1, '\(s.id)')")
        fx.exec("INSERT INTO webapp_shortcuts (id, html_path, path_scope, title, icon_ref, created_at, source_session_id) VALUES ('w2', 'p', 'session', 't', 'i', 1, 'elsewhere')")

        let erased = try await store.eraseLocalConversations()
        XCTAssertEqual(erased, [s.id])
        XCTAssertEqual(fx.dirtyRows(), ["SkillV2|k|upsert"])
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM folders"), "0")
        XCTAssertEqual(fx.rows("SELECT id FROM webapp_shortcuts"), [["w2"]])
        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNil(tomb, "erasure is not a deletion")
    }
}
