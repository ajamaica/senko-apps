import CloudKit
import XCTest
@testable import Senko

// MARK: - Fakes

/// CKSyncEngine stand-in: hands batches to a scripted responder and replays
/// scripted fetch events.
@MainActor
final class FakeSyncEngine: SyncEngineControlling {
    weak var sink: SyncEngineEventSink?
    let generation: Int
    var pendingSaves: [CKRecord.ID] = []
    var pendingDeletes: [CKRecord.ID] = []
    var removedSaves: [CKRecord.ID] = []
    var zoneSaves: [String] = []
    var removeAllCount = 0
    var batches: [SyncEngineBatch] = []
    var respond: (SyncEngineBatch) -> SyncEngineEvent = { .sent(saved: $0.saves, failedSaves: [], deleted: $0.deletes, failedDeletes: []) }
    var sendError: Error?
    var throwBeforeBatching = false
    var holdSend = false
    var heldSend: CheckedContinuation<Void, Never>?
    var fetchEvents: [SyncEngineEvent] = []
    var fetchError: Error?
    var fetchCount = 0

    init(sink: SyncEngineEventSink, generation: Int) {
        self.sink = sink
        self.generation = generation
    }

    func addPendingZoneSaves(_ zoneNames: [String]) { zoneSaves += zoneNames }
    func addPendingSaves(_ ids: [CKRecord.ID]) { pendingSaves += ids }
    func addPendingDeletes(_ ids: [CKRecord.ID]) { pendingDeletes += ids }
    func removePendingSaves(_ ids: [CKRecord.ID]) {
        removedSaves += ids
        pendingSaves.removeAll { ids.contains($0) }
    }
    func removeAllPendingRecordChanges() {
        removeAllCount += 1
        pendingSaves.removeAll()
        pendingDeletes.removeAll()
    }

    func sendChanges() async throws {
        if holdSend { await withCheckedContinuation { heldSend = $0 } }
        if throwBeforeBatching, let sendError { throw sendError }
        sink?.engineEvent(.willSend, generation: generation)
        var loops = 0
        while loops < 50, let batch = sink?.engineNextBatch(generation: generation) {
            loops += 1
            batches.append(batch)
            sink?.engineEvent(respond(batch), generation: generation)
        }
        if let sendError { throw sendError }
    }

    func fetchChanges() async throws {
        fetchCount += 1
        for event in fetchEvents { sink?.engineEvent(event, generation: generation) }
        if let fetchError { throw fetchError }
    }
}

final class FakeCloudDatabase: SyncCloudDatabase, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [SyncQueryRequest] = []
    var recordsByType: [String: [CKRecord]] = [:]
    var errorsByType: [String: Error] = [:]
    /// Every page claims there is another one.
    var endlessCursor = false

    var requests: [SyncQueryRequest] { lock.withLock { _requests } }

    func saveZones(_ zoneNames: [String]) async -> [String: Error] { [:] }

    func queryPage(_ request: SyncQueryRequest, cursor: SyncQueryCursor?) async throws -> SyncQueryPage {
        let (records, error, endless): ([CKRecord], Error?, Bool) = lock.withLock {
            _requests.append(request)
            return (recordsByType[request.recordType] ?? [], errorsByType[request.recordType], endlessCursor)
        }
        if let error { throw error }
        return SyncQueryPage(records: records, cursor: endless ? SyncQueryCursor(value: NSObject()) : nil)
    }
}

final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 2_000_000_000)
}

actor PushedLog {
    var names: [String] = []
    func add(_ more: [String]) { names += more }
}

// MARK: - Tests

/// The CloudKit transport against a fake engine and database
/// (icloud-sync spec §4; scenarios 6–8 plus the S2 bug fixes).
@MainActor
final class CloudKitTransportTests: XCTestCase {
    typealias T = ICloudSharedZoneTransport

    private var dir: URL!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private let clock = TestClock()
    private let db = FakeCloudDatabase()
    private let pushed = PushedLog()
    private var engines: [FakeSyncEngine] = []
    private var states: [Data?] = []
    private var inbound: [SyncInboundBatch] = []
    private var providerReady = true

    override func setUp() async throws {
        SyncedTypesBootstrap.registerAll()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ck-transport-\(UUID().uuidString)")
        suiteName = "ck-transport-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        SyncRecordCache.waitForWrites()
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private var engine: FakeSyncEngine { engines.last! }

    private func makeTransport() -> T {
        let clock = clock
        let pushed = pushed
        let deps = T.Dependencies(
            database: db,
            makeEngine: { [unowned self] state, sink, generation in
                let engine = FakeSyncEngine(sink: sink, generation: generation)
                self.engines.append(engine)
                self.states.append(state)
                return engine
            },
            stateDirectory: dir, defaults: defaults,
            markPushed: { names in await pushed.add(names) },
            providerDatabaseReady: { [unowned self] in self.providerReady },
            now: { clock.now }, runsPoll: false, cacheFlushDelay: 0)
        let transport = T(dependencies: deps)
        transport.observe { [unowned self] batch in self.inbound.append(batch) }
        return transport
    }

    private func started() async throws -> T {
        let t = makeTransport()
        try await t.start()
        return t
    }

    private func portable(_ type: String, _ id: String, _ fields: [String: PortableFieldValue] = [:]) -> PortableRecord {
        PortableRecord(id: SyncRecordID(type: type, id: id), fields: fields, updatedAt: clock.now)
    }

    private func ckError(_ code: CKError.Code, _ info: [String: Any] = [:]) -> CKError {
        CKError(code, userInfo: info)
    }

    // MARK: Start / stop

    func testStartRegistersZonesClearsLeftoversAndIsIdempotent() async throws {
        let t = try await started()
        try await t.start()
        XCTAssertEqual(engines.count, 1)
        XCTAssertEqual(engine.zoneSaves, ["senko-shared", "senko-devices", "senko-secrets"])
        XCTAssertEqual(engine.removeAllCount, 1)
        XCTAssertEqual(t.name, "iCloud")
        XCTAssertFalse(t.capabilities.contains(.pushObserve))
        XCTAssertTrue(t.capabilities.contains([.deltaFetch, .assets, .persistence, .conflictDetection]))
    }

    func testNotStartedErrors() async {
        let t = makeTransport()
        do { _ = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "a")]), trigger: .manual); XCTFail() }
        catch { XCTAssertEqual(error as? SyncTransportError, .notStarted) }
        do { _ = try await t.fetchChanges(trigger: .manual); XCTFail() }
        catch { XCTAssertEqual(error as? SyncTransportError, .notStarted) }
    }

    // MARK: Send and outcomes (§4.2, §4.7)

    func testSuccessfulSendCachesEchoesAndRecordsPushed() async throws {
        let t = try await started()
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "s1"), portable("SyncDeviceV2", "d1")],
                                                          deletes: [SyncRecordID(type: "MessageV2", id: "m1")]),
                                        trigger: .manual)
        XCTAssertEqual(outcomes.map(\.id.recordName).sorted(), ["MessageV2:m1", "SessionV2:s1", "SyncDeviceV2:d1"])
        XCTAssertTrue(outcomes.allSatisfy { if case .success = $0 { return true } else { return false } })
        XCTAssertEqual(defaults.integer(forKey: "cloudSync.v2.pushedCumulative"), 2)
        XCTAssertEqual(t.cache.count, 2)
        for _ in 0..<20 where await pushed.names.count < 2 { await Task.yield() }
        let names = await pushed.names
        XCTAssertEqual(names.sorted(), ["SessionV2:s1", "SyncDeviceV2:d1"])

        // Inbound: own echo within 30 s skipped, foreign zones ignored, deletions from any zone accepted.
        let echo = CKWire.record("SessionV2", "s1")
        let other = CKWire.record("SessionV2", "s2")
        other["sessionId"] = "s2" as CKRecordValue
        let foreign = CKWire.record("SessionV2", "s3", zone: "device-abc")
        let delID = CKRecord.ID(recordName: "MessageV2:x:y", zoneID: CKRecordZone.ID(zoneName: "minis-shared"))
        t.engineEvent(.fetched(modified: [echo, other, foreign], deleted: [delID]), generation: 1)
        XCTAssertEqual(inbound.flatMap(\.records).map(\.id.recordName), ["SessionV2:s2"])
        XCTAssertEqual(inbound.flatMap(\.deletes), [SyncRecordID(type: "MessageV2", id: "x:y")])

        clock.now = clock.now.addingTimeInterval(31)
        inbound = []
        t.engineEvent(.fetched(modified: [echo], deleted: []), generation: 1)
        XCTAssertEqual(inbound.flatMap(\.records).count, 1, "echo window is 30 s")
    }

    /// Fix: the conflict retry replays the local write onto the server copy,
    /// so a removed field (an unpin) stays removed and stale cached values
    /// never overwrite newer server-only fields.
    func testConflictRetryReplaysLocalWriteIncludingRemovals() async throws {
        let t = try await started()
        let server = CKWire.record("SessionV2", "s1")
        server["pinnedAt"] = Date(timeIntervalSince1970: 5) as CKRecordValue
        server["futureField"] = "newer build" as CKRecordValue
        server["title"] = "server" as CKRecordValue
        var first = true
        engine.respond = { batch in
            if first {
                first = false
                let err = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])
                return .sent(saved: [], failedSaves: batch.saves.map { (record: $0, error: err) }, deleted: [], failedDeletes: [])
            }
            return .sent(saved: batch.saves, failedSaves: [], deleted: [], failedDeletes: [])
        }
        let local = portable("SessionV2", "s1", ["title": .string("local"), "pinnedAt": .null])
        let outcomes = try await t.send(SyncOutboundBatch(records: [local]), trigger: .manual)
        guard outcomes.count == 2, case .conflict(_, let serverPortable) = outcomes[0], case .success = outcomes[1] else {
            return XCTFail("\(outcomes)")
        }
        XCTAssertEqual(serverPortable.string("title"), "server")
        let retried = try XCTUnwrap(engine.batches.last?.saves.first)
        XCTAssertTrue(retried === server)
        XCTAssertNil(retried["pinnedAt"], "the local unpin survives the conflict")
        XCTAssertEqual(retried["title"] as? String, "local")
        XCTAssertEqual(retried["futureField"] as? String, "newer build")
    }

    func testUnknownItemRecreatesOnceThenPermanent() async throws {
        let t = try await started()
        engine.respond = { batch in
            .sent(saved: [], failedSaves: batch.saves.map { (record: $0, error: CKError(.unknownItem)) }, deleted: [], failedDeletes: [])
        }
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("FolderV2", "f1", ["name": .string("A")])]),
                                        trigger: .manual)
        guard outcomes.count == 2, case .transientFailure = outcomes[0], case .permanentFailure = outcomes[1] else {
            return XCTFail("\(outcomes)")
        }
        XCTAssertEqual(engine.batches.count, 2)
        XCTAssertNil(engine.batches[1].saves[0].recordChangeTag)
        XCTAssertEqual(engine.batches[1].saves[0]["name"] as? String, "A")
    }

    func testTransientIsRequeuedNotRetriedInPassAndRaisesThrottle() async throws {
        let t = try await started()
        engine.respond = { batch in
            let err = CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: NSNumber(value: 30)])
            return .sent(saved: [], failedSaves: batch.saves.map { (record: $0, error: err) }, deleted: [], failedDeletes: [])
        }
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "s1")]), trigger: .manual)
        guard case .transientFailure(_, let wait) = outcomes.first else { return XCTFail("\(outcomes)") }
        XCTAssertEqual(wait, 30)
        XCTAssertEqual(engine.batches.count, 1, "no hot retry inside one pass")
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(30))
        XCTAssertEqual(engine.pendingSaves.filter { $0.recordName == "SessionV2:s1" }.count, 2, "re-registered")
    }

    func testZoneNotFoundRequeuesZoneSave() async throws {
        let t = try await started()
        engine.zoneSaves = []
        engine.respond = { batch in
            .sent(saved: [], failedSaves: batch.saves.map { (record: $0, error: CKError(.zoneNotFound)) }, deleted: [], failedDeletes: [])
        }
        _ = try await t.send(SyncOutboundBatch(records: [portable("SyncDeviceV2", "d")]), trigger: .manual)
        XCTAssertEqual(engine.zoneSaves, ["senko-devices"])
    }

    func testDeleteOfMissingRecordIsSuccess() async throws {
        let t = try await started()
        engine.respond = { batch in
            .sent(saved: [], failedSaves: [], deleted: [], failedDeletes: batch.deletes.map { (id: $0, error: CKError(.unknownItem)) })
        }
        let outcomes = try await t.delete([SyncRecordID(type: "MessageV2", id: "gone")], trigger: .manual)
        guard case .success = outcomes.first else { return XCTFail("\(outcomes)") }
    }

    func testEngineErrorDropsUnsentSavesRaisesThrottleAndThrows() async throws {
        let t = try await started()
        engine.throwBeforeBatching = true
        engine.sendError = CKError(.networkFailure, userInfo: [CKErrorRetryAfterKey: NSNumber(value: 12)])
        do {
            _ = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "a"), portable("SessionV2", "b")]),
                                 trigger: .manual)
            XCTFail("no outcomes → the error is thrown")
        } catch {
            XCTAssertEqual((error as? CKError)?.code, .networkFailure)
        }
        XCTAssertEqual(engine.removedSaves.map(\.recordName).sorted(), ["SessionV2:a", "SessionV2:b"])
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(12))

        // A smaller later retry-after never lowers the deadline; garbage values are ignored.
        engine.sendError = CKError(.serviceUnavailable, userInfo: [CKErrorRetryAfterKey: NSNumber(value: 1)])
        _ = try? await t.send(SyncOutboundBatch(records: [portable("SessionV2", "a")]), trigger: .manual)
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(12))
        XCTAssertNil(T.sanitizedRetryAfter(.nan))
        XCTAssertNil(T.sanitizedRetryAfter(-5))
        XCTAssertNil(T.sanitizedRetryAfter(.infinity))
        XCTAssertEqual(T.sanitizedRetryAfter(1e12), 86_400)
    }

    func testEngineErrorWithOutcomesReturnsThem() async throws {
        let t = try await started()
        engine.sendError = CKError(.partialFailure)
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "a")]), trigger: .manual)
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertTrue(engine.removedSaves.isEmpty, "partialFailure keeps queued saves")
    }

    func testSendInFlightAndStopDuringSend() async throws {
        let t = try await started()
        engine.holdSend = true
        let first = Task { try await t.send(SyncOutboundBatch(records: [self.portable("SessionV2", "a")]), trigger: .manual) }
        for _ in 0..<100 where engine.heldSend == nil { await Task.yield() }
        do { _ = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "b")]), trigger: .manual); XCTFail() }
        catch { XCTAssertEqual(error as? SyncTransportError, .sendInFlight) }
        t.stop()
        do { _ = try await first.value; XCTFail() }
        catch { XCTAssertEqual(error as? SyncTransportError, .notStarted, "stop ends the wait; the engine is still busy") }
        XCTAssertFalse(t.isStarted)
        engine.heldSend?.resume()
    }

    func testEngineBatchesPutDeletesFirst() async throws {
        let t = try await started()
        let deletes = (0..<250).map { SyncRecordID(type: "MessageV2", id: "d\($0)") }
        let records = (0..<10).map { portable("MessageV2", "r\($0)") }
        let outcomes = try await t.send(SyncOutboundBatch(records: records, deletes: deletes), trigger: .manual)
        XCTAssertEqual(outcomes.count, 260)
        XCTAssertEqual(engine.batches.map { "\($0.deletes.count)/\($0.saves.count)" }, ["200/0", "50/10"])
    }

    func testDuplicateUnmappedAndInvalidAreSkipped() async throws {
        let t = try await started()
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "a"), portable("SessionV2", "a"),
                                                                    portable("Session", "x"), portable("SessionV2", "")]),
                                        trigger: .manual)
        XCTAssertEqual(outcomes.map(\.id.recordName), ["SessionV2:a"])
    }

    // MARK: Fetch (§4.5, §4.8)

    private func sessionRecord(_ id: String, zone: String = "senko-shared") -> CKRecord {
        let r = CKWire.record("SessionV2", id, zone: zone)
        r["sessionId"] = id as CKRecordValue
        return r
    }

    func testFetchChangesReturnsWhatArrived() async throws {
        let t = try await started()
        let records = (0..<60).map { sessionRecord("s\($0)") } + [sessionRecord("v1", zone: "device-x")]
        let del = CKRecord.ID(recordName: "MessageV2:m1", zoneID: CKRecordZone.ID(zoneName: "senko-shared"))
        let bad = CKRecord.ID(recordName: "nocolon", zoneID: CKRecordZone.ID(zoneName: "senko-shared"))
        engine.fetchEvents = [.fetched(modified: records, deleted: [del, bad])]
        let batch = try await t.fetchChanges(trigger: .manual)
        XCTAssertEqual(batch.records.count, 60)
        XCTAssertEqual(batch.deletes, [SyncRecordID(type: "MessageV2", id: "m1")])
        XCTAssertTrue(inbound.isEmpty, "an explicit fetch returns its records instead of delivering them twice")
    }

    /// Fix: records that arrived before a fetch failed are still delivered
    /// (the engine's change token may already be past them).
    func testFailedFetchDeliversWhatArrivedInChunks() async throws {
        let t = try await started()
        engine.fetchEvents = [.fetched(modified: (0..<60).map { sessionRecord("s\($0)") },
                                       deleted: [CKRecord.ID(recordName: "SessionV2:z", zoneID: CKRecordZone.ID(zoneName: "senko-shared"))])]
        engine.fetchError = CKError(.networkFailure)
        do { _ = try await t.fetchChanges(trigger: .manual); XCTFail() } catch {}
        XCTAssertEqual(inbound.map { "\($0.records.count)/\($0.deletes.count)" }, ["50/0", "10/0", "0/1"])
    }

    func testFullFetchDeletesStateAndIgnoresTheOldEngine() async throws {
        let t = try await started()
        t.engineEvent(.stateUpdate(Data("{\"v\":1}".utf8)), generation: 1)
        let stateURL = dir.appendingPathComponent("state-v2.bin")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stateURL.path))
        _ = try await t.fullFetch(trigger: .manual)
        XCTAssertEqual(engines.count, 2)
        XCTAssertNil(states[1] ?? nil, "the new engine starts without state")
        t.engineEvent(.stateUpdate(Data("{\"v\":2}".utf8)), generation: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path), "a stale engine can't write state")
        XCTAssertEqual(engines[1].fetchCount, 1)
    }

    func testCorruptStateFileStartsFresh() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0xFF, 0x00]).write(to: dir.appendingPathComponent("state-v2.bin"))
        _ = try await started()
        XCTAssertEqual(states.first ?? nil, Data([0xFF, 0x00]), "handed to the engine, which falls back to fresh")
    }

    func testAccountChangeClearsOnlyTheCache() async throws {
        let t = try await started()
        defaults.set(true, forKey: "cloudSync.v2.configAnchored.FolderV2")
        t.cache.store(sessionRecord("s1"))
        t.engineEvent(.accountChange, generation: 1)
        XCTAssertEqual(t.cache.count, 0)
        XCTAssertTrue(defaults.bool(forKey: "cloudSync.v2.configAnchored.FolderV2"))
    }

    // MARK: Record cache (§4.3)

    func testCacheEvictsTwentyPercentOverCap() {
        let cache = SyncRecordCache(fileURL: nil)
        for i in 0...5_000 { cache.store(CKWire.record("MessageV2", "m\(i)")) }
        XCTAssertEqual(cache.count, 4_001)
        XCTAssertNil(cache[CKWire.record("MessageV2", "m0").recordID], "oldest go first")
        XCTAssertNotNil(cache[CKWire.record("MessageV2", "m5000").recordID])
    }

    func testCacheFlushAndLoadRoundTrip() async {
        let url = dir.appendingPathComponent("etag-cache.plist")
        let cache = SyncRecordCache(fileURL: url, flushDelay: 0)
        let r = CKWire.record("FolderV2", "f1")
        r["name"] = "x" as CKRecordValue
        cache.store(r)
        cache.flushNow()
        SyncRecordCache.waitForWrites()
        let loaded = SyncRecordCache.read(url)
        XCTAssertEqual(loaded.records.map(\.recordID), [r.recordID])
        XCTAssertFalse(loaded.needsRewrite)
        XCTAssertNil(loaded.records.first?["name"], "only system fields are stored")

        // Live entries win over loaded ones.
        let fresh = SyncRecordCache(fileURL: nil)
        let live = CKWire.record("FolderV2", "f1")
        live["name"] = "live" as CKRecordValue
        fresh.store(live)
        fresh.merge(loaded)
        XCTAssertEqual(fresh[r.recordID]?["name"] as? String, "live")
    }

    func testCacheLoadDropsPoisonedCorruptAndMismatchedEntries() throws {
        let url = dir.appendingPathComponent("etag-cache.plist")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let good = CKWire.record("FolderV2", "ok")
        let poisoned = CKWire.record("FolderV2", "bad")
        poisoned["_schemaVersion"] = 1 as CKRecordValue
        let full = NSKeyedArchiver(requiringSecureCoding: true)
        poisoned.encode(with: full)
        full.finishEncoding()
        let entries: [String: Any] = [
            "FolderV2:ok": SyncRecordCache.archiveSystemFields(good),
            "FolderV2:bad": full.encodedData,
            "FolderV2:junk": Data([1, 2, 3]),
            "FolderV2:other": SyncRecordCache.archiveSystemFields(good),
            "FolderV2:notdata": "x",
        ]
        try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0).write(to: url)
        let loaded = SyncRecordCache.read(url)
        XCTAssertEqual(loaded.records.map(\.recordID.recordName), ["FolderV2:ok"])
        XCTAssertTrue(loaded.needsRewrite)

        try Data("not a plist".utf8).write(to: url)
        let corrupt = SyncRecordCache.read(url)
        XCTAssertTrue(corrupt.records.isEmpty)
        XCTAssertTrue(corrupt.needsRewrite)
        XCTAssertTrue(SyncRecordCache.read(dir.appendingPathComponent("missing.plist")).records.isEmpty)
    }

    // MARK: Poll (§4.6)

    func testPollDeliversAnchorsAndAsksForTokenFetch() async throws {
        let t = try await started()
        db.recordsByType["SessionV2"] = (0..<60).map { sessionRecord("s\($0)") }
        let folder = CKWire.record("FolderV2", "f1")
        folder["folderId"] = "f1" as CKRecordValue
        db.recordsByType["FolderV2"] = [folder]
        await t.runRecentPoll()
        XCTAssertEqual(db.requests.map(\.recordType), T.recentPollPlan.map(\.0))
        let sessionReq = try XCTUnwrap(db.requests.first)
        let comparison = try XCTUnwrap(sessionReq.predicate as? NSComparisonPredicate)
        XCTAssertEqual(comparison.leftExpression.keyPath, "createdAt")
        XCTAssertEqual(comparison.predicateOperatorType, .greaterThan)
        XCTAssertEqual(comparison.rightExpression.constantValue as? Date, clock.now.addingTimeInterval(-86_400))
        XCTAssertEqual(sessionReq.sortKey, "createdAt")
        XCTAssertEqual(sessionReq.limit, 200)
        XCTAssertEqual(db.requests.first { $0.recordType == "FolderV2" }?.predicate.predicateFormat, "TRUEPREDICATE")
        XCTAssertEqual(inbound.map(\.records.count), [50, 11])
        XCTAssertEqual(defaults.double(forKey: "cloudSync.v2.recentFetchLastAt"), clock.now.timeIntervalSince1970)
        XCTAssertEqual(defaults.object(forKey: "cloudSync.v2.configAnchorPendingCount.FolderV2") as? Int, 1)
        XCTAssertEqual(engine.fetchCount, 1)
        XCTAssertEqual(t.cache.count, 61)
        XCTAssertNil(t.retryAfter)
    }

    func testPollBackoffThrottleSkipAndReset() async throws {
        let t = try await started()
        db.errorsByType["MessageV2"] = CKError(.networkFailure)
        await t.runRecentPoll()
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(120))
        XCTAssertNil(defaults.object(forKey: "cloudSync.v2.configAnchorPendingCount.MessageV2"))

        let before = db.requests.count
        await t.runRecentPoll()
        XCTAssertEqual(db.requests.count, before, "skipped while throttled")

        clock.now = clock.now.addingTimeInterval(121)
        await t.runRecentPoll()
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(300), "second consecutive failure")

        clock.now = clock.now.addingTimeInterval(301)
        db.errorsByType = [:]
        await t.runRecentPoll()
        clock.now = clock.now.addingTimeInterval(1)
        db.errorsByType["MessageV2"] = CKError(.networkFailure)
        await t.runRecentPoll()
        XCTAssertEqual(t.retryAfter, clock.now.addingTimeInterval(120), "a clean run resets the count")
    }

    func testClosedProviderDatabaseNeverAnchorsProviderTypes() async throws {
        providerReady = false
        let t = try await started()
        await t.runRecentPoll()
        XCTAssertNil(defaults.object(forKey: "cloudSync.v2.configAnchorPendingCount.ProviderInstanceV3"))
        XCTAssertEqual(defaults.object(forKey: "cloudSync.v2.configAnchorPendingCount.EnvVarItem") as? Int, 0)
    }

    /// Fix: a last-poll time in the future (clock set back) no longer pushes
    /// the window start past now.
    func testFutureLastPollDoesNotHideRecords() {
        let now = clock.now
        defaults.set(now.timeIntervalSince1970 + 3_600, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "MessageV2", now: now, defaults: defaults), now.addingTimeInterval(-300))
        defaults.set(Double.nan, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "MessageV2", now: now, defaults: defaults), now.addingTimeInterval(-86_400))
    }

    // MARK: Force Pull (§4.9)

    func testForcePullQueriesSessionTypesAndThrows() async throws {
        let t = makeTransport()
        let m = CKWire.record("MessageV2", "m1")
        m["sessionId"] = "s1" as CKRecordValue
        db.recordsByType["MessageV2"] = [m, CKWire.record("Nope", "x")]
        let records = try await t.fetchSessionPortables(sessionId: "s1")
        XCTAssertEqual(records.map(\.id.recordName), ["MessageV2:m1"])
        XCTAssertEqual(db.requests.map(\.recordType), ["SessionV2", "MessageV2", "CompactMarkerV2"])
        XCTAssertEqual(db.requests.map(\.predicate.predicateFormat), Array(repeating: "sessionId == \"s1\"", count: 3))
        XCTAssertTrue(db.requests.allSatisfy { $0.zoneName == "senko-shared" && $0.sortKey == nil })
        XCTAssertEqual(t.cache.count, 2)

        db.errorsByType["CompactMarkerV2"] = CKError(.notAuthenticated)
        do { _ = try await t.fetchSessionPortables(sessionId: "s1"); XCTFail() }
        catch { XCTAssertEqual((error as? CKError)?.code, .notAuthenticated) }
    }

    // MARK: Re-seed (§8.3)

    func testSeedRunsOnceAndWaitsForInitialization() async {
        var calls = 0
        let first = await T.seedSenkoZonesIfNeeded(defaults: defaults) { calls += 1; return nil }
        XCTAssertFalse(first)
        XCTAssertFalse(defaults.bool(forKey: "cloudSync.v2.senkoZonesSeeded"))
        let second = await T.seedSenkoZonesIfNeeded(defaults: defaults) { calls += 1; return 3 }
        XCTAssertTrue(second)
        let third = await T.seedSenkoZonesIfNeeded(defaults: defaults) { calls += 1; return 3 }
        XCTAssertFalse(third)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(defaults.bool(forKey: "cloudSync.v2.senkoZonesSeeded"))
    }

    // MARK: Malformed input and numeric edges

    func testNumericEdges() throws {
        let r = CKWire.record("MessageV2", "m")
        r["big"] = NSNumber(value: Int64.max)
        r["frac"] = 1e300 as CKRecordValue
        r["syncSchemaVersion"] = 2.5 as CKRecordValue
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertEqual(p.unknownFields["big"], .int(Int.max))
        XCTAssertEqual(p.unknownFields["frac"], .double(1e300))
        XCTAssertEqual(p.schemaVersion, 1, "a non-integral schema version reads as the default")

        let a = CKWire.record("SessionFileV2", "s:workspace/a")
        a["asset"] = CKAsset(fileURL: URL(fileURLWithPath: "/dev/null"))
        a["asset_size"] = -10 as CKRecordValue
        XCTAssertEqual(T.estimatedRecordBytes(a), 4_096 + 750_000, "a negative size counts as unknown")
        a["asset_size"] = NSNumber(value: Int64.max)
        a["blob"] = Data(count: 10) as CKRecordValue
        XCTAssertEqual(T.estimatedRecordBytes(a), Int.max, "saturates")
        XCTAssertEqual(T.cutBatch(records: [a, a.copy() as! CKRecord], deletes: []).records.count, 1)
    }

    func testMalformedNamesAndKeysDontCrash() {
        XCTAssertNil(T.makeRecordID(recordName: "SessionV2:a\u{0}", zoneName: "senko-shared"))
        XCTAssertNil(T.makeRecordID(recordName: "_SessionV2:a", zoneName: "senko-shared"))
        XCTAssertNotNil(T.makeRecordID(recordName: "SessionV2:a", zoneName: "senko-shared"))
        let r = CKWire.record("SessionV2", "s")
        T.encode(PortableRecord(id: SyncRecordID(type: "SessionV2", id: "s"),
                                fields: ["recordID": .string("x"), "title": .string("ok")], updatedAt: Date()), onto: r)
        XCTAssertEqual(r["title"] as? String, "ok", "a reserved key is skipped, the rest is written")
        XCTAssertEqual(T.escapeForLog("a😀"), "\"a\\uD83D\\uDE00\"")
    }

    func testOversizeAssetReadsBackAsString() throws {
        let file = SyncTempFile.make(bytes: 3, name: "big.txt")
        try Data("[1]".utf8).write(to: file)
        let r = CKWire.record("MessageV2", "m")
        r["partsJsonAsset"] = CKAsset(fileURL: file)
        r["partsJson_inlineSize"] = 800_000 as CKRecordValue
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertEqual(p.fields["partsJson"], .string("[1]"))
        XCTAssertNotNil(p.assets["partsJsonAsset"])
    }

    // MARK: Review fixes (PR #516)

    /// A full fetch during a slow send ends the waiting send at once, so the
    /// core's send flag clears and the new engine can send.
    func testFullFetchDuringSlowSendEndsTheWaitingSend() async throws {
        let t = try await started()
        let oldEngine = engine
        oldEngine.holdSend = true
        let slow = Task { try await t.send(SyncOutboundBatch(records: [self.portable("SessionV2", "a")]), trigger: .manual) }
        for _ in 0..<100 where oldEngine.heldSend == nil { await Task.yield() }
        _ = try await t.fullFetch(trigger: .manual)
        do { _ = try await slow.value; XCTFail("the old send must end") }
        catch { XCTAssertEqual(error as? SyncTransportError, .notStarted) }
        XCTAssertFalse(engine === oldEngine)
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "b")]), trigger: .manual)
        XCTAssertEqual(outcomes.map(\.id.recordName), ["SessionV2:b"])
        oldEngine.heldSend?.resume()
    }

    /// Regression (found in S3): the engine-call wait must never miss its
    /// wake-up. Many quick sends and fetches in a row each finish; a lost
    /// wake-up fails here on the timeout instead of hanging the suite.
    func testEngineWaitNeverMissesItsWakeUp() async throws {
        let t = try await started()
        let done = expectation(description: "every send and fetch returned")
        Task { @MainActor in
            for i in 0..<300 {
                _ = try? await t.send(SyncOutboundBatch(records: [self.portable("SessionV2", "w\(i)")]), trigger: .manual)
                _ = try? await t.fetchChanges(trigger: .manual)
            }
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 60)
    }

    /// A stale success from a replaced engine doesn't drop the current send's
    /// portable record, so the conflict retry still replays the local unpin.
    func testStaleSuccessDoesNotTouchCurrentSend() async throws {
        let t = try await started()
        _ = try await t.fullFetch(trigger: .manual)
        let server = CKWire.record("SessionV2", "s1")
        server["pinnedAt"] = Date(timeIntervalSince1970: 5) as CKRecordValue
        var first = true
        engine.respond = { [unowned t] batch in
            if first {
                first = false
                // The old engine (generation 1) reports a late success for the same record.
                t.engineEvent(.sent(saved: [CKWire.record("SessionV2", "s1")], failedSaves: [], deleted: [], failedDeletes: []),
                              generation: 1)
                let err = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])
                return .sent(saved: [], failedSaves: batch.saves.map { (record: $0, error: err) }, deleted: [], failedDeletes: [])
            }
            return .sent(saved: batch.saves, failedSaves: [], deleted: [], failedDeletes: [])
        }
        let outcomes = try await t.send(SyncOutboundBatch(records: [portable("SessionV2", "s1", ["pinnedAt": .null])]),
                                        trigger: .manual)
        XCTAssertEqual(outcomes.count, 2, "the stale success is not counted for the current send")
        let retried = try XCTUnwrap(engine.batches.last?.saves.first)
        XCTAssertNil(retried["pinnedAt"], "the current portable still drives the retry")
    }

    /// A flush with nothing changed doesn't rewrite the file; replacing a copy
    /// with the same change tag isn't a change.
    func testQuietCacheIsNotRewritten() async throws {
        let url = dir.appendingPathComponent("etag-cache.plist")
        let cache = SyncRecordCache(fileURL: url, flushDelay: 0)
        let r = CKWire.record("FolderV2", "f1")
        cache.store(r)
        XCTAssertTrue(cache.isDirty)
        cache.flushNow()
        SyncRecordCache.waitForWrites()
        XCTAssertFalse(cache.isDirty)
        try FileManager.default.removeItem(at: url)

        cache.store(CKWire.record("FolderV2", "f1"))
        XCTAssertFalse(cache.isDirty, "same change tag")
        cache.scheduleFlush()
        try await Task.sleep(nanoseconds: 200_000_000)
        SyncRecordCache.waitForWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "nothing changed, nothing written")

        // Loading the file back is not a change either; a removal is.
        cache.store(CKWire.record("FolderV2", "f2"))
        cache.flushNow()
        SyncRecordCache.waitForWrites()
        let fresh = SyncRecordCache(fileURL: url, flushDelay: 0)
        fresh.merge(SyncRecordCache.read(url))
        XCTAssertEqual(fresh.count, 2)
        XCTAssertFalse(fresh.isDirty)
        fresh.remove(r.recordID)
        XCTAssertTrue(fresh.isDirty)
    }

    /// A query that hits the page limit with pages left throws, so Force Pull
    /// never replaces a transcript with a partial one.
    func testPageLimitWithPagesLeftThrows() async throws {
        db.endlessCursor = true
        let request = T.sessionPullRequests(sessionId: "s1")[1]
        do { _ = try await T.queryAndDecode(db, request, followCursors: true, maxPages: 3); XCTFail() }
        catch { XCTAssertEqual(error as? SyncTransportError, .queryIncomplete(recordType: "MessageV2", pages: 3)) }
        XCTAssertEqual(db.requests.count, 3)
        let single = try await T.queryAndDecode(db, request, followCursors: false)
        XCTAssertTrue(single.isEmpty, "a single-page poll query is not an error")

        let t = makeTransport()
        do { _ = try await t.fetchSessionPortables(sessionId: "s1"); XCTFail() }
        catch { XCTAssertNotNil(error as? SyncTransportError) }
    }
}
