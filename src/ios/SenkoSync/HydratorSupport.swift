import Foundation

// Shared rules for the per-type hydrators (icloud-sync spec §6, common
// rules): reading inbound fields with their defaults, the id checks that keep
// a peer's record from naming a path outside its folder, and small helpers.

let hydratorLog = AppLogger(category: "iCloud")

extension PortableRecord {
    /// A string field that must be present and non-empty; nil means the
    /// record is ignored.
    func required(_ key: String) -> String? {
        guard let value = string(key), !value.isEmpty else { return nil }
        return value
    }

    /// Whether the record carries `key` at all, as a string or an explicit
    /// null. A value of another kind counts as absent.
    func carries(_ key: String) -> Bool {
        switch fields[key] {
        case .string?, .json?, .null?: return true
        default: return false
        }
    }
}

enum HydratorIDs {
    /// A single path component: non-empty, not `.` or `..`, and free of `/`,
    /// `\` and NUL. Ids that end up in file paths (sessions, skills) must pass.
    static func isPathSafe(_ id: String) -> Bool {
        !(id.isEmpty || id == "." || id == ".." || id.contains("/") || id.contains("\\") || id.contains("\0"))
    }

    /// The four session subfolders that sync files.
    static let sessionFileRoots: Set<String> = ["workspace", "attachments", "browser", "offloads"]

    /// A session-relative file path a peer may write: it starts with one of
    /// the synced subfolders, has a file name under it, and every component is
    /// path-safe (so no `..`, empty or absolute parts).
    static func isSyncedRelativePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let root = parts.first, sessionFileRoots.contains(root) else { return false }
        return parts.allSatisfy(isPathSafe)
    }

    /// `yyyy-MM-dd` with ASCII digits only.
    static func isDayKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard bytes.count == 10 else { return false }
        for (index, byte) in bytes.enumerated() {
            if index == 4 || index == 7 {
                if byte != UInt8(ascii: "-") { return false }
            } else if !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
                return false
            }
        }
        return true
    }
}

enum HydratorFiles {
    /// mtime and size of a regular file, or nil when it is missing.
    static func attributes(_ url: URL) -> (mtime: Date, size: Int)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) != .typeDirectory,
              let mtime = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber).flatMap({ Int(exactly: $0.uint64Value) }) else { return nil }
        return (mtime, size)
    }

    static func mtime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// `Library/SenkoChat`.
    static var senkoChat: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true)
    }
}

extension Date {
    /// Unix seconds as stored by the provider database; non-finite values
    /// read as the epoch so they never reach CloudKit.
    init(unixSeconds value: Double?) {
        guard let value, value.isFinite else {
            self.init(timeIntervalSince1970: 0)
            return
        }
        self.init(timeIntervalSince1970: value)
    }
}
