import XCTest
@testable import Senko

final class LegacyStorageMigrationTests: XCTestCase {
    private let fm = FileManager.default
    private var library: URL!
    private var chat: URL { library.appendingPathComponent("SenkoChat") }
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUpWithError() throws {
        library = fm.temporaryDirectory.appendingPathComponent("lsm-\(UUID().uuidString)")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        suite = "lsm.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: library)
        defaults.removePersistentDomain(forName: suite)
    }

    private func write(_ path: String, _ text: String) throws {
        let url = chat.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOf: chat.appendingPathComponent(path), encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: chat.appendingPathComponent(path).path) }

    func testOldLayoutMovesOnceAndIsIdempotent() throws {
        try write("minis/s1/workspace/a.txt", "A")
        try write("minis.db", "DB"); try write("minis.db-wal", "WAL"); try write("minis.db-shm", "SHM")
        try write("minis-config-audit.db", "AUD")
        defaults.set(false, forKey: "permissions.minisConfig.enabled")

        LegacyStorageMigration.run(library: library, defaults: defaults)
        LegacyStorageMigration.run(library: library, defaults: defaults)

        XCTAssertEqual(read("senko/s1/workspace/a.txt"), "A")
        XCTAssertFalse(exists("minis"))
        XCTAssertEqual([read("senko.db"), read("senko.db-wal"), read("senko.db-shm")], ["DB", "WAL", "SHM"])
        XCTAssertFalse(exists("minis.db"))
        XCTAssertEqual(read("senko-config-audit.db"), "AUD")
        XCTAssertEqual(defaults.object(forKey: "permissions.senkoConfig.enabled") as? Bool, false)
        XCTAssertNil(defaults.object(forKey: "permissions.minisConfig.enabled"))
        XCTAssertEqual(LegacyStorageMigration.chatDatabase(in: chat).lastPathComponent, "senko.db")
    }

    func testNewLayoutIsLeftAlone() throws {
        try write("senko/s1/attachments/b.png", "B"); try write("senko.db", "NEW")
        LegacyStorageMigration.run(library: library, defaults: defaults)
        XCTAssertEqual(read("senko/s1/attachments/b.png"), "B")
        XCTAssertEqual(read("senko.db"), "NEW")
    }

    func testBothLayoutsMergeAndNewWins() throws {
        try write("minis/s1/workspace/a.txt", "OLD"); try write("minis/s1/workspace/only-old.txt", "OO")
        try write("minis/s2/offloads/o.txt", "O2")
        try write("senko/s1/workspace/a.txt", "NEW"); try write("senko/s1/attachments/m.png", "M")
        try write("minis.db", "OLDDB"); try write("minis.db-wal", "OLDWAL"); try write("senko.db", "NEWDB")

        LegacyStorageMigration.run(library: library, defaults: defaults)

        XCTAssertEqual(read("senko/s1/workspace/a.txt"), "NEW")
        XCTAssertEqual(read("minis/s1/workspace/a.txt"), "OLD")
        XCTAssertEqual(read("senko/s1/workspace/only-old.txt"), "OO")
        XCTAssertEqual(read("senko/s2/offloads/o.txt"), "O2")
        XCTAssertEqual(read("senko/s1/attachments/m.png"), "M")
        XCTAssertEqual(read("senko.db"), "NEWDB")
        XCTAssertEqual(read("minis.db"), "OLDDB")
        XCTAssertFalse(exists("senko.db-wal"))
    }

    func testResolverKeepsUsingUnmigratedDatabase() throws {
        try write("minis.db", "X")
        XCTAssertEqual(LegacyStorageMigration.chatDatabase(in: chat).lastPathComponent, "minis.db")
    }

    func testStaleNewSidecarIsDroppedBeforeRename() throws {
        try write("minis.db", "DB"); try write("senko.db-wal", "STALE")
        LegacyStorageMigration.run(library: library, defaults: defaults)
        XCTAssertEqual(read("senko.db"), "DB")
        XCTAssertFalse(exists("senko.db-wal"))
    }
}
