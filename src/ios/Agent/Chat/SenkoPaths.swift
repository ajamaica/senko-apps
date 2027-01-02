import Foundation

/// The /var/senko file area the app and the guest runtime share.
///
/// The guest sees one set of folders (`/var/senko/attachments`, `offloads`,
/// `workspace`, `browser`) whatever the chat; each command gets its own chat's
/// folders mounted there. On the host they live per chat under
/// Library/SenkoChat/senko/<session>/. Memory, skills and shared files are
/// common to all chats and sit in the App Group so the Files extension can show them.
enum SenkoPaths {
    enum Guest {
        static let base = "/var/senko"
        static let attachments = "/var/senko/attachments"
        static let offloads = "/var/senko/offloads"
        static let workspace = "/var/senko/workspace"
        static let browser = "/var/senko/browser"
        static let memory = "/var/senko/memory"
        static let skills = "/var/senko/skills"
        static let shared = "/var/senko/shared"
        static let mcpServers = "/var/senko/mcp-servers"
        static let mounts = "/var/senko/mounts"
    }

    /// Library/SenkoChat/senko — one folder per chat.
    static let sessionsRoot: URL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        .appendingPathComponent("SenkoChat/senko", isDirectory: true)

    /// A chat's host folder for one of the guest folders ("offloads", "workspace"…).
    static func session(_ sid: String, _ folder: String) -> URL {
        sessionsRoot.appendingPathComponent(sid, isDirectory: true).appendingPathComponent(folder, isDirectory: true)
    }

    /// The App Group folder the Files extension exposes. Only user-facing
    /// folders belong here; anything else shows up in "On My iPhone → Senko".
    static var filesRoot: URL { appGroup("SenkoFileProvider") }

    /// The App Group's private metadata folder (never shown in Files); created on first use.
    static let configRoot: URL = {
        let url = appGroup("SenkoConfig")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var memory: URL { filesRoot.appendingPathComponent("memory", isDirectory: true) }
    static var skills: URL { filesRoot.appendingPathComponent("skills", isDirectory: true) }
    static var shared: URL { filesRoot.appendingPathComponent("shared", isDirectory: true) }
    /// MCP configs hold credentials, so they stay in the private config folder.
    static var mcpServers: URL { configRoot.appendingPathComponent("mcp-servers", isDirectory: true) }

    /// Writable container root shared with extensions on iOS, or an app-sandboxed
    /// folder on Mac Catalyst (where macOS returns an unwritable Group Containers
    /// path unless a team-prefixed provisioning profile is present).
    ///
    /// Asked of the system once: the answer cannot change while the app runs, and asking is a round trip to
    /// another process that every shell command paid four times for its mounted folders.
    static let containerRoot: URL = {
        #if targetEnvironment(macCatalyst)
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SenkoAppGroup", isDirectory: true)
        #else
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedContainerStore.appGroupID)!
        #endif
    }()

    private static func appGroup(_ name: String) -> URL {
        containerRoot.appendingPathComponent(name, isDirectory: true)
    }
}
