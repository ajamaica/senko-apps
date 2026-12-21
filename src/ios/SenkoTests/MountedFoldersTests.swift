import Foundation
#if !targetEnvironment(macCatalyst)
import FileProvider
#endif
import XCTest
@testable import Senko

final class MountedFoldersTests: XCTestCase {
    func testLegacyBookmarkKeepsIdentityEpochAndDefaultPermissions() throws {
        let fixture = Data("""
        {"id":"00112233-4455-6677-8899-AABBCCDDEEFF","name":"Vault A",
         "sourceDisplayName":"Original","bookmark":"AQID","createdAt":123}
        """.utf8)
        let entry = try JSONDecoder().decode(MountedFolderEntry.self, from: fixture)
        XCTAssertEqual(entry.id, UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF"))
        XCTAssertEqual(entry.name, "Vault A")
        XCTAssertEqual(entry.sourceDisplayName, "Original")
        XCTAssertEqual(entry.bookmark, Data([1, 2, 3]))
        XCTAssertEqual(entry.createdAt, Date(timeIntervalSinceReferenceDate: 123))
        XCTAssertTrue(entry.isWritable)
        XCTAssertTrue(entry.userAllowWrite)
    }

    func testRoundTripPreservesUnicodeDateAndAllPermissionCombinations() throws {
        for sourceWritable in [false, true] {
            for allowWrite in [false, true] {
                let entry = MountedFolderEntry(
                    id: UUID(), name: "资料 📁", sourceDisplayName: "Original/文件",
                    bookmark: Data([0, 255, 1]), createdAt: Date(timeIntervalSinceReferenceDate: 123.5),
                    isWritable: sourceWritable, userAllowWrite: allowWrite)
                let decoded = try JSONDecoder().decode(
                    MountedFolderEntry.self, from: JSONEncoder().encode(entry))
                XCTAssertEqual(decoded, entry)
                XCTAssertEqual(decoded.effectiveWritable, sourceWritable && allowWrite)
            }
        }
    }

    func testExistingNamePolicyRetainsWhitespaceAndUnlimitedLength() {
        let cases: [(String, Bool)] = [
            ("", false), ("   ", false), (".", false), ("..", false),
            ("a/b", false), ("a\0b", false), ("Vault A", true), ("资料", true),
            ("  Vault A  ", true), ("\n", true),
            (String(repeating: "x", count: 64), true),
            (String(repeating: "x", count: 65), true)
        ]
        for (name, valid) in cases {
            XCTAssertEqual(MountedFolderEntry.isValidMountName(name), valid, name.debugDescription)
        }
    }

    func testAvailabilityWinsOverPermissionInVisibleStatus() {
        let entry = MountedFolderEntry(id: UUID(), name: "Vault", sourceDisplayName: "Original",
            bookmark: Data(), createdAt: Date(), isWritable: false, userAllowWrite: false)
        XCTAssertEqual(mountedFolderStatus(entry, state: nil), AppLocalized("Connecting…"))
        XCTAssertEqual(mountedFolderStatus(entry, state: .failed("Provider details")), AppLocalized("Unavailable"))
        XCTAssertEqual(mountedFolderStatus(entry, state: .stale), AppLocalized("Reconnect needed"))
        XCTAssertEqual(mountedFolderStatus(entry, state: .permissionDenied), AppLocalized("Access denied"))
        XCTAssertEqual(mountedFolderStatus(entry, state: .contentsUnavailable), AppLocalized("Contents unavailable"))
        XCTAssertEqual(mountedFolderStatus(entry, state: .active(resolvedURL: URL(fileURLWithPath: "/Vault"))),
            AppLocalized("Source is read-only"))
    }
}

@MainActor
final class MountedFoldersLifecycleTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories.removeAll()
        super.tearDown()
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }

    private func fixture(name: String = "Vault A") -> MountedFolderEntry {
        MountedFolderEntry(id: UUID(), name: name, sourceDisplayName: "Original",
            bookmark: Data([1, 2, 3]), createdAt: Date(timeIntervalSinceReferenceDate: 123),
            isWritable: true, userAllowWrite: true)
    }

    func testFreshPickerUsesPickedURLWithoutResolvingBookmarkAndBalancesScopes() throws {
        let scope = FolderCounter()
        let root = try directory()
        var snapshots: [[String]] = []
        var mentions = 0
        let manager = MountedFoldersManager(
            storeURL: root.appendingPathComponent("mounts.json"),
            resolve: { _ in XCTFail("The picker URL is already resolved"); throw CocoaError(.fileReadUnknown) },
            scopeStart: { _ in scope.increment(); return true },
            scopeStop: { _ in scope.decrement() },
            bookmark: { _ in Data([1, 2, 3]) },
            canonical: { $0.standardized.path },
            probe: { _ in false },
            snapshot: { snapshots.append($0.map(\.linuxDir)) },
            mention: { mentions += 1 })
        let entry = try manager.add(pickedURL: root, customName: " Vault A ", userAllowWrite: true)
        XCTAssertEqual(scope.value, 1, "Only the active scope remains after the picker temporary scope ends")
        XCTAssertEqual(manager.resolvedURL(for: entry.id), root)
        XCTAssertEqual(entry.name, "Vault A")
        XCTAssertFalse(entry.isWritable)
        XCTAssertTrue(entry.userAllowWrite)
        XCTAssertEqual(mentions, 1)
        XCTAssertEqual(snapshots.last, ["/var/senko/mounts/Vault A"])
        manager.remove(id: entry.id)
        XCTAssertEqual(scope.value, 0)
        XCTAssertEqual(snapshots.last, [])
        XCTAssertEqual(mentions, 2)
    }

    func testMigrationCurrentWinsWithoutNormalizingOrReorderingEntries() throws {
        let root = try directory()
        let current = root.appendingPathComponent("current.json")
        let legacy = root.appendingPathComponent("legacy.json")
        let expected = [fixture(name: "  old  "), fixture(name: "资料")]
        try JSONEncoder().encode(expected).write(to: current)
        try JSONEncoder().encode([fixture(name: "stale")]).write(to: legacy)
        let manager = MountedFoldersManager(storeURL: current, legacyStoreURL: legacy)
        XCTAssertEqual(manager.entries, expected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testMigrationMovesLegacyFileAndRetainsEverySerializedField() throws {
        let root = try directory()
        let current = root.appendingPathComponent("current.json")
        let legacy = root.appendingPathComponent("legacy.json")
        let expected = [fixture()]
        try JSONEncoder().encode(expected).write(to: legacy)
        let manager = MountedFoldersManager(storeURL: current, legacyStoreURL: legacy)
        XCTAssertEqual(manager.entries, expected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try JSONDecoder().decode([MountedFolderEntry].self, from: Data(contentsOf: current)), expected)
    }

    func testMigrationCopiesAfterMoveFailureAndRetainsLegacyIfCopyAlsoFails() throws {
        for failCopy in [false, true] {
            let root = try directory()
            let current = root.appendingPathComponent("current.json")
            let legacy = root.appendingPathComponent("legacy.json")
            let expected = [fixture()]
            try JSONEncoder().encode(expected).write(to: legacy)
            let manager = MountedFoldersManager(
                storeURL: current, legacyStoreURL: legacy,
                move: { _, _ in throw CocoaError(.fileWriteUnknown) },
                copy: { from, to in
                    if failCopy { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.copyItem(at: from, to: to)
                })
            XCTAssertEqual(manager.entries, failCopy ? [] : expected)
            XCTAssertEqual(FileManager.default.fileExists(atPath: legacy.path), failCopy)
        }
    }

    func testDeniedActiveScopeRetainsEntryAndIntentWithoutPublishingMount() throws {
        let root = try directory()
        let manager = MountedFoldersManager(
            storeURL: root.appendingPathComponent("mounts.json"),
            scopeStart: { _ in false }, bookmark: { _ in Data([1]) },
            probe: { _ in true }, snapshot: { _ in }, mention: {})
        let entry = try manager.add(pickedURL: root, customName: "Vault A", userAllowWrite: false)
        XCTAssertEqual(manager.activationStates[entry.id], .permissionDenied)
        XCTAssertNil(manager.resolvedURL(for: entry.id))
        XCTAssertEqual(manager.entries.single?.userAllowWrite, false)
    }

    func testDeadlineAdvancesToNextEntryAndLateResolverCannotRestoreRemovedMount() async throws {
        let root = try directory()
        let store = root.appendingPathComponent("mounts.json")
        let first = fixture(name: "First")
        var second = fixture(name: "Second")
        second.bookmark = Data([2])
        try JSONEncoder().encode([first, second]).write(to: store)
        let calls = FolderCounter()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let complete = expectation(description: "activation advances")
        var observedInitialSnapshot = false
        let manager = MountedFoldersManager(
            storeURL: store,
            resolve: { data in
                if data == first.bookmark { release.wait() }
                return (root.appendingPathComponent(data == first.bookmark ? "First" : "Second"), false)
            },
            scopeStart: { _ in true }, scopeStop: { _ in },
            canonical: { $0.path }, materialize: { _, _ in .alreadyPresent },
            snapshot: { _ in
                if !observedInitialSnapshot { observedInitialSnapshot = true;complete.fulfill() }
            }, mention: {},
            schedule: { _, deadline in
                calls.increment()
                if calls.value == 1 { deadline() }
            })
        manager.activateAll()
        await fulfillment(of: [complete], timeout: 2)
        if case .failed = manager.activationStates[first.id] {} else { XCTFail("First entry must time out") }
        XCTAssertNotNil(manager.resolvedURL(for: second.id))
        // remove emits its own snapshot; the initial expectation is no longer observed.
        manager.remove(id: first.id)
        release.signal()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNil(manager.activationStates[first.id])
        XCTAssertNil(manager.resolvedURL(for: first.id))
    }

    func testRenameDuringResolutionIsRetainedWhenStaleBookmarkRefreshCompletes() async throws {
        let root = try directory()
        let store = root.appendingPathComponent("mounts.json")
        let entry = fixture()
        try JSONEncoder().encode([entry]).write(to: store)
        let resolving = expectation(description: "resolver started")
        let finished = expectation(description: "activation finished")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let manager = MountedFoldersManager(
            storeURL: store,
            resolve: { _ in resolving.fulfill(); release.wait(); return (root, true) },
            scopeStart: { _ in true }, scopeStop: { _ in },
            bookmark: { _ in Data([9]) }, canonical: { $0.path },
            materialize: { _, _ in .alreadyPresent },
            snapshot: { specs in if specs.count == 1 { finished.fulfill() } }, mention: {})
        manager.activateAll()
        await fulfillment(of: [resolving], timeout: 2)
        try manager.rename(id: entry.id, to: "Renamed")
        release.signal()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(manager.entries.single?.name, "Renamed")
        XCTAssertEqual(manager.entries.single?.bookmark, Data([9]))
    }

    func testStaleRefreshFailureKeepsScopeButDoesNotCanonicalizeOrMaterialize() throws {
        let root = try directory()
        let store = root.appendingPathComponent("mounts.json")
        let entry = fixture()
        try JSONEncoder().encode([entry]).write(to: store)
        let scope = FolderCounter()
        let resolutions = FolderCounter()
        let manager = MountedFoldersManager(
            storeURL: store, resolve: { _ in resolutions.increment(); return (root, true) },
            scopeStart: { _ in scope.increment(); return true }, scopeStop: { _ in scope.decrement() },
            bookmark: { _ in throw CocoaError(.fileReadUnknown) },
            canonical: { _ in XCTFail("Stale refresh failure has no canonical path"); return "" },
            materialize: { _, _ in XCTFail("Stale refresh failure must not materialize"); return .unavailable },
            snapshot: { _ in }, mention: {})
        XCTAssertEqual(manager.activate(entry: entry), .stale)
        XCTAssertEqual(manager.resolvedURL(for: entry.id), root)
        XCTAssertNil(manager.canonicalPath(for: entry.id))
        XCTAssertEqual(scope.value, 1)
        XCTAssertEqual(manager.activate(entry: entry), .active(resolvedURL: root))
        XCTAssertEqual(manager.activationStates[entry.id], .active(resolvedURL: root))
        XCTAssertNil(manager.canonicalPath(for: entry.id), "The retained-scope fast path does not perform new canonical work")
        XCTAssertEqual(scope.value, 1, "Repeated synchronous activation must not acquire another scope")
        XCTAssertEqual(resolutions.value, 1, "Repeated synchronous activation must not resolve again")
        manager.remove(id: entry.id)
        XCTAssertEqual(scope.value, 0)
    }

    func testSnapshotPreservesEntryOrderAndAllWriteCombinations() throws {
        let root = try directory()
        var published: [ExecutionCoordinator.ExternalMountSpec] = []
        let manager = MountedFoldersManager(
            storeURL: root.appendingPathComponent("mounts.json"),
            scopeStart: { _ in true }, scopeStop: { _ in },
            bookmark: { _ in Data([1]) }, canonical: { $0.path },
            probe: { $0.lastPathComponent == "writable" },
            snapshot: { published = $0 }, mention: {})
        for (index, flags) in [(false, false), (false, true), (true, false), (true, true)].enumerated() {
            _ = try manager.add(pickedURL: root.appendingPathComponent(flags.0 ? "writable" : "readonly"),
                customName: "Vault \(index)", userAllowWrite: flags.1)
        }
        XCTAssertEqual(published.map(\.linuxDir), (0..<4).map { "/var/senko/mounts/Vault \($0)" })
        XCTAssertEqual(published.map(\.readOnly), [true, true, true, false])
        XCTAssertEqual(manager.entries.map(\.userAllowWrite), [false, true, false, true])
    }

    func testLateCanonicalResultCannotReplaceAReactivatedMountsPath() async throws {
        let root = try directory()
        let store = root.appendingPathComponent("mounts.json")
        let entry = fixture()
        try JSONEncoder().encode([entry]).write(to: store)
        let releaseOld = DispatchSemaphore(value: 0)
        defer { releaseOld.signal() }
        let firstCanonical = expectation(description: "old canonical worker started")
        let counter = FolderCounter()
        let manager = MountedFoldersManager(
            storeURL: store, resolve: { _ in (root, false) },
            scopeStart: { _ in true }, scopeStop: { _ in },
            canonical: { _ in
                counter.increment()
                if counter.value == 1 {
                    firstCanonical.fulfill()
                    releaseOld.wait()
                    return "/old"
                }
                return "/new"
            },
            materialize: { _, _ in .unavailable }, snapshot: { _ in }, mention: {})
        manager.activateAll()
        await fulfillment(of: [firstCanonical], timeout: 2)
        for _ in 0..<200 where manager.activationStates[entry.id] != .contentsUnavailable {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(manager.activationStates[entry.id], .contentsUnavailable)
        _ = manager.activate(entry: entry)
        for _ in 0..<200 where manager.canonicalPath(for: entry.id) != "/new" {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(manager.canonicalPath(for: entry.id), "/new")
        releaseOld.signal()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(manager.canonicalPath(for: entry.id), "/new")
    }

    func testRemovedMountIgnoresLateMaterializationAndWorkerBalancesItsOwnScope() async throws {
        let root = try directory()
        let store = root.appendingPathComponent("mounts.json")
        let entry = fixture()
        try JSONEncoder().encode([entry]).write(to: store)
        let scope = FolderCounter()
        let started = expectation(description: "provider owns temporary scope")
        let release = FolderAsyncGate()
        defer { release.open() }
        let manager = MountedFoldersManager(
            storeURL: store, resolve: { _ in (root, false) },
            scopeStart: { _ in scope.increment(); return true }, scopeStop: { _ in scope.decrement() },
            canonical: { $0.path },
            materialize: { _, _ in started.fulfill(); await release.wait(); return .unavailable },
            snapshot: { _ in }, mention: {})
        manager.activateAll()
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(scope.value, 2)
        manager.remove(id: entry.id)
        XCTAssertEqual(scope.value, 1, "Only the provider worker retains its own scope")
        release.open()
        for _ in 0..<200 where scope.value != 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(scope.value, 0)
        XCTAssertNil(manager.activationStates[entry.id])
        XCTAssertNil(manager.resolvedURL(for: entry.id))
    }

    func testActiveFolderHasSafePathWhileCanonicalLookupIsBlocked() async throws {
        let root = try directory()
        let started = expectation(description: "canonical lookup blocked")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let manager = MountedFoldersManager(storeURL: root.appendingPathComponent("mounts.json"),
            scopeStart: { _ in true },scopeStop: { _ in },bookmark: { _ in Data([1]) },
            canonical: { _ in started.fulfill();release.wait();return "/resolved/elsewhere" },
            probe: { _ in false },snapshot: { _ in },mention: {})
        let entry = try manager.add(pickedURL: root,customName: "ReadOnly",userAllowWrite: true)
        await fulfillment(of: [started],timeout: 2)
        let path = try XCTUnwrap(manager.canonicalPath(for: entry.id))
        XCTAssertEqual(path,root.standardizedFileURL.path)
        let boundary = MountedFolderCoordinator.Root(id: entry.id,url: root,path: path,readOnly: !entry.effectiveWritable)
        XCTAssertThrowsError(try MountedFolderCoordinator.requireWritable(root.appendingPathComponent("file"),roots: [boundary]))
        manager.remove(id: entry.id)
    }

    func testCaseSensitiveNamesCapacityAndFailedSaveRetainPublication() throws {
        let root = try directory()
        var mentions = 0
        // A directory cannot be overwritten with encoded JSON; mutations still publish.
        let manager = MountedFoldersManager(storeURL: root,
            scopeStart: { _ in true }, scopeStop: { _ in },
            bookmark: { _ in Data([1]) }, canonical: { $0.path }, probe: { _ in true },
            snapshot: { _ in }, mention: { mentions += 1 })
        let first = try manager.add(pickedURL: root, customName: "Vault", userAllowWrite: false)
        _ = try manager.add(pickedURL: root, customName: "vault", userAllowWrite: true)
        XCTAssertThrowsError(try manager.add(pickedURL: root, customName: " Vault ", userAllowWrite: true))
        for index in 2..<10 {
            _ = try manager.add(pickedURL: root, customName: "Folder \(index)", userAllowWrite: true)
        }
        XCTAssertThrowsError(try manager.add(pickedURL: root, customName: "Eleventh", userAllowWrite: true))
        XCTAssertEqual(manager.entries.count, 10)
        XCTAssertEqual(mentions, 10)
        XCTAssertGreaterThan(manager.revision, 0)
        manager.refreshWritability(id: first.id)
        XCTAssertFalse(manager.entries.first!.userAllowWrite)
        XCTAssertEqual(mentions, 10, "An unchanged probe does not save")
    }

    #if !targetEnvironment(macCatalyst)
    func testActualMaterializationDeadlineBoundsEveryNativeStageAndDropsLateCompletion() async throws {
        for stage in ["stat", "coordinate", "domain", "signal"] {
            let root = try directory().appendingPathComponent("fixture/Vault")
            let file = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("mounts.json")
            let entry = fixture()
            try JSONEncoder().encode([entry]).write(to: file)
            let blocked = expectation(description: "\(stage) blocked")
            let timedOut = expectation(description: "\(stage) deadline released owner")
            let released = expectation(description: "\(stage) worker released temporary scope")
            let control = MaterializationControl(blockedStage: stage, onBlocked: { blocked.fulfill() })
            let starts = FolderCounter()
            let stops = FolderCounter()
            var snapshots: [[String]] = []
            let io = MountedFoldersManager.MaterializationIO(
                now: { control.now },
                reachable: { _ in control.enter("stat"); return false },
                coordinate: { _ in control.enter("coordinate") },
                domains: {
                    control.enter("domain")
                    return [NSFileProviderDomain(identifier: .init("fixture"), displayName: "Fixture")]
                },
                signal: { _ in control.enter("signal") },
                pause: { control.enter("poll"); control.advance(250_000_000) })
            let manager = MountedFoldersManager(
                storeURL: file, resolve: { _ in (root, false) },
                scopeStart: { _ in starts.increment(); return true },
                scopeStop: { _ in
                    stops.increment()
                    if stops.value == 2 { released.fulfill() }
                },
                canonical: { $0.path },
                materializationIO: io,
                snapshot: {
                    snapshots.append($0.map(\.linuxDir))
                    if $0.isEmpty { timedOut.fulfill() }
                }, mention: {}, schedule: { seconds, action in control.schedule(seconds, action) })
            manager.activateAll()
            await fulfillment(of: [blocked], timeout: 2)
            XCTAssertEqual(starts.value, 2, stage)
            XCTAssertEqual(stops.value, 0, stage)
            let stoppedAt = control.events
            control.fireDeadline()
            await fulfillment(of: [timedOut], timeout: 2)
            XCTAssertEqual(manager.activationStates[entry.id], .contentsUnavailable, stage)
            XCTAssertNil(manager.resolvedURL(for: entry.id), stage)
            XCTAssertEqual(stops.value, 1, "The deadline releases only the manager's scope")
            let published = snapshots
            control.release()
            await fulfillment(of: [released], timeout: 2)
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(starts.value, 2, stage)
            XCTAssertEqual(stops.value, 2, "Each acquired scope is stopped exactly once")
            XCTAssertEqual(control.events, stoppedAt, "Expiry prevents every subsequent native stage")
            XCTAssertEqual(snapshots, published, "The late worker result cannot publish another snapshot")
            XCTAssertEqual(manager.activationStates[entry.id], .contentsUnavailable, stage)
            XCTAssertNil(manager.resolvedURL(for: entry.id), stage)
        }
    }

    func testActualMaterializationPollUsesOneBudgetAndStopsBeforeAnotherStat() async throws {
        let root = try directory().appendingPathComponent("fixture/Vault")
        let file = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("mounts.json")
        let entry = fixture()
        try JSONEncoder().encode([entry]).write(to: file)
        let unavailable = expectation(description: "poll budget exhausted")
        let control = MaterializationControl()
        let io = MountedFoldersManager.MaterializationIO(
            now: { control.now },
            reachable: { _ in control.enter("stat"); return false },
            coordinate: { _ in control.enter("coordinate") },
            domains: {
                control.enter("domain")
                return [NSFileProviderDomain(identifier: .init("fixture"), displayName: "Fixture")]
            },
            signal: { _ in control.enter("signal") },
            pause: { control.enter("poll"); control.advance(10_000_000_000) })
        let manager = MountedFoldersManager(
            storeURL: file, resolve: { _ in (root, false) },
            scopeStart: { _ in true }, scopeStop: { _ in }, canonical: { $0.path },
            materializationIO: io,
            snapshot: { if $0.isEmpty { unavailable.fulfill() } }, mention: {},
            schedule: { seconds, action in control.schedule(seconds, action) })
        manager.activateAll()
        await fulfillment(of: [unavailable], timeout: 2)
        XCTAssertEqual(control.events, ["stat", "coordinate", "stat", "domain", "signal", "stat", "poll"])
        XCTAssertEqual(manager.activationStates[entry.id], .contentsUnavailable)
        XCTAssertNil(manager.resolvedURL(for: entry.id))
    }
    #endif
}

private extension Array {
    var single: Element? { count == 1 ? first : nil }
}

/// One waiter; the lock protects opening and installation, and resumption is outside it.
private final class FolderAsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        await withCheckedContinuation { continuation in
            let alreadyOpen = lock.withLock {
                if opened { return true }
                waiter = continuation
                return false
            }
            if alreadyOpen { continuation.resume() }
        }
    }
    func open() {
        let continuation = lock.withLock {
            opened = true
            let pending = waiter
            waiter = nil
            return pending
        }
        continuation?.resume()
    }
}

private final class FolderCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
    func decrement() { lock.withLock { count -= 1 } }
}

/// The test owns only native effects and monotonic time; the production manager
/// chooses every stage and performs the deadline/ownership transitions.
private final class MaterializationControl: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private let blockedStage: String?
    private let onBlocked: @Sendable () -> Void
    private var didBlock = false
    private var time: UInt64 = 0
    private var log: [String] = []
    private var deadline: (@Sendable () -> Void)?
    init(blockedStage: String? = nil, onBlocked: @escaping @Sendable () -> Void = {}) {
        self.blockedStage = blockedStage
        self.onBlocked = onBlocked
    }
    var now: UInt64 { lock.withLock { time } }
    var events: [String] { lock.withLock { log } }
    func enter(_ stage: String) {
        let block = lock.withLock {
            log.append(stage)
            if stage == blockedStage, !didBlock { didBlock = true; return true }
            return false
        }
        if block {
            onBlocked()
            // A broken test still releases its worker; never strand a test process.
            _ = gate.wait(timeout: .now() + 5)
        }
    }
    func advance(_ nanoseconds: UInt64) { lock.withLock { time += nanoseconds } }
    func schedule(_ seconds: TimeInterval, _ action: @escaping @Sendable () -> Void) {
        if seconds == 10 { lock.withLock { deadline = action } }
    }
    func fireDeadline() {
        let action = lock.withLock {
            time = 10_000_000_000
            return deadline
        }
        action?()
    }
    func release() { gate.signal() }
}
