import XCTest
@testable import Senko

/// The memory inspector and memory-write revocation read and rewrite files in
/// the guest-writable memory folder: never through a link, and never rewriting
/// a file they could not read. The "app file" holds made-up text.
@MainActor
final class MemoryInspectorLinkTests: XCTestCase {
    private var root: URL!
    private var memory: URL!
    private var appFile: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("inspector-links-\(UUID().uuidString)")
        memory = root.appendingPathComponent("memory")
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        appFile = root.appendingPathComponent("app.sqlite")
        try Data("made-up app data\n<!-- 2027-01-15 08:00:00 -->\nsecret entry\n".utf8).write(to: appFile)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testLinksAreNotShownAndSavesReplaceThem() throws {
        let files = MemoryInspectorFiles(root: memory, now: now)
        let global = memory.appendingPathComponent("GLOBAL.md")
        try FileManager.default.createSymbolicLink(at: global, withDestinationURL: appFile)
        XCTAssertEqual(files.read("GLOBAL.md"), "")
        XCTAssertFalse(files.context().contains { $0.text.contains("made-up") })
        try files.save("GLOBAL.md", text: "user text")
        XCTAssertTrue(GuestFolderFile.isPlainFile(global))
        XCTAssertTrue(try String(contentsOf: appFile, encoding: .utf8).hasPrefix("made-up app data"))
    }

    func testRevokingAnEntryNeverReadsOrRewritesThroughALink() throws {
        let files = MemoryInspectorFiles(root: memory, now: now)
        try FileManager.default.createSymbolicLink(at: memory.appendingPathComponent(files.name(daysAgo: 0)), withDestinationURL: appFile)
        XCTAssertThrowsError(try files.mutate("secret entry", replacement: nil))
        XCTAssertTrue(try String(contentsOf: appFile, encoding: .utf8).contains("secret entry"))
    }

    func testAFileThatWasNotReadIsNotRewritten() throws {
        let files = MemoryInspectorFiles(root: memory, now: now)
        let name = files.name(daysAgo: 0)
        try Data([0xFF, 0xFE, 0x00]).write(to: memory.appendingPathComponent(name))
        XCTAssertThrowsError(try files.readForUpdate(name))
        XCTAssertEqual(files.read(name), "")
    }

    func testTheSettingsEditorShowsAnUnreadableFileAsAnErrorAndNeverSavesOverIt() throws {
        let access = MemorySettingsFiles(root: memory)
        let bad = memory.appendingPathComponent("2027-01-15.md")
        try Data([0xFF, 0xFE, 0x00]).write(to: bad)
        XCTAssertTrue(access.cannotShow("2027-01-15.md"))
        let editor = MemorySettingsEditor(name: "2027-01-15.md", isGlobal: false, access: access)
        XCTAssertEqual(editor.draft, "")
        XCTAssertNotNil(editor.error)
        editor.draft = "replacement"
        editor.save()
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(try Data(contentsOf: bad), Data([0xFF, 0xFE, 0x00]))
        XCTAssertFalse(access.cannotShow("missing.md"))
        try access.write("notes.md", content: "fine")
        XCTAssertEqual(access.read("notes.md"), "fine")
    }
}
