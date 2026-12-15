import Foundation
import XCTest
@testable import Senko

/// Chat spec part C (§C.2.3–C.2.5, test gaps C.12 18–21): what the
/// `ChatStore` facade adds on top of the Senko repositories — dirty rows,
/// notifications, tombstones, folder dissolve, compact-marker deletes and the
/// `webapp_shortcuts` row. Observed through the store API and raw SQLite.
final class ChatStoreFacadeCharacterizationTests: XCTestCase {

    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
    }

    // MARK: - Titles

    func testUpdateSessionTitlePostsSessionDidUpdateAndMarksTheSessionDirty() async throws {
        await fx.enableDirtyTracking()
        let s = await fx.store.createSession(modelId: "m")
        fx.exec("DELETE FROM sync_dirty_records")

        XCTAssertEqual(Notification.Name.sessionDidUpdate.rawValue, "sessionDidUpdate")
        let posted = expectation(forNotification: .sessionDidUpdate, object: nil) { note in
            note.object as? String == s.id
        }
        await fx.store.updateSessionTitle(s.id, title: "New title", category: "work")
        await fulfillment(of: [posted], timeout: 2)

        XCTAssertEqual(fx.dirtyRows(), ["SessionV2|\(s.id)|upsert"])
        let stored = await fx.store.getSession(s.id)
        XCTAssertEqual(stored?.title, "New title")
    }

    // MARK: - Appends

    func testAppendMessagePostsSessionDidUpdateForTheTouchedSession() async throws {
        let s = await fx.store.createSession(modelId: "m")
        let posted = expectation(forNotification: .sessionDidUpdate, object: nil) { note in
            note.object as? String == s.id
        }
        await fx.store.appendMessage(F.text(s.id, .user, "a", at: 1, id: "am1"))
        await fulfillment(of: [posted], timeout: 2)
    }

    func testAnAppendThatStoresNothingPostsNoSessionDidUpdate() async throws {
        let s = await fx.store.createSession(modelId: "m")
        let posted = expectation(forNotification: .sessionDidUpdate, object: nil) { note in
            note.object as? String == s.id
        }
        posted.isInverted = true
        // An assistant message with no content is dropped before it is stored.
        await fx.store.appendMessage(F.text(s.id, .assistant, "", at: 1, id: "am2"))
        await fulfillment(of: [posted], timeout: 0.5)
    }


    func testDeleteSessionTombstoneRefusesAnOlderRemoteCopy() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "a", at: 1, id: "dm1"))
        await store.insertCompactMarker(F.marker(s.id, id: "dc1", createdAt: 2))
        fx.exec("DELETE FROM sync_dirty_records")

        await store.deleteSession(s.id)
        let rows = fx.dirtyRows()
        XCTAssertTrue(rows.contains("SessionV2|\(s.id)|delete"), "\(rows)")
        XCTAssertTrue(rows.contains("MessageV2|dm1|delete"), "\(rows)")
        XCTAssertTrue(rows.contains("CompactMarkerV2|dc1|delete"), "\(rows)")

        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNotNil(tomb)
        let olderIsResurrection = await store.isResurrectionOfDeleted(s.id, remoteUpdatedAt: Date(timeIntervalSinceNow: -3600))
        XCTAssertTrue(olderIsResurrection, "a remote copy older than the delete is refused")
        let exists = await store.sessionExists(id: s.id)
        XCTAssertFalse(exists)
    }

    /// R-C3: the local-only delete records no tombstone and queues no
    /// session-level delete, but still queues per-row deletes for its
    /// messages and markers (the repository delete routines always do).
    /// Pinned as current behaviour until the sync owner decides otherwise.
    func testDeleteSessionLocalOnlyRecordsNoTombstoneButStillQueuesRowDeletes() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "a", at: 1, id: "lm1"))
        await store.insertCompactMarker(F.marker(s.id, id: "lc1", createdAt: 2))
        let media = fx.mediaRoot.appendingPathComponent("\(s.id)/attachments/a.png")
        try FileManager.default.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: media)
        fx.exec("DELETE FROM sync_dirty_records")

        await store.deleteSessionLocalOnly(s.id)
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|lc1|delete", "MessageV2|lm1|delete"])
        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNil(tomb)
        let exists = await store.sessionExists(id: s.id)
        XCTAssertFalse(exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.deletingLastPathComponent().path),
                       "the session media directory is removed")
    }

    // MARK: - Folders

    func testDissolveFolderKeepsTheMembersAndQueuesSessionThenFolderDelete() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let a = await store.createSession(modelId: "m")
        let b = await store.createSession(modelId: "m")
        let folder = await store.createFolder(name: "Trip")
        await store.setFolder(folder.id, forSessions: [a.id, b.id])
        fx.exec("DELETE FROM sync_dirty_records")

        let members = await store.dissolveFolder(folder.id)
        XCTAssertEqual(Set(members), [a.id, b.id])
        let sa = await store.getSession(a.id)
        let sb = await store.getSession(b.id)
        XCTAssertNotNil(sa)
        XCTAssertNotNil(sb)
        XCTAssertNil(sa?.folderId)
        XCTAssertNil(sb?.folderId)
        let folders = await store.listFolders()
        XCTAssertFalse(folders.contains { $0.id == folder.id })
        XCTAssertEqual(fx.dirtyRows(), [
            "FolderV2|\(folder.id)|delete",
            "SessionV2|\(a.id)|upsert",
            "SessionV2|\(b.id)|upsert",
        ].sorted())
    }

    func testCreateFolderDefaultsToManualAndSetFolderIfUnfiledWritesOnce() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let f1 = await store.createFolder(name: "One")
        let f2 = await store.createFolder(name: "Two")
        XCTAssertEqual(f1.origin, "manual")
        fx.exec("DELETE FROM sync_dirty_records")

        let wrote = await store.setFolderIfUnfiled(f1.id, forSession: s.id)
        XCTAssertTrue(wrote)
        XCTAssertEqual(fx.dirtyRows(), ["SessionV2|\(s.id)|upsert"])
        fx.exec("DELETE FROM sync_dirty_records")

        let wroteAgain = await store.setFolderIfUnfiled(f2.id, forSession: s.id)
        XCTAssertFalse(wroteAgain)
        XCTAssertEqual(fx.dirtyRows(), [], "no write, nothing marked")
        let stored = await store.getSession(s.id)
        XCTAssertEqual(stored?.folderId, f1.id)
    }

    func testPinTogglesReturnTheNewStateAndMarkDirty() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let f = await store.createFolder(name: "P")
        fx.exec("DELETE FROM sync_dirty_records")

        let pinned = await store.toggleSessionPin(s.id)
        let unpinned = await store.toggleSessionPin(s.id)
        XCTAssertTrue(pinned)
        XCTAssertFalse(unpinned)
        let folderPinned = await store.toggleFolderPin(f.id)
        XCTAssertTrue(folderPinned)
        XCTAssertEqual(fx.dirtyRows(), ["FolderV2|\(f.id)|upsert", "SessionV2|\(s.id)|upsert"])
    }

    // MARK: - Compact markers

    func testDeleteCompactMarkerQueuesADeleteButTheLocalVariantDoesNot() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "mk1", createdAt: 1))
        await store.insertCompactMarker(F.marker(s.id, id: "mk2", createdAt: 2))
        fx.exec("DELETE FROM sync_dirty_records")

        let removed = await store.deleteCompactMarker(id: "mk1")
        XCTAssertTrue(removed)
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|mk1|delete"])
        fx.exec("DELETE FROM sync_dirty_records")

        let removedLocal = await store.deleteLocalCompactMarker(id: "mk2")
        XCTAssertTrue(removedLocal)
        XCTAssertEqual(fx.dirtyRows(), [])
        let missing = await store.deleteCompactMarker(id: "nope")
        XCTAssertFalse(missing)
        let remaining = await store.compactMarkers(sessionId: s.id)
        XCTAssertEqual(remaining.count, 0)
    }

    // MARK: - webapp_shortcuts

    func testSaveWebAppShortcutWritesEveryColumnAndNeverSyncs() async throws {
        await fx.enableDirtyTracking()
        fx.exec("DELETE FROM sync_dirty_records")
        let created = Date(timeIntervalSince1970: 1_700_000_000.5)
        await fx.store.saveWebAppShortcut(WebAppShortcut(
            id: "sc1", htmlPath: "apps/game.html", pathScope: .sessionWorkspace, scopeContext: "S1",
            title: "Game", iconRef: .preset("star"), iconCachePath: nil, createdAt: created,
            sourceSessionId: "S1"))
        XCTAssertEqual(fx.rows("""
            SELECT id, html_path, path_scope, scope_context, title, icon_ref, icon_cache_path,
                   CAST(created_at AS TEXT), source_session_id FROM webapp_shortcuts
            """), [["sc1", "apps/game.html", "session_workspace", "S1", "Game", "preset:star", nil,
                    "1700000000.5", "S1"]])

        // Insert-or-replace by id.
        await fx.store.saveWebAppShortcut(WebAppShortcut(
            id: "sc1", htmlPath: "b.html", pathScope: .shared, title: "B", iconRef: .htmlExtracted,
            iconCachePath: "Library/WebAppIconCache/sc1.png", createdAt: created))
        XCTAssertEqual(fx.rows("SELECT path_scope, scope_context, icon_ref, icon_cache_path, source_session_id FROM webapp_shortcuts"),
                       [["shared", nil, "html", "Library/WebAppIconCache/sc1.png", nil]])
        XCTAssertEqual(fx.dirtyRows(), [])
    }

    // MARK: - Reboot guard

    /// C.12 21 needs an injectable "unusable" connection on the shared store;
    /// the test initializer never arms the guard. What is observable here:
    /// `reopenIfDegraded` on a healthy store changes nothing.
    func testReopenIfDegradedIsANoOpOnAHealthyStore() async throws {
        let s = await fx.store.createSession(modelId: "m", title: "keep")
        await fx.store.reopenIfDegraded()
        let sessions = await fx.store.listSessions()
        XCTAssertEqual(sessions.map(\.id), [s.id])
    }
}
