import XCTest
@testable import Senko

/// iCloud sync reads memory files to upload them and writes what peers sent.
/// The guest can write the memory folder, so a link it left there must never
/// be uploaded or written through. Real temporary folders and links; the "app
/// file" holds made-up text.
@MainActor
final class MemorySyncLinkTests: XCTestCase {
    private var root: URL!
    private var memory: URL!
    private var appFile: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-sync-\(UUID().uuidString)")
        memory = root.appendingPathComponent("memory")
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        appFile = root.appendingPathComponent("app.sqlite")
        try Data("made-up app data".utf8).write(to: appFile)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var today: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    func testLinkedMemoryFilesAreNeverBuiltIntoRecords() throws {
        try FileManager.default.createSymbolicLink(at: memory.appendingPathComponent(MemoryText.globalFileName), withDestinationURL: appFile)
        try FileManager.default.createSymbolicLink(at: memory.appendingPathComponent("\(today).md"), withDestinationURL: appFile)
        XCTAssertNil(MemoryRecordHydrators.buildGlobal(directory: memory))
        XCTAssertNil(MemoryRecordHydrators.buildDaily(day: today, directory: memory, now: Date()))
    }

    func testRemoteGlobalTextReplacesALinkInsteadOfWritingThroughIt() throws {
        let global = memory.appendingPathComponent(MemoryText.globalFileName)
        try FileManager.default.createSymbolicLink(at: global, withDestinationURL: appFile)
        XCTAssertTrue(MemoryRecordHydrators.mergeGlobal("remote text", remoteClock: Date(), directory: memory))
        XCTAssertEqual(try String(contentsOf: appFile, encoding: .utf8), "made-up app data")
        XCTAssertTrue(GuestFolderFile.isPlainFile(global))
        XCTAssertEqual(GuestFolderFile.text(at: global), "remote text")
    }

    func testRemoteDailyEntriesReplaceALinkInsteadOfWritingThroughIt() throws {
        let daily = memory.appendingPathComponent("\(today).md")
        let missing = root.appendingPathComponent("created-through-link")
        try FileManager.default.createSymbolicLink(at: daily, withDestinationURL: missing)
        let entries = #"[{"timestamp":"\#(today) 10:00:00","content":"a made-up note"}]"#
        XCTAssertTrue(MemoryRecordHydrators.mergeDaily(day: today, entriesJson: entries, directory: memory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertTrue(GuestFolderFile.isPlainFile(daily))
        XCTAssertTrue(GuestFolderFile.text(at: daily)?.contains("a made-up note") == true)
    }
}
