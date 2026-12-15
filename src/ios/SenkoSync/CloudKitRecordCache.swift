import CloudKit
import Foundation

private let cacheLogger = AppLogger(category: "iCloud")

/// Moves a non-Sendable value across a task boundary where only one side
/// touches it at a time.
struct SyncUncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

/// The most recent server copy of each record (icloud-sync spec §4.3).
///
/// Outbound saves start from these copies so CloudKit sees the right change
/// tag and fields written by other builds are kept. Persisted as
/// `etag-cache.plist`: a binary property list mapping record name → secure-coded
/// archive of that record's system fields.
@MainActor
final class SyncRecordCache {
    nonisolated static let capacity = 5_000
    /// Keys an old build wrote under reserved names; entries carrying them are
    /// dropped on load.
    nonisolated static let poisonedKeys: Set<String> = ["_schemaVersion", "_minimumCompatibleVersion"]

    private(set) var records: [CKRecord.ID: CKRecord] = [:]
    /// Insertion order for eviction. May hold ids already removed.
    private var order: [CKRecord.ID] = []
    private let fileURL: URL?
    private let flushDelay: TimeInterval
    private var flushPending = false
    /// Something changed since the last write. A flush without changes is
    /// skipped, so quiet polls don't rewrite the whole file.
    private(set) var isDirty = false
    nonisolated private static let writeQueue = DispatchQueue(label: "com.usesenko.sync.etag-cache", qos: .utility)

    init(fileURL: URL?, flushDelay: TimeInterval = 2) {
        self.fileURL = fileURL
        self.flushDelay = flushDelay
    }

    var count: Int { records.count }

    subscript(id: CKRecord.ID) -> CKRecord? { records[id] }

    /// Keeps `record` as the latest server copy. Only the system fields are
    /// persisted, so replacing a copy with the same change tag doesn't make
    /// the cache dirty.
    func store(_ record: CKRecord) {
        let id = record.recordID
        if let existing = records[id] {
            if existing.recordChangeTag != record.recordChangeTag { isDirty = true }
        } else {
            order.append(id)
            isDirty = true
        }
        records[id] = record
        evictIfNeeded()
    }

    func remove(_ id: CKRecord.ID) {
        if records.removeValue(forKey: id) != nil { isDirty = true }
        if order.count > 2 * max(records.count, Self.capacity / 5) { order.removeAll { records[$0] == nil } }
    }

    func removeAll() {
        if !records.isEmpty { isDirty = true }
        records.removeAll()
        order.removeAll()
    }

    /// Over capacity: drop the oldest-inserted 20%.
    private func evictIfNeeded() {
        guard records.count > Self.capacity else { return }
        var toDrop = Self.capacity / 5
        var index = 0
        while toDrop > 0, index < order.count {
            if records.removeValue(forKey: order[index]) != nil { toDrop -= 1 }
            index += 1
        }
        order.removeFirst(index)
        order.removeAll { records[$0] == nil }
    }

    // MARK: - Load

    struct LoadResult {
        var records: [CKRecord] = []
        /// The file should be rewritten (poisoned, corrupt or over-cap entries).
        var needsRewrite = false
    }

    /// Loads the file off the main actor and merges it: only ids not already
    /// cached are taken (fresh engine data wins).
    @discardableResult
    func loadInBackground() -> Task<Void, Never> {
        guard let url = fileURL else { return Task {} }
        return Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { SyncUncheckedBox(value: Self.read(url)) }.value.value
            self?.merge(loaded)
        }
    }

    func merge(_ loaded: LoadResult) {
        // Entries read from the file are already on disk: taking them is not a change.
        let wasDirty = isDirty
        for record in loaded.records where records[record.recordID] == nil { store(record) }
        isDirty = wasDirty || loaded.needsRewrite
        if isDirty { scheduleFlush() }
        cacheLogger.info("[iCloud] record cache loaded=\(loaded.records.count) live=\(records.count)")
    }

    nonisolated static func read(_ url: URL) -> LoadResult {
        var result = LoadResult()
        guard let data = try? Data(contentsOf: url) else { return result }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let entries = plist as? [String: Any] else {
            cacheLogger.warning("[iCloud] record cache unreadable; it will be rewritten")
            result.needsRewrite = true
            return result
        }
        for (name, value) in entries {
            guard result.records.count < capacity else {
                result.needsRewrite = true
                break
            }
            guard let archived = value as? Data, let record = unarchive(archived), record.recordID.recordName == name,
                  record.allKeys().allSatisfy({ !poisonedKeys.contains($0) }) else {
                result.needsRewrite = true
                continue
            }
            result.records.append(record)
        }
        return result
    }

    nonisolated static func unarchive(_ data: Data) -> CKRecord? {
        var record: CKRecord?
        var reason: NSString?
        let ok = SenkoCatchObjCException({
            guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return }
            coder.requiresSecureCoding = true
            record = CKRecord(coder: coder)
            coder.finishDecoding()
        }, &reason)
        return ok ? record : nil
    }

    nonisolated static func archiveSystemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    // MARK: - Flush

    /// At most one pending flush: after `flushDelay`, archive every record's
    /// system fields and write the file atomically on a utility queue.
    func scheduleFlush() {
        guard fileURL != nil, isDirty, !flushPending else { return }
        flushPending = true
        let delay = flushDelay
        Task { [weak self] in
            let seconds = delay.isFinite ? min(max(0, delay), 3_600) : 0
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            self?.flushNow()
        }
    }

    /// Writes now (still off the main actor). Copies are taken here so the
    /// background archive never reads a record the transport is mutating.
    @discardableResult
    func flushNow() -> DispatchWorkItem? {
        flushPending = false
        guard let url = fileURL else { return nil }
        isDirty = false
        let copies = SyncUncheckedBox(value: records.values.compactMap { $0.copy() as? CKRecord })
        let item = DispatchWorkItem {
            var entries: [String: Data] = [:]
            for record in copies.value { entries[record.recordID.recordName] = Self.archiveSystemFields(record) }
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                cacheLogger.error("[iCloud] record cache write failed: \(error.localizedDescription)")
            }
        }
        Self.writeQueue.async(execute: item)
        return item
    }

    /// Waits for every queued write (tests).
    nonisolated static func waitForWrites() {
        writeQueue.sync {}
    }
}
