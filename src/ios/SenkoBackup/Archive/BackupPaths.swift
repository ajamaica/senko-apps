import Darwin
import Foundation

/// Path rules shared by archive extraction and restore file writes. Archive
/// entry names and `files.index.jsonl` paths both come from the package, so
/// both are treated as hostile.
enum BackupPaths {
    /// Splits a package-relative name into safe components: backslashes count
    /// as separators, empty and `.` components drop out, and an absolute name
    /// or any `..` component is refused (nil).
    static func components(of name: String) -> [String]? {
        let unified = name.replacingOccurrences(of: "\\", with: "/")
        guard !unified.hasPrefix("/"), !unified.contains("\0") else { return nil }
        var parts: [String] = []
        for piece in unified.split(separator: "/", omittingEmptySubsequences: true) {
            if piece == "." { continue }
            if piece == ".." { return nil }
            parts.append(String(piece))
        }
        return parts
    }

    /// The fully resolved path of `url`: the deepest existing ancestor goes
    /// through `realpath` (so `/var` and `/private/var` agree and symlinks are
    /// followed), and the components that don't exist yet are appended.
    /// Nil when the deepest existing item can't be resolved (a dangling symlink),
    /// which callers must treat as "not contained".
    static func canonicalPath(_ url: URL) -> String? {
        var existing = url.standardizedFileURL
        var pending: [String] = []
        // lstat, not fileExists: a dangling symlink exists and must be resolved,
        // never skipped over as if it were a missing directory.
        var info = stat()
        while lstat(existing.path, &info) != 0 {
            let parent = existing.deletingLastPathComponent()
            if parent.path == existing.path { break }
            pending.insert(existing.lastPathComponent, at: 0)
            existing = parent
        }
        guard let real = realpath(existing.path, nil) else { return nil }
        var resolved = String(cString: real)
        free(real)
        for component in pending {
            resolved = (resolved as NSString).appendingPathComponent(component)
        }
        return resolved
    }

    /// True when `candidate` resolves to `root` itself or somewhere beneath it.
    static func isContained(_ candidate: URL, in root: URL) -> Bool {
        guard let rootPath = canonicalPath(root), let path = canonicalPath(candidate) else { return false }
        if path == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix)
    }

    /// `root/<components>` when it stays inside `root` after resolving
    /// symlinks along the way; nil when it would escape.
    static func safeDestination(for name: String, in root: URL) -> URL? {
        guard let parts = components(of: name), !parts.isEmpty else { return nil }
        var url = root
        for part in parts { url.appendPathComponent(part) }
        return isContained(url, in: root) ? url : nil
    }

    /// `url` relative to `root` with "/" separators, comparing resolved paths
    /// so `/var` and `/private/var` spellings agree. Nil when outside.
    static func relativePath(of url: URL, under root: URL) -> String? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let full = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent(url.lastPathComponent).pathComponents
        guard full.count > base.count, Array(full.prefix(base.count)) == base else { return nil }
        return full.dropFirst(base.count).joined(separator: "/")
    }

    /// True when the item at `url` is itself a symbolic link (not followed).
    static func isSymlink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }
}
