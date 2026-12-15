import SwiftUI
import XCTest
@testable import Senko

/// TF0 §8 / §15.3 F1–F3, F6, F9: the file browser's listing, sorting,
/// addressing and never-overwrite transfers on a temporary host root.
@MainActor
final class FileBrowserCharacterizationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fb-char-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ rel: String, _ text: String = "x", modified: Date? = nil) throws {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    private func mkdir(_ rel: String, modified: Date? = nil) throws {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    private func settle(_ vm: FileBrowserViewModel, timeout: TimeInterval = 5) async {
        let end = Date().addingTimeInterval(timeout)
        try? await Task.sleep(for: .milliseconds(30))
        while vm.isLoading, Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func names(_ vm: FileBrowserViewModel) -> [String] { vm.items.map(\.name) }

    /// The F1 fixture: `.hidden`, `b.txt` (3 bytes), `A.md` (10 bytes), `dir/`, `link` → dir.
    private func fixture() throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        try write(".hidden", "h", modified: base)
        try write("b.txt", "bbb", modified: base.addingTimeInterval(300))
        try write("A.md", "aaaaaaaaaa", modified: base.addingTimeInterval(100))
        try mkdir("dir", modified: base.addingTimeInterval(200))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"),
                                                   withDestinationURL: root.appendingPathComponent("dir"))
    }

    // F1
    func testDefaultListingOrderAndHiddenFilter() async throws {
        try fixture()
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        XCTAssertEqual(names(vm), ["dir", "link", "A.md", "b.txt"])
        let link = try XCTUnwrap(vm.items.first { $0.name == "link" })
        XCTAssertTrue(link.isSymlink)
        XCTAssertTrue(link.isDirectory, "a link reports its target's folder flag")
        vm.showHidden = true
        vm.loadItems()
        await settle(vm)
        XCTAssertEqual(names(vm), ["dir", "link", ".hidden", "A.md", "b.txt"])
    }

    func testEverySortKeyAndDirection() async throws {
        try fixture()
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let expected: [(FileSortKey, Bool, Bool, [String])] = [
            (.name, true, true, ["dir", "link", "A.md", "b.txt"]),
            (.name, false, true, ["link", "dir", "b.txt", "A.md"]),
            (.name, true, false, ["A.md", "b.txt", "dir", "link"]),
            (.modified, true, false, ["A.md", "dir", "link", "b.txt"]),
            (.modified, false, false, ["b.txt", "link", "dir", "A.md"]),
            (.size, true, true, ["dir", "link", "b.txt", "A.md"]),
            (.kind, true, false, ["dir", "link", "A.md", "b.txt"]),
            (.kind, false, false, ["b.txt", "A.md", "link", "dir"]),
        ]
        for (key, ascending, foldersFirst, order) in expected {
            vm.updateSort(key: key, ascending: ascending, foldersFirst: foldersFirst)
            XCTAssertEqual(names(vm), order, "\(key) asc=\(ascending) foldersFirst=\(foldersFirst)")
        }
    }

    func testSortKeyRawValuesAndDefaults() {
        XCTAssertEqual(FileSortKey.allCases.map(\.rawValue), ["name", "modified", "size", "kind"])
        XCTAssertNil(FileSortKey(rawValue: "date"))
        let vm = FileBrowserViewModel(rootPath: root)
        XCTAssertEqual(vm.sortKey, .name)
        XCTAssertTrue(vm.sortAscending)
        XCTAssertTrue(vm.foldersFirst)
        XCTAssertFalse(vm.showHidden)
    }

    // §8.1 addressing
    func testRootLabelInitialPathAndBreadcrumb() async throws {
        try mkdir("a/b")
        let host = FileBrowserViewModel(rootPath: root)
        XCTAssertEqual(host.rootLabel, root.lastPathComponent)
        XCTAssertEqual(host.pathComponents, [root.lastPathComponent])
        XCTAssertFalse(host.canGoBack)

        let guest = FileBrowserViewModel(rootPath: RuntimeBrowserFiles.root, rootLabel: nil)
        XCTAssertEqual(guest.rootLabel, "/")

        let inside = FileBrowserViewModel(rootPath: root, initialPath: root.appendingPathComponent("a/b"), rootLabel: "/w")
        XCTAssertEqual(inside.pathComponents, ["/w", "a", "b"])
        XCTAssertTrue(inside.canGoBack)
        inside.goBack()
        XCTAssertEqual(inside.pathComponents, ["/w", "a"])
        inside.goBack()
        inside.goBack()
        XCTAssertEqual(inside.pathComponents, ["/w"], "clamped at the root")

        let outside = FileBrowserViewModel(rootPath: root, initialPath: URL(fileURLWithPath: "/tmp/elsewhere"), rootLabel: "/w")
        XCTAssertEqual(outside.pathComponents, ["/w"])

        let crumb = FileBrowserViewModel(rootPath: root, initialPath: root.appendingPathComponent("a/b"), rootLabel: "/w")
        crumb.navigateToPathComponent(at: 1)
        XCTAssertEqual(crumb.pathComponents, ["/w", "a"])
        crumb.navigateToPathComponent(at: 0)
        XCTAssertEqual(crumb.pathComponents, ["/w"])
    }

    func testNavigationKeepsLogicalPathThroughSymlinks() async throws {
        try mkdir("real/inner")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"),
                                                   withDestinationURL: root.appendingPathComponent("real"))
        let vm = FileBrowserViewModel(rootPath: root, rootLabel: "/r")
        await settle(vm)
        let alias = try XCTUnwrap(vm.items.first { $0.name == "alias" })
        vm.navigateTo(alias)
        await settle(vm)
        XCTAssertEqual(vm.pathComponents, ["/r", "alias"])
        // TF3 fix: a symlinked host folder now lists its target's entries under
        // the logical path (it used to fail and keep the previous items).
        XCTAssertFalse(vm.showError)
        XCTAssertEqual(names(vm), ["inner"])
        XCTAssertEqual(vm.items.first?.url, root.appendingPathComponent("alias/inner"))
        let file = FileItem(url: root.appendingPathComponent("x"), name: "x", directory: false, symlink: false, size: 0, modified: nil)
        vm.navigateTo(file)
        XCTAssertEqual(vm.pathComponents, ["/r", "alias"], "files are not entered")
    }

    // F6
    func testCopyAbsolutePathJoinsLabelWithoutDoubleSlash() async throws {
        try mkdir("a/b")
        let vm = FileBrowserViewModel(rootPath: root, initialPath: root.appendingPathComponent("a/b"),
                                      rootLabel: "/var/senko/workspace")
        XCTAssertEqual(vm.displayPath(for: root.appendingPathComponent("a/b/x.png")), "/var/senko/workspace/a/b/x.png")
        let top = FileBrowserViewModel(rootPath: root, rootLabel: "/var/senko/workspace/")
        XCTAssertEqual(top.displayPath(for: root.appendingPathComponent("x.png")), "/var/senko/workspace/x.png")
        let slash = FileBrowserViewModel(rootPath: root, initialPath: root.appendingPathComponent("a"), rootLabel: "/")
        XCTAssertEqual(slash.displayPath(for: root.appendingPathComponent("a/y")), "/a/y")
        let guest = RuntimeBrowserFiles.root.appendingPathComponent("var/senko/z.txt")
        XCTAssertEqual(slash.displayPath(for: guest), "/var/senko/z.txt")
    }

    // F2
    func testDeletingSymlinkKeepsTarget() async throws {
        try write("target.txt", "keep")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("ln"),
                                                   withDestinationURL: root.appendingPathComponent("target.txt"))
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let link = try XCTUnwrap(vm.items.first { $0.name == "ln" })
        vm.deleteItem(link)
        for _ in 0..<100 where names(vm).contains("ln") { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(names(vm), ["target.txt"])
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("target.txt"), encoding: .utf8), "keep")
    }

    func testDeleteFailureMessage() async throws {
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let ghost = FileItem(url: root.appendingPathComponent("ghost"), name: "ghost", directory: false,
                             symlink: false, size: 0, modified: nil)
        vm.deleteItem(ghost)
        for _ in 0..<100 where !vm.showError { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(vm.showError)
        XCTAssertTrue(vm.errorMessage.hasPrefix("Cannot delete ghost: "), vm.errorMessage)
    }

    // F3
    private func transfer(_ vm: FileBrowserViewModel, _ names: [String], to dest: URL, move: Bool) async -> Set<URL> {
        let items = names.map { n -> FileItem in
            FileItem(url: root.appendingPathComponent(n)) ?? FileItem(url: root.appendingPathComponent(n), name: n,
                                                                   directory: false, symlink: false, size: 0, modified: nil)
        }
        return await withCheckedContinuation { c in
            vm.transferItems(items, to: dest, move: move) { c.resume(returning: $0) }
        }
    }

    func testCopyFolderIntoItselfOrDescendantIsRefused() async throws {
        try mkdir("dir/child")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        var done = await transfer(vm, ["dir"], to: root.appendingPathComponent("dir/child"), move: false)
        XCTAssertEqual(done, [])
        XCTAssertTrue(vm.showError)
        XCTAssertTrue(vm.errorMessage.hasPrefix("dir: "), vm.errorMessage)
        vm.showError = false
        done = await transfer(vm, ["dir"], to: root.appendingPathComponent("dir"), move: true)
        XCTAssertEqual(done, [])
        XCTAssertTrue(vm.showError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("dir/child").path))
    }

    func testNeverOverwriteAndStopAtFirstFailure() async throws {
        try write("one.txt", "1")
        try write("two.txt", "2")
        try write("three.txt", "3")
        try write("dest/two.txt", "existing")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let done = await transfer(vm, ["one.txt", "two.txt", "three.txt"], to: root.appendingPathComponent("dest"), move: false)
        XCTAssertEqual(done.map(\.lastPathComponent).sorted(), ["one.txt"])
        XCTAssertTrue(vm.showError)
        XCTAssertTrue(vm.errorMessage.hasPrefix("two.txt: "), vm.errorMessage)
        let dest = root.appendingPathComponent("dest")
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("two.txt"), encoding: .utf8), "existing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("three.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("one.txt").path), "copy keeps the source")
    }

    func testMoveIntoSameFolderFailsAsTargetExists() async throws {
        try write("m.txt", "m")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let done = await transfer(vm, ["m.txt"], to: root, move: true)
        XCTAssertEqual(done, [])
        XCTAssertTrue(vm.errorMessage.hasPrefix("m.txt: "), vm.errorMessage)
    }

    func testMoveSucceedsAndRemovesSource() async throws {
        try write("m.txt", "m")
        try mkdir("dest")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let done = await transfer(vm, ["m.txt"], to: root.appendingPathComponent("dest"), move: true)
        XCTAssertEqual(done.map(\.lastPathComponent), ["m.txt"])
        XCTAssertFalse(vm.showError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("m.txt").path))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("dest/m.txt"), encoding: .utf8), "m")
    }

    // §8.8 host import never overwrites.
    func testHostImportKeepsExistingFiles() async throws {
        try write("dup.txt", "original")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("fb-src-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("new".utf8).write(to: outside.appendingPathComponent("dup.txt"))
        try Data("fresh".utf8).write(to: outside.appendingPathComponent("fresh.txt"))
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        vm.importFiles([outside.appendingPathComponent("dup.txt"), outside.appendingPathComponent("fresh.txt")])
        for _ in 0..<150 where !vm.showError { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(vm.errorMessage, "Failed to import 1 file(s). Existing files are preserved.")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("dup.txt"), encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("fresh.txt"), encoding: .utf8), "fresh")
    }

    // §8.2 rows
    func testRowIconsByExtension() {
        func icon(_ name: String, dir: Bool = false) -> String {
            FileItem(url: root.appendingPathComponent(name), name: name, directory: dir, symlink: false, size: 0, modified: nil).iconName
        }
        XCTAssertEqual(icon("d", dir: true), "folder.fill")
        XCTAssertEqual(icon("a.md"), "doc.text")
        XCTAssertEqual(icon("a.sh"), "terminal")
        XCTAssertEqual(icon("a.py"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(icon("a.swift"), "curlybraces")
        XCTAssertEqual(icon("a.PNG"), "photo")
        XCTAssertEqual(icon("a.flac"), "music.note")
        XCTAssertEqual(icon("a.mkv"), "film")
        XCTAssertEqual(icon("a.xz"), "doc.zipper")
        XCTAssertEqual(icon("a.pdf"), "doc.richtext")
        XCTAssertEqual(icon("a.bin"), "doc")
    }

    func testRowDateBuckets() {
        func date(_ d: Date?) -> String {
            FileItem(url: root, name: "x", directory: false, symlink: false, size: 0, modified: d).formattedDate
        }
        XCTAssertEqual(date(nil), "")
        XCTAssertEqual(date(Calendar.current.date(byAdding: .day, value: -1, to: Date())!), "Yesterday")
        let threeDays = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
        let weekday = DateFormatter()
        weekday.dateFormat = "EEEE"
        XCTAssertEqual(date(threeDays), weekday.string(from: threeDays))
    }

    // F9 / §8.12
    func testDocumentExportStagesCopyInTmpReplacingOlder() async throws {
        let name = "export-char-\(UUID().uuidString.prefix(6)).txt"
        let source = root.appendingPathComponent(name)
        try Data("v2".utf8).write(to: source)
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data("v1-old".utf8).write(to: staged)
        defer { try? FileManager.default.removeItem(at: staged) }
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        _ = host.host(DocumentExportView(fileURL: source), width: 390, height: 600, settleFor: 0.5)
        XCTAssertEqual(try String(contentsOf: staged, encoding: .utf8), "v2")
    }
}
