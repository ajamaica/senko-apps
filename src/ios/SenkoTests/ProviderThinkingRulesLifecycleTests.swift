import XCTest
@testable import Senko

@MainActor final class ProviderThinkingRulesLifecycleTests: XCTestCase {
    private let rule = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "Rule", id: "r")

    func testCompleteReadPreservesOrderAndOmitsEmptyProviders() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle(); var reads: [String] = []
        let read = await lifecycle.read(instanceIDs: ["p", "q", "p"], load: { id in
            reads.append(id); return reads.count == 1 ? [self.rule] : []
        })
        let result = try XCTUnwrap(read)
        XCTAssertEqual(reads, ["p", "q", "p"])
        XCTAssertEqual(result.rules, ["p": [rule]])
        XCTAssertTrue(lifecycle.accept(result)); XCTAssertFalse(lifecycle.accept(result))
    }

    func testNewerEmptyReadSupersedesReadyResult() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        let oldRead = await lifecycle.read(instanceIDs: ["p"], load: { _ in [self.rule] })
        let newRead = await lifecycle.read(instanceIDs: [], load: { _ in XCTFail("No provider reads"); return [] })
        XCTAssertFalse(lifecycle.accept(try XCTUnwrap(oldRead)))
        let latest = try XCTUnwrap(newRead); XCTAssertTrue(latest.rules.isEmpty); XCTAssertTrue(lifecycle.accept(latest))
    }

    func testMissingDatabaseSupersedesReadyResultWithoutPublishing() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        let ready = await lifecycle.read(instanceIDs: ["p"], load: { _ in [self.rule] })
        let missing = await lifecycle.read(instanceIDs: ["p"], load: nil)
        XCTAssertNil(missing); XCTAssertFalse(lifecycle.accept(try XCTUnwrap(ready)))
    }

    func testInvalidationBetweenReturnAndCommitRejectsRead() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        let ready = await lifecycle.read(instanceIDs: [], load: { _ in [] })
        lifecycle.invalidate(); XCTAssertFalse(lifecycle.accept(try XCTUnwrap(ready)))
    }

    func testSupersededReadStopsBeforeLoadingNextProvider() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        var continuation: CheckedContinuation<[ThinkingRule], Never>?
        var calls: [String] = []
        let started = expectation(description: "first read held")
        // Read owns a non-Sendable request token; assert it here and return Void.
        let task = Task {
            let result = await lifecycle.read(instanceIDs: ["p", "q"], load: { id in
                calls.append(id)
                return await withCheckedContinuation { continuation = $0; started.fulfill() }
            })
            XCTAssertNil(result)
        }
        await fulfillment(of: [started], timeout: 2)
        lifecycle.invalidate(); try XCTUnwrap(continuation).resume(returning: [rule])
        await task.value; XCTAssertEqual(calls, ["p"])
    }

    func testCancellationRejectsSuspendedRead() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        var continuation: CheckedContinuation<[ThinkingRule], Never>?
        let started = expectation(description: "read held")
        let task = Task {
            let result = await lifecycle.read(instanceIDs: ["p"], load: { _ in
                await withCheckedContinuation { continuation = $0; started.fulfill() }
            })
            XCTAssertNil(result)
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel(); try XCTUnwrap(continuation).resume(returning: [rule])
        await task.value
    }

    func testCanceledCommitCannotConsumeReadyResult() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        let value = await lifecycle.read(instanceIDs: [], load: { _ in [] })
        let ready = try XCTUnwrap(value)
        var continuation: CheckedContinuation<Void, Never>?
        let started = expectation(description: "commit held")
        let task = Task {
            await withCheckedContinuation { continuation = $0; started.fulfill() }
            return lifecycle.accept(ready)
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel(); try XCTUnwrap(continuation).resume()
        let accepted = await task.value; XCTAssertFalse(accepted)
    }

    func testMutationPolicyOrdersWriteRefreshAndExplicitNotifications() async {
        for succeeds in [false, true] { for kind in 0..<3 {
            let lifecycle = ProviderThinkingRulesLifecycle(); var events: [String] = []
            let database = ProviderThinkingRulesLifecycle.Database(load: { _ in [] },
                save: { rule, provider, position in events.append("save:\(rule.id):\(provider):\(position)"); return succeeds },
                delete: { id in events.append("delete:\(id)"); return succeeds },
                reorder: { provider, ids in events.append("reorder:\(provider):\(ids.joined(separator: ","))"); return succeeds })
            let edit: ProviderThinkingRulesLifecycle.Edit = kind == 0 ? .save(rule, instanceID: "p", position: 3)
                : kind == 1 ? .delete("r") : .reorder(instanceID: "p", ids: ["b", "a", "b"])
            let result = await lifecycle.perform(edit, database: database, refresh: { events.append("refresh") },
                mark: { events.append("\($0):\($1)") })
            let write = ["save:r:p:3", "delete:r", "reorder:p:b,a,b"][kind]
            let marks = kind == 1 ? ["r:delete"] : !succeeds ? [] : kind == 0 ? ["r:upsert"] : ["b:upsert", "a:upsert", "b:upsert"]
            XCTAssertEqual(result, succeeds); XCTAssertEqual(events, [write, "refresh"] + marks)
        } }
    }

    func testMutationInvalidatesReadyCacheBeforeWriting() async throws {
        let lifecycle = ProviderThinkingRulesLifecycle()
        let value = await lifecycle.read(instanceIDs: ["p"], load: { _ in [self.rule] })
        let ready = try XCTUnwrap(value)
        let database = ProviderThinkingRulesLifecycle.Database(load: { _ in [] }, save: { _,_,_ in false },
            delete: { _ in XCTAssertFalse(lifecycle.accept(ready)); return false }, reorder: { _,_ in false })
        let result = await lifecycle.perform(.delete("r"), database: database, refresh: {}, mark: { _,_ in })
        XCTAssertFalse(result)
    }
}
