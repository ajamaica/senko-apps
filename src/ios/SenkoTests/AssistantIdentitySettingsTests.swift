import XCTest
@testable import Senko

@MainActor
final class AssistantIdentitySettingsTests: XCTestCase {
    private var original: SoulFile {
        SoulFile(metadata: SoulMetadata(name: "Senko", emoji: "legacy 🦊", style: "Warm", lang: "fr-CA", icon: "🐱"), body: "Keep it short.")
    }

    func testCleanChangeRevertAndLoad() {
        var editor = SoulIdentityDraft(file: original)
        XCTAssertFalse(editor.isDirty)
        editor.draft.metadata.style = "Direct"
        XCTAssertTrue(editor.isDirty)
        editor.draft.metadata.style = original.metadata.style
        XCTAssertFalse(editor.isDirty)
        editor.draft.body = "Changed"
        editor.load(original)
        XCTAssertEqual(editor.draft, original)
        XCTAssertFalse(editor.isDirty)
    }

    func testSaveTrimsNameAndPreservesOtherPayloadFields() throws {
        var editor = SoulIdentityDraft(file: original)
        editor.draft.metadata.name = "  First\n"
        var written: SoulFile?
        try editor.save { written = $0 }
        XCTAssertEqual(written?.metadata.name, "First")
        XCTAssertEqual(written?.metadata.emoji, original.metadata.emoji)
        XCTAssertEqual(written?.metadata.lang, "fr-CA")
        XCTAssertEqual(written?.metadata.icon, "🐱")
        XCTAssertEqual(editor.draft.metadata.name, "  First\n")
        XCTAssertFalse(editor.isDirty)
    }

    func testPaddedBaselineIsDirtyAndBlankNameUsesNativeEmptyPayload() {
        var padded = original
        padded.metadata.name = " Senko "
        XCTAssertTrue(SoulIdentityDraft(file: padded).isDirty)
        var editor = SoulIdentityDraft(file: original)
        editor.draft.metadata.name = " \n "
        XCTAssertEqual(editor.saveValue.metadata.name, "")
        XCTAssertEqual(SoulMDParser.parse(SoulMDParser.serialize(editor.saveValue)).metadata.name, SoulMetadata.default.name)
    }

    func testFailureAndCancellationKeepDraftAndBaseline() {
        for error in [NSError(domain: "Identity", code: 1) as Error, CancellationError()] {
            var editor = SoulIdentityDraft(file: original)
            editor.draft.body = "Unsaved"
            let changed = editor.draft
            XCTAssertThrowsError(try editor.save { _ in throw error })
            XCTAssertEqual(editor.draft, changed)
            XCTAssertTrue(editor.isDirty)
            editor.draft = original
            XCTAssertFalse(editor.isDirty)
        }
    }

    func testResetIsUnsavedUntilSave() throws {
        var editor = SoulIdentityDraft(file: original)
        editor.draft = SoulMDParser.parse(SoulStore.defaultContent)
        XCTAssertTrue(editor.isDirty)
        try editor.save { XCTAssertEqual($0, SoulMDParser.parse(SoulStore.defaultContent)) }
        XCTAssertFalse(editor.isDirty)
    }

    func testNativeBodyLimitAtExactAndOverMixedScriptBoundary() {
        let exact = String(repeating: "中 word ", count: 1000)
        XCTAssertEqual(SoulStore.tokenCount(exact), 2000)
        XCTAssertFalse(SoulStore.isOverLimit(exact).isOverLimit)
        XCTAssertEqual(SoulStore.isOverLimit(exact + "🐳"), .overLimit(count: 2001, cap: 2000))
    }

    func testEmojiNormalizationKeepsWholeLastGrapheme() {
        for emoji in ["🐳", "👩🏽‍💻", "🇯🇵", "1️⃣"] {
            XCTAssertEqual(normalizeIdentityEmoji("✨abc" + emoji), emoji)
        }
        XCTAssertEqual(normalizeIdentityEmoji("123 abc#*"), "")
    }
}
