import XCTest

@testable import Senko

final class ModelEntryOverlayTests: XCTestCase {
  private func model() -> LLMModel {
    var model = LLMModel(
      id: "custom-reasoner", displayName: "Original", provider: "Test", modalityOverride: .vision,
      contextWindow: 12345, maxOutputTokens: 500, supportsReasoning: true,
      interleavedReasoningField: "reasoning_content",
      reasoningEffortValues: ["high", "max"], declaresNoEffortTiers: false)
    model.effortDeclarationIsAuthoritative = true
    return model
  }
  private func entry(_ overrides: ModelOverrides = .init()) -> ModelEntry {
    ModelEntry(uuid: "uuid", providerInstanceId: "provider", model: model(), overrides: overrides)
  }

  func testRenamingKeepsAllReasoningMetadataAndSparseChoices() {
    let original = model()
    let renamed = entry(ModelOverrides(displayName: "Renamed"))
    XCTAssertEqual(renamed.model.reasoningEffortValues, original.reasoningEffortValues)
    XCTAssertEqual(renamed.model.declaresNoEffortTiers, original.declaresNoEffortTiers)
    XCTAssertEqual(
      renamed.model.effortDeclarationIsAuthoritative, original.effortDeclarationIsAuthoritative)
    XCTAssertEqual(renamed.model.displayName, "Renamed")
    XCTAssertEqual(renamed.effectiveMaxThinkingLevel, .max)
    XCTAssertEqual(renamed.selectableThinkingLevels, [.high, .max])
  }

  func testThinkingOnlyOverrideKeepsCatalogAndDoesNotInventTiers() {
    let original = model()
    let capped = entry(ModelOverrides(maxThinkingLevel: .low))
    XCTAssertEqual(capped.model, original)
    XCTAssertEqual(capped.effectiveMaxThinkingLevel, .low)
    XCTAssertEqual(capped.selectableThinkingLevels, [.high])
    XCTAssertEqual(entry(ModelOverrides(maxThinkingLevel: .off)).selectableThinkingLevels, [])
    let max = entry(ModelOverrides(maxThinkingLevel: .ultra))
    XCTAssertEqual(max.selectableThinkingLevels, [.high, .max])
  }

  func testRenamingPreservesRequestEffortClampingAndOffOmission() {
    let renamed = entry(ModelOverrides(displayName: "Renamed"))
    var enabled: [String: Any] = [:]
    OpenAIAgentProvider.injectThinkingParams(into: &enabled, model: renamed.model, level: .low)
    XCTAssertEqual(enabled["reasoning_effort"] as? String, "high")

    var disabled: [String: Any] = [:]
    OpenAIAgentProvider.injectThinkingParams(
      into: &disabled, model: renamed.model, level: .off, offEffort: "none")
    XCTAssertNil(disabled["reasoning_effort"])
  }

  func testRenamingKeepsNoEffortDeclarationForXAIRequests() {
    let base = LLMModel(
      id: "custom-xai", displayName: "Original", provider: "xAI",
      supportsReasoning: true, reasoningEffortValues: [], declaresNoEffortTiers: true)
    let renamed = ModelEntry(
      uuid: "uuid", providerInstanceId: "xai", model: base,
      overrides: ModelOverrides(displayName: "Renamed"))
    var body: [String: Any] = [:]
    OpenAIAgentProvider.injectThinkingParams(
      into: &body, model: renamed.model, level: .high, isXAI: true)
    XCTAssertNil(body["reasoning_effort"])
  }

  func testFalseZeroAndEmptyUserValuesWinWithoutChangingBase() {
    let overrides = ModelOverrides(
      displayName: "", maxOutputTokens: 0, modalityOverride: [], contextWindow: 0,
      supportsReasoning: false, maxThinkingLevel: .off)
    let edited = entry(overrides)
    let value = edited.model
    XCTAssertEqual(value.displayName, "")
    XCTAssertEqual(value.maxOutputTokens, 0)
    XCTAssertEqual(value.contextWindow, 0)
    XCTAssertEqual(value.modalityOverride, [])
    XCTAssertEqual(value.supportsReasoning, false)
    XCTAssertEqual(value.interleavedReasoningField, model().interleavedReasoningField)
    XCTAssertEqual(edited.baseModel, model())
    XCTAssertFalse(overrides.isEmpty)
    XCTAssertTrue(edited.isUserModified)
    XCTAssertTrue(ModelOverrides().isEmpty)
  }

  func testOverrideSparseJSONAndUnknownThinkingLevelCompatibility() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let empty = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoder.encode(ModelOverrides())) as? [String: Any])
    XCTAssertTrue(empty.isEmpty)
    let all = ModelOverrides(
      displayName: "", maxOutputTokens: 0, modalityOverride: [], contextWindow: 0,
      supportsReasoning: false, maxThinkingLevel: .max)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoder.encode(all)) as? [String: Any])
    XCTAssertEqual(
      Set(object.keys),
      [
        "displayName", "maxOutputTokens", "modalityOverride", "contextWindow", "supportsReasoning",
        "maxThinkingLevel",
      ])
    XCTAssertEqual(object["maxThinkingLevel"] as? String, "max")
    XCTAssertEqual(try decoder.decode(ModelOverrides.self, from: encoder.encode(all)), all)
    XCTAssertEqual(
      try decoder.decode(ModelOverrides.self, from: Data(#"{"maxThinkingLevel":"future"}"#.utf8))
        .maxThinkingLevel, .xhigh)
    XCTAssertThrowsError(
      try decoder.decode(ModelOverrides.self, from: Data(#"{"maxThinkingLevel":5}"#.utf8)))
  }

  func testPersistedEntryStoresBaseUnderLegacyModelKeyAndOmitsEmptyOverrides() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let base = entry()
    let edited = entry(ModelOverrides(displayName: "Edited"))
    let empty = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoder.encode(base)) as? [String: Any])
    XCTAssertNil(empty["overrides"])
    XCTAssertNil(empty["baseModel"])
    XCTAssertNil(empty["id"])
    XCTAssertEqual(empty["uuid"] as? String, "uuid")
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoder.encode(edited)) as? [String: Any])
    XCTAssertEqual((object["model"] as? [String: Any])?["displayName"] as? String, "Original")
    XCTAssertEqual((object["overrides"] as? [String: Any])?["displayName"] as? String, "Edited")
    XCTAssertEqual(try decoder.decode(ModelEntry.self, from: encoder.encode(edited)), edited)
    XCTAssertEqual(edited.id, "provider/custom-reasoner")
    XCTAssertEqual(edited.legacyColonCompositeKey, "provider:custom-reasoner")
  }

  func testLegacyDecodeCreatesUUIDAndStillRequiresBothBooleanFlags() throws {
    let decoder = JSONDecoder()
    let raw: [String: Any] = [
      "providerInstanceId": "p", "model": ["id": "m", "displayName": "M", "provider": "Test"],
      "isCustom": false, "isHidden": false,
    ]
    let value = try decoder.decode(
      ModelEntry.self, from: JSONSerialization.data(withJSONObject: raw))
    XCTAssertFalse(value.uuid.isEmpty)
    XCTAssertEqual(value.id, "p/m")
    XCTAssertTrue(value.overrides.isEmpty)
    XCTAssertNil(value.userModifiedAt)
    for key in ["isCustom", "isHidden"] {
      var missing = raw
      missing.removeValue(forKey: key)
      XCTAssertThrowsError(
        try decoder.decode(ModelEntry.self, from: JSONSerialization.data(withJSONObject: missing)))
    }
    var nulls = raw
    nulls["uuid"] = NSNull()
    nulls["overrides"] = NSNull()
    nulls["userModifiedAt"] = NSNull()
    let nullValue = try decoder.decode(
      ModelEntry.self, from: JSONSerialization.data(withJSONObject: nulls))
    XCTAssertFalse(nullValue.uuid.isEmpty)
    XCTAssertTrue(nullValue.overrides.isEmpty)
  }

  func testEqualityAndHashCollectionsIncludeEveryStoredField() throws {
    let base = entry()
    var variants: [ModelEntry] = [
      ModelEntry(uuid: "other", providerInstanceId: base.providerInstanceId, model: base.baseModel),
      ModelEntry(uuid: base.uuid, providerInstanceId: "other", model: base.baseModel),
      ModelEntry(
        uuid: base.uuid, providerInstanceId: base.providerInstanceId,
        model: LLMModel(id: "other", displayName: "Other", provider: "Test")),
      entry(ModelOverrides(displayName: "Edited")),
    ]
    var custom = base
    custom.isCustom = true
    variants.append(custom)
    var hidden = base
    hidden.isHidden = true
    variants.append(hidden)
    var dated = base
    dated.userModifiedAt = Date(timeIntervalSince1970: 10)
    variants.append(dated)
    var metadata = base.baseModel
    metadata.effortDeclarationIsAuthoritative = false
    variants.append(
      ModelEntry(uuid: base.uuid, providerInstanceId: base.providerInstanceId, model: metadata))
    let decoded = try JSONDecoder().decode(ModelEntry.self, from: JSONEncoder().encode(base))
    XCTAssertEqual(decoded, base)
    XCTAssertEqual(decoded.hashValue, base.hashValue)
    XCTAssertEqual(Set([base, decoded] + variants).count, variants.count + 1)
    let map = Dictionary(
      uniqueKeysWithValues: ([base] + variants).enumerated().map { ($0.element, $0.offset) })
    XCTAssertEqual(map[decoded], 0)
    for (index, value) in variants.enumerated() {
      XCTAssertNotEqual(value, base)
      XCTAssertEqual(map[value], index + 1)
    }
    XCTAssertEqual(variants[0].id, base.id, "Legacy UUID is value state, not composite identity")
  }
}
