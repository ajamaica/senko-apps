import Foundation

private let hydratorLogger = AppLogger(category: "iCloud")

/// Per record type: how to build an outbound record from local state, how to
/// merge an inbound one and how to apply an inbound delete
/// (icloud-sync spec §5.4). Main-actor; the per-type closures await the
/// stores themselves.
@MainActor
final class SyncCoreHydrators {
    static let shared = SyncCoreHydrators()

    typealias Builder = (String) async -> PortableRecord?
    typealias Merger = (PortableRecord) async -> Void
    /// Receives the type-local id (what follows `<type>:`).
    typealias DeletionApplier = (String) async -> Void

    private var builders: [String: Builder] = [:]
    private var mergers: [String: Merger] = [:]
    private var deletionAppliers: [String: DeletionApplier] = [:]

    init() {}

    /// Registers any of the three hooks for `recordType`. A later
    /// registration of the same hook replaces the earlier one.
    func register(recordType: String,
                  builder: Builder? = nil,
                  merger: Merger? = nil,
                  deletionApplier: DeletionApplier? = nil) {
        if let builder { builders[recordType] = builder }
        if let merger { mergers[recordType] = merger }
        if let deletionApplier { deletionAppliers[recordType] = deletionApplier }
    }

    /// Every type with at least one hook, sorted.
    var registeredRecordTypes: [String] {
        Set(builders.keys).union(mergers.keys).union(deletionAppliers.keys).sorted()
    }

    func hasBuilder(recordType: String) -> Bool { builders[recordType] != nil }

    /// The outbound record for `id`, or nil when the type has no builder or
    /// the local record is gone (the caller tells the two apart with
    /// `hasBuilder`).
    func buildPortable(recordType: String, id: String) async -> PortableRecord? {
        guard let builder = builders[recordType] else { return nil }
        return await builder(id)
    }

    /// Applies an inbound record. A category the user switched off is not
    /// applied; a type without a merger is ignored.
    func mergeRemote(_ record: PortableRecord) async {
        let type = record.id.type
        guard UploadPolicy.allowsRecordType(type) else {
            hydratorLogger.debug("[iCloud] inbound \(type) skipped: category off")
            return
        }
        guard let merger = mergers[type] else { return }
        await merger(record)
    }

    /// Applies an inbound delete. A switched-off category or a type without a
    /// deletion applier keeps the local copy.
    func applyRemoteDeletion(_ id: SyncRecordID) async {
        guard UploadPolicy.allowsRecordType(id.type) else {
            hydratorLogger.debug("[iCloud] inbound delete \(id.type) skipped: category off")
            return
        }
        guard let applier = deletionAppliers[id.type] else { return }
        await applier(id.id)
    }
}
