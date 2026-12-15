import XCTest
@testable import Senko

/// The files a deleted chat keeps: what the delete sheet lists, and where kept files go.
final class ChatArtifactKeeperTests: XCTestCase {
    private var root: URL!
    private var sessions: URL { root.appendingPathComponent("senko", isDirectory: true) }
    private var shared: URL { root.appendingPathComponent("shared", isDirectory: true) }
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("ChatArtifactKeeperTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    private func write(_ path: String, bytes: Int = 4) throws {
        let url = sessions.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    func testListsTopLevelItemsOfUserFoldersOnly() throws {
        try write("s1/workspace/trip/index.html", bytes: 10)
        try write("s1/workspace/trip/app.js", bytes: 5)
        try write("s1/workspace/Report.pdf", bytes: 7)
        try write("s1/workspace/.hidden")
        try write("s1/attachments/a.png")
        try write("s1/offloads/tools/out.txt")
        try write("s1/browser/state.json")
        try fm.createDirectory(at: sessions.appendingPathComponent("s1/workspace/empty"), withIntermediateDirectories: true)

        let items = ChatArtifact.list(in: "s1", title: "Trip", root: sessions)
        XCTAssertEqual(items.map(\.relativePath), ["workspace/Report.pdf", "workspace/trip", "attachments/a.png"])
        let trip = try XCTUnwrap(items.first { $0.name == "trip" })
        XCTAssertTrue(trip.isDirectory)
        XCTAssertEqual(trip.fileCount, 2)
        XCTAssertEqual(trip.size, 15)
        XCTAssertEqual(trip.id, "s1/workspace/trip")
        XCTAssertTrue(ChatArtifact.list(in: "missing", title: "", root: sessions).isEmpty)
    }

    func testKeepMovesItemsIntoATitledFolderWithoutOverwriting() throws {
        try write("s1/workspace/trip/index.html")
        try write("s1/workspace/a.png")
        try write("s1/attachments/a.png")
        let items = ChatArtifact.list(in: "s1", title: "Trip: plans/ideas", root: sessions)
        let existing = shared.appendingPathComponent("Kept from chats/Trip  plans ideas", isDirectory: true)
        try fm.createDirectory(at: existing, withIntermediateDirectories: true)

        let moves = ChatArtifactKeeper.keep(items, sessionsRoot: sessions, sharedRoot: shared)
        let folder = shared.appendingPathComponent("Kept from chats/Trip  plans ideas 2", isDirectory: true)
        XCTAssertEqual(moves.count, 3)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)), ["a.png", "a 2.png", "trip"])
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("trip/index.html").path))
        XCTAssertFalse(fm.fileExists(atPath: sessions.appendingPathComponent("s1/workspace/trip").path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: existing.path).isEmpty)
    }

    func testKeepNothingCreatesNothing() {
        XCTAssertTrue(ChatArtifactKeeper.keep([], sessionsRoot: sessions, sharedRoot: shared).isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: shared.path))
    }

    func testFolderTitle() {
        XCTAssertEqual(ChatArtifactKeeper.folderTitle(""), "Chat")
        XCTAssertEqual(ChatArtifactKeeper.folderTitle(" ..hidden "), "hidden")
        XCTAssertEqual(ChatArtifactKeeper.folderTitle("a/b:c\\d"), "a b c d")
        XCTAssertEqual(ChatArtifactKeeper.folderTitle(String(repeating: "x", count: 200)).count, 80)
    }
}
