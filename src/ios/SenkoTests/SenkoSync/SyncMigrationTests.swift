import CloudKit
import Foundation
import XCTest
@testable import Senko

// MARK: - Fakes

actor FakeMigrationStore: MigrationStore {
    var pending = 0
    /// Pending rows after each poll; the last value repeats.
    var drainSequence: [Int] = []
    var sessions = 0
    var messages = 0
    var pushed = 0
    var backlog = 0
    var eligible = 0
    var marked = 0
    var byType: [String: Int] = [:]
    var baseline = (sessions: 0, messages: 0, compactMarkers: 0, singletons: 2)

    func set(pending: Int = 0, drain: [Int] = [], sessions: Int = 0, messages: Int = 0, pushed: Int = 0,
             backlog: Int = 0, eligible: Int = 0, byType: [String: Int] = [:]) {
        self.pending = pending
        drainSequence = drain
        self.sessions = sessions
        self.messages = messages
        self.pushed = pushed
        self.backlog = backlog
        self.eligible = eligible
        self.byType = byType
    }

    func setBaseline(sessions: Int, messages: Int, markers: Int) {
        baseline = (sessions, messages, markers, 2)
    }

    func markAllLocalForReupload(force: Bool) { marked += 1 }
    func countDirtyRecords() -> (total: Int, byType: [String: Int]) { (byType.values.reduce(0, +), byType) }
    func countDirtyV2ByPriority() -> (newCount: Int, migrationCount: Int) {
        if !drainSequence.isEmpty { pending = drainSequence.count > 1 ? drainSequence.removeFirst() : drainSequence[0] }
        return (0, pending)
    }
    func clearMigrationBacklog() -> Int {
        defer { backlog = 0 }
        return backlog
    }
    func clearAllPushedRecords() -> Int {
        defer { pushed = 0 }
        return pushed
    }
    func countPushedRecords() -> Int { pushed }
    func countBacklogBaseline() -> (sessions: Int, messages: Int, compactMarkers: Int, singletons: Int) {
        (baseline.sessions, messages, baseline.compactMarkers, baseline.singletons)
    }
    func countLocalV2Eligible() -> Int { eligible }
    func sessionCount() -> Int { sessions }
}

final class FakeZoneAdmin: SyncZoneAdmin, @unchecked Sendable {
    private let lock = NSLock()
    private var _zones: [String] = []
    private var _deleted: [String] = []
    private var _deleteError: Error?
    private var _countResult: Result<Int, Error> = .success(0)
    private var _countCalls = 0
    /// Runs inside the cloud count, e.g. to cancel while it is in flight.
    var onCount: (@MainActor @Sendable () async -> Void)?

    var zones: [String] {
        get { lock.withLock { _zones } }
        set { lock.withLock { _zones = newValue } }
    }
    var deleted: [String] { lock.withLock { _deleted } }
    var deleteError: Error? {
        get { lock.withLock { _deleteError } }
        set { lock.withLock { _deleteError = newValue } }
    }
    var countResult: Result<Int, Error> {
        get { lock.withLock { _countResult } }
        set { lock.withLock { _countResult = newValue } }
    }
    var countCalls: Int { lock.withLock { _countCalls } }

    func allZoneNames() async throws -> [String] { zones }

    func deleteZone(named zoneName: String) async throws {
        if let error = deleteError { throw error }
        lock.withLock { _deleted.append(zoneName) }
    }

    func countRecords(ofType recordType: String, inZone zoneName: String, key: String, limit: Int) async throws -> Int {
        lock.withLock { _countCalls += 1 }
        await onCount?()
        return try countResult.get()
    }
}

@MainActor
final class MigrationHarness {
    var now = Date(timeIntervalSince1970: 2_000_000_000)
    var sleeps: [TimeInterval] = []
    var enabled = true
    var coreRunning = true
    var bootstraps = 0
    var coreStarts = 0
    var sends = 0
    /// Runs during a sleep, e.g. to cancel mid-run.
    var onSleep: (@MainActor (Int) async -> Void)?
}

// MARK: - Engine

/// The migration engine against fake store, zone and core seams
/// (icloud-sync spec §8.1; scenario 18).
@MainActor
final class MigrationEngineTests: XCTestCase {
    private var store: FakeMigrationStore!
    private var zones: FakeZoneAdmin!
    private var harness: MigrationHarness!
    private var defaults: UserDefaults!
    private var suite = ""
    private var dir: URL!
    private var engine: MigrationEngine!

    private var stateURL: URL { dir.appendingPathComponent("migration-state.json") }

    override func setUp() async throws {
        store = FakeMigrationStore()
        zones = FakeZoneAdmin()
        harness = MigrationHarness()
        suite = "migration-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        engine = makeEngine()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeEngine() -> MigrationEngine {
        let store = store!
        let harness = harness!
        return MigrationEngine(dependencies: MigrationEngine.Dependencies(
            store: { store },
            zones: zones,
            defaults: defaults,
            stateURL: stateURL,
            now: { harness.now },
            sleep: { seconds in
                harness.sleeps.append(seconds)
                harness.now = harness.now.addingTimeInterval(seconds)
                await harness.onSleep?(harness.sleeps.count)
            },
            isSyncEnabled: { harness.enabled },
            isCoreRunning: { harness.coreRunning },
            bootstrapSync: { harness.bootstraps += 1 },
            startCore: { harness.coreStarts += 1 },
            sendNow: { harness.sends += 1 },
            ownZoneName: { "device-ME" },
            extraRecordCounts: { 5 }))
    }

    private func request() {
        SyncV2Bootstrap.setMigrationRequested(true, in: defaults)
    }

    private func state() throws -> MigrationState {
        try JSONDecoder().decode(MigrationState.self, from: Data(contentsOf: stateURL))
    }

    private func writeState(_ json: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: stateURL)
    }

    // MARK: State file

    func testStateFileToleratesMissingAndUnknownValues() throws {
        let s = try JSONDecoder().decode(MigrationState.self, from: Data(#"{"status":"weird","phase":"v2InitialPush"}"#.utf8))
        XCTAssertEqual(s.status, .pending)
        XCTAssertEqual(s.phase, .v2InitialPush)
        XCTAssertEqual(s.progress, [:])
        XCTAssertEqual(s.phaseFailureCount, 0)
        XCTAssertNil(s.startedAt)
        let bad = try JSONDecoder().decode(MigrationState.self, from: Data(#"{"phase":"nope","phaseFailureCount":-3}"#.utf8))
        XCTAssertEqual(bad.phase, .detect)
        XCTAssertEqual(bad.phaseFailureCount, 0)
    }

    func testUnreadableStateFileStartsFresh() async throws {
        request()
        try writeState("not json")
        await store.set(sessions: 0, messages: 0)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(try state().phase, .completed)
    }

    // MARK: Phases

    func testFullRunReachesCompletedAndDeletesTheV1Zone() async throws {
        request()
        await store.set(drain: [3, 0], sessions: 10, byType: ["SessionV2": 10, "MessageV2": 40])
        zones.countResult = .success(5)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        let s = try state()
        XCTAssertEqual(s.status, .completed)
        XCTAssertEqual(s.phase, .completed)
        XCTAssertEqual(s.progress["v2InitialPush.SessionV2"], 10)
        XCTAssertEqual(s.progress["v2InitialPush.MessageV2"], 40)
        XCTAssertNil(s.progress["v2InitialPush.dirtyRemaining"])
        XCTAssertNotNil(s.startedAt)
        XCTAssertEqual(zones.deleted, ["device-ME"])
        XCTAssertEqual(harness.coreStarts, 1, "v2ZonesCreate starts the core")
        XCTAssertEqual(harness.sends, 1)
        let marked = await store.marked
        XCTAssertEqual(marked, 1)
        XCTAssertFalse(defaults.bool(forKey: MigrationEngine.Key.suspended))
    }

    func testUndrainedQueueDefersWithoutCountingAFailure() async throws {
        request()
        await store.set(pending: 7)
        await engine.runIfNeeded()
        let s = try state()
        XCTAssertEqual(s.phase, .v2InitialPush)
        XCTAssertEqual(s.status, .inProgress)
        XCTAssertEqual(s.phaseFailureCount, 0)
        XCTAssertNil(s.lastError)
        XCTAssertEqual(s.progress["v2InitialPush.dirtyRemaining"], 7)
        XCTAssertTrue(defaults.bool(forKey: MigrationEngine.Key.suspended))
        XCTAssertEqual(engine.currentStatus(), .inProgress)
        // Waited the full 30 min in 2 s steps.
        XCTAssertEqual(harness.sleeps.reduce(0, +), MigrationEngine.drainTimeout, accuracy: 2)
        XCTAssertTrue(zones.deleted.isEmpty)

        // Next launch: resumes at the same phase and finishes.
        await store.set(pending: 0)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertFalse(defaults.bool(forKey: MigrationEngine.Key.suspended))
    }

    func testSyncTurnedOffDuringTheDrainDefersAtOnce() async throws {
        request()
        await store.set(pending: 4)
        harness.onSleep = { [harness] count in if count == 2 { harness?.enabled = false } }
        await engine.runIfNeeded()
        XCTAssertEqual(harness.sleeps.count, 2)
        XCTAssertTrue(defaults.bool(forKey: MigrationEngine.Key.suspended))
        XCTAssertEqual(try state().phaseFailureCount, 0)
    }

    func testFiveSafeguardFailuresMarkTheMigrationFailed() async throws {
        request()
        await store.set(sessions: 10)
        zones.countResult = .success(4)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .failed)
        let s = try state()
        XCTAssertEqual(s.status, .failed)
        XCTAssertEqual(s.phase, .v1ZoneDelete)
        XCTAssertEqual(s.phaseFailureCount, 5)
        XCTAssertEqual(s.lastError, "v2 cloud count (4) far below local (10) — aborting v1 zone delete")
        XCTAssertEqual(engine.lastErrorIfFailed(), s.lastError)
        XCTAssertEqual(harness.sleeps.filter { $0 > 2 }, [4, 8, 16, 32], "backoff 2^n × 2 s between attempts")
        XCTAssertEqual(zones.countCalls, 5)
        XCTAssertTrue(zones.deleted.isEmpty)

        // Failed is terminal until the user retries.
        await engine.runIfNeeded()
        XCTAssertEqual(zones.countCalls, 5)
    }

    func testAFailureThenSuccessClearsTheCount() async throws {
        request()
        await store.set(sessions: 10)
        zones.countResult = .success(4)
        harness.onSleep = { [zones] _ in zones?.countResult = .success(10) }
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(try state().phaseFailureCount, 0)
        XCTAssertNil(try state().lastError)
    }

    func testUnreadableDatabaseDefersTheV1Delete() async throws {
        request()
        await store.set(sessions: 0, messages: 9)
        await engine.runIfNeeded()
        XCTAssertEqual(try state().phase, .v1ZoneDelete)
        XCTAssertTrue(defaults.bool(forKey: MigrationEngine.Key.suspended))
        XCTAssertEqual(zones.countCalls, 0)
        XCTAssertTrue(zones.deleted.isEmpty)
    }

    func testNoLocalHistoryDeletesWithoutCounting() async throws {
        request()
        await store.set(sessions: 0, messages: 0)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(zones.countCalls, 0)
        XCTAssertEqual(zones.deleted, ["device-ME"])
    }

    func testCloudCountErrors() async throws {
        // Missing zone counts as zero: the safeguard fails.
        request()
        await store.set(sessions: 4)
        zones.countResult = .failure(CKError(.zoneNotFound))
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .failed)

        // Any other error defers.
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: stateURL)
        request()
        zones.countResult = .failure(CKError(.permissionFailure))
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .inProgress)
        XCTAssertTrue(defaults.bool(forKey: MigrationEngine.Key.suspended))
        XCTAssertEqual(try state().phaseFailureCount, 0)
    }

    func testZoneDeleteOutcomes() async throws {
        request()
        await store.set(sessions: 0)
        zones.deleteError = CKError(.zoneBusy)
        await engine.runIfNeeded()
        XCTAssertTrue(defaults.bool(forKey: MigrationEngine.Key.suspended), "busy defers")
        XCTAssertEqual(try state().phaseFailureCount, 0)

        zones.deleteError = CKError(.zoneNotFound)
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed, "already gone counts as deleted")
    }

    func testPermanentZoneDeleteErrorCountsAsFailure() async throws {
        request()
        await store.set(sessions: 0)
        zones.deleteError = CKError(.permissionFailure)
        harness.onSleep = { [zones] _ in zones?.deleteError = nil }
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(harness.sleeps.filter { $0 > 2 }, [4], "one failure, one backoff")
    }

    func testLegacyFailedRunsResumeAtInitialPush() async throws {
        for wording in ["Initial push did not drain in time", "Deferred until next launch (3 remaining)"] {
            request()
            defaults.set("failed", forKey: MigrationEngine.Key.status)
            try writeState(#"{"status":"failed","phase":"v1ZoneDelete","lastUpdatedAt":1,"progress":{},"lastError":"\#(wording)","phaseFailureCount":5}"#)
            await store.set(sessions: 0)
            let marksBefore = await store.marked
            await engine.runIfNeeded()
            XCTAssertEqual(engine.currentStatus(), .completed, wording)
            let marksAfter = await store.marked
            XCTAssertEqual(marksAfter, marksBefore + 1, "restarted at v2InitialPush")
        }
    }

    func testGatesBeforeAnyWork() async throws {
        await engine.runIfNeeded()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path), "not requested")

        request()
        harness.enabled = false
        await engine.runIfNeeded()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path), "sync off: nothing runs")
        XCTAssertEqual(harness.bootstraps, 0)
    }

    func testStartsSyncAndWaitsForTheCore() async throws {
        request()
        harness.coreRunning = false
        await store.set(sessions: 0)
        await engine.runIfNeeded()
        XCTAssertEqual(harness.bootstraps, 1)
        XCTAssertEqual(Array(harness.sleeps.prefix(30)), Array(repeating: 1, count: 30), "30 s in 1 s steps")
    }

    func testOneRunAtATime() async throws {
        request()
        await store.set(pending: 1)
        var nested = 0
        harness.onSleep = { [weak self] count in
            guard count == 1, let self else { return }
            await self.engine.runIfNeeded()
            nested += 1
        }
        await engine.runIfNeeded()
        XCTAssertEqual(nested, 1)
        let marked = await store.marked
        XCTAssertEqual(marked, 1, "the nested call returned at once")
    }

    func testCancelDuringARunStopsItWithoutOverwriting() async throws {
        request()
        await store.set(pending: 5, backlog: 12)
        harness.onSleep = { [weak self] count in
            guard count == 3, let self else { return }
            await self.engine.cancelMigration()
        }
        await engine.runIfNeeded()
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(try state().status, .completed)
        XCTAssertFalse(defaults.bool(forKey: MigrationEngine.Key.suspended))
        XCTAssertLessThan(harness.sleeps.count, 10, "the drain wait ended")
        XCTAssertEqual(defaults.integer(forKey: MigrationEngine.Key.canceledRemaining), 12)
        XCTAssertTrue(engine.isCanceledByUser())
    }

    func testCancelDuringTheCloudCountKeepsTheV1Zone() async throws {
        request()
        await store.set(drain: [0], sessions: 10, byType: ["SessionV2": 10])
        zones.countResult = .success(10)
        let engine = engine!
        zones.onCount = { await engine.cancelMigration() }
        await engine.runIfNeeded()
        XCTAssertEqual(zones.countCalls, 1)
        XCTAssertEqual(zones.deleted, [], "the cancel won over the safeguard's answer")
        XCTAssertTrue(engine.isCanceledByUser() || !SyncV2Bootstrap.isMigrationRequested(in: defaults))
        XCTAssertNotEqual(try state().phase, .lock, "the stopped run didn't advance")
    }

    func testResetDuringTheCloudCountLeavesNoStateFile() async throws {
        request()
        await store.set(drain: [0], sessions: 10, byType: ["SessionV2": 10])
        zones.countResult = .success(10)
        let engine = engine!
        zones.onCount = { await engine.resetMigrationProgress() }
        await engine.runIfNeeded()
        XCTAssertEqual(zones.deleted, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path), "reset's removal stands")
    }

    // MARK: Summary

    func testProgressSummaryTotals() async throws {
        request()
        defaults.set("in_progress", forKey: MigrationEngine.Key.status)
        defaults.set(3, forKey: SyncDirtyLedger.BacklogKey.extraSessionFiles)
        await store.setBaseline(sessions: 4, messages: 0, markers: 1)
        await store.set(messages: 20, pushed: 10)
        var s = await engine.progressSummary()
        // 4 + 20 + 1 + 2 singletons + 3 files + 5 skills/env items
        XCTAssertEqual(s?.pushTotal, 35)
        XCTAssertEqual(s?.pushDone, 10)
        XCTAssertEqual(s?.phase, .detect, "no state file yet")

        await store.set(messages: 20, pushed: 99)
        s = await engine.progressSummary()
        XCTAssertEqual(s?.pushTotal, 99, "total never below done")
    }

    func testUnmigratedHistoryCount() async {
        await store.set(eligible: 50)
        defaults.set(20, forKey: MigrationEngine.Key.pushedCumulative)
        var count = await engine.unmigratedHistoryCount()
        XCTAssertEqual(count, 30)
        defaults.set(80, forKey: MigrationEngine.Key.pushedCumulative)
        count = await engine.unmigratedHistoryCount()
        XCTAssertEqual(count, 0)
    }

    func testResetLeavesTheServerAlone() async throws {
        request()
        try writeState(#"{"status":"in_progress","phase":"v2InitialPush","lastUpdatedAt":1,"progress":{}}"#)
        await store.set(pushed: 8, backlog: 3)
        await engine.resetMigrationProgress()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
        let pushed = await store.pushed
        XCTAssertEqual(pushed, 0)
        XCTAssertTrue(zones.deleted.isEmpty)
        XCTAssertEqual(zones.countCalls, 0)
        XCTAssertFalse(SyncV2Bootstrap.isMigrationRequested(in: defaults))
        XCTAssertEqual(defaults.object(forKey: SyncDirtyLedger.BacklogKey.canceled) as? Bool, false)
    }
}

// MARK: - Engine on a real chat store

/// Cancel and reset against a temporary `ChatStore`, so the ledger calls the
/// engine relies on are exercised for real.
@MainActor
final class MigrationEngineStoreTests: XCTestCase {
    func testHistoryCompletesWhenOnlyDisabledQueuedCategoriesRemain() async throws {
        let policy = UploadPolicyOverride()
        let backlogKeys = [SyncDirtyLedger.BacklogKey.initialMarked, SyncDirtyLedger.BacklogKey.cursor,
                           SyncDirtyLedger.BacklogKey.canceled].map(DefaultsKeySnapshot.init)
        let fx = ChatStoreFixture()
        await fx.enableDirtyTracking()
        let store = fx.store
        let suite = "migration-disabled-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer {
            policy.restore()
            backlogKeys.forEach { $0.restore() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        // Simulate a resumed history upload whose rows were already staged.
        UserDefaults.standard.set(true, forKey: SyncDirtyLedger.BacklogKey.initialMarked)
        UserDefaults.standard.set(0, forKey: SyncDirtyLedger.BacklogKey.cursor)
        await store.markDirty(recordType: "MCPServerItem", recordId: "held-service", priority: 1)
        await store.markDirty(recordType: "Soul", recordId: "held-soul", operation: "delete", priority: 1)
        await store.markDirty(recordType: "SyncDevice", recordId: "device")

        let harness = MigrationHarness()
        let zones = FakeZoneAdmin()
        let engine = MigrationEngine(dependencies: .init(
            store: { store }, zones: zones, defaults: defaults,
            stateURL: dir.appendingPathComponent("migration-state.json"),
            now: { harness.now },
            sleep: { seconds in
                harness.sleeps.append(seconds)
                harness.now = harness.now.addingTimeInterval(seconds)
            },
            isSyncEnabled: { true }, isCoreRunning: { true },
            bootstrapSync: {}, startCore: {},
            sendNow: {
                // Switch categories off after staging, then finish enabled work.
                UploadPolicy.setEnabled(.mcpServers, false)
                UploadPolicy.setEnabled(.soul, false)
                await store.clearDirtyRecord(recordName: "SyncDeviceV2:device")
            },
            ownZoneName: { "device-test" }, extraRecordCounts: { 0 }))
        SyncV2Bootstrap.setMigrationRequested(true, in: defaults)
        await engine.runIfNeeded()

        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertTrue(harness.sleeps.isEmpty, "disabled rows must not cause the 30-minute drain timeout")
        XCTAssertFalse(defaults.bool(forKey: MigrationEngine.Key.suspended))
        let retained = await store.countDirtyRecords().byType
        XCTAssertEqual(retained, ["MCPServerItem": 1, "SoulV2": 1])
        UploadPolicy.setEnabled(.mcpServers, true)
        UploadPolicy.setEnabled(.soul, true)
        let resumed = await store.countDirtyV2ByPriority()
        XCTAssertEqual(resumed.migrationCount, 2, "disabled history is still available when re-enabled")
        await fx.tearDown()
    }

    func testCancelAndResetAgainstTheLedger() async throws {
        let fx = ChatStoreFixture()
        await fx.enableDirtyTracking()
        let suite = "migration-store-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = fx.store
        var deps = MigrationEngine.Dependencies.live()
        deps.store = { store }
        deps.zones = FakeZoneAdmin()
        deps.defaults = defaults
        deps.stateURL = dir.appendingPathComponent("migration-state.json")
        deps.extraRecordCounts = { 0 }
        let engine = MigrationEngine(dependencies: deps)

        await store.markDirty(recordType: "Session", recordId: "user", operation: "upsert", priority: 0)
        await store.markDirty(recordType: "Session", recordId: "old-1", operation: "upsert", priority: 1)
        await store.markDirty(recordType: "Session", recordId: "old-2", operation: "upsert", priority: 1)
        await store.markRecordsPushed(["SessionV2:a", "SessionV2:b"])

        SyncV2Bootstrap.setMigrationRequested(true, in: defaults)
        await engine.cancelMigration()
        let left = await store.countDirtyV2ByPriority()
        XCTAssertEqual(left.newCount, 1, "user changes stay queued")
        XCTAssertEqual(left.migrationCount, 0)
        XCTAssertEqual(defaults.integer(forKey: MigrationEngine.Key.canceledRemaining), 2)
        XCTAssertTrue(engine.isCanceledByUser())

        await engine.resetMigrationProgress()
        let pushed = await store.countPushedRecords()
        XCTAssertEqual(pushed, 0)
        XCTAssertFalse(engine.isCanceledByUser())
        await fx.tearDown()
    }
}

// MARK: - Zone tools

final class LegacyZoneToolsTests: XCTestCase {
    func testListClassifiesAndSorts() async throws {
        let admin = FakeZoneAdmin()
        admin.zones = ["_defaultZone", "minis-shared", "device-OTHER", "senko-secrets", "device-ME", "senko-shared", "x"]
        let listed = try await LegacyZoneTools.listAllZones(admin: admin, ownZoneName: "device-ME")
        XCTAssertEqual(listed.count, 7)
        let shown = LegacyZoneTools.sortedForDisplay(listed)
        XCTAssertEqual(shown.map(\.name), ["senko-secrets", "senko-shared", "device-ME", "device-OTHER", "minis-shared", "x"])
        XCTAssertEqual(shown.map(\.kind), [.v2, .v2, .v1, .v1, .other, .other])
        XCTAssertEqual(shown.filter(\.isOwn).map(\.name), ["device-ME"])
        XCTAssertTrue(shown[4].isPreRenameZone)
        XCTAssertFalse(shown[5].isPreRenameZone)
    }

    func testSystemZoneSortsLastWhenPresent() {
        let zones = [LegacyZoneTools.ZoneInfo(name: "b", kind: .system, isOwn: false),
                     LegacyZoneTools.ZoneInfo(name: "a", kind: .other, isOwn: false)]
        XCTAssertEqual(LegacyZoneTools.sortedForDisplay(zones).map(\.name), ["a", "b"])
    }

    func testDeleteTreatsAMissingZoneAsDeleted() async throws {
        let admin = FakeZoneAdmin()
        admin.deleteError = CKError(.zoneNotFound)
        try await LegacyZoneTools.deleteOwnZone(zoneName: "device-ME", admin: admin)
        admin.deleteError = CKError(.zoneBusy)
        do {
            try await LegacyZoneTools.deleteOwnZone(zoneName: "device-ME", admin: admin)
            XCTFail("busy should throw")
        } catch {
            XCTAssertTrue(LegacyZoneTools.isTransientCKError(error))
        }
        admin.deleteError = nil
        try await LegacyZoneTools.deleteOwnZone(zoneName: "minis-shared", admin: admin)
        XCTAssertEqual(admin.deleted, ["minis-shared"])
    }

    func testMissingZoneOrItem() {
        XCTAssertTrue(LegacyZoneTools.isMissingZoneOrItem(CKError(.zoneNotFound)))
        XCTAssertTrue(LegacyZoneTools.isMissingZoneOrItem(CKError(.unknownItem)))
        XCTAssertFalse(LegacyZoneTools.isMissingZoneOrItem(CKError(.zoneBusy)))
        XCTAssertFalse(LegacyZoneTools.isMissingZoneOrItem(URLError(.notConnectedToInternet)))
        XCTAssertFalse(LegacyZoneTools.isTransientCKError(URLError(.notConnectedToInternet)))
    }
}

// MARK: - UI rules

final class SyncStatusRulesTests: XCTestCase {
    func testFileSizeChoicesBothWays() {
        XCTAssertEqual(SyncFileSizeChoice.allCases.map(\.bytes), [262_144, 1_048_576, 4_194_304, 16_777_216, 67_108_864])
        for choice in SyncFileSizeChoice.allCases {
            XCTAssertEqual(SyncFileSizeChoice(storedBytes: choice.bytes), choice)
        }
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 0), .kb256)
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 500_000), .kb256)
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 1_048_575), .kb256)
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 1_100_000), .mb1, "rounds to 1 MiB")
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 2 * 1_048_576), .mb1, "no 2 MB choice: the one below")
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 5 * 1_048_576), .mb4)
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: 512 * 1_048_576), .mb64)
        XCTAssertEqual(SyncFileSizeChoice(storedBytes: .max), .mb64, "no overflow")
    }

    func testEngineStatusPrecedence() {
        let now = Date(timeIntervalSince1970: 1_000)
        let later = now.addingTimeInterval(60)
        let past = now.addingTimeInterval(-60)
        func s(_ on: Bool = true, paused: Date? = nil, boot: Date? = nil, running: Bool = true, gate: Date? = nil) -> SyncEngineStatus {
            .resolve(enabled: on, now: now, pausedUntil: paused, bootDelayUntil: boot, isRunning: running, throttledUntil: gate)
        }
        XCTAssertEqual(s(false, paused: later), .off)
        XCTAssertEqual(s(paused: later, boot: later, running: false, gate: later), .paused(until: later))
        XCTAssertEqual(s(paused: past, boot: later, running: false, gate: later), .startingIn(later))
        XCTAssertEqual(s(boot: past, running: false, gate: later), .starting)
        XCTAssertEqual(s(gate: later), .throttled(until: later))
        XCTAssertEqual(s(gate: past), .running)
        XCTAssertEqual(s(), .running)
        XCTAssertTrue(s(paused: later).isPaused)
        XCTAssertFalse(s().isPaused)
    }

    func testRateFormatting() {
        let en = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(SyncFormat.rate(0, locale: en), "0")
        XCTAssertEqual(SyncFormat.rate(0.049, locale: en), "0")
        XCTAssertEqual(SyncFormat.rate(0.05, locale: en), "0.1")
        XCTAssertEqual(SyncFormat.rate(2.34, locale: en), "2.3")
        XCTAssertEqual(SyncFormat.rate(9.94, locale: en), "9.9")
        XCTAssertEqual(SyncFormat.rate(10, locale: en), "10")
        XCTAssertEqual(SyncFormat.rate(42.6, locale: en), "43")
        XCTAssertEqual(SyncFormat.rate(.nan, locale: en), "0")
    }

    func testETA() {
        XCTAssertEqual(SyncETA.estimate(remaining: 0, ratePerSecond: 0), .done)
        XCTAssertEqual(SyncETA.estimate(remaining: 10, ratePerSecond: 0.04), .unknown)
        XCTAssertEqual(SyncETA.estimate(remaining: 10, ratePerSecond: .infinity), .unknown)
        XCTAssertEqual(SyncETA.estimate(remaining: 59, ratePerSecond: 1), .underMinute)
        XCTAssertEqual(SyncETA.estimate(remaining: 60, ratePerSecond: 1), .minutes(1))
        XCTAssertEqual(SyncETA.estimate(remaining: 61, ratePerSecond: 1), .minutes(2))
        XCTAssertEqual(SyncETA.estimate(remaining: 3600, ratePerSecond: 1), .hours(1))
        XCTAssertEqual(SyncETA.estimate(remaining: 86_400 * 3, ratePerSecond: 1), .days(3))
        XCTAssertEqual(SyncETA.estimate(remaining: .max, ratePerSecond: 0.05), .days(999))
    }

    func testCountsAndPercent() {
        XCTAssertEqual(SyncFormat.migrationHours(records: 0), 1)
        XCTAssertEqual(SyncFormat.migrationHours(records: 2999), 1)
        XCTAssertEqual(SyncFormat.migrationHours(records: 9000), 3)
        XCTAssertEqual(SyncFormat.percent(done: 5, total: 10), 50)
        XCTAssertEqual(SyncFormat.percent(done: 15, total: 10), 100)
        XCTAssertEqual(SyncFormat.percent(done: 1, total: 0), 0)
        XCTAssertEqual(SyncFormat.percent(done: -1, total: 10), 0)
    }

    func testSheetSections() {
        var s = SyncSheetState()
        s.pendingNew = 3
        s.pendingBacklog = 4
        XCTAssertEqual(s.pendingTotal, 7, "every uploadable row, including EnvVarItem, MCPServerItem and v3 types")

        s.enabled = true
        s.eligibleHistory = 10
        XCTAssertTrue(s.showsHistoryOffer)
        XCTAssertFalse(s.showsRecovery)
        s.canceledByUser = true
        XCTAssertFalse(s.showsHistoryOffer)
        XCTAssertTrue(s.showsRecovery)
        s.canceledByUser = false
        s.failure = "boom"
        XCTAssertTrue(s.showsRecovery)
        s.summary = MigrationProgressSummary(phase: .v2InitialPush, status: .inProgress, pushDone: 40, pushTotal: 100,
                                             lastError: nil, isSuspended: false)
        XCTAssertFalse(s.showsRecovery, "the progress section takes over")
        XCTAssertFalse(s.showsHistoryOffer)
        s.ratePerSecond = 1
        XCTAssertEqual(s.eta, .minutes(1))
        s.enabled = false
        s.summary = nil
        XCTAssertFalse(s.showsRecovery)
        XCTAssertFalse(s.showsHistoryOffer)
    }

    func testZoneDeleteNeedsTwoConfirmations() {
        let zone = LegacyZoneTools.ZoneInfo(name: "minis-shared", kind: .other, isOwn: false)
        var flow = ZoneDeleteFlow()
        XCTAssertNil(flow.confirmFinal(), "nothing requested")
        flow.request(zone)
        XCTAssertEqual(flow.step, .firstConfirm(zone))
        XCTAssertNil(flow.confirmFinal(), "the first confirmation can't be skipped")
        flow.confirmFirst()
        XCTAssertEqual(flow.step, .finalConfirm(zone))
        XCTAssertEqual(flow.confirmFinal(), zone)
        XCTAssertEqual(flow.step, .idle)

        flow.request(zone)
        flow.cancel()
        flow.confirmFirst()
        XCTAssertEqual(flow.step, .idle, "cancel ends the flow")

        let system = LegacyZoneTools.ZoneInfo(name: "_defaultZone", kind: .system, isOwn: false)
        flow.request(system)
        XCTAssertEqual(flow.step, .idle, "the system zone can't be deleted")
    }

    func testZoneDeleteSeverity() {
        XCTAssertEqual(ZoneDeleteFlow.severity(of: .init(name: "senko-shared", kind: .v2, isOwn: false)), .activeSync)
        XCTAssertEqual(ZoneDeleteFlow.severity(of: .init(name: "device-ME", kind: .v1, isOwn: true)), .thisDevice)
        XCTAssertEqual(ZoneDeleteFlow.severity(of: .init(name: "device-X", kind: .v1, isOwn: false)), .standard)
        XCTAssertEqual(ZoneDeleteFlow.severity(of: .init(name: "minis-shared", kind: .other, isOwn: false)), .standard)
    }

    func testOtherDevicesExcludeThisOneNewestFirst() {
        func d(_ id: String, _ seen: TimeInterval) -> SyncDevice {
            SyncDevice(id: id, deviceName: id, zoneName: "senko-devices", lastSeen: Date(timeIntervalSince1970: seen),
                       osVersion: "27.1", uploadTypes: [])
        }
        let peers = CloudSyncSettingsModel.otherDevices([d("a", 10), d("me", 50), d("b", 30)], ownId: "me")
        XCTAssertEqual(peers.map(\.id), ["b", "a"])
    }

    @MainActor
    func testCategoryTitlesForPeers() {
        XCTAssertEqual(SyncText.categoryTitle(rawValue: "future-kind"), "future-kind")
        XCTAssertFalse(SyncText.categoryTitle(rawValue: "chatSessions").isEmpty)
        XCTAssertNotEqual(SyncText.categoryTitle(rawValue: "chatSessions"), "chatSessions")
    }
}

// MARK: - MCP servers and Soul switches (R6, user decision)

/// The two categories added for R6: default on, outbound refused by the
/// ledger and inbound skipped by the hydrator gate when off.
@MainActor
final class UploadPolicyNewCategoryTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!

    override func setUp() async throws {
        snapshot = SyncDefaultsSnapshot(keys: UploadPolicy.Category.allCases.map(\.defaultsKey))
        snapshot.clear()
    }

    override func tearDown() async throws {
        snapshot.restore()
    }

    func testDefaultsOnAndKeys() {
        XCTAssertEqual(UploadPolicy.Category.mcpServers.defaultsKey, "cloudSync.v2.upload.mcpServers")
        XCTAssertEqual(UploadPolicy.Category.soul.defaultsKey, "cloudSync.v2.upload.soul")
        for c in [UploadPolicy.Category.mcpServers, .soul] {
            XCTAssertNil(UserDefaults.standard.object(forKey: c.defaultsKey))
            XCTAssertTrue(UploadPolicy.isEnabled(c), "absent reads as on")
            XCTAssertEqual(UserDefaults.standard.object(forKey: c.defaultsKey) as? Bool, true, "and is persisted")
        }
        for type in ["MCPServerItem", "MCPServersV2", "Soul", "SoulV2"] {
            XCTAssertTrue(UploadPolicy.allowsRecordType(type), type)
        }
        XCTAssertEqual(UploadPolicy.Category.covering("MCPServerItem"), .mcpServers)
        XCTAssertEqual(UploadPolicy.Category.covering("MCPServersV2"), .mcpServers)
        XCTAssertEqual(UploadPolicy.Category.covering("SoulV2"), .soul)
        XCTAssertTrue(UploadPolicy.currentUploadTypesString().hasSuffix(",mcpServers,soul"),
                      "appended after the existing categories")
    }

    func testSwitchedOffTypesAreRefused() {
        UploadPolicy.setEnabled(.mcpServers, false)
        XCTAssertFalse(UploadPolicy.allowsRecordType("MCPServerItem"))
        XCTAssertFalse(UploadPolicy.allowsRecordType("MCPServersV2"))
        XCTAssertTrue(UploadPolicy.allowsRecordType("SoulV2"), "independent switches")
        UploadPolicy.setEnabled(.soul, false)
        XCTAssertFalse(UploadPolicy.allowsRecordType("Soul"))
        XCTAssertFalse(UploadPolicy.allowsRecordType("SoulV2"))
        XCTAssertFalse(UploadPolicy.currentUploadTypesString().contains("mcpServers"))
        XCTAssertFalse(UploadPolicy.currentUploadTypesString().contains("soul"))
    }

    func testOutboundMarksAreRefusedWhenOff() async {
        let fx = ChatStoreFixture()
        await fx.enableDirtyTracking()
        UploadPolicy.setEnabled(.mcpServers, false)
        UploadPolicy.setEnabled(.soul, false)
        await fx.store.markDirty(recordType: "MCPServerItem", recordId: "srv", operation: "upsert", priority: 0)
        await fx.store.markDirty(recordType: "Soul", recordId: "soul", operation: "upsert", priority: 0)
        var counts = await fx.store.countDirtyRecords()
        XCTAssertNil(counts.byType["MCPServerItem"])
        XCTAssertNil(counts.byType["SoulV2"])

        UploadPolicy.setEnabled(.mcpServers, true)
        UploadPolicy.setEnabled(.soul, true)
        await fx.store.markDirty(recordType: "MCPServerItem", recordId: "srv", operation: "upsert", priority: 0)
        await fx.store.markDirty(recordType: "Soul", recordId: "soul", operation: "upsert", priority: 0)
        counts = await fx.store.countDirtyRecords()
        XCTAssertEqual(counts.byType["MCPServerItem"], 1)
        XCTAssertEqual(counts.byType["SoulV2"], 1)
        await fx.tearDown()
    }

    func testInboundIsSkippedWhenOff() async {
        let hydrators = SyncCoreHydrators()
        let log = HydratorLog()
        for type in ["MCPServerItem", "MCPServersV2", "SoulV2"] {
            hydrators.register(recordType: type,
                               merger: { r in log.merged.append(r.id.recordName) },
                               deletionApplier: { id in log.deleted.append("\(type):\(id)") })
        }
        func rec(_ type: String, _ id: String) -> PortableRecord {
            PortableRecord(id: SyncRecordID(type: type, id: id), fields: [:], updatedAt: Date())
        }
        UploadPolicy.setEnabled(.mcpServers, false)
        UploadPolicy.setEnabled(.soul, false)
        await hydrators.mergeRemote(rec("MCPServerItem", "a"))
        await hydrators.mergeRemote(rec("MCPServersV2", "mcp-servers"))
        await hydrators.mergeRemote(rec("SoulV2", "soul"))
        await hydrators.applyRemoteDeletion(SyncRecordID(type: "MCPServerItem", id: "a"))
        XCTAssertEqual(log.merged, [])
        XCTAssertEqual(log.deleted, [])

        UploadPolicy.setEnabled(.mcpServers, true)
        UploadPolicy.setEnabled(.soul, true)
        await hydrators.mergeRemote(rec("MCPServerItem", "a"))
        await hydrators.mergeRemote(rec("SoulV2", "soul"))
        await hydrators.applyRemoteDeletion(SyncRecordID(type: "MCPServerItem", id: "a"))
        XCTAssertEqual(log.merged, ["MCPServerItem:a", "SoulV2:soul"])
        XCTAssertEqual(log.deleted, ["MCPServerItem:a"])
    }
}
