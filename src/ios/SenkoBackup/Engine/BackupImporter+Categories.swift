import Foundation

private let logger = AppLogger(category: "Backup")

/// Per-category merge rules. None of them delete local data.
extension BackupImporter {
    // MARK: - Snapshots

    /// The rollback copy each category takes before it runs. Chats, skills,
    /// env vars and voice corrections rely on their merges being idempotent.
    func takeSnapshot(_ category: BackupCategory, journal: BackupRestoreJournal) async throws -> URL? {
        switch category {
        case .sharedFiles: return try journal.snapshotDirectory(AIChatViewModel.senkoSharedPersistentDir, category: category)
        case .memory: return try journal.snapshotDirectory(AIChatViewModel.senkoMemoryPersistentDir, category: category)
        case .mcpServers:
            return try journal.snapshotDirectory(MCPStore.syncFileURL.deletingLastPathComponent(), category: category)
        case .providers: return try journal.snapshotFile(ProviderConfigStore.configFileURLForBackup, category: category)
        case .chats, .skills, .environmentVariables, .voiceCorrections: return nil
        }
    }

    func restore(_ category: BackupCategory, into report: inout BackupCategoryReport) async throws {
        switch category {
        case .chats: try await restoreChats(&report)
        case .sharedFiles:
            let root = AIChatViewModel.senkoSharedPersistentDir
            apply(files(category, root: root) { Self.relative($0, under: "shared").map { root.appendingPathComponent($0) } },
                  to: &report)
        case .skills: try await restoreSkills(&report)
        case .memory: try await restoreMemory(&report)
        case .providers: try await restoreProviders(&report)
        case .environmentVariables: try await restoreEnvVars(&report)
        case .mcpServers: try await restoreMCP(&report)
        case .voiceCorrections: try await restoreVoice(&report)
        }
    }

    // MARK: - Files

    func files(_ category: BackupCategory, root: URL, destination: (String) -> URL?) -> BackupRestoreFiles.Result {
        BackupRestoreFiles.restore(packageRoot: self.root, entries: fileIndex, category: category, root: root,
                                   destination: destination)
    }

    func apply(_ result: BackupRestoreFiles.Result, to report: inout BackupCategoryReport) {
        report.filesWritten += result.written
        report.bytesWritten += result.bytes
        report.missingBlobs += result.missingBlobs
        if result.rejectedPaths > 0 { logger.warning("[Restore] rejected \(result.rejectedPaths) unsafe paths") }
    }

    /// `rest` of `<prefix>/<rest>`, or nil for another prefix.
    static func relative(_ path: String, under prefix: String) -> String? {
        guard path.hasPrefix(prefix + "/") else { return nil }
        let rest = String(path.dropFirst(prefix.count + 1))
        return rest.isEmpty ? nil : rest
    }

    // MARK: - Chats

    /// Decodes each envelope of a stream. Lines, or payloads, that don't decode
    /// count as unreadable.
    func records<T>(_ base: String, _ decode: (BackupRawEnvelope) -> T?) throws -> (items: [T], unreadable: Int) {
        var items: [T] = []
        var bad = 0
        let badLines = try BackupJSONLReader.envelopes(directory: dataDirectory, base: base) { envelope in
            if let item = decode(envelope) { items.append(item) } else { bad += 1 }
        }
        return (items, bad + badLines)
    }

    private func restoreChats(_ report: inout BackupCategoryReport) async throws {
        let store = ChatStore.shared
        var result = report

        let folders = try records("folders") { try? BackupFolderCoding.decode($0) }
        result.unreadable += folders.unreadable
        for folder in folders.items { await store.applyRemoteFolder(folder) }

        var blocked = Set<String>()
        var restored = Set<String>()
        let sessions = try records("sessions") { try? $0.payload(BackupSessionRecord.self) }
        result.unreadable += sessions.unreadable
        for record in sessions.items {
            try Task.checkCancellation()
            let id = record.session.id
            if store.isSessionRunning(id) {
                blocked.insert(id)
                result.skipped += 1
                continue
            }
            await store.clearRestoreTombstone(sessionId: id)
            switch await store.restoreSession(record.session, memoryEnabled: record.memoryEnabled, modelBinding: record.modelBinding) {
            case .inserted: result.imported += 1; restored.insert(id)
            case .updated: result.updated += 1; restored.insert(id)
            case .skippedLocalNewer: result.skipped += 1; restored.insert(id)
            case .skippedNoParent: result.skipped += 1
            case .skippedSessionRunning: result.skipped += 1; blocked.insert(id)
            }
        }

        // Messages are read shard by shard and written in batches, so memory
        // stays bounded on large packages.
        for shard in BackupJSONLReader.shardURLs(directory: dataDirectory, base: "messages") {
            var batch: [BackupMessageRecord] = []
            var lines: [Data] = []
            try BackupJSONLReader.forEachLine(in: shard) { lines.append($0) }
            let decoder = JSONDecoder()
            for (position, line) in lines.enumerated() {
                if let envelope = try? decoder.decode(BackupRawEnvelope.self, from: line),
                   let message = try? envelope.payload(BackupMessageRecord.self) {
                    batch.append(message)
                } else {
                    result.unreadable += 1
                }
                guard batch.count >= 500 || position == lines.count - 1 else { continue }
                try Task.checkCancellation()
                for message in batch {
                    if blocked.contains(message.sessionId) || store.isSessionRunning(message.sessionId) {
                        blocked.insert(message.sessionId)
                        result.skipped += 1
                        continue
                    }
                    guard let parts = try? JSONEncoder().encode(message.parts),
                          let partsJson = String(data: parts, encoding: .utf8) else {
                        result.unreadable += 1
                        continue
                    }
                    let usage = message.tokenUsage.flatMap { try? JSONEncoder().encode($0) }
                        .flatMap { String(data: $0, encoding: .utf8) }
                    // updated_at = createdAt: a local row at least that new is kept,
                    // which makes a second restore of the same package a no-op.
                    let outcome = await store.restoreMessage(
                        id: message.id, sessionId: message.sessionId, role: message.role, partsJson: partsJson,
                        createdAt: message.createdAt, tokenUsageJson: usage, sortOrder: message.sortOrder,
                        reasoningContent: message.reasoningContent, streamInterruptCount: message.streamInterruptCount,
                        updatedAt: message.createdAt, modelId: message.modelId, modelDisplayName: message.modelDisplayName,
                        providerType: message.providerType, providerInstanceId: message.providerInstanceId)
                    Self.count(outcome, into: &result)
                }
                batch.removeAll(keepingCapacity: true)
            }
        }

        let markers = try records("compact_markers") { try? BackupCompactMarkerCoding.decode($0) }
        result.unreadable += markers.unreadable
        for marker in markers.items {
            if blocked.contains(marker.sessionId) || store.isSessionRunning(marker.sessionId) {
                result.skipped += 1
                continue
            }
            switch await store.restoreCompactMarker(marker) {
            case .inserted: result.imported += 1
            default: result.skipped += 1
            }
        }

        let base = AIChatViewModel.senkoPersistentBase
        let skip = blocked
        let fileResult = files(.chats, root: base) { path in
            guard let rest = Self.relative(path, under: "chats"),
                  let sid = rest.split(separator: "/").first.map(String.init),
                  !skip.contains(sid), !store.isSessionRunning(sid) else { return nil }
            return base.appendingPathComponent(rest)
        }
        apply(fileResult, to: &result)
        // Re-upload restored sessions under this device's own identity.
        for id in restored.sorted() {
            await store.markDirty(recordType: "Session", recordId: id)
        }
        report = result
    }

    static func count(_ outcome: ChatStore.RestoreOutcome, into report: inout BackupCategoryReport) {
        switch outcome {
        case .inserted: report.imported += 1
        case .updated: report.updated += 1
        case .skippedLocalNewer, .skippedNoParent, .skippedSessionRunning: report.skipped += 1
        }
    }

    // MARK: - Skills

    private func restoreSkills(_ report: inout BackupCategoryReport) async throws {
        let decoded = try records("skills") { try? $0.payload(BackupSkillRecord.self) }
        report.unreadable += decoded.unreadable
        let skillRecords = decoded.items
        let (imported, skipped, skillsRoot) = await MainActor.run { () -> (Int, Int, URL) in
            var imported = 0, skipped = 0
            for record in skillRecords {
                let applied = SkillStore.shared.importSkillFromSync(
                    skillId: record.id, content: record.skillMarkdown,
                    source: record.sourceURL.map { .url($0) } ?? .file,
                    isEnabled: record.isEnabled, installedAt: record.installedAt, updatedAt: record.updatedAt)
                if applied { imported += 1 } else { skipped += 1 }
            }
            return (imported, skipped, AIChatViewModel.senkoSkillsPersistentDir)
        }
        report.imported += imported
        report.skipped += skipped
        apply(files(.skills, root: skillsRoot) { Self.relative($0, under: "skills").map { skillsRoot.appendingPathComponent($0) } },
              to: &report)
        await MainActor.run { SkillStore.shared.reload() }
    }

    // MARK: - Memory

    private func restoreMemory(_ report: inout BackupCategoryReport) async throws {
        let outcome = try Self.mergeMemory(from: dataDirectory.appendingPathComponent("memory", isDirectory: true),
                                           into: AIChatViewModel.senkoMemoryPersistentDir)
        report.imported += outcome.imported
        report.skipped += outcome.skipped
        report.unreadable += outcome.unreadable
        await MainActor.run { SoulStore.refreshCache() }
    }

    /// Each package `.md` replaces the local file unless they are byte-identical;
    /// the package wins regardless of dates. Local files not in the package stay.
    static func mergeMemory(from source: URL, into live: URL) throws -> (imported: Int, skipped: Int, unreadable: Int) {
        let fm = FileManager.default
        try fm.createDirectory(at: live, withIntermediateDirectories: true)
        var imported = 0, skipped = 0, unreadable = 0
        let files = ((try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            let target = live.appendingPathComponent(file.lastPathComponent)
            if let incoming = try? Data(contentsOf: file), let existing = try? Data(contentsOf: target), incoming == existing {
                skipped += 1
                continue
            }
            do {
                try BackupRestoreFiles.write(file, to: target, root: live)
                imported += 1
            } catch {
                unreadable += 1
            }
        }
        return (imported, skipped, unreadable)
    }

    // MARK: - Providers

    private func restoreProviders(_ report: inout BackupCategoryReport) async throws {
        guard let configURL = member("data/provider_config.json"),
              let data = try? Data(contentsOf: configURL),
              var incoming = try? BackupJSON.decode(ProviderConfig.self, from: data) else {
            report.unreadable += 1
            return
        }
        let (before, localGroups) = await MainActor.run {
            (ProviderConfigStore.shared.config.instances.count, ProviderConfigStore.shared.config.modelGroups)
        }
        incoming.modelGroups = Self.disambiguatedGroups(incoming.modelGroups, local: localGroups)
        // Union by id; never a replacement of the local config.
        await ProviderConfigSyncMerge.mergeProviderConfigForRestore(incoming)
        let after = await MainActor.run { ProviderConfigStore.shared.config.instances.count }
        let added = max(0, after - before)
        report.imported += added
        report.skipped += max(0, incoming.instances.count - added)

        // Thinking rules ride with providers and apply after the instances.
        let decodedRules = try records("thinking_rules") { try? $0.payload(BackupThinkingRuleRecord.self) }
        report.unreadable += decodedRules.unreadable
        let rules = decodedRules.items
        if !rules.isEmpty, let database = await MainActor.run(body: { ProviderConfigStore.shared.db }) {
            for rule in rules {
                let applied = await database.upsertThinkingRuleFromInbound(
                    id: rule.id, instanceId: rule.instanceId, sortOrder: rule.sortOrder, scopeKind: rule.scopeKind,
                    scopePattern: rule.scopePattern, wireFormatJson: rule.wireFormatJson, echoField: rule.echoField,
                    echoTiming: rule.echoTiming, label: rule.label,
                    createdAt: rule.createdAt.timeIntervalSince1970, updatedAt: rule.updatedAt.timeIntervalSince1970)
                if applied { report.imported += 1 } else { report.skipped += 1 }
            }
            await ProviderConfigStore.shared.reloadThinkingRuleCache()
        }

        if let secretsURL = member(BackupCrypto.secretsMember) {
            if let secretsData = try? Data(contentsOf: secretsURL), let secrets = try? BackupJSON.decode(BackupSecrets.self, from: secretsData) {
                let counts = await MainActor.run { secrets.restore() }
                report.credentialsRestored = counts.providersRestored
                report.credentialsKept = counts.kept
            } else {
                logger.error("[Restore] secrets.json is unreadable; credentials were not restored")
            }
        }
    }

    /// Incoming groups new to this device whose names clash with a local group
    /// become "<name> (from backup)", then "… 2", "… 3" until unique.
    static func disambiguatedGroups(_ incoming: [ModelGroup], local: [ModelGroup]) -> [ModelGroup] {
        let localIds = Set(local.map(\.id))
        var taken = Set(local.map(\.name))
        var result: [ModelGroup] = []
        for var group in incoming {
            if !localIds.contains(group.id), taken.contains(group.name) {
                let base = String(format: AppLocalized("%@ (from backup)"), group.name)
                var candidate = base
                var suffix = 2
                while taken.contains(candidate) {
                    candidate = "\(base) \(suffix)"
                    suffix += 1
                }
                group.name = candidate
            }
            taken.insert(group.name)
            result.append(group)
        }
        return result
    }

    // MARK: - Environment variables

    private func restoreEnvVars(_ report: inout BackupCategoryReport) async throws {
        guard let url = member("data/env_vars.json"), let data = try? Data(contentsOf: url) else { return }
        guard let values = try? BackupJSON.decode([BackupJSONValue].self, from: data) else {
            report.unreadable += 1
            return
        }
        var records: [BackupEnvVarRecord] = []
        for value in values {
            if let encoded = try? JSONEncoder().encode(value), let record = try? BackupJSON.decode(BackupEnvVarRecord.self, from: encoded) {
                records.append(record)
            } else {
                report.unreadable += 1
            }
        }
        let incoming = records
        let notRestorable = Self.envVarsNotRestored(incoming)
        if !notRestorable.isEmpty {
            // Names only by count: the variables themselves never go to the log.
            logger.info("[Restore] \(notRestorable.count) environment variable(s) not restored: not secret-shaped or reserved")
        }
        let outcome = await MainActor.run { () -> (Int, Int, [String]) in
            let store = EnvVarStore.shared
            let plan = Self.envVarsToAdd(incoming, existingKeys: Set(store.entries.map(\.key)))
            var imported = 0
            var failed: [String] = []
            for record in plan.add {
                let before = store.entries.count
                store.add(key: record.key, value: EnvVarStore.loadValueSync(forKey: record.key) ?? "", note: record.note)
                if store.entries.count > before { imported += 1 } else { failed.append(record.key) }
            }
            return (imported, plan.skipped + plan.add.count - imported, failed)
        }
        report.imported += outcome.0
        report.skipped += outcome.1
        // Shown by name on the finished screen (the summary never holds a value).
        report.notRestoredNames = Array(Set(notRestorable + outcome.2)).sorted()
    }

    /// The names of a backup's variables that do not come back on their own
    /// (`isRestorableEnvName`), as the store would key them; empty names are left out.
    nonisolated static func envVarsNotRestored(_ incoming: [BackupEnvVarRecord]) -> [String] {
        let names = incoming.map { $0.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        return Array(Set(names.filter { !$0.isEmpty && !isRestorableEnvName($0) })).sorted()
    }

    /// Only keys missing locally are added (normalised the way the store keys
    /// them); an existing key is left exactly as it is, so a second restore of
    /// the same package changes nothing.
    /// Names a backup never sets: the ones the runtime gives every guest process
    /// (`RustRuntimeKernel.defaultEnvironment`, which a user variable would
    /// override) and the ones that change how a shell or a program loads and runs
    /// (`PATH`, `ENV`, `LD_*`, `PYTHON*` and the like). The user can still add any
    /// of them by hand in Settings.
    /// Whether a backup's variable comes back on its own: only a secret-shaped
    /// ASCII name (a `_KEY`, `_TOKEN`, `_SECRET`, `_PASSWORD` or `_PAT` segment
    /// after the first, as in `OPENAI_API_KEY`) that does not end as a command,
    /// file, folder or address (`_URL`, `_PATH`, `_FILE`, `_CMD`…), is not a
    /// `GIT_CONFIG_` setting and is not reserved. Any other
    /// name can change what programs run or where their traffic goes
    /// (`OPENAI_BASE_URL`, `HTTPS_PROXY`, `NPM_CONFIG_REGISTRY`…), and the
    /// reserved set wins over the shape (`PYTHONANYWHERE_API_TOKEN` stays out).
    nonisolated static func isRestorableEnvName(_ name: String) -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard key.range(of: "^[A-Z_][A-Z0-9_]*$", options: .regularExpression) != nil, !isReservedEnvName(key) else { return false }
        let segments = key.split(separator: "_", omittingEmptySubsequences: false)
        // A name that ends as a command, a file, a folder or an address holds that,
        // not a secret (`RESTIC_PASSWORD_COMMAND`, `HF_TOKEN_PATH`), and git settings
        // (`GIT_CONFIG_KEY_0`) configure what git runs.
        let notSecrets: Set<Substring> = ["URL", "URI", "PATH", "FILE", "DIR", "CMD", "COMMAND", "HELPER", "PROVIDER", "HOST",
                                          "ENDPOINT", "ADDR", "ADDRESS", "SERVER", "PROXY", "PROGRAM", "EXEC", "SOCK", "SOCKET"]
        guard !key.hasPrefix("GIT_CONFIG_"), let last = segments.last, !notSecrets.contains(last) else { return false }
        let secrets: Set<Substring> = ["KEY", "TOKEN", "SECRET", "PASSWORD", "PAT"]
        return segments.dropFirst().contains { secrets.contains($0) }
    }

    nonisolated static func isReservedEnvName(_ name: String) -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if RustRuntimeKernel.defaultEnvironment.keys.contains(key) { return true }
        let exact: Set<String> = ["PATH", "ENV", "BASH_ENV", "HOME", "SHELL", "IFS", "PROMPT_COMMAND", "NODE_OPTIONS",
                                  "NODE_PATH", "PERL5OPT", "PERL5LIB", "PERLLIB", "RUBYOPT", "RUBYLIB", "GEM_PATH",
                                  "TMPDIR", "TERMINFO", "GIT_SSH_COMMAND", "SSH_ASKPASS"]
        if exact.contains(key) { return true }
        if ["LD_", "DYLD_", "PYTHON"].contains(where: key.hasPrefix) { return true }
        // PS1…PS4, not names that merely start with PS.
        return key.count == 3 && key.hasPrefix("PS") && key.last?.isNumber == true
    }

    static func envVarsToAdd(_ incoming: [BackupEnvVarRecord], existingKeys: Set<String>) -> (add: [BackupEnvVarRecord], skipped: Int) {
        var seen = existingKeys
        var add: [BackupEnvVarRecord] = []
        var skipped = 0
        for var record in incoming {
            record.key = record.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if record.key.isEmpty || seen.contains(record.key) || !isRestorableEnvName(record.key) {
                skipped += 1
                continue
            }
            seen.insert(record.key)
            add.append(record)
        }
        return (add, skipped)
    }

    // MARK: - MCP

    private func restoreMCP(_ report: inout BackupCategoryReport) async throws {
        guard let url = member("data/mcp_servers.json") else { return }
        let data = try Data(contentsOf: url)
        let result = try await MainActor.run { try MCPStore.shared.mergeBackupServers(data) }
        report.imported += result.imported
        report.updated += result.updated
        report.skipped += result.skipped + result.refused
        report.unreadable += result.unreadable
        // Every entry that came in waits for the user's review in Settings.
        report.waitingForReview += result.imported + result.updated
        report.notRestoredNames = result.refusedNames
        if result.refused > 0 {
            logger.info("[Restore] \(result.refused) connected service(s) not restored: they could not be reviewed")
        }
    }

    // MARK: - Voice corrections (legacy)

    private func restoreVoice(_ report: inout BackupCategoryReport) async throws {
        guard let database = VoiceCorrectionDB.shared else {
            report.failed = AppLocalized("Voice corrections are unavailable on this device.")
            return
        }
        enum Row { case confusion(BackupVoiceConfusionRecord), vocabulary(BackupVoiceVocabularyRecord) }
        let decoded = try records("voice_correction") { envelope -> Row? in
            switch envelope.t.flatMap(BackupRecordType.init(rawValue:)) {
            case .voiceConfusion: return (try? envelope.payload(BackupVoiceConfusionRecord.self)).map(Row.confusion)
            case .voiceVocabulary: return (try? envelope.payload(BackupVoiceVocabularyRecord.self)).map(Row.vocabulary)
            default:
                // Untagged lines from old writers: decide by shape.
                if let record = try? envelope.payload(BackupVoiceConfusionRecord.self) { return .confusion(record) }
                return (try? envelope.payload(BackupVoiceVocabularyRecord.self)).map(Row.vocabulary)
            }
        }
        report.unreadable += decoded.unreadable
        let confusions = decoded.items.compactMap { if case .confusion(let r) = $0 { return r } else { return nil } }
        let vocabulary = decoded.items.compactMap { if case .vocabulary(let r) = $0 { return r } else { return nil } }
        for record in confusions where !record.correctedTerm.isEmpty {
            await database.upsertConfusion(phoneticKey: record.phoneticKey,
                                           originalVariant: record.variants.first ?? record.correctedTerm,
                                           correctedTerm: record.correctedTerm, locale: record.locale,
                                           contextSample: nil, asrProvider: "restore", source: record.source)
            report.imported += 1
        }
        for record in vocabulary where !record.term.isEmpty {
            await database.upsertVocabulary(term: record.term, phoneticKey: record.phoneticKey, locale: record.locale,
                                            posTag: record.posTag, backgroundRank: record.backgroundRank,
                                            occurrences: max(record.frequency, 1),
                                            day: VoiceCorrectionDB.dayKey(from: record.lastSeen))
            report.imported += 1
        }
    }
}
