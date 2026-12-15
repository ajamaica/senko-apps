import XCTest
@testable import Senko
final class ProviderEntryEditsTests: XCTestCase {
 private let date = Date(timeIntervalSince1970: 123)
 private func entry(_ uuid: String = "u", model: String = "m") -> ModelEntry {
  ModelEntry(uuid: uuid, providerInstanceId: "p", model: LLMModel(id: model, displayName: model, provider: "test", contextWindow: 100),
   overrides: ModelOverrides(displayName: "User", maxOutputTokens: 45, supportsReasoning: false), isCustom: true, isHidden: true)
 }
 private func config(_ entries: [ModelEntry]) -> ProviderConfig {
  var c = ProviderConfig.empty; c.modelEntries = entries
  c.modelGroups = [ModelGroup(id: "g", name: "Group", memberEntryIds: ["p/m", "u", "p:m", "alias", "other"])]
  c.agentLoopModelEntryIds = c.modelGroups[0].memberEntryIds
  c.defaultPrimaryGroupId = "g"; c.voiceInputGroupId = "g"
  c.sessionBindings["s"] = .init(sessionId: "s", primarySource: .directEntry(modelEntryId: "u"), subModelSource: .group(groupId: "g", resolvedEntryId: "u"))
  return c
 }
 func testAddInfersOnceAndPreservesIdentityAndOverlay() throws {
  let source = entry(), input = config([]); var inferred = source.baseModel
  inferred.modalityOverride = .audioInput; inferred.contextWindow = 999
  var inferences = 0, clocks = 0
  let result = try XCTUnwrap(ProviderEntryEdits.adding(source, to: input, infer: { _ in inferences += 1; return inferred }, now: { clocks += 1; return self.date }))
  let added = try XCTUnwrap(result.modelEntries.first)
  XCTAssertEqual(added.uuid, source.uuid); XCTAssertEqual(added.baseModel, inferred); XCTAssertEqual(added.overrides, source.overrides)
  XCTAssertEqual(added.isCustom, source.isCustom); XCTAssertEqual(added.isHidden, source.isHidden); XCTAssertEqual(added.userModifiedAt, date)
  XCTAssertEqual(inferences, 1); XCTAssertEqual(clocks, 1); XCTAssertEqual(result.modelGroups, input.modelGroups)
 }
 func testAddRejectsCompositeAndUUIDCollisionsWithoutEffects() {
  let input = config([entry()])
  for candidate in [entry("new"), entry("u", model: "different")] {
   XCTAssertNil(ProviderEntryEdits.adding(candidate, to: input,
    infer: { model in XCTFail("no inference for rejected add"); return model }, now: { XCTFail("no timestamp for rejected add"); return self.date }))
  }
 }
 func testUpdateSelectsExactUUIDAmongDuplicateModels() throws {
  let first = entry("first"), second = entry("second"), input = config([first, second])
  var edited = second; edited.isHidden = false; edited.overrides.displayName = "Edited"
  let result = try XCTUnwrap(ProviderEntryEdits.updating(edited, in: input, now: { self.date }))
  XCTAssertEqual(result.modelEntries[0], first)
  edited.userModifiedAt = date; XCTAssertEqual(result.modelEntries[1], edited)
 }
 func testFallbackUpdatePreservesExistingPersistedUUID() throws {
  let stored = entry("stored"), input = config([stored]); var edited = entry("stale")
  edited.overrides.displayName = "Edited"
  let result = try XCTUnwrap(ProviderEntryEdits.updating(edited, in: input, now: { self.date }))
  XCTAssertEqual(result.modelEntries[0].uuid, "stored"); XCTAssertEqual(result.modelEntries[0].overrides, edited.overrides)
  XCTAssertEqual(result.modelEntries[0].userModifiedAt, date)
 }
 func testRepeatedCopiesOfSameRowReceiveOneConsistentEdit() throws {
  let stored = entry(), input = config([stored, stored]); var edited = stored; edited.isHidden = false
  var clocks = 0
  let result = try XCTUnwrap(ProviderEntryEdits.updating(edited, in: input, now: { clocks += 1; return self.date }))
  XCTAssertEqual(result.modelEntries[0], result.modelEntries[1]); XCTAssertFalse(result.modelEntries[1].isHidden)
  XCTAssertEqual(clocks, 1)
 }
 func testMissingUpdateAndAmbiguousUUIDDoNotStampOrWrite() {
  for input in [config([]), config([entry(), entry("u", model: "other")])] {
   XCTAssertNil(ProviderEntryEdits.updating(entry(), in: input, now: { XCTFail("no clock for rejected edit"); return self.date }))
  }
 }
 func testEverySupportedDeleteReferenceRemovesWholeLogicalModel() {
  let input = config([entry(), entry("second"), entry("keep", model: "other")])
  for reference in ["p/m", "u", "p:m", "alias"] {
   let result = ProviderEntryEdits.removing(reference, from: input, aliases: ["alias": "p/m"], now: { self.date })
   XCTAssertEqual(result.config.modelEntries.map(\.uuid), ["keep"])
   XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["other"])
   XCTAssertEqual(result.config.agentLoopModelEntryIds, ["other"])
   XCTAssertTrue(Set(result.recordIDs).isSuperset(of: ["u", "second", "p/m", reference]))
   XCTAssertEqual(Set(result.config.deletedModelEntries.map(\.id)), ["p/m", "u", "second", "p:m", "alias"])
   XCTAssertEqual(result.config.sessionBindings, input.sessionBindings)
   XCTAssertEqual(result.config.voiceInputGroupId, input.voiceInputGroupId)
  }
 }
 func testRemovalStampsOnlyPresentGroupMembersAndRetainsOtherHistory() {
  var input = config([entry()])
  input.modelGroups[0].addedMembers = ["u": .distantPast, "untouched": .distantPast]
  input.modelGroups[0].removedMembers = ["old": .distantPast]
  let result = ProviderEntryEdits.removing("p/m", from: input, aliases: ["alias": "p/m"], now: { self.date })
  XCTAssertEqual(result.config.modelGroups[0].addedMembers, ["untouched": .distantPast])
  XCTAssertEqual(result.config.modelGroups[0].removedMembers, ["p/m": date, "u": date, "p:m": date, "alias": date, "old": .distantPast])
 }
 func testStaleLearnedAliasCannotRemoveAnotherModelsDirectReference() {
  let input = config([entry(), entry("other", model: "other")])
  let result = ProviderEntryEdits.removing("p/m", from: input, aliases: ["other": "p/m"], now: { self.date })
  XCTAssertTrue(result.config.modelGroups[0].memberEntryIds.contains("other"))
  XCTAssertFalse(result.config.deletedModelEntries.contains { $0.id == "other" })
  XCTAssertFalse(result.recordIDs.contains("other"))
 }
 func testDirectReferenceWinsOverConflictingLearnedAliasForSelection() {
  let input = config([entry(), entry("other", model: "other")])
  let result = ProviderEntryEdits.removing("other", from: input, aliases: ["other": "p/m"], now: { self.date })
  XCTAssertEqual(result.config.modelEntries.map(\.uuid), ["u"])
  XCTAssertEqual(result.recordIDs, ["other", "p/other"])
 }
 func testUnknownAndRepeatedDeletionKeepExplicitIntentAndLatestTombstone() {
  var input = config([])
  input.deletedModelEntries = [.init(id: "missing", deletedAt: .distantPast), .init(id: "untouched", deletedAt: .distantPast)]
  let first = ProviderEntryEdits.removing("missing", from: input, aliases: [:], now: { self.date })
  let second = ProviderEntryEdits.removing("missing", from: first.config, aliases: [:], now: { self.date.addingTimeInterval(1) })
  XCTAssertEqual(second.recordIDs, ["missing"])
  XCTAssertEqual(second.config.deletedModelEntries.first { $0.id == "missing" }?.deletedAt, date.addingTimeInterval(1))
  XCTAssertEqual(second.config.deletedModelEntries.first { $0.id == "untouched" }?.deletedAt, .distantPast)
 }
 func testMissingLearnedModelStillCleansItsKnownAliases() {
  let input = config([])
  let result = ProviderEntryEdits.removing("alias", from: input, aliases: ["alias": "p/m", "u": "p/m"], now: { self.date })
  XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["p:m", "other"])
  XCTAssertEqual(result.recordIDs, ["alias", "p/m"])
 }
}
