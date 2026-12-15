import XCTest
@testable import Senko

@MainActor
final class EnvironmentVariablesSettingsTests: XCTestCase {
    func testExistingLinkResolvesOnlySelectedValueAndPreservesIdentity() {
        let entries = [EnvVarEntry(id: "other", key: "OTHER"),
                       EnvVarEntry(id: "stable", key: "TOKEN", note: "Keep this note")]
        let pending = DeepLinkCoordinator.EnvVarCreate(key: " token \n", value: "incoming", note: "Ignored")
        let cases: [(String?, EnvVarLinkAction)] = [
            ("incoming", .none),
            ("", .fill(id: "stable", key: "TOKEN", value: "incoming")),
            (nil, .fill(id: "stable", key: "TOKEN", value: "incoming")),
            ("old", .replace(id: "stable", key: "TOKEN", value: "incoming"))
        ]
        for (current, expected) in cases {
            var reads: [String] = []
            let action = EnvVarLinkAction.resolve(pending, entries: entries) { key in
                reads.append(key)
                return current
            }
            XCTAssertEqual(action, expected)
            XCTAssertEqual(reads, ["TOKEN"])
        }
    }

    func testNewLinkPreservesRawPrefillWithoutReadingSecrets() {
        let pending = DeepLinkCoordinator.EnvVarCreate(key: " new_key \n", value: "a\né\tb", note: " note \n")
        var reads = 0
        let action = EnvVarLinkAction.resolve(pending, entries: [EnvVarEntry(key: "OTHER")]) { _ in
            reads += 1
            return "unused"
        }
        guard case .add(let draft) = action else { return XCTFail("Expected an add draft") }
        XCTAssertFalse(draft.isEditing)
        XCTAssertNil(draft.entryID)
        XCTAssertEqual(draft.key, pending.key)
        XCTAssertEqual(draft.value, pending.value)
        XCTAssertEqual(draft.note, pending.note)
        var edited = draft
        edited.value = "edited"
        XCTAssertEqual(edited.id, draft.id)
        XCTAssertEqual(reads, 0)
    }

    func testEditDraftDelegatesRawKeyAndValueWithStableIDAndTrimsOnlyNote() {
        var draft = EnvVarDraft(entryID: "stable", key: "OLD", value: "before", note: "before")
        draft.key = " renamed \n"
        draft.value = "a\né\tb"
        draft.note = " \n note\tinside \n"
        var submitted: [String] = []
        var updates = 0
        draft.save(add: { _, _, _ in XCTFail("Edit must not add") }, update: { id, key, value, note in
            updates += 1
            submitted = [id, key, value, note]
        })
        XCTAssertTrue(draft.isEditing)
        XCTAssertEqual(draft.id, "stable")
        XCTAssertEqual(draft.entryID, "stable")
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(submitted, ["stable", " renamed \n", "a\né\tb", "note\tinside"])
    }

    func testRawNameValidationAndEmptyValueAddDelegation() {
        for key in ["1A", "_A", " A", "A ", "é"] {
            XCTAssertFalse(EnvVarDraft(key: key).isValid, key)
        }
        let draft = EnvVarDraft(key: "A_1", value: "", note: " note \n")
        XCTAssertTrue(draft.isValid)
        var submitted: [String] = []
        var adds = 0
        draft.save(add: { key, value, note in
            adds += 1
            submitted = [key, value, note]
        }, update: { _, _, _, _ in XCTFail("Add must not update") })
        XCTAssertEqual(adds, 1)
        XCTAssertEqual(submitted, ["A_1", "", "note"])
    }
}
