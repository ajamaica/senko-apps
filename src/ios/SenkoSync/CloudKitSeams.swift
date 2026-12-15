import CloudKit
import Foundation

private let seamLogger = AppLogger(category: "iCloud")

// The two places the transport touches CloudKit: the private database (zone
// creation and queries) and CKSyncEngine (pending changes, send, fetch). Both
// sit behind protocols so the transport can run against fakes in tests.

// MARK: - Database seam

/// One query against one zone.
struct SyncQueryRequest: @unchecked Sendable {
    let recordType: String
    let zoneName: String
    let predicate: NSPredicate
    /// Sorted descending by this key when set.
    let sortKey: String?
    let limit: Int
}

/// Where the next page of a query starts. Opaque so fakes can page too; the
/// live database wraps a `CKQueryOperation.Cursor`.
struct SyncQueryCursor: @unchecked Sendable {
    let value: AnyObject
}

struct SyncQueryPage: @unchecked Sendable {
    var records: [CKRecord]
    var cursor: SyncQueryCursor?
}

protocol SyncCloudDatabase: Sendable {
    /// Creates (or confirms) zones. Returns the errors by zone name; never throws.
    func saveZones(_ zoneNames: [String]) async -> [String: Error]
    /// One page of a query, or the page after `cursor`.
    func queryPage(_ request: SyncQueryRequest, cursor: SyncQueryCursor?) async throws -> SyncQueryPage
}

/// The app's private CloudKit database. The container is created on first use.
struct LiveSyncCloudDatabase: SyncCloudDatabase {
    let containerIdentifier: String

    private var database: CKDatabase { CKContainer(identifier: containerIdentifier).privateCloudDatabase }

    func saveZones(_ zoneNames: [String]) async -> [String: Error] {
        let zones = zoneNames.map { CKRecordZone(zoneID: ICloudSharedZoneTransport.zoneID($0)) }
        var errors: [String: Error] = [:]
        do {
            let (saved, _) = try await database.modifyRecordZones(saving: zones, deleting: [])
            for (id, result) in saved {
                if case .failure(let error) = result { errors[id.zoneName] = error }
            }
        } catch {
            for name in zoneNames { errors[name] = error }
        }
        return errors
    }

    func queryPage(_ request: SyncQueryRequest, cursor: SyncQueryCursor?) async throws -> SyncQueryPage {
        let response: (matchResults: [(CKRecord.ID, Result<CKRecord, Error>)], queryCursor: CKQueryOperation.Cursor?)
        if let cursor = cursor?.value as? CKQueryOperation.Cursor {
            response = try await database.records(continuingMatchFrom: cursor, desiredKeys: nil,
                                                  resultsLimit: request.limit)
        } else {
            let query = CKQuery(recordType: request.recordType, predicate: request.predicate)
            if let key = request.sortKey { query.sortDescriptors = [NSSortDescriptor(key: key, ascending: false)] }
            response = try await database.records(matching: query,
                                                  inZoneWith: ICloudSharedZoneTransport.zoneID(request.zoneName),
                                                  desiredKeys: nil, resultsLimit: request.limit)
        }
        var records: [CKRecord] = []
        for (id, result) in response.matchResults {
            switch result {
            case .success(let record): records.append(record)
            case .failure(let error):
                seamLogger.warning("[iCloud] query skipped \(ICloudSharedZoneTransport.escapeForLog(id.recordName)): \(error.localizedDescription)")
            }
        }
        return SyncQueryPage(records: records, cursor: response.queryCursor.map { SyncQueryCursor(value: $0) })
    }
}

// MARK: - Engine seam

/// Engine events in transport terms.
enum SyncEngineEvent {
    case stateUpdate(Data)
    case accountChange
    case fetched(modified: [CKRecord], deleted: [CKRecord.ID])
    case sent(saved: [CKRecord], failedSaves: [(record: CKRecord, error: CKError)],
              deleted: [CKRecord.ID], failedDeletes: [(id: CKRecord.ID, error: CKError)])
    case zonesDeleted([CKRecordZone.ID])
    case willSend
}

/// One batch the engine sends.
struct SyncEngineBatch {
    var saves: [CKRecord]
    var deletes: [CKRecord.ID]
}

/// What an engine calls back into. Events from an engine of an older
/// generation (stopped or replaced) are recognisable by `generation`.
@MainActor
protocol SyncEngineEventSink: AnyObject {
    func engineEvent(_ event: SyncEngineEvent, generation: Int)
    func engineNextBatch(generation: Int) -> SyncEngineBatch?
}

/// The transport's view of CKSyncEngine.
@MainActor
protocol SyncEngineControlling: AnyObject {
    func addPendingZoneSaves(_ zoneNames: [String])
    func addPendingSaves(_ ids: [CKRecord.ID])
    func addPendingDeletes(_ ids: [CKRecord.ID])
    func removePendingSaves(_ ids: [CKRecord.ID])
    func removeAllPendingRecordChanges()
    func sendChanges() async throws
    func fetchChanges() async throws
}

/// Builds an engine from the persisted state (nil = fresh) for a sink.
typealias SyncEngineFactory = @MainActor (_ state: Data?, _ sink: SyncEngineEventSink, _ generation: Int) -> SyncEngineControlling

// MARK: - Live engine

/// CKSyncEngine on the private database. Delegate callbacks hop to the main
/// actor; records cross in unchecked boxes because the transport is their
/// only user once delivered.
final class LiveSyncEngine: CKSyncEngineDelegate, SyncEngineControlling, @unchecked Sendable {
    private weak var sink: SyncEngineEventSink?
    private let generation: Int
    private var engine: CKSyncEngine!

    @MainActor
    init(containerIdentifier: String, state: Data?, sink: SyncEngineEventSink, generation: Int) {
        self.sink = sink
        self.generation = generation
        var serialization: CKSyncEngine.State.Serialization?
        if let state {
            do {
                serialization = try JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: state)
            } catch {
                seamLogger.warning("[iCloud] sync engine state unreadable; starting fresh: \(error.localizedDescription)")
            }
        }
        let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        engine = CKSyncEngine(CKSyncEngine.Configuration(database: database, stateSerialization: serialization,
                                                         delegate: self))
    }

    nonisolated static func factory(containerIdentifier: String) -> SyncEngineFactory {
        { state, sink, generation in
            LiveSyncEngine(containerIdentifier: containerIdentifier, state: state, sink: sink, generation: generation)
        }
    }

    // MARK: SyncEngineControlling

    @MainActor func addPendingZoneSaves(_ zoneNames: [String]) {
        engine.state.add(pendingDatabaseChanges: zoneNames.map {
            .saveZone(CKRecordZone(zoneID: ICloudSharedZoneTransport.zoneID($0)))
        })
    }

    @MainActor func addPendingSaves(_ ids: [CKRecord.ID]) {
        guard !ids.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    @MainActor func addPendingDeletes(_ ids: [CKRecord.ID]) {
        guard !ids.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: ids.map { .deleteRecord($0) })
    }

    @MainActor func removePendingSaves(_ ids: [CKRecord.ID]) {
        guard !ids.isEmpty else { return }
        engine.state.remove(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    @MainActor func removeAllPendingRecordChanges() {
        let pending = engine.state.pendingRecordZoneChanges
        if !pending.isEmpty { engine.state.remove(pendingRecordZoneChanges: pending) }
    }

    @MainActor func sendChanges() async throws { try await engine.sendChanges() }
    @MainActor func fetchChanges() async throws { try await engine.fetchChanges() }

    // MARK: CKSyncEngineDelegate

    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard let mapped = Self.map(event) else { return }
        let box = SyncUncheckedBox(value: mapped)
        let generation = generation
        await MainActor.run { [weak self] in self?.sink?.engineEvent(box.value, generation: generation) }
    }

    nonisolated func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let generation = generation
        let box = await MainActor.run { [weak self] in
            SyncUncheckedBox(value: self?.sink?.engineNextBatch(generation: generation))
        }
        guard let batch = box.value else { return nil }
        return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: batch.saves, recordIDsToDelete: batch.deletes,
                                                  atomicByZone: false)
    }

    nonisolated private static func map(_ event: CKSyncEngine.Event) -> SyncEngineEvent? {
        switch event {
        case .stateUpdate(let update):
            do {
                return .stateUpdate(try JSONEncoder().encode(update.stateSerialization))
            } catch {
                seamLogger.error("[iCloud] sync engine state encode failed: \(error.localizedDescription)")
                return nil
            }
        case .accountChange:
            return .accountChange
        case .fetchedDatabaseChanges(let changes):
            let deleted = changes.deletions.map(\.zoneID)
            return deleted.isEmpty ? nil : .zonesDeleted(deleted)
        case .fetchedRecordZoneChanges(let changes):
            return .fetched(modified: changes.modifications.map(\.record), deleted: changes.deletions.map(\.recordID))
        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves {
                seamLogger.warning("[iCloud] zone save failed \(failure.zone.zoneID.zoneName): \(failure.error.localizedDescription)")
            }
            return nil
        case .sentRecordZoneChanges(let sent):
            return .sent(saved: sent.savedRecords,
                         failedSaves: sent.failedRecordSaves.map { (record: $0.record, error: $0.error) },
                         deleted: sent.deletedRecordIDs,
                         failedDeletes: sent.failedRecordDeletes.map { (id: $0.key, error: $0.value) })
        case .willSendChanges:
            return .willSend
        default:
            return nil
        }
    }
}
