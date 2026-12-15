import Foundation

// Declarations of every record type sync v2 writes or reads
// (icloud-sync spec §3.4). The field keys, kinds and order are the wire
// contract shared with every shipped build: never rename, retype or drop one.

enum SyncedRecordTypes {
    private typealias F = SyncFieldDescriptor
    private static let lww = SyncConflictPolicy.lastWriterWins(dateField: "updatedAt")

    static let session = SyncableTypeMetadata(
        recordType: "SessionV2",
        fields: [F("sessionId", .string), F("title", .string, optional: true), F("category", .string, optional: true),
                 F("modelId", .string), F("createdAt", .date), F("updatedAt", .date), F("memoryEnabled", .int),
                 F("modelBinding", .string, optional: true), F("pinnedAt", .date, optional: true),
                 F("folderId", .string, optional: true), F("documentRef", .string, optional: true)],
        scope: .perObject, conflictPolicy: lww)

    static let message = SyncableTypeMetadata(
        recordType: "MessageV2",
        fields: [F("messageId", .string), F("sessionId", .string), F("role", .string), F("partsJson", .string),
                 F("tokenUsageJson", .string, optional: true), F("reasoningContent", .string, optional: true),
                 F("streamInterruptCount", .int), F("sortOrder", .int), F("createdAt", .date), F("updatedAt", .date),
                 F("modelId", .string, optional: true), F("modelDisplayName", .string, optional: true),
                 F("providerType", .string, optional: true), F("providerInstanceId", .string, optional: true)],
        scope: .perParent("SessionV2"), conflictPolicy: lww)

    static let compactMarker = SyncableTypeMetadata(
        recordType: "CompactMarkerV2",
        fields: [F("markerId", .string), F("sessionId", .string), F("summary", .string),
                 F("firstKeptSortOrder", .int), F("compactedCount", .int), F("createdAt", .date),
                 F("uiBoundarySortOrder", .int, optional: true), F("boundaryMessageId", .string, optional: true),
                 F("firstKeptMessageId", .string, optional: true), F("lastCompactedMessageId", .string, optional: true),
                 F("markerVersion", .int)],
        scope: .perParent("SessionV2"), conflictPolicy: .alwaysAccept)

    static let folder = SyncableTypeMetadata(
        recordType: "FolderV2",
        fields: [F("folderId", .string), F("name", .string), F("icon", .string, optional: true),
                 F("color", .string, optional: true), F("origin", .string), F("sortIndex", .int),
                 F("pinnedAt", .date, optional: true), F("desc", .string, optional: true),
                 F("createdAt", .date), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let sessionFile = SyncableTypeMetadata(
        recordType: "SessionFileV2",
        fields: [F("sessionId", .string), F("relativePath", .string), F("fileSize", .int),
                 F("mimeType", .string, optional: true), F("updatedAt", .date)],
        scope: .perParent("SessionV2"), conflictPolicy: .serverWins)

    static let skill = SyncableTypeMetadata(
        recordType: "SkillV2",
        fields: [F("skillId", .string), F("name", .string), F("description", .string), F("version", .string),
                 F("importSource", .string), F("isEnabled", .int), F("installedAt", .date), F("updatedAt", .date),
                 F("bodyText", .string, optional: true)],
        scope: .global, conflictPolicy: lww)

    static let providerConfig = SyncableTypeMetadata(
        recordType: "ProviderConfigV2",
        fields: [F("configJson", .string), F("secretsJson", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let mcpServers = SyncableTypeMetadata(
        recordType: "MCPServersV2",
        fields: [F("serversJson", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let mcpServerItem = SyncableTypeMetadata(
        recordType: "MCPServerItem",
        fields: [F("serverName", .string), F("entryJson", .string), F("createdAt", .date), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let providerInstance = SyncableTypeMetadata(
        recordType: "ProviderInstanceV3",
        fields: [F("label", .string), F("providerType", .string), F("credentialType", .string, optional: true),
                 F("customBaseURL", .string, optional: true), F("appendV1Suffix", .int),
                 F("imageEndpointMode", .string, optional: true), F("imageEndpointResolved", .string, optional: true),
                 F("isEnabled", .int), F("sortOrder", .int), F("secretBlob", .string, optional: true),
                 F("secretKind", .string, optional: true), F("secretUpdatedAt", .date, optional: true),
                 F("createdAt", .date), F("updatedAt", .date), F("extrasJson", .string, optional: true),
                 F("customUserAgent", .string, optional: true), F("azureMode", .int)],
        scope: .global, conflictPolicy: lww)

    static let providerModelEntry = SyncableTypeMetadata(
        recordType: "ProviderModelEntryV3",
        fields: [F("providerInstanceId", .string), F("baseModelJson", .string),
                 F("overridesJson", .string, optional: true), F("isCustom", .int), F("isHidden", .int),
                 F("userModifiedAt", .date, optional: true), F("sortOrder", .int), F("updatedAt", .date),
                 F("extrasJson", .string, optional: true), F("legacyUuid", .string, optional: true)],
        scope: .global, conflictPolicy: lww)

    static let providerModelGroup = SyncableTypeMetadata(
        recordType: "ProviderModelGroupV3",
        fields: [F("name", .string), F("strategy", .string), F("fallbackStrategy", .string),
                 F("defaultThinkingLevel", .string, optional: true), F("contextLimitTokens", .int, optional: true),
                 F("contextLimitRemembered", .int, optional: true), F("memberEntryIdsJson", .string),
                 F("sortOrder", .int), F("updatedAt", .date), F("extrasJson", .string, optional: true),
                 F("removedMembersJson", .string, optional: true)],
        scope: .global, conflictPolicy: lww)

    static let providerThinkingRule = SyncableTypeMetadata(
        recordType: "ProviderThinkingRuleV3",
        fields: [F("instanceId", .string), F("sortOrder", .int), F("scopeKind", .string),
                 F("scopePattern", .string, optional: true), F("wireFormatJson", .string),
                 F("echoField", .string, optional: true), F("echoTiming", .string, optional: true),
                 F("label", .string), F("createdAt", .date), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let envVars = SyncableTypeMetadata(
        recordType: "EnvVarV2",
        fields: [F("envVarsJson", .string), F("envSecretsJson", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let envVarItem = SyncableTypeMetadata(
        recordType: "EnvVarItem",
        fields: [F("entryId", .string), F("key", .string), F("valueB64", .string), F("note", .string),
                 F("createdAt", .date), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let syncDevice = SyncableTypeMetadata(
        recordType: "SyncDeviceV2",
        fields: [F("deviceId", .string), F("deviceName", .string), F("lastSeen", .date), F("osVersion", .string),
                 F("uploadTypes", .string), F("appVersion", .int)],
        scope: .global, conflictPolicy: .alwaysAccept)

    static let soul = SyncableTypeMetadata(
        recordType: "SoulV2",
        fields: [F("contentMarkdown", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let memoryGlobal = SyncableTypeMetadata(
        recordType: "MemoryGlobalV2",
        fields: [F("contentMarkdown", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    static let memoryDaily = SyncableTypeMetadata(
        recordType: "MemoryDailyV2",
        fields: [F("dateKey", .string), F("entriesJson", .string), F("updatedAt", .date)],
        scope: .global, conflictPolicy: lww)

    /// Every record type, in no particular order.
    static let all: [SyncableTypeMetadata] = [
        session, message, compactMarker, folder, sessionFile, skill, providerConfig, mcpServers, mcpServerItem,
        providerInstance, providerModelEntry, providerModelGroup, providerThinkingRule, envVars, envVarItem,
        syncDevice, soul, memoryGlobal, memoryDaily,
    ]
}

/// Registers every record type with `SyncableTypeRegistry.shared`. Safe to call
/// repeatedly (registration is idempotent).
enum SyncedTypesBootstrap {
    static func registerAll(into registry: SyncableTypeRegistry = .shared) {
        for metadata in SyncedRecordTypes.all { registry.register(metadata) }
    }
}
