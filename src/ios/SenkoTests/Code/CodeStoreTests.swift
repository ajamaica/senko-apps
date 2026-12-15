import XCTest
import Foundation
@testable import Senko

/// Code's app-data store (Phase 2 Task 3): the internal-build flag, recents, project ids and per-project state. No
/// engine: everything here is folders, extended attributes and JSON in app data. Android twin: code/CodeStoreTest.kt.
final class CodeStoreTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func store() -> CodeStore {
        CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                  appData: base.appendingPathComponent("AppData", isDirectory: true),
                  trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    private func folder(_ name: String) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testInternalBuildFlagDoesNotHideCode() {
        XCTAssertFalse(InternalBuild.resolve(debug: false, key: nil))
        XCTAssertTrue(InternalBuild.resolve(debug: false, key: "1"))
        XCTAssertFalse(InternalBuild.resolve(debug: false, key: "0"))
        XCTAssertFalse(InternalBuild.resolve(debug: false, key: ""))
        XCTAssertTrue(CodeFeature.isEnabled, "Code is available without the internal-build key")
    }

    func testRecentsSurviveRestartAndDropMissing() throws {
        let first = store()
        let a = try first.create(name: "alpha")
        Thread.sleep(forTimeInterval: 0.01)
        let b = try first.create(name: "beta")

        let restarted = store()
        XCTAssertEqual(try restarted.recents().map(\.id), [b.id, a.id])

        try FileManager.default.removeItem(at: restarted.library.appendingPathComponent("beta"))
        XCTAssertEqual(try restarted.recents().map(\.id), [a.id])
        XCTAssertEqual(try store().recents().map(\.id), [a.id])
    }

    func testProjectIDSurvivesRenameAndMove() throws {
        let store = store()
        let renamed = try store.create(name: "renamed")
        let outside = try folder("Outside/moved")
        let moved = try store.addFolder(outside)
        guard case .bookmark = moved.location else { return XCTFail("an opened folder is kept as a bookmark") }

        // A rename in Files, and a move of the opened folder to another folder.
        let fm = FileManager.default
        try fm.moveItem(at: store.library.appendingPathComponent("renamed"), to: store.library.appendingPathComponent("renamed 2"))
        let destination = try folder("Elsewhere").appendingPathComponent("moved")
        try fm.moveItem(at: outside, to: destination)

        let recents = try store.recents()
        XCTAssertEqual(Set(recents.map(\.id)), [renamed.id, moved.id])
        let renamedNow = try XCTUnwrap(recents.first { $0.id == renamed.id })
        XCTAssertEqual(renamedNow.location, .library(name: "renamed 2"))
        XCTAssertEqual(renamedNow.title, "renamed 2")
        let movedNow = try XCTUnwrap(recents.first { $0.id == moved.id })
        XCTAssertEqual(try store.resolve(movedNow).standardizedFileURL.resolvingSymlinksInPath().path,
                       destination.standardizedFileURL.resolvingSymlinksInPath().path)
        XCTAssertEqual(store.projectID(of: destination), moved.id)

        // A copy carries the attributes, but gets an id of its own.
        let copy = store.library.appendingPathComponent("renamed copy")
        try fm.copyItem(at: store.library.appendingPathComponent("renamed 2"), to: copy)
        let copied = try store.addFolder(copy)
        XCTAssertNotEqual(copied.id, renamed.id)
        XCTAssertEqual(store.projectID(of: store.library.appendingPathComponent("renamed 2")), renamed.id)
    }

    func testStateIsNotInTheProjectFolder() throws {
        let store = store()
        let recent = try store.create(name: "tidy")
        let root = try store.resolve(recent)
        try Data("hi".utf8).write(to: root.appendingPathComponent("main.swift"))
        let state = CodeProjectState(tabs: [CodeTabState(path: "main.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 1))], scrollLine: 0)],
                                     activeTab: 0, expandedFolders: ["Sources"], paneWidths: ["files": 240])
        try store.saveState(state, for: recent.id)

        let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(contents, ["main.swift"])
        XCTAssertEqual(store.state(for: recent.id), state)
        XCTAssertFalse(store.appData.path.hasPrefix(store.library.path))
    }

    func testStaleBookmarkThrowsBookmarkStale() throws {
        let store = store()
        let recent = CodeRecent(id: CodeProjectID(), title: "gone", location: .bookmark(Data("not a bookmark".utf8)),
                                lastOpened: Date(), isGit: false)
        XCTAssertThrowsError(try store.resolve(recent)) { error in
            XCTAssertEqual(error as? CodeFailure, .bookmarkStale)
        }
    }

    /// Storage that refuses extended attributes: a name longer than the file system allows makes every write fail.
    private func storeWithoutAttributes() -> CodeStore {
        let refused = String(repeating: "x", count: 300)
        return CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                         appData: base.appendingPathComponent("AppData", isDirectory: true),
                         trash: base.appendingPathComponent("Trash", isDirectory: true),
                         ids: OfficeDocumentID(folderIDKey: "\(refused).id", inodeKey: "\(refused).inode"))
    }

    func testIDIsKeptOnStorageWithoutAttributes() throws {
        let store = storeWithoutAttributes()
        let folder = try folder("Picked/plain")
        let first = try store.addFolder(folder)
        XCTAssertNil(store.projectID(of: folder), "the attribute write was refused")
        let second = try store.addFolder(folder)
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(try store.recents().map(\.id), [first.id])

        let made = try store.create(name: "made")
        XCTAssertEqual(try store.addLibraryFolder(name: "made").id, made.id)
        XCTAssertEqual(try store.recents().count, 2)
    }

    func testCopyElsewhereGetsItsOwnIDAndAMovedFolderKeepsIt() throws {
        let store = store()
        let fm = FileManager.default
        let original = try folder("One/app")
        let first = try store.addFolder(original)
        let copy = try folder("Two").appendingPathComponent("app")
        try fm.copyItem(at: original, to: copy)
        let copied = try store.addFolder(copy)
        XCTAssertNotEqual(copied.id, first.id)
        XCTAssertEqual(store.projectID(of: copy), copied.id)
        XCTAssertEqual(store.projectID(of: original), first.id)
        XCTAssertEqual(Set(try store.recents().map(\.id)), [first.id, copied.id])

        // A library project moved out of the library: its old location is gone, so it keeps its id.
        let library = try store.create(name: "lib")
        let moved = try folder("Three").appendingPathComponent("lib")
        try fm.moveItem(at: store.library.appendingPathComponent("lib"), to: moved)
        let again = try store.addFolder(moved)
        XCTAssertEqual(again.id, library.id)
        XCTAssertEqual(Set(try store.recents().map(\.id)), [first.id, copied.id, library.id])
    }

    /// The original's bookmark is checked inside its security scope, balanced: outside the sandbox (iCloud Drive,
    /// another provider) the stat and the attribute read fail without it, and the copy would take the original's id.
    func testCopyCheckRunsInsideTheOriginalsScope() throws {
        let log = ScopeLog()
        let store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                              appData: base.appendingPathComponent("AppData", isDirectory: true),
                              trash: base.appendingPathComponent("Trash", isDirectory: true),
                              access: CodeFolderAccess(start: { log.start($0) }, stop: { log.stop($0) }))
        let original = try folder("Cloud/app")
        let first = try store.addFolder(original)
        let copy = try folder("Local").appendingPathComponent("app")
        try FileManager.default.copyItem(at: original, to: copy)
        log.reset()
        let copied = try store.addFolder(copy)
        XCTAssertNotEqual(copied.id, first.id)
        XCTAssertTrue(log.started.contains(CodeStore.key(original)), "the original's scope was started for the check")
        XCTAssertEqual(log.started.count, log.stopped.count, "every scope started was stopped")
        _ = try store.recents()
        XCTAssertEqual(log.started.count, log.stopped.count)
    }

    func testOpenedFolderKeepsItsTitle() throws {
        let store = store()
        let recent = try store.addFolder(try folder("Picked/site"))
        try store.renameProject(recent.id, to: "My site")
        XCTAssertEqual(try store.recents().first?.title, "My site")
        XCTAssertEqual(try store.recents().first?.title, "My site")
    }

    func testProjectNamesAreChecked() throws {
        let store = store()
        for name in ["", ".", "..", "../up", "a/b", ".hidden", String(repeating: "x", count: 129)] {
            XCTAssertThrowsError(try store.create(name: name), name) { error in
                XCTAssertEqual(error as? CodeFailure, .invalidName, name)
            }
        }
        _ = try store.create(name: "taken")
        XCTAssertThrowsError(try store.create(name: "taken")) { error in
            XCTAssertEqual(error as? CodeFailure, .nameTaken)
        }
    }
}

/// Records security-scope starts and stops by folder path.
private final class ScopeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var starts: [String] = []
    private var stops: [String] = []
    var started: [String] { lock.withLock { starts } }
    var stopped: [String] { lock.withLock { stops } }
    func start(_ url: URL) -> Bool { lock.withLock { starts.append(CodeStore.key(url)) }; return true }
    func stop(_ url: URL) { lock.withLock { stops.append(CodeStore.key(url)) } }
    func reset() { lock.withLock { starts = []; stops = [] } }
}
