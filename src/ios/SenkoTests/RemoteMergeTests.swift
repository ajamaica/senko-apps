import XCTest
@testable import Senko

/// Characterisation tests for the inbound sync merges: sessions (LWW, pin and
/// folder sub-merges, resurrection guard), messages (LWW, attribution
/// COALESCE, sort-order slotting), compact markers and folders.
final class RemoteMergeTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func remoteSession(_ id: String, title: String? = "remote", category: String? = "cat",
                               modelId: String = "remote-model", created: Double = 10,
                               updated: Double) -> ChatSession {
        var s = ChatSession(id: id, title: title, modelId: modelId,
                            createdAt: Date(timeIntervalSince1970: created),
                            updatedAt: Date(timeIntervalSince1970: updated))
        s.category = category
        return s
    }

    private func sessionRow(_ id: String) -> [String?] {
        fx.rows("""
            SELECT title, category, model_id, created_at, updated_at, remote_origin_device_id,
                   memory_enabled, model_binding, pinned_at, folder_id
            FROM sessions WHERE id = '\(id)'
            """).first ?? []
    }

    /// A local session row with fixed timestamps and optional pin/folder.
    private func seedSession(_ id: String, updated: Double, pinned: Double? = nil, folder: String? = nil) {
        fx.exec("""
            INSERT INTO sessions (id, title, category, model_id, created_at, updated_at, memory_enabled, model_binding, pinned_at, folder_id)
            VALUES ('\(id)', 'local', 'lcat', 'local-model', 1, \(updated), 1, 'lbind',
                    \(pinned.map { "\($0)" } ?? "NULL"), \(folder.map { "'\($0)'" } ?? "NULL"))
            """)
    }

    private func mergeMessage(_ store: ChatStore, id: String, session: String, text: String = "remote",
                              created: Double, updated: Double? = nil, sortHint: Int = 0,
                              modelId: String? = nil, modelDisplayName: String? = nil,
                              providerType: String? = nil, providerInstanceId: String? = nil) async {
        let parts = String(data: try! JSONEncoder().encode([ContentPart.text(text)]), encoding: .utf8)!
        await store.mergeRemoteMessage(
            id: id, sessionId: session, role: "assistant", partsJson: parts,
            createdAt: Date(timeIntervalSince1970: created), tokenUsageJson: "{\"in\":1}",
            sortOrder: sortHint, reasoningContent: "why", streamInterruptCount: 2,
            updatedAt: updated.map { Date(timeIntervalSince1970: $0) },
            modelId: modelId, modelDisplayName: modelDisplayName,
            providerType: providerType, providerInstanceId: providerInstanceId)
    }

    private func firstText(_ message: RawMessage?) -> String? {
        guard case .text(let text)? = message?.parts.first else { return nil }
        return text
    }

    private func sortOrders(_ session: String) -> [String] {
        fx.rows("SELECT id, sort_order FROM messages WHERE session_id = '\(session)' ORDER BY sort_order, id")
            .map { "\($0[0]!)=\($0[1]!)" }
    }

    // MARK: Sessions — conflict matrix

    func testRemoteSessionMissingLocallyIsInsertedWithOrigin() async throws {
        let store = fx.store
        await store.mergeRemoteSession(remoteSession("s", updated: 100), fromDeviceId: "dev-1",
                                       memoryEnabled: false, modelBinding: "bind",
                                       remotePinnedAtRaw: Date(timeIntervalSince1970: 50),
                                       remoteFolderId: "f1", remoteHasFolderField: true)
        XCTAssertEqual(sessionRow("s"), ["remote", "cat", "remote-model", "10.0", "100.0", "dev-1", "0", "bind", "50.0", "f1"])

        // Folder id is dropped when the record didn't carry the field; an
        // epoch-0 pin means unpinned.
        await store.mergeRemoteSession(remoteSession("t", title: nil, category: nil, updated: 100), fromDeviceId: "dev-2",
                                       remotePinnedAtRaw: Date(timeIntervalSince1970: 0),
                                       remoteFolderId: "ignored", remoteHasFolderField: false)
        XCTAssertEqual(sessionRow("t"), [nil, nil, "remote-model", "10.0", "100.0", "dev-2", "1", nil, nil, nil])
    }

    func testNewerRemoteSessionOverwritesFields() async throws {
        seedSession("s", updated: 100, folder: "local-f")
        await fx.store.mergeRemoteSession(remoteSession("s", updated: 200), fromDeviceId: "dev",
                                          memoryEnabled: false, modelBinding: nil)
        // model_id, created_at and remote_origin are never touched by an update;
        // folder_id is kept because the record had no folder field.
        XCTAssertEqual(sessionRow("s"), ["remote", "cat", "local-model", "1.0", "200.0", nil, "0", nil, nil, "local-f"])

        await fx.store.mergeRemoteSession(remoteSession("s", updated: 300), fromDeviceId: "dev",
                                          remoteFolderId: nil, remoteHasFolderField: true)
        XCTAssertEqual(sessionRow("s")[9], nil, "explicit nil folder from a newer peer wins")
    }

    func testOlderAndEqualRemoteSessionAreSkipped() async throws {
        seedSession("s", updated: 100)
        await fx.store.mergeRemoteSession(remoteSession("s", updated: 50), fromDeviceId: "dev")
        await fx.store.mergeRemoteSession(remoteSession("s", updated: 100), fromDeviceId: "dev")
        XCTAssertEqual(sessionRow("s"), ["local", "lcat", "local-model", "1.0", "100.0", nil, "1", "lbind", nil, nil])
    }

    func testPinMergeMatrix() async throws {
        let store = fx.store
        // (local pin, remote raw pin, remote newer?) → expected pin
        let cases: [(Double?, Double?, Bool, String?)] = [
            (nil, nil, true, nil), (40, nil, true, "40.0"),         // old peer: keep local
            (nil, 0, true, nil), (40, 0, true, "40.0"),             // remote unpin never unpins local
            (nil, 70, true, "70.0"), (40, 70, true, "70.0"), (90, 70, true, "90.0"), // newest pin wins
            (nil, 70, false, "70.0"), (40, 70, false, "70.0"), (90, 70, false, "90.0"), // also in the skip branch
            (40, 0, false, "40.0"), (40, nil, false, "40.0"),
        ]
        for (i, c) in cases.enumerated() {
            let id = "p\(i)"
            seedSession(id, updated: 100, pinned: c.0)
            await store.mergeRemoteSession(remoteSession(id, updated: c.2 ? 200 : 100), fromDeviceId: "dev",
                                           remotePinnedAtRaw: c.1.map { Date(timeIntervalSince1970: $0) })
            XCTAssertEqual(sessionRow(id)[8], c.3, "case \(i): local=\(String(describing: c.0)) remote=\(String(describing: c.1)) newer=\(c.2)")
            XCTAssertEqual(sessionRow(id)[0], c.2 ? "remote" : "local", "case \(i)")
        }
    }

    func testSkipBranchFolderSubMerge() async throws {
        let store = fx.store
        seedSession("unfiled", updated: 100)
        seedSession("filed", updated: 100, folder: "mine")
        seedSession("absent", updated: 100)
        await store.mergeRemoteSession(remoteSession("unfiled", updated: 100), fromDeviceId: "d",
                                       remoteFolderId: "theirs", remoteHasFolderField: true)
        await store.mergeRemoteSession(remoteSession("filed", updated: 90), fromDeviceId: "d",
                                       remoteFolderId: "theirs", remoteHasFolderField: true)
        await store.mergeRemoteSession(remoteSession("filed", updated: 90), fromDeviceId: "d",
                                       remoteFolderId: nil, remoteHasFolderField: true)
        await store.mergeRemoteSession(remoteSession("absent", updated: 90), fromDeviceId: "d",
                                       remoteFolderId: "theirs", remoteHasFolderField: false)
        XCTAssertEqual(sessionRow("unfiled")[9], "theirs", "adopted when local had no folder")
        XCTAssertEqual(sessionRow("unfiled")[0], "local", "nothing else changes")
        XCTAssertEqual(sessionRow("filed")[9], "mine")
        XCTAssertEqual(sessionRow("absent")[9], nil)
    }

    func testResurrectionGuardBlocksStaleReinsertButAllowsRecreate() async throws {
        let store = fx.store
        await store.recordDeletedSessionTombstone("gone", at: Date(timeIntervalSince1970: 1000))
        await store.mergeRemoteSession(remoteSession("gone", updated: 900), fromDeviceId: "d")
        await store.mergeRemoteSession(remoteSession("gone", updated: 1005), fromDeviceId: "d")
        var exists = await store.sessionExists(id: "gone")
        XCTAssertFalse(exists, "within the 5s skew slack counts as the deleted copy")

        await store.mergeRemoteSession(remoteSession("gone", updated: 1005.5), fromDeviceId: "d")
        exists = await store.sessionExists(id: "gone")
        XCTAssertTrue(exists, "a genuinely newer re-create applies")
    }

    func testDeletedSessionIsNotResurrectedByItsOwnEcho() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m", title: "mine")
        let echo = await store.getSession(s.id)!
        await store.deleteSession(s.id)
        await store.mergeRemoteSession(echo, fromDeviceId: "d")
        let exists = await store.sessionExists(id: s.id)
        XCTAssertFalse(exists)
    }

    func testRemoteDeletePathsOnlyQueueMessageDeletes() async throws {
        let policy = UploadPolicyOverride()
        defer { policy.restore() }
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "a", at: 1, id: "a"), F.text(s.id, .user, "b", at: 2, id: "b")])
        fx.exec("DELETE FROM sync_dirty_records")

        await store.deleteLocalMessage(messageId: "a")
        await store.deleteLocalMessage(messageId: "never-here")
        var ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["b"])
        XCTAssertEqual(fx.dirtyRows(), [])

        await store.deleteSessionLocalOnly(s.id)
        ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, [])
        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNil(tomb)
        // deleteMessages inside the local-only delete still marks each message.
        XCTAssertEqual(fx.dirtyRows(), ["MessageV2|b|delete"])
    }

    // MARK: Messages

    func testMessageMergeNeedsALocalSession() async throws {
        await mergeMessage(fx.store, id: "m", session: "nope", created: 1)
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM messages"), "0")
    }

    func testMessageInsertCarriesFieldsAndAttribution() async throws {
        seedSession("s", updated: 100)
        await mergeMessage(fx.store, id: "m", session: "s", text: "hello", created: 10, updated: 20, sortHint: 99,
                           modelId: "mid", modelDisplayName: "Model", providerType: "pt", providerInstanceId: "pi")
        let row = fx.rows("""
            SELECT role, created_at, token_usage, sort_order, reasoning_content, stream_interrupt_count,
                   updated_at, part_flags, model_id, model_display_name, provider_type, provider_instance_id
            FROM messages WHERE id = 'm'
            """).first
        XCTAssertEqual(row, ["assistant", "10.0", "{\"in\":1}", "0", "why", "2", "20.0",
                             "\(PartFlags.hasText.rawValue)", "mid", "Model", "pt", "pi"])

        // No updatedAt: falls back to createdAt.
        await mergeMessage(fx.store, id: "n", session: "s", created: 30)
        XCTAssertEqual(fx.scalar("SELECT updated_at FROM messages WHERE id = 'n'"), "30.0")
        let ts = await fx.store.messageUpdatedAt(id: "n")
        XCTAssertEqual(ts.timeIntervalSince1970, 30)
        let missing = await fx.store.messageUpdatedAt(id: "missing")
        XCTAssertEqual(missing.timeIntervalSince1970, 0)
    }

    func testMessageConflictMatrix() async throws {
        seedSession("s", updated: 100)
        let store = fx.store
        await mergeMessage(store, id: "m", session: "s", text: "v1", created: 10, updated: 50,
                           modelId: "mid", modelDisplayName: "Model", providerType: "pt", providerInstanceId: "pi")

        // Older and equal: skipped.
        await mergeMessage(store, id: "m", session: "s", text: "older", created: 10, updated: 40)
        await mergeMessage(store, id: "m", session: "s", text: "equal", created: 10, updated: 50)
        var text = firstText(await store.loadSingleMessage(id: "m"))
        XCTAssertEqual(text, "v1")

        // Newer without attribution: content replaced, attribution kept.
        await mergeMessage(store, id: "m", session: "s", text: "v2", created: 10, updated: 60)
        text = firstText(await store.loadSingleMessage(id: "m"))
        XCTAssertEqual(text, "v2")
        XCTAssertEqual(fx.rows("SELECT model_id, model_display_name, provider_type, provider_instance_id, updated_at FROM messages WHERE id = 'm'").first,
                       ["mid", "Model", "pt", "pi", "60.0"])

        // Newer with attribution overwrites it; sort_order is never taken from the wire.
        fx.exec("UPDATE messages SET sort_order = 7 WHERE id = 'm'")
        await mergeMessage(store, id: "m", session: "s", text: "v3", created: 10, updated: 70, sortHint: 0, modelId: "new")
        XCTAssertEqual(fx.rows("SELECT model_id, model_display_name, sort_order FROM messages WHERE id = 'm'").first,
                       ["new", "Model", "7"])

        // A local NULL updated_at compares by created_at.
        fx.exec("UPDATE messages SET updated_at = NULL, created_at = 80 WHERE id = 'm'")
        await mergeMessage(store, id: "m", session: "s", text: "stale", created: 10, updated: 75)
        text = firstText(await store.loadSingleMessage(id: "m"))
        XCTAssertEqual(text, "v3")
    }

    func testMessageInsertSlotsByCreatedAtAndId() async throws {
        seedSession("s", updated: 100)
        let store = fx.store
        await mergeMessage(store, id: "b", session: "s", created: 20)
        await mergeMessage(store, id: "d", session: "s", created: 40)
        XCTAssertEqual(sortOrders("s"), ["b=0", "d=1"], "append")

        await mergeMessage(store, id: "a", session: "s", created: 10)
        XCTAssertEqual(sortOrders("s"), ["a=0", "b=1", "d=2"], "no gap: later rows shift up")

        fx.exec("UPDATE messages SET sort_order = 10 WHERE id = 'd'")
        await mergeMessage(store, id: "c", session: "s", created: 30)
        XCTAssertEqual(sortOrders("s"), ["a=0", "b=1", "c=2", "d=10"], "gap: slot in without shifting")

        // Equal created_at ties break on id.
        await mergeMessage(store, id: "bb", session: "s", created: 20)
        XCTAssertEqual(sortOrders("s"), ["a=0", "b=1", "bb=2", "c=3", "d=11"])
        await mergeMessage(store, id: "e", session: "s", created: 40)
        XCTAssertEqual(sortOrders("s").last, "e=12")
    }

    func testMessageResurrectionGuardAndRunningSessionDeferral() async throws {
        seedSession("s", updated: 100)
        let store = fx.store
        await store.recordDeletedSessionTombstone("s", at: Date(timeIntervalSince1970: 1000))
        await mergeMessage(store, id: "stale", session: "s", created: 10, updated: 1004)
        await mergeMessage(store, id: "fresh", session: "s", created: 1006)
        XCTAssertEqual(sortOrders("s"), ["fresh=0"])

        await MainActor.run { SessionActivityTracker.shared.setActive("s", source: "test") }
        await mergeMessage(store, id: "while-running", session: "s", created: 2000)
        await MainActor.run { SessionActivityTracker.shared.setInactive("s", source: "test") }
        XCTAssertEqual(sortOrders("s"), ["fresh=0"])
    }

    func testLoadSingleMessage() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        var msg = F.text(s.id, .assistant, "body", at: 5, id: "m1")
        msg.reasoningContent = "r"
        msg.streamInterruptCount = 3
        await store.appendMessage(msg)
        let fetched = await store.loadSingleMessage(id: "m1")
        let got = try XCTUnwrap(fetched)
        XCTAssertEqual(got.sessionId, s.id)
        XCTAssertEqual(got.role, .assistant)
        XCTAssertEqual(firstText(got), "body")
        XCTAssertEqual(got.createdAt.timeIntervalSince1970, 5)
        XCTAssertEqual(got.reasoningContent, "r")
        XCTAssertEqual(got.streamInterruptCount, 3)
        XCTAssertEqual(got.sortOrder, 0)
        let none = await store.loadSingleMessage(id: "nope")
        XCTAssertNil(none)

        fx.exec("INSERT INTO messages (id, session_id, role, parts_json, created_at, sort_order) VALUES ('odd', '\(s.id)', 'robot', 'not json', 1, 4)")
        let odd = await store.loadSingleMessage(id: "odd")
        XCTAssertEqual(odd?.role, .user, "unknown roles read as user")
        XCTAssertEqual(odd?.parts.count, 0, "undecodable parts read as empty")
        XCTAssertEqual(odd?.sortOrder, 4)
    }

    // MARK: Compact markers and folders

    func testMarkerMergeReplacesOnlyWhenStrictlyNewerAndQueuesUpsert() async throws {
        let policy = UploadPolicyOverride()
        defer { policy.restore() }
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        fx.exec("DELETE FROM sync_dirty_records")
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "k", summary: "v1", createdAt: 10))
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|k|upsert"], "the merge re-queues the marker")
        fx.exec("DELETE FROM sync_dirty_records")
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "k", summary: "same", createdAt: 10))
        XCTAssertEqual(fx.dirtyRows(), [])

        // A tombstone younger than the remote by more than 5s no longer blocks it.
        await store.recordDeletedRecordTombstone(type: "CompactMarker", id: "back", at: Date(timeIntervalSince1970: 100))
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "back", createdAt: 105))
        var back = await store.getCompactMarker(id: "back")
        XCTAssertNil(back)
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "back", createdAt: 106))
        back = await store.getCompactMarker(id: "back")
        XCTAssertNotNil(back)
    }

    func testFolderMergeMatrix() async throws {
        let store = fx.store
        func folder(_ name: String, updated: Double, pinned: Double? = nil) -> ChatFolder {
            ChatFolder(id: "f", name: name, icon: "i", color: "c", origin: "ai", sortIndex: 3,
                       pinnedAt: pinned.map { Date(timeIntervalSince1970: $0) }, desc: "d",
                       createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: updated))
        }
        await store.applyRemoteFolder(folder("v1", updated: 100, pinned: 5))
        var got = await store.getFolder("f")
        XCTAssertEqual(got?.name, "v1")
        XCTAssertEqual(got?.pinnedAt?.timeIntervalSince1970, 5)
        XCTAssertEqual(got?.sortIndex, 3)

        await store.applyRemoteFolder(folder("older", updated: 50))
        await store.applyRemoteFolder(folder("equal", updated: 100))
        got = await store.getFolder("f")
        XCTAssertEqual(got?.name, "v1")

        await store.applyRemoteFolder(folder("v2", updated: 200))
        got = await store.getFolder("f")
        XCTAssertEqual(got?.name, "v2")
        XCTAssertNil(got?.pinnedAt)
        XCTAssertEqual(got?.createdAt.timeIntervalSince1970, 1)

        seedSession("member", updated: 1, folder: "f")
        await store.applyRemoteFolderDeletion(id: "f")
        got = await store.getFolder("f")
        XCTAssertNil(got)
        XCTAssertEqual(sessionRow("member")[9], nil)
        let tomb = await store.isRecentlyDeletedRecord(type: "Folder", id: "f", remoteUpdatedAt: Date())
        XCTAssertTrue(tomb)
    }

    // MARK: Reconciliation lookups

    func testSessionIdListings() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m")
        let b = await store.createSession(modelId: "m")
        fx.exec("UPDATE sessions SET remote_tombstoned_at = 5 WHERE id = '\(b.id)'")
        let all = await store.allSessionIds()
        let tombstoned = await store.tombstonedSessionIds()
        XCTAssertEqual(Set(all), [a.id, b.id])
        XCTAssertEqual(tombstoned, [b.id])
    }
}
