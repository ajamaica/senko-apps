import XCTest
@testable import Senko

/// Characterisation tests for the sync ledger: `sync_dirty_records`,
/// `sync_pushed_records`, the deferred-send flag and the session-file scan.
final class SyncDirtyLedgerTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!
    private var policy: UploadPolicyOverride!

    override func setUp() async throws {
        policy = UploadPolicyOverride()
        fx = ChatStoreFixture()
        await fx.enableDirtyTracking()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
        policy.restore()
    }

    private func clearLedger() {
        fx.exec("DELETE FROM sync_dirty_records")
    }

    private func dirtyDetail() -> [String] {
        fx.rows("SELECT record_type, record_id, zone_name, operation, priority FROM sync_dirty_records ORDER BY record_type, record_id")
            .map { $0.map { $0 ?? "NULL" }.joined(separator: "|") }
    }

    // MARK: markDirty

    func testMarkDirtyMapsEveryLegacyTypeToItsV2Name() async throws {
        let store = fx.store
        let table: [(String, String)] = [
            ("Session", "SessionV2"), ("Message", "MessageV2"), ("CompactMarker", "CompactMarkerV2"),
            ("SessionFile", "SessionFileV2"), ("Skill", "SkillV2"), ("ProviderConfig", "ProviderConfigV2"),
            ("EnvVar", "EnvVarV2"), ("SyncDevice", "SyncDeviceV2"), ("Soul", "SoulV2"),
            ("Folder", "FolderV2"), ("MCPServers", "MCPServersV2"),
            ("EnvVarItem", "EnvVarItem"), ("MemoryDailyV2", "MemoryDailyV2"),
            ("MemoryGlobalV2", "MemoryGlobalV2"), ("SyncDeviceV2", "SyncDeviceV2"),
            ("ProviderInstanceV3", "ProviderInstanceV3"),
        ]
        for (legacy, _) in table {
            await store.markDirty(recordType: legacy, recordId: "id-\(legacy)")
        }
        let got = Set(fx.rows("SELECT record_type, record_id FROM sync_dirty_records").map { "\($0[0]!)|\($0[1]!)" })
        let want = Set(table.map { "\($0.1)|id-\($0.0)" })
        XCTAssertEqual(got, want)
        XCTAssertEqual(fx.scalar("SELECT COUNT(DISTINCT zone_name) FROM sync_dirty_records"), "1")
        XCTAssertEqual(fx.scalar("SELECT zone_name FROM sync_dirty_records LIMIT 1"), "test-zone")
    }

    func testMarkDirtyStoresOperationPriorityAndReplacesOnRemark() async throws {
        let store = fx.store
        let before = Date().timeIntervalSince1970
        await store.markDirty(recordType: "Session", recordId: "s1", priority: 1)
        XCTAssertEqual(dirtyDetail(), ["SessionV2|s1|test-zone|upsert|1"])
        let createdAt = Double(fx.scalar("SELECT created_at FROM sync_dirty_records") ?? "0") ?? 0
        XCTAssertGreaterThanOrEqual(createdAt, before)

        await store.markDirty(recordType: "Session", recordId: "s1", operation: "delete")
        XCTAssertEqual(dirtyDetail(), ["SessionV2|s1|test-zone|delete|0"], "INSERT OR REPLACE on (type, id)")
    }

    func testMarkDirtySkipsWithoutZoneManagedSkillsAndDisabledCategories() async throws {
        // No zone: nothing is written.
        let bare = ChatStoreFixture()
        await bare.store.reloadDatabase()
        await bare.store.setSyncSendDeferred(true)
        await bare.store.markDirty(recordType: "Session", recordId: "s")
        XCTAssertEqual(bare.dirtyRows(), [])
        await bare.tearDown()

        let store = fx.store
        await store.markDirty(recordType: "Skill", recordId: "typesafe-ai")
        await store.markDirty(recordType: "Skill", recordId: "user-skill")
        XCTAssertEqual(fx.dirtyRows(), ["SkillV2|user-skill|upsert"], "Senko-managed skills never sync")

        clearLedger()
        UploadPolicy.setEnabled(.chatSessions, false)
        await store.markDirty(recordType: "Session", recordId: "s")
        await store.markDirty(recordType: "SessionV2", recordId: "s2")
        await store.markDirty(recordType: "Folder", recordId: "f")
        await store.markDirty(recordType: "SyncDevice", recordId: "dev")
        await store.markDirty(recordType: "SessionFile", recordId: "s:workspace/a")
        XCTAssertEqual(fx.dirtyRows(), ["SessionFileV2|s:workspace/a|upsert", "SyncDeviceV2|dev|upsert"])
    }

    func testDeleteOfGuardedTypesLeavesRecordTombstone() async throws {
        let store = fx.store
        let guarded = ["Skill", "EnvVarItem", "CompactMarker", "MCPServerItem", "Folder",
                       "ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3",
                       "ProviderThinkingRuleV3"]
        for type in guarded {
            await store.markDirty(recordType: type, recordId: "x-\(type)", operation: "delete")
        }
        await store.markDirty(recordType: "Session", recordId: "x-Session", operation: "delete")
        await store.markDirty(recordType: "Message", recordId: "x-Message", operation: "delete")
        await store.markDirty(recordType: "Folder", recordId: "upserted")

        let tombstones = Set(fx.rows("SELECT record_type, record_id FROM deleted_record_tombstones").map { "\($0[0]!)|\($0[1]!)" })
        XCTAssertEqual(tombstones, Set(guarded.map { "\($0)|x-\($0)" }), "keyed by the caller's type name")
        let sessionTombstone = await store.deletedSessionTombstone("x-Session")
        XCTAssertNil(sessionTombstone, "session tombstones come from deleteSession, not markDirty")

        // Disabled category: neither the row nor the tombstone is written.
        UploadPolicy.setEnabled(.skills, false)
        await store.markDirty(recordType: "Skill", recordId: "off", operation: "delete")
        let off = await store.isRecentlyDeletedRecord(type: "Skill", id: "off", remoteUpdatedAt: .distantPast)
        XCTAssertFalse(off)
    }

    // MARK: Listing and counts

    func testLoadDirtyRecordsOrdersByPriorityThenParentTypeThenNewest() async throws {
        let store = fx.store
        let rows: [(String, String, Int, Double)] = [
            ("MessageV2", "m-old", 0, 10), ("MessageV2", "m-new", 0, 20),
            ("SessionV2", "s-old", 0, 5), ("SessionV2", "s-new", 0, 30),
            ("SkillV2", "k", 0, 40), ("Session", "legacy-s", 0, 1),
            ("Message", "legacy-m", 0, 50),
            ("SessionV2", "s-backlog", 1, 100), ("FolderV2", "f-backlog", 1, 200),
            ("MessageV2", "m-backlog", 1, 300), ("UnknownType", "u", 0, 60),
        ]
        for (type, id, priority, at) in rows {
            fx.exec("INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) VALUES ('\(type)', '\(id)', 'z', 'upsert', \(priority), \(at))")
        }
        let all = await store.loadDirtyRecords().map(\.recordId)
        XCTAssertEqual(all, ["s-new", "s-old", "legacy-s", "legacy-m", "m-new", "m-old", "u", "k",
                             "s-backlog", "m-backlog", "f-backlog"])

        let v2 = await store.loadDirtyRecords(v2Only: true)
        XCTAssertEqual(v2.map(\.recordId), ["s-new", "s-old", "m-new", "m-old", "k",
                                            "s-backlog", "m-backlog", "f-backlog"])
        XCTAssertEqual(v2.first?.recordType, "SessionV2")
        XCTAssertEqual(v2.first?.zoneName, "z")
        XCTAssertEqual(v2.first?.operation, "upsert")
    }

    func testLoadDirtyRecordsCapsAtOneHundred() async throws {
        fx.exec((0..<130).map { "INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) VALUES ('MessageV2', 'm\($0)', 'z', 'upsert', 0, \($0));" }.joined())
        let page = await fx.store.loadDirtyRecords()
        XCTAssertEqual(page.count, 100)
        XCTAssertEqual(page.first?.recordId, "m129")
    }

    func testDisabledParentsCannotFillTheSendPageAndStarveEnabledRows() async throws {
        // These parents sort before every enabled category, even when newer
        // provider/device rows exist. More than one page reproduces starvation.
        fx.exec((0..<130).map { "INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) VALUES ('SessionV2', 'held\($0)', 'z', 'upsert', 0, \($0));" }.joined())
        await fx.store.markDirty(recordType: "ProviderInstanceV3", recordId: "provider")
        await fx.store.markDirty(recordType: "MCPServerItem", recordId: "service", operation: "delete")
        await fx.store.markDirty(recordType: "SyncDevice", recordId: "device", priority: 1)
        UploadPolicy.setEnabled(.chatSessions, false)

        let enabled = await fx.store.loadDirtyRecords(v2Only: true)
        XCTAssertEqual(Set(enabled.map(\.recordId)), ["provider", "service", "device"])
        XCTAssertEqual(enabled.first { $0.recordId == "service" }?.operation, "delete")
        XCTAssertEqual(enabled.last?.recordId, "device", "enabled user work still precedes backlog")
        let total = await fx.store.countDirtyRecords().total
        XCTAssertEqual(total, 133, "selection must not drop disabled rows")
        let unfiltered = await fx.store.loadDirtyRecords()
        XCTAssertEqual(unfiltered.count, 100, "unfiltered diagnostics retain their existing page semantics")
        XCTAssertTrue(unfiltered.allSatisfy { $0.recordType == "SessionV2" })

        UploadPolicy.setEnabled(.chatSessions, true)
        let resumed = await fx.store.loadDirtyRecords(v2Only: true)
        XCTAssertEqual(resumed.count, 100)
        XCTAssertEqual(resumed.first?.recordId, "held129", "re-enabling restores parent-first/newest-first order")
    }

    func testDrainCountsExcludeDisabledCategoriesAndRestoreThemOnReenable() async throws {
        for type in SyncRecordTypes.uploadable {
            await fx.store.markDirty(recordType: type, recordId: "new", priority: 0)
            await fx.store.markDirty(recordType: type, recordId: "backlog", operation: "delete", priority: 2)
        }
        for category in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(category, false) }
        let devices = await fx.store.countDirtyV2ByPriority()
        XCTAssertEqual(devices.newCount, 1, "device records are always enabled")
        XCTAssertEqual(devices.migrationCount, 1)
        await fx.store.clearDirtyRecord(recordName: "SyncDeviceV2:new")
        await fx.store.clearDirtyRecord(recordName: "SyncDeviceV2:backlog")
        let drained = await fx.store.countDirtyV2ByPriority()
        XCTAssertEqual(drained.newCount + drained.migrationCount, 0)
        let retained = await fx.store.countDirtyRecords().total
        XCTAssertEqual(retained, (SyncRecordTypes.uploadable.count - 1) * 2)

        for category in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(category, true) }
        let resumed = await fx.store.countDirtyV2ByPriority()
        XCTAssertEqual(resumed.newCount, SyncRecordTypes.uploadable.count - 1)
        XCTAssertEqual(resumed.migrationCount, SyncRecordTypes.uploadable.count - 1)
    }

    func testV2WhitelistCoversEverySyncedType() async throws {
        let whitelisted = ["SessionV2", "MessageV2", "CompactMarkerV2", "SessionFileV2", "FolderV2",
                           "SkillV2", "ProviderConfigV2", "EnvVarV2", "EnvVarItem", "SyncDeviceV2", "SoulV2",
                           "MemoryGlobalV2", "MemoryDailyV2", "ProviderInstanceV3", "ProviderModelEntryV3",
                           "ProviderModelGroupV3", "ProviderThinkingRuleV3", "MCPServersV2", "MCPServerItem"]
        for type in whitelisted + ["Session", "Bogus"] {
            fx.exec("INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation) VALUES ('\(type)', 'id', 'z', 'upsert')")
        }
        let v2 = await fx.store.loadDirtyRecords(v2Only: true)
        XCTAssertEqual(Set(v2.map(\.recordType)), Set(whitelisted))
    }

    func testCountsByTypeAndByPriority() async throws {
        let store = fx.store
        await store.markDirty(recordType: "Session", recordId: "a")
        await store.markDirty(recordType: "Session", recordId: "b", priority: 1)
        await store.markDirty(recordType: "Message", recordId: "c", priority: 1)
        await store.markDirty(recordType: "Message", recordId: "d", priority: 2)
        fx.exec("INSERT INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority) VALUES ('Session', 'v1', 'z', 'upsert', 0)")

        let counts = await store.countDirtyRecords()
        XCTAssertEqual(counts.total, 5)
        XCTAssertEqual(counts.byType, ["SessionV2": 2, "MessageV2": 2, "Session": 1])

        let split = await store.countDirtyV2ByPriority()
        XCTAssertEqual(split.newCount, 1, "the v1 row is outside the whitelist")
        XCTAssertEqual(split.migrationCount, 3, "every non-zero priority counts as migration")

        let empty = ChatStoreFixture()
        await empty.store.reloadDatabase()
        let none = await empty.store.countDirtyV2ByPriority()
        XCTAssertEqual(none.newCount, 0)
        XCTAssertEqual(none.migrationCount, 0)
        await empty.tearDown()
    }

    func testClearDirtyRecordParsesTypeColonId() async throws {
        let store = fx.store
        await store.markDirty(recordType: "SessionFile", recordId: "sid:workspace/a:b.txt")
        await store.markDirty(recordType: "Session", recordId: "s1")
        await store.clearDirtyRecord(recordName: "SessionFileV2:sid:workspace/a:b.txt")
        XCTAssertEqual(fx.dirtyRows(), ["SessionV2|s1|upsert"], "splits on the first colon only")

        await store.clearDirtyRecord(recordName: "SessionV2")
        await store.clearDirtyRecord(recordName: "SessionV2:")
        await store.clearDirtyRecord(recordName: ":s1")
        await store.clearDirtyRecord(recordName: "Session:s1")
        XCTAssertEqual(fx.dirtyRows(), ["SessionV2|s1|upsert"], "malformed or v1 names delete nothing")
    }

    func testClearMigrationBacklogDropsOnlyPriorityOne() async throws {
        let store = fx.store
        await store.markDirty(recordType: "Session", recordId: "user")
        await store.markDirty(recordType: "Session", recordId: "backlog", priority: 1)
        await store.markDirty(recordType: "Message", recordId: "backlog-m", priority: 1)
        await store.markDirty(recordType: "Message", recordId: "two", priority: 2)
        let dropped = await store.clearMigrationBacklog()
        XCTAssertEqual(dropped, 2)
        XCTAssertEqual(fx.dirtyRows(), ["MessageV2|two|upsert", "SessionV2|user|upsert"])
        let again = await store.clearMigrationBacklog()
        XCTAssertEqual(again, 0)
    }

    // MARK: Pushed ledger

    func testPushedLedgerIsIdempotentAndClearable() async throws {
        let store = fx.store
        await store.markRecordsPushed([])
        await store.markRecordsPushed(["SessionV2:a", "MessageV2:b", "SessionV2:a"])
        await store.markRecordsPushed(["MessageV2:b", "FolderV2:c"])
        var count = await store.countPushedRecords()
        XCTAssertEqual(count, 3)
        let removed = await store.clearAllPushedRecords()
        XCTAssertEqual(removed, 3)
        count = await store.countPushedRecords()
        XCTAssertEqual(count, 0)
    }

    func testRequeuePushedRecordsForUpload() async throws {
        let store = fx.store
        await store.markRecordsPushed(["SessionV2:s1", "MessageV2:m1", "MessageV2:pending",
                                       "SessionFileV2:s1:workspace/a.txt", "SkillV2:k",
                                       "Session:legacy", "Bogus:x", ":noType", "noColon"])
        await store.markDirty(recordType: "Message", recordId: "pending", operation: "delete")
        UploadPolicy.setEnabled(.skills, false)

        let before = Date().timeIntervalSince1970
        let queued = await store.requeuePushedRecordsForUpload()
        XCTAssertEqual(queued, 3)
        XCTAssertEqual(dirtyDetail(), [
            "MessageV2|m1|test-zone|upsert|1",
            "MessageV2|pending|test-zone|delete|0",
            "SessionFileV2|s1:workspace/a.txt|test-zone|upsert|1",
            "SessionV2|s1|test-zone|upsert|1",
        ])
        let stamp = Double(fx.scalar("SELECT created_at FROM sync_dirty_records WHERE record_id = 'm1'") ?? "0") ?? 0
        XCTAssertGreaterThanOrEqual(stamp, before)

        let again = await store.requeuePushedRecordsForUpload()
        XCTAssertEqual(again, 0, "rows already queued are left alone")
    }

    func testRequeueBeforeSyncInitializesOrWithEverythingDisabled() async throws {
        let bare = ChatStoreFixture()
        await bare.store.reloadDatabase()
        await bare.store.markRecordsPushed(["SessionV2:s1"])
        let none = await bare.store.requeuePushedRecordsForUpload()
        XCTAssertNil(none)
        await bare.tearDown()

        // Every category off still leaves SyncDeviceV2, which is always allowed.
        for category in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(category, false) }
        await fx.store.markRecordsPushed(["SessionV2:s1", "SyncDeviceV2:dev"])
        let queued = await fx.store.requeuePushedRecordsForUpload()
        XCTAssertEqual(queued, 1)
        XCTAssertEqual(fx.dirtyRows(), ["SyncDeviceV2|dev|upsert"])
    }

    // MARK: Deferred sends and the file scan

    func testDeferredFlagAndFlush() async throws {
        let store = fx.store
        var deferred = await store.syncSendDeferred
        XCTAssertTrue(deferred)
        await store.setSyncSendDeferred(false)
        deferred = await store.syncSendDeferred
        XCTAssertFalse(deferred)
        await store.setSyncSendDeferred(true)
        await store.flushPendingSyncDirty()
        deferred = await store.syncSendDeferred
        XCTAssertFalse(deferred, "flush always ends the deferral")
    }

    /// The flush scan reads the app's real Library/SenkoChat/senko/<sid>, not
    /// the store's base URL, so this test writes there under a fresh id.
    func testFlushScansTouchedSessionsFilesInTheRealLibrary() async throws {
        let store = fx.store
        let maxSize = DefaultsKeySnapshot(UploadPolicy.maxFileSizeKey)
        defer { maxSize.restore() }
        UploadPolicy.maxFileSizeBytes = 10

        let session = await store.createSession(modelId: "m")
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let dir = library.appendingPathComponent("SenkoChat/senko/\(session.id)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files: [(String, Int)] = [
            ("workspace/a.txt", 3), ("workspace/sub/b.txt", 4), ("workspace/node_modules/x.js", 1),
            ("workspace/.hidden", 1), ("workspace/big.bin", 11), ("offloads/o.json", 2),
            ("attachments/p.png", 2), ("browser/page.html", 2), ("images/skip.png", 2),
            ("workspace/.git/HEAD", 1),
        ]
        for (path, size) in files {
            let url = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 65, count: size).write(to: url)
        }
        await store.setSyncSendDeferred(true)
        await store.appendMessage(F.text(session.id, .user, "hi", id: "m1"))
        // A media file saved under the store's own base URL is a separate mark.
        clearLedger()

        await store.flushPendingSyncDirty()
        let fileRows = fx.dirtyRows().filter { $0.hasPrefix("SessionFileV2|") }
        XCTAssertEqual(fileRows, [
            "SessionFileV2|\(session.id):attachments/p.png|upsert",
            "SessionFileV2|\(session.id):browser/page.html|upsert",
            "SessionFileV2|\(session.id):offloads/o.json|upsert",
            "SessionFileV2|\(session.id):workspace/a.txt|upsert",
            "SessionFileV2|\(session.id):workspace/sub/b.txt|upsert",
        ])

        // The touched set is consumed by the flush.
        clearLedger()
        await store.flushPendingSyncDirty()
        XCTAssertEqual(fx.dirtyRows(), [])
    }

    func testForceSyncSessionMarksSessionChildrenAndFiles() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let other = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "a", at: 1, id: "m1"), F.text(s.id, .assistant, "b", at: 2, id: "m2")])
        await store.appendMessage(F.text(other.id, .user, "x", at: 1, id: "other"))
        await store.insertCompactMarker(F.marker(s.id, id: "c1", createdAt: 3))
        clearLedger()

        let marked = await store.forceSyncSession(s.id)
        XCTAssertEqual(marked, 4)
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|c1|upsert", "MessageV2|m1|upsert",
                                        "MessageV2|m2|upsert", "SessionV2|\(s.id)|upsert"])
        XCTAssertEqual(fx.scalar("SELECT MAX(priority) FROM sync_dirty_records"), "0")

        let bare = ChatStoreFixture()
        let none = await bare.store.forceSyncSession(s.id)
        XCTAssertEqual(none, 0)
        await bare.tearDown()
    }

    // MARK: Re-upload backlog

    func testMarkAllLocalForReuploadPhaseAAndOncePerInstall() async throws {
        let keys = ["cloudSync.v2.initialBacklogMarked", "cloudSync.v2.backlogScanCursorAt",
                    "cloudSync.v2.backlogScanCanceled", "cloudSync.v2.estimatedExtraSessionFiles"]
        let saved = keys.map(DefaultsKeySnapshot.init)
        defer { saved.forEach { $0.restore() } }
        UserDefaults.standard.set(false, forKey: keys[0])
        UserDefaults.standard.set(true, forKey: keys[2]) // keep Phase B from paginating

        let store = fx.store
        let a = await store.createSession(modelId: "m")
        let b = await store.createSession(modelId: "m")
        let empty = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(a.id, .user, "a", at: 1, id: "ma"))
        await store.appendMessage(F.text(b.id, .user, "b", at: 1, id: "mb"))
        await store.insertCompactMarker(F.marker(b.id, id: "cb", createdAt: 2))
        fx.exec("UPDATE sessions SET updated_at = 500 WHERE id = '\(a.id)'")
        fx.exec("UPDATE sessions SET updated_at = 900 WHERE id = '\(b.id)'")
        clearLedger()

        await store.markAllLocalForReupload()
        // A set: the two session ids are random UUIDs, so their sort order isn't fixed.
        XCTAssertEqual(Set(dirtyDetail()), [
            "CompactMarkerV2|cb|test-zone|upsert|1",
            "EnvVarV2|env-vars|test-zone|upsert|1",
            "MessageV2|ma|test-zone|upsert|1",
            "MessageV2|mb|test-zone|upsert|1",
            "ProviderConfigV2|provider-config|test-zone|upsert|1",
            "SessionV2|\(a.id)|test-zone|upsert|1",
            "SessionV2|\(b.id)|test-zone|upsert|1",
        ])
        XCTAssertFalse(fx.dirtyRows().contains { $0.contains(empty.id) }, "sessions without messages are not staged")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: keys[0]))
        XCTAssertEqual(UserDefaults.standard.double(forKey: keys[1]), 500, "cursor = oldest staged updated_at")

        clearLedger()
        await store.markAllLocalForReupload()
        XCTAssertEqual(fx.dirtyRows(), [], "second call is a no-op without force")

        await store.markAllLocalForReupload(force: true)
        XCTAssertEqual(fx.dirtyRows().count, 7)
    }

    func testMarkAllLocalForReuploadNeedsAZone() async throws {
        let saved = DefaultsKeySnapshot("cloudSync.v2.initialBacklogMarked")
        defer { saved.restore() }
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.initialBacklogMarked")
        let bare = ChatStoreFixture()
        await bare.store.reloadDatabase()
        await bare.store.markAllLocalForReupload(force: true)
        XCTAssertEqual(bare.dirtyRows(), [])
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "cloudSync.v2.initialBacklogMarked"))
        await bare.tearDown()
    }

    func testBacklogBaselineAndEligibleCounts() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m")
        _ = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(a.id, .user, "1", at: 1), F.text(a.id, .user, "2", at: 2)])
        await store.insertCompactMarker(F.marker(a.id, createdAt: 3))
        let baseline = await store.countBacklogBaseline()
        XCTAssertEqual(baseline.sessions, 1, "only sessions with messages")
        XCTAssertEqual(baseline.messages, 2)
        XCTAssertEqual(baseline.compactMarkers, 1)
        XCTAssertEqual(baseline.singletons, 2)
        let eligible = await store.countLocalV2Eligible()
        XCTAssertEqual(eligible, 2 + 2 + 1, "every session, message and marker row")
    }

    // MARK: Size estimates

    func testSessionSizeEstimate() async throws {
        let store = fx.store
        var size = await store.estimateSessionsSize()
        XCTAssertEqual(size, 0)
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "hello", at: 1), F.text(s.id, .user, "hi", at: 2)])
        let partsBytes = Int64(fx.scalar("SELECT SUM(LENGTH(parts_json)) FROM messages") ?? "0") ?? 0
        size = await store.estimateSessionsSize()
        XCTAssertEqual(size, 200 + partsBytes + 2 * 100)
        let providers = await store.estimateProvidersSize()
        let envVars = await store.estimateEnvVarsSize()
        let skills = await store.estimateSkillsSize()
        XCTAssertGreaterThanOrEqual(providers, 0)
        XCTAssertGreaterThanOrEqual(envVars, 0)
        XCTAssertGreaterThanOrEqual(skills, 0)
    }
}
