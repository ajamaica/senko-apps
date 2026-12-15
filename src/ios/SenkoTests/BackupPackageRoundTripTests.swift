import CryptoKit
import XCTest
@testable import Senko

/// Whole packages, built here member by member, opened through the real
/// restore pipeline: flat and wrapped layouts, `senkobak`/`minisbak`
/// prefixes, encryption, integrity, manifest authentication and the
/// downgrade guard. No category is restored, so no store is touched.
final class BackupPackageRoundTripTests: XCTestCase {
    private var dir: URL!
    private let blobContent = Data("shared note contents".utf8)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        BackupRestoreJournal.directoryOverride = dir.appendingPathComponent("journal", isDirectory: true)
        try FileManager.default.createDirectory(at: BackupRestoreJournal.directoryOverride!, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        BackupRestoreJournal.directoryOverride = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func sha(_ data: Data) -> String { BackupZipWriter.hex(SHA256.hash(data: data)) }

    struct Options {
        var wrapper: String?
        var format = "senkobak/1"
        var passphrase: String?
        var scheme = "senkobak-enc/1"
        var sidecar = true
        var embedded = true
        var stripEncryptionBlock = false
        var tamperAfterSigning = false
        var corruptMember: String?
    }

    /// Writes a package and returns it with its plaintext members.
    private func makePackage(_ options: Options) throws -> (url: URL, plain: [String: Data]) {
        let blobSHA = sha(blobContent)
        let session = #"{"d":{"memoryEnabled":true,"session":{"createdAt":"2026-08-01T00:00:00Z","id":"S1","modelId":"m","updatedAt":"2026-08-01T00:00:00Z"}},"t":"SessionV2","v":1}"# + "\n"
        let index = String(decoding: try BackupJSON.encode(BackupFileIndexEntry.file("shared/notes/a.md", size: Int64(blobContent.count),
                                                                                        sha256: blobSHA, category: .sharedFiles)), as: UTF8.self) + "\n"
        var plain: [String: Data] = [
            "data/sessions.jsonl": Data(session.utf8),
            "files.index.jsonl": Data(index.utf8),
            "blobs.index.jsonl": Data(),
            "blobs/\(blobSHA.prefix(2))/\(blobSHA)": blobContent,
        ]
        var keys: BackupCrypto.Keys?
        var manifest = BackupManifest()
        manifest.format = options.format
        manifest.backupId = "fixture"
        manifest.createdAt = Date(timeIntervalSince1970: 1_787_270_400)
        manifest.categories = ["shared_files": .init(entries: 1, bytes: Int64(blobContent.count), encrypted: options.passphrase != nil),
                               "chats": .init(entries: 0, bytes: Int64(session.utf8.count))]
        if let passphrase = options.passphrase {
            plain["secrets.json"] = Data(#"{"v":1,"providers":[]}"#.utf8)
            let kdf = BackupManifest.Encryption.KDF(alg: "pbkdf2-hmac-sha256", iterations: 1000, salt: BackupCrypto.newKDF().salt)
            let derived = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf, scheme: options.scheme)
            keys = derived
            manifest.encryption = .init(scheme: options.scheme, kdf: kdf, verifier: derived.verifier)
        }
        var stored: [String: Data] = [:]
        for (name, data) in plain {
            if let keys {
                stored[name + ".enc"] = try BackupCrypto.encrypt(data, key: keys.key(forMember: name), memberPath: name + ".enc")
            } else {
                stored[name] = data
            }
        }
        stored["rescue.json"] = Data(#"{"backup_id":"fixture","blobs":[],"sessions":[],"v":1}"#.utf8)
        manifest.integrity = Dictionary(uniqueKeysWithValues: stored.map { ($0.key, sha($0.value)) })
        if let corrupt = options.corruptMember { stored[corrupt]?.append(0x00) }
        if let keys, options.embedded {
            manifest.manifestMac = BackupCrypto.manifestMAC(try BackupManifestAuth.canonical(manifest), key: keys.mac)
        }
        var manifestData = try BackupJSON.encode(manifest, pretty: true)
        if let keys, options.sidecar {
            stored["manifest.mac"] = Data(BackupCrypto.manifestMAC(manifestData, key: keys.mac).utf8)
        }
        if options.tamperAfterSigning {
            var edited = manifest
            edited.deviceName = "forged"
            manifestData = try BackupJSON.encode(edited, pretty: true)
        }
        if options.stripEncryptionBlock {
            var stripped = manifest
            stripped.encryption = nil
            stripped.manifestMac = nil
            manifestData = try BackupJSON.encode(stripped, pretty: true)
        }
        stored["manifest.json"] = manifestData
        stored["manifest.rescue.json"] = manifestData

        let url = dir.appendingPathComponent("\(UUID().uuidString).senkobak")
        let writer = try BackupZipWriter(url: url)
        let prefix = options.wrapper.map { $0 + "/" } ?? ""
        if let wrapper = options.wrapper {
            try writer.addDirectory(name: wrapper)
            try writer.addDirectory(name: wrapper + "/data")
        }
        for name in stored.keys.sorted() { try writer.addData(stored[name]!, name: prefix + name) }
        if options.wrapper != nil { try writer.addData(Data("{}".utf8), name: prefix + "chats.done") } // stray legacy marker
        try writer.finish()
        return (url, plain)
    }

    /// The restore pipeline up to (not including) the categories, keeping the
    /// unpacked tree so the decrypted members can be compared.
    private func unpack(_ url: URL, passphrase: String?) throws -> (root: URL, manifest: BackupManifest) {
        let reader = try BackupZipReader(url: url)
        let work = dir.appendingPathComponent("work-\(UUID().uuidString)")
        try reader.extractAll(to: work)
        let root = BackupImporter.packageRoot(in: work)
        let raw = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let manifest = try BackupJSON.decode(BackupManifest.self, from: raw)
        guard BackupFormat.accepts(manifest.format) else {
            throw BackupError.incompatibleFormat(found: manifest.format, supported: BackupFormat.current)
        }
        let failures = BackupImporter.verifyIntegrity(root: root, integrity: manifest.integrity)
        if !failures.isEmpty { throw BackupError.integrityFailed(count: failures.count, firstPaths: Array(failures.prefix(3))) }
        if let encryption = manifest.encryption {
            let keys = try BackupImporter.unlock(encryption: encryption, passphrase: passphrase)
            let sidecar = try? String(contentsOf: root.appendingPathComponent("manifest.mac"), encoding: .utf8)
            try BackupManifestAuth.verify(raw: raw, manifest: manifest, sidecar: sidecar, keys: keys)
            try BackupImporter.decryptMembers(root: root, keys: keys)
        } else if BackupImporter.containsEncryptedMembers(root: root) {
            throw BackupError.undeclaredEncryption
        }
        return (root, manifest)
    }

    private func assertMembers(_ plain: [String: Data], under root: URL, file: StaticString = #filePath, line: UInt = #line) {
        for (name, data) in plain {
            XCTAssertEqual(try? Data(contentsOf: root.appendingPathComponent(name)), data, name, file: file, line: line)
        }
    }

    /// The real importer with no categories selected: every pre-flight step runs.
    private func importNothing(_ url: URL, passphrase: String? = nil) async throws -> BackupImportReport {
        try await BackupImporter(packageURL: url, options: BackupImportOptions(categories: [], passphrase: passphrase)).run()
    }

    // MARK: - Layouts

    func testFlatLayoutRestores() async throws {
        let package = try makePackage(Options())
        let opened = try unpack(package.url, passphrase: nil)
        XCTAssertEqual(opened.root.lastPathComponent.hasPrefix("work-"), true)
        assertMembers(package.plain, under: opened.root)
        let report = try await importNothing(package.url)
        XCTAssertEqual(report.backupId, "fixture")
        XCTAssertGreaterThan(report.integrityChecked, 0)
        XCTAssertFalse(report.wasEncrypted)
    }

    func testWrappedSenkobakLayoutRestores() async throws {
        let package = try makePackage(Options(wrapper: "senkobak-fixture"))
        let opened = try unpack(package.url, passphrase: nil)
        XCTAssertEqual(opened.root.lastPathComponent, "senkobak-fixture")
        assertMembers(package.plain, under: opened.root)
        let report = try await importNothing(package.url)
        XCTAssertEqual(report.backupId, "fixture")
    }

    func testLegacyMinisbakWrappedPackageRestores() async throws {
        let package = try makePackage(Options(wrapper: "minisbak-fixture", format: "minisbak/1"))
        let opened = try unpack(package.url, passphrase: nil)
        XCTAssertEqual(opened.root.lastPathComponent, "minisbak-fixture")
        XCTAssertEqual(opened.manifest.format, "minisbak/1")
        _ = try await importNothing(package.url)
        XCTAssertEqual(try BackupImporter.inspect(package.url).backupId, "fixture")
    }

    func testInspectReadsTheManifestWithoutUnpacking() throws {
        let flat = try makePackage(Options())
        XCTAssertEqual(try BackupImporter.inspect(flat.url).knownCategories, [.chats, .sharedFiles])
        let wrapped = try makePackage(Options(wrapper: "senkobak-x", format: "senkobak/7"))
        XCTAssertEqual(try BackupImporter.inspect(wrapped.url).format, "senkobak/7", "inspect does not check the format")
    }

    func testFutureMajorVersionIsRefused() async throws {
        let package = try makePackage(Options(format: "senkobak/2"))
        do {
            _ = try await importNothing(package.url)
            XCTFail("expected a format refusal")
        } catch BackupError.incompatibleFormat(let found, let supported) {
            XCTAssertEqual(found, "senkobak/2")
            XCTAssertEqual(supported, "senkobak/1")
        }
    }

    // MARK: - Encryption

    func testEncryptedPackageDecryptsEveryMember() async throws {
        let package = try makePackage(Options(passphrase: "pass word"))
        let opened = try unpack(package.url, passphrase: "pass word")
        assertMembers(package.plain, under: opened.root)
        XCTAssertFalse(BackupImporter.containsEncryptedMembers(root: opened.root))
        let report = try await importNothing(package.url, passphrase: "pass word")
        XCTAssertTrue(report.wasEncrypted)
    }

    func testLegacyEncryptedWrappedPackageDecrypts() throws {
        let package = try makePackage(Options(wrapper: "minisbak-old", format: "minisbak/1", passphrase: "old", scheme: "minisbak-enc/1"))
        let opened = try unpack(package.url, passphrase: "old")
        assertMembers(package.plain, under: opened.root)
    }

    func testEmbeddedMACAloneIsAccepted() throws {
        let package = try makePackage(Options(passphrase: "p", sidecar: false))
        XCTAssertNoThrow(try unpack(package.url, passphrase: "p"))
    }

    func testPassphraseRequiredAndWrongPassphrase() async throws {
        let package = try makePackage(Options(passphrase: "right"))
        await assertImport(package.url, passphrase: nil, throws: .passphraseRequired)
        await assertImport(package.url, passphrase: "wrong", throws: .incorrectPassphrase)
    }

    func testEditedManifestFailsAuthentication() async throws {
        let package = try makePackage(Options(passphrase: "p", tamperAfterSigning: true))
        await assertImport(package.url, passphrase: "p", throws: .manifestTampered)
    }

    func testEncryptedPackageWithBothMACsStrippedIsRefused() async throws {
        let package = try makePackage(Options(passphrase: "p", sidecar: false, embedded: false))
        await assertImport(package.url, passphrase: "p", throws: .manifestTampered)
    }

    func testStrippedEncryptionBlockIsCaught() async throws {
        let package = try makePackage(Options(passphrase: "p", stripEncryptionBlock: true))
        await assertImport(package.url, passphrase: nil, throws: .undeclaredEncryption)
    }

    func testIntegrityFailureStopsTheRestore() async throws {
        let package = try makePackage(Options(passphrase: "p", corruptMember: "files.index.jsonl.enc"))
        do {
            _ = try await importNothing(package.url, passphrase: "p")
            XCTFail("expected an integrity failure")
        } catch BackupError.integrityFailed(let count, let paths) {
            XCTAssertEqual(count, 1)
            XCTAssertEqual(paths, ["files.index.jsonl.enc"])
        }
    }

    func testIntegrityListsMissingAndMismatchedPaths() throws {
        let root = dir.appendingPathComponent("integrity")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data"), withIntermediateDirectories: true)
        try Data("good".utf8).write(to: root.appendingPathComponent("data/good.jsonl"))
        try Data("tampered".utf8).write(to: root.appendingPathComponent("data/bad.jsonl"))
        let failures = BackupImporter.verifyIntegrity(root: root, integrity: [
            "data/good.jsonl": sha(Data("good".utf8)).uppercased(),
            "data/bad.jsonl": String(repeating: "0", count: 64),
            "data/missing.jsonl": String(repeating: "1", count: 64),
            "../escape": String(repeating: "2", count: 64),
        ])
        XCTAssertEqual(Set(failures), ["data/bad.jsonl", "data/missing.jsonl", "../escape"])
    }

    func testSpacePreflightNeedsUnpackPlusCategories() {
        XCTAssertNoThrow(try BackupImporter.checkSpace(unpackedBytes: 100, categoryBytes: 100, available: 220))
        XCTAssertThrowsError(try BackupImporter.checkSpace(unpackedBytes: 100, categoryBytes: 100, available: 219)) { error in
            XCTAssertEqual(error as? BackupError, .insufficientSpace(neededBytes: 220, availableBytes: 219))
        }
    }

    func testBusyLockRefusesASecondOperation() async throws {
        let package = try makePackage(Options())
        try BackupActivityLock.shared.acquire(.backup)
        defer { BackupActivityLock.shared.release() }
        await assertImport(package.url, passphrase: nil, throws: .busy(isRestore: false))
    }

    private func assertImport(_ url: URL, passphrase: String?, throws expected: BackupError,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await importNothing(url, passphrase: passphrase)
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? BackupError, expected, file: file, line: line)
        }
    }
}
