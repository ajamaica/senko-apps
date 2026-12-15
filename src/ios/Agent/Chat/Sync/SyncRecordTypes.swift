import Foundation

/// The record-type vocabulary of the sync ledger.
///
/// Callers mark records with the legacy names ("Session", "Folder", ...);
/// the ledger stores the suffixed names SyncCore reads ("SessionV2", ...).
/// Names that are already v2 or v3 native pass through unchanged. Every
/// string here is persisted in `sync_dirty_records` / `sync_pushed_records`
/// or used as a CloudKit record type, so none of them may change.
enum SyncRecordTypes {

    private static let legacyToStored: [String: String] = [
        "Session": "SessionV2",
        "Message": "MessageV2",
        "CompactMarker": "CompactMarkerV2",
        "SessionFile": "SessionFileV2",
        "Skill": "SkillV2",
        "ProviderConfig": "ProviderConfigV2",
        "EnvVar": "EnvVarV2",
        "SyncDevice": "SyncDeviceV2",
        "Soul": "SoulV2",
        "Folder": "FolderV2",
        "MCPServers": "MCPServersV2", // [T-mcp-integration-ios]
    ]

    /// The name a dirty row is stored under.
    static func storedName(for callerType: String) -> String {
        legacyToStored[callerType] ?? callerType
    }

    /// Types SyncCore uploads. `loadDirtyRecords(v2Only: true)` filters on
    /// this list, so a type missing here is written to the ledger and then
    /// never sent, silently. That is how SoulV2/Memory*, the per-rule thinking
    /// rules and MCPServersV2 all went unsynced at some point
    /// (T-soulv2-memory-whitelist, T-icloud-thinking-rules-sync,
    /// T-mcp-per-server-sync). Legacy whole-file types (EnvVarV2,
    /// ProviderConfigV2 next to the v3 provider records, MCPServersV2) stay so
    /// their remaining rows can drain.
    static let uploadable: [String] = [
        "SessionV2", "MessageV2", "CompactMarkerV2", "SessionFileV2", "FolderV2",
        "SkillV2", "ProviderConfigV2", "EnvVarV2", "EnvVarItem", "SyncDeviceV2", "SoulV2",
        "MemoryGlobalV2", "MemoryDailyV2",
        "ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3", "ProviderThinkingRuleV3",
        "MCPServersV2", "MCPServerItem",
    ]

    static let uploadableSQLList = SyncSQL.quotedList(uploadable)

    /// Caller types whose local op=delete leaves a per-record tombstone, so a
    /// stale copy fetched back before the cloud delete lands is refused
    /// [T-icloud-record-delete-resurrection]. Sessions, messages and files are
    /// guarded by the session tombstone instead.
    static let tombstonedOnDelete: Set<String> = [
        "Skill", "EnvVarItem", "CompactMarker", "MCPServerItem", "Folder",
        "ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3", "ProviderThinkingRuleV3",
    ]

    /// Ledger rows for conversation data, in both namings; local erasure
    /// drops exactly these.
    static let conversationRows: [String] = {
        let callerNames = ["Session", "Message", "CompactMarker", "SessionFile", "Folder"]
        return callerNames + callerNames.map(storedName(for:))
    }()

    /// Record name `"<type>:<id>"` split on the first colon. Nil when either
    /// side would be empty.
    static func splitRecordName(_ name: String) -> (type: String, id: String)? {
        let halves = name.split(separator: ":", maxSplits: 1)
        guard halves.count == 2 else { return nil }
        return (String(halves[0]), String(halves[1]))
    }
}
