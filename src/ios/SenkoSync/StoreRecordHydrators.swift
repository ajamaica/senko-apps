import CryptoKit
import Foundation

// Hydrators for records owned by the app's other stores: skills, soul, MCP
// servers, env vars, the legacy provider file and this device's record
// (icloud-sync spec §6.6–§6.8, §6.10, §6.11). The stores own the apply rules
// (session-stores spec §2.9, §3.4, §4.5); these closures add the sync-side
// guards and defaults.

@MainActor
enum StoreRecordHydrators {
    static func register(into hydrators: SyncCoreHydrators, store: ChatStore) {
        registerSkills(hydrators, store)
        registerSoul(hydrators)
        registerMCP(hydrators, store)
        registerEnvVars(hydrators, store)
        registerProviderConfig(hydrators)
        registerDevice(hydrators, store)
    }

    // MARK: - SkillV2

    /// `Library/SenkoChat/cloud-sync-v2/tmp`, where skill bundles are staged
    /// for upload.
    nonisolated static var skillStagingDirectory: URL {
        HydratorFiles.senkoChat.appendingPathComponent("cloud-sync-v2/tmp", isDirectory: true)
    }

    private static func registerSkills(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let metadata = SyncedRecordTypes.skill
        hydrators.register(
            recordType: metadata.recordType,
            builder: { id in
                guard !SkillStore.isSenkoManaged(id), HydratorIDs.isPathSafe(id) else { return nil }
                let skills = SkillStore.shared
                guard let skill = skills.skills.first(where: { $0.id == id }) else { return nil }
                let body = skills.readSkillContent(id) ?? ""
                let zip = skills.buildSkillZipData(id)
                let staged: URL? = await Task.detached(priority: .utility) {
                    guard let zip else { return nil }
                    let dir = skillStagingDirectory
                    let url = dir.appendingPathComponent("skill-v2-\(id).zip")
                    do {
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try zip.write(to: url, options: .atomic)
                        return url
                    } catch {
                        hydratorLog.warning("[iCloud] SkillV2 \(id) bundle staging failed: \(error.localizedDescription)")
                        return nil
                    }
                }.value
                let record = SyncedSkill(id: id, name: skill.name, description: skill.description, version: skill.version,
                                         importSource: skill.importSource.dbValue, isEnabled: skill.isEnabled ? 1 : 0,
                                         installedAt: skill.installedAt, updatedAt: skill.updatedAt, bodyText: body,
                                         bundleZipURL: staged)
                return metadata.buildPortable(record)
            },
            merger: { record in
                guard let id = record.required("skillId"), HydratorIDs.isPathSafe(id),
                      !SkillStore.isSenkoManaged(id) else { return }
                if await store.isRecentlyDeletedRecord(type: "Skill", id: id, remoteUpdatedAt: record.lwwClock) {
                    hydratorLog.info("[iCloud] SkillV2 \(id) refused: deleted here")
                    return
                }
                let zipData: Data?
                if let asset = record.assets["bundleAsset"] {
                    let url = asset.fileURL
                    zipData = await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
                } else {
                    zipData = nil
                }
                SkillStore.shared.importSkillFromSyncWithAsset(
                    skillId: id, content: record.string("bodyText") ?? "", zipData: zipData,
                    source: SkillImportSource.fromDB(record.string("importSource") ?? "file"),
                    isEnabled: record.bool("isEnabled") ?? true, installedAt: record.date("installedAt") ?? Date(),
                    updatedAt: record.lwwClock)
            },
            deletionApplier: { id in
                guard HydratorIDs.isPathSafe(id), !SkillStore.isSenkoManaged(id) else { return }
                SkillStore.shared.applyRemoteDeletion(id: id)
            })
    }

    // MARK: - SoulV2

    private static func registerSoul(_ hydrators: SyncCoreHydrators) {
        hydrators.register(
            recordType: SyncedRecordTypes.soul.recordType,
            builder: { id in
                guard id == SyncedSoul.singletonId else { return nil }
                let url = SoulStore.fileURL
                // The guest can write the memory folder: a SOUL.md link is never uploaded.
                guard let text = GuestFolderFile.text(at: url),
                      let mtime = HydratorFiles.mtime(url) else { return nil }
                return SyncedRecordTypes.soul.buildPortable(SyncedSoul(contentMarkdown: text, updatedAt: mtime))
            },
            merger: { record in
                guard let text = record.string("contentMarkdown") else { return }
                SoulStore.applyRemoteContent(text, remoteUpdatedAt: record.lwwClock)
            })
    }

    // MARK: - MCP servers

    private static func registerMCP(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        hydrators.register(
            recordType: SyncedRecordTypes.mcpServerItem.recordType,
            builder: { id in
                guard let entry = MCPStore.entryJsonForSync(name: id) else { return nil }
                return SyncedRecordTypes.mcpServerItem.buildPortable(
                    SyncedMCPServer(id: id, entryJson: entry.0, createdAt: entry.1, updatedAt: entry.2))
            },
            merger: { record in
                guard let name = record.required("serverName"), let entryJson = record.required("entryJson") else { return }
                await applyMCPServer(name: name, entryJson: entryJson, createdAt: record.date("createdAt") ?? Date(),
                                     updatedAt: record.lwwClock, store: store)
            },
            deletionApplier: { id in
                MCPStore.shared.applyRemoteServerDeletion(name: id)
            })

        // Legacy whole-file record: inbound only (leftover ledger rows drain
        // because the builder is nil), no deletes.
        hydrators.register(
            recordType: SyncedRecordTypes.mcpServers.recordType,
            builder: { _ in nil },
            merger: { record in
                guard let json = record.string("serversJson") else { return }
                for server in legacyMCPServers(json, recordClock: record.lwwClock) {
                    await applyMCPServer(name: server.name, entryJson: server.entryJson, createdAt: server.createdAt,
                                         updatedAt: server.updatedAt, store: store)
                }
            })
    }

    /// One server entry, through the same guards as a per-server record: a
    /// recent local delete and a pending local upload both win.
    private static func applyMCPServer(name: String, entryJson: String, createdAt: Date, updatedAt: Date,
                                       store: ChatStore) async {
        if await store.isRecentlyDeletedRecord(type: "MCPServerItem", id: name, remoteUpdatedAt: updatedAt) {
            hydratorLog.info("[iCloud] MCPServerItem \(name.prefix(32)) refused: deleted here")
            return
        }
        if await store.hasPendingUpsert(recordType: "MCPServerItem", recordId: name) {
            hydratorLog.info("[iCloud] MCPServerItem \(name.prefix(32)) skipped: local upload pending")
            return
        }
        MCPStore.shared.applyRemoteServerItem(name: name, entryJson: entryJson, remoteCreatedAt: createdAt,
                                              remoteUpdatedAt: updatedAt)
    }

    struct LegacyMCPServer: Equatable {
        let name: String
        let entryJson: String
        let createdAt: Date
        let updatedAt: Date
    }

    /// Decomposes `{"mcpServers": {name: entry}}` into per-server entries,
    /// each serialized with sorted keys. Times come from the entry's numeric
    /// `createdAt` / `updatedAt` (Unix seconds), else the record clock.
    nonisolated static func legacyMCPServers(_ json: String, recordClock: Date) -> [LegacyMCPServer] {
        guard let root = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else { return [] }
        func time(_ value: Any?) -> Date? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite else { return nil }
            return Date(timeIntervalSince1970: number.doubleValue)
        }
        return servers.keys.sorted().compactMap { name in
            guard !name.isEmpty, let entry = servers[name] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return nil }
            return LegacyMCPServer(name: name, entryJson: String(decoding: data, as: UTF8.self),
                                   createdAt: time(entry["createdAt"]) ?? recordClock,
                                   updatedAt: time(entry["updatedAt"]) ?? recordClock)
        }
    }

    // MARK: - Env vars

    private static func registerEnvVars(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        hydrators.register(
            recordType: SyncedRecordTypes.envVarItem.recordType,
            builder: { id in
                guard let entry = EnvVarStore.shared.entry(id: id) else { return nil }
                let value = EnvVarStore.loadValueSync(forKey: entry.key) ?? ""
                // `updatedAt` is the build time: the store keeps no per-entry
                // clock, receivers rely on the pending-upload guard (R17).
                let record = SyncedEnvVar(id: id, key: entry.key, valueB64: Data(value.utf8).base64EncodedString(),
                                          note: entry.note, createdAt: entry.createdAt, updatedAt: Date())
                return SyncedRecordTypes.envVarItem.buildPortable(record)
            },
            merger: { record in
                guard let item = inboundEnvVar(record) else { return }
                if await store.isRecentlyDeletedRecord(type: "EnvVarItem", id: item.id, remoteUpdatedAt: item.updatedAt) {
                    hydratorLog.info("[iCloud] EnvVarItem \(item.id.prefix(8)) refused: deleted here")
                    return
                }
                if await store.hasPendingUpsert(recordType: "EnvVarItem", recordId: item.id) {
                    hydratorLog.info("[iCloud] EnvVarItem \(item.id.prefix(8)) skipped: local upload pending")
                    return
                }
                EnvVarStore.shared.applyRemoteItem(id: item.id, key: item.key, value: item.value, note: item.note,
                                                   createdAt: item.createdAt, updatedAt: item.updatedAt)
            },
            deletionApplier: { id in
                EnvVarStore.shared.applyRemoteDeletion(id: id)
            })

        // Legacy whole-file record: inbound only.
        hydrators.register(
            recordType: SyncedRecordTypes.envVars.recordType,
            builder: { _ in nil },
            merger: { record in
                guard let json = record.string("envVarsJson") else { return }
                ProviderConfigSyncMerge.mergeEnvVars(remoteJson: json)
                if let secrets = record.string("envSecretsJson"), !secrets.isEmpty {
                    ProviderConfigSyncMerge.importEnvVarSecrets(secretsJson: secrets)
                }
            })
    }

    struct InboundEnvVar: Equatable {
        let id: String
        let key: String
        let value: String
        let note: String
        let createdAt: Date
        let updatedAt: Date
    }

    /// The env var an `EnvVarItem` carries; nil without `entryId` and `key`,
    /// or with a key the store would never accept. An undecodable value reads
    /// as empty (the store then keeps its local value).
    static func inboundEnvVar(_ record: PortableRecord, now: Date = Date()) -> InboundEnvVar? {
        guard let id = record.required("entryId"), let key = record.required("key"),
              key.wholeMatch(of: EnvVarStore.keyRegex) != nil else { return nil }
        let value = record.string("valueB64").flatMap { Data(base64Encoded: $0) }
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return InboundEnvVar(id: id, key: key, value: value, note: record.string("note") ?? "",
                             createdAt: record.date("createdAt") ?? now, updatedAt: record.lwwClock)
    }

    // MARK: - ProviderConfigV2 (legacy whole file, still dual-written)

    nonisolated static var providerConfigFileURL: URL {
        HydratorFiles.senkoChat.appendingPathComponent("provider-config.json")
    }

    private static func registerProviderConfig(_ hydrators: SyncCoreHydrators) {
        hydrators.register(
            recordType: SyncedRecordTypes.providerConfig.recordType,
            builder: { id in
                guard id == SyncedProviderConfig.singletonId,
                      let data = try? Data(contentsOf: providerConfigFileURL),
                      let json = String(data: data, encoding: .utf8) else { return nil }
                // Lets the merger recognise this upload when it echoes back.
                ProviderConfigSyncMerge.lastUploadedProviderConfigHash =
                    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                let record = SyncedProviderConfig(
                    configJson: json, secretsJsonBase64: ProviderConfigSyncMerge.exportProviderSecrets(configJson: json),
                    updatedAt: Date())
                return SyncedRecordTypes.providerConfig.buildPortable(record)
            },
            merger: { record in
                // With provider v3 on (the default) the per-record types are
                // authoritative and the whole file is ignored.
                guard !ProviderV3Bootstrap.isEnabled else { return }
                guard let json = record.string("configJson") else { return }
                let outcome = await ProviderConfigSyncMerge.mergeProviderConfig(remoteJson: json)
                hydratorLog.info("[iCloud] ProviderConfigV2 merge: \(String(describing: outcome))")
                if let secrets = record.string("secretsJson"), !secrets.isEmpty {
                    ProviderConfigSyncMerge.importProviderSecrets(secretsJson: secrets)
                }
            })
    }

    // MARK: - SyncDeviceV2

    private static func registerDevice(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        hydrators.register(
            recordType: SyncedRecordTypes.syncDevice.recordType,
            builder: { id in
                // Only this device's own record is ever built.
                guard id == DeviceIdentity.deviceId else { return nil }
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                let record = SyncedDevice(id: id, deviceName: UploadPolicy.customDeviceName ?? DeviceIdentity.deviceName,
                                          lastSeen: Date(), osVersion: DeviceIdentity.osVersion,
                                          uploadTypes: UploadPolicy.currentUploadTypesString(),
                                          appVersion: build.flatMap { Int($0) } ?? 0)
                return SyncedRecordTypes.syncDevice.buildPortable(record)
            },
            merger: { record in
                guard let device = inboundDevice(record) else { return }
                await store.upsertSyncDevice(device)
            })
    }

    nonisolated static func inboundDevice(_ record: PortableRecord, now: Date = Date()) -> SyncDevice? {
        guard let id = record.required("deviceId") else { return nil }
        let types = (record.string("uploadTypes") ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        return SyncDevice(id: id, deviceName: record.string("deviceName") ?? "Unknown",
                          zoneName: ICloudSharedZoneTransport.devicesZoneName, lastSeen: record.date("lastSeen") ?? now,
                          osVersion: record.string("osVersion") ?? "", uploadTypes: types)
    }
}
