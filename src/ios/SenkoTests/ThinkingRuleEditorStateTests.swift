import XCTest
@testable import Senko

final class ThinkingRuleEditorStateTests: XCTestCase {
    private func rule(_ format: ThinkingWireFormat?) -> ThinkingRule {
        ThinkingRule(kind: .custom, scope: .modelPattern(" original* "), wireFormat: format,
                     reasoningEcho: .init(fieldName: "hidden", timing: .everyTurn), label: " original ", id: "existing")
    }

    func testUntouchedFormatsAndNilRemainExact() {
        let formats: [ThinkingWireFormat?] = [nil, .omitEverything, .reasoningEffort(offValue: ""), .reasoningEffortNested(offValue: nil), .booleanToggle(path: ""), .extraBodyToggle(path: "odd"), .deepSeekSibling, .qwenDual, .qwenRootOnly, .anthropicThinking(style: .adaptive), .anthropicThinking(style: .budgetTokens), .geminiBudget(floor: 17, canDisable: false), .geminiThinkingLevel, .customPath(path: "custom", values: [.low: "low", .high: "high", .ultra: "hidden"], offValue: "off")]
        for format in formats {
            let original = rule(format)
            XCTAssertEqual(ThinkingRuleDraft(existing: original).patching(original), original)
        }
    }

    func testChangedLabelPreservesConcurrentFormatScopeAndEcho() throws {
        let original = rule(.reasoningEffort(offValue: "none"))
        var draft = ThinkingRuleDraft(existing: original)
        draft.label = " changed "
        var latest = original
        latest.scope = .allModels
        latest.wireFormat = .geminiThinkingLevel
        latest.reasoningEcho = .init(fieldName: "remote", timing: .never)
        let merged = try XCTUnwrap(draft.patching(latest))
        XCTAssertEqual(merged.label, " changed ")
        XCTAssertEqual(merged.scope, latest.scope)
        XCTAssertEqual(merged.reasoningEcho, latest.reasoningEcho)
        XCTAssertEqual(merged.wireFormat, latest.wireFormat)
        XCTAssertEqual(merged.id, original.id)
    }

    func testCustomParametersPatchOnlyEditedValuesAndDetectFormatConflict() throws {
        let original = rule(.customPath(path: "a", values: [.low: "low", .high: "old"], offValue: "off"))
        var draft = ThinkingRuleDraft(existing: original)
        draft.highValue = ""
        var latest = original
        latest.wireFormat = .customPath(path: "remote", values: [.low: "new low", .high: "remote high", .max: "hidden"], offValue: "remote off")
        XCTAssertEqual(try XCTUnwrap(draft.patching(latest)).wireFormat,
                       .customPath(path: "remote", values: [.low: "new low", .high: "", .max: "hidden"], offValue: "remote off"))
        latest.wireFormat = .qwenDual
        XCTAssertNil(draft.patching(latest))
        draft.replaceFormat(.customPath)
        XCTAssertEqual(draft.format, .customPath(path: "", values: [:], offValue: "none"))
        XCTAssertFalse(draft.isValid)
        draft.path = " new.path "
        XCTAssertNotNil(draft.patching(latest))
    }

    func testIdentityValidationAndExplicitSameCaseReplacement() {
        let original = rule(.reasoningEffort(offValue: "custom"))
        var draft = ThinkingRuleDraft(existing: original)
        var different = original
        different.id = "other"
        XCTAssertNil(draft.patching(different))
        different = original
        different.kind = .officialVendor
        XCTAssertNil(draft.patching(different))
        draft.replaceFormat(.reasoningEffort)
        XCTAssertEqual(draft.patching(original)?.wireFormat, .reasoningEffort(offValue: "none"))
        draft.label = " \n "
        XCTAssertFalse(draft.isValid)
        let copy = ThinkingRuleDraft(existing: original, createsNew: true)
        XCTAssertNotEqual(copy.saveValue.id, original.id)
        XCTAssertEqual(copy.saveValue.reasoningEcho, original.reasoningEcho)
        XCTAssertEqual(copy.saveValue.wireFormat, original.wireFormat)
    }
    func testEveryOfferedReplacementUsesNativeDefaultsAndKeepsOpening() {
        let original = rule(.geminiThinkingLevel)
        for choice in ThinkingFormatChoice.allCases {
            var draft = ThinkingRuleDraft(existing: original)
            draft.replaceFormat(choice)
            XCTAssertEqual(draft.opening, original)
            XCTAssertEqual(draft.format, choice.initialFormat)
            XCTAssertTrue(draft.formatReplaced)
            if choice == .customPath { draft.path = " custom.path " }
            XCTAssertEqual(draft.patching(original)?.reasoningEcho, original.reasoningEcho)
        }
    }

    @MainActor
    func testCommitValidatesMergedRecordAndKeepsCurrentPositionOrAppendsNew() async {
        let original = rule(.reasoningEffort(offValue: "none"))
        var draft = ThinkingRuleDraft(existing: original)
        draft.offValue = "minimal"
        var latest = original
        latest.wireFormat = .qwenDual
        let conflict = await commitThinkingRule(draft, read: { [latest] }, write: { _, _ in XCTFail("format conflict"); return true })
        XCTAssertFalse(conflict)
        let missing = await commitThinkingRule(draft, read: { [] }, write: { _, _ in XCTFail("missing rule"); return true })
        XCTAssertFalse(missing)
        draft = ThinkingRuleDraft(existing: original)
        latest = original
        latest.label = " "
        let invalid = await commitThinkingRule(draft, read: { [latest] }, write: { _, _ in XCTFail("invalid latest label"); return true })
        XCTAssertFalse(invalid)
        let other = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "other")
        let saved = await commitThinkingRule(draft, read: { [other, original] }, write: { value, index in
            XCTAssertEqual(index, 1)
            XCTAssertEqual(value.id, original.id)
            return true
        })
        XCTAssertTrue(saved)
        let copy = ThinkingRuleDraft(existing: original, createsNew: true)
        let appended = await commitThinkingRule(copy, read: { [other, original] }, write: { value, index in
            XCTAssertEqual(index, 2)
            XCTAssertNotEqual(value.id, original.id)
            return false
        })
        XCTAssertFalse(appended, "The owner's failure must reach the editor")
    }

    func testOffEditsPreserveUntouchedConcurrentParameters() {
        let original = rule(.customPath(path: "old", values: [.low: "low", .high: "high"], offValue: "off"))
        var latest = original
        latest.wireFormat = .customPath(path: "remote", values: [.low: "remote low", .high: "remote high"], offValue: "remote off")
        var draft = ThinkingRuleDraft(existing: original)
        draft.sendOffValue = false
        XCTAssertEqual(draft.patching(latest)?.wireFormat,
            .customPath(path: "remote", values: [.low: "remote low", .high: "remote high"], offValue: nil))
        draft = ThinkingRuleDraft(existing: original)
        draft.path = " edited.path "
        XCTAssertEqual(draft.patching(latest)?.wireFormat,
            .customPath(path: " edited.path ", values: [.low: "remote low", .high: "remote high"], offValue: "remote off"))
    }

}
