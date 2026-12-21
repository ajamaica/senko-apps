#if !targetEnvironment(macCatalyst)
import FileProvider
#endif
import XCTest
@testable import Senko

/// TF3 (§8, §15.3 F4, F5, F7, F8): rules of the clean-room file browser that the
/// characterization suite does not pin, plus the bugs this rewrite fixes.
@MainActor
final class FileBrowserRulesTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-tf3-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ rel: String, _ data: Data = Data("x".utf8)) throws -> URL {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func settle(_ vm: FileBrowserViewModel) async {
        try? await Task.sleep(for: .milliseconds(30))
        for _ in 0..<250 where vm.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // F5: one case per row of the §8.7 table.
    func testPreviewKindTable() throws {
        let never: (URL) -> Bool = { _ in false }
        let always: (URL) -> Bool = { _ in true }
        func kind(_ name: String, dir: Bool = false, ql: @escaping (URL) -> Bool = never) -> FilePreviewKind {
            FilePreviewKind.resolve(root.appendingPathComponent(name), isDirectory: dir, canQuickLook: ql)
        }
        XCTAssertEqual(kind("README.MD"), .markdown)
        XCTAssertEqual(kind("notes.mkd"), .markdown)
        XCTAssertEqual(kind("page.xhtml"), .html)
        XCTAssertEqual(kind("main.swift"), .text)
        XCTAssertEqual(kind("Makefile"), .text, "extensionless names from the list are text")
        XCTAssertEqual(kind("LICENSE"), .text)
        XCTAssertEqual(kind("run.log", ql: always), .text, "text wins over Quick Look")
        XCTAssertEqual(kind("photo.png", ql: always), .quickLook)
        XCTAssertEqual(kind("blob.bin"), .info)
        XCTAssertEqual(kind("unknownname"), .info)
        XCTAssertEqual(kind("folder.md", dir: true), .info, "folders always show info")
        // The extension of the link target decides.
        let target = try write("real.md")
        let link = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(FilePreviewKind.resolve(link, isDirectory: false, canQuickLook: never), .markdown)
    }

    // F5: the 2 MiB text cap.
    func testTextPreviewStopsAtTwoMiB() throws {
        let line = Data(String(repeating: "a", count: 1023).utf8) + Data([0x0A])
        var data = Data()
        for _ in 0..<(3 * 1024) { data.append(line) }
        let url = try write("big.log", data)
        let text = try FilePreviewText.read(url, limit: FilePreviewText.textLimit)
        XCTAssertEqual(text.utf8.count, 2 << 20)
        XCTAssertEqual(try FilePreviewText.read(url, limit: nil).utf8.count, 3 << 20, "markdown reads the whole file")
    }

    /// Fixed: a UTF-8 character cut by the 2 MiB limit used to turn the whole preview into Latin-1.
    func testTruncatedUTF8StaysUTF8() {
        let bytes = Data("héllo 中".utf8)
        let cut = bytes.dropLast(1)
        XCTAssertEqual(FilePreviewText.decode(cut, truncated: true), "héllo ")
        XCTAssertEqual(FilePreviewText.decode(Data([0x63, 0x61, 0x66, 0xE9]), truncated: false), "café", "Latin-1 fallback")
    }

    #if !targetEnvironment(macCatalyst)
    // F7
    func testFileProviderParentMapping() {
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/shared/foo"), NSFileProviderItemIdentifier("shared"))
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/shared/a/b/c"), NSFileProviderItemIdentifier("shared/a/b"))
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/skills/s1"), NSFileProviderItemIdentifier("skills"))
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/memory"), .rootContainer)
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/shared"), .rootContainer)
        XCTAssertNil(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/other/x"))
        XCTAssertNil(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/senko/sharedx/y"))
        XCTAssertEqual(FileBrowserSideEffects.fileProviderParent(forDeleted: "/var/minis/memory/m.md"), NSFileProviderItemIdentifier("memory"),
                       "legacy paths are normalised")
    }

    func testGuestDeleteSignalsTheParentEnumerator() {
        let saved = FileBrowserSideEffects.signalEnumerator
        defer { FileBrowserSideEffects.signalEnumerator = saved }
        let box = SignalBox()
        FileBrowserSideEffects.signalEnumerator = { box.append($0) }
        FileBrowserSideEffects.guestItemDeleted("/var/senko/shared/docs/a.txt")
        FileBrowserSideEffects.guestItemDeleted("/root/a.txt")
        XCTAssertEqual(box.items, [NSFileProviderItemIdentifier("shared/docs")])
    }
    #endif

    // F8
    func testSessionFileMapping() {
        let base = root.appendingPathComponent("senko")
        let hit = FileBrowserSideEffects.sessionFile(for: base.appendingPathComponent("sid1/workspace/f.txt"), base: base)
        XCTAssertEqual(hit?.sessionId, "sid1")
        XCTAssertEqual(hit?.relPath, "workspace/f.txt")
        XCTAssertEqual(FileBrowserSideEffects.sessionFile(for: base.appendingPathComponent("s/offloads/a/b.bin"), base: base)?.relPath,
                       "offloads/a/b.bin")
        XCTAssertNil(FileBrowserSideEffects.sessionFile(for: base.appendingPathComponent("sid1/memory/x"), base: base))
        XCTAssertNil(FileBrowserSideEffects.sessionFile(for: base.appendingPathComponent("sid1/workspace"), base: base),
                     "the subfolder itself is not a session file")
        XCTAssertNil(FileBrowserSideEffects.sessionFile(for: root.appendingPathComponent("elsewhere/sid/workspace/f"), base: base))
        // /var and /private/var name the same place.
        let privateBase = URL(fileURLWithPath: "/private/var/mobile/senko")
        XCTAssertEqual(FileBrowserSideEffects.sessionFile(for: URL(fileURLWithPath: "/var/mobile/senko/s/browser/d.pdf"),
                                                          base: privateBase)?.relPath, "browser/d.pdf")
    }

    /// Fixed: entering a linked host folder listed nothing and showed an error.
    func testLinkedHostFolderLists() async throws {
        _ = try write("real/inner.txt")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"),
                                                   withDestinationURL: root.appendingPathComponent("real"))
        let vm = FileBrowserViewModel(rootPath: root, rootLabel: "/r")
        await settle(vm)
        vm.navigateTo(try XCTUnwrap(vm.items.first { $0.name == "alias" }))
        await settle(vm)
        XCTAssertFalse(vm.showError)
        XCTAssertEqual(vm.items.map(\.name), ["inner.txt"])
        XCTAssertEqual(vm.items.first?.url, root.appendingPathComponent("alias/inner.txt"), "entries keep the logical path")
        XCTAssertEqual(vm.displayPath(for: vm.items[0].url), "/r/alias/inner.txt")
    }

    /// A dangling link is listed (so it can be deleted) as a plain linked file.
    func testDanglingHostLinkIsListed() async throws {
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("broken").path, withDestinationPath: "/nonexistent/x")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let broken = try XCTUnwrap(vm.items.first { $0.name == "broken" })
        XCTAssertTrue(broken.isSymlink)
        XCTAssertFalse(broken.isDirectory)
        // …and a dangling link at a target name blocks a copy.
        _ = try write("src/broken", Data("new".utf8))
        let item = try XCTUnwrap(FileItem(url: root.appendingPathComponent("src/broken")))
        XCTAssertThrowsError(try FileBrowserViewModel.transfer(item.url, to: root, move: false)) {
            XCTAssertEqual($0 as? FileBrowserError, .targetExists)
        }
    }

    func testMissingFolderShowsAnErrorAndNoItems() async throws {
        let vm = FileBrowserViewModel(rootPath: root.appendingPathComponent("gone"), rootLabel: "/g")
        await settle(vm)
        XCTAssertTrue(vm.showError)
        XCTAssertTrue(vm.errorMessage.contains("gone"), vm.errorMessage)
        XCTAssertEqual(vm.items, [])
    }

    func testStaleLoadIsDropped() async throws {
        _ = try write("a/one.txt")
        _ = try write("b/two.txt")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        let first = try XCTUnwrap(vm.items.first { $0.name == "a" })
        let second = try XCTUnwrap(vm.items.first { $0.name == "b" })
        vm.navigateTo(first)
        vm.goBack()
        vm.navigateTo(second)
        await settle(vm)
        XCTAssertEqual(vm.pathComponents.last, "b")
        XCTAssertEqual(vm.items.map(\.name), ["two.txt"])
    }

    /// Fixed: rows from the previous folder stayed tappable under the new path until the load ended.
    func testNavigatingClearsOldRowsAtOnce() async throws {
        _ = try write("a/one.txt")
        _ = try write("b.txt")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        vm.isSelecting = true
        vm.selectAll()
        let folder = try XCTUnwrap(vm.items.first { $0.name == "a" })
        vm.navigateTo(folder)
        XCTAssertEqual(vm.items, [], "no old row survives the path change")
        XCTAssertTrue(vm.selection.isEmpty)
        XCTAssertTrue(vm.isLoading)
        await settle(vm)
        vm.goBack()
        XCTAssertEqual(vm.items, [])
        await settle(vm)
        vm.navigateToPathComponent(at: 0)
        XCTAssertEqual(vm.items.map(\.name).sorted(), ["a", "b.txt"], "same folder keeps its rows")
    }

    /// A slow listing of an older path finishes last and publishes nothing.
    func testOlderPathNeverPublishes() async throws {
        let gate = DispatchSemaphore(value: 0)
        let slow = root.appendingPathComponent("slow")
        let fast = root.appendingPathComponent("fast")
        let entry = { @Sendable (folder: URL, name: String) in
            FileItem(url: folder.appendingPathComponent(name), name: name, directory: true, symlink: false, size: 0, modified: nil)
        }
        let vm = FileBrowserViewModel(rootPath: root) { folder in
            switch folder.lastPathComponent {
            case "slow": gate.wait(); return [entry(folder, "stale")]
            case "fast": return [entry(folder, "fresh")]
            default: return [entry(folder, "slow"), entry(folder, "fast")]
            }
        }
        await settle(vm)
        vm.navigateTo(try XCTUnwrap(vm.items.first { $0.url == slow }))
        vm.goBack()
        await settle(vm)
        vm.navigateTo(try XCTUnwrap(vm.items.first { $0.url == fast }))
        await settle(vm)
        gate.signal()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(vm.pathComponents.last, "fast")
        XCTAssertEqual(vm.items.map(\.name), ["fresh"])
    }

    /// Senko's runtime home reads as "Senko", not `/ › var › senko`, and its plumbing folders
    /// show only with hidden files.
    func testSenkoHomeBreadcrumbAndPlumbingFolders() async throws {
        let guest = RuntimeBrowserFiles.root
        let home = guest.appendingPathComponent("var").appendingPathComponent("senko")
        let entry = { @Sendable (folder: URL, name: String) in
            FileItem(url: folder.appendingPathComponent(name), name: name, directory: true, symlink: false, size: 0, modified: nil)
        }
        let vm = FileBrowserViewModel(rootPath: guest, initialPath: home) { folder in
            folder.lastPathComponent == "senko"
                ? ["workspace", "mcp-servers", "offloads", "mounts"].map { entry(folder, $0) }
                : [entry(folder, "inner")]
        }
        await settle(vm)
        XCTAssertEqual(vm.breadcrumb.map(\.label), ["…", "Senko"])
        XCTAssertEqual(vm.breadcrumb.map(\.index), [0, 2])
        XCTAssertEqual(vm.items.map(\.name).sorted(), ["mounts", "workspace"])
        vm.showHidden = true
        XCTAssertEqual(vm.items.map(\.name).sorted(), ["mcp-servers", "mounts", "offloads", "workspace"])
        vm.showHidden = false
        vm.navigateTo(try XCTUnwrap(vm.items.first { $0.name == "workspace" }))
        await settle(vm)
        XCTAssertEqual(vm.breadcrumb.map(\.label), ["…", "Senko", "workspace"])
        XCTAssertEqual(vm.breadcrumb.last?.index, 3)
        vm.navigateToPathComponent(at: 0)
        await settle(vm)
        XCTAssertEqual(vm.breadcrumb.map(\.label), ["/"], "above Senko's home the plain path shows")
    }

    func testVanishedEntriesLeaveTheSelection() async throws {
        let gone = try write("gone.txt")
        _ = try write("kept.txt")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        vm.isSelecting = true
        vm.selectAll()
        try FileManager.default.removeItem(at: gone)
        vm.loadItems()
        await settle(vm)
        XCTAssertEqual(vm.selectedItems.map(\.name), ["kept.txt"])
        XCTAssertEqual(vm.selection.count, 1)
    }

    /// Fixed: a slow earlier load finishing last replaced the picker's rows.
    func testPickerDropsASlowEarlierLoad() async throws {
        let listing = FolderPickerListing()
        let item = { (name: String) in
            FileItem(url: URL(fileURLWithPath: "/tmp/" + name), name: name, directory: true, symlink: false, size: 0, modified: nil)
        }
        let (release, signal) = AsyncStream<Void>.makeStream()
        var started = false
        let slow = Task { @MainActor in
            await listing.load {
                started = true
                for await _ in release { break }
                return [item("stale")]
            }
        }
        while !started { await Task.yield() }
        await listing.load { [item("fresh")] }
        XCTAssertFalse(listing.loading)
        signal.yield()
        await slow.value
        XCTAssertEqual(listing.folders.map(\.name), ["fresh"])
        XCTAssertFalse(listing.loading)
    }

    /// Fixed: deleting a link queued a cloud delete for the synced file it points to.
    func testDeletingALinkNeverMapsToItsTarget() throws {
        let base = root.appendingPathComponent("sessions")
        let report = try write("sessions/s/workspace/report.txt")
        let inside = base.appendingPathComponent("s/workspace/alias")
        let outside = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: inside, withDestinationURL: report)
        try FileManager.default.createSymbolicLink(at: outside, withDestinationURL: report)

        let mapped = FileBrowserSideEffects.sessionFile(for: inside, base: base)
        XCTAssertEqual(mapped?.relPath, "workspace/alias", "the link's own path")
        XCTAssertNil(FileBrowserSideEffects.sessionFile(for: outside, base: base), "not the target")
        XCTAssertEqual(FileBrowserSideEffects.sessionFile(for: report, base: base)?.relPath, "workspace/report.txt")

        let folderLink = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: folderLink, withDestinationURL: base.appendingPathComponent("s/workspace"))
        let throughFolder = folderLink.appendingPathComponent("report.txt")
        XCTAssertEqual(FileBrowserSideEffects.sessionFile(for: throughFolder, base: base)?.relPath, "workspace/report.txt",
                       "parent folders still resolve")
    }

    /// Fixed: an extensionless link to a PDF showed a generic icon.
    func testLinkKindComesFromItsTarget() async throws {
        let pdf = try write("files/paper.pdf")
        let link = root.appendingPathComponent("latest")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: pdf)
        let item = try XCTUnwrap(FileItem(url: link))
        XCTAssertEqual(item.name, "latest")
        XCTAssertEqual(item.iconName, FileKind.pdf.symbol)
        XCTAssertEqual(item.rowSymbol, FileKind.pdf.symbol)
        XCTAssertEqual(item.fileExtension, "pdf")

        let dangling = root.appendingPathComponent("broken.pdf")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "missing.txt")
        XCTAssertEqual(try XCTUnwrap(FileItem(url: dangling)).iconName, FileKind.pdf.symbol, "a dangling link keeps its own name")
    }

    /// Fixed: exporting a link staged the link itself, which breaks once it leaves the folder.
    func testExportCopiesTheFileBehindALink() throws {
        let file = try write("real.txt", Data("content".utf8))
        let link = root.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let folder = root.appendingPathComponent("tmp")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = DocumentExportView.stagedCopy(of: link, in: folder)
        XCTAssertEqual(staged.lastPathComponent, "alias.txt")
        let attributes = try FileManager.default.attributesOfItem(atPath: staged.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try String(contentsOf: staged, encoding: .utf8), "content")
        XCTAssertEqual(DocumentExportView.stagedCopy(of: file, in: root).resolvingSymlinksInPath(),
                       file.resolvingSymlinksInPath(), "a file already in place is left alone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testMissingDateSortsOldestAndUnknownStoredKeyIsName() {
        let dated = FileItem(url: root.appendingPathComponent("d"), name: "d", directory: false, symlink: false, size: 1,
                             modified: Date(timeIntervalSince1970: 10))
        let undated = FileItem(url: root.appendingPathComponent("u"), name: "u", directory: false, symlink: false, size: 1, modified: nil)
        let order = FileListOrder(key: .modified, ascending: true, foldersFirst: true, showHidden: false)
        XCTAssertEqual(order.apply(to: [dated, undated]).map(\.name), ["u", "d"])
        XCTAssertNil(FileSortKey(rawValue: "dateModified"), "unknown stored values fall back to name in the view")
    }

    func testRowSymbolIsOutlineWhileTheModelKeepsFolderFill() {
        let root = URL(fileURLWithPath: "/tmp")
        let folder = FileItem(url: root.appendingPathComponent("dir"), name: "dir", directory: true,
                              symlink: false, size: 0, modified: nil)
        XCTAssertEqual(folder.iconName, "folder.fill")
        XCTAssertEqual(folder.rowSymbol, "folder")
        for name in ["a.txt", "b.png", "c.sh", "d.bin", "e.pdf", "f.py"] {
            let file = FileItem(url: root.appendingPathComponent(name), name: name, directory: false,
                                symlink: false, size: 1, modified: nil)
            XCTAssertEqual(file.rowSymbol, file.iconName)
        }
    }

    func testTogglingSelectionEmptiesItBothWays() {
        let vm = FileBrowserViewModel(rootPath: URL(fileURLWithPath: NSTemporaryDirectory()))
        vm.isSelecting = true
        vm.selection = [URL(fileURLWithPath: "/tmp/one")]
        vm.isSelecting = false
        XCTAssertTrue(vm.selection.isEmpty)
        vm.selection = [URL(fileURLWithPath: "/tmp/two")]
        vm.isSelecting = true
        XCTAssertTrue(vm.selection.isEmpty)
    }

    func testSelectionShrinksAfterTransferAndEnds() async throws {
        _ = try write("one.txt")
        _ = try write("dest/.keep")
        let vm = FileBrowserViewModel(rootPath: root)
        await settle(vm)
        vm.isSelecting = true
        let one = try XCTUnwrap(vm.items.first { $0.name == "one.txt" })
        vm.toggleSelection(one)
        XCTAssertEqual(vm.selectedItems.map(\.name), ["one.txt"])
        let done: Set<URL> = await withCheckedContinuation { c in
            vm.transferItems([one], to: root.appendingPathComponent("dest"), move: true) { c.resume(returning: $0) }
        }
        XCTAssertEqual(done, [one.url])
        XCTAssertTrue(vm.selection.isEmpty)
        XCTAssertFalse(vm.isSelecting, "selection mode ends when nothing is left selected")
    }
}

#if !targetEnvironment(macCatalyst)
private final class SignalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [NSFileProviderItemIdentifier] = []
    var items: [NSFileProviderItemIdentifier] { lock.withLock { stored } }
    func append(_ item: NSFileProviderItemIdentifier) { lock.withLock { stored.append(item) } }
}
#endif

/// Guest-side rules through `RuntimeBrowserFiles` (F4 and §8.2, §8.6).
final class RuntimeBrowserFilesTests: XCTestCase {
    private func withGuestFolder(_ body: @escaping @Sendable (String, URL) throws -> Void) async throws {
        try await Task.detached(priority: .userInitiated) {
            try SandboxKernel.shared.boot()
            let guest = "/root/.fb-tf3-" + UUID().uuidString
            let host = FileManager.default.temporaryDirectory.appendingPathComponent("fb-tf3-src-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: host, withIntermediateDirectories: true)
            defer {
                try? RuntimeBrowserFiles.command("rm -rf -- " + RuntimeBrowserFiles.quote(guest))
                try? FileManager.default.removeItem(at: host)
            }
            try RuntimeBrowserFiles.command("mkdir -p " + RuntimeBrowserFiles.quote(guest))
            try body(guest, host)
        }.value
    }

    private static func names(_ guest: String) throws -> [String] {
        try RuntimeBrowserFiles.list(RuntimeBrowserFiles.url(forGuestPath: guest)).map(\.name).sorted()
    }

    func testAddressing() {
        XCTAssertEqual(RuntimeBrowserFiles.guestPath(RuntimeBrowserFiles.root), "/")
        XCTAssertEqual(RuntimeBrowserFiles.guestPath(RuntimeBrowserFiles.root.appendingPathComponent("var/senko")), "/var/senko")
        XCTAssertEqual(RuntimeBrowserFiles.url(forGuestPath: "/var/senko/"), RuntimeBrowserFiles.root.appendingPathComponent("var/senko"))
        XCTAssertTrue(RuntimeBrowserFiles.isGuest(RuntimeBrowserFiles.root.appendingPathComponent("x")))
        XCTAssertFalse(RuntimeBrowserFiles.isGuest(URL(fileURLWithPath: "/x")))
        XCTAssertEqual(RuntimeBrowserFiles.quote("it's"), "'it'\\''s'")
        XCTAssertNil(RuntimeBrowserFiles.date([]))
        XCTAssertEqual(RuntimeBrowserFiles.date([10, 500_000_000])?.timeIntervalSince1970, 10.5)
        XCTAssertNil(RuntimeBrowserFiles.date([UInt64.max]), "out-of-range seconds are no date, not a crash")
    }

    func testChatAddressing() {
        let chat = "1F0E2C3A-5B6D-4E7F-8A9B-0C1D2E3F4A5B"
        let root = RuntimeBrowserFiles.root(chat: chat)
        let workspace = root.appendingPathComponent("var/senko").appendingPathComponent("workspace")
        XCTAssertEqual(RuntimeBrowserFiles.chat(of: workspace), chat, "every URL under a chat's root keeps the chat")
        XCTAssertEqual(RuntimeBrowserFiles.guestPath(workspace), "/var/senko/workspace")
        XCTAssertTrue(RuntimeBrowserFiles.isGuest(workspace))
        XCTAssertEqual(RuntimeBrowserFiles.url(forGuestPath: "/var/senko/workspace", chat: chat), workspace)
        XCTAssertEqual(RuntimeBrowserFiles.chat(of: RuntimeBrowserFiles.root(chat: "abc_def-1")), "abc_def-1")
        XCTAssertEqual(RuntimeBrowserFiles.root(chat: nil), RuntimeBrowserFiles.root)
        XCTAssertEqual(RuntimeBrowserFiles.root(chat: ""), RuntimeBrowserFiles.root)
        XCTAssertNil(RuntimeBrowserFiles.chat(of: RuntimeBrowserFiles.root.appendingPathComponent("var/senko")))
        XCTAssertNil(RuntimeBrowserFiles.chat(of: URL(fileURLWithPath: "/var/senko")))
    }

    /// A chat's own folders only exist in the runtime opened for that chat. The browser opened
    /// from a chat must list, preview, move, import into and delete from them.
    func testChatFoldersAreBrowsable() async throws {
        let chat = "fb-chat-" + UUID().uuidString
        let chatFolder = AIChatViewModel.senkoPersistentBase.appendingPathComponent(chat, isDirectory: true)
        let workspace = AIChatViewModel.senkoWorkspacePersistentDir(for: chat)
        let attachments = AIChatViewModel.senkoAttachmentsPersistentDir(for: chat)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        try Data("report".utf8).write(to: workspace.appendingPathComponent("report.md"))
        try Data("photo".utf8).write(to: attachments.appendingPathComponent("photo.jpg"))
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("fb-chat-src-" + UUID().uuidString + ".txt")
        try Data("imported".utf8).write(to: source)
        defer {
            try? FileManager.default.removeItem(at: chatFolder)
            try? FileManager.default.removeItem(at: source)
        }

        try await Task.detached(priority: .userInitiated) {
            try SandboxKernel.shared.boot()
            let url = { (path: String) in RuntimeBrowserFiles.url(forGuestPath: path, chat: chat) }
            func names(_ path: String) throws -> [String] { try RuntimeBrowserFiles.list(url(path)).map(\.name).sorted() }

            XCTAssertEqual(try names("/var/senko/workspace"), ["report.md"])
            XCTAssertEqual(try names("/var/senko/attachments"), ["photo.jpg"])
            XCTAssertFalse((try? RuntimeBrowserFiles.list(RuntimeBrowserFiles.url(forGuestPath: "/var/senko/workspace")))?
                .contains { $0.name == "report.md" } ?? false, "without a chat, no chat's files are mounted")

            let report = try XCTUnwrap(RuntimeBrowserFiles.list(url("/var/senko/workspace")).first)
            let preview = try RuntimeBrowserFiles.preview(report)
            defer { try? FileManager.default.removeItem(at: preview.url.deletingLastPathComponent()) }
            XCTAssertEqual(try Data(contentsOf: preview.url), Data("report".utf8))

            try RuntimeBrowserFiles.command("mkdir -p /var/senko/workspace/docs", chat: chat)
            try RuntimeBrowserFiles.transfer(report.url, into: url("/var/senko/workspace/docs"), move: true)
            XCTAssertEqual(try names("/var/senko/workspace/docs"), ["report.md"])
            XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("docs/report.md").path),
                          "the move lands in the chat's folder on the host")

            try RuntimeBrowserFiles.importFile(source, to: "/var/senko/workspace/notes.txt", chat: chat)
            XCTAssertEqual(try Data(contentsOf: workspace.appendingPathComponent("notes.txt")), Data("imported".utf8))

            try RuntimeBrowserFiles.delete(url("/var/senko/attachments/photo.jpg"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: attachments.appendingPathComponent("photo.jpg").path))
        }.value
    }

    // F4
    func testImportFolderAndRefusals() async throws {
        try await withGuestFolder { guest, host in
            let folder = host.appendingPathComponent("pack")
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            for name in ["a.txt", "b.txt", "sub/c.txt"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
            try RuntimeBrowserFiles.importFile(folder, to: guest + "/pack")
            XCTAssertEqual(try Self.names(guest + "/pack"), ["a.txt", "b.txt", "sub"])
            try SandboxKernel.shared.withFiles { files in
                XCTAssertEqual(try files.read(guest + "/pack/sub/c.txt"), Data("sub/c.txt".utf8))
            }
            // A single file.
            try RuntimeBrowserFiles.importFile(folder.appendingPathComponent("a.txt"), to: guest + "/single.txt")
            XCTAssertTrue(try Self.names(guest).contains("single.txt"))

            // A link anywhere in the source is refused, and nothing is left behind.
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("sub/escape"), withDestinationURL: host)
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(folder, to: guest + "/linked"))
            try FileManager.default.removeItem(at: folder.appendingPathComponent("sub/escape"))

            // More than 512 MiB of file bytes (a sparse file) is refused.
            let huge = folder.appendingPathComponent("huge.bin")
            FileManager.default.createFile(atPath: huge.path, contents: nil)
            let handle = try FileHandle(forWritingTo: huge)
            try handle.truncate(atOffset: UInt64(RuntimeBrowserFiles.importMaxBytes) + 1)
            try handle.close()
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(folder, to: guest + "/huge"))

            // An existing name (even a dangling link) is never replaced.
            try RuntimeBrowserFiles.command("ln -s /nonexistent " + RuntimeBrowserFiles.quote(guest + "/dangling"))
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(folder.appendingPathComponent("a.txt"), to: guest + "/dangling")) {
                XCTAssertEqual($0 as? FileBrowserError, .targetExists)
            }
            XCTAssertEqual(try Self.names(guest).filter { $0.hasPrefix(".senko-import-") }, [])
            XCTAssertFalse(try Self.names(guest).contains("linked"))
            XCTAssertFalse(try Self.names(guest).contains("huge"))
        }
    }

    func testListingFlagsLinksAndKeepsDanglingOnes() async throws {
        try await withGuestFolder { guest, _ in
            let q = RuntimeBrowserFiles.quote
            try RuntimeBrowserFiles.command("mkdir \(q(guest + "/dir")); printf 12345 > \(q(guest + "/f")); "
                + "ln -s dir \(q(guest + "/dl")); ln -s missing \(q(guest + "/gone"))")
            let items = try RuntimeBrowserFiles.list(RuntimeBrowserFiles.url(forGuestPath: guest))
            let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
            XCTAssertEqual(byName["dl"]?.isSymlink, true)
            XCTAssertEqual(byName["dl"]?.isDirectory, true, "a link takes its target's kind")
            XCTAssertEqual(byName["gone"]?.isSymlink, true)
            XCTAssertEqual(byName["gone"]?.isDirectory, false)
            XCTAssertEqual(byName["f"]?.size, 5)
            XCTAssertNotNil(byName["f"]?.modified)
            XCTAssertEqual(byName["dl"]?.url, RuntimeBrowserFiles.url(forGuestPath: guest + "/dl"))
        }
    }

    func testGuestTransfersNeverOverwriteAndRefuseSelfNesting() async throws {
        try await withGuestFolder { guest, _ in
            let q = RuntimeBrowserFiles.quote
            try RuntimeBrowserFiles.command("mkdir -p \(q(guest + "/dir/child")) \(q(guest + "/dest")); "
                + "printf one > \(q(guest + "/one")); printf old > \(q(guest + "/dest/one")); ln -s one \(q(guest + "/ln"))")
            let url = { RuntimeBrowserFiles.url(forGuestPath: guest + $0) }
            XCTAssertThrowsError(try RuntimeBrowserFiles.transfer(url("/dir"), into: url("/dir/child"), move: false)) {
                XCTAssertEqual($0 as? FileBrowserError, .intoItself)
            }
            XCTAssertThrowsError(try RuntimeBrowserFiles.transfer(url("/one"), into: url("/dest"), move: true)) {
                XCTAssertEqual($0 as? FileBrowserError, .targetExists)
            }
            try SandboxKernel.shared.withFiles { files in XCTAssertEqual(try files.read(guest + "/dest/one"), Data("old".utf8)) }
            // Copies keep links as links; moves rename.
            try RuntimeBrowserFiles.transfer(url("/ln"), into: url("/dir"), move: false)
            let copied = try RuntimeBrowserFiles.list(url("/dir")).first { $0.name == "ln" }
            XCTAssertEqual(copied?.isSymlink, true)
            try RuntimeBrowserFiles.transfer(url("/dir"), into: url("/dest"), move: true)
            XCTAssertEqual(try Self.names(guest + "/dest"), ["dir", "one"])
            XCTAssertFalse(try Self.names(guest).contains("dir"))
            // Delete is recursive and removes a link, not its target.
            try RuntimeBrowserFiles.delete(url("/ln"))
            XCTAssertTrue(try Self.names(guest).contains("one"))
            try RuntimeBrowserFiles.delete(url("/dest"))
            XCTAssertEqual(try Self.names(guest), ["one"])
        }
    }

    /// Fixed: import checked, then renamed, so a guest task creating the target in between lost it.
    func testImportCollisionNeverReplacesTheTarget() async throws {
        try await withGuestFolder { guest, host in
            let source = host.appendingPathComponent("incoming.txt")
            try Data("imported".utf8).write(to: source)
            let target = guest + "/incoming.txt"
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(source, to: target) { files in
                try Data("guest wrote this".utf8).write(to: files.path(target, writing: true))
            }) { XCTAssertEqual($0 as? FileBrowserError, .targetExists) }
            XCTAssertEqual(try RuntimeBrowserFiles.command("cat " + RuntimeBrowserFiles.quote(target)), "guest wrote this")
            XCTAssertEqual(try Self.names(guest), ["incoming.txt"], "no staging folder is left")

            let folder = host.appendingPathComponent("pack")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("a.txt"))
            let empty = guest + "/pack"
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(folder, to: empty) { files in
                try files.mkdir(empty, parents: false)
            }) { XCTAssertEqual($0 as? FileBrowserError, .targetExists, "an empty folder is not replaced either") }
            XCTAssertEqual(try Self.names(empty), [])
            XCTAssertEqual(try Self.names(guest), ["incoming.txt", "pack"])
        }
    }

    func testTransferNeverMergesIntoAFolderAndChecksThroughLinks() async throws {
        try await withGuestFolder { guest, _ in
            let q = RuntimeBrowserFiles.quote
            let url = { RuntimeBrowserFiles.url(forGuestPath: guest + $0) }
            try RuntimeBrowserFiles.command("mkdir -p \(q(guest + "/dir/sub")) \(q(guest + "/dest"))")
            try RuntimeBrowserFiles.command("ln -s \(q(guest + "/dir/sub")) \(q(guest + "/into"))")
            for move in [false, true] {
                XCTAssertThrowsError(try RuntimeBrowserFiles.transfer(url("/dir"), into: url("/into"), move: move)) {
                    XCTAssertEqual($0 as? FileBrowserError, .intoItself, "a link to a descendant is still a descendant")
                }
            }
            try RuntimeBrowserFiles.transfer(url("/dir"), into: url("/dest"), move: false)
            XCTAssertEqual(try Self.names(guest + "/dest"), ["dir"], "no staging folder is left")
            XCTAssertEqual(try Self.names(guest + "/dest/dir"), ["sub"])
            XCTAssertEqual(try Self.names(guest + "/dir"), ["sub"], "a copy keeps the source")
        }
    }

    /// A link's staged copy keeps the target's name, which is what picks the viewer.
    func testGuestLinkKindAndPreviewComeFromTheTarget() async throws {
        try await withGuestFolder { guest, _ in
            let q = RuntimeBrowserFiles.quote
            try RuntimeBrowserFiles.command("printf '# hi' > \(q(guest + "/doc.md")); ln -s doc.md \(q(guest + "/latest"))")
            let items = try RuntimeBrowserFiles.list(RuntimeBrowserFiles.url(forGuestPath: guest))
            let link = try XCTUnwrap(items.first { $0.name == "latest" })
            XCTAssertEqual(link.targetName, "doc.md")
            XCTAssertEqual(link.iconName, FileKind.text.symbol)
            let staged = try RuntimeBrowserFiles.preview(link)
            defer { try? FileManager.default.removeItem(at: staged.url.deletingLastPathComponent()) }
            XCTAssertEqual(staged.name, "latest")
            XCTAssertEqual(FilePreviewKind.resolve(staged.url, isDirectory: false), .markdown)
        }
    }

    func testPreviewStagesUnderRuntimeExport() async throws {
        try await withGuestFolder { guest, _ in
            try RuntimeBrowserFiles.command("printf staged > " + RuntimeBrowserFiles.quote(guest + "/s.md"))
            let item = try XCTUnwrap(try RuntimeBrowserFiles.list(RuntimeBrowserFiles.url(forGuestPath: guest)).first)
            let staged = try RuntimeBrowserFiles.preview(item)
            defer { try? FileManager.default.removeItem(at: staged.url.deletingLastPathComponent()) }
            XCTAssertTrue(staged.url.isFileURL)
            XCTAssertEqual(staged.url.lastPathComponent, "s.md")
            XCTAssertTrue(staged.url.deletingLastPathComponent().lastPathComponent.hasPrefix("runtime-export-"))
            XCTAssertEqual(try String(contentsOf: staged.url, encoding: .utf8), "staged")
            let host = FileItem(url: staged.url, name: "s.md", directory: false, symlink: false, size: 6, modified: nil)
            XCTAssertEqual(try RuntimeBrowserFiles.preview(host), host, "host items are used in place")
        }
    }
}
