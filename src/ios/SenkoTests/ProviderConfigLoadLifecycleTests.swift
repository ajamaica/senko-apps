import XCTest
@testable import Senko

@MainActor
final class ProviderConfigLoadLifecycleTests: XCTestCase {
    private typealias Lifecycle = ProviderConfigLoadLifecycle
    private func config(_ name: String) -> ProviderConfig {
        var config = ProviderConfig.empty
        config.modelGroups = [ModelGroup(id: "g", name: name, memberEntryIds: ["unknown"])]
        return config
    }

    func testAuthorityAndFallbackTruthTable() async throws {
        for adopting in [false, true] {
            for hasDB in [false, true] {
                for enabled in [false, true] {
                    for migrated in [false, true] {
                        for empty in [false, true] {
                            let lifecycle = Lifecycle()
                            var metadataReads = 0, dumps = 0, jsonReads = 0
                            let db = Lifecycle.Database(isEmpty: { empty }, config: {
                                dumps += 1; return self.config("DB")
                            }, metadata: {
                                metadataReads += 1; return .init(rules: [:], aliases: ["u": "p/m"])
                            })
                            let read = await lifecycle.read(adopting: adopting,
                                database: hasDB ? db : nil, policy: { .init(enabled: enabled, migrated: migrated) },
                                waitForWrites: {}, json: { jsonReads += 1; return self.config("JSON") })
                            let result = try XCTUnwrap(read)
                            let authoritative = hasDB && enabled && (migrated || !empty)
                            XCTAssertEqual(dumps, authoritative ? 1 : 0)
                            XCTAssertEqual(metadataReads, adopting && hasDB ? 1 : 0)
                            XCTAssertEqual(jsonReads, !adopting && !authoritative ? 1 : 0)
                            XCTAssertEqual(result.stampMigration, adopting && authoritative && !migrated)
                            switch result.source {
                            case .database(let fresh): XCTAssertTrue(authoritative); XCTAssertEqual(fresh, config("DB"))
                            case .retained: XCTAssertTrue(adopting && !authoritative)
                            case .json(let fresh): XCTAssertTrue(!adopting && !authoritative); XCTAssertEqual(fresh, config("JSON"))
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor private final class Gate {
        let started: XCTestExpectation
        var continuation: CheckedContinuation<Void, Never>?
        init(_ started: XCTestExpectation) { self.started = started }
        func wait() async { await withCheckedContinuation { continuation = $0; started.fulfill() } }
        func release() { continuation?.resume(); continuation = nil }
    }

    private func interruptedRead(phase: Int, cancel: Bool) async {
        let lifecycle = Lifecycle()
        let started = expectation(description: "read phase \(phase)")
        let gate = Gate(started)
        let db = Lifecycle.Database(isEmpty: {
            if phase == 2 { await gate.wait() }; return false
        }, config: {
            if phase == 3 { await gate.wait() }; return self.config("old")
        }, metadata: {
            if phase == 1 { await gate.wait() }; return .init(rules: [:], aliases: [:])
        })
        let read = Task {
            let result = await lifecycle.read(adopting: true, database: db,
                policy: { .init(enabled: true, migrated: false) },
                waitForWrites: { if phase == 0 { await gate.wait() } }, json: { .empty })
            XCTAssertNil(result, "phase=\(phase), cancel=\(cancel)")
        }
        await fulfillment(of: [started], timeout: 2)
        if cancel { read.cancel() } else { lifecycle.invalidate() }
        gate.release()
        await read.value
    }

    func testMutationInvalidatesAtEverySuspension() async {
        for phase in 0...3 { await interruptedRead(phase: phase, cancel: false) }
    }

    func testCancellationRejectsAtEverySuspension() async {
        for phase in 0...3 { await interruptedRead(phase: phase, cancel: true) }
    }

    func testNewerLoadOwnsResponseAndOldCompletionCannotClearIt() async throws {
        let lifecycle = Lifecycle()
        let firstStarted = expectation(description: "first"), secondStarted = expectation(description: "second")
        let firstGate = Gate(firstStarted), secondGate = Gate(secondStarted)
        @MainActor func read(_ gate: Gate, _ name: String) async -> Lifecycle.Read? {
            await lifecycle.read(adopting: false, database: nil,
                policy: { .init(enabled: false, migrated: false) },
                waitForWrites: { await gate.wait() }, json: { self.config(name) })
        }
        // Keep non-Sendable read ownership inside the main actor; join only Void tasks.
        let first = Task {
            let stale = await read(firstGate, "old")
            XCTAssertNil(stale)
        }
        await fulfillment(of: [firstStarted], timeout: 2)
        let second = Task {
            let result = await read(secondGate, "new")
            guard case .json(let fresh) = try XCTUnwrap(result).source else { return XCTFail("expected JSON") }
            XCTAssertEqual(fresh, config("new"))
        }
        await fulfillment(of: [secondStarted], timeout: 2)
        firstGate.release()
        await first.value
        secondGate.release()
        try await second.value
    }

    func testPolicyChangeWhileReadingRejectsResponse() async {
        for phase in [2, 3] {
            let lifecycle = Lifecycle()
            let started = expectation(description: "policy read")
            let gate = Gate(started)
            var policy = Lifecycle.Policy(enabled: true, migrated: false)
            let db = Lifecycle.Database(isEmpty: { if phase == 2 { await gate.wait() }; return false },
                config: { if phase == 3 { await gate.wait() }; return self.config("DB") },
                metadata: { .init(rules: [:], aliases: nil) })
            let read = Task {
                let result = await lifecycle.read(adopting: false, database: db,
                    policy: { policy }, waitForWrites: {}, json: { .empty })
                XCTAssertNil(result)
            }
            await fulfillment(of: [started], timeout: 2)
            policy = .init(enabled: false, migrated: false)
            gate.release()
            await read.value
        }
    }

    func testAlreadyCancelledLoadPerformsNoIO() async {
        let lifecycle = Lifecycle()
        let started = expectation(description: "before start"), gate = Gate(started)
        var writes = 0, json = 0
        let read = Task {
            await gate.wait()
            let result = await lifecycle.read(adopting: false, database: nil,
                policy: { .init(enabled: false, migrated: false) },
                waitForWrites: { writes += 1 }, json: { json += 1; return .empty })
            XCTAssertNil(result)
        }
        await fulfillment(of: [started], timeout: 2)
        read.cancel(); gate.release()
        await read.value
        XCTAssertEqual(writes, 0); XCTAssertEqual(json, 0)
    }

    func testAdoptionRepairsReferencesAndKeepsLocalPointersAndUnknownMembers() {
        var fresh = config("group")
        let model = LLMModel(id: "m", displayName: "Model", provider: "test", contextWindow: 100)
        fresh.modelEntries = [ModelEntry(uuid: "z", providerInstanceId: "p", model: model),
                              ModelEntry(uuid: "a", providerInstanceId: "p", model: model)]
        fresh.modelGroups[0].memberEntryIds = ["z", "missing", "a"]
        fresh.agentLoopModelEntryIds = ["legacy", "z"]
        fresh.voiceInputGroupId = "g"; fresh.visionGroupId = "g"
        fresh.sessionBindings["s"] = .init(sessionId: "s", primarySource: .directEntry(modelEntryId: "a"), subModelSource: nil)
        let result = Lifecycle.Adoption(fresh, aliases: ["a": "wrong/model", "legacy": "q/other"])
        XCTAssertEqual(result.config.modelEntries.map(\.uuid), ["a"])
        XCTAssertEqual(result.prunedEntryIDs, ["z"])
        XCTAssertEqual(result.aliases, ["a": "p/m", "legacy": "q/other"])
        XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["p/m", "missing"])
        XCTAssertEqual(result.config.agentLoopModelEntryIds, ["q/other", "p/m"])
        XCTAssertEqual(result.config.voiceInputGroupId, "g"); XCTAssertEqual(result.config.visionGroupId, "g")
        XCTAssertEqual(result.config.sessionBindings["s"]?.primarySource, .directEntry(modelEntryId: "a", compositeKey: "p/m"))
        XCTAssertTrue(result.normalized)
    }

    func testAdoptionWithoutRepairsDoesNotRequestASave() {
        let fresh = config("unchanged")
        let result = Lifecycle.Adoption(fresh, aliases: [:])
        XCTAssertEqual(result.config, fresh); XCTAssertFalse(result.normalized)
        XCTAssertTrue(result.prunedEntryIDs.isEmpty)
    }

    func testReturnedReadMustStillOwnTheCommitAndCanOnlyCommitOnce() async throws {
        let lifecycle = Lifecycle()
        func read() async -> Lifecycle.Read? {
            await lifecycle.read(adopting: false, database: nil,
                policy: { .init(enabled: false, migrated: false) }, waitForWrites: {}, json: { .empty })
        }
        let first = await read(), stale = try XCTUnwrap(first)
        lifecycle.invalidate()
        XCTAssertFalse(lifecycle.accept(stale))
        let second = await read(), current = try XCTUnwrap(second)
        XCTAssertTrue(lifecycle.accept(current))
        XCTAssertFalse(lifecycle.accept(current))
    }
}
