import XCTest
@testable import Senko

final class ProviderInstanceEditsTests: XCTestCase {
    private let old = Date(timeIntervalSince1970: 10)
    private let now = Date(timeIntervalSince1970: 100)

    private func instance(_ id: String = "p", type: ProviderType = .openAI,
                          credential: ProviderCredential = .apiKey) -> ProviderInstance {
        ProviderInstance(id: id, label: id, providerType: type, credentialType: credential,
                         createdAt: old, imageEndpointResolved: .imagesGenerations)
    }

    private func entry(_ provider: String = "p", model: String = "m") -> ModelEntry {
        ModelEntry(uuid: provider + model, providerInstanceId: provider,
                   model: LLMModel(id: model, displayName: model, provider: provider))
    }

    func testSeedPolicyReadsOnlyRequiredSourcesAndKeepsExistingValues() {
        for type in ProviderType.allCases { for credential in [ProviderCredential.apiKey, .oauth] {
            for manual in [false, true] { for voice in [false, true] {
                var calls: [String] = []
                var input = ProviderConfig.empty
                input.instances = [instance()]
                input.modelEntries = [entry("existing")]
                input.deletedInstances = [.init(id: "p", deletedAt: old)]
                let added = instance(type: type, credential: credential)
                let seed = entry(model: "seed")
                let result = ProviderInstanceEdits.adding(added, to: input,
                    appleModels: { calls.append("apple"); return [seed.baseModel] },
                    oauthModels: { calls.append($0.rawValue); return [seed.baseModel] },
                    hasManualToken: { calls.append("token"); return manual },
                    voiceEntries: { calls.append("voice"); return voice ? [seed] : [] })
                XCTAssertEqual(result.config.instances, input.instances + [added])
                XCTAssertEqual(result.config.deletedInstances, input.deletedInstances)
                XCTAssertEqual(result.config.modelEntries.first?.uuid, input.modelEntries.first?.uuid)
                if type == .apple {
                    XCTAssertEqual(calls, ["apple"]); XCTAssertFalse(result.refresh); XCTAssertNil(result.message)
                } else if credential == .oauth {
                    XCTAssertEqual(calls, ["token", type.rawValue])
                    XCTAssertEqual(result.refresh, manual || type == .openRouter)
                    XCTAssertTrue(result.message?.contains("(OAuth)") == true)
                } else {
                    XCTAssertEqual(calls, ["voice"]); XCTAssertTrue(result.refresh)
                    XCTAssertEqual(result.message == nil, !voice)
                }
                XCTAssertEqual(result.config.modelEntries.count, type == .apple || credential == .oauth || voice ? 2 : 1)
            } }
        } }
    }

    func testEmptyLocalAndOAuthCatalogsDoNotBecomeRemoteFallbacks() {
        for type in [ProviderType.apple, .anthropic] {
            let result = ProviderInstanceEdits.adding(instance(type: type, credential: .oauth), to: .empty,
                appleModels: { [] }, oauthModels: { _ in [] }, hasManualToken: { false },
                voiceEntries: { XCTFail("Local/OAuth must not consult voice templates"); return [] })
            XCTAssertTrue(result.config.modelEntries.isEmpty)
            XCTAssertFalse(result.refresh)
        }
    }

    func testReplacementInvalidatesProbeForRawURLOrSuffixChangeOnly() throws {
        var input = ProviderConfig.empty
        var original = instance()
        original.customBaseURL = "https://proxy.test"
        input.instances = [original, instance()]
        for change in 0..<6 {
            var edited = original
            switch change {
            case 0: edited.customBaseURL = " https://proxy.test "
            case 1: edited.appendV1Suffix.toggle()
            case 2: edited.label = "Renamed"
            case 3: edited.imageEndpointMode = .chatCompletions
            case 4: edited.isEnabled.toggle()
            default: edited.customUserAgent = "New agent"
            }
            let result = try XCTUnwrap(ProviderInstanceEdits.replacing(edited, in: input))
            if change < 2 { edited.imageEndpointResolved = nil }
            XCTAssertEqual(result.instances, [edited, input.instances[1]])
        }
        XCTAssertEqual(ProviderInstanceEdits.replacing(original, in: input), input)
        XCTAssertNil(ProviderInstanceEdits.replacing(instance("missing"), in: input))
    }

    func testResolvedEndpointWritesFirstMatchAndSkipsMissingOrEqual() throws {
        var input = ProviderConfig.empty
        input.instances = [instance(), instance()]
        XCTAssertNil(ProviderInstanceEdits.resolvingImageEndpoint(.imagesGenerations, for: "p", in: input))
        XCTAssertNil(ProviderInstanceEdits.resolvingImageEndpoint(.chatCompletions, for: "missing", in: input))
        let result = try XCTUnwrap(ProviderInstanceEdits.resolvingImageEndpoint(.chatCompletions, for: "p", in: input))
        XCTAssertEqual(result.instances[0].imageEndpointResolved, .chatCompletions)
        XCTAssertEqual(result.instances[1].imageEndpointResolved, .imagesGenerations)
    }

    func testReorderingUsesLastRequestedDuplicateAndRetainsOmittedDuplicates() {
        var input = ProviderConfig.empty
        var last = instance(); last.label = "Last"
        input.instances = [instance(), instance("other"), last, instance("other")]
        let result = ProviderInstanceEdits.reordering(["missing", "p", "p"], in: input)
        XCTAssertEqual(result.instances, [last, input.instances[1], input.instances[3]])
        XCTAssertEqual(ProviderInstanceEdits.reordering([], in: input), input)
    }

    func testCascadeRetainsMixedAndIntentionallyEmptyGroupsAndClearsEverySelection() {
        var input = ProviderConfig.empty
        input.instances = [instance(), instance("keep")]
        input.modelEntries = [entry(), entry("keep")]
        input.modelGroups = [ModelGroup(id: "g", name: "Gone", memberEntryIds: ["p/m"]),
            ModelGroup(id: "mixed", name: "Mixed", memberEntryIds: ["p/m", "keep/m", "p/m"],
                       addedMembers: ["p/m": old, "keep/m": old], removedMembers: ["historic": old]),
            ModelGroup(id: "empty", name: "Empty", memberEntryIds: [])]
        input.defaultPrimaryGroupId = "g"; input.defaultSubGroupId = "g"
        input.voiceInputGroupId = "g"; input.voiceOutputGroupId = "g"; input.visionGroupId = "g"
        input.agentLoopGroupIds = ["g", "mixed", "g", "empty"]
        input.agentLoopModelEntryIds = ["p/m", "keep/m", "p/m"]
        input.sessionBindings = ["chat": .init(sessionId: "chat", primarySource: .group(groupId: "g", resolvedEntryId: "p/m"))]
        let result = ProviderInstanceEdits.removing("p", from: input, now: { self.now })
        XCTAssertEqual(result.entryIDs, ["p/m", "pm"]); XCTAssertEqual(result.groupIDs, ["g"])
        var expected = input
        expected.instances = [input.instances[1]]; expected.modelEntries = [input.modelEntries[1]]
        var mixed = input.modelGroups[1]
        mixed.memberEntryIds = ["keep/m"]
        mixed.addedMembers = ["keep/m": old]; mixed.removedMembers = ["p/m": now, "historic": old]
        expected.modelGroups = [mixed, input.modelGroups[2]]
        expected.defaultPrimaryGroupId = nil; expected.defaultSubGroupId = nil
        expected.voiceInputGroupId = nil; expected.voiceOutputGroupId = nil; expected.visionGroupId = nil
        expected.agentLoopGroupIds = ["mixed", "empty"]; expected.agentLoopModelEntryIds = ["keep/m"]
        expected.deletedInstances = [.init(id: "p", deletedAt: now)]
        XCTAssertEqual(Set(result.config.deletedModelEntries), Set(["p/m", "pm", "p:m"].map { ProviderConfigTombstone(id: $0, deletedAt: now) }))
        expected.deletedModelEntries = result.config.deletedModelEntries
        expected.deletedModelGroups = [.init(id: "g", deletedAt: now)]
        XCTAssertEqual(result.config, expected)
    }

    func testCascadeRemovesHistoricalEntryReferencesAndKeepsUnrelatedSelections() {
        var input = ProviderConfig.empty
        input.modelEntries = [entry()]
        input.modelGroups = [ModelGroup(id: "g", name: "Legacy", memberEntryIds: ["pm", "p:m"])]
        input.defaultPrimaryGroupId = "g"; input.voiceInputGroupId = "missing"
        input.agentLoopGroupIds = ["g", "missing"]
        input.agentLoopModelEntryIds = ["pm", "p:m"]
        let result = ProviderInstanceEdits.removing("p", from: input, now: { self.now })
        XCTAssertEqual(result.groupIDs, ["g"])
        XCTAssertTrue(result.config.modelGroups.isEmpty)
        XCTAssertEqual(result.config.agentLoopGroupIds, ["missing"])
        XCTAssertTrue(result.config.agentLoopModelEntryIds.isEmpty)
        XCTAssertNil(result.config.defaultPrimaryGroupId)
        XCTAssertEqual(result.config.voiceInputGroupId, "missing")
    }

    func testCascadeRemovesEveryDuplicateOfAnEmptiedGroupID() {
        var input = ProviderConfig.empty
        input.modelEntries = [entry()]
        input.modelGroups = [ModelGroup(id: "g", name: "Gone", memberEntryIds: ["p/m"]),
                            ModelGroup(id: "g", name: "Duplicate", memberEntryIds: ["keep/m"])]
        let result = ProviderInstanceEdits.removing("p", from: input, now: { self.now })
        XCTAssertTrue(result.config.modelGroups.isEmpty)
        XCTAssertEqual(result.groupIDs, ["g"])
    }

    func testMissingRemovalRefreshesOnlyInstanceTombstoneAndKeepsLastDuplicate() {
        var input = ProviderConfig.empty
        input.deletedInstances = [.init(id: "other", deletedAt: now), .init(id: "other", deletedAt: old)]
        input.deletedModelEntries = [.init(id: "entry", deletedAt: now), .init(id: "entry", deletedAt: old)]
        input.deletedModelGroups = [.init(id: "g", deletedAt: now), .init(id: "g", deletedAt: old)]
        var reads = 0
        let result = ProviderInstanceEdits.removing("missing", from: input, now: { reads += 1; return self.now })
        XCTAssertEqual(reads, 2, "One member clock and one nonempty tombstone batch")
        XCTAssertEqual(Set(result.config.deletedInstances), Set([.init(id: "other", deletedAt: old), .init(id: "missing", deletedAt: now)]))
        XCTAssertEqual(result.config.deletedModelEntries, input.deletedModelEntries)
        XCTAssertEqual(result.config.deletedModelGroups, input.deletedModelGroups)
        XCTAssertTrue(result.entryIDs.isEmpty); XCTAssertTrue(result.groupIDs.isEmpty)
    }

    func testRemovalUsesOneTimestampPerTombstoneKind() {
        var input = ProviderConfig.empty
        input.modelEntries = [entry(), entry(model: "n")]
        input.modelGroups = [ModelGroup(id: "g", name: "Gone", memberEntryIds: ["p/m"]),
                            ModelGroup(id: "mixed", name: "Mixed", memberEntryIds: ["p/n", "keep"])]
        var reads = 0
        let result = ProviderInstanceEdits.removing("p", from: input, now: { reads += 1; return Date(timeIntervalSince1970: Double(reads)) })
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(result.config.modelGroups[0].removedMembers["p/n"], Date(timeIntervalSince1970: 1))
        XCTAssertEqual(result.config.deletedInstances[0].deletedAt, Date(timeIntervalSince1970: 2))
        XCTAssertEqual(Set(result.config.deletedModelEntries.map(\.deletedAt)), [Date(timeIntervalSince1970: 3)])
        XCTAssertEqual(result.config.deletedModelGroups[0].deletedAt, Date(timeIntervalSince1970: 4))
    }
}
