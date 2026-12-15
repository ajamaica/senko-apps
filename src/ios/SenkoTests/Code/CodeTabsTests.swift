import XCTest
import Foundation
@testable import Senko

/// `CodeTabs` (preview tabs, the 20-tab limit, closing, paths that move or vanish) and the workspace model acting on the
/// engine for renames and deletes (Phase 2 Task 8). Android twin: test code/CodeTabsTest.kt.
@MainActor
final class CodeTabsTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeTabsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func paths(_ tabs: CodeTabs) -> [String] { tabs.open.map(\.path) }

    private func path(of id: CodeTab.ID?, in tabs: CodeTabs) -> String? {
        id.flatMap { id in tabs.open.first { $0.id == id }?.path }
    }

    // MARK: CodeTabs

    func testPreviewTabIsReplacedAndPinnedTabStays() throws {
        var tabs = CodeTabs()
        let a = tabs.open("a.swift", preview: true)
        XCTAssertEqual(tabs.active, a)
        XCTAssertEqual(tabs.open.first?.preview, true)
        // The next preview takes the preview's place.
        let b = tabs.open("b.swift", preview: true)
        XCTAssertEqual(paths(tabs), ["b.swift"])
        XCTAssertEqual(tabs.active, b)
        // Pinned (a double tap, or an edit), it stays when another preview opens.
        tabs.pin(try XCTUnwrap(b))
        let c = tabs.open("c.swift", preview: true)
        XCTAssertEqual(paths(tabs), ["b.swift", "c.swift"])
        XCTAssertEqual(tabs.active, c)
        // Opening an open file shows its tab; opened as a pin, it pins it.
        XCTAssertEqual(tabs.open("b.swift", preview: true), b)
        XCTAssertEqual(tabs.active, b)
        XCTAssertEqual(tabs.open("c.swift", preview: false), c)
        XCTAssertEqual(tabs.open.map(\.preview), [false, false])
        // A preview with unsaved edits isn't replaced: it is kept, and the new preview goes after it.
        _ = tabs.open("d.swift", preview: true)
        tabs[2].dirty = true
        _ = tabs.open("e.swift", preview: true)
        XCTAssertEqual(paths(tabs), ["b.swift", "c.swift", "d.swift", "e.swift"])
        XCTAssertEqual(tabs.open.map(\.preview), [false, false, false, true])
    }

    func testCloseReturnsNeighbourAsActive() throws {
        var tabs = CodeTabs()
        let a = tabs.open("a", preview: false)
        let b = tabs.open("b", preview: false)
        let c = tabs.open("c", preview: false)
        tabs.active = b
        // The active tab's right neighbour takes over; at the end, its left one.
        XCTAssertEqual(tabs.close(try XCTUnwrap(b)), c)
        XCTAssertEqual(tabs.close(try XCTUnwrap(c)), a)
        // Closing another tab keeps the active one.
        let d = tabs.open("d", preview: false)
        tabs.active = a
        XCTAssertEqual(tabs.close(try XCTUnwrap(d)), a)
        XCTAssertNil(tabs.close(try XCTUnwrap(a)))
        XCTAssertTrue(tabs.open.isEmpty)
        XCTAssertNil(tabs.active)
    }

    func testTabLimitClosesOldestCleanUnpinned() throws {
        var tabs = CodeTabs()
        var ids: [CodeTab.ID] = []
        for n in 0..<CodeTabs.limit { ids.append(try XCTUnwrap(tabs.open("f\(n).swift", preview: false))) }
        XCTAssertEqual(tabs.open.count, 20)
        // f0 is shown again, and f1 has unsaved edits: the least recently used clean tab other than the active one is f2.
        tabs.activate(ids[0])
        tabs[1].dirty = true
        let twentyFirst = try XCTUnwrap(tabs.open("new.swift", preview: false))
        XCTAssertEqual(tabs.open.count, 20)
        XCTAssertFalse(paths(tabs).contains("f2.swift"))
        XCTAssertTrue(paths(tabs).contains("f0.swift"))
        XCTAssertTrue(paths(tabs).contains("f1.swift"), "a dirty tab is never closed by the limit")
        XCTAssertEqual(tabs.active, twentyFirst)
        // A kept tab closes as readily as a preview would: next goes f3.
        XCTAssertNotNil(tabs.open("next.swift", preview: true))
        XCTAssertFalse(paths(tabs).contains("f3.swift"))
        // Every other tab dirty (the preview too): nothing opens and nothing changes; the dirty preview stays a preview.
        tabs.activate(ids[0])
        for index in tabs.open.indices where tabs.open[index].id != tabs.active { tabs[index].dirty = true }
        let before = tabs
        XCTAssertNil(tabs.open("more.swift", preview: false))
        XCTAssertNil(tabs.open("more.swift", preview: true))
        XCTAssertEqual(tabs, before)
        XCTAssertEqual(tabs.open.first { $0.path == "next.swift" }?.preview, true)
        // The active tab is clean but never the one closed: still refused.
        XCTAssertFalse(tabs.open.first { $0.id == tabs.active }?.dirty ?? true)
        // With one other tab clean again, the open goes ahead and closes that one.
        let clean = try XCTUnwrap(tabs.open.firstIndex { $0.path == "f5.swift" })
        tabs[clean].dirty = false
        XCTAssertNotNil(tabs.open("more.swift", preview: false))
        XCTAssertFalse(paths(tabs).contains("f5.swift"))
        XCTAssertEqual(tabs.open.count, 20)
    }

    /// A tab double-tapped in the tab strip (or edited) is pinned: the next preview opens beside it.
    func testPinFromTabStripKeepsPreview() async throws {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        let root = store.library.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] { try Data("x".utf8).write(to: root.appendingPathComponent(name)) }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open("a.txt", preview: true)
        await model.open("b.txt", preview: true)
        XCTAssertEqual(model.tabs.map(\.path), ["b.txt"], "a preview replaces the preview")
        let b = try XCTUnwrap(model.activeTab)
        model.pin(b)
        await model.open("c.txt", preview: true)
        XCTAssertEqual(model.tabs.map(\.path), ["b.txt", "c.txt"])
        XCTAssertEqual(model.tabs.map(\.preview), [false, true])
    }

    func testRenameAndDeleteUpdateTabs() async throws {
        var tabs = CodeTabs()
        _ = tabs.open("src/a.swift", preview: false)
        _ = tabs.open("src/lib/b.swift", preview: false)
        _ = tabs.open("srcx/c.swift", preview: false)
        tabs.renamed(from: "src", to: "app")
        XCTAssertEqual(paths(tabs), ["app/a.swift", "app/lib/b.swift", "srcx/c.swift"])
        tabs.renamed(from: "app/a.swift", to: "app/z.swift")
        XCTAssertEqual(paths(tabs), ["app/z.swift", "app/lib/b.swift", "srcx/c.swift"])
        // Deleted outside the app: a clean tab closes, a dirty one stays as unsaved with a notice.
        tabs[1].dirty = true
        tabs.deleted("app")
        XCTAssertEqual(paths(tabs), ["app/lib/b.swift", "srcx/c.swift"])
        XCTAssertEqual(tabs.open[0].notice, .deletedOnDisk)
        XCTAssertNil(tabs.open[1].notice)

        // On the engine: the workspace follows a rename and a folder move, keeps a dirty tab of a file deleted on disk,
        // and its save writes the file (and its folder) again.
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        let root = store.library.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try Data("let a = 1\n".utf8).write(to: root.appendingPathComponent("src/a.swift"))
        try Data("b\n".utf8).write(to: root.appendingPathComponent("src/b.txt"))
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open("src/a.swift")
        await model.open("src/b.txt")
        XCTAssertTrue(model.renameEntry("src/a.swift", to: "main.swift"))
        XCTAssertEqual(model.tabs.map(\.path), ["src/main.swift", "src/b.txt"])
        let made = await model.createEntry(named: "lib", in: "", dir: true)
        XCTAssertTrue(made)
        XCTAssertTrue(model.moveEntry("src/main.swift", into: "lib"))
        XCTAssertEqual(model.tabs.map(\.path), ["lib/main.swift", "src/b.txt"])
        let moved = try XCTUnwrap(model.tabs.first)
        XCTAssertEqual(try model.session?.info(buffer: moved.buffer).path, "lib/main.swift", "the engine buffer followed")
        // Refused by the engine: onto an existing name, out of the project.
        XCTAssertFalse(model.renameEntry("src/b.txt", to: "../escape.txt"))
        XCTAssertNotNil(model.error)
        model.error = nil

        // Edit lib/main.swift, then delete it outside the app.
        model.activate(moved.id)
        let caret = [CodeSel(caret: CodePos(line: 0, col: 0))]
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        view.selections = caret
        model.perform(.insert("// kept\n"))
        XCTAssertEqual(model.active?.dirty, true)
        try FileManager.default.removeItem(at: root.appendingPathComponent("lib"))
        await model.foregrounded()
        XCTAssertEqual(model.tabs.map(\.path), ["lib/main.swift", "src/b.txt"])
        XCTAssertEqual(model.tabs.first?.notice, .deletedOnDisk)
        try await model.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("lib/main.swift").path),
                       "autosave waits for Save")
        await model.keepMine()
        XCTAssertNil(model.tabs.first?.notice)
        XCTAssertEqual(model.tabs.first?.dirty, false)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("lib/main.swift"), encoding: .utf8),
                       "// kept\nlet a = 1\n")

        // A clean tab of a file deleted outside the app closes.
        try FileManager.default.removeItem(at: root.appendingPathComponent("src/b.txt"))
        await model.foregrounded()
        XCTAssertEqual(model.tabs.map(\.path), ["lib/main.swift"])

        // Deleted in the app (the view asked first): the tab closes with its unsaved edits, into the trash.
        model.perform(.insert("x"))
        XCTAssertTrue(model.hasUnsavedTabs(under: "lib"))
        XCTAssertTrue(model.deleteEntry("lib"))
        XCTAssertTrue(model.tabs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("lib").path))
        XCTAssertFalse(model.tree.rows.contains { $0.entry.path == "lib" })
    }

    func testQuickOpenDropsStaleAnswersAndListsRecentsFirst() async throws {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        let root = store.library.appendingPathComponent("demo")
        for rel in ["README.md", "src/readme_notes.txt", "src/app.swift", "docs/guide.md"] {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        let answer = await model.quickOpen("readme")
        let found = try XCTUnwrap(answer)
        XCTAssertEqual(found.first?.path, "README.md")
        XCTAssertEqual(found.first?.hits, [0, 1, 2, 3, 4, 5])
        let none = await model.quickOpen("zzzz")
        XCTAssertEqual(none, [])
        // Two queries in flight: whichever was asked last is the only answer shown.
        let older = Task { @MainActor in await model.quickOpen("app") }
        let newer = await model.quickOpen("guide")
        let olderAnswer = await older.value
        let answers = [olderAnswer, newer].compactMap { $0 }
        XCTAssertEqual(answers.count, 1, "a stale answer is dropped")
        // Empty: recently opened files first.
        await model.open("src/app.swift")
        await model.open("docs/guide.md")
        let recentAnswer = await model.quickOpen("")
        let empty = try XCTUnwrap(recentAnswer)
        XCTAssertEqual(Array(empty.prefix(2).map(\.path)), ["docs/guide.md", "src/app.swift"])
        XCTAssertEqual(Set(empty.map(\.path)).count, empty.count, "no file twice")
    }
}
