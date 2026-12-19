import XCTest

@testable import Senko

final class ProviderGroupDefaultsTests: XCTestCase {
  private func entry(_ id: String = "m", provider: String = "p", hidden: Bool = false) -> ModelEntry
  {
    ModelEntry(
      uuid: "uuid-" + id, providerInstanceId: provider,
      model: LLMModel(id: id, displayName: "Catalog " + id, provider: "Test"),
      overrides: ModelOverrides(displayName: "Edited " + id), isHidden: hidden)
  }
  private func config() -> ProviderConfig {
    var value = ProviderConfig.empty
    value.instances = [
      ProviderInstance(id: "p", label: "P", providerType: .openAI, credentialType: .apiKey)
    ]
    value.modelEntries = [entry()]
    value.defaultSubGroupId = "keep-sub"
    value.visionGroupId = "keep-vision"
    value.agentLoopGroupIds = ["keep-pin"]
    value.sessionBindings = [
      "chat": SessionModelBinding(sessionId: "chat", primarySource: .group(groupId: "old-group", resolvedEntryId: "keep-entry"))
    ]
    return value
  }
  private func choice(_ entry: ModelEntry, in config: ProviderConfig, enabled: Bool = true)
    -> ProviderGroupDefaults.Result?
  {
    ProviderGroupDefaults.choosing(
      entry, in: config, providerEnabled: enabled, managedInstanceID: "managed")
  }

  func testNewChoiceHasStableIdentityEffectiveNameAndPreservesExistingChatBindings() throws {
    let before = config()
    let result = try XCTUnwrap(choice(entry(), in: before))
    var expected = before
    expected.modelGroups = [
      ModelGroup(id: "senko-choice-p/m", name: "Edited m", memberEntryIds: ["p/m"])
    ]
    expected.defaultPrimaryGroupId = "senko-choice-p/m"
    XCTAssertEqual(result.updated, expected)
    XCTAssertEqual(result.groupID, expected.defaultPrimaryGroupId)
    XCTAssertNil(result.message)
    XCTAssertNil(before.defaultPrimaryGroupId)
  }

  func testExistingChoiceGroupIsReusedWithoutRewritingItsSettingsOrMembers() throws {
    var before = config()
    let group = ModelGroup(
      id: "senko-choice-p/m", name: "User renamed", memberEntryIds: ["other"],
      strategy: .loadBalance, defaultThinkingLevel: .max, contextLimitTokens: 1234)
    before.modelGroups = [group]
    before.defaultPrimaryGroupId = group.id
    let result = try XCTUnwrap(choice(entry(), in: before))
    XCTAssertEqual(result.updated, before)
    XCTAssertNotNil(
      result.updated, "Explicit selection keeps the setter's save contract even for the current ID")
  }

  func testManagedChoiceSelectsExistingStablePointerWithoutCreatingOrChangingGroups() throws {
    let before = config()
    let result = try XCTUnwrap(choice(entry(provider: "managed"), in: before))
    var expected = before
    expected.defaultPrimaryGroupId = "senko-managed-default"
    XCTAssertEqual(result.updated, expected)
    XCTAssertEqual(result.groupID, "senko-managed-default")
  }

  func testAlternateManagedModelCreatesDedicatedChoiceGroupInsteadOfReverting() throws {
    var before = config()
    before.modelGroups = [
      ModelGroup(id: "senko-managed-default", name: "Senko", memberEntryIds: ["managed/fast"])
    ]
    let pro = entry("pro", provider: "managed")
    let result = try XCTUnwrap(choice(pro, in: before))
    XCTAssertEqual(result.groupID, "senko-choice-managed/pro")
    XCTAssertEqual(result.updated?.defaultPrimaryGroupId, "senko-choice-managed/pro")
    XCTAssertEqual(result.updated?.modelGroups.last?.memberEntryIds, ["managed/pro"])
  }

  func testDisabledOrHiddenChoicesDoNotChangeAnyConfig() {
    XCTAssertNil(choice(entry(), in: config(), enabled: false))
    XCTAssertNil(choice(entry(hidden: true), in: config()))
    XCTAssertNil(choice(entry(provider: "managed", hidden: true), in: config()))
  }

  func testVoiceSeedsKeepTheirExactMembersAndPublishSelectionTogether() throws {
    for direction in [ProviderGroupDefaults.VoiceDirection.input, .output] {
      let before = config()
      let result = ProviderGroupDefaults.voice(
        direction, in: before, systemProviderID: "system",
        name: { "Localized title" }, makeID: { "voice-id" })
      let updated = try XCTUnwrap(result.updated)
      let group = try XCTUnwrap(updated.modelGroups.last)
      let members =
        direction == .input
        ? ["system/system-asr-online", "system/system-asr-offline"] : ["system/system-tts"]
      XCTAssertEqual(
        group, ModelGroup(id: "voice-id", name: "Localized title", memberEntryIds: members))
      XCTAssertEqual(updated[keyPath: direction.selection], group.id)
      var expected = before
      expected.modelGroups.append(group)
      expected[keyPath: direction.selection] = group.id
      XCTAssertEqual(updated, expected)
      XCTAssertEqual(result.groupID, group.id)
      XCTAssertNotNil(result.message)
    }
  }

  func testBoundVoiceGroupReusesAnyExistingGroupWithoutAllocatingOrLocalizing() {
    for direction in [ProviderGroupDefaults.VoiceDirection.input, .output] {
      var before = config()
      before.modelGroups = [ModelGroup(id: "existing", name: "Anything", memberEntryIds: [])]
      before[keyPath: direction.selection] = "existing"
      let result = ProviderGroupDefaults.voice(
        direction, in: before, systemProviderID: "system",
        name: {
          XCTFail("Existing group needs no localization")
          return "unused"
        },
        makeID: {
          XCTFail("Existing group needs no identity")
          return "unused"
        })
      XCTAssertEqual(result.groupID, "existing")
      XCTAssertNil(result.updated)
      XCTAssertNil(result.message)
    }
  }

  func testDanglingVoicePointerCreatesNewGroupInsteadOfReusingMatchingName() throws {
    var before = config()
    before.modelGroups = [
      ModelGroup(id: "unbound", name: "Voice Input", memberEntryIds: ["custom"])
    ]
    before.voiceInputGroupId = "missing"
    let result = ProviderGroupDefaults.voice(
      .input, in: before, systemProviderID: "system",
      name: { "Voice Input" }, makeID: { "new" })
    let updated = try XCTUnwrap(result.updated)
    XCTAssertEqual(updated.modelGroups.map(\.id), ["unbound", "new"])
    XCTAssertEqual(updated.voiceInputGroupId, "new")
    XCTAssertEqual(updated.modelGroups.first, before.modelGroups.first)
  }

  func testStartupRechecksGroupsAndProvidersBeforeAllocating() {
    var withGroup = config()
    withGroup.modelGroups = [ModelGroup(id: "g", name: "Existing", memberEntryIds: [])]
    var withoutProvider = config()
    withoutProvider.instances = []
    var withoutModels = config()
    withoutModels.modelEntries = []
    for value in [withGroup, withoutProvider, withoutModels] {
      XCTAssertNil(
        ProviderGroupDefaults.startup(
          in: value, mostUsedModelID: nil,
          makeID: {
            XCTFail("Ineligible configuration must not allocate")
            return "unused"
          }))
    }
  }

  func testStartupUsesFirstVisibleHistoricalMatchAndPreservesAllOtherFields() throws {
    var before = config()
    before.modelEntries = [
      entry("m", hidden: true), entry("other"), entry("m", provider: "p2"), entry("m"),
    ]
    let result = try XCTUnwrap(
      ProviderGroupDefaults.startup(in: before, mostUsedModelID: "m", makeID: { "default" }))
    var expected = before
    expected.modelGroups = [
      ModelGroup(id: "default", name: "Default Models", memberEntryIds: ["p2/m"])
    ]
    expected.defaultPrimaryGroupId = "default"
    XCTAssertEqual(result.updated, expected)
    XCTAssertEqual(result.message, "Created default model group with Edited m")
  }

  func testOnlyAbsentHistoryFallsBackToFirstVisibleEntry() throws {
    var before = config()
    before.modelEntries = [entry("hidden", hidden: true), entry("visible")]
    let result = try XCTUnwrap(
      ProviderGroupDefaults.startup(in: before, mostUsedModelID: nil, makeID: { "default" }))
    XCTAssertEqual(result.updated?.modelGroups.first?.memberEntryIds, ["p/visible"])
    for id in ["missing", "hidden", ""] {
      XCTAssertNil(
        ProviderGroupDefaults.startup(
          in: before, mostUsedModelID: id,
          makeID: {
            XCTFail("Unavailable historical match must not allocate")
            return "unused"
          }))
    }
  }
}
