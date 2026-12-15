import XCTest
@testable import Senko

final class ProviderSyncDirtyPlanTests: XCTestCase {
    private func config() -> ProviderConfig {
        var c = ProviderConfig.empty
        c.instances = ["p", "q"].map { ProviderInstance(id: $0, label: $0, providerType: .openAI, credentialType: .apiKey) }
        c.modelEntries = [ModelEntry(uuid: "u", providerInstanceId: "p", model: LLMModel(id: "m", displayName: "M", provider: "test"))]
        c.modelGroups = [ModelGroup(id: "g", name: "G", memberEntryIds: ["p/m"])]
        return c
    }
    private func record(_ kind: ProviderSyncDirtyPlan.Kind, _ id: String) -> ProviderSyncDirtyPlan.Record {
        .init(kind: kind, id: id)
    }

    func testBootstrapUploadsEveryUniquePersistedIdentity() {
        var c = config()
        c.instances.append(c.instances[0]); c.modelEntries.append(c.modelEntries[0]); c.modelGroups.append(c.modelGroups[0])
        let plan = ProviderSyncDirtyPlan(prior: nil, current: c)
        XCTAssertEqual(plan.upserts, [record(.instance, "p"), record(.instance, "q"), record(.entry, "u"), record(.group, "g")])
        XCTAssertTrue(plan.absent.isEmpty)
    }

    func testEditAndReorderUploadsEachInstanceOnce() {
        let before = config(); var after = before
        after.instances[0].label = "Edited"; after.instances.reverse()
        let plan = ProviderSyncDirtyPlan(prior: before, current: after)
        XCTAssertEqual(plan.upserts, [record(.instance, "p"), record(.instance, "q")])
    }

    func testRemovalUploadsRemainingPositionsAndOnlyDiagnosesAbsentRows() {
        let before = config(); var after = before
        after.instances.removeFirst(); after.modelEntries = []; after.modelGroups = []
        let plan = ProviderSyncDirtyPlan(prior: before, current: after)
        XCTAssertEqual(plan.upserts, [record(.instance, "q")])
        XCTAssertEqual(plan.absent, [record(.instance, "p"), record(.entry, "u"), record(.group, "g")])
        XCTAssertTrue(ProviderSyncDirtyPlan(prior: before, current: .empty).upserts.isEmpty)
    }

    func testProviderAdditionRefreshesExistingInstancePositions() {
        let before = config(); var after = before
        after.instances.append(ProviderInstance(id: "r", label: "R", providerType: .openAI, credentialType: .apiKey))
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: before, current: after).upserts,
                       [record(.instance, "p"), record(.instance, "q"), record(.instance, "r")])
    }

    func testEntryChangesUseUUIDAndPreserveDistinctRowsWithSameComposite() {
        let before = config(); var after = before
        after.modelEntries[0].isHidden = true
        after.modelEntries.append(ModelEntry(uuid: "v", providerInstanceId: "p", model: before.modelEntries[0].baseModel))
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: before, current: after).upserts, [record(.entry, "u"), record(.entry, "v")])
    }

    func testGroupMetadataChangesUploadThatGroupOnly() {
        let before = config(); var after = before
        after.modelGroups[0].removedMembers["old"] = .distantPast
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: before, current: after).upserts, [record(.group, "g")])
    }

    func testSameIDInDifferentRecordKindsRemainsDistinct() {
        var c = config()
        c.modelEntries = [ModelEntry(uuid: "p", providerInstanceId: "p", model: c.modelEntries[0].baseModel)]
        c.modelGroups = [ModelGroup(id: "p", name: "P", memberEntryIds: ["p/m"])]
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: nil, current: c).upserts,
                       [record(.instance, "p"), record(.instance, "q"), record(.entry, "p"), record(.group, "p")])
    }

    func testLastDuplicateWinsOnBothSidesOfComparison() {
        var before = config()
        before.modelEntries.append(before.modelEntries[0]); before.modelGroups.append(before.modelGroups[0])
        var after = before
        after.modelEntries[0].isHidden = true; after.modelGroups[0].name = "Discarded first copy"
        XCTAssertTrue(ProviderSyncDirtyPlan(prior: before, current: after).upserts.isEmpty)
        after.modelEntries[1].isHidden = true; after.modelGroups[1].name = "Stored edit"
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: before, current: after).upserts, [record(.entry, "u"), record(.group, "g")])
        XCTAssertEqual(ProviderSyncDirtyPlan(prior: after, current: before).upserts, [record(.entry, "u"), record(.group, "g")])
    }

    func testLocalSelectionsAndTombstonesDoNotBecomeV3Uploads() {
        let before = config(); var after = before
        after.defaultPrimaryGroupId = "g"; after.voiceInputGroupId = "g"; after.agentLoopModelEntryIds = ["p/m"]
        after.deletedModelEntries = [.init(id: "old", deletedAt: .distantPast)]
        XCTAssertTrue(ProviderSyncDirtyPlan(prior: before, current: after).upserts.isEmpty)
        XCTAssertTrue(ProviderSyncDirtyPlan(prior: before, current: after).absent.isEmpty)
    }

    func testEqualAndEmptySnapshotsScheduleNothing() {
        let c = config()
        for plan in [ProviderSyncDirtyPlan(prior: c, current: c), ProviderSyncDirtyPlan(prior: nil, current: .empty),
                     ProviderSyncDirtyPlan(prior: .empty, current: .empty)] {
            XCTAssertTrue(plan.upserts.isEmpty); XCTAssertTrue(plan.absent.isEmpty)
        }
    }
}
