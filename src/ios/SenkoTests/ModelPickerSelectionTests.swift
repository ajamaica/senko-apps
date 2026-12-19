import XCTest
@testable import Senko

/// The chat model picker's selection rules: a new chat (bound to the default
/// group) and a chat bound to another group must both show a check, which the
/// inherited picker did not.
final class ModelPickerSelectionTests: XCTestCase {
    func testNewChatOnTheDefaultGroupListsOnlyRecommended() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: "senko", defaultGroupId: "senko"), ["senko"])
    }

    func testAChatOnAnotherGroupListsItAfterRecommended() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: "work", defaultGroupId: "senko"), ["senko", "work"])
    }

    func testADirectlyBoundChatListsRecommendedOnly() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: nil, defaultGroupId: "senko"), ["senko"])
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: nil, defaultGroupId: nil), [])
    }

    func testADirectModelIsSelectedAndAGroupsRoutedModelIsOnlyInUse() {
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m1", currentEntryId: "m1", currentGroupId: nil), .selected)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m1", currentEntryId: "m1", currentGroupId: "senko"), .inUse)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m2", currentEntryId: "m1", currentGroupId: nil), .none)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m2", currentEntryId: nil, currentGroupId: "senko"), .none)
    }

    func testSingleModelWrapperGroupsCollapseToDirectSelection() {
        let managed = ModelGroup(id: "senko-managed-default", name: "Senko", memberEntryIds: ["senko-managed/s1"])
        let choice = ModelGroup(id: "senko-choice-openai/gpt-5", name: "GPT-5", memberEntryIds: ["openai/gpt-5"])
        let custom = ModelGroup(id: "coding", name: "Coding", memberEntryIds: ["anthropic/claude", "openai/gpt-5"])
        let groups = [managed, choice, custom]
        XCTAssertNil(ModelPickerSelection.effectiveGroupId(managed.id, groups: groups))
        XCTAssertNil(ModelPickerSelection.effectiveGroupId(choice.id, groups: groups))
        XCTAssertEqual(ModelPickerSelection.effectiveGroupId(custom.id, groups: groups), "coding")
    }

    func testSelectableChatGroupsIncludesUserGroupsAndExcludesWrappersAndSlots() {
        let managed = ModelGroup(id: "senko-managed-default", name: "Senko", memberEntryIds: ["senko-managed/s1"])
        let managedImages = ModelGroup(id: "senko-managed-images", name: "Senko Images", memberEntryIds: ["senko-managed/img"])
        let choice = ModelGroup(id: "senko-choice-openai/gpt-5", name: "GPT-5", memberEntryIds: ["openai/gpt-5"])
        let voice = ModelGroup(id: "voice-in", name: "Voice Input", memberEntryIds: ["sys/asr"])
        let coding = ModelGroup(id: "coding", name: "Coding", memberEntryIds: ["anthropic/claude"])
        let excluded: Set<String> = ["voice-in"]
        let selectable = [managed, managedImages, choice, voice, coding].filter {
            ModelPickerSelection.isSelectableChatGroup($0, excludedSlotIds: excluded)
        }
        XCTAssertEqual(selectable.map(\.id), ["coding"])
    }

    func testDefaultDisplayNameMatchesChatTitleForGroupsAndSingleModels() {
        let managed = ModelGroup(id: "senko-managed-default", name: "Senko", memberEntryIds: ["senko-managed/s1"])
        let choice = ModelGroup(id: "senko-choice-anthropic/c1", name: "Old Name", memberEntryIds: ["anthropic/c1"])
        let coding = ModelGroup(id: "coding", name: "Coding", memberEntryIds: ["anthropic/c1", "openai/g1"])
        let groups = [managed, choice, coding]
        let names = ["senko-managed/s1": "Senko 1", "anthropic/c1": "Claude Sonnet"]
        XCTAssertEqual(ModelPickerSelection.defaultDisplayName(defaultGroupId: managed.id, groups: groups, entryName: { names[$0] }), "Senko")
        XCTAssertEqual(ModelPickerSelection.defaultDisplayName(defaultGroupId: choice.id, groups: groups, entryName: { names[$0] }), "Claude Sonnet")
        XCTAssertEqual(ModelPickerSelection.defaultDisplayName(defaultGroupId: coding.id, groups: groups, entryName: { names[$0] }), "Coding")
    }

    @MainActor
    func testInventoryLeadsWithSenkoMatchesProviderNamesAndFoldsOnlyLargeCatalogs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("picker-inv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProviderConfigStore(fileURL: dir.appendingPathComponent("config.json"))
        store.addInstance(ProviderInstance(id: "apple-1", label: "Apple Intelligence", providerType: .apple, credentialType: .apiKey))
        store.addInstance(ProviderInstance(id: "openai-1", label: "OpenAI", providerType: .openAI, credentialType: .apiKey))
        store.addInstance(ProviderInstance(id: SenkoManaged.instanceID, label: "Senko", providerType: .openAI, credentialType: .apiKey))
        let senkoChat = ModelEntry(providerInstanceId: SenkoManaged.instanceID, model: LLMModel(id: "senko-1", displayName: "Senko", provider: "openai", modalityOverride: .textOnly))
        let senkoImg = ModelEntry(providerInstanceId: SenkoManaged.instanceID, model: LLMModel(id: "senko-img", displayName: "Senko Images", provider: "openai", modalityOverride: [.textInput, .imageOutput]))
        _ = store.addEntry(senkoChat)
        _ = store.addEntry(senkoImg)
        for idx in 1...7 {
            _ = store.addEntry(ModelEntry(providerInstanceId: "openai-1", model: LLMModel(id: "m-\(idx)", displayName: "Model \(idx)", provider: "openai", modalityOverride: .textOnly)))
        }

        let config = ModelPickerConfig(
            mode: .single,
            candidateFilter: ModelPickerSelection.isChatCapable,
            currentEntryId: { "openai-1/m-7" }
        )
        let all = ModelPickerInventory(store: store, config: config, query: "", rank: { $0 })
        XCTAssertEqual(all.providers.map(\.id).prefix(2), [SenkoManaged.instanceID, "apple-1"])
        XCTAssertEqual(all.providers.first(where: { $0.id == SenkoManaged.instanceID })?.entries.map(\.model.id), ["senko-1"])
        XCTAssertFalse(all.initialCollapsed.contains(SenkoManaged.instanceID))
        XCTAssertFalse(all.initialCollapsed.contains("apple-1"))
        XCTAssertTrue(all.initialCollapsed.contains("openai-1"))
        let openai = try XCTUnwrap(all.providers.first(where: { $0.id == "openai-1" }))
        let preview = all.previewEntries(openai)
        XCTAssertEqual(preview.count, ModelPickerInventory.foldedPreviewLimit)
        XCTAssertTrue(preview.contains(where: { $0.id == "openai-1/m-7" }))

        let byProvider = ModelPickerInventory(store: store, config: config, query: "OpenAI", rank: { $0 })
        XCTAssertEqual(byProvider.providers.map(\.id), ["openai-1"])
        XCTAssertEqual(byProvider.providers.first?.entries.count, 7)
    }
}
