import Foundation

private let logger = AppLogger(category: "Backup")

/// Rollback snapshots for a restore, persisted so a crash mid-restore can be
/// undone at the next launch.
///
/// Layout under `Application Support/BackupRestore/`:
///   in-progress.json          {backupId, startedAt, categories, completed}
///   rollback-<run>/           one per run
///     <category>-<dirname>/   a directory copy, with `.live-path` inside
///     <name>                  a file copy, with `<name>.live-path-of` beside it
///
/// A category's snapshot is deleted as soon as that category finishes, and the
/// marker records it as completed, so launch recovery only ever reverts the
/// category that was running when the app died.
final class BackupRestoreJournal {
    struct Marker: Codable {
        var backupId: String
        var startedAt: Date
        var categories: [String]
        var completed: [String]?
    }

    /// Tests point the journal at a scratch folder.
    nonisolated(unsafe) static var directoryOverride: URL?

    static var directory: URL {
        directoryOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BackupRestore", isDirectory: true)
    }

    static var markerURL: URL { directory.appendingPathComponent("in-progress.json") }
    static let livePathFile = ".live-path"
    static let fileSidecarSuffix = ".live-path-of"

    let runDirectory: URL
    private var marker: Marker

    /// Opens the journal for a restore: writes the marker and creates the run folder.
    init(backupId: String, categories: [BackupCategory]) throws {
        let fm = FileManager.default
        let runId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        runDirectory = Self.directory.appendingPathComponent("rollback-\(runId)", isDirectory: true)
        try fm.createDirectory(at: runDirectory, withIntermediateDirectories: true)
        marker = Marker(backupId: backupId, startedAt: Date(), categories: categories.map(\.rawValue), completed: [])
        try persist()
    }

    private func persist() throws {
        try BackupJSON.encode(marker).write(to: Self.markerURL, options: .atomic)
    }

    // MARK: - Snapshots

    /// Copies a live directory aside. Returns the snapshot, or nil when there is
    /// nothing to snapshot (the directory doesn't exist yet).
    @discardableResult
    func snapshotDirectory(_ live: URL, category: BackupCategory) throws -> URL? {
        let fm = FileManager.default
        let snapshot = runDirectory.appendingPathComponent("\(category.rawValue)-\(live.lastPathComponent)", isDirectory: true)
        try? fm.removeItem(at: snapshot)
        if fm.fileExists(atPath: live.path) {
            try fm.copyItem(at: live, to: snapshot)
        } else {
            try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
        }
        try Data(live.path.utf8).write(to: snapshot.appendingPathComponent(Self.livePathFile), options: .atomic)
        return snapshot
    }

    /// Copies a single live file aside, with a sidecar recording where it lives.
    @discardableResult
    func snapshotFile(_ live: URL, category: BackupCategory) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: live.path) else { return nil }
        let snapshot = runDirectory.appendingPathComponent("\(category.rawValue)-\(live.lastPathComponent)")
        try? fm.removeItem(at: snapshot)
        try fm.copyItem(at: live, to: snapshot)
        try Data(live.path.utf8).write(to: URL(fileURLWithPath: snapshot.path + Self.fileSidecarSuffix), options: .atomic)
        return snapshot
    }

    /// Puts a snapshot back over its live location. True on success.
    @discardableResult
    static func rollBack(_ snapshot: URL) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: snapshot.path, isDirectory: &isDirectory) else { return false }
        if isDirectory.boolValue {
            guard let data = try? Data(contentsOf: snapshot.appendingPathComponent(livePathFile)),
                  let path = String(data: data, encoding: .utf8) else { return false }
            try? fm.removeItem(at: snapshot.appendingPathComponent(livePathFile))
            return swap(snapshot, into: URL(fileURLWithPath: path, isDirectory: true))
        }
        let sidecar = URL(fileURLWithPath: snapshot.path + fileSidecarSuffix)
        guard let data = try? Data(contentsOf: sidecar), let path = String(data: data, encoding: .utf8) else { return false }
        let ok = swap(snapshot, into: URL(fileURLWithPath: path))
        if ok { try? fm.removeItem(at: sidecar) }
        return ok
    }

    /// Atomic replace when the live item exists, otherwise a move.
    private static func swap(_ snapshot: URL, into live: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: live.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: live.path) {
                _ = try fm.replaceItemAt(live, withItemAt: snapshot, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: snapshot, to: live)
            }
            return true
        } catch {
            logger.error("[Restore] rollback of \(live.lastPathComponent) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// The category finished: its snapshot is no longer needed and must not be
    /// reverted by a later launch recovery.
    func markCompleted(_ category: BackupCategory, snapshot: URL?) {
        if let snapshot {
            try? FileManager.default.removeItem(at: snapshot)
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: snapshot.path + Self.fileSidecarSuffix))
        }
        marker.completed = (marker.completed ?? []) + [category.rawValue]
        try? persist()
    }

    /// Ends the run: removes its folder and the marker.
    func close() {
        try? FileManager.default.removeItem(at: runDirectory)
        try? FileManager.default.removeItem(at: Self.markerURL)
    }

    // MARK: - Launch

    /// After a crash mid-restore, put back the snapshot of every category that
    /// had not completed, then clear the journal. Without a marker, orphan run
    /// folders are deleted. Returns the interrupted backup id, if any.
    @discardableResult
    static func reconcileAtLaunch() -> String? {
        let fm = FileManager.default
        let runs = ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("rollback-") }
        guard let data = try? Data(contentsOf: markerURL), let marker = try? BackupJSON.decode(Marker.self, from: data) else {
            runs.forEach { try? fm.removeItem(at: $0) }
            try? fm.removeItem(at: markerURL)
            return nil
        }
        let completed = Set(marker.completed ?? [])
        for run in runs {
            let items = (try? fm.contentsOfDirectory(at: run, includingPropertiesForKeys: nil)) ?? []
            for item in items where !item.lastPathComponent.hasSuffix(fileSidecarSuffix) {
                let category = BackupCategory.allCases.first { item.lastPathComponent.hasPrefix($0.rawValue + "-") }
                if let category, completed.contains(category.rawValue) { continue }
                let restored = rollBack(item)
                logger.info("[Restore] launch recovery: \(item.lastPathComponent) restored=\(restored)")
            }
            try? fm.removeItem(at: run)
        }
        try? fm.removeItem(at: markerURL)
        logger.warning("[Restore] a restore of backup \(marker.backupId) was interrupted; rolled back unfinished categories")
        return marker.backupId
    }
}
