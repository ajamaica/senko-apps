import Foundation
import Security
import XCTest
@testable import Senko

/// Golden backup packages (backup-restore spec §2, §4, §5), ported from the
/// characterization suite to the clean-room API. The fixtures under
/// `SenkoTests/Fixtures/Backup/` were written by the previous exporter (plain
/// and encrypted) or from its output per the spec (the legacy `minisbak`
/// variants). Each test restores one package into the app's stores and checks
/// the records that come back, so the importer keeps reading every layout and
/// scheme in the wild.
///
/// The restore targets the test host's real stores, so every record uses a
/// `char-fixture` id and is removed before and after each run.
@MainActor
final class BackupGoldenFixtureTests: XCTestCase {

    static let passphrase = "senko-fixture-passphrase"
    static let sessionId = "char-fixture-session-1"
    static let skillId = "char-fixture-skill"
    static let memoryName = "char-fixture-memory.md"
    static let mcpName = "char-fixture-mcp"
    static let envKey = "CHAR_FIXTURE_VAR"
    static let envValue = "fixture-secret-value"
    static let sharedRel = "char-fixture/readme.txt"

    // MARK: - Fixture lookup

    static func fixture(_ name: String) throws -> URL {
        if let url = Bundle(for: BackupGoldenFixtureTests.self).url(forResource: name, withExtension: nil) {
            return url
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Backup/\(name)")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("fixture \(name) not found at \(url.path)")
        }
        return url
    }

    // MARK: - Local state

    private func wipeFixtureRecords() async {
        await ChatStore.shared.deleteSessionLocalOnly(Self.sessionId)
        try? FileManager.default.removeItem(at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(Self.sessionId))
        SkillStore.shared.deleteSkill(Self.skillId)
        try? FileManager.default.removeItem(at: AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent(Self.memoryName))
        if MCPStore.shared.servers.contains(where: { $0.id == Self.mcpName }) { MCPStore.shared.delete(id: Self.mcpName) }
        MCPStore.shared.discardRestored(Self.mcpName)
        for e in EnvVarStore.shared.entries where e.key == Self.envKey { EnvVarStore.shared.delete(id: e.id) }
        CharKeychain.delete(service: "com.usesenko.app.envvar", account: Self.envKey)
        try? FileManager.default.removeItem(at: AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("char-fixture"))
    }

    override func setUp() async throws {
        await wipeFixtureRecords()
    }

    override func tearDown() async throws {
        await wipeFixtureRecords()
    }

    private func restore(_ name: String, passphrase: String? = nil) async throws -> BackupImportReport {
        let url = try Self.fixture(name)
        // Restore from a private copy, never the bundled file.
        let copy = BackupTestTemp.directory("fixture").appendingPathComponent(name)
        try FileManager.default.copyItem(at: url, to: copy)
        return try await BackupImporter(packageURL: copy, options: BackupImportOptions(passphrase: passphrase)).run()
    }

    private func category(_ report: BackupImportReport, _ raw: String) -> BackupCategoryReport? {
        BackupCategory(rawValue: raw).flatMap { report.categories[$0] }
    }

    /// The records every fixture carries, as seen through the stores after restore.
    private func assertRestoredRecords(_ report: BackupImportReport, expectEnvValue: String,
                                       file: StaticString = #filePath, line: UInt = #line) async throws {
        XCTAssertEqual(report.sourcePlatform, "ios", file: file, line: line)
        XCTAssertTrue(report.integrityFailed.isEmpty, "\(report.integrityFailed)", file: file, line: line)
        XCTAssertTrue(report.rolledBack.isEmpty, "\(report.rolledBack)", file: file, line: line)
        for (key, c) in report.categories { XCTAssertNil(c.failed, "\(key.rawValue): \(c.failed ?? "")", file: file, line: line) }

        // chats
        let session = await ChatStore.shared.getSession(Self.sessionId)
        XCTAssertEqual(session?.title, "Fixture chat", file: file, line: line)
        XCTAssertEqual(session?.modelId, "fixture-model", file: file, line: line)
        XCTAssertEqual(session?.createdAt, Date(timeIntervalSince1970: 1_767_225_600), file: file, line: line)
        XCTAssertEqual(session?.updatedAt, Date(timeIntervalSince1970: 1_767_225_700), file: file, line: line)
        let messages = await ChatStore.shared.loadMessages(sessionId: Self.sessionId)
        XCTAssertEqual(messages.map(\.id), ["char-fixture-msg-1", "char-fixture-msg-2"], file: file, line: line)
        XCTAssertEqual(messages.map(\.role.rawValue), ["user", "assistant"], file: file, line: line)
        XCTAssertEqual(messages.map(\.parts), [[.text("Hello fixture")], [.text("Hi there")]], file: file, line: line)
        XCTAssertEqual(messages.map(\.sortOrder), [0, 1], file: file, line: line)
        XCTAssertEqual(messages.map(\.createdAt), [Date(timeIntervalSince1970: 1_767_225_610),
                                                   Date(timeIntervalSince1970: 1_767_225_620)], file: file, line: line)
        let attachment = AIChatViewModel.senkoPersistentBase
            .appendingPathComponent("\(Self.sessionId)/attachments/note.txt")
        XCTAssertEqual(try? String(contentsOf: attachment, encoding: .utf8), "fixture attachment\n", file: file, line: line)

        // skills
        let skill = SkillStore.shared.skills.first { $0.id == Self.skillId }
        XCTAssertEqual(skill?.name, "char-fixture-skill", file: file, line: line)
        XCTAssertEqual(skill?.description, "Fixture skill", file: file, line: line)
        // Intentional change: the old importer handed the frontmatter-less body
        // to the skill store, so the row fell back to version 1.0.0. The
        // clean-room importer rebuilds the frontmatter from the record, so the
        // record's own version (1.2.3) is kept.
        XCTAssertEqual(skill?.version, "1.2.3", file: file, line: line)
        XCTAssertEqual(SkillStore.shared.readSkillContent(Self.skillId),
                       "---\nname: char-fixture-skill\ndescription: Fixture skill\nversion: 1.2.3\n---\n\n# Fixture\n",
                       "the file tree restores the full SKILL.md", file: file, line: line)
        XCTAssertEqual(SkillStore.shared.readSkillFile(Self.skillId, relativePath: "scripts/hello.sh"), "echo hello\n",
                       file: file, line: line)

        // memory
        XCTAssertEqual(try? String(contentsOf: AIChatViewModel.senkoMemoryPersistentDir
            .appendingPathComponent(Self.memoryName), encoding: .utf8), "# Fixture memory\n", file: file, line: line)

        // mcp_servers: a restored service waits for review, outside servers.json.
        XCTAssertNil(MCPStore.shared.servers.first { $0.id == Self.mcpName }, file: file, line: line)
        let server = MCPStore.shared.restoredForReview.first { $0.id == Self.mcpName }
        XCTAssertEqual(server?.command, "node", file: file, line: line)
        XCTAssertEqual(server?.args, ["server.js"], file: file, line: line)
        XCTAssertEqual(server?.createdAt, 1_767_225_600, file: file, line: line)

        // environment_variables (value only travels in secrets.json)
        // CHAR_FIXTURE_VAR is not secret-shaped, so neither the record nor its value
        // comes back (tail-stores.md, third review); `expectEnvValue` is what the
        // package carries, never restored.
        _ = expectEnvValue
        XCTAssertNil(EnvVarStore.shared.entries.first { $0.key == Self.envKey }, file: file, line: line)
        XCTAssertEqual(EnvVarStore.shared.value(forKey: Self.envKey) ?? "", "", file: file, line: line)

        // shared_files
        XCTAssertEqual(try? String(contentsOf: AIChatViewModel.senkoSharedPersistentDir
            .appendingPathComponent(Self.sharedRel), encoding: .utf8), "shared fixture\n", file: file, line: line)
    }

    // MARK: - Fixtures

    func testPlainFlatSenkobak() async throws {
        let manifest = try BackupImporter.inspect(try Self.fixture("plain-flat.senkobak"))
        XCTAssertEqual(manifest.format, "senkobak/1")
        XCTAssertNil(manifest.encryption)
        XCTAssertEqual(manifest.backupId, FixtureIDs.plain)
        XCTAssertEqual(Set(manifest.categories.keys),
                       ["chats", "environment_variables", "mcp_servers", "memory", "shared_files", "skills"])

        let report = try await restore("plain-flat.senkobak")
        XCTAssertEqual(report.backupId, FixtureIDs.plain)
        XCTAssertFalse(report.wasEncrypted)
        XCTAssertGreaterThan(report.integrityChecked, 0)
        XCTAssertEqual(category(report, "chats")?.imported, 3, "1 session + 2 messages inserted")
        XCTAssertEqual(category(report, "environment_variables")?.imported, 0, "not secret-shaped: skipped")
        try await assertRestoredRecords(report, expectEnvValue: "")

        // Re-running the same restore changes nothing.
        let again = try await restore("plain-flat.senkobak")
        XCTAssertEqual(category(again, "chats")?.imported, 0)
        XCTAssertEqual(category(again, "environment_variables")?.imported, 0)
        XCTAssertEqual(category(again, "environment_variables")?.skipped, 1)
    }

    func testEncryptedWrappedSenkobak() async throws {
        let manifest = try BackupImporter.inspect(try Self.fixture("encrypted-wrapped.senkobak"))
        XCTAssertEqual(manifest.encryption?.scheme, "senkobak-enc/1")
        XCTAssertEqual(manifest.encryption?.kdf.alg, "pbkdf2-hmac-sha256")
        XCTAssertEqual(manifest.encryption?.kdf.iterations, 600_000)
        XCTAssertTrue(manifest.integrity.keys.contains { $0.hasSuffix(".enc") })
        XCTAssertTrue(manifest.integrity.keys.contains("secrets.json.enc"))
        XCTAssertNotNil(manifest.manifestMac)

        let report = try await restore("encrypted-wrapped.senkobak", passphrase: Self.passphrase)
        XCTAssertEqual(report.backupId, FixtureIDs.encrypted)
        XCTAssertTrue(report.wasEncrypted)
        try await assertRestoredRecords(report, expectEnvValue: Self.envValue)
    }

    func testEncryptedRequiresTheRightPassphrase() async throws {
        do {
            _ = try await restore("encrypted-wrapped.senkobak")
            XCTFail("restored without a passphrase")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This backup is encrypted. Enter its passphrase to restore.")
        }
        do {
            _ = try await restore("encrypted-wrapped.senkobak", passphrase: "wrong")
            XCTFail("restored with a wrong passphrase")
        } catch {
            XCTAssertEqual(error as? BackupError, .incorrectPassphrase, "\(error)")
        }
        let session = await ChatStore.shared.getSession(Self.sessionId)
        XCTAssertNil(session, "nothing is applied before the passphrase checks out")
    }

    func testLegacyMinisbakWrappedFolderLayout() async throws {
        let manifest = try BackupImporter.inspect(try Self.fixture("legacy-wrapped.minisbak"))
        XCTAssertEqual(manifest.format, "minisbak/1")
        let report = try await restore("legacy-wrapped.minisbak")
        XCTAssertEqual(report.backupId, FixtureIDs.plain)
        try await assertRestoredRecords(report, expectEnvValue: "")
    }

    func testLegacyMinisbakEncrypted() async throws {
        let manifest = try BackupImporter.inspect(try Self.fixture("legacy-encrypted.minisbak"))
        XCTAssertEqual(manifest.format, "minisbak/1")
        XCTAssertEqual(manifest.encryption?.scheme, "minisbak-enc/1")
        let report = try await restore("legacy-encrypted.minisbak", passphrase: Self.passphrase)
        XCTAssertTrue(report.wasEncrypted)
        XCTAssertEqual(report.backupId, FixtureIDs.encrypted)
        try await assertRestoredRecords(report, expectEnvValue: Self.envValue)
    }
}

/// Backup ids baked into the committed fixtures.
enum FixtureIDs {
    static let plain = "BCD99263-3A15-4D26-8BBF-803E1BAF7A61"
    static let encrypted = "CDDC8790-D7C2-44C7-A4CA-BCC1EE302BE1"
}

/// A fresh scratch folder per call.
enum BackupTestTemp {
    static func directory(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
