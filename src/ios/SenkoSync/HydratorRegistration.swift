import Foundation

/// Registers every per-type hydrator (icloud-sync spec §6) with the sync
/// core's registry. Called by `SyncV2Bootstrap.startIfEnabled()` and by the
/// query-only Force Pull path; safe to call again (a later registration of a
/// type replaces the earlier one).
///
/// Registered types: `SessionV2`, `MessageV2`, `CompactMarkerV2`, `FolderV2`,
/// `SessionFileV2` (no deletion applier, R5), `SkillV2`, `SoulV2`,
/// `MCPServerItem`, `MCPServersV2` (inbound only), `EnvVarItem`, `EnvVarV2`
/// (inbound only), `ProviderConfigV2`, `SyncDeviceV2` (no deletion applier),
/// `MemoryGlobalV2`, `MemoryDailyV2`, and the four provider v3 types.
@MainActor
enum ChatStoreSyncHydrators {
    static func registerAll(into registry: SyncCoreHydrators? = nil, store: ChatStore = .shared) async {
        let hydrators = registry ?? .shared
        ChatRecordHydrators.register(into: hydrators, store: store)
        StoreRecordHydrators.register(into: hydrators, store: store)
        ProviderRecordHydrators.register(into: hydrators, store: store)
        MemoryRecordHydrators.register(into: hydrators, directory: { AIChatViewModel.senkoMemoryPersistentDir })
    }
}
