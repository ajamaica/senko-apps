import Foundation

/// Session handles identify callers; path lookup itself never creates directories.
final class SenkoFsRouter: @unchecked Sendable {
    static let shared = SenkoFsRouter()
    private let lock = NSLock()
    private var handles: [String: UInt64] = [:]
    private var sessions: [UInt64: String] = [:]
    private var nextHandle: UInt64 = 1
    private static let folders: Set<String> = ["attachments", "workspace", "offloads", "browser"]
    private init() {}

    func context(for session: String) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        if let current = handles[session] { return current }
        let handle = nextHandle
        nextHandle += 1
        handles[session] = handle
        sessions[handle] = session
        return handle
    }

    func sid(for handle: UInt64) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return sessions[handle]
    }

    static func isValidSession(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.contains("/")
    }

    func hostURL(forGuest path: String, sid: String) -> URL? {
        guard Self.isValidSession(sid), path.hasPrefix("/var/senko/") else { return nil }
        let components = String(path.dropFirst("/var/senko/".count)).split(separator: "/", omittingEmptySubsequences: false)
        guard let first = components.first, Self.folders.contains(String(first)), !components.contains("..") else { return nil }
        let directory = SenkoPaths.session(sid, String(first))
        let relative = components.dropFirst().joined(separator: "/")
        return relative.isEmpty ? directory : directory.appendingPathComponent(relative)
    }

    func guestPath(forHost path: String) -> String? {
        let prefix = SenkoPaths.sessionsRoot.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let components = String(path.dropFirst(prefix.count)).split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, !components[0].isEmpty, Self.folders.contains(String(components[1])) else { return nil }
        let base = "/var/senko/" + components[1]
        let tail = components.dropFirst(2).joined(separator: "/")
        return tail.isEmpty ? String(base) : base + "/" + tail
    }
}
