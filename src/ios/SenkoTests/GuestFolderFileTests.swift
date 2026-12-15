import XCTest
@testable import Senko

/// Files the app keeps in folders the guest can write are never read or
/// written through a symbolic link. Real temporary folders and real links;
/// the "app file" holds made-up text.
@MainActor
final class GuestFolderFileTests: XCTestCase {
    private var root: URL!
    private var mount: URL!
    private var appFile: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("guest-folder-\(UUID().uuidString)")
        mount = root.appendingPathComponent("memory")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        appFile = root.appendingPathComponent("app.sqlite")
        try Data("made-up app data".utf8).write(to: appFile)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func link(_ name: String, to destination: URL) throws -> URL {
        let url = mount.appendingPathComponent(name)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destination)
        return url
    }

    func testPlainFilesReadAndWrite() throws {
        let file = mount.appendingPathComponent("GLOBAL.md")
        try GuestFolderFile.write(Data("first".utf8), to: file)
        XCTAssertEqual(GuestFolderFile.text(at: file), "first")
        try GuestFolderFile.write(Data("second".utf8), to: file)
        XCTAssertEqual(GuestFolderFile.text(at: file), "second")
        XCTAssertTrue(GuestFolderFile.isPlainFile(file))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: mount.path), ["GLOBAL.md"])
    }

    func testLinksReadAsMissing() throws {
        let file = try link("GLOBAL.md", to: appFile)
        let folder = try link("folder", to: root)
        XCTAssertNil(GuestFolderFile.data(at: file))
        XCTAssertNil(GuestFolderFile.data(at: folder))
        XCTAssertFalse(GuestFolderFile.isPlainFile(file))
        XCTAssertTrue(GuestFolderFile.isPresent(file))
    }

    func testWritesReplaceALinkInsteadOfWritingThroughIt() throws {
        let file = try link("servers.json", to: appFile)
        try GuestFolderFile.write(Data("{}".utf8), to: file)
        XCTAssertEqual(try String(contentsOf: appFile, encoding: .utf8), "made-up app data")
        XCTAssertTrue(GuestFolderFile.isPlainFile(file))
        let missing = root.appendingPathComponent("created-through-link")
        let dangling = try link("SOUL.md", to: missing)
        try GuestFolderFile.write(Data("soul".utf8), to: dangling)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testOversizedFilesAreNotRead() throws {
        let file = mount.appendingPathComponent("big")
        try Data(count: 10).write(to: file)
        XCTAssertNil(GuestFolderFile.data(at: file, limit: 9))
        XCTAssertEqual(GuestFolderFile.data(at: file, limit: 10)?.count, 10)
    }

    func testReadsSayWhyThereIsNoContentAndUpdatesNeverStartFromAnUnreadFile() throws {
        let big = mount.appendingPathComponent("big")
        try Data(count: 10).write(to: big)
        let link = try link("link", to: appFile)
        XCTAssertEqual(GuestFolderFile.read(at: big, limit: 9), .tooLarge)
        XCTAssertEqual(GuestFolderFile.read(at: link), .link)
        XCTAssertEqual(GuestFolderFile.read(at: mount.appendingPathComponent("none")), .missing)
        XCTAssertEqual(GuestFolderFile.read(at: mount), .unreadable)
        XCTAssertEqual(try GuestFolderFile.textForUpdate(at: link), "")
        XCTAssertThrowsError(try GuestFolderFile.textForUpdate(at: big, limit: 9))
    }

    func testAnOversizedDailyLogIsNotRebuiltFromRemoteEntries() throws {
        let day = "2026-11-27"
        let daily = mount.appendingPathComponent("\(day).md")
        FileManager.default.createFile(atPath: daily.path, contents: nil)
        let handle = try FileHandle(forWritingTo: daily)
        try handle.truncate(atOffset: UInt64(GuestFolderFile.readLimit + 1))
        try handle.close()
        let entries = #"[{"timestamp":"2026-11-27 10:00:00","content":"a made-up note"}]"#
        XCTAssertFalse(MemoryRecordHydrators.mergeDaily(day: day, entriesJson: entries, directory: mount))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: daily.path)[.size] as? Int, GuestFolderFile.readLimit + 1)
    }

    func testTheStartupSweepRemovesRuleBreakingLinksOnlyInAppFolders() throws {
        let fm = FileManager.default
        let sessions = root.appendingPathComponent("sessions")
        let workspace = sessions.appendingPathComponent("chat/workspace/a")
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: mount.appendingPathComponent("escape").path, withDestinationPath: "../app.sqlite")
        try fm.createSymbolicLink(atPath: mount.appendingPathComponent("good").path, withDestinationPath: "GLOBAL.md")
        try fm.createSymbolicLink(atPath: workspace.appendingPathComponent("up").path, withDestinationPath: "..")
        try fm.createSymbolicLink(atPath: workspace.appendingPathComponent("mid").path, withDestinationPath: "x/../../..")
        let connected = root.appendingPathComponent("connected")
        try fm.createDirectory(at: connected, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: connected.appendingPathComponent("escape").path, withDestinationPath: "../app.sqlite")
        let swept = SandboxKernel.sweepAppFolderLinks(shared: [mount], sessionsRoot: sessions)
        XCTAssertEqual(swept.removed, 2)
        XCTAssertEqual(swept.failed, 0)
        XCTAssertFalse(GuestFolderFile.isPresent(mount.appendingPathComponent("escape")))
        XCTAssertFalse(GuestFolderFile.isPresent(workspace.appendingPathComponent("mid")))
        XCTAssertTrue(GuestFolderFile.isLink(mount.appendingPathComponent("good")))
        XCTAssertTrue(GuestFolderFile.isLink(workspace.appendingPathComponent("up")))
        XCTAssertTrue(GuestFolderFile.isLink(connected.appendingPathComponent("escape")))
        XCTAssertTrue(fm.fileExists(atPath: appFile.path))
    }

    func testTheSweepCountsDepthFromTheRootItWasGiven() throws {
        // The root is given through a link that is shorter than the real path, as /var is to
        // /private/var: depth must not come from subtracting path components.
        let fm = FileManager.default
        let real = root.appendingPathComponent("deep/er/mount")
        try fm.createDirectory(at: real.appendingPathComponent("a"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("short").path, withDestinationPath: "deep/er")
        let given = root.appendingPathComponent("short/mount")
        try fm.createSymbolicLink(atPath: real.appendingPathComponent("a/up").path, withDestinationPath: "..")
        try fm.createSymbolicLink(atPath: real.appendingPathComponent("a/over").path, withDestinationPath: "../..")
        let swept = GuestFolderFile.removeRuleBreakingLinks(in: given)
        XCTAssertEqual(swept.removed, 1)
        XCTAssertTrue(GuestFolderFile.isLink(real.appendingPathComponent("a/up")))
        XCTAssertFalse(GuestFolderFile.isPresent(real.appendingPathComponent("a/over")))
        if FileManager.default.fileExists(atPath: "/private/var"), mount.path.hasPrefix("/var/") || mount.path.hasPrefix("/private/var/") {
            let other = URL(fileURLWithPath: mount.path.hasPrefix("/var/") ? "/private" + mount.path : String(mount.path.dropFirst(8)))
            try fm.createDirectory(at: mount.appendingPathComponent("b"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: mount.appendingPathComponent("b/over").path, withDestinationPath: "../..")
            XCTAssertEqual(GuestFolderFile.removeRuleBreakingLinks(in: other).removed, 1)
        }
    }

    func testTheLaunchSweepRunsOncePerAppVersion() throws {
        let fm = FileManager.default
        let marker = root.appendingPathComponent("state/senko-link-sweep-version")
        let sessions = root.appendingPathComponent("no-sessions")
        try fm.createSymbolicLink(atPath: mount.appendingPathComponent("escape").path, withDestinationPath: "../app.sqlite")
        XCTAssertEqual(SandboxKernel.sweepAppFolderLinksOncePerVersion(marker: marker, version: "7", shared: [mount], sessionsRoot: sessions)?.removed, 1)
        XCTAssertEqual(GuestFolderFile.text(at: marker), "7")
        try fm.createSymbolicLink(atPath: mount.appendingPathComponent("later").path, withDestinationPath: "../app.sqlite")
        XCTAssertNil(SandboxKernel.sweepAppFolderLinksOncePerVersion(marker: marker, version: "7", shared: [mount], sessionsRoot: sessions))
        XCTAssertTrue(GuestFolderFile.isLink(mount.appendingPathComponent("later")))
        XCTAssertEqual(SandboxKernel.sweepAppFolderLinksOncePerVersion(marker: marker, version: "8", shared: [mount], sessionsRoot: sessions)?.removed, 1)
        XCTAssertEqual(GuestFolderFile.text(at: marker), "8")
    }

    func testAWritableMountHoldingAReadOnlyOneBecomesReadOnly() {
        let mounts = [
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs"), target: "/var/senko/mounts/docs", readOnly: false),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs/Private"), target: "/var/senko/mounts/private", readOnly: true),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs/Private/Drafts"), target: "/var/senko/mounts/drafts", readOnly: false),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs-other"), target: "/var/senko/mounts/other", readOnly: false),
        ]
        XCTAssertEqual(SandboxKernel.readOnlyWhereNested(mounts).map(\.readOnly), [true, true, false, false])
    }

    func testTheSameFolderUnderTwoNamesIsReadOnlyWhenEitherIs() {
        let mounts = [
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs"), target: "/var/senko/mounts/a", readOnly: false),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/folders/Docs/"), target: "/var/senko/mounts/b", readOnly: true),
        ]
        XCTAssertEqual(SandboxKernel.readOnlyWhereNested(mounts).map(\.readOnly), [true, true])
    }
}
