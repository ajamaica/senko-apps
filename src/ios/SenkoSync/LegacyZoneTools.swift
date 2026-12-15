import CloudKit
import Foundation

private let zoneLogger = AppLogger(category: "iCloud")

// MARK: - Zone seam

/// Zone-level CloudKit calls used by the migration and the zone list. Behind a
/// protocol so both run against fakes in tests.
protocol SyncZoneAdmin: Sendable {
    /// Every zone name in the private database.
    func allZoneNames() async throws -> [String]
    /// Deletes one zone with every record in it. Throws the zone's own error.
    func deleteZone(named zoneName: String) async throws
    /// How many records of `recordType` the zone holds, counting at most `limit`.
    func countRecords(ofType recordType: String, inZone zoneName: String, key: String, limit: Int) async throws -> Int
}

/// The app's private CloudKit database.
struct LiveSyncZoneAdmin: SyncZoneAdmin {
    var containerIdentifier = ICloudSharedZoneTransport.containerIdentifier

    private var database: CKDatabase { CKContainer(identifier: containerIdentifier).privateCloudDatabase }

    func allZoneNames() async throws -> [String] {
        try await database.allRecordZones().map(\.zoneID.zoneName)
    }

    func deleteZone(named zoneName: String) async throws {
        let id = ICloudSharedZoneTransport.zoneID(zoneName)
        let (_, deleted) = try await database.modifyRecordZones(saving: [], deleting: [id])
        if case .failure(let error)? = deleted[id] { throw error }
    }

    /// Follows query cursors until `limit` records are seen, so a large zone
    /// is not undercounted by the server's page size.
    func countRecords(ofType recordType: String, inZone zoneName: String, key: String, limit: Int) async throws -> Int {
        guard limit > 0 else { return 0 }
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        var response = try await database.records(matching: query, inZoneWith: ICloudSharedZoneTransport.zoneID(zoneName),
                                                  desiredKeys: [key], resultsLimit: limit)
        var count = response.matchResults.count
        while count < limit, let cursor = response.queryCursor {
            response = try await database.records(continuingMatchFrom: cursor, desiredKeys: [key],
                                                  resultsLimit: limit - count)
            count += response.matchResults.count
        }
        return min(count, limit)
    }
}

// MARK: - Zone tools

/// The zone inventory and zone delete behind the iCloud zones list and the
/// migration's v1 cleanup (icloud-sync spec §8.2).
enum LegacyZoneTools {
    struct ZoneInfo: Identifiable, Equatable, Sendable {
        enum Kind: String, Sendable {
            /// One of the three `senko-*` zones every device syncs through.
            case v2
            /// A per-device zone of the retired v1 engine (`device-<id>`).
            case v1
            /// CloudKit's own default zone.
            case system
            /// Anything else, including the pre-rename `minis-*` zones.
            case other
        }

        let name: String
        let kind: Kind
        /// This device's own v1 zone.
        let isOwn: Bool

        var id: String { name }

        /// A pre-rename shared zone (`minis-*`) older builds may still write.
        var isPreRenameZone: Bool { ICloudSharedZoneTransport.legacyZoneNames.contains(name) || name.hasPrefix("minis-") }
    }

    nonisolated static let systemZoneName = CKRecordZone.ID.defaultZoneName
    nonisolated static let v1ZonePrefix = "device-"

    nonisolated static func zoneInfo(forZoneName name: String, ownZoneName: String) -> ZoneInfo {
        let kind: ZoneInfo.Kind
        if ICloudSharedZoneTransport.zoneNames.contains(name) {
            kind = .v2
        } else if name.hasPrefix(v1ZonePrefix) {
            kind = .v1
        } else if name == systemZoneName {
            kind = .system
        } else {
            kind = .other
        }
        return ZoneInfo(name: name, kind: kind, isOwn: name == ownZoneName)
    }

    /// The zone list as shown: no system zone; `senko-*` first, then v1,
    /// other and system, each by name.
    nonisolated static func sortedForDisplay(_ zones: [ZoneInfo]) -> [ZoneInfo] {
        func rank(_ kind: ZoneInfo.Kind) -> Int {
            switch kind {
            case .v2: return 0
            case .v1: return 1
            case .other: return 2
            case .system: return 3
            }
        }
        return zones.filter { $0.name != systemZoneName }
            .sorted { (rank($0.kind), $0.name) < (rank($1.kind), $1.name) }
    }

    /// Errors worth trying again later rather than reporting.
    nonisolated static func isTransientCKError(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        switch code {
        case .requestRateLimited, .zoneBusy, .serviceUnavailable, .networkUnavailable, .networkFailure, .internalError:
            return true
        default:
            return false
        }
    }

    nonisolated static func isMissingZoneOrItem(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        return code == .zoneNotFound || code == .unknownItem
    }

    /// Lists every zone of the private database, classified.
    static func listAllZones(admin: SyncZoneAdmin = LiveSyncZoneAdmin(),
                             ownZoneName: String = DeviceIdentity.zoneName) async throws -> [ZoneInfo] {
        try await admin.allZoneNames().map { zoneInfo(forZoneName: $0, ownZoneName: ownZoneName) }
    }

    /// Deletes a zone and everything in it; this cannot be undone. A zone
    /// that is already gone counts as deleted.
    static func deleteOwnZone(zoneName: String, admin: SyncZoneAdmin = LiveSyncZoneAdmin()) async throws {
        do {
            try await admin.deleteZone(named: zoneName)
            zoneLogger.warning("[iCloud] zone deleted: \(zoneName)")
        } catch let error as CKError where error.code == .zoneNotFound {
            zoneLogger.info("[iCloud] zone already gone: \(zoneName)")
        }
    }
}
