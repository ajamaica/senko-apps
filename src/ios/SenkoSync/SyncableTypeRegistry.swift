import Foundation

// Record-type metadata and the process-wide registry (icloud-sync spec §3.1).

/// The kind a declared field carries on the wire.
enum SyncFieldKind: String, Hashable, Sendable {
    case string, int, double, bool, date, data, json
}

/// One declared field: its CloudKit key, kind and whether it may be absent.
struct SyncFieldDescriptor: Hashable, Sendable {
    let cloudKey: String
    let kind: SyncFieldKind
    let isOptional: Bool

    init(_ cloudKey: String, _ kind: SyncFieldKind, optional: Bool = false) {
        self.cloudKey = cloudKey
        self.kind = kind
        self.isOptional = optional
    }
}

/// Where a record type lives relative to other records.
enum SyncScope: Hashable, Sendable {
    /// One or a few app-wide records (config, singletons, devices).
    case global
    /// A top-level object with its own lifecycle (a session).
    case perObject
    /// A child of a record of the named parent type.
    case perParent(String)
}

/// Documentation tag only; the merge rules that actually run live in the
/// per-type hydrators (§6).
enum SyncConflictPolicy: Hashable, Sendable {
    case lastWriterWins(dateField: String)
    case alwaysAccept
    case serverWins
}

/// Everything the sync layer knows about one record type.
struct SyncableTypeMetadata: Sendable {
    let recordType: String
    /// Declared fields in wire-declaration order.
    let fieldKinds: [SyncFieldDescriptor]
    let scope: SyncScope
    let conflictPolicy: SyncConflictPolicy
    /// Local schema version (`syncSchemaVersion`). Every type is 1 today.
    let version: Int
    /// `syncMinimumCompatibleVersion` to write; none is set today (R1).
    let minimumCompatibleVersion: Int?

    init(recordType: String,
         fields: [SyncFieldDescriptor],
         scope: SyncScope,
         conflictPolicy: SyncConflictPolicy,
         version: Int = 1,
         minimumCompatibleVersion: Int? = nil) {
        self.recordType = recordType
        self.fieldKinds = fields
        self.scope = scope
        self.conflictPolicy = conflictPolicy
        self.version = version
        self.minimumCompatibleVersion = minimumCompatibleVersion
    }

    var declaredKeys: Set<String> { Set(fieldKinds.map(\.cloudKey)) }

    /// Keys a decoder files under known fields; everything else is unknown.
    var knownCloudKeys: Set<String> { declaredKeys }

    func field(_ key: String) -> SyncFieldDescriptor? { fieldKinds.first { $0.cloudKey == key } }

    /// Builds an outbound record of this type. The LWW clock is the type's
    /// LWW date field when it is set to a date, otherwise the build time.
    func buildPortable(id: String,
                       fields: [String: PortableFieldValue],
                       assets: [String: PortableAsset] = [:],
                       now: Date = Date()) -> PortableRecord {
        let clock = lwwDateField.flatMap { fields[$0]?.dateValue } ?? now
        return PortableRecord(id: SyncRecordID(type: recordType, id: id), fields: fields, assets: assets,
                              schemaVersion: version, minimumCompatibleVersion: minimumCompatibleVersion,
                              updatedAt: clock)
    }

    /// The date field that orders writes, when the type has one.
    var lwwDateField: String? {
        if case .lastWriterWins(let field) = conflictPolicy { return field }
        return nil
    }
}

/// Process-wide record-type registry. Written once at launch, read from any
/// thread, so access is lock-protected.
final class SyncableTypeRegistry: @unchecked Sendable {
    static let shared = SyncableTypeRegistry()

    private let lock = NSLock()
    private var byType: [String: SyncableTypeMetadata] = [:]

    init() {}

    /// Registers a type. A second registration of the same type is a no-op
    /// (the first wins), so bootstrap can run more than once.
    func register(_ metadata: SyncableTypeMetadata) {
        lock.lock()
        defer { lock.unlock() }
        if byType[metadata.recordType] == nil { byType[metadata.recordType] = metadata }
    }

    /// Metadata for a registered type; nil for anything else (such inbound
    /// records are ignored).
    func metadata(for recordType: String) -> SyncableTypeMetadata? {
        lock.lock()
        defer { lock.unlock() }
        return byType[recordType]
    }

    func isRegistered(_ recordType: String) -> Bool { metadata(for: recordType) != nil }

    /// Every registered record type, sorted.
    var allRecordTypes: [String] {
        lock.lock()
        defer { lock.unlock() }
        return byType.keys.sorted()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return byType.count
    }

    /// Declared keys of a type; empty for an unregistered type.
    func declaredKeys(for recordType: String) -> Set<String> {
        metadata(for: recordType)?.declaredKeys ?? []
    }
}
