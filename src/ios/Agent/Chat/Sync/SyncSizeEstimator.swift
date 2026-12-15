import Foundation

/// Rough sizes and counts for the iCloud Sync sheet. Estimates only: row
/// overheads are fixed guesses, not page accounting.
struct SyncSizeEstimator {
    let sql: SyncSQL

    private static let sessionRowBytes: Int64 = 200
    private static let messageRowBytes: Int64 = 100

    /// Sessions and messages: fixed per-row overheads plus the parts JSON.
    func sessionsBytes() -> Int64 {
        let sessions = sql.integer("SELECT COUNT(*) FROM sessions")
        let messages = sql.integer("SELECT COUNT(*) FROM messages")
        let partsBytes = sql.integer("SELECT COALESCE(SUM(LENGTH(parts_json)), 0) FROM messages")
        return sessions * Self.sessionRowBytes + messages * Self.messageRowBytes + partsBytes
    }

    func skillsBytes() -> Int64 {
        Self.treeBytes(AIChatViewModel.senkoSkillsPersistentDir)
    }

    func providerConfigBytes() -> Int64 {
        Self.fileBytes("SenkoChat/provider-config.json")
    }

    func envVarsBytes() -> Int64 {
        Self.fileBytes("SenkoChat/env-vars.json")
    }

    /// Local rows a migration could backfill: sessions, messages and markers.
    /// The Sync sheet's "Historical Data" label; files are not counted.
    func localRowCount() -> Int {
        Int(["sessions", "messages", "compact_markers"]
            .reduce(Int64(0)) { $0 + sql.integer("SELECT COUNT(*) FROM \($1)") })
    }

    /// A file under the app's Library, 0 when missing.
    private static func fileBytes(_ libraryPath: String) -> Int64 {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let size = try? library.appendingPathComponent(libraryPath).resourceValues(forKeys: [.fileSizeKey]).fileSize
        return Int64(size ?? 0)
    }

    private static func treeBytes(_ root: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
