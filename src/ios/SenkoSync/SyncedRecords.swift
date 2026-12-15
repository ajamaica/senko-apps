import Foundation

// Typed outbound records, one per record type the app builds
// (icloud-sync spec §3.4). Each value knows its record id and maps its
// properties onto the declared CloudKit keys; `SyncableTypeMetadata
// .buildPortable(_:)` turns it into a `PortableRecord`.
//
// Optional properties that are nil are emitted as an explicit `.null`, never
// left out: the transport writes onto the cached server copy and only touches
// keys present on the portable record, so a missing key would leave a stale
// server value in place (an unpin or a cleared folder would not propagate).
// `.null` removes the key, which is what older builds also see.

/// A typed record the hydrators build.
protocol SyncedRecord {
    static var metadata: SyncableTypeMetadata { get }
    /// What follows `<type>:` in the record name.
    var recordId: String { get }
    /// Declared fields, keyed by CloudKit key.
    var portableFields: [String: PortableFieldValue] { get }
    /// Asset fields, keyed by CloudKit key.
    var portableAssets: [String: PortableAsset] { get }
}

extension SyncedRecord {
    var portableAssets: [String: PortableAsset] { [:] }
}

extension SyncableTypeMetadata {
    /// Builds the portable record for `value`. The record type and versions
    /// come from this metadata; the LWW clock is the LWW date field when set,
    /// otherwise the build time.
    func buildPortable<T: SyncedRecord>(_ value: T, now: Date = Date()) -> PortableRecord {
        buildPortable(id: value.recordId, fields: value.portableFields, assets: value.portableAssets, now: now)
    }
}

// MARK: - Value helpers

private func opt(_ s: String?) -> PortableFieldValue { s.map(PortableFieldValue.string) ?? .null }
private func opt(_ i: Int?) -> PortableFieldValue { i.map(PortableFieldValue.int) ?? .null }
private func opt(_ d: Date?) -> PortableFieldValue { d.map(PortableFieldValue.date) ?? .null }
private func flag(_ b: Bool) -> Int { b ? 1 : 0 }

/// Size of the file at `url`, or nil when it can't be read. Sizes that don't
/// fit an `Int` are treated as unreadable rather than trapping.
private func fileSize(_ url: URL) -> Int? {
    guard let n = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return nil }
    return Int(exactly: n.uint64Value)
}

// MARK: - Chat

struct SyncedSession: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.session }

    var sessionId: String
    var title: String?
    var category: String?
    var modelId: String
    var createdAt: Date
    var updatedAt: Date
    var memoryEnabled: Bool
    var modelBinding: String?
    var pinnedAt: Date?
    var folderId: String?
    var documentRef: String?

    static func from(_ session: ChatSession, memoryEnabled: Bool, modelBinding: String?) -> SyncedSession {
        SyncedSession(sessionId: session.id, title: session.title, category: session.category,
                      modelId: session.modelId, createdAt: session.createdAt, updatedAt: session.updatedAt,
                      memoryEnabled: memoryEnabled, modelBinding: modelBinding, pinnedAt: session.pinnedAt,
                      folderId: session.folderId, documentRef: session.documentRef?.json)
    }

    var recordId: String { sessionId }
    var portableFields: [String: PortableFieldValue] {
        ["sessionId": .string(sessionId), "title": opt(title), "category": opt(category), "modelId": .string(modelId),
         "createdAt": .date(createdAt), "updatedAt": .date(updatedAt), "memoryEnabled": .int(flag(memoryEnabled)),
         "modelBinding": opt(modelBinding), "pinnedAt": opt(pinnedAt), "folderId": opt(folderId),
         "documentRef": opt(documentRef)]
    }
}

struct SyncedMessage: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.message }

    var messageId: String
    var sessionId: String
    var role: String
    var partsJson: String
    var tokenUsageJson: String?
    var reasoningContent: String?
    var streamInterruptCount: Int
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var modelId: String?
    var modelDisplayName: String?
    var providerType: String?
    var providerInstanceId: String?

    /// `updatedAt` is the row's update time (callers pass `created_at` for
    /// rows that predate the column). Parts and token usage use the same
    /// default `JSONEncoder` as the `messages` table, so peers store the bytes
    /// they receive.
    static func from(_ message: RawMessage, updatedAt: Date) -> SyncedMessage {
        let encoder = JSONEncoder()
        let parts = (try? encoder.encode(message.parts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let usage = message.tokenUsage.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        return SyncedMessage(messageId: message.id, sessionId: message.sessionId, role: message.role.rawValue,
                             partsJson: parts, tokenUsageJson: usage, reasoningContent: message.reasoningContent,
                             streamInterruptCount: message.streamInterruptCount, sortOrder: message.sortOrder,
                             createdAt: message.createdAt, updatedAt: updatedAt, modelId: message.modelId,
                             modelDisplayName: message.modelDisplayName, providerType: message.providerType,
                             providerInstanceId: message.providerInstanceId)
    }

    var recordId: String { messageId }
    var portableFields: [String: PortableFieldValue] {
        ["messageId": .string(messageId), "sessionId": .string(sessionId), "role": .string(role),
         "partsJson": .string(partsJson), "tokenUsageJson": opt(tokenUsageJson),
         "reasoningContent": opt(reasoningContent), "streamInterruptCount": .int(streamInterruptCount),
         "sortOrder": .int(sortOrder), "createdAt": .date(createdAt), "updatedAt": .date(updatedAt),
         "modelId": opt(modelId), "modelDisplayName": opt(modelDisplayName), "providerType": opt(providerType),
         "providerInstanceId": opt(providerInstanceId)]
    }
}

struct SyncedCompactMarker: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.compactMarker }

    var marker: CompactMarker

    static func from(_ marker: CompactMarker) -> SyncedCompactMarker { SyncedCompactMarker(marker: marker) }

    var recordId: String { marker.id }
    var portableFields: [String: PortableFieldValue] {
        ["markerId": .string(marker.id), "sessionId": .string(marker.sessionId), "summary": .string(marker.summary),
         "firstKeptSortOrder": .int(marker.firstKeptSortOrder), "compactedCount": .int(marker.compactedCount),
         "createdAt": .date(marker.createdAt), "uiBoundarySortOrder": opt(marker.uiBoundarySortOrder),
         "boundaryMessageId": opt(marker.boundaryMessageId), "firstKeptMessageId": opt(marker.firstKeptMessageId),
         "lastCompactedMessageId": opt(marker.lastCompactedMessageId), "markerVersion": .int(marker.version)]
    }
}

struct SyncedFolder: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.folder }

    var folder: ChatFolder

    static func from(_ folder: ChatFolder) -> SyncedFolder { SyncedFolder(folder: folder) }

    var recordId: String { folder.id }
    var portableFields: [String: PortableFieldValue] {
        ["folderId": .string(folder.id), "name": .string(folder.name), "icon": opt(folder.icon),
         "color": opt(folder.color), "origin": .string(folder.origin), "sortIndex": .int(folder.sortIndex),
         "pinnedAt": opt(folder.pinnedAt), "desc": opt(folder.desc), "createdAt": .date(folder.createdAt),
         "updatedAt": .date(folder.updatedAt)]
    }
}

struct SyncedSessionFile: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.sessionFile }

    var sessionId: String
    var relativePath: String
    var fileSize: Int
    var mimeType: String?
    var updatedAt: Date
    var fileURL: URL

    var recordId: String { "\(sessionId):\(relativePath)" }
    var portableFields: [String: PortableFieldValue] {
        ["sessionId": .string(sessionId), "relativePath": .string(relativePath), "fileSize": .int(fileSize),
         "mimeType": opt(mimeType), "updatedAt": .date(updatedAt)]
    }
    var portableAssets: [String: PortableAsset] {
        ["asset": PortableAsset(key: "asset", fileURL: fileURL, size: fileSize, mimeType: mimeType)]
    }

    /// MIME type by extension, case-insensitive; nil when unmapped.
    static func mimeType(forPath path: String) -> String? {
        switch (path as NSString).pathExtension.lowercased() {
        case "txt", "md": return "text/plain"
        case "json": return "application/json"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "pdf": return "application/pdf"
        default: return nil
        }
    }
}

struct SyncedSkill: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.skill }
    static let bundleMimeType = "application/zip"

    var id: String
    var name: String
    var description: String
    var version: String
    var importSource: String
    var isEnabled: Int
    var installedAt: Date
    var updatedAt: Date
    var bodyText: String?
    var bundleZipURL: URL?

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["skillId": .string(id), "name": .string(name), "description": .string(description),
         "version": .string(version), "importSource": .string(importSource), "isEnabled": .int(isEnabled),
         "installedAt": .date(installedAt), "updatedAt": .date(updatedAt), "bodyText": opt(bodyText)]
    }
    /// The bundle travels only when its ZIP exists and its size is readable.
    var portableAssets: [String: PortableAsset] {
        guard let url = bundleZipURL, let size = fileSize(url) else { return [:] }
        return ["bundleAsset": PortableAsset(key: "bundleAsset", fileURL: url, size: size, mimeType: Self.bundleMimeType)]
    }
}

// MARK: - Config and secrets

struct SyncedProviderConfig: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.providerConfig }
    static let singletonId = "provider-config"

    var configJson: String
    /// Provider secrets export (base64 payloads inside); wire key `secretsJson`.
    var secretsJsonBase64: String
    var updatedAt: Date

    var recordId: String { Self.singletonId }
    var portableFields: [String: PortableFieldValue] {
        ["configJson": .string(configJson), "secretsJson": .string(secretsJsonBase64), "updatedAt": .date(updatedAt)]
    }
}

struct SyncedMCPServer: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.mcpServerItem }

    /// The server name.
    var id: String
    var entryJson: String
    var createdAt: Date
    var updatedAt: Date

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["serverName": .string(id), "entryJson": .string(entryJson), "createdAt": .date(createdAt),
         "updatedAt": .date(updatedAt)]
    }
}

struct SyncedEnvVar: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.envVarItem }

    var id: String
    var key: String
    var valueB64: String
    var note: String
    var createdAt: Date
    var updatedAt: Date

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["entryId": .string(id), "key": .string(key), "valueB64": .string(valueB64), "note": .string(note),
         "createdAt": .date(createdAt), "updatedAt": .date(updatedAt)]
    }
}

struct SyncedProviderInstanceV3: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.providerInstance }

    var id: String
    var label: String
    var providerType: String
    var credentialType: String?
    var customBaseURL: String?
    var appendV1Suffix: Int
    var imageEndpointMode: String?
    var imageEndpointResolved: String?
    var isEnabled: Int
    var sortOrder: Int
    var secretBlob: String?
    var secretKind: String?
    var secretUpdatedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var extrasJson: String?
    var customUserAgent: String?
    var azureMode: Int

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["label": .string(label), "providerType": .string(providerType), "credentialType": opt(credentialType),
         "customBaseURL": opt(customBaseURL), "appendV1Suffix": .int(appendV1Suffix),
         "imageEndpointMode": opt(imageEndpointMode), "imageEndpointResolved": opt(imageEndpointResolved),
         "isEnabled": .int(isEnabled), "sortOrder": .int(sortOrder), "secretBlob": opt(secretBlob),
         "secretKind": opt(secretKind), "secretUpdatedAt": opt(secretUpdatedAt), "createdAt": .date(createdAt),
         "updatedAt": .date(updatedAt), "extrasJson": opt(extrasJson), "customUserAgent": opt(customUserAgent),
         "azureMode": .int(azureMode)]
    }
}

struct SyncedProviderModelEntryV3: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.providerModelEntry }

    var id: String
    var providerInstanceId: String
    var baseModelJson: String
    var overridesJson: String?
    var isCustom: Int
    var isHidden: Int
    var userModifiedAt: Date?
    var sortOrder: Int
    var updatedAt: Date
    var extrasJson: String?
    var legacyUuid: String?

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["providerInstanceId": .string(providerInstanceId), "baseModelJson": .string(baseModelJson),
         "overridesJson": opt(overridesJson), "isCustom": .int(isCustom), "isHidden": .int(isHidden),
         "userModifiedAt": opt(userModifiedAt), "sortOrder": .int(sortOrder), "updatedAt": .date(updatedAt),
         "extrasJson": opt(extrasJson), "legacyUuid": opt(legacyUuid)]
    }
}

struct SyncedProviderModelGroupV3: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.providerModelGroup }

    var id: String
    var name: String
    var strategy: String
    var fallbackStrategy: String
    var defaultThinkingLevel: String?
    var contextLimitTokens: Int?
    var contextLimitRemembered: Int?
    var memberEntryIdsJson: String
    var sortOrder: Int
    var updatedAt: Date
    var extrasJson: String?
    var removedMembersJson: String?

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["name": .string(name), "strategy": .string(strategy), "fallbackStrategy": .string(fallbackStrategy),
         "defaultThinkingLevel": opt(defaultThinkingLevel), "contextLimitTokens": opt(contextLimitTokens),
         "contextLimitRemembered": opt(contextLimitRemembered), "memberEntryIdsJson": .string(memberEntryIdsJson),
         "sortOrder": .int(sortOrder), "updatedAt": .date(updatedAt), "extrasJson": opt(extrasJson),
         "removedMembersJson": opt(removedMembersJson)]
    }
}

struct SyncedProviderThinkingRuleV3: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.providerThinkingRule }

    var id: String
    var instanceId: String
    var sortOrder: Int
    var scopeKind: String
    var scopePattern: String?
    var wireFormatJson: String
    var echoField: String?
    var echoTiming: String?
    var label: String
    var createdAt: Date
    var updatedAt: Date

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["instanceId": .string(instanceId), "sortOrder": .int(sortOrder), "scopeKind": .string(scopeKind),
         "scopePattern": opt(scopePattern), "wireFormatJson": .string(wireFormatJson), "echoField": opt(echoField),
         "echoTiming": opt(echoTiming), "label": .string(label), "createdAt": .date(createdAt),
         "updatedAt": .date(updatedAt)]
    }
}

// MARK: - Device, soul, memory

struct SyncedDevice: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.syncDevice }

    var id: String
    var deviceName: String
    var lastSeen: Date
    var osVersion: String
    var uploadTypes: String
    var appVersion: Int

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["deviceId": .string(id), "deviceName": .string(deviceName), "lastSeen": .date(lastSeen),
         "osVersion": .string(osVersion), "uploadTypes": .string(uploadTypes), "appVersion": .int(appVersion)]
    }
}

struct SyncedSoul: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.soul }
    static let singletonId = "soul"

    var contentMarkdown: String
    var updatedAt: Date

    var recordId: String { Self.singletonId }
    var portableFields: [String: PortableFieldValue] {
        ["contentMarkdown": .string(contentMarkdown), "updatedAt": .date(updatedAt)]
    }
}

struct SyncedMemoryGlobal: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.memoryGlobal }
    static let singletonId = "memory-global"

    var contentMarkdown: String
    var updatedAt: Date

    var recordId: String { Self.singletonId }
    var portableFields: [String: PortableFieldValue] {
        ["contentMarkdown": .string(contentMarkdown), "updatedAt": .date(updatedAt)]
    }
}

struct SyncedMemoryDaily: SyncedRecord {
    static var metadata: SyncableTypeMetadata { SyncedRecordTypes.memoryDaily }

    /// The day, `yyyy-MM-dd`.
    var id: String
    var entriesJson: String
    var updatedAt: Date

    var recordId: String { id }
    var portableFields: [String: PortableFieldValue] {
        ["dateKey": .string(id), "entriesJson": .string(entriesJson), "updatedAt": .date(updatedAt)]
    }
}
