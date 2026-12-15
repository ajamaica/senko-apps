import Foundation

private let logger = AppLogger(category: "Backup")

/// Crash-safe bookkeeping for an export: `Application Support/BackupExport/`
/// holds `in-progress.json` and the staging tree `senkobak-<backupId>/`
/// (an older `minisbak-<backupId>/` is adopted for its id).
enum BackupExportJournal {
    struct Marker: Codable, Equatable {
        var backupId: String
        var startedAt: Date
        var snapshotAt: Date
        var categories: [String]
        var includeCredentials: Bool
        var maxFileBytes: Int64?
        var encrypted: Bool

        /// Whether a new run with these settings may adopt this interrupted one.
        func matches(categories: [BackupCategory], includeCredentials: Bool, maxFileBytes: Int64?, encrypted: Bool) -> Bool {
            self.categories == categories.map(\.rawValue).sorted()
                && self.includeCredentials == includeCredentials
                && self.maxFileBytes == maxFileBytes
                && self.encrypted == encrypted
        }
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BackupExport", isDirectory: true)
    }

    static var markerURL: URL { directory.appendingPathComponent("in-progress.json") }

    static func stagingURL(backupId: String) -> URL {
        let legacy = directory.appendingPathComponent("minisbak-\(backupId)", isDirectory: true)
        if FileManager.default.fileExists(atPath: legacy.path) { return legacy }
        return directory.appendingPathComponent("senkobak-\(backupId)", isDirectory: true)
    }

    static func readMarker() -> Marker? {
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        return try? BackupJSON.decode(Marker.self, from: data)
    }

    static func writeMarker(_ marker: Marker) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try BackupJSON.encode(marker).write(to: markerURL, options: .atomic)
    }

    /// The interrupted run a history row can resume, if its staging still exists.
    static func resumableBackupId() -> String? {
        guard let marker = readMarker(),
              FileManager.default.fileExists(atPath: stagingURL(backupId: marker.backupId).path) else { return nil }
        return marker.backupId
    }

    /// Clears the marker and its staging (a clean finish or an explicit discard).
    static func clear() {
        if let marker = readMarker() {
            try? FileManager.default.removeItem(at: stagingURL(backupId: marker.backupId))
        }
        try? FileManager.default.removeItem(at: markerURL)
    }

    /// Discards the interrupted run only if it belongs to `backupId`.
    static func discard(backupId: String) {
        guard let marker = readMarker(), marker.backupId == backupId else { return }
        clear()
    }

    /// Launch sweep: staging trees no marker points at, and leftover packages
    /// and work folders in tmp. A package the open router has just staged (it
    /// may be what launched the app) is kept.
    static func sweepAbandoned() {
        let fm = FileManager.default
        let keep = readMarker().map { stagingURL(backupId: $0.backupId).lastPathComponent }
        if let names = try? fm.contentsOfDirectory(atPath: directory.path) {
            for name in names where (name.hasPrefix("senkobak-") || name.hasPrefix("minisbak-")) && name != keep {
                try? fm.removeItem(at: directory.appendingPathComponent(name))
                logger.info("[Backup] swept abandoned staging \(name)")
            }
        }
        let tmp = fm.temporaryDirectory
        let protected = BackupOpenRouter.protectedPaths
        let prefixes = ["senkobak-", "minisbak-", "backup-", "restore-", "server-restore-"]
        for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] {
            let url = tmp.appendingPathComponent(name)
            let ext = url.pathExtension.lowercased()
            let isPackage = ext == "senkobak" || ext == "minisbak"
            guard prefixes.contains(where: name.hasPrefix) || isPackage else { continue }
            if protected.contains(url.standardizedFileURL.path) { continue }
            if name.hasPrefix("opened-"), isRecent(url) { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// An `opened-*` copy younger than a few minutes may belong to a cold
    /// launch whose router hasn't published it yet.
    private static func isRecent(_ url: URL) -> Bool {
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        return Date().timeIntervalSince(created) < 600
    }
}
