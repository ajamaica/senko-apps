import XCTest
@testable import Senko

@MainActor
final class MemoryManagementSettingsTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("memory-settings-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testListingSynthesizesGlobalWithoutCreatingItAndPreservesFileRules() throws {
        let root = try fixture()
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let access = MemorySettingsFiles(root: root, now: { fixed })
        for (name, text) in ["notes.md": "<!-- header -->\n\n" + String(repeating: "好", count: 110),
                             "2026-10-19.md": "daily", ".hidden.md": "hidden", "keep.txt": "keep"] {
            try Data(text.utf8).write(to: root.appendingPathComponent(name))
        }
        let list = access.list()
        XCTAssertEqual(list.map(\.name), ["GLOBAL.md", "notes.md", "2026-10-19.md"])
        XCTAssertEqual(list[0].fileSize, "0 B")
        XCTAssertFalse(list[0].modifiedDate.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("GLOBAL.md").path))
        XCTAssertEqual(list[1].preview, String(repeating: "好", count: 100))
        XCTAssertEqual(list[1].fileSize, "\(Data(("<!-- header -->\n\n" + String(repeating: "好", count: 110)).utf8).count) B")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        XCTAssertEqual(list[0].modifiedDate, formatter.string(from: fixed))
    }

    func testDirtyDraftSurvivesInboundWriteRevertAcceptsItAndSelfNotificationIsSafe() throws {
        let root = try fixture()
        let file = root.appendingPathComponent("GLOBAL.md")
        try Data("loaded".utf8).write(to: file)
        var observed: [String] = []
        var dirtyDuringNotification: [Bool] = []
        var editor: MemorySettingsEditor!
        let access = MemorySettingsFiles(root: root, didSave: { name, global in
            observed.append("\(name):\(global)")
            dirtyDuringNotification.append(editor.isDirty)
            editor.refresh()
        })
        editor = MemorySettingsEditor(name: "GLOBAL.md", isGlobal: true, access: access)
        editor.draft = "typed"
        try Data("incoming".utf8).write(to: file)
        editor.refresh()
        XCTAssertEqual(editor.draft, "typed")
        editor.draft = "loaded"
        XCTAssertFalse(editor.isDirty)
        editor.refresh()
        XCTAssertEqual(editor.draft, "incoming")
        editor.draft = "Exact\n\n日本語\t🙂\n"
        editor.save()
        XCTAssertEqual(try Data(contentsOf: file), Data(editor.draft.utf8))
        XCTAssertFalse(editor.isDirty)
        XCTAssertNil(editor.error)
        XCTAssertEqual(observed, ["GLOBAL.md:true"])
        editor.save() // Save is meaningful even without a dirty gate.
        XCTAssertEqual(observed.count, 2)
        XCTAssertEqual(dirtyDuringNotification, [false, false])
    }

    func testFailedWriteKeepsDraftAndNeverCallsSuccessEffects() throws {
        let root = try fixture()
        let blocked = root.appendingPathComponent("blocked.md")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        var effects = 0
        let access = MemorySettingsFiles(root: root, didSave: { _, _ in effects += 1 })
        let editor = MemorySettingsEditor(name: "blocked.md", isGlobal: false, access: access)
        editor.draft = "keep this"
        editor.save()
        XCTAssertEqual(editor.draft, "keep this")
        XCTAssertTrue(editor.isDirty)
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(effects, 0)
        editor.draft = ""
        XCTAssertFalse(editor.isDirty, "A failed save must not advance the loaded baseline")
    }

    func testDeletionProtectsGlobalAndAllSiblingsAndReportsMissingTarget() throws {
        let root = try fixture()
        let contents = ["GLOBAL.md": "global", "notes.md": "remove", "2026-10-18.md": "keep", "other.txt": "other"]
        for (name, text) in contents { try Data(text.utf8).write(to: root.appendingPathComponent(name)) }
        let state = MemorySettingsState(access: MemorySettingsFiles(root: root))
        state.remove("GLOBAL.md")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("GLOBAL.md")), Data("global".utf8))
        state.remove("notes.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes.md").path))
        for name in ["GLOBAL.md", "2026-10-18.md", "other.txt"] {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), Data(contents[name]!.utf8))
        }
        state.remove("missing.md")
        XCTAssertNotNil(state.error)
        XCTAssertEqual(state.files.map(\.name), ["GLOBAL.md", "2026-10-18.md"])
        // A failed delete must retain the presented row until a later explicit refresh.
        try FileManager.default.removeItem(at: root.appendingPathComponent("2026-10-18.md"))
        state.remove("2026-10-18.md")
        XCTAssertNotNil(state.error)
        XCTAssertEqual(state.files.map(\.name), ["GLOBAL.md", "2026-10-18.md"])
    }

    func testCloudIdentityAndSyncAreSettingsEffectsOnly() async throws {
        XCTAssertEqual(MemorySettingsFiles.record(for: "GLOBAL.md", isGlobal: true).type, "MemoryGlobalV2")
        XCTAssertEqual(MemorySettingsFiles.record(for: "GLOBAL.md", isGlobal: true).id, "memory-global")
        XCTAssertEqual(MemorySettingsFiles.record(for: "notes.md", isGlobal: false).id, "notes")
        XCTAssertEqual(MemorySettingsFiles.record(for: "2026-10-19.md", isGlobal: false).type, "MemoryDailyV2")
        var calls = 0
        let access = MemorySettingsFiles(root: try fixture(), sync: { calls += 1; return 2 })
        let count = await access.sync()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(Notification.Name.memoryFilesDidChange.rawValue, "com.usesenko.app.memoryFilesDidChange")
    }
}
