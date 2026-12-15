import CryptoKit
import Foundation
import XCTest
@testable import Senko

/// Path safety on both sides of a restore (backup-restore spec §2.7 "Reader",
/// §6.2 "File writes"). Replaces two standalone tests that carried verbatim
/// copies of the guards; these build real archives, real directories and real
/// symlinks and only look at what lands on disk.
final class BackupZipExtractionContainmentTests: XCTestCase {

    private var work: URL!

    override func setUp() {
        work = BackupTestTemp.directory("zip-containment")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    private func zip(_ entries: [(String, String)]) throws -> URL {
        let url = work.appendingPathComponent("\(UUID().uuidString).zip")
        let writer = try BackupZipWriter(url: url)
        for (name, body) in entries { try writer.addData(Data(body.utf8), name: name) }
        try writer.finish()
        return url
    }

    private func extractRefuses(_ name: String, into root: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let archive = try zip([(name, "payload")])
        XCTAssertThrowsError(try backupExtract(archive, to: root), name, file: file, line: line)
    }

    func testLexicalTraversalIsRefused() throws {
        let root = work.appendingPathComponent("root")
        for name in ["../escape.txt", "a/../../escape.txt", "/etc/escape.txt", "a/b/../../../escape.txt", ".."] {
            try extractRefuses(name, into: root)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("escape.txt").path))
    }

    func testSymlinkedParentPointingOutIsRefused() throws {
        let root = work.appendingPathComponent("root")
        let outside = work.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("esc"), withDestinationURL: outside)
        try extractRefuses("esc/victim.txt", into: root)
        try extractRefuses("esc/deeper/victim.txt", into: root)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    func testPrefixImpostorSiblingIsRefused() throws {
        let root = work.appendingPathComponent("root")
        let evil = work.appendingPathComponent("root-evil")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: evil, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("imp").path,
                                                   withDestinationPath: "../root-evil")
        try extractRefuses("imp/x.txt", into: root)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: evil.path), [])
    }

    func testSymlinkStayingInsideIsAllowed() throws {
        let root = work.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("real"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("alias").path,
                                                   withDestinationPath: "real")
        try backupExtract(try zip([("alias/in.txt", "ok")]), to: root)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("real/in.txt"), encoding: .utf8), "ok")
    }

    func testLegitimateAndOddButSafeNamesExtract() throws {
        let root = work.appendingPathComponent("root")
        let entries = [
            ("manifest.json", "{}"), ("data/messages.jsonl", "m"), ("blobs/ab/abcdef", "b"),
            ("senkobak-ID/manifest.json", "w"), ("dir/", ""), ("..hidden", "1"), ("a..b/c", "2"), ("…", "3"),
            ("name with spaces.txt", "4"), ("ünïcode/文件.txt", "5"), ("./dot/x.txt", "6"),
        ]
        try backupExtract(try zip(entries), to: root)
        for (name, body) in entries where !name.hasSuffix("/") {
            let path = root.appendingPathComponent(name).standardizedFileURL
            XCTAssertEqual(try? String(contentsOf: path, encoding: .utf8), body, name)
        }
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("dir").path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }

    func testPrivateVarAliasOfRootIsTheSamePlace() throws {
        // On iOS the temp dir lives behind /var -> /private/var; extraction into
        // either spelling of the same directory must work.
        let root = work.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let resolved = root.resolvingSymlinksInPath()
        let unresolved = URL(fileURLWithPath: resolved.path.replacingOccurrences(of: "/private/var/", with: "/var/"))
        try backupExtract(try zip([("x/y.txt", "1")]), to: unresolved)
        try backupExtract(try zip([("x/z.txt", "2")]), to: resolved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("x").path).sorted(),
                       ["y.txt", "z.txt"])
    }

    func testNotAZipAndTruncatedAreErrors() throws {
        let empty = work.appendingPathComponent("empty.zip")
        FileManager.default.createFile(atPath: empty.path, contents: Data())
        XCTAssertThrowsError(try backupExtract(empty, to: work.appendingPathComponent("o1")))
        let good = try zip([("a.txt", String(repeating: "x", count: 4000))])
        let data = try Data(contentsOf: good)
        let cut = work.appendingPathComponent("cut.zip")
        try data.prefix(data.count / 2).write(to: cut)
        XCTAssertThrowsError(try backupExtract(cut, to: work.appendingPathComponent("o2")))
    }
}

/// Archive extraction through the clean-room reader.
private func backupExtract(_ archive: URL, to root: URL) throws {
    try BackupZipReader(url: archive).extractAll(to: root)
}

/// A crafted `shared_files` package whose index tries to write through a
/// symlink planted in the live shared folder, or around it with `..`.
@MainActor
final class BackupRestoreContainmentTests: XCTestCase {

    private var shared: URL { AIChatViewModel.senkoSharedPersistentDir }
    private var sandboxRoot: URL!
    private var outside: URL!

    override func setUp() async throws {
        sandboxRoot = shared.appendingPathComponent("char-containment", isDirectory: true)
        outside = BackupTestTemp.directory("restore-outside")
        try? FileManager.default.removeItem(at: sandboxRoot)
        try FileManager.default.createDirectory(at: sandboxRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: sandboxRoot)
        try? FileManager.default.removeItem(at: outside)
    }

    private func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// A minimal `senkobak/1` package carrying `shared_files` entries.
    private func package(_ files: [(path: String, body: String)]) throws -> URL {
        let url = BackupTestTemp.directory("restore-pkg").appendingPathComponent("crafted.senkobak")
        let writer = try BackupZipWriter(url: url)
        var index = ""
        var integrity: [String: String] = [:]
        for f in files {
            let data = Data(f.body.utf8)
            let h = sha(data)
            let blob = "blobs/\(h.prefix(2))/\(h)"
            if try writer.addData(data, name: blob) != nil { integrity[blob] = h }
            index += #"{"category":"shared_files","path":"\#(f.path)","sha256":"\#(h)","size":\#(data.count)}"# + "\n"
        }
        let indexData = Data(index.utf8)
        try writer.addData(indexData, name: "files.index.jsonl")
        integrity["files.index.jsonl"] = sha(indexData)
        try writer.addData(Data(), name: "blobs.index.jsonl")
        integrity["blobs.index.jsonl"] = sha(Data())
        let manifest: [String: Any] = [
            "format": "senkobak/1", "created_at": "2026-01-01T00:00:00Z", "backup_id": "CHAR-CONTAINMENT",
            "app": ["platform": "ios", "version": "1", "build": "1"], "device_name": "test",
            "categories": ["shared_files": ["entries": files.count, "bytes": 10, "encrypted": false]],
            "limits": ["skipped_files": 0, "skipped_bytes": 0], "integrity": integrity,
        ]
        try writer.addData(try JSONSerialization.data(withJSONObject: manifest), name: "manifest.json")
        try writer.finish()
        return url
    }

    private func restoreShared(_ files: [(path: String, body: String)]) async throws -> BackupCategoryReport? {
        let report = try await BackupImporter(packageURL: try package(files), options: BackupImportOptions()).run()
        return report.categories[.sharedFiles]
    }

    func testEscapesAreNotWrittenAndLegitPathsAre() async throws {
        try FileManager.default.createSymbolicLink(at: sandboxRoot.appendingPathComponent("link-out"), withDestinationURL: outside)
        let victim = outside.appendingPathComponent("victim.txt")
        try Data("original".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: sandboxRoot.appendingPathComponent("leaf-link.txt"), withDestinationURL: victim)

        let report = try await restoreShared([
            ("shared/char-containment/link-out/evil.txt", "evil-parent"),
            ("shared/char-containment/leaf-link.txt", "evil-leaf"),
            ("shared/char-containment/../../char-escaped.txt", "evil-dotdot"),
            ("shared/char-containment/ok/deep/new.txt", "legit"),
            ("shared/char-containment/top.txt", "legit-top"),
        ])
        XCTAssertNil(report?.failed)
        // The old importer let a NEW file through a symlinked parent
        // (`link-out/evil.txt`). The nearest existing ancestor is now resolved
        // for every target, so the write is refused (spec §6.2).
        XCTAssertEqual(report?.filesWritten, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("evil.txt").path),
                       "parent symlink escape")
        XCTAssertEqual(try String(contentsOf: victim, encoding: .utf8), "original", "leaf symlink escape")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: shared.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("char-escaped.txt").path))
        XCTAssertEqual(try String(contentsOf: sandboxRoot.appendingPathComponent("ok/deep/new.txt"), encoding: .utf8), "legit")
        XCTAssertEqual(try String(contentsOf: sandboxRoot.appendingPathComponent("top.txt"), encoding: .utf8), "legit-top")
    }

    func testExistingFileIsOverwrittenFromPackage() async throws {
        let target = sandboxRoot.appendingPathComponent("existing.txt")
        try Data("local".utf8).write(to: target)
        let report = try await restoreShared([("shared/char-containment/existing.txt", "from-package")])
        XCTAssertEqual(report?.filesWritten, 1)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "from-package")
    }

    func testMissingBlobIsCountedNotFatal() async throws {
        let url = try package([("shared/char-containment/a.txt", "a")])
        // Rebuild the index with an extra entry whose blob is absent.
        let dir = BackupTestTemp.directory("missing-blob")
        try backupExtract(url, to: dir)
        let indexURL = dir.appendingPathComponent("files.index.jsonl")
        var index = try String(contentsOf: indexURL, encoding: .utf8)
        index += #"{"category":"shared_files","path":"shared/char-containment/b.txt","sha256":"\#(String(repeating: "0", count: 64))","size":1}"# + "\n"
        let out = BackupTestTemp.directory("missing-blob-out").appendingPathComponent("p.senkobak")
        let writer = try BackupZipWriter(url: out)
        var manifest = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json")))) as? [String: Any])
        var integrity = manifest["integrity"] as? [String: String] ?? [:]
        integrity["files.index.jsonl"] = sha(Data(index.utf8))
        manifest["integrity"] = integrity
        for name in integrity.keys where name != "files.index.jsonl" {
            try writer.addFile(at: dir.appendingPathComponent(name), name: name)
        }
        try writer.addData(Data(index.utf8), name: "files.index.jsonl")
        try writer.addData(try JSONSerialization.data(withJSONObject: manifest), name: "manifest.json")
        try writer.finish()
        let report = try await BackupImporter(packageURL: out, options: BackupImportOptions()).run().categories[.sharedFiles]
        XCTAssertEqual(report?.missingBlobs, 1)
        XCTAssertEqual(report?.filesWritten, 1)
    }
}
