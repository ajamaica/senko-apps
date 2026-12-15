import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class ModelsDevStoreTests: XCTestCase {
    private enum FetchFailure: Error { case offline }
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        var now = Date(timeIntervalSince1970: 100)
        var disk: ModelsDevStore.DiskEntry?
        var bundle: Data?
        var download: Result<Data?, Error> = .success(nil)
        var diskReads = 0, bundleReads = 0, fetches = 0
        var saved: [Data] = []
        var jobs: [@Sendable () async -> Void] = []
        var onSave: (@Sendable () -> Void)?
        func locked<T>(_ body: (State) -> T) -> T {
            lock.lock(); defer { lock.unlock() }; return body(self)
        }
        func store(ttl: TimeInterval = 10) -> ModelsDevStore {
            ModelsDevStore(ttl: ttl, clock: { self.locked { $0.now } }, disk: {
                self.locked { $0.diskReads += 1; return $0.disk }
            }, bundle: {
                self.locked { $0.bundleReads += 1; return $0.bundle }
            }, fetch: {
                try self.locked { $0.fetches += 1; return $0.download }.get()
            }, save: { data in
                let callback = self.locked { $0.saved.append(data); return $0.onSave }
                callback?()
            }, schedule: { work in self.locked { $0.jobs.append(work) } })
        }
        func runNext() async throws {
            let job = try XCTUnwrap(locked { $0.jobs.isEmpty ? nil : $0.jobs.removeFirst() })
            await job()
        }
    }
    private func data(_ version: Int) -> Data {
        Data("{\"p\":{\"id\":\"p\",\"models\":{\"m\":{\"id\":\"m\",\"limit\":{\"context\":\(version)},\"release_date\":\"2026-01-0\(version)\",\"reasoning_options\":[{\"type\":\"effort\",\"values\":[\"tier\(version)\"]}]}}}}".utf8)
    }
    private var model: LLMModel { LLMModel(id: "m", displayName: "m", provider: "Custom") }

    func testFreshDiskLoadsOnceAndAvoidsBundleAndNetwork() throws {
        let state = State(), bytes = data(1)
        state.disk = .init(data: bytes, modified: state.now)
        let store = state.store()
        for _ in 0..<3 { XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 1) }
        XCTAssertEqual(state.locked { $0.diskReads }, 1)
        XCTAssertEqual(state.locked { $0.bundleReads }, 0)
        XCTAssertTrue(state.locked { $0.jobs.isEmpty })
    }
    func testStaleDiskReturnsImmediatelyAndRefreshPublishesAllIndexes() async throws {
        let state = State()
        state.disk = .init(data: data(1), modified: .distantPast)
        state.download = .success(data(2))
        let store = state.store(), old = try XCTUnwrap(store.catalog())
        XCTAssertEqual(old.enrich(model).contextWindow, 1)
        XCTAssertEqual(state.locked { $0.fetches }, 0)
        try await state.runNext()
        let current = try XCTUnwrap(store.catalog())
        XCTAssertEqual(current.enrich(model).contextWindow, 2)
        XCTAssertEqual(current.enrich(model).reasoningEffortValues, ["tier2"])
        XCTAssertEqual(current.releases.byFullId["m"]?.context, 2)
        // Using the older snapshot after publication cannot stamp its indexes
        // with the new cache timestamp and poison future lookups.
        XCTAssertEqual(old.enrich(model).contextWindow, 1)
        XCTAssertEqual(old.releases.byFullId["m"]?.context, 1)
        XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 2)
        XCTAssertEqual(state.locked { $0.saved }, [data(2)])
    }
    func testInvalidDiskFallsBackToBundleAndSchedulesOneRefresh() async throws {
        let state = State(); state.disk = .init(data: Data("bad".utf8), modified: state.now)
        state.bundle = data(1); state.download = .success(data(2))
        let store = state.store()
        XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 1)
        XCTAssertEqual(state.locked { $0.bundleReads }, 1)
        XCTAssertEqual(state.locked { $0.jobs.count }, 1)
        try await state.runNext()
        XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 2)
    }
    func testMissingCachesReturnNilAndDoNotStartNetwork() {
        let state = State(), store = state.store()
        XCTAssertNil(store.catalog())
        XCTAssertTrue(state.locked { $0.jobs.isEmpty })
        state.locked { $0.bundle = Data("bad".utf8) }
        XCTAssertNil(store.catalog())
        XCTAssertTrue(state.locked { $0.jobs.isEmpty })
    }
    func testEmptyRegistryIsAValidCacheInsteadOfFallingBack() {
        let state = State(); state.disk = .init(data: Data("{}".utf8), modified: state.now); state.bundle = data(1)
        let store = state.store()
        XCTAssertEqual(store.catalog()?.enrich(model), model)
        XCTAssertEqual(state.locked { $0.bundleReads }, 0)
    }
    func testTTLBoundaryAndFutureTimestamp() {
        let state = State(); state.disk = .init(data: data(1), modified: state.now)
        let store = state.store(ttl: 10)
        XCTAssertNotNil(store.catalog())
        state.locked { $0.now.addTimeInterval(9.999) }
        XCTAssertNotNil(store.catalog()); XCTAssertTrue(state.locked { $0.jobs.isEmpty })
        state.locked { $0.now = Date(timeIntervalSince1970: 110) }
        XCTAssertNotNil(store.catalog()); XCTAssertEqual(state.locked { $0.jobs.count }, 1)
        let future = State(); future.disk = .init(data: data(1), modified: future.now.addingTimeInterval(1000))
        XCTAssertNotNil(future.store().catalog()); XCTAssertTrue(future.locked { $0.jobs.isEmpty })
    }
    func testFailedStaleRefreshKeepsOldSnapshotAndAllowsRetry() async throws {
        let state = State(); state.disk = .init(data: data(1), modified: .distantPast)
        state.download = .failure(FetchFailure.offline)
        let store = state.store(); XCTAssertNotNil(store.catalog())
        try await state.runNext()
        XCTAssertTrue(state.locked { $0.saved.isEmpty })
        XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 1)
        XCTAssertEqual(state.locked { $0.jobs.count }, 1)
        state.locked { $0.download = .success(data(2)) }
        try await state.runNext()
        XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 2)
    }
    func testMalformedOrMissingNetworkResponseCannotReplaceCachedData() async throws {
        for response in [nil, Data("bad".utf8)] as [Data?] {
            let state = State(); state.disk = .init(data: data(1), modified: .distantPast)
            state.download = .success(response)
            let store = state.store(); XCTAssertNotNil(store.catalog())
            try await state.runNext()
            XCTAssertEqual(store.catalog()?.enrich(model).contextWindow, 1)
            XCTAssertTrue(state.locked { $0.saved.isEmpty })
            XCTAssertEqual(state.locked { $0.jobs.count }, 1)
        }
    }
    func testBundleFailureDoesNotRetryUntilItsFreshnessExpires() async throws {
        let state = State(); state.bundle = data(1); state.download = .failure(FetchFailure.offline)
        let store = state.store(); XCTAssertNotNil(store.catalog())
        try await state.runNext()
        XCTAssertNotNil(store.catalog()); XCTAssertTrue(state.locked { $0.jobs.isEmpty })
        state.locked { $0.now.addTimeInterval(10) }
        XCTAssertNotNil(store.catalog()); XCTAssertEqual(state.locked { $0.jobs.count }, 1)
    }
    func testConcurrentColdAndStaleReadsClaimOnlyOneRefresh() async throws {
        let state = State(); state.disk = .init(data: data(1), modified: .distantPast)
        state.download = .success(data(2))
        let store = state.store(), input = model
        DispatchQueue.concurrentPerform(iterations: 1000) { _ in
            let catalog = store.catalog()
            XCTAssertEqual(catalog?.enrich(input).contextWindow, 1)
            XCTAssertEqual(catalog?.releases.byFullId["m"]?.context, 1)
        }
        XCTAssertEqual(state.locked { $0.diskReads }, 1)
        XCTAssertEqual(state.locked { $0.jobs.count }, 1)
        try await state.runNext()
        DispatchQueue.concurrentPerform(iterations: 1000) { _ in
            XCTAssertEqual(store.catalog()?.enrich(input).contextWindow, 2)
        }
        XCTAssertEqual(state.locked { $0.fetches }, 1)
    }
    func testReadersSeeCompleteSnapshotsWhileRefreshPublishes() async throws {
        let state = State(); state.disk = .init(data: data(1), modified: .distantPast)
        state.download = .success(data(2))
        let store = state.store(), input = model
        XCTAssertNotNil(store.catalog())
        let refresh = try XCTUnwrap(state.locked { $0.jobs.popLast() })
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await refresh() }
            for _ in 0..<100 {
                group.addTask {
                    for _ in 0..<100 {
                        guard let snapshot = store.catalog() else { XCTFail("Lost catalog"); return }
                        let model = snapshot.enrich(input), version = model.contextWindow
                        XCTAssertTrue(version == 1 || version == 2)
                        XCTAssertEqual(snapshot.releases.byFullId["m"]?.context, version)
                        XCTAssertEqual(model.reasoningEffortValues, ["tier\(version!)"])
                        await Task.yield()
                    }
                }
            }
        }
        XCTAssertEqual(store.catalog()?.enrich(input).contextWindow, 2)
        XCTAssertEqual(state.locked { $0.fetches }, 1)
    }

    func testDiskSaveRunsOutsideLockAndRetainsRefreshOwnership() async throws {
        let state = State(); state.disk = .init(data: data(1), modified: .distantPast)
        state.download = .success(data(2))
        let store = state.store()
        state.onSave = {
            state.locked { $0.now.addTimeInterval(100) }
            XCTAssertNotNil(store.catalog()) // reentrant read must not deadlock
            XCTAssertTrue(state.locked { $0.jobs.isEmpty })
        }
        XCTAssertNotNil(store.catalog()); try await state.runNext()
        XCTAssertNotNil(store.catalog()); XCTAssertEqual(state.locked { $0.jobs.count }, 1)
    }
}
