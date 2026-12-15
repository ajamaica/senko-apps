import CloudKit
import Foundation
import XCTest
@testable import Senko

// MARK: - Fakes

actor FakeCoreStore: SyncCoreStore {
    var rows: [ChatStore.DirtyRecord] = []
    var cleared: [String] = []
    var marks: [String] = []

    func setRows(_ rows: [(String, String, String)]) {
        self.rows = rows.map { ChatStore.DirtyRecord(recordType: $0.0, recordId: $0.1, zoneName: "device-x", operation: $0.2) }
    }

    func loadDirtyRecords(v2Only: Bool) -> [ChatStore.DirtyRecord] { rows }
    func clearDirtyRecord(recordName: String) {
        cleared.append(recordName)
        rows.removeAll { "\($0.recordType):\($0.recordId)" == recordName }
    }
    func countDirtyV2ByPriority() -> (newCount: Int, migrationCount: Int) { (rows.count, 0) }
    func countDirtyRecords() -> (total: Int, byType: [String: Int]) { (rows.count, [:]) }
    func markDirty(recordType: String, recordId: String, operation: String, priority: Int) {
        marks.append("\(recordType):\(recordId):\(operation)")
    }
}

@MainActor
final class FakeCoreTransport: SyncTransport {
    let name: String
    let capabilities: SyncTransportCapabilities = [.deltaFetch]
    var retryAfter: Date?
    var handler: (@MainActor @Sendable (SyncInboundBatch) -> Void)?
    var sent: [SyncOutboundBatch] = []
    var startCount = 0
    var stopCount = 0
    var outcomes: (SyncOutboundBatch) -> [SyncOutcome] = { b in
        b.records.map { .success($0.id) } + b.deletes.map { .success($0) }
    }
    var sendError: Error?
    var fetchBatch = SyncInboundBatch()
    var holdStart = false
    var heldStart: CheckedContinuation<Void, Never>?

    init(name: String = "Fake") { self.name = name }

    func observe(_ handler: @escaping @MainActor @Sendable (SyncInboundBatch) -> Void) { self.handler = handler }
    func start() async throws {
        startCount += 1
        if holdStart { await withCheckedContinuation { heldStart = $0 } }
    }
    func stop() { stopCount += 1 }
    func send(_ batch: SyncOutboundBatch, trigger: SyncSendTrigger) async throws -> [SyncOutcome] {
        sent.append(batch)
        if let sendError { throw sendError }
        return outcomes(batch)
    }
    func fetchChanges(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch { fetchBatch }
    func fullFetch(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch { fetchBatch }
}

/// Records what the hydrators were asked to do.
final class HydratorLog: @unchecked Sendable {
    var merged: [String] = []
    var deleted: [String] = []
}

final class PostCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func bump() { lock.withLock { count += 1 } }
}

final class CoreClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 2_000_000_000)
}

// MARK: - Core

/// The sync core against a fake store, transport and hydrators
/// (icloud-sync spec §5; scenarios 9, 10).
@MainActor
final class SyncCoreTests: XCTestCase {
    private var store: FakeCoreStore!
    private var transport: FakeCoreTransport!
    private var hydrators: SyncCoreHydrators!
    private var log: HydratorLog!
    private var defaults: UserDefaults!
    private var suite = ""
    private let clock = CoreClock()
    private var center: NotificationCenter!
    private let postCount = PostCounter()
    private var posts: Int { postCount.value }
    private var snapshot: SyncDefaultsSnapshot!

    override func setUp() async throws {
        SyncedTypesBootstrap.registerAll()
        snapshot = SyncDefaultsSnapshot(keys: UploadPolicy.Category.allCases.map(\.defaultsKey))
        for c in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(c, true) }
        store = FakeCoreStore()
        transport = FakeCoreTransport()
        log = HydratorLog()
        hydrators = SyncCoreHydrators()
        let log = log!
        for type in ["SessionV2", "MessageV2", "FolderV2"] {
            hydrators.register(recordType: type,
                               builder: { id in id == "gone" ? nil : PortableRecord(id: SyncRecordID(type: type, id: id), fields: [:], updatedAt: Date()) },
                               merger: { r in log.merged.append(r.id.recordName) },
                               deletionApplier: { id in log.deleted.append("\(type):\(id)") })
        }
        suite = "sync-core-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        center = NotificationCenter()
        let counter = postCount
        center.addObserver(forName: .cloudSyncDidFetchChanges, object: nil, queue: nil) { _ in counter.bump() }
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        snapshot.restore()
    }

    private func makeCore(queryTransport: (@MainActor () -> ICloudSharedZoneTransport)? = nil,
                          prepare: (@MainActor () async -> Void)? = nil) -> SyncCore {
        let store = store!
        let clock = clock
        let core = SyncCore(dependencies: SyncCore.Dependencies(
            store: { store }, hydrators: hydrators, registry: .shared, defaults: defaults,
            now: { clock.now }, drainFileChanges: {}, sleep: { _ in throw CancellationError() },
            notificationCenter: center, monitorsNetwork: false,
            makeQueryTransport: queryTransport ?? { ICloudSharedZoneTransport() },
            prepareForQueryOnly: prepare ?? {}))
        core.register(transport)
        return core
    }

    private func running() async -> SyncCore {
        let core = makeCore()
        await core.start()
        return core
    }

    private func rec(_ type: String, _ id: String, mcv: Int? = nil) -> PortableRecord {
        PortableRecord(id: SyncRecordID(type: type, id: id), fields: [:], minimumCompatibleVersion: mcv, updatedAt: clock.now)
    }

    // MARK: Start / stop

    func testStartHooksObserverBeforeStartAndIsIdempotent() async {
        let core = makeCore()
        core.register(FakeCoreTransport(name: "Fake"))
        XCTAssertEqual(core.transports.count, 1, "deduplicated by name")
        await core.start()
        await core.start()
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertNotNil(transport.handler)
        XCTAssertTrue(core.isRunning)
        XCTAssertEqual(core.scheduledSendDelay, 2, "drains leftovers in 2 s")
        core.stop()
        XCTAssertFalse(core.isRunning)
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertNil(core.scheduledSendDelay)
    }

    func testStopDuringStartLeavesCoreStopped() async {
        let core = makeCore()
        transport.holdStart = true
        let starting = Task { await core.start() }
        for _ in 0..<100 where transport.heldStart == nil { await Task.yield() }
        core.stop()
        transport.heldStart?.resume()
        await starting.value
        XCTAssertFalse(core.isRunning, "a stop while starting wins")
    }

    /// Review fix (PR #519): a start requested while an older start is still
    /// waiting on the server (e.g. a slow zone save), after a stop, is not
    /// lost; the core ends running.
    func testEnableDuringSlowStartEndsRunning() async {
        let core = makeCore()
        transport.holdStart = true
        let first = Task { await core.start() }
        for _ in 0..<100 where transport.heldStart == nil { await Task.yield() }
        core.stop()                                  // disable while the old start waits
        let second = Task { await core.start() }     // re-enable before it returns
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(core.isRunning)
        transport.holdStart = false
        transport.heldStart?.resume()
        await first.value
        await second.value
        XCTAssertTrue(core.isRunning, "the second start ran after the first one exited")
        XCTAssertEqual(transport.startCount, 2)
    }

    /// Review fix (PR #519, second pass): a start request still waiting on an
    /// older start is dropped when sync is turned off again, so disable,
    /// enable, disable during a slow start ends stopped with nothing started.
    func testDisableAgainWhileStartWaitsEndsStopped() async {
        let core = makeCore()
        transport.holdStart = true
        let first = Task { await core.start() }
        for _ in 0..<100 where transport.heldStart == nil { await Task.yield() }
        core.stop()                                  // disable
        let second = Task { await core.start() }     // enable: waits for the first start
        for _ in 0..<20 { await Task.yield() }
        core.stop()                                  // disable again
        transport.holdStart = false
        transport.heldStart?.resume()                // the first start finally returns
        await first.value
        await second.value
        XCTAssertFalse(core.isRunning)
        XCTAssertEqual(transport.startCount, 1, "the waiting request never started the transports")

        // A cancelled waiting request is dropped too (the stop comes before
        // the request here, so only the cancellation can reject it).
        transport.heldStart = nil
        transport.holdStart = true
        let third = Task { await core.start() }
        for _ in 0..<100 where transport.heldStart == nil { await Task.yield() }
        core.stop()
        let fourth = Task { await core.start() }
        for _ in 0..<20 { await Task.yield() }
        fourth.cancel()
        transport.holdStart = false
        transport.heldStart?.resume()
        await third.value
        await fourth.value
        XCTAssertFalse(core.isRunning)
        XCTAssertEqual(transport.startCount, 2)
    }

    /// Review fix (PR #519): with sync off (no iCloud transport registered),
    /// Force Pull registers types and mergers before querying, so the
    /// records decode and replay.
    func testForcePullWithSyncOffPreparesTypesFirst() async throws {
        let db = FakeCloudDatabase()
        let m = CKWire.record("MessageV2", "m1")
        m["sessionId"] = "s1" as CKRecordValue
        db.recordsByType["MessageV2"] = [m]
        let queryHydrators = SyncCoreHydrators()
        hydrators = queryHydrators
        let log = log!
        var requestsAtPrepare = -1
        let core = makeCore(
            queryTransport: {
                ICloudSharedZoneTransport(dependencies: ICloudSharedZoneTransport.Dependencies(
                    database: db, makeEngine: { _, sink, generation in FakeSyncEngine(sink: sink, generation: generation) },
                    stateDirectory: nil, defaults: .standard, markPushed: { _ in }, providerDatabaseReady: { true },
                    now: Date.init, runsPoll: false, cacheFlushDelay: 0))
            },
            prepare: {
                requestsAtPrepare = db.requests.count
                SyncedTypesBootstrap.registerAll()
                queryHydrators.register(recordType: "MessageV2", merger: { r in log.merged.append(r.id.recordName) })
            })
        let (records, error) = await core.fetchSessionPortables(sessionId: "s1")
        XCTAssertNil(error)
        XCTAssertEqual(requestsAtPrepare, 0, "prepared before the first query")
        XCTAssertEqual(records.map(\.id.recordName), ["MessageV2:m1"])
        XCTAssertFalse(core.isRunning, "no background sync was started")
        await core.applyPortables(records, transportName: "ForcePull")
        XCTAssertEqual(log.merged, ["MessageV2:m1"])
    }

    // MARK: Send loop (scenario 9)

    func testBatchContentsAndLedgerEffects() async {
        let core = await running()
        await store.setRows([("SessionV2", "a", "upsert"), ("MessageV2", "m", "delete"), ("FolderV2", "gone", "upsert"),
                             ("SkillV2", "k", "upsert"), ("NotAType", "x", "upsert")])
        await core.sendNow(trigger: .manual)
        let batch = transport.sent.first
        XCTAssertEqual(batch?.records.map(\.id.recordName), ["SessionV2:a"])
        XCTAssertEqual(batch?.deletes.map(\.recordName), ["MessageV2:m"])
        let cleared = await store.cleared
        XCTAssertEqual(cleared, ["FolderV2:gone", "SessionV2:a", "MessageV2:m"],
                       "nil-builder row cleared first, then the two successes")
        let left = await store.rows.map(\.recordType)
        XCTAssertEqual(left, ["SkillV2", "NotAType"], "no-builder and unregistered rows stay")
        XCTAssertEqual(core.totalSent, 2)
        XCTAssertEqual(core.lastSendAt, clock.now)
        XCTAssertEqual(core.scheduledSendDelay, core.currentSendDelay, "rows left: chained send")
    }

    func testOutcomeEffects() async {
        let core = await running()
        await store.setRows([("SessionV2", "ok", "upsert"), ("SessionV2", "conf", "upsert"),
                             ("SessionV2", "tmp", "upsert"), ("SessionV2", "bad", "upsert")])
        transport.outcomes = { [clock] _ in
            [.success(SyncRecordID(type: "SessionV2", id: "ok")),
             .conflict(SyncRecordID(type: "SessionV2", id: "conf"),
                       serverRecord: PortableRecord(id: SyncRecordID(type: "SessionV2", id: "conf"), fields: [:], updatedAt: clock.now)),
             .transientFailure(SyncRecordID(type: "SessionV2", id: "tmp"), retryAfter: nil),
             .permanentFailure(SyncRecordID(type: "SessionV2", id: "bad"), reason: "nope")]
        }
        await core.sendNow(trigger: .manual)
        let left = await store.rows.map(\.recordId).sorted()
        XCTAssertEqual(left, ["conf", "tmp"])
        XCTAssertEqual(log.merged, ["SessionV2:conf"], "the conflict's server copy is applied despite the echo stamp")
        XCTAssertEqual(core.totalReceived, 0, "a conflict echo is not counted as received")
        XCTAssertEqual(core.scheduledSendDelay, 10, "retry in 10 s")
    }

    func testRetryWaitsForTheThrottleGate() async {
        let core = await running()
        await store.setRows([("SessionV2", "a", "upsert")])
        transport.retryAfter = clock.now.addingTimeInterval(40)
        transport.outcomes = { b in b.records.map { .transientFailure($0.id, retryAfter: nil) } }
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(core.nextEarliestSendAt, clock.now.addingTimeInterval(40))
        XCTAssertEqual(core.scheduledSendDelay, 40.5)

        // Gate in the future: the next send waits for it.
        let sentBefore = transport.sent.count
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(transport.sent.count, sentBefore)
        XCTAssertEqual(core.scheduledSendDelay, 40.5)
    }

    func testThrownSendRetriesAndRaisesGateFromRetryAfter() async {
        let core = await running()
        await store.setRows([("SessionV2", "a", "upsert")])
        transport.sendError = CKErrorForTests.make(.requestRateLimited, retryAfter: 25)
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(core.nextEarliestSendAt, clock.now.addingTimeInterval(25))
        XCTAssertEqual(core.scheduledSendDelay, 25.5)
        let left = await store.rows.count
        XCTAssertEqual(left, 1)
    }

    func testChainedDelayTable() async {
        let core = makeCore()
        XCTAssertEqual(core.currentSendDelay, 15); XCTAssertEqual(core.throttleLabel, "1/3×")
        core.userOnSyncSheet = true
        XCTAssertEqual(core.currentSendDelay, 5); XCTAssertEqual(core.throttleLabel, "1×")
        core.isAppInBackground = true
        XCTAssertEqual(core.currentSendDelay, 20); XCTAssertEqual(core.throttleLabel, "1/4× (bg)")
    }

    func testPauseReschedulesAndResumeSendsSoon() async {
        let core = await running()
        await store.setRows([("SessionV2", "a", "upsert")])
        core.pause(for: 3_600)
        XCTAssertEqual(core.pausedUntil, clock.now.addingTimeInterval(3_600))
        await core.sendNow(trigger: .manual)
        XCTAssertTrue(transport.sent.isEmpty)
        XCTAssertEqual(core.scheduledSendDelay, 3_601)
        core.pause(for: 10)
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(core.scheduledSendDelay, 60, "never sooner than 60 s while paused")
        core.resume()
        XCTAssertNil(core.pausedUntil)
        XCTAssertEqual(core.scheduledSendDelay, 1)
        defaults.set(clock.now.timeIntervalSince1970 - 5, forKey: "cloudSync.v2.pausedUntil")
        XCTAssertNil(core.pausedUntil, "a past deadline reads as not paused")
    }

    /// Fix (R8): the post-stop hold neither overwrites nor clears a user pause.
    func testPostStopHoldIsSeparateFromTheUserPause() async {
        let core = await running()
        core.pause(for: 6 * 3_600)
        core.holdSends(for: 60)
        XCTAssertEqual(core.pausedUntil, clock.now.addingTimeInterval(6 * 3_600), "the hold doesn't shorten the pause")
        core.releaseSendHold()
        XCTAssertEqual(core.pausedUntil, clock.now.addingTimeInterval(6 * 3_600), "releasing the hold keeps the pause")
        XCTAssertNil(core.sendHoldUntil)

        core.resume()
        await store.setRows([("SessionV2", "a", "upsert")])
        core.holdSends(for: 60)
        await core.sendNow(trigger: .manual)
        XCTAssertTrue(transport.sent.isEmpty, "the hold holds sends")
        XCTAssertEqual(core.scheduledSendDelay, 61)
        XCTAssertNil(defaults.object(forKey: "cloudSync.v2.pausedUntil"), "the hold is not persisted")
        core.releaseSendHold()
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(transport.sent.count, 1)
    }

    func testNotRunningOrEmptyDoesNothing() async {
        let core = makeCore()
        await store.setRows([("SessionV2", "a", "upsert")])
        await core.sendNow(trigger: .manual)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    // MARK: Inbound (scenario 10)

    func testInboundFilters() async {
        let core = await running()
        await store.setRows([("SessionV2", "mine", "upsert")])
        transport.outcomes = { _ in [] }
        await core.sendNow(trigger: .manual)   // stamps SessionV2:mine in the echo map

        await core.applyInOrder(SyncInboundBatch(records: [rec("SessionV2", "mine"), rec("SessionV2", "v2", mcv: 2),
                                                           rec("SessionV9", "x")]))
        XCTAssertTrue(log.merged.isEmpty)
        XCTAssertEqual(posts, 0, "nothing applied, nothing posted")
        XCTAssertEqual(core.totalReceived, 3)

        clock.now = clock.now.addingTimeInterval(31)
        await core.applyInOrder(SyncInboundBatch(records: [rec("SessionV2", "mine")],
                                                 deletes: [SyncRecordID(type: "FolderV2", id: "f"), SyncRecordID(type: "Nope", id: "y")]))
        XCTAssertEqual(log.merged, ["SessionV2:mine"], "echo window is 30 s")
        XCTAssertEqual(log.deleted, ["FolderV2:f"])
        XCTAssertEqual(posts, 1)
    }

    func testRowsOfADisabledCategoryStayQueuedAndUnsent() async {
        let core = await running()
        await store.setRows([("SessionV2", "a", "upsert"), ("MessageV2", "m", "delete")])
        UploadPolicy.setEnabled(.chatSessions, false)
        await core.sendNow(trigger: .manual)
        XCTAssertTrue(transport.sent.isEmpty, "queued before the switch went off, still not sent")
        let left = await store.rows.map(\.recordId)
        XCTAssertEqual(left, ["a", "m"], "kept for when the switch comes back on")

        UploadPolicy.setEnabled(.chatSessions, true)
        await core.sendNow(trigger: .manual)
        XCTAssertEqual(transport.sent.first?.records.map(\.id.recordName), ["SessionV2:a"])
        XCTAssertEqual(transport.sent.first?.deletes.map(\.recordName), ["MessageV2:m"])
    }

    func testDisabledCategoryIsNeitherMergedNorDeleted() async {
        let core = await running()
        UploadPolicy.setEnabled(.chatSessions, false)
        await core.applyInOrder(SyncInboundBatch(records: [rec("SessionV2", "s")], deletes: [SyncRecordID(type: "FolderV2", id: "f")]))
        XCTAssertTrue(log.merged.isEmpty)
        XCTAssertTrue(log.deleted.isEmpty)
    }

    func testInboundBatchesApplyInArrivalOrder() async {
        let core = await running()
        let first = (0..<60).map { rec("MessageV2", "a\($0)") }
        transport.handler?(SyncInboundBatch(records: first))
        transport.handler?(SyncInboundBatch(deletes: [SyncRecordID(type: "MessageV2", id: "a59")]))
        await core.waitForInbound()
        XCTAssertEqual(log.merged.count, 60)
        XCTAssertEqual(log.merged.last, "MessageV2:a59")
        XCTAssertEqual(log.deleted, ["MessageV2:a59"], "the delete ran after every record of the earlier batch")
    }

    /// Force Pull replays even records this device sent seconds ago (the
    /// local copy was just cleared).
    func testForcePullReplayIgnoresTheEchoMap() async {
        let core = await running()
        await store.setRows([("MessageV2", "m1", "upsert")])
        await core.sendNow(trigger: .manual)
        await core.applyPortables([rec("MessageV2", "m1")], transportName: "ForcePull")
        XCTAssertEqual(log.merged, ["MessageV2:m1"])
    }

    func testFetchNowProcessesTheTransportBatch() async {
        let core = await running()
        transport.fetchBatch = SyncInboundBatch(records: [rec("FolderV2", "f1")])
        await core.fetchNow(trigger: .manual)
        XCTAssertEqual(log.merged, ["FolderV2:f1"])
        XCTAssertEqual(core.lastFetchAt, clock.now)
    }

    func testHydratorRegistry() {
        XCTAssertEqual(hydrators.registeredRecordTypes, ["FolderV2", "MessageV2", "SessionV2"])
        XCTAssertTrue(hydrators.hasBuilder(recordType: "SessionV2"))
        XCTAssertFalse(hydrators.hasBuilder(recordType: "SkillV2"))
    }
}

enum CKErrorForTests {
    static func make(_ code: CKError.Code, retryAfter: Double) -> Error {
        CKError(code, userInfo: [CKErrorRetryAfterKey: NSNumber(value: retryAfter)])
    }
}

// MARK: - Change tracking

final class TrackerClock: @unchecked Sendable {
    var now = Date()
}

/// Mount routing, the tracker's 30 s drop and ledger drain, the skills
/// notifier and the dirty scanner (scenarios 14, 15).
@MainActor
final class SyncChangeTrackingTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sync-tracking-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testMountRouting() {
        let base = URL(fileURLWithPath: "/private/var/x/SenkoChat/senko")
        let changes = [
            RuntimeMountObserver.Change(path: base.path + "/sess-1_A/workspace/a.txt", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/sess-1_A/attachments/b.png", deleted: true),
            RuntimeMountObserver.Change(path: base.path + "/skills/k/SKILL.md", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/bad id/workspace/c.txt", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/s2/memory/d.md", deleted: false),
            RuntimeMountObserver.Change(path: "/elsewhere/s3/workspace/e.txt", deleted: false),
        ]
        let routed = SessionMountChangeRouter.route(changes, resolvedBase: base, observedAtNs: 7)
        XCTAssertTrue(routed.touchesSkills)
        XCTAssertEqual(routed.sessionChanges.map { "\($0.sid) \($0.op) \($0.tsNs)" }, ["sess-1_A 0 7", "sess-1_A 1 7"])
    }

    func testUnverifiedWriteIsDroppedAfterThirtySecondsAndDrainMarksLedger() async throws {
        let clock = TrackerClock()
        let tracker = SessionFileChangeTracker(now: { clock.now })
        let sid = "s1"
        let ws = dir.appendingPathComponent("\(sid)/workspace")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        let stale = ws.appendingPathComponent("stale.txt")
        try Data("x".utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: clock.now.addingTimeInterval(-3_600)], ofItemAtPath: stale.path)
        await tracker.recordBatch([(sid: sid, rawPath: "/var/senko/workspace/stale.txt", op: 0, tsNs: 1),
                                   (sid: sid, rawPath: "/var/senko/workspace/v.txt", op: 0, tsNs: 1)], senkoBaseURL: dir)
        await tracker.recordBatch([(sid: sid, rawPath: "/var/senko/browser/shot.png", op: 1, tsNs: 2)],
                                  senkoBaseURL: dir, verified: true)
        let store = FakeCoreStore()
        await tracker.drainIntoLedger(senkoBaseURL: dir, store: store)
        let marks = await store.marks
        XCTAssertEqual(marks.sorted(), ["SessionFile:s1:browser/shot.png:delete", "SessionFile:s1:workspace/v.txt:upsert"])

        clock.now = clock.now.addingTimeInterval(31)
        let drained = await tracker.drainAllWithMtimeFilter(senkoBaseURL: dir)
        XCTAssertTrue(drained.isEmpty)
        let left = await tracker.drainSession(sid)
        XCTAssertTrue(left.isEmpty, "the stale unverified write was dropped after 30 s")
    }

    func testSkillsNotifierRescansOnceWhenOwed() {
        var rescans = 0
        let notifier = SkillFilesystemNotifier(rescan: { rescans += 1 })
        notifier.drainIfDirty(reason: "nothing owed")
        XCTAssertEqual(rescans, 0)
        notifier.markDirty()
        notifier.markDirty()
        notifier.drainIfDirty(reason: "turn end")
        notifier.drainIfDirty(reason: "again")
        XCTAssertEqual(rescans, 1)
    }

    // MARK: Scanner

    private final class ScanLog: @unchecked Sendable {
        var marks: [String] = []
        var orphans: [String] = []
        var mcpScans = 0
        var known: Set<String> = []
    }

    private func touch(_ url: URL, _ date: Date, _ text: String = "x") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { try Data(text.utf8).write(to: url) }
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func scanner(_ log: ScanLog, now: Date) -> SyncDirtyScanner {
        Self.makeScanner(log, now: now, dir: dir)
    }

    /// Built outside the main actor: the scanner calls these closures from
    /// background tasks.
    private nonisolated static func makeScanner(_ log: ScanLog, now: Date, dir: URL) -> SyncDirtyScanner {
        SyncDirtyScanner(environment: SyncDirtyScanner.Environment(
            skillsDirectory: dir.appendingPathComponent("skills"),
            memoryDirectory: dir.appendingPathComponent("memory"),
            providerConfigURL: dir.appendingPathComponent("provider-config.json"),
            envVarsURL: dir.appendingPathComponent("env-vars.json"),
            mcpFileURL: dir.appendingPathComponent("mcp.json"),
            isExcludedDirectory: { $0 == "node_modules" },
            now: { now },
            mark: { type, id in log.marks.append("\(type):\(id)") },
            knownSkillIds: { log.known },
            reconcileOrphanSkill: { id in log.orphans.append(id) },
            scanMCP: { log.mcpScans += 1 }))
    }

    func testScannerBaselinesThenMarksForwardMovesOnly() async throws {
        let now = Date()
        let t0 = now.addingTimeInterval(-600)
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: now)
        let old = fmt.string(from: now.addingTimeInterval(-40 * 86_400))
        try touch(dir.appendingPathComponent("skills/k1/SKILL.md"), t0)
        try touch(dir.appendingPathComponent("skills/k1/node_modules/dep.js"), t0)
        try touch(dir.appendingPathComponent("skills/k2/SKILL.md"), t0)
        try touch(dir.appendingPathComponent("provider-config.json"), t0)
        try touch(dir.appendingPathComponent("env-vars.json"), t0)
        try touch(dir.appendingPathComponent("mcp.json"), t0)
        try touch(dir.appendingPathComponent("memory/GLOBAL.md"), t0)
        try touch(dir.appendingPathComponent("memory/\(today).md"), t0)
        try touch(dir.appendingPathComponent("memory/\(old).md"), t0)
        let log = ScanLog()
        log.known = ["k1"]
        let s = scanner(log, now: now)

        await s.scanOnce()
        XCTAssertTrue(log.marks.isEmpty, "first scan records baselines only")
        XCTAssertEqual(log.orphans, ["k2"])
        XCTAssertEqual(log.mcpScans, 1, "MCP is rescanned on first sighting")

        let t1 = t0.addingTimeInterval(60)
        try touch(dir.appendingPathComponent("skills/k1/SKILL.md"), t1)
        try touch(dir.appendingPathComponent("skills/k2/node_modules/x.js"), t1)   // excluded: no mark
        try touch(dir.appendingPathComponent("provider-config.json"), t1)
        try touch(dir.appendingPathComponent("mcp.json"), t1)
        try touch(dir.appendingPathComponent("memory/\(today).md"), t1)
        try touch(dir.appendingPathComponent("memory/\(old).md"), t1)              // outside 30 days
        try touch(dir.appendingPathComponent("memory/GLOBAL.md"), t0.addingTimeInterval(-60))  // backwards
        await s.scanOnce()
        XCTAssertEqual(log.marks.sorted(), ["MemoryDailyV2:\(today)", "ProviderConfig:provider-config", "Skill:k1"])
        XCTAssertEqual(log.mcpScans, 2)

        try touch(dir.appendingPathComponent("memory/GLOBAL.md"), t0)   // forward again from the lowered baseline
        await s.scanOnce()
        XCTAssertEqual(log.marks.last, "MemoryGlobalV2:memory-global")
    }

    /// Review fix (PR #519): hidden folders such as `.backup` are never
    /// treated as skills (not reconciled, not marked).
    func testHiddenSkillFoldersAreIgnored() async throws {
        let now = Date()
        let t0 = now.addingTimeInterval(-600)
        try touch(dir.appendingPathComponent("skills/.backup/SKILL.md"), t0)
        try touch(dir.appendingPathComponent("skills/real/SKILL.md"), t0)
        let log = ScanLog()
        let s = scanner(log, now: now)
        await s.scanOnce()
        try touch(dir.appendingPathComponent("skills/.backup/SKILL.md"), t0.addingTimeInterval(60))
        try touch(dir.appendingPathComponent("skills/real/SKILL.md"), t0.addingTimeInterval(60))
        await s.scanOnce()
        XCTAssertEqual(Set(log.orphans), ["real"], "the fake store never learns ids, so real is reconciled each scan")
        XCTAssertEqual(log.marks, ["Skill:real"])
    }

    func testOverlappingScansAreSkipped() async {
        let log = ScanLog()
        let s = scanner(log, now: Date())
        async let a = s.scanOnce()
        async let b = s.scanOnce()
        let ran = await [a, b]
        XCTAssertTrue(ran.contains(true))
    }
}
