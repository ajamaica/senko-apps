import CryptoKit
import XCTest
@testable import Senko

/// Contract tests for the store, backup and sync holes of slice 7 (spec:
/// `docs/cleanroom/ios/tail-stores.md`). Each test name carries the hole
/// number it pins. Files live in a temporary folder; records are made up.
final class TailStoresTests: XCTestCase {
    private var folder: URL!
    private let key = SymmetricKey(data: Data((0..<32).map { UInt8($0) }))

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tail-stores-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ bytes: Data? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        if let bytes { try bytes.write(to: url) }
        return url
    }

    private static let magic = Data("MBK1".utf8)

    // MARK: Holes 1–3 — member encryption and decryption on files

    func testHole1and2and3_fileRoundTripAcrossSegmentsAndAgainstTheInMemoryForm() throws {
        let plain = Data((0..<(BackupCrypto.segmentSize + 1234)).map { UInt8($0 % 251) })
        let source = try file("plain.bin", plain)
        let sealed = try file("plain.bin.enc")
        try BackupCrypto.encryptFile(at: source, to: sealed, key: key, memberPath: "data/plain.bin.enc")
        let bytes = try Data(contentsOf: sealed)
        XCTAssertEqual(bytes.prefix(4), Self.magic, "a member starts with the format's magic")
        let firstLength = bytes.dropFirst(4).prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        XCTAssertEqual(firstLength, 12 + BackupCrypto.segmentSize + 16, "first segment is a full one, big-endian length")
        XCTAssertEqual(bytes.count, 4 + (4 + 12 + BackupCrypto.segmentSize + 16) + (4 + 12 + 1234 + 16), "two segments")
        XCTAssertEqual(try BackupCrypto.decrypt(bytes, key: key, memberPath: "data/plain.bin.enc"), plain)

        let opened = try file("opened.bin")
        try BackupCrypto.decryptFile(at: sealed, to: opened, key: key, memberPath: "data/plain.bin.enc")
        XCTAssertEqual(try Data(contentsOf: opened), plain)

        let inMemory = try file("memory.enc", try BackupCrypto.encrypt(Data("short".utf8), key: key, memberPath: "m.enc"))
        let fromMemory = try file("memory.out")
        try BackupCrypto.decryptFile(at: inMemory, to: fromMemory, key: key, memberPath: "m.enc")
        XCTAssertEqual(try Data(contentsOf: fromMemory), Data("short".utf8))
    }

    func testHole2_segmentsAreNumberedFromZero() throws {
        let plain = Data(repeating: 9, count: 10)
        let source = try file("p", plain)
        let sealed = try file("p.enc")
        try BackupCrypto.encryptFile(at: source, to: sealed, key: key, memberPath: "x.enc")
        let bytes = try Data(contentsOf: sealed)
        XCTAssertEqual(try BackupCrypto.openSegment(bytes.dropFirst(8), key: key, path: "x.enc", index: 0), plain)
        XCTAssertThrowsError(try BackupCrypto.openSegment(bytes.dropFirst(8), key: key, path: "x.enc", index: 1))
    }

    func testHole1_emptySourceGivesTheMagicAlone() throws {
        let source = try file("empty", Data())
        let sealed = try file("empty.enc")
        try BackupCrypto.encryptFile(at: source, to: sealed, key: key, memberPath: "e.enc")
        XCTAssertEqual(try Data(contentsOf: sealed), Self.magic)
        let opened = try file("empty.out")
        try BackupCrypto.decryptFile(at: sealed, to: opened, key: key, memberPath: "e.enc")
        XCTAssertEqual(try Data(contentsOf: opened), Data())
    }

    func testHole1and3_existingDestinationIsReplacedNotAppendedOrOverlaid() throws {
        let source = try file("s", Data("abc".utf8))
        let sealed = try file("s.enc", Data(repeating: 0xEE, count: 4096))
        try BackupCrypto.encryptFile(at: source, to: sealed, key: key, memberPath: "s.enc")
        XCTAssertEqual(try Data(contentsOf: sealed).count, 4 + 4 + 12 + 3 + 16)
        let opened = try file("s.out", Data(repeating: 0xEE, count: 4096))
        try BackupCrypto.decryptFile(at: sealed, to: opened, key: key, memberPath: "s.enc")
        XCTAssertEqual(try Data(contentsOf: opened), Data("abc".utf8))
    }

    func testHole1and3_missingSourceThrowsAndCreatesNothing() throws {
        let missing = folder.appendingPathComponent("absent")
        let sealed = folder.appendingPathComponent("absent.enc")
        XCTAssertThrowsError(try BackupCrypto.encryptFile(at: missing, to: sealed, key: key, memberPath: "a.enc"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sealed.path))
        let opened = folder.appendingPathComponent("absent.out")
        XCTAssertThrowsError(try BackupCrypto.decryptFile(at: missing, to: opened, key: key, memberPath: "a.enc"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.path))
    }

    func testHole3_wrongMagicIsADamagedMemberAndLeavesAnEmptyDestination() throws {
        let bad = try file("bad.enc", Data("XXXX".utf8) + Data(repeating: 1, count: 40))
        let opened = try file("bad.out", Data("old".utf8))
        XCTAssertThrowsError(try BackupCrypto.decryptFile(at: bad, to: opened, key: key, memberPath: "data/bad.enc")) { error in
            guard case BackupError.memberDamaged(let path) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(path, "data/bad.enc")
        }
        XCTAssertEqual(try Data(contentsOf: opened), Data(), "the destination was emptied before the check")
    }

    // MARK: Hole 4 — index appender opens for appending

    func testHole4_appenderCreatesAMissingIndex() throws {
        let url = folder.appendingPathComponent("files.index.jsonl")
        let appender = try BackupIndexAppender(url: url)
        try appender.append(.directory("a", category: .chats))
        appender.close()
        XCTAssertEqual(BackupIndexAppender.read(url).map(\.path), ["a"])
    }

    func testHole4_appenderKeepsWhatAnInterruptedRunWrote() throws {
        let url = try file("files.index.jsonl")
        let first = try BackupIndexAppender(url: url)
        try first.append(.directory("one", category: .chats))
        first.close()
        let before = try Data(contentsOf: url)
        let second = try BackupIndexAppender(url: url)
        try second.append(.directory("two", category: .chats))
        second.close()
        let after = try Data(contentsOf: url)
        XCTAssertEqual(after.prefix(before.count), before, "earlier lines are kept byte for byte")
        XCTAssertEqual(BackupIndexAppender.read(url).map(\.path), ["one", "two"])
    }

    // MARK: Hole 5 — backup blob index media types

    func testHole5_backupMediaTypeTable() {
        let table: [(String, String?)] = [
            ("png", "image/png"), ("jpg", "image/jpeg"), ("jpeg", "image/jpeg"), ("gif", "image/gif"),
            ("webp", "image/webp"), ("heic", "image/heic"), ("pdf", "application/pdf"),
            ("txt", "text/plain"), ("log", "text/plain"), ("md", "text/markdown"), ("json", "application/json"),
            ("zip", "application/zip"), ("mp4", "video/mp4"), ("m4v", "video/mp4"), ("mov", "video/quicktime"),
            ("mp3", "audio/mpeg"), ("m4a", "audio/mp4"), ("wav", "audio/wav"),
            ("heif", nil), ("svg", nil), ("csv", nil), ("html", nil), ("markdown", nil), ("aac", nil), ("", nil),
        ]
        for (ext, expected) in table {
            XCTAssertEqual(BackupBlobIndexEntry.mime(forPath: "chats/s1/file." + ext), ext.isEmpty ? nil : expected, ext)
            XCTAssertEqual(BackupBlobIndexEntry.mime(forPath: "FILE." + ext.uppercased()), ext.isEmpty ? nil : expected, "upper " + ext)
        }
        XCTAssertNil(BackupBlobIndexEntry.mime(forPath: "README"))
        XCTAssertNil(BackupBlobIndexEntry.mime(forPath: "dir.png/README"), "only the last component's extension counts")
        XCTAssertEqual(BackupBlobIndexEntry.mime(forPath: "archive.tar.zip"), "application/zip")
        XCTAssertNil(BackupBlobIndexEntry.mime(forPath: ".png"), "a dot-file has no extension")
    }

    // MARK: Hole 6 — synced session file media types

    func testHole6_syncMediaTypeTable() {
        let table: [(String, String?)] = [
            ("txt", "text/plain"), ("md", "text/plain"), ("json", "application/json"), ("png", "image/png"),
            ("jpg", "image/jpeg"), ("jpeg", "image/jpeg"), ("pdf", "application/pdf"),
            ("gif", nil), ("webp", nil), ("heic", nil), ("log", nil), ("zip", nil), ("mp4", nil), ("m4v", nil),
            ("mov", nil), ("mp3", nil), ("m4a", nil), ("wav", nil), ("csv", nil), ("", nil),
        ]
        for (ext, expected) in table {
            XCTAssertEqual(SyncedSessionFile.mimeType(forPath: "notes/file." + ext), ext.isEmpty ? nil : expected, ext)
            XCTAssertEqual(SyncedSessionFile.mimeType(forPath: "FILE." + ext.uppercased()), ext.isEmpty ? nil : expected, "upper " + ext)
        }
        XCTAssertNil(SyncedSessionFile.mimeType(forPath: "Makefile"))
        XCTAssertNil(SyncedSessionFile.mimeType(forPath: "dir.md/Makefile"))
        XCTAssertNil(SyncedSessionFile.mimeType(forPath: ".md"))
    }

    func testHoles5and6_theTwoTablesDisagreeOnMarkdownAsBefore() {
        XCTAssertEqual(BackupBlobIndexEntry.mime(forPath: "a.md"), "text/markdown")
        XCTAssertEqual(SyncedSessionFile.mimeType(forPath: "a.md"), "text/plain")
    }
}

/// Hole 7: the migration error shown only while the migration has failed.
@MainActor
final class TailStoresMigrationTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!
    private var savedState: Data?
    private let engine = MigrationEngine.shared
    private var stateURL: URL { CharDB.senkoChat.appendingPathComponent("cloud-sync-v2/migration-state.json") }

    override func setUp() async throws {
        snapshot = SyncDefaultsSnapshot(keys: [
            "cloudSync.v2.migrationRequested", "cloudSync.v2.migrationStatus", "cloudSync.v2.migrationSuspended",
            "cloudSync.v2.migrationCanceledRemaining", "cloudSync.v2.enabled",
        ])
        snapshot.clear()
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.enabled")
        savedState = try? Data(contentsOf: stateURL)
        try? FileManager.default.removeItem(at: stateURL)
    }

    override func tearDown() async throws {
        if let savedState { try? savedState.write(to: stateURL) } else { try? FileManager.default.removeItem(at: stateURL) }
        snapshot.restore()
    }

    private func state(status: String, lastError: String?) throws {
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let error = lastError.map { #","lastError":"\#($0)""# } ?? ""
        try Data(#"{"status":"\#(status)","phase":"v1ZoneDelete","lastUpdatedAt":1,"progress":{},"phaseFailureCount":1\#(error)}"#.utf8).write(to: stateURL)
    }

    func testHole7_errorOnlyWhileFailed() throws {
        SyncV2Bootstrap.setMigrationRequested(true)
        UserDefaults.standard.set("failed", forKey: "cloudSync.v2.migrationStatus")
        try state(status: "failed", lastError: "tail boom")
        XCTAssertEqual(engine.lastErrorIfFailed(), "tail boom")

        try state(status: "failed", lastError: nil)
        XCTAssertNil(engine.lastErrorIfFailed(), "failed without a stored error")

        try? FileManager.default.removeItem(at: stateURL)
        XCTAssertNil(engine.lastErrorIfFailed(), "failed without a state file")
    }

    func testHole7_noErrorWhenNotFailed() throws {
        SyncV2Bootstrap.setMigrationRequested(true)
        try state(status: "failed", lastError: "stale")
        for status in ["completed", "in_progress"] {
            UserDefaults.standard.set(status, forKey: "cloudSync.v2.migrationStatus")
            XCTAssertNotEqual(engine.currentStatus(), .failed, status)
            XCTAssertNil(engine.lastErrorIfFailed(), status)
        }
    }
}

/// Holes 8 and 9.
@MainActor
final class TailStoresServicesTests: XCTestCase {
    private var savedServers: Data?
    private var savedFingerprints: Any?

    override func setUp() async throws {
        savedServers = try? Data(contentsOf: MCPStore.syncFileURL)
        savedFingerprints = UserDefaults.standard.object(forKey: MCPStore.fingerprintsKey)
        UserDefaults.standard.removeObject(forKey: MCPStore.fingerprintsKey)
    }

    override func tearDown() async throws {
        if let savedServers { try? savedServers.write(to: MCPStore.syncFileURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: MCPStore.syncFileURL) }
        MCPStore.shared.load()
        UserDefaults.standard.set(savedFingerprints, forKey: MCPStore.fingerprintsKey)
    }

    func testHole8_forceSyncAnswersZeroAtOnce() async {
        let answer = await ForceSyncHelper.bidirectionalSync(recordTypes: ["SoulV2"])
        XCTAssertEqual(answer, 0)
    }

    func testHole8_forceSyncReturnsWithoutWaitingForTheSyncWork() async {
        let started = Date()
        let answer = await ForceSyncHelper.bidirectionalSync(recordTypes: ["SoulV2", "MemoryGlobalV2"])
        XCTAssertEqual(answer, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "the sync runs in the background")
    }

    func testHole9_importParsesCommitsAndReturnsTheParsedServers() throws {
        try FileManager.default.createDirectory(at: MCPStore.syncFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"mcpServers":{}}"#.utf8).write(to: MCPStore.syncFileURL, options: .atomic)
        MCPStore.shared.load()
        let text = #"{"mcpServers":{"tail-fs":{"command":"tail-cmd","args":["-x"]},"tail-web":{"url":"https://mcp.invalid/x"}}}"#
        let expected = try MCPStore.shared.parseImport(text)
        let imported = try MCPStore.shared.importJSON(text)
        XCTAssertEqual(imported.map(\.id).sorted(), expected.map(\.id).sorted())
        XCTAssertEqual(imported.map(\.id).sorted(), ["tail-fs", "tail-web"])
        XCTAssertEqual(MCPStore.shared.servers.first { $0.id == "tail-fs" }?.command, "tail-cmd", "committed")
        XCTAssertNotNil(MCPStore.shared.servers.first { $0.id == "tail-web" })
    }

    func testHole9_unreadableImportThrowsAndCommitsNothing() throws {
        try FileManager.default.createDirectory(at: MCPStore.syncFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"mcpServers":{}}"#.utf8).write(to: MCPStore.syncFileURL, options: .atomic)
        MCPStore.shared.load()
        let before = MCPStore.shared.servers.map(\.id)
        XCTAssertThrowsError(try MCPStore.shared.importJSON("not json"))
        XCTAssertEqual(MCPStore.shared.servers.map(\.id), before)
    }
}
