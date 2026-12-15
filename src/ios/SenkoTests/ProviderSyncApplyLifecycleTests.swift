import XCTest
@testable import Senko

@MainActor
final class ProviderSyncApplyLifecycleTests: XCTestCase {
    private enum Failure: Error { case unexpectedDecision }

    private func config(_ name: String) -> ProviderConfig {
        var value = ProviderConfig.empty
        value.modelGroups = [ModelGroup(id: "g", name: name, memberEntryIds: [])]
        return value
    }
    private func provider(_ id: String, enabled: Bool = true) -> ProviderInstance {
        ProviderInstance(id: id, label: id, providerType: .openAI, credentialType: .apiKey, isEnabled: enabled)
    }
    private func entry(_ provider: String, uuid: String = "uuid") -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: provider,
                   model: LLMModel(id: "m", displayName: "M", provider: provider))
    }
    private func ticket(_ decision: ProviderSyncApplyLifecycle.Decision) throws -> ProviderSyncApplyLifecycle.Retry {
        guard case .deferred(let ticket) = decision else { XCTFail("Expected deferred apply"); throw Failure.unexpectedDecision }
        return try XCTUnwrap(ticket)
    }
    private func applied(_ decision: ProviderSyncApplyLifecycle.Decision) throws -> ProviderConfig {
        guard case .apply(let plan) = decision else { XCTFail("Expected apply"); throw Failure.unexpectedDecision }
        return plan.config
    }

    func testForegroundAndTrackingGateRetainsExactSettleBoundary() {
        let foreground = Date(timeIntervalSince1970: 100)
        for active in [false, true] { for tracking in [false, true] {
            for elapsed in [-1.0, 0, 1.499, 1.5, 2] {
                XCTAssertEqual(ProviderSyncApplyLifecycle.shouldDefer(isActive: active,
                    now: foreground.addingTimeInterval(elapsed), lastForeground: foreground, tracking: tracking),
                    active && (elapsed < 1.5 || tracking))
            }
        } }
    }

    func testPlanSkipsEqualSnapshotsExceptRefreshOrPruneWork() throws {
        let input = config("Same")
        XCTAssertNil(ProviderSyncApplyPlan(incoming: input, current: input))
        var emptyProvider = input
        emptyProvider.instances = [provider("p", enabled: false)]
        let refresh = try XCTUnwrap(ProviderSyncApplyPlan(incoming: emptyProvider, current: emptyProvider))
        XCTAssertEqual(refresh.refreshInstances.map(\.id), ["p"], "Existing refresh policy includes disabled empty providers")
        var duplicates = input
        duplicates.modelEntries = [entry("p", uuid: "b"), entry("p", uuid: "a")]
        let current = ProviderConfigReferenceTransforms.deduplicate(duplicates).config
        let prune = try XCTUnwrap(ProviderSyncApplyPlan(incoming: duplicates, current: current))
        XCTAssertEqual(prune.config, current)
        XCTAssertEqual(prune.prunedEntryIDs, ["b"])
        XCTAssertNotNil(prune.pruningMessage)
    }

    func testRefreshPlanningPreservesOrphansDuplicatesAndPriorPopulatedPolicy() throws {
        var current = ProviderConfig.empty
        current.instances = [provider("previously-full"), provider("previously-empty")]
        current.modelEntries = [entry("previously-full"), entry("orphan")]
        var incoming = current
        incoming.instances += [provider("new"), provider("orphan"), provider("new", enabled: false), provider("hidden")]
        var hidden = entry("hidden"); hidden.isHidden = true
        incoming.modelEntries = [hidden]
        let plan = try XCTUnwrap(ProviderSyncApplyPlan(incoming: incoming, current: current))
        XCTAssertEqual(plan.refreshInstances.map(\.id), ["previously-empty", "new", "orphan", "new"])
        XCTAssertEqual(plan.config, incoming)
    }

    func testPlanRetainsLocalFieldsAndRewritesDuplicateReferences() throws {
        var incoming = config("Incoming")
        incoming.modelEntries = [entry("p", uuid: "z"), entry("p", uuid: "a")]
        incoming.modelGroups[0].memberEntryIds = ["z", "keep"]
        incoming.agentLoopModelEntryIds = ["z", "keep"]
        incoming.voiceInputGroupId = "g"; incoming.visionGroupId = "g"
        incoming.sessionBindings = ["chat": .init(sessionId: "chat", primarySource: .group(groupId: "g", resolvedEntryId: "z"))]
        let plan = try XCTUnwrap(ProviderSyncApplyPlan(incoming: incoming, current: .empty))
        XCTAssertEqual(plan.config, ProviderConfigReferenceTransforms.deduplicate(incoming).config)
        XCTAssertEqual(plan.prunedEntryIDs, ["z"])
        XCTAssertEqual(plan.config.modelGroups[0].memberEntryIds, ["a", "keep"])
        XCTAssertEqual(plan.config.sessionBindings, incoming.sessionBindings)
        XCTAssertTrue(plan.summary.contains("entries=1 groups=1 groupMembers=2 prunedDup=1"))
        XCTAssertNil(plan.refreshMessage)
    }

    func testImmediateArrivalInvalidatesQueuedRetry() throws {
        let lifecycle = ProviderSyncApplyLifecycle(), current = config("Initial")
        let retry = try ticket(lifecycle.receive(config("Old"), current: current, deferApply: true))
        XCTAssertEqual(try applied(lifecycle.receive(config("New"), current: current, deferApply: false)), config("New"))
        XCTAssertNil(lifecycle.retry(retry, current: config("New"), deferApply: false))
    }

    func testNoopArrivalInvalidatesQueuedRetryEvenWhileStillDeferring() throws {
        for deferred in [false, true] {
            let lifecycle = ProviderSyncApplyLifecycle(), current = config("Initial")
            let retry = try ticket(lifecycle.receive(config("Old"), current: current, deferApply: true))
            guard case .unchanged = lifecycle.receive(current, current: current, deferApply: deferred) else {
                return XCTFail("No-op must cancel pending work")
            }
            XCTAssertNil(lifecycle.retry(retry, current: current, deferApply: false))
        }
    }

    func testLatestDeferredSnapshotUsesOneRetryAndAppliesOnce() throws {
        let lifecycle = ProviderSyncApplyLifecycle(), current = config("Initial")
        let retry = try ticket(lifecycle.receive(config("Old"), current: current, deferApply: true))
        guard case .deferred(nil) = lifecycle.receive(config("New"), current: current, deferApply: true) else {
            return XCTFail("Keep the existing timer")
        }
        let decision = try XCTUnwrap(lifecycle.retry(retry, current: current, deferApply: false))
        XCTAssertEqual(try applied(decision), config("New"))
        XCTAssertNil(lifecycle.retry(retry, current: current, deferApply: false))
    }

    func testRetryDuringInteractionRearmsWithNewIdentity() throws {
        let lifecycle = ProviderSyncApplyLifecycle(), current = config("Initial")
        let first = try ticket(lifecycle.receive(config("New"), current: current, deferApply: true))
        let second = try ticket(XCTUnwrap(lifecycle.retry(first, current: current, deferApply: true)))
        XCTAssertFalse(first === second)
        XCTAssertNil(lifecycle.retry(first, current: current, deferApply: false))
        XCTAssertEqual(try applied(XCTUnwrap(lifecycle.retry(second, current: current, deferApply: false))), config("New"))
    }

    func testObsoleteCallbackCannotConsumeANewerRetry() throws {
        let lifecycle = ProviderSyncApplyLifecycle(), current = config("Initial")
        let old = try ticket(lifecycle.receive(config("Old"), current: current, deferApply: true))
        _ = lifecycle.receive(current, current: current, deferApply: false)
        let new = try ticket(lifecycle.receive(config("New"), current: current, deferApply: true))
        XCTAssertNil(lifecycle.retry(old, current: current, deferApply: false))
        XCTAssertEqual(try applied(XCTUnwrap(lifecycle.retry(new, current: current, deferApply: false))), config("New"))
    }

    func testRetryReplansAgainstCurrentCatalogAndCanBecomeNoop() throws {
        let lifecycle = ProviderSyncApplyLifecycle(), incoming = config("New")
        let retry = try ticket(lifecycle.receive(incoming, current: .empty, deferApply: true))
        guard case .unchanged = try XCTUnwrap(lifecycle.retry(retry, current: incoming, deferApply: false)) else {
            return XCTFail("Current state already has the incoming value")
        }
        var pending = incoming
        pending.instances = [provider("p")]
        let next = try ticket(lifecycle.receive(pending, current: .empty, deferApply: true))
        var updated = pending
        updated.modelEntries = [entry("p")]
        guard case .apply(let plan) = try XCTUnwrap(lifecycle.retry(next, current: updated, deferApply: false)) else {
            return XCTFail("Snapshot still changes state")
        }
        XCTAssertTrue(plan.refreshInstances.isEmpty, "Refresh eligibility uses the current catalog at retry time")
    }
}
