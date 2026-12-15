import Foundation
import UIKit

private let logger = AppLogger(category: "Backup")

/// One progress line. A transient line is replaced by whatever comes next.
struct BackupProgressLine: Equatable, Sendable {
    let text: String
    let isTransient: Bool

    static func permanent(_ text: String) -> Self { Self(text: text, isTransient: false) }
    static func transient(_ text: String) -> Self { Self(text: text, isTransient: true) }
}

typealias BackupProgressHandler = @Sendable (BackupProgressLine) -> Void

struct BackupExportOptions {
    var categories: [BackupCategory] = BackupCategory.backupable
    /// nil = unlimited; 0 = no file contents.
    var maxFileBytes: Int64?
    var includeCredentials = true
    var passphrase: String?
    var snapshotAt = Date()
    /// Adopt a compatible interrupted run instead of starting over.
    var allowResume = false
    var kdfIterations = BackupCrypto.defaultIterations

    var isEncrypted: Bool { !(passphrase ?? "").isEmpty }
    var includesCredentials: Bool { includeCredentials && categories.contains(.providers) }
}

struct BackupExportResult {
    let packageURL: URL
    let backupId: String
    let reusedCategories: Int
    let totalBytes: Int64
    let categories: [BackupCategory: BackupManifest.CategoryStat]
    let skippedFiles: Int
    let skippedBytes: Int64
    let skipped: [(path: String, size: Int64)]
    /// Session id → title, to label skipped chat files.
    let sessionTitles: [String: String]
    let duration: TimeInterval
    let encrypted: Bool
}

/// Builds a `.senkobak` package.
///
/// Categories are written into a staging tree under Application Support, each
/// one finishing with a `<category>.done` stat file, so an interrupted run can
/// be resumed. Packaging then streams the staged members into a flat ZIP in
/// tmp, sealing each one on the way when a passphrase is set, and writes the
/// manifest last.
final class BackupExporter {
    let options: BackupExportOptions
    private let progress: BackupProgressHandler
    private let fm = FileManager.default

    private var backupId = ""
    private var snapshotAt = Date()
    private var staging: URL!
    private var dataDirectory: URL { staging.appendingPathComponent("data", isDirectory: true) }
    private var indexURL: URL { staging.appendingPathComponent("files.index.jsonl") }
    private var sessionTitles: [String: String] = [:]
    private let pressure = BackupMemoryPressure()
    /// Told the backup id as soon as it is decided (new or adopted), so the
    /// history row can be matched for Resume.
    var onBackupId: (@Sendable (String) -> Void)?

    init(options: BackupExportOptions, progress: @escaping BackupProgressHandler = { _ in }) {
        self.options = options
        self.progress = progress
    }

    /// Runs the export. Throws `CancellationError` when the task is cancelled
    /// (the staging is kept for a later resume).
    func run() async throws -> BackupExportResult {
        if options.includesCredentials && !options.isEncrypted { throw BackupError.credentialsNeedPassphrase }
        try BackupActivityLock.shared.acquire(.backup)
        defer { BackupActivityLock.shared.release() }
        let assertion = await Self.beginBackgroundAssertion("SenkoBackupExport")
        defer { Task { @MainActor in Self.endBackgroundAssertion(assertion) } }

        let started = Date()
        let categories = BackupCategory.exportOrder.filter(options.categories.contains)
        let resumed = try prepareStaging(categories: categories)
        onBackupId?(backupId)
        progress(.permanent(resumed
            ? String(format: AppLocalized("Resuming backup (%lld categories)…"), Int64(categories.count))
            : String(format: AppLocalized("Starting backup (%lld categories)…"), Int64(categories.count))))

        var stats: [BackupCategory: BackupManifest.CategoryStat] = [:]
        var reused = 0
        for category in categories {
            try Task.checkCancellation()
            switch doneState(category) {
            case .finished(let stat):
                stats[category] = stat
                reused += 1
                continue
            case .finishedEmpty:
                reused += 1
                continue
            case .notFinished:
                break
            }
            cleanPartial(category)
            if let stat = try await export(category) {
                stats[category] = stat
                try BackupJSON.encode(stat).write(to: doneURL(category), options: .atomic)
            } else {
                try Data("null".utf8).write(to: doneURL(category), options: .atomic)
            }
        }
        try Task.checkCancellation()
        let result = try await package(stats: stats, reused: reused, started: started)
        BackupExportJournal.clear()
        return result
    }

    // MARK: - Staging and resume

    /// Adopts a matching interrupted run when allowed; otherwise starts fresh.
    /// Returns true when resuming.
    private func prepareStaging(categories: [BackupCategory]) throws -> Bool {
        if options.allowResume, let marker = BackupExportJournal.readMarker(),
           marker.matches(categories: categories, includeCredentials: options.includeCredentials,
                          maxFileBytes: options.maxFileBytes, encrypted: options.isEncrypted),
           fm.fileExists(atPath: BackupExportJournal.stagingURL(backupId: marker.backupId).path) {
            backupId = marker.backupId
            snapshotAt = marker.snapshotAt
            staging = BackupExportJournal.stagingURL(backupId: backupId)
            logger.info("[Backup] resuming \(backupId)")
            return true
        }
        BackupExportJournal.clear()
        backupId = UUID().uuidString.uppercased()
        snapshotAt = options.snapshotAt
        staging = BackupExportJournal.stagingURL(backupId: backupId)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try BackupExportJournal.writeMarker(.init(
            backupId: backupId, startedAt: Date(), snapshotAt: snapshotAt,
            categories: categories.map(\.rawValue).sorted(), includeCredentials: options.includeCredentials,
            maxFileBytes: options.maxFileBytes, encrypted: options.isEncrypted))
        return false
    }

    private func doneURL(_ category: BackupCategory) -> URL {
        staging.appendingPathComponent("\(category.rawValue).done")
    }

    private enum DoneState {
        case notFinished
        case finishedEmpty
        case finished(BackupManifest.CategoryStat)
    }

    /// A category that finished in an earlier (interrupted) run of this backup.
    /// JSON `null` records one that finished with nothing to export.
    private func doneState(_ category: BackupCategory) -> DoneState {
        guard let data = try? Data(contentsOf: doneURL(category)) else { return .notFinished }
        if String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "null" { return .finishedEmpty }
        guard let stat = try? BackupJSON.decode(BackupManifest.CategoryStat.self, from: data) else { return .notFinished }
        return .finished(stat)
    }

    /// Removes whatever a category left behind when it was interrupted.
    private func cleanPartial(_ category: BackupCategory) {
        func removeStream(_ base: String) {
            for url in BackupJSONLReader.shardURLs(directory: dataDirectory, base: base) { try? fm.removeItem(at: url) }
        }
        switch category {
        case .chats: ["sessions", "messages", "compact_markers", "folders"].forEach(removeStream)
            try? fm.removeItem(at: staging.appendingPathComponent(".rescue-sessions.json"))
        case .skills: removeStream("skills")
        case .memory: try? fm.removeItem(at: dataDirectory.appendingPathComponent("memory"))
        case .providers:
            try? fm.removeItem(at: dataDirectory.appendingPathComponent("provider_config.json"))
            removeStream("thinking_rules")
            try? fm.removeItem(at: staging.appendingPathComponent(BackupCrypto.secretsMember))
        case .mcpServers: try? fm.removeItem(at: dataDirectory.appendingPathComponent("mcp_servers.json"))
        case .environmentVariables: try? fm.removeItem(at: dataDirectory.appendingPathComponent("env_vars.json"))
        case .voiceCorrections: removeStream("voice_correction")
        case .sharedFiles: break
        }
        guard category.carriesFiles, fm.fileExists(atPath: indexURL.path) else { return }
        let kept = BackupIndexAppender.read(indexURL).filter { $0.category != category.rawValue }
        let encoder = BackupJSON.encoder()
        var text = Data()
        for entry in kept {
            if let line = try? encoder.encode(entry) { text.append(line); text.append(0x0A) }
        }
        try? text.write(to: indexURL, options: .atomic)
    }

    private func makeTreeExporter() throws -> BackupFileTreeExporter {
        let blobs = BackupBlobStore(stagingRoot: staging)
        for entry in BackupIndexAppender.read(indexURL) {
            if let sha = entry.sha256 { blobs.adopt(sha: sha, size: entry.size) }
        }
        let tree = BackupFileTreeExporter(blobs: blobs, index: try BackupIndexAppender(url: indexURL),
                                          snapshotAt: snapshotAt, maxFileBytes: options.maxFileBytes)
        tree.pressure = pressure
        return tree
    }

    // MARK: - Categories

    private func export(_ category: BackupCategory) async throws -> BackupManifest.CategoryStat? {
        try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let encrypted = options.isEncrypted
        switch category {
        case .chats: return try await exportChats(encrypted: encrypted)
        case .sharedFiles:
            progress(.permanent(AppLocalized("Shared files…")))
            let tree = try makeTreeExporter()
            let result = try tree.export(root: AIChatViewModel.senkoSharedPersistentDir, logicalPrefix: "shared",
                                         category: .sharedFiles)
            tree.index.close()
            guard result.filesIncluded + result.filesSkipped > 0 else { return nil }
            return .init(entries: result.filesIncluded, bytes: result.bytesIncluded, encrypted: encrypted)
        case .skills: return try await exportSkills(encrypted: encrypted)
        case .memory: return try exportMemory(encrypted: encrypted)
        case .providers: return try await exportProviders(encrypted: encrypted)
        case .mcpServers: return try exportMCP(encrypted: encrypted)
        case .environmentVariables: return try await exportEnvVars(encrypted: encrypted)
        case .voiceCorrections: return try await exportVoice(encrypted: encrypted)
        }
    }

    private func exportChats(encrypted: Bool) async throws -> BackupManifest.CategoryStat? {
        let store = ChatStore.shared
        let tombstoned = Set(await store.tombstonedSessionIds())
        let ids = await store.allSessionIds().filter { !tombstoned.contains($0) }.sorted()
        progress(.permanent(String(format: AppLocalized("Chats — %lld conversations"), Int64(ids.count))))
        let sessions = BackupJSONLWriter(directory: dataDirectory, base: "sessions")
        let messages = BackupJSONLWriter(directory: dataDirectory, base: "messages")
        let markers = BackupJSONLWriter(directory: dataDirectory, base: "compact_markers")
        let folders = BackupJSONLWriter(directory: dataDirectory, base: "folders")
        let tree = try makeTreeExporter()
        defer { tree.index.close() }
        var messageCount = 0, fileCount = 0, sessionCount = 0
        var fileBytes: Int64 = 0
        var rescue: [BackupRescueIndex.Session] = []
        let begin = Date()
        var lastTick = Date.distantPast
        for (position, id) in ids.enumerated() {
            // Stop is honoured between conversations, not only between categories.
            try Task.checkCancellation()
            if position > 0, Date().timeIntervalSince(lastTick) >= 1 {
                lastTick = Date()
                let elapsed = Date().timeIntervalSince(begin)
                let left = elapsed / Double(position) * Double(ids.count - position)
                progress(.transient(String(format: AppLocalized("%1$lld/%2$lld conversations · about %3$@ left"),
                                           Int64(position), Int64(ids.count), Self.duration(left))))
            }
            guard let session = await store.getSession(id), session.updatedAt <= snapshotAt else { continue }
            let extras = await store.getSessionExtras(id)
            var local = session
            local.lastSyncedAt = nil
            try sessions.write(.session, BackupSessionRecord(session: local, memoryEnabled: extras.memoryEnabled,
                                                             modelBinding: extras.modelBinding))
            sessionCount += 1
            let rows = await store.loadMessages(sessionId: id).filter { $0.createdAt <= snapshotAt }
            for row in rows {
                try autoreleasepool { try messages.write(.message, try BackupMessageRecord(row)) }
            }
            messageCount += rows.count
            for marker in await store.compactMarkers(sessionId: id) {
                try markers.write(.compactMarker, marker)
            }
            let files = try tree.export(root: AIChatViewModel.senkoPersistentBase.appendingPathComponent(id, isDirectory: true),
                                        logicalPrefix: "chats/\(id)", category: .chats)
            fileCount += files.filesIncluded
            fileBytes += files.bytesIncluded
            if let title = session.title { sessionTitles[id] = title }
            rescue.append(.init(id: id, title: session.title, messageCount: rows.count))
        }
        let allFolders = await store.listFolders()
        for folder in allFolders { try folders.write(.folder, folder) }
        for writer in [sessions, messages, markers, folders] { try writer.close() }
        try? BackupJSON.encode(rescue).write(to: staging.appendingPathComponent(".rescue-sessions.json"))
        progress(.permanent(String(format: AppLocalized("Chats: %1$lld conversations, %2$lld messages, %3$lld files in %4$@"),
                                   Int64(sessionCount), Int64(messageCount), Int64(fileCount),
                                   Self.duration(Date().timeIntervalSince(begin)))))
        guard sessionCount > 0 || !allFolders.isEmpty else { return nil }
        return .init(entries: messageCount + fileCount,
                     bytes: sessions.totalBytes + messages.totalBytes + markers.totalBytes + fileBytes,
                     encrypted: encrypted, messages: messageCount, files: fileCount)
    }

    private func exportSkills(encrypted: Bool) async throws -> BackupManifest.CategoryStat? {
        progress(.permanent(AppLocalized("Skills…")))
        let skills: [(record: BackupSkillRecord, directory: URL)] = await MainActor.run {
            let store = SkillStore.shared
            return store.userSkills.map { skill in
                (BackupSkillRecord(id: skill.id, name: skill.name, description: skill.description, version: skill.version,
                                   isEnabled: skill.isEnabled, installedAt: skill.installedAt, updatedAt: skill.updatedAt,
                                   body: skill.body, sourceURL: skill.sourceURL),
                 store.skillDirectoryURL(for: skill.id))
            }
        }
        guard !skills.isEmpty else { return nil }
        let writer = BackupJSONLWriter(directory: dataDirectory, base: "skills")
        let tree = try makeTreeExporter()
        defer { tree.index.close() }
        var files = 0
        var bytes: Int64 = 0
        for skill in skills {
            try Task.checkCancellation()
            try writer.write(.skill, skill.record)
            let result = try tree.export(root: skill.directory, logicalPrefix: "skills/\(skill.record.id)", category: .skills)
            files += result.filesIncluded
            bytes += result.bytesIncluded
        }
        try writer.close()
        return .init(entries: skills.count, bytes: writer.totalBytes + bytes, encrypted: encrypted, files: files)
    }

    private func exportMemory(encrypted: Bool) throws -> BackupManifest.CategoryStat? {
        progress(.permanent(AppLocalized("Memory…")))
        let source = AIChatViewModel.senkoMemoryPersistentDir
        let files = ((try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" && !$0.lastPathComponent.hasPrefix(".")
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return nil }
        let destination = dataDirectory.appendingPathComponent("memory", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        var bytes: Int64 = 0
        for file in files {
            let target = destination.appendingPathComponent(file.lastPathComponent)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: file, to: target)
            bytes += Int64((try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return .init(entries: files.count, bytes: bytes, encrypted: encrypted)
    }

    private func exportProviders(encrypted: Bool) async throws -> BackupManifest.CategoryStat? {
        progress(.permanent(AppLocalized("Providers…")))
        let includeCredentials = options.includeCredentials
        let (config, database, secrets) = await MainActor.run { () -> (ProviderConfig, ProviderConfigDB?, BackupSecrets?) in
            let store = ProviderConfigStore.shared
            return (store.config, store.db, includeCredentials ? BackupSecrets.collect(instances: store.config.instances) : nil)
        }
        let configData = try BackupJSON.encode(config, pretty: true)
        try configData.write(to: dataDirectory.appendingPathComponent("provider_config.json"), options: .atomic)
        var bytes = Int64(configData.count)

        var ruleCount = 0
        if let database {
            let writer = BackupJSONLWriter(directory: dataDirectory, base: "thinking_rules")
            for id in await database.allCustomThinkingRuleIds().sorted() {
                guard let row = await database.thinkingRuleRow(id: id), let record = BackupThinkingRuleRecord(row: row) else { continue }
                try writer.write(.thinkingRule, record)
                ruleCount += 1
            }
            try writer.close()
            bytes += writer.totalBytes
        }
        if let secrets {
            let data = try BackupJSON.encode(secrets, pretty: true)
            try data.write(to: staging.appendingPathComponent(BackupCrypto.secretsMember), options: .atomic)
            bytes += Int64(data.count)
        }
        return .init(entries: config.instances.count, bytes: bytes, encrypted: encrypted,
                     thinkingRules: ruleCount > 0 ? ruleCount : nil, includesCredentials: includeCredentials)
    }

    private func exportMCP(encrypted: Bool) throws -> BackupManifest.CategoryStat? {
        progress(.permanent(AppLocalized("Connected services…")))
        let source = MCPStore.syncFileURL
        guard let data = try? Data(contentsOf: source) else { return nil }
        try data.write(to: dataDirectory.appendingPathComponent("mcp_servers.json"), options: .atomic)
        return .init(entries: Self.mcpServerCount(data), bytes: Int64(data.count), encrypted: encrypted)
    }

    /// The number of servers in a servers file; 1 when it can't be parsed (the
    /// file is still carried, and "0 servers" would read as data loss).
    static func mcpServerCount(_ data: Data) -> Int {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else { return 1 }
        return servers.count
    }

    private func exportEnvVars(encrypted: Bool) async throws -> BackupManifest.CategoryStat? {
        progress(.permanent(AppLocalized("Environment variables…")))
        let entries = await MainActor.run { EnvVarStore.shared.entries }
        guard !entries.isEmpty else { return nil }
        let records = entries.map { BackupEnvVarRecord(id: $0.id, key: $0.key, createdAt: $0.createdAt, note: $0.note) }
        let data = try BackupJSON.encode(records, pretty: true)
        try data.write(to: dataDirectory.appendingPathComponent("env_vars.json"), options: .atomic)
        return .init(entries: entries.count, bytes: Int64(data.count), encrypted: encrypted)
    }

    private func exportVoice(encrypted: Bool) async throws -> BackupManifest.CategoryStat? {
        guard let database = VoiceCorrectionDB.shared else { return nil }
        let confusions = await database.allConfusion(orderBy: "frequency", locale: nil, limit: Int(Int32.max))
        let vocabulary = await database.allVocabulary(orderBy: "frequency", limit: Int(Int32.max))
        guard !confusions.isEmpty || !vocabulary.isEmpty else { return nil }
        let writer = BackupJSONLWriter(directory: dataDirectory, base: "voice_correction")
        for row in confusions {
            try writer.write(.voiceConfusion, BackupVoiceConfusionRecord(
                id: row.id, phoneticKey: row.phoneticKey, variants: row.variants, correctedTerm: row.correctedTerm,
                locale: row.locale, frequency: row.frequency, negativeFeedbackCount: row.negativeFeedbackCount,
                confidence: row.confidence, lastSeen: row.lastSeen, source: row.source))
        }
        for row in vocabulary {
            try writer.write(.voiceVocabulary, BackupVoiceVocabularyRecord(
                id: row.id, term: row.term, phoneticKey: row.phoneticKey, locale: row.locale, posTag: row.posTag,
                frequency: row.frequency, distinctDays: row.distinctDays, backgroundRank: row.backgroundRank,
                lastSeen: row.lastSeen, source: row.source))
        }
        try writer.close()
        return .init(entries: confusions.count + vocabulary.count, bytes: writer.totalBytes, encrypted: encrypted)
    }

    // MARK: - Packaging

    private func package(stats: [BackupCategory: BackupManifest.CategoryStat], reused: Int,
                         started: Date) async throws -> BackupExportResult {
        let index = BackupIndexAppender.read(indexURL)
        let tombstones = index.filter { $0.skipReason == .size }
        let skipped = tombstones.map { (path: $0.path, size: $0.size) }
        if sessionTitles.isEmpty, stats[.chats] != nil {
            let sids = Set(skipped.compactMap { Self.sessionId(ofPath: $0.path) })
            for sid in sids { if let title = await ChatStore.shared.getSession(sid)?.title { sessionTitles[sid] = title } }
        }

        // blobs.index.jsonl, rebuilt from the file index so a resume needs no state.
        let blobIndex = BackupJSONLWriter(directory: staging, base: "blobs.index", shardCap: Int.max)
        var referenced: [String: BackupFileIndexEntry] = [:]
        for entry in index {
            guard let sha = entry.sha256, referenced[sha] == nil else { continue }
            referenced[sha] = entry
            try blobIndex.writeObject(BackupBlobIndexEntry(sha256: sha, size: entry.size, path: entry.path,
                                                           sessionId: Self.sessionId(ofPath: entry.path),
                                                           mime: BackupBlobIndexEntry.mime(forPath: entry.path)))
        }
        try blobIndex.close()
        if blobIndex.isEmpty { fm.createFile(atPath: staging.appendingPathComponent("blobs.index.jsonl").path, contents: Data()) }

        let encrypted = options.isEncrypted
        let deviceName = await MainActor.run { DeviceIdentity.displayName }
        let name = BackupPackageName.make(deviceName: deviceName, snapshotAt: snapshotAt, backupId: backupId, encrypted: encrypted)
        let packageURL = fm.temporaryDirectory.appendingPathComponent(name)
        let work = fm.temporaryDirectory.appendingPathComponent("senkobak-seal-\(backupId)", isDirectory: true)
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var keys: BackupCrypto.Keys?
        var encryption: BackupManifest.Encryption?
        if encrypted, let passphrase = options.passphrase {
            progress(.permanent(AppLocalized("Encrypting…")))
            let kdf = BackupCrypto.newKDF(iterations: options.kdfIterations)
            let derived = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: kdf)
            keys = derived
            encryption = .init(scheme: BackupCrypto.scheme, kdf: kdf, verifier: derived.verifier)
        }

        progress(.permanent(AppLocalized("Packaging…")))
        let writer = try BackupZipWriter(url: packageURL)
        var integrity: [String: String] = [:]
        for member in try stagedMembers(referencedBlobs: Set(referenced.keys)) {
            try Task.checkCancellation()
            let source = staging.appendingPathComponent(member)
            if let keys {
                let shipped = member + BackupCrypto.encryptedSuffix
                let sealed = work.appendingPathComponent(UUID().uuidString)
                try BackupCrypto.encryptFile(at: source, to: sealed, key: keys.key(forMember: member), memberPath: shipped)
                if let written = try writer.addFile(at: sealed, name: shipped) { integrity[shipped] = written.sha256 }
                try? fm.removeItem(at: sealed)
            } else if let written = try autoreleasepool(invoking: { try writer.addFile(at: source, name: member) }) {
                integrity[member] = written.sha256
            }
        }

        // rescue.json: plaintext, best effort.
        let rescueSessions = (try? Data(contentsOf: staging.appendingPathComponent(".rescue-sessions.json")))
            .flatMap { try? BackupJSON.decode([BackupRescueIndex.Session].self, from: $0) } ?? []
        let rescue = BackupRescueIndex(snapshotAt: snapshotAt, backupId: backupId,
            blobs: referenced.values.sorted { $0.path < $1.path }.map {
                .init(sha256: $0.sha256 ?? "", size: $0.size, category: $0.category.isEmpty ? "unknown" : $0.category,
                      sessionId: Self.sessionId(ofPath: $0.path), path: $0.path)
            },
            sessions: rescueSessions)
        if let data = try? BackupJSON.encode(rescue), let written = try? writer.addData(data, name: "rescue.json") {
            integrity["rescue.json"] = written.sha256
        }

        progress(.permanent(AppLocalized("Writing manifest…")))
        var manifest = BackupManifest()
        manifest.format = BackupFormat.current
        manifest.createdAt = Date()
        manifest.snapshotAt = snapshotAt
        manifest.app = await MainActor.run {
            BackupManifest.AppInfo(platform: "ios",
                  version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
                  build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
        }
        manifest.deviceName = deviceName
        manifest.backupId = backupId
        var categoryStats: [String: BackupManifest.CategoryStat] = [:]
        for (category, stat) in stats {
            var stat = stat
            stat.encrypted = encrypted
            categoryStats[category.rawValue] = stat
        }
        manifest.categories = categoryStats
        manifest.limits = .init(maxFileBytes: options.maxFileBytes, skippedFiles: skipped.count,
                                skippedBytes: skipped.reduce(0) { $0 + $1.size })
        manifest.encryption = encryption
        manifest.integrity = integrity
        if let keys {
            manifest.manifestMac = BackupCrypto.manifestMAC(try BackupManifestAuth.canonical(manifest), key: keys.mac)
        }
        let manifestData = try BackupJSON.encode(manifest, pretty: true)
        try writer.addData(manifestData, name: "manifest.json")
        if let keys {
            try writer.addData(Data(BackupCrypto.manifestMAC(manifestData, key: keys.mac).utf8), name: "manifest.mac")
        }
        try writer.addData(manifestData, name: "manifest.rescue.json")
        try writer.finish()

        let size = Int64((try? BackupZipWriter.fileSize(packageURL)) ?? 0)
        let duration = Date().timeIntervalSince(started)
        var closing = String(format: AppLocalized("Backup ready: %1$@ in %2$@"),
                             ByteCountFormatter.string(fromByteCount: size, countStyle: .file), Self.duration(duration))
        if !skipped.isEmpty { closing += " · " + String(format: AppLocalized("%lld files excluded"), Int64(skipped.count)) }
        progress(.permanent(closing))
        logger.info("[Backup] \(backupId) packaged \(name) bytes=\(size) categories=\(stats.count) reused=\(reused)")
        return BackupExportResult(packageURL: packageURL, backupId: backupId, reusedCategories: reused, totalBytes: size,
                                  categories: stats, skippedFiles: skipped.count,
                                  skippedBytes: skipped.reduce(0) { $0 + $1.size }, skipped: skipped,
                                  sessionTitles: sessionTitles, duration: duration, encrypted: encrypted)
    }

    /// Every staged file to ship, package-relative, excluding bookkeeping
    /// (`*.done`, dot-files) and blobs nothing references.
    private func stagedMembers(referencedBlobs: Set<String>) throws -> [String] {
        var members: [String] = []
        guard let walker = fm.enumerator(at: staging, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles]) else { return [] }
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            guard let relative = BackupPaths.relativePath(of: url, under: staging) else { continue }
            if relative.hasSuffix(".done") && !relative.contains("/") { continue }
            if relative.hasPrefix("blobs/") && !relative.hasPrefix("blobs.") {
                guard referencedBlobs.contains(url.lastPathComponent) else { continue }
            }
            members.append(relative)
        }
        return members.sorted()
    }

    static func sessionId(ofPath path: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "chats" else { return nil }
        return String(parts[1])
    }

    /// Coarse: under a second, whole seconds under a minute, whole minutes above.
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return AppLocalized("under a second") }
        if seconds < 60 { return String(format: AppLocalized("%lld s"), Int64(seconds)) }
        return String(format: AppLocalized("%lld min"), Int64(seconds / 60))
    }

    // MARK: - Background time

    @MainActor
    static func beginBackgroundAssertion(_ name: String) -> UIBackgroundTaskIdentifier {
        let identifier = UIApplication.shared.beginBackgroundTask(withName: name) {}
        if identifier == .invalid { logger.warning("[Backup] background time was not granted for \(name)") }
        return identifier
    }

    @MainActor
    static func endBackgroundAssertion(_ identifier: UIBackgroundTaskIdentifier) {
        if identifier != .invalid { UIApplication.shared.endBackgroundTask(identifier) }
    }
}

/// The legacy embedded manifest MAC is computed over a canonical form: compact,
/// sorted keys, slashes unescaped, without `manifest_mac` itself.
enum BackupManifestAuth {
    static func canonical(_ manifest: BackupManifest) throws -> Data {
        var copy = manifest
        copy.manifestMac = nil
        return try BackupJSON.encode(copy)
    }

    /// The same canonical form computed from the raw stored bytes, which keeps
    /// fields this build doesn't model.
    static func canonical(raw: Data) -> Data? {
        guard var object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return nil }
        object.removeValue(forKey: "manifest_mac")
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Sidecar first; the embedded MAC only when there is no sidecar. A package
    /// declaring encryption with neither is refused.
    static func verify(raw: Data, manifest: BackupManifest, sidecar: String?, keys: BackupCrypto.Keys) throws {
        if let sidecar = sidecar?.trimmingCharacters(in: .whitespacesAndNewlines), !sidecar.isEmpty {
            guard BackupCrypto.macMatches(raw, mac: sidecar, key: keys.mac) else { throw BackupError.manifestTampered }
            return
        }
        guard let embedded = manifest.manifestMac, !embedded.isEmpty else { throw BackupError.manifestTampered }
        if let canonical = canonical(raw: raw), BackupCrypto.macMatches(canonical, mac: embedded, key: keys.mac) { return }
        if let canonical = try? canonical(manifest), BackupCrypto.macMatches(canonical, mac: embedded, key: keys.mac) { return }
        throw BackupError.manifestTampered
    }
}
