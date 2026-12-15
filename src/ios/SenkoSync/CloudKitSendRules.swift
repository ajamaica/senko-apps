import CloudKit
import Foundation

private let sendLogger = AppLogger(category: "iCloud")

// Outbound rules of the CloudKit transport (icloud-sync spec §4.2, §4.4,
// §4.7): building CKRecords from a batch, cutting engine batches, and the
// CKError → outcome table. Pure and nonisolated.

extension ICloudSharedZoneTransport {
    // MARK: - Outbound records

    struct OutboundBuild {
        /// Records to save, in batch order (cached server copies when known).
        var records: [CKRecord] = []
        /// Ids of `records`, same order.
        var saveIDs: [CKRecord.ID] = []
        var deletes: [CKRecord.ID] = []
        /// The portable record each save came from, by record name. Used to
        /// rebuild a save on a server-changed conflict.
        var portables: [String: PortableRecord] = [:]
    }

    /// Turns a batch into CKRecords. Unmapped types, repeated record names and
    /// invalid names are skipped (logged). A save starts from the cached server
    /// copy when there is one, so fields this build doesn't know survive.
    nonisolated static func buildOutbound(_ batch: SyncOutboundBatch,
                                          cache: [CKRecord.ID: CKRecord]) -> OutboundBuild {
        var out = OutboundBuild()
        var seen = Set<String>()
        for portable in batch.records {
            let name = portable.id.recordName
            guard let zone = zoneName(forRecordType: portable.id.type) else {
                sendLogger.warning("[iCloud] no zone for type \(escapeForLog(portable.id.type)); save skipped")
                continue
            }
            guard seen.insert(name).inserted else { continue }
            guard let recordID = makeRecordID(recordName: name, zoneName: zone) else { continue }
            let record: CKRecord
            if let cached = cache[recordID], cached.recordType == portable.id.type {
                record = cached
            } else {
                record = CKRecord(recordType: portable.id.type, recordID: recordID)
            }
            encode(portable, onto: record)
            out.records.append(record)
            out.saveIDs.append(recordID)
            out.portables[name] = portable
        }
        var seenDeletes = Set<String>()
        for id in batch.deletes {
            let name = id.recordName
            guard let zone = zoneName(forRecordType: id.type) else {
                sendLogger.warning("[iCloud] no zone for type \(escapeForLog(id.type)); delete skipped")
                continue
            }
            guard seenDeletes.insert(name).inserted, let recordID = makeRecordID(recordName: name, zoneName: zone)
            else { continue }
            out.deletes.append(recordID)
        }
        return out
    }

    // MARK: - Batch cutting

    nonisolated static let maxBatchRecords = 200
    nonisolated static let maxBatchBytes = 8_388_608
    nonisolated static let perRecordOverheadBytes = 4_096
    /// Size assumed for an asset whose `<key>_size` is missing or unusable.
    nonisolated static let unknownAssetBytes = 750_000

    struct BatchCut {
        var records: [CKRecord] = []
        var deletes: [CKRecord.ID] = []
        var overflowRecords: [CKRecord] = []
        var overflowDeletes: [CKRecord.ID] = []
        /// Byte budget left after the admitted saves (may be negative).
        var remainingBudget: Int = 0
    }

    /// One engine batch: up to 200 deletes first, then saves in order while
    /// record slots remain and the 8 MiB byte budget is not used up. The first
    /// save is always admitted. Everything else overflows to the next batch.
    nonisolated static func cutBatch(records: [CKRecord], deletes: [CKRecord.ID]) -> BatchCut {
        var cut = BatchCut()
        cut.deletes = Array(deletes.prefix(maxBatchRecords))
        cut.overflowDeletes = Array(deletes.dropFirst(maxBatchRecords))
        let slots = maxBatchRecords - cut.deletes.count
        var budget = maxBatchBytes
        for (index, record) in records.enumerated() {
            let fits = cut.records.count < slots && (cut.records.isEmpty || budget > 0)
            guard fits else {
                cut.overflowRecords.append(contentsOf: records[index...])
                break
            }
            cut.records.append(record)
            budget = budget.subtractingSaturating(estimatedRecordBytes(record))
        }
        cut.remainingBudget = budget
        return cut
    }

    /// Upload size estimate: 4 KiB overhead, plus each asset's `<key>_size`
    /// (750,000 when missing), plus UTF-8 length of strings and length of
    /// data. Numbers and dates are free. Saturates instead of overflowing.
    nonisolated static func estimatedRecordBytes(_ record: CKRecord) -> Int {
        var total = perRecordOverheadBytes
        for key in record.allKeys() {
            switch record[key] {
            case is CKAsset:
                let declared = intValue(record["\(key)_size"]).flatMap { $0 >= 0 ? $0 : nil }
                total = total.addingSaturating(declared ?? unknownAssetBytes)
            case let s as String:
                total = total.addingSaturating(s.utf8.count)
            case let d as Data:
                total = total.addingSaturating(d.count)
            default:
                break
            }
        }
        return total
    }

    // MARK: - Outcomes

    enum FailedSaveDisposition: Equatable, Sendable {
        /// Report transient and queue the same record again.
        case transientRetry
        /// Report the conflict and queue the server copy with local keys on top.
        case conflictRetry
        /// Report transient and queue a fresh record without system fields.
        case recreateFresh
        case permanent
    }

    nonisolated static let transientCodes: Set<CKError.Code> = [
        .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy,
        .resultsTruncated, .changeTokenExpired, .partialFailure, .internalError, .zoneNotFound, .userDeletedZone,
    ]

    nonisolated static func isTransientCKErrorCode(_ code: CKError.Code) -> Bool { transientCodes.contains(code) }

    nonisolated static func failedSaveDisposition(code: CKError.Code,
                                                  serverRecordDecodes: Bool,
                                                  unknownItemRecreateAlreadyAttempted: Bool) -> FailedSaveDisposition {
        if code == .serverRecordChanged { return serverRecordDecodes ? .conflictRetry : .permanent }
        if code == .unknownItem { return unknownItemRecreateAlreadyAttempted ? .permanent : .recreateFresh }
        return isTransientCKErrorCode(code) ? .transientRetry : .permanent
    }

    /// Engine-level errors after which saves that got no outcome are taken
    /// back from the engine, so the next send rebuilds them from the ledger.
    nonisolated static func dropsUnsentSavesOnEngineError(_ code: CKError.Code) -> Bool {
        [.requestRateLimited, .serviceUnavailable, .zoneBusy, .networkUnavailable, .networkFailure].contains(code)
    }

    /// The retry after a server-changed conflict: the server copy (its system
    /// fields and every value, including fields of newer builds) with the
    /// local write on top. With the portable record the local write is
    /// replayed exactly, removals included; without it every key of the
    /// failed record is copied over.
    nonisolated static func conflictRetryRecord(server: CKRecord, overlaying failed: CKRecord,
                                                portable: PortableRecord? = nil) -> CKRecord {
        if let portable {
            encode(portable, onto: server)
            return server
        }
        for key in failed.allKeys() { server[key] = failed[key] }
        return server
    }

    /// The retry after `unknownItem`: a new record (no system fields, so no
    /// stale change tag) carrying every key of the failed one.
    nonisolated static func freshRecreateRecord(from failed: CKRecord) -> CKRecord {
        let fresh = CKRecord(recordType: failed.recordType, recordID: failed.recordID)
        for key in failed.allKeys() { fresh[key] = failed[key] }
        return fresh
    }

    /// A server retry-after in seconds, made safe: nil unless finite and
    /// positive, capped at one day.
    nonisolated static func sanitizedRetryAfter(_ seconds: Double?) -> TimeInterval? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return min(seconds, 86_400)
    }
}

extension Int {
    func addingSaturating(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other > 0 ? .max : .min) : sum
    }

    func subtractingSaturating(_ other: Int) -> Int {
        let (diff, overflow) = subtractingReportingOverflow(other)
        return overflow ? (other > 0 ? .min : .max) : diff
    }
}
