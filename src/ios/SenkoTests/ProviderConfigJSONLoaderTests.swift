import XCTest
@testable import Senko

final class ProviderConfigJSONLoaderTests: XCTestCase {
    private let builtin = "__builtin_system_speech__"
    private func entry(_ uuid: String = "old-uuid", modality: ModelModality? = nil) -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: "p",
            model: LLMModel(id: "m", displayName: "Model", provider: "test", modalityOverride: modality, contextWindow: 100),
            overrides: ModelOverrides(displayName: "Mine", maxOutputTokens: 45, supportsReasoning: false),
            isCustom: true, isHidden: true, userModifiedAt: Date(timeIntervalSince1970: 123))
    }
    private func config(_ members: [String]) -> ProviderConfig {
        var config = ProviderConfig.empty
        config.modelEntries = [entry()]
        config.modelGroups = [ModelGroup(id: "g", name: "Group", memberEntryIds: members)]
        config.defaultPrimaryGroupId = "g"
        return config
    }
    private func normalize(_ input: ProviderConfig) -> ProviderConfigJSONLoader.Result {
        ProviderConfigJSONLoader.normalize(input, builtinID: builtin, infer: { $0 })
    }

    func testInferencePreservesUUIDAndAllUserEdits() {
        let input = config(["p/m"])
        var enriched = input.modelEntries[0].baseModel
        enriched.modalityOverride = .audioInput; enriched.contextWindow = 999
        enriched.reasoningEffortValues = ["high"]; enriched.effortDeclarationIsAuthoritative = true
        let result = ProviderConfigJSONLoader.normalize(input, builtinID: builtin, infer: { _ in enriched }).config
        let original = input.modelEntries[0], actual = result.modelEntries[0]
        XCTAssertEqual(actual.baseModel, enriched)
        XCTAssertEqual(actual.uuid, original.uuid); XCTAssertEqual(actual.providerInstanceId, original.providerInstanceId)
        XCTAssertEqual(actual.overrides, original.overrides); XCTAssertEqual(actual.userModifiedAt, original.userModifiedAt)
        XCTAssertEqual(actual.isCustom, original.isCustom); XCTAssertEqual(actual.isHidden, original.isHidden)
    }

    func testNoModalityResultDoesNotApplyUnrelatedEnrichment() {
        let input = config(["p/m"])
        let result = ProviderConfigJSONLoader.normalize(input, builtinID: builtin, infer: { model in
            var model = model; model.contextWindow = 999; return model
        })
        XCTAssertEqual(result.config, input)
    }

    func testExplicitModalityNeverInvokesInference() {
        var input = config(["p/m"]); input.modelEntries = [entry(modality: .vision)]
        let result = ProviderConfigJSONLoader.normalize(input, builtinID: builtin, infer: { _ in
            XCTFail("must not infer explicitly declared modality"); return input.modelEntries[0].baseModel
        })
        XCTAssertEqual(result.config, input)
    }

    func testKnownHistoricalAndUnresolvedReferencesKeepOrderAndDuplicates() {
        let references = ["p/m", "old-uuid", "p:m", "peer/m", "peer:legacy", "peer/org/model",
                          "11111111-1111-1111-1111-111111111111", builtin, builtin + "/", builtin + "/voice", "peer/m"]
        let input = config(references), result = normalize(input)
        XCTAssertEqual(result.config, input)
        XCTAssertEqual(result.discardedMembers, 0); XCTAssertTrue(result.removedGroupIDs.isEmpty)
    }

    func testOnlyInvalidUnresolvedTokensAreDiscarded() {
        let input = config(["", "invalid", "/model", "provider/", ":model", "provider:", "p/m", "invalid"])
        let result = normalize(input)
        XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["p/m"])
        XCTAssertEqual(result.discardedMembers, 7)
    }

    func testKnownUnusualIDsSurviveRegardlessOfSyntacticShape() {
        var input = config(["provider/", "short", "provider:"])
        input.modelEntries = [ModelEntry(uuid: "short", providerInstanceId: "provider",
            model: LLMModel(id: "", displayName: "Empty ID", provider: "test", contextWindow: 100))]
        XCTAssertEqual(normalize(input).config, input)
    }

    func testRemovedGroupsRepairAllCurrentSelectionsButKeepHistoryAndTombstones() {
        var input = config([])
        input.modelGroups.append(ModelGroup(id: "survivor", name: "Survivor", memberEntryIds: ["peer/model"]))
        input.defaultSubGroupId = "g"; input.voiceInputGroupId = "g"; input.voiceOutputGroupId = "g"; input.visionGroupId = "g"
        input.agentLoopGroupIds = ["g", "survivor", "unresolved", "g"]
        input.agentLoopModelEntryIds = ["unresolved-model"]
        input.sessionBindings["s"] = .init(sessionId: "s", primarySource: .group(groupId: "g", resolvedEntryId: "p/m"), subModelSource: nil)
        input.deletedModelGroups = [.init(id: "old", deletedAt: Date(timeIntervalSince1970: 1))]
        let result = normalize(input)
        XCTAssertEqual(result.removedGroupIDs, ["g"])
        XCTAssertEqual(result.config.modelGroups.map(\.id), ["survivor"])
        XCTAssertEqual(result.config.defaultPrimaryGroupId, "survivor"); XCTAssertNil(result.config.defaultSubGroupId)
        XCTAssertNil(result.config.voiceInputGroupId); XCTAssertNil(result.config.voiceOutputGroupId); XCTAssertNil(result.config.visionGroupId)
        XCTAssertEqual(result.config.agentLoopGroupIds, ["survivor", "unresolved"])
        XCTAssertEqual(result.config.agentLoopModelEntryIds, input.agentLoopModelEntryIds)
        XCTAssertEqual(result.config.sessionBindings, input.sessionBindings)
        XCTAssertEqual(result.config.deletedModelGroups, input.deletedModelGroups)
    }

    func testUnrelatedMissingSelectionsAndMembershipDatesArePreserved() {
        var input = config(["p/m"])
        input.defaultPrimaryGroupId = "missing"; input.voiceInputGroupId = "missing"
        input.modelGroups[0].addedMembers = ["unresolved": Date(timeIntervalSince1970: 1)]
        input.modelGroups[0].removedMembers = ["old": Date(timeIntervalSince1970: 2)]
        XCTAssertEqual(normalize(input).config, input)
    }

    func testEmptyDuplicateGroupIDKeepsExistingRemovalPolicy() {
        var input = config(["p/m"])
        input.modelGroups.append(ModelGroup(id: "g", name: "Duplicate", memberEntryIds: []))
        let result = normalize(input)
        XCTAssertTrue(result.config.modelGroups.isEmpty); XCTAssertEqual(result.removedGroupIDs, ["g"])
    }

    func testMissingFileDoesNotReadOrInfer() {
        let result = ProviderConfigJSONLoader.read(from: URL(fileURLWithPath: "/unused"), builtinID: builtin,
            exists: { _ in false }, bytes: { _ in XCTFail("unexpected read"); return Data() },
            infer: { model in XCTFail("unexpected inference"); return model })
        XCTAssertEqual(result.config, .empty); XCTAssertEqual(result.degradation, .none)
    }

    func testReadFailureAndDecodeFailureStayDistinct() {
        let url = URL(fileURLWithPath: "/unused")
        let unreadable = ProviderConfigJSONLoader.read(from: url, builtinID: builtin,
            exists: { _ in true }, bytes: { _ in throw CocoaError(.fileReadNoPermission) })
        let corrupt = ProviderConfigJSONLoader.read(from: url, builtinID: builtin,
            exists: { _ in true }, bytes: { _ in Data("bad JSON".utf8) })
        XCTAssertEqual(unreadable.degradation, .unreadable); XCTAssertEqual(corrupt.degradation, .undecodable)
        XCTAssertEqual(unreadable.config, .empty); XCTAssertEqual(corrupt.config, .empty)
    }

    func testValidatedFileSnapshotIsUsedOnceEvenWhenFileDisappears() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json"), original = config(["p/m"])
        try JSONEncoder().encode(original).write(to: url)
        var reads = 0
        let result = ProviderConfigJSONLoader.read(from: url, builtinID: builtin, bytes: { url in
            reads += 1; let data = try Data(contentsOf: url)
            try FileManager.default.removeItem(at: url); return data
        }, infer: { $0 })
        XCTAssertEqual(reads, 1); XCTAssertEqual(result.config, original); XCTAssertEqual(result.degradation, .none)
    }

    func testRealDirectoryReadFailureAndMalformedFileClassification() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(ProviderConfigJSONLoader.read(from: directory, builtinID: builtin).degradation, .unreadable)
        let url = directory.appendingPathComponent("bad.json")
        try Data("{\"instances\":[]}".utf8).write(to: url)
        XCTAssertEqual(ProviderConfigJSONLoader.read(from: url, builtinID: builtin).degradation, .undecodable)
    }
}
