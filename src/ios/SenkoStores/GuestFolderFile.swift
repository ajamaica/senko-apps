import Foundation
import Darwin

/// Reads and writes of the app's own files in folders the guest can also
/// write (memory, skills, shared, mcp-servers, each chat's folders). The guest
/// can leave a symbolic link at any name there, pointing at any app file, so
/// nothing here follows one: a link reads as missing, and a write puts a new
/// regular file at the name (made under a random name in the same folder, then
/// renamed over it) instead of writing through what is there. Only the last
/// name is checked, so callers keep these files directly in a mount's folder.
enum GuestFolderFile {
    nonisolated static let readLimit = 16 * 1024 * 1024

    /// What a read found. Only `.bytes` carries content; the others say why there is none.
    nonisolated enum Read: Sendable, Equatable {
        case bytes(Data)
        /// Nothing at the name.
        case missing
        /// A link at the name. Never followed.
        case link
        /// A regular file over the limit: it is there and holds data.
        case tooLarge
        /// A folder or other non-file at the name, or a failed read.
        case unreadable

        /// True when the file is there and was not read: a write built from this
        /// read would replace data nobody saw. A link never held the app's data.
        var blocksUpdate: Bool { self == .tooLarge || self == .unreadable }
    }

    /// Reads a regular file at `url` with `O_NOFOLLOW`, checking the open descriptor.
    nonisolated static func read(at url: URL, limit: Int = readLimit) -> Read {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT ? .missing : .unreadable }
        if (info.st_mode & S_IFMT) == S_IFLNK { return .link }
        guard (info.st_mode & S_IFMT) == S_IFREG else { return .unreadable }
        guard info.st_size <= Int64(limit) else { return .tooLarge }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return errno == ELOOP ? .link : errno == ENOENT ? .missing : .unreadable }
        defer { _ = Darwin.close(descriptor) }
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return .unreadable }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return .unreadable
            }
            if count == 0 { break }
            result.append(contentsOf: buffer[0..<count])
            if result.count > limit { return .tooLarge }
        }
        return .bytes(result)
    }

    /// The bytes of a regular file at `url`, or nil for a link, a folder, a
    /// missing file or one over `limit`.
    nonisolated static func data(at url: URL, limit: Int = readLimit) -> Data? {
        if case .bytes(let data) = read(at: url, limit: limit) { return data }
        return nil
    }

    /// The text a read-modify-write starts from: the file's text, or "" when
    /// nothing or a link is there (the write then replaces the link). Throws
    /// when the file is there but was not read, so it is not rewritten from empty.
    nonisolated static func textForUpdate(at url: URL, limit: Int = readLimit) throws -> String {
        switch read(at: url, limit: limit) {
        case .bytes(let data):
            guard let text = String(data: data, encoding: .utf8) else { throw POSIXError(.EILSEQ) }
            return text
        case .missing, .link: return ""
        case .tooLarge: throw POSIXError(.EFBIG)
        case .unreadable: throw POSIXError(.EIO)
        }
    }

    nonisolated static func text(at url: URL) -> String? {
        data(at: url).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Whether a regular file, not a link to one, is at `url`.
    nonisolated static func isPlainFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// Whether a symbolic link is at `url` (not followed).
    nonisolated static func isLink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// Whether anything, a link included, is at `url`.
    nonisolated static func isPresent(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    /// Puts `data` at `url`, replacing a link there instead of writing through it.
    nonisolated static func write(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure() }
        var renamed = false
        defer { if !renamed { _ = Darwin.unlink(temporary.path) } }
        do {
            defer { _ = Darwin.close(descriptor) }
            try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    if count < 0 {
                        if errno == EINTR { continue }
                        throw failure()
                    }
                    offset += count
                }
            }
            guard fsync(descriptor) == 0 else { throw failure() }
        }
        guard Darwin.rename(temporary.path, url.path) == 0 else { throw failure() }
        renamed = true
    }

    /// The runtime's rule for a host link in a mount: relative, with `..` only
    /// as a leading run no longer than `depth` (the link's folder depth below
    /// the mount root), then plain names. Such links stay inside the mount.
    nonisolated static func linkKeepsRule(depth: Int, target: String) -> Bool {
        if target.hasPrefix("/") { return false }
        var up = 0, named = false
        for part in target.split(separator: "/", omittingEmptySubsequences: false) {
            switch part {
            case "", ".": continue
            case "..":
                if named { return false }
                up += 1
            default: named = true
            }
        }
        return up <= depth
    }

    /// Removes every link below the mount folder `root` that breaks
    /// `linkKeepsRule`, never following one (linked folders are not entered).
    /// For app-owned folders only. Returns how many were removed and how many
    /// broke the rule but could not be removed.
    nonisolated static func removeRuleBreakingLinks(in root: URL) -> (removed: Int, failed: Int) {
        var info = stat()
        guard lstat(root.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return (0, 0) }
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else {
            return (0, 0)
        }
        var removed = 0, failed = 0
        while let url = walker.nextObject() as? URL {
            guard isLink(url) else { continue }
            // The enumerator's own level (1 for the root's children), never a path subtraction: the
            // URLs it returns may be resolved (/private/var) while the root was given as /var.
            let depth = walker.level - 1
            let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
            if let target, depth >= 0, linkKeepsRule(depth: depth, target: target) { continue }
            if Darwin.unlink(url.path) == 0 || errno == ENOENT { removed += 1 } else { failed += 1 }
        }
        return (removed, failed)
    }

    private nonisolated static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
