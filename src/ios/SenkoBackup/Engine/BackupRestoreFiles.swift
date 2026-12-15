import Foundation

private let logger = AppLogger(category: "Backup")

/// Writes a category's file tree back from the package's blobs.
///
/// Index paths are attacker-controlled: each destination must resolve inside
/// the category's root (symlinks resolved on both sides). Files land through a
/// hidden temporary sibling and an atomic swap, so the user's existing file is
/// never missing mid-write.
enum BackupRestoreFiles {
    struct Result: Equatable {
        var written = 0
        var bytes: Int64 = 0
        var rejectedPaths = 0
        var missingBlobs = 0
        var sizeSkippedInPackage = 0
        var notDownloadedInPackage = 0
        var failed = 0
    }

    /// - Parameters:
    ///   - destination: maps a logical path to its live location; nil means
    ///     "not this category's" and is skipped silently.
    static func restore(packageRoot: URL, entries: [BackupFileIndexEntry], category: BackupCategory, root: URL,
                        destination: (String) -> URL?) -> Result {
        var result = Result()
        let fm = FileManager.default
        for entry in entries where entry.category == category.rawValue {
            if let reason = entry.skipReason ?? (entry.isTombstone ? .unreadable : nil) {
                switch reason {
                case .size: result.sizeSkippedInPackage += 1
                case .notDownloaded: result.notDownloadedInPackage += 1
                case .unreadable: break
                }
                continue
            }
            guard let target = destination(entry.path) else { continue }
            guard BackupPaths.components(of: entry.path) != nil, BackupPaths.isContained(target, in: root),
                  BackupPaths.canonicalPath(target) != BackupPaths.canonicalPath(root) else {
                result.rejectedPaths += 1
                logger.warning("[Restore] rejected index path outside \(category.rawValue) root: \(entry.path)")
                continue
            }
            if entry.isDirectory == true {
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard let sha = entry.sha256, sha.count == 64, sha.allSatisfy(\.isHexDigit) else {
                result.missingBlobs += 1
                continue
            }
            let blob = packageRoot.appendingPathComponent("blobs/\(sha.prefix(2))/\(sha.lowercased())")
            guard fm.fileExists(atPath: blob.path) else {
                result.missingBlobs += 1
                continue
            }
            do {
                try write(blob, to: target, root: root)
                result.written += 1
                result.bytes += Int64((try? blob.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            } catch {
                result.failed += 1
                logger.warning("[Restore] could not write \(entry.path): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Copy beside the target, then swap it in.
    static func write(_ source: URL, to target: URL, root: URL) throws {
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        // Creating the parents may not move the target outside the root.
        guard BackupPaths.isContained(target, in: root) else { throw BackupError.writeFailed(target.lastPathComponent) }
        let temp = parent.appendingPathComponent(".restore-\(UUID().uuidString)")
        try fm.copyItem(at: source, to: temp)
        do {
            if fm.fileExists(atPath: target.path) && !BackupPaths.isSymlink(target) {
                _ = try fm.replaceItemAt(target, withItemAt: temp, backupItemName: nil, options: [])
            } else {
                if BackupPaths.isSymlink(target) { try fm.removeItem(at: target) }
                try fm.moveItem(at: temp, to: target)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}
