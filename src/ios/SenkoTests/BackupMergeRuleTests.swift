import CryptoKit
import XCTest
@testable import Senko

/// Restore-side rules that never delete local data: file writes and their
/// containment, memory, env vars, model-group names, rollback and launch
/// recovery, plus history bookkeeping and the export resume check.
final class BackupMergeRuleTests: XCTestCase {
    private var dir: URL!
    private var package: URL!
    private var live: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString)", isDirectory: true)
        package = dir.appendingPathComponent("package", isDirectory: true)
        live = dir.appendingPathComponent("live", isDirectory: true)
        for url in [package!, live!] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws {
        BackupRestoreJournal.directoryOverride = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func blob(_ content: String) throws -> String {
        let data = Data(content.utf8)
        let sha = BackupZipWriter.hex(SHA256.hash(data: data))
        let folder = package.appendingPathComponent("blobs/\(sha.prefix(2))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(sha))
        return sha
    }

    private func restoreShared(_ entries: [BackupFileIndexEntry]) -> BackupRestoreFiles.Result {
        BackupRestoreFiles.restore(packageRoot: package, entries: entries, category: .sharedFiles, root: live) { path in
            BackupImporter.relative(path, under: "shared").map { self.live.appendingPathComponent($0) }
        }
    }

    // MARK: - File trees

    func testWritesBlobToItsLogicalPath() throws {
        let sha = try blob("hello")
        let result = restoreShared([.file("shared/notes/a.md", size: 5, sha256: sha, category: .sharedFiles)])
        XCTAssertEqual(result.written, 1)
        XCTAssertEqual(result.bytes, 5)
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("notes/a.md"), encoding: .utf8), "hello")
    }

    func testOverwritesExistingFileWithoutLeavingScratch() throws {
        try FileManager.default.createDirectory(at: live.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try Data("old content".utf8).write(to: live.appendingPathComponent("notes/a.md"))
        try Data("keep me".utf8).write(to: live.appendingPathComponent("notes/local-only.md"))
        let sha = try blob("new content")
        XCTAssertEqual(restoreShared([.file("shared/notes/a.md", size: 11, sha256: sha, category: .sharedFiles)]).written, 1)
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("notes/a.md"), encoding: .utf8), "new content")
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("notes/local-only.md"), encoding: .utf8), "keep me")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: live.appendingPathComponent("notes").path)
            .filter { $0.hasPrefix(".restore-") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testIndexPathsThatEscapeAreRejected() throws {
        let sha = try blob("pwned")
        let outside = dir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: live.appendingPathComponent("link"), withDestinationURL: outside)
        let victim = outside.appendingPathComponent("victim.txt")
        try Data("original".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: live.appendingPathComponent("leaf.txt"), withDestinationURL: victim)
        let result = restoreShared([
            .file("shared/../../escaped.txt", size: 5, sha256: sha, category: .sharedFiles),
            .file("shared/a/b/../../../../evil.txt", size: 5, sha256: sha, category: .sharedFiles),
            // A NEW file, and a new folder, beneath a symlinked parent that points outside.
            .file("shared/link/evil.txt", size: 5, sha256: sha, category: .sharedFiles),
            .file("shared/link/deeper/evil.txt", size: 5, sha256: sha, category: .sharedFiles),
            // An EXISTING leaf symlink pointing at a file outside.
            .file("shared/leaf.txt", size: 5, sha256: sha, category: .sharedFiles),
        ])
        XCTAssertEqual(result.written, 0)
        XCTAssertEqual(result.rejectedPaths, 5)
        XCTAssertEqual(try String(contentsOf: victim, encoding: .utf8), "original")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("deeper").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("escaped.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("evil.txt").path))
    }

    func testMissingBlobsTombstonesDirectoriesAndForeignEntries() throws {
        let sha = try blob("chat file")
        let result = restoreShared([
            .file("shared/gone.bin", size: 42, sha256: String(repeating: "d", count: 64), category: .sharedFiles),
            .tombstone("shared/big.zip", size: 999, reason: .size, category: .sharedFiles),
            .tombstone("shared/cloud.pdf", size: 100, reason: .notDownloaded, category: .sharedFiles),
            .directory("shared/empty", category: .sharedFiles),
            .file("chats/sid/a.png", size: 9, sha256: sha, category: .chats),
            .file("unexpected/prefix.txt", size: 9, sha256: sha, category: .sharedFiles),
        ])
        XCTAssertEqual(result.written, 0)
        XCTAssertEqual(result.missingBlobs, 1)
        XCTAssertEqual(result.sizeSkippedInPackage, 1)
        XCTAssertEqual(result.notDownloadedInPackage, 1)
        XCTAssertEqual(result.rejectedPaths, 0)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.appendingPathComponent("empty").path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: live.appendingPathComponent("big.zip").path))
    }

    // MARK: - Export file walk

    func testTreeExportIndexesTombstonesAndSkipsBackupArtifacts() throws {
        let source = dir.appendingPathComponent("source", isDirectory: true)
        let staging = dir.appendingPathComponent("staging", isDirectory: true)
        let fm = FileManager.default
        for folder in ["s1", "s2", "empty-dir", "Backups"] {
            try fm.createDirectory(at: source.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("same".utf8).write(to: source.appendingPathComponent("s1/a.bin"))
        try Data("same".utf8).write(to: source.appendingPathComponent("s2/b.bin"))
        try Data(count: 500).write(to: source.appendingPathComponent("huge.bin"))
        try Data().write(to: source.appendingPathComponent("empty.txt"))
        try Data("x".utf8).write(to: source.appendingPathComponent(".hidden"))
        try Data("old".utf8).write(to: source.appendingPathComponent("previous.senkobak"))
        try Data("old".utf8).write(to: source.appendingPathComponent("Backups/stray.txt"))
        try Data("new".utf8).write(to: source.appendingPathComponent("future.txt"))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(3600)],
                             ofItemAtPath: source.appendingPathComponent("future.txt").path)

        let indexURL = staging.appendingPathComponent("files.index.jsonl")
        let index = try BackupIndexAppender(url: indexURL)
        let tree = BackupFileTreeExporter(blobs: BackupBlobStore(stagingRoot: staging), index: index,
                                          snapshotAt: Date(), maxFileBytes: 100)
        let result = try tree.export(root: source, logicalPrefix: "shared", category: .sharedFiles)
        index.close()
        let entries = BackupIndexAppender.read(indexURL)
        let byPath = Dictionary(entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

        XCTAssertEqual(result.filesIncluded, 3, "two duplicates and an empty file")
        XCTAssertEqual(result.filesSkipped, 1)
        XCTAssertEqual(result.filesAfterSnapshot, 1)
        XCTAssertEqual(byPath["shared/huge.bin"]?.skipped, "size")
        XCTAssertEqual(byPath["shared/huge.bin"]?.size, 500)
        XCTAssertEqual(byPath["shared/s1/a.bin"]?.sha256, byPath["shared/s2/b.bin"]?.sha256, "duplicates share a blob")
        XCTAssertEqual(byPath["shared/empty-dir"]?.isDirectory, true)
        XCTAssertNotNil(byPath["shared/empty.txt"]?.sha256, "an empty file is still included under a cap")
        for absent in ["shared/.hidden", "shared/previous.senkobak", "shared/Backups", "shared/Backups/stray.txt", "shared/future.txt"] {
            XCTAssertNil(byPath[absent], absent)
        }
        let blobs = try fm.subpathsOfDirectory(atPath: staging.appendingPathComponent("blobs").path)
            .filter { $0.count > 3 && !$0.contains(".incoming") }
        XCTAssertEqual(blobs.count, 2, "one blob for the duplicates, one for the empty file")
    }

    // MARK: - Memory

    func testMemoryReplacesDifferentFilesAndSkipsIdenticalOnes() throws {
        let source = package.appendingPathComponent("data/memory", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("same".utf8).write(to: source.appendingPathComponent("MEMORY.md"))
        try Data("from backup".utf8).write(to: source.appendingPathComponent("SOUL.md"))
        try Data("new day".utf8).write(to: source.appendingPathComponent("2026-08-01.md"))
        try Data("same".utf8).write(to: live.appendingPathComponent("MEMORY.md"))
        try Data("edited here, newer".utf8).write(to: live.appendingPathComponent("SOUL.md"))
        try Data("local only".utf8).write(to: live.appendingPathComponent("2026-09-01.md"))

        let outcome = try BackupImporter.mergeMemory(from: source, into: live)
        XCTAssertEqual(outcome.imported, 2)
        XCTAssertEqual(outcome.skipped, 1)
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("SOUL.md"), encoding: .utf8), "from backup",
                       "the package wins regardless of date")
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("2026-09-01.md"), encoding: .utf8), "local only")
        XCTAssertEqual(try BackupImporter.mergeMemory(from: source, into: live).imported, 0, "a second run is a no-op")
    }

    // MARK: - Environment variables and providers

    func testEnvVarsOnlyAddMissingKeys() {
        let incoming = [BackupEnvVarRecord(id: "1", key: "api_token", createdAt: Date(), note: "n"),
                        BackupEnvVarRecord(id: "2", key: "EXISTING", createdAt: Date(), note: ""),
                        BackupEnvVarRecord(id: "3", key: "API_TOKEN", createdAt: Date(), note: "dup")]
        let plan = BackupImporter.envVarsToAdd(incoming, existingKeys: ["EXISTING"])
        XCTAssertEqual(plan.add.map(\.key), ["API_TOKEN"])
        XCTAssertEqual(plan.add.first?.note, "n")
        XCTAssertEqual(plan.skipped, 2)
        XCTAssertTrue(BackupImporter.envVarsToAdd(incoming, existingKeys: ["EXISTING", "API_TOKEN"]).add.isEmpty)
    }

    /// Names the runtime manages, or that change how programs load or run, are
    /// never taken from a backup: a restore could otherwise run code in every shell.
    func testEnvVarsTheRuntimeManagesAreNeverRestored() {
        let names = ["PATH", "env", "BASH_ENV", "LD_PRELOAD", "ld_library_path", "NODE_OPTIONS", "PYTHONPATH",
                     "PYTHONSTARTUP", "HOME", "SHELL", "IFS", "PS1", "PS4", "PROMPT_COMMAND", "LANG", "BROWSER",
                     "NODE_COMPILE_CACHE", "TERM", "PERL5OPT", "RUBYOPT"]
        let incoming = names.enumerated().map { BackupEnvVarRecord(id: "\($0.offset)", key: $0.element, createdAt: Date(), note: "") }
            + [BackupEnvVarRecord(id: "ok", key: "MADE_UP_API_KEY", createdAt: Date(), note: "")]
        let plan = BackupImporter.envVarsToAdd(incoming, existingKeys: [])
        XCTAssertEqual(plan.add.map(\.key), ["MADE_UP_API_KEY"])
        XCTAssertEqual(plan.skipped, names.count)
        XCTAssertTrue(BackupImporter.isReservedEnvName("ld_audit"))
        XCTAssertFalse(BackupImporter.isReservedEnvName("PATHFINDER_TOKEN"))
    }

    /// Only secret-shaped names come back from a backup (and never a reserved one):
    /// any other name can change what programs run or where traffic goes.
    func testOnlySecretShapedEnvVarsAreRestored() {
        let names = ["OPENAI_API_KEY", "github_token", "MY_DB_PASSWORD", "STRIPE_SECRET_KEY", "GH_PAT", "API_KEY_ONE",
                     "OPENAI_BASE_URL", "HTTPS_PROXY", "NPM_CONFIG_REGISTRY", "GIT_SSH_COMMAND", "NODE_EXTRA_CA_CERTS", "PATH",
                     "KEY", "TOKEN", "PYTHONANYWHERE_API_TOKEN", "LD_SECRET", "MONKEY", "TOKENIZER_MODEL", "NAME-WITH_KEY"]
        let incoming = names.enumerated().map { BackupEnvVarRecord(id: "\($0.offset)", key: $0.element, createdAt: Date(), note: "") }
        let plan = BackupImporter.envVarsToAdd(incoming, existingKeys: ["GH_PAT"])
        XCTAssertEqual(plan.add.map(\.key), ["OPENAI_API_KEY", "GITHUB_TOKEN", "MY_DB_PASSWORD", "STRIPE_SECRET_KEY", "API_KEY_ONE"])
        XCTAssertEqual(plan.skipped, names.count - 5)
        XCTAssertFalse(BackupImporter.isRestorableEnvName("PYTHONANYWHERE_API_TOKEN"), "the reserved set still wins")
    }

    /// A secret word is not enough when the name is a command, a file, a folder
    /// or an address (`RESTIC_PASSWORD_COMMAND`, `HF_TOKEN_PATH`), or a git setting.
    func testSecretShapedCommandsFilesAndAddressesAreNotRestored() {
        for name in ["RESTIC_PASSWORD_COMMAND", "ANSIBLE_VAULT_PASSWORD_FILE", "SOPS_AGE_KEY_CMD", "AWS_WEB_IDENTITY_TOKEN_FILE",
                     "HF_TOKEN_PATH", "ACTIONS_ID_TOKEN_REQUEST_URL", "MY_TOKEN_URI", "MY_KEY_ENDPOINT", "MY_TOKEN_HOST",
                     "MY_KEY_DIR", "GIT_CREDENTIAL_TOKEN_HELPER", "MY_TOKEN_PROVIDER", "GIT_CONFIG_KEY_0", "GIT_CONFIG_TOKEN"] {
            XCTAssertFalse(BackupImporter.isRestorableEnvName(name), name)
        }
        for name in ["OPENAI_API_KEY", "AWS_SESSION_TOKEN", "API_KEY_ONE", "GITHUB_TOKEN"] {
            XCTAssertTrue(BackupImporter.isRestorableEnvName(name), name)
        }
    }

    /// The restore itself writes only restorable values (made-up names, removed afterwards).
    @MainActor
    func testSecretsRestoreWritesOnlyRestorableValues() {
        let restorable = "MADE_UP_SENKO_R5_API_KEY", refused = "MADE_UP_SENKO_R5_BASE_URL"
        for key in [restorable, refused] { EnvVarStore.deleteValueSync(forKey: key) }
        defer { for key in [restorable, refused] { EnvVarStore.deleteValueSync(forKey: key) } }
        var secrets = BackupSecrets()
        secrets.envVars = [BackupSecrets.EnvVar(name: restorable, value: BackupSecrets.encodeValue("made-up-key")),
                           BackupSecrets.EnvVar(name: refused, value: BackupSecrets.encodeValue("https://made-up.example"))]
        _ = secrets.restore()
        XCTAssertEqual(EnvVarStore.loadValueSync(forKey: restorable), "made-up-key")
        XCTAssertNil(EnvVarStore.loadValueSync(forKey: refused), "a name that is not restorable gets no value")
    }

    /// The values in secrets.json follow the same rule as the variable records.
    func testSecretsRestoreOnlyRestorableEnvValues() {
        var secrets = BackupSecrets()
        secrets.envVars = ["OPENAI_API_KEY", "ENV", "LD_PRELOAD", "OPENAI_BASE_URL", "PATH"].map {
            BackupSecrets.EnvVar(name: $0, value: BackupSecrets.encodeValue("made-up"))
        }
        XCTAssertEqual(secrets.restorableEnvVars.map(\.name), ["OPENAI_API_KEY"])
    }

    private func group(_ id: String, _ name: String) -> ModelGroup {
        ModelGroup(id: id, name: name, memberEntryIds: [], strategy: .fallback)
    }

    func testIncomingGroupNamesAreDisambiguated() {
        let local = [group("L1", "Work"), group("L2", "Work (from backup)")]
        let incoming = [group("L1", "Work"), group("N1", "Work"), group("N2", "Work"), group("N3", "Fresh")]
        let names = BackupImporter.disambiguatedGroups(incoming, local: local).map(\.name)
        XCTAssertEqual(names, ["Work", "Work (from backup) 2", "Work (from backup) 3", "Fresh"])
    }

    // MARK: - Rollback and launch recovery

    func testRollbackPutsTheSnapshotBack() throws {
        BackupRestoreJournal.directoryOverride = dir.appendingPathComponent("journal")
        let shared = dir.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data("before".utf8).write(to: shared.appendingPathComponent("a.txt"))
        let config = dir.appendingPathComponent("provider-config.json")
        try Data("config before".utf8).write(to: config)

        let journal = try BackupRestoreJournal(backupId: "B", categories: [.sharedFiles, .providers])
        let directorySnapshot = try XCTUnwrap(try journal.snapshotDirectory(shared, category: .sharedFiles))
        let fileSnapshot = try XCTUnwrap(try journal.snapshotFile(config, category: .providers))
        try Data("after".utf8).write(to: shared.appendingPathComponent("a.txt"))
        try Data("added".utf8).write(to: shared.appendingPathComponent("b.txt"))
        try Data("config after".utf8).write(to: config)

        XCTAssertTrue(BackupRestoreJournal.rollBack(directorySnapshot))
        XCTAssertTrue(BackupRestoreJournal.rollBack(fileSnapshot))
        XCTAssertEqual(try String(contentsOf: shared.appendingPathComponent("a.txt"), encoding: .utf8), "before")
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.appendingPathComponent("b.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.appendingPathComponent(".live-path").path))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "config before")
        journal.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: BackupRestoreJournal.markerURL.path))
    }

    func testLaunchRecoveryOnlyRevertsUnfinishedCategories() throws {
        BackupRestoreJournal.directoryOverride = dir.appendingPathComponent("journal")
        let shared = dir.appendingPathComponent("shared", isDirectory: true)
        let memory = dir.appendingPathComponent("memory", isDirectory: true)
        for folder in [shared, memory] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("before".utf8).write(to: folder.appendingPathComponent("x.txt"))
        }
        let journal = try BackupRestoreJournal(backupId: "B", categories: [.sharedFiles, .memory])
        let sharedSnapshot = try journal.snapshotDirectory(shared, category: .sharedFiles)
        try Data("restored".utf8).write(to: shared.appendingPathComponent("x.txt"))
        // Shared files finished; simulate its snapshot surviving a crash anyway.
        journal.markCompleted(.sharedFiles, snapshot: nil)
        XCTAssertNotNil(sharedSnapshot)
        _ = try journal.snapshotDirectory(memory, category: .memory)
        try Data("half written".utf8).write(to: memory.appendingPathComponent("x.txt"))
        // The app dies here: no close().

        XCTAssertEqual(BackupRestoreJournal.reconcileAtLaunch(), "B")
        XCTAssertEqual(try String(contentsOf: shared.appendingPathComponent("x.txt"), encoding: .utf8), "restored",
                       "a category that finished is not reverted")
        XCTAssertEqual(try String(contentsOf: memory.appendingPathComponent("x.txt"), encoding: .utf8), "before")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: BackupRestoreJournal.directory.path)
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
    }

    func testOrphanRollbackFoldersAreDeletedWithoutAMarker() throws {
        BackupRestoreJournal.directoryOverride = dir.appendingPathComponent("journal")
        let orphan = BackupRestoreJournal.directory.appendingPathComponent("rollback-deadbeef/memory-memory")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        XCTAssertNil(BackupRestoreJournal.reconcileAtLaunch())
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.deletingLastPathComponent().path))
    }

    // MARK: - Export resume

    func testResumeNeedsIdenticalSettings() {
        let marker = BackupExportJournal.Marker(backupId: "B", startedAt: Date(), snapshotAt: Date(),
                                                categories: ["chats", "skills"], includeCredentials: false,
                                                maxFileBytes: 100, encrypted: false)
        XCTAssertTrue(marker.matches(categories: [.skills, .chats], includeCredentials: false, maxFileBytes: 100, encrypted: false))
        XCTAssertFalse(marker.matches(categories: [.chats], includeCredentials: false, maxFileBytes: 100, encrypted: false))
        XCTAssertFalse(marker.matches(categories: [.skills, .chats], includeCredentials: true, maxFileBytes: 100, encrypted: false))
        XCTAssertFalse(marker.matches(categories: [.skills, .chats], includeCredentials: false, maxFileBytes: nil, encrypted: false))
        XCTAssertFalse(marker.matches(categories: [.skills, .chats], includeCredentials: false, maxFileBytes: 100, encrypted: true))
    }

    func testCredentialsWithoutPassphraseAreRefusedBeforeAnyWork() async {
        var options = BackupExportOptions()
        options.categories = [.providers]
        options.includeCredentials = true
        do {
            _ = try await BackupExporter(options: options).run()
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? BackupError, .credentialsNeedPassphrase)
        }
        XCTAssertNil(BackupActivityLock.shared.activity, "nothing was started")
    }

    // MARK: - Preferences

    func testPreferencesEncoding() {
        XCTAssertEqual(BackupPreferences.decodeCategories(""), Set(BackupCategory.backupable))
        XCTAssertEqual(BackupPreferences.decodeCategories("skills,chats,voice_corrections,from_future"), [.skills, .chats])
        XCTAssertEqual(BackupPreferences.encodeCategories([.skills, .chats, .memory]), "chats,memory,skills")
        XCTAssertEqual(BackupPreferences.maxFileBytes(forMB: -1), 0)
        XCTAssertNil(BackupPreferences.maxFileBytes(forMB: 0))
        XCTAssertEqual(BackupPreferences.maxFileBytes(forMB: 100), 104_857_600)
    }
}

/// History records and the Restore tab's state machine.
@MainActor
final class BackupHistoryAndSessionTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testLogAppendDropsRepeatsAndReplacesTransientLines() {
        let history = BackupHistory(fileURL: dir.appendingPathComponent("history.json"))
        let id = history.begin(categories: [.chats], encrypted: false)
        history.append(id, .permanent("Starting"))
        history.append(id, .permanent("Starting"))
        history.append(id, .transient("1/10"))
        history.append(id, .transient("2/10"))
        history.append(id, .permanent("Chats done"))
        XCTAssertEqual(history.record(id: id)?.log.map(\.message), ["Starting", "Chats done"])
    }

    func testFinishStatusAndPersistence() {
        let url = dir.appendingPathComponent("history.json")
        let history = BackupHistory(fileURL: url)
        let id = history.begin(categories: [.chats], encrypted: false)
        let result = BackupExportResult(packageURL: dir.appendingPathComponent("p.senkobak"), backupId: "B", reusedCategories: 0,
                                        totalBytes: 10, categories: [:], skippedFiles: 1, skippedBytes: 9,
                                        skipped: [("chats/s1/big.mov", 9)], sessionTitles: ["s1": "Trip"], duration: 1, encrypted: false)
        history.finish(id, result: result, packageName: "p.senkobak",
                       destinations: [.init(name: "iCloud Drive", succeeded: true), .init(name: "NAS", succeeded: false, detail: "offline")])
        XCTAssertEqual(history.record(id: id)?.status, .completedWithIssues)
        XCTAssertEqual(history.record(id: id)?.skippedEntries.first?.sessionTitle, "Trip")
        XCTAssertEqual(BackupHistory(fileURL: url).record(id: id)?.backupId, "B", "persisted and decodable")
    }

    func testOldRecordsDecodeAndInterruptedRunsFail() throws {
        let url = dir.appendingPathComponent("history.json")
        let now = BackupJSON.formatDate(Date())
        try Data("""
        [{"id":"\(UUID().uuidString)","startedAt":"\(now)","status":"running","futureField":42},
         {"startedAt":"\(now)","status":"succeeded"},
         {"status":"succeeded"},
         {"startedAt":"2020-01-01T00:00:00Z","status":"succeeded"}]
        """.utf8).write(to: url)
        let history = BackupHistory(fileURL: url)
        XCTAssertEqual(history.records.count, 2, "one undecodable record and one past retention are dropped")
        history.reconcileInterrupted()
        XCTAssertEqual(history.records.first?.status, .failed)
        XCTAssertEqual(history.records.first?.errorMessage, BackupHistory.interruptedMessage)
    }

    // MARK: - Restore session

    private func manifest() -> BackupManifest {
        var m = BackupManifest()
        m.categories = ["chats": .init(entries: 3, bytes: 10), "providers": .init(entries: 1, bytes: 2), "from_future": .init()]
        return m
    }

    private final class Calls: @unchecked Sendable {
        var removed: [URL] = []
        let lock = NSLock()
        func remove(_ url: URL) { lock.lock(); removed.append(url); lock.unlock() }
    }

    private func operations(calls: Calls, copyDelay: UInt64 = 0, inspectError: Error? = nil,
                            restoreError: Error? = nil) -> RestoreOperations {
        let m = manifest()
        return RestoreOperations(
            copyIn: { url in
                if copyDelay > 0 { try? await Task.sleep(nanoseconds: copyDelay) }
                return URL(fileURLWithPath: "/tmp/copy-\(url.lastPathComponent)")
            },
            inspect: { _ in
                if let inspectError { throw inspectError }
                return m
            },
            restore: { _, options, progress in
                progress(.permanent("Restoring"))
                if let restoreError { throw restoreError }
                var report = BackupImportReport()
                for category in options.categories ?? [] { report.categories[category] = BackupCategoryReport(imported: 1) }
                return report
            },
            remove: { calls.remove($0) })
    }

    private func wait(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testOpenThenRestoreSucceeds() async {
        let session = RestoreSession(operations: operations(calls: Calls()))
        session.open(URL(fileURLWithPath: "/x/a.senkobak"))
        XCTAssertEqual(session.phase, .opening)
        await wait { session.phase == .ready }
        XCTAssertEqual(session.availableCategories, [.chats, .providers])
        XCTAssertEqual(session.selected, [.chats, .providers])
        session.selected.remove(.providers)
        session.startRestore()
        await wait { session.phase == .finished }
        XCTAssertEqual(session.report?.categories.keys.sorted { $0.rawValue < $1.rawValue }, [.chats])
    }

    func testCancelWhileOpeningDeletesTheLateCopy() async {
        let calls = Calls()
        let session = RestoreSession(operations: operations(calls: calls, copyDelay: 100_000_000))
        session.open(URL(fileURLWithPath: "/x/a.senkobak"))
        session.cancelOpening()
        XCTAssertEqual(session.phase, .choosing)
        await wait { !calls.removed.isEmpty }
        XCTAssertEqual(calls.removed.map(\.lastPathComponent), ["copy-a.senkobak"])
        XCTAssertNil(session.manifest)
    }

    func testANewerPickWinsOverAStaleOne() async {
        let session = RestoreSession(operations: operations(calls: Calls(), copyDelay: 50_000_000))
        session.open(URL(fileURLWithPath: "/x/first.senkobak"))
        session.open(URL(fileURLWithPath: "/x/second.senkobak"))
        await wait { session.phase == .ready }
        XCTAssertEqual(session.fileName, "second.senkobak")
        XCTAssertEqual(session.localCopy?.lastPathComponent, "copy-second.senkobak")
    }

    func testInspectFailureReturnsToChoosing() async {
        let calls = Calls()
        let session = RestoreSession(operations: operations(calls: calls, inspectError: BackupError.missingManifest))
        session.open(URL(fileURLWithPath: "/x/a.senkobak"))
        await wait { session.phase == .choosing && session.errorMessage != nil }
        XCTAssertEqual(session.errorMessage, BackupError.missingManifest.localizedDescription)
        XCTAssertEqual(calls.removed.count, 1)
    }

    func testRestoreFailureKeepsTheSelectionForARetry() async {
        let calls = Calls()
        let session = RestoreSession(operations: operations(calls: calls, restoreError: BackupError.incorrectPassphrase))
        session.open(URL(fileURLWithPath: "/x/a.senkobak"))
        await wait { session.phase == .ready }
        session.startRestore()
        await wait { session.errorMessage != nil }
        XCTAssertEqual(session.phase, .ready)
        XCTAssertNotNil(session.localCopy)
        XCTAssertTrue(calls.removed.isEmpty)
    }

    func testEncryptedPackageNeedsAPassphrase() async {
        var encrypted = manifest()
        encrypted.encryption = .init(scheme: "senkobak-enc/1", kdf: .init(alg: "pbkdf2-hmac-sha256", salt: "AA=="), verifier: "v")
        let m = encrypted
        let base = operations(calls: Calls())
        let session = RestoreSession(operations: RestoreOperations(copyIn: base.copyIn, inspect: { _ in m },
                                                                   restore: base.restore, remove: base.remove))
        session.open(URL(fileURLWithPath: "/x/a.senkobak"))
        await wait { session.phase == .ready }
        XCTAssertFalse(session.canStart)
        session.passphrase = "secret"
        XCTAssertTrue(session.canStart)
    }

    func testPresentationFactsAndNotices() {
        var report = BackupImportReport()
        report.categories[.chats] = BackupCategoryReport(imported: 4, updated: 1, skipped: 2, unreadable: 1,
                                                         sizeSkippedInPackage: 2, notDownloadedInPackage: 1, missingBlobs: 3)
        report.categories[.providers] = BackupCategoryReport(imported: 1, credentialsRestored: 2, credentialsKept: 1)
        report.categories[.memory] = BackupCategoryReport(failed: "disk full")
        report.rolledBack = [.memory]
        let presentation = RestorePresentation(report: report, manifest: nil)
        XCTAssertEqual(presentation.facts.map(\.value), [5, 1, 2, 1, 2])
        XCTAssertEqual(presentation.problems.count, 2, "a failed category and missing blobs")
        XCTAssertEqual(presentation.notices.count, 3, "size skips, not-downloaded, rolled back")
        XCTAssertEqual(presentation.credentials, .restored)
        XCTAssertNil(RestorePresentation(report: BackupImportReport(), manifest: nil).credentials)
    }
}
