import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

/// Finds the files under a session directory that become `SessionFile`
/// records. Record ids are `"<sessionId>:<path relative to the session dir>"`.
enum SessionFileScan {

    /// The subdirectories that sync. Anything else under the session (the
    /// image cache, for one) stays local.
    static let syncedSubdirectories = ["workspace", "offloads", "attachments", "browser"]

    /// Build output, caches and VCS internals, skipped wholesale.
    static let skippedDirectoryNames: Set<String> = [
        "__pycache__", ".git", ".svn", ".hg",
        "node_modules", ".tox", ".venv", "venv",
        ".build", ".eggs",
        ".mypy_cache", ".pytest_cache", ".ruff_cache",
        "__pypackages__", ".gradle", ".idea",
    ]

    /// Whether a session-relative path has a hidden (dot-named) component, as
    /// `.skipsHiddenFiles` skips in the walks below. The live change tracker uses
    /// it so hidden files the full scan skips are not synced live either (state
    /// files such as `offloads/.senko-mcp/daemon-*.json`). The scan's other
    /// skipped folders are not checked here.
    nonisolated static func isHidden(_ relativePath: some StringProtocol) -> Bool {
        relativePath.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// Relative paths of the files to upload for `sessionId`, capped at
    /// `UploadPolicy.maxFileSizeBytes` each.
    ///
    /// This walks the app's own `Library/SenkoChat/senko/<sessionId>`, not
    /// the store's base URL, which is where every production store lives.
    static func uploadablePaths(sessionId: String) -> [String] {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let sessionDir = library.appendingPathComponent("SenkoChat/senko/\(sessionId)")
        guard FileManager.default.fileExists(atPath: sessionDir.path) else { return [] }
        // Standardised so /private/var and /var compare equal.
        let prefix = sessionDir.standardizedFileURL.path + "/"
        let cap = UploadPolicy.maxFileSizeBytes

        var tally = Tally()
        var paths: [String] = []
        for subdir in syncedSubdirectories {
            let found = walk(sessionDir.appendingPathComponent(subdir), cap: cap, tally: &tally)
            if !found.isEmpty { tally.perSubdirectory[subdir] = found.count }
            paths += found.map { file in
                let path = file.standardizedFileURL.path
                return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : file.lastPathComponent
            }
        }
        tally.log(sessionId: sessionId, files: paths.count, cap: cap)
        return paths
    }

    /// Every regular, non-hidden file under `sessionDir`, as the relative
    /// path the delete records use. No subdirectory filter and no size cap: a
    /// deleted session takes all of its cloud files with it.
    static func allPaths(under sessionDir: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(
            at: sessionDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        let base = sessionDir.path + "/"
        var paths: [String] = []
        for case let url as URL in walker where isRegularFile(url) {
            paths.append(url.path.replacingOccurrences(of: base, with: ""))
        }
        return paths
    }

    // MARK: - Walk

    private struct Tally {
        var bytes = 0
        var oversize = 0
        var junkDirectories = 0
        var perSubdirectory: [String: Int] = [:]

        func log(sessionId: String, files: Int, cap: Int) {
            guard files > 0 || oversize > 0 || junkDirectories > 0 else { return }
            let breakdown = perSubdirectory.sorted { $0.value > $1.value }
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            iCloudLogger.info("[iCloud] ⏱ scanAndMarkSessionFiles[\(sessionId.prefix(8))]: \(files) files (\(bytes / 1024)KB) cap=\(cap / 1024)KB skippedOversize=\(oversize) skippedJunkDirs=\(junkDirectories) [\(breakdown)]")
        }
    }

    private static func walk(_ root: URL, cap: Int, tally: inout Tally) -> [URL] {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in walker {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if skippedDirectoryNames.contains(url.lastPathComponent) {
                    walker.skipDescendants()
                    tally.junkDirectories += 1
                }
                continue
            }
            guard isRegularFile(url) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= cap else {
                tally.oversize += 1
                continue
            }
            files.append(url)
            tally.bytes += size
        }
        return files
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}
