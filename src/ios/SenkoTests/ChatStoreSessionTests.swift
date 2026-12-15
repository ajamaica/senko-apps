import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's session rows: CRUD, list ordering,
/// list previews, the list cache, deletion, media files and the memory flag.
final class ChatStoreSessionTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    // MARK: CRUD

    func testCreateAndGetRoundTrip() async throws {
        let store = fx.store
        let created = await store.createSession(modelId: "model-a", title: "Hello", source: "shortcut")
        let fetchedGot = await store.getSession(created.id)
        let got = try XCTUnwrap(fetchedGot)
        XCTAssertEqual(got.id, created.id)
        XCTAssertEqual(got.title, "Hello")
        XCTAssertEqual(got.modelId, "model-a")
        XCTAssertEqual(got.source, "shortcut")
        XCTAssertNil(got.category)
        XCTAssertNil(got.pinnedAt)
        XCTAssertNil(got.folderId)
        XCTAssertNil(got.lastMessage)
        XCTAssertEqual(got.createdAt.timeIntervalSince1970, created.createdAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(got.updatedAt.timeIntervalSince1970, created.updatedAt.timeIntervalSince1970, accuracy: 0.001)

        let untitled = await store.createSession(modelId: "model-b")
        let untitledRow = await store.getSession(untitled.id)
        XCTAssertNil(untitledRow?.title)
        XCTAssertNil(untitledRow?.source)

        let exists = await store.sessionExists(id: created.id)
        let missingExists = await store.sessionExists(id: "missing")
        let missing = await store.getSession("missing")
        let count = await store.sessionCount()
        XCTAssertTrue(exists)
        XCTAssertFalse(missingExists)
        XCTAssertNil(missing)
        XCTAssertEqual(count, 2)
    }

    func testUpdateTitleKeepsCategoryWhenNilAndBumpsUpdatedAt() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        fx.exec("UPDATE sessions SET updated_at = 1000 WHERE id = '\(s.id)'")

        await store.updateSessionTitle(s.id, title: "First", category: "work")
        let fetchedRow = await store.getSession(s.id)
        var row = try XCTUnwrap(fetchedRow)
        XCTAssertEqual(row.title, "First")
        XCTAssertEqual(row.category, "work")
        XCTAssertGreaterThan(row.updatedAt.timeIntervalSince1970, 1000)

        await store.updateSessionTitle(s.id, title: "Second")
        let fetchedRow2 = await store.getSession(s.id)
        row = try XCTUnwrap(fetchedRow2)
        XCTAssertEqual(row.title, "Second")
        XCTAssertEqual(row.category, "work", "nil category is COALESCEd to the stored one")
    }

    func testUpdateModelIdDoesNotTouchUpdatedAt() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "old")
        fx.exec("UPDATE sessions SET updated_at = 1000 WHERE id = '\(s.id)'")
        await store.updateSessionModelId(s.id, modelId: "new")
        let fetchedRow = await store.getSession(s.id)
        let row = try XCTUnwrap(fetchedRow)
        XCTAssertEqual(row.modelId, "new")
        XCTAssertEqual(row.updatedAt.timeIntervalSince1970, 1000)
    }

    // MARK: List ordering

    func testListOrdersByUpdatedAtDescendingAndIgnoresPins() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m", title: "a")
        let b = await store.createSession(modelId: "m", title: "b")
        let c = await store.createSession(modelId: "m", title: "c")
        fx.exec("""
            UPDATE sessions SET updated_at = 300 WHERE id = '\(a.id)';
            UPDATE sessions SET updated_at = 100 WHERE id = '\(b.id)';
            UPDATE sessions SET updated_at = 200 WHERE id = '\(c.id)';
            """)
        await store.invalidateSessionListCache()
        var ids = await store.listSessions().map(\.id)
        XCTAssertEqual(ids, [a.id, c.id, b.id])

        let pinned = await store.toggleSessionPin(b.id)
        XCTAssertTrue(pinned)
        let list = await store.listSessions()
        XCTAssertEqual(list.map(\.id), [a.id, c.id, b.id], "pinning is a UI sort; SQL order is updated_at only")
        XCTAssertNotNil(list.last?.pinnedAt)
        let bRow = await store.getSession(b.id)
        XCTAssertEqual(bRow?.updatedAt.timeIntervalSince1970, 100, "pinning does not bump updated_at")

        let unpinned = await store.toggleSessionPin(b.id)
        XCTAssertFalse(unpinned)
        let bAfter = await store.getSession(b.id)
        XCTAssertNil(bAfter?.pinnedAt)

        // A new message moves its session to the top.
        await store.appendMessage(F.text(b.id, .user, "bump"))
        ids = await store.listSessions().map(\.id)
        XCTAssertEqual(ids.first, b.id)
        let bumped = await store.getSession(b.id)
        XCTAssertGreaterThan(bumped?.updatedAt.timeIntervalSince1970 ?? 0, 300)
    }

    func testListCarriesSyncAndFolderColumns() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m", title: "t", source: "widget")
        fx.exec("""
            UPDATE sessions SET last_synced_at = 1234, remote_origin_device_id = 'dev-1',
                category = 'cat', folder_id = 'folder-x' WHERE id = '\(s.id)'
            """)
        await store.invalidateSessionListCache()
        let fetchedRow = await store.listSessions().first
        let row = try XCTUnwrap(fetchedRow)
        XCTAssertEqual(row.source, "widget")
        XCTAssertEqual(row.category, "cat")
        XCTAssertEqual(row.lastSyncedAt?.timeIntervalSince1970, 1234)
        XCTAssertEqual(row.remoteDeviceId, "dev-1")
        XCTAssertEqual(row.folderId, "folder-x")
    }

    // MARK: List previews

    func testPreviewPolicy() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        func preview() async -> String? {
            await store.listSessions().first { $0.id == s.id }?.lastMessage
        }

        var p = await preview()
        XCTAssertNil(p)
        await store.appendMessage(F.text(s.id, .user, "hi there", at: 1))
        p = await preview()
        XCTAssertEqual(p, "hi there")
        await store.appendMessage(F.text(s.id, .assistant, "hello back", at: 2))
        p = await preview()
        XCTAssertEqual(p, "hello back")
        // A newer user prompt wins over the older assistant reply.
        await store.appendMessage(F.text(s.id, .user, "next question", at: 3))
        p = await preview()
        XCTAssertEqual(p, "next question")
        // Markdown is shown as plain text: no heading marks, bold marks or addresses.
        await store.appendMessage(F.text(s.id, .assistant, "## Your news roundup — Tuesday\n*As of 6 pm*, see **[Feeds](senko://files/feeds.opml)**", at: 3.2))
        p = await preview()
        XCTAssertEqual(p, "Your news roundup — Tuesday As of 6 pm, see Feeds")
        await store.appendMessage(F.text(s.id, .assistant, "![A fluffy orange tabby cat](senko://workspace/cat.png)", at: 3.4))
        p = await preview()
        XCTAssertEqual(p, "A fluffy orange tabby cat")
        await store.appendMessage(F.text(s.id, .assistant, "![](senko://workspace/cat.png)", at: 3.45))
        p = await preview()
        XCTAssertEqual(p, "[Image]")
        await store.appendMessage(F.text(s.id, .assistant, "```sh\nnpm test\n```\nRun this from the project root.", at: 3.5))
        p = await preview()
        XCTAssertEqual(p, "npm test Run this from the project root.")
        XCTAssertEqual(SessionRepository.plainPreview("```py\nresult = 2 ** 3\n```\n**Done**"), "result = 2 ** 3 Done")
        XCTAssertEqual(SessionRepository.plainPreview("![](https://example.com/cat(1).png)"), "[Image]")
        XCTAssertEqual(SessionRepository.plainPreview("See [the cat](https://example.com/cat(1).png) now"), "See the cat now")
        await store.appendMessage(F.text(s.id, .user, "next question", at: 3.6))
        p = await preview()
        XCTAssertEqual(p, "next question")
        // Tool-result-only user rows carry no text flag and never take over.
        await store.appendMessage(F.message(s.id, .user, [F.toolResult("output")], at: 4))
        p = await preview()
        XCTAssertEqual(p, "next question")
        // An assistant tool call is summarised.
        await store.appendMessage(F.message(s.id, .assistant, [F.toolUse("shell_execute", #"{"command":"ls -la"}"#)], at: 5))
        p = await preview()
        XCTAssertEqual(p, "$ ls -la")
        // Text followed by a tool call: the tool summary wins.
        await store.appendMessage(F.message(s.id, .assistant, [
            .text("Let me look"), F.toolUse("file_read", #"{"path":"/tmp/x.txt"}"#, id: "tu-2"),
        ], at: 6))
        p = await preview()
        XCTAssertEqual(p, "Reading /tmp/x.txt")
        // tool_title beats the per-tool summary; unknown tools fall back to the name.
        await store.appendMessage(F.message(s.id, .assistant, [F.toolUse("anything", #"{"tool_title":"Custom title"}"#, id: "tu-3")], at: 7))
        p = await preview()
        XCTAssertEqual(p, "Custom title")
        await store.appendMessage(F.message(s.id, .assistant, [F.toolUse("mystery_tool", "{}", id: "tu-4")], at: 8))
        p = await preview()
        XCTAssertEqual(p, "🔧 mystery_tool")
        // Plain text previews cap at 100 characters.
        await store.appendMessage(F.text(s.id, .assistant, String(repeating: "a", count: 150), at: 9))
        p = await preview()
        XCTAssertEqual(p, String(repeating: "a", count: 100))
    }

    func testPreviewForMediaAndAttachedFiles() async throws {
        let store = fx.store
        let media = await store.createSession(modelId: "m")
        let ref = MediaRef(id: "img", relativePath: "\(media.id)/attachments/img.png", mimeType: "image/png", originalFileName: nil)
        await store.appendMessage(F.message(media.id, .user, [.mediaRef(ref)], at: 1))
        // A media-only user row has no text flag, so it can't be the preview.
        var list = await store.listSessions()
        XCTAssertNil(list.first { $0.id == media.id }?.lastMessage)
        await store.appendMessage(F.message(media.id, .assistant, [.mediaRef(ref)], at: 2))
        list = await store.listSessions()
        XCTAssertNil(list.first { $0.id == media.id }?.lastMessage, "media-only assistant rows carry no flag either")
        await store.appendMessage(F.message(media.id, .assistant, [.mediaRef(ref), .text("   ")], at: 3))
        list = await store.listSessions()
        XCTAssertEqual(list.first { $0.id == media.id }?.lastMessage, "[Image]")

        let files = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(files.id, .user, "<user-attached-files>a.txt</user-attached-files>Summarise this", at: 1))
        list = await store.listSessions()
        XCTAssertEqual(list.first { $0.id == files.id }?.lastMessage, "Summarise this")
    }

    // MARK: List cache

    func testListCacheInvalidationRules() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m", title: "a")
        let watched = await store.createSession(modelId: "m", title: "watched")
        let folder = await store.createFolder(name: "F")
        await store.appendMessage(F.text(a.id, .user, "seed", at: 1))
        let fetchedSeedId = await store.loadMessages(sessionId: a.id).first?.id
        let seedId = try XCTUnwrap(fetchedSeedId)
        _ = await store.listSessions()

        var counter = 0
        /// Writes a sentinel title behind the cache's back, runs `action`, and
        /// reports whether the next listSessions() saw the sentinel.
        func invalidates(_ action: () async -> Void) async -> Bool {
            counter += 1
            let sentinel = "sentinel-\(counter)"
            fx.exec("UPDATE sessions SET title = '\(sentinel)' WHERE id = '\(watched.id)'")
            await action()
            let list = await store.listSessions()
            return list.first { $0.id == watched.id }?.title == sentinel
        }

        var result = await invalidates { }
        XCTAssertFalse(result, "no write → cached array")

        result = await invalidates { _ = await store.createSession(modelId: "m") }
        XCTAssertTrue(result, "createSession")
        result = await invalidates { await store.updateSessionTitle(a.id, title: "a2") }
        XCTAssertTrue(result, "updateSessionTitle")
        result = await invalidates { await store.updateSessionModelId(a.id, modelId: "m2") }
        XCTAssertTrue(result, "updateSessionModelId")
        result = await invalidates { _ = await store.toggleSessionPin(a.id) }
        XCTAssertTrue(result, "toggleSessionPin")
        result = await invalidates { await store.appendMessage(F.text(a.id, .user, "x", at: 2)) }
        XCTAssertTrue(result, "appendMessage")
        result = await invalidates { await store.appendMessages([]) }
        XCTAssertTrue(result, "appendMessages([]) invalidates before its empty guard")
        result = await invalidates { await store.updateMessageParts(messageId: seedId, parts: [.text("edited")]) }
        XCTAssertTrue(result, "updateMessageParts")
        result = await invalidates { await store.deleteMessagesAfter(sessionId: a.id, keepCount: 1) }
        XCTAssertTrue(result, "deleteMessagesAfter")
        result = await invalidates { await store.setFolder(folder.id, forSessions: [a.id]) }
        XCTAssertTrue(result, "setFolder")
        result = await invalidates { await store.setFolder(nil, forSessions: []) }
        XCTAssertFalse(result, "setFolder with no sessions returns before invalidating")
        result = await invalidates { _ = await store.setFolderIfUnfiled(folder.id, forSession: a.id) }
        XCTAssertTrue(result, "setFolderIfUnfiled invalidates even when nothing changes")
        result = await invalidates { _ = await store.toggleFolderPin(folder.id) }
        XCTAssertTrue(result, "toggleFolderPin")
        result = await invalidates { _ = await store.repairSession(sessionId: a.id) }
        XCTAssertTrue(result, "repairSession")
        result = await invalidates { _ = await store.repairSessionIfNeeded(sessionId: a.id) }
        XCTAssertFalse(result, "repairSessionIfNeeded on a healthy session")

        // Writes that leave the cache alone.
        result = await invalidates { await store.setMemoryEnabled(sessionId: a.id, enabled: false) }
        XCTAssertFalse(result, "setMemoryEnabled")
        result = await invalidates { _ = await store.createFolder(name: "G") }
        XCTAssertFalse(result, "createFolder")
        result = await invalidates { await store.renameFolder(folder.id, name: "F2") }
        XCTAssertFalse(result, "renameFolder")
        result = await invalidates { _ = await store.updateMessageErrorInfo(messageId: seedId, errorInfo: "boom") }
        XCTAssertFalse(result, "updateMessageErrorInfo")
        result = await invalidates { await store.insertCompactMarker(F.marker(a.id, createdAt: 5)) }
        XCTAssertFalse(result, "insertCompactMarker")
        result = await invalidates { _ = await store.saveMedia(data: Data([1]), mimeType: "image/png", sessionId: a.id) }
        XCTAssertFalse(result, "saveMedia")

        result = await invalidates { _ = await store.dissolveFolder(folder.id) }
        XCTAssertTrue(result, "dissolveFolder")
        result = await invalidates { await store.applyRemoteFolderDeletion(id: "gone") }
        XCTAssertTrue(result, "applyRemoteFolderDeletion")
        result = await invalidates { await store.deleteMessages(sessionId: a.id) }
        XCTAssertTrue(result, "deleteMessages")
        result = await invalidates { await store.deleteSessionLocalOnly(a.id) }
        XCTAssertTrue(result, "deleteSessionLocalOnly")
        let b = await store.createSession(modelId: "m")
        result = await invalidates { await store.deleteSession(b.id) }
        XCTAssertTrue(result, "deleteSession")
    }

    func testCachedListIsReturnedUntilInvalidated() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m", title: "before")
        _ = await store.listSessions()
        fx.exec("UPDATE sessions SET title = 'after' WHERE id = '\(s.id)'")
        var list = await store.listSessions()
        XCTAssertEqual(list.first?.title, "before")
        await store.invalidateSessionListCache()
        list = await store.listSessions()
        XCTAssertEqual(list.first?.title, "after")
    }

    // MARK: Deletion

    func testDeleteSessionRemovesRowsAndMediaAndLeavesTombstone() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let keep = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "one", at: 1), F.text(s.id, .assistant, "two", at: 2)])
        await store.appendMessage(F.text(keep.id, .user, "kept", at: 1))
        await store.insertCompactMarker(F.marker(s.id, createdAt: 3))
        let saved = await store.saveMedia(data: Data("png".utf8), mimeType: "image/png", sessionId: s.id)
        let ref = try XCTUnwrap(saved)
        let mediaFile = fx.mediaRoot.appendingPathComponent(ref.relativePath)
        let workspace = fx.mediaRoot.appendingPathComponent("\(s.id)/workspace/notes.txt")
        try FileManager.default.createDirectory(at: workspace.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("w".utf8).write(to: workspace)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mediaFile.path))

        await store.deleteSession(s.id)

        let exists = await store.sessionExists(id: s.id)
        let messages = await store.loadMessages(sessionId: s.id)
        let markers = await store.compactMarkers(sessionId: s.id)
        let tombstone = await store.deletedSessionTombstone(s.id)
        let kept = await store.loadMessages(sessionId: keep.id)
        let list = await store.listSessions()
        XCTAssertFalse(exists)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertTrue(markers.isEmpty)
        XCTAssertNotNil(tombstone)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(list.map(\.id), [keep.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: mediaFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.path),
                      "only browser/attachments/images are removed with the session")
    }

    func testDeleteSessionLocalOnlyLeavesNoTombstone() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "one", at: 1))
        await store.deleteSessionLocalOnly(s.id)
        let exists = await store.sessionExists(id: s.id)
        let tombstone = await store.deletedSessionTombstone(s.id)
        let count = await store.messageCount(sessionId: s.id)
        XCTAssertFalse(exists)
        XCTAssertNil(tombstone)
        XCTAssertEqual(count, 0)
    }

    func testDeleteSessionQueuesCloudDeletesWhenSyncIsOn() async throws {
        try XCTSkipUnless(UploadPolicy.allowsRecordType("Session") && UploadPolicy.allowsRecordType("Message"))
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "one", at: 1, id: "msg-1"))
        fx.exec("DELETE FROM sync_dirty_records")
        await store.deleteSession(s.id)
        let rows = fx.dirtyRows()
        XCTAssertTrue(rows.contains("SessionV2|\(s.id)|delete"), "\(rows)")
        XCTAssertTrue(rows.contains("MessageV2|msg-1|delete"), "\(rows)")
    }

    // MARK: Media

    func testSaveMediaWritesUnderSessionDirectoryAndResolves() async throws {
        let store = fx.store
        let data = Data("bytes".utf8)
        let saved = await store.saveMedia(data: data, mimeType: "image/png", sessionId: "sid", originalFileName: "a.png")
        let ref = try XCTUnwrap(saved)
        XCTAssertEqual(ref.relativePath, "sid/attachments/\(ref.id).png")
        XCTAssertEqual(ref.mimeType, "image/png")
        XCTAssertEqual(ref.originalFileName, "a.png")
        let url = fx.mediaRoot.appendingPathComponent(ref.relativePath)
        XCTAssertEqual(try Data(contentsOf: url), data)
        // mediaFileURLResolver() returns a non-Sendable closure, which this Swift 6
        // target cannot take out of the actor; it resolves against senkoBaseURL.
        let resolved = await store.senkoBaseURL.appendingPathComponent(ref.relativePath)
        XCTAssertEqual(resolved.standardizedFileURL.path, url.standardizedFileURL.path)

        let savedBrowser = await store.saveMedia(data: data, mimeType: "application/x-unknown", sessionId: "sid",
                                                 subdir: "browser", linuxPath: "/root/x")
        let browser = try XCTUnwrap(savedBrowser)
        XCTAssertEqual(browser.relativePath, "sid/browser/\(browser.id).bin")
        XCTAssertEqual(browser.linuxPath, "/root/x")

        await store.deleteSessionMedia("sid")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.mediaRoot.appendingPathComponent("sid/browser").path))
    }

    func testFileExtensionTable() {
        let table: [(String, String)] = [
            ("image/jpeg", "jpg"), ("IMAGE/PNG", "png"), ("image/gif", "gif"), ("image/webp", "webp"),
            ("application/pdf", "pdf"), ("text/plain", "txt"), ("text/html", "html"),
            ("application/json", "json"), ("video/mp4", "bin"),
        ]
        for (mime, ext) in table {
            XCTAssertEqual(ChatStore.fileExtension(for: mime), ext, mime)
        }
    }

    // MARK: Memory flag

    func testMemoryFlagFollowsGlobalDefaultAtCreation() async throws {
        let snapshot = DefaultsKeySnapshot("memory.global.enabled")
        defer { snapshot.restore() }
        let store = fx.store

        UserDefaults.standard.removeObject(forKey: "memory.global.enabled")
        let unset = await store.createSession(modelId: "m")
        var enabled = await store.getMemoryEnabled(sessionId: unset.id)
        XCTAssertTrue(enabled)
        enabled = await store.getMemoryEnabled(sessionId: "no-row")
        XCTAssertTrue(enabled, "no row and no global key → true")

        UserDefaults.standard.set(false, forKey: "memory.global.enabled")
        let off = await store.createSession(modelId: "m")
        enabled = await store.getMemoryEnabled(sessionId: off.id)
        XCTAssertFalse(enabled)
        enabled = await store.getMemoryEnabled(sessionId: "no-row")
        XCTAssertFalse(enabled, "no row → global default")
        enabled = await store.getMemoryEnabled(sessionId: unset.id)
        XCTAssertTrue(enabled, "existing rows keep their stored value")

        UserDefaults.standard.set(true, forKey: "memory.global.enabled")
        enabled = await store.getMemoryEnabled(sessionId: off.id)
        XCTAssertFalse(enabled)
    }

    func testSetMemoryEnabledAndSessionExtras() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.setMemoryEnabled(sessionId: s.id, enabled: false)
        var enabled = await store.getMemoryEnabled(sessionId: s.id)
        var extras = await store.getSessionExtras(s.id)
        XCTAssertFalse(enabled)
        XCTAssertFalse(extras.memoryEnabled)
        XCTAssertNil(extras.modelBinding)

        await store.setMemoryEnabled(sessionId: s.id, enabled: true)
        fx.exec("UPDATE sessions SET model_binding = 'bound' WHERE id = '\(s.id)'")
        enabled = await store.getMemoryEnabled(sessionId: s.id)
        extras = await store.getSessionExtras(s.id)
        XCTAssertTrue(enabled)
        XCTAssertTrue(extras.memoryEnabled)
        XCTAssertEqual(extras.modelBinding, "bound")

        let missing = await store.getSessionExtras("missing")
        XCTAssertTrue(missing.memoryEnabled)
        XCTAssertNil(missing.modelBinding)
    }
}
